import Foundation

// Extension points owned by later steps. A step deletes its stub line here and defines the member in its own directory.

extension TokenEvaluator {
    static var sheet: [TokenEvaluator] { [] }
}

extension Juxtaposition {
    static var wordFunctions: [Juxtaposition] { [] }
}

extension ConversionOverride {
    static var units: [ConversionOverride] { [] }
}

extension FunctionArgumentHandler {
    static var units: [FunctionArgumentHandler] { [] }
    static var datetime: [FunctionArgumentHandler] { [] }
}
