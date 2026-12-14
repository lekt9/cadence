import Foundation

final class DaemonClient {
    let baseURL: URL
    private let session: URLSession
    private var managedProcess: Process?

    init(port: Int = 18421) {
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: config)
    }

    // MARK: - Supervised Local MLX Daemon Launch

    func ensureDaemonRunning() async -> Bool {
        if (try? await health()) != nil {
            return true
        }
        launchLocalDaemonIfNeeded()
        for _ in 0..<30 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if (try? await health()) != nil {
                return true
            }
        }
        return false
    }

    func launchLocalDaemonIfNeeded() {
        if let proc = managedProcess, proc.isRunning { return }

        guard let daemonDir = Self.locateDaemonDirectory() else { return }
        let venvPython = daemonDir.appendingPathComponent(".venv/bin/python").path
        let uvPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/uv").path

        let proc = Process()
        proc.currentDirectoryURL = daemonDir

        var env = ProcessInfo.processInfo.environment
        let hfDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Cadence/hf-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: hfDir, withIntermediateDirectories: true)
        env["HF_HOME"] = hfDir.path
        env["CADENCE_AUTO_WARMUP"] = "1"
        env["CADENCE_PRELOAD_LLM"] = "1"
        proc.environment = env

        if FileManager.default.isExecutableFile(atPath: venvPython) {
            proc.executableURL = URL(fileURLWithPath: venvPython)
            proc.arguments = ["-m", "cadence_daemon.server"]
        } else if FileManager.default.isExecutableFile(atPath: uvPath) {
            proc.executableURL = URL(fileURLWithPath: uvPath)
            proc.arguments = ["run", "cadence-daemon"]
        } else {
            return
        }

        let logURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Cadence/daemon.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let fh = try? FileHandle(forWritingTo: logURL) {
            fh.seekToEndOfFile()
            proc.standardOutput = fh
            proc.standardError = fh
        }

        do {
            try proc.run()
            self.managedProcess = proc
        } catch {
            NSLog("Cadence failed to launch local MLX daemon: \(error.localizedDescription)")
        }
    }

    func stopManagedDaemon() {
        if let proc = managedProcess, proc.isRunning {
            proc.terminate()
        }
        managedProcess = nil
    }

    static func locateDaemonDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let envDir = ProcessInfo.processInfo.environment["CADENCE_DAEMON_DIR"] {
            candidates.append(URL(fileURLWithPath: envDir))
        }
        if let resDir = Bundle.main.resourceURL {
            candidates.append(resDir.appendingPathComponent("daemon"))
        }
        let home = fm.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent("cadence/daemon"))
        // Relative to executable when running via swift build
        let execDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        candidates.append(execDir.appendingPathComponent("../../../daemon").standardized)
        candidates.append(execDir.appendingPathComponent("../../../../daemon").standardized)

        for c in candidates {
            if fm.fileExists(atPath: c.appendingPathComponent("pyproject.toml").path) {
                return c
            }
        }
        return nil
    }

    // MARK: - API Calls

    func health() async throws -> HealthResponse {
        return try await get(path: "/health")
    }

    func transcribe(
        audioPath: String,
        mode: PipelineMode,
        context: ActiveAppContext,
        language: String?,
        asrModelRepo: String?
    ) async throws -> TranscribeResponse {
        var payload: [String: Any] = [
            "audio_path": audioPath,
            "mode": mode.rawValue,
            "app_bundle_id": context.bundleID,
            "app_name": context.appName,
            "task": "transcribe",
            "save_history": true
        ]
        if let lang = language, !lang.isEmpty, lang != "auto" {
            payload["language"] = lang
        }
        if let repo = asrModelRepo, !repo.isEmpty {
            payload["asr_model"] = repo
        }
        if let sel = context.selectedText, !sel.isEmpty {
            payload["selected_text"] = sel
        }
        return try await post(path: "/transcribe", jsonBody: payload)
    }

    func reprocess(
        historyID: String,
        mode: PipelineMode,
        profileID: String? = nil,
        language: String? = nil,
        asrModelRepo: String? = nil
    ) async throws -> TranscribeResponse {
        var payload: [String: Any] = ["mode": mode.rawValue]
        if let pid = profileID { payload["profile_id"] = pid }
        if let lang = language, lang != "auto" { payload["language"] = lang }
        if let repo = asrModelRepo { payload["asr_model"] = repo }
        return try await post(path: "/reprocess/\(historyID)", jsonBody: payload)
    }

    func recordCancelled(audioPath: String, duration: TimeInterval, context: ActiveAppContext) async {
        let payload: [String: Any] = [
            "audio_path": audioPath,
            "audio_duration_s": duration,
            "app_bundle_id": context.bundleID,
            "app_name": context.appName
        ]
        let _: HistoryItem? = try? await post(path: "/history/cancelled", jsonBody: payload)
    }

    func getHistory(query: String = "") async throws -> HistoryListResponse {
        var comps = URLComponents(url: baseURL.appendingPathComponent("history"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "limit", value: "100"),
            URLQueryItem(name: "q", value: query)
        ]
        return try await getURL(comps.url!)
    }

    func deleteHistory(id: String) async throws {
        try await delete(path: "/history/\(id)")
    }

    func getDictionary() async throws -> [DictionaryEntry] {
        let resp: DictionaryListResponse = try await get(path: "/dictionary")
        return resp.items
    }

    func addDictionary(spoken: String, replacement: String) async throws -> DictionaryEntry {
        return try await post(path: "/dictionary", jsonBody: ["spoken": spoken, "replacement": replacement])
    }

    func deleteDictionary(id: String) async throws {
        try await delete(path: "/dictionary/\(id)")
    }

    func getSnippets() async throws -> [SnippetEntry] {
        let resp: SnippetListResponse = try await get(path: "/snippets")
        return resp.items
    }

    func addSnippet(trigger: String, expansion: String) async throws -> SnippetEntry {
        return try await post(path: "/snippets", jsonBody: ["trigger": trigger, "expansion": expansion])
    }

    func deleteSnippet(id: String) async throws {
        try await delete(path: "/snippets/\(id)")
    }

    func getProfiles() async throws -> ProfilesResponse {
        return try await get(path: "/profiles")
    }

    func upsertOverride(bundleID: String, profileID: String, customPrompt: String) async throws {
        var req = URLRequest(url: baseURL.appendingPathComponent("profiles/override"))
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "bundle_id": bundleID,
            "profile_id": profileID,
            "custom_prompt": customPrompt
        ])
        let (_, resp) = try await session.data(for: req)
        try validate(resp)
    }

    func deleteOverride(bundleID: String) async throws {
        try await delete(path: "/profiles/override/\(bundleID)")
    }

    func switchASRModel(modelID: String) async throws {
        var req = URLRequest(url: baseURL.appendingPathComponent("models/switch"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["asr_model": modelID])
        let (_, resp) = try await session.data(for: req)
        try validate(resp)
    }

    // MARK: - HTTP Helpers

    private func get<T: Decodable>(path: String) async throws -> T {
        let url = baseURL.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        return try await getURL(url)
    }

    private func getURL<T: Decodable>(_ url: URL) async throws -> T {
        let (data, resp) = try await session.data(from: url)
        try validate(resp)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func post<T: Decodable>(path: String, jsonBody: [String: Any]) async throws -> T {
        let url = baseURL.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        let (data, resp) = try await session.data(for: req)
        try validate(resp)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func delete(path: String) async throws {
        let url = baseURL.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        let (_, resp) = try await session.data(for: req)
        try validate(resp)
    }

    private func validate(_ resp: URLResponse) throws {
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "CadenceDaemon", code: code, userInfo: [
                NSLocalizedDescriptionKey: "Local MLX daemon returned HTTP \(code)"
            ])
        }
    }
}
