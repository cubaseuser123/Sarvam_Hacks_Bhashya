"""Runtime settings. Everything is env-var driven with local-dev defaults."""
from __future__ import annotations

import os
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]


def _as_bool(raw: str) -> bool:
    return raw.strip().lower() in {"1", "true", "yes", "on"}


def _resolve_path(raw: str) -> Path:
    path = Path(raw).expanduser()
    return path if path.is_absolute() else REPO_ROOT / path


@dataclass(frozen=True)
class Settings:
    db_path: Path
    upload_dir: Path
    cors_origins: tuple[str, ...]
    seed_demo: bool
    max_upload_mb: int
    stub_prep_delay: float


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    origins_raw = os.getenv("BHASHYA_CORS_ORIGINS", "*")
    origins = tuple(o.strip() for o in origins_raw.split(",") if o.strip()) or ("*",)
    return Settings(
        db_path=_resolve_path(os.getenv("BHASHYA_DB_PATH", "data/bhashya.db")),
        upload_dir=_resolve_path(os.getenv("BHASHYA_UPLOAD_DIR", "data/uploads")),
        cors_origins=origins,
        seed_demo=_as_bool(os.getenv("BHASHYA_SEED_DEMO", "true")),
        max_upload_mb=int(os.getenv("BHASHYA_MAX_UPLOAD_MB", "50")),
        stub_prep_delay=float(os.getenv("BHASHYA_STUB_PREP_DELAY", "0.4")),
    )
