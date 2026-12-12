import XCTest
@testable import Notepads

/// The text passed in is everything on the line before the "=" the user just typed.
final class QuickMathTests: XCTestCase {
    private func check(_ input: String, _ expected: String?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(QuickMath.answer(for: input), expected, "typed: \(input)=", file: file, line: line)
    }

    func testBasicOperations() {
        check("5 + 10 ", "15")
        check("5+10", "15")
        check("4 + 4", "8")
        check("10 - 2 - 3 ", "5")
        check("6 x 7", "42")
        check("6 X 7", "42")
        check("6x7", "42")
        check("6 * 7", "42")
        check("6 ÷ 3", "2")
        check("100 / 10 / 2 ", "5")
    }

    func testOrderOfOperations() {
        check("2 + 3 x 4 ", "14")
        check("2 x 3 + 4 x 5 ", "26")
        check("10 - 6 / 2 ", "7")
    }

    func testNothingHappensWithoutAnOperator() {
        check("4 ", nil)
        check("", nil)
        check("hello ", nil)
        check("1/2 ", nil)
        check("x 5 ", nil)
        check("5 x ", nil)
        check("5 + 5 = 10 ", nil)
    }

    func testDecimals() {
        check("0.1 + 0.2 ", "0.3")
        check("2.5 x 4 - 1 ", "9")
        check("12.50 x 2", "25")
        check(".5 + .25", "0.75")
        check("10 / 3 ", "3.33333333")
        check("1 / 8 ", "0.125")
    }

    func testMoney() {
        check("$10 x 5 ", "$50")
        check("$4.99 x 3 ", "$14.97")
        check("$10 / 3 ", "$3.33")
        check("$0.10 + $0.20 ", "$0.30")
        check("$1,000 x 3 ", "$3,000")
        check("$5 - $8 ", "-$3")
        check("$-5 + 10", "$5")
        check("Total: $10 x 5 ", "$50")
    }

    func testFractionsVersusDivision() {
        check("1/2 + 1/4 ", "3/4")
        check("1 / 2 ", "0.5")
        check("1/3 x 3 ", "1")
        check("1 1/2 x 3 ", "4 1/2")
        check("1 1/2 + 1 1/2 ", "3")
        check("1/2 - 1 ", "-1/2")
        check("1 - 2 1/2 ", "-1 1/2")
        check("3.5 + 1/2", "4")
        check("1.5 + 1/4", "1.75")
        check("6/ 3", "2")
        check("6 /3", "2")
    }

    func testNegativesAndCommas() {
        check("5 - 8 ", "-3")
        check("-5 + 2 ", "-3")
        check("2 - -3 ", "5")
        check("1,000 + 1 ", "1,001")
        check("1000 + 1 ", "1001")
    }

    func testInsideSentencesAndLists() {
        check("I need 3 x 4 ", "12")
        check("• 5 + 5 ", "10")
        check("(5 + 5", "10")
        check("10:30 + 5 ", nil)       // a time, not math
        check("Total:$10 x 5 ", nil)  // glued to a word
    }

    func testBadInputDoesNotCrash() {
        check("5 / 0 ", nil)
        check("1/0 + 1 ", nil)
        check("9223372036854775807 + 1", nil)
        check("4611686018427387904 x -2", nil)   // lands exactly on Int.min
        check("99999999999999999999 + 1", nil)
        check("$ + $", nil)
        check("--5 + 1", nil)
        check("1.2.3 + 1", nil)
        check(String(repeating: "1 + ", count: 500) + "1", "501")
    }
}
