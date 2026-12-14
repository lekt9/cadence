import SwiftUI
import AppKit

@main
struct CadenceMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = CadenceAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // Silent menubar launch — zero unwanted startup window spam!
        app.run()
    }
}

@MainActor
final class CadenceAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var appState: AppState!
    private var overlayController: OverlayWindowController!
    private var dashboardWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        appState = AppState()
        overlayController = OverlayWindowController(appState: appState)

        appState.onOverlayStateChanged = { [weak self] state in
            self?.overlayController.update(state: state)
        }
        appState.onStatusIconChanged = { [weak self] in
            self?.updateStatusBarIcon()
            self?.rebuildMenu()
        }

        setupStatusItem()
        appState.bootstrap()

        // If user launched explicitly with --open-dashboard or missing permissions, open dashboard cleanly
        if CommandLine.arguments.contains("--open-dashboard") || !appState.hasMicPermission || !appState.hasAccessibilityPermission {
            openDashboard()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.shutdown()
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
            symbolName = "ellipsis.circle.fill"
        } else if !appState.daemonConnected {
            symbolName = "waveform.slash"
        } else {
            symbolName = "waveform"
        }
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Cadence Voice Input")
        button.image?.isTemplate = !appState.isRecording
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        // Status Header
        let engineText = appState.daemonConnected
            ? "Cadence · Local MLX Ready (0% Cloud)"
            : "Cadence · Starting Local MLX Engine…"
        let header = NSMenuItem(title: engineText, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let hotkeyInfo = NSMenuItem(title: "Hotkey: \(appState.hotkeyPreset.label)", action: nil, keyEquivalent: "")
        hotkeyInfo.isEnabled = false
        menu.addItem(hotkeyInfo)

        menu.addItem(.separator())

        // Start / Stop Manual Dictation
        let dictateTitle = appState.isRecording ? "Stop & Transcribe" : "Start Dictation"
        let dictateItem = NSMenuItem(title: dictateTitle, action: #selector(toggleDictation), keyEquivalent: "d")
        dictateItem.target = self
        menu.addItem(dictateItem)

        // Copy Last Transcript
        let copyLast = NSMenuItem(title: "Copy Last Dictation", action: #selector(copyLastTranscript), keyEquivalent: "c")
        copyLast.target = self
        copyLast.isEnabled = !appState.lastTranscript.isEmpty
        menu.addItem(copyLast)

        menu.addItem(.separator())

        // Quick Mode Switcher
        let modeMenu = NSMenu()
        for mode in PipelineMode.allCases {
            let item = NSMenuItem(title: mode.label, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (appState.pipelineMode == mode) ? .on : .off
            modeMenu.addItem(item)
        }
        let modeRoot = NSMenuItem(title: "Mode: \(appState.pipelineMode.shortLabel)", action: nil, keyEquivalent: "")
        modeRoot.submenu = modeMenu
        menu.addItem(modeRoot)

        // Quick Microphone Switcher (Physical + Virtual)
        let micMenu = NSMenu()
        let defItem = NSMenuItem(title: "System Default", action: #selector(selectMic(_:)), keyEquivalent: "")
        defItem.target = self
        defItem.representedObject = "system_default"
        defItem.state = (appState.selectedMicUID == "system_default") ? .on : .off
        micMenu.addItem(defItem)
        for dev in appState.inputDevices {
            let title = dev.isVirtual ? "\(dev.name) [Virtual]" : dev.name
            let item = NSMenuItem(title: title, action: #selector(selectMic(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = dev.uid
            item.state = (appState.selectedMicUID == dev.uid) ? .on : .off
            micMenu.addItem(item)
        }
        let micRoot = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        micRoot.submenu = micMenu
        menu.addItem(micRoot)

        menu.addItem(.separator())

        let dashItem = NSMenuItem(title: "Open Cadence Dashboard…", action: #selector(openDashboard), keyEquivalent: ",")
        dashItem.target = self
        menu.addItem(dashItem)

        let restartItem = NSMenuItem(title: "Restart Local MLX Daemon", action: #selector(restartDaemon), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Cadence", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func toggleDictation() {
        appState.toggleManualDictation()
    }

    @objc private func copyLastTranscript() {
        appState.copyLastTranscript()
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = PipelineMode(rawValue: raw) {
            appState.pipelineMode = mode
            rebuildMenu()
        }
    }

    @objc private func selectMic(_ sender: NSMenuItem) {
        if let uid = sender.representedObject as? String {
            appState.selectedMicUID = uid
            rebuildMenu()
        }
    }

    @objc private func restartDaemon() {
        appState.restartDaemon()
    }

    @objc func openDashboard() {
        if let win = dashboardWindow {
            NSApp.setActivationPolicy(.regular)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = DashboardView(appState: appState)
        let hosting = NSHostingController(rootView: contentView)
        let win = NSWindow(contentViewController: hosting)
        win.title = "Cadence — Local MLX Voice Input"
        win.setContentSize(NSSize(width: 900, height: 620))
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.center()
        win.delegate = self
        win.isReleasedWhenClosed = false
        dashboardWindow = win

        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Return gracefully to silent menubar accessory mode when dashboard closes
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
