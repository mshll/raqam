import Foundation
import Testing
@testable import Raqam

private func calculate(_ expression: String) -> CalculationResult {
    Calculator(customization: .notepad).calculate(expression)
}

private func context(_ expression: String = "") -> ParseContext {
    let customization = EngineCustomization.notepad
    return ParseContext(source: Source(expression), customization: customization, variables: VariableList(), commenting: .none, vocabulary: .current(locale: customization.locale))
}

@Test func prototypeCompilesPlaceholdersNumbersAndLiterals() {
    #expect(PrototypeSequence.compile("__percentage __word_comment of 100", context()) == [.type(.percentage), .whitespace, .type(.wordComment), .whitespace, .literal("of"), .whitespace, .arithmeticEntity])
    #expect(PrototypeSequence.compile("20 after __timespan __at __percentage every __duration", context())?.filter { $0 != .whitespace } == [
        .arithmeticEntity, .literal("after"), .type(.timespan), .subType(.prepositionWordAt), .type(.percentage), .literal("every"), .unit(.duration),
    ])
    #expect(PrototypeSequence.compile("income tax on 500 in __country", context())?.last == .country)
    #expect(PrototypeSequence.compile("__length_expression __converter_symbol __length", context())?.filter { $0 != .whitespace } == [.unitExpression(.length), .type(.converterSymbol), .unit(.length)])
    #expect(PrototypeSequence.compile("5を倍率として表すと", context()) == nil)
}

@Test func whitespaceIsPartOfTheWindow() {
    #expect(calculate("half  of   20").stringValue == "10")
    #expect(calculate("half of(20)").stringValue == "20")
    #expect(calculate("20%of 50").stringValue == "50")
}

@Test func variantsCombineEveryApplicableAlias() {
    let variants = FunctionVariants.expand(["total repayment on 10000 for __timespan __at __percentage"], .totalLoanRepayment)
    #expect(variants.contains("total payment on 10000 over __timespan __at __percentage"))
    #expect(variants.count == 3 * 3 - 1)
    #expect(FunctionVariants.expand(["round 56 up to nearest 10"], .roundUpXToNearestY) == ["round 56 up to the nearest 10"])
    #expect(FunctionVariants.expand(["half of 20"], .halfOf).isEmpty)
}

@Test func sunAndMoonFunctionsTakeADateAfterThem() {
    #expect(FunctionVariants.dated(["moon phase"], .moonPhase) == ["moon phase on __datestamp", "moon phase in __datestamp", "moon phase __datestamp"])
    #expect(FunctionVariants.dated(["moon day"], .lunarDay).isEmpty)
    for expression in ["moon phase on May 6 2024", "moon phase in 2024-04-26", "moonphase 2024-04-26"] {
        let tokens = calculate(expression).parsedExpression?.tokens
        #expect(tokens?.count == 1 && tokens?.first?.functionIdentifier == .moonPhase)
    }
    #expect(calculate("moon phase for April 26 2024").parsedExpression?.tokens.count ?? 0 > 1)
}

@Test func candidatesFollowFunctionIdentifierCaseOrder() {
    let order = Dictionary(uniqueKeysWithValues: FunctionIdentifier.allCases.enumerated().map { ($1, $0) })
    let indexes = FunctionList.current(context().customization).sequences(context()).compactMap { $0.identifier.flatMap { order[$0] } }
    #expect(indexes == indexes.sorted())
}

@Test func matchedWordFunctionIsOneToken() {
    let result = calculate("what is half of 20")
    #expect(result.stringValue == "10")
    let function = result.parsedExpression?.tokens.last
    #expect(function?.type == .wordFunction)
    #expect(function?.subType == .builtInWordFunction)
    #expect(function?.functionIdentifier == .halfOf)
    #expect(function?.children.map(\.type) == [.wordComment, .whitespace, .wordComment, .whitespace, .number])
}

@Test func nestedMatchesCollapseRightToLeft() {
    #expect(calculate("half of half of 20").stringValue == "5")
    #expect(calculate("half of 10 half of 20").stringValue == "10")
}

@Test func lowerCaseIndexWinsAtTheSameEnd() {
    #expect(calculate("7% half of 100").stringValue == "50")
}

@Test func numberSlotTakesOneArithmeticEntity() {
    #expect(calculate("half of 2 + 4").stringValue == "5")
    #expect(calculate("half of (2 + 4)").stringValue == "3")
    #expect(calculate("sqrt(half of 16)").stringValue == "2.8284271247")
}

@Test func preservedTypesKeepWordRolesInsideFunctions() {
    var customization = EngineCustomization.notepad
    customization.featureFlags.preserveAllParsedTokenTypes = true
    let result = Calculator(customization: customization).calculate("half of 20")
    #expect(result.parsedExpression?.tokens.first?.children.map(\.type) == [.wordComment, .whitespace, .grammarPossessiveWord, .whitespace, .number])
}

@Test func durationUnitExpressionFillsTimespanSlotAndIsWrapped() {
    let context = context("half of 3 days")
    let source = context.source
    let amount = { (unit: RaqamUnit) in
        source.token(.unitExpression, spanning: [source.token(.number, .decimalNumber, 8, 9), source.token(.whitespace, 9, 10), source.token(.unit, 10, 14)],
                     metadata: TokenMetadata(value: .unitExpression(UnitExpression(value: 3, unit: unit))))
    }
    let days = amount(RaqamUnit(identifier: .days, symbol: "days", converter: RaqamUnitConverterLinear(coefficient: 86400)))
    let kilograms = amount(RaqamUnit(identifier: .kilograms, symbol: "kg", converter: RaqamUnitConverterLinear(coefficient: 1)))
    #expect(TokenPrototype.type(.timespan).matches(days))
    #expect(!TokenPrototype.type(.timespan).matches(kilograms))
    let words = [source.token(.wordComment, 0, 4), source.token(.whitespace, 4, 5), source.token(.wordComment, 5, 7), source.token(.whitespace, 7, 8)]
    let wrapped = context.wordFunctions(words + [days]).first?.children.last
    #expect(wrapped?.type == .timespan)
    #expect(wrapped?.range == days.range)
    #expect(wrapped?.children == [days])
    #expect(wrapped?.value == days.value)
    #expect(context.wordFunctions(words + [kilograms]).first?.children.last == kilograms)
}

@Test func arithmeticLinesSkipWordFunctions() {
    #expect(!WordFunctionMatcher.isWorthMatching(Lexer.lexicalTokens(context("100 - 7%"))))
    #expect(!WordFunctionMatcher.isWorthMatching(Lexer.lexicalTokens(context("20"))))
    #expect(WordFunctionMatcher.isWorthMatching(Lexer.lexicalTokens(context("100 of 7%"))))
}

@Test func variablesFillArgumentSlots() {
    let variables = VariableList(variables: [Variable(name: "a", value: "5"), Variable(name: "b", value: "10")])
    let calculator = Calculator(customization: .notepad)
    #expect(calculator.calculate("half of b", with: variables).stringValue == "5")
    #expect(calculator.calculate("sum of a, b", with: variables).stringValue == "15")
    #expect(calculator.calculate("a is what % of b", with: variables).stringValue == "50%")
}

