import Foundation

/// Time zone words: abbreviations, UTC/GMT/Z and the US zone names.
enum TimeZones {
    static let gmt = TimeZone(secondsFromGMT: 0)!

    private static let usNames: [String: String] = [
        "et": "America/New_York", "eastern": "America/New_York",
        "pt": "America/Los_Angeles", "pacific": "America/Los_Angeles",
        "ct": "America/Chicago", "central": "America/Chicago",
        "mt": "America/Denver", "mountain": "America/Denver",
    ]

    private static let fixedOffsets: [String: Decimal] = {
        let offsets = StaticResources.decode([String: String].self, "zones")
        return offsets.compactMapValues { Decimal(string: $0, locale: NumberSyntax.posix) }
    }()

    /// The zone a word (and, for `Eastern Time`, the word after it) names, with the number of words it takes.
    static func named(_ text: String, followedBy next: String?, options: TimeZoneParsingOptions) -> (zone: TimeZone, words: Int)? {
        let lower = text.lowercased()
        if let identifier = usNames[lower], let zone = TimeZone(identifier: identifier) {
            let takesTime = lower.count > 2 && next?.lowercased() == "time"
            return (zone, takesTime ? 2 : 1)
        }
        guard let zone = abbreviation(text, options: options) else { return nil }
        return (zone, 1)
    }

    /// Codes are written in one case: `est` and `EST`, not `Est` (which stays a word).
    static func isOneCase(_ text: String) -> Bool {
        text == text.uppercased() || text == text.lowercased()
    }

    /// Whether `text` is a zone code under some options.
    static func isCode(_ text: String) -> Bool {
        let code = text.uppercased()
        return code == "UTC" || code == "GMT" || fixedOffsets[code] != nil
    }

    static func abbreviation(_ text: String, options: TimeZoneParsingOptions) -> TimeZone? {
        guard isOneCase(text) else { return nil }
        if options.requireUppercaseForAmbiguousTimezones, text != text.uppercased() { return nil }
        let code = text.uppercased()
        if code == "UTC" || code == "GMT" { return gmt }
        guard let hours = fixedOffsets[code] else { return nil }
        let fixed = TimeZone(secondsFromGMT: NSDecimalNumber(decimal: hours * 3600).intValue)
        switch options.timezoneCodeCorrectionBehavior {
        case .never:
            return fixed
        case .automatic:
            return foundationZone(code) ?? fixed
        case .onlyNonSummerCodes:
            guard !summerCodes.contains(code), let zone = foundationZone(code) else { return fixed }
            return zone
        }
    }

    private static let summerCodes: Set<String> = ["ACDT", "ADT", "AEDT", "AKDT", "AWDT", "BRST", "BST", "CDT", "CEST", "CLST", "EDT", "EEST", "MDT", "MSD", "NDT", "NZDT", "PDT", "WEST"]

    private static func foundationZone(_ code: String) -> TimeZone? {
        TimeZone.abbreviationDictionary[code].flatMap(TimeZone.init(identifier:))
    }
}
