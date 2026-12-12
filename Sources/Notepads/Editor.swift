import AppKit
import SwiftUI

/// NSTextView that opens dropped files as tabs and does automatic bullet lists.
final class EditorTextView: NSTextView {
    var onOpenFiles: (([URL]) -> Void)?

    // MARK: Automatic bullets

    static let bulletMarker = "• "
    /// What turns into a bullet when followed by a space at the start of a line.
    /// "—" is included because some setups auto-convert "--" into an em dash.
    private static let bulletTriggers: Set<String> = ["--", "—"]

    static var autoBulletsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "autoBullets") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoBullets") }
    }

    private var nsText: NSString { string as NSString }

    private struct LineInfo {
        let lineStart: Int
        let contentEnd: Int   // end of the line, not counting the line break
        let indent: String
    }

    /// The line the cursor is on (only when nothing is selected).
    private func currentLine() -> LineInfo? {
        let selection = selectedRange()
        guard selection.length == 0, selection.location <= nsText.length else { return nil }
        let lineRange = nsText.lineRange(for: NSRange(location: selection.location, length: 0))
        var contentEnd = NSMaxRange(lineRange)
        while contentEnd > lineRange.location {
            let char = nsText.character(at: contentEnd - 1)
            if char == 10 || char == 13 { contentEnd -= 1 } else { break }
        }
        let line = nsText.substring(with: NSRange(location: lineRange.location, length: contentEnd - lineRange.location))
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        return LineInfo(lineStart: lineRange.location, contentEnd: contentEnd, indent: indent)
    }

    /// Where the "• " starts on this line, if the line is a bullet.
    private func bulletStart(of line: LineInfo) -> Int? {
        let markerStart = line.lineStart + (line.indent as NSString).length
        let markerLength = (Self.bulletMarker as NSString).length
        guard line.contentEnd - markerStart >= markerLength,
              nsText.substring(with: NSRange(location: markerStart, length: markerLength)) == Self.bulletMarker
        else { return nil }
        return markerStart
    }

    private func replaceText(in range: NSRange, with replacement: String) {
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
    }

    static var autoMathEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "autoMath") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoMath") }
    }

    /// "--" then a space at the start of a line becomes "• ".
    /// Typing "=" after simple math (e.g. "5 + 10 =") fills in the answer.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = (string as? String) ?? (string as? NSAttributedString)?.string

        if Self.autoMathEnabled, typed == "=", replacementRange.location == NSNotFound,
           selectedRange().length == 0 {
            let cursor = selectedRange().location
            let lineStart = nsText.lineRange(for: NSRange(location: cursor, length: 0)).location
            let beforeEquals = nsText.substring(with: NSRange(location: lineStart, length: cursor - lineStart))
            if let answer = QuickMath.answer(for: beforeEquals) {
                super.insertText("=", replacementRange: replacementRange)
                breakUndoCoalescing() // so ⌘Z removes just the answer
                let spacer = beforeEquals.hasSuffix(" ") ? " " : ""
                super.insertText(spacer + answer, replacementRange: NSRange(location: NSNotFound, length: 0))
                return
            }
        }
        if Self.autoBulletsEnabled, typed == " ", replacementRange.location == NSNotFound,
           let line = currentLine() {
            let cursor = selectedRange().location
            let beforeCursor = nsText.substring(with: NSRange(location: line.lineStart, length: cursor - line.lineStart))
            let leading = beforeCursor.prefix { $0 == " " || $0 == "\t" }
            let rest = beforeCursor.dropFirst(leading.count)
            let trigger = String(rest)
            if Self.bulletTriggers.contains(trigger) {
                let length = (trigger as NSString).length
                super.insertText(Self.bulletMarker, replacementRange: NSRange(location: cursor - length, length: length))
                return
            }
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    /// Return on a bullet line starts a new bullet; Return on an empty bullet ends the list.
    override func insertNewline(_ sender: Any?) {
        guard Self.autoBulletsEnabled, let line = currentLine(), let markerStart = bulletStart(of: line) else {
            super.insertNewline(sender)
            return
        }
        let markerEnd = markerStart + (Self.bulletMarker as NSString).length
        guard selectedRange().location >= markerEnd else {
            super.insertNewline(sender)
            return
        }
        let afterMarker = nsText.substring(with: NSRange(location: markerEnd, length: line.contentEnd - markerEnd))
        if afterMarker.trimmingCharacters(in: .whitespaces).isEmpty {
            replaceText(in: NSRange(location: line.lineStart, length: line.contentEnd - line.lineStart), with: "")
            return
        }
        super.insertNewline(sender)
        super.insertText(line.indent + Self.bulletMarker, replacementRange: selectedRange())
    }

    /// Delete right after "• " removes the bullet but keeps the line.
    override func deleteBackward(_ sender: Any?) {
        if Self.autoBulletsEnabled, let line = currentLine(), let markerStart = bulletStart(of: line) {
            let markerLength = (Self.bulletMarker as NSString).length
            if selectedRange().location == markerStart + markerLength {
                replaceText(in: NSRange(location: markerStart, length: markerLength), with: "")
                return
            }
        }
        super.deleteBackward(sender)
    }

    // MARK: Dropped files

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let onOpenFiles,
           let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
           !urls.isEmpty {
            onOpenFiles(urls)
            return true
        }
        return super.performDragOperation(sender)
    }
}

