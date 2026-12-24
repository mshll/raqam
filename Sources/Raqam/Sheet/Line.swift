import Foundation

public typealias UID = String

public let UntokenizedLineReference = "line"

public struct LineReference: Hashable, Codable, Sendable, CustomStringConvertible {
    public let UID: String

    public init(UID: String) {
        self.UID = UID
    }

    public var description: String { UID }
}

public struct Line: Identifiable, Sendable {
    public enum CalculationBehaviour: String, Hashable, Codable, Sendable {
        case evaluatesExpression
        case definesFunction
        case tripWaypoint
        case sumsLinesAbove
        case startRunningTotal
        case startRunningBudget
    }

    public enum ExpressionAlignment: String, Hashable, Codable, Sendable {
        case left
        case center
        case right
    }

    public enum ApparentLineType: Hashable, Sendable {
        case regular
        case comment
        case header
        case variableDeclaration
        case divider
        case assertion
    }

    public enum HighlightColor: String, Hashable, Codable, Sendable {
        case orange
        case blue
        case purple
        case pink
        case red
        case yellow
        case green
        case grey
    }

    public enum HighlightPortion: String, Hashable, Codable, Sendable, CaseIterable {
        case head
        case body
        case tail
    }

    struct Highlight: Hashable, Codable, Sendable {
        var head: HighlightColor?
        var body: HighlightColor?
        var tail: HighlightColor?
    }

    struct SubtotalOptions: Hashable, Codable, Sendable {
        var statisticType = StatisticType.total
        var isGrand = false
        var isRunning = false
    }

    public typealias ID = UUID

    public var expression: String
    public var behaviour = CalculationBehaviour.evaluatesExpression
    public var lineReference: LineReference?
    public var formattingPreferences: FormattingPreferences?
    public var expressionAlignment = ExpressionAlignment.left
    public var result: CalculationResult?
    public var parsedExpression: TokenList?
    public var apparentLineType: ApparentLineType?
    public var lineIndex: LineIndex?
    public var variableEnvironment: VariableList?
    var transformerReference: LineReference?
    var highlight: Highlight?
    var subtotalOptions = SubtotalOptions()
    var indexesContributingToResult: IndexSet?
    var resultDependsOnCurrentTime: Bool?
    var runningResult: CalculationResult?
    var runningStatisticStartingIndex: Int?
    var runningMarker: String?
    var attributionID: String?
    var uid = UUID()

    public init(_ expression: RawExpression) {
        self.expression = expression
    }

    public init() {
        self.init("")
    }

    public var id: UUID { uid }

    public var referencableResult: CalculationResult? { runningResult ?? result }
    public var formattedResult: String {
        guard let result = referencableResult else { return "" }
        guard let marker = runningMarker else { return result.stringValue }
        return result.isEmptyResult ? marker + result.stringValue : marker + " " + result.stringValue
    }
    public var rawResult: String { referencableResult?.evaluationResult.stringValue ?? "" }
    public var attribution: String? { attributionID }

    public func highlightColorFor(portion: HighlightPortion) -> HighlightColor? {
        switch portion {
        case .head: highlight?.head
        case .body: highlight?.body
        case .tail: highlight?.tail
        }
    }

    public mutating func set(color: HighlightColor?, for portion: HighlightPortion) {
        var highlight = highlight ?? Highlight()
        switch portion {
        case .head: highlight.head = color
        case .body: highlight.body = color
        case .tail: highlight.tail = color
        }
        self.highlight = highlight == Highlight() ? nil : highlight
    }
}

extension Line {
    public var isSubtotal: Bool { behaviour == .sumsLinesAbove }
    public var isGrandSubtotal: Bool { isSubtotal && subtotalOptions.isGrand }
    public var startsRunningTotal: Bool { behaviour == .startRunningTotal }
    public var startsRunningBudget: Bool { behaviour == .startRunningBudget }
    public var isWaypoint: Bool { behaviour == .tripWaypoint }
    public var isPartOfTrip: Bool { false }
    public var isPartOfRunningStatistic: Bool { startsRunningTotal || startsRunningBudget || runningStatisticStartingIndex != nil }
    public var isHeading: Bool { LineStyle(expression) == .heading }
    public var isDivider: Bool { LineStyle(expression) == .divider }

    /// A subtotal line's result is the plain total, but a declaration there still declares the total (`b = 3` summing 10 and 20: result 30,
    /// b = 30).
    public var declaredVariable: Variable? {
        guard apparentLineType == .variableDeclaration, let result else { return nil }
        if let unit = UnitDeclarations.variable(parsedExpression?.tokens ?? [], result.evaluationResult) { return unit }
        if case .variable(let variable) = result.evaluationResult { return variable }
        guard isSubtotal, let name = declaredNames.first else { return nil }
        var variable = Variable(name: name, value: "", type: .local)
        variable.definition = result.evaluationResult
        variable.isPhrase = name.contains { $0.isWhitespace }
        return variable
    }

    public func referencesInExpressionTo(variable: Variable) -> [Token] {
        (parsedExpression?.tokens ?? []).flatMap(\.flattened).filter { $0.type == .variable && $0.variable?.name == variable.name }
    }

    /// The lines each used variable stands for (a tag's members, else its declaring line) and the lines a subtotal sums.
    public var indexesReferencedInExpression: IndexSet {
        usedVariables.reduce(indexesContributingToResult ?? IndexSet()) { indexes, variable in
            indexes.union(variable.relatedLineIndexes ?? variable.declaringLineIndex.map { IndexSet(integer: $0) } ?? IndexSet())
        }
    }

    /// Hashtags that make the line a tag member: top level or in a declaration (`x = 5 #v`), not function arguments.
    var tagNames: [VariableName] {
        (parsedExpression?.tokens ?? []).flatMap { $0.type == .variableDeclaration ? $0.children : [$0] }.filter { $0.type == .hashtag }.map(\.stringValue)
    }

    /// Variables the expression reads; a declared name is not a read (`a = 6`, `a += 1`).
    var usedVariables: [Variable] {
        (parsedExpression?.tokens ?? []).flatMap(\.references).compactMap { $0.type == .variable ? $0.variable : nil }
    }
}

extension Line: Hashable {
    public static func == (lhs: Line, rhs: Line) -> Bool {
        lhs.expression == rhs.expression && lhs.lineReference == rhs.lineReference && lhs.formattingPreferences == rhs.formattingPreferences
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(expression)
        hasher.combine(lineReference)
        hasher.combine(formattingPreferences)
    }
}

extension Line: CustomDebugStringConvertible {
    /// A type prefix, `Subtotal ` for subtotal lines, then the result only once there is one.
    public var debugDescription: String {
        let prefix = switch apparentLineType {
        case .comment: "Comment "
        case .header: "Heading line "
        case .variableDeclaration: "Variable Declaration "
        case .divider: "Divider"
        case .assertion: "Assertion"
        case .regular, nil: ""
        }
        return prefix + (isSubtotal ? "Subtotal " : "") + "'\(expression)'" + (result == nil ? "" : ", result: '\(formattedResult)")
    }
}

extension Token {
    var flattened: [Token] { [self] + children.flatMap(\.flattened) }
    var references: [Token] { type == .declaredVariable ? [] : [self] + children.flatMap(\.references) }
}
