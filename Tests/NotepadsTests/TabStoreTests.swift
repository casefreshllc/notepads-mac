import AppKit
import XCTest
@testable import Notepads

/// Simulates whole sessions: typing, saving, closing tabs, quitting and relaunching.
/// Each test gets its own temporary folder for files and for the session, so nothing touches real data.
@MainActor
final class TabStoreTests: XCTestCase {

    // MARK: Helpers

    private func tempFolder() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotepadsTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Launches the "app" (a fresh TabStore) using `session` as its session folder.
    /// Any dialog or Save panel that a test didn't expect fails the test.
    private func launch(_ session: URL) -> TabStore {
        EditorTextView.autoBulletsEnabled = true
        EditorTextView.autoMathEnabled = true
        TabStore.sessionDirectoryOverride = session
        let store = TabStore()
        store.askUser = { message, _, _ in
            XCTFail("Unexpected dialog: \(message)")
            return 99
        }
        store.chooseSaveLocation = { name, _, _ in
            XCTFail("Unexpected Save panel for \(name)")
            return nil
        }
        return store
    }

    /// Quits (writes the session the way the app does on quit) and launches again.
    private func relaunch(_ store: TabStore, _ session: URL) -> TabStore {
        store.saveSession()
        return launch(session)
    }

    private func editor(_ store: TabStore, _ id: UUID? = nil) -> EditorTextView {
        store.editors.entry(for: id ?? store.selectedID!).textView
    }

