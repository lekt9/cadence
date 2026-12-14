import Foundation
import AppKit
import AVFoundation
import Combine

@MainActor
final class AppState: ObservableObject {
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
    @Published var soundFeedbackEnabled: Bool {
        didSet { UserDefaults.standard.set(soundFeedbackEnabled, forKey: "cadence.soundFeedback") }
    }

    @Published var phase: DictationPhase = .idle
    @Published var overlayState: OverlayState = .hidden
    @Published var waveformLevels: [Float] = Array(repeating: 0.14, count: 24)
    @Published var daemonConnected: Bool = false
    @Published var health: HealthResponse?
    @Published var inputDevices: [AudioInputDevice] = []
    @Published var hasMicPermission: Bool = AudioRecorder.isMicrophoneAuthorized
    @Published var hasAccessibilityPermission: Bool = TextInserter.isAccessibilityTrusted(prompt: false)
    @Published var hotkeyActive: Bool = false
    @Published var wakeRecoveryCount: Int = 0

    @Published var history: [HistoryItem] = []
    @Published var dictionary: [DictionaryEntry] = []
    @Published var snippets: [SnippetEntry] = []
    @Published var lastTranscript: String = ""
    @Published var playingHistoryID: String? = nil

    var isRecording: Bool { phase == .recording }
    var isProcessing: Bool { phase == .processing || phase == .inserting }

    let daemonClient = DaemonClient()
    let recorder = AudioRecorder()
    let hotkeyManager = HotkeyManager()

    private var activeContext: ActiveAppContext?
    private var healthTimer: Timer?
    private var overlayDismissTask: Task<Void, Never>?
    private var audioPlayer: AVAudioPlayer?
    private var workspaceObservers: [NSObjectProtocol] = []

    var onOverlayStateChanged: ((OverlayState) -> Void)?
    var onStatusIconChanged: (() -> Void)?

