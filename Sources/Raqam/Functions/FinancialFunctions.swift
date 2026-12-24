import Foundation

extension WordFunctionHandler {
    static var financial: [WordFunctionHandler] {
        [
            WordFunctionHandler([.returnOnInvestment]) { call in
                guard let invested = call[0].decimalValue, let returned = call[1].decimalValue(inCurrencyOf: call[0]) else { return .none }
                return .multiplier(Multiplier(decimalValue: Finance.returnOnInvestment(invested, returned)))
            },
            WordFunctionHandler([.returnOnInvestmentAfter]) { call in
                guard call.arguments.count == 4, Finance.period(call.arguments[0].matchedToken) == Finance.yearly,
                      let invested = call[1].decimalValue, let returned = call[2].decimalValue(inCurrencyOf: call[1]), let years = Finance.years(call[3]),
                      let rate = Finance.annualReturn(invested, returned, years: years) else { return .none }
                return .percentage(Percentage(decimalValue: rate))
            },
            WordFunctionHandler([.investmentRequiredForReturn]) { call in
                guard let rate = call.values.lazy.compactMap(Finance.rate).first else { return .none }
                switch call[0].resolved {
                case .unitRate(let income):
                    guard let unit = income.ofUnit, let v = Finance.investmentRequired(income.value, rate, per: income.perUnit) else { return .none }
                    return .unitExpression(UnitExpression(value: v, unit: unit))
                case .decimalRate(let income):
                    return Finance.investmentRequired(income.value, rate, per: income.perUnit).map(Arithmetic.result) ?? .none
                default: return .none
                }
            },
            WordFunctionHandler([.presentValue]) { call in
                FinancialTerms(call).map { $0.shaped(Finance.presentValue($0.amount, years: $0.years, rate: $0.rate)) } ?? .none
            },
            WordFunctionHandler([.periodicLoanRepayment]) { call in
                FinancialTerms(call).map { $0.shaped(Finance.loanPayment($0.amount, years: $0.years, rate: $0.rate) / $0.periodsPerYear(default: Finance.monthly)) } ?? .none
            },
            WordFunctionHandler([.totalLoanRepayment]) { call in
                FinancialTerms(call).map { $0.shaped(Finance.totalRepayment($0)) } ?? .none
            },
            WordFunctionHandler([.totalInterestOnLoanRepayment]) { call in
                FinancialTerms(call).map { $0.shaped(Finance.totalRepayment($0) - $0.amount) } ?? .none
            },
            WordFunctionHandler([.periodicInterestOnLoanRepayment]) { call in
                FinancialTerms(call).map { terms in
                    let interest = Finance.totalRepayment(terms) - terms.amount
                    return terms.shaped(interest / terms.years / terms.periodsPerYear(default: Finance.monthly))
                } ?? .none
            },
            WordFunctionHandler([.compoundInterest, .compoundInterestCompoundingOverPeriod]) { call in
                RegularSavings(call)?.total ?? FinancialTerms(call).map { $0.shaped(Finance.compound($0, interestOnly: false)) } ?? .none
            },
            WordFunctionHandler([.compoundInterestSansPrincipal, .compoundInterestSansPrincipalCompoundingOverPeriod]) { call in
                RegularSavings(call)?.interest ?? FinancialTerms(call).map { $0.shaped(Finance.compound($0, interestOnly: true)) } ?? .none
            },
            WordFunctionHandler([.regularSavingsForGoal]) { call in
                guard let goal = call.arguments.first(where: Finance.isAmount)?.functionArgument, let value = goal.decimalValue,
                      let period = call.arguments.lazy.compactMap({ Finance.paymentsPerYear($0.matchedToken) }).first,
                      let plan = PaymentPlan(call, paymentsPerYear: period), plan.payments > 0 else { return .none }
                return FinancialTerms.shaped(value / plan.balancePerPayment, like: goal)
            },
            WordFunctionHandler([.priceAtPackPrice]) { call in
                let counts = call.values.filter { $0.unitExpressionValue == nil }.compactMap(\.decimalValue)
                guard let price = call.values.lazy.compactMap(\.unitExpressionValue).first, price.unit.isCurrency, counts.count == 2, counts[1] > 0 else { return .none }
                return .unitExpression(UnitExpression(value: counts[0] * price.value / counts[1], unit: price.unit))
            },
        ]
    }
}

/// An optional leading `__period`, the amount, the rate, the term in years and an optional compounding
/// period.
struct FinancialTerms {
    let shape: EvaluationResult
    let amount: Decimal
    let rate: Decimal
    let years: Decimal
    let period: Int?
    let compounding: Int