    /// Types at the end of the selected tab, like a person would.
    private func type(_ store: TabStore, _ text: String) {
        let view = editor(store)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func writeFile(_ folder: URL, _ name: String, _ text: String) -> URL {
        let url = folder.appendingPathComponent(name)
        try! text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func read(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? "<unreadable>"
    }

    private func setFont(_ store: TabStore, _ font: NSFont, range: NSRange) {
        let view = editor(store)
        guard let storage = view.textStorage else { return XCTFail("no storage") }
        _ = view.shouldChangeText(in: range, replacementString: nil)
        storage.addAttribute(.font, value: font, range: range)
        view.didChangeText()
    }

    private var boldFont: NSFont { NSFont(name: "Helvetica-Bold", size: 14) ?? NSFont.boldSystemFont(ofSize: 14) }

    // MARK: Launching and relaunching

    func testFreshLaunchShowsOneBlankTab() {
        let store = launch(tempFolder())
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertEqual(store.selectedTab?.title, "Untitled")
        XCTAssertEqual(store.selectedTab?.text, "")
    }

    func testUnsavedUntitledTextComesBackAfterQuit() {
        let session = tempFolder()
        let store = launch(session)
        type(store, "grocery list")
        let again = relaunch(store, session)
        XCTAssertEqual(again.tabs.count, 1)
        XCTAssertEqual(again.selectedTab?.text, "grocery list")
        XCTAssertNil(again.selectedTab?.fileURL)
        XCTAssertEqual(editor(again).string, "grocery list")
    }

    func testSavedWorkStartsFreshNextLaunch() {
        let session = tempFolder(), docs = tempFolder()
        let store = launch(session)
        type(store, "saved notes")
        store.chooseSaveLocation = { name, _, rtf in
            XCTAssertEqual(name, "Untitled.txt")
            XCTAssertFalse(rtf)
            return docs.appendingPathComponent("notes.txt")
        }
        XCTAssertTrue(store.save(store.selectedID!))
        XCTAssertEqual(read(docs.appendingPathComponent("notes.txt")), "saved notes")
        XCTAssertFalse(store.selectedTab!.isModified)

        let again = relaunch(store, session)
        XCTAssertEqual(again.tabs.count, 1)
        XCTAssertNil(again.selectedTab?.fileURL, "saved file should not reopen")
        XCTAssertEqual(again.selectedTab?.text, "")
    }

    func testEditedFileComesBackWithEdits() {
        let session = tempFolder(), docs = tempFolder()
        let file = writeFile(docs, "list.txt", "one")
        let store = launch(session)
        store.open(urls: [file])
        type(store, " two")
        let again = relaunch(store, session)
        XCTAssertEqual(again.tabs.count, 1)
        XCTAssertEqual(again.selectedTab?.fileURL?.lastPathComponent, "list.txt")
        XCTAssertEqual(again.selectedTab?.text, "one two")
        XCTAssertTrue(again.selectedTab!.isModified)
        XCTAssertEqual(read(file), "one", "file on disk must not change until saved")
    }

    func testOpenedButUntouchedFileDoesNotComeBack() {
        let session = tempFolder(), docs = tempFolder()
        let store = launch(session)
        store.open(urls: [writeFile(docs, "a.txt", "hello")])
        let again = relaunch(store, session)
        XCTAssertEqual(again.tabs.count, 1)
        XCTAssertNil(again.selectedTab?.fileURL)
    }

    func testOnlyUnsavedTabsComeBackFromAMix() {
        let session = tempFolder(), docs = tempFolder()
        let store = launch(session)
        store.open(urls: [writeFile(docs, "saved.txt", "saved")])   // untouched file
        store.newTab()
        type(store, "draft")                                           // unsaved untitled
        store.newTab()                                                 // blank
        let again = relaunch(store, session)
        XCTAssertEqual(again.tabs.map(\.text), ["draft"])
    }

    func testEditsSurviveWhenFileIsDeletedWhileAppIsClosed() {
        let session = tempFolder(), docs = tempFolder()
        let file = writeFile(docs, "gone.txt", "original")
        let store = launch(session)
        store.open(urls: [file])
        type(store, " plus edits")
        store.saveSession()
        try? FileManager.default.removeItem(at: file)
        let again = launch(session)
        XCTAssertEqual(again.selectedTab?.text, "original plus edits")
        XCTAssertTrue(again.selectedTab!.isModified)
    }

    func testFileChangedOnDiskButNotEditedHereIsNotRestored() {
        let session = tempFolder(), docs = tempFolder()
        let file = writeFile(docs, "a.txt", "v1")
        let store = launch(session)
        store.open(urls: [file])
        store.saveSession()
        _ = writeFile(docs, "a.txt", "v2")
        let again = launch(session)
        XCTAssertNil(again.selectedTab?.fileURL)
    }

    func testCorruptSessionFileStartsBlank() {
        let session = tempFolder()
        try! Data("not json".utf8).write(to: session.appendingPathComponent("session.json"))
        let store = launch(session)
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertEqual(store.selectedTab?.text, "")
    }

    func testSelectedTabIsRememberedAcrossRelaunch() {
        let session = tempFolder()
        let store = launch(session)
        type(store, "first")
        store.newTab(); type(store, "second")
        store.newTab(); type(store, "third")
        store.select(store.tabs[1].id)
        let again = relaunch(store, session)
        XCTAssertEqual(again.tabs.map(\.text), ["first", "second", "third"])
        XCTAssertEqual(again.selectedTab?.text, "second")
    }

    // MARK: Tabs

    func testUntitledNumbering() {
        let store = launch(tempFolder())
        store.newTab(); store.newTab()
        XCTAssertEqual(store.tabs.map(\.title), ["Untitled", "Untitled 2", "Untitled 3"])
        store.closeTab(store.tabs[1].id)   // blank, closes without asking
        store.newTab()
        XCTAssertEqual(store.tabs.map(\.title), ["Untitled", "Untitled 3", "Untitled 2"])
    }

    func testSavedFileNamedUntitledDoesNotConfuseNumbering() {
        let docs = tempFolder()
        let store = launch(tempFolder())
        store.open(urls: [writeFile(docs, "Untitled.txt", "a file called Untitled")])
        XCTAssertEqual(store.tabs.count, 1, "blank tab was replaced by the file")
        store.newTab()
        XCTAssertEqual(store.tabs.map(\.title), ["Untitled.txt", "Untitled"])
        XCTAssertNil(store.selectedTab?.fileURL)
    }

    func testClosingLastTabLeavesABlankOne() {
        let store = launch(tempFolder())
        store.closeTab(store.selectedID!)
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertEqual(store.selectedTab?.text, "")
    }

    func testClosingAnUnsavedTab_Cancel_DontSave_Save() {
        let docs = tempFolder()
        let store = launch(tempFolder())
        type(store, "important")
        let id = store.selectedID!

        store.askUser = { _, _, buttons in XCTAssertEqual(buttons, ["Save", "Don't Save", "Cancel"]); return 2 }
        store.closeTab(id)
        XCTAssertNotNil(store.tab(id), "Cancel keeps the tab")

        store.askUser = { _, _, _ in 0 }   // Save…
        store.chooseSaveLocation = { _, _, _ in nil }   // …then cancel the Save panel
        store.closeTab(id)
        XCTAssertNotNil(store.tab(id), "cancelling the Save panel keeps the tab")

        store.chooseSaveLocation = { _, _, _ in docs.appendingPathComponent("important.txt") }
        store.closeTab(id)
        XCTAssertNil(store.tab(id))
        XCTAssertEqual(read(docs.appendingPathComponent("important.txt")), "important")

        store.newTab(); type(store, "throwaway")
        let second = store.selectedID!
        store.askUser = { _, _, _ in 1 }   // Don't Save
        store.closeTab(second)
        XCTAssertNil(store.tab(second))
    }

    func testCloseOtherTabsStopsWhenUserCancels() {
        let store = launch(tempFolder())
        type(store, "keep me")
        let keep = store.selectedID!
        store.newTab(); type(store, "unsaved")
        store.newTab()
        store.askUser = { _, _, _ in 2 }   // Cancel on the unsaved one
        store.closeOtherTabs(store.tabs.last!.id)
        XCTAssertNotNil(store.tab(keep))
        XCTAssertEqual(store.tabs.count, 3)
    }

    func testTabNavigationWrapsAround() {
        let store = launch(tempFolder())
        store.newTab(); store.newTab()
        let ids = store.tabs.map(\.id)
        store.selectTab(number: 1); XCTAssertEqual(store.selectedID, ids[0])
        store.selectTab(number: 9); XCTAssertEqual(store.selectedID, ids[2])
        store.selectTab(number: 7); XCTAssertEqual(store.selectedID, ids[2], "no 7th tab, nothing changes")
        store.selectNext(); XCTAssertEqual(store.selectedID, ids[0])
        store.selectPrevious(); XCTAssertEqual(store.selectedID, ids[2])
    }

    func testDraggingTabsReorders() {
        let store = launch(tempFolder())
        store.newTab(); store.newTab()
        let ids = store.tabs.map(\.id)
        store.draggingID = ids[0]
        store.dropDragged(onto: ids[2])
        XCTAssertEqual(store.tabs.map(\.id), [ids[1], ids[2], ids[0]])
        store.draggingID = ids[0]
        store.dropDragged(onto: ids[1])
        XCTAssertEqual(store.tabs.map(\.id), [ids[0], ids[1], ids[2]])
    }

    // MARK: Opening files

    func testOpeningSameFileTwiceUsesOneTab() {
        let docs = tempFolder()
        let file = writeFile(docs, "a.txt", "x")
        let store = launch(tempFolder())
        store.open(urls: [file])
        store.newTab()
        store.open(urls: [file])
        XCTAssertEqual(store.tabs.filter { $0.fileURL != nil }.count, 1)
        XCTAssertEqual(store.selectedTab?.fileURL?.lastPathComponent, "a.txt")
    }

    func testOpeningKeepsUntitledTabThatHasText() {
        let docs = tempFolder()
        let store = launch(tempFolder())
        type(store, "draft")
        store.open(urls: [writeFile(docs, "a.txt", "x")])
        XCTAssertEqual(store.tabs.count, 2)
    }

    func testOpeningNonTextFileIsRefused() {
        let docs = tempFolder()
        let image = docs.appendingPathComponent("photo.png")
        try! Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D]).write(to: image)
        let store = launch(tempFolder())
        var errorShown = false
        store.askUser = { _, _, _ in errorShown = true; return 0 }
        store.open(urls: [image])
        XCTAssertTrue(errorShown)
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertNil(store.selectedTab?.fileURL)
    }

