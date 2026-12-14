from __future__ import annotations

import re
from typing import Dict, Iterable, List, Tuple

# Known Whisper silence/noise hallucinations (matched case-insensitively when stripped)
SILENCE_HALLUCINATIONS = {
    "thank you",
    "thank you.",
    "thank you!",
    "thanks for watching",
    "thanks for watching.",
    "thanks for watching!",
    "thank you for watching",
    "thank you for watching.",
    "subscribe",
    "please subscribe",
    "bye",
    "bye.",
    "you",
    "you.",
    "...",
    ".",
    "[blank_audio]",
    "(blank audio)",
    "[silence]",
    "(silence)",
    "mbc",
    "subtitles by the amara.org community",
}

# Spoken full-restart cues: discard everything before the cue
FULL_RESTART_PATTERNS = [
    r"\b(?:ignore that and start again|ignore all that and start over|never\s*mind[,]?\s+start over|scratch all of that|forget what i just said|disregard all of that|start over from scratch)\b[\s,.:;-]*",
]

# Spoken local-undo cues: remove the immediately preceding sentence/clause
SCRATCH_LAST_PATTERN = re.compile(
    r"(?:^|[.!?]\s+|,\s+)[^.!?]*?\b(?:scratch that|delete that|delete last sentence|undo that|ignore that)\b[\s,.:;-]*",
    re.IGNORECASE,
)

# Hesitation filler words (only standalone fillers, never censoring real words or profanity)
FILLER_PATTERN = re.compile(
    r"(?:^|(?<=\s))(?:u+m+|u+h+|e+r+m+|h+m+m+)(?:[,.\s]+|$)",
    re.IGNORECASE,
)

SPOKEN_NEW_PARAGRAPH = re.compile(r"\s*\bnew paragraph\b[.,:;]?\s*", re.IGNORECASE)
SPOKEN_NEW_LINE = re.compile(r"\s*\bnew line\b[.,:;]?\s*", re.IGNORECASE)


def filter_hallucination(text: str, speech_ratio: float, duration_s: float) -> str:
    """Drop well-known Whisper silence hallucinations and runaway repetition loops."""
    cleaned = text.strip()
    if not cleaned:
        return ""

    low = cleaned.lower().strip()
    if low in SILENCE_HALLUCINATIONS and (speech_ratio < 0.12 or duration_s < 1.8):
        return ""

    # Detect runaway 4x+ identical short-phrase loops (classic Whisper failure mode)
    loop_match = re.search(r"(\b[\w']+(?:\s+[\w']+){0,4}\b)(?:[\s,.!?]+\1){3,}", cleaned, re.IGNORECASE)
    if loop_match:
        cleaned = re.sub(
            r"(\b[\w']+(?:\s+[\w']+){0,4}\b)(?:[\s,.!?]+\1){3,}",
            r"\1",
            cleaned,
            flags=re.IGNORECASE,
        )

    return cleaned.strip()


def apply_voice_corrections(text: str) -> str:
    """Apply deterministic spoken self-corrections ('ignore that and start again', 'scratch that')."""
    out = text
    for pat in FULL_RESTART_PATTERNS:
        matches = list(re.finditer(pat, out, flags=re.IGNORECASE))
        if matches:
            out = out[matches[-1].end():].strip()

    # Apply local 'scratch that' iteratively from left to right
    for _ in range(5):
        m = SCRATCH_LAST_PATTERN.search(out)
        if not m:
            break
        prefix = out[:m.start()]
        # Preserve terminal sentence boundary if prefix ended with punctuation
        if prefix and prefix[-1] not in ".!?\n":
            prefix = prefix.rstrip(",; ")
        suffix = out[m.end():].lstrip()
        out = (prefix + (" " if prefix and suffix else "") + suffix).strip()

    return out


def apply_spoken_formatting(text: str) -> str:
    """Convert explicit spoken line/paragraph breaks."""
    out = SPOKEN_NEW_PARAGRAPH.sub("\n\n", text)
    out = SPOKEN_NEW_LINE.sub("\n", out)
    return out


