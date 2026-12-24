import Foundation

/// Operator runs (`a OP1 OP2 b`) are modelled with a missing operand between the two operators: a power with a
/// missing side is `.none`, `-` with a missing right side negates its left side, any other operator returns its
/// present side, and `a - X` where X lacks its left operand, or starts with an empty bracket, adds.
struct ClauseBuilder {
    private struct Value {
        enum Placeholder { case missing, trailing }

        @DeferredResult var result: EvaluationResult
        var placeholder: Placeholder?
        var operand: Operand?
        var missingLeft = false
        /// A power whose exponent is missing (`a ^ - * b`): a prefix minus on it is -1 (`-(2) ^ * 3` = -1 * 3).
        var isDroppedPower = false
        /// A `/` before it binds tighter (Operand.bindsDivision), kept through a prefix sign (`10 / +2 km` = 5 km).
        var bindsDivision = false
        /// Nothing from two values of no common kind (`$2 mod €3`, `$5 ^ $2`); a prefix minus makes it -1.
        var isVoidOperation = false
        /// Led by a number a variable or bracket holds, or an amount of one (`k = 2`: `k`, `(2)`, `k days`, `k days * 2`).
        var isComputed = false
        /// A variable holding an amount, which leads an operation to a computed value (`j = 2 days`: `j * 2`) though alone it
        /// moves a date (`March 1 + j` = March 3).
        var leadsComputed = false
        /// A date less an ISO date on a preserved line (ClauseBuilder.separatesISODates).
        var isSeparated = false
        /// The result with a converted bare unit taken as its amount, which a converter after the operation converts (`kg g / 2` is
        /// none, `kg g / 2 in g` = 500 g, `kg g / lb in g` = 2.2046226218 g/g).
        var amountResult: EvaluationResult?

        static var missing: Value { Value(result: .none, placeholder: .missing) }
        static var trailing: Value { Value(result: .none, placeholder: .trailing) }
    }

    private struct Pending {
        let operation: TokenSubType
        let level: Int
        let isPrefix: Bool
        /// A division written `/`, not `÷` or `per`.
        var isSlash = false
        /// An implicit join of two values.
        var isJoin = false
    }

    let evaluator: Evaluator
    let items: [Item]
    enum Leading {
        case `operator`(TokenSubType)
        case afterJunk
        /// An operator, converter or implicit join after a leading empty bracket (`(note) * 5`, `(note) 5`), or a
        /// converter with nothing to convert (`note: in hex`).
        case silentError
    }

    private(set) var leading: Leading?
    /// A clause has at most 1000 operators, implicit joins and a trailing operator included; more give an error (`1+` x1001, `π` x1002,
    /// `sqrt 4 ` x1002 are silent errors; `1+1 ` x1001 is 1001 clauses and works).
    static let operatorLimit = 1000
    private(set) var exceedsOperatorLimit = false
    private var clauseOperators = 0
    /// In a bracket a leading `/` with an operand after it is no SilentError (`(/ 19 to nearest 5)` = 20).
    var opensBracket = false
    var stopsAtOperatorLimit = false
    /// The text of the last operator read, which tells `/` from `÷` and `per`.
    private var lastOperatorText: String?
    private var values: [Value] = []
    private var operators: [Pending] = []
    private var clauses: [Clause] = []
    private var expectsOperand = true
    private var isOperation = false
    /// The clause has an operation other than a number beside a variable.
    private var isExplicit = false
    private var hasPlainPower = false
    private var isVoid = false
    private var operands: [Operand] = []
    private var emptyStart: Operand?
    /// An empty bracket between two values makes them multiply, booleans and across words too (`false () 1` = 0,
    /// `3 () true + 1` = 4, `5 () abc 3` = 15).
    private var isBridged = false
    /// The last number joined the one before it across an error variable (`2 a 3`).
    private var isNumberChain = false
    private var isDateBridged = false
    private var isAfterDateVariable = false
    private var dropsBridgedNumber = false
    private var isAfterDateBridge = false
    /// A percent sign voided the line; a converter after it still converts nothing (`9+ f% in base 16` = 0x0).
    private var isVoided = false
    /// Whether the last operand joined the one before it with no operator (`a 10` in `a 10 9`, not `a * 17` in `a * 17 8`).
    private var isJuxtaposed = false
    /// The `/` divisions in a row before the current operand.
    private var slashDivisions = 0
    /// A conversion just ended the clause: the term after it gives way to the converted value (`dropping` while it lasts).
    private var replacesNext = false
    /// A unit cast on a bracket just ended: a bare unit after it starts a clause of its own (`(5) kg km + 1` = Error: incompatible units).
    private var casts = false
    private var startsAfterCast = false
    private var dropping: Operand?
    private var dropsExponent = false
    private var exponentNext: Item?
    /// How the value after a replaced term joins the converted value: as it would have joined that term (`5 kg in g (3) (4)`
    /// multiplies, `5 EUR USD 5.5 USD 5 EUR` adds).
    private var droppedJoin: (operation: TokenSubType, level: Int)?

    /// The operator being added stands before a bracket raised to a power (`6 / -(2)^2`).
    private var isBeforeBracketPower = false

    /// A preserved line, outside brackets and declarations, keeps a date less an ISO date apart: alone it is none, a duration moves
    /// the ISO date and anything else voids it (`March 3 - <iso>` is none, `March 3 - <iso> + 2 days` = <iso> + 2 days,
    /// `March 3 - <iso> + 3` is none, `(March 3 - <iso>)` = <iso>).
    var separatesISODates = false

    init(evaluator: Evaluator, items: [Item]) {
        self.evaluator = evaluator
        self.items = items
    }

    mutating func run() -> [Clause] {
        let items = items
        lazy var lastOutsideConverters = items.lastIndex { !$0.isConverter && !$0.isJunk && !$0.isGap } ?? -1
        for index in items.indices {
            if stopsAtOperatorLimit, exceedsOperatorLimit { return clauses }
            switch items[index] {
            case .operand where Self.dropsDate(items, index) || Self.dropsBracketedDate(items, index): continue
            case .operand(let operand): add(operand, next: items[(index + 1)...].first { !$0.isGap })
            case .operation(let operation, let token):
                countOperator()
                lastOperatorText = token?.stringValue
                slashDivisions = operation == .divisionOperator && token?.stringValue == "/" ? slashDivisions + 1 : 0
                if index > 0, case .junk = items[index - 1], leading == nil { leading = .afterJunk }
                let next = items[(index + 1)...].first { !$0.isJunk && !$0.isGap }
                if index > 0, items[index - 1].isGap, signsSum(operation, next: next) { continue }
                let rest = items[(index + 1)...].lazy.filter { !$0.isJunk && !$0.isGap }
                if case .operand(let following)? = rest.first, following.type == .subexpression, case .operation(.powerOperator, _)? = rest.dropFirst().first {
                    isBeforeBracketPower = true
                }
                add(operation, next: next)
                isBeforeBracketPower = false
            case .converter(let token) where isVoided:
                let result = ConverterHandler.convert(.none, token, in: evaluator.customization)
                values = [Value(result: result, operand: Operand(result: result, token: token))]
                operators = []
                isVoided = false
            // A zone conversion with no date before it and an operator after it drops out (`5 + 1 in UTC * 2` = 7).
            case .converter(let token) where token.converterIdentifier == .toTimezone && !expectsOperand && isOperation
                && !values.contains { [.date, .datespan, .timestamp].contains(OperandKind($0.result)) }
                && { if case .operation? = items[(index + 1)...].first(where: { !$0.isGap }) { true } else { false } }():
                continue
            case .converter(let token):
                let hasOperation = isOperation || clauses.contains(where: \.isOperation)
                if index > 0, case .junk = items[index - 1], leading == nil, !hasOperation { leading = .afterJunk }
                let isLoneDate = !hasOperation && clauses.isEmpty && operands.count == 1 && values.map { OperandKind($0.result) } == [.date]
                convert(token, endsLine: index > lastOutsideConverters)
                if isLoneDate, leading == nil, values.last?.result == EvaluationResult.none, onlyAmounts(in: items[(index + 1)...]) { leading = .silentError }
            case .trailingRun(let first, let factor, let last):
                // The value before the run, W, and the run read as W first (s × 1): after `*` the product of the signs
                // is a one in W's kind, a radix wrapping -1 to 0 (`40 + * -` = 39, `40 - * -` = 39, `0xff - * -` = 0xFE,
                // `0xff + * -` = 0xFF); after `/` or `mod` W is divided by it (`40 + / -` = -40, `10 - 4 + / -` = -6,
                // `0xff + / -` = -255, `true + / -` = false).
                countOperator()
                reduceAll()
                guard let index = values.indices.last else { break }
                let isNegative = (first == .subtractionOperator) != (last == .subtractionOperator)
                let value = values[index].result
                if factor == .multiplicationOperator {
                    // In hex and octal -1 wraps to 0; binary keeps it (`0xff - * +` = 0xFF, `0b101 + * -` = 0b100).
                    let isRadix = [.hex, .octal].contains(OperandKind(value))
                    let one = EvaluationResult.decimal(isNegative ? (isRadix ? 0 : -1) : 1)
                    values[index].result = Operation.binary(first, value, one, in: evaluator.customization)
                } else {
                    values[index].result = dividedBySign(value, negative: isNegative)
                }
                markOperation()
            case .negation:
                reduceAll()
                if let last = values.indices.last { values[last].result = Operation.negate(values[last].result, in: evaluator.customization) }
            case .powerPercent:
                while operators.last?.operation == .powerOperator { reduce() }
                if let last = values.indices.last, let value = values[last].result.decimalValue {
                    values[last].result = .percentage(Percentage(decimalValue: value / 100))
                }
            case .gap:
                continue
            case .missing:
                values.append(.missing)
                expectsOperand = false
            case .voidLine:
                isVoided = true
            case .junk:
                if !expectsOperand {
                    close()
                    if !clauses.isEmpty { clauses[clauses.count - 1].isBeforeJunk = true }
                } else if !operators.isEmpty {
                    addVoid()
                }
            }
        }
        if isVoided, leading == nil { leading = .afterJunk }
        close()
        return clauses
    }

