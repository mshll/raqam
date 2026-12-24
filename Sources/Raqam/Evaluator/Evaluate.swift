import Foundation

struct Evaluator {
    let customization: EngineCustomization
    let variables: VariableList
    let mode: EvaluationMode
    /// A bracketed fraction keeps its ratio (preserve view: `(1/2)` = 1/2) except in a declaration's value (`x = (1/2)` = 0.5).
    var keepsRatios = true
    /// The line ends in a duration under `seeksDate`: its last juxtaposed value is the answer.
    var seeksDate = false
    /// No `+` or `-` operator on the line, at any bracket depth: a negated power base after `/` or `mod` signs the sum
    /// (`6 / -2^2` = -(6 + 4), `3 days / -2^2` = -7 days), while `6 / -2^2 + 1` and `1 + 1 foo 6 / -2^2` divide.
    var signsNegatedPowers = false
    /// The line runs under `calculateInBackground`, where async data is fetched (a dated rate with no provider fetch is none).
    /// Separate from `mode`, which a declaration's value also sets to `.background`.
    var fetchesInBackground = false
    /// Bracket values of this line's evaluation, shared by its copies, so a bracket that count-word checks and items both read
    /// is evaluated once (nested `( once + ` brackets were exponential). A new evaluator starts empty: no state across lines.
    let brackets = BracketValues()

    func line(_ tokens: [Token]) -> EvaluationResult {
        guard let declaration = tokens.first(where: { $0.type == .variableDeclaration }) else {
            let result = expression(tokens, nested: false)
            return result.unitValue == nil ? result : .none
        }
        let children = declaration.children
        if let last = children.last(where: { !$0.isWhitespace }), last.is(.operator, .powerOperator), ParseContext.superscriptEnd(children + tokens.drop { $0 != declaration }.dropFirst()) != nil {
            // A declaration cut at a superscript declares nothing; its exponent and the rest are the line (`area = 3²` = 2).
            return expression(Array(tokens.drop { $0 != declaration }.dropFirst()), nested: false)
        }
        guard let name = children.first(where: { $0.type == .declaredVariable }),
              let assignment = children.firstIndex(where: { $0.type == .variableAssignmentOperator }) else { return .none }
        let value = Array(children[(assignment + 1)...])
        var variable = Variable(name: name.stringValue, value: "", type: .local)
        var declaring = Evaluator(customization: customization, variables: variables, mode: .background)
        declaring.keepsRatios = false
        declaring.signsNegatedPowers = signsNegatedPowers
        declaring.fetchesInBackground = fetchesInBackground
        var definition = declaring.expression(value, nested: true)
        if definition == .error(.Other) { definition = .none }
        // An overflowed number is stored as the overflow (`a = 1e1000`).
        if case .decimal(let decimal) = definition, decimal.isNaN { definition = .error(.Infinity) }
        // A bare unit or place is no answer candidate, but it is a declaration value (`x = EUR`, `x = Paris`).
        let significant = value.filter { !$0.isWhitespace }
        if definition == .none, significant.count == 1, significant[0].type == .unit, case .unit(let unit)? = significant[0].value { definition = .unit(unit) }
        if definition == .none, significant.count == 1, case .place(let place)? = significant[0].value { definition = .place(place) }
        if let operation = Self.compoundOperations[children[assignment].subType], let existing = variables.allVariables().first(where: { $0.name == name.stringValue }) {
            let current = self.value(of: existing)
            variable.definition = current == .none ? leadingCompound(operation, definition) : Operation.binary(operation, current, definition, in: customization)
        } else {
            variable.definition = definition
        }
        variable.isPhrase = name.variable?.isPhrase ?? false
        return .variable(variable)
    }

    final class BracketValues {
        struct Key: Hashable {
            let range: Token.Range
            let keepsRatios: Bool
            let seeksDate: Bool
        }

        private var values: [Key: EvaluationResult] = [:]

        func value(_ key: Key, _ evaluate: () -> EvaluationResult) -> EvaluationResult {
            if let value = values[key] { return value }
            let value = evaluate()
            values[key] = value
            return value
        }
    }

    private static let compoundOperations: [TokenSubType: TokenSubType] = [
        .additiveVariableAssignment: .additionOperator, .subtractiveVariableAssignment: .subtractionOperator,
        .multiplicativeVariableAssignment: .multiplicationOperator, .diviziveVariableAssignment: .divisionOperator,
    ]

    /// A compound assignment to a variable with no value reads like a line starting with its operator: `A = Q`,
    /// `A -= 2` gives -2, `A *= 2` a SilentError.
    private func leadingCompound(_ operation: TokenSubType, _ value: EvaluationResult) -> EvaluationResult {
        switch operation {
        case .additionOperator: value
        case .subtractionOperator: Operation.prefix(.subtractionOperator, value, in: customization)
        default: .error(.SilentError)
        }
    }

    /// `nested` marks a bracket interior or a declaration value, where a leading operator has its own results.
    func expression(_ tokens: [Token], nested: Bool) -> EvaluationResult {
        // `/` or `÷` right after an unpaired `(` divides nothing, whatever precedes (`2 (/ 4`, `1 + (/ 5`; `2 (per 4` = 0.5).
        if !nested, Self.divisionAfterUnpairedOpen(tokens) { return .error(.BadDivision) }
        // In a bracket, an operator right after a label voids the line (`(abc: +)`, `(abc: + 5)`, `5 (abc: +)` are none; `(abc: 5)` = 5).
        if nested, tokens.first?.is(.bracket, .openBracket) == true, let label = tokens.firstIndex(where: { $0.type == .label }),
           tokens[(label + 1)...].first(where: { !$0.isWhitespace })?.type == .operator { return .error(.Other) }
        switch countAnswer(tokens) {
        case .count(let count): return count
        case .void: return .none
        case nil: break
        }
        if !nested, let close = Self.divisionAfterUnpairedClose(tokens) {
            // `763) / 2` divides without a divisor; an operation before the bracket is still the answer (`1 + 2) / 3` = 3).
            var builder = ClauseBuilder(evaluator: self, items: items(Array(tokens[..<close])))
            return builder.run().last(where: \.isOperation)?.result ?? .error(.BadDivision)
        }
        let folded = Self.droppingDatePairs(Self.droppingDateBeforeRun(Self.droppingErrorQuotients(items(tokens, nested: nested))), tokens: tokens)
        let items = Self.rewritingToBetweenOperators(foldingDatePairs(Self.keepingLaptimeBeforeDate(nested ? percentageAfterDate(folded, tokens) : folded), nested: nested))
        // Error variables before a run of operators alone drop out, and the run leads the line (`a = 1/0`: `a - * x` = -1,
        // `a - abc * x` = -1, `a - x` is none).
        let leadingErrors = items.prefix { if case .operand(let operand) = $0 { operand.isErrorVariable } else { false } }.count
        if leadingErrors > 0, leadingErrors < items.count, let result = operatorsOnly(Array(items.dropFirst(leadingErrors))) { return result }
        if Self.isSignedErrorOnly(items) { return .error(.SilentError) }
        // An unpaired open bracket before the leading operator starts a bracket interior (`(/ 5` is a BadDivision).
        let opensBracket = nested || tokens.prefix { $0.type != .operator }.contains { $0.is(.bracket, .openBracket) }
        var builder = ClauseBuilder(evaluator: self, items: Self.foldingRuns(items))
        builder.opensBracket = opensBracket
        builder.separatesISODates = !nested && customization.featureFlags.preserveAllParsedTokenTypes
        builder.stopsAtOperatorLimit = true
        let clauses = builder.run()
        if builder.exceedsOperatorLimit { return .error(.SilentError) }
        switch builder.leading {
        case .operator(.divisionOperator) where opensBracket && items.drop(while: { !$0.isOperand }).dropFirst().contains(where: \.isOperationOrConverter):
            return operatorsOnly(items) ?? answer(clauses, nested: nested)
        case .operator(let operation): return Self.leadingResult(operation, nested: opensBracket)
        case .afterJunk: return .none
        case .silentError: return .error(.SilentError)
        case nil: return operatorsOnly(items) ?? answer(clauses, nested: nested)
        }
    }

    /// A leading date before a run of operators and a value drops out, and the run leads the line (`today - * 3` = 3 like
    /// `- * 3`, `5pm - ^ 3` = -1, `March 3 -x3` = 3), while `today - * -` stays a date.
    private static func droppingDateBeforeRun(_ items: [Item]) -> [Item] {
        guard items.count >= 4, case .operand(let first) = items[0], case .operation = items[1], case .operation = items[2], items[3].isOperand,
              OperandKind(first.result) == .date else { return items }
        return Array(items.dropFirst())
    }

    /// A leading error variable divided by another reads as the other (`a = 1/0`: `a / a` is none, `a / a + 1` = 1).
    private static func droppingErrorQuotients(_ items: [Item]) -> [Item] {
        var items = items
        let isError = { (item: Item) in if case .operand(let operand) = item { operand.isErrorVariable } else { false } }
        while items.count >= 3, isError(items[0]), case .operation(.divisionOperator, _) = items[1], isError(items[2]) || items[2].isGap {
            items.removeFirst(items[2].isGap ? 3 : 2)
        }
        return items
    }

    /// An error variable, a sign and nothing with a value after it is a SilentError (`a = 1/0`: `a +`, `a + a`, `a - ()`),
    /// while `a - 1` = -1 and `a / a` is none.
    private static func isSignedErrorOnly(_ items: [Item]) -> Bool {
        guard case .operand(let first) = items.first, first.isErrorVariable else { return false }
        let hasSign = items.contains { if case .operation(let operation, _) = $0 { operation == .additionOperator || operation == .subtractionOperator } else { false } }
        let isValueless = items.allSatisfy {
            switch $0 {
            case .operand(let operand): operand.isEmptySubexpression
            case .operation: true
            default: false
            }
        }
        return hasSign && isValueless
    }

    private static func divisionAfterUnpairedOpen(_ tokens: [Token]) -> Bool {
        var afterOpen = false
        for index in tokens.indices where !tokens[index].isWhitespace {
            if afterOpen, tokens[index].is(.operator, .divisionOperator), tokens[index].stringValue.lowercased() != "per" { return true }
            afterOpen = tokens[index].is(.bracket, .openBracket)
        }
        return false
    }

    private static func divisionAfterUnpairedClose(_ tokens: [Token]) -> Int? {
        let significant = tokens.indices.filter { !tokens[$0].isWhitespace }
        return zip(significant, significant.dropFirst()).first { tokens[$0.0].is(.bracket, .closeBracket) && tokens[$0.1].is(.operator, .divisionOperator) && tokens[$0.1].stringValue != "per" }?.0
    }

