import MurmurCore
import SwiftUI

/// Editable personal dictionary backed by PersonalDictionaryStore (JSON in
/// Application Support). Saves on every change.
@MainActor
final class DictionaryModel: ObservableObject {
    @Published var entries: [DictionaryEntry]

    private let store: PersonalDictionaryStore

    init(store: PersonalDictionaryStore = PersonalDictionaryStore()) {
        self.store = store
        entries = store.load()
    }

    func save() {
        try? store.save(entries)
    }

    func add() {
        entries.append(DictionaryEntry(pattern: "", replacement: ""))
        save()
    }

    func remove(_ id: DictionaryEntry.ID) {
        entries.removeAll { $0.id == id }
        save()
    }
}

struct DictionaryEditorView: View {
    @ObservedObject var model: DictionaryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Replacements applied to every transcript — fix names, jargon, and casing the model gets wrong.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                HStack {
                    Text("Heard").frame(width: 160, alignment: .leading)
                    Text("Replace with").frame(width: 160, alignment: .leading)
                    Text("Regex").frame(width: 44)
                    Text("On").frame(width: 36)
                    Spacer()
                }
                .font(.caption.bold())
                .foregroundStyle(.secondary)

                ForEach($model.entries) { $entry in
                    HStack {
                        TextField("heard text", text: $entry.pattern)
                            .frame(width: 160)
                        TextField("replacement", text: $entry.replacement)
                            .frame(width: 160)
                        Toggle("", isOn: $entry.isRegex)
                            .labelsHidden()
                            .frame(width: 44)
                        Toggle("", isOn: $entry.isEnabled)
                            .labelsHidden()
                            .frame(width: 36)
                        Spacer()
                        Button(role: .destructive) {
                            model.remove(entry.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(minHeight: 220)
            .onChange(of: model.entries) { _, _ in
                model.save()
            }

            HStack {
                Button {
                    model.add()
                } label: {
                    Label("Add entry", systemImage: "plus")
                }
                Spacer()
                Text("Literal entries match whole words, any case. Regex entries support $1 captures.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}
