import AppKit
import ClipKit
import MurmurCore
import SwiftUI
import TranscribeKit

/// Murmur's main application window — the full UI: transcript history, stats,
/// personal dictionary, LLM style choices, and settings. Promotes Murmur from
/// a menu-bar utility into a real app you can open and browse.
/// Shared selection so the app can route the window to a specific section
/// (e.g. ⌘+M → Meetings) even while it's already open.
@MainActor
final class MainNavigation: ObservableObject {
    @Published var section: MainSection = .history
}

@MainActor
final class MainWindowController {
    private var window: NSWindow?
    let navigation = MainNavigation()

    /// Injected by the app delegate so the window shares the live stores and
    /// the dictation pipeline's transcriber.
    var transcriber: WhisperKitTranscriber?
    var clipStore: ClipStore?
    var meetingStore: MeetingStore?
    var meetingRecorder: MeetingRecorder?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Murmur"
            // Custom chrome: the content (branded sidebar + washes) IS the
            // window — no stock titlebar band.
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("MurmurMainWindow")
            let asr = transcriber ?? WhisperKitTranscriber()
            let mStore = meetingStore ?? MeetingStore()
            let recorder = meetingRecorder ?? MeetingRecorder(
                transcriber: asr, engineProvider: { nil }, store: mStore
            )
            window.contentView = NSHostingView(
                rootView: MainView(
                    navigation: navigation,
                    clipStore: clipStore,
                    transcriber: asr,
                    meetingStore: mStore,
                    meetingRecorder: recorder
                )
            )
            self.window = window
        }
        window?.showFrontmost()
    }

    /// Opens the window already on a specific section.
    func show(section: MainSection) {
        navigation.section = section
        show()
    }
}

// MARK: - Root

enum MainSection: String, CaseIterable, Identifiable {
    case history = "History"
    case meetings = "Meetings"
    case stats = "Stats"
    case dictionary = "Dictionary"
    case styles = "Styles"
    case privacy = "Privacy"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .meetings: "person.wave.2.fill"
        case .stats: "chart.bar.fill"
        case .dictionary: "character.book.closed"
        case .styles: "sparkles"
        case .privacy: "lock.shield.fill"
        case .settings: "gearshape"
        }
    }
}

struct MainView: View {
    let clipStore: ClipStore?
    let transcriber: WhisperKitTranscriber

    @ObservedObject var navigation: MainNavigation
    @ObservedObject var meetingStore: MeetingStore
    @ObservedObject var meetingRecorder: MeetingRecorder

    @StateObject private var history: HistoryModel
    @StateObject private var dictionary = DictionaryModel()
    @StateObject private var llm = LLMModel()
    @StateObject private var models: ModelsModel

    init(
        navigation: MainNavigation,
        clipStore: ClipStore?,
        transcriber: WhisperKitTranscriber,
        meetingStore: MeetingStore,
        meetingRecorder: MeetingRecorder
    ) {
        self.navigation = navigation
        self.clipStore = clipStore
        self.transcriber = transcriber
        self.meetingStore = meetingStore
        self.meetingRecorder = meetingRecorder
        _history = StateObject(wrappedValue: HistoryModel(store: clipStore))
        _models = StateObject(wrappedValue: ModelsModel(transcriber: transcriber))
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                brandMark
                List(MainSection.allCases, selection: $navigation.section) { item in
                    Label(item.rawValue, systemImage: item.icon)
                        .tag(item)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                onDeviceBadge
            }
            .background(
                LinearGradient(
                    colors: [MurmurTheme.accent.opacity(0.08), MurmurTheme.accent2.opacity(0.03)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .navigationSplitViewColumnWidth(min: 188, ideal: 204, max: 240)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MurmurBackground())
        }
        .tint(MurmurTheme.accent)
        .frame(minWidth: 860, minHeight: 580)
        .onChange(of: navigation.section) { _, newValue in
            if newValue == .history { history.reload() }
        }
        .onAppear { history.reload() }
    }

    private var brandMark: some View {
        HStack(spacing: 9) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(MurmurTheme.brandGradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: MurmurTheme.accent.opacity(0.4), radius: 5, y: 2)
            Text("Murmur")
                .font(.system(.title3, design: .rounded).weight(.bold))
            Spacer()
        }
        .padding(.horizontal, 14)
        // Clears the (transparent) titlebar's traffic lights.
        .padding(.top, 38)
        .padding(.bottom, 10)
    }

