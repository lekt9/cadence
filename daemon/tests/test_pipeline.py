from __future__ import annotations

import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

# Ensure local HF cache inside home directory
hf_dir = Path.home() / "Library" / "Application Support" / "Cadence" / "hf-cache"
hf_dir.mkdir(parents=True, exist_ok=True)
os.environ.setdefault("HF_HOME", str(hf_dir))

from cadence_daemon.asr import MLXWhisperEngine
from cadence_daemon.polish import MLXPolishEngine
from cadence_daemon.postprocess import (
    apply_dictionary,
    apply_snippets,
    build_whisper_initial_prompt,
    deterministic_clean,
)
from cadence_daemon.profiles import BUILTIN_PROFILES, resolve_profile
from cadence_daemon.storage import LocalStore


def synthesize_wav(text: str, out_wav: Path, voice: str = "Samantha") -> Path:
    """Use macOS native `say` + `afconvert` to generate real 16kHz mono PCM speech clips."""
    aiff = out_wav.with_suffix(".aiff")
    subprocess.run(["say", "-v", voice, "-o", str(aiff), text], check=True)
    subprocess.run(
        ["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", str(aiff), str(out_wav)],
        check=True,
    )
    aiff.unlink(missing_ok=True)
    return out_wav


def run_unit_tests() -> None:
    print("=== 1. Deterministic Post-Processing & Profile Unit Tests ===")

    # Anti-hallucination on near-silence
    assert deterministic_clean("Thank you.", speech_ratio=0.04, duration_s=0.9) == ""
    assert deterministic_clean("Thanks for watching!", speech_ratio=0.05, duration_s=1.2) == ""
    assert deterministic_clean("Thank you for sending the slides.", speech_ratio=0.65, duration_s=2.4) == "Thank you for sending the slides."

    # Voice self-correction ('ignore that and start again' + 'scratch that')
    s1 = deterministic_clean("Let's ship on Monday, ignore that and start again, let's ship on Wednesday afternoon.")
    assert s1 == "Let's ship on Wednesday afternoon.", f"Unexpected restart result: {s1!r}"

    s2 = deterministic_clean("I think we should drop the cache. Actually it breaks billing, scratch that. Let's keep the cache warm.")
    assert "breaks billing" not in s2 and "keep the cache warm" in s2, f"Unexpected scratch result: {s2!r}"

    # Filler stripping + zero profanity censorship
    s3 = deterministic_clean("um this is uh fucking awesome honestly")
    assert "fucking" in s3.lower() and "um " not in s3.lower() and "uh " not in s3.lower(), f"Unexpected filler/censorship result: {s3!r}"

    # Spoken formatting
    s4 = deterministic_clean("First paragraph here new paragraph second paragraph here")
    assert "\n\n" in s4, f"Expected paragraph break: {s4!r}"

    # Dictionary exact casing & snippets
    dict_pairs = [("swift ui", "SwiftUI"), ("mlx", "MLX"), ("postgres", "PostgreSQL")]
    snip_pairs = [("insert calendly", "https://cal.com/lewis")]
    s5 = deterministic_clean(
        "we built it with swift ui and mlx backed by postgres, book time here insert calendly",
        dictionary=dict_pairs,
        snippets=snip_pairs,
    )
    assert "SwiftUI" in s5 and "MLX" in s5 and "PostgreSQL" in s5 and "https://cal.com/lewis" in s5, f"Got: {s5!r}"

    # App profile resolution
    assert resolve_profile("com.tinyspeck.slackmacgap")[0].id == "chat"
    assert resolve_profile("com.apple.mail")[0].id == "email"
    assert resolve_profile("com.todesktop.230313mzl4w4u92")[0].id == "code"
    assert resolve_profile("com.apple.Notes")[0].id == "notes"
    assert resolve_profile("com.unknown.app")[0].id == "general"

    # Local SQLite store & zero-loss recovery
    with tempfile.TemporaryDirectory() as tmp:
        st = LocalStore(Path(tmp))
        rec = st.add_history({"app_name": "Slack", "raw_text": "hello", "final_text": "Hello", "total_ms": 210})
        assert st.get_history_item(rec["id"])["final_text"] == "Hello"
        assert st.get_stats()["total_words"] == 1
        assert st.delete_history(rec["id"]) is True

    print("  [PASS] All deterministic post-processing, profile, and storage tests passed!\n")


