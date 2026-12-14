from __future__ import annotations

import os
import sqlite3
import threading
import time
import uuid
from pathlib import Path
from typing import Dict, List, Optional, Tuple


DEFAULT_DATA_DIR = Path.home() / "Library" / "Application Support" / "Cadence"


class LocalStore:
    """100% local SQLite persistence for zero-loss dictation history, dictionary, snippets & overrides."""

    def __init__(self, data_dir: Optional[Path] = None) -> None:
        self.data_dir = Path(data_dir or os.environ.get("CADENCE_DATA_DIR", DEFAULT_DATA_DIR))
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.recordings_dir = self.data_dir / "recordings"
        self.recordings_dir.mkdir(parents=True, exist_ok=True)
        self.db_path = self.data_dir / "cadence.db"
        self._lock = threading.Lock()
        self._init_db()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(str(self.db_path), check_same_thread=False)
        conn.row_factory = sqlite3.Row
        return conn

    def _init_db(self) -> None:
        with self._lock, self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS history (
                    id TEXT PRIMARY KEY,
                    created_at REAL NOT NULL,
                    app_bundle_id TEXT DEFAULT '',
                    app_name TEXT DEFAULT '',
                    profile_id TEXT DEFAULT 'general',
                    mode TEXT DEFAULT 'smart_polish',
                    model_asr TEXT DEFAULT '',
                    model_polish TEXT DEFAULT '',
                    language TEXT DEFAULT '',
                    audio_path TEXT DEFAULT '',
                    audio_duration_s REAL DEFAULT 0.0,
                    raw_text TEXT DEFAULT '',
                    final_text TEXT DEFAULT '',
                    word_count INTEGER DEFAULT 0,
                    asr_ms INTEGER DEFAULT 0,
                    polish_ms INTEGER DEFAULT 0,
                    total_ms INTEGER DEFAULT 0,
                    status TEXT DEFAULT 'completed'
                );

                CREATE TABLE IF NOT EXISTS dictionary (
                    id TEXT PRIMARY KEY,
                    spoken TEXT NOT NULL,
                    replacement TEXT NOT NULL,
                    enabled INTEGER DEFAULT 1
                );

                CREATE TABLE IF NOT EXISTS snippets (
                    id TEXT PRIMARY KEY,
                    trigger TEXT NOT NULL,
                    expansion TEXT NOT NULL,
                    enabled INTEGER DEFAULT 1
                );

                CREATE TABLE IF NOT EXISTS app_overrides (
                    bundle_id TEXT PRIMARY KEY,
                    profile_id TEXT NOT NULL,
                    custom_prompt TEXT DEFAULT ''
                );
                """
            )
            # Seed helpful starter dictionary entries once if completely empty
            cur = conn.execute("SELECT COUNT(*) AS c FROM dictionary")
            if cur.fetchone()["c"] == 0:
                starter_terms = [
                    ("mlx", "MLX"),
                    ("swift ui", "SwiftUI"),
                    ("wispr flow", "Wispr Flow"),
                    ("whisper flow", "Wispr Flow"),
                    ("postgres", "PostgreSQL"),
                    ("github", "GitHub"),
                    ("kubernetes", "Kubernetes"),
                    ("claude code", "Claude Code"),
                ]
                for spoken, rep in starter_terms:
                    conn.execute(
                        "INSERT INTO dictionary (id, spoken, replacement, enabled) VALUES (?, ?, ?, 1)",
                        (str(uuid.uuid4()), spoken, rep),
                    )
            conn.commit()

    # --- History ---
    def add_history(self, record: Dict) -> Dict:
        rec_id = record.get("id") or str(uuid.uuid4())
        created_at = record.get("created_at") or time.time()
        final_text = record.get("final_text", "")
        word_count = len(final_text.split()) if final_text.strip() else 0
        row = {
            "id": rec_id,
            "created_at": created_at,
            "app_bundle_id": record.get("app_bundle_id", ""),
            "app_name": record.get("app_name", ""),
            "profile_id": record.get("profile_id", "general"),
            "mode": record.get("mode", "smart_polish"),
            "model_asr": record.get("model_asr", ""),
            "model_polish": record.get("model_polish", ""),
            "language": record.get("language", ""),
            "audio_path": record.get("audio_path", ""),
            "audio_duration_s": float(record.get("audio_duration_s", 0.0)),
            "raw_text": record.get("raw_text", ""),
            "final_text": final_text,
            "word_count": word_count,
            "asr_ms": int(record.get("asr_ms", 0)),
            "polish_ms": int(record.get("polish_ms", 0)),
            "total_ms": int(record.get("total_ms", 0)),
            "status": record.get("status", "completed"),
        }
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                INSERT INTO history (
                    id, created_at, app_bundle_id, app_name, profile_id, mode,
                    model_asr, model_polish, language, audio_path, audio_duration_s,
                    raw_text, final_text, word_count, asr_ms, polish_ms, total_ms, status
                ) VALUES (
                    :id, :created_at, :app_bundle_id, :app_name, :profile_id, :mode,
                    :model_asr, :model_polish, :language, :audio_path, :audio_duration_s,
                    :raw_text, :final_text, :word_count, :asr_ms, :polish_ms, :total_ms, :status
                )
                """,
                row,
            )
            conn.commit()
        return row

    def update_history(self, rec_id: str, updates: Dict) -> Optional[Dict]:
        if not updates:
            return self.get_history_item(rec_id)
        allowed = {
            "mode",
            "profile_id",
            "model_asr",
            "model_polish",
            "language",
            "raw_text",
            "final_text",
            "word_count",
            "asr_ms",
            "polish_ms",
            "total_ms",
            "status",
        }
        filtered = {k: v for k, v in updates.items() if k in allowed}
        if "final_text" in filtered:
            filtered["word_count"] = len(filtered["final_text"].split()) if filtered["final_text"].strip() else 0
        if not filtered:
            return self.get_history_item(rec_id)
        sets = ", ".join(f"{k} = :{k}" for k in filtered)
        filtered["id"] = rec_id
        with self._lock, self._connect() as conn:
            conn.execute(f"UPDATE history SET {sets} WHERE id = :id", filtered)
            conn.commit()
        return self.get_history_item(rec_id)

    def get_history_item(self, rec_id: str) -> Optional[Dict]:
        with self._lock, self._connect() as conn:
            row = conn.execute("SELECT * FROM history WHERE id = ?", (rec_id,)).fetchone()
            return dict(row) if row else None

    def list_history(self, limit: int = 100, query: str = "") -> List[Dict]:
        with self._lock, self._connect() as conn:
            if query.strip():
                like = f"%{query.strip()}%"
                rows = conn.execute(
                    """
                    SELECT * FROM history
                    WHERE final_text LIKE ? OR raw_text LIKE ? OR app_name LIKE ?
                    ORDER BY created_at DESC LIMIT ?
                    """,
                    (like, like, like, limit),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM history ORDER BY created_at DESC LIMIT ?",
                    (limit,),
                ).fetchall()
            return [dict(r) for r in rows]

    def delete_history(self, rec_id: str) -> bool:
        item = self.get_history_item(rec_id)
        with self._lock, self._connect() as conn:
            cur = conn.execute("DELETE FROM history WHERE id = ?", (rec_id,))
            conn.commit()
            deleted = cur.rowcount > 0
        if deleted and item and item.get("audio_path"):
            try:
                p = Path(item["audio_path"])
                if p.exists() and self.recordings_dir in p.parents:
                    p.unlink()
            except OSError:
                pass
        return deleted

    def get_stats(self) -> Dict:
        with self._lock, self._connect() as conn:
            row = conn.execute(
                """
                SELECT
                    COUNT(*) AS total_dictations,
                    COALESCE(SUM(word_count), 0) AS total_words,
                    COALESCE(SUM(audio_duration_s), 0.0) AS total_audio_s,
                    COALESCE(AVG(CASE WHEN total_ms > 0 THEN total_ms END), 0.0) AS avg_total_ms,
                    COALESCE(AVG(CASE WHEN asr_ms > 0 THEN asr_ms END), 0.0) AS avg_asr_ms,
                    COALESCE(AVG(CASE WHEN polish_ms > 0 THEN polish_ms END), 0.0) AS avg_polish_ms
                FROM history
                WHERE status != 'cancelled'
                """
            ).fetchone()
            return {
                "total_dictations": int(row["total_dictations"]),
                "total_words": int(row["total_words"]),
                "total_audio_s": round(float(row["total_audio_s"]), 1),
                "avg_total_ms": int(round(float(row["avg_total_ms"]))),
                "avg_asr_ms": int(round(float(row["avg_asr_ms"]))),
                "avg_polish_ms": int(round(float(row["avg_polish_ms"]))),
            }

    # --- Dictionary ---
    def list_dictionary(self) -> List[Dict]:
        with self._lock, self._connect() as conn:
            rows = conn.execute("SELECT * FROM dictionary ORDER BY spoken ASC").fetchall()
            return [dict(r) for r in rows]

    def active_dictionary_pairs(self) -> List[Tuple[str, str]]:
        with self._lock, self._connect() as conn:
            rows = conn.execute(
                "SELECT spoken, replacement FROM dictionary WHERE enabled = 1"
            ).fetchall()
            return [(r["spoken"], r["replacement"]) for r in rows]

    def add_dictionary(self, spoken: str, replacement: str) -> Dict:
        item = {"id": str(uuid.uuid4()), "spoken": spoken.strip(), "replacement": replacement.strip(), "enabled": 1}
        with self._lock, self._connect() as conn:
            conn.execute(
                "INSERT INTO dictionary (id, spoken, replacement, enabled) VALUES (:id, :spoken, :replacement, :enabled)",
                item,
            )
            conn.commit()
        return item

    def delete_dictionary(self, item_id: str) -> bool:
        with self._lock, self._connect() as conn:
            cur = conn.execute("DELETE FROM dictionary WHERE id = ?", (item_id,))
            conn.commit()
            return cur.rowcount > 0

    # --- Snippets ---
    def list_snippets(self) -> List[Dict]:
        with self._lock, self._connect() as conn:
            rows = conn.execute("SELECT * FROM snippets ORDER BY trigger ASC").fetchall()
            return [dict(r) for r in rows]

    def active_snippet_pairs(self) -> List[Tuple[str, str]]:
        with self._lock, self._connect() as conn:
            rows = conn.execute(
                "SELECT trigger, expansion FROM snippets WHERE enabled = 1"
            ).fetchall()
            return [(r["trigger"], r["expansion"]) for r in rows]

    def add_snippet(self, trigger: str, expansion: str) -> Dict:
        item = {"id": str(uuid.uuid4()), "trigger": trigger.strip(), "expansion": expansion.strip(), "enabled": 1}
        with self._lock, self._connect() as conn:
            conn.execute(
                "INSERT INTO snippets (id, trigger, expansion, enabled) VALUES (:id, :trigger, :expansion, :enabled)",
                item,
            )
            conn.commit()
        return item

    def delete_snippet(self, item_id: str) -> bool:
        with self._lock, self._connect() as conn:
            cur = conn.execute("DELETE FROM snippets WHERE id = ?", (item_id,))
            conn.commit()
            return cur.rowcount > 0

    # --- App Profile Overrides ---
    def list_app_overrides(self) -> Dict[str, Dict[str, str]]:
        with self._lock, self._connect() as conn:
            rows = conn.execute("SELECT bundle_id, profile_id, custom_prompt FROM app_overrides").fetchall()
            return {
                r["bundle_id"]: {"profile_id": r["profile_id"], "custom_prompt": r["custom_prompt"]}
                for r in rows
            }

    def upsert_app_override(self, bundle_id: str, profile_id: str, custom_prompt: str = "") -> Dict:
        with self._lock, self._connect() as conn:
            conn.execute(
                """
                INSERT INTO app_overrides (bundle_id, profile_id, custom_prompt)
                VALUES (?, ?, ?)
                ON CONFLICT(bundle_id) DO UPDATE SET
                    profile_id = excluded.profile_id,
                    custom_prompt = excluded.custom_prompt
                """,
                (bundle_id.strip(), profile_id.strip(), custom_prompt.strip()),
            )
            conn.commit()
        return {"bundle_id": bundle_id.strip(), "profile_id": profile_id.strip(), "custom_prompt": custom_prompt.strip()}

    def delete_app_override(self, bundle_id: str) -> bool:
        with self._lock, self._connect() as conn:
            cur = conn.execute("DELETE FROM app_overrides WHERE bundle_id = ?", (bundle_id,))
            conn.commit()
            return cur.rowcount > 0
