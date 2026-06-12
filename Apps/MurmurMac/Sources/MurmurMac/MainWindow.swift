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

    /// Each section's own hue for its sidebar chip — muted, warm-leaning
    /// tones so the rail reads colorful without turning into candy.
    var hue: Color {
        switch self {
        case .history: Color(red: 0.36, green: 0.52, blue: 0.78)
        case .meetings: Color(red: 0.18, green: 0.58, blue: 0.47)
        case .stats: Color(red: 0.85, green: 0.55, blue: 0.25)
        case .dictionary: Color(red: 0.58, green: 0.45, blue: 0.78)
        case .styles: Color(red: 0.80, green: 0.42, blue: 0.55)
        case .privacy: Color(red: 0.30, green: 0.62, blue: 0.66)
        case .settings: Color(red: 0.52, green: 0.52, blue: 0.50)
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
                    Label {
                        Text(item.rawValue)
                    } icon: {
                        // Settings-style chip: white glyph on the section hue.
                        Image(systemName: item.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            // A tiny nod when its section is chosen.
                            .symbolEffect(.bounce, value: navigation.section == item)
                            .frame(width: 23, height: 23)
                            .background(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(item.hue)
                            )
                    }
                    .padding(.vertical, 2)
                    .tag(item)
                }
                .listStyle(.sidebar)
                .environment(\.defaultMinListRowHeight, 36)
                .scrollContentBackground(.hidden)
                onDeviceBadge
            }
            .background(MurmurTheme.canvas)
            .navigationSplitViewColumnWidth(min: 208, ideal: 248, max: 320)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MurmurBackground())
        }
        .tint(MurmurTheme.accent)
        .frame(minWidth: 920, minHeight: 600)
        .onChange(of: navigation.section) { _, newValue in
            if newValue == .history { history.reload() }
        }
        .onAppear { history.reload() }
    }

    private var brandMark: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 33, height: 33)
                .background(MurmurTheme.accent, in: RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            Text("Murmur")
                .font(.system(size: 20, weight: .bold, design: .rounded))
            Spacer()
        }
        // 14, not 16: lines the mark up pixel-exact with the sidebar chips
        // (the list rows carry ~2pt of their own inset).
        .padding(.horizontal, 14)
        // Clears the (transparent) titlebar's traffic lights.
        .padding(.top, 42)
        .padding(.bottom, 16)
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
        // Leading-aligned on the same rail as the chips above it.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 14)
        .padding(.bottom, 16)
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
            PageHeader(icon: "clock.arrow.circlepath", title: "History", subtitle: "Every dictation and copy, searchable.", tint: MainSection.history.hue)
                .padding(.horizontal, MurmurLayout.pagePadding)
                .padding(.top, MurmurLayout.pagePadding)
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
            .padding(.horizontal, MurmurLayout.pagePadding)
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
                        .listRowSeparatorTint(MurmurTheme.hairline)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        // Same centered reading column as every other page.
        .frame(maxWidth: MurmurLayout.contentWidth + 2 * MurmurLayout.pagePadding)
        .frame(maxWidth: .infinity)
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
        .padding(.vertical, 6)
        .onHover { hovering = $0 }
        .animation(.easeInOut(duration: 0.12), value: hovering)
        .animation(.easeInOut(duration: 0.12), value: justCopied)
    }
}

private func wordCount(_ text: String?) -> Int {
    guard let text else { return 0 }
    return text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
}

/// Flat stat card: big rounded numeral, tracked ALL-CAPS label, one quiet
/// detail line.
private struct StatCard: View {
    let label: String
    let value: String
    var detail: String?

    var body: some View {
        MurmurCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(value)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                StatLabel(text: label)
                if let detail {
                    Divider().padding(.vertical, 3)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        }
    }
}

// MARK: - Stats

struct StatsView: View {
    let store: ClipStore?
    @State private var stats = Stats()
    @State private var equivalence = 0

    struct Stats {
        var dictations = 0
        var wordsDictated = 0
        var clips = 0
        var pinned = 0
        var thisWeek = 0
        var avgWords = 0
        /// Dictations per calendar day (start-of-day keyed).
        var perDay: [Date: Int] = [:]
        var streak = 0
        var longestStreak = 0
    }

