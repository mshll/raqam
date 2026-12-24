/// `"` is an inch mark when each one on the line is glued to the end of a number and has a space or nothing after it (`12" + 12"` = 2 feet);
/// one that is not makes them all quotation marks (`5" + 6"x` = 5, `"abc" 5" + 6` = 11). The number starts a word (`(5" + 6)` = 11, `-5"` = -5),
/// follows `'` (`6'2"`) or a `/` glued to a number (`3/4" + 1/2"` = 1.25 inches), but does not end a mixed fraction (`1 1/2"` = 1.5).
enum InchMarks {
    static func areAll(_ tokens: [Token]) -> Bool {
        var found = false
        for index in tokens.indices where tokens[index].type == .quotationMark {
            guard isInchMark(tokens, index) else { return false }
            found = true
        }
        return found
    }

    private static func isInchMark(_ tokens: [Token], _ index: Int) -> Bool {
        guard index + 1 == tokens.count || tokens[index + 1].isWhitespace, index > 0, isUnsignedNumber(tokens[index - 1]) else { return false }
        var start = index - 1
        while start > 1, tokens[start - 1].is(.operator, .divisionOperator), tokens[start - 1].stringValue == "/", isUnsignedNumber(tokens[start - 2]) { start -= 2 }
        guard start > 0 else { return true }
        guard tokens[start - 1].isWhitespace else { return tokens[start - 1].stringValue == "'" }
        return start == index - 1 || start == 1 || !isUnsignedNumber(tokens[start - 2])
    }

    /// A sign with a space after it is a subtraction the lexer has not split yet (`9" - 28"`).
    private static func isUnsignedNumber(_ token: Token) -> Bool {
        guard token.type == .number, let first = token.stringValue.first else { return false }
        return !"+-–−".contains(first) || token.stringValue.dropFirst().first?.isWhitespace == true
    }
}
