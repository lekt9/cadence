import SwiftUI

struct SettingsPaneView: View {
    @ObservedObject var appState: AppState

    private let languages: [(code: String, label: String)] = [
        ("auto", "Auto-Detect"),
        ("en", "English"),
        ("zh", "Chinese"),
        ("de", "German"),
        ("fr", "French"),
        ("es", "Spanish"),
        ("ja", "Japanese"),
        ("ko", "Korean")
    ]

    var body: some View {
        Form {
            if !appState.hasMicPermission || !appState.hasAccessibilityPermission {
                Section("Permissions") {
                    HStack {
                        Text("Microphone")
                        Spacer()
                        if appState.hasMicPermission {
                            Label("Allowed", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 12, weight: .medium))
                        } else {
                            Button(AudioRecorder.microphoneAuthorizationStatus == .denied ? "Open Settings" : "Allow") {
                                appState.requestMicrophoneAccess()
                            }
                            .controlSize(.small)
                        }
                    }

                    HStack {
                        Text("Accessibility (Global Shortcut & Paste)")
                        Spacer()
                        if appState.hasAccessibilityPermission {
                            Label("Allowed", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 12, weight: .medium))
                        } else {
                            Button("Allow") {
                                appState.requestAccessibilityAccess()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Picker("Dictation Shortcut", selection: $appState.hotkeyPreset) {
                ForEach(HotkeyPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }

            Picker("Microphone", selection: $appState.selectedMicUID) {
                Text("MacBook Pro Microphone").tag("system_default")
                ForEach(appState.inputDevices) { dev in
                    Text(dev.name).tag(dev.uid)
                }
            }

            Picker("Writing Style", selection: $appState.pipelineMode) {
                ForEach(PipelineMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            Picker("Language", selection: $appState.selectedLanguage) {
                ForEach(languages, id: \.code) { item in
                    Text(item.label).tag(item.code)
                }
            }

            Toggle("Sound Cues", isOn: $appState.soundFeedbackEnabled)
        }
        .formStyle(.grouped)
        .scrollDisabled(appState.hasMicPermission && appState.hasAccessibilityPermission)
    }
}
