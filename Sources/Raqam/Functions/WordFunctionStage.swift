import Foundation

/// The word-function stage: end positions from the last token leftwards; at each end the first candidate in list order whose slots match
/// the tokens ending there wins; the match becomes one `wordFunction` token and the scan restarts from the new last token.
extension ParseContext {
    func wordFunctions(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.wordFunctions else { return tokens }
        guard WordFunctionMatcher.mayUseCandidates(tokens) else {
            var matcher = WordFunctionMatcher(context: self, list: CandidateList(builtIn: nil, host: SequenceIndex()))
            return matcher.run(tokens)
        }
        var matcher = WordFunctionMatcher(context: self, list: WordFunctionMatcher.candidates(self))
        return matcher.run(tokens)
    }
}

/// Compiled sequences in matching order, indexed by each sequence's rarest literal word.
struct SequenceIndex: Sendable {
    private var positioned: [Int: PrototypeSequence] = [:]
    private var frequency: [String: Int] = [:]
    /// Literal words between two `.type(.unit)` slots in a three-part prototype (`kg в g`).
    private var unitPairWords: Set<String> = []
    private var anchored: [String: [Int]] = [:]
    private var unanchored: [Int] = []

    var sequences: [PrototypeSequence] { positioned.sorted { $0.key < $1.key }.map(\.value) }

    mutating func insert(_ sequence: PrototypeSequence, at position: Int) {
        positioned[position] = sequence
        for word in sequence.words { frequency[word, default: 0] += 1 }
        if let anchor = sequence.words.min(by: { (frequency[$0]!, $0) < (frequency[$1]!, $1) }) {
            anchored[anchor, default: []].append(position)
        } else {
            unanchored.append(position)
        }
        let parts = sequence.prototypes.filter { $0 != .whitespace }
        if parts.count == 3, parts[0] == .type(.unit), parts[2] == .type(.unit), case .literal(let word) = parts[1] { unitPairWords.insert(word) }
    }

    func contained(in words: Set<String>) -> [PrototypeSequence] {
        var hits = unanchored
        for word in words { hits += anchored[word] ?? [] }
        hits.sort()
        return hits.lazy.map { self.positioned[$0]! }.filter { $0.words.allSatisfy(words.contains) }
    }

    func hasWord(_ word: String) -> Bool { frequency[word] != nil }

    func joinsUnits(_ word: String) -> Bool { unitPairWords.contains(word) }
}

/// The sequences a line is matched against: the built-in ones, then the host's.
struct CandidateList: Sendable {
    let builtIn: FunctionList?
    let host: SequenceIndex

    func contained(in words: Set<String>, _ context: ParseContext) -> [PrototypeSequence] {
        (builtIn?.contained(in: words, context) ?? []) + host.contained(in: words)
    }

    func hasWord(_ word: String, _ context: ParseContext) -> Bool {
        host.hasWord(word) || builtIn?.hasWord(word, context) == true
    }

    func joinsUnits(_ word: String, _ context: ParseContext) -> Bool {
        host.joinsUnits(word) || builtIn?.joinsUnits(word, context) == true
    }
}

struct WordFunctionMatcher {
    let context: ParseContext
    private let candidates: LazyCandidates
    var list: CandidateList { candidates.list }
    private var attempts = 0
    private var hasAmount = false
    private var hasDuration = false
    /// The run of list members the last greedy match walked in these tokens: every end inside it starts where it does.
    private var listRun: Range<Int>?
    /// The index in the matched tokens of the first amount or operator, kept across replacements: a zone match after one is not
    /// made, and a line without one would otherwise be read up to each window.
    private var firstAmountOrOperator: Int?
    /// The locations of the numbers that took the sign before them in the matched tokens (`signedNumbers(_:_:)`).
    private var signedNumbers: Set<Int> = []
    /// The types of the brackets of several parts in the matched tokens, by location.
    private var bracketTypes: [Int: BracketType] = [:]

    init(context: ParseContext, list: @autoclosure @escaping () -> CandidateList) {
        self.context = context
        candidates = LazyCandidates(list)
    }

    private final class LazyCandidates {
        private let make: () -> CandidateList
        lazy var list = make()

        init(_ make: @escaping () -> CandidateList) {
            self.make = make
        }
    }

    static let attemptLimit = 599

    /// `run` reads the candidates only for a converter or past `isWorthMatching`, and both need a key type somewhere in the
    /// tokens; `isWorthMatching` reads a reverse subtraction as a converter symbol.
    static func mayUseCandidates(_ tokens: [Token]) -> Bool {
        containsInTree(tokens) { keyTypes.contains($0.type) || $0.is(.operator, .reverseSubtractionOperator) }
    }

    /// Whether `test` holds for a token in the trees, descending into children where `descends` holds. Lists are visited
    /// whole, so no token is copied off a shared array.
    private static func containsInTree(_ tokens: [Token], descends: (Token) -> Bool = { _ in true }, _ test: (Token) -> Bool) -> Bool {
        var pending = [tokens]
        while let list = pending.popLast() {
            for token in list {
                if test(token) { return true }
                if token.subtokens != nil, descends(token) { pending.append(token.children) }
            }
        }
        return false
    }

    static func candidates(_ context: ParseContext) -> CandidateList {
        let builtIn = FunctionList.current(context.customization)
        let functions = context.customization.customFunctions
        guard !functions.isEmpty else { return CandidateList(builtIn: builtIn, host: SequenceIndex()) }
        let key = HostKey(functions: functions.withUnsafeBufferPointer { Int(bitPattern: $0.baseAddress) },
                          inputs: FunctionList.CompileInputs(context.customization), locale: LexicalLocale(context.customization.locale))
        if let cached = hosts.withLock({ $0[key]?.sequences }) { return CandidateList(builtIn: builtIn, host: cached) }
        var host = SequenceIndex()
        for (position, sequence) in custom(context).enumerated() { host.insert(sequence, at: position) }
        _ = hosts.withLock { $0.insert((functions, host), for: key) }
        return CandidateList(builtIn: builtIn, host: host)
    }

    private struct HostKey: Hashable {
        let functions: Int
        let inputs: FunctionList.CompileInputs
        let locale: LexicalLocale
    }

    /// Each entry holds its functions array, so that buffer stays shared and alive: a host that changes its functions gets a
    /// copy at a new address, and an equal address means the same functions, handlers included.
    private static let hosts = Mutex(LRUCache<HostKey, (functions: [CustomFunction], sequences: SequenceIndex)>(capacity: FunctionList.compileCacheCapacity))

    /// Mode 2: host functions after every built-in, each prototype before its aliases.
    private static func custom(_ context: ParseContext) -> [PrototypeSequence] {
        context.customization.customFunctions.flatMap { function in
            ([function.prototypeExpression] + (function.aliases ?? [])).compactMap { expression in
                compiled(expression, context).flatMap { $0.isEmpty ? nil : PrototypeSequence(producer: .custom(function), expression: expression, prototypes: $0) }
            }
        }
    }