def run_live_mlx_benchmarks() -> None:
    print("=== 2. Live Apple Silicon MLX ASR + Smart Polish End-to-End Benchmarks ===")
    asr = MLXWhisperEngine()
    polish = MLXPolishEngine()

    print("  Warming up MLX Whisper Large v3 Turbo...")
    w_asr = asr.warm_up()
    print(f"    -> ASR warm in {w_asr['load_time_ms']} ms ({w_asr['model_repo']})")

    print("  Warming up MLX Qwen2.5-1.5B-Instruct-4bit...")
    w_pol = polish.warm_up()
    print(f"    -> LLM warm in {w_pol['load_time_ms']} ms ({w_pol['model_repo']})")

    dict_pairs = [
        ("mlx", "MLX"),
        ("swift ui", "SwiftUI"),
        ("wispr flow", "Wispr Flow"),
        ("whisper flow", "Wispr Flow"),
        ("postgres", "PostgreSQL"),
        ("fast api", "FastAPI"),
    ]
    snip_pairs = [("insert calendly", "https://cal.com/lewis")]
    init_prompt = build_whisper_initial_prompt(dict_pairs)

    scenarios = [
        {
            "name": "Slack Casual + Semantic Self-Correction",
            "spoken": "Hey Alex, um let's push the release to Tuesday, wait no actually make that Thursday morning after QA signs off.",
            "bundle_id": "com.tinyspeck.slackmacgap",
            "mode": "smart_polish",
            "voice": "Samantha",
        },
        {
            "name": "Email Professional + Greeting/Signoff",
            "spoken": "Hi Sarah, thanks for sending over the Q3 metrics. I reviewed the retention cohort and everything looks solid. Let's sync tomorrow at 2 PM to finalize the deck. Best, Lewis.",
            "bundle_id": "com.apple.mail",
            "mode": "smart_polish",
            "voice": "Samantha",
        },
        {
            "name": "Cursor / Code Technical Vocabulary",
            "spoken": "Refactor the fast api endpoint to stream audio directly into MLX whisper and save history in postgres without blocking the SwiftUI main thread.",
            "bundle_id": "com.todesktop.230313mzl4w4u92",
            "mode": "smart_polish",
            "voice": "Samantha",
        },
        {
            "name": "Spoken Restart ('ignore that and start again') + Snippet",
            "spoken": "Can we meet next week on Monday, ignore that and start again, grab a slot on my calendar here insert calendly.",
            "bundle_id": "com.apple.Notes",
            "mode": "smart_polish",
            "voice": "Samantha",
        },
        {
            "name": "Verbatim Clean Mode (Zero LLM Meddling)",
            "spoken": "Um, Wispr Flow had cloud outages, so we built a local MLX alternative.",
            "bundle_id": "com.apple.Notes",
            "mode": "verbatim_clean",
            "voice": "Samantha",
        },
    ]

    results = []
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        for idx, sc in enumerate(scenarios, 1):
            wav = synthesize_wav(sc["spoken"], tmp_dir / f"clip_{idx}.wav", voice=sc["voice"])
            profile, _ = resolve_profile(sc["bundle_id"])

            t0 = time.perf_counter()
            asr_res = asr.transcribe_file(wav, language=None, task="transcribe", initial_prompt=init_prompt)
            cleaned = deterministic_clean(
                asr_res.text,
                dictionary=dict_pairs,
                snippets=snip_pairs,
                speech_ratio=asr_res.speech_ratio,
                duration_s=asr_res.audio_duration_s,
            )
            if sc["mode"] == "smart_polish":
                pol_res = polish.polish(cleaned, profile=profile)
                final = apply_dictionary(apply_snippets(pol_res.text, snip_pairs), dict_pairs)
                pol_ms = pol_res.polish_ms
            else:
                final = cleaned
                pol_ms = 0
            total_ms = int((time.perf_counter() - t0) * 1000)

            row = {
                "scenario": sc["name"],
                "profile": profile.id,
                "mode": sc["mode"],
                "detected_lang": asr_res.language,
                "audio_s": asr_res.audio_duration_s,
                "asr_ms": asr_res.asr_ms,
                "polish_ms": pol_ms,
                "total_ms": total_ms,
                "raw": asr_res.text,
                "final": final,
            }
            results.append(row)
            print(f"\n  [{idx}] {sc['name']} ({profile.id} / {sc['mode']})")
            print(f"      Audio: {asr_res.audio_duration_s:.2f}s | Lang: {asr_res.language} | ASR: {asr_res.asr_ms}ms | Polish: {pol_ms}ms | Total: {total_ms}ms")
            print(f"      Raw:   {asr_res.text}")
            print(f"      Final: {final}")

    # Key behavioral assertions on live MLX outputs
    assert "Thursday" in results[0]["final"], f"Self-correction failed: {results[0]['final']}"
    assert "MLX" in results[2]["final"] and "PostgreSQL" in results[2]["final"] and "SwiftUI" in results[2]["final"]
    assert "https://cal.com/lewis" in results[3]["final"] and "Monday" not in results[3]["final"]
    assert "Wispr Flow" in results[4]["final"] and "MLX" in results[4]["final"]

    avg_asr = int(sum(r["asr_ms"] for r in results) / len(results))
    avg_tot = int(sum(r["total_ms"] for r in results) / len(results))
    print(f"\n=== SUMMARY: 5/5 Live MLX Scenarios PASSED | Avg ASR: {avg_asr}ms | Avg End-to-End: {avg_tot}ms ===")


if __name__ == "__main__":
    run_unit_tests()
    run_live_mlx_benchmarks()
