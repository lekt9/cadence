from __future__ import annotations

import os
import platform
import threading
import time
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Dict, List, Optional

# Default HF_HOME into local Application Support so broken external symlinks never block offline MLX loading
if not os.environ.get("HF_HOME"):
    _default_hf = Path.home() / "Library" / "Application Support" / "Cadence" / "hf-cache"
    _default_hf.mkdir(parents=True, exist_ok=True)
    os.environ["HF_HOME"] = str(_default_hf)

import mlx.core as mx
import uvicorn
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

from .asr import AVAILABLE_ASR_MODELS, DEFAULT_ASR_REPO, MLXWhisperEngine
from .polish import DEFAULT_POLISH_REPO, MLXPolishEngine
from .postprocess import (
    apply_dictionary,
    apply_snippets,
    build_whisper_initial_prompt,
    deterministic_clean,
)
from .profiles import list_profiles, resolve_profile
from .storage import LocalStore


HOST = "127.0.0.1"
PORT = int(os.environ.get("CADENCE_PORT", "18421"))

store = LocalStore()
asr_engine = MLXWhisperEngine(os.environ.get("CADENCE_ASR_MODEL", DEFAULT_ASR_REPO))
polish_engine = MLXPolishEngine(os.environ.get("CADENCE_POLISH_MODEL", DEFAULT_POLISH_REPO))
warmup_state = {"status": "idle", "started_at": None, "completed_at": None, "error": None}


def _background_warmup() -> None:
    warmup_state["status"] = "warming"
    warmup_state["started_at"] = time.time()
    warmup_state["error"] = None
    try:
        asr_engine.warm_up()
        if os.environ.get("CADENCE_PRELOAD_LLM", "1") == "1":
            polish_engine.warm_up()
        warmup_state["status"] = "ready"
        warmup_state["completed_at"] = time.time()
    except Exception as exc:
        warmup_state["status"] = "error"
        warmup_state["error"] = str(exc)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    if os.environ.get("CADENCE_AUTO_WARMUP", "1") == "1":
        threading.Thread(target=_background_warmup, daemon=True).start()
    yield


app = FastAPI(title="Cadence Local MLX Daemon", version="0.1.0", lifespan=lifespan)


class TranscribeRequest(BaseModel):
    audio_path: str
    mode: str = Field(default="smart_polish", pattern="^(smart_polish|verbatim_clean|raw)$")
    app_bundle_id: Optional[str] = ""
    app_name: Optional[str] = ""
    language: Optional[str] = None  # None or "auto" -> multilingual auto-detect
    task: str = Field(default="transcribe", pattern="^(transcribe|translate)$")
    asr_model: Optional[str] = None
    selected_text: Optional[str] = None
    save_history: bool = True


class ReprocessRequest(BaseModel):
    mode: str = Field(default="smart_polish", pattern="^(smart_polish|verbatim_clean|raw)$")
    profile_id: Optional[str] = None
    language: Optional[str] = None
    asr_model: Optional[str] = None


class CancelledRecordingRequest(BaseModel):
    audio_path: str
    audio_duration_s: float = 0.0
    app_bundle_id: Optional[str] = ""
    app_name: Optional[str] = ""


class DictionaryCreate(BaseModel):
    spoken: str
    replacement: str


class SnippetCreate(BaseModel):
    trigger: str
    expansion: str


class AppOverrideUpsert(BaseModel):
    bundle_id: str
    profile_id: str
    custom_prompt: str = ""


class ModelSwitchRequest(BaseModel):
    asr_model: Optional[str] = None
    polish_model: Optional[str] = None
    unload_polish: bool = False