    init?(_ call: WordFunctionCall) {
        let arguments = call.arguments
        period = arguments.first.flatMap { Finance.period($0.matchedToken) }
        guard let index = arguments.firstIndex(where: Finance.isAmount), index == (period == nil ? 0 : 1), let value = arguments[index].functionArgument.decimalValue,
              let (rate, interval) = arguments.lazy.compactMap({ Finance.yearlyRate($0.functionArgument) }).first,
              let years = arguments.indices.lazy.filter({ $0 != index }).compactMap({ Finance.term(arguments[$0]) }).first
                ?? Finance.periods(arguments, after: index)
        else { return nil }
        let amount = arguments[index]
        shape = amount.functionArgument.resolved
        self.amount = value
        self.rate = rate
        self.years = years
        compounding = arguments.count > 1 ? arguments.last.flatMap { Finance.compounding($0.matchedToken) } ?? interval : interval
    }

    func periodsPerYear(default index: Int) -> Decimal {
        Decimal(floatLiteral: Finance.periodsPerYear[period ?? index])
    }

    func shaped(_ value: Decimal) -> EvaluationResult {
        Self.shaped(value, like: shape)
    }

    /// The result takes the amount's kind; no rounding.
    static func shaped(_ value: Decimal, like amount: EvaluationResult) -> EvaluationResult {
        switch amount.resolved {
        case .unitExpression(let expression): .unitExpression(UnitExpression(value: value, unit: expression.unit))
        case .percentage: .percentage(Percentage(decimalValue: value))
        default: Arithmetic.result(value)
        }
    }
}

/// Equal payments at the end of every period at a yearly rate. Interest compounds with every payment unless the phrase names another interval.
struct PaymentPlan {
    let payments: Decimal
    private let growth: Decimal

    /// Without a rate the payments earn nothing.
    init?(_ call: WordFunctionCall, paymentsPerYear: Decimal) {
        guard let years = call.arguments.lazy.compactMap(Finance.term).first else { return nil }
        payments = paymentsPerYear * years
        let rate = call.values.lazy.compactMap(Finance.yearlyRate).first?.rate ?? 0
        let named = call.identifier == .compoundInterest || call.identifier == .compoundInterestSansPrincipal ? nil : call.arguments.last.flatMap { Finance.compounding($0.matchedToken) }
        let intervals = named.map { Decimal(floatLiteral: Finance.compoundingsPerYear[$0]) } ?? paymentsPerYear
        let interval = 1 + rate / intervals
        growth = intervals == paymentsPerYear ? interval : Arithmetic.power(interval, intervals / paymentsPerYear)
    }

    /// What 1 paid in at the start becomes.
    var lumpSumGrowth: Decimal { Arithmetic.power(growth, payments) }

    /// What payments of 1 add up to.
    var balancePerPayment: Decimal {
        growth == 1 ? payments : (Arithmetic.power(growth, payments) - 1) / (growth - 1)
    }
}

/// `$500 a month for 10 years at 7%` = $86,542.40, `$500 monthly`, de `monatlich 500 €`.
struct RegularSavings {
    private let amount: EvaluationResult
    private let payment: Decimal
    private let plan: PaymentPlan
    /// What the plan starts with, compounding with the payments.
    private var start = Decimal(0)

    init?(_ call: WordFunctionCall) {
        guard let (start, rest) = Self.startingAmount(call) else {
            self.init(regular: call)
            return
        }
        self.init(regular: rest)
        self.start = start
    }

    /// The first of two amounts of money and the call without it; a payment after the plan goes first (`$10000 at 7% for 10 years plus $500 a month`).
    private static func startingAmount(_ call: WordFunctionCall) -> (Decimal, WordFunctionCall)? {
        let isMoney = { (value: EvaluationResult) in
            if case .unitRate(let rate) = value.resolved { return rate.ofUnit?.isCurrency == true }
            return value.unitExpressionValue?.unit.isCurrency == true
        }
        guard let start = call[0].resolved.unitExpressionValue, call.values.filter(isMoney).count == 2 else { return nil }
        var rest = Array(call.arguments.dropFirst())
        if let last = rest.last, isMoney(last.functionArgument) { rest = [last] + rest.dropLast() }
        return (start.value, WordFunctionCall(identifier: call.identifier, prototypeExpression: call.prototypeExpression, arguments: rest, token: call.token, evaluator: call.evaluator))
    }

