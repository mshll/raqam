import Foundation

/// Variables that name other lines: `lineN`, `↑` and the previous-line words, and line-reference UIDs.
struct RelativeVariables {
    let lines: [Line]
    let index: LineIndex
    let options: AdditionalOptions
    /// The lines with a line reference, in order.
    let referenced: [LineIndex]

    static let arrow = "↑"

    var isPossible: Bool {
        options.includeVariableReferencingPreviousLine || options.contextualDatespans || options.includeVariablesReferencingLineNumbers
            || referenced.first.map { $0 < index } ?? false
    }

    func variables(_ tokens: [Token]) -> [Variable] {
        let words = tokens.flatMap(\.flattened).filter { $0.type == .wordComment }
        var variables = references(lines[index].expression)
        if options.includeVariableReferencingPreviousLine || options.contextualDatespans, let target = previousLineTarget {
            let names = options.contextualDatespans ? [Self.arrow] : words.isEmpty ? [] : Self.keywords.filter(lines[index].expression.contains)
            variables += names.map { name in
                var arrow = variable(name, .relativeLineReference, target)
                if options.contextualDatespans { arrow.contextualDate = Self.contextualDate(lines[target].referencableResult?.evaluationResult) }
                return arrow
            }
        }
        if options.includeVariablesReferencingLineNumbers {
            variables += Set(words.compactMap { Self.lineNumber($0.stringValue) }).sorted().compactMap { number in
                number <= index && lines[number - 1].result != nil ? variable("line\(number)", .lineReference, number - 1) : nil
            }
        }
        return variables
    }

    /// The month a datestamp sets, or a datespan's exclusive end (`Q1 2026` names April). A declaration line holds a variable, not a date
    /// (`trip = March 2026` sets none).
    private static func contextualDate(_ result: EvaluationResult?) -> Date? {
        switch result {
        case .date(let stamp)?: stamp.date
        case .datespan(let span)?: span.endDate
        default: nil
        }
    }

    private var previousLineTarget: LineIndex? {
        Self.previousLineTarget(lines, before: index)
    }

    /// The nearest line above with a result, else the line directly above (`// c`, `↑` reads line 0).
    static func previousLineTarget(_ lines: [Line], before index: LineIndex) -> LineIndex? {
        previousLineWithResult(lines, before: index) ?? (index > 0 ? index - 1 : nil)
    }

    /// The nearest line above with a result that is not empty; an error counts even when it shows nothing (`y = line1 * 41` after an empty
    /// line).
    static func previousLineWithResult(_ lines: [Line], before index: LineIndex) -> LineIndex? {
        lines[..<index].lastIndex { $0.result.map { !$0.isEmptyResult } ?? false }
    }

    /// A divider line's UID names nothing, whatever `dividersResetVariableScope` says.
    private func references(_ expression: String) -> [Variable] {
        referenced.prefix { $0 < index }.compactMap { target in
            guard let reference = lines[target].lineReference, !lines[target].isDivider, expression.contains(reference.UID) else { return nil }
            return variable(reference.UID, .lineReference, target)
        }
    }

    /// A reference reads the target's running value when it has one. A line without a result (`// c`) voids `↑` (`↑ + 1` is none; Raqam's
    /// evaluator voids a clause on `.error(.Other)`, except that a leading void reference before a minus drops out: `↑ - 1` = -1). A UID to
    /// such a line acts like a variable holding an error: it drops out beside `+`, `-` and after `*` but voids a clause it leads with `*`
    /// or `/` (`<uid> + 1` = 1, `<uid> - 7 * 24` = -168, `<uid> * 8` is none).
    private func variable(_ name: String, _ type: Variable.VariableType, _ target: LineIndex) -> Variable {
        var variable = Variable(name: name, value: "", type: type)
        variable.definition = lines[target].referencableResult.map { SheetScope.referenced($0.evaluationResult) } ?? (type == .relativeLineReference ? .error(.Other) : .error(.SilentError))
        variable.declaringLineIndex = target
        return variable
    }

    /// `line` then a run of digits read as N; the variable is named `line` + N, so `line01` names `line1`.
    private static func lineNumber(_ word: String) -> Int? {
        guard word.hasPrefix("line") else { return nil }
        guard let number = Int(String(word.reversed().prefix { $0.isNumber }.reversed()), radix: 10), number > 0 else { return nil }
        return word == "line\(number)" ? number : nil
    }

    private static let keywords: [String] = {
        let english = ["previous line", "line above", "prev", arrow]
        guard let language = interfaceLanguage, language != "en" else { return english }
        return english + StaticResources.decode([String: [String]].self, "lines", in: language)["previous", default: []]
    }()

    /// The language Foundation picks for the bundle: the user's languages when the app allows mixed localizations, else the app's own
    /// localization.
    private static var interfaceLanguage: String? {
        let mixed = Bundle.main.object(forInfoDictionaryKey: "CFBundleAllowMixedLocalizations") as? Bool ?? false
        let preferences = mixed ? Locale.preferredLanguages : Bundle.main.preferredLocalizations
        return Bundle.preferredLocalizations(from: StaticResources.languages.sorted(), forPreferences: preferences).first
    }
}