    func testOpeningAFolderDoesNothing() {
        let store = launch(tempFolder())
        store.open(urls: [tempFolder()])
        XCTAssertEqual(store.tabs.count, 1)
    }

    func testLatin1FileOpensAndSavesEmojiAsUTF8() {
        let docs = tempFolder()
        let file = docs.appendingPathComponent("old.txt")
        try! Data([0x63, 0x61, 0x66, 0xE9]).write(to: file)   // "café" in Latin-1
        let store = launch(tempFolder())
        store.open(urls: [file])
        XCTAssertEqual(store.selectedTab?.text, "café")
        type(store, " ☕️")
        XCTAssertTrue(store.save(store.selectedID!))
        XCTAssertEqual(read(file), "café ☕️")
    }

    func testUTF16FileOpens() {
        let docs = tempFolder()
        let file = docs.appendingPathComponent("wide.txt")
        try! "hello".data(using: .utf16)!.write(to: file)   // includes a byte-order mark
        let store = launch(tempFolder())
        store.open(urls: [file])
        XCTAssertEqual(store.selectedTab?.text, "hello")
    }

    func testWindowsLineEndingsAreKept() {
        let docs = tempFolder()
        let file = writeFile(docs, "win.txt", "a\r\nb")
        let store = launch(tempFolder())
        store.open(urls: [file])
        type(store, "c")
        XCTAssertTrue(store.save(store.selectedID!))
        XCTAssertEqual(read(file), "a\r\nbc")
    }