@Test func fractionsFillPercentageSlotsAndStayFractions() {
    #expect(calculate("1/2 of 50%").parsedExpression?.tokens.first?.functionIdentifier == .percentOf)
    #expect(calculate("1/2 of 50").stringValue == "25")
    #expect(calculate("half of 1/2").evaluationResult.isFraction)
    #expect(calculate("30 is 1/2 off what").evaluationResult.isFraction)
    #expect(calculate("50 is 1/2 of what").evaluationResult.isFraction == false)
    #expect(calculate("1/2 on 1/4").isEmptyResult)
    #expect(calculate("5 on 1/2").isEmptyResult)
}

@Test func ratioFunctionsUseOperatorChains() {
    #expect(calculate("7 is what % on 9").evaluationResult.decimalValue == Decimal(string: "-0.22222222222222222222222222222222222223"))
    #expect(calculate("0.07 is what % off 0.3").evaluationResult.decimalValue == Decimal(string: "0.766666666666666666666666666666667"))
    #expect(calculate("10% is what % of 50").isEmptyResult)
    #expect(calculate("10% is what % off 50").stringValue == "99.8%")
    #expect(calculate("midpoint between 1/2 and 1/4").isEmptyResult)
}

@Test func exchangeRateDividesTheTwoAmounts() {
    let rate = calculate("exchange rate for 10 USD to 9 EUR").evaluationResult.rateValue
    #expect(rate?.value == Decimal(string: "0.9"))
    #expect(rate?.ofUnit?.identifier == .currencyEUR && rate?.perUnit.identifier == .currencyUSD)
    #expect(calculate("exchange rate for USD to 9 EUR").evaluationResult.rateValue?.value == 9)
    #expect(calculate("exchange rate for USD to EUR").evaluationResult.rateValue == nil)
}

@Test func cadencesNeedTheirFlag() {
    #expect(calculate("the 3rd of the month").isEmptyResult)
    var customization = EngineCustomization.notepad
    customization.featureFlags.cadenceParsing = true
    #expect(Calculator(customization: customization).calculate("the 3rd of the month").stringValue == "on the 3rd")
    #expect(Calculator(customization: customization).calculate("on the 32nd").isEmptyResult)
}

@Test func aBareNthWeekdayIsACadenceOnlyBesideOtherWords() {
    var customization = EngineCustomization.notepad
    customization.featureFlags.cadenceParsing = true
    let calculator = Calculator(customization: customization)
    #expect(calculator.calculate("2nd friday foo").stringValue == "2nd friday")
    #expect(calculator.calculate("foo 3rd monday bar").stringValue == "3rd monday")
    #expect(calculator.calculate("2nd friday").isEmptyResult)
    #expect(calculator.calculate("(2nd friday)").isEmptyResult)
}

@Test func aSignGluedAfterAStatisticWordIsBinary() {
    for (expression, value) in [("min -2", "-2"), ("min -2 + 1", "-1"), ("max -5 kg", "-5 kg"), ("max -5 kg, 3 kg", "-2 kg")] {
        let result = calculate(expression)
        #expect(result.stringValue == value)
        #expect(result.parsedExpression?.tokens.first?.type == .wordComment)
    }
    #expect(calculate("min 3, -2").parsedExpression?.tokens.first?.functionIdentifier == .statisticOfList)
    #expect(calculate("max 3 kg, -5 kg").stringValue == "3 kg")
}

@Test func cadenceParsingKeepsTheRolesItsPrototypesRead() {
    var customization = EngineCustomization.notepad
    customization.featureFlags.cadenceParsing = true
    let calculator = Calculator(customization: customization)
    let types = { (expression: String) in calculator.calculate(expression).parsedExpression?.tokens.filter { !$0.isWhitespace }.map(\.type) }
    #expect(types("3rd foo") == [.ordinalNumber, .wordComment])
    #expect(types("monday foo") == [.dateWord, .wordComment])
    #expect(types("the foo") == [.grammarArticleWord, .wordComment])
    #expect(types("foo until 3") == [.wordComment, .prepositionWord, .number])
    #expect(types("foo of 3") == [.wordComment, .wordComment, .number])
    #expect(calculator.calculate("5 + 2nd").stringValue == "7")
    #expect(calculate("5 + 2nd").stringValue == "5")
    #expect(calculate("3rd foo").parsedExpression?.tokens.first?.type == .wordComment)
}

private func calculateWithCadences(_ expression: String) -> CalculationResult {
    var customization = EngineCustomization.notepad
    customization.featureFlags.cadenceParsing = true
    return Calculator(customization: customization).calculate(expression)
}

@Test func aKeptOrdinalJoinsNothingBesideIt() {
    for expression in ["2nd friday x", "2nd friday 3pm", "2nd tuesday in march", "2nd today", "today 2nd", "2nd 3pm"] {
        guard case .date = calculateWithCadences(expression).evaluationResult else { Issue.record("\(expression) is no date"); continue }
    }
    #expect(calculateWithCadences("2nd pi").stringValue == "3.1415926536")
    #expect(calculateWithCadences("2nd (3)").stringValue == "3")
    #expect(calculateWithCadences("(3) 2nd").isEmptyResult)
    #expect(calculateWithCadences("2nd (3) 4").stringValue == "12")
    #expect(calculateWithCadences("2nd friday * 2").stringValue == "4")
    #expect(calculateWithCadences("5 + 2nd today -").stringValue == "7")
}

@Test func aKeptOrdinalIsAnOperandToEveryOperator() {
    for (expression, value) in [("2nd ^ 2", "4"), ("5 + 2nd ^ 2", "9"), ("2nd mod 3", "2"), ("2nd & 3", "2"), ("2nd == 2", "true")] {
        #expect(calculateWithCadences(expression).stringValue == value)
    }
    #expect(calculateWithCadences("the ^ 2").isEmptyResult)
    #expect(calculateWithCadences("the mod 3").stringValue == "3")
    guard case .error = calculateWithCadences("the & 3").evaluationResult else { Issue.record("the & 3 is no error"); return }
}

@Test func cadenceParsingKeepsItsRolesInsideDates() {
    let children = { (expression: String) in calculateWithCadences(expression).parsedExpression?.tokens.first?.children.filter { !$0.isWhitespace }.map(\.type) }
    #expect(children("friday at 3pm") == [.dateComponents, .prepositionWord, .number, .dateWord])
    #expect(children("the 4th of march") == [.grammarArticleWord, .number, .ordinalSuffix, .wordComment, .dateWord])
    #expect(calculate("friday at 3pm").parsedExpression?.tokens.first?.children.filter { !$0.isWhitespace }.map(\.type) == [.dateComponents, .wordComment, .number, .dateWord])
}

@Test func aQuotedLoneUntilAndPhrasePartsAreWords() {
    let children = { (expression: String) in calculateWithCadences(expression).parsedExpression?.tokens.first?.children.filter { !$0.isWhitespace }.map(\.type) }
    #expect(children("\"until\" 3") == [.wordComment, .wordComment, .wordComment])
    #expect(children("\"till\" 3") == [.wordComment, .wordComment, .wordComment])
    #expect(children("\"until foo\" 3") == [.wordComment, .prepositionWord, .wordComment, .wordComment])
    #expect(children("\"on\" 3") == [.wordComment, .prepositionWord, .wordComment])
    #expect(children("up to 3") == [.wordComment, .wordComment])
    #expect(calculateWithCadences("up to 3").parsedExpression?.tokens.first?.type == .prepositionWord)
}

@Test func anNthWeekdayCadenceCountsFromFirstToFifth() {
    #expect(calculateWithCadences("5th friday foo").stringValue == "5th friday")
    for expression in ["6th friday foo", "32nd friday foo", "every 6th friday", "6th friday of the month"] {
        #expect(calculateWithCadences(expression).isEmptyResult)
    }
}

