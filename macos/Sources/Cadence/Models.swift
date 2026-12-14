import Foundation
import CoreAudio

enum PipelineMode: String, CaseIterable, Identifiable, Codable {
    case smartPolish = "smart_polish"
    case verbatimClean = "verbatim_clean"
    case raw = "raw"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smartPolish: return "Smart Polish (MLX)"
        case .verbatimClean: return "Verbatim Clean"
        case .raw: return "Raw Exact"
        }
    }

    var shortLabel: String {
        switch self {
        case .smartPolish: return "Polish"
        case .verbatimClean: return "Verbatim"
        case .raw: return "Raw"
        }
    }

    var description: String {
        switch self {
        case .smartPolish:
            return "Local MLX LLM removes fillers, resolves self-corrections, and adapts formatting to the active app."
        case .verbatimClean:
            return "Deterministic punctuation, filler removal, dictionary casing, and scratch-that commands. Zero LLM rewrite."
        case .raw:
            return "Direct MLX Whisper transcription output without any post-processing."
        }
    }
}

enum HotkeyPreset: String, CaseIterable, Identifiable, Codable {
    case rightOption = "right_option"
    case fnKey = "fn_key"
    case optionSpace = "option_space"
    case controlOptionSpace = "ctrl_option_space"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rightOption: return "Right Option (⌥)"
        case .fnKey: return "Fn / Globe (🌐)"
        case .optionSpace: return "Option + Space (⌥␣)"
        case .controlOptionSpace: return "Control + Option + Space (⌃⌥␣)"
        }
    }

    var hint: String {
        switch self {
        case .rightOption: return "Hold Right ⌥ to talk · Double-tap for hands-free"
        case .fnKey: return "Hold Fn to talk · Double-tap for hands-free"
        case .optionSpace: return "Hold ⌥Space to talk · Quick tap to toggle hands-free"
        case .controlOptionSpace: return "Hold ⌃⌥Space to talk · Quick tap to toggle hands-free"
        }
    }
}

enum InsertionStrategy: String, CaseIterable, Identifiable, Codable {
    case smartAXFirst = "smart_ax_first"
    case clipboardRestore = "clipboard_restore"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smartAXFirst: return "Smart AX Direct + Clipboard Restore"
        case .clipboardRestore: return "Transactional Clipboard Restore"
        }
    }

    var description: String {
        switch self {
        case .smartAXFirst:
            return "Uses macOS Accessibility direct cursor insertion in native apps (zero clipboard touch), falling back to full-UTI clipboard preservation in Chromium/Electron/Terminals."
        case .clipboardRestore:
            return "Snapshots every pasteboard item & UTI, inserts via atomic Cmd+V, and restores your exact clipboard."
        }
    }
}

struct AudioInputDevice: Identifiable, Hashable {
    let deviceID: AudioDeviceID
    let uid: String
    let name: String
    let isVirtual: Bool

    var id: String { uid }
}

struct ActiveAppContext: Equatable {
    let bundleID: String
    let appName: String
    let pid: pid_t
    let selectedText: String?

    var inferredProfileLabel: String {
        let b = bundleID
        let n = appName.lowercased()
        if ["com.tinyspeck.slackmacgap", "com.apple.MobileSMS", "com.hnc.Discord", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "com.linear"].contains(b)
            || n.contains("slack") || n.contains("messages") || n.contains("discord") {
            return "Chat"
        }
        if ["com.apple.mail", "com.superhuman.Electron", "com.mimestream.Mimestream", "com.microsoft.Outlook"].contains(b)
            || n.contains("mail") || n.contains("outlook") {
            return "Email"
        }
        if ["com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "com.apple.dt.Xcode", "dev.zed.Zed", "com.mitchellh.ghostty", "com.googlecode.iterm2", "com.apple.Terminal", "dev.warp.Warp-Stable", "com.anthropic.claudefordesktop"].contains(b)
            || n.contains("cursor") || n.contains("code") || n.contains("terminal") || n.contains("ghostty") || n.contains("xcode") {
            return "Code"
        }
        if ["com.apple.Notes", "notion.id", "md.obsidian", "com.apple.TextEdit"].contains(b)
            || n.contains("notes") || n.contains("notion") || n.contains("obsidian") {
            return "Notes"
        }
        return "General"
    }
}

enum OverlayState: Equatable {
    case hidden
    case listening(duration: TimeInterval, handsFree: Bool, appName: String, profileLabel: String, modeLabel: String, editMode: Bool)
    case processing(stage: String, appName: String, profileLabel: String)
    case done(preview: String, totalMs: Int, method: String)
    case notice(title: String, detail: String, isError: Bool)
}

// MARK: - Daemon API DTOs

struct StatsDTO: Codable, Equatable {
    let total_dictations: Int
    let total_words: Int
    let total_audio_s: Double
    let avg_total_ms: Int
    let avg_asr_ms: Int
    let avg_polish_ms: Int
}

struct ASRModelOption: Codable, Identifiable, Equatable {
    let id: String
    let repo: String
    let label: String
    let size: String
    let description: String
}

struct HealthResponse: Codable {
    struct WarmupInfo: Codable {
        let status: String
        let error: String?
    }
    struct ASRInfo: Codable {
        let model: String
        let loaded: Bool
        let load_time_ms: Int
        let error: String?
        let available: [ASRModelOption]
    }
    struct PolishInfo: Codable {
        let model: String
        let loaded: Bool
        let load_time_ms: Int
        let error: String?
    }

    let ok: Bool
    let privacy: String
    let platform: String
    let mlx_device: String
    let warmup: WarmupInfo
    let asr: ASRInfo
    let polish: PolishInfo
    let stats: StatsDTO
    let recordings_dir: String
}

struct TranscribeResponse: Codable {
    let history_id: String?
    let raw_text: String
    let final_text: String
    let language: String
    let audio_duration_s: Double
    let speech_ratio: Double
    let profile_id: String
    let profile_name: String
    let mode: String
    let model_asr: String
    let model_polish: String
    let asr_ms: Int
    let polish_ms: Int
    let total_ms: Int
    let used_llm: Bool
    let fallback_reason: String?
}

struct HistoryItem: Codable, Identifiable, Equatable {
    let id: String
    let created_at: Double
    let app_bundle_id: String
    let app_name: String
    let profile_id: String
    let mode: String
    let model_asr: String
    let model_polish: String
    let language: String
    let audio_path: String
    let audio_duration_s: Double
    let raw_text: String
    let final_text: String
    let word_count: Int
    let asr_ms: Int
    let polish_ms: Int
    let total_ms: Int
    let status: String
}

struct HistoryListResponse: Codable {
    let items: [HistoryItem]
    let stats: StatsDTO
}

struct DictionaryEntry: Codable, Identifiable, Equatable {
    let id: String
    let spoken: String
    let replacement: String
    let enabled: Int
}

struct DictionaryListResponse: Codable {
    let items: [DictionaryEntry]
}

struct SnippetEntry: Codable, Identifiable, Equatable {
    let id: String
    let trigger: String
    let expansion: String
    let enabled: Int
}

struct SnippetListResponse: Codable {
    let items: [SnippetEntry]
}

struct AppProfileDTO: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let description: String
    let style_instructions: String
    let bundle_ids: [String]
}

struct AppOverrideDTO: Codable, Equatable {
    let profile_id: String
    let custom_prompt: String
}

struct ProfilesResponse: Codable {
    let profiles: [AppProfileDTO]
    let overrides: [String: AppOverrideDTO]
}
