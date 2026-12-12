import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var store: TabStore!
    private var window: NSWindow?
    private var keyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    // MARK: - App lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        store = TabStore()
        NSApp.mainMenu = buildMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        createWindow()
        installKeyMonitor()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Files opened from Finder ("Open With", double-click, dropping on the Dock icon).
    func application(_ application: NSApplication, open urls: [URL]) {
        store.open(urls: urls)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Quitting never asks to save: every tab comes back next launch.
        store.saveSession()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - Window

    private func createWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 420, height: 260)
        window.contentView = NSHostingView(rootView: ContentView(store: store))
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("NotepadsMainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window

        Publishers.CombineLatest(store.$tabs, store.$selectedID)
            .sink { [weak self] _ in
                // @Published fires before the value changes, so read it on the next turn.
                Task { @MainActor in self?.updateWindowTitle() }
            }
            .store(in: &cancellables)
        updateWindowTitle()
    }

    private func updateWindowTitle() {
        guard let window, let tab = store.selectedTab else { return }
        window.title = tab.title
        window.representedURL = tab.fileURL
        window.isDocumentEdited = tab.isModified
        routeFontPanel()
    }

    /// In a rich tab the Fonts panel formats the selection; in a plain tab it sets the default font.
    private func routeFontPanel() {
        let manager = NSFontManager.shared
        if store.selectedTab?.isRich == true {
            manager.target = nil
            manager.action = #selector(NSTextView.changeFont(_:))
        } else {
            manager.target = self
            manager.action = #selector(changeEditorFont(_:))
            manager.setSelectedFont(store.editorFont, isMultiple: false)
        }
    }

    // MARK: - Keyboard shortcuts not in the menus

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only for the editor window, not Save/Open dialogs or alerts.
            guard let self, event.window === self.window else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // ⌘1 … ⌘9
            if mods == .command,
               let chars = event.charactersIgnoringModifiers,
               let n = Int(chars), (1...9).contains(n) {
                self.store.selectTab(number: n)
                return nil
            }

            // ⌃Tab / ⌃⇧Tab
            if event.keyCode == 48, mods.contains(.control) {
                if mods.contains(.shift) {
                    self.store.selectPrevious()
                } else {
                    self.store.selectNext()
                }
                return nil
            }
            return event
        }
    }

    // MARK: - Menu actions

    @objc func newTab(_ sender: Any?) { store.newTab() }
    @objc func openDocument(_ sender: Any?) { store.showOpenPanel() }
    @objc func closeTab(_ sender: Any?) {
        if let id = store.selectedID { store.closeTab(id) }
    }
    @objc func saveDocument(_ sender: Any?) {
        if let id = store.selectedID { store.save(id) }
    }
    @objc func saveDocumentAs(_ sender: Any?) {
        if let id = store.selectedID { store.saveAs(id) }
    }
    @objc func nextTab(_ sender: Any?) { store.selectNext() }
    @objc func previousTab(_ sender: Any?) { store.selectPrevious() }
    // MARK: - Formatting

    /// The selected tab's editor, switched to rich text first (formatting needs it).
    private func richTextView() -> EditorTextView? {
        guard let id = store.selectedID else { return nil }
        store.makeRich(id)
        routeFontPanel()
        let textView = store.editors.entry(for: id).textView
        textView.window?.makeFirstResponder(textView)
        return textView
    }

    private var selectedRichTextView: EditorTextView? {
        guard let id = store.selectedID, store.tab(id)?.isRich == true else { return nil }
        return store.editors.entry(for: id).textView
    }

    /// Changes the font of the selection (or of what you type next, when nothing is selected), with undo.
    private func modifyFonts(in textView: NSTextView, _ transform: (NSFont) -> NSFont) {
        let fallback = store.editorFont
        let range = textView.selectedRange()
        if range.length == 0 {
            let current = (textView.typingAttributes[.font] as? NSFont) ?? fallback
            textView.typingAttributes[.font] = transform(current)
            return
        }
        guard let storage = textView.textStorage,
              textView.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = (value as? NSFont) ?? fallback
            storage.addAttribute(.font, value: transform(font), range: subrange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    private func toggleTrait(_ trait: NSFontTraitMask) {
        guard let textView = richTextView() else { return }
        let manager = NSFontManager.shared
        let range = textView.selectedRange()
        let sample: NSFont
        if range.length > 0, let font = textView.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont {
            sample = font
        } else {
            sample = (textView.typingAttributes[.font] as? NSFont) ?? store.editorFont
        }
        let adding = !manager.traits(of: sample).contains(trait)
        modifyFonts(in: textView) { font in
            adding ? manager.convert(font, toHaveTrait: trait) : manager.convert(font, toNotHaveTrait: trait)
        }
    }

    @objc func toggleBold(_ sender: Any?) { toggleTrait(.boldFontMask) }
    @objc func toggleItalic(_ sender: Any?) { toggleTrait(.italicFontMask) }
    @objc func toggleUnderline(_ sender: Any?) { richTextView()?.underline(nil) }
    @objc func showColors(_ sender: Any?) {
        guard richTextView() != nil else { return }
        NSApp.orderFrontColorPanel(nil)
    }
    @objc func formatAlignLeft(_ sender: Any?) { richTextView()?.alignLeft(nil) }
    @objc func formatAlignCenter(_ sender: Any?) { richTextView()?.alignCenter(nil) }
    @objc func formatAlignRight(_ sender: Any?) { richTextView()?.alignRight(nil) }
    @objc func formatAlignJustified(_ sender: Any?) { richTextView()?.alignJustified(nil) }

    @objc func toggleRichText(_ sender: Any?) {
        guard let id = store.selectedID, let tab = store.tab(id) else { return }
        if tab.isRich { store.makePlain(id) } else { store.makeRich(id) }
        routeFontPanel()
    }

    /// Bigger / Smaller: the selection in a rich tab, the default size in a plain tab.
    private func adjustSize(by delta: CGFloat) {
        if let textView = selectedRichTextView {
            modifyFonts(in: textView) { font in
                NSFontManager.shared.convert(font, toSize: min(max(font.pointSize + delta, 6), 144))
            }
        } else {
            store.fontSize = min(max(store.fontSize + delta, 8), 72)
        }
    }

    @objc func biggerText(_ sender: Any?) { adjustSize(by: 1) }
    @objc func smallerText(_ sender: Any?) { adjustSize(by: -1) }
    @objc func actualSizeText(_ sender: Any?) {
        if let textView = selectedRichTextView, let tab = store.selectedTab {
            let size = store.baseFont(of: tab).pointSize
            modifyFonts(in: textView) { NSFontManager.shared.convert($0, toSize: size) }
        } else {
            store.fontSize = TabStore.defaultFontSize
        }
    }

    /// Opens the standard Mac Fonts panel (family, typeface such as Bold or Italic, and size).
    @objc func showFonts(_ sender: Any?) {
        routeFontPanel()
        if let textView = selectedRichTextView {
            textView.window?.makeFirstResponder(textView)
        }
        NSFontManager.shared.orderFrontFontPanel(self)
    }

    /// Fonts panel changes while a plain tab is showing: set the default font.
    @objc func changeEditorFont(_ sender: Any?) {
        let manager = (sender as? NSFontManager) ?? NSFontManager.shared
        let newFont = manager.convert(store.editorFont)
        store.fontName = newFont.fontName
        store.fontSize = min(max(newFont.pointSize, 8), 72)
    }

    @objc func usePresetFont(_ sender: NSMenuItem) {
        store.fontName = sender.representedObject as? String
        routeFontPanel()
    }

    @objc func resetFont(_ sender: Any?) {
        store.fontName = nil
        store.fontSize = TabStore.defaultFontSize
        routeFontPanel()
    }

    @objc func toggleAutoBullets(_ sender: Any?) {
        EditorTextView.autoBulletsEnabled.toggle()
    }

    @objc func toggleAutoMath(_ sender: Any?) {
        EditorTextView.autoMathEnabled.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleAutoMath(_:)) {
            menuItem.state = EditorTextView.autoMathEnabled ? .on : .off
        }
        if menuItem.action == #selector(toggleAutoBullets(_:)) {
            menuItem.state = EditorTextView.autoBulletsEnabled ? .on : .off
        }
        if menuItem.action == #selector(toggleRichText(_:)) {
            menuItem.title = store.selectedTab?.isRich == true ? "Make Plain Text" : "Make Rich Text"
        }
        return true
    }

    // MARK: - Menu bar

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        // App
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Notepads",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu()
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(servicesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Notepads", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others",
                                         action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Notepads", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        addSubmenu(appMenu, titled: "Notepads", to: main)

        // File
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(item("New Tab", #selector(newTab(_:)), "t"))
        fileMenu.addItem(item("Open…", #selector(openDocument(_:)), "o"))
        fileMenu.addItem(.separator())
        fileMenu.addItem(item("Close Tab", #selector(closeTab(_:)), "w"))
        fileMenu.addItem(item("Save", #selector(saveDocument(_:)), "s"))
        fileMenu.addItem(item("Save As…", #selector(saveDocumentAs(_:)), "s", [.command, .shift]))
        addSubmenu(fileMenu, titled: "File", to: main)

        // Edit (sent to the text view)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(responderItem("Undo", Selector(("undo:")), "z"))
        editMenu.addItem(responderItem("Redo", Selector(("redo:")), "z", [.command, .shift]))
        editMenu.addItem(.separator())
        editMenu.addItem(responderItem("Cut", #selector(NSText.cut(_:)), "x"))
        editMenu.addItem(responderItem("Copy", #selector(NSText.copy(_:)), "c"))
        editMenu.addItem(responderItem("Paste", #selector(NSText.paste(_:)), "v"))
        editMenu.addItem(responderItem("Select All", #selector(NSText.selectAll(_:)), "a"))
        editMenu.addItem(.separator())
        let findMenu = NSMenu(title: "Find")
        findMenu.addItem(findItem("Find…", .showFindInterface, "f"))
        findMenu.addItem(findItem("Find and Replace…", .showReplaceInterface, "f", [.command, .option]))
        findMenu.addItem(findItem("Find Next", .nextMatch, "g"))
        findMenu.addItem(findItem("Find Previous", .previousMatch, "g", [.command, .shift]))
        findMenu.addItem(findItem("Use Selection for Find", .setSearchString, "e"))
        addSubmenu(findMenu, titled: "Find", to: editMenu)
        addSubmenu(editMenu, titled: "Edit", to: main)

        // Format
        let formatMenu = NSMenu(title: "Format")
        formatMenu.addItem(item("Bold", #selector(toggleBold(_:)), "b"))
        formatMenu.addItem(item("Italic", #selector(toggleItalic(_:)), "i"))
        formatMenu.addItem(item("Underline", #selector(toggleUnderline(_:)), "u"))
        formatMenu.addItem(item("Text Color…", #selector(showColors(_:)), "c", [.command, .shift]))
        let alignMenu = NSMenu(title: "Alignment")
        alignMenu.addItem(item("Align Left", #selector(formatAlignLeft(_:)), ""))
        alignMenu.addItem(item("Center", #selector(formatAlignCenter(_:)), ""))
        alignMenu.addItem(item("Justify", #selector(formatAlignJustified(_:)), ""))
        alignMenu.addItem(item("Align Right", #selector(formatAlignRight(_:)), ""))
        addSubmenu(alignMenu, titled: "Alignment", to: formatMenu)
        formatMenu.addItem(.separator())
        formatMenu.addItem(item("Show Fonts…", #selector(showFonts(_:)), "t", [.command, .option]))
        formatMenu.addItem(item("Bigger", #selector(biggerText(_:)), "="))
        formatMenu.addItem(item("Smaller", #selector(smallerText(_:)), "-"))
        formatMenu.addItem(item("Default Size", #selector(actualSizeText(_:)), "0"))
        formatMenu.addItem(.separator())
        let presetsMenu = NSMenu(title: "Default Font")
        let presets: [(String, String?)] = [
            ("SF Mono", nil),
            ("Menlo", "Menlo-Regular"),
            ("Courier New", "CourierNewPSMT"),
            ("Helvetica Neue", "HelveticaNeue"),
            ("Avenir Next", "AvenirNext-Regular"),
            ("Georgia", "Georgia"),
        ]
        for (title, name) in presets {
            let presetItem = NSMenuItem(title: title, action: #selector(usePresetFont(_:)), keyEquivalent: "")
            presetItem.target = self
            presetItem.representedObject = name
            presetsMenu.addItem(presetItem)
        }
        presetsMenu.addItem(.separator())
        presetsMenu.addItem(item("Reset to SF Mono 14", #selector(resetFont(_:)), ""))
        addSubmenu(presetsMenu, titled: "Default Font", to: formatMenu)
        formatMenu.addItem(.separator())
        formatMenu.addItem(item("Automatic Bullets", #selector(toggleAutoBullets(_:)), ""))
        formatMenu.addItem(item("Automatic Math", #selector(toggleAutoMath(_:)), ""))
        formatMenu.addItem(item("Make Rich Text", #selector(toggleRichText(_:)), "t", [.command, .shift]))
        addSubmenu(formatMenu, titled: "Format", to: main)

        // View
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(responderItem("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f",
                                       [.command, .control]))
        addSubmenu(viewMenu, titled: "View", to: main)

        // Window
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(responderItem("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        windowMenu.addItem(responderItem("Zoom", #selector(NSWindow.performZoom(_:)), ""))
        windowMenu.addItem(.separator())
        windowMenu.addItem(item("Show Next Tab", #selector(nextTab(_:)), "}"))
        windowMenu.addItem(item("Show Previous Tab", #selector(previousTab(_:)), "{"))
        addSubmenu(windowMenu, titled: "Window", to: main)
        NSApp.windowsMenu = windowMenu

        return main
    }

    private func addSubmenu(_ submenu: NSMenu, titled title: String, to parent: NSMenu) {
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        submenu.title = title
        holder.submenu = submenu
        parent.addItem(holder)
    }

    /// Menu item handled by this app delegate.
    private func item(_ title: String, _ action: Selector, _ key: String,
                      _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.keyEquivalentModifierMask = mods
        menuItem.target = self
        return menuItem
    }

    /// Menu item sent to whatever has focus (the text view or the window).
    private func responderItem(_ title: String, _ action: Selector, _ key: String,
                               _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.keyEquivalentModifierMask = mods
        return menuItem
    }

    private func findItem(_ title: String, _ action: NSTextFinder.Action, _ key: String,
                          _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let menuItem = responderItem(title, #selector(NSTextView.performFindPanelAction(_:)), key, mods)
        menuItem.tag = action.rawValue
        return menuItem
    }
}
