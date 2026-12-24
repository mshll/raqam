import Foundation

/// A sheet's lines. The sheet a `LineCollection` hands out is a live view of the collection: reads and subscript writes go through to it;
/// `copy` and decoded sheets hold their own lines.
public final class LineSheet: Codable, @unchecked Sendable {
    private enum Storage {
        case own([Line], localeID: String)
        case collection(Mutex<LineCollection.State>)
    }

    private let storage: Mutex<Storage>
    let version: Int

    init(lines: [Line], localeID: String, version: Int = 4) {
        storage = Mutex(.own(lines, localeID: localeID))
        self.version = version
    }

    init(collection state: Mutex<LineCollection.State>) {
        storage = Mutex(.collection(state))
        version = 4
    }

    var lines: [Line] {
        storage.withLock { storage in
            switch storage {
            case .own(let lines, _): lines
            case .collection(let state): state.withLock { $0.lines }
            }
        }
    }

    var localeID: String {
        storage.withLock { storage in
            switch storage {
            case .own(_, let localeID): localeID
            case .collection(let state): state.withLock { $0.settings.customization.locale.identifier }
            }
        }
    }

    /// A view the collection no longer hands out keeps the lines it showed.
    func detach() {
        storage.withLock { storage in
            guard case .collection(let state) = storage else { return }
            storage = state.withLock { .own($0.lines, localeID: $0.settings.customization.locale.identifier) }
        }
    }

    public final var copy: LineSheet { LineSheet(lines: lines, localeID: localeID, version: version) }

    public final subscript(index: LineIndex) -> Line {
        get { lines[index] }
        set {
            storage.withLock { storage in
                switch storage {
                case .own(var lines, let localeID):
                    lines[index] = newValue
                    storage = .own(lines, localeID: localeID)
                case .collection(let state): state.withLock { $0.replace(newValue, at: index) }
                }
            }
        }
    }

    public final var debugDescription: String {
        "LineSheet (\(LineCollection.address(self)))): \n" + lines.map { $0.debugDescription + "\n" }.joined()
    }

    public final var text: String { lines.map(\.expression).joined(separator: "\n") }

    private enum CodingKeys: String, CodingKey {
        case sections
        case localeID
        case version
    }

    private struct Section: Codable {
        let lines: [Line]
    }

    public required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lines = try container.decode([Section].self, forKey: .sections).flatMap(\.lines)
        storage = Mutex(.own(lines, localeID: try container.decode(String.self, forKey: .localeID)))
        version = try container.decode(Int.self, forKey: .version)
    }

    public final func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode([Section(lines: lines)], forKey: .sections)
        try container.encode(localeID, forKey: .localeID)
        try container.encode(version, forKey: .version)
    }
}

extension LineSheet: Hashable {
    public static func == (lhs: LineSheet, rhs: LineSheet) -> Bool {
        lhs.lines == rhs.lines && lhs.localeID == rhs.localeID
    }

    public final func hash(into hasher: inout Hasher) {
        hasher.combine(lines)
        hasher.combine(localeID)
    }
}

public struct LineSheetDelta: Sendable {
    public let indexesAdded: IndexSet
    public let indexesDeleted: IndexSet
    public let indexesModified: IndexSet

    public var isSingleLineEdit: Bool { indexesAdded.isEmpty && indexesDeleted.isEmpty && indexesModified.count == 1 }

    /// What changes when `current` becomes `restored`, position by position: a line is modified when its expression, result or behaviour
    /// differs; extra positions are added or deleted.
    init(from current: [Line], to restored: [Line]) {
        indexesAdded = IndexSet(current.count..<max(current.count, restored.count))
        indexesDeleted = IndexSet(restored.count..<max(current.count, restored.count))
        indexesModified = IndexSet((0..<min(current.count, restored.count)).filter { index in
            let (old, new) = (current[index], restored[index])
            return old.expression != new.expression || old.result?.evaluationResult != new.result?.evaluationResult || old.behaviour != new.behaviour
        })
    }
}

extension Line: Codable {
    private enum CodingKeys: String, CodingKey {
        case expression
        case rawResult
        case formattedResult
        case lineReference
        case formattingOptions
        case behaviour
        case statisticsOptions
        case expressionAlignment
        case highlight
        case transformerReference
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try container.decode(String.self, forKey: .expression))
        lineReference = try container.decodeIfPresent(LineReference.self, forKey: .lineReference)
        formattingPreferences = try container.decodeIfPresent(FormattingPreferences.self, forKey: .formattingOptions)
        behaviour = try container.decodeIfPresent(CalculationBehaviour.self, forKey: .behaviour) ?? .evaluatesExpression
        subtotalOptions = try container.decodeIfPresent(SubtotalOptions.self, forKey: .statisticsOptions) ?? SubtotalOptions()
        expressionAlignment = try container.decodeIfPresent(ExpressionAlignment.self, forKey: .expressionAlignment) ?? .left
        highlight = try container.decodeIfPresent(Highlight.self, forKey: .highlight)
        transformerReference = try container.decodeIfPresent(LineReference.self, forKey: .transformerReference)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(expression, forKey: .expression)
        if result != nil {
            try container.encode(rawResult, forKey: .rawResult)
            try container.encode(formattedResult, forKey: .formattedResult)
        }
        try container.encodeIfPresent(lineReference, forKey: .lineReference)
        try container.encodeIfPresent(formattingPreferences, forKey: .formattingOptions)
        if behaviour != .evaluatesExpression { try container.encode(behaviour, forKey: .behaviour) }
        if subtotalOptions != SubtotalOptions() { try container.encode(subtotalOptions, forKey: .statisticsOptions) }
        if expressionAlignment != .left { try container.encode(expressionAlignment, forKey: .expressionAlignment) }
        try container.encodeIfPresent(highlight, forKey: .highlight)
        try container.encodeIfPresent(transformerReference, forKey: .transformerReference)
    }
}
