"""A one-line and a few-sentence summary of a chapter, or of one stretch of it.

Each is written by the model the first time it is asked for, then kept on disk.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os

from fastapi import APIRouter, HTTPException, Query
from sarvamai import AsyncSarvamAI

from agent.translate import language_display_name, normalize_language_tag
from backend import db
from backend.config import get_settings
from backend.services import books as books_service

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/books", tags=["summary"])

MAX_CHARS = 12000

# why: a list of chapters asks for many at once, which the model's rate limit would refuse
_gate = asyncio.Semaphore(2)


def excerpt(blocks):
    """What the blocks say, thinned evenly when there is too much for one request."""
    parts = []
    for block in blocks:
        kind = block.get("type")
        if kind in ("heading", "prose_sentence"):
            text = block.get("raw_text")
        elif kind == "diagram":
            text = (block.get("diagram_spec") or {}).get("zoom0_text")
        elif kind == "code":
            text = (block.get("code_spec") or {}).get("purpose_explanation")
        else:
            text = None
        if text and text.strip():
            parts.append(text.strip())
    step = -(-sum(len(p) + 1 for p in parts) // MAX_CHARS)
    return " ".join(parts[:: max(step, 1)])[:MAX_CHARS]


def _cache_path():
    return get_settings().db_path.parent / "summaries.json"


def _cached():
    try:
        return json.loads(_cache_path().read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def _keep(key, value):
    kept = _cached()
    kept[key] = value
    path = _cache_path()
    partial = path.with_suffix(".tmp")
    partial.write_text(json.dumps(kept, ensure_ascii=False), encoding="utf-8")
    partial.replace(path)


def _load(book_id, chapter_idx):
    # why: a connection holds the write lock until it closes, so it is closed before the model is asked
    with db.connection() as conn:
        return books_service.get_chapter_blocks(conn, book_id, chapter_idx)["blocks"]


async def write_summary(text, language):
    key = os.getenv("SARVAM_API_KEY")
    if not key:
        raise HTTPException(503, "Summaries need SARVAM_API_KEY on the server")
    prompt = (
        "Summarise this part of a book for someone choosing what to listen to. "
        "Write in " + language + ". Use only what the text says, with no markdown. "
        'Return ONLY a JSON object with the keys "short" (one sentence of at most 18 words saying what '
        'it covers) and "summary" (3 to 5 plain sentences with its main points).\n\n' + text
    )
    try:
        response = await AsyncSarvamAI(api_subscription_key=key).chat.completions(
            model="sarvam-105b-conversations",
            max_tokens=700,
            messages=[{"role": "user", "content": prompt}],
        )
        reply = response.choices[0].message.content or ""
        data, _ = json.JSONDecoder().raw_decode(reply, reply.index("{"))
        result = {"short": str(data["short"]).strip(), "summary": str(data["summary"]).strip()}
    except Exception as exc:
        logger.warning("summary failed: %s", exc)
        raise HTTPException(502, "Could not write a summary just now") from exc
    if not result["short"] or not result["summary"]:
        raise HTTPException(502, "Could not write a summary just now")
    return result


@router.get("/{book_id}/chapters/{chapter_idx}/summary")
async def chapter_summary(
    book_id: str,
    chapter_idx: int,
    start: int = Query(default=0, ge=0),
    end: int | None = Query(default=None, ge=1),
    language: str = "en-IN",
) -> dict:
    blocks = await asyncio.to_thread(_load, book_id, chapter_idx)
    text = excerpt(blocks[start:end])
    if not text:
        raise HTTPException(404, "There is nothing to summarise there")
    name = language_display_name(normalize_language_tag(language) or "en-IN")
    key = hashlib.sha1((name + "\n" + text).encode("utf-8")).hexdigest()
    async with _gate:
        found = _cached().get(key)
        if found:
            return found
        result = await write_summary(text, name)
        _keep(key, result)
    return result