def strip_fillers(text: str) -> str:
    """Remove standalone hesitation fillers ('um', 'uh', 'erm') while preserving all real words."""
    out = FILLER_PATTERN.sub(" ", text)
    return out


def apply_dictionary(text: str, entries: Iterable[Tuple[str, str]]) -> str:
    """Apply exact-case custom dictionary / alias replacements on word boundaries."""
    out = text
    # Longest spoken triggers first so multi-word phrases win over sub-words
    sorted_entries = sorted(entries, key=lambda pair: len(pair[0]), reverse=True)
    for spoken, replacement in sorted_entries:
        spoken_s = spoken.strip()
        if not spoken_s:
            continue
        pattern = re.compile(rf"(?<!\w){re.escape(spoken_s)}(?!\w)", re.IGNORECASE)
        out = pattern.sub(lambda _m, rep=replacement: rep, out)
    return out


def apply_snippets(text: str, snippets: Iterable[Tuple[str, str]]) -> str:
    """Expand voice snippets (e.g., 'insert calendly' -> URL)."""
    out = text
    sorted_snips = sorted(snippets, key=lambda pair: len(pair[0]), reverse=True)
    for trigger, expansion in sorted_snips:
        trig_s = trigger.strip()
        if not trig_s:
            continue
        pattern = re.compile(rf"(?<!\w){re.escape(trig_s)}(?!\w)", re.IGNORECASE)
        out = pattern.sub(lambda _m, exp=expansion: exp, out)
    return out


def normalize_whitespace_and_case(text: str) -> str:
    """Clean spacing, fix space-before-punctuation, and ensure leading capitalization per paragraph."""
    if not text:
        return ""
    # Normalize spaces per line while preserving intentional newlines
    lines = text.split("\n")
    cleaned_lines: List[str] = []
    for line in lines:
        l = re.sub(r"[ \t]+", " ", line).strip()
        l = re.sub(r"\s+([,.;:!?])", r"\1", l)
        # Capitalize first alphabetic character if it's lowercase and not a path/flag/camelCase token
        if l:
            first_token = l.split(" ", 1)[0]
            is_code_like = (
                first_token.startswith(("/", "-", ".", "~", "@", "#"))
                or "_" in first_token
                or any(c.isupper() for c in first_token[1:])
                or "://" in first_token
            )
            if not is_code_like and l[0].islower():
                l = l[0].upper() + l[1:]
        cleaned_lines.append(l)

    out = "\n".join(cleaned_lines)
    out = re.sub(r"\n{3,}", "\n\n", out)
    return out.strip()


def deterministic_clean(
    raw_text: str,
    dictionary: Iterable[Tuple[str, str]] = (),
    snippets: Iterable[Tuple[str, str]] = (),
    speech_ratio: float = 1.0,
    duration_s: float = 2.0,
    remove_fillers: bool = True,
) -> str:
    """Full deterministic Verbatim Clean pipeline (<2ms, zero hallucination, zero censorship)."""
    out = filter_hallucination(raw_text, speech_ratio=speech_ratio, duration_s=duration_s)
    if not out:
        return ""
    out = apply_voice_corrections(out)
    out = apply_spoken_formatting(out)
    if remove_fillers:
        out = strip_fillers(out)
    out = apply_snippets(out, snippets)
    out = apply_dictionary(out, dictionary)
    out = normalize_whitespace_and_case(out)
    return out


def build_whisper_initial_prompt(dictionary: Iterable[Tuple[str, str]]) -> str:
    """Build a compact initial_prompt biasing MLX Whisper toward custom terms at acoustic decode time."""
    terms: List[str] = []
    seen = set()
    for _spoken, replacement in dictionary:
        t = replacement.strip()
        if t and t.lower() not in seen:
            seen.add(t.lower())
            terms.append(t)
        if len(terms) >= 35:
            break
    if not terms:
        return ""
    return "Vocabulary: " + ", ".join(terms) + "."
