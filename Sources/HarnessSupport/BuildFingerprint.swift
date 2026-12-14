import Foundation
import os

/// Drop into any native macOS Swift app built by `product-builder-harness`.
/// Emits `BOOT build_sha=<hash>` on startup to stdout and `.harness/logs/app.log`
/// so `harness_cli.py build --swap` and `gate --require-fresh` verify live state.
enum HarnessBuildFingerprint {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app.harness", category: "lifecycle")

    static var buildSHA: String {
        // Prefer compiled bundle fingerprint so an older binary cannot spoof a newer source SHA via env.
        if let plistSHA = Bundle.main.object(forInfoDictionaryKey: "HarnessBuildSHA") as? String,
           !plistSHA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return plistSHA.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let envSHA = ProcessInfo.processInfo.environment["HARNESS_BUILD_SHA"],
           !envSHA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return envSHA.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "dev-unpinned"
    }

    static func emitBootLog() {
        let ts = ISO8601DateFormatter().string(from: Date())
        let pid = ProcessInfo.processInfo.processIdentifier
        let line = "[\(ts)] BOOT build_sha=\(buildSHA) pid=\(pid)\n"
        logger.info("BOOT build_sha=\(buildSHA, privacy: .public) pid=\(pid)")
        fputs(line, stdout)
        fflush(stdout)

        let logPath = ProcessInfo.processInfo.environment["HARNESS_APP_LOG"]
            ?? ProcessInfo.processInfo.environment["HARNESS_LOG_PATH"]
        if let logPath, !logPath.isEmpty {
            let url = URL(fileURLWithPath: logPath)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: logPath),
               let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
