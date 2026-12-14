import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case history = "History"
    case profiles = "App Profiles"
    case vocabulary = "Dictionary & Snippets"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "waveform.badge.mic"
        case .history: return "clock.arrow.circlepath"
        case .profiles: return "app.badge.checkmark"
        case .vocabulary: return "text.book.closed"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var appState: AppState
    @State private var selectedTab: DashboardTab = .overview

    var body: some View {
        NavigationSplitView {
            List(DashboardTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(appState.daemonConnected ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(appState.daemonConnected ? "MLX Engine Ready" : "Starting MLX…")
                            .font(.caption.weight(.semibold))
                    }
                    Text("100% On-Device · Zero Cloud")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial)
            }
        } detail: {
            Group {
                switch selectedTab {
                case .overview:
                    OverviewTabView(appState: appState)
                case .history:
                    HistoryTabView(appState: appState)
                case .profiles:
                    ProfilesTabView(appState: appState)
                case .vocabulary:
                    VocabularyTabView(appState: appState)
                case .settings:
                    SettingsTabView(appState: appState)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, minHeight: 560)
    }
}

// MARK: - Overview Tab

private struct OverviewTabView: View {
    @ObservedObject var appState: AppState
    @State private var scratchpadText: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header & Privacy Shield
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Cadence")
                            .font(.largeTitle.bold())
                        Text("Native Apple Silicon MLX Desktop Voice Input")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(action: { appState.toggleManualDictation() }) {
                        Label(
                            appState.isRecording ? "Stop Dictation" : "Dictate Now",
                            systemImage: appState.isRecording ? "stop.fill" : "mic.fill"
                        )
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appState.isRecording ? .red : .accentColor)
                }

                // Zero-Cloud Privacy Banner
                HStack(spacing: 12) {
                    Image(systemName: "lock.shield.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Strict Local Privacy Guarantee")
                            .font(.headline)
                        Text("Zero audio uploaded, zero screenshots, zero keystroke logging, zero sign-in. Inference runs purely on \(appState.health?.mlx_device ?? "Apple Silicon GPU") via 127.0.0.1.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color.green.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.green.opacity(0.25)))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // Permissions Check
                if !appState.hasMicPermission || !appState.hasAccessibilityPermission {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Permissions Setup")
                            .font(.headline)
                        HStack(spacing: 12) {
                            PermissionCard(
                                title: "Microphone",
                                granted: appState.hasMicPermission,
                                detail: "Required to capture local 16kHz speech via CoreAudio.",
                                actionLabel: "Grant Access",
                                action: { appState.requestMicrophoneAccess() }
                            )
                            PermissionCard(
                                title: "Accessibility",
                                granted: appState.hasAccessibilityPermission,
                                detail: "Required for global hotkey & inserting text into active apps.",
                                actionLabel: "Open Settings",
                                action: { appState.requestAccessibilityAccess() }
                            )
                        }
                    }
                }

                // Stats Row
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    MetricCard(title: "Words Dictated", value: "\(appState.stats.total_words)", subtitle: "\(appState.stats.total_dictations) sessions")
                    MetricCard(title: "Avg Total Latency", value: "\(appState.stats.avg_total_ms) ms", subtitle: "ASR \(appState.stats.avg_asr_ms)ms · LLM \(appState.stats.avg_polish_ms)ms")
                    MetricCard(title: "Active Hotkey", value: appState.hotkeyPreset.label, subtitle: appState.hotkeyActive ? "Global tap active" : "Needs Accessibility")
                    MetricCard(title: "Pipeline Mode", value: appState.pipelineMode.shortLabel, subtitle: appState.selectedLanguage == "auto" ? "Auto-Detect (99 langs)" : "Pinned: \(appState.selectedLanguage)")
                }

                // MLX Engine Status Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Apple Silicon MLX Engine")
                            .font(.headline)
                        Spacer()
                        Button("Refresh") { Task { await appState.refreshAllData() } }
                            .controlSize(.small)
                        Button("Restart Engine") { appState.restartDaemon() }
                            .controlSize(.small)
                    }
                    HStack(spacing: 16) {
                        ModelStatusPill(
                            title: "Speech Recognition (ASR)",
                            model: appState.health?.asr.model ?? "mlx-community/whisper-large-v3-turbo",
                            loaded: appState.health?.asr.loaded ?? false
                        )
                        ModelStatusPill(
                            title: "Smart Polish (LLM)",
                            model: appState.health?.polish.model ?? "mlx-community/Qwen2.5-1.5B-Instruct-4bit",
                            loaded: appState.health?.polish.loaded ?? false
                        )
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // Built-in Live Dictation Scratchpad
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Live Test Scratchpad")
                            .font(.headline)
                        Spacer()
                        Text(appState.hotkeyPreset.hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    TextEditor(text: $scratchpadText)
                        .font(.body)
                        .frame(height: 110)
                        .padding(6)
                        .background(Color(NSColor.textBackgroundColor))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15)))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(24)
        }
    }
}

