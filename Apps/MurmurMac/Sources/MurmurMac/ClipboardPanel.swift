import AppKit
import ClipKit
import InsertKit
import MurmurCore
import SwiftUI

/// Key-accepting borderless panel that never activates the app, so the
/// previous app keeps focus and receives the paste when an item is chosen.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class ClipboardPanelModel: ObservableObject {
    @Published var query = "" {
        didSet { reload() }
    }
    @Published var items: [ClipItem] = []
    @Published var selectedIndex = 0

    var store: ClipStore?
    var onChoose: ((ClipItem) -> Void)?

    func reload() {
        items = (try? store?.items(matching: query.isEmpty ? nil : query, limit: 100)) ?? []
        selectedIndex = min(selectedIndex, max(0, items.count - 1))
    }

    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + items.count) % items.count
    }

    func chooseSelected() {
        guard items.indices.contains(selectedIndex) else { return }
        onChoose?(items[selectedIndex])
    }

    func togglePinSelected() {
        guard items.indices.contains(selectedIndex),
              let id = items[selectedIndex].id else { return }
        try? store?.togglePin(id: id)
        reload()
    }

    func deleteSelected() {
        guard items.indices.contains(selectedIndex),
              let id = items[selectedIndex].id else { return }
        try? store?.delete(id: id)
        reload()
    }
}

@MainActor
final class ClipboardPanelController {
    private let panel: KeyablePanel
    private let model = ClipboardPanelModel()
    private let inserter = TextInserter()
    private var keyMonitor: Any?
    private let log = Log.logger(category: "ClipboardPanel")

    var onPermissionProblem: (() -> Void)?

    init(store: ClipStore?) {
        panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 480),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        model.store = store
        model.onChoose = { [weak self] item in
            self?.paste(item)
        }
        panel.contentView = NSHostingView(rootView: ClipboardPanelView(model: model))
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        model.query = ""
        model.selectedIndex = 0
        model.reload()
        positionNearCenter()
        panel.makeKeyAndOrderFront(nil) // no NSApp.activate: target app keeps focus
        installKeyMonitor()
    }

    func hide() {
        removeKeyMonitor()
        panel.orderOut(nil)
    }

    private func paste(_ item: ClipItem) {
        hide()
        Task { [inserter, log, weak self] in
            // Give the previous app a beat to take key focus back. 120ms is
            // sometimes too short — the synthetic ⌘V then fires into a void.
            try? await Task.sleep(for: .milliseconds(300))
            do {
                switch item.type {
                case .text, .link:
                    try await inserter.insert(item.textContent ?? "")
                case .image:
                    guard let data = item.imageData else { return }
                    try await inserter.insertImage(png: data)
                case .fileRef:
                    let paths = (item.textContent ?? "").split(separator: "\n").map(String.init)
                    try await inserter.insertFileReferences(paths: paths)
                }
            } catch TextInserter.InsertError.notTrusted {
                self?.onPermissionProblem?()
            } catch {
                log.error("paste failed: \(error, privacy: .public)")
            }
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return MainActor.assumeIsolated {
                self.handleKey(event) ? nil : event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    /// Returns true when the event was consumed.
    private func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 125: // ↓
            model.moveSelection(by: 1)
            return true
        case 126: // ↑
            model.moveSelection(by: -1)
            return true
        case 36: // ⏎
            model.chooseSelected()
            return true
        case 53: // ⎋
            hide()
            return true
        case 51 where event.modifierFlags.contains(.command): // ⌘⌫
            model.deleteSelected()
            return true
        case 35 where event.modifierFlags.contains(.command): // ⌘P
            model.togglePinSelected()
            return true
        default:
            return false
        }
    }

    private func positionNearCenter() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - size.height / 2 + 60
        ))
    }
}

// MARK: - Views

struct ClipboardPanelView: View {
    @ObservedObject var model: ClipboardPanelModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search clipboard history…", text: $model.query)
                    .textFieldStyle(.plain)
            }
            .padding(10)
            Divider()

            if model.items.isEmpty {
                Spacer()
                Text(model.query.isEmpty ? "Nothing copied yet" : "No matches")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                ClipRowView(
                                    item: item,
                                    isSelected: index == model.selectedIndex,
                                    togglePin: {
                                        model.selectedIndex = index
                                        model.togglePinSelected()
                                    },
                                    delete: {
                                        model.selectedIndex = index
                                        model.deleteSelected()
                                    }
                                )
                                .id(index)
                                .onTapGesture {
                                    model.selectedIndex = index
                                    model.chooseSelected()
                                }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: model.selectedIndex) { _, newValue in
                        proxy.scrollTo(newValue)
                    }
                }
            }

            Divider()
            HStack(spacing: 12) {
                ShortcutHint(keys: "↑↓", label: "navigate")
                ShortcutHint(keys: "⏎", label: "paste")
                ShortcutHint(keys: "⌘P", label: "pin")
                ShortcutHint(keys: "⌘⌫", label: "delete")
                ShortcutHint(keys: "⎋", label: "close")
            }
            .padding(8)
        }
        .frame(width: 420, height: 480)
    }
}

private struct ShortcutHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            Text(keys).font(.caption.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ClipRowView: View {
    let item: ClipItem
    let isSelected: Bool
    let togglePin: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            SourceIconView(bundleID: item.sourceBundleID)

            switch item.type {
            case .image:
                if let data = item.imageData, let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Text("Image")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .link:
                Image(systemName: "link").foregroundStyle(.blue)
                Text(item.textContent ?? "")
                    .lineLimit(1)
                    .truncationMode(.middle)
            case .fileRef:
                Image(systemName: "doc")
                Text((item.textContent ?? "").replacingOccurrences(of: "\n", with: ", "))
                    .lineLimit(1)
                    .truncationMode(.middle)
            case .text:
                Text(item.textContent ?? "")
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if isSelected {
                Button(action: togglePin) {
                    Image(systemName: item.isPinned ? "pin.slash" : "pin")
                }
                .buttonStyle(.borderless)
                Button(action: delete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : .clear)
        )
        .contentShape(Rectangle())
    }
}

/// App icon for the app the item was copied from (PRD: app-source icons).
struct SourceIconView: View {
    let bundleID: String?

    var body: some View {
        Group {
            if let icon = Self.icon(for: bundleID) {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "clipboard")
            }
        }
        .frame(width: 18, height: 18)
    }

    private static var cache: [String: NSImage] = [:]

    private static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}
