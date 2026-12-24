import Foundation
import os

extension Engine {
    /// `parsed` is the expression already parsed with these variables; a sheet line parsed once to find its line references reuses it when
    /// it found none, so the parse asks the rate provider once.
    func run(_ expression: String, variables: VariableList, commenting: CommentingOptions, mode: EvaluationMode, parsed: [Token]? = nil) -> (tokens: TokenList, result: EvaluationResult) {
        guard Self.needsLargeStack(expression) else { return pipeline(expression, variables, commenting, mode, parsed) }
        let output = OSAllocatedUnfairLock<(tokens: TokenList, result: EvaluationResult)?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        LargeStackThread.run {
            let value = self.pipeline(expression, variables, commenting, mode, parsed)
            output.withLock { $0 = value }
        } completion: {
            done.signal()
        }
        done.wait()
        return output.withLock { $0 }!
    }

    func runInBackground(_ expression: String, variables: VariableList, commenting: CommentingOptions) async -> (tokens: TokenList, result: EvaluationResult) {
        guard Self.needsLargeStack(expression) else { return pipeline(expression, variables, commenting, .background) }
        let output = OSAllocatedUnfairLock<(tokens: TokenList, result: EvaluationResult)?>(initialState: nil)
        return await withCheckedContinuation { continuation in
            LargeStackThread.run {
                let value = self.pipeline(expression, variables, commenting, .background)
                output.withLock { $0 = value }
            } completion: {
                continuation.resume(returning: output.withLock { $0 }!)
            }
        }
    }

    func pipeline(_ expression: String, _ variables: VariableList, _ commenting: CommentingOptions, _ mode: EvaluationMode, _ parsed: [Token]? = nil) -> (tokens: TokenList, result: EvaluationResult) {
        let parsed = parsed ?? parse(expression, variables: variables, commenting: commenting, isSheet: mode == .sheet).tokens
        if mode == .sheet, Self.isHeading(expression), !customization.featureFlags.preserveAllParsedTokenTypes {
            return (TokenList(tokens: Self.heading(parsed)), .none)
        }
        let tokens = prepared(parsed)
        var evaluator = Evaluator(customization: customization, variables: variables, mode: mode)
        evaluator.seeksDate = seeksDate(tokens)
        evaluator.fetchesInBackground = mode == .background
        evaluator.signsNegatedPowers = !Self.hasAdditiveOperator(tokens)
        let answer = evaluator.line(tokens)
        let result = labelledOperation(tokens, evaluator.seeksDate ? seekingDate(answer, tokens) : answer)
        return (TokenList(tokens: demoted(tokens)), result)
    }

    private static func hasAdditiveOperator(_ tokens: [Token]) -> Bool {
        tokens.contains { token in
            token.is(.operator, .additionOperator) || token.is(.operator, .subtractionOperator)
                || [.subexpression, .functionExpression, .variableDeclaration, .conditionalExpression].contains(token.type) && hasAdditiveOperator(token.children)
        }
    }

    static func needsLargeStack(_ expression: String) -> Bool {
        expression.utf16.count > 128 || nestingCeiling(expression) > 16 && nestingBound(expression) > 16
    }

    /// At least `nestingBound`, counted without looking names up: each letter run of an ASCII expression as a name.
    private static func nestingCeiling(_ expression: String) -> Int {
        guard expression.isASCIIText else { return .max }
        func isLetter(_ byte: UInt8) -> Bool { (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) }
        var ceiling = 0
        var previous: UInt8 = 0
        for byte in expression.utf8 {
            if isLetter(previous), !isLetter(byte) { ceiling += 1 }
            if byte == UInt8(ascii: "(") { ceiling += 2 }
            previous = byte
        }
        return isLetter(previous) ? ceiling + 1 : ceiling
    }

    /// Brackets, roots and classic function names are the only chains that nest tokens, so they bound the recursion
    /// depth of parsing and evaluation (a bracket counts twice: a postfix scalar adds a level after it).
    private static func nestingBound(_ expression: String) -> Int {
        var bound = 0
        var word = ""
        for character in expression + " " {
            if character.isLetter {
                word.append(character)
                continue
            }
            if !word.isEmpty, MathFunction.named(word[...]) != nil { bound += 1 }
            word = ""
            bound += character == "(" || character == "（" ? 2 : character == "√" ? 1 : 0
        }
        return bound
    }
}