@Test func aBareMonthEndsAnIntervalOnlyAfterAPrepositionOrBeforeTo() {
    let interval = { (expression: String) in
        calculate(expression).parsedExpression?.tokens.contains { [.intervalBetweenDates, .inclusiveIntervalBetweenDates].contains($0.functionIdentifier) } == true
    }
    for expression in ["on March until today", "from March until today", "in March until today", "today until April", "March to today", "from jan through today"] {
        #expect(interval(expression), "\(expression)")
    }
    for expression in ["March until today", "March till today", "March through today", "today through April", "foo March until today", "from March through April", "(March until today)"] {
        #expect(!interval(expression), "\(expression)")
    }
    #expect(calculate("March until today").isEmptyResult)
    let month = { (expression: String) in calculate(expression).parsedExpression?.tokens.last { !$0.isWhitespace } }
    #expect(month("from jan")?.children.map(\.type) == [.wordComment])
    #expect(month("foo jan")?.subtokens == nil)
}

@Test func compoundSpansRoundTheirPartOfASecondByATrip() {
    #expect(calculate("1 hour 0.0025 s").evaluationResult == .timespan(Timespan(dateComponents: DateComponents(hour: 1, nanosecond: 3_000_000))))
    #expect(calculate("1 s 0.5 ms").evaluationResult == .timespan(Timespan(dateComponents: DateComponents(second: 1))))
    #expect(calculate("12.5% off 1 min 0.5 s").stringValue == "52.937 s")
    #expect(calculate("50% off 1 hour 0.0025 s").stringValue == "30 min 0.001 s")
    #expect(calculate("250% on 1 hour 0.0025 s").stringValue == "3 hours 30 min 0.011 s")
    #expect(calculate("50% off (1 hour 0.0025 s)").stringValue == "30 min 0.001 s")
    #expect(calculate("12.5% off ((1 min 0.5 s))").stringValue == "52.937 s")
    for lines in [["t = 1 min 0.5 s", "12.5% off t"], ["1 min 0.5 s", "12.5% off line1"]] {
        let sheet = LineCollection(multiLineText: lines.joined(separator: "\n"), customization: .notepad)
        sheet.includeVariablesReferencingLineNumbers = true
        sheet.evaluateAll()
        #expect(sheet[1].result?.stringValue == "52.937 s")
    }
}

@Test func literalFunctionsReadRawStringVariables() {
    let variables = VariableList(variables: [("s", "hello world"), ("t", "abc"), ("w", "héllo 👍"), ("e", "5 + 5")].map { name, text in
        var variable = Variable(name: name, value: text, type: .global)
        variable.definition = .rawString(text)
        return variable
    })
    let calculator = Calculator(customization: .notepad)
    let value = { (line: String) in calculator.calculate(line, with: variables).evaluationResult }
    #expect(calculator.calculate("count of s", with: variables).parsedExpression?.tokens.map(\.functionIdentifier) == [.countOfLiteral])
    #expect(calculator.calculate("last 3 characters of s", with: variables).parsedExpression?.tokens.map(\.type) == [.wordFunction])
    #expect(value("count of s") == .decimal(11))
    #expect(value("count of w") == .decimal(7))
    #expect(value("first 3 characters of s") == .rawString("hel"))
    #expect(value("first 2.6 characters of s") == .rawString("hel"))
    #expect(value("first 0 characters of s") == .rawString(""))
    #expect(value("first 20 characters of s") == .rawString("hello world"))
    #expect(value("last 3 characters of s") == .rawString("rld"))
    #expect(value("last 2 characters of w") == .rawString(" 👍"))
    #expect(value("parse e") == .decimal(10))
    #expect(value("parse s") == .none)
    #expect(value("lesser of t and s") == .rawString("abc"))
    #expect(value("greater of t and s") == .rawString("hello world"))
    #expect(value("count of \"hello\"") == .decimal(1))
}

@Test func financialNumericsKeepTheirDigits() {
    let decimal = { (text: String) in Decimal(string: text)! }
    #expect(Finance.presentValue(1000, years: 5, rate: decimal("0.05")) == decimal("783.5261664684590317428486709"))
    #expect(Finance.annualReturn(500, 1000, years: 5) == decimal("0.1486983549970352128"))
    #expect(Finance.loanPayment(10000, years: 5, rate: decimal("0.05")) / 12 == decimal("188.71233644010932844968121168952882595"))
    let month = RaqamUnit(identifier: .months, symbol: "month", converter: RaqamUnitConverterLinear(coefficient: 2629746))
    #expect(Finance.investmentRequired(1000, decimal("0.05"), per: month) == decimal("240000.0000000000000000000000384"))
}

@Test func changeNumericsKeepTheirDigits() throws {
    let unit = { (identifier: UnitIdentifier, symbol: String, coefficient: Decimal) in
        RaqamUnit(identifier: identifier, symbol: symbol, converter: RaqamUnitConverterLinear(coefficient: coefficient))
    }
    let year = unit(.years, "year", 31556952), month = unit(.months, "month", 2629746), day = unit(.days, "day", 86400)
    let hour = unit(.hours, "hr", 3600), gram = unit(.grams, "g", Decimal(string: "0.001")!)
    let now = Date(timeIntervalSince1970: 1773847800)
    #expect(Change.exponential(20, elapsed: 10 * 86400, rate: Decimal(string: "0.1")!, every: 2 * 86400, decay: false) == Decimal(string: "32.2102"))
    let every = Change.Interval(seconds: 2 * 31556952, unit: year)
    #expect(Change.exponentialTime(start: 20, end: 30, rate: Decimal(string: "0.1")!, every: every).significantDescription == "8.50832741981178")
    #expect(try Change.growthOver(every: (1, year), start: 20, end: 30, over: UnitExpression(value: 6, unit: month)) == Decimal(string: "1.25000000000000000000000000000000000001"))
    let linear = Change.linear(start: .unitExpression(UnitExpression(value: 20, unit: gram)), end: .unitExpression(UnitExpression(value: 30, unit: gram)),
                              growth: .unitRate(UnitRate(value: 2, ofUnit: gram, perUnit: day)), every: nil, returnUnit: nil, now: now)
    #expect(linear.timespanValue?.dateComponents == DateComponents(day: 5))
    let split = Change.linear(start: .decimal(10), end: .decimal(20), growth: .decimal(1), every: (2, day), returnUnit: nil, now: now)
    #expect(split.timespanValue?.dateComponents == DateComponents(day: 6, weekOfYear: 2))
    #expect(Change.timeAt(UnitExpression(value: 1, unit: hour), speed: 2, saved: false, now: now) == .unitExpression(UnitExpression(value: Decimal(string: "0.5")!, unit: hour)))
}

@Test func disabledWordFunctionsDoNotMatch() {
    var customization = EngineCustomization.notepad
    customization.featureFlags.wordFunctions = false
    #expect(Calculator(customization: customization).calculate("half of 20").stringValue == "20")
    customization = .notepad
    customization.featureFlags.disabledFunctions = [.halfOf]
    #expect(Calculator(customization: customization).calculate("half of 20").stringValue == "20")
}