    /// Operators without operands or junk: leading signs merge; a run led by another operator, or a sign alone, is a SilentError. After the
    /// signs, `* ±` gives ±1, combined with a leading `-` taken as -1 through one operator before it (`- * -` = -1, `- ^ * -` = 1, `- < *
    /// +` = true); `- *`, `- * / +` and every `+` run are none; any other `-` run is -1 (`- * *`, `- & ^`, `- ^ +`).
    private func operatorsOnly(_ items: [Item]) -> EvaluationResult? {
        let operations = items.compactMap { item -> TokenSubType? in if case .operation(let operation, _) = item { operation } else { nil } }
        // An empty bracket after a leading operator adds nothing (`-(-)`, `+ ((note))` are silent errors).
        let startsWithOperation = if case .operation = items.first { true } else { false }
        let isAbsent = { (item: Item) in if case .operand(let operand) = item { startsWithOperation && operand.isEmptySubexpression } else { false } }
        guard !operations.isEmpty, !items.contains(where: { $0.isOperand && !isAbsent($0) || $0.isJunk || $0.isConverter }) else { return nil }
        let isSign = { (operation: TokenSubType) in operation == .additionOperator || operation == .subtractionOperator }
        let isNegative = { (signs: ArraySlice<TokenSubType>) in signs.filter { $0 == .subtractionOperator }.count % 2 == 1 }
        let signs = operations.prefix(while: isSign)
        let rest = Array(operations.dropFirst(signs.count))
        guard !signs.isEmpty, !rest.isEmpty else { return .error(.SilentError) }
        let left: EvaluationResult = isNegative(signs) ? .decimal(-1) : .none
        let tight: Set<TokenSubType> = [.powerOperator, .multiplicationOperator, .divisionOperator, .modOperator]
        for index in rest.indices.dropLast() where isSign(rest[index + 1]) {
            if rest[index] == .multiplicationOperator {
                let right = EvaluationResult.decimal(isNegative(rest[(index + 1)...].prefix(while: isSign)) ? -1 : 1)
                if index == 0 || left == .none { return right }
                if index == 1 { return Operation.binary(tight.contains(rest[0]) ? .multiplicationOperator : rest[0], left, right, in: customization) }
                break
            }
            if rest[index] == .divisionOperator || rest[index] == .modOperator, rest[..<index].allSatisfy({ tight.contains($0) && $0 != .powerOperator }) {
                return EvaluationResult.none
            }
        }
        if rest.count == 1, tight.contains(rest[0]) { return EvaluationResult.none }
        return left
    }

    /// Runs folded before evaluation: after a `-` that starts the line or follows an operand, two or more of `*`, `/`, `mod`, `^` leave
    /// only the `-` (`7 - * * 5` = 2, `- * / 5` = -5), except that a last `^` before an operand stays (`- * ^ 4` = `- ^ 4` = -1, `7 - * ^
    /// 5` = 7); ending the line, the run negates everything before it (`1 + 7 - * *` = -8). A run that starts with `^` folds only before an
    /// operand (`- ^ * 5` = -5, `2 - ^ *` = 2). One tight operator takes -1 as its missing left side (`7 - * 5` = 12). Leading signs that
    /// leave a `-` before `^` act as one `-` (`+ - ^ 3` = -1), and signs ending the line after another operator merge (`2 * + -` = `2 * -`
    /// = -2).
    static func foldingRuns(_ items: [Item]) -> [Item] {
        foldingTrailingSigns(foldingTightRuns(foldingTrailingFactorRun(items)))
    }

    /// `to` between two operators: `+` after it adds, unless a `-` before it makes the pair a `to` (`5 * to + 2` = 7, `5 - to + 2` = -3); a
    /// `-` ending the line flips the sign before it (`5 - to -` = 5, `5 + to -` = -5); a leading `-` before it stands for 1 (`- to -` = 1,
    /// `- to + 2` = 1, `- to * 2` = 3; `- to - 2` = -2).
    private static func rewritingToBetweenOperators(_ items: [Item]) -> [Item] {
        let operation = { (item: Item) -> TokenSubType? in if case .operation(let subType, _) = item { subType } else { nil } }
        let kept = items.indices.filter { !items[$0].isGap }
        let arithmetic: Set<TokenSubType> = [.additionOperator, .subtractionOperator, .multiplicationOperator, .divisionOperator]
        guard let position = kept.indices.dropFirst().dropLast().first(where: { operation(items[kept[$0]]) == .reverseSubtractionOperator }),
              let before = operation(items[kept[position - 1]]), arithmetic.contains(before),
              let after = operation(items[kept[position + 1]]), arithmetic.contains(after) else { return items }
        let isLast = position + 1 == kept.count - 1
        let operandAfter = position + 2 < kept.count && items[kept[position + 2]].isOperand
        if position == 1 || kept[..<(position - 1)].allSatisfy({ operation(items[$0]).map(arithmetic.contains) == true }) && !items[kept[0]].isOperand {
            // Leading signs only: a net `-` stands for 1 (`- * to` = `- to`, `- - to` = `+ to`).
            let leading = kept[..<position].map { operation(items[$0]) }
            guard leading.first == .subtractionOperator, leading.filter({ $0 == .subtractionOperator }).count % 2 == 1,
                  !(after == .subtractionOperator && operandAfter) else { return items }
            let one = Item.operand(Operand(result: .decimal(1), token: nil))
            return rewritingToBetweenOperators([one, .operation(.subtractionOperator, nil)] + Array(items[kept[position]...]))
        }
        // A run after a value led by `-` acts as its net sign (`5 - * to -` = `5 - to -`, `5 - - to + 2` = `5 + to + 2`).
        if position >= 3, let start = kept[..<position].last(where: { items[$0].isOperand }), start < kept[position - 2],
           let run = Optional(kept[..<position].filter { $0 > start }.map { operation(items[$0]) }), run.first == .subtractionOperator,
           run.allSatisfy({ $0.map(arithmetic.contains) == true }) {
            let net: TokenSubType = run.filter { $0 == .subtractionOperator }.count % 2 == 1 ? .subtractionOperator : .additionOperator
            return rewritingToBetweenOperators(Array(items[...start]) + [.operation(net, nil)] + Array(items[kept[position]...]))
        }
        guard position >= 2, items[kept[position - 2]].isOperand else { return items }
        var result = items
        if isLast, after == .subtractionOperator {
            result[kept[position - 1]] = .operation(before == .subtractionOperator ? .additionOperator : .subtractionOperator, nil)
        } else if after == .additionOperator, operandAfter {
            let replacement: [Item] = before == .subtractionOperator ? [items[kept[position]]] : [.operation(.additionOperator, nil)]
            result.replaceSubrange(kept[position - 1]...kept[position + 1], with: replacement)
        }
        return result
    }

    /// Signs, `*`, `/` or `mod` and signs ending the line after a value fold into one `trailingRun`, each sign run merged
    /// (`40 + - * -` = `40 - * -`, `40 + * - +` = `40 + * -`).
    private static func foldingTrailingFactorRun(_ items: [Item]) -> [Item] {
        var start = items.count
        while start > 0, case .operation = items[start - 1] { start -= 1 }
        guard start > 0, items[start - 1].isOperand || items[start - 1].isConverter else { return items }
        let operations = items[start...].compactMap { if case .operation(let operation, _) = $0 { operation } else { nil } }
        let isSign = { (operation: TokenSubType) in operation == .additionOperator || operation == .subtractionOperator }
        guard let factorIndex = operations.firstIndex(where: { !isSign($0) }), factorIndex > 0, factorIndex < operations.count - 1,
              [.multiplicationOperator, .divisionOperator, .modOperator].contains(operations[factorIndex]),
              operations[(factorIndex + 1)...].allSatisfy(isSign) else { return items }
        let merged = { (signs: ArraySlice<TokenSubType>) -> TokenSubType in
            signs.filter { $0 == .subtractionOperator }.count % 2 == 1 ? .subtractionOperator : .additionOperator
        }
        return Array(items[..<start]) + [.trailingRun(merged(operations[..<factorIndex]), operations[factorIndex], merged(operations[(factorIndex + 1)...]))]
    }

    private static func foldingTrailingSigns(_ items: [Item]) -> [Item] {
        let isSign = { (item: Item) in if case .operation(let operation, _) = item { operation == .additionOperator || operation == .subtractionOperator } else { false } }
        var start = items.count
        while start > 0, isSign(items[start - 1]) { start -= 1 }
        guard items.count - start >= 2, start > 0, case .operation = items[start - 1] else { return items }
        let isMinus = items[start...].filter { if case .operation(.subtractionOperator, _) = $0 { true } else { false } }.count % 2 == 1
        guard case .operation(_, let token) = items[items.count - 1] else { return items }
        return Array(items[..<start]) + [.operation(isMinus ? .subtractionOperator : .additionOperator, token)]
    }

    private static func foldingTightRuns(_ items: [Item]) -> [Item] {
        let tight: Set<TokenSubType> = [.multiplicationOperator, .divisionOperator, .modOperator, .powerOperator]
        let operation = { (index: Int) -> TokenSubType? in
            guard items.indices.contains(index), case .operation(let operation, _) = items[index] else { return nil }
            return operation
        }
        // Only a run of two operators or more folds.
        guard items.indices.contains(where: { operation($0) != nil && operation($0 + 1) != nil }) else { return items }
        var result: [Item] = []
        var index = 0
        while index < items.count {
            guard operation(index) != nil, index == 0 || operation(index - 1) == nil && !items[index - 1].isJunk && !items[index - 1].isGap else {
                result.append(items[index])
                index += 1
                continue
            }
            var end = index
            while let sign = operation(end), sign == .additionOperator || sign == .subtractionOperator { end += 1 }
            guard end > index else {
                result.append(items[index])
                index += 1
                continue
            }
            let isMinus = items[index..<end].filter { if case .operation(.subtractionOperator, _) = $0 { true } else { false } }.count % 2 == 1
            var runEnd = end
            while let next = operation(runEnd), tight.contains(next) { runEnd += 1 }
            let beforeOperand = runEnd < items.count && items[runEnd].isOperand
            if index == 0, isMinus, end - index >= 2, runEnd - end == 1, operation(end) == .powerOperator, beforeOperand,
               let minus = items[index..<end].last(where: { if case .operation(.subtractionOperator, _) = $0 { true } else { false } }) {
                result.append(minus)
            } else {
                result += items[index..<end]
            }
            guard isMinus, runEnd - end >= 2 else {
                index = end
                continue
            }
            if operation(end) == .powerOperator {
                if !beforeOperand { result += items[end..<runEnd] }
            } else if operation(runEnd - 1) == .powerOperator && beforeOperand {
                result.append(items[runEnd - 1])
            } else if runEnd == items.count {
                result.removeLast(end - index)
                result.append(.negation)
            }
            index = runEnd
        }
        return result
    }

    /// A leading `/` in a bracket or declaration value is a BadDivision only when nothing operates after its operand:
    /// `(/ 5)` and `(/ + 1)` are the error, `(/ 5 + 1)` = 6.
    private static func leadingResult(_ operation: TokenSubType, nested: Bool) -> EvaluationResult {
        guard nested else { return .error(.SilentError) }
        switch operation {
        case .divisionOperator: return .error(.BadDivision)
        default: return .error(.SilentError)
        }
    }