    /// Whether a value before a lone date lets the date convert: a boolean or a multiplier right before it at the line end, or a lap time
    /// before a unit of no duration (`true Monday in km`, `2x Monday in EUR` and `1:00:03 5pm in g` are none; `true Monday in base 2` = 0b1, `true Monday in
    /// km + 1` = 2, `2x, Monday in km` = 2x).
    private func yieldsToDate(_ value: EvaluationResult, _ converter: Token, endsLine: Bool) -> Bool {
        switch value {
        case .boolean: endsLine && converter.converterIdentifier != .toBaseX
        case .multiplier: endsLine && converter.converterIdentifier != .toBaseX && operands[0].followsWord == false
        case .laptime: converter.children.last?.value?.unitValue.map { Timespans.component($0.identifier) == nil } == true
        default: false
        }
    }

    /// Whether a line goes on with values and none of them is a time, duration, boolean, pitch or bare unit: after a date that converts to
    /// nothing they fail (`Monday in km + 1`, `Monday in km foo 1` are silent errors; `Monday in km + 1 + 1 day` = 2 days, `Monday in km + true` = true). In a
    /// bracket a percentage, multiplier or rate is the value (`(Monday in km + 5%)` = 5%).
    private func onlyAmounts(in rest: ArraySlice<Item>) -> Bool {
        let results = rest.compactMap { item -> EvaluationResult? in if case .operand(let operand) = item { operand.result } else { nil } }
        return !results.isEmpty && results.allSatisfy { result in
            switch result {
            case .decimal, .fraction, .hex, .octal, .binary, .scientificNotation: true
            case .percentage, .multiplier: !opensBracket
            case .unitExpression(let amount): Timespans.component(amount.unit.identifier) == nil
            case .unitRate(let rate): !opensBracket && rate.ofUnit.flatMap { Timespans.component($0.identifier) } == nil
            default: false
            }
        }
    }

    static func level(_ operation: TokenSubType) -> Int {
        switch operation {
        case .powerOperator: 1
        case .multiplicationOperator, .divisionOperator, .reverseDivisionOperator, .modOperator, .rateFormingDivisionOperator: 2
        case .bitwiseAndOperator, .bitwiseOrOperator, .bitwiseXorOperator, .bitwiseLeftShiftOperator, .bitwiseRightShiftOperator: 4
        case .lessThan, .greaterThan, .lessThanOrEqualTo, .greaterThanOrEqualTo, .equalTo, .notEqualTo: 5
        case .logicalAndOperator, .logicalOrOperator: 6
        default: 3
        }
    }

