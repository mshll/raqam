import Foundation

public typealias VariableName = String
public typealias VariableValue = String
public typealias LineIndex = Int
public typealias RawExpression = String

public struct Variable: Hashable, Sendable {
    public enum VariableType: String, Codable, Hashable, Sendable {
        case undefined
        case local
        case global
        case lineReference
        case relativeLineReference
        case parameter
        case tag
    }

    public let name: VariableName
    public let value: VariableValue?
    public var definition: EvaluationResult?
    public var type: VariableType
    public var isPhrase: Bool?
    public var declaringLineIndex: LineIndex?
    public var relatedLineIndexes: IndexSet?
    public var representedResults: [EvaluationResult]?
    var representedKeyword: String?
    /// `↑` under `contextualDatespans`: the date whose month `12-14` names.
    var contextualDate: Date?

    public init(name: VariableName, value: VariableValue? = nil, type: VariableType = .undefined) {
        self.name = name
        self.value = value
        self.type = type
    }
}

/// `contextualDate` follows from `↑`'s line, so equality, hashing and the reflected fields leave it out.
extension Variable {
    public static func == (lhs: Variable, rhs: Variable) -> Bool {
        lhs.name == rhs.name && lhs.value == rhs.value && lhs.definition == rhs.definition && lhs.type == rhs.type && lhs.isPhrase == rhs.isPhrase
            && lhs.declaringLineIndex == rhs.declaringLineIndex && lhs.relatedLineIndexes == rhs.relatedLineIndexes
            && lhs.representedResults == rhs.representedResults && lhs.representedKeyword == rhs.representedKeyword
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(value)
        hasher.combine(definition)
        hasher.combine(type)
        hasher.combine(isPhrase)
        hasher.combine(declaringLineIndex)
        hasher.combine(relatedLineIndexes)
        hasher.combine(representedResults)
        hasher.combine(representedKeyword)
    }
}

extension Variable: CustomReflectable {
    public var customMirror: Mirror {
        Mirror(self, children: [
            "name": name, "value": value as Any, "definition": definition as Any, "type": type, "isPhrase": isPhrase as Any,
            "declaringLineIndex": declaringLineIndex as Any, "relatedLineIndexes": relatedLineIndexes as Any,
            "representedResults": representedResults as Any, "representedKeyword": representedKeyword as Any,
        ], displayStyle: .struct)
    }
}

public final class VariableList: Hashable, CustomDebugStringConvertible, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [VariableName: Variable] = [:]
    /// Builds `storage` on first use: a sheet line's list is every variable above it, and most are never read.
    private var source: (() -> [VariableName: Variable])?
    /// `allVariables()` until the next change: every parse reads it.
    private var sorted: [Variable]?
    private var phrase: Bool?

    public convenience init(variables: [Variable]) {
        self.init()
        setVariables(variables)
    }

    init() {}

    init(map: [VariableName: Variable], hasPhraseName: Bool? = nil) {
        storage = map
        phrase = hasPhraseName
    }

    init(source: @escaping () -> [VariableName: Variable], hasPhraseName: Bool) {
        self.source = source
        phrase = hasPhraseName
    }

    /// The variables by name; call with the lock held.
    private var variableMap: [VariableName: Variable] {
        if let source {
            storage = source()
            self.source = nil
        }
        return storage
    }

    private func change(_ body: (inout [VariableName: Variable]) -> Void) {
        lock.withLock {
            _ = variableMap
            sorted = nil
            phrase = nil
            body(&storage)
        }
    }

    /// Whether a name has whitespace in it.
    var hasPhraseName: Bool {
        lock.withLock {
            if let phrase { return phrase }
            let found = variableMap.keys.contains { $0.contains(where: \.isWhitespace) }
            phrase = found
            return found
        }
    }

    public static func == (lhs: VariableList, rhs: VariableList) -> Bool {
        lhs.allVariables() == rhs.allVariables()
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(allVariables())
    }

    public func allVariables() -> [Variable] {
        lock.withLock {
            if let sorted { return sorted }
            let map = variableMap
            let all = map.keys.sorted().map { map[$0]! }
            sorted = all
            return all
        }
    }

    public func setVariable(_ variable: Variable) {
        change { $0[variable.name] = variable }
    }

    public func setVariables(_ variables: [Variable]) {
        change { map in
            for variable in variables {
                map[variable.name] = variable
            }
        }
    }

    public func clearVariable(withName name: String) {
        change { $0[name] = nil }
    }

    public subscript(variableName: VariableName) -> Variable? {
        get { lock.withLock { variableMap[variableName] } }
        set { change { $0[variableName] = newValue } }
    }

    public var count: Int { lock.withLock { variableMap.count } }
    public var isEmpty: Bool { count == 0 }
    public var isNotEmpty: Bool { count > 0 }

    public var debugDescription: String {
        allVariables().map { "\($0.name) = \($0.value ?? "")" }.joined(separator: "\n")
    }
}