    private static let separators: TokenTypes = [.wordComment, .grammarArticleWord, .colon, .semicolon, .bracket, .hash, .dot]
    /// Valueless tokens an operator can follow without voiding the line (`a * 5` is a leading operator, `: * 5` is none).
    static let transparent: TokenTypes = [
        .wordComment, .bracket, .label, .labelExpression, .trailingComment, .bracketComment, .legacyQuotationComment, .hashtag,
        .grammarArticleWord, .grammarPossessiveWord, .prepositionWord, .comma, .dot, .questionMark, .dateQualifier, .numberCluster,
    ]

    private func items(_ tokens: [Token], nested: Bool = false) -> [Item] {
        let tokens = tokens.splicing { _, token in token.evaluatesPieces ? token.children : nil }.filter { !$0.isWhitespace }
        var items: [Item] = []
        items.reserveCapacity(tokens.count)
        var afterWord = false
        var skipped = 0
        let mixedFractions = Self.mixedFractionStarts(tokens)
        // A word or a stray bracket between `*`, `/` or `mod` and a sign (`9.5 * hello - (4.5)` = -14).
        var hasGap = false
        var gapCount = 0
        var emptyRun: (start: Int, end: Int)?
        // The last token that is no word, and the last that is no word or operator.
        lazy var lastPastWords = tokens.lastIndex { !$0.isWhitespace && ![.wordComment, .unidentified].contains($0.type) } ?? -1
        lazy var lastPastOperators = tokens.lastIndex { !$0.isWhitespace && ![.wordComment, .unidentified, .operator].contains($0.type) } ?? -1
        lazy var lastRounding = Self.lastRounding(tokens)
        for (index, token) in tokens.enumerated() {
            let isBeforeBracket = index + 1 < tokens.count && tokens[index + 1].type == .subexpression
            let unitAfterAmount = Self.unitAfterAmount(token, items)
            let castsBracket = unitAfterAmount != nil && isBeforeBracket && isValuedBracket(tokens, index + 1)
            let isRepeatedUnit = !castsBracket && unitAfterAmount.map { Self.isRepeated($0, items.last) } == true
            defer { afterWord = Self.separators.contains(token.type) || isRepeatedUnit }
            if skipped > 0 {
                skipped -= 1
                continue
            }
            if isRepeatedUnit { continue }
            if items.count != gapCount {
                hasGap = false
                gapCount = items.count
            }
            // A dot or word after a number (preserve view) makes a power on it an operation, not a plain power that a later
            // number replaces (`7. ** 2 . 3` = 49, `7 abc ** 2 3 + 1` = 4, `7 ** 2 . 3` = 3).
            if token.type == .dot || token.type == .wordComment, case .operand(var number)? = items.last, number.isPlain {
                number.isBeforeDot = true
                items[items.count - 1] = .operand(number)
            }
            if token.type == .wordComment, token.stringValue == "&", case .operand(var unit)? = items.last, unit.type == .unit {
                unit.isBeforeAndWord = true
                items[items.count - 1] = .operand(unit)
            }
            // An error variable or line reads like an empty bracket (`a = 1/0`: `36 * a - 34` = -70, `0 - a - 34` = 34); a bracket
            // holding a unit a number format left is no empty one (`5 * (kg as sci) + 1` = 6 kg).
            let isEmptyOperand = token.isEmptySubexpression && value(of: token)?.unitValue == nil || isErrorReference(token)
            // Between two powers it drops out with the value and both powers, so the exponent stands alone (`5 ^ a ^ 4` = 4,
            // `b ^ a ^ 2 - 3` = -1, `5 m ^ a ^ (4)` = 4); an error base stays an error.
            if isErrorReference(token), case .operation(.powerOperator, _) = items.last, items.count >= 2,
               case .operand(let base) = items[items.count - 2], !base.isErrorVariable, index + 2 < tokens.count,
               tokens[index + 1].is(.operator, .powerOperator), tokens[index + 2].type != .operator {
                items.removeLast(2)
                skipped = 1
                continue
            }
            if isErrorReference(token), items.count >= 2, case .operation(.powerOperator, _) = items[items.count - 1], items[items.count - 2].isOperand,
               index + 1 < tokens.count, tokens[index + 1].type == .operator && !tokens[index + 1].is(.operator, .powerOperator) || Self.isSign(tokens[index + 1]) {
                items.removeLast(2)
                items.append(.missing)
                continue
            }
            // A run of empty operands joined by operators the demotion made words reads as one (`10 - () - () - 3` = 13). A later
            // operand of a run already scanned ends where it does, so long lines stay linear.
            var runEnd = index + 1
            if isEmptyOperand {
                if let run = emptyRun, index < run.end, (index - run.start) % 2 == 0 {
                    runEnd = run.end
                } else {
                    while runEnd + 1 < tokens.count, tokens[runEnd].type == .wordComment, ["+", "-", "*", "x", "×"].contains(tokens[runEnd].stringValue),
                          tokens[runEnd + 1].isEmptySubexpression || isErrorReference(tokens[runEnd + 1]) {
                        runEnd += 2
                    }
                    emptyRun = (index, runEnd)
                }
            }
            if let operation = items.lastOperation, Self.gapOperations.contains(operation) {
                if token.type == .wordComment || token.type == .bracket { hasGap = true }
                // After `*`, `/` or `mod` and before a sign it is a gap (`9.5 * () - 4.5` = -14, `10 * () * () - 3` = -13).
                if isEmptyOperand, runEnd < tokens.count, Self.isSign(tokens[runEnd]) {
                    items.append(.gap)
                    skipped = runEnd - index - 1
                    continue
                }
            }
            // After `*` and a sign, before a sign, it is a gap and the sign signs the factor before `*`, an empty one read as 1
            // (`10 * - () - 5` = 5, `10 * - () + 5` = -5, `10 - () * - () - 3` = 8, `10 - () * + () - 3` = 6).
            if isEmptyOperand, items.count >= 3, case .operation(let sign, _) = items[items.count - 1], sign == .additionOperator || sign == .subtractionOperator,
               case .operation(.multiplicationOperator, _) = items[items.count - 2], case .operand(var factor) = items[items.count - 3],
               runEnd < tokens.count, Self.isSign(tokens[runEnd]),
               !factor.isEmptySubexpression || items.count >= 4 && { if case .operation = items[items.count - 4] { true } else { false } }() {
                if factor.isEmptySubexpression {
                    factor = Operand(result: .decimal(1), token: nil)
                    // The sign before an empty factor drops out (`10 - () * - () - 3` = `10 + () * - () - 3` = 8).
                    if items.count >= 4, case .operation(let before, let token) = items[items.count - 4], before == .subtractionOperator {
                        items[items.count - 4] = .operation(.additionOperator, token)
                    }
                }
                if sign == .subtractionOperator { factor.result = Operation.negate(factor.result, in: customization) }
                items[items.count - 3] = .operand(factor)
                items[items.count - 1] = .gap
                skipped = runEnd - index - 1
                continue
            }
            // Between two signs it is skipped like a word, so the signs merge (`10 - () - 3` = 13, `10 - () + 3` = 7,
            // `10 - () - () + 3` = 7).
            if isEmptyOperand, let operation = items.lastOperation, operation == .additionOperator || operation == .subtractionOperator,
               runEnd < tokens.count, Self.isSign(tokens[runEnd]) {
                skipped = runEnd - index - 1
                continue
            }
            // After a sign opening the line, a currency before a money amount counts for nothing (`-EUR 9 USD 5` = -$9.00).
            if token.type == .unit, items.count == 1, case .operation(let sign, _) = items[0], sign == .additionOperator || sign == .subtractionOperator,
               token.value?.unitValue?.isCurrency == true, let next = tokens[(index + 1)...].first(where: { !$0.isWhitespace }),
               next.type == .unitExpression, next.value?.unitExpressionValue?.unit.isCurrency == true {
                continue
            }
            if let unit = token.type == .unit ? token : castsBracket ? unitAfterAmount : nil, isBeforeBracket, case .unit? = value(of: unit) {
                // A unit before a bracket converts its value, which stays a bracket (`CAD (5)` = C$5, `CAD ($5)` = C$6.75,
                // `CAD (5) $3` = $15 as `(C$5) $3`). After an amount the bracket replaces it as after a word (`5 kg g (3)` = 3 g).
                let converter = Token(type: .converter, stringValue: unit.stringValue, range: unit.range, subtokens: TokenList(tokens: [unit]),
                                      metadata: TokenMetadata(converterIdentifier: .toUnit))
                let result = ConverterHandler.convert(value(of: tokens[index + 1]) ?? .none, converter, in: customization)
                items.append(.operand(Operand(result: result, token: tokens[index + 1], followsWord: afterWord || unitAfterAmount != nil)))
                skipped = 1
                continue
            }
            // A currency or other unit before a variable, glued or spaced, converts its value the same way (`x = 1.5`: `$x` = $1.50,
            // `USD x`, `$-x` = -$1.50, `kg x` = 1.5 kg; `x = €2`: `$x` = $2.22; `x = 2 days`: `kg x` = Error: incompatible units).
            // Before `%` only money keeps a variable holding a number (`$x%` = $1.50; `kg x%` = 1.5%), and one holding anything
            // else voids the line (`x = $2`: `kg x%`, `$x%` are none; `x = 50%`: `$x%` is none) unless a value follows.
            // A currency before a number variable comes as one amount token from the parser.
            // A signed one wraps the amount (`-$x`): its parts are the sign and the amount's.
            let amountParts = token.type != .unitExpression ? [] : token.children.flatMap { $0.type == .unitExpression && $0.children.contains { $0.type == .variable } ? $0.children : [$0] }
            if amountParts.contains(where: { $0.type == .variable }),
               let (added, used) = unitVariable(amountParts, rest: tokens[(index + 1)...], afterWord: afterWord) {
                items += added
                skipped = used
                continue
            }
            var named = index + 1 < tokens.count && tokens[index + 1].isWhitespace ? index + 2 : index + 1
            if named + 1 < tokens.count, tokens[named].is(.operator, .subtractionOperator), tokens[named + 1].type == .variable { named += 1 }
            if token.type == .unit, named < tokens.count, tokens[named].type == .variable,
               let (added, used) = unitVariable(Array(tokens[index...named]), rest: tokens[(named + 1)...], afterWord: afterWord) {
                items += added
                skipped = named - index + used
                continue
            }
            // Right before a rounding, a count word or a bracket that ends in one rounds 0, and what precedes is dropped
            // (`5 * twice to nearest -1` = -1, `(5 + twice) to nearest -1` = -1, `twice to nearest -1 + 5` = 4).
            if Self.isCountBeforeRounding(tokens, index) {
                items = [.operand(Operand(result: .decimal(0), token: token.type == .subexpression ? nil : token))]
                continue
            }
            // Further before it a count word is an error, which rounds as 0 for a positive step (`twice + 5 to nearest 10` = 0,
            // `twice + 5 to nearest -1` is none).
            if Self.isRoundedCount(tokens, index, lastRounding: lastRounding) {
                items.append(.operand(Operand(result: .error(.SilentError), token: token.type == .subexpression ? nil : token, followsWord: afterWord)))
                continue
            }
            if Self.isSignedWholeBeforePower(tokens, index) { continue }
            if mixedFractions.contains(index) {
                let fraction = Operation.binary(.divisionOperator, value(of: tokens[index + 1]) ?? .none, value(of: tokens[index + 3]) ?? .none, in: customization)
                let result = Operation.binary(.additionOperator, value(of: token) ?? .none, fraction, in: customization)
                items.append(.operand(Operand(result: result, token: token, followsWord: afterWord, isMixedFraction: true)))
                skipped = 3
                continue
            }
            if index > 0, Demotion.isSignBeforeGluedFactor(tokens, index - 1) { continue }
            switch token.type {
            case .operator where token.subType == .divisionOperator && Self.isBetweenWords(tokens, index) && !items.contains(where: \.isOperand): continue
            case .operator where Self.endsWithDate(items) && Self.isValueAcrossWord(tokens, index, afterWord: afterWord, before: items.dropLast().last, isAfterDate: Self.endsWithDate(items, dropping: 2)):
                // A written date passes over before an operator with a word on either side and a number (`5pm - foo 5` = -5, `(12:30 foo - 4) * 2`
                // = -8, `5pm / foo 5` = 5). A sign joins the operator before the date (`1 + 5pm - foo 5` = -4, `1 - Monday - foo 5` = 6);
                // before `*`, `/` or `mod` that one adds (`1 + 5pm * foo 5` = 6, `1 - Monday / foo 5` = 6).
                items.removeLast()
                let isSign = Self.signs.contains(token.subType)
                if isSign, case .operation(let before, _)? = items.last, [.multiplicationOperator, .divisionOperator].contains(before) {
                    items += [.gap, .operation(token.subType, token)]
                } else if case .operation(let before, _)? = items.last {
                    let subtracts = isSign && (before == .subtractionOperator) != (token.subType == .subtractionOperator)
                    items[items.count - 1] = .operation(subtracts ? .subtractionOperator : .additionOperator, token)
                } else if isSign { items.append(.operation(token.subType, token)) }
            case .operator:
                // A date between an amount and an operator after a word, or one a date cannot take, passes over like a word
                // (`$1 today abc - 5` = -$4, `$1 today * 2` = $2, `5 kg today mod 3` = 2 kg, `$1 in 2027 - 5%` = $0.95; `$1 today - 5` is a date).
                // So does one before an operator with no operand after it (`5 3pm -` = 5, `5 3pm to Q1` = 5 with Q1 a word).
                let endsBare = index >= lastPastWords
                let isDateless = afterWord || endsBare || [.multiplicationOperator, .divisionOperator, .modOperator, .powerOperator].contains(token.subType)
                    || tokens.indices.contains(index + 1) && tokens[index + 1].type == .percentage
                // After a duration a scaled date voids the line (`5 days 3pm * 2`, `5 hours 3pm / Q1` are none).
                if Self.isDateAfterValue(items), [.multiplicationOperator, .divisionOperator].contains(token.subType), case .operand(let value) = items[items.count - 2],
                   let unit = value.result.unitExpressionValue?.unit.identifier, unit.unitType == .duration {
                    items.append(.voidLine)
                    continue
                }
                // An ordinal of its own is no value to pass the date over for when no operand follows (`2nd friday -` and
                // `2nd friday // c` = Friday; `2nd friday * 2` = 4, `5 + 2nd today -` = 7).
                let hasNoOperandAfter = index >= lastPastOperators
                if isDateless, Self.isDateAfterValue(items), !(hasNoOperandAfter && Self.isLoneOrdinalBeforeDate(items)) { items.removeLast() }
                if Self.isSuffixedDateBeforeNumber(items, tokens, index) { items.removeLast() }
                if hasGap, token.subType == .additionOperator || token.subType == .subtractionOperator { items.append(.gap) }
                items.append(.operation(token.subType, token))
            case .functionName where Demotion.isRootBeforeUnpairedBracket(tokens, index): items.append(.operation(.squareRootSymbol, token))
            case .converter: items.append(.converter(token))
            case .percentageSymbol where Self.isPlainPowerOfBracket(items):
                items.append(.powerPercent)
            // A division by an amount its unit ends, or a mixed fraction before a word, takes no percent sign: the clause drops
            // out (`6/2 kg %` is none, `6/2 kg % 2` = 2, `1 1/2kg % 2` = 2, `5 abc 1 1/2 abc %` = 5), and after an operator the
            // sign is skipped, voiding an operator after it (`5 + 6/2 kg %` = 8 kg, `5 + 6/2 kg % 2` = 8 kg, `5 + 6/2 kg % * 2`
            // and `5 + 1 1/2 abc % * 2` are none).
            case .percentageSymbol where Self.unpercentableStart(items, afterWord: afterWord) != nil:
                guard let start = Self.unpercentableStart(items, afterWord: afterWord) else { continue }
                if start > 0, case .operation = items[start - 1] {
                    let isBeforeOperator = index + 1 < tokens.count && tokens[index + 1].type == .operator
                    items.append(isBeforeOperator ? .voidLine : .junk)
                    continue
                }
                items.removeSubrange(start...)
                items.append(.junk)
            // After an operation a quotient and a word pass a percent sign over (`5 + 6/2 abc % * 2` = 11; `6/2 abc % * 2` is none).
            case .percentageSymbol where afterWord && Self.isDividing(items) && items.count > 3 && { if case .operation = items[items.count - 4] { true } else { false } }():
                continue
            // Not after an unpaired `)` (`4 / 3) %` = 1.33) or a word (`1/2 abc %` = 0.5).
            case .percentageSymbol where index > 0 && tokens[index - 1].range.upperBound < token.range.location && !tokens[index - 1].is(.bracket, .closeBracket)
                && !afterWord && Self.isDividing(items):
                items.append(.converter(Self.asPercentage(token)))
            case .percentageSymbol where index > 0 && tokens[index - 1].type == .number && index + 1 < tokens.count && [.number, .subexpression, .variable].contains(tokens[index + 1].type):
                // Left bare by the parser between two numbers because the line has a percentage (`1% + 5 % - 5` = 501%).
                items.append(.junk)
            case .percentage where token.children.contains(where: \.isWhitespace) && Self.isDividing(items + [.junk]):
                guard let number = token.children.first, let value = value(of: number)?.decimalValue.map(EvaluationResult.decimal) else { continue }
                items += [.operand(Operand(result: value, token: number)), .converter(Self.asPercentage(token))]
            // Between an amount and another or a bracket it keeps them apart (`5 km % 3 km` = 3 km, `2 km 5 km % 3 km` = 7 km, `5 km % (3)` = 3).
            case .percentageSymbol where Self.endsWithAmount(items) && tokens[(index + 1)...].first(where: { !Self.transparent.contains($0.type) && !$0.isWhitespace })
                .map({ $0.type == .unitExpression || $0.type == .subexpression && ![nil, EvaluationResult.none].contains(value(of: $0)) }) == true:
                items.append(.junk)
            case .percentageSymbol:
                // A percent sign that makes no percentage voids an operator after it (`true % +`, `abc % *` are none).
                let isBeforeOperator = index + 1 < tokens.count && tokens[index + 1].type == .operator
                // After a word function it voids the function (`10 off $20%` and `half of 3 apples%` are none, `5 + 10 off $20%` = 7.5).
                if case .operand(let operand) = items.last, operand.type == .wordFunction {
                    items.append(.junk)
                    continue
                }
                // An operand that makes no percentage voids an operator before it (`97 + abc%`, `97 * (abc)%` are none).
                let isAfterValueless = afterWord || index > 0 && tokens[index - 1].type == .hashtag
                    || items.last.map({ if case .operand(let operand) = $0 { operand.result == .none } else { false } }) == true
                if Self.isOperationOperand(items), isAfterValueless {
                    items.append(.voidLine)
                    continue
                }
                guard !afterWord else {
                    if isBeforeOperator { items.append(.junk) }
                    continue
                }
                guard case .operand(var operand) = items.last, operand.type != .functionExpression else {
                    items.append(.junk)
                    continue
                }
                // A bracket holding a fraction is a percentage of its value (`(3/4 as fraction)%` = 0.75%); a fraction token
                // makes none (preserve view: `1 3/5%` = 1.6).
                let percent: Decimal? = switch operand.result {
                case .decimal(let value) where operand.type != .fraction: value
                case .fraction(let fraction) where operand.type == .subexpression: fraction.decimalValue
                // A bracket's unit drops (`($5)%` = 5%, `(5 km)%` = 5%).
                case .unitExpression(let expression) where operand.type == .subexpression: expression.value
                // So does a variable's (`x = 5 kg`: `x %` = 5%, `x % 3` = 3), and one holding a percentage keeps it (`x = 50%`: `x % + 3` = 350%).
                case .unitExpression(let expression) where operand.type == .variable: expression.value
                case .percentage(let percentage) where operand.type == .variable: percentage.decimalValue * 100
                case .error(.Infinity): Decimal.nan
                default: nil
                }
                operand.hasPercentSign = true
                guard let value = percent else {
                    items[items.count - 1] = .operand(operand)
                    // A converter after it is void too (`€50 % to %`, `5 kg % in g` are none).
                    if isBeforeOperator || index + 1 < tokens.count && tokens[index + 1].type == .converter { items.append(.junk) }
                    continue
                }
                operand.result = .percentage(Percentage(decimalValue: value / 100))
                operand.isBracketPercentage = operand.type == .subexpression
                // A variable made a percentage juxtaposes like a percentage (`a = 4`: `5 a%` = 4%, not 5 × 4%).
                if operand.type == .variable { operand.token = operand.token?.retyped(.percentage) }
                items[items.count - 1] = .operand(operand)
            default:
                if token.type == .number, Self.isAfterJoinedWordFunction(items) { continue }
                if let pending = deferredValue(of: token) {
                    items.append(.operand(Operand(deferred: pending, token: token, followsWord: afterWord,
                                                  followsOpenBracket: index > 0 && tokens[index - 1].is(.bracket, .openBracket), bindsDivision: Self.bindsDivision(tokens, index))))
                    continue
                }
                guard var result = value(of: token) else {
                    // A converter symbol ending the line leaves the call before it the answer (preserve view: `(5) as` = 5).
                    let isTrailingSymbol = token.type == .converterSymbol && index == tokens.count - 1
                    // A placeholder after a converter is passed over (es `5.123456 redondeado al __ordinal_number más cercano` = 5,
                    // `5.123456 rounded __ordinal_number + 1` = 6).
                    let isAfterConverter = token.type == .customInternal && { if case .converter? = items.last { true } else { false } }()
                    if !Self.transparent.contains(token.type) && !isTrailingSymbol && !isAfterConverter { items.append(.junk) }
                    continue
                }
                if nested, keepsRatios, let ratio = Self.literalRatio(token, result) { result = ratio }
                // A variable holding a number and the unit after it are one amount, so a number before it gives way as it does
                // to an amount (`x = 2`: `2 x kg` = 2 kg like `2 23 kg` = 23 kg, `1 + 2 x kg` = 3, `x x kg` = 4 kg).
                if token.type == .variable, Self.isPlainDecimal(result), Self.isUnitAfter(tokens, index),
                   case .operand(let number)? = items.last, number.type == .number || number.type == .numberWord {
                    let amount = ConverterHandler.convert(result, tokens[index + 1], in: customization)
                    items.append(.operand(Operand(result: amount, token: token.retyped(.unitExpression), followsWord: afterWord)))
                    skipped = 1
                    continue
                }
                if token.type == .variable, case .unit(let unit) = result {
                    // A variable holding a unit makes an amount with a number beside it as `UnitVariableAmount` decides
                    // (`x = EUR`: `5 x` = `x 5` = €5) and is otherwise nothing, also to an operator (`x * 5` = 5).
                    if case .operand(let number)? = items.last, number.isPlain, let value = number.result.decimalValue,
                       let amount = UnitVariableAmount.first(unit, value, number: .before) {
                        items[items.count - 1] = .operand(Operand(result: amount, token: number.token))
                        continue
                    }
                    if index + 1 < tokens.count, tokens[index + 1].type == .number, let value = self.value(of: tokens[index + 1])?.decimalValue,
                       let amount = UnitVariableAmount.first(unit, value, number: .after) {
                        items.append(.operand(Operand(result: amount, token: tokens[index + 1], followsWord: afterWord)))
                        skipped = 1
                        continue
                    }
                    // After a value it is passed over like a word (`x = km`: `5% x` = 5%, `5% x + 1` = 105%).
                    if case .operand? = items.last { continue }
                    result = .none
                }
                // A sheet reference to a line without a result is void, but leading a clause before a minus and a number it drops out and
                // the minus signs the number or a percentage's word function (`// c`, then `↑ - 1` = -1, `↑ - 5%` = -5%, `↑ - 5% of 20` =
                // -1, while `↑ - half of 4`, `↑ - 5% off 20`, `↑ + 1`, `↑ - $5`, `↑ - (2)` and `↑ - -1` are none).
                if token.type == .variable, result == .error(.Other), items.isEmpty {
                    let next = Array(tokens[(index + 1)...].lazy.filter { !$0.isWhitespace }.prefix(2))
                    if next.count == 2, next[0].is(.operator, .subtractionOperator), next[1].type == .wordFunction,
                       next[1].functionIdentifier == .percentOf, next[1].children.first(where: { !$0.isWhitespace })?.type == .percentage { continue }
                    if next.count == 2, next[0].is(.operator, .subtractionOperator), Self.isUnsignedNumber(next[1]) {
                        // A percentage stays one, signed (`↑ - 5%` = -5%, not -0.05).
                        guard next[1].type == .percentage, let percentage = value(of: next[1]) else { continue }
                        items.append(.operand(Operand(result: Operation.negate(percentage, in: customization), token: next[1])))
                        skipped = 2
                        continue
                    }
                }
                if token.type == .variable, Self.isErrorValue(result) {
                    items.append(.operand(Operand(result: .none, token: token, followsWord: afterWord, isErrorVariable: true)))
                    continue
                }
                let sign = Self.mergedSign(token)
                let isExponent = if case .operation(.powerOperator, _)? = items.last { true } else { false }
                let isPowerBase = token.type == .number && index + 2 < tokens.count && tokens[index + 1].is(.operator, .powerOperator) && (isExponent || tokens[index + 2].type == .number)
                // After an unpaired `)` a signed number starts a clause of its own (`3) - 3` = -3, `1 + 2) - 3` = 3), and
                // after an unpaired `(` a negative one (`2 (-3` = -3, `2 (+3` = 5).
                let isNegativeAfterOpen = sign == .subtractionOperator && index > 0 && tokens[index - 1].is(.bracket, .openBracket)
                if sign != nil, afterWord || token.type == .percentage, Self.isDateAfterValue(items) { items.removeLast() }
                if sign != nil, token.type == .number, Self.isSuffixedDate(items, tokens, index) { items.removeLast() }
                // After a converter of a percentage the number keeps its sign (`50% as decimal -3` = 0.5; `5% + 5 kg as g -3` = 5,247 g).
                let isSignedAfterConverter = sign != nil && { if case .converter? = items.last { true } else { false } }()
                    && items.dropLast().last(where: { !$0.isGap }).map { if case .operand(let operand) = $0 { operand.type == .percentage } else { false } } == true
                // Across a word a signed number or percentage keeps its sign after a date (`(Monday to -4) * 2` = -8, `5pm foo -4%` = -4%).
                let isSignedAfterDateWord = sign != nil && afterWord && [.number, .percentage].contains(token.type) && Self.endsWithDate(items)
                // So does one after a bare unit (`5 * kg in -4` = 5 kg, `foo kg km in -4%` = -4%; `5 kg in -4` = 1 kg).
                let isSignedAfterUnit = sign != nil && afterWord && [.number, .percentage].contains(token.type) && { if case .operand(let last)? = items.last { last.type == .unit } else { false } }()
                // A date span before a signed number or percentage across a word drops out (`Q1 in -4` = -4, `Q1 foo -4%` = -4%); after an
                // unknown word the parser split a number's sign off (`Q1 foo -4 %` is Q1 less 4%). A day range of a sheet drops out
                // beside one too (`twelve-fourteen-3` = -3).
                let isAfterDaySpan = sign != nil && tokens[..<index].last { !$0.isWhitespace }.map(ParseContext.isDaySpan) == true
                if sign != nil, afterWord || isAfterDaySpan, [.number, .percentage].contains(token.type), Self.endsWithDatespan(items) { items.removeLast() }
                if let sign, Self.endsValue(items), tokens[index - 1].type != .percentageSymbol, !tokens[index - 1].is(.bracket, .closeBracket), !isNegativeAfterOpen,
                   !isSignedAfterConverter, !isSignedAfterDateWord, !isSignedAfterUnit {
                    items += [.operation(sign, nil), .operand(Operand(result: sign == .subtractionOperator ? Operation.negate(result, in: customization) : result, token: token))]
                } else if sign == .subtractionOperator, isPowerBase {
                    // A date before it across a word drops out (`(tue to - 3^2)` = -9).
                    if isSignedAfterDateWord { items.removeLast() }
                    items += [.operation(.subtractionOperator, nil), .operand(Operand(result: Operation.negate(result, in: customization), token: token, isNegatedPowerBase: true))]
                } else {
                    let isRadix = sign != nil && [.hex, .binary, .octal].contains(OperandKind(result))
                    items.append(.operand(Operand(result: isRadix ? result.decimalValue.map(EvaluationResult.decimal) ?? result : result, token: token, followsWord: afterWord,
                                                  followsOpenBracket: index > 0 && tokens[index - 1].is(.bracket, .openBracket), bindsDivision: Self.bindsDivision(tokens, index))))
                }
            }
        }
        return Self.markingPlainPowers(Self.droppingAfterDottedPowers(items))
    }

