import SwiftUI
import AppKit

@main
struct CadenceMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = CadenceAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class CadenceAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var appState: AppState!
    private var overlayController: OverlayWindowController!
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        HarnessBuildFingerprint.emitBootLog()

        appState = AppState()
        overlayController = OverlayWindowController(appState: appState)

        appState.onOverlayStateChanged = { [weak self] state in
            self?.overlayController.update(state: state)
        }
        appState.onStatusIconChanged = { [weak self] in
            self?.updateStatusBarIcon()
            self?.rebuildMenu()
        }

        if let idx = CommandLine.arguments.firstIndex(of: "--capture-screenshots"),
           idx + 1 < CommandLine.arguments.count {
            let outDir = CommandLine.arguments[idx + 1]
            renderLiveScreenshots(to: outDir)
            NSApp.terminate(nil)
            return
        }

        if CommandLine.arguments.contains("--test-microphone") {
            runMicrophoneSelfTest()
            return
        }

        if CommandLine.arguments.contains("--test-lifecycle") {
            runLifecycleContinuitySelfTest()
            return
        }

        setupStatusItem()
        appState.bootstrap()

        let isBackground = CommandLine.arguments.contains("--background")
        if !isBackground && (CommandLine.arguments.contains("--open-window") || !appState.hasMicPermission) {
            openWindow()
            if AudioRecorder.microphoneAuthorizationStatus == .notDetermined {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.appState.requestMicrophoneAccess()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.shutdown()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusBarIcon()
        rebuildMenu()
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem?.button else { return }
        let symbolName: String
        if appState.isRecording {
            symbolName = "waveform.circle.fill"
        } else if appState.isProcessing {
            symbolName = "ellipsis.circle"
        } else {
            symbolName = "waveform"
        }
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Cadence")
        button.image?.isTemplate = !appState.isRecording
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        if !appState.hasMicPermission {
            let micItem = NSMenuItem(
                title: "Allow Microphone Access…",
                action: #selector(requestMicPermission),
                keyEquivalent: ""
            )
            micItem.target = self
            menu.addItem(micItem)
        }
        if !appState.hasAccessibilityPermission {
            let axItem = NSMenuItem(
                title: "Allow Accessibility Access…",
                action: #selector(requestAxPermission),
                keyEquivalent: ""
            )
            axItem.target = self
            menu.addItem(axItem)
        }
        if !appState.hasMicPermission || !appState.hasAccessibilityPermission {
            menu.addItem(.separator())
        }

        let dictateItem = NSMenuItem(
            title: appState.isRecording ? "Stop Dictation" : "Start Dictation",
            action: #selector(toggleDictation),
            keyEquivalent: "d"
        )
        dictateItem.target = self
        menu.addItem(dictateItem)

        let copyItem = NSMenuItem(
            title: "Copy Last Dictation",
            action: #selector(copyLastTranscript),
            keyEquivalent: "c"
        )
        copyItem.target = self
        copyItem.isEnabled = !appState.lastTranscript.isEmpty
        menu.addItem(copyItem)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open Cadence…", action: #selector(openWindow), keyEquivalent: ",")
        openItem.target = self
        menu.addItem(openItem)

        let quitItem = NSMenuItem(title: "Quit Cadence", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func toggleDictation() {
        appState.toggleManualDictation()
    }

    @objc private func requestMicPermission() {
        appState.requestMicrophoneAccess()
    }

    @objc private func requestAxPermission() {
        appState.requestAccessibilityAccess()
    }

    @objc private func copyLastTranscript() {
        appState.copyLastTranscript()
    }

    @objc func openWindow() {
        if let win = mainWindow {
            NSApp.setActivationPolicy(.regular)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: CadenceWindowView(appState: appState, initialTab: .settings))
        let win = NSWindow(contentViewController: hosting)
        win.title = "Cadence"
        win.setContentSize(NSSize(width: 540, height: 420))
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.titlebarAppearsTransparent = false
        win.center()
        win.delegate = self
        win.isReleasedWhenClosed = false
        mainWindow = win

        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Live Native View Screenshot Capture (Stage 5 UI Parity Proof)

    private func renderLiveScreenshots(to outDir: String) {
        let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        appState.hasMicPermission = true
        appState.hasAccessibilityPermission = true
        appState.waveformLevels = [0.22, 0.45, 0.36, 0.88, 0.68, 0.42, 0.25, 0.50, 0.30, 0.72, 0.55, 0.38, 0.28, 0.64, 0.48, 0.32, 0.78, 0.60, 0.40, 0.24, 0.52, 0.35, 0.26, 0.20]
        appState.history = [
            HistoryItem(
                id: "sample-1",
                created_at: Date().timeIntervalSince1970 - 45,
                app_bundle_id: "com.apple.Notes",
                app_name: "Notes",
                profile_id: "notes",
                mode: "smart_polish",
                model_asr: "local",
                model_polish: "local",
                language: "en",
                audio_path: "",
                audio_duration_s: 2.8,
                raw_text: "uh let's move the design review to Tuesday actually make that Thursday at 2 PM",
                final_text: "Let's move the design review to Thursday at 2 PM.",
                word_count: 10,
                asr_ms: 295,
                polish_ms: 240,
                total_ms: 535,
                status: "completed"
            ),
            HistoryItem(
                id: "sample-2",
                created_at: Date().timeIntervalSince1970 - 320,
                app_bundle_id: "com.tinyspeck.slackmacgap",
                app_name: "Slack",
                profile_id: "chat",
                mode: "smart_polish",
                model_asr: "local",
                model_polish: "local",
                language: "en",
                audio_path: "",
                audio_duration_s: 2.1,
                raw_text: "hey team shipping the updated build in ten minutes",
                final_text: "Hey team, shipping the updated build in 10 minutes.",
                word_count: 9,
                asr_ms: 280,
                polish_ms: 210,
                total_ms: 490,
                status: "completed"
            )
        ]

        saveWindowSnapshot(
            CadenceWindowView(appState: appState, initialTab: .settings),
            title: "Cadence",
            size: NSSize(width: 540, height: 420),
            to: dirURL.appendingPathComponent("live_settings_window.png")
        )
        saveWindowSnapshot(
            CadenceWindowView(appState: appState, initialTab: .history),
            title: "Cadence",
            size: NSSize(width: 540, height: 420),
            to: dirURL.appendingPathComponent("live_history_window.png")
        )
        saveWindowSnapshot(
            CadenceWindowView(appState: appState, initialTab: .dictionary),
            title: "Cadence",
            size: NSSize(width: 540, height: 420),
            to: dirURL.appendingPathComponent("live_dictionary_window.png")
        )

        let pillScene = ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [Color(red: 0.91, green: 0.91, blue: 0.93), Color(red: 0.84, green: 0.85, blue: 0.87)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
                    Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 11, height: 11)
                    Spacer()
                    Text("Notes").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.95))
                Divider()
                HStack {
                    Text("Let's move the design review to Thursday at 2 PM.")
                        .font(.system(size: 16))
                        .foregroundStyle(.primary)
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: 2, height: 20)
                    Spacer()
                }
                .padding(24)
                Spacer()
            }
            .frame(width: 680, height: 370)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: Color.black.opacity(0.12), radius: 18, x: 0, y: 8)
            .padding(.bottom, 96)

            PillWaveformCapsule(levels: appState.waveformLevels, isProcessing: false)
                .padding(.bottom, 28)
        }
        .frame(width: 960, height: 540)

        saveViewSnapshot(
            pillScene,
            size: NSSize(width: 960, height: 540),
            to: dirURL.appendingPathComponent("live_pill_overlay.png")
        )
    }

    private func runMicrophoneSelfTest() {
        let status = AudioRecorder.microphoneAuthorizationStatus
        print("MIC_AUTH_STATUS=\(status.rawValue) authorized=\(status == .authorized)")
        if status == .notDetermined {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            AudioRecorder.requestMicrophonePermission { granted in
                print("MIC_PROMPT_RESULT=\(granted)")
                self.finishMicrophoneCaptureCheck(authorized: granted)
            }
        } else {
            finishMicrophoneCaptureCheck(authorized: status == .authorized)
        }
    }

    private func finishMicrophoneCaptureCheck(authorized: Bool) {
        guard authorized else {
            print("MIC_TEST_FAIL reason=not_authorized")
            fflush(stdout)
            NSApp.terminate(nil)
            return
        }
        do {
            let url = try appState.recorder.startRecording(preferredDeviceUID: appState.selectedMicUID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                if let rec = self.appState.recorder.stopRecording() {
                    let size = (try? FileManager.default.attributesOfItem(atPath: rec.url.path)[.size] as? Int) ?? 0
                    print("MIC_TEST_OK path=\(rec.url.path) bytes=\(size) duration=\(String(format: "%.2f", rec.duration)) peak_rms=\(String(format: "%.5f", rec.peakRMS))")
                    try? FileManager.default.removeItem(at: url)
                } else {
                    print("MIC_TEST_FAIL reason=no_recording_returned")
                }
                fflush(stdout)
                NSApp.terminate(nil)
            }
        } catch {
            print("MIC_TEST_FAIL reason=\(error.localizedDescription)")
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }

    private func saveWindowSnapshot<V: View>(_ view: V, title: String, size: NSSize, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.appearance = NSAppearance(named: .aqua)
        win.contentView = hosting
        win.center()
        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        hosting.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.20))
        if let frameView = win.contentView?.superview {
            let bounds = frameView.bounds
            if let rep = frameView.bitmapImageRepForCachingDisplay(in: bounds) {
                frameView.cacheDisplay(in: bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: url)
                }
            }
        }
        win.orderOut(nil)
    }

    private func saveViewSnapshot<V: View>(_ view: V, size: NSSize, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .aqua)
        win.contentView = hosting
        win.center()
        win.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        let bounds = hosting.bounds
        if let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) {
            hosting.cacheDisplay(in: bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: url)
            }
        }
        win.orderOut(nil)
    }

    private func runLifecycleContinuitySelfTest() {
        appState.bootstrap()
        appState.handleSystemWillSleep()
        let sleepIdleOK = (appState.phase == .idle && appState.overlayState == .hidden)
        appState.handleSystemDidWake()
        let wakeOK = (appState.wakeRecoveryCount >= 1 && !appState.inputDevices.isEmpty)
        print("LIFECYCLE_SLEEP_IDLE=\(sleepIdleOK) WAKE_RECOVERY_COUNT=\(appState.wakeRecoveryCount) DEVICES=\(appState.inputDevices.count)")
        fflush(stdout)
        guard sleepIdleOK && wakeOK else {
            print("LIFECYCLE_TEST_FAIL reason=state_or_wake_check_failed")
            fflush(stdout)
            NSApp.terminate(nil)
            return
        }
        finishMicrophoneCaptureCheck(authorized: AudioRecorder.isMicrophoneAuthorized)
    }
}