    init() {
        let d = UserDefaults.standard
        self.pipelineMode = PipelineMode(rawValue: d.string(forKey: "cadence.pipelineMode") ?? "") ?? .smartPolish
        self.hotkeyPreset = HotkeyPreset(rawValue: d.string(forKey: "cadence.hotkeyPreset") ?? "") ?? .rightOption
        self.insertionStrategy = InsertionStrategy(rawValue: d.string(forKey: "cadence.insertionStrategy") ?? "") ?? .smartAXFirst
        self.selectedMicUID = d.string(forKey: "cadence.selectedMicUID") ?? "system_default"
        self.selectedLanguage = d.string(forKey: "cadence.selectedLanguage") ?? "en"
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
        recorder.onConfigurationChanged = { [weak self] in
            Task { @MainActor in
                self?.handleAudioRouteChange()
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

    func transition(to next: DictationPhase) -> Bool {
        guard phase.canTransition(to: next) else { return false }
        phase = next
        return true
    }

    func bootstrap() {
        refreshPermissionsAndDevices()
        hotkeyActive = hotkeyManager.start()
        registerLifecycleObservers()

        Task {
            let ready = await daemonClient.ensureDaemonRunning()
            self.daemonConnected = ready
            if ready { await refreshAllData() }
        }

        healthTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollHealthAndPermissions()
            }
        }
    }

    func shutdown() {
        healthTimer?.invalidate()
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        hotkeyManager.stop()
        recorder.resetAfterWakeOrRouteChange()
        daemonClient.stopManagedDaemon()
    }

    private func registerLifecycleObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let willSleep = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemWillSleep()
            }
        }
        let didWake = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemDidWake()
            }
        }
        workspaceObservers = [willSleep, didWake]
    }

    /// Cleanly abort half-open recording before macOS sleep so CoreAudio and state machine never wedge.
    func handleSystemWillSleep() {
        if phase == .recording {
            cancelDictation()
        } else if phase != .idle {
            phase = .idle
            updateOverlay(.hidden)
        }
        recorder.resetAfterWakeOrRouteChange()
        hotkeyManager.syncRecordingStopped()
    }

    /// Re-arm stale CGEventTap, re-scan CoreAudio devices, and verify local MLX daemon after macOS wake.
    func handleSystemDidWake() {
        recorder.resetAfterWakeOrRouteChange()
        inputDevices = AudioRecorder.listInputDevices()
        hasMicPermission = AudioRecorder.isMicrophoneAuthorized
        hasAccessibilityPermission = TextInserter.isAccessibilityTrusted(prompt: false)
        hotkeyActive = hotkeyManager.restart()
        wakeRecoveryCount += 1
        onStatusIconChanged?()
        Task {
            let ready = await daemonClient.ensureDaemonRunning()
            self.daemonConnected = ready
            if ready {
                await pollHealthAndPermissions()
            }
        }
    }

    func handleAudioRouteChange() {
        inputDevices = AudioRecorder.listInputDevices()
        if phase == .recording {
            cancelDictation()
            showTransientNotice("Audio device changed — ready to dictate again", isError: false)
        } else {
            recorder.resetAfterWakeOrRouteChange()
        }
    }

    func refreshPermissionsAndDevices() {
        hasMicPermission = AudioRecorder.isMicrophoneAuthorized
        hasAccessibilityPermission = TextInserter.isAccessibilityTrusted(prompt: false)
        inputDevices = AudioRecorder.listInputDevices()
        if hasAccessibilityPermission && !hotkeyActive {
            hotkeyActive = hotkeyManager.start()
        }
    }

    func requestMicrophoneAccess() {
        let status = AudioRecorder.microphoneAuthorizationStatus
        switch status {
        case .authorized:
            hasMicPermission = true
        case .notDetermined:
            // Activate briefly so macOS TCC actually presents the Microphone dialog above other windows
            NSApp.activate(ignoringOtherApps: true)
            AudioRecorder.requestMicrophonePermission { [weak self] granted in
                Task { @MainActor in
                    self?.hasMicPermission = granted
                    self?.onStatusIconChanged?()
                    if !granted {
                        self?.openMicrophonePrivacySettings()
                    }
                }
            }
        case .denied, .restricted:
            hasMicPermission = false
            openMicrophonePrivacySettings()
        @unknown default:
            openMicrophonePrivacySettings()
        }
    }

    func requestAccessibilityAccess() {
        NSApp.activate(ignoringOtherApps: true)
        let trusted = TextInserter.isAccessibilityTrusted(prompt: true)
        hasAccessibilityPermission = trusted
        if !trusted {
            openAccessibilityPrivacySettings()
        }
        onStatusIconChanged?()
    }

    func openMicrophonePrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilityPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func pollHealthAndPermissions() async {
        hasMicPermission = AudioRecorder.isMicrophoneAuthorized
        hasAccessibilityPermission = TextInserter.isAccessibilityTrusted(prompt: false)
        if hasAccessibilityPermission && !hotkeyActive {
            hotkeyActive = hotkeyManager.start()
        }
        do {
            let h = try await daemonClient.health()
            self.health = h
            let wasDown = !self.daemonConnected
            self.daemonConnected = true
            if wasDown { await refreshAllData() }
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

            let (healthRes, histRes, dictRes, snipRes) = try await (h, hist, dict, snips)
            self.health = healthRes
            self.daemonConnected = true
            self.history = histRes.items
            self.dictionary = dictRes
            self.snippets = snipRes
            if let first = histRes.items.first(where: { !$0.final_text.isEmpty }) {
                self.lastTranscript = first.final_text
            }
        } catch {
            self.daemonConnected = false
        }
        onStatusIconChanged?()
    }

    func toggleManualDictation() {
        if isRecording {
            stopAndTranscribe()
        } else {
            startDictation(handsFree: true, editSelectedMode: false)
        }
    }

    func startDictation(handsFree: Bool, editSelectedMode: Bool) {
        guard phase == .idle else { return }
        guard AudioRecorder.isMicrophoneAuthorized else {
            requestMicrophoneAccess()
            showTransientNotice("Allow Microphone access in System Settings", isError: true)
            hotkeyManager.syncRecordingStopped()
            return
        }

        let ctx = ContextDetector.captureActiveContext(includeSelectedText: editSelectedMode)
        self.activeContext = ctx

        do {
            _ = try recorder.startRecording(preferredDeviceUID: selectedMicUID)
            _ = transition(to: .recording)
            if soundFeedbackEnabled { NSSound(named: "Tink")?.play() }
            updateOverlay(.listening)
            onStatusIconChanged?()
        } catch {
            hotkeyManager.syncRecordingStopped()
            showTransientNotice("Check your microphone selection", isError: true)
        }
    }

    func cancelDictation() {
        guard phase == .recording else { return }
        hotkeyManager.syncRecordingStopped()
        _ = transition(to: .idle)

        let ctx = activeContext ?? ContextDetector.captureActiveContext()
        if let rec = recorder.stopRecording() {
            if rec.duration >= 0.6 {
                Task {
                    await daemonClient.recordCancelled(audioPath: rec.url.path, duration: rec.duration, context: ctx)
                    await refreshAllData()
                }
            } else {
                try? FileManager.default.removeItem(at: rec.url)
            }
        }
        updateOverlay(.hidden)
        onStatusIconChanged?()
    }

    func stopAndTranscribe() {
        guard phase == .recording else { return }
        hotkeyManager.syncRecordingStopped()

        guard let rec = recorder.stopRecording() else {
            _ = transition(to: .idle)
            updateOverlay(.hidden)
            onStatusIconChanged?()
            return
        }

        let ctx = activeContext ?? ContextDetector.captureActiveContext()
        if rec.duration < 0.25 {
            try? FileManager.default.removeItem(at: rec.url)
            _ = transition(to: .idle)
            updateOverlay(.hidden)
            onStatusIconChanged?()
            return
        }

        if rec.peakRMS < 0.0025 {
            _ = transition(to: .idle)
            showTransientNotice("No speech detected", isError: false)
            Task {
                await daemonClient.recordCancelled(audioPath: rec.url.path, duration: rec.duration, context: ctx)
                await refreshAllData()
            }
            onStatusIconChanged?()
            return
        }

        if soundFeedbackEnabled { NSSound(named: "Pop")?.play() }
        _ = transition(to: .processing)
        updateOverlay(.processing)
        onStatusIconChanged?()

        let currentMode = pipelineMode
        let currentLang = selectedLanguage
        let currentStrategy = insertionStrategy

        Task {
            do {
                let res = try await daemonClient.transcribe(
                    audioPath: rec.url.path,
                    mode: currentMode,
                    context: ctx,
                    language: currentLang,
                    asrModelRepo: nil
                )

                let output = res.final_text.trimmingCharacters(in: .whitespacesAndNewlines)
                if output.isEmpty {
                    _ = transition(to: .idle)
                    updateOverlay(.hidden)
                    await refreshAllData()
                    return
                }

                self.lastTranscript = output
                _ = transition(to: .inserting)
                let insertRes = TextInserter.insert(text: output, targetContext: ctx, strategy: currentStrategy)

                if insertRes.succeeded {
                    _ = transition(to: .idle)
                    updateOverlay(.hidden)
                } else {
                    _ = transition(to: .savedFallback)
                    showTransientNotice("Saved — press ⌘V to paste", isError: false)
                    _ = transition(to: .idle)
                }
                await refreshAllData()
            } catch {
                _ = transition(to: .savedFallback)
                showTransientNotice("Saved to History — tap Retry", isError: true)
                _ = transition(to: .idle)
            }
            self.onStatusIconChanged?()
        }
    }

    func copyText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    func copyLastTranscript() {
        guard !lastTranscript.isEmpty else { return }
        copyText(lastTranscript)
        showTransientNotice("Copied last dictation", isError: false)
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
            _ = try? await daemonClient.reprocess(historyID: item.id, mode: mode, language: selectedLanguage)
            await refreshAllData()
        }
    }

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

    private func updateOverlay(_ state: OverlayState) {
        overlayDismissTask?.cancel()
        overlayState = state
        onOverlayStateChanged?(state)
    }

    private func showTransientNotice(_ message: String, isError: Bool) {
        updateOverlay(.notice(message: message, isError: isError))
        overlayDismissTask?.cancel()
        overlayDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((isError ? 3.2 : 2.2) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.overlayState = .hidden
            self?.onOverlayStateChanged?(.hidden)
        }
    }
}
