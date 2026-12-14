import SwiftUI

struct HistoryPaneView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        if appState.history.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text("No Dictations Yet")
                    .font(.headline)
                Text(appState.hotkeyPreset.hint)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            List(appState.history) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(item.app_name.isEmpty ? "Desktop" : item.app_name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(Date(timeIntervalSince1970: item.created_at), style: .relative)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }

                    Text(item.final_text.isEmpty ? "Recording saved — tap Retry to recover." : item.final_text)
                        .font(.body)
                        .textSelection(.enabled)

                    HStack(spacing: 10) {
                        if !item.final_text.isEmpty {
                            Button("Copy") { appState.copyText(item.final_text) }
                                .controlSize(.small)
                        }
                        if !item.audio_path.isEmpty {
                            Button(appState.playingHistoryID == item.id ? "Stop" : "Play") {
                                appState.togglePlayAudio(for: item)
                            }
                            .controlSize(.small)
                        }
                        Button("Retry") {
                            appState.reprocessHistoryItem(item, mode: appState.pipelineMode)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset)
        }
    }
}
