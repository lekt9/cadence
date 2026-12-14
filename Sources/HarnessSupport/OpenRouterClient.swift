import Foundation

/// Native Swift OpenRouter chat client bound to the product-builder-harness fixed chat roster.
/// Loads OPENROUTER_API_KEY from environment or ~/.harness/secrets.env (never hardcoded in source).
/// Video generation (`alibaba/happywan`) is offloaded to cloud via `scripts/llm_client.py video`.
enum HarnessChatModel: String {
    case flagship = "openai/gpt-6.3-astra"
    case router = "typesafe/jev-router"
}

enum OpenRouterError: LocalizedError {
    case missingAPIKey
    case httpError(Int, String)
    case providerError(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "OPENROUTER_API_KEY not found in environment or ~/.harness/secrets.env."
        case let .httpError(code, body):
            return "OpenRouter HTTP \(code): \(body)"
        case let .providerError(msg):
            return "OpenRouter provider error: \(msg)"
        case .invalidResponse:
            return "OpenRouter returned an invalid or empty response."
        }
    }
}

final class HarnessOpenRouterClient {
    static let shared = HarnessOpenRouterClient()
    private let baseURL = URL(string: "https://openrouter.ai/api/v1")!

    private static func stripQuotes(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2,
           let first = trimmed.first,
           let last = trimmed.last,
           first == last,
           first == "\"" || first == "'" {
            return String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    func resolveAPIKey() throws -> String {
        if let envKey = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] {
            let cleaned = Self.stripQuotes(envKey)
            if !cleaned.isEmpty { return cleaned }
        }
        let secretsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".harness/secrets.env")
        if let raw = try? String(contentsOf: secretsURL, encoding: .utf8) {
            for rawLine in raw.split(separator: "\n") {
                var line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("export ") {
                    line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                }
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces) == "OPENROUTER_API_KEY" {
                    let val = Self.stripQuotes(String(parts[1]))
                    if !val.isEmpty { return val }
                }
            }
        }
        throw OpenRouterError.missingAPIKey
    }

    func complete(
        model: HarnessChatModel = .router,
        system: String? = nil,
        prompt: String,
        maxTokens: Int? = nil,
        timeoutSeconds: TimeInterval = 60
    ) async throws -> String {
        let key = try resolveAPIKey()
        var req = URLRequest(url: baseURL.appendingPathComponent("chat/completions"), timeoutInterval: timeoutSeconds)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [[String: String]] = []
        if let system, !system.isEmpty {
            messages.append(["role": "system", "content": system])
        }
        messages.append(["role": "user", "content": prompt])

        var payload: [String: Any] = ["model": model.rawValue, "messages": messages]
        if let maxTokens { payload["max_tokens"] = maxTokens }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw OpenRouterError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw OpenRouterError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OpenRouterError.invalidResponse
        }
        if let errObj = obj["error"] as? [String: Any] {
            throw OpenRouterError.providerError((errObj["message"] as? String) ?? "Provider error")
        }
        guard
            let choices = obj["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String,
            !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw OpenRouterError.invalidResponse
        }
        return content
    }
}