    private mutating func add(_ operand: Operand, next: @autoclosure () -> Item? = nil) {
        var operand = operand
        operand.followsOperation = isOperation
        // An error variable right before a number is a SilentError (`a = 1/0`: `a 3`, `10 - a 3`, `b a 3`); before another
        // value it is passed over (`a (3)` = 3, `a 3 m` = 3 m).
        let isAfterError = isAtStart ? emptyStart?.isErrorVariable == true : !expectsOperand && !operands.isEmpty && operands[operands.count - 1].isErrorVariable
        if isAfterError, !operand.followsWord {
            let isNumber = operand.token?.type == .number || operand.token?.type == .numberWord
            let isVariableNext = if case .operand(let following) = next() { following.type == .variable && !following.followsWord } else { false }
            // Joined to a number before it, it drops out and the numbers multiply (`2 a 3` = 6).
            if isNumber, !isAtStart, isJuxtaposed, operands.count >= 2, operands[operands.count - 2].isPlain, !operators.isEmpty {
                values.removeLast()
                operands.removeLast()
                operators.removeLast()
                expectsOperand = false
                isBridged = true
                add(operand, next: next())
                isNumberChain = true
                return
            }
            // A number that a variable after it takes is no SilentError (`a 5 b` = 10, `a 5 a` = 5, `1 + a 5 a` = 6).
            if isNumber, !isVariableNext {
                leading = .silentError
                return
            }
            if isAtStart {
                emptyStart = nil
            } else {
                values.removeLast()
                operands.removeLast()
                expectsOperand = true
            }
        }
        if isAtStart && leading == nil {
            if let emptyStart, !operand.followsWord, Juxtaposition.join(emptyStart, operand) != nil {
                leading = .silentError
            } else if operand.isEmptySubexpression {
                emptyStart = operand
                return
            }
        }
        // Numbers after one an error variable joined keep multiplying (`2 a 3 4` = 24).
        if isNumberChain, !expectsOperand, operand.isPlain, !operand.followsWord { isBridged = true }
        // One number or amount after a date variable's bridge multiplies too (`x = today`: `6 x 13 2` = 156, `6 x 13 2 kg` = 156 kg).
        if isAfterDateBridge, !expectsOperand, [.number, .unitExpression].contains(operand.type), !operand.followsWord { isBridged = true }
        isAfterDateBridge = isDateBridged && !expectsOperand
        isDateBridged = false
        isNumberChain = false
        // Read in place: each copy of an operand copies its token and value.
        let previousType = operands.isEmpty ? nil : operands[operands.count - 1].type
        // The value converted takes the place of the term right after a unit, money, radix or rounding conversion, words
        // between or not: `5 kg in g abc 3 + 1` = 5,001 g, `$50 in EUR (2025) - 3 - 3` = €39 (so `$50 to EUR 2025-03-03` = €39),
        // `5 kg in g 3^2` and `5 kg in g 3 x` (`x = 4`) = 5,000 g, `255 to binary 5% + 1` = 0b100000000. A value after that term
        // joins as it would join that term (`5 kg in g (3) (4)` = 20,000 g, `5 EUR USD 5.5 USD 5 EUR` = €10) and drops out when not (`5 kg in g 3 4`
        // = 5,000 g). In hex only a value after words is replaced (`255 in hex 3` = 0x3). After any other conversion a number,
        // bracket or date across words drops out too (`5 rounded abc 3 + 1` = 6).
        // A conversion since the replaced term starts its own replacement (`0.5 in hex as GBP 2 in $ to EUR 5.5 2 dp 3` = $1.00).
        if replacesNext, dropping != nil, previousType == .converter {
            dropping = nil
            dropsExponent = false
        }
        if let dropped = dropping {
            dropping = nil
            // Across words only a value that joins the dropped term across words joins (`6 in EUR USD 5.5 abc 7 EUR` = €13).
            let joinsAcrossWords = operands.last.map { [.unitExpression, .currency].contains(OperandKind($0.result)) } == true && JoinAcrossWords.any(dropped, operand)
            let join = operand.followsWord && !joinsAcrossWords ? nil : Juxtaposition.join(dropped, operand)
            // Only a number exponent drops with the number; any other applies to the converted value (`5 in hex abc 3 ^ 5 EUR` =
            // €3,125.00, `0.5 as fraction 3 ^ 10%` = 0.9330329915).
            if dropsExponent, !operand.isPlain, !(operand.type == .subexpression && CurrencyArithmetic.isNumber(operand.result)) {
                dropsExponent = false
                add(.powerOperator, next: exponentNext)
                return add(operand, next: next())
            }
            // Nothing joins a replaced term with a percent sign (`5 in hex abc (3) % 5 EUR` = 0x5, `0.5 as fraction 5.5 USD % 2 USD`
            // = ½, `2 in $ EUR 5.5 % in USD 3` = $2.00).
            if dropsExponent || dropped.hasPercentSign || !operand.followsWord && (join == nil || join?.level == 0) {
                dropsExponent = false
                dropping = operand
                return
            }
            if let join { isBridged = true; droppedJoin = join }
        }
        if replacesNext, !expectsOperand, !isVoid, previousType == .converter, let last = operands.last, Self.replaces(last, operand) {
            replacesNext = false
            dropping = operand
            return
        }
        replacesNext = false
        // A variable holding an amount and its unit, one amount carrying the variable, cast it the same way (`y = 5 kg`: `y g lb` is none).
        let isCastVariable = previousType == .unitExpression && operands.last?.token?.variable != nil
        if casts || isCastVariable, !expectsOperand, operand.type == .unit {
            casts = false
            close()
            startsAfterCast = true
            return add(operand)
        }
        // A bracket after a cast is a value of its own in that unit (`(5) kg (2)` = 2 kg, `(5) kg (5) kg` = 5 kg).
        if casts, !expectsOperand, operand.type == .subexpression, let cast = operands.last?.token {
            casts = false
            close()
            var operand = operand
            operand.result = ConverterHandler.convert(operand.result, cast, in: evaluator.customization)
            return add(operand)
        }
        casts = false
        // A value after a fraction a converter made drops out and the clause goes on with the fraction (`0.25 as fraction 3 + 5` =
        // 5 ¼, `½ as fraction 3 x 2` = 1); a fraction after it multiplies (`0.25 as fraction 1/2 + 5` = 5 ⅛).
        if !expectsOperand, !isVoid, !isBridged, previousType == .converter, let last = operands.last, last.token?.converterIdentifier == .toFraction,
           case .fraction = last.result {
            guard operand.type == .fraction else { return }
            markOperation()
            push(.multiplicationOperator, level: 2, next: .operand(operand))
            values.append(Value(result: operand.result, operand: operand))
            operands.append(operand)
            return
        }
        // After an operator a written date gives way to the value after it, across words too (`2 * 12:30 to 5 kg` = 10 kg,
        // `2 + today abc 5` = 7, `2 * 12:30 abc $5` = $10.00; `2 * 12:30 abc 3 days` = 2).
        if !expectsOperand, !isVoid, previousType == .datestamp, let last = operands.last, last.followsOperation, OperandKind(last.result) == .date,
           operators.last?.isPrefix == false, Self.replacesDate(operand) {
            values[values.count - 1] = Value(result: operand.result, operand: operand)
            operands[operands.count - 1] = operand
            return
        }
        // A variable holding a date between a number and a value drops out and the two multiply (`x = today`: `6 x 13` = 78,
        // `6 x (13)` = 78; `$6 x 13` = $6.00).
        // A second one drops the number after it (`6 x x 13` = 6, `6 x x 13 2` = 12, `6 x x (13)` = 78).
        if !expectsOperand, !isVoid, operand.type == .variable, !operand.followsWord, OperandKind(operand.result) == .date, previousType == .number,
           !isOperation, case .operand(let following)? = next(), !following.followsWord {
            if following.type == .variable, OperandKind(following.result) == .date, !isAfterDateVariable {
                isAfterDateVariable = true
                isBridged = true
                return
            }
            if [.number, .subexpression, .unitExpression].contains(following.type) {
                isBridged = true
                dropsBridgedNumber = isAfterDateVariable && following.type == .number
                isDateBridged = following.type == .number && !dropsBridgedNumber
                isAfterDateVariable = false
                return
            }
        }
        if dropsBridgedNumber, !expectsOperand, operand.type == .number {
            dropsBridgedNumber = false
            return
        }
        dropsBridgedNumber = false
        isAfterDateVariable = false
        if !expectsOperand {
            let bridge = isBridged ? droppedJoin ?? (operation: TokenSubType.multiplicationOperator, level: 2) : nil
            droppedJoin = nil
            var found: (operation: TokenSubType, level: Int)?
            if !isVoid, let last = operands.last, !operand.followsWord || operand.isEmptySubexpression || isBridged || JoinAcrossWords.any(last, operand) {
                found = Juxtaposition.join(last, operand)
                if found == nil { found = Self.besideVariable(last, operand, next: next(), operands: operands, isJuxtaposed: isJuxtaposed) }
                if found == nil { found = Self.afterDivisor(last, operand, top: operators.last, lastOperatorText: lastOperatorText) }
                if found == nil { found = bridge }
            }
            // WARNING: an instance method or a `??` chain here copies the whole builder on every operand.
            guard let join = found else {
                // An empty bracket that joins nothing is passed over (`true (note) + 1` = 2).
                if operand.isEmptySubexpression && !isVoid {
                    isBridged = true
                    return
                }
                close()
                return add(operand)
            }
            // A number beside a variable is a product but no explicit operation: a later value still answers (`w = 9`:
            // `3 w abc 5` = 5, `w abc 5 w abc 5` = 5; `3 w abc` = 27).
            // After two or more `/` divisions the last divisor multiplies instead: `a/b/c X` = (a/b) × c × X (`8/4/2 $3` = $12,
            // `13/13/2024 1 day` = 2,024 days, `8/4/2/2 $3` = $6; `6/2 $3` = $9).
            if slashDivisions >= 2, let last = operands.last, Self.afterDivisor(last, operand, top: operators.last, lastOperatorText: lastOperatorText) != nil, let top = operators.last, top.isSlash {
                operators[operators.count - 1] = Pending(operation: .multiplicationOperator, level: top.level, isPrefix: false)
            }
            markOperation(explicit: join.level != 0)
            countOperator()
            push(join.operation, level: join.level, next: .operand(operand), isJoin: true)
            isJuxtaposed = true
        } else {
            isJuxtaposed = false
        }
        values.append(Value(result: .none, operand: operand, isComputed: Self.isComputed(operand), leadsComputed: operand.type == .variable))
        values[values.count - 1].$result = operand.$result
        operands.append(operand)
        if operand.isMixedFraction { hasPlainPower = true }
        expectsOperand = false
        isBridged = operand.isEmptySubexpression
    }

    /// An ISO date with another date after it added or taken away.
    private var pairsISODate: Bool {
        guard let first = values.firstIndex(where: { if case .iso8601 = $0.result { true } else { false } }) else { return false }
        return values[(first + 1)...].contains { if case .date = $0.result { true } else { false } }
    }

