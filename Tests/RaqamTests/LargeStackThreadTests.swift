import Foundation
import Testing
@testable import Raqam

@Suite struct LargeStackThreadTests {
    private static let paragraph = String(repeating: "lunch with the team ", count: 8)

    @Test func longLinesAnswerAlikeOnReusedThreads() async {
        let calculator = Calculator(customization: .standardWith(locale: Locale(identifier: "en_US")))
        let answers = await withTaskGroup(of: (Int, String, String).self) { group in
            for number in 0..<200 {
                group.addTask {
                    let line = "\(Self.paragraph) \(number) + 1"
                    return (number, calculator.calculate(line).stringValue, await calculator.calculateInBackground(line).stringValue)
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(answers.count == 200)
        for (number, answer, background) in answers {
            #expect(answer == "\(number + 1)")
            #expect(background == answer)
        }
    }

    @Test func takesTheNextLineFromItsOwnCompletion() async {
        let order = await withCheckedContinuation { continuation in
            let steps = Mutex<[Int]>([])
            LargeStackThread.run { steps.withLock { $0.append(1) } } completion: {
                LargeStackThread.run { steps.withLock { $0.append(2) } } completion: { continuation.resume(returning: steps.withLock { $0 }) }
            }
        }
        #expect(order == [1, 2])
    }

    @Test func deepBracketsFitOnAReusedThread() {
        let calculator = Calculator(customization: .standardWith(locale: Locale(identifier: "en_US")))
        let nested = String(repeating: "(", count: 400) + "7" + String(repeating: ")", count: 400)
        for _ in 0..<3 { #expect(calculator.calculate(nested).stringValue == "7") }
    }
}