@MainActor
final class TextChangeRelay: NSObject, NSTextViewDelegate {
    let id: UUID
    weak var store: TabStore?

    init(id: UUID, store: TabStore?) {
        self.id = id
        self.store = store
    }

    /// Fires for typing and for formatting changes (bold, colors, fonts…).
    func textDidChange(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView else { return }
        store?.updateText(id, textView.string)
    }
}

/// Keeps one text view per tab, so each tab has its own undo history, cursor and scroll position.
@MainActor
final class EditorCache {
    final class Entry {
        let scrollView: NSScrollView
        let textView: EditorTextView
        let relay: TextChangeRelay

        init(scrollView: NSScrollView, textView: EditorTextView, relay: TextChangeRelay) {
            self.scrollView = scrollView
            self.textView = textView
            self.relay = relay
        }
    }

    weak var store: TabStore?
    private var entries: [UUID: Entry] = [:]

    /// The default font; applied to plain-text tabs only (rich tabs keep their own fonts).
    var font: NSFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular) {
        didSet {
            for (id, entry) in entries where store?.tab(id)?.isRich != true {
                entry.textView.font = font
            }
        }
    }

    func remove(_ id: UUID) {
        entries[id] = nil
    }

    func rtfData(for id: UUID) -> Data? {
        guard let storage = entries[id]?.textView.textStorage else { return nil }
        return TabStore.rtfData(from: storage)
    }

    func setMode(for id: UUID, rich: Bool) {
        let textView = entry(for: id).textView
        var chosen = font
        if rich, let store, let tab = store.tab(id) {
            chosen = store.baseFont(of: tab)
        }
        configure(textView, rich: rich, font: chosen)
    }

    private func configure(_ textView: EditorTextView, rich: Bool, font: NSFont) {
        if rich {
            textView.isRichText = true
            textView.usesFontPanel = true
            // Lets black text and white paper show correctly in dark mode while files stay normal.
            textView.usesAdaptiveColorMappingForDarkAppearance = true
            textView.backgroundColor = .white
            if let storage = textView.textStorage, storage.length > 0 {
                let full = NSRange(location: 0, length: storage.length)
                storage.removeAttribute(.foregroundColor, range: full)
                // Hidden system fonts (names starting with ".") can't be saved in .rtf; swap in the base font.
                storage.enumerateAttribute(.font, in: full) { value, range, _ in
                    if let current = value as? NSFont, current.fontName.hasPrefix(".") {
                        let replacement = NSFontManager.shared.convert(font, toSize: current.pointSize)
                        storage.addAttribute(.font, value: replacement, range: range)
                    }
                }
            }
            textView.typingAttributes = [.font: font]
        } else {
            textView.isRichText = false
            textView.usesFontPanel = false
            textView.usesAdaptiveColorMappingForDarkAppearance = false
            textView.backgroundColor = .textBackgroundColor
            textView.font = font
            textView.textColor = .textColor
            textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        }
    }

    func entry(for id: UUID) -> Entry {
        if let existing = entries[id] { return existing }

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let contentSize = scrollView.contentSize
        let textView = EditorTextView(frame: NSRect(origin: .zero, size: contentSize))
        textView.minSize = NSSize(width: 0, height: contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true

        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.drawsBackground = true
        textView.textContainerInset = NSSize(width: 16, height: 14)

        let tab = store?.tab(id)
        if let tab, tab.isRich {
            let baseFont = store?.baseFont(of: tab) ?? font
            configure(textView, rich: true, font: baseFont)
            if let data = tab.richData, let attributed = NSAttributedString(rtf: data, documentAttributes: nil) {
                textView.textStorage?.setAttributedString(attributed)
            } else {
                textView.string = tab.text
            }
        } else {
            textView.string = tab?.text ?? ""
            configure(textView, rich: false, font: font)
        }

        let relay = TextChangeRelay(id: id, store: store)
        textView.delegate = relay
        textView.onOpenFiles = { [weak store = self.store] urls in
            store?.open(urls: urls)
        }

        scrollView.documentView = textView

        let entry = Entry(scrollView: scrollView, textView: textView, relay: relay)
        entries[id] = entry
        return entry
    }
}

/// Shows the selected tab's text view, swapping views when the tab changes.
struct EditorView: NSViewRepresentable {
    let tabID: UUID
    let cache: EditorCache

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ container: NSView, context: Context) {
        let entry = cache.entry(for: tabID)
        guard entry.scrollView.superview !== container else { return }

        container.subviews.forEach { $0.removeFromSuperview() }
        entry.scrollView.frame = container.bounds
        entry.scrollView.autoresizingMask = [.width, .height]
        container.addSubview(entry.scrollView)

        let textView = entry.textView
        Task { @MainActor in
            textView.window?.makeFirstResponder(textView)
        }
    }
}