    /// A date between two values drops out when the value after it cannot move a date: the values meet (`5 kg now + 2 kg` =
    /// 7 kg, `5 kg now 2 kg` = 7 kg, `5 kg March 3 + (2)` = 7 kg, `5 kg now + $2` = Error: incompatible units). A number or
    /// duration after it keeps the date (`5 kg now + 2` and `5 kg now + 2 days` are dates).
    private static func dropsDate(_ items: [Item], _ index: Int) -> Bool {
        let isDate = { (item: Item) in if case .operand(let operand) = item { operand.type == .datestamp && OperandKind(operand.result) == .date } else { false } }
        guard isDate(items[index]), case .operand(let before)? = items[..<index].last(where: { !$0.isGap && !isDate($0) }),
              ![.date, .datespan].contains(OperandKind(before.result)) else { return false }
        let rest = items[(index + 1)...].lazy.filter { !$0.isGap && !isDate($0) }
        var next = rest.first
        var sign: TokenSubType?
        if case .operation(let operation, _)? = next, Self.level(operation) <= 3 {
            sign = operation
            next = rest.dropFirst().first
        }
        guard case .operand(let after)? = next else { return false }
        if after.type == .subexpression { return true }
        switch OperandKind(after.result) {
        case .unitExpression: return after.result.unitExpressionValue?.unit.identifier.unitType != .duration
        case .currency, .percentage, .unitRate, .decimalRate, .percentageRate: return true
        // A quarter too, as its length (`5 3pm - Q1` = -85 days, as `5 March 5 - Q1`), not after a duration (`5 days 3pm - Q1`
        // = December 18, 2025 at 3:00 PM).
        case .datespan:
            let isShift = sign == .additionOperator || sign == .subtractionOperator
            return after.result.datespanValue?.type == .quarter && !(isShift && before.result.unitExpressionValue?.unit.identifier.unitType == .duration)
        default: return false
        }
    }

    /// A bracketed date right after a number or an amount of no duration drops out before an operator or converter (`5 (3pm) + 1` = 6,
    /// `5 kg (March 3) - (2)` = 3 kg, `(5) (3pm) in km` = 5 km; `5 kg foo (3pm) + 1` = 4:00 PM).
    private static func dropsBracketedDate(_ items: [Item], _ index: Int) -> Bool {
        guard case .operand(let bracket) = items[index], bracket.type == .subexpression, !bracket.followsWord, OperandKind(bracket.result) == .date,
              index > 0, case .operand(let before) = items[index - 1], [.number, .unitExpression, .subexpression].contains(before.type),
              [.decimal, .hex, .unitExpression, .currency].contains(OperandKind(before.result)), before.result.unitExpressionValue?.unit.identifier.unitType != .duration, index + 1 < items.count else { return false }
        switch items[index + 1] {
        case .operation, .converter: return true
        default: return false
        }
    }

    private static func replacesDate(_ operand: Operand) -> Bool {
        switch operand.type {
        case .number, .percentage: return true
        case .subexpression: return !Juxtaposition.isDateFactor(operand.result) || OperandKind(operand.result) == .decimal
        case .unitExpression:
            guard let expression = operand.result.unitExpressionValue, expression.unit.identifier.unitType != .duration else { return false }
            return operand.followsWord || !expression.unit.isCurrency
        default: return false
        }
    }

    /// Two numbers multiply when a variable is next to either (`10 9 a` = 10 × 9 × a, `a 10 9` = a × 10 × 9), though numbers
    /// further away do not (`10 9 8 a` = 9 × 8 × a, `10 9` = 9).
    private static func besideVariable(_ last: Operand, _ operand: Operand, next: @autoclosure () -> Item?, operands: [Operand], isJuxtaposed: Bool) -> (operation: TokenSubType, level: Int)? {
        // A percentage after the numbers counts (`a = 2`: `a 10 9%` = 1.8).
        guard last.isPlain, operand.isPlain || operand.type == .percentage && operands.dropLast().last?.type == .variable else { return nil }
        let isNextVariable = if case .operand(let following) = next() { following.type == .variable && !following.followsWord } else { false }
        guard isNextVariable || operands.dropLast().last?.type == .variable && isJuxtaposed else { return nil }
        return (.multiplicationOperator, 2)
    }

    /// A plain divisor after `/` joins an amount after it, so the quotient multiplies it (`1/2 $3` = $1.50, `6 / 2 $3` =
    /// $9), while `6 * 2 $3` = 12, `6 ÷ 2 $3` = 3 and `1/2 3` = 0.5 keep their clauses.
    private static func afterDivisor(_ last: Operand, _ operand: Operand, top: Pending?, lastOperatorText: String?) -> (operation: TokenSubType, level: Int)? {
        guard operand.type == .unitExpression, last.isPlain, let top, !top.isPrefix, top.operation == .divisionOperator,
              lastOperatorText == "/" else { return nil }
        return (.multiplicationOperator, 2)
    }

    /// Junk where an operand belongs voids the clause (`1 + ; 2` is none, `1 + ; 2 + 3` = 5).
    private mutating func addVoid() {
        values.append(Value(result: .error(.Other)))
        isVoid = true
        expectsOperand = false
    }

    private static let prefixes: Set<TokenSubType> = [.additionOperator, .subtractionOperator, .logicalNotOperator, .bitwiseNotOperator, .squareRootSymbol]

    private mutating func add(_ operation: TokenSubType, next: Item?) {
        isBridged = false
        droppedJoin = nil
        replacesNext = false
        casts = false
        // A power of a replaced number waits for its exponent (`5 kg in g 3 ^ 2` = 5,000 g); a power of any other term applies
        // to the converted value (`$5 in EUR 5.5 USD ^ 2` = €20.25).
        if let dropped = dropping {
            if operation == .powerOperator, dropped.isPlain {
                dropsExponent = true
                exponentNext = next
                return
            }
            dropping = nil
        }
        if operation == .squareRootSymbol, !expectsOperand {
            if hasPlainPower || operands.last?.isPlain != true {
                close()
            } else {
                markOperation()
                countOperator()
                push(.multiplicationOperator, level: 2, next: next)
            }
        }
        guard expectsOperand else {
            if operation == .powerOperator && values.last?.operand?.isPlainPowerBase == true {
                hasPlainPower = true
            } else {
                markOperation()
            }
            return push(operation, level: Self.level(operation), next: next)
        }
        if emptyStart != nil && isAtStart && leading == nil && operation != .additionOperator && operation != .subtractionOperator {
            leading = .silentError
        }
        let previous = operators.last
        if operation == .subtractionOperator, isAtStart, leading == nil, emptyStart == nil, case .operation(let following, _) = next,
           Self.level(following) > 3 || following == .powerOperator {
            // `-` leading a looser operator is -1, the negated missing operand (`- < 5` = true, `- &` = -1). Before `^` the power then
            // gives its left side: `- ^ 5` = -1, `- ^ + 5` = 4.
            values.append(Value(result: .decimal(-1)))
            markOperation()
            expectsOperand = following == .powerOperator
            if expectsOperand { operators.append(Pending(operation: .multiplicationOperator, level: 2, isPrefix: false)) }
            return
        }
        if let previous, !previous.isPrefix, previous.operation == .divisionOperator || previous.operation == .modOperator,
           Self.signsSum(after: previous.operation, operation, next) || evaluator.signsNegatedPowers && operation == .subtractionOperator && Self.isNegatedPowerBase(next),
           signsSum(operation, next: next) {
            // A sign between a division or `mod` and a call, boolean or unpaired bracket signs the sum: `7 / - sqrt(9)`
            // = -(7 + 3), `7 / - sqrt(9) * 2` = -13, `3 / + false` = 3, `216 / -(14` = -230, `7 mod - (3)` = -10; `7 / - (3)` divides.
            return
        }
        if let previous, !previous.isPrefix, Self.startsOperand(next), let sign = Self.mergedSigns(previous.operation, operation) {
            operators[operators.count - 1] = Pending(operation: sign, level: previous.level, isPrefix: false)
            return
        }
        if Self.startsOperand(next), Self.prefixes.contains(operation), previous == nil && values.isEmpty || previous?.isPrefix == true || isUnarySign(operation, after: previous, next: next)
            || operation == .squareRootSymbol {
            if let previous, previous.isPrefix, let sign = Self.mergedSigns(previous.operation, operation) {
                operators[operators.count - 1] = Pending(operation: sign, level: previous.level, isPrefix: true)
            } else if operation == .squareRootSymbol {
                // `√` before an unpaired bracket binds looser than `^` and tighter than `*` (`√(2^4` = 4, `√(2 * 8` = √2 × 8)
                // and selects like a call (`√(16 2` = 2).
                operators.append(Pending(operation: operation, level: 2, isPrefix: true))
                hasPlainPower = true
                return
            } else {
                // A sign after `*` or `/` signs only its operand before a further `*`, `/` or `mod`, though not before `^`:
                // `7 / - (3) * 2` = (7 / -3) × 2, `7 * - (3) mod 2` = 1, `7 * - (3) ^ 2` = -63.
                let isFactor = previous.map { !$0.isPrefix && ($0.operation == .multiplicationOperator || $0.operation == .divisionOperator) } ?? false
                let isSign = operation == .additionOperator || operation == .subtractionOperator
                // After `/` it signs a bracket before `^` (`6 / -(2)^2` = 6 / 4 = 1.5, `6 * -(2)^2` = -24).
                let signsBase = isSign && isBeforeBracketPower && previous.map { !$0.isPrefix && $0.operation == .divisionOperator } == true
                let signsExponent = isSign && previous.map { !$0.isPrefix && $0.operation == .powerOperator } == true
                operators.append(Pending(operation: operation, level: signsBase ? 0 : signsExponent ? 1 : isFactor && isSign ? 2 : 3, isPrefix: true))
            }
            markOperation()
            return
        }
        if isAtStart && leading == nil && operation != .additionOperator && operation != .subtractionOperator {
            leading = .operator(operation)
        }
        if operation == .additionOperator || operation == .subtractionOperator, !Self.startsOperand(next), let previous, !previous.isPrefix, attach(sign: operation, to: previous, next: next) {
            return
        }
        markOperation()
        values.append(.missing)
        push(operation, level: Self.level(operation), next: next)
    }

