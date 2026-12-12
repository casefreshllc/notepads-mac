import AppKit
import XCTest
@testable import Notepads

/// Types into a real editor one keystroke at a time, the way a person would.
@MainActor
final class EditorTypingTests: XCTestCase {
    private func makeEditor(bullets: Bool = true, math: Bool = true) -> EditorTextView {
        EditorTextView.autoBulletsEnabled = bullets
        EditorTextView.autoMathEnabled = math
        let editor = EditorTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        editor.isRichText = false
        return editor
    }

    /// "\n" presses Return, "⌫" presses Delete, anything else is typed.
    private func type(_ editor: EditorTextView, _ keys: String) {
        for key in keys {
            switch key {
            case "\n": editor.insertNewline(nil)
            case "⌫": editor.deleteBackward(nil)
            default: editor.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
    }

    private func typed(_ keys: String, bullets: Bool = true, math: Bool = true) -> String {
        let editor = makeEditor(bullets: bullets, math: math)
        type(editor, keys)
        return editor.string
    }

    // MARK: Bullets

    func testDoubleHyphenMakesBullet() {
        XCTAssertEqual(typed("-- milk"), "• milk")
        XCTAssertEqual(typed("— milk"), "• milk")
    }

    func testOtherDashesStayDashes() {
        XCTAssertEqual(typed("- milk"), "- milk")
        XCTAssertEqual(typed("--- milk"), "--- milk")
        XCTAssertEqual(typed("buy -- milk"), "buy -- milk")
        XCTAssertEqual(typed("x-- milk"), "x-- milk")
        XCTAssertEqual(typed("* milk"), "* milk")
    }

    func testReturnContinuesList() {
        XCTAssertEqual(typed("-- milk\neggs\nbread"), "• milk\n• eggs\n• bread")
    }

    func testReturnTwiceEndsList() {
        XCTAssertEqual(typed("-- milk\neggs\n\nDone"), "• milk\n• eggs\nDone")
    }

    func testIndentedBulletsKeepIndent() {
        XCTAssertEqual(typed("  -- milk\neggs"), "  • milk\n  • eggs")
        XCTAssertEqual(typed("\t-- milk\neggs"), "\t• milk\n\t• eggs")
    }

    func testDeleteRightAfterBulletRemovesIt() {
        XCTAssertEqual(typed("-- ⌫milk"), "milk")
        XCTAssertEqual(typed("-- milk\n⌫eggs"), "• milk\neggs")
    }

    func testReturnBeforeTheBulletIsANormalReturn() {
        let editor = makeEditor()
        type(editor, "-- milk")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.insertNewline(nil)
        XCTAssertEqual(editor.string, "\n• milk")
    }

    func testReturnInTheMiddleOfABulletSplitsIt() {
        let editor = makeEditor()
        type(editor, "-- milkeggs")
        editor.setSelectedRange(NSRange(location: 6, length: 0)) // after "• milk"
        editor.insertNewline(nil)
        XCTAssertEqual(editor.string, "• milk\n• eggs")
    }

    func testBulletsCanBeTurnedOff() {
        XCTAssertEqual(typed("-- milk\neggs", bullets: false), "-- milk\neggs")
    }

    func testBulletAfterOtherText() {
        XCTAssertEqual(typed("Groceries\n-- milk\neggs\n\nNotes"), "Groceries\n• milk\n• eggs\nNotes")
    }

    // MARK: Math

    func testMathFillsInAnswer() {
        XCTAssertEqual(typed("5 + 10 ="), "5 + 10 = 15")
        XCTAssertEqual(typed("5+10="), "5+10=15")
        XCTAssertEqual(typed("$10 x 5 ="), "$10 x 5 = $50")
        XCTAssertEqual(typed("1/2 + 1/4 ="), "1/2 + 1/4 = 3/4")
    }

    func testMathWaitsForEquals() {
        XCTAssertEqual(typed("4 + 4"), "4 + 4")
        XCTAssertEqual(typed("a = b"), "a = b")
        XCTAssertEqual(typed("x = 5"), "x = 5")
    }

    func testMathOnSecondLineUsesOnlyThatLine() {
        XCTAssertEqual(typed("5 + 5\n2 x 3 ="), "5 + 5\n2 x 3 = 6")
    }

    func testMathInsideABullet() {
        XCTAssertEqual(typed("-- 2 x 3 ="), "• 2 x 3 = 6")
    }

    func testMathCanBeTurnedOff() {
        XCTAssertEqual(typed("5 + 10 =", math: false), "5 + 10 =")
    }

    func testTypingEqualsWithSelectionDoesNothingSpecial() {
        let editor = makeEditor()
        type(editor, "5 + 5 ")
        editor.setSelectedRange(NSRange(location: 0, length: 1))
        editor.insertText("=", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(editor.string, "= + 5 ")
    }

    func testWorksInRichText() {
        let editor = makeEditor()
        editor.isRichText = true
        type(editor, "-- 3 x 3 =\nok")
        XCTAssertEqual(editor.string, "• 3 x 3 = 9\n• ok")
    }
}
