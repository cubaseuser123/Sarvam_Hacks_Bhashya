import asyncio
import logging

from pipecat.frames.frames import (
    OutputAudioRawFrame,
    OutputTransportMessageFrame,
    STTUpdateSettingsFrame,
)
from pipecat.services.sarvam.stt import SarvamRealtimeSTTService
from sarvamai import AsyncSarvamAI

from agent.audio import SAMPLE_RATE, chunk_pcm, synthesize_pcm

logger = logging.getLogger(__name__)


def extract_keyterms(blocks, limit=50):
    terms = []
    seen = set()
    for block in blocks:
        if block.get("type") == "heading":
            text = (block.get("raw_text") or "").strip()
            if text and text not in seen:
                seen.add(text)
                terms.append(text)
        spec = block.get("diagram_spec") or {}
        for region in spec.get("regions") or []:
            label = (region.get("label") or "").strip()
            if label and label not in seen:
                seen.add(label)
                terms.append(label)
        if len(terms) >= limit:
            break
    return terms[:limit]


async def read_chapter(task, adapter, api_key, book_id="demo_doet", chapter_idx=2):
    res = await adapter.get_chapter_blocks(book_id, chapter_idx)
    if not res.get("ok"):
        logger.warning("Failed to load chapter %s/%s: %s", book_id, chapter_idx, res.get("error"))
        return
    await adapter.get_preferences(book_id)

    blocks = res.get("blocks") or []
    keyterms = extract_keyterms(blocks)
    if keyterms:
        await task.queue_frame(
            STTUpdateSettingsFrame(delta=SarvamRealtimeSTTService.Settings(keyterms=keyterms))
        )

    await task.queue_frame(
        OutputTransportMessageFrame({"type": "voice_state", "state": "reading", "followup_ms": 3000})
    )
    client = AsyncSarvamAI(api_subscription_key=api_key)

    try:
        for block in blocks:
            block_type = block.get("type")
            if block_type not in ("heading", "prose_sentence"):
                continue

            await task.queue_frame(
                OutputTransportMessageFrame(
                    {
                        "type": "active_block",
                        "block_id": block["block_id"],
                        "chapter_idx": chapter_idx,
                        "block_type": block_type,
                        "status": "read",
                    }
                )
            )

            pcm = await synthesize_pcm(
                client,
                block.get("raw_text") or "",
                language=block.get("language") or "en-IN",
            )
            if not pcm:
                continue

            for chunk in chunk_pcm(pcm):
                await task.queue_frame(
                    OutputAudioRawFrame(audio=chunk, sample_rate=SAMPLE_RATE, num_channels=1)
                )

            # why: wait for block audio to finish playing before advancing active_block and cursor
            await asyncio.sleep(len(pcm) / (SAMPLE_RATE * 2))
            await adapter.update_session_cursor(book_id, chapter_idx, block["block_id"], "read")
    except asyncio.CancelledError:
        raise

    await task.queue_frame(
        OutputTransportMessageFrame({"type": "voice_state", "state": "paused", "followup_ms": 3000})
    )