    var body: some View {
        PageColumn {
                PageHeader(icon: "chart.bar.fill", title: "Stats", subtitle: "Your dictation at a glance — all of it stays on this Mac.", tint: MainSection.stats.hue)

                // Always exactly three columns — an adaptive grid wraps into
                // a lopsided 2+1 at in-between widths.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                    Button {
                        withAnimation(.snappy(duration: 0.3)) {
                            equivalence = (equivalence + 1) % 4
                        }
                    } label: {
                        StatCard(
                            label: "Total words dictated",
                            value: stats.wordsDictated.formatted(),
                            detail: equivalenceLine
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Click for another comparison")
                    StatCard(
                        label: "Dictations",
                        value: "\(stats.dictations)",
                        detail: "≈ \(stats.avgWords) words each"
                    )
                    StatCard(
                        label: "This week",
                        value: "\(stats.thisWeek)",
                        detail: "\(stats.clips) clips captured · \(stats.pinned) pinned"
                    )
                }

                MurmurCard {
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text("\(stats.streak)")
                                    .font(.system(size: 46, weight: .bold, design: .rounded))
                                    .foregroundStyle(
                                        // A week-long streak earns fire.
                                        stats.streak >= 7
                                            ? AnyShapeStyle(LinearGradient(
                                                colors: [.orange, .red],
                                                startPoint: .top, endPoint: .bottom
                                            ))
                                            : AnyShapeStyle(MurmurTheme.accent)
                                    )
                                    .contentTransition(.numericText())
                                if stats.streak >= 7 {
                                    Image(systemName: "flame.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(.orange)
                                }
                            }
                            StatLabel(text: stats.streak == 1 ? "Day streak" : "Day streak")
                            Text("Longest · \(stats.longestStreak) \(stats.longestStreak == 1 ? "day" : "days")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                        }
                        .frame(width: 104, alignment: .leading)
                        Divider()
                        VStack(alignment: .leading, spacing: 10) {
                            ActivityHeatmap(perDay: stats.perDay)
                            HStack(spacing: 5) {
                                StatLabel(text: "Less")
                                ForEach([0, 1, 2, 4], id: \.self) { level in
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(ActivityHeatmap.color(for: level))
                                        .frame(width: 9, height: 9)
                                }
                                StatLabel(text: "More")
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
        }
        .navigationTitle("Stats")
        .onAppear(perform: compute)
        .onReceive(NotificationCenter.default.publisher(for: .murmurClipsChanged)) { _ in
            compute()
        }
    }

    /// The fun, human equivalence under the word count — click to cycle.
    private var equivalenceLine: String {
        let words = stats.wordsDictated
        guard words > 0 else { return "Your words add up here." }
        switch equivalence {
        case 0:
            let essays = words / 650
            if essays == 0 { return "Part-way into a college essay!" }
            return essays == 1
                ? "You've spoken a college essay!"
                : "You've spoken \(essays) college essays!"
        case 1:
            return "≈ \(max(1, words / 47)) tweets' worth of words"
        case 2:
            return "≈ \(max(1, words / 300)) pages of a novel"
        default:
            // Speaking ~150 wpm vs typing ~40 wpm.
            let saved = max(1, Int(Double(words) / 40 - Double(words) / 150))
            return "≈ \(saved) min saved vs typing"
        }
    }

    private func compute() {
        guard let store else { return }
        let all = (try? store.items(limit: 5000)) ?? []
        var s = Stats()
        s.clips = all.count
        let calendar = Calendar.current
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        for item in all {
            if item.isPinned { s.pinned += 1 }
            if item.sourceBundleID == murmurBundleID {
                s.dictations += 1
                s.wordsDictated += wordCount(item.textContent)
                if item.createdAt >= weekAgo { s.thisWeek += 1 }
                s.perDay[calendar.startOfDay(for: item.createdAt), default: 0] += 1
            }
        }
        s.avgWords = s.dictations > 0 ? s.wordsDictated / s.dictations : 0

        // Current streak: consecutive days with a dictation, ending today or
        // yesterday (today shouldn't break the streak before you've spoken).
        let today = calendar.startOfDay(for: Date())
        var day = s.perDay[today] != nil
            ? today
            : calendar.date(byAdding: .day, value: -1, to: today)!
        while s.perDay[day] ?? 0 > 0 {
            s.streak += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        // Longest streak across history.
        var run = 0
        var longest = 0
        if let first = s.perDay.keys.min() {
            var cursor = first
            while cursor <= today {
                if s.perDay[cursor] ?? 0 > 0 {
                    run += 1
                    longest = max(longest, run)
                } else {
                    run = 0
                }
                cursor = calendar.date(byAdding: .day, value: 1, to: cursor)!
            }
        }
        s.longestStreak = longest
        // numericText transitions make the numerals roll to their values.
        withAnimation(.snappy(duration: 0.5)) { stats = s }
    }
}

/// GitHub-style activity grid: one column per calendar week (Mon–Sun rows),
/// fixed square cells, intensity = dictations that day. Days after today
/// render empty so the last column doesn't lie.
private struct ActivityHeatmap: View {
    let perDay: [Date: Int]
    /// One-time entrance: the field sweeps in left-to-right.
    @State private var appeared = false
    private static let weeks = 26
    private static let cell: CGFloat = 13
    private static let gap: CGFloat = 3.5

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        // Monday = row 0 … Sunday = row 6, like GitHub.
        let todayRow = (calendar.component(.weekday, from: today) + 5) % 7
        HStack(alignment: .top, spacing: 7) {
            VStack(spacing: Self.gap) {
                ForEach(0..<7, id: \.self) { row in
                    Text(["M", "", "W", "", "F", "", ""][row])
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 9, height: Self.cell)
                }
            }
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(0..<Self.weeks, id: \.self) { week in
                    VStack(spacing: Self.gap) {
                        ForEach(0..<7, id: \.self) { dayRow in
                            let daysAgo = (Self.weeks - 1 - week) * 7 + (todayRow - dayRow)
                            if daysAgo < 0 {
                                Color.clear.frame(width: Self.cell, height: Self.cell)
                            } else {
                                let day = calendar.date(byAdding: .day, value: -daysAgo, to: today)!
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Self.color(for: perDay[day] ?? 0))
                                    .overlay {
                                        // Today gets a quiet ring — the grid
                                        // has a "you are here".
                                        if daysAgo == 0 {
                                            RoundedRectangle(cornerRadius: 3)
                                                .strokeBorder(MurmurTheme.accent, lineWidth: 1.5)
                                        }
                                    }
                                    .frame(width: Self.cell, height: Self.cell)
                                    .help(dayHelp(day, count: perDay[day] ?? 0))
                                    .scaleEffect(appeared ? 1 : 0.3)
                                    .opacity(appeared ? 1 : 0)
                                    .animation(
                                        .spring(response: 0.3, dampingFraction: 0.7)
                                            .delay(Double(week) * 0.014),
                                        value: appeared
                                    )
                            }
                        }
                    }
                }
            }
        }
        .onAppear { appeared = true }
    }

    static func color(for count: Int) -> Color {
        switch count {
        // Empty days are faintly green, not gray — the field reads as ground
        // waiting to fill in, which keeps a sparse heatmap from looking dead.
        case 0: MurmurTheme.accentSoft.opacity(0.12)
        case 1: MurmurTheme.accentSoft.opacity(0.45)
        case 2...3: MurmurTheme.accentSoft
        default: MurmurTheme.accent
        }
    }

    private func dayHelp(_ day: Date, count: Int) -> String {
        let formatted = day.formatted(.dateTime.month().day())
        return count == 1 ? "\(formatted) — 1 dictation" : "\(formatted) — \(count) dictations"
    }
}

// MARK: - Dictionary page

struct DictionaryPage: View {
    @ObservedObject var model: DictionaryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(icon: "character.book.closed", title: "Dictionary", subtitle: "Fix names, jargon, and casing on every transcript.", tint: MainSection.dictionary.hue)
                .padding(MurmurLayout.pagePadding)
            DictionaryEditorView(model: model)
        }
        .frame(maxWidth: MurmurLayout.contentWidth + 2 * MurmurLayout.pagePadding)
        .frame(maxWidth: .infinity)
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
            PageHeader(icon: "sparkles", title: "Styles", subtitle: "How AI cleanup shapes your words.", tint: MainSection.styles.hue)
                .padding(.horizontal, MurmurLayout.pagePadding)
                .padding(.top, MurmurLayout.pagePadding)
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
        .frame(maxWidth: MurmurLayout.formWidth)
        .frame(maxWidth: .infinity)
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
            PageHeader(icon: "gearshape", title: "Settings", subtitle: "Microphone, models, hotkeys, and clipboard.", tint: MainSection.settings.hue)
                .padding(.horizontal, MurmurLayout.pagePadding)
                .padding(.top, MurmurLayout.pagePadding)
            TabView {
                GeneralSettingsView(models: models, llm: llm)
                    .tabItem { Label("General", systemImage: "gearshape") }
                ClipboardSettingsView(store: clipStore)
                    .tabItem { Label("Clipboard", systemImage: "doc.on.clipboard") }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: MurmurLayout.formWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle("Settings")
        .onAppear { models.refresh() }
    }
}