def _run_pipeline(
    audio_path: str,
    mode: str,
    app_bundle_id: str,
    app_name: str,
    language: Optional[str],
    task: str,
    asr_model: Optional[str],
    selected_text: Optional[str] = None,
    forced_profile_id: Optional[str] = None,
) -> Dict:
    t_total = time.perf_counter()
    p = Path(audio_path)
    if not p.exists():
        raise HTTPException(status_code=404, detail=f"Audio file not found: {audio_path}")

    dictionary_pairs = store.active_dictionary_pairs()
    snippet_pairs = store.active_snippet_pairs()
    overrides = store.list_app_overrides()

    if forced_profile_id:
        from .profiles import BUILTIN_PROFILES

        profile = BUILTIN_PROFILES.get(forced_profile_id, BUILTIN_PROFILES["general"])
        custom_prompt = None
    else:
        profile, custom_prompt = resolve_profile(app_bundle_id, app_name, overrides)

    initial_prompt = build_whisper_initial_prompt(dictionary_pairs)
    asr_res = asr_engine.transcribe_file(
        audio_path=p,
        language=language,
        task=task,
        initial_prompt=initial_prompt,
        model_repo=asr_model,
    )

    raw_text = asr_res.text
    polish_ms = 0
    used_llm = False
    fallback_reason = None

    if not raw_text:
        final_text = ""
    elif mode == "raw":
        final_text = raw_text
    else:
        cleaned = deterministic_clean(
            raw_text,
            dictionary=dictionary_pairs,
            snippets=snippet_pairs,
            speech_ratio=asr_res.speech_ratio,
            duration_s=asr_res.audio_duration_s,
            remove_fillers=True,
        )
        if mode == "verbatim_clean" or not cleaned:
            final_text = cleaned
        else:
            pol_res = polish_engine.polish(
                clean_text=cleaned,
                profile=profile,
                custom_prompt=custom_prompt,
                selected_text=selected_text,
            )
            # Re-enforce exact dictionary casing & snippets after LLM pass
            final_text = apply_dictionary(
                apply_snippets(pol_res.text, snippet_pairs),
                dictionary_pairs,
            )
            polish_ms = pol_res.polish_ms
            used_llm = pol_res.used_llm
            fallback_reason = pol_res.fallback_reason

    total_ms = int((time.perf_counter() - t_total) * 1000)
    return {
        "raw_text": raw_text,
        "final_text": final_text,
        "language": asr_res.language,
        "audio_duration_s": asr_res.audio_duration_s,
        "speech_ratio": asr_res.speech_ratio,
        "profile_id": profile.id,
        "profile_name": profile.name,
        "mode": mode,
        "model_asr": asr_res.model_repo,
        "model_polish": polish_engine.model_repo if used_llm else "",
        "asr_ms": asr_res.asr_ms,
        "polish_ms": polish_ms,
        "total_ms": total_ms,
        "used_llm": used_llm,
        "fallback_reason": fallback_reason,
    }


@app.get("/health")
def health() -> Dict:
    return {
        "ok": True,
        "privacy": "100% local (127.0.0.1 loopback only, zero network telemetry)",
        "platform": platform.machine(),
        "mlx_device": str(mx.default_device()),
        "warmup": warmup_state,
        "asr": {
            "model": asr_engine.model_repo,
            "loaded": asr_engine.is_loaded,
            "load_time_ms": asr_engine.load_time_ms,
            "error": asr_engine.load_error,
            "available": list(AVAILABLE_ASR_MODELS.values()),
        },
        "polish": {
            "model": polish_engine.model_repo,
            "loaded": polish_engine.is_loaded,
            "load_time_ms": polish_engine.load_time_ms,
            "error": polish_engine.load_error,
        },
        "stats": store.get_stats(),
        "recordings_dir": str(store.recordings_dir),
    }


@app.post("/warmup")
def warmup(load_polish: bool = True) -> Dict:
    asr_info = asr_engine.warm_up()
    pol_info = polish_engine.warm_up() if load_polish else {"ok": True, "skipped": True}
    warmup_state["status"] = "ready"
    warmup_state["completed_at"] = time.time()
    return {"ok": True, "asr": asr_info, "polish": pol_info}


@app.post("/transcribe")
def transcribe(req: TranscribeRequest) -> Dict:
    result = _run_pipeline(
        audio_path=req.audio_path,
        mode=req.mode,
        app_bundle_id=req.app_bundle_id or "",
        app_name=req.app_name or "",
        language=req.language,
        task=req.task,
        asr_model=req.asr_model,
        selected_text=req.selected_text,
    )
    history_id = ""
    if req.save_history:
        rec = store.add_history(
            {
                "id": str(uuid.uuid4()),
                "app_bundle_id": req.app_bundle_id or "",
                "app_name": req.app_name or "",
                "profile_id": result["profile_id"],
                "mode": req.mode,
                "model_asr": result["model_asr"],
                "model_polish": result["model_polish"],
                "language": result["language"],
                "audio_path": req.audio_path,
                "audio_duration_s": result["audio_duration_s"],
                "raw_text": result["raw_text"],
                "final_text": result["final_text"],
                "asr_ms": result["asr_ms"],
                "polish_ms": result["polish_ms"],
                "total_ms": result["total_ms"],
                "status": "completed" if result["final_text"] else "empty",
            }
        )
        history_id = rec["id"]
    result["history_id"] = history_id
    return result


