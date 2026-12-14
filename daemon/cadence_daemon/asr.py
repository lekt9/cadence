from __future__ import annotations

import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Optional, Tuple

import mlx.core as mx
import mlx_whisper
import numpy as np
import soundfile as sf


AVAILABLE_ASR_MODELS: Dict[str, Dict[str, str]] = {
    "accurate": {
        "id": "accurate",
        "repo": "mlx-community/whisper-large-v3-turbo",
        "label": "Whisper Large v3 Turbo (MLX)",
        "size": "1.6 GB",
        "description": "Best first-pass accuracy & multilingual auto-detection on Apple Silicon.",
    },
    "fast": {
        "id": "fast",
        "repo": "mlx-community/whisper-small-mlx",
        "label": "Whisper Small (MLX)",
        "size": "480 MB",
        "description": "Ultra-fast, lightweight local model for instant low-RAM dictation.",
    },
}

DEFAULT_ASR_REPO = AVAILABLE_ASR_MODELS["accurate"]["repo"]
SAMPLE_RATE = 16000


@dataclass
class ASRResult:
    text: str
    language: str
    audio_duration_s: float
    speech_ratio: float
    asr_ms: int
    model_repo: str


def _load_mono_16k(audio_path: str | Path) -> Tuple[np.ndarray, float]:
    """Load WAV/audio file into float32 mono 16kHz numpy array without spawning ffmpeg."""
    data, sr = sf.read(str(audio_path), dtype="float32", always_2d=False)
    if data.ndim == 2:
        data = data.mean(axis=1)
    if sr != SAMPLE_RATE and len(data) > 0:
        # Fast high-quality polyphase/linear resample to 16kHz
        from scipy.signal import resample_poly
        from math import gcd

        g = gcd(sr, SAMPLE_RATE)
        data = resample_poly(data, SAMPLE_RATE // g, sr // g).astype(np.float32)
    duration_s = float(len(data)) / SAMPLE_RATE
    return np.ascontiguousarray(data, dtype=np.float32), duration_s


def _energy_vad_trim(
    audio: np.ndarray,
    frame_ms: int = 30,
    rms_threshold: float = 0.008,
    pad_ms: int = 250,
) -> Tuple[np.ndarray, float]:
    """Trim leading/trailing silence and return (trimmed_audio, speech_ratio)."""
    if len(audio) == 0:
        return audio, 0.0
    frame_len = int(SAMPLE_RATE * frame_ms / 1000)
    n_frames = len(audio) // frame_len
    if n_frames == 0:
        rms = float(np.sqrt(np.mean(audio ** 2)))
        return audio, 1.0 if rms >= rms_threshold else 0.0

    frames = audio[: n_frames * frame_len].reshape(n_frames, frame_len)
    rms = np.sqrt(np.mean(frames ** 2, axis=1))
    # Adaptive floor so quiet microphones still pass cleanly while pure room noise is trimmed
    peak = float(np.max(rms)) if len(rms) else 0.0
    if peak < 0.003:
        return np.zeros(0, dtype=np.float32), 0.0
    effective_thresh = min(rms_threshold, max(0.003, peak * 0.08))
    voiced = rms >= effective_thresh
    speech_ratio = float(np.mean(voiced))

    voiced_idx = np.where(voiced)[0]
    if len(voiced_idx) == 0:
        return np.zeros(0, dtype=np.float32), 0.0

    pad_frames = max(1, pad_ms // frame_ms)
    start_frame = max(0, int(voiced_idx[0]) - pad_frames)
    end_frame = min(n_frames, int(voiced_idx[-1]) + 1 + pad_frames)
    trimmed = audio[start_frame * frame_len : end_frame * frame_len]
    return np.ascontiguousarray(trimmed, dtype=np.float32), speech_ratio


class MLXWhisperEngine:
    """Thread-safe warm MLX Whisper engine running on Apple Silicon Metal GPU."""

    def __init__(self, model_repo: str = DEFAULT_ASR_REPO) -> None:
        self.model_repo = model_repo
        self.is_loaded = False
        self.load_error: Optional[str] = None
        self.load_time_ms: int = 0
        self._lock = threading.Lock()

    def warm_up(self, model_repo: Optional[str] = None) -> Dict:
        with self._lock:
            if model_repo and model_repo != self.model_repo:
                self.model_repo = model_repo
                self.is_loaded = False
            t0 = time.perf_counter()
            try:
                # 0.4s silent float32 array pre-loads weights into ModelHolder & compiles Metal kernels
                dummy = np.zeros(int(SAMPLE_RATE * 0.4), dtype=np.float32)
                mlx_whisper.transcribe(
                    dummy,
                    path_or_hf_repo=self.model_repo,
                    temperature=0.0,
                    condition_on_previous_text=False,
                    verbose=None,
                )
                mx.eval(mx.array([0.0]))
                self.is_loaded = True
                self.load_error = None
                self.load_time_ms = int((time.perf_counter() - t0) * 1000)
                return {"ok": True, "model_repo": self.model_repo, "load_time_ms": self.load_time_ms}
            except Exception as exc:
                self.load_error = str(exc)
                self.is_loaded = False
                raise

    def transcribe_file(
        self,
        audio_path: str | Path,
        language: Optional[str] = None,
        task: str = "transcribe",
        initial_prompt: Optional[str] = None,
        model_repo: Optional[str] = None,
    ) -> ASRResult:
        audio, duration_s = _load_mono_16k(audio_path)
        trimmed, speech_ratio = _energy_vad_trim(audio)
        target_repo = model_repo or self.model_repo

        if len(trimmed) < int(SAMPLE_RATE * 0.12) or speech_ratio == 0.0:
            return ASRResult(
                text="",
                language=language or "",
                audio_duration_s=duration_s,
                speech_ratio=speech_ratio,
                asr_ms=0,
                model_repo=target_repo,
            )

        with self._lock:
            self.model_repo = target_repo
            t0 = time.perf_counter()
            decode_opts: Dict = {
                "task": task if task in ("transcribe", "translate") else "transcribe",
            }
            if language and language.lower() not in ("auto", "none", ""):
                decode_opts["language"] = language.lower()

            result = mlx_whisper.transcribe(
                trimmed,
                path_or_hf_repo=target_repo,
                temperature=0.0,
                no_speech_threshold=0.6,
                compression_ratio_threshold=2.4,
                condition_on_previous_text=False,
                initial_prompt=initial_prompt or None,
                verbose=None,
                **decode_opts,
            )
            elapsed_ms = int((time.perf_counter() - t0) * 1000)
            self.is_loaded = True
            self.load_error = None

        text = (result.get("text") or "").strip()
        detected_lang = str(result.get("language") or language or "")
        return ASRResult(
            text=text,
            language=detected_lang,
            audio_duration_s=round(duration_s, 2),
            speech_ratio=round(speech_ratio, 3),
            asr_ms=elapsed_ms,
            model_repo=target_repo,
        )