    /// A plain fraction in a bracket keeps its ratio (preserve view: `(4/2)` = 4/2, `1 + (1/2)` = 1 ½); at the top of
    /// the line it is a decimal (`1/2` = 0.5), and so is a mixed fraction (`(3 1/4)` = 3.25).
    private static func literalRatio(_ token: Token, _ result: EvaluationResult) -> EvaluationResult? {
        guard token.type == .fraction, !token.children.contains(where: \.isWhitespace), case .decimal(let value) = result,
              let denominator = token.children.last.flatMap(TokenEvaluator.numberValue)?.decimalValue, denominator.isInteger,
              let preferred = Int(denominator.description), preferred > 0 else { return nil }
        return .fraction(Fraction(decimalValue: value, preferredDenominator: preferred, style: .literalRatio))
    }

    /// A `/` between a number, bracket or variable and a number-first amount binds tighter (`10 / 2 km` = 5 km, `x / 2 km`);
    /// after a sign any amount binds (`10 / + $2` = $5.00); `÷`, `per`, functions and rates do not (`10 ÷ 2 km` = 5/km,
    /// `sqrt(100) / +2 km` = 5/km).
    /// Currency amounts follow the same rule (`4 / 2 GBP` = £2.00; `$5/GBP / 2 GBP` = 2/£, `10 ÷ 2 USD` = 5/$), binding through
    /// CurrencyArithmetic.
    private static func bindsDivision(_ tokens: [Token], _ index: Int) -> Bool {
        guard tokens[index].type == .unitExpression, tokens[index].value?.unitExpressionValue != nil else { return false }
        var slash = index - 1
        var isSigned = false
        while slash >= 0, tokens[slash].isWhitespace || tokens[slash].is(.operator, .additionOperator) || tokens[slash].is(.operator, .subtractionOperator) {
            isSigned = isSigned || !tokens[slash].isWhitespace
            slash -= 1
        }
        guard isSigned || tokens[index].children.first?.type == .number else { return false }
        guard slash >= 1, tokens[slash].is(.operator, .divisionOperator), tokens[slash].stringValue == "/",
              let before = tokens[..<slash].last(where: { !$0.isWhitespace }) else { return false }
        return [.number, .subexpression, .variable].contains(before.type)
    }