@Test func customFunctionsMatchAfterBuiltInsWithArgumentsInOrder() {
    var customization = EngineCustomization.notepad
    var double = CustomFunction(prototypeExpression: "double 5") { parameters in
        parameters.first?.decimalValue.map { .decimal($0 * 2) } ?? .failed
    }
    double.identifier = "double"
    let triple = CustomFunction(prototypeExpression: "triple __unit_expression") { $0.first ?? .none }
    let fooz = CustomFunction(prototypeExpression: "fooz __decimal and __percentage") { $0.count == 2 ? .decimal(7) : .none }
    let at = CustomFunction(prototypeExpression: "qr __at") { .rawString("\($0.count)") }
    customization.customFunctions = [double, triple, fooz, at]
    let calculator = Calculator(customization: customization)
    let value = { (line: String) in calculator.calculate(line).stringValue }
    #expect(value("double 21") == "42")
    #expect(value("Double 21") == "42")
    #expect(value("double 3 m") == "6")
    #expect(value("double (2+3)") == "10")
    #expect(value("double 10%") == "0.2")
    #expect(value("1 + double 4") == "9")
    #expect(value("double 4 * 2") == "16")
    #expect(value("triple 5") == "5")
    #expect(value("fooz 3 and 20%") == "7")
    #expect(value("qr at") == "0")
    #expect(calculator.calculate("double 21").parsedExpression?.tokens.first?.subType == .customWordFunction)
    #expect(value("half of 20") == "10")
}

@Test func equalCustomFunctionsKeepTheirOwnHandlers() {
    let calculators = [2, 3].map { factor in
        var customization = EngineCustomization.notepad
        customization.customFunctions = [CustomFunction(prototypeExpression: "scale 5") { $0.first?.decimalValue.map { .decimal($0 * Decimal(factor)) } ?? .failed }]
        return Calculator(customization: customization)
    }
    for _ in 0..<2 {
        #expect(calculators[0].calculate("scale 5").stringValue == "10")
        #expect(calculators[1].calculate("scale 5").stringValue == "15")
    }
    var customization = calculators[0].customization
    customization.customFunctions.append(CustomFunction(prototypeExpression: "shrink 5") { _ in .decimal(1) })
    #expect(Calculator(customization: customization).calculate("shrink 5").stringValue == "1")
    #expect(calculators[0].calculate("shrink 5").stringValue == "5")
}

/// A host prototype matches in any case and reads a glued zone code whatever the uppercase-zone flag says.
@Test(arguments: [false, true])
func hostPrototypesMatchInAnyCase(_ uppercaseZones: Bool) {
    let value = { (prototype: String, input: String) -> String in
        var customization = EngineCustomization.notepad
        customization.featureFlags.timeZoneParsingOptions.requireUppercaseForAmbiguousTimezones = uppercaseZones
        customization.customFunctions = [CustomFunction(prototypeExpression: prototype) { $0.first?.decimalValue.map { .decimal($0 * 6) } ?? .decimal(6) }]
        return Calculator(customization: customization).calculate(input).stringValue
    }
    #expect(value("yy 5pst", "yy 5PST") == "30")
    #expect(value("yy 5PST", "yy 5PST") == "30")
    #expect(value("yy 5pst", "yy 7PST") == "42")
    #expect(value("yy 5Pst", "yy 5PST") == "30")
    #expect(value("yy 5 FOO", "yy 5 foo") == "30")
    #expect(value("yy 5 Paris", "YY 5 PARIS") == "30")
    #expect(value("yy 5EST", "yy 5EST") == "30")
    #expect(value("yy 5 pst", "yy 5PST") == "5")
    #expect(value("yy 5pst", "yy 5EST") == "5")
    #expect(value("qq 5 est - 3", "qq 5 est - 3") == (uppercaseZones ? "30" : "2"))
}

private func timed(_ expression: String) -> (value: String, seconds: Double) {
    _ = calculate("half of 2")
    let value = calculate(expression).stringValue
    let elapsed = calculationCPUTime(expression)
    return (value, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
}

@Test func isPrimeReturnsForLargePrimes() {
    let largest = timed("is 9223372036854775783 prime")
    #expect(largest.value == "true")
    #expect(largest.seconds < 1)
    #expect(timed("is 2305843009213693951 prime").value == "true")
    #expect(timed("is 9223372036854775781 prime").value == "false")
    #expect(timed("is 1e20 prime").value == "false")
}

@Test func hugeCombinationsReturnAtOnce() {
    for expression in ["100000000 choose 50000000", "1000000000 permutation 500000000"] {
        let result = timed(expression)
        #expect(result.value == "Error: ∞")
        #expect(result.seconds < 1)
    }
    #expect(calculate("1e19 choose 1").stringValue == "0")
    #expect(calculate("2.5 choose 3").isEmptyResult)
}

@Test func longRoundChainsReturn() {
    #expect(timed(String(repeating: "round ", count: 100) + "5 up").value == "5")
}

@Test func longNestedChainsReturn() {
    let halves = timed(String(repeating: "half of ", count: 400) + "10")
    #expect(halves.value == calculate("10" + String(repeating: " / 2", count: 400)).stringValue)
    #expect(halves.value == "0")
    #expect(timed(String(repeating: "(half of ", count: 100) + "10" + String(repeating: ")", count: 100)).value
        == calculate("10" + String(repeating: " / 2", count: 100)).stringValue)
    #expect(timed(String(repeating: "20% of ", count: 100) + "100").value == calculate("100" + String(repeating: " * 0.2", count: 100)).stringValue)
    #expect(timed(String(repeating: "if 30 is 20%, what is ", count: 50) + "50%").value == "50%")
}

@Test func combinationsLoopTheSmallerSide() {
    #expect(calculate("1000 choose 999").evaluationResult == .decimal(1000))
    #expect(calculate("100000000 choose 99999999").evaluationResult == .decimal(100_000_000))
    #expect(calculate("1000 permutation 999").stringValue == "Error: ∞")
}

@Test func inflationTakesAnyAmount() {
    #expect(calculate("what is 200% from March 2020 in March 2021").stringValue == "209.3960457631%")
    #expect(calculate("what is true from today in today").stringValue == "1")
}

@Test func numberWordsBesidePercentagesHaveNoValue() {
    for expression in ["20% of fifty", "20% off twelve", "fifty is 20% on what", "fifty of 20%", "fifty as a % of 20%", "if 30 is 20%, what is fifty"] {
        #expect(calculate(expression).isEmptyResult, "\(expression)")
    }
    #expect(calculate("fifty is 20% of what").stringValue == "250")
    #expect(calculate("10 on twelve").stringValue == calculate("10 on 12").stringValue)
    #expect(calculate("if fifty is 20% what is 60").stringValue == "20%")
}

@Test func booleansCountButAddNothing() {
    #expect(calculate("sum of true, 2").stringValue == "2")
    #expect(calculate("sum of true, true").isEmptyResult)
    #expect(calculate("average of true, 2").stringValue == "1")
    #expect(calculate("average of true").evaluationResult == .error(.SilentError))
    #expect(calculate("max of true, 2").stringValue == "2")
    #expect(calculate("median of true, 2, 4").stringValue == "3")
    #expect(calculate("count of true, 2").stringValue == "2")
    #expect(calculate("gcd of true, 4").stringValue == "4")
}

@Test func booleansAreOneOrZeroInMathFunctions() {
    #expect(calculate("is true prime").stringValue == "false")
    #expect(calculate("lesser of true and 3").stringValue == "1")
    #expect(calculate("greater of true and 0x10").evaluationResult == .decimal(16))
    #expect(calculate("remainder of true divided by 2").stringValue == "1")
    #expect(calculate("greater of true and false").isEmptyResult)
}

