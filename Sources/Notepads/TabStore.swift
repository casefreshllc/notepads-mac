import AppKit
import Combine
import UniformTypeIdentifiers

extension URL {
    var isRTF: Bool { pathExtension.lowercased() == "rtf" }
}

/// One open tab.
struct TabDocument: Identifiable, Equatable {
    let id: UUID
    var text: String
    /// What's on disk (or "" for an untitled tab). A plain tab is "modified" when text differs from this.
    var savedText: String
    var fileURL: URL?
    var untitledNumber: Int
    var encodingRaw: UInt

    /// Rich-text tabs can hold bold, italic, colors, etc. Tabs start plain and switch automatically
    /// the first time a formatting feature is used.
    var isRich: Bool = false
    /// Set by edits that a text comparison can't see (formatting changes, conversions).
    var dirty: Bool = false
    /// RTF used to build a rich tab's editor (the live copy lives in the editor once it exists).
    var richData: Data? = nil
    /// The font the tab had when it became rich; text in any other font counts as formatting.
    var baseFontName: String? = nil
    var baseFontSize: CGFloat = 14

    var isModified: Bool { dirty || (!isRich && text != savedText) }

    /// Worth bringing back next launch: unsaved edits, or an untitled tab with something in it.
    var hasUnsavedWork: Bool { isModified || (fileURL == nil && !text.isEmpty) }

    var title: String {
        if let fileURL { return fileURL.lastPathComponent }
        return untitledNumber <= 1 ? "Untitled" : "Untitled \(untitledNumber)"
    }

    var encoding: String.Encoding { String.Encoding(rawValue: encodingRaw) }
    var isRTFFile: Bool { fileURL?.isRTF ?? false }
}

/// What gets written to disk so tabs survive quitting.
private struct SessionTab: Codable {
    var id: UUID
    /// Plain tabs: nil for a file-backed tab with no unsaved changes (reloaded from disk instead).
    var text: String?
    var filePath: String?
    var untitledNumber: Int
    var encodingRaw: UInt?
    var isRich: Bool?
    var dirty: Bool?
    var rtf: Data?
    var baseFontName: String?
    var baseFontSize: Double?
}

private struct Session: Codable {
    var tabs: [SessionTab]
    var selectedID: UUID?
}

private struct LoadedFile {
    let text: String
    let encodingRaw: UInt
}

private struct LoadedRTF {
    let data: Data
    let attributed: NSAttributedString
}

