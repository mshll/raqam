import Foundation

enum CurrencyPrecision: Equatable {
    case minorDigits(Int)
    case crypto
    case subunit

    private static let zeroDigitCodes: Set = ["BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX", "VND", "VUV", "XAF", "XOF", "XPF"]
    private static let threeDigitCodes: Set = ["BHD", "JOD", "KWD", "LYD", "OMR", "TND"]
    static let cryptoCodes: Set = [
        "ADA", "AVAX", "BCH", "BNB", "BSV", "BTC", "DASH", "DOGE", "DOT", "EOS", "ETC", "ETH", "LINK", "LTC", "LUNA", "NEO", "POL", "SHIB", "SOL", "TON", "TRX", "UNI", "USDT", "XLM", "XMR", "XRP",
    ]

    init?(_ unit: RaqamUnit) {
        switch unit.identifier {
        case .currencySatoshi, .currencyDollarCents, .currencyBritishPence, .currencyEuroCents, .currencyWei: self = .subunit
        case .currencyGwei: self = .crypto
        default:
            guard unit.isCurrency else { return nil }
            let code = String(unit.identifier.rawValue.dropFirst("currency".count))
            if Self.cryptoCodes.contains(code) {
                self = .crypto
            } else {
                self = .minorDigits(Self.threeDigitCodes.contains(code) ? 3 : Self.zeroDigitCodes.contains(code) ? 0 : 2)
            }
        }
    }
}

extension RaqamUnit {
    var isCurrency: Bool { identifier.rawValue.hasPrefix("currency") }
}

extension ResultFormatter {
    private static let smallAmountBound = Decimal(string: "0.01", locale: Locale(identifier: "en_US_POSIX"))!

    func currencyAmount(_ amount: Decimal, unit: RaqamUnit, precision: CurrencyPrecision) -> (stored: Decimal, text: String?) {
        let digits = currencyDigits(amount, precision: precision, dp: preferences.dp)
        let rounds = preferences.currencyFormattingPreferences.roundResults && FractionalCurrency.byIdentifier[unit.identifier] == nil
        let stored = rounds ? amount.rounded(digits, .plain) : amount
        let display = currencyDigits(stored, precision: precision, dp: digits)
        let minimum = display <= 4 ? display : digits <= 4 ? digits : preferences.alwaysShowAtLeastThisManyDP
        return (stored, decimalText(stored, currencyScalars: currencyScalarSystem(unit), dp: display, minimumFractionDigits: minimum))
    }

    func currencyScalarSystem(_ unit: RaqamUnit) -> ScalarSystem {
        scalarSystem(currency: displaysCurrencySymbol(unit))
    }

    private func currencyDigits(_ amount: Decimal, precision: CurrencyPrecision, dp: Int) -> Int {
        if style(of: amount, currency: true) == .currencyScalar { return 3 }
        if dp > 2 && customization.featureFlags.cosmeticallyLenientInterpretationOfCommaAsThousandsSeparatorForEuropeans && locale.decimalSeparator == ","
            && typedCurrencyFractionDigits == 3
        {
            return 3
        }
        let currency = preferences.currencyFormattingPreferences
        guard currency.roundResults else { return amount.isInteger && !currency.showTrailingZeros ? 0 : dp }
        switch precision {
        case .minorDigits(0), .subunit: return 0 < amount && amount < 1 ? 2 : 0
        case .minorDigits(3): return 3
        case .crypto: return dp
        case .minorDigits:
            if 0 < amount && amount < Self.smallAmountBound { return dp }
            if !amount.isInteger { return min(dp, 2) }
            return currency.showTrailingZeros ? 2 : 0
        }
    }

    private var typedCurrencyFractionDigits: Int {
        let amounts = tokens?.tokens.filter { $0.type == .unitExpression && $0.value?.unitExpressionValue?.unit.isCurrency == true } ?? []
        return amounts.map(typedFractionDigits).max() ?? 0
    }

    private func typedFractionDigits(_ amount: Token) -> Int {
        guard let number = amount.subtokens?.tokens.first(where: { $0.type == .number }), let value = number.value?.decimalValue,
            !value.isNaN, !value.isInteger
        else { return 0 }
        let separator = locale.decimalSeparator.flatMap { $0 != "." && number.stringValue.contains($0) ? $0 : nil } ?? "."
        let parts = number.stringValue.split(separator: separator)
        return parts.count > 1 ? parts[1].count : 0
    }
}