@Test func offAndOnRatiosKeepTheirDigits() {
    let (x, y) = (Decimal(10), Decimal(12))
    #expect(calculate("10 off 12").evaluationResult == .percentage(Percentage(decimalValue: (x - y) / y + 1)))
    #expect(calculate("10 on 12").evaluationResult == .percentage(Percentage(decimalValue: (x + y) / y - 1)))
    #expect(calculate("10 off $20").stringValue == "50%")
}

@Test func lesserAndGreaterMixKindsByPairRules() {
    #expect(calculate("lesser of 150% and 3").isEmptyResult)
    #expect(calculate("greater of 10% and $5").isEmptyResult)
    #expect(calculate("greater of $50 and 3").evaluationResult == .decimal(50))
    #expect(calculate("greater of $5 and €3").stringValue == "$5.00")
    #expect(calculate("lesser of 0x10 and 3").stringValue == "0x3")
    #expect(calculate("greater of 2 and 0x10").evaluationResult == .decimal(16))
    #expect(calculate("lesser of 30% and 1/2").evaluationResult.isFraction)
}

@Test func remainderRejectsPercentageDivisors() {
    #expect(calculate("remainder of 7 divided by 150%").isEmptyResult)
    #expect(calculate("remainder of 7 divided by 1/2").stringValue == "0")
    #expect(calculate("remainder of $7 divided by 1/2").stringValue == "$0.00")
}

@Test func separatorsAloneAreAnEmptyList() {
    for expression in ["sum and", "total and", "sum ,", "sum of and"] {
        #expect(calculate(expression).parsedExpression?.tokens.first?.functionIdentifier == .statisticOfList, "\(expression)")
        #expect(calculate(expression).isEmptyResult, "\(expression)")
    }
    #expect(calculate("average and").evaluationResult == .error(.SilentError))
    #expect(calculate("sum, 3").parsedExpression?.tokens.first?.functionIdentifier == nil)
}

@Test func typedUnitSlotsTakeAmountsButNotDurations() {
    #expect(calculate("speed of 26 inch tire at 200 rpm").stringValue == "15.4699638245 mph")
    #expect(calculate("1 inch in px at 326 ppi").stringValue == "326px")
    #expect(calculate("100 px in cm at 96 ppi").stringValue == "2.6458333333 cm")
    #expect(calculate("days in 2 weeks").parsedExpression?.tokens.first?.functionIdentifier == .calendarUnitInTimespan)
    #expect(calculate("2 days in 2 weeks").parsedExpression?.tokens.first?.functionIdentifier == nil)
    #expect(calculate("60 mph for 2 hours 30 min").stringValue == "150 mi")
}

@Test(arguments: [
    ("60 mph for 10 min 30 s", "10.5 mi"), ("60 mph for 1 h 30 s", "60.5 mi"), ("5 km/h for 1 min 30 s", "0.125 km"), ("60 mph for 1 day 30 s", "1,440.5 mi"),
    ("60 mph for 3 min 500 ms", "3.0083333333 mi"), ("60 mph for 500 ms", "0.0083333333 mi"), ("60 mph for 30 s", "0.5 mi"), ("60 mph for 0 min 30 s", "0.5 mi"),
    ("$5/hour for 1 min 1.5 s", "$0.09"),
])
func rateRunsForTheLargestUnitOfASpan(_ expression: String, _ expected: String) {
    #expect(calculate(expression).stringValue == expected)
}

@Test func resolutionsFormOnlyForTheirSlot() {
    #expect(calculate("ppi of 27 inch at 2560x1440").stringValue == "108.7855392633 PPI")
    #expect(calculate("density of 5.5 inch display at 1920 × 1080").stringValue == "400.5285763786 PPI")
    #expect(calculate("ppi of 27 inch at 2560x1440 + 1").stringValue == "109.7855392633 PPI")
    #expect(calculate("2560x1440").stringValue == "3.6864M")
    #expect(calculate("ppi of $27 at 2560x1440").stringValue == "3.6864M")
}

@Test func timeSpansCountByTheirAmountInCombinations() {
    #expect(calculate("30 choose 3 years").stringValue == "4,060")
    #expect(calculate("20 after 3 years at 10% every year").stringValue == "26.62")
    #expect(calculate("20 after 1 year 6 months at 10% every year").stringValue == "23.0737946597")
}

@Test func percentagesOfTimeSpansAreTimeSpans() {
    #expect(calculate("10% of 5 min").stringValue == "30 s")
    #expect(calculate("98% of 42 s").stringValue == "41.16 s")
    #expect(calculate("24.2 minute is 34% of what").stringValue == "1 hour 11 min 10.588 s")
    #expect(calculate("1 hour 30 min is 20% of what").stringValue == "7 hours 30 min")
    #expect(calculate("5 min is what % of 10 min").stringValue == "50%")
    guard case .timespan(let single) = calculate("1 hour is 20% of what").evaluationResult else { Issue.record("no time span"); return }
    #expect(!single.allowsOtherComponentsWhenFormatted)
    guard case .timespan(let half) = calculate("half of 5 min").evaluationResult else { Issue.record("no time span"); return }
    #expect(half.allowsOtherComponentsWhenFormatted)
}

@Test func timeSpanArgumentsCountByTheirLeadingAmount() {
    #expect(calculate("round 90 min to nearest 7").stringValue == "1 min 31 s")
    #expect(calculate("clamp 2 hours between 1 and 5").stringValue == "2 s")
    #expect(calculate("remainder of 1.5 min divided by 7").stringValue == "1 min 30 s")
    #expect(calculate("remainder of 2 years divided by 7").evaluationResult.unitExpressionValue?.unit.identifier == .years)
    #expect(calculate("half of 2 years").evaluationResult.unitExpressionValue?.unit.identifier == .years)
    #expect(calculate("half of 1000 ms").stringValue == "0.5 s")
    #expect(calculate("2 weeks divided by 2").stringValue == "1 week")
    #expect(calculate("midpoint of 2.5 days and 7.5 days").stringValue == "5 days")
    guard case .timespan(let year) = calculate("50% of 2 years").evaluationResult else { Issue.record("no time span"); return }
    #expect(year.dateComponents.year == 1)
    #expect(calculate("20% of 90 months").stringValue == "18 months")
    #expect(calculate("50% of 90 ms").stringValue == "0.045 s")
    #expect(calculate("20% of 0.5 s").stringValue == "0.1 s")
    #expect(calculate("half of 0.5 s").stringValue == "0.25 s")
    #expect(calculate("remainder of 0.5 s divided by 7").stringValue == "0.5 s")
}

@Test func resolutionsNeedAnAmountInTheLine() {
    #expect(calculate("5 kg and ppi of cm at 1920x1080").stringValue == "5,595.384212009 PPI")
    #expect(calculate("ppi of cm at 1920x1080 and 5%").stringValue == "2.0736M")
    #expect(calculate("5 ppi of cm at 1920x1080").stringValue == "2.0736M")
    #expect(calculate("5 speed of cm tyre at rpm").stringValue == "0.0058562855 mph")
    #expect(calculate("speed of inch tire at 200").stringValue == "200")
    #expect(calculate("cm to px @ ppi").stringValue == "0.3937007874px")
    #expect(calculate("cm in km").parsedExpression?.tokens.first?.functionIdentifier == nil)
    #expect(calculate("km in cm at ppi").parsedExpression?.tokens.first?.functionIdentifier == nil)
}

