extension UnitIdentifier {
    public var currencyCode: CurrencyCode? {
        switch self {
        case .currencyWei, .currencyGwei, .currencyDollarCents, .currencyBritishPence, .currencyEuroCents:
            nil
        default:
            rawValue.hasPrefix("currency") ? String(rawValue.dropFirst("currency".count)) : nil
        }
    }
}
