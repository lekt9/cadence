import SwiftUI

struct SettingsPaneView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Form {
            if !appState.hasMicPermission || !appState.hasAccessibilityPermission {
                Section("Permissions") {
                    HStack {
                        Text(!appState.hasMicPermission ? "Microphone Access" : "Accessibility Access")
                        Spacer()
                        Button(!appState.hasMicPermission
                               ? (AudioRecorder.microphoneAuthorizationStatus == .denied ? "Open Settings" : "Allow")
                               : "Allow") {
                            if !appState.hasMicPermission {
                                appState.requestMicrophoneAccess()
                            } else {
                                appState.requestAccessibilityAccess()
                            }
                        }
                        .controlSize(.small)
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

            Toggle("Sound Cues", isOn: $appState.soundFeedbackEnabled)
        }
        .formStyle(.grouped)
        .scrollDisabled(appState.hasMicPermission && appState.hasAccessibilityPermission)
    }
}