    /// A sign after `*`, `/` or `mod` that signs the sum replaces that operator: for `-` the operand before it is negated
    /// too (`9.5 * hello - (4.5)` = -9.5 - 4.5, `2 * 3 * hello - (1)` = -7, `9.5 * hello - * 3` = -9.5 - * 3 = -6.5).
    private mutating func signsSum(_ operation: TokenSubType, next: Item?) -> Bool {
        guard expectsOperand, operation == .additionOperator || operation == .subtractionOperator, let previous = operators.last, !previous.isPrefix,
              [.multiplicationOperator, .divisionOperator, .modOperator].contains(previous.operation) else { return false }
        operators.removeLast()
        // A timespan or laptime keeps its sign (`1 day 2 hours / -2^2` = 1 day 2 hours - 4 = -2 days 22 hours, `1:00:00 / -2^2` = 01:00:00).
        if operation == .subtractionOperator, ![.timespan, .laptime].contains(OperandKind(values.last?.result ?? .none)) { negateLast(radixAsDecimal: true) }
        push(operation, level: Self.level(operation), next: next)
        return true
    }

    private static func isNegatedPowerBase(_ next: Item?) -> Bool {
        if case .operand(let following) = next { following.isNegatedPowerBase } else { false }
    }

    /// Operands after `/ ±` or `mod ±` that make the sign sign the sum (`7 / - sqrt(9)` = -10): a call, a boolean, an
    /// unpaired bracket; after `mod` also a bracket, and after `mod -` a signed number or another sign (`2 mod - - 3` = 1,
    /// `2 mod - + 3` = -5).
    private static func signsSum(after previous: TokenSubType, _ operation: TokenSubType, _ next: Item?) -> Bool {
        let isMod = previous == .modOperator
        switch next {
        case .operand(let following):
            return following.type == .functionExpression || following.type == .boolean || following.followsOpenBracket || isMod && following.type == .subexpression
                || isMod && operation == .subtractionOperator
        case .operation(let sign, _):
            return isMod && operation == .subtractionOperator && (sign == .additionOperator || sign == .subtractionOperator)
        default:
            return false
        }
    }

    /// A sign between two operators (`7 * - * 2`): after `+`/`-` it merges into one additive operator, after `*` it
    /// moves onto the left operand (-14), after `/` or `mod` it negates the left operand and adds the rest (`7 / - * 2`
    /// = -7 + 2). Before an operator looser than `+`, and after any other operator, it is dropped (`7 / - & 3` = 7 & 3);
    /// after `^` before a tighter one the operator-run rules apply.
    private mutating func attach(sign: TokenSubType, to previous: Pending, next: Item?) -> Bool {
        let negative = sign == .subtractionOperator
        let isLooseNext = if case .operation(let operation, _) = next { Self.level(operation) > Self.level(.additionOperator) } else { false }
        switch previous.operation {
        case .additionOperator, .subtractionOperator:
            let merged: TokenSubType = (previous.operation == .subtractionOperator) != negative ? .subtractionOperator : .additionOperator
            operators[operators.count - 1] = Pending(operation: merged, level: previous.level, isPrefix: false)
        case .multiplicationOperator:
            // The value is multiplied by ±1 (`5% * -` = -0.05, `5% * +` = 0.05, `1/2 as fraction * -` = -0.5, `0xff * -` = 0x0).
            if let last = values.indices.last, values[last].placeholder == nil {
                values[last].result = Operation.binary(.multiplicationOperator, values[last].result, .decimal(negative ? -1 : 1), in: evaluator.customization)
            }
        case .divisionOperator where !isLooseNext, .modOperator where !isLooseNext:
            operators.removeLast()
            if negative, let last = values.indices.last, values[last].placeholder == nil {
                values[last].result = dividedBySign(values[last].result, negative: true)
            }
            push(.additionOperator, level: Self.level(.additionOperator), next: next)
        case .powerOperator where !isLooseNext:
            return false
        default:
            break
        }
        return true
    }

    private mutating func negateLast(radixAsDecimal: Bool = false) {
        guard let last = values.indices.last, values[last].placeholder == nil else { return }
        values[last].result = radixAsDecimal ? negatedOperand(values[last].result) : Operation.negate(values[last].result, in: evaluator.customization)
    }

    /// The negation of a value after `-` and a tight operator: a boolean flips to 0 or 1 (`7 - * true` = 7, `7 - * false` = 6), a radix
    /// becomes a negative decimal (`7 - * 0xff` = 262); a leading `-` then negates as a prefix (`- * 50%` = 0.5).
    private func ruleFiveNegated(_ result: EvaluationResult) -> EvaluationResult {
        if let truth = result.booleanValue { return .decimal(truth ? 0 : 1) }
        return negatedOperand(result)
    }

    /// A sign without its operand negates the operand before it, a radix as a decimal (`0xff - <` = -255,
    /// `0xff / -` = -255), unlike a prefix minus on a radix (`-(0xff)` = 0x0).
    /// A value divided by a trailing sign: a radix becomes a decimal and a boolean flips (`0xff + / -` = -255,
    /// `true / -` = false, `40% + / -` = -40%).
    /// A value divided by a lone sign: a boolean flips, a radix becomes a decimal, a multiplier stays and an amount keeps
    /// its kind (`true / -` = false, `0xff / -` = -255, `2x / -` = 2x, `2 hours + / - -` = 2 hours as a unit expression).
    private func dividedBySign(_ value: EvaluationResult, negative: Bool) -> EvaluationResult {
        if case .boolean(let truth) = value { return .boolean(negative ? !truth : truth) }
        if case .multiplier = value { return value }
        return negative ? negatedOperand(value) : value
    }

    private func negatedOperand(_ result: EvaluationResult) -> EvaluationResult {
        guard [.hex, .binary, .octal].contains(OperandKind(result)), let value = result.decimalValue else { return Operation.negate(result, in: evaluator.customization) }
        return .decimal(-value)
    }

    private static func startsOperand(_ next: Item?) -> Bool {
        switch next {
        case .operand: true
        case .operation(let operation, _): operation == .additionOperator || operation == .subtractionOperator || operation == .squareRootSymbol
        default: false
        }
    }

    private var isAtStart: Bool { values.isEmpty && operators.isEmpty && clauses.isEmpty }

    /// Adjacent signs combine before they apply: `- -true` = true, not 1, and `a + -(b)` is `a - (b)` (`10 + -(0b101)` = 0b101).
    private static func mergedSigns(_ first: TokenSubType, _ second: TokenSubType) -> TokenSubType? {
        let signs: Set<TokenSubType> = [.additionOperator, .subtractionOperator]
        guard signs.contains(first), signs.contains(second) else { return nil }
        return (first == .subtractionOperator) != (second == .subtractionOperator) ? .subtractionOperator : .additionOperator
    }