    private struct CustomKey: Hashable {
        let inputs: FunctionList.CompileInputs
        let locale: LexicalLocale
        let expression: String
    }

    private static let compiledCustom = Mutex(GenerationalCache<CustomKey, [TokenPrototype]>(capacity: 1024))

    /// Host prototypes compile once per compile inputs and locale; the handler is bound per parse.
    private static func compiled(_ expression: String, _ context: ParseContext) -> [TokenPrototype]? {
        let key = CustomKey(inputs: FunctionList.CompileInputs(context.customization), locale: LexicalLocale(context.customization.locale), expression: expression)
        if let prototypes = compiledCustom.withLock({ $0[key] }) { return prototypes }
        guard let prototypes = PrototypeSequence.compile(expression, context) else { return nil }
        _ = compiledCustom.withLock { $0.insert(prototypes, for: key) }
        return prototypes
    }

    mutating func run(_ input: [Token]) -> [Token] {
        var holdsKey = false
        return run(input, &holdsKey)
    }

    /// Sets `holdsKey` when a key type is anywhere in `input`. A bracket reports to the level around it, so nested functions
    /// (`sin sin sin …`) are not walked again at every level.
    private mutating func run(_ input: [Token], _ holdsKey: inout Bool) -> [Token] {
        var holdsKeyHere = false
        let converters = Dictionary(input.filter { $0.type == .converter }.map { ($0.range.location, $0) }) { first, _ in first }
        var opened = TokenRewrite(input)
        for (index, token) in input.enumerated() {
            switch token.type {
            case .converter where !convertsBareUnit(token, after: opened.built.last { !$0.isWhitespace }):
                opened.append(contentsOf: token.children)
            case .subexpression:
                if let bracket = token.rebuilt(children: run(token.children, &holdsKeyHere)) { opened.append(bracket) } else { opened.keep(index) }
            case .functionExpression:
                let children = token.children.replacing { _, child in
                    if child.type == .subexpression { return child.rebuilt(children: run(child.children, &holdsKeyHere)) }
                    holdsKeyHere = holdsKeyHere || Self.holdsKeyType(child, context.vocabulary)
                    return nil
                }
                if let call = token.rebuilt(children: children) { opened.append(call) } else { opened.keep(index) }
            case .variable where token.variable == nil: opened.append(resolved(token))
            default: opened.keep(index)
            }
            if token.type != .subexpression, token.type != .functionExpression { holdsKeyHere = holdsKeyHere || Self.holdsKeyType(token, context.vocabulary) }
        }
        holdsKey = holdsKey || holdsKeyHere
        var tokens = opened.tokens
        guard holdsKeyHere, Self.isPastArithmetic(input, context.vocabulary), !holdsDatesAlone(tokens) else { return Self.restoring(converters, in: tokens, context.source) }
        var words = Set(Set(tokens.map(\.stringValue)).map { $0.lowercased() })
        for case let sign? in tokens.lazy.filter(\.isSpacedPercentage).map(\.children.last) { words.insert(sign.stringValue.lowercased()) }
        let sequences = list.contained(in: words, context)
        guard !sequences.isEmpty else { return Self.restoring(converters, in: tokens, context.source) }
        hasAmount = Self.hasAmount(input)
        var (amounts, folded) = variableAmounts(tokens, converters)
        hasAmount = hasAmount || !folded.isEmpty
        tokens = multipliers(resolutions(amounts, sequences)).replacing { _, token in defined(token) }
        let (signed, signs) = signedNumbers(tokens, sequences)
        tokens = signed
        signedNumbers = Set(signs.keys)
        folded.merge(signs) { first, _ in first }
        tokens = countedNumbers(tokens, sequences) ?? changedPercentages(tokens, sequences) ?? monthlyLoans(tokens, sequences) ?? tokens
        bracketTypes = Dictionary(tokens.compactMap { token in
            guard token.type == .subexpression else { return nil }
            let part = Self.unwrapped(token)
            return BracketType(bracket: part).map { (part.range.location, $0) }
        }, uniquingKeysWith: { first, _ in first })
        // Read only beside a plain fraction, which no replacement below makes.
        hasDuration = tokens.contains(where: \.isPlainFraction) && Self.hasDuration(input, UnitList.current(context.customization))
        if let (amounts, years) = yearAmounts(tokens, sequences) {
            tokens = amounts
            folded.merge(years) { first, _ in first }
        }
        var unmade: Set<Int> = []
        firstAmountOrOperator = tokens.firstIndex(where: Self.isAmountOrOperator)
        while let match = firstMatch(tokens, sequences) {
            let replacement: [Token]
            if Self.hasForeignUnit(match.sequence, match.children) {
                replacement = match.children.map { $0.type == .datestamp ? $0 : $0.asWord }
                if let last = replacement.last(where: { $0.type == .wordComment }) { unmade.insert(last.range.location) }
            } else {
                replacement = [token(match.sequence, match.children)]
                // The `for` that multiplied the frame rate is a word once the rate is the function's (`100 frames at 24 frames/s for 5` = 5).
                if match.sequence.identifier == .framesToFrametime, match.children.last?.type == .rate,
                   let next = tokens[(match.last + 1)...].firstIndex(where: { !$0.isWhitespace }), tokens[next].isPrepositionOperator {
                    tokens[next] = tokens[next].asWord
                }
            }
            tokens.replaceSubrange(match.first...match.last, with: replacement)
            if let first = firstAmountOrOperator, first >= match.first {
                let replaced = match.first..<(match.first + replacement.count)
                firstAmountOrOperator = tokens[replaced].firstIndex(where: Self.isAmountOrOperator)
                    ?? (first > match.last ? first - (match.last - match.first + 1) + replacement.count : tokens[replaced.upperBound...].firstIndex(where: Self.isAmountOrOperator))
            }
        }
        let exhausted = attempts >= Self.attemptLimit
        tokens = SavingsBalance.joined(tokens, context.source)
        // The restored tokens before a converter only grow from one call to the next, so each call reads only the new ones.
        var scanned = 0
        var hasDateOrConverter = false
        func holdsDateOrConverter(_ before: ArraySlice<Token>) -> Bool {
            hasDateOrConverter = hasDateOrConverter || before.dropFirst(scanned).contains { $0.type == .converter || TokenPrototype.type(.datestamp).matches($0) }
            scanned = before.count
            return hasDateOrConverter
        }
        let unfolded = tokens.splicing { _, token in token.type == .resolution ? token.children : token.type == .unitExpression || token.type == .number ? folded[token.range.location] : nil }
        return Self.amountTargetsAsWords(Self.restoring(converters, in: unfolded, context.source) { converter, before in
            let previous = before.last { !$0.isWhitespace }
            return previous.map { $0.type == .wordComment && unmade.contains($0.range.location) } == true
                || exhausted && converter.converterIdentifier == .toTimezone && ![.datestamp, .wordFunction, .converter].contains(previous?.type)
                    && !holdsDateOrConverter(before)
        })
    }

