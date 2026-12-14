import Foundation
import AppKit
import AVFoundation
import Combine

@MainActor
final class AppState: ObservableObject {
    // Persisted User Settings
    @Published var pipelineMode: PipelineMode {
        didSet { UserDefaults.standard.set(pipelineMode.rawValue, forKey: "cadence.pipelineMode") }
    }
    @Published var hotkeyPreset: HotkeyPreset {
        didSet {
            UserDefaults.standard.set(hotkeyPreset.rawValue, forKey: "cadence.hotkeyPreset")
            hotkeyManager.preset = hotkeyPreset
        }
    }
    @Published var insertionStrategy: InsertionStrategy {
        didSet { UserDefaults.standard.set(insertionStrategy.rawValue, forKey: "cadence.insertionStrategy") }
    }
    @Published var selectedMicUID: String {
        didSet { UserDefaults.standard.set(selectedMicUID, forKey: "cadence.selectedMicUID") }
    }
    @Published var selectedLanguage: String {
        didSet { UserDefaults.standard.set(selectedLanguage, forKey: "cadence.selectedLanguage") }
    }
    @Published var selectedASRModelID: String {
        didSet { UserDefaults.standard.set(selectedASRModelID, forKey: "cadence.selectedASRModelID") }
    }
    @Published var soundFeedbackEnabled: Bool {
        didSet { UserDefaults.standard.set(soundFeedbackEnabled, forKey: "cadence.soundFeedback") }
    }

    // Live Runtime State
    @Published var overlayState: OverlayState = .hidden
    @Published var waveformLevels: [Float] = Array(repeating: 0.06, count: 24)
    @Published var isRecording: Bool = false
    @Published var isProcessing: Bool = false

    @Published var daemonConnected: Bool = false
    @Published var health: HealthResponse?
    @Published var inputDevices: [AudioInputDevice] = []
    @Published var hasMicPermission: Bool = AudioRecorder.isMicrophoneAuthorized
    @Published var hasAccessibilityPermission: Bool = TextInserter.isAccessibilityTrusted(prompt: false)
    @Published var hotkeyActive: Bool = false

    @Published var history: [HistoryItem] = []
    @Published var dictionary: [DictionaryEntry] = []
    @Published var snippets: [SnippetEntry] = []
    @Published var profiles: [AppProfileDTO] = []
    @Published var appOverrides: [String: AppOverrideDTO] = [:]
    @Published var stats: StatsDTO = StatsDTO(
        total_dictations: 0, total_words: 0, total_audio_s: 0,
        avg_total_ms: 0, avg_asr_ms: 0, avg_polish_ms: 0
    )
    @Published var lastTranscript: String = ""
    @Published var playingHistoryID: String? = nil

    let daemonClient = DaemonClient()
    let recorder = AudioRecorder()
    let hotkeyManager = HotkeyManager()

    private var activeContext: ActiveAppContext?
    private var recordingStartDate: Date?
    private var isHandsFreeSession: Bool = false
    private var isEditSelectedSession: Bool = false
    private var recordingTimer: Timer?
    private var healthTimer: Timer?
    private var overlayDismissTask: Task<Void, Never>?
    private var audioPlayer: AVAudioPlayer?

    var onOverlayStateChanged: ((OverlayState) -> Void)?
    var onStatusIconChanged: (() -> Void)?

    init() {
        let d = UserDefaults.standard
        self.pipelineMode = PipelineMode(rawValue: d.string(forKey: "cadence.pipelineMode") ?? "") ?? .smartPolish
        self.hotkeyPreset = HotkeyPreset(rawValue: d.string(forKey: "cadence.hotkeyPreset") ?? "") ?? .rightOption
        self.insertionStrategy = InsertionStrategy(rawValue: d.string(forKey: "cadence.insertionStrategy") ?? "") ?? .smartAXFirst
        self.selectedMicUID = d.string(forKey: "cadence.selectedMicUID") ?? "system_default"
        self.selectedLanguage = d.string(forKey: "cadence.selectedLanguage") ?? "auto"
        self.selectedASRModelID = d.string(forKey: "cadence.selectedASRModelID") ?? "accurate"
        self.soundFeedbackEnabled = d.object(forKey: "cadence.soundFeedback") == nil ? true : d.bool(forKey: "cadence.soundFeedback")

        self.inputDevices = AudioRecorder.listInputDevices()
        setupCallbacks()
    }

