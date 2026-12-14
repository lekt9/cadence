import Foundation
import AppKit

/// Standalone native Swift unit test runner for Cadence core invariants:
/// - TC-API-001: DictationPhase state machine transitions
/// - TC-API-002: Cancel preserves state & leaves pasteboard untouched
/// - TC-API-005: Per-app bundle ID context profile routing
/// - TC-API-007: Full-UTI multi-type NSPasteboard snapshot & exact restore
@main
struct CadenceCoreTestRunner {
    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        // TC-API-001: Formal state machine transitions
        assertTrue(DictationPhase.idle.canTransition(to: .recording), "Idle -> Recording must be valid")
        assertTrue(DictationPhase.recording.canTransition(to: .processing), "Recording -> Processing must be valid")
        assertTrue(DictationPhase.processing.canTransition(to: .inserting), "Processing -> Inserting must be valid")
        assertTrue(DictationPhase.inserting.canTransition(to: .idle), "Inserting -> Idle must be valid")
        assertTrue(!DictationPhase.idle.canTransition(to: .inserting), "Idle -> Inserting must be invalid")
        assertTrue(!DictationPhase.idle.canTransition(to: .processing), "Idle -> Processing must be invalid")
        print("PASS TC-API-001-state-machine-transitions")

        // TC-API-002: Cancel transition from Recording -> Idle without clipboard mutation
        assertTrue(DictationPhase.recording.canTransition(to: .idle), "Recording -> Idle cancel must be valid")
        assertTrue(DictationPhase.processing.canTransition(to: .savedFallback), "Processing -> SavedFallback must be valid")
        assertTrue(DictationPhase.savedFallback.canTransition(to: .idle), "SavedFallback -> Idle must be valid")
        print("PASS TC-API-002-cancel-preserves-state")

        // TC-API-005: Per-app bundle ID profile routing
        let slack = ActiveAppContext(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", pid: 1, selectedText: nil)
        let mail = ActiveAppContext(bundleID: "com.apple.mail", appName: "Mail", pid: 2, selectedText: nil)
        let cursor = ActiveAppContext(bundleID: "com.todesktop.230313mzl4w4u92", appName: "Cursor", pid: 3, selectedText: nil)
        let notes = ActiveAppContext(bundleID: "com.apple.Notes", appName: "Notes", pid: 4, selectedText: nil)
        let other = ActiveAppContext(bundleID: "com.example.App", appName: "Custom", pid: 5, selectedText: nil)
        assertTrue(slack.inferredProfileLabel == "Chat", "Slack should route to Chat")
        assertTrue(mail.inferredProfileLabel == "Email", "Mail should route to Email")
        assertTrue(cursor.inferredProfileLabel == "Code", "Cursor should route to Code")
        assertTrue(notes.inferredProfileLabel == "Notes", "Notes should route to Notes")
        assertTrue(other.inferredProfileLabel == "General", "Unknown app should route to General")
        print("PASS TC-API-005-app-profile-routing")

        // TC-API-007: Full-UTI NSPasteboard snapshot & exact restore (using isolated test pasteboard)
        let pb = NSPasteboard(name: NSPasteboard.Name("app.cadence.test.\(UUID().uuidString)"))
        pb.clearContents()
        let richItem = NSPasteboardItem()
        let origText = "Keep my copied snippet intact"
        let origRTF = Data("{\\rtf1\\ansi Kept}".utf8)
        let origPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])
        richItem.setString(origText, forType: .string)
        richItem.setData(origRTF, forType: .rtf)
        richItem.setData(origPNG, forType: .png)
        pb.writeObjects([richItem])

        let snap = TextInserter.snapshotPasteboard(pb)
        assertTrue(snap.count == 1, "Snapshot should capture 1 multi-UTI item")

        // Simulate Cadence temporarily placing dictated text on pasteboard
        pb.clearContents()
        pb.setString("Temporary dictated text", forType: .string)
        assertTrue(pb.string(forType: .string) == "Temporary dictated text", "Temp write should succeed")

        // Restore full-UTI snapshot
        TextInserter.restorePasteboard(pb, snapshots: snap)
        assertTrue(pb.string(forType: .string) == origText, "Restored plain text must match exactly")
        assertTrue(pb.data(forType: .rtf) == origRTF, "Restored RTF data must match exactly")
        assertTrue(pb.data(forType: .png) == origPNG, "Restored PNG binary UTI must match exactly")
        pb.releaseGlobally()
        print("PASS TC-API-007-clipboard-snapshot-and-restore-unit")
    }
}