    /// `!` after a binary operator is not a prefix but a level-3 operator with a missing left side, so the operator-run
    /// rules apply: `1 > !true` = `1 > true`, `1 + !true` is none. After `^` a sign signs the exponent (`2 ^ -(1)` = 0.5), which a
    /// further `^` belongs to; before an operator that is no sign it follows the operator-run rules (`2 ^ - * 3` = -3).
    private func isUnarySign(_ operation: TokenSubType, after previous: Pending?, next: Item?) -> Bool {
        guard let previous, operation == .additionOperator || operation == .subtractionOperator else { return false }
        if previous.operation == .powerOperator { return Self.startsOperand(next) }
        return !(operation == .additionOperator && previous.operation == .modOperator)
    }

    private mutating func push(_ operation: TokenSubType, level: Int, next: Item?, isJoin: Bool = false) {
        let pending = operators.last.flatMap { $0.isPrefix ? nil : $0.operation }
        let level = PrecedenceRule.level(PrecedenceRule.Context(operation: operation, pending: pending, left: values.last?.result,
                                                                  pendingLeft: pending == nil ? nil : values.dropLast().last?.result, next: next)) ?? level
        while let top = operators.last, top.level < level || top.level == level && !isRightAssociative(operation, next: next) {
            reduce()
        }
        operators.append(Pending(operation: operation, level: level, isPrefix: false, isSlash: operation == .divisionOperator && lastOperatorText == "/", isJoin: isJoin))
        expectsOperand = true
    }

    /// Powers of numbers group to the right, with a sign, bracket or call between them too (`2 ^ (1+1) ^ 3` = 256, `2 ^ -1 ^ 2` = 0.5, `-2
    /// ^ 2 ^ 3` = -256); an amount or percentage ends the group (`2 ^ 3 km ^ 2` = 64 km²).
    private func isRightAssociative(_ operation: TokenSubType, next: Item?) -> Bool {
        // A separated base (`7.`, `7 abc` in the preserve view) ends the chain on the left: `2 ^ 7. ** 2` = 16,384.
        guard operation == .powerOperator, let top = operators.last, top.operation == .powerOperator || top.isPrefix,
              let base = values.last?.operand, Self.isNumber(base), !base.isBeforeDot else { return false }
        switch next {
        case .operand(let following): return Self.isNumber(following) || following.type == .subexpression
        case .operation(let sign, _): return sign == .additionOperator || sign == .subtractionOperator
        default: return false
        }
    }

    private static func isNumber(_ operand: Operand) -> Bool {
        operand.isPlain || [.decimal, .hex, .octal, .binary].contains(OperandKind(operand.result))
    }

    /// A converter after juxtaposed clauses converts the last operator clause when the current one is not
    /// (`10 + 1 5 in hex` = 0xB, `5 3 in hex` = 0x3).
    private mutating func convert(_ token: Token, endsLine: Bool) {
        // A zone conversion of a date that an operator takes, other than a clock time, voids the line (`1 + today in UTC`,
        // `1 + 3pm to UTC + 1` are none; `1 + 3pm in UTC` = 1, `1 + (today in UTC)` = 1, `1 day + today in UTC` = March 19).
        let left = values.dropLast().last?.result
        let movesDate = left.map { [.date, .timespan].contains(OperandKind($0)) || $0.unitExpressionValue.flatMap { Timespans.component($0.unit.identifier) } != nil } ?? false
        if token.converterIdentifier == .toTimezone, !expectsOperand, operators.last?.isPrefix == false, operands.last?.type == .datestamp, !movesDate,
           let value = values.last, case .date(let stamp) = ConverterHandler.convert(value.result, token, in: evaluator.customization), stamp.type != .clockTime {
            isVoided = true
            return
        }
        // Any other conversion of an operation a written date ends voids the line when the date only drops out of it: the operand
        // before the date neither moves it, nor is a lap time or frame time, nor a boolean (`2:00:03 + 5:30 in hours` = 7.5008333333 hours; `5 + 5pm in kg`, `$5 + 5pm in EUR`, `5 + 1 + 5pm in kg`, `(5 + 5pm in kg) + 1`
        // are none; `true + 5pm in kg` = true, `5 * (5pm) in kg` = 5 kg, `5 + 5pm + 1 in kg` = 6 kg, `5 * 2pm - noon in hours` = 10 hours).
        if token.converterIdentifier != .toTimezone, !expectsOperand, operators.last?.isPrefix == false, operands.last?.type == .datestamp,
           values.last.map({ OperandKind($0.result) == .date }) == true, let before = operands.dropLast().last?.result,
           ![.date, .datespan, .timespan, .laptime, .frametime, .boolean].contains(OperandKind(before)), before.unitExpressionValue.flatMap({ Timespans.component($0.unit.identifier) }) == nil {
            values = [Value(result: .error(.Other))]
            operators = []
            isVoid = true
            expectsOperand = false
            markOperation()
            return
        }
        if expectsOperand, operators.last?.isPrefix == false {
            // Right after an operator a converter converts nothing, and what precedes is dropped: `5 * in base 8` = 0o0,
            // `5 + in hex` is none, `* in base 8 + 1` = 0o1 while `* in hex` stays a SilentError.
            let result = ConverterHandler.convert(.none, token, in: evaluator.customization)
            if result != .none, case .operator = leading { leading = nil }
            let operand = Operand(result: result, token: token)
            values = [Value(result: result, operand: operand)]
            operators = []
            operands = [operand]
            markOperation()
            expectsOperand = false
            return
        }
        if operands.count >= 2, operands.last?.isEmptySubexpression == true {
            // A value joined to an empty bracket converts to nothing (`2 () in hex`, `5 (note) as %` are none).
            values = [Value(result: .none)]
            operators = []
            expectsOperand = false
            return
        }
        if case .operator(let operation) = leading, !(opensBracket && operation == .divisionOperator) {
            // A line led by an operator is a SilentError; a converter with a number of its own converts it as 0 and the
            // line goes on (`* 19 to nearest 5` = 0, `* 19 in base 8 + 2` = 0o2, `* 19 in hex` stays the error).
            let result = ConverterHandler.convert(.error(.SilentError), token, in: evaluator.customization)
            guard result != .error(.SilentError) else { return }
            leading = nil
            let operand = Operand(result: result, token: token)
            values = [Value(result: result, operand: operand)]
            operators = []
            operands = [operand]
            markOperation()
            expectsOperand = false
            return
        }
        // After an ISO date a lone date converts alone (`2024-03-04T17:30:00Z to 5pm in days` = 0.7083333333 days, `… to today in days` is none).
        if !isOperation, operands.count == 1, values.count == 1, operands[0].type == .datestamp, case .iso8601? = clauses.last?.result {
            clauses.removeLast()
        }
        // A conversion of a lone date takes the value before the date instead, and the date drops out (`5 5pm to PST + 1` = 6,
        // `$5 SAT to PST` = $5.00, `5 5pm to hex` = 0x5). A time amount keeps the date (`5 hours 5pm to PST` = 10:00 AM). A zone
        // conversion of a lone bare unit does the same (`5 kg abc week to PST` = 5 kg).
        if !isOperation, operands.count == 1, values.count == 1, let previous = clauses.last, !previous.isOperation, previous.isCandidate,
           !previous.isDateOrTime, previous.result != .none, !yieldsToDate(previous.result, token, endsLine: endsLine),
           operands[0].type == .datestamp && OperandKind(values[0].result) == .date && previous.result.unitExpressionValue?.unit.identifier.unitType != .duration
            || operands[0].type == .unit && token.converterIdentifier == .toTimezone {
            clauses.removeLast()
            let result = ConverterHandler.convert(previous.result, token, in: evaluator.customization)
            let converted = token.converterIdentifier == .toTimezone && OperandKind(result) != .date ? previous.result : result
            let operand = Operand(result: converted, token: token)
            values = [Value(result: converted, operand: operand)]
            operands = [operand]
            markOperation()
            expectsOperand = false
            return
        }
        let target = isOperation ? nil : clauses.last(where: \.isOperation)
        guard target != nil || !values.isEmpty else {
            if leading == nil { leading = .silentError }
            return
        }
        let isPreservedPair = separatesISODates && target == nil && pairsISODate
        reduceAll()
        var source = target.map { Value(result: $0.result) } ?? values.removeLast()
        // A preserved parse keeps an ISO date and a date apart, so no conversion takes them (`<iso> + 5pm in hours` is none).
        if isPreservedPair || source.isSeparated { source.result = .error(.Other) }
        source.result = source.amountResult ?? source.result
        let result = Self.numberWordConversion(source, token) ?? Self.computedPercentageAsFraction(source, token) ?? ConverterHandler.convert(source.result, token, in: evaluator.customization)
        var operand = Operand(result: result, token: token)
        if token.converterIdentifier == .toUnit, !token.children.contains(where: { $0.type == .converterSymbol }), result.unitExpressionValue != nil {
            operand.convertedBareUnit = source.operand?.convertedBareUnit ?? (source.operand?.type == .unit ? source.result : nil)
        }
        values = [Value(result: result, operand: operand)]
        // A unit cast on a bracket is no operation, and a value after it stays (`(5) kg abc 3` = 3, `(5) kg g` is none,
        // `1 + (5) kg g + 1` = Error: incompatible units).
        let isCast = target == nil && operands.last?.type == .subexpression && token.converterIdentifier == .toUnit
            && !token.children.contains { $0.type == .converterSymbol }
        operands.append(operand)
        markOperation(explicit: !isCast)
        expectsOperand = false
        replacesNext = !isCast
        casts = isCast
    }