    private func setupCallbacks() {
        recorder.onLevelUpdate = { [weak self] bars in
            Task { @MainActor in
                self?.waveformLevels = bars
            }
        }

        hotkeyManager.preset = hotkeyPreset
        hotkeyManager.onStartRecording = { [weak self] handsFree, editMode in
            Task { @MainActor in
                self?.startDictation(handsFree: handsFree, editSelectedMode: editMode)
            }
        }
        hotkeyManager.onStopRecording = { [weak self] in
            Task { @MainActor in
                self?.stopAndTranscribe()
            }
        }
        hotkeyManager.onCancelRecording = { [weak self] in
            Task { @MainActor in
                self?.cancelDictation()
            }
        }
    }

    func bootstrap() {
        refreshPermissionsAndDevices()
        attemptStartHotkeyTap()

        Task {
            let ready = await daemonClient.ensureDaemonRunning()
            self.daemonConnected = ready
            if ready {
                await refreshAllData()
            }
        }

        healthTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollHealthAndPermissions()
            }
        }
    }

    func shutdown() {
        healthTimer?.invalidate()
        recordingTimer?.invalidate()
        hotkeyManager.stop()
        daemonClient.stopManagedDaemon()
    }

    func refreshPermissionsAndDevices() {
        hasMicPermission = AudioRecorder.isMicrophoneAuthorized
        hasAccessibilityPermission = TextInserter.isAccessibilityTrusted(prompt: false)
        inputDevices = AudioRecorder.listInputDevices()
        if hasAccessibilityPermission && !hotkeyActive {
            attemptStartHotkeyTap()
        }
    }

    func requestMicrophoneAccess() {
        AudioRecorder.requestMicrophonePermission { [weak self] granted in
            Task { @MainActor in
                self?.hasMicPermission = granted
            }
        }
    }

    func requestAccessibilityAccess() {
        _ = TextInserter.isAccessibilityTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func attemptStartHotkeyTap() {
        hotkeyActive = hotkeyManager.start()
    }

    func pollHealthAndPermissions() async {
        let prevAX = hasAccessibilityPermission
        hasMicPermission = AudioRecorder.isMicrophoneAuthorized
        hasAccessibilityPermission = TextInserter.isAccessibilityTrusted(prompt: false)
        if hasAccessibilityPermission && (!hotkeyActive || !prevAX) {
            attemptStartHotkeyTap()
        }

        do {
            let h = try await daemonClient.health()
            self.health = h
            self.stats = h.stats
            let wasDisconnected = !self.daemonConnected
            self.daemonConnected = true
            if wasDisconnected {
                await refreshAllData()
            }
        } catch {
            self.daemonConnected = false
        }
        onStatusIconChanged?()
    }

    func refreshAllData() async {
        do {
            async let h = daemonClient.health()
            async let hist = daemonClient.getHistory()
            async let dict = daemonClient.getDictionary()
            async let snips = daemonClient.getSnippets()
            async let profs = daemonClient.getProfiles()

            let (healthRes, histRes, dictRes, snipRes, profRes) = try await (h, hist, dict, snips, profs)
            self.health = healthRes
            self.daemonConnected = true
            self.history = histRes.items
            self.stats = histRes.stats
            self.dictionary = dictRes
            self.snippets = snipRes
            self.profiles = profRes.profiles
            self.appOverrides = profRes.overrides
            if let first = histRes.items.first(where: { !$0.final_text.isEmpty }) {
                self.lastTranscript = first.final_text
            }
        } catch {
            self.daemonConnected = false
        }
        onStatusIconChanged?()
    }

    func restartDaemon() {
        daemonClient.stopManagedDaemon()
        daemonConnected = false
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            let ok = await daemonClient.ensureDaemonRunning()
            self.daemonConnected = ok
            if ok { await refreshAllData() }
        }
    }

    // MARK: - Core Dictation Flow

    func toggleManualDictation() {
        if isRecording {
            stopAndTranscribe()
        } else {
            startDictation(handsFree: true, editSelectedMode: false)
        }
    }

    func startDictation(handsFree: Bool, editSelectedMode: Bool) {
        guard !isRecording, !isProcessing else { return }

        guard AudioRecorder.isMicrophoneAuthorized else {
            requestMicrophoneAccess()
            showTransientNotice(title: "Microphone Access Needed", detail: "Grant Microphone access to start dictating.", isError: true)
            hotkeyManager.syncRecordingStopped()
            return
        }

        // Capture active application BEFORE showing pill (non-activating panel never steals focus anyway)
        let ctx = ContextDetector.captureActiveContext(includeSelectedText: editSelectedMode)
        self.activeContext = ctx
        self.isHandsFreeSession = handsFree
        self.isEditSelectedSession = editSelectedMode && (ctx.selectedText != nil)

        do {
            _ = try recorder.startRecording(preferredDeviceUID: selectedMicUID)
            self.isRecording = true
            self.recordingStartDate = Date()
            if soundFeedbackEnabled { NSSound(named: "Tink")?.play() }

            updateOverlay(.listening(
                duration: 0,
                handsFree: handsFree,
                appName: ctx.appName,
                profileLabel: ctx.inferredProfileLabel,
                modeLabel: pipelineMode.shortLabel,
                editMode: self.isEditSelectedSession
            ))

            recordingTimer?.invalidate()
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self = self, self.isRecording, let start = self.recordingStartDate, let c = self.activeContext else { return }
                    self.updateOverlay(.listening(
                        duration: Date().timeIntervalSince(start),
                        handsFree: self.isHandsFreeSession,
                        appName: c.appName,
                        profileLabel: c.inferredProfileLabel,
                        modeLabel: self.pipelineMode.shortLabel,
                        editMode: self.isEditSelectedSession
                    ))
                }
            }
            onStatusIconChanged?()
        } catch {
            hotkeyManager.syncRecordingStopped()
            showTransientNotice(title: "Audio Error", detail: error.localizedDescription, isError: true)
        }
    }

    func cancelDictation() {
        guard isRecording else { return }
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        hotkeyManager.syncRecordingStopped()

        let ctx = activeContext ?? ContextDetector.captureActiveContext()
        if let rec = recorder.stopRecording() {
            // Zero-loss guarantee: save cancelled audio to History so user can always recover & re-transcribe!
            if rec.duration >= 0.6 {
                Task {
                    await daemonClient.recordCancelled(audioPath: rec.url.path, duration: rec.duration, context: ctx)
                    await refreshAllData()
                }
                showTransientNotice(title: "Cancelled · Audio Saved", detail: "Recover anytime from Cadence History.", isError: false)
            } else {
                try? FileManager.default.removeItem(at: rec.url)
                updateOverlay(.hidden)
            }
        } else {
            updateOverlay(.hidden)
        }
        onStatusIconChanged?()
    }

    func stopAndTranscribe() {
        guard isRecording else { return }
        recordingTimer?.invalidate()
        recordingTimer = nil
        isRecording = false
        hotkeyManager.syncRecordingStopped()

        guard let rec = recorder.stopRecording() else {
            updateOverlay(.hidden)
            onStatusIconChanged?()
            return
        }

        let ctx = activeContext ?? ContextDetector.captureActiveContext()
        if rec.duration < 0.2 {
            try? FileManager.default.removeItem(at: rec.url)
            updateOverlay(.hidden)
            onStatusIconChanged?()
            return
        }

        if rec.peakRMS < 0.0025 {
            showTransientNotice(title: "No Audio Detected", detail: "Check your selected microphone input.", isError: true)
            Task {
                await daemonClient.recordCancelled(audioPath: rec.url.path, duration: rec.duration, context: ctx)
                await refreshAllData()
            }
            onStatusIconChanged?()
            return
        }

        if soundFeedbackEnabled { NSSound(named: "Pop")?.play() }
        isProcessing = true
        let stage = (pipelineMode == .smartPolish) ? "Transcribing & Polishing on MLX…" : "Transcribing on MLX…"
        updateOverlay(.processing(stage: stage, appName: ctx.appName, profileLabel: ctx.inferredProfileLabel))
        onStatusIconChanged?()

        let currentMode = pipelineMode
        let currentLang = selectedLanguage
        let currentStrategy = insertionStrategy
        let modelRepo = health?.asr.available.first(where: { $0.id == selectedASRModelID })?.repo

        Task {
            defer {
                self.isProcessing = false
                self.onStatusIconChanged?()
            }
            do {
                let res = try await daemonClient.transcribe(
                    audioPath: rec.url.path,
                    mode: currentMode,
                    context: ctx,
                    language: currentLang,
                    asrModelRepo: modelRepo
                )

                let output = res.final_text.trimmingCharacters(in: .whitespacesAndNewlines)
                if output.isEmpty {
                    showTransientNotice(title: "No Speech Recognized", detail: "Audio saved in History for replay.", isError: false)
                    await refreshAllData()
                    return
                }

                self.lastTranscript = output
                let insertRes = TextInserter.insert(text: output, targetContext: ctx, strategy: currentStrategy)

                let preview = output.count > 68 ? String(output.prefix(65)) + "…" : output
                updateOverlay(.done(preview: preview, totalMs: res.total_ms, method: insertRes.method))
                scheduleOverlayDismiss(after: 2.2)

                await refreshAllData()
            } catch {
                showTransientNotice(title: "MLX Engine Error", detail: error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - History Actions & Audio Replay

    func copyText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    func copyLastTranscript() {
        guard !lastTranscript.isEmpty else { return }
        copyText(lastTranscript)
        showTransientNotice(title: "Copied Last Dictation", detail: String(lastTranscript.prefix(60)), isError: false)
    }

    func togglePlayAudio(for item: HistoryItem) {
        if playingHistoryID == item.id {
            audioPlayer?.stop()
            playingHistoryID = nil
            return
        }
        guard !item.audio_path.isEmpty, FileManager.default.fileExists(atPath: item.audio_path) else { return }
        do {
            audioPlayer?.stop()
            let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: item.audio_path))
            player.play()
            audioPlayer = player
            playingHistoryID = item.id
            let duration = player.duration
            let playedID = item.id
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.15) { [weak self] in
                if self?.playingHistoryID == playedID {
                    self?.playingHistoryID = nil
                }
            }
        } catch {
            playingHistoryID = nil
        }
    }

    func reprocessHistoryItem(_ item: HistoryItem, mode: PipelineMode) {
        Task {
            do {
                _ = try await daemonClient.reprocess(historyID: item.id, mode: mode, language: selectedLanguage)
                await refreshAllData()
            } catch {
                showTransientNotice(title: "Reprocess Failed", detail: error.localizedDescription, isError: true)
            }
        }
    }

    func deleteHistoryItem(_ item: HistoryItem) {
        Task {
            try? await daemonClient.deleteHistory(id: item.id)
            await refreshAllData()
        }
    }

    // MARK: - Dictionary, Snippets, Overrides, Model Switching

    func addDictionaryEntry(spoken: String, replacement: String) {
        Task {
            _ = try? await daemonClient.addDictionary(spoken: spoken, replacement: replacement)
            await refreshAllData()
        }
    }

    func deleteDictionaryEntry(_ entry: DictionaryEntry) {
        Task {
            try? await daemonClient.deleteDictionary(id: entry.id)
            await refreshAllData()
        }
    }

    func addSnippet(trigger: String, expansion: String) {
        Task {
            _ = try? await daemonClient.addSnippet(trigger: trigger, expansion: expansion)
            await refreshAllData()
        }
    }

    func deleteSnippet(_ entry: SnippetEntry) {
        Task {
            try? await daemonClient.deleteSnippet(id: entry.id)
            await refreshAllData()
        }
    }

    func saveAppOverride(bundleID: String, profileID: String, customPrompt: String) {
        Task {
            try? await daemonClient.upsertOverride(bundleID: bundleID, profileID: profileID, customPrompt: customPrompt)
            await refreshAllData()
        }
    }

    func removeAppOverride(bundleID: String) {
        Task {
            try? await daemonClient.deleteOverride(bundleID: bundleID)
            await refreshAllData()
        }
    }

    func switchASRModel(to modelID: String) {
        selectedASRModelID = modelID
        Task {
            try? await daemonClient.switchASRModel(modelID: modelID)
            await refreshAllData()
        }
    }

    // MARK: - Overlay Helpers

    private func updateOverlay(_ state: OverlayState) {
        overlayDismissTask?.cancel()
        overlayState = state
        onOverlayStateChanged?(state)
    }

    private func showTransientNotice(title: String, detail: String, isError: Bool) {
        updateOverlay(.notice(title: title, detail: detail, isError: isError))
        scheduleOverlayDismiss(after: isError ? 3.4 : 2.2)
    }

    private func scheduleOverlayDismiss(after seconds: Double) {
        overlayDismissTask?.cancel()
        overlayDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.overlayState = .hidden
            self?.onOverlayStateChanged?(.hidden)
        }
    }
}