    /// `in` or `as` before an amount converts a value, not a word function: there it is a word and the amount stands alone (`half of
    /// $10 in EUR 2` = €2.00, `5 as GBP in JPY 1.5 as EUR 1/2` = €0.50).
    private static func amountTargetsAsWords(_ tokens: [Token]) -> [Token] {
        tokens.splicing { index, token in
            guard token.converterIdentifier == .toUnitExpression, token.children.first?.type == .converterSymbol,
                  tokens[..<index].last(where: { !$0.isWhitespace })?.type == .wordFunction else { return nil }
            return [token.children[0].asWord] + token.children.dropFirst()
        }
    }

    /// A variable holding a number and the unit after it are one amount before matching (`qty = 6`: `qty USD on 7` = 85.7142857143%, `qty
    /// kg as a % of 12 kg` = 50%); the variables stage folds them only later. An amount no match takes goes back to its parts, keyed here
    /// by its location.
    private func variableAmounts(_ tokens: [Token], _ converters: [Int: Token]) -> ([Token], [Int: [Token]]) {
        var result = TokenRewrite(tokens)
        var folded: [Int: [Token]] = [:]
        var index = 0
        while index < tokens.count {
            let variable = tokens[index]
            guard variable.type == .variable, case .decimal(let number)? = variable.variable?.definition,
                  let end = tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }), tokens[end].type == .unit,
                  case .unit(let unit)? = tokens[end].value, converters[tokens[end].range.location]?.children.count == 1 else {
                result.keep(index)
                index += 1
                continue
            }
            let sign = Self.leadingSign(&result)
            let parts = sign + tokens[index...end]
            let value = UnitExpression(value: sign.isEmpty ? number : -number, unit: unit)
            let amount = context.source.token(.unitExpression, spanning: parts, metadata: TokenMetadata(value: .unitExpression(value)))
            folded[amount.range.location] = parts
            result.append(amount)
            index = end + 1
        }
        return (result.tokens, folded)
    }

    /// A minus between a function's own word and a number is the number's sign in the slot after that word (`remainder of 17 divided by -5`
    /// = -3, `5 choose -1` = 0). After any other word or a value it subtracts (`5 choose 3 - 1` = 9), and a number no match takes goes back
    /// to its parts, keyed here by its location.
    private func signedNumbers(_ tokens: [Token], _ sequences: [PrototypeSequence]) -> ([Token], [Int: [Token]]) {
        let isWord = { (token: Token) in token.type == .wordComment || token.type == .unidentified }
        let next = { (index: Int) in tokens[(index + 1)...].firstIndex { !$0.isWhitespace } }
        guard tokens.indices.contains(where: { index in
            isWord(tokens[index]) && next(index).map { tokens[$0].is(.operator, .subtractionOperator) } == true
        }) else { return (tokens, [:]) }
        let words = Set(sequences.flatMap(\.wordsBeforeNumbers))
        var result = TokenRewrite(tokens)
        var folded: [Int: [Token]] = [:]
        var index = 0
        while index < tokens.count {
            guard tokens[index].is(.operator, .subtractionOperator), let word = result.built.last(where: { !$0.isWhitespace }),
                  isWord(word), words.contains(word.stringValue.lowercased()),
                  let end = next(index), tokens[end].type == .number, tokens[end].children.first?.type != .operator, let value = tokens[end].value?.decimalValue else {
                result.keep(index)
                index += 1
                continue
            }
            let parts = Array(tokens[index...end])
            let number = context.source.token(.number, .decimalNumber, spanning: parts, metadata: TokenMetadata(value: .decimal(-value)))
            folded[number.range.location] = parts
            result.append(number)
            index = end + 1
        }
        return (result.tokens, folded)
    }

    /// The noun a number counts is no word of the phrase (`1000 people growing 3% a year for 10 years`, `12 cans at 3 for $5`), where the
    /// phrase then matches with it: `1000 loan at 5% for 2 years` is a loan.
    private func countedNumbers(_ tokens: [Token], _ sequences: [PrototypeSequence]) -> [Token]? {
        let growths = sequences.filter { Self.amountGrowthFunctions.contains($0.identifier) }, packs = sequences.filter { $0.identifier == .priceAtPackPrice }
        guard !growths.isEmpty || !packs.isEmpty else { return nil }
        let words = Set(growths.flatMap(\.words)), packWords = Set(packs.flatMap(\.words))
        let isWord = { (index: Int) in tokens.indices.contains(index) && tokens[index].type == .wordComment }
        let joinsGrowth = { (index: Int) in isWord(index) && words.contains(tokens[index].stringValue.lowercased()) }
        let joinsPack = { (index: Int) in
            !packs.isEmpty && tokens.indices.contains(index) && (packWords.contains(tokens[index].stringValue.lowercased()) || tokens[index].is(.prepositionWord, .prepositionWordAt))
        }
        guard let index = tokens.indices.first(where: { index in
            tokens[index].type == .number && isWord(index + 2) && !words.contains(tokens[index + 2].stringValue.lowercased()) && (joinsGrowth(index + 4) || joinsPack(index + 4))
        }), let value = tokens[index].value?.decimalValue else { return nil }
        var counted = tokens
        let number = context.source.token(.number, .decimalNumber, spanning: Array(tokens[index...index + 2]), metadata: TokenMetadata(value: .decimal(value)))
        counted.replaceSubrange(index...index + 2, with: [number])
        var trial = self
        return [joinsGrowth(index + 4) ? growths : [], packs].contains { candidates in
            !candidates.isEmpty && trial.firstMatch(counted, candidates).map { $0.children.contains { $0.range == number.range } } == true
        } ? counted : nil
    }

    /// The percent word after the second of two amounts belongs to the change (`120 to 150 percent change`, `from 120 to 150 percent
    /// increase` = 25%). Without `from`, an increase is one between two percentages (`5 to 10 percent increase` = 10%).
    private func changedPercentages(_ tokens: [Token], _ sequences: [PrototypeSequence]) -> [Token]? {
        let changes = sequences.filter { $0.identifier == .xToYIsWhatPercentage }
        guard !changes.isEmpty, tokens.contains(where: \.isSpacedPercentage) else { return nil }
        let split = tokens.splicing { _, token in token.isSpacedPercentage ? token.children : nil }
        var trial = self
        guard let match = trial.firstMatch(split, changes) else { return nil }
        let isChange = match.sequence.words.contains { ["change", "difference"].contains($0) }
        let startsWithFrom = match.children.first?.type == .wordComment || split[..<match.first].last { !$0.isWhitespace }?.is(.prepositionWord, .prepositionWordFrom) == true
        return isChange || startsWithFrom ? split : nil
    }

    /// `a month` after a loan's term or after the word loan asks for the monthly payment, which the phrase means without it (`$200000 loan at 5% for 30
    /// years a month`, `$10000 loan per month for 2 years at 5%`).
    private func monthlyLoans(_ tokens: [Token], _ sequences: [PrototypeSequence]) -> [Token]? {
        let loans = sequences.filter { $0.identifier == .periodicLoanRepayment }
        guard !loans.isEmpty else { return nil }
        let isMonth = { (token: Token?) in token?.value?.unitValue?.identifier == .months }
        let split = tokens.splicing { _, token in
            guard token.type == .rate, isMonth(token.children.last), let term = token.children.first, term.value?.unitExpressionValue?.unit.unitType == .duration else { return nil }
            return [term] + token.children.dropFirst().map { $0.isWhitespace ? $0 : $0.asWord }
        }
        var monthly = TokenRewrite(split)
        var index = 0
        while index < split.count {
            if split[index].type == .wordComment, index + 4 < split.count, split[index + 2].is(.operator, .divisionOperator), split[index + 4].type == .unit, isMonth(split[index + 4]) {
                monthly.append(Token(type: .wordComment, stringValue: split[index].stringValue, range: context.source.token(.wordComment, spanning: Array(split[index...index + 4])).range))
                index += 5
            } else {
                monthly.keep(index)
                index += 1
            }
        }
        guard monthly.tokens.count != tokens.count else { return nil }
        var trial = self
        return trial.firstMatch(monthly.tokens, loans) == nil ? nil : monthly.tokens
    }

    /// The time of a linear change has no use for the year the dates stage read in the amount after `to` (`time from 2 kg to
    /// 1000 kg at 1 kg/day`): when that function takes them, they are the amount again. Any other line keeps the year (`hours to
    /// 3000 kg`).
    private func yearAmounts(_ tokens: [Token], _ sequences: [PrototypeSequence]) -> (tokens: [Token], folded: [Int: [Token]])? {
        let linear = sequences.filter { $0.identifier == .timeRequiredForLinearChange }
        guard !linear.isEmpty else { return nil }
        var result = TokenRewrite(tokens)
        var folded: [Int: [Token]] = [:]
        var index = 0
        while index < tokens.count {
            guard tokens[index].isNakedYear, let number = tokens[index].children[0].value?.decimalValue,
                  let end = tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }), case .unit(let unit)? = tokens[end].value,
                  result.built.last(where: { !$0.isWhitespace }).map(isTo) == true else {
                result.keep(index)
                index += 1
                continue
            }
            let parts = [tokens[index].children[0]] + tokens[(index + 1)..<end] + [tokens[end]]
            let amount = context.source.token(.unitExpression, spanning: parts, metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: number, unit: unit))))
            folded[amount.range.location] = Array(tokens[index...end])
            result.append(amount)
            index = end + 1
        }
        guard !folded.isEmpty else { return nil }
        var trial = self
        return trial.firstMatch(result.tokens, linear) == nil ? nil : (result.tokens, folded)
    }

    /// A `-` at the start, after an operator or after an open bracket belongs to the amount (`-qty kg on 7`, `5 * - qty kg on 7`);
    /// it and the whitespace after it are taken off `result`.
    private static func leadingSign(_ result: inout TokenRewrite) -> [Token] {
        var taken: [Token] = []
        while let last = result.built.last, last.isWhitespace {
            taken.insert(last, at: 0)
            result.removeLast()
        }
        guard let sign = result.built.last, sign.is(.operator, .subtractionOperator) else {
            result.append(contentsOf: taken)
            return []
        }
        let before = result.built.dropLast().last { !$0.isWhitespace }
        guard before == nil || before?.type == .operator || before?.is(.bracket, .openBracket) == true else {
            result.append(contentsOf: taken)
            return []
        }
        result.removeLast()
        return [sign] + taken
    }

    /// A product of two numbers (`2560x1440`, `2560 * 1440`, `2560×1440`) is a resolution only while a `__resolution` slot
    /// can take it, or while the line holds an amount, so neither number fills another slot (`5 * 10 off $20` = 50); one that fills
    /// no slot goes back to its parts (`2560x1440` = 3,686,400).
    private func resolutions(_ tokens: [Token], _ sequences: [PrototypeSequence]) -> [Token] {
        guard hasAmount || sequences.contains(where: { $0.prototypes.contains(.type(.resolution)) }) else { return tokens }
        let next = { (index: Int) in tokens[(index + 1)...].firstIndex { !$0.isWhitespace } }
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            if Self.numbers.contains(tokens[index].type), let width = TokenEvaluator.numberValue(tokens[index])?.decimalValue,
               let sign = next(index), tokens[sign].is(.operator, .multiplicationOperator),
               let last = next(sign), Self.numbers.contains(tokens[last].type), let height = TokenEvaluator.numberValue(tokens[last])?.decimalValue {
                let value = EvaluationResult.resolution(Resolution(width: width, height: height))
                result.append(context.source.token(.resolution, spanning: Array(tokens[index...last]), metadata: TokenMetadata(value: value)))
                index = last + 1
            } else {
                result.keep(index)
                index += 1
            }
        }
        return result.tokens
    }

    private static let numbers: TokenTypes = [.number, .numberWord]

    /// `2x` forms before matching, so a multiplier fills no number slot (`half of 2x` = 2x, `sum of 2x, 3x` = 3x); the operators stage's
    /// rule, applied early.
    private func multipliers(_ tokens: [Token]) -> [Token] {
        var tokens = tokens
        var index = tokens.count - 1
        while index > 0 {
            defer { index -= 1 }
            let sign = tokens[index], number = tokens[index - 1]
            guard sign.is(.operator, .multiplicationOperator), sign.stringValue.lowercased() == "x", number.is(.number, .decimalNumber),
                  number.children.isEmpty || number.isNegativeNumber, number.range.upperBound == sign.range.location else { continue }
            if let next = tokens[(index + 1)...].first(where: { !$0.isWhitespace }),
               ParseContext.multiplierFollowers.contains(next.type) || next.type == .functionName && next.stringValue.allSatisfy(\.isSuperscript) { continue }
            tokens.replaceSubrange((index - 1)...index, with: [context.source.token(.multiplier, spanning: [number, sign])])
            index -= 1
        }
        return tokens
    }

    /// A unit-to-unit conversion after a bare unit stays whole, so its parts never fill slots (`cm in km`, `km in cm at
    /// ppi`, `exchange rate for USD to EUR`, `rate for USD to EUR in GBP`), unless its target is a prototype word (`cm
    /// to px @ ppi` = 0.3937007874 px). Two units side by side without a converter word open (fr `twice an hour` is
    /// cadenceCountPerPeriod under cadenceParsing, `an` being the year unit). A prototype of two bare units around the
    /// converter word opens it (ru `kg в g` = 0.001 kg, `время в EUR в USD` = €0.90).
    private func convertsBareUnit(_ converter: Token, after previous: Token?) -> Bool {
        guard converter.converterIdentifier == .toUnit, previous?.type == .unit, let symbol = converter.children.first(where: { $0.type == .converterSymbol }) else { return false }
        let between = symbol.stringValue.lowercased()
        if list.joinsUnits(between, context) { return false }
        guard let target = converter.children.last(where: { $0.type == .unit })?.stringValue.lowercased() else { return true }
        return !list.hasWord(target, context)
    }

    /// The early exit: a key type somewhere and a top level that is not plain arithmetic, so `100 减 7%` and `100 부터 7%` stay arithmetic.
    /// The units stage makes a converter word between two amounts a reverse subtraction (es `5 kg a 3 kg`) before this stage: it counts as
    /// one, so `100 W a 100 rpm` matches powerAtRotation. A unit the units stage made a converter by itself is still a unit there, so ru
    /// `неделя года` stays a conversion.
    static func isWorthMatching(_ tokens: [Token], vocabulary: Vocabulary? = nil) -> Bool {
        tokens.contains { holdsKeyType($0, vocabulary) } && isPastArithmetic(tokens, vocabulary)
    }

    /// Whether the token or one in its tree has a key type.
    private static func holdsKeyType(_ token: Token, _ vocabulary: Vocabulary?) -> Bool {
        keyTypes.contains(matchedType(token, vocabulary)) || token.subtokens != nil && token.children.contains { holdsKeyType($0, vocabulary) }
    }

    private static func isPastArithmetic(_ tokens: [Token], _ vocabulary: Vocabulary?) -> Bool {
        if tokens.count == 1, singleValueTypes.contains(tokens[0].type) { return false }
        return tokens.contains { !arithmeticTypes.contains($0.variableType ?? matchedType($0, vocabulary)) }
    }

    /// Whether the tokens are dates and month or weekday names alone. Every built-in function has a slot none of them fills, so
    /// such a line is done before the function list is compiled.
    private func holdsDatesAlone(_ tokens: [Token]) -> Bool {
        guard context.customization.customFunctions.isEmpty, tokens.allSatisfy({ $0.isWhitespace || Self.dateTypes.contains($0.type) }) else { return false }
        let words = DateWords.current(context.customization)
        return tokens.allSatisfy { token in
            token.isWhitespace || words.month(token.stringValue) != nil || words.weekday(token.stringValue) != nil
                || [.datestamp, .dateComponents].contains(token.type) && token.stringValue.contains(where: \.isASCIIDigit)
        }
    }

    static let dateTypes: TokenTypes = [.datestamp, .dateComponents, .dateWord, .wordComment, .unidentified]

    private static func matchedType(_ token: Token, _ vocabulary: Vocabulary?) -> TokenType {
        if token.type == .converter, token.converterIdentifier == .toUnit, token.children.count == 1 { return .unit }
        // `at` between two amounts became an operator in the units stage, too (`100 frames at 24 frames/s`).
        if token.type == .operator, TokenPrototype.subType(.prepositionWordAt).matches(token) { return .prepositionWord }
        return token.is(.operator, .reverseSubtractionOperator) && vocabulary?.fixture(token.stringValue[...])?.type == .converterSymbol ? .converterSymbol : token.type
    }

    /// A `__resolution` slot needs an amount somewhere in the line (a unit expression, compound unit expression or time
    /// span, currency amounts included): `5 kg and ppi of cm at 1920x1080` = 5,595.384212009 PPI, while `ppi of cm at
    /// 1920x1080`, `5 ppi of cm at 1920x1080` and `… and 5%` stay a product (2,073,600). Bare units in other typed slots
    /// need nothing (`5 speed of cm tyre at rpm`, `cm to px @ ppi`).
    /// In a line with a duration a plain fraction fills no slot (`3 for 100 years at 1/2` = 0.5, `1/2 of 3 years` = 0.5,
    /// `1/2 of 10 and 3 years` = 0.5, a bare unit too, the statistic `min` included: `time from 20 to 30 at 1/2 every year` = 0.5, `min of 1/2` = 1); a mixed one does (`3 1/2 of 3 years` is percentOf), and a date does not count
    /// (`1/2 of 10 in 2030` = 5), nor does a rate's unit (`investment required for $5/hour at 1/2`). A relative date
    /// ending in a duration word counts (`what will 100 be worth in next year with 2/3 inflation` = 0.6666666667).
    static func hasDuration(_ tokens: [Token], _ units: UnitList) -> Bool {
        containsInTree(tokens, descends: { $0.type != .rate }) { token in
            token.type == .timespan || [.unitExpression, .compoundUnitExpression].contains(token.type) && token.value?.unitExpressionValue?.unit.unitType == .duration
                || token.type == .unit && token.value?.unitValue?.unitType == .duration || token.type == .statisticType && token.stringValue.lowercased() == "min"
                || token.type == .dateComponents && lastWord(token.stringValue).flatMap({ units.unit(String($0)) })?.unitType == .duration
        }
    }

    private static func lastWord(_ text: String) -> Substring? {
        guard let last = text.lastIndex(where: { $0 != " " }) else { return nil }
        let head = text[..<last]
        return text[(head.lastIndex(of: " ").map(text.index(after:)) ?? text.startIndex)...last]
    }

    static func hasAmount(_ tokens: [Token]) -> Bool {
        containsInTree(tokens) { [.unitExpression, .compoundUnitExpression, .timespan].contains($0.type) }
    }

    private static let keyTypes: TokenTypes = [
        .wordComment, .datestamp, .converter, .unit, .unixTimestamp, .timezone, .customType, .converterSymbol, .statisticType, .hashtag,
        .prepositionWord, .grammarPossessiveWord,
    ]
    private static let singleValueTypes: TokenTypes = [
        .number, .percentage, .salesTax, .unitExpression, .rate, .datestamp, .unixTimestamp, .timespan, .fraction, .boolean, .multiplier,
        .iso8601, .laptime, .frametime, .datespan, .list, .gpsCoordinates, .pace, .degreesMinutesSeconds, .unitRange, .pitch, .statisticType,
        .literal, .pending, .failed, .error, .cadence,
    ]
    private static let arithmeticTypes: TokenTypes = [
        .number, .timespan, .rate, .unitExpression, .whitespace, .operator, .unit, .percentage, .datestamp, .compoundUnitExpression,
    ]

    /// The lexer types a declared name as a variable; the variables stage runs after this one, so the slot needs the
    /// variable now (`20% of b`, `x = 20%` filling `__percentage`).
    private func resolved(_ token: Token) -> Token {
        guard let variable = context.variables[token.stringValue] else { return token }
        var token = token
        token.metadata = TokenMetadata(variable: variable)
        return token
    }

    /// A host variable given as text (`Variable(name: "b", value: "10")`) fills slots by the type of its value, which the
    /// evaluator would compute later anyway.
    private func defined(_ token: Token) -> Token? {
        guard token.type == .variable, var variable = token.variable, variable.definition == nil, let text = variable.value, !text.isEmpty else { return nil }
        variable.definition = Engine(customization: context.customization).run(text, variables: VariableList(), commenting: context.commenting, mode: .synchronous).result
        var token = token
        token.metadata?.variable = variable
        return token
    }

    private struct Match {
        let sequence: PrototypeSequence
        let first: Int
        let last: Int
        let children: [Token]
    }

    /// Whitespace is part of the window: `half of(20)` and `20%of 50` do not match, `half of 20` does.
    private mutating func firstMatch(_ tokens: [Token], _ sequences: [PrototypeSequence]) -> Match? {
        var end = tokens.count - 1
        listRun = nil
        while end >= 0, attempts < Self.attemptLimit {
            attempts += 1
            for sequence in sequences {
                if let match = sequence.isGreedy ? greedyMatch(sequence, tokens, end) : match(sequence, tokens, end) { return match }
            }
            end -= 1
        }
        return nil
    }

    private func match(_ sequence: PrototypeSequence, _ tokens: [Token], _ end: Int) -> Match? {
        let first = end - sequence.prototypes.count + 1
        guard first >= 0, !(tokens[first].type == .number && signedNumbers.contains(tokens[first].range.location)) else { return nil }
        var window = tokens[first...end]
        if sequence.readsZone, window.contains(where: \.isDemotedHour) {
            window = window.map { $0.isDemotedHour ? $0.retyped(.unit) : $0 }[...]
        } else if sequence.isGrowth, window.contains(where: \.isNakedYear) {
            let prototypes = sequence.prototypes, tokens = Array(window)
            window = tokens.indices.map { prototypes[$0] == .arithmeticEntity && tokens[$0].isNakedYear && isPairedYear(tokens, $0) ? tokens[$0].children[0] : tokens[$0] }[...]
        } else if sequence.takesYearlyRate, let rate = window.firstIndex(where: { $0.is(.rate, .percentageRate) }) {
            // `$500 at 7% per year for 10 years`: the rate fills the slot of the percentage.
            let slot = sequence.prototypes.startIndex + rate - first
            guard sequence.prototypes[slot] == .type(.percentage), matches(sequence.prototypes[..<slot], window[..<rate]),
                  matches(sequence.prototypes[(slot + 1)...], window[(rate + 1)...]) else { return nil }
            return match(sequence, tokens, first...end, Array(window))
        } else if sequence.identifier == .nthRoot, sequence.prototypes[0] == .arithmeticEntity, tokens[first].isOrdinal {
            // The degree before the root word is an ordinal too (`5th root of 32`, `fifth root of 32`).
            guard matches(sequence.prototypes.dropFirst(), tokens[(first + 1)...end]) else { return nil }
            return match(sequence, tokens, first...end, Array(window))
        }
        return matches(sequence.prototypes[...], window) ? match(sequence, tokens, first...end, Array(window)) : nil
    }

    private func match(_ sequence: PrototypeSequence, _ tokens: [Token], _ range: ClosedRange<Int>, _ window: [Token]) -> Match? {
        let (first, end) = (range.lowerBound, range.upperBound)
        if !context.customization.featureFlags.calendarCalculations, Self.timezoneFunctions.contains(sequence.identifier),
           window.contains(where: { $0.type == .timezone && !(Self.zoneFunctions.contains(sequence.identifier) && isUnitWordZone($0)) }) { return nil }
        if !hasAmount, sequence.prototypes.contains(.type(.resolution)) { return nil }
        if hasDuration, window.contains(where: \.isPlainFraction) { return nil }
        if sequence.identifier == .rateForADuration, window.contains(where: { $0.is(.rate, .percentageRate) }), isAfterWord(tokens, first) { return nil }
        if Self.twoPlaceFunctions.contains(sequence.identifier), window.contains(where: isUnitWordPlace) { return nil }
        if sequence.identifier == .differenceBetweenTimezones, window.filter(isUnitWordZone).count > 1 { return nil }
        if sequence.identifier == .timeAfterCalendarUnit, window.contains(where: isUnitWordZone) { return nil }
        if Self.isBareNthWeekday(sequence), !tokens[..<first].contains(where: { !$0.isWhitespace }), !tokens[(end + 1)...].contains(where: { !$0.isWhitespace }) {
            return nil
        }
        if Self.intervals.contains(sequence.identifier), (first...end).contains(where: { WeakDates.isUnanchoredMonth(tokens, $0) }) { return nil }
        if !Self.takesAnyUnit(sequence, convertedAfter: tokens[(end + 1)...].first { !$0.isWhitespace }.map { [.converter, .converterSymbol].contains($0.type) } == true),
           Self.hasForeignUnit(sequence, window) { return nil }
        if Self.hasForeignUnit(sequence, window), let start = firstAmountOrOperator, start < first { return nil }
        return Match(sequence: sequence, first: first, last: end, children: window)
    }

    /// `$500 at 7% per year for 10 years`: a rate after words belongs to the amount before them, `7% per year for 10 years` alone is 70%.
    private func isAfterWord(_ tokens: [Token], _ index: Int) -> Bool {
        tokens[..<index].last { !$0.isWhitespace }.map { !$0.isArithmeticOperator } ?? false
    }

    private func matches(_ prototypes: ArraySlice<TokenPrototype>, _ window: ArraySlice<Token>) -> Bool {
        for offset in 0..<prototypes.count where !matches(prototypes[prototypes.startIndex + offset], window[window.startIndex + offset]) { return false }
        return true
    }

    private func matches(_ prototype: TokenPrototype, _ token: Token) -> Bool {
        guard token.type == .subexpression else { return prototype.matches(token) }
        let part = Self.unwrapped(token)
        guard part.type == .subexpression else { return prototype.matches(part) && !part.isBareMonth }
        return bracketTypes[part.range.location].map(prototype.matches) == true
    }

    /// Matches a sequence with a list slot. In a line with a duration a plain fraction's numbers are items (`min of 1/2, 3` = 1, `average of
    /// 1/2, 3 and 2 min` = 2 min; `max of 1/2, 3` is no list). `__list` takes the longest run of values and separators (spaces, `,`, `;`,
    /// `and`, `or`) ending before the slots after it, less its leading spaces (`sum of 1 2; 3` = 6; one value is a list: `count of 5` = 1;
    /// separators alone are an empty list: `sum and` is none, `count and 3` = 1); the slots before it match the tokens before the run (ja
    /// `2, 5, 9 の sum` = 16).
    private mutating func greedyMatch(_ sequence: PrototypeSequence, _ tokens: [Token], _ end: Int) -> Match? {
        guard let slot = sequence.prototypes.firstIndex(of: .list) else { return nil }
        let prefix = sequence.prototypes[..<slot], suffix = sequence.prototypes[(slot + 1)...]
        let last = end - suffix.count
        guard last >= 0, matches(suffix, tokens[(last + 1)..<(end + 1)]) else { return nil }
        var start = last + 1
        if let run = listRun, run.contains(last) {
            start = run.lowerBound
        } else {
            while start > 0, Self.isListItem(tokens[start - 1]) || Self.isListSeparator(tokens[start - 1]) || hasDuration && tokens[start - 1].isPlainFraction { start -= 1 }
            listRun = start..<(last + 1)
        }
        while start <= last, tokens[start].isWhitespace { start += 1 }
        guard start <= last else { return nil }
        let first = start - prefix.count
        guard first >= 0, matches(prefix, tokens[first..<start]) else { return nil }
        let members = tokens[start...last].flatMap { $0.isPlainFraction ? $0.children : [$0] }
        let list = context.source.token(.list, spanning: context.preservesAllTokenTypes ? members : Demotion.demote(members))
        return Match(sequence: sequence, first: first, last: end, children: Array(tokens[first..<start]) + [list] + Array(tokens[(last + 1)..<(end + 1)]))
    }

    /// A year next to the locale's "to" word is a number in a growth slot (`time from 2000 to 2010 at 5% every year`, es
    /// `year de 2000 a 2010 a 2 cada year` = 5 años, it `days da 2000 a 2010 al 5/year`); de `bis` is not that word (`zeit von
    /// 20 bis 2010 bei -5 alle -90 min` keeps the date). A year before "to" and a negative number or a bracket stays a
    /// date (`growth every year from 5000 to -1 over 5 years` = -2,973.791255125 years, `time from 2000 to (-1) at 7% every
    /// year` = 7%; above 5000 the dates stage makes no year).
    private func isPairedYear(_ window: [Token], _ index: Int) -> Bool {
        let before = window[..<index].last { !$0.isWhitespace }
        let after = window[(index + 1)...].filter { !$0.isWhitespace }.prefix(2)
        guard before.map(isTo) == true || after.first.map(isTo) == true else { return false }
        guard after.count == 2, isTo(after[after.startIndex]) else { return true }
        let next = after[after.startIndex + 1]
        return !(next.isNegativeNumber || next.type == .subexpression)
    }

    private func isTo(_ token: Token) -> Bool {
        context.vocabulary.fixture(token.stringValue[...])?.subType == .converterSymbolTo
    }

    static let growthFunctions: Set<FunctionIdentifier?> = [
        .growthOverExponentialChange, .timeRequiredForExponentialChange, .timeRequiredForLinearChange, .exponentialGrowth, .exponentialDecay,
    ]

    private static let amountGrowthFunctions: Set<FunctionIdentifier?> = [.exponentialGrowth, .exponentialDecay, .compoundInterest]

    static let yearlyRateFunctions: Set<FunctionIdentifier?> = [
        .compoundInterest, .compoundInterestSansPrincipal, .periodicLoanRepayment, .totalLoanRepayment, .totalInterestOnLoanRepayment, .periodicInterestOnLoanRepayment, .presentValue,
    ]

    /// The `__unit` variants of these take an hour word the units stage demoted, as a unit (`time in HR`, `time in
    /// hours`; `time in ms` and `time in min` stay words).
    static let zoneFunctions: Set<FunctionIdentifier?> = [.timeInTimezone, .dateInTimezone]

    /// Those that read a time zone, which without calendar calculations is a word (`time in Tokyo`, `sunset in mi`) unless `time in` or
    /// `date in` reads one that names a unit too (`time in mi`).
    private static let timezoneFunctions: Set<FunctionIdentifier?> = [
        .timeInTimezone, .correspondingTimeInTimezone, .dateInTimezone, .differenceBetweenTimezones, .differenceBetweenHereAndTimezone,
        .sunrise, .sunset, .sunlightHours,
    ]

    /// Only `__unit time`, `__unit date` and `time in __unit` take a unit other than hours, and that match is unmade: its
    /// window but a date in it, and the converter right after it, turn to words (`kg time in g`, `time in EUR in USD`,
    /// `(time in St. Petersburg)` are words; `kg time + 5 kg in g` = 5,000 g, `time in kg now to minutes` = 930 min, de
    /// `zeit in ct + 1` = 1). `time __unit`, `time at __unit`, `date in __unit`, and outside English `time in __unit`
    /// before a converter, leave the unit to convert (`time at MW in kW` = 0.001 MW, de `zeit in kg in g` = 0.001 kg, de
    /// `kg zeit in g` is none). With an amount or operator anywhere before it the match is not made (`(5) kg time in g` = 5,000 g,
    /// `5 time in EUR in USD` = $5.56, `sqrt(4) kg time in g` = 2,000 g, `5 * kg time` = 5 kg, `5 foo kg time in g` = 5 g,
    /// `5 + kg time in g`, `true + time in kg in g` and `- time in kg` are none, fr `(5) megawatt heure en J` is incompatible units).
    private static func hasForeignUnit(_ sequence: PrototypeSequence, _ window: [Token]) -> Bool {
        zoneFunctions.contains(sequence.identifier)
            && zip(sequence.prototypes, window).contains { $0 == .type(.unit) && $1.type == .unit && $1.value?.unitValue?.identifier != .hours }
    }

    private static func takesAnyUnit(_ sequence: PrototypeSequence, convertedAfter: Bool) -> Bool {
        guard let index = sequence.prototypes.firstIndex(of: .type(.unit)) else { return false }
        return index == 0 || sequence.identifier == .timeInTimezone && sequence.prototypes[..<index].last(where: { $0 != .whitespace }) == .literal("in")
            && (StaticResources.vocabularyLanguage == "en" || !convertedAfter)
    }

    /// A unit word named as a place (only in a time slot, `isTimeSlot`) fills no place slot of these: `time in MN
    /// when it's 9am in LED` is timeInTimezone, `time in mo when it is 3pm` too; a state code that is no unit does (`time
    /// in TX when it is 3pm`, `time difference between London and ks`), and so does a zone code (`time in ct when it is 3pm`).
    /// `time in mi in 2 hours` is weekdayAfterTimespan around `time in mi`, not timeAfterCalendarUnit. A zone that is also a unit
    /// takes no time after a span either (`time in ct in 2 hours` is none, `time in EST in 2 hours` = 1:30 PM).
    private func isUnitWordPlace(_ token: Token) -> Bool {
        let options = context.customization.featureFlags.timeZoneParsingOptions
        return token.type == .timezone && token.value?.placeValue != nil && UnitList.current(context.customization).unit(token.stringValue) != nil
            && TimeZones.abbreviation(token.stringValue, options: options) == nil
    }

    /// Two zone codes that are both unit words make no time difference (`time difference between ct and pt`, `… CT and
    /// PT`, `… ct and ct` stay words; `… ct and EST`, `… London and pt`, `… et and pt` match).
    private func isUnitWordZone(_ token: Token) -> Bool {
        let units = UnitList.current(context.customization)
        return token.type == .timezone && (units.unit(token.stringValue) ?? units.unit(token.stringValue.lowercased())) != nil
    }

    /// The bare `__ordinal __weekday` cadence matches only beside something else: `2nd friday foo` and `foo 3rd monday bar`
    /// are cadences, `2nd friday` and `(2nd friday)` stay words; `every 2nd tuesday` matches alone.
    private static let intervals: Set<FunctionIdentifier?> = [.intervalBetweenDates, .inclusiveIntervalBetweenDates]

    private static func isBareNthWeekday(_ sequence: PrototypeSequence) -> Bool {
        sequence.identifier == .cadenceNthWeekdayOfMonth && !sequence.expression.hasPrefix("every ") && !sequence.expression.hasSuffix(" of the month")
    }

    private static let amounts: TokenTypes = [.number, .unitExpression, .subexpression, .functionExpression]

    private static func isAmountOrOperator(_ token: Token) -> Bool {
        amounts.contains(token.type) || token.type == .operator
    }

    private static let twoPlaceFunctions: Set<FunctionIdentifier?> = [.differenceBetweenTimezones, .correspondingTimeInTimezone, .timeAfterCalendarUnit]

    private static let listItems: TokenTypes = [.number, .numberWord, .percentage, .unitExpression, .rate, .timespan, .subexpression, .boolean, .legacyQuotationComment]

    static func isListItem(_ token: Token) -> Bool {
        listItems.contains(token.variableType ?? token.type)
    }

    private static func isListSeparator(_ token: Token) -> Bool {
        token.isWhitespace || [.comma, .semicolon].contains(token.type) || token.type == .conjunctionWord
    }

    /// A bracket around one token stands for that token: `(20%) of 50` fills `__percentage`.
    static func unwrapped(_ token: Token) -> Token {
        guard token.type == .subexpression else { return token }
        let inner = token.children.filter { !$0.isWhitespace && $0.type != .bracket }
        return inner.count == 1 ? unwrapped(inner[0]) : token
    }

    private func token(_ sequence: PrototypeSequence, _ children: [Token]) -> Token {
        let subType: TokenSubType = sequence.identifier == nil ? .customWordFunction : .builtInWordFunction
        let children = ParseContext.datingClockArguments(sequence.identifier, children.map { $0.isDurationExpression ? context.source.token(.timespan, spanning: [$0], metadata: TokenMetadata(value: $0.value)) : $0 })
        let shown = context.preservesAllTokenTypes ? children : WordFunctionDemotion.demoted(children, cadences: context.customization.featureFlags.cadenceParsing)
        return context.source.token(.wordFunction, subType, spanning: shown, metadata: TokenMetadata(functionIdentifier: sequence.identifier, wordFunction: sequence))
    }

    /// Converters the matcher did not consume come back whole; a match inside one leaves its parts loose. An explicit
    /// rate whose number became a multiplier keeps only `in <unit>` (`5 km in m at 2x` = 5,000 m, `$5 in EUR at 2x` =
    /// €4.50). A converter `loosens` names turns to words; when the scan runs out of end positions, that is a time zone
    /// converter after anything but a date, a function or a converter, with no date, date function or converter before it
    /// (`time in Paris` x152 is none, `… + half of 10` = 5; `… + 3pm in London` = 3:00 PM, `… + 5 kg in g` = 5,000 g,
    /// `time in Paris` x140 = 4:30 PM, `3pm in Tokyo + time in Paris …` and `time in Paris + ` x100 `in Tokyo` are none).
    private static func restoring(_ converters: [Int: Token], in tokens: [Token], _ source: Source,
                                  loosens: (Token, ArraySlice<Token>) -> Bool = { _, _ in false }) -> [Token] {
        guard !converters.isEmpty else { return tokens }
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            if let converter = converters[tokens[index].range.location],
               let last = tokens[index...].firstIndex(where: { $0.range.upperBound == converter.range.upperBound }),
               tokens[index...last].allSatisfy({ $0.type != .wordFunction }) {
                let loosened = loosens(converter, result.built)
                result.append(contentsOf: loosened ? tokens[index...last].map(\.asWord) : [converter])
                index = last + 1
            } else if let converter = converters[tokens[index].range.location], converter.converterIdentifier == .toCurrencyWithExplicitRate,
                      let unit = tokens[index...].firstIndex(where: { $0.type == .unit }), unit < tokens.count - 1,
                      tokens[(unit + 1)...].contains(where: { $0.range.location < converter.range.upperBound && converter.range.upperBound < $0.range.upperBound }) {
                var head = source.token(.converter, spanning: Array(tokens[index...unit]))
                head.metadata = TokenMetadata(converterIdentifier: .toUnit)
                result.append(head)
                index = unit + 1
            } else {
                result.keep(index)
                index += 1
            }
        }
        return result.tokens
    }
}

