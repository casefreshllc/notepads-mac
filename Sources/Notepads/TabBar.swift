import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var store: TabStore

    var body: some View {
        VStack(spacing: 0) {
            TabBarView(store: store)
            if let id = store.selectedID {
                EditorView(tabID: id, cache: store.editors)
            } else {
                Color(nsColor: .textBackgroundColor)
            }
        }
        .frame(minWidth: 420, minHeight: 260)
    }
}

struct TabBarView: View {
    @ObservedObject var store: TabStore

    private let barHeight: CGFloat = 34
    private let plusWidth: CGFloat = 34
    private let leadingPadding: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let count = CGFloat(max(store.tabs.count, 1))
            let available = geo.size.width - plusWidth - leadingPadding - 24
            let tabWidth = min(220, max(110, available / count))
            let used = leadingPadding + tabWidth * CGFloat(store.tabs.count) + plusWidth
            let spare = max(0, geo.size.width - used)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: leadingPadding)

                        ForEach(store.tabs) { tab in
                            TabItemView(
                                tab: tab,
                                isSelected: tab.id == store.selectedID,
                                store: store
                            )
                            .frame(width: tabWidth, height: barHeight)
                            .id(tab.id)
                        }

                        Button {
                            store.newTab()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: plusWidth, height: barHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("New Tab (⌘T)")

                        // Empty space: drag to move the window, double-click for a new tab.
                        WindowDragArea(onDoubleClick: { store.newTab() })
                            .frame(width: spare, height: barHeight)
                    }
                }
                .onChange(of: store.selectedID) { id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(id)
                    }
                }
            }
        }
        .frame(height: barHeight)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct TabItemView: View {
    let tab: TabDocument
    let isSelected: Bool
    @ObservedObject var store: TabStore

    @State private var hovering = false
    @State private var hoveringClose = false

    var body: some View {
        HStack(spacing: 6) {
            if tab.isRich {
                Image(systemName: "textformat")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("Rich text")
            }
            Text(tab.title)
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            closeOrDot
        }
        .padding(.leading, 12)
        .padding(.trailing, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
        .overlay(alignment: .trailing) {
            if !isSelected {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1)
                    .padding(.vertical, 10)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { store.select(tab.id) }
        .help(tab.fileURL?.path ?? tab.title)
        .contextMenu {
            Button("Close Tab") { store.closeTab(tab.id) }
            Button("Close Other Tabs") { store.closeOtherTabs(tab.id) }
                .disabled(store.tabs.count < 2)
            Divider()
            Button("Reveal in Finder") { store.revealInFinder(tab.id) }
                .disabled(tab.fileURL == nil)
            Button("Copy Path") { store.copyPath(tab.id) }
                .disabled(tab.fileURL == nil)
        }
        .onDrag {
            store.draggingID = tab.id
            return NSItemProvider(object: tab.id.uuidString as NSString)
        }
        .onDrop(of: [UTType.plainText], isTargeted: nil) { _ in
            store.dropDragged(onto: tab.id)
            return true
        }
    }

    @ViewBuilder
    private var background: some View {
        if isSelected {
            // Bottom corners hang below the bar and get clipped, so the tab flows into the editor.
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
                .padding(.top, 5)
                .padding(.bottom, -10)
                .shadow(color: .black.opacity(0.08), radius: 1, y: -0.5)
        } else if hovering {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .padding(.vertical, 5)
                .padding(.horizontal, 2)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var closeOrDot: some View {
        ZStack {
            if hovering || (isSelected && !tab.isModified) {
                Button {
                    store.closeTab(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(
                            Circle().fill(hoveringClose ? Color.primary.opacity(0.12) : Color.clear)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringClose = $0 }
                .help("Close Tab (⌘W)")
            } else if tab.isModified {
                Circle()
                    .fill(Color.secondary.opacity(0.8))
                    .frame(width: 7, height: 7)
                    .help("Unsaved changes")
            }
        }
        .frame(width: 18, height: 18)
    }
}

/// Lets empty tab-bar space move the window; double-click runs an action.
struct WindowDragArea: NSViewRepresentable {
    var onDoubleClick: @MainActor () -> Void

    final class DragView: NSView {
        var onDoubleClick: (@MainActor () -> Void)?

        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DragView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }
}