    /// Sidebar footer: the promise that defines the product.
    private var onDeviceBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MurmurTheme.accent)
            Text("100% on-device")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule().fill(MurmurTheme.accent.opacity(0.10))
        )
        .overlay(
            Capsule().strokeBorder(MurmurTheme.accent.opacity(0.25), lineWidth: 0.75)
        )
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.section {
        case .history:
            HistoryView(model: history)
        case .meetings:
            MeetingsView(store: meetingStore, recorder: meetingRecorder)
        case .stats:
            StatsView(store: clipStore)
        case .dictionary:
            DictionaryPage(model: dictionary)
        case .styles:
            StylesView(llm: llm)
        case .privacy:
            PrivacyView()
        case .settings:
            SettingsPage(models: models, llm: llm, clipStore: clipStore)
        }
    }
}

// MARK: - History

/// Bundle ID stamped on saved dictation transcripts (vs. copied clips).
let murmurBundleID = Bundle.main.bundleIdentifier ?? "com.murmur.mac"

@MainActor
final class HistoryModel: ObservableObject {
    @Published var items: [ClipItem] = []
    @Published var search = "" { didSet { reload() } }
    @Published var filter: Filter = .all { didSet { reload() } }

    let store: ClipStore?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case dictations = "Dictations"
        case copied = "Copied"
        var id: String { rawValue }
    }

    init(store: ClipStore?) {
        self.store = store
        // Refresh live as dictations/copies land, so History updates without
        // switching tabs.
        NotificationCenter.default.addObserver(
            forName: .murmurClipsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        guard let store else { items = []; return }
        let query = search.isEmpty ? nil : search
        let all = (try? store.items(matching: query, limit: 500)) ?? []
        items = all.filter { item in
            switch filter {
            case .all: return true
            case .dictations: return item.sourceBundleID == murmurBundleID
            case .copied: return item.sourceBundleID != murmurBundleID
            }
        }
    }

    func copy(_ item: ClipItem) {
        guard let text = item.textContent else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func togglePin(_ item: ClipItem) {
        guard let id = item.id else { return }
        try? store?.togglePin(id: id)
        reload()
    }

    func delete(_ item: ClipItem) {
        guard let id = item.id else { return }
        try? store?.delete(id: id)
        reload()
    }
}

struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    @State private var copiedID: Int64?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(icon: "clock.arrow.circlepath", title: "History", subtitle: "Every dictation and copy, searchable.")
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 14)
            HStack {
                Picker("", selection: $model.filter) {
                    ForEach(HistoryModel.Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                Spacer()
                TextField("Search", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            Divider()

            if model.items.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(model.items) { item in
                        HistoryRow(
                            item: item,
                            justCopied: copiedID == item.id,
                            onCopy: {
                                model.copy(item)
                                copiedID = item.id
                                Task {
                                    try? await Task.sleep(for: .seconds(1.4))
                                    if copiedID == item.id { copiedID = nil }
                                }
                            },
                            onPin: { model.togglePin(item) },
                            onDelete: { model.delete(item) }
                        )
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("History")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
            Text(model.search.isEmpty ? "No history yet" : "No matches")
                .font(.headline)
            Text("Hold right ⌘ and speak — your transcripts show up here.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HistoryRow: View {
    let item: ClipItem
    let justCopied: Bool
    let onCopy: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void

    private var isDictation: Bool { item.sourceBundleID == murmurBundleID }

    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isDictation ? "waveform" : "doc.on.clipboard")
                .foregroundStyle(isDictation ? AnyShapeStyle(MurmurTheme.accent) : AnyShapeStyle(.secondary))
                .frame(width: 18)
            // The row itself is the copy gesture — click anywhere on the
            // content to copy, no need to aim for the small button.
            Button(action: onCopy) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.textContent ?? "(non-text item)")
                        .lineLimit(3)
                    HStack(spacing: 8) {
                        if item.isPinned {
                            Image(systemName: "pin.fill").foregroundStyle(.orange)
                        }
                        Text(isDictation ? "Dictation" : "Copied")
                        Text("·")
                        Text("\(wordCount(item.textContent)) words")
                        Text("·")
                        Text(item.createdAt, format: .relative(presentation: .named))
                        if justCopied {
                            Label("Copied", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .transition(.opacity)
                        } else if hovering {
                            Text("Click to copy")
                                .foregroundStyle(.tertiary)
                                .transition(.opacity)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to copy")
            Spacer()
            HStack(spacing: 2) {
                Button(action: onPin) {
                    Image(systemName: item.isPinned ? "pin.slash" : "pin")
                }
                .help(item.isPinned ? "Unpin" : "Pin")
                Button(action: onDelete) {
                    Image(systemName: "trash")
                }
                .help("Delete")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .onHover { hovering = $0 }
        .animation(.easeInOut(duration: 0.12), value: hovering)
        .animation(.easeInOut(duration: 0.12), value: justCopied)
    }
}

private func wordCount(_ text: String?) -> Int {
    guard let text else { return 0 }
    return text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
}

// MARK: - Stats

struct StatsView: View {
    let store: ClipStore?
    @State private var stats = Stats()

    struct Stats {
        var dictations = 0
        var wordsDictated = 0
        var clips = 0
        var pinned = 0
        var thisWeek = 0
        var avgWords = 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(icon: "chart.bar.fill", title: "Stats", subtitle: "Your dictation at a glance.")

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 16)], spacing: 16) {
                    StatCard(title: "Dictations", value: "\(stats.dictations)", icon: "waveform", tint: MurmurTheme.accent)
                    StatCard(title: "Words dictated", value: "\(stats.wordsDictated)", icon: "text.word.spacing", tint: .blue)
                    StatCard(title: "Avg words / dictation", value: "\(stats.avgWords)", icon: "chart.bar", tint: .teal)
                    StatCard(title: "Dictations this week", value: "\(stats.thisWeek)", icon: "calendar", tint: .green)
                    StatCard(title: "Clips captured", value: "\(stats.clips)", icon: "doc.on.clipboard", tint: .mint)
                    StatCard(title: "Pinned", value: "\(stats.pinned)", icon: "pin.fill", tint: .orange)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Stats")
        .onAppear(perform: compute)
        .onReceive(NotificationCenter.default.publisher(for: .murmurClipsChanged)) { _ in
            compute()
        }
    }

    private func compute() {
        guard let store else { return }
        let all = (try? store.items(limit: 5000)) ?? []
        var s = Stats()
        s.clips = all.count
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        for item in all {
            if item.isPinned { s.pinned += 1 }
            if item.sourceBundleID == murmurBundleID {
                s.dictations += 1
                s.wordsDictated += wordCount(item.textContent)
                if item.createdAt >= weekAgo { s.thisWeek += 1 }
            }
        }
        s.avgWords = s.dictations > 0 ? s.wordsDictated / s.dictations : 0
        stats = s
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: tint.opacity(0.35), radius: 6, y: 2)
            Text(value)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .leading)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.background.secondary)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        )
    }
}