    private init?(regular call: WordFunctionCall) {
        let period: Decimal?
        switch call[0].resolved {
        case .unitRate(let rate):
            guard let unit = rate.ofUnit, unit.isCurrency else { return nil }
            (amount, payment, period) = (.unitExpression(UnitExpression(value: rate.value, unit: unit)), rate.value, Finance.unitsPerYear[rate.perUnit.identifier])
        case .decimalRate(let rate): (amount, payment, period) = (.decimal(rate.value), rate.value, Finance.unitsPerYear[rate.perUnit.identifier])
        default:
            // The period is beside the amount, a named compounding interval ends the phrase. Before the amount of an interest it asks for the average
            // (`monthly interest on $1000`).
            let pair = call.arguments.prefix(2)
            let asksForTotal = [.compoundInterest, .compoundInterestCompoundingOverPeriod].contains(call.identifier)
            guard call.arguments.count > 3, asksForTotal || Finance.isAmount(call.arguments[0]), let sum = pair.first(where: Finance.isAmount)?.functionArgument, let number = sum.decimalValue else { return nil }
            (amount, payment, period) = (sum, number, pair.lazy.compactMap { Finance.paymentsPerYear($0.matchedToken) }.first)
        }
        guard let period, let plan = PaymentPlan(call, paymentsPerYear: period) else { return nil }
        self.plan = plan
    }

    var total: EvaluationResult { FinancialTerms.shaped(start * plan.lumpSumGrowth + payment * plan.balancePerPayment, like: amount) }
    var interest: EvaluationResult { FinancialTerms.shaped(payment * (plan.balancePerPayment - plan.payments), like: amount) }
}

/// The arithmetic of the financial functions; the order of operations decides the last digits.
enum Finance {
    static let monthly = 3
    static let yearly = 5
    /// Periodicity hourly ... yearly.
    static let periodsPerYear: [Double] = [8765.82, 365.2425, 52.1775, 12, 4, 1]
    /// Compounding intervals: yearly, semiannually, quarterly, monthly, weekly, daily, hourly.
    static let compoundingsPerYear: [Double] = [1, 2, 4, 12, 52.1775, 365.2425, 8765.82]
    static let secondsPerYear = Decimal(31556952)

    static func returnOnInvestment(_ invested: Decimal, _ returned: Decimal) -> Decimal {
        (returned - invested) / invested
    }

    static func annualReturn(_ invested: Decimal, _ returned: Decimal, years: Decimal) -> Decimal? {
        guard years >= Decimal(floatLiteral: 1.0) else { return nil }
        let growth = Decimal(floatLiteral: 1.0) + (returned - invested) / invested
        return Arithmetic.power(growth, Decimal(floatLiteral: 1.0) / years) - Decimal(floatLiteral: 1.0)
    }

    static func presentValue(_ amount: Decimal, years: Decimal, rate: Decimal) -> Decimal {
        (amount * Decimal(integerLiteral: 1)) / Arithmetic.power(Decimal(floatLiteral: 1.0) + rate, years)
    }

    /// The yearly payment of a loan paid monthly: `((L * q) * 12)`; without interest each payment is a share of the loan.
    static func loanPayment(_ loan: Decimal, years: Decimal, rate: Decimal) -> Decimal {
        guard rate != 0 else { return CurrencyArithmetic.ratio(loan, years) }
        let p = Arithmetic.power(Decimal(floatLiteral: 1.0) + rate / Decimal(floatLiteral: 12.0), years * Decimal(integerLiteral: 12))
        let q = ((rate / Decimal(floatLiteral: 12.0)) * p) / (p - Decimal(floatLiteral: 1.0))
        return (loan * q) * Decimal(integerLiteral: 12)
    }

    static func totalRepayment(_ terms: FinancialTerms) -> Decimal {
        terms.rate == 0 ? terms.amount : loanPayment(terms.amount, years: terms.years, rate: terms.rate) * terms.years
    }

    /// The amount after the term, or its interest: the whole of it, or with a `__period` word the average in each period (`monthly
    /// interest on $1000 at 12% for 2 years` = $254.40 / 24 = $10.60).
    static func compound(_ terms: FinancialTerms, interestOnly: Bool) -> Decimal {
        let n = Decimal(floatLiteral: compoundingsPerYear[terms.compounding])
        let growth = Arithmetic.power(Decimal(floatLiteral: 1.0) + terms.rate / n, n * terms.years)
        let total = interestOnly ? terms.amount * growth - terms.amount : terms.amount * growth
        guard interestOnly, terms.period != nil, terms.years != 0 else { return total }
        return total / terms.periodsPerYear(default: yearly) / terms.years
    }

    static func investmentRequired(_ income: Decimal, _ rate: Decimal, per unit: RaqamUnit) -> Decimal? {
        unitsPerYear[unit.identifier].map { income / (rate / $0) }
    }

    static let unitsPerYear: [UnitIdentifier: Decimal] = [
        .years: Decimal(floatLiteral: 1.0), .months: Decimal(floatLiteral: 12.0), .weeks: Decimal(floatLiteral: 52.1775),
        .days: Decimal(floatLiteral: 365.0), .hours: Decimal(floatLiteral: 8765.82), .minutes: Decimal(floatLiteral: 525949.2),
        .seconds: Decimal(31556952),
    ]