    /// `a ^ b` with a plain number base and a number or bracket exponent acts like a function call: it is not an
    /// operator clause and it multiplies with adjacent numbers (`5^2 3` = 75, `5^2 true` = true, `(5)^2 true` = 25).
    /// After an operation a dotted base's power swallows a value juxtaposed after its exponent (`10 - 7. ** 2 . 3 + 1` = -38,
    /// `10 * 7. ** 2 3 + 1` = 491, while `7. ** 2 3 + 1` = 4 and after a power `2 ^ 7. ** 2 3 + 1` = 4).
    private static func droppingAfterDottedPowers(_ items: [Item]) -> [Item] {
        var items = items
        var index = 2
        while index + 2 < items.count {
            if case .operation(.powerOperator, _) = items[index], case .operand(let base) = items[index - 1], base.isBeforeDot, case .operation(let before, _) = items[index - 2], before != .powerOperator,
               case .operand = items[index + 1], case .operand(let next) = items[index + 2], [.number, .unitExpression].contains(next.type) {
                items.remove(at: index + 2)
            }
            index += 1
        }
        return items
    }

    private static func markingPlainPowers(_ items: [Item]) -> [Item] {
        var items = items
        for index in items.indices.dropFirst().dropLast() {
            guard case .operation(.powerOperator, _) = items[index], case .operand(var base) = items[index - 1], base.isPlain, !base.isBeforeDot,
                  case .operand(var exponent) = items[index + 1], exponent.isPlain || exponent.type == .subexpression || exponent.type == .variable else { continue }
            // A negated base still multiplies onward (`-2²3` = -12, `-2^-2 3` = -0.75).
            if index >= 2, case .operation(_, nil) = items[index - 2], !base.isNegatedPowerBase { continue }
            base.isPlainPowerBase = true
            exponent.isPlainPowerExponent = true
            items[index - 1] = .operand(base)
            items[index + 1] = .operand(exponent)
        }
        return items
    }