@Test func spansOutsideTheSubjectKeepTheOldPath() {
    #expect(calculate("21 divided by 7 weeks").stringValue == "3/week")
    #expect(calculate("2 weeks divided by 1 week").stringValue == "2")
    #expect(calculate("round 21 to nearest 7 weeks").stringValue == "21")
    #expect(calculate("lesser of 3 and 2 weeks").stringValue == "2")
    #expect(calculate("remainder of 21 divided by 7 weeks").evaluationResult.unitExpressionValue?.unit.identifier == .weeks)
}

@Test func wordRootsKeepTheSide() {
    #expect(calculate("squared root of 16 m2").stringValue == "4 m")
    #expect(calculate("cubed root of 27 m3").stringValue == "3 m")
    #expect(calculate("cubed root of 27 in3").stringValue == "3 inches")
}

@Test func loanTermsKeepTheSubSecondRest() {
    #expect(calculate("interest repayment on 1,000 for 99.99 year At 1%").stringValue == "582.2941574333")
    #expect(calculate("total interest repayment on 1 for 0.001 year at 200%").stringValue == "0.0821935074")
    #expect(calculate("interest repayment on (2 years) for (1 year) At 150%").stringValue == "1.9646641363 years")
    let variables = VariableList(variables: [Variable(name: "c", value: "$30"), Variable(name: "t", value: "1 year")])
    let calculator = Calculator(customization: .notepad)
    #expect(calculator.calculate("interest repayment on c for 0.5 months At 150%", with: variables).stringValue == "$2.78")
    #expect(calculator.calculate("interest repayment on c for t At 150%", with: variables).stringValue == "$29.47")
}

@Test func fractionsFillNoSlotBesideADuration() {
    #expect(calculate("3 for 100 years at 1/2").stringValue == "0.5")
    #expect(calculate("1/2 for 5 years at 5%").stringValue == "0.5")
    #expect(calculate("1/2 of 10 in 2030").stringValue == "5")
    #expect(calculate("what will 500 be worth in 2030 with 1/2 inflation").stringValue == "98.7654320988")
    #expect(calculate("min of 1/2, 3").stringValue == "0.5")
    #expect(calculate("max of 1/2, 3").stringValue == "3")
}

@Test func taxKeepsPercentages() {
    #expect(calculate("20% after tax in US").stringValue == "20%")
}

@Test func explicitRatesThatBecameMultipliersStillConvert() {
    #expect(calculate("5 km in m at 2x").stringValue == "5,000 m")
}

@Test func spanRoundingAndRuleOfThree() {
    #expect(calculate("round 90 min up").evaluationResult == .none)
    #expect(calculate("round 1.25 hours to 1 dp").evaluationResult == .none)
    #expect(calculate("if 30 min is 20%, what is 50%").evaluationResult == .none)
    #expect(calculate("if 30 min is 20%, what is 60").stringValue == "20%")
    guard case .timespan(let greater) = calculate("greater of 90 min and 1 hour").evaluationResult else { Issue.record("no time span"); return }
    #expect(greater.dateComponents.minute == 90 && greater.dateComponents.hour == nil)
    #expect(calculate("20% off 1.5 ms").stringValue == "0.002 s")
    #expect(calculate("50% off 3 ms").stringValue == "0.001 s")
    #expect(calculate("50% off 7 ms").stringValue == "0.004 s")
    #expect(calculate("150% on 7 ms").stringValue == "0.017 s")
    guard case .timespan(let zero) = calculate("90% off 3 ms").evaluationResult else { Issue.record("no time span"); return }
    #expect(zero.dateComponents.nanosecond == 0 && zero.dateComponents.second == nil)
}

@Test func placeSlotsTakeHoursButNotStateAbbreviationsInPairs() {
    #expect(calculate("time in HR").parsedExpression?.tokens.first?.functionIdentifier == .timeInTimezone)
    #expect(calculate("time in HR").evaluationResult == .none)
    #expect(calculate("time difference between London and MN").parsedExpression?.tokens.first?.functionIdentifier == nil)
    #expect(calculate("time in MN when it's 9am in LED").parsedExpression?.tokens.first?.functionIdentifier == .timeInTimezone)
    #expect(calculate("time difference between London and NY").stringValue == "-5 hours")
    #expect(calculate("time difference between NY and CA").evaluationResult.unitExpressionValue?.value == -3)
    #expect(calculate("time difference between London and NSW").evaluationResult.unitExpressionValue != nil)
    #expect(calculate("difference between NY and London").evaluationResult.unitExpressionValue != nil)
    #expect(calculate("time in NY when it's 9am in London").parsedExpression?.tokens.first?.functionIdentifier == .correspondingTimeInTimezone)
}

@Test func growthTakesBareYearsAsNumbers() {
    #expect(calculate("growth every year from 2000 to 1 over 5 years").stringValue == "-78.1327585211%")
    #expect(calculate("decay every year from 1000 to 500 over 2 years").stringValue == "-29.2893218813%")
    #expect(calculate("growth every year from 30 to 20 over 0 years").stringValue == "0%")
    #expect(calculate("growth every 100 weeks from 30 to 20 over 99.99 hours").stringValue == "-100%")
    #expect(calculate("time from 12 to 12 at 2.5% growth every 0.5 years").stringValue == "0 years")
    #expect(calculate("time from 20 to 30 at 7% every 2 months 3 days").stringValue == "12.5762893997 months")
    #expect(calculate("growth every 100 weeks from 30 to 20 over 2 hours 30 min").stringValue == "-100%")
}

@Test func bareYearsBeforeANegativeStayDates() {
    #expect(calculate("growth every year from 2000 to -1 over 5 years").parsedExpression?.tokens.contains { $0.functionIdentifier == .growthOverExponentialChange } == false)
    #expect(calculate("decay every minute from 9999 to -20 over 1 min 30 s").stringValue == "Error: imaginary number")
}

@Test func spansRoundedByTheLexerTakeThePlainPath() {
    #expect(calculate("50% off 1.0005 s").stringValue == "0.5 s")
    #expect(calculate("50% off 2.0005 s").stringValue == "1 s")
    #expect(calculate("12.5% off 1.5 sec").stringValue == "1.312 s")
    #expect(calculate("33.3% on -1.5 s").stringValue == "-2 s")
}

@Test func relativeYearsBesideAFractionMatchNoInflation() {
    #expect(calculate("what will 100 be worth in next year with 2/3 inflation").stringValue == "0.6666666667")
    #expect(calculate("what will 100 be worth in 2027 with 2/3 inflation").stringValue == "60")
}

@Test func inflationPredictionsAreGregorianAndTablesUseTheCalendar() {
    let islamic = EngineCustomization(locale: Locale(identifier: "ar_SA"), calendar: Calendar(identifier: .islamicUmmAlQura))
    let year = Calendar(identifier: .gregorian).component(.year, from: islamic.clock())
    #expect(InflationTerms.today(islamic, InflationTerms.gregorian).year == year)
    let buddhist = EngineCustomization(locale: Locale(identifier: "en_US"), calendar: Calendar(identifier: .buddhist))
    #expect(Calculator(customization: buddhist).calculate("100 from 2000 is worth what today").evaluationResult != .none)
    let umalqura = EngineCustomization(locale: Locale(identifier: "en_US"), calendar: Calendar(identifier: .islamicUmmAlQura))
    #expect(Calculator(customization: umalqura).calculate("100 from 1447 is worth what today").evaluationResult == .none)
}

