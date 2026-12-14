import SwiftUI

struct DictionaryPaneView: View {
    @ObservedObject var appState: AppState
    @State private var spokenTerm: String = ""
    @State private var replacementTerm: String = ""
    @State private var snippetTrigger: String = ""
    @State private var snippetExpansion: String = ""

    var body: some View {
        Form {
            Section("Personal Words") {
                HStack(spacing: 8) {
                    TextField("When I say", text: $spokenTerm)
                        .textFieldStyle(.roundedBorder)
                    TextField("Write", text: $replacementTerm)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        guard !spokenTerm.isEmpty, !replacementTerm.isEmpty else { return }
                        appState.addDictionaryEntry(spoken: spokenTerm, replacement: replacementTerm)
                        spokenTerm = ""
                        replacementTerm = ""
                    }
                }
                ForEach(appState.dictionary) { entry in
                    HStack {
                        Text(entry.spoken).foregroundStyle(.secondary)
                        Text("→").foregroundStyle(.tertiary)
                        Text(entry.replacement)
                        Spacer()
                    }
                }
                .onDelete { offsets in
                    for idx in offsets {
                        appState.deleteDictionaryEntry(appState.dictionary[idx])
                    }
                }
            }

            Section("Spoken Shortcuts") {
                HStack(spacing: 8) {
                    TextField("Phrase", text: $snippetTrigger)
                        .textFieldStyle(.roundedBorder)
                    TextField("Expanded text", text: $snippetExpansion)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        guard !snippetTrigger.isEmpty, !snippetExpansion.isEmpty else { return }
                        appState.addSnippet(trigger: snippetTrigger, expansion: snippetExpansion)
                        snippetTrigger = ""
                        snippetExpansion = ""
                    }
                }
                ForEach(appState.snippets) { snip in
                    HStack {
                        Text(snip.trigger)
                        Text("→").foregroundStyle(.tertiary)
                        Text(snip.expansion).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                    }
                }
                .onDelete { offsets in
                    for idx in offsets {
                        appState.deleteSnippet(appState.snippets[idx])
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
