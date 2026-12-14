import Foundation
import AppKit
import Carbon

final class HotkeyManager {
    var preset: HotkeyPreset = .rightOption {
        didSet { resetInternalState() }
    }

    var onStartRecording: ((_ handsFree: Bool, _ editSelectedMode: Bool) -> Void)?
    var onStopRecording: (() -> Void)?
    var onCancelRecording: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var isKeyHeld = false
    private var isRecording = false
    private var isHandsFree = false
    private var keyDownTime: TimeInterval = 0
    private var lastQuickTapTime: TimeInterval = 0
    private var holdStartWorkItem: DispatchWorkItem?

    private let doubleTapWindow: TimeInterval = 0.36
    private let holdThreshold: TimeInterval = 0.16

    func start() -> Bool {
        stop()
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo = userInfo else { return Unmanaged.passUnretained(event) }
                let mgr = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
                return mgr.handleEvent(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
        resetInternalState()
    }

    /// Force-teardown any stale CGEventTap after macOS sleep/wake and install a fresh tap.
    @discardableResult
    func restart() -> Bool {
        stop()
        return start()
    }

    var isTapHealthy: Bool {
        guard let tap = eventTap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func syncRecordingStopped() {
        isRecording = false
        isHandsFree = false
        isKeyHeld = false
        holdStartWorkItem?.cancel()
        holdStartWorkItem = nil
    }

    private func resetInternalState() {
        isKeyHeld = false
        isRecording = false
        isHandsFree = false
        holdStartWorkItem?.cancel()
        holdStartWorkItem = nil
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags

        // Escape cancels an active recording cleanly (zero-loss audio recovery!)
        if type == .keyDown && keyCode == Int64(kVK_Escape) && isRecording {
            isRecording = false
            isHandsFree = false
            isKeyHeld = false
            holdStartWorkItem?.cancel()
            DispatchQueue.main.async { [weak self] in
                self?.onCancelRecording?()
            }
            return nil // consume Esc while cancelling recording
        }

        switch preset {
        case .rightOption:
            if type == .flagsChanged && keyCode == Int64(kVK_RightOption) {
                let pressed = flags.contains(.maskAlternate)
                let shiftHeld = flags.contains(.maskShift)
                handleModifierTrigger(pressed: pressed, editMode: shiftHeld)
            }
        case .fnKey:
            if type == .flagsChanged && keyCode == Int64(kVK_Function) {
                let pressed = flags.contains(.maskSecondaryFn)
                let shiftHeld = flags.contains(.maskShift)
                handleModifierTrigger(pressed: pressed, editMode: shiftHeld)
            }
        case .optionSpace:
            if keyCode == Int64(kVK_Space) {
                let optOnly = flags.contains(.maskAlternate) && !flags.contains(.maskCommand) && !flags.contains(.maskControl)
                if type == .keyDown && optOnly {
                    if event.getIntegerValueField(.keyboardEventAutorepeat) == 1 { return nil }
                    handleComboDown(editMode: flags.contains(.maskShift))
                    return nil // suppress non-breaking space character
                } else if type == .keyUp && isKeyHeld {
                    handleComboUp()
                    return nil
                }
            }
        case .controlOptionSpace:
            if keyCode == Int64(kVK_Space) {
                let ctrlOpt = flags.contains(.maskControl) && flags.contains(.maskAlternate) && !flags.contains(.maskCommand)
                if type == .keyDown && ctrlOpt {
                    if event.getIntegerValueField(.keyboardEventAutorepeat) == 1 { return nil }
                    handleComboDown(editMode: flags.contains(.maskShift))
                    return nil
                } else if type == .keyUp && isKeyHeld {
                    handleComboUp()
                    return nil
                }
            }
        }

        return Unmanaged.passUnretained(event)
    }

    private func handleModifierTrigger(pressed: Bool, editMode: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if pressed && !isKeyHeld {
            isKeyHeld = true
            keyDownTime = now

            // If currently in hands-free mode, a single press stops & transcribes
            if isRecording && isHandsFree {
                isRecording = false
                isHandsFree = false
                DispatchQueue.main.async { [weak self] in
                    self?.onStopRecording?()
                }
                return
            }

            // Double-tap detection -> lock hands-free recording
            if (now - lastQuickTapTime) <= doubleTapWindow {
                lastQuickTapTime = 0
                holdStartWorkItem?.cancel()
                isRecording = true
                isHandsFree = true
                DispatchQueue.main.async { [weak self] in
                    self?.onStartRecording?(true, editMode)
                }
                return
            }

            // Hold-to-talk starts smoothly after short 160ms debounce (avoids accidental modifier taps)
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.isKeyHeld, !self.isRecording else { return }
                self.isRecording = true
                self.isHandsFree = false
                self.onStartRecording?(false, editMode)
            }
            holdStartWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + holdThreshold, execute: work)
        } else if !pressed && isKeyHeld {
            isKeyHeld = false
            holdStartWorkItem?.cancel()
            holdStartWorkItem = nil

            let heldDuration = now - keyDownTime
            if isRecording && !isHandsFree {
                isRecording = false
                DispatchQueue.main.async { [weak self] in
                    self?.onStopRecording?()
                }
            } else if !isRecording && heldDuration < doubleTapWindow {
                lastQuickTapTime = now
            }
        }
    }

    private func handleComboDown(editMode: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        isKeyHeld = true
        keyDownTime = now

        if isRecording && isHandsFree {
            isRecording = false
            isHandsFree = false
            DispatchQueue.main.async { [weak self] in
                self?.onStopRecording?()
            }
            return
        }

        if !isRecording {
            isRecording = true
            isHandsFree = false
            DispatchQueue.main.async { [weak self] in
                self?.onStartRecording?(false, editMode)
            }
        }
    }

    private func handleComboUp() {
        let now = ProcessInfo.processInfo.systemUptime
        isKeyHeld = false
        let heldDuration = now - keyDownTime

        if isRecording && !isHandsFree {
            // Quick tap (<260ms) switches into hands-free mode; long hold stops on release!
            if heldDuration < 0.26 {
                isHandsFree = true
            } else {
                isRecording = false
                DispatchQueue.main.async { [weak self] in
                    self?.onStopRecording?()
                }
            }
        }
    }
}