    /// A percent sign after a power of a plain number to a bracket takes the whole power: `2 ^ (3) %` = 8%,
    /// `1 + 2 ^ (3) %` = 1.08, while `(2) ^ (3) %` = `(2) ^ 3%`.
    private static func isPlainPowerOfBracket(_ items: [Item]) -> Bool {
        guard items.count >= 3, case .operand(let exponent) = items[items.count - 1], exponent.type == .subexpression,
              case .operation(.powerOperator, _) = items[items.count - 2], case .operand(let base) = items[items.count - 3] else { return false }
        return base.isPlain
    }

    /// Whether the items end with a date right after a value that is no date or span.
    /// A date with a word glued after it (ko `today는`, `3pm에`) passes over before a sign and a plain number (`today는 + 1` = 1,
    /// `today는 - 1` = -1), not before an amount (`today는 + 1 day` is March 19), nor an ISO date (`<iso>to2026-03-02` is none).
    private static func isSuffixedDateBeforeNumber(_ items: [Item], _ tokens: [Token], _ index: Int) -> Bool {
        guard tokens[index].subType == .additionOperator || tokens[index].subType == .subtractionOperator,
              let next = tokens[(index + 1)...].first(where: { !$0.isWhitespace }) else { return false }
        return next.type == .number && isSuffixedDate(items, tokens, index)
    }

    private static func isSuffixedDate(_ items: [Item], _ tokens: [Token], _ index: Int) -> Bool {
        guard case .operand(let date)? = items.last, case .date = date.result, let stamp = date.token,
              let word = tokens[..<index].last(where: { !$0.isWhitespace }) else { return false }
        return word.type == .wordComment && word.range.location == stamp.range.upperBound
    }

    private static let signs: Set<TokenSubType> = [.additionOperator, .subtractionOperator]

    /// Whether a number follows the operator at `index` after a date with a word on either side of the operator. After an operator before
    /// the date `*`, `/` and `mod` count too, as does any value (`1 + today foo / 5` = 6, `$1 + Christmas * foo 5%` = $1.05); a leading
    /// date takes `/` with the word after it (`5pm / foo 5` = 5; `5pm foo / 5` is an error).
    private static func isValueAcrossWord(_ tokens: [Token], _ index: Int, afterWord: Bool, before: Item?, isAfterDate: Bool) -> Bool {
        let isSign = signs.contains(tokens[index].subType)
        let afterOperator = before?.isOperationOrConverter == true
        // The second of two dates belongs to the pair (`foldingDatePairs`).
        if isSign || afterOperator, case .operation(let sign, _)? = before, signs.contains(sign), isAfterDate { return false }
        guard isSign || tokens[index].subType == .divisionOperator && (before == nil || afterOperator) || afterOperator && [.multiplicationOperator, .modOperator].contains(tokens[index].subType) else { return false }
        var value = index + 1
        while tokens.indices.contains(value), separators.contains(tokens[value].type) && tokens[value].type != .bracket { value += 1 }
        let isApart = value > index + 1 && tokens[(index + 1)..<value].contains { !$0.isWhitespace }
        guard tokens.indices.contains(value), isApart || afterWord && (isSign || afterOperator) else { return false }
        guard afterOperator || !isSign, tokens[value].type != .number else { return tokens[value].type == .number }
        // A duration goes with the date (`(1 + today * foo 5 days)` = 1).
        return [.unitExpression, .percentage, .subexpression, .wordFunction, .functionName].contains(tokens[value].type)
            && tokens[value].value?.unitExpressionValue?.unit.identifier.unitType != .duration
    }

    private static func endsWithAmount(_ items: [Item]) -> Bool {
        if case .operand(let last)? = items.last { last.type == .unitExpression } else { false }
    }

    /// Whether the items end with a written date (`5pm`, `Monday`; not `2 days ago`, nor one with a dashed or slashed date, which
    /// the raw view reads as its arithmetic: `2025-03-03 foo + 1` = 2,020, `2025-03-03 5pm - foo 4` is none).
    private static func endsWithDate(_ items: [Item], dropping count: Int = 0) -> Bool {
        guard items.count > count, case .operand(let last) = items[items.count - 1 - count], let token = last.token else { return false }
        return last.type == .datestamp && OperandKind(last.result) == .date && !token.children.contains { $0.type == .operator }
    }

    private static func endsWithDatespan(_ items: [Item]) -> Bool {
        guard case .operand(let last)? = items.last else { return false }
        return OperandKind(last.result) == .datespan
    }

    /// A lap time or frametime after another value takes no date a sign adds: it is the answer, and a converter, unit or `to` after the date gives
    /// none (`5 10:00:00 + 5pm` = 10:00:00, `1 t 10:00:00 + 5pm in hours` is none). Another sign after the date restores the sum
    /// (`1 t 10:00:00 + 5pm + 1 hour` = 28:00:00), and a lap time that leads or follows a date, duration or boolean adds as usual
    /// (`10:00:00 + 5pm` = 27:00:00, `2 hours + 10:00:00 + 5pm` = 29:00:00). A product keeps its factor (`5 * 10:00:00 + 5pm` = 50:00:00).
    private static func keepingLaptimeBeforeDate(_ items: [Item]) -> [Item] {
        guard let index = items.indices.dropFirst().dropLast(2).first(where: { index in
            guard case .operation(let sign, _) = items[index + 1], signs.contains(sign), case .operand(let laptime) = items[index],
                  laptime.type == .laptime || laptime.type == .frametime, case .operand(let date) = items[index + 2] else { return false }
            return date.type == .datestamp && OperandKind(date.result) == .date
        }), !items[..<index].contains(where: { if case .converter = $0 { true } else { false } }),
            case .operand(let value)? = items[..<index].last(where: \.isOperand), value.result.unitExpressionValue?.unit.identifier.unitType != .duration,
            [.decimal, .percentage, .currency, .unitExpression].contains(OperandKind(value.result)) else { return items }
        let isProduct = if case .operation(.multiplicationOperator, _) = items[index - 1] { true } else { false }
        switch items.dropFirst(index + 3).first {
        case .operation(let next, _)? where signs.contains(next): return items
        case .converter?, .operation(.reverseSubtractionOperator, _)?: return [.voidLine]
        case .operand(let unit)? where unit.type == .unit: return [.voidLine]
        default: return isProduct ? Array(items[...index]) : [items[index]]
        }
    }

    /// In a bracket or declaration a date less a percentage alone is the percentage without its sign (`(5pm - 4%) * 2` = 0.08,
    /// `x = 5pm - 4%` = 4%), across a word too unless the date is a relative day (`(5pm to -4%)` = 4%, `(today to -4%)` = -4%);
    /// a preserved `to` or `in` keeps them apart.
    private func percentageAfterDate(_ items: [Item], _ tokens: [Token]) -> [Item] {
        let parts = items.filter { !$0.isGap && !$0.isJunk }
        guard case .operand(let date)? = parts.first, OperandKind(date.result) == .date, case .operand(var value)? = parts.last,
              case .percentage(let percentage) = value.result else { return items }
        if parts.count == 3, case .operation(.subtractionOperator, _) = parts[1] { return [.operand(value)] }
        let relative: Set<Datestamp.DatestampType> = [.today, .tomorrow, .yesterday, .now]
        guard parts.count == 2, percentage.decimalValue < 0, let type = date.result.datestampValue?.type, !relative.contains(type),
              !tokens.contains(where: { $0.type == .converterSymbol }) else { return items }
        value.result = Operation.negate(value.result, in: customization)
        return [.operand(value)]
    }

    /// Two written dates with a sign between them and more in the line fold before any other operator (`Monday - Friday * 2` = 8 days,
    /// `2 + Monday - Friday` = 6 days), and of three the last two (`Christmas - tomorrow - today` = December 24). A `-` right after the
    /// interval drops it for anything but a duration (`Monday - Friday - 2` = 2, `1 + Monday - Friday - 2` = -1; `Monday - Friday
    /// foo - 2` = 2 days). A sum keeps its second date for a number a sign adds (`today + yesterday - 2` = March 15) and drops out
    /// before any other value but a duration (`today + yesterday * 2` = 2, `5 kg today + yesterday * 2` = 7 kg; `today + yesterday ^ 2`
    /// is none). In a bracket the difference drops out as the sum does (`(now - now * 2)` = 2, `(Monday - Friday + 2)` = 2;
    /// `(Monday - Friday + 2 days)` = 6 days).
    private func foldingDatePairs(_ items: [Item], nested: Bool) -> [Item] {
        let isBeside = { (sign: Token?, date: Token) in (sign?.range.location).map { $0 <= date.range.upperBound + 1 } ?? true }
        guard items.count > 3, let index = items.indices.dropLast(2).first(where: { start in
            guard case .operation(let sign, _) = items[start + 1], Self.signs.contains(sign) else { return false }
            return Self.endsWithDate([items[start]]) && Self.endsWithDate([items[start + 2]])
        }), case .operand(let first) = items[index], case .operation(let sign, let signToken) = items[index + 1], case .operand(let second) = items[index + 2],
            !second.followsWord, let token = first.token, let last = second.token, isBeside(signToken, token) else { return items }
        let before = Array(items[..<index]), rest = Array(items[(index + 3)...])
        let isDuration = { (operand: Operand) in
            OperandKind(operand.result) == .timespan || operand.result.unitExpressionValue?.unit.identifier.unitType == .duration
        }
        let operand = { (items: [Item]) -> Operand? in items.lazy.compactMap { if case .operand(let operand) = $0 { operand } else { nil } }.first }
        if let shifted = operand(before.reversed()), isDuration(shifted) { return items }
        guard case .operation(let next, let nextToken)? = rest.first else {
            if sign == .subtractionOperator, !nested { return before + [interval(first, second, spanning: [token, last])] + rest }
            return before.isEmpty && rest.first?.isOperand == true && operand(rest).map(isDuration) == false ? rest : items
        }
        guard let value = operand(rest), !nested || !isDuration(value) && next != .powerOperator && !Numeric.bitwise.contains(next)
            && !(Self.signs.contains(next) && OperandKind(value.result) == .percentage) else { return items }
        if Self.signs.contains(next), OperandKind(value.result) == .date {
            guard !nested, next == .subtractionOperator, before.isEmpty, rest.count == 2, Self.endsWithDate(rest), let third = value.token else { return items }
            return Array(items[...(index + 1)]) + [interval(second, value, spanning: [last, third])]
        }
        let left = before.last?.isOperationOrConverter == true ? Array(before.dropLast()) : before
        if nested || sign == .additionOperator {
            guard !isDuration(value) else { return items }
            guard !left.isEmpty else {
                if sign == .additionOperator, Self.signs.contains(next), value.isPlain, !value.followsWord, isBeside(nextToken, last) { return Array(items[(index + 2)...]) }
                if next == .powerOperator { return [.voidLine] }
                return next == .subtractionOperator && sign == .additionOperator ? rest : Array(rest.dropFirst())
            }
            return left + (Self.tightOperators.contains(next) ? [.operation(.additionOperator, nextToken)] + rest.dropFirst() : rest)
        }
        if next == .subtractionOperator, !isDuration(value), isBeside(nextToken, last) {
            guard !before.isEmpty else { return Array(rest.dropFirst()) }
            guard case .operation(let operation, _)? = before.last, Self.signs.contains(operation) else { return before + [.gap] + rest }
            return left + rest
        }
        return before + [interval(first, second, spanning: [token, last])] + rest
    }

