import Foundation
import AppKit
import ApplicationServices

enum ContextDetector {
    /// Captures the active application's bundle ID and name purely locally.
    /// Zero screenshots, zero background keystroke logging, zero network calls.
    static func captureActiveContext(includeSelectedText: Bool = false) -> ActiveAppContext {
        let app = NSWorkspace.shared.frontmostApplication
        let bundleID = app?.bundleIdentifier ?? ""
        let appName = app?.localizedName ?? "Desktop"
        let pid = app?.processIdentifier ?? 0

        var selected: String? = nil
        if includeSelectedText, AXIsProcessTrusted() {
            selected = readFocusedSelectedText()
        }

        return ActiveAppContext(
            bundleID: bundleID,
            appName: appName,
            pid: pid,
            selectedText: selected
        )
    }

    static func readFocusedSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard err == .success, let ref = focusedRef else { return nil }
        let element = ref as! AXUIElement

        var selectedRef: CFTypeRef?
        let selErr = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedRef)
        guard selErr == .success, let text = selectedRef as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : text
    }
}
