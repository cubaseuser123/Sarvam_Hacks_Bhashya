"""A one-line and a few-sentence summary of a chapter, or of one stretch of it.

Each is written by the model the first time it is asked for, then kept on disk.
There is also a spoken summary of about two minutes, as a WAV file.
"""

from __future__ import annotations

import asyncio
import collections
import hashlib
import io
import json
import logging
import os
import re
import wave

from fastapi import APIRouter, HTTPException, Query, Response
from sarvamai import AsyncSarvamAI

from agent.audio import SAMPLE_RATE, VoiceUnavailable, resolve_pitch, resolve_voices, synthesize_pcm
from agent.translate import chunk_text_for_translate, language_display_name, normalize_language_tag
from backend import db
from backend.config import get_settings
from backend.services import books as books_service

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/books", tags=["summary"])

MAX_CHARS = 12000

# why: a list of chapters asks for many at once, which the model's rate limit would refuse
_gate = asyncio.Semaphore(2)
# why: its own, so a summary someone is waiting to hear does not queue behind the list's
_voice_gate = asyncio.Semaphore(2)
# why: two requests for one recording would pay for it twice and write over each other's file
# ponytail: one lock per spoken text, never dropped; there are only as many as summaries heard
_recording = collections.defaultdict(asyncio.Lock)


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


async def write_script(text, language):
    """A summary written to be listened to."""
    key = os.getenv("SARVAM_API_KEY")
    if not key:
        raise HTTPException(503, "Summaries need SARVAM_API_KEY on the server")
    prompt = (
        "Retell this part of a book as a spoken summary of about two minutes, roughly 280 words, "
        "or shorter if the text has less to say. Write in " + language + ". Use only what the text says. "
        "Plain sentences for listening: no headings, lists, markdown or preamble.\n\n" + text
    )
    try:
        response = await AsyncSarvamAI(api_subscription_key=key).chat.completions(
            model="sarvam-105b-conversations",
            max_tokens=2000,
            messages=[{"role": "user", "content": prompt}],
        )
        reply = response.choices[0].message.content or ""
    except Exception as exc:
        logger.warning("spoken summary failed: %s", exc)
        raise HTTPException(502, "Could not write a summary just now") from exc
    reply = re.sub(r"<think>.*?</think>", "", reply, flags=re.DOTALL).replace("*", "").strip()
    if not reply:
        raise HTTPException(502, "Could not write a summary just now")
    return reply


async def speak(script, language, speaker, pace, pitch):
    """The script read aloud, as the bytes of a WAV file."""
    client = AsyncSarvamAI(api_subscription_key=os.getenv("SARVAM_API_KEY"))
    try:
        # why: one request takes only so much text
        parts = [
            await synthesize_pcm(client, piece, language=language, speaker=speaker, pace=pace, pitch=pitch)
            for piece in chunk_text_for_translate(script, 900)
        ]
    except VoiceUnavailable as exc:
        raise HTTPException(502, "The voice is not available just now") from exc
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(SAMPLE_RATE)
        out.writeframes(b"".join(parts))
    return buffer.getvalue()


@router.get("/{book_id}/chapters/{chapter_idx}/summary/audio")
async def chapter_summary_audio(
    book_id: str,
    chapter_idx: int,
    start: int = Query(default=0, ge=0),
    end: int | None = Query(default=None, ge=1),
    language: str = "en-IN",
    pack: str = "female",
    style: str = "auto",
    pitch: str = "normal",
    pace: float = Query(default=1.0, ge=0.5, le=2.0),
) -> Response:
    blocks = await asyncio.to_thread(_load, book_id, chapter_idx)
    text = excerpt(blocks[start:end])
    if not text:
        raise HTTPException(404, "There is nothing to summarise there")
    tag = normalize_language_tag(language) or "en-IN"
    name = language_display_name(tag)
    # why: every new pace is a new paid recording, so only quarter steps are made
    pace = round(pace * 4) / 4
    speaker = resolve_voices(pack, style)[1]
    tone = resolve_pitch(pitch)
    words = hashlib.sha1(("spoken\n" + name + "\n" + text).encode("utf-8")).hexdigest()
    sound = hashlib.sha1(f"{words}\n{speaker}\n{pace}\n{tone}".encode("utf-8")).hexdigest()
    folder = _cache_path().parent / "summary_audio"
    path = folder / (sound + ".wav")
    # why: the lock first, so a request that only waits for it takes no place at the gate
    async with _recording[words], _voice_gate:
        if path.exists():
            data = await asyncio.to_thread(path.read_bytes)
        else:
            script = _cached().get(words)
            if not script:
                script = await write_script(text, name)
                _keep(words, script)
            data = await speak(script, tag, speaker, pace, tone)
            folder.mkdir(parents=True, exist_ok=True)
            partial = path.with_suffix(".tmp")
            await asyncio.to_thread(partial.write_bytes, data)
            partial.replace(path)
    return Response(content=data, media_type="audio/wav")