/// Children of a word function lose their word roles in the default view (`of`, `in`, `at`, `round` become word
/// comments) while values, units, places and statistic words keep theirs; an operator between words is stray, and
/// a `to` read as a subtraction is the function's word (`rate for 10 USD to 9 EUR`).
enum WordFunctionDemotion {
    private static let demotedTypes: TokenTypes = [
        .comma, .conditionalKeyword, .converterSymbol, .functionName, .grammarPossessiveWord, .grammarSuffix, .grammarArticleWord, .prepositionWord,
    ]

    /// With `cadenceParsing` the cadence roles stay, as everywhere on the line.
    static func demoted(_ tokens: [Token], cadences: Bool) -> [Token] {
        var result = tokens.map { demotedTypes.contains($0.type) && !(cadences && Engine.isCadenceRole($0)) ? Demotion.wordComment($0) : $0 }
        for index in result.indices where result[index].type == .operator && (result[index].subType == .reverseSubtractionOperator || isBetweenWords(result, index)) {
            result[index] = Demotion.wordComment(result[index])
        }
        return result
    }

    private static func isBetweenWords(_ tokens: [Token], _ index: Int) -> Bool {
        let before = tokens[..<index].last { !$0.isWhitespace }, after = tokens[(index + 1)...].first { !$0.isWhitespace }
        return [before, after].allSatisfy { $0 == nil || $0?.type == .wordComment }
    }
}

extension Token {
    /// `150 percent`, `150 %`.
    var isSpacedPercentage: Bool {
        type == .percentage && children.contains(where: \.isWhitespace)
    }

    var isNegativeNumber: Bool {
        type == .number && (value?.decimalValue ?? 0) < 0
    }

    /// `(March)` is a word to a function (`days in (March)` is none).
    var isBareMonth: Bool {
        type == .datestamp && value?.datestampValue?.type == .nakedMonth
    }

    var isOrdinal: Bool {
        type == .ordinalNumber || type == .ordinalWord
    }

    var isNakedYear: Bool {
        type == .datestamp && value?.datestampValue?.type == .nakedYear && children.count == 1 && children[0].type == .number
    }

    var asWord: Token {
        isWhitespace ? self : retyped(.wordComment, .notSpecified, keepChildren: false)
    }

    var isDemotedHour: Bool {
        type == .wordComment && value?.unitValue?.identifier == .hours
    }

    /// `n/m` without a whole part.
    var isPlainFraction: Bool {
        type == .fraction && !children.contains { $0.type == .fraction }
    }
}