private struct PermissionCard: View {
    let title: String
    let granted: Bool
    let detail: String
    let actionLabel: String
    let action: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button(actionLabel, action: action)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct ModelStatusPill: View {
    let title: String
    let model: String
    let loaded: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(loaded ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold))
                Text(model).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            Text(loaded ? "Warm in GPU" : "Warming…")
                .font(.caption2)
                .foregroundStyle(loaded ? .green : .orange)
        }
        .padding(10)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - History & Zero-Loss Recovery Tab

private struct HistoryTabView: View {
    @ObservedObject var appState: AppState
    @State private var searchQuery: String = ""
    @State private var showRawDiff: Bool = false

    private var filteredItems: [HistoryItem] {
        guard !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return appState.history }
        let q = searchQuery.lowercased()
        return appState.history.filter {
            $0.final_text.lowercased().contains(q) ||
            $0.raw_text.lowercased().contains(q) ||
            $0.app_name.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Dictation History & Zero-Loss Recovery")
                    .font(.title2.bold())
                Spacer()
                Toggle("Show Raw ASR", isOn: $showRawDiff)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                TextField("Search transcripts or apps…", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }
            .padding(16)

            Divider()

            if filteredItems.isEmpty {
                ContentUnavailableView(
                    "No Dictations Yet",
                    systemImage: "waveform",
                    description: Text("Hold \(appState.hotkeyPreset.label) in any app and start speaking. Even cancelled recordings are saved here.")
                )
            } else {
                List(filteredItems) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(item.app_name.isEmpty ? "Desktop" : item.app_name)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14))
                                .clipShape(Capsule())

