import Foundation

/// Text-only classification of a sheet line.
enum LineStyle {
    case plain
    case heading
    case label
    case comment
    case divider

    static let dividerMarker: Unicode.Scalar = "\u{2063}"

    init(_ expression: String) {
        switch expression.unicodeScalars.first {
        case "#":
            if let space = expression.range(of: "# "), expression[..<space.lowerBound].allSatisfy({ $0 == "#" }) {
                self = .heading
                return
            }
        case "/":
            if expression.hasPrefix("// ") {
                self = .comment
                return
            }
        case Self.dividerMarker:
            self = .divider
            return
        default: break
        }
        self = expression.contains(": ") ? .label : .plain
    }
}