// MARK: - Dictionary page

struct DictionaryPage: View {
    @ObservedObject var model: DictionaryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(icon: "character.book.closed", title: "Dictionary", subtitle: "Fix names, jargon, and casing on every transcript.")
                .padding(24)
            DictionaryEditorView(model: model)
        }
        .navigationTitle("Dictionary")
    }
}

// MARK: - Styles

struct StylesView: View {
    @ObservedObject var llm: LLMModel
    @State private var defaultMode: FormattingMode = SettingsStore.shared.get(.modePolicy).defaultMode
    /// Bundle IDs shown in the per-app list (overrides + recently dictated +
    /// manually added).
    @State private var apps: [String] = []
    @State private var refreshToken = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(icon: "sparkles", title: "Styles", subtitle: "How AI cleanup shapes your words.")
                .padding(.horizontal, 24)
                .padding(.top, 24)
        Form {
            Section("Default style") {
                Picker("Style for new apps:", selection: $defaultMode) {
                    ForEach(FormattingMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .onChange(of: defaultMode) { _, newValue in
                    var policy = SettingsStore.shared.get(.modePolicy)
                    policy.set(newValue, for: nil)
                    SettingsStore.shared.set(.modePolicy, to: policy)
                }
                Text(styleBlurb(defaultMode))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if apps.isEmpty {
                    Text("Dictate into an app and it shows up here, or add one below — then pick its style. Apps left on “Default” use the style above.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(apps, id: \.self) { bundle in
                    appRow(bundle)
                }
                Menu {
                    ForEach(addableApps(), id: \.self) { bundle in
                        Button {
                            if !apps.contains(bundle) { apps.append(bundle) }
                        } label: {
                            Text(appName(bundle))
                        }
                    }
                } label: {
                    Label("Add an app…", systemImage: "plus")
                }
            } header: {
                Text("Per-app styles")
            } footer: {
                Text("Each app remembers its own style. You can also set the current app's style from the menu bar → Mode.")
                    .font(.caption)
            }

            LLMSettingsSection(model: llm)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .id(refreshToken)
        }
        .navigationTitle("Styles")
        .onAppear(perform: load)
    }

    private func appRow(_ bundle: String) -> some View {
        HStack(spacing: 10) {
            if let icon = appIcon(bundle) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "app.dashed").frame(width: 20)
            }
            Text(appName(bundle))
            Spacer()
            Picker("", selection: styleBinding(for: bundle)) {
                Text("Default").tag(FormattingMode?.none)
                ForEach(FormattingMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(FormattingMode?.some(mode))
                }
            }
            .labelsHidden()
            .frame(width: 130)
        }
    }