@Test func zoneFunctionsTakeHoursAndNestInDates() {
    #expect(calculate("kg time").evaluationResult == .none)
    #expect(calculate("kg time in g").evaluationResult == .none)
    #expect(calculate("time in EUR in USD").evaluationResult == .none)
    #expect(calculate("time at MW in kW").stringValue == "0.001 MW")
    #expect(calculate("time TW").parsedExpression?.tokens.first?.functionIdentifier == nil)
    #expect(calculate("hr time").parsedExpression?.tokens.first?.functionIdentifier == .timeInTimezone)
    #expect(calculate("time difference between ct and pt").parsedExpression?.tokens.first?.functionIdentifier == nil)
    #expect(calculate("time difference between ct and EST").stringValue == "1 hour")
    #expect(calculate("3 days from time in Paris").parsedExpression?.tokens.first?.functionIdentifier == .calendarUnitExpressionAfterDate)
    #expect(calculate("days in time in Paris").evaluationResult == .none)
}

@Test func foreignUnitZonesAndExhaustedScansLeaveWords() {
    let words = { (line: String) in calculate(line).parsedExpression?.tokens.filter { !$0.isWhitespace }.map(\.type) ?? [] }
    #expect(Set(words("kg time in g")) == [.wordComment])
    #expect(Set(words("time in EUR in USD")) == [.wordComment])
    #expect(calculate("(time in St. Petersburg)").parsedExpression?.tokens.first?.children.contains { $0.type == .wordFunction } == false)
    let paris = Array(repeating: "time in Paris", count: 152).joined(separator: " ")
    #expect(calculate(paris).evaluationResult == .none)
    #expect(calculate(paris + " + half of 10").stringValue == "5")
    #expect(calculate(paris + " + 5 kg in g").stringValue == "5,000 g")
    #expect(calculate(paris + " + 3pm in London").stringValue == "3:00 PM")
}

@Test func dateFunctionsFillIntervalEnds() {
    let first = { (line: String) in calculate(line).parsedExpression?.tokens.first?.functionIdentifier }
    #expect(first("3pm to JFK time") == .intervalBetweenDates)
    #expect(calculate("3pm in JFK time").stringValue == "3:00 PM")
    #expect(calculate("3pm as JFK time").parsedExpression?.tokens.last?.functionIdentifier == .timeInTimezone)
    #expect(calculate("now to 3 days from now").stringValue == "3 days")
    #expect(first("3 days ago to time in Paris") == .intervalBetweenDates)
    #expect(first("2 hours from now in JFK local time") == .dollarWorthAdjustedForInflation)
    #expect(first("3pm in 2 days to pt time") == .intervalBetweenDates)
}

@Test func calendarUnitsInTimesAndHolidaysAreNone() {
    #expect(calculate("day in noon").evaluationResult == .none)
    #expect(calculate("hours in christmas").evaluationResult == .none)
    #expect(calculate("day in March 3 at noon").evaluationResult == .none)
    #expect(calculate("days in March 2026").stringValue == "31 days")
}

@Test func millisecondSpansCountWholeOnes() {
    #expect(calculate("50 after 3.7 ms at 200% growth every ms").stringValue == "4,050")
    #expect(calculate("time from 20 to 30 at 5% every 3.7 ms").stringValue == "33.2415448901 ms")
    #expect(calculate("500 after 2 nanoseconds at 50% decay every seconds").stringValue == "499.9999993069")
}

@Test func bareLeftPixelsConvertAtADensity() {
    #expect(calculate("px to cm @ 326 ppi").stringValue == "0.007791411 cm")
}

@Test func growthOverAFractionOfAPeriod() {
    #expect(calculate("50 after 0.1 years at 200% growth every month").stringValue == "186.8596409423")
    #expect(calculate("50 after 0.001 weeks at 200% growth every hour").stringValue == "60.1348698176")
}

@Test func refusedDateAndPixelShapes() {
    #expect(calculate("-5 days ago").evaluationResult == .none)
    #expect(calculate("-5 year in the past").evaluationResult == .none)
    #expect(calculate("5 days ago").evaluationResult.datestampValue != nil)
    #expect(calculate("day in today").evaluationResult == .none)
    #expect(calculate("week in today").evaluationResult == .none)
    #expect(calculate("12 cm in mm at 96 ppi").evaluationResult == .none)
    #expect(calculate("12 km in cm at ppi").evaluationResult == .none)
    #expect(calculate("12 cm in px at 96 ppi").stringValue == "453.5433070866px")
}

@Test func bareYearsStayDatesUpTo5000AndParenthesesMatchNothing() {
    #expect(calculate("growth every year from 5000 to -1 over 5 years").evaluationResult.unitExpressionValue != nil)
    #expect(calculate("growth every year from 5001 to -1 over 5 years").stringValue == "-118.204913892%")
    #expect(calculate("time from 2000 to (-1) at 7% every year").stringValue == "7%")
    #expect(calculate("time from 20 to (-1) at 7% every year").evaluationResult == .none)
}

@Test func unitWordZonesReadThePlaceBeforeAConverter() {
    #expect(calculate("time in kg now to minutes").stringValue.hasSuffix(" min"))
    #expect(calculate("time in kg now + 1").evaluationResult.datestampValue != nil)
    #expect(calculate("time in mi to minutes").stringValue.hasSuffix(" min"))
    #expect(calculate("time at mi to minutes").stringValue.hasSuffix(" min"))
    #expect(calculate("time ct in g").evaluationResult == .none)
    #expect(calculate("time @ mi").evaluationResult.datestampValue != nil)
    #expect(calculate("date @ mi").evaluationResult.datestampValue != nil)
}

@Test func exhaustedScansCountDateFunctionsBeforeAZoneConverter() {
    let paris = { (count: Int, separator: String) in Array(repeating: "time in Paris", count: count).joined(separator: separator) }
    #expect(calculate(paris(150, " ")).evaluationResult.datestampValue != nil)
    #expect(calculate(paris(151, " ")).evaluationResult == .none)
    #expect(calculate(paris(100, " + ") + " + in Tokyo").evaluationResult == .none)
}

@Test func percentOffSpansTakeADateTrip() {
    #expect(calculate("50% off 1.0025 s").stringValue == "0.502 s")
    #expect(calculate("200% off 1.0005 s").stringValue == "-0.999 s")
    #expect(calculate("10% off 1 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents())))
    #expect(calculate("10% off 2.5 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents(second: 0))))
}

@Test func aUnitAfterASubexpressionFillsNoZone() {
    #expect(calculate("(5) kg time in g").stringValue == "5,000 g")
    #expect(calculate("5 kg time in g").stringValue == "5,000 g")
    #expect(calculate("kg time in g").evaluationResult == .none)
}

@Test func multipliersSplitYearsAndMonthsUnlessTheShareIsWhole() {
    #expect(calculate("3 years at 3x").stringValue == "1 year")
    #expect(calculate("4 years at 2x").stringValue == "2 years")
    #expect(calculate("time saved 6 years at 3x").stringValue == "4 years")
    #expect(calculate("time saved 4 months at 2x").evaluationResult.unitExpressionValue?.value == 2)
    #expect(calculate("2 hours 30 min at 1.25x").stringValue == "2 hours")
}

@Test func aVoidWeekdayLeavesTheIntervalNone() {
    #expect(calculate("now to 3pm in 2 days").evaluationResult == .none)
    #expect(calculate("today to noon in 1 week").evaluationResult == .none)
    #expect(calculate("3pm in 2 days to pt time").evaluationResult == .none)
}