    private static let replacingConverters: Set<ConverterIdentifier> = [
        .toBinary, .toOctal, .toHexadecimal, .toBaseX, .toDecimal, .toFraction, .toScientificNotation,
        .rounded, .roundedUp, .roundedDown, .roundedToDp, .roundedToNearestX, .roundedUpToNearestX, .roundedDownToNearestX,
    ]

    private static func replaces(_ converter: Operand, _ operand: Operand) -> Bool {
        guard let identifier = converter.token?.converterIdentifier else { return false }
        if identifier == .toHexadecimal && !operand.followsWord || identifier == .toFraction && operand.type == .fraction { return false }
        if operand.followsWord, operand.isPlain || [.subexpression, .datestamp].contains(operand.type) { return true }
        // A unit converter replaces the term even when it left the value as it was (`0.5 to fraction 5 EUR to in € 10` = ½).
        return replacingConverters.contains(identifier) || identifier == .toUnit || [.unitExpression, .currency].contains(OperandKind(converter.result))
    }

    /// A preserve-view number word converts only by a base or a `to nearest` rounding (`five in base 8` = 0o5); a format or
    /// unit leaves it as it is (`five in hex` = 5, `five in km` = 5) and other roundings have no result (`five rounded`).
    private static func numberWordConversion(_ value: Value, _ token: Token) -> EvaluationResult? {
        guard value.operand?.type == .numberWord, let identifier = token.converterIdentifier else { return nil }
        switch identifier {
        case .toBaseX, .toDecimal, .roundedToNearestX, .roundedUpToNearestX, .roundedDownToNearestX: return nil
        case .rounded, .roundedUp, .roundedDown, .roundedToDp: return EvaluationResult.none
        default: return value.result
        }
    }

    /// A percentage no literal wrote is the fraction 0 (`3 out of 4 as fraction`, `50% + 25% as fraction`, `(2)% as
    /// fraction`, a variable or line reference = 0), while `75% as fraction` and `((75%)) as fraction` = ¾.
    private static func computedPercentageAsFraction(_ value: Value, _ token: Token) -> EvaluationResult? {
        guard token.converterIdentifier == .toFraction, case .percentage = value.result else { return nil }
        if let operand = value.operand, !operand.isBracketPercentage, let token = operand.token, isLiteralPercentage(token) { return nil }
        return .fraction(Fraction(decimalValue: 0))
    }

    private static func isLiteralPercentage(_ token: Token) -> Bool {
        if token.type == .percentage || token.type == .number { return true }
        let children = token.children.filter { !$0.isWhitespace }
        return token.type == .subexpression && children.count == 3 && children[0].is(.bracket, .openBracket) && isLiteralPercentage(children[1])
    }

    private mutating func reduceAll() {
        if expectsOperand && !operators.isEmpty && operators.last?.isPrefix == false { values.append(.trailing) }
        while !operators.isEmpty { reduce() }
    }

    private mutating func reduce() {
        let top = operators.removeLast()
        if top.isPrefix {
            guard let operand = values.popLast() else { return }
            let isSign = top.operation == .additionOperator || top.operation == .subtractionOperator
            let result = isPercentageMinusAfterTruthOperator(top, operand) ? Operation.negate(operand.result, in: evaluator.customization) : prefix(top.operation, operand)
            values.append(operand.placeholder == nil ? Value(result: result, bindsDivision: isSign && (operand.operand?.bindsDivision == true || operand.bindsDivision)) : operand)
            return
        }
        guard values.count >= 2 else { return }
        let rhs = values.removeLast(), lhs = values.removeLast()
        let joined = top.isJoin && top.operation == .additionOperator ? DateArithmetic.joined(lhs.result, rhs.result, now: evaluator.customization.clock()) : nil
        let reread = !top.isJoin && [.additionOperator, .subtractionOperator].contains(top.operation) && DateArithmetic.isNaNDuration(rhs.result) ? lhs.operand?.token.flatMap(evaluator.compoundPartsSum) : nil
        var value = joined.map { Value(result: $0) } ?? apply(top.operation, reread.map { Value(result: $0) } ?? lhs, rhs)
        value.isComputed = value.isComputed || (lhs.isComputed || lhs.leadsComputed) && !top.isJoin
        // A date multiplied beside an ISO date voids the line, where a bracketed one is an error (`<iso> - 5pm * 2` is none).
        if case .iso8601 = lhs.result, rhs.operand == nil, rhs.result == .error(.SilentError) { value.result = .error(.Other) }
        if lhs.isSeparated || rhs.isSeparated {
            let isSum = lhs.isSeparated && [.additionOperator, .subtractionOperator].contains(top.operation)
            let isMoved = isSum && (OperandKind(rhs.result) == .timespan || rhs.result.unitExpressionValue?.unit.identifier.unitType == .duration)
            if isSum, OperandKind(rhs.result) == .date { value.isSeparated = true } else if !isMoved { value = Value(result: .error(.Other)) }
        } else if separatesISODates, top.operation == .subtractionOperator, case .date = lhs.result, case .iso8601 = rhs.result {
            value.isSeparated = true
        }
        values.append(value)
    }

    private static func isComputed(_ operand: Operand) -> Bool {
        switch operand.type {
        case .variable: if case .decimal? = operand.token?.variable?.definition { true } else { false }
        case .subexpression: OperandKind(operand.result) == .decimal
        case .unitExpression: operand.token?.children.contains { $0.type == .variable } == true
        default: false
        }
    }

    /// A minus on a percentage right of a comparison, logical or bitwise operator keeps the percentage, which pairs with
    /// nothing there (`5 > -(2%)`, `5 && -(2%) + 1` are none, as `5 > 2%` is; `5 > -(2%) * 2` = true); elsewhere it is a
    /// decimal (`-(2%) > 5` = false, `5 > (-(2%))` = true).
    private func isPercentageMinusAfterTruthOperator(_ top: Pending, _ operand: Value) -> Bool {
        guard top.operation == .subtractionOperator, case .percentage = operand.result else { return false }
        return isAfterTruthOperator
    }

    /// Whether the operator left of the one being folded compares, joins booleans or works on bits.
    private var isAfterTruthOperator: Bool {
        guard let below = operators.last, !below.isPrefix else { return false }
        return Numeric.comparisons.contains(below.operation) || Numeric.bitwise.contains(below.operation)
            || below.operation == .logicalAndOperator || below.operation == .logicalOrOperator
    }