@MainActor
final class TabStore: ObservableObject {
    @Published private(set) var tabs: [TabDocument] = []
    @Published var selectedID: UUID?
    @Published var fontSize: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(fontSize), forKey: "fontSize")
            editors.font = editorFont
        }
    }
    /// PostScript name of the default font (e.g. "Menlo-Bold"); nil means SF Mono.
    @Published var fontName: String? {
        didSet {
            UserDefaults.standard.set(fontName, forKey: "fontName")
            editors.font = editorFont
        }
    }

    static let defaultFontSize: CGFloat = 14
    /// Used in rich text in place of SF Mono (which can't be stored in .rtf files).
    static let richFallbackFontName = "Menlo-Regular"

    /// The font plain-text tabs are shown in (and the starting font when a tab becomes rich).
    var editorFont: NSFont {
        Self.makeFont(name: fontName, size: fontSize)
    }

    let editors: EditorCache
    /// The tab currently being dragged in the tab bar.
    var draggingID: UUID?

    // MARK: Dialogs (replaceable so automated tests can answer them)

    /// Shows an alert and returns which button was pressed (0 = the first button).
    var askUser: (_ message: String, _ detail: String, _ buttons: [String]) -> Int
    /// Shows a Save panel and returns the chosen location, or nil if cancelled.
    var chooseSaveLocation: (_ suggestedName: String, _ directory: URL?, _ rtf: Bool) -> URL?

    /// Lets tests keep their session file somewhere temporary.
    static var sessionDirectoryOverride: URL?

    private var cancellables = Set<AnyCancellable>()

    init() {
        askUser = { message, detail, buttons in
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail
            for title in buttons { alert.addButton(withTitle: title) }
            return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        }
        chooseSaveLocation = { suggestedName, directory, rtf in
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            if rtf { panel.allowedContentTypes = [.rtf] }
            panel.nameFieldStringValue = suggestedName
            if let directory { panel.directoryURL = directory }
            return panel.runModal() == .OK ? panel.url : nil
        }

        let savedSize = UserDefaults.standard.double(forKey: "fontSize")
        fontSize = savedSize > 0 ? CGFloat(savedSize) : Self.defaultFontSize
        fontName = UserDefaults.standard.string(forKey: "fontName")
        editors = EditorCache()

        editors.store = self
        editors.font = editorFont

        restoreSession()
        if tabs.isEmpty { newTab() }

        // Save the session shortly after any change, so nothing is lost even on a crash.
        Publishers.CombineLatest($tabs, $selectedID)
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.saveSession() }
            .store(in: &cancellables)
    }

    static func makeFont(name: String?, size: CGFloat) -> NSFont {
        if let name, let font = NSFont(name: name, size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func baseFont(of tab: TabDocument) -> NSFont {
        Self.makeFont(name: tab.baseFontName, size: tab.baseFontSize)
    }

    // MARK: - Lookup

    var selectedTab: TabDocument? { tabs.first { $0.id == selectedID } }

    func tab(_ id: UUID) -> TabDocument? { tabs.first { $0.id == id } }

    private func index(of id: UUID) -> Int? { tabs.firstIndex { $0.id == id } }

    // MARK: - Tabs

    @discardableResult
    func newTab() -> UUID {
        let doc = TabDocument(
            id: UUID(),
            text: "",
            savedText: "",
            fileURL: nil,
            untitledNumber: nextUntitledNumber(),
            encodingRaw: String.Encoding.utf8.rawValue
        )
        tabs.append(doc)
        selectedID = doc.id
        return doc.id
    }

    private func nextUntitledNumber() -> Int {
        let used = Set(tabs.filter { $0.fileURL == nil }.map(\.untitledNumber))
        var n = 1
        while used.contains(n) { n += 1 }
        return n
    }

    func select(_ id: UUID) {
        guard tab(id) != nil else { return }
        selectedID = id
    }

    func selectNext() { selectOffset(1) }
    func selectPrevious() { selectOffset(-1) }

    private func selectOffset(_ offset: Int) {
        guard !tabs.isEmpty, let id = selectedID, let i = index(of: id) else { return }
        let next = (i + offset + tabs.count) % tabs.count
        selectedID = tabs[next].id
    }

    /// ⌘1…⌘8 pick that tab, ⌘9 picks the last one (like Safari).
    func selectTab(number n: Int) {
        guard !tabs.isEmpty else { return }
        if n == 9 { selectedID = tabs[tabs.count - 1].id; return }
        guard n >= 1, n <= tabs.count else { return }
        selectedID = tabs[n - 1].id
    }

    /// Called by the editor after every edit (typing or formatting).
    func updateText(_ id: UUID, _ text: String) {
        guard let i = index(of: id) else { return }
        tabs[i].text = text
        if tabs[i].isRich { tabs[i].dirty = true }
    }

    func dropDragged(onto targetID: UUID) {
        defer { draggingID = nil }
        guard let source = draggingID, source != targetID,
              let from = index(of: source), let to = index(of: targetID) else { return }
        let item = tabs.remove(at: from)
        tabs.insert(item, at: to)
    }

    /// Closing a tab on purpose: asks to save if there are unsaved changes, then removes it for good.
    func closeTab(_ id: UUID) {
        guard let tab = tab(id), confirmClose(tab) else { return }
        discardTab(id)
    }

    /// Removes a tab without asking anything.
    private func discardTab(_ id: UUID) {
        guard let i = index(of: id) else { return }
        tabs.remove(at: i)
        editors.remove(id)
        if tabs.isEmpty {
            newTab()
            return
        }
        if selectedID == id {
            selectedID = tabs[min(i, tabs.count - 1)].id
        }
    }

    func closeOtherTabs(_ id: UUID) {
        for other in tabs.map(\.id) where other != id {
            guard tab(other) != nil else { continue }
            let countBefore = tabs.count
            closeTab(other)
            if tabs.count == countBefore { break } // user pressed Cancel
        }
        select(id)
    }

    private func confirmClose(_ tab: TabDocument) -> Bool {
        guard tab.isModified else { return true }
        selectedID = tab.id
        switch askUser("Do you want to save the changes made to “\(tab.title)”?",
                       "Your changes will be lost if you don't save them.",
                       ["Save", "Don't Save", "Cancel"]) {
        case 0: return save(tab.id)
        case 1: return true
        default: return false
        }
    }

    // MARK: - Plain text ⇄ rich text

    /// Turns a plain tab into a rich one. Nothing changes on screen; formatting just becomes possible.
    func makeRich(_ id: UUID) {
        guard let i = index(of: id), !tabs[i].isRich else { return }
        tabs[i].isRich = true
        // SF Mono is a hidden system font that .rtf files can't name, so rich text uses Menlo instead.
        let named = fontName.flatMap { NSFont(name: $0, size: fontSize) }
        tabs[i].baseFontName = named?.fontName ?? Self.richFallbackFontName
        tabs[i].baseFontSize = fontSize
        editors.setMode(for: id, rich: true)
    }

    /// Turns a rich tab back into plain text, removing all formatting.
    func makePlain(_ id: UUID, confirm: Bool = true) {
        guard let tab = tab(id), tab.isRich else { return }
        let formatted = needsRichText(id)
        if formatted && confirm {
            guard askUser("Convert “\(tab.title)” to plain text?",
                          "All formatting in this tab (bold, colors, fonts and so on) will be removed.",
                          ["Convert", "Cancel"]) == 0 else { return }
        }
        guard let i = index(of: id) else { return }
        tabs[i].isRich = false
        editors.setMode(for: id, rich: false)
        guard let j = index(of: id) else { return }
        tabs[j].text = editors.entry(for: id).textView.string
        if formatted { tabs[j].dirty = true }
    }

    /// The tab's text with formatting, straight from its editor.
    func attributedContent(_ id: UUID) -> NSAttributedString {
        if let storage = editors.entry(for: id).textView.textStorage {
            return NSAttributedString(attributedString: storage)
        }
        return NSAttributedString(string: tab(id)?.text ?? "")
    }

    /// True when a rich tab actually uses something plain text can't hold.
    func needsRichText(_ id: UUID) -> Bool {
        guard let tab = tab(id), tab.isRich else { return false }
        let content = attributedContent(id)
        guard content.length > 0 else { return false }
        let base = baseFont(of: tab)
        var needs = false
        let fullText = content.string as NSString
        content.enumerateAttributes(in: NSRange(location: 0, length: content.length)) { attrs, range, stop in
            if let font = attrs[.font] as? NSFont {
                let sameSize = abs(font.pointSize - base.pointSize) <= 0.01
                if font.fontName != base.fontName || !sameSize {
                    // macOS swaps in other fonts for characters the base font lacks (emoji, other
                    // alphabets). That's not formatting the user chose, so it doesn't count.
                    let runText = fullText.substring(with: range)
                    let isStandIn = sameSize
                        && !runText.unicodeScalars.allSatisfy { base.coveredCharacterSet.contains($0) }
                    if !isStandIn { needs = true }
                }
            }
            if let underline = attrs[.underlineStyle] as? Int, underline != 0 { needs = true }
            if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 { needs = true }
            if let color = attrs[.foregroundColor] as? NSColor, !Self.isDefaultTextColor(color) { needs = true }
            if attrs[.backgroundColor] != nil || attrs[.link] != nil || attrs[.attachment] != nil { needs = true }
            if let paragraph = attrs[.paragraphStyle] as? NSParagraphStyle,
               paragraph.alignment == .center || paragraph.alignment == .right
                || paragraph.alignment == .justified || !paragraph.textLists.isEmpty {
                needs = true
            }
            if needs { stop.pointee = true }
        }
        return needs
    }

    private static func isDefaultTextColor(_ color: NSColor) -> Bool {
        if color == NSColor.textColor || color == NSColor.controlTextColor { return true }
        if let rgb = color.usingColorSpace(.sRGB) {
            return rgb.redComponent < 0.01 && rgb.greenComponent < 0.01 && rgb.blueComponent < 0.01
        }
        return false
    }

    /// RTF bytes for some text, with the "follow light/dark mode" text color left out
    /// so the file reads correctly in any app.
    static func rtfData(from attributed: NSAttributedString) -> Data? {
        let copy = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: copy.length)
        copy.enumerateAttribute(.foregroundColor, in: full) { value, range, _ in
            if let color = value as? NSColor, color == NSColor.textColor || color == NSColor.controlTextColor {
                copy.removeAttribute(.foregroundColor, range: range)
            }
        }
        return copy.rtf(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    // MARK: - Files

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            open(urls: panel.urls)
        }
    }

    func open(urls: [URL]) {
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { continue }

            if let existing = tabs.first(where: { $0.fileURL?.standardizedFileURL == url }) {
                selectedID = existing.id
                continue
            }

            var doc: TabDocument
            if url.isRTF {
                guard let loaded = Self.readRTF(url) else {
                    showError("Couldn't open “\(url.lastPathComponent)”.", "The file isn't valid RTF.")
                    continue
                }
                let firstFont = loaded.attributed.length > 0
                    ? loaded.attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                    : nil
                doc = TabDocument(
                    id: UUID(),
                    text: loaded.attributed.string,
                    savedText: loaded.attributed.string,
                    fileURL: url,
                    untitledNumber: 0,
                    encodingRaw: String.Encoding.utf8.rawValue
                )
                doc.isRich = true
                doc.richData = loaded.data
                doc.baseFontName = firstFont?.fontName ?? fontName
                doc.baseFontSize = firstFont?.pointSize ?? fontSize
            } else {
                guard let loaded = Self.readFile(url) else {
                    showError("Couldn't open “\(url.lastPathComponent)”.", "It doesn't look like a text file, or it's larger than 50 MB.")
                    continue
                }
                doc = TabDocument(
                    id: UUID(),
                    text: loaded.text,
                    savedText: loaded.text,
                    fileURL: url,
                    untitledNumber: 0,
                    encodingRaw: loaded.encodingRaw
                )
            }

            // Replace a blank, untouched Untitled tab instead of leaving it behind.
            if let current = selectedTab, current.fileURL == nil, current.text.isEmpty, !current.isModified,
               let i = index(of: current.id) {
                tabs.remove(at: i)
                editors.remove(current.id)
            }

            tabs.append(doc)
            selectedID = doc.id
        }
    }

    /// Saves to the tab's file. A plain .txt file stays plain unless the tab now has formatting,
    /// in which case you're offered a .rtf copy.
    @discardableResult
    func save(_ id: UUID) -> Bool {
        guard let tab = tab(id) else { return false }
        guard let url = tab.fileURL else { return saveAs(id) }

        if url.isRTF {
            return write(id, to: url, asRTF: true)
        }
        if tab.isRich && needsRichText(id) {
            switch askUser("“\(tab.title)” is a plain-text file, but this tab now has formatting.",
                           "Save it as a Rich Text (.rtf) file to keep the formatting, "
                               + "or save as plain text and remove it.",
                           ["Save as RTF…", "Save as Plain Text", "Cancel"]) {
            case 0:
                return saveAs(id)
            case 1:
                makePlain(id, confirm: false)
                return write(id, to: url, asRTF: false)
            default:
                return false
            }
        }
        return write(id, to: url, asRTF: false)
    }

    /// Suggests .rtf only when the tab uses formatting (or already is an .rtf file), otherwise .txt.
    @discardableResult
    func saveAs(_ id: UUID) -> Bool {
        guard let tab = tab(id) else { return false }
        let wantsRTF = tab.isRich && (needsRichText(id) || tab.isRTFFile)

        let stem = tab.fileURL?.deletingPathExtension().lastPathComponent ?? tab.title
        let suggestedName: String
        if wantsRTF {
            suggestedName = "\(stem).rtf"
        } else if let existing = tab.fileURL, !existing.isRTF {
            suggestedName = existing.lastPathComponent
        } else {
            suggestedName = "\(stem).txt"
        }
        guard let url = chooseSaveLocation(suggestedName, tab.fileURL?.deletingLastPathComponent(), wantsRTF)
        else { return false }

        // The chosen file may already be open in another tab (e.g. two tabs both saved as
        // "Untitled.txt"). Two tabs on one file would overwrite each other, so the other one goes.
        let target = url.standardizedFileURL
        let otherTab = tabs.first { $0.id != id && $0.fileURL?.standardizedFileURL == target }
        if let otherTab, otherTab.isModified {
            guard askUser("“\(otherTab.title)” is open in another tab with unsaved changes.",
                          "If you replace it, that tab will close and its unsaved changes will be lost.",
                          ["Replace", "Cancel"]) == 0 else { return false }
        }

        if !url.isRTF && self.tab(id)?.isRich == true && needsRichText(id) {
            makePlain(id) // asks first; the file is plain text, so formatting can't be kept
            if self.tab(id)?.isRich == true { return false }
        }
        guard write(id, to: url, asRTF: url.isRTF) else { return false }
        if let otherTab { discardTab(otherTab.id) }
        selectedID = id
        return true
    }

    private func write(_ id: UUID, to url: URL, asRTF: Bool) -> Bool {
        guard let tab = tab(id) else { return false }
        var encoding = tab.encoding
        do {
            if asRTF {
                guard let data = Self.rtfData(from: attributedContent(id)) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try data.write(to: url, options: .atomic)
            } else {
                do {
                    try tab.text.write(to: url, atomically: true, encoding: encoding)
                } catch {
                    // The original encoding can't hold the new text (e.g. an emoji); fall back to UTF-8.
                    encoding = .utf8
                    try tab.text.write(to: url, atomically: true, encoding: encoding)
                }
            }
        } catch {
            showError("Couldn't save “\(url.lastPathComponent)”.", error.localizedDescription)
            return false
        }
        guard let j = index(of: id) else { return true }
        tabs[j].fileURL = url.standardizedFileURL
        tabs[j].savedText = tabs[j].text
        tabs[j].dirty = false
        tabs[j].encodingRaw = encoding.rawValue
        return true
    }

    func revealInFinder(_ id: UUID) {
        guard let url = tab(id)?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyPath(_ id: UUID) {
        guard let url = tab(id)?.fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    /// Files bigger than this (50 MB) aren't opened; a notepad isn't the right tool for them.
    static let maxFileSize = 50_000_000

    private static func readFile(_ url: URL) -> LoadedFile? {
        if url.isRTF {
            guard let rtf = readRTF(url) else { return nil }
            return LoadedFile(text: rtf.attributed.string, encodingRaw: String.Encoding.utf8.rawValue)
        }
        guard let data = try? Data(contentsOf: url), data.count <= maxFileSize else { return nil }
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        // Text files don't contain zero bytes (except UTF-16); images, apps etc. do.
        if !isUTF16 && data.prefix(8000).contains(0) { return nil }
        if let text = String(data: data, encoding: .utf8) {
            return LoadedFile(text: text, encodingRaw: String.Encoding.utf8.rawValue)
        }
        if isUTF16, let text = String(data: data, encoding: .utf16) {
            return LoadedFile(text: text, encodingRaw: String.Encoding.utf16.rawValue)
        }
        if let text = String(data: data, encoding: .windowsCP1252) {
            return LoadedFile(text: text, encodingRaw: String.Encoding.windowsCP1252.rawValue)
        }
        return nil
    }

    private static func readRTF(_ url: URL) -> LoadedRTF? {
        guard let data = try? Data(contentsOf: url),
              let attributed = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
              ) else { return nil }
        return LoadedRTF(data: data, attributed: attributed)
    }

    private func showError(_ title: String, _ detail: String) {
        _ = askUser(title, detail, ["OK"])
    }

    // MARK: - Session (keeps tabs across quits)

    private static var sessionFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = sessionDirectoryOverride ?? base.appendingPathComponent("NotepadsMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("session.json")
    }

    func saveSession() {
        // Only unsaved work is remembered; saved files and blank tabs don't come back next launch.
        let session = Session(
            tabs: tabs.filter(\.hasUnsavedWork).map { (tab: TabDocument) -> SessionTab in
                var saved = SessionTab(
                    id: tab.id,
                    text: nil,
                    filePath: tab.fileURL?.path,
                    untitledNumber: tab.untitledNumber,
                    encodingRaw: tab.encodingRaw,
                    isRich: tab.isRich,
                    dirty: tab.dirty
                )
                if tab.isRich {
                    if !(tab.isRTFFile && !tab.dirty) {
                        saved.rtf = editors.rtfData(for: tab.id) ?? tab.richData
                    }
                    saved.baseFontName = tab.baseFontName
                    saved.baseFontSize = Double(tab.baseFontSize)
                } else if tab.fileURL == nil || tab.isModified {
                    saved.text = tab.text
                }
                return saved
            },
            selectedID: selectedID
        )
        do {
            let data = try JSONEncoder().encode(session)
            try data.write(to: Self.sessionFileURL, options: .atomic)
        } catch {
            NSLog("Notepads: couldn't save session: \(error)")
        }
    }

    private func restoreSession() {
        guard let data = try? Data(contentsOf: Self.sessionFileURL),
              let session = try? JSONDecoder().decode(Session.self, from: data) else { return }

        var restored: [TabDocument] = []
        for saved in session.tabs {
            let fallbackEncoding = saved.encodingRaw ?? String.Encoding.utf8.rawValue
            let url = saved.filePath.map { URL(fileURLWithPath: $0) }
            let dirty = saved.dirty ?? false

            if saved.isRich == true {
                // Rich tab: unsaved formatting comes from the session, otherwise reload the .rtf file.
                var rtfSource: Data? = saved.rtf
                if rtfSource == nil, let url, let disk = Self.readRTF(url) {
                    rtfSource = disk.data
                }
                guard let rtf = rtfSource,
                      let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil) else { continue }
                var doc = TabDocument(
                    id: saved.id,
                    text: attributed.string,
                    savedText: attributed.string,
                    fileURL: url,
                    untitledNumber: url == nil ? max(saved.untitledNumber, 1) : 0,
                    encodingRaw: fallbackEncoding
                )
                doc.isRich = true
                doc.dirty = dirty
                doc.richData = rtf
                doc.baseFontName = saved.baseFontName
                doc.baseFontSize = CGFloat(saved.baseFontSize ?? Double(fontSize))
                restored.append(doc)
            } else if let url {
                var doc: TabDocument
                if let disk = Self.readFile(url) {
                    // Unsaved edits win; otherwise show what's on disk now.
                    doc = TabDocument(
                        id: saved.id,
                        text: saved.text ?? disk.text,
                        savedText: disk.text,
                        fileURL: url,
                        untitledNumber: 0,
                        encodingRaw: disk.encodingRaw
                    )
                } else if let text = saved.text {
                    // File was moved or deleted but there were unsaved edits: keep them.
                    doc = TabDocument(
                        id: saved.id,
                        text: text,
                        savedText: "",
                        fileURL: url,
                        untitledNumber: 0,
                        encodingRaw: fallbackEncoding
                    )
                } else {
                    continue
                }
                doc.dirty = dirty
                restored.append(doc)
            } else {
                var doc = TabDocument(
                    id: saved.id,
                    text: saved.text ?? "",
                    savedText: "",
                    fileURL: nil,
                    untitledNumber: max(saved.untitledNumber, 1),
                    encodingRaw: fallbackEncoding
                )
                doc.dirty = dirty
                restored.append(doc)
            }
        }
        tabs = restored
        if let selected = session.selectedID, restored.contains(where: { $0.id == selected }) {
            selectedID = selected
        } else {
            selectedID = restored.last?.id
        }
    }
}