    func testUndoingAnEditMakesTabUnmodified() {
        let docs = tempFolder()
        let store = launch(tempFolder())
        store.open(urls: [writeFile(docs, "a.txt", "abc")])
        let id = store.selectedID!
        store.updateText(id, "abcd")
        XCTAssertTrue(store.tab(id)!.isModified)
        store.updateText(id, "abc")
        XCTAssertFalse(store.tab(id)!.isModified)
    }

    // MARK: Saving onto a file that's open in another tab

    func testSaveAsOverFileOpenInAnotherUnmodifiedTabClosesIt() {
        let docs = tempFolder()
        let target = docs.appendingPathComponent("Untitled.txt")
        let store = launch(tempFolder())
        type(store, "first")
        let first = store.selectedID!
        store.chooseSaveLocation = { _, _, _ in target }
        XCTAssertTrue(store.save(first))

        store.newTab(); type(store, "second")
        let second = store.selectedID!
        XCTAssertTrue(store.save(second))
        XCTAssertNil(store.tab(first), "old tab for the same file is closed")
        XCTAssertEqual(store.tabs.filter { $0.fileURL?.standardizedFileURL == target.standardizedFileURL }.count, 1)
        XCTAssertEqual(read(target), "second")
    }

    func testSaveAsOverFileWithUnsavedChangesInAnotherTabAsksFirst() {
        let docs = tempFolder()
        let target = docs.appendingPathComponent("Untitled.txt")
        let store = launch(tempFolder())
        type(store, "first")
        let first = store.selectedID!
        store.chooseSaveLocation = { _, _, _ in target }
        XCTAssertTrue(store.save(first))
        type(store, " edited")   // now unsaved

        store.newTab(); type(store, "second")
        let second = store.selectedID!
        store.askUser = { _, _, buttons in XCTAssertEqual(buttons, ["Replace", "Cancel"]); return 1 }
        XCTAssertFalse(store.save(second))
        XCTAssertNotNil(store.tab(first))
        XCTAssertEqual(read(target), "first")

        store.askUser = { _, _, _ in 0 }
        XCTAssertTrue(store.save(second))
        XCTAssertNil(store.tab(first))
        XCTAssertEqual(read(target), "second")
    }