    /// A prefix on a valueless operand: `-` gives -1 (`-(1 2)`, `-tand()`, `-a` with `a` none, `-(2) ^ * 3` = -3),
    /// `!` on a bracket gives true (`!(1 2)`); `!a` and `+(1 2)` stay none.
    private func prefix(_ operation: TokenSubType, _ operand: Value) -> EvaluationResult {
        guard operand.result == .none, operand.operand != nil || operand.isDroppedPower || operand.isVoidOperation else { return Operation.prefix(operation, operand.result, in: evaluator.customization) }
        switch operation {
        // Nothing from two values keeps none right of a comparison, logical or bitwise operator (`5 > -(2%) mod 3` = 5).
        case .subtractionOperator: return operand.isVoidOperation && isAfterTruthOperator ? .none : .decimal(-1)
        case .logicalNotOperator where operand.operand?.type == .subexpression: return .boolean(true)
        default: return .none
        }
    }

    private static func isLogarithmError(_ side: Value) -> Bool {
        guard side.result == .error(.Infinity), let token = side.operand?.token, token.type == .functionExpression,
              let name = token.children.first(where: { $0.type == .functionName }),
              let function = MathFunction.named(name.stringValue[...]) ?? MathFunction.postfix(name.stringValue) else { return false }
        return [.log, .ln, .log10, .log2].contains(function)
    }

    private static func isError(_ result: EvaluationResult) -> Bool {
        if case .error = result { true } else { false }
    }

    private func apply(_ operation: TokenSubType, _ lhs: Value, _ rhs: Value) -> Value {
        let leftBare = lhs.operand?.convertedBareUnit.flatMap { Self.isBareSide(rhs) ? $0 : nil }
        let rightBare = rhs.operand?.convertedBareUnit.flatMap { Self.isBareSide(lhs) ? $0 : nil }
        guard leftBare != nil || rightBare != nil || lhs.amountResult != nil || rhs.amountResult != nil else {
            return amountApply(operation, lhs, rhs)
        }
        var bareLeft = leftBare.map { Value(result: $0) } ?? lhs, bareRight = rightBare.map { Value(result: $0) } ?? rhs
        bareLeft.amountResult = nil
        bareRight.amountResult = nil
        var value = amountApply(operation, bareLeft, bareRight)
        var amountLeft = lhs, amountRight = rhs
        amountLeft.result = lhs.amountResult ?? lhs.result
        amountRight.result = rhs.amountResult ?? rhs.result
        value.amountResult = amountApply(operation, amountLeft, amountRight).result
        return value
    }

    private func amountApply(_ operation: TokenSubType, _ lhs: Value, _ rhs: Value) -> Value {
        if rhs.placeholder == .trailing { return Value(result: lhs.result) }
        // A logarithm out of its domain is an error to any operation, unless an error comes before it; an overflowed number
        // or call is a NaN of the other side's kind (`ln(0) + 5x`, `5% + ln(0)`, `ln(0) | 13` = Error: ∞;
        // `1/0 + ln(0)` = Error: divide by zero; `fact(200) + 5x`, `2^10000 + 5x` = Error: ∞x).
        if Self.isLogarithmError(lhs) { return Value(result: lhs.result) }
        if Self.isLogarithmError(rhs), !Self.isError(lhs.result) { return Value(result: rhs.result) }
        if lhs.placeholder == .missing || rhs.placeholder == .missing {
            // A signed number split before `^` is no prefix operator.
            if operation == .powerOperator {
                return Value(result: .none, isDroppedPower: rhs.placeholder == .missing && lhs.operand?.isNegatedPowerBase != true)
            }
            if rhs.placeholder == .missing {
                return Value(result: operation == .subtractionOperator ? negatedOperand(lhs.result) : lhs.result, placeholder: lhs.placeholder)
            }
            if operation == .subtractionOperator, rhs.missingLeft {
                // A leading `- *` is `0 - (-b)`: `- * 5` = 5, `- * 0xff` = 255, `- * true` = 0, `- * 2x` = -2x.
                if case .multiplier = rhs.result { return Value(result: Operation.negate(rhs.result, in: evaluator.customization), missingLeft: true) }
                return Value(result: Operation.prefix(.subtractionOperator, ruleFiveNegated(rhs.result), in: evaluator.customization), missingLeft: true)
            }
            return Value(result: rhs.result, missingLeft: true)
        }
        // A bracketed date multiplied or divided is nothing, or the other value (`(12:30) * 5` is none, `(12:30) * 5 + 1` = 1,
        // `(12:30) * $5` = $5.00, `(12:30) * (today)` = 12:30 PM; `12:30 * 5` is an error).
        if [.multiplicationOperator, .divisionOperator].contains(operation), lhs.operand?.type == .subexpression, OperandKind(lhs.result) == .date {
            if rhs.result == .none { return Value(result: lhs.result) }
            return Value(result: Juxtaposition.isDateFactor(rhs.result) ? .none : rhs.result)
        }
        // A date written beside a number or amount a variable or bracket holds does not move: that value is the result (`k = 2`:
        // `March 1 + k days` = 2 days, `March 1 - (2) days` = -2 days, `k days + March 1` = 2 days; `March 1 + 2 * k days` = March 5).
        if operation == .additionOperator || operation == .subtractionOperator {
            if lhs.operand?.type == .datestamp, rhs.isComputed {
                return Value(result: operation == .subtractionOperator ? Operation.negate(rhs.result, in: evaluator.customization) : rhs.result, isComputed: true)
            }
            if operation == .additionOperator, rhs.operand?.type == .datestamp, lhs.isComputed { return Value(result: lhs.result, isComputed: true) }
        }
        let context = OperationOverride.Context(operation: operation, lhs: lhs.result, rhs: rhs.result, lhsOperand: lhs.operand, rhsOperand: rhs.operand,
                                                  rhsBindsDivision: rhs.operand?.bindsDivision == true || rhs.bindsDivision, customization: evaluator.customization)
        if let result = OperationOverride.first(context) { return Value(result: result) }
        // Section 2 rule 5 subtracts the negated right side (`7 - * 2` = 9); a multiplier is subtracted as it is (`7 - * 2x` = 5x).
        if operation == .subtractionOperator && rhs.missingLeft {
            if case .multiplier = rhs.result { return Value(result: Operation.binary(.subtractionOperator, lhs.result, rhs.result, in: evaluator.customization)) }
            return Value(result: Operation.binary(.subtractionOperator, lhs.result, ruleFiveNegated(rhs.result), in: evaluator.customization))
        }
        let result = Operation.binary(operation, lhs.result, rhs.result, in: evaluator.customization)
        var value = Value(result: result, missingLeft: lhs.missingLeft || lhs.operand?.isEmptySubexpression == true)
        // `-(true mod $3)` stays nothing.
        value.isVoidOperation = result == .none && ![lhs.result, rhs.result].contains { $0 == .none || OperandKind($0) == .boolean }
        return value
    }

    /// A number, a bare unit or an empty bracket, beside which a converted bare unit stays bare.
    private static func isBareSide(_ value: Value) -> Bool {
        if case .unit = value.result { return true }
        if value.operand?.convertedBareUnit != nil { return true }
        return [.decimal, .multiplier].contains(OperandKind(value.result)) || value.result == .none && value.operand?.isEmptySubexpression == true
    }

    private mutating func markOperation(explicit: Bool = true) {
        isOperation = true
        if explicit { isExplicit = true }
    }

    private mutating func countOperator() {
        clauseOperators += 1
        if clauseOperators > Self.operatorLimit { exceedsOperatorLimit = true }
    }

    private mutating func close() {
        reduceAll()
        if values.last?.isSeparated == true { values[values.count - 1].result = .none }
        clauseOperators = 0
        if let result = values.last?.$result {
            let operand = operands.count == 1 && !isOperation ? operands[0] : nil
            clauses.append(Clause(result: .none, isOperation: isOperation && isExplicit, operand: operand, isPlainPower: !isOperation && hasPlainPower,
                                  isVariableProduct: isOperation && !isExplicit, isAfterCast: startsAfterCast))
            clauses[clauses.count - 1].$result = result
        }
        startsAfterCast = false
        values.removeAll(keepingCapacity: true)
        operators.removeAll(keepingCapacity: true)
        operands.removeAll(keepingCapacity: true)
        isOperation = false
        isExplicit = false
        hasPlainPower = false
        isVoid = false
        isBridged = false
        slashDivisions = 0
        droppedJoin = nil
        expectsOperand = true
    }
}