    private static let tightOperators: Set<TokenSubType> = [.multiplicationOperator, .divisionOperator, .modOperator, .powerOperator]

    private func interval(_ first: Operand, _ second: Operand, spanning tokens: [Token]) -> Item {
        let pair = Token(type: .subexpression, stringValue: tokens[0].stringValue, range: tokens[0].range, subtokens: TokenList(tokens: tokens))
        let result = Operation.binary(.subtractionOperator, first.result, second.result, in: customization)
        return .operand(Operand(result: result, token: pair, followsWord: first.followsWord))
    }

    private static func isDateAfterValue(_ items: [Item]) -> Bool {
        guard items.count >= 2, case .operand(let date) = items[items.count - 1], OperandKind(date.result) == .date,
              case .operand(let value) = items[items.count - 2], value.result != .none else { return false }
        return ![.date, .datespan, .timespan].contains(OperandKind(value.result))
    }

    private static func isLoneOrdinalBeforeDate(_ items: [Item]) -> Bool {
        guard case .operand(let value) = items[items.count - 2], value.type == .ordinalNumber else { return false }
        return items[..<(items.count - 2)].last { !$0.isGap }?.isOperationOrConverter != true
    }

    /// Where the clause a percent sign cannot apply to starts: a mixed fraction before a word, or a division by an amount
    /// its unit ends.
    private static func unpercentableStart(_ items: [Item], afterWord: Bool) -> Int? {
        guard case .operand(let last) = items.last else { return nil }
        if afterWord, last.isMixedFraction { return items.count - 1 }
        let isUnitLast = last.type == .unitExpression && last.token?.stringValue.last?.isNumber == false
        return isUnitLast && isDividing(items) ? items.count - 3 : nil
    }

    /// A percent sign set apart after a number divided asks for the quotient as a percentage: `6 / 3 %` = `6 / 3 as %`
    /// = 200%, `1 + 6 / 3 %` = 300%, `80K / 5% %` = 160M%, while `6 / 3%` = 200, `6 / 2 * 3 %` = 0.09 and `(10) / 20 %` = 50.
    private static func isDividing(_ items: [Item]) -> Bool {
        guard items.count >= 3, case .operation(let operation, _) = items[items.count - 2], case .operand(let dividend) = items[items.count - 3] else { return false }
        if items.count >= 5, case .operation(.powerOperator, _) = items[items.count - 4], case .operand(let base) = items[items.count - 5], base.isPlain { return false }
        // A mixed fraction is no plain dividend (`1 1/2 / 3 %` = 50, `1.5 / 3 %` = 50%).
        return (operation == .divisionOperator || operation == .rateFormingDivisionOperator) && dividend.isPlain && !dividend.isMixedFraction
    }

    private static func asPercentage(_ token: Token) -> Token {
        Token(type: .converter, stringValue: token.stringValue, range: token.range, metadata: TokenMetadata(converterIdentifier: .toPercentage))
    }

    private static let words: TokenTypes = [.wordComment, .grammarArticleWord, .grammarPossessiveWord, .prepositionWord, .unidentified]

    /// A slash between two words is skipped, not a leading operator (`hello / world + 5` = 5).
    private static func isBetweenWords(_ tokens: [Token], _ index: Int) -> Bool {
        index > 0 && index + 1 < tokens.count && words.contains(tokens[index - 1].type) && words.contains(tokens[index + 1].type)
    }

    /// `w n/m` is `w + n/m` (`3 1 / 4` = 3.25, `3 0x1/4` = 0x3), except beside a power (`2^3 1/4` = 2, `3 1/4^2` =
    /// 0.0625). Taken right to left: `3 1/4 1/2` = 3, 1 / (4 1/2).
    private static func mixedFractionStarts(_ tokens: [Token]) -> Set<Int> {
        var starts: Set<Int> = []
        var index = tokens.count - 4
        while index >= 0 {
            if isMixedFraction(tokens, at: index) {
                starts.insert(index)
                index -= 4
            } else {
                index -= 1
            }
        }
        return starts
    }

    /// A power next to it takes the whole number instead when it has a plain number on its other side: `2 ^ 1 1/2` =
    /// 2 × 1/2 and `1 1/2 ^ 2` = 1 × (1/2)², while `(2) ^ 1 1/2` = 2^1.5 and `1 1/2 ^` = 1.5. An exponent other than a
    /// number or bracket keeps the mixed fraction (`1 1/2 ^ 2x` = 2.25x, `1 1/2 ^ sqrt(16)` = 5.0625).
    private static func isMixedFraction(_ tokens: [Token], at index: Int) -> Bool {
        guard tokens[index].type == .number, tokens[index + 1].type == .number, tokens[index + 2].is(.operator, .divisionOperator),
              tokens[index + 3].type == .number else { return false }
        let isPower = { (i: Int) in tokens.indices.contains(i) && tokens[i].is(.operator, .powerOperator) }
        let isPlainBase = index >= 2 && tokens[index - 2].type == .number
        // A signed numerator is no mixed fraction (`3 x twelve - 1/2` = 35.5: the lexer merges `- 1` after a number word).
        let isSigned = mergedSign(tokens[index + 1]) != nil || tokens[index + 1].stringValue.first.map { "+-−–".contains($0) } == true
        return !tokens[index].isConstant && !tokens[index + 1].isConstant && !isSigned
            && tokens[index + 2].is(.operator, .divisionOperator) && tokens[index + 2].stringValue == "/" && tokens[index + 3].type == .number
            && !(isPower(index - 1) && isPlainBase) && !(isPower(index + 4) && tokens.indices.contains(index + 5) && [.number, .subexpression].contains(tokens[index + 5].type))
    }

    /// A whole after a leading sign, before a glued fraction under a power, drops out and leaves the sign on the fraction:
    /// `-5 1/2 ^ 2` = -(1/2²), `- 5 3/6 ^ 3` = -(3/6³), while `5 1/2 ^ 2` = 0.25, `-5 1 / 2^2` = 0.25 and `2 * -5 1/2 ^ 2` = 0.25.
    private static func isSignedWholeBeforePower(_ tokens: [Token], _ index: Int) -> Bool {
        guard index >= 1, index + 5 < tokens.count, tokens[index - 1].is(.operator, .subtractionOperator) || tokens[index - 1].is(.operator, .additionOperator),
              tokens[..<(index - 1)].allSatisfy({ $0.is(.bracket, .openBracket) }),
              tokens[index].type == .number, !tokens[index].isConstant, tokens[index + 1].type == .number, mergedSign(tokens[index + 1]) == nil,
              tokens[index + 2].is(.operator, .divisionOperator), tokens[index + 2].stringValue == "/", tokens[index + 3].type == .number,
              tokens[index + 1].range.upperBound == tokens[index + 2].range.location, tokens[index + 2].range.upperBound == tokens[index + 3].range.location,
              tokens[index + 4].is(.operator, .powerOperator) else { return false }
        return [.number, .subexpression].contains(tokens[index + 5].type)
    }

    /// A number after `number word-function` inside an operator chain is skipped, and the operator after it continues the
    /// chain (`10 + 1 half of 46 37 * 1` = 33; `10 + half of 46 37 * 1` = 37, `1 half of 46 37 * 1` = 37).
    private static func isAfterJoinedWordFunction(_ items: [Item]) -> Bool {
        let operands = items.suffix(3)
        guard operands.count == 3, case .operation = operands.first, case .operand(let number) = operands[operands.startIndex + 1],
              case .operand(let function) = operands.last else { return false }
        return number.isPlain && function.type == .wordFunction
    }

    /// Whether the items end with an operator, or an operator and a valueless operand, after a value.
    private static func isOperationOperand(_ items: [Item]) -> Bool {
        var end = items.count
        if case .operand(let operand)? = items.last, operand.result == .none { end -= 1 }
        guard end > 0, case .operation = items[end - 1] else { return false }
        return items[..<(end - 1)].contains(where: \.isOperand)
    }

    /// A signed number after a value subtracts (`6 / 3 % -10%` = 190%), except after an ordinal (`1st -3` = -3) or a
    /// bare percent sign (`(2)% -12.5%` = -12.5%).
    private static func endsValue(_ items: [Item]) -> Bool {
        switch items.last {
        case .operand(let previous): previous.type != .ordinalNumber && !previous.isBeforeAndWord
        case .converter, .gap: true
        default: false
        }
    }

    /// `parts` hold a unit and a variable, with whitespace and signs (`$ -x`, `-x$`); `rest` is what follows. The item and
    /// how many tokens of `rest` it takes. It joins as an amount, not as the variable (`5 kg $x` = $4.00, not a product),
    /// except a variable that is no number after a word, which stays apart (`y = $2`: `$50 into EUR y` = €1.80, while
    /// `$50 into EUR 3` = €48; `p = 10%`: `$50 into EUR p` = 10%). Another unit converts the variable's product with a
    /// number after it (`x = 50%`: `kg x 3` = 1.5 kg; `x = 1.5`: `lb x 3` = 4.5 lb, not 4 lb 8 oz).
    private func unitVariable(_ parts: [Token], rest: ArraySlice<Token>, afterWord: Bool) -> ([Item], Int)? {
        guard let unitToken = parts.first(where: { $0.type == .unit }), let variable = parts.first(where: { $0.type == .variable }),
              case .unit(let unit)? = value(of: unitToken) else { return nil }
        let definition = { if case .variable(let variable)? = value(of: variable) { variable.definition ?? .none } else { value(of: variable) ?? .none } }()
        let next = rest.firstIndex { !$0.isWhitespace }
        let percent = next.flatMap { rest[$0].type == .percentageSymbol ? $0 : nil }
        let used = { (end: Int) in end - rest.startIndex + 1 }
        if let percent, ![.decimal, .fraction, .scientificNotation, .binary, .octal, .hex].contains(OperandKind(definition)) {
            // A value after it answers instead (`x = $2`: `kg x% 3` = 3).
            let isLast = !rest[(percent + 1)...].contains { !$0.isWhitespace }
            return (isLast ? [.voidLine] : [], used(percent))
        }
        // A radix value is a percentage of its decimal (`x = 0x10`: `kg x%` = 16%).
        if let percent, !unit.isCurrency, [.binary, .octal, .hex].contains(OperandKind(definition)), let decimal = definition.decimalValue {
            return ([.operand(Operand(result: .percentage(Percentage(decimalValue: decimal / 100)), token: variable, followsWord: afterWord))], used(percent))
        }
        guard unit.isCurrency || percent == nil else { return nil }
        let converter = Token(type: .converter, stringValue: unitToken.stringValue, range: unitToken.range, subtokens: TokenList(tokens: [unitToken]),
                              metadata: TokenMetadata(converterIdentifier: .toUnit))
        // Money takes the share of a value after a percentage (`x = 50%`: `$x 3` = $1.50, `$x $3` = $1.50, `$x 3 kg` = 1.5 kg).
        let isShare = unit.isCurrency && OperandKind(definition) == .percentage
        let factor = next.flatMap { rest[$0].type == .number && (!unit.isCurrency || isShare) || isShare && rest[$0].type == .unitExpression ? $0 : nil }
        let held = value(of: variable) ?? .none
        let product = factor.map { Operation.binary(.multiplicationOperator, held, value(of: rest[$0]) ?? .none, in: customization) } ?? held
        let converted = factor.map { rest[$0].type == .unitExpression } == true ? product : ConverterHandler.convert(product, converter, in: customization)
        let isNegated = parts.filter { $0.is(.operator, .subtractionOperator) }.count % 2 == 1
        let result = isNegated ? Operation.negate(converted, in: customization) : converted
        let all = parts + (factor.map { Array(rest[rest.startIndex...$0]) } ?? [])
        let amount = Token(type: .unitExpression, stringValue: all.map(\.stringValue).joined(),
                           range: Token.Range(location: all[0].range.location, length: all[all.count - 1].range.upperBound - all[0].range.location),
                           subtokens: TokenList(tokens: all), metadata: TokenMetadata(value: result))
        let operand = Operand(result: result, token: afterWord && !CurrencyArithmetic.isNumber(definition) ? variable : amount, followsWord: afterWord)
        return ([.operand(operand)], factor.map(used) ?? 0)
    }