                            Text(item.profile_id.capitalized)
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            if item.status == "cancelled" {
                                Text("Cancelled · Recoverable")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            } else {
                                Text("\(item.total_ms)ms (ASR \(item.asr_ms)ms · Polish \(item.polish_ms)ms)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }

                            if !item.language.isEmpty {
                                Text(item.language.uppercased())
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }

                            Spacer()

                            Text(Date(timeIntervalSince1970: item.created_at), style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if !item.final_text.isEmpty {
                            Text(item.final_text)
                                .font(.body)
                                .textSelection(.enabled)
                        } else {
                            Text("Audio recording saved (\(String(format: "%.1fs", item.audio_duration_s))). Click Re-Transcribe to recover.")
                                .font(.callout.italic())
                                .foregroundStyle(.secondary)
                        }

                        if showRawDiff && !item.raw_text.isEmpty && item.raw_text != item.final_text {
                            Text("Raw ASR: \(item.raw_text)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(6)
                                .background(Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }

                        HStack(spacing: 10) {
                            if !item.audio_path.isEmpty {
                                Button(action: { appState.togglePlayAudio(for: item) }) {
                                    Label(
                                        appState.playingHistoryID == item.id ? "Stop" : "Play Audio",
                                        systemImage: appState.playingHistoryID == item.id ? "stop.circle" : "play.circle"
                                    )
                                }
                                .controlSize(.small)
                            }

                            if !item.final_text.isEmpty {
                                Button(action: { appState.copyText(item.final_text) }) {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                                .controlSize(.small)
                            }

                            Menu("Re-Process") {
                                Button("Smart Polish (MLX)") { appState.reprocessHistoryItem(item, mode: .smartPolish) }
                                Button("Verbatim Clean") { appState.reprocessHistoryItem(item, mode: .verbatimClean) }
                                Button("Raw Exact") { appState.reprocessHistoryItem(item, mode: .raw) }
                            }
                            .controlSize(.small)

                            Spacer()

                            Button(role: .destructive, action: { appState.deleteHistoryItem(item) }) {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

// MARK: - App Profiles (PowerModes) Tab

private struct ProfilesTabView: View {
    @ObservedObject var appState: AppState
    @State private var newBundleID: String = ""
    @State private var newProfileID: String = "chat"
    @State private var newCustomPrompt: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("App-Aware Profiles (PowerModes)")
                    .font(.title2.bold())
                Text("Cadence automatically adapts punctuation, tone, and structure based on the active macOS application's Bundle ID—purely locally, without taking screenshots.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                ForEach(appState.profiles) { profile in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(profile.name).font(.headline)
                            Spacer()
                            Text(profile.id.uppercased())
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        Text(profile.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if !profile.bundle_ids.isEmpty {
                            Text("Built-in apps: \(profile.bundle_ids.prefix(5).joined(separator: ", "))")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                Divider()

                Text("Custom Per-App Overrides")
                    .font(.headline)

                HStack(spacing: 8) {
                    TextField("Bundle ID (e.g. com.google.Chrome)", text: $newBundleID)
                        .textFieldStyle(.roundedBorder)
                    Picker("Profile", selection: $newProfileID) {
                        ForEach(appState.profiles) { p in
                            Text(p.name).tag(p.id)
                        }
                    }
                    .frame(width: 170)
                    TextField("Optional custom tone instruction", text: $newCustomPrompt)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") {
                        guard !newBundleID.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        appState.saveAppOverride(bundleID: newBundleID, profileID: newProfileID, customPrompt: newCustomPrompt)
                        newBundleID = ""
                        newCustomPrompt = ""
                    }
                    .buttonStyle(.borderedProminent)
                }

                ForEach(Array(appState.appOverrides.keys.sorted()), id: \.self) { bid in
                    if let ov = appState.appOverrides[bid] {
                        HStack {
                            Text(bid).font(.callout.monospaced())
                            Text("→ \(ov.profile_id)").font(.caption.weight(.semibold))
                            if !ov.custom_prompt.isEmpty {
                                Text("(\(ov.custom_prompt))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remove", role: .destructive) {
                                appState.removeAppOverride(bundleID: bid)
                            }
                            .controlSize(.small)
                        }
                        .padding(8)
                        .background(Color.primary.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Dictionary & Snippets Tab

private struct VocabularyTabView: View {
    @ObservedObject var appState: AppState
    @State private var spokenTerm: String = ""
    @State private var replacementTerm: String = ""
    @State private var snippetTrigger: String = ""
    @State private var snippetExpansion: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // Personal Dictionary
                VStack(alignment: .leading, spacing: 10) {
                    Text("Personal Dictionary")
                        .font(.title2.bold())
                    Text("Terms are injected directly into MLX Whisper's initial_prompt for acoustic-time recognition AND enforced with exact casing after polish.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("Spoken phrase (e.g. swift ui)", text: $spokenTerm)
                            .textFieldStyle(.roundedBorder)
                        TextField("Exact output (e.g. SwiftUI)", text: $replacementTerm)
                            .textFieldStyle(.roundedBorder)
                        Button("Add Term") {
                            guard !spokenTerm.isEmpty, !replacementTerm.isEmpty else { return }
                            appState.addDictionaryEntry(spoken: spokenTerm, replacement: replacementTerm)
                            spokenTerm = ""
                            replacementTerm = ""
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    ForEach(appState.dictionary) { entry in
                        HStack {
                            Text(entry.spoken).foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                            Text(entry.replacement).fontWeight(.semibold)
                            Spacer()
                            Button(role: .destructive) {
                                appState.deleteDictionaryEntry(entry)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                Divider()

                // Voice Snippets
                VStack(alignment: .leading, spacing: 10) {
                    Text("Voice Snippets")
                        .font(.title2.bold())
                    Text("Say a short trigger phrase in any app to expand full links, signatures, or boilerplate instantly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("Trigger (e.g. insert calendly)", text: $snippetTrigger)
                            .textFieldStyle(.roundedBorder)
                        TextField("Expansion (e.g. https://cal.com/lewis)", text: $snippetExpansion)
                            .textFieldStyle(.roundedBorder)
                        Button("Add Snippet") {
                            guard !snippetTrigger.isEmpty, !snippetExpansion.isEmpty else { return }
                            appState.addSnippet(trigger: snippetTrigger, expansion: snippetExpansion)
                            snippetTrigger = ""
                            snippetExpansion = ""
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    ForEach(appState.snippets) { snip in
                        HStack {
                            Text(snip.trigger).fontWeight(.medium)
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                            Text(snip.expansion).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) {
                                appState.deleteSnippet(snip)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Settings Tab

private struct SettingsTabView: View {
    @ObservedObject var appState: AppState

    private let languages: [(code: String, label: String)] = [
        ("auto", "Auto-Detect (99 Languages · Never Auto-Translates)"),
        ("en", "English"),
        ("zh", "Chinese (Mandarin)"),
        ("de", "German"),
        ("fr", "French"),
        ("es", "Spanish"),
        ("pt", "Portuguese"),
        ("ja", "Japanese"),
        ("ko", "Korean")
    ]

    var body: some View {
        Form {
            Section("Global Shortcut") {
                Picker("Hotkey Preset", selection: $appState.hotkeyPreset) {
                    ForEach(HotkeyPreset.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                Text(appState.hotkeyPreset.hint + " · Hold Shift + Hotkey to voice-edit highlighted text.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Audio Input (CoreAudio HAL · Physical & Virtual Devices)") {
                HStack {
                    Picker("Microphone", selection: $appState.selectedMicUID) {
                        Text("System Default").tag("system_default")
                        ForEach(appState.inputDevices) { dev in
                            Text(dev.isVirtual ? "\(dev.name) [Virtual]" : dev.name).tag(dev.uid)
                        }
                    }
                    Button("Refresh") { appState.refreshPermissionsAndDevices() }
                }
                Text("Persisted by CoreAudio device UID across restarts. Supports physical, Bluetooth, and virtual inputs (BlackHole, Krisp, etc.).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Local MLX Pipeline") {
                Picker("Processing Mode", selection: $appState.pipelineMode) {
                    ForEach(PipelineMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                Text(appState.pipelineMode.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Speech Model (MLX)", selection: Binding(
                    get: { appState.selectedASRModelID },
                    set: { appState.switchASRModel(to: $0) }
                )) {
                    Text("Whisper Large v3 Turbo (1.6 GB · Highest Accuracy)").tag("accurate")
                    Text("Whisper Small (480 MB · Ultra-Fast)").tag("fast")
                }

                Picker("Language", selection: $appState.selectedLanguage) {
                    ForEach(languages, id: \.code) { item in
                        Text(item.label).tag(item.code)
                    }
                }
            }

            Section("Text Insertion & Clipboard Safety") {
                Picker("Insertion Strategy", selection: $appState.insertionStrategy) {
                    ForEach(InsertionStrategy.allCases) { strat in
                        Text(strat.label).tag(strat)
                    }
                }
                Text(appState.insertionStrategy.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Experience") {
                Toggle("Subtle Start/Stop Audio Cues", isOn: $appState.soundFeedbackEnabled)
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }
}
