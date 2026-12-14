import SwiftUI

enum CadenceTab: String, CaseIterable, Identifiable {
    case history = "History"
    case dictionary = "Dictionary"
    case settings = "Settings"

    var id: String { rawValue }
}

struct CadenceWindowView: View {
    @ObservedObject var appState: AppState
    @State var selectedTab: CadenceTab

    init(appState: AppState, initialTab: CadenceTab = .settings) {
        self.appState = appState
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedTab) {
                ForEach(CadenceTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()
                .opacity(0.6)

            Group {
                switch selectedTab {
                case .history:
                    HistoryPaneView(appState: appState)
                case .dictionary:
                    DictionaryPaneView(appState: appState)
                case .settings:
                    SettingsPaneView(appState: appState)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .opacity(0.5)

            Text("Private on this Mac")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 10)
        }
        .frame(width: 540, height: 420)
        .background(Color(NSColor.windowBackgroundColor))
    }
}