    private func isErrorReference(_ token: Token) -> Bool {
        token.type == .variable && value(of: token).map(Self.isErrorValue) == true
    }

    /// An error other than `Other`, or an overflowed number (`a = 1e1000` reads like `a = 1/0`).
    private static func isPlainDecimal(_ result: EvaluationResult) -> Bool {
        switch result {
        case .decimal: true
        case .variable(let variable): variable.definition.map(isPlainDecimal) ?? false
        default: false
        }
    }

    /// The unit of a bare-unit conversion right after an amount (`g` in `5 kg g`).
    private static func unitAfterAmount(_ token: Token, _ items: [Item]) -> Token? {
        guard token.type == .converter, token.converterIdentifier == .toUnit, case .operand(let amount)? = items.last, amount.token?.type == .unitExpression else { return nil }
        let parts = token.children.filter { !$0.isWhitespace }
        return parts.count == 1 && parts[0].type == .unit ? parts[0] : nil
    }

    /// A bracket with a value and no unit cast after it (`(3)`, not `()` or `(2) lb`).
    private func isValuedBracket(_ tokens: [Token], _ index: Int) -> Bool {
        let isCast = index + 1 < tokens.count && (tokens[index + 1].type == .unit || tokens[index + 1].converterIdentifier == .toUnit)
        return !isCast && value(of: tokens[index]).map { $0 != .none } == true
    }

    /// A bare unit after an amount in the same unit is a word (`7 kg kg 3 kg` = 10 kg, `7 kg kilograms 7 lb` = 10.18 kg,
    /// `3 g + 7 kg kg 3 kg` = 10.003 kg), not a conversion of the value so far (`7 kg + 3 g kg 3 kg` = 7.003 kg). After feet and
    /// inches that is the inches (`5 ft 6 in inches` = 5 feet 6 inches, `5 ft 6 in ft` = 5.5 feet).
    private static func isRepeated(_ unit: Token, _ last: Item?) -> Bool {
        guard case .operand(let amount)? = last, let result = amount.result.unitExpressionValue?.unit else { return false }
        let inches = amount.token?.isFeetAndInches == true ? amount.token?.children.last?.children.last?.value?.unitValue : nil
        return unit.value?.unitValue?.identifier == (inches ?? result).identifier
    }

    /// A bare unit right after the token, which the converters stage made a trailing conversion (`kg` in `2 x kg`).
    private static func isUnitAfter(_ tokens: [Token], _ index: Int) -> Bool {
        guard index + 1 < tokens.count, tokens[index + 1].range.location > tokens[index].range.upperBound, tokens[index + 1].type == .converter,
              tokens[index + 1].converterIdentifier == .toUnit else { return false }
        let parts = tokens[index + 1].children.filter { !$0.isWhitespace }
        return parts.count == 1 && parts[0].type == .unit
    }

    private static func isErrorValue(_ result: EvaluationResult) -> Bool {
        switch result {
        case .error(let error): error != .Other
        case .decimal(let decimal): decimal.isNaN
        default: false
        }
    }

    private static let gapOperations: Set<TokenSubType> = [.multiplicationOperator, .divisionOperator, .modOperator]

    /// A `+` or `-` operator, or a number that starts with one.
    private static func isSign(_ token: Token) -> Bool {
        token.is(.operator, .additionOperator) || token.is(.operator, .subtractionOperator) || mergedSign(token) != nil
    }

    /// A number, a percentage or a quantity that starts with its number, without a sign of its own (`1`, `5%`, `1 km`; not
    /// `-1` or `$5`).
    private static func isUnsignedNumber(_ token: Token) -> Bool {
        let number = token.type == .percentage || token.type == .unitExpression ? token.children.first : token
        return number?.type == .number && mergedSign(token) == nil
    }

    private static func mergedSign(_ token: Token) -> TokenSubType? {
        guard let number = token.type == .percentage || token.type == .unitExpression ? token.children.first : token, number.type == .number,
              let sign = number.children.first, sign.is(.operator, .subtractionOperator) || sign.is(.operator, .additionOperator) else { return nil }
        return sign.subType
    }
}

extension Evaluator {
    /// A variable holding a date takes the number right after it and both drop out (`x = today`: `x 13` is none, `x 13 + 1` = 1, `x x 13` =
    /// March 18). Then one before another or before a bracket drops out with it (`x x` and `x (13)` are none, `x x (13)` = 13). After
    /// another value it bridges instead (`6 x 13` = 78). A skipped sign between them keeps both (`x % 3` = 3).
    static func droppingDatePairs(_ items: [Item], tokens: [Token]) -> [Item] {
        let operand = { (item: Item) -> Operand? in if case .operand(let operand) = item { operand } else { nil } }
        let isDateVariable = { (item: Item) in operand(item).map { $0.type == .variable && OperandKind($0.result) == .date } ?? false }
        guard items.contains(where: isDateVariable) else { return items }
        let isAdjacent = { (a: Operand, b: Operand) -> Bool in
            guard let left = a.token?.range, let right = b.token?.range else { return false }
            return tokens.allSatisfy { $0.isWhitespace || $0.range.location < left.upperBound || $0.range.location >= right.location }
        }
        var kept = items.indices.filter { !items[$0].isGap }
        let pass = { (takes: (Operand) -> Bool) in
            var position = 0
            while position + 1 < kept.count {
                // The run of date variables it ends must not follow another value.
                var start = position
                while start > 0, isDateVariable(items[kept[start - 1]]) { start -= 1 }
                let previous = start > 0 ? operand(items[kept[start - 1]]) : nil
                guard isDateVariable(items[kept[position]]), previous == nil,
                      let next = operand(items[kept[position + 1]]), !next.followsWord, takes(next),
                      let variable = operand(items[kept[position]]), isAdjacent(variable, next) else {
                    position += 1
                    continue
                }
                kept.removeSubrange(position...(position + 1))
            }
        }
        pass { $0.type == .number }
        pass { $0.type == .subexpression || $0.type == .variable && OperandKind($0.result) == .date }
        let survivors = Set(kept)
        return items.indices.compactMap { items[$0].isGap || survivors.contains($0) ? items[$0] : nil }
    }
}

extension [Item] {
    /// The operation the items end in, read in place: an item copies its token.
    var lastOperation: TokenSubType? {
        isEmpty ? nil : self[count - 1].operation
    }
}

enum Item {
    case operand(Operand)
    case operation(TokenSubType, Token?)
    case converter(Token)
    case junk
    case powerPercent
    /// A percent sign with no percentage on an operator's operand: the line is none (`97 + abc%`, `5 + #t%`).
    case voidLine
    /// A sign, `*`, `/` or `mod` and a sign ending the line (`foldingTrailingFactorRun`).
    case trailingRun(TokenSubType, TokenSubType, TokenSubType)
    /// A folded run with no operand after it negates everything before it (`1 + 7 - * *` = -8).
    case negation
    /// A word, stray bracket or empty bracket between `*`, `/` or `mod` and the sign after it: the sign then signs the sum
    /// (`9.5 * hello + 4.5` = 14, `9.5 * () - 4.5` = -14).
    case gap
    /// A power with an error variable exponent before an operator: nothing, which the operator around it passes over
    /// (`a = 1/0`: `b ^ a - 3` = 3, `5 + b ^ a - 3` = 2).
    case missing

    var isOperand: Bool {
        if case .operand = self { true } else { false }
    }

    var operation: TokenSubType? {
        if case .operation(let operation, _) = self { operation } else { nil }
    }

    var isJunk: Bool {
        if case .junk = self { true } else { false }
    }

    var isGap: Bool {
        if case .gap = self { true } else { false }
    }

    var isConverter: Bool {
        if case .converter = self { true } else { false }
    }

    var isOperationOrConverter: Bool {
        switch self {
        case .operation, .converter: true
        default: false
        }
    }
}

struct Clause {
    @DeferredResult var result: EvaluationResult
    let isOperation: Bool
    let operand: Operand?
    var isPlainPower = false
    /// A number beside a variable (`3 w`), which selects like the variable.
    var isVariableProduct = false
    /// Junk after a clause, such as a stray `;`, `=` or `%`, ends it: a call before junk is not the answer by position
    /// and a variable before junk is not a candidate (`sqrt(4) ;` and `a ;` are none, `5 ;` = 5, `(a = 2)` = 2).
    var isBeforeJunk = false
    /// A clause led by a bare unit after a unit cast on a bracket is a value beside it (`(5) kg km` is none).
    var isAfterCast = false

    /// Brackets, plain powers and dashed day ranges select like function calls (`5 apples (2)` = 2, `5^2 apples 3` = 3,
    /// `$5 foo March 4 - 10` = 6 days).
    var isFunction: Bool {
        isPlainPower || [.functionExpression, .wordFunction, .subexpression, .conditionalExpression].contains(operand?.type)
            || operand?.type == .datespan && operand?.token?.children.contains { $0.type == .operator } == true
    }

    /// Number clusters, ordinals and preserve-view number words have values only as operands (`1abc + 1` = 2, `1abc` = none,
    /// `five abc` is none).
    var isCandidate: Bool {
        isAfterCast || !isFunction && ![.numberCluster, .ordinalNumber, .numberWord, .unit].contains(operand?.type) && !(isBeforeJunk && operand?.type == .variable)
    }

    var isDateOrTime: Bool {
        switch result {
        case .date: true
        default: false
        }
    }

    var isISODate: Bool {
        switch result {
        case .iso8601: true
        default: false
        }
    }
}
