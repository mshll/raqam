import Foundation

extension ParseContext {
    /// `ordinalLabelParsing`: a bare unit word and the plain number after it are one label, no value: `Day 1` and `Day one` are none, `Day
    /// 1 5` = 5, `fiscal year 2025` is none. A bracket keeps its pair (`(Day 3)` = 3), and a number that formed something else stays it
    /// (`Day 3%`, `Day 3 kg`, `Day 3:00`).
    func ordinalLabels(_ tokens: [Token]) -> [Token] {
        guard customization.featureFlags.ordinalLabelParsing else { return tokens }
        var result: [Token] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token.type == .variableDeclaration {
                result.append(token.retyped(token.type, children: ordinalLabels(token.children)))
                index += 1
                continue
            }
            guard token.isBareUnit, let end = tokens[(index + 1)...].firstIndex(where: { !$0.isWhitespace }), [.number, .numberWord].contains(tokens[end].type),
                  !tokens[end].isSigned else {
                result.append(token)
                index += 1
                continue
            }
            let parts = [token.retyped(.unit)] + tokens[(index + 1)...end]
            let label = source.token(.ordinalLabel, spanning: parts)
            result.append(label)
            index = end + 1
        }
        return result
    }
}

private extension Token {
    /// `-3` keeps its sign as an operator, so `Hr -3` = -3 and `Day -3 + 5` = 2.
    var isSigned: Bool {
        ["-", "+", "−"].contains(stringValue.first.map(String.init))
    }

    var isBareUnit: Bool {
        // ja and zh `日`, `月` reach here as date words (`日 1` is a label).
        guard [.unit, .wordComment, .dateWord].contains(type), case .unit(let unit)? = value else { return false }
        return !unit.isCurrency
    }
}

extension Engine {
    /// A line with no answer where an operator stands before a label fails (`Day 3 + Day 4`, `+ Day 3`, `abc - Day 3` are
    /// SilentError; `Day 3 + Day 4 + 1` = 1, `Day 3 + abc` is none).
    func labelledOperation(_ tokens: [Token], _ result: EvaluationResult) -> EvaluationResult {
        guard customization.featureFlags.ordinalLabelParsing, case .none = result else { return result }
        let significant = tokens.filter { !$0.isWhitespace }
        let vocabulary = Vocabulary.current(locale: customization.locale)
        let hasLabelOperand = zip(significant, significant.dropFirst()).contains { $0.isArithmeticSign && $1.isDemotedLabel(vocabulary) }
        return hasLabelOperand ? .error(.SilentError) : result
    }
}

private extension Token {
    /// `+`, `-`, `*`, `/`, kept as an operator or made a word for want of an operand.
    var isArithmeticSign: Bool {
        (type == .operator || type == .wordComment) && ["+", "-", "*", "/", "×", "÷", "−"].contains(stringValue)
    }

    /// A label in the default view: a word over the unit word, spaces and the number (`Day 3`, `Day one`).
    func isDemotedLabel(_ vocabulary: Vocabulary) -> Bool {
        let parts = children.filter { !$0.stringValue.allSatisfy(\.isWhitespace) }
        guard type == .wordComment, parts.count == 2, parts.allSatisfy({ $0.type == .wordComment && $0.children.isEmpty }),
              parts[0].stringValue.first?.isLetter == true else { return false }
        let number = parts[1].stringValue
        return number.first?.isNumber == true || vocabulary.numberWord(number[...]) != nil
    }
}