    private func styleBinding(for bundle: String) -> Binding<FormattingMode?> {
        Binding(
            get: { SettingsStore.shared.get(.modePolicy).perApp[bundle] },
            set: { newValue in
                var policy = SettingsStore.shared.get(.modePolicy)
                if let mode = newValue {
                    policy.perApp[bundle] = mode
                } else {
                    policy.perApp.removeValue(forKey: bundle)
                }
                SettingsStore.shared.set(.modePolicy, to: policy)
            }
        )
    }

    private func load() {
        let policy = SettingsStore.shared.get(.modePolicy)
        defaultMode = policy.defaultMode
        let me = Bundle.main.bundleIdentifier
        let overrides = policy.perApp.keys.sorted { appName($0) < appName($1) }
        let recents = SettingsStore.shared.get(.recentDictationApps)
            .split(separator: ",").map(String.init)
        var ordered: [String] = []
        for bundle in overrides + recents where bundle != me && !ordered.contains(bundle) {
            ordered.append(bundle)
        }
        apps = ordered
        llm.refresh()
        refreshToken += 1
    }

    /// Running regular apps not already listed.
    private func addableApps() -> [String] {
        let me = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.bundleIdentifier }
            .filter { $0 != me && !apps.contains($0) }
            .reduce(into: [String]()) { acc, b in if !acc.contains(b) { acc.append(b) } }
            .sorted { appName($0) < appName($1) }
    }

    private func appName(_ bundle: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
        }
        return bundle
    }

    private func appIcon(_ bundle: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func styleBlurb(_ mode: FormattingMode) -> String {
        switch mode {
        case .raw: "Inserts the rule-cleaned transcript exactly — no AI rewrite."
        case .prose: "Cleans fillers and false starts into flowing sentences."
        case .bullets: "Turns spoken thoughts into a tidy bulleted list."
        case .email: "Formats dictation as a polite, structured email."
        }
    }
}

// MARK: - Settings page

struct SettingsPage: View {
    @ObservedObject var models: ModelsModel
    @ObservedObject var llm: LLMModel
    let clipStore: ClipStore?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(icon: "gearshape", title: "Settings", subtitle: "Microphone, models, hotkeys, and clipboard.")
                .padding(.horizontal, 24)
                .padding(.top, 24)
            TabView {
                GeneralSettingsView(models: models, llm: llm)
                    .tabItem { Label("General", systemImage: "gearshape") }
                ClipboardSettingsView(store: clipStore)
                    .tabItem { Label("Clipboard", systemImage: "doc.on.clipboard") }
            }
            .padding(.top, 8)
        }
        .navigationTitle("Settings")
        .onAppear { models.refresh() }
    }
}
