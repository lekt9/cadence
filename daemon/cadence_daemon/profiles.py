from __future__ import annotations

from dataclasses import dataclass, asdict
from typing import Dict, List, Optional


@dataclass(frozen=True)
class AppProfile:
    id: str
    name: str
    description: str
    style_instructions: str
    bundle_ids: tuple[str, ...]
    allow_trailing_period_on_short: bool = True

    def to_dict(self) -> Dict:
        d = asdict(self)
        d["bundle_ids"] = list(self.bundle_ids)
        return d


BUILTIN_PROFILES: Dict[str, AppProfile] = {
    "chat": AppProfile(
        id="chat",
        name="Chat & Messaging",
        description="Concise, natural tone for Slack, Messages, Discord, and WhatsApp.",
        style_instructions=(
            "Target app is a team chat or messaging app. Keep the tone natural, crisp, and "
            "conversational. Remove filler words and false starts. Do not make it overly formal "
            "or add email greetings. Keep short one-line replies punchy."
        ),
        bundle_ids=(
            "com.tinyspeck.slackmacgap",
            "com.apple.MobileSMS",
            "com.hnc.Discord",
            "net.whatsapp.WhatsApp",
            "ru.keepcoder.Telegram",
            "com.linear",
            "com.microsoft.teams2",
        ),
        allow_trailing_period_on_short=False,
    ),
    "email": AppProfile(
        id="email",
        name="Email & Formal",
        description="Structured, clear prose for Mail, Superhuman, Mimestream, and Outlook.",
        style_instructions=(
            "Target app is an email client. Format as clear, well-punctuated professional prose. "
            "Break distinct topics into clean paragraphs. If the speaker dictates a greeting or "
            "sign-off (e.g., 'Hi Alex', 'Best, Lewis'), format them on their own lines cleanly."
        ),
        bundle_ids=(
            "com.apple.mail",
            "com.superhuman.Electron",
            "com.mimestream.Mimestream",
            "com.microsoft.Outlook",
            "com.readdle.SparkDesktop",
        ),
        allow_trailing_period_on_short=True,
    ),
    "code": AppProfile(
        id="code",
        name="Code & Terminal",
        description="Developer-safe formatting for Cursor, VS Code, Xcode, Ghostty, and Terminal.",
        style_instructions=(
            "Target app is a code editor, IDE, or terminal. Preserve exact technical jargon, "
            "identifiers, camelCase, snake_case, kebab-case, file paths, CLI flags, and code "
            "terms faithfully. Keep prompts for coding agents crisp and structured. Do not "
            "corrupt technical tokens or add unnecessary prose."
        ),
        bundle_ids=(
            "com.todesktop.230313mzl4w4u92",  # Cursor
            "com.microsoft.VSCode",
            "com.apple.dt.Xcode",
            "dev.zed.Zed",
            "com.mitchellh.ghostty",
            "com.googlecode.iterm2",
            "com.apple.Terminal",
            "dev.warp.Warp-Stable",
            "com.exafunction.windsurf",
            "com.anthropic.claudefordesktop",
        ),
        allow_trailing_period_on_short=False,
    ),
    "notes": AppProfile(
        id="notes",
        name="Notes & Docs",
        description="Clean paragraphs and bullet/numbered lists for Notes, Notion, and Obsidian.",
        style_instructions=(
            "Target app is a notes or document editor. Produce clean, readable written prose "
            "with accurate punctuation and paragraph breaks. When the speaker clearly enumerates "
            "multiple items ('first ... second ... third ...' or 'bullet ...'), format them as "
            "a clean Markdown bullet or numbered list."
        ),
        bundle_ids=(
            "com.apple.Notes",
            "notion.id",
            "md.obsidian",
            "com.lukilabs.lukiapp",
            "net.shinyfrog.bear",
            "com.apple.iWork.Pages",
            "com.apple.TextEdit",
        ),
        allow_trailing_period_on_short=True,
    ),
    "general": AppProfile(
        id="general",
        name="General Written",
        description="Balanced, clean written communication for browsers and all other apps.",
        style_instructions=(
            "Produce clean, natural written communication with accurate punctuation, "
            "capitalization, and paragraphing. Remove filler words and resolve spoken "
            "self-corrections without changing the speaker's meaning or voice."
        ),
        bundle_ids=(),
        allow_trailing_period_on_short=True,
    ),
}


def resolve_profile(
    bundle_id: Optional[str],
    app_name: Optional[str] = None,
    overrides: Optional[Dict[str, Dict[str, str]]] = None,
) -> tuple[AppProfile, Optional[str]]:
    """Resolve the active AppProfile + optional custom prompt override for a macOS app."""
    bid = (bundle_id or "").strip()
    if overrides and bid in overrides:
        ov = overrides[bid]
        pid = ov.get("profile_id", "general")
        profile = BUILTIN_PROFILES.get(pid, BUILTIN_PROFILES["general"])
        return profile, ov.get("custom_prompt") or None

    if bid:
        for profile in BUILTIN_PROFILES.values():
            if bid in profile.bundle_ids:
                return profile, None

    # Lightweight name heuristic for browsers/terminals/editors with custom bundle IDs
    name_l = (app_name or "").lower()
    if any(k in name_l for k in ("slack", "discord", "messages", "whatsapp", "telegram")):
        return BUILTIN_PROFILES["chat"], None
    if any(k in name_l for k in ("mail", "outlook", "superhuman", "mimestream")):
        return BUILTIN_PROFILES["email"], None
    if any(k in name_l for k in ("cursor", "code", "xcode", "ghostty", "terminal", "iterm", "warp", "zed", "claude")):
        return BUILTIN_PROFILES["code"], None
    if any(k in name_l for k in ("notes", "notion", "obsidian", "bear", "textedit", "pages")):
        return BUILTIN_PROFILES["notes"], None

    return BUILTIN_PROFILES["general"], None


def list_profiles() -> List[Dict]:
    return [p.to_dict() for p in BUILTIN_PROFILES.values()]
