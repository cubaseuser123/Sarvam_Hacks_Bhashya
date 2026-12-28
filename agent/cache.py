import logging
from pathlib import Path

DEFAULT_CACHE_DIR = Path("data/audio_cache")

logger = logging.getLogger(__name__)


def _safe(part):
    text = str(part or "").strip()
    for ch in ("/", "\\", ":", " "):
        text = text.replace(ch, "_")
    return text


def prose_cache_path(cache_dir, book_id, chapter_idx, block_id, voice, pace, pitch=0.0, language="en-IN"):
    lang_suffix = ""
    if language and language != "en-IN":
        lang_suffix = f"_{_safe(language)}"
    name = (
        f"{_safe(book_id)}_ch{chapter_idx}_{_safe(block_id)}"
        f"_{_safe(voice)}_p{pace:.2f}_pt{pitch:.2f}{lang_suffix}.pcm"
    )
    return Path(cache_dir) / name


def zoom_cache_path(cache_dir, book_id, chapter_idx, block_id, zoom_level, voice, language, pitch=0.0, pace=1.0):
    pace_suffix = ""
    if abs(float(pace) - 1.0) > 0.001:
        pace_suffix = f"_p{pace:.2f}"
    name = (
        f"{_safe(book_id)}_ch{chapter_idx}_{_safe(block_id)}"
        f"_z{zoom_level}_{_safe(voice)}_{_safe(language)}_pt{pitch:.2f}{pace_suffix}.pcm"
    )
    return Path(cache_dir) / name


def read_cache(path):
    try:
        if path.exists():
            data = path.read_bytes()
            if data:
                return data
    except OSError as exc:
        logger.warning("Cache read failed for %s: %s", path, exc)
    return None


def write_cache(path, pcm):
    if not pcm:
        return
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(pcm)
    except OSError as exc:
        logger.warning("Cache write failed for %s: %s", path, exc)
