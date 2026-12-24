import Testing
@testable import Raqam

@Test func emptyExpressionIsEmptyResult() {
    let result = Calculator(customization: .notepad).calculate("")
    #expect(result.isEmptyResult)
}