    // MARK: Plain text and rich text

    func testRichTabWithoutFormattingSavesAsTxt() {
        let docs = tempFolder()
        let store = launch(tempFolder())
        type(store, "plain words")
        store.makeRich(store.selectedID!)
        XCTAssertFalse(store.needsRichText(store.selectedID!))
        store.chooseSaveLocation = { name, _, rtf in
            XCTAssertEqual(name, "Untitled.txt")
            XCTAssertFalse(rtf)
            return docs.appendingPathComponent("p.txt")
        }
        XCTAssertTrue(store.save(store.selectedID!))
        XCTAssertEqual(read(docs.appendingPathComponent("p.txt")), "plain words")
    }

    func testBoldTextSavesAsRTF() {
        let docs = tempFolder()
        let store = launch(tempFolder())
        type(store, "hello world")
        let id = store.selectedID!
        store.makeRich(id)
        setFont(store, boldFont, range: NSRange(location: 0, length: 5))
        XCTAssertTrue(store.needsRichText(id))
        XCTAssertTrue(store.tab(id)!.isModified)
        let target = docs.appendingPathComponent("f.rtf")
        store.chooseSaveLocation = { name, _, rtf in
            XCTAssertEqual(name, "Untitled.rtf")
            XCTAssertTrue(rtf)
            return target
        }
        XCTAssertTrue(store.save(id))
        let data = try! Data(contentsOf: target)
        XCTAssertTrue(String(decoding: data.prefix(5), as: UTF8.self).hasPrefix("{\\rtf"))
        let back = NSAttributedString(rtf: data, documentAttributes: nil)!
        XCTAssertEqual(back.string, "hello world")
        let font = back.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    }

    func testBoldThenUnboldGoesBackToTxt() {
        let store = launch(tempFolder())
        type(store, "hello")
        let id = store.selectedID!
        store.makeRich(id)
        setFont(store, boldFont, range: NSRange(location: 0, length: 5))
        XCTAssertTrue(store.needsRichText(id))
        setFont(store, store.baseFont(of: store.tab(id)!), range: NSRange(location: 0, length: 5))
        XCTAssertFalse(store.needsRichText(id))
    }

    func testEmojiAloneDoesNotForceRTF() {
        let store = launch(tempFolder())
        type(store, "party 🎉 time 😀")
        let id = store.selectedID!
        store.makeRich(id)
        type(store, " more 👍")
        editor(store).layoutManager?.ensureLayout(for: editor(store).textContainer!)
        XCTAssertFalse(store.needsRichText(id))
    }

    func testTxtFileThatGainsFormattingAsksOnSave_SavePlain() {
        let docs = tempFolder()
        let file = writeFile(docs, "notes.txt", "hello")
        let store = launch(tempFolder())
        store.open(urls: [file])
        let id = store.selectedID!
        store.makeRich(id)
        setFont(store, boldFont, range: NSRange(location: 0, length: 5))
        store.askUser = { _, _, buttons in
            XCTAssertEqual(buttons, ["Save as RTF…", "Save as Plain Text", "Cancel"])
            return 1
        }
        XCTAssertTrue(store.save(id))
        XCTAssertEqual(read(file), "hello")
        XCTAssertFalse(store.tab(id)!.isRich)
        XCTAssertFalse(store.tab(id)!.isModified)
    }