    static func rate(_ value: EvaluationResult) -> Decimal? {
        if case .percentage(let percentage) = value.resolved { return percentage.decimalValue }
        return nil
    }

    /// The rate for a year and the compounding interval it names: `7%` and `7% per year` are yearly, `1% per month` is 12% compounding monthly.
    static func yearlyRate(_ value: EvaluationResult) -> (rate: Decimal, compounding: Int)? {
        if let rate = rate(value) { return (rate, 0) }
        guard case .percentageRate(let rate) = value.resolved, let interval = rateUnits.firstIndex(of: rate.perUnit.identifier) else { return nil }
        return (rate.percentage.decimalValue * Decimal(floatLiteral: compoundingsPerYear[interval]), interval)
    }

    /// The unit of each interval of `compoundingsPerYear`; none is half or a quarter of a year long.
    private static let rateUnits: [UnitIdentifier?] = [.years, nil, nil, .months, .weeks, .days, .hours]

    /// The amount: a number or unit expression, or a variable or bracket holding one (`on c`, `on (2 years)`).
    static func isAmount(_ argument: WordFunctionArgument) -> Bool {
        switch argument.matchedToken.type {
        case .number, .unitExpression: return true
        case .variable, .subexpression:
            switch argument.functionArgument.resolved {
            case .decimal, .unitExpression: return true
            default: return false
            }
        default: return false
        }
    }

    /// The term: a time span, or a variable or bracket holding a duration (`for t`, `for (1 year 6 months)`).
    static func term(_ argument: WordFunctionArgument) -> Decimal? {
        [.timespan, .variable, .subexpression].contains(argument.matchedToken.type) ? years(argument.functionArgument) : nil
    }

    /// A term in years: one duration converted to years, or several summed in seconds, the sub-second rest included
    /// (`99.99 years` is 99 years ... 30 s 480,000,000 ns).
    static func years(_ value: EvaluationResult) -> Decimal? {
        switch value.resolved {
        case .unitExpression(let expression) where expression.unit.unitType == .duration:
            guard expression.unit.identifier != .years else { return expression.value }
            let converter = expression.unit.converter
            return ((expression.value * converter.coefficient + converter.constant) - converter.constant) / secondsPerYear
        case .timespan(let timespan):
            return Timespans.seconds(timespan.dateComponents) / secondsPerYear
        default: return nil
        }
    }

    /// ja `10000 の 6__period`: a number then a period word after the amount is a term of that many periods
    /// (`6 monthly` = half a year, `3monthly` = a quarter), in seconds like a duration.
    static func periods(_ arguments: [WordFunctionArgument], after amount: Int) -> Decimal? {
        let seconds: [Decimal] = [3600, 86400, 604800, 2629746, 7889238, secondsPerYear]
        for index in arguments.indices where index > amount + 1 {
            guard let period = period(arguments[index].matchedToken), arguments[index - 1].matchedToken.type == .number,
                  let count = arguments[index - 1].functionArgument.decimalValue else { continue }
            return period == yearly ? count : count * seconds[period] / secondsPerYear
        }
        return nil
    }

    /// A `__period` word: its Periodicity index, hourly 0 ... yearly 5.
    static func period(_ token: Token) -> Int? {
        let words: [TokenSubType] = [.periodWordHourly, .periodWordDaily, .periodWordWeekly, .periodWordMonthly, .periodWordQuarterly, .periodWordYearly]
        return token.type == .periodicity ? words.firstIndex(of: token.subType) : nil
    }

    /// The payments in a year of a `__period` word or a time unit (`monthly`, `a month`).
    static func paymentsPerYear(_ token: Token) -> Decimal? {
        period(token).map { Decimal(floatLiteral: periodsPerYear[$0]) } ?? (token.type == .unit ? token.value?.unitValue.flatMap { unitsPerYear[$0.identifier] } : nil)
    }

    /// A compounding word: its index in `compoundingsPerYear` (a day or month unit also counts).
    static func compounding(_ token: Token) -> Int? {
        if let period = period(token) { return [6, 5, 4, 3, 2, 0][period] }
        guard token.type == .unit else { return nil }
        switch token.value?.unitValue?.identifier {
        case .days: return 5
        case .months: return 3
        default: return nil
        }
    }
}

extension EvaluationResult {
    /// The number of this amount in the currency of `other`; anything but two currencies is the number as it is.
    fileprivate func decimalValue(inCurrencyOf other: EvaluationResult) -> Decimal? {
        guard let amount = unitExpressionValue, amount.unit.isCurrency, let currency = other.unitExpressionValue?.unit, currency.isCurrency, amount.unit != currency else {
            return decimalValue
        }
        return amount.converted(to: currency).value
    }
}
