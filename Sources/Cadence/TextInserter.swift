import Foundation
import AppKit
import ApplicationServices
import Carbon

struct InsertionResult {
    let succeeded: Bool
    let method: String
}

struct PasteboardItemSnapshot {
    let dataByType: [NSPasteboard.PasteboardType: Data]
}

final class TextInserter {
    private static let pastePreferredBundles: Set<String> = [
        "com.google.Chrome",
        "com.brave.Browser",
        "company.thebrowser.Browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "com.todesktop.230313mzl4w4u92",
        "com.microsoft.VSCode",
        "com.exafunction.windsurf",
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.apple.Terminal",
        "dev.warp.Warp-Stable",
        "notion.id",
        "md.obsidian",
        "com.linear",
        "com.anthropic.claudefordesktop",
        "com.superhuman.Electron"
    ]

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func insert(
        text: String,
        targetContext: ActiveAppContext,
        strategy: InsertionStrategy
    ) -> InsertionResult {
        guard !text.isEmpty else { return InsertionResult(succeeded: false, method: "empty") }

        guard AXIsProcessTrusted() else {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            return InsertionResult(succeeded: false, method: "saved")
        }

        if strategy == .smartAXFirst && !pastePreferredBundles.contains(targetContext.bundleID) {
            if tryDirectAXInsert(text: text) {
                return InsertionResult(succeeded: true, method: "direct")
            }
        }

        insertViaTransactionalClipboard(text: text)
        return InsertionResult(succeeded: true, method: "paste")
    }

    private static func tryDirectAXInsert(text: String) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let ref = focusedRef else {
            return false
        }
        let element = ref as! AXUIElement

        var roleRef: CFTypeRef?
        let roleErr = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleErr == .success ? roleRef as? String : nil) ?? ""
        guard role == kAXTextAreaRole || role == kAXTextFieldRole || role == "AXComboBox" else {
            return false
        }

        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else {
            return false
        }

        let err = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        return err == .success
    }

    static func snapshotPasteboard(_ pb: NSPasteboard) -> [PasteboardItemSnapshot] {
        guard let items = pb.pasteboardItems else { return [] }
        var snaps: [PasteboardItemSnapshot] = []
        for item in items {
            var map: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types {
                if let data = item.data(forType: t) {
                    map[t] = data
                }
            }
            if !map.isEmpty {
                snaps.append(PasteboardItemSnapshot(dataByType: map))
            }
        }
        return snaps
    }

    static func restorePasteboard(_ pb: NSPasteboard, snapshots: [PasteboardItemSnapshot]) {
        pb.clearContents()
        guard !snapshots.isEmpty else { return }
        var newItems: [NSPasteboardItem] = []
        for snap in snapshots {
            let item = NSPasteboardItem()
            for (type, data) in snap.dataByType {
                item.setData(data, forType: type)
            }
            newItems.append(item)
        }
        pb.writeObjects(newItems)
    }

    private static func insertViaTransactionalClipboard(text: String) {
        let pb = NSPasteboard.general
        let saved = snapshotPasteboard(pb)

        pb.clearContents()
        pb.setString(text, forType: .string)
        let writtenChangeCount = pb.changeCount

        sendCommandV()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if pb.changeCount == writtenChangeCount {
                restorePasteboard(pb, snapshots: saved)
            }
        }
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyV = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