    func testTxtFileThatGainsFormattingAsksOnSave_SaveRTFCopy() {
        let docs = tempFolder()
        let file = writeFile(docs, "notes.txt", "hello")
        let store = launch(tempFolder())
        store.open(urls: [file])
        let id = store.selectedID!
        store.makeRich(id)
        setFont(store, boldFont, range: NSRange(location: 0, length: 5))
        store.askUser = { _, _, _ in 0 }
        store.chooseSaveLocation = { name, _, rtf in
            XCTAssertEqual(name, "notes.rtf")
            XCTAssertTrue(rtf)
            return docs.appendingPathComponent(name)
        }
        XCTAssertTrue(store.save(id))
        XCTAssertEqual(read(file), "hello", "the original .txt is untouched")
        XCTAssertEqual(store.tab(id)!.fileURL?.lastPathComponent, "notes.rtf")
    }

    func testRTFFileOpensRichAndStaysRTF() {
        let docs = tempFolder()
        let file = docs.appendingPathComponent("doc.rtf")
        let source = NSAttributedString(string: "Bold intro", attributes: [.font: boldFont])
        try! source.rtf(from: NSRange(location: 0, length: source.length), documentAttributes: [:])!.write(to: file)
        let store = launch(tempFolder())
        store.open(urls: [file])
        let id = store.selectedID!
        XCTAssertTrue(store.tab(id)!.isRich)
        XCTAssertEqual(editor(store).string, "Bold intro")
        type(store, "!")
        XCTAssertTrue(store.save(id))
        let back = NSAttributedString(rtf: try! Data(contentsOf: file), documentAttributes: nil)!
        XCTAssertEqual(back.string, "Bold intro!")
        let font = back.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    }

    func testUnsavedFormattingSurvivesRelaunch() {
        let session = tempFolder()
        let store = launch(session)
        type(store, "hello world")
        let id = store.selectedID!
        store.makeRich(id)
        setFont(store, boldFont, range: NSRange(location: 0, length: 5))
        let again = relaunch(store, session)
        let restored = again.selectedID!
        XCTAssertTrue(again.tab(restored)!.isRich)
        XCTAssertTrue(again.tab(restored)!.isModified)
        XCTAssertEqual(editor(again).string, "hello world")
        XCTAssertTrue(again.needsRichText(restored))
    }

    func testUnformattedRichTabStaysTxtAfterRelaunch() {
        let session = tempFolder()
        let store = launch(session)
        type(store, "just words")
        store.makeRich(store.selectedID!)
        type(store, " and more")
        let again = relaunch(store, session)
        XCTAssertTrue(again.selectedTab!.isRich)
        XCTAssertFalse(again.needsRichText(again.selectedID!), "fonts must survive the round trip")
    }

    func testMakePlainRemovesFormattingAfterAsking() {
        let store = launch(tempFolder())
        type(store, "hello")
        let id = store.selectedID!
        store.makeRich(id)
        setFont(store, boldFont, range: NSRange(location: 0, length: 5))
        store.askUser = { _, _, buttons in XCTAssertEqual(buttons, ["Convert", "Cancel"]); return 1 }
        store.makePlain(id)
        XCTAssertTrue(store.tab(id)!.isRich, "Cancel keeps formatting")
        store.askUser = { _, _, _ in 0 }
        store.makePlain(id)
        XCTAssertFalse(store.tab(id)!.isRich)
        XCTAssertEqual(store.tab(id)!.text, "hello")
    }

    func testChangingDefaultFontDoesNotMakeTabRich() {
        let store = launch(tempFolder())
        type(store, "hello")
        let previous = store.fontName
        store.fontName = "Menlo-Regular"
        XCTAssertFalse(store.selectedTab!.isRich)
        XCTAssertEqual(editor(store).font?.fontName, "Menlo-Regular")
        store.fontName = previous
    }

    // MARK: Typing features inside a real tab

    func testBulletsAndMathWorkInsideATab() {
        let store = launch(tempFolder())
        let view = editor(store)
        for key in "-- 2 x $3 =" {
            view.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        XCTAssertEqual(store.selectedTab?.text, "• 2 x $3 = $6")
        XCTAssertFalse(store.selectedTab!.isRich, "bullets and math don't need rich text")
    }
}