@Test func multipliersSplitAFractionalSpan() {
    #expect(calculate("2.5 years at 2.5x").stringValue == "52 weeks 1 day 5 hours 49 min 12 s")
    #expect(calculate("2.5 years at 1.25x").stringValue == "104 weeks 2 days 11 hours 38 min 24 s")
    #expect(calculate("1.5 months at 0.5x").stringValue == "13 weeks 7 hours 27 min 18 s")
    #expect(calculate("2 years 6 months at 0.5x").stringValue == "5 years")
}

@Test func noYearAboveFiveThousandIsADate() {
    #expect(calculate("days until 5001").stringValue == "5,001")
    #expect(calculate("growth every year from 6000 to -0 over 5 years").stringValue == "6,000")
    #expect(calculate("100 from 5786 is worth what today").stringValue == "5,786")
}

@Test func anAmountBeforeAUnitWordLeavesThePlaceAndTheConverters() {
    #expect(calculate("(5) mi time").evaluationResult.datestampValue != nil)
    #expect(calculate("(5) ct date").evaluationResult.datestampValue != nil)
    #expect(calculate("(5) mi time in km").stringValue == "8.04672 km")
    #expect(calculate("sqrt(4) kg time in g").stringValue == "2,000 g")
    #expect(calculate("(5) time in kg in g").stringValue == "5,000 g")
}

@Test func twoBareUnitsAroundAConverterWordMatch() {
    let ru = { (expression: String) in StaticResources.$taskLanguage.withValue("ru") { calculate(expression).stringValue } }
    #expect(ru("kg в g") == "0.001 kg")
    #expect(ru("время в kg в g") == "0.001 kg")
    #expect(ru("5 kg в g") == "5,000 г")
}

@Test func sharesOfSpansReadTheWrittenAmount() {
    #expect(calculate("10% of 2.0045 s").stringValue == "0.2 s")
    #expect(calculate("50% of 500 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents(nanosecond: 250))))
    #expect(calculate("50% of 500 ns").stringValue == "2.5e-7 s")
    #expect(calculate("100% off 500 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents(nanosecond: 0))))
    #expect(calculate("12.5% of 500 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents())))
    #expect(calculate("200% of 2.5 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents(nanosecond: 5))))
    #expect(calculate("200% on 2.5 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents())))
    #expect(calculate("0% on 2.5 ns").evaluationResult == .timespan(Timespan(dateComponents: DateComponents(second: 0))))
}

@Test func anEnglishLocaleReadsMonthsInItsCalendar() {
    let umalqura = EngineCustomization(locale: Locale(identifier: "en_US@calendar=islamic-umalqura"), calendar: Calendar(identifier: .islamicUmmAlQura))
    #expect(Calculator(customization: umalqura).calculate("March 3").stringValue == "3")
    #expect(Calculator(customization: umalqura).calculate("Muharram 3").evaluationResult.datestampValue != nil)
    #expect(Calculator(customization: umalqura).calculate("100 from March 2020 is worth what today").stringValue == "2,020")
}

/// An operator before `time in __unit` leaves it unmatched whatever stands before the operator: `time` stays a date word, so the converter
/// after it stays one and the line is none.
@Test(arguments: ["true + time in kg in g", "today - time in EUR in g", "5% + time in m in g", "Q1 + time in kg in g", "5/2 + time in kg in g",
                  "kg - time in km in g", "- time in kg", "time + time in kg", "foo - time in kg", "abc - time in days", "time in kg", "foo time in kg"])
func anOperatorBeforeTimeInAUnitLeavesItUnmatched(_ expression: String) {
    #expect(calculate(expression).stringValue == "")
}

@Test(arguments: [
    ("$3k divided by 1h30m", "$2,000.00/hour"), ("$3k divided by 90 min", "$33.33/min"), ("10 km divided by 2 h 30 min", "4 km/hour"), ("100 divided by 2.5 days", "40/day"),
    ("45 s divided by 2 ft", "22.5 s/foot"), ("1h30m divided by 2 l", "0.75 hours/L"), ("1h30m multiplied by $20", "$30.00"), ("$20 multiplied by 1h30m", "$30.00"),
    ("2 hours divided by 3", "40 min"), ("2 hours divided by 30 min", "4"), ("1h20m multiplied by 2", "2 hours 40 min"), ("3 hours divided by 2 people", "1 hour 30 min"),
])
func countsASpanBesideAnAmountInItsLargestUnit(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: .notepad).calculate(expression).stringValue == expected)
}

@Test(arguments: [
    ("average of $20/day and $30/day", "$25.00/day"), ("sum of $20 a day and $30 a day", "$50.00/day"), ("min of $20/hour and $30/hour", "$20.00/hour"), ("count of $20/day and $30/day", "2"),
    ("average of 100 Mbps and 20 MB/s", "16.25 MB/s"), ("sum of $20/hour and $5/day", "$485.00/day"), ("average of $20/day", "$20.00/day"),
    ("average of $20 and $30", "$25.00"), ("sum of 1 + 2", "3"), ("$20/day and $30/day", "$30.00/day"),
])
func statisticsTakeRates(_ expression: String, _ expected: String) {
    #expect(Calculator(customization: .notepad).calculate(expression).stringValue == expected)
}

/// A list compiles a sequence only for a line that holds its words, so each sequence must be found from the text it matches.
@Test(arguments: ["en", "de", "es", "fr", "it", "ja", "ko", "ru", "zh-Hans"]) func eachSequenceIsFoundFromItsOwnWords(_ language: String) {
    let customization = EngineCustomization.notepad.convertTo(locale: Locale(identifier: language))
    let vocabulary = Vocabulary.current(locale: customization.locale)
    let line = { ParseContext(source: Source($0), customization: customization, variables: VariableList(), commenting: .none, vocabulary: vocabulary) }
    StaticResources.$taskLanguage.withValue(language) {
        let list = FunctionList(customization)
        let missed = FunctionList(customization).sequences(line("")).filter { sequence in
            let text = sequence.prototypes.map { prototype in
                switch prototype {
                case .literal(let word): word
                case .whitespace: " "
                default: "20"
                }
            }.joined()
            return text == text.lowercased() && !list.contained(in: Set(sequence.words), line(text)).contains { $0.expression == sequence.expression && $0.identifier == sequence.identifier }
        }
        #expect(missed.map(\.expression) == [])
    }
}

/// A sign word right before a number melts into it (ru `прибавить 50 на __percentage` compiles to `50 на __percentage`), and the phrase then matches
/// lines without that word.
@Test(arguments: [("en", "en_US"), ("de", "de_DE"), ("fr", "fr_FR"), ("es", "es_ES"), ("it", "it_IT"), ("ru", "ru_RU"), ("ja", "ja_JP"), ("ko", "ko_KR"), ("zh-Hans", "zh_Hans_CN")])
func phrasesKeepTheirSignWords(_ language: String, _ locale: String) {
    StaticResources.$taskLanguage.withValue(language) {
        let customization = EngineCustomization.notepad.convertTo(locale: Locale(identifier: locale))
        let phrases = StaticResources.decode([String: [String]].self, "functions", in: language).values.joined()
        let melted = phrases.filter { phrase in
            let context = ParseContext(source: Source(phrase), customization: customization, variables: VariableList(), commenting: .none, vocabulary: .current(locale: customization.locale))
            return Lexer.lexicalTokens(context, Lexer.Setup(context)).contains { $0.type == .number && $0.stringValue.contains(" ") && $0.stringValue.contains(where: \.isLetter) }
        }
        #expect(melted.isEmpty, "\(melted.prefix(5))")
    }
}