@app.post("/reprocess/{history_id}")
def reprocess(history_id: str, req: ReprocessRequest) -> Dict:
    item = store.get_history_item(history_id)
    if not item:
        raise HTTPException(status_code=404, detail="History record not found")
    if not item.get("audio_path") or not Path(item["audio_path"]).exists():
        raise HTTPException(status_code=400, detail="Original audio file no longer exists on disk")

    result = _run_pipeline(
        audio_path=item["audio_path"],
        mode=req.mode,
        app_bundle_id=item.get("app_bundle_id", ""),
        app_name=item.get("app_name", ""),
        language=req.language,
        task="transcribe",
        asr_model=req.asr_model,
        forced_profile_id=req.profile_id,
    )
    updated = store.update_history(
        history_id,
        {
            "mode": req.mode,
            "profile_id": result["profile_id"],
            "model_asr": result["model_asr"],
            "model_polish": result["model_polish"],
            "language": result["language"],
            "raw_text": result["raw_text"],
            "final_text": result["final_text"],
            "asr_ms": result["asr_ms"],
            "polish_ms": result["polish_ms"],
            "total_ms": result["total_ms"],
            "status": "completed" if result["final_text"] else "empty",
        },
    )
    result["history_id"] = history_id
    result["record"] = updated
    return result


@app.post("/history/cancelled")
def record_cancelled(req: CancelledRecordingRequest) -> Dict:
    rec = store.add_history(
        {
            "app_bundle_id": req.app_bundle_id or "",
            "app_name": req.app_name or "",
            "profile_id": resolve_profile(req.app_bundle_id, req.app_name)[0].id,
            "mode": "cancelled",
            "audio_path": req.audio_path,
            "audio_duration_s": req.audio_duration_s,
            "raw_text": "",
            "final_text": "",
            "status": "cancelled",
        }
    )
    return rec


@app.get("/history")
def get_history(limit: int = 100, q: str = "") -> Dict:
    return {"items": store.list_history(limit=limit, query=q), "stats": store.get_stats()}


@app.delete("/history/{history_id}")
def delete_history(history_id: str) -> Dict:
    ok = store.delete_history(history_id)
    if not ok:
        raise HTTPException(status_code=404, detail="History record not found")
    return {"ok": True}


@app.get("/dictionary")
def get_dictionary() -> Dict:
    return {"items": store.list_dictionary()}


@app.post("/dictionary")
def add_dictionary(req: DictionaryCreate) -> Dict:
    if not req.spoken.strip() or not req.replacement.strip():
        raise HTTPException(status_code=400, detail="Both spoken and replacement are required")
    return store.add_dictionary(req.spoken, req.replacement)


@app.delete("/dictionary/{item_id}")
def delete_dictionary(item_id: str) -> Dict:
    if not store.delete_dictionary(item_id):
        raise HTTPException(status_code=404, detail="Dictionary item not found")
    return {"ok": True}


@app.get("/snippets")
def get_snippets() -> Dict:
    return {"items": store.list_snippets()}


@app.post("/snippets")
def add_snippet(req: SnippetCreate) -> Dict:
    if not req.trigger.strip() or not req.expansion.strip():
        raise HTTPException(status_code=400, detail="Both trigger and expansion are required")
    return store.add_snippet(req.trigger, req.expansion)


@app.delete("/snippets/{item_id}")
def delete_snippet(item_id: str) -> Dict:
    if not store.delete_snippet(item_id):
        raise HTTPException(status_code=404, detail="Snippet not found")
    return {"ok": True}


@app.get("/profiles")
def get_profiles() -> Dict:
    return {"profiles": list_profiles(), "overrides": store.list_app_overrides()}


@app.put("/profiles/override")
def put_override(req: AppOverrideUpsert) -> Dict:
    return store.upsert_app_override(req.bundle_id, req.profile_id, req.custom_prompt)


@app.delete("/profiles/override/{bundle_id}")
def delete_override(bundle_id: str) -> Dict:
    store.delete_app_override(bundle_id)
    return {"ok": True}


@app.post("/models/switch")
def switch_models(req: ModelSwitchRequest) -> Dict:
    out: Dict = {"ok": True}
    if req.asr_model:
        repo = AVAILABLE_ASR_MODELS.get(req.asr_model, {}).get("repo", req.asr_model)
        out["asr"] = asr_engine.warm_up(repo)
    if req.unload_polish:
        polish_engine.unload()
        out["polish"] = {"unloaded": True}
    elif req.polish_model:
        out["polish"] = polish_engine.warm_up(req.polish_model)
    return out


def main() -> None:
    uvicorn.run(app, host=HOST, port=PORT, log_level="info")


if __name__ == "__main__":
    main()
