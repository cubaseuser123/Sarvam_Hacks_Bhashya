import asyncio
import logging

from pipecat.frames.frames import OutputAudioRawFrame
from pipecat.processors.frame_processor import FrameDirection

from agent.audio import SAMPLE_RATE, chunk_pcm, resolve_pitch, resolve_voices, synthesize_pcm
from agent.cache import read_cache, write_cache, zoom_cache_path
from agent.translate import normalize_language_tag, tts_language_code

logger = logging.getLogger(__name__)


def find_region_label(spec, region_id):
    if not spec or not region_id:
        return ""
    for region in spec.get("regions") or []:
        if region.get("region_id") == region_id:
            return region.get("label") or region_id
    return str(region_id)


def format_unavailable_speech(block):
    spec = block.get("diagram_spec") or {}
    notes = (spec.get("unreadable_notes") or "").strip()
    if not notes:
        notes = (spec.get("zoom0_text") or "").strip()
    if not notes:
        notes = "Parts of this figure are too blurry to read reliably."
    return (
        "I can't read this figure reliably. "
        + notes
        + " I've logged it under Unresolved so you can check it later."
    )


def format_code_speech(block, literal=False):
    spec = block.get("code_spec") or {}
    if literal:
        raw = (spec.get("raw_code") or "").strip()
        if raw:
            return raw
    purpose = (spec.get("purpose_explanation") or "").strip()
    if purpose:
        return purpose
    return (block.get("raw_text") or "").strip()


def format_block_context(block):
    if not block:
        return ""
    btype = block.get("type")
    if btype == "diagram":
        spec = block.get("diagram_spec") or {}
        lines = []
        caption = (block.get("raw_text") or "").strip()
        zoom0 = (spec.get("zoom0_text") or "").strip()
        if caption and caption != zoom0:
            lines.append("Caption: " + caption)
        lines.append(
            "Diagram ("
            + str(spec.get("diagram_type") or "other")
            + ", status="
            + str(spec.get("status") or "ready")
            + "): "
            + (zoom0 or caption)
        )
        regions = spec.get("regions") or []
        if regions:
            labels = []
            for r in regions:
                labels.append(str(r.get("label") or r.get("region_id") or ""))
            lines.append("Regions: " + ", ".join(labels))
        steps = spec.get("zoom1_steps") or []
        if steps:
            lines.append("Walkthrough steps:")
            for s in steps:
                lines.append("- " + str(s.get("region_id") or "") + ": " + (s.get("text") or ""))
        notes = spec.get("unreadable_notes")
        if notes:
            lines.append("Unreadable notes: " + str(notes))
        return "\n".join(lines)

    if btype == "code":
        spec = block.get("code_spec") or {}
        lines = [
            "Code (" + str(spec.get("language") or "text") + "): " + (spec.get("purpose_explanation") or ""),
            "Raw code:\n" + (spec.get("raw_code") or ""),
        ]
        return "\n".join(lines)

    return ""


def parse_block_command(text):
    cleaned = text.strip().lower().strip(".!?,;:")
    for phrase in ("walkthrough", "walk me through", "step by step", "zoom 1", "zoom one"):
        if phrase in cleaned:
            return "walkthrough"
    for phrase in ("read literal", "literal code", "read raw code", "read the code"):
        if phrase in cleaned:
            return "read_literal"
    if cleaned == "citation" or "read citation" in cleaned or "read the citation" in cleaned:
        return "read_citation"
    return None


async def speak_cached_block_audio(narrator, block, zoom_tag, text, translate=True):
    if not text or not text.strip():
        return
    _, voice_b = resolve_voices(narrator.voice_pack, narrator.voice_style)
    pitch_val = resolve_pitch(narrator.voice_pitch)
    source_lang = normalize_language_tag(block.get("language")) or "en-IN"
    target_lang = (narrator.reading_language if translate else source_lang) or source_lang
    path = zoom_cache_path(
        narrator.cache_dir,
        narrator.book_id,
        narrator.chapter_idx,
        block["block_id"],
        zoom_tag,
        voice_b,
        target_lang,
        pitch_val,
        pace=narrator.pace,
    )
    pcm = read_cache(path)
    if pcm is not None:
        narrator.cache_hits += 1
        logger.info("Voice B cache hit %s [%s]", block["block_id"], zoom_tag)
    else:
        narrator.cache_misses += 1
        spoken_text, tts_lang, translated_ok = await narrator.prepare_spoken_text(
            text,
            source_lang=source_lang,
            target_lang=target_lang,
        )
        pcm = await synthesize_pcm(
            narrator._client,
            spoken_text,
            language=tts_lang,
            speaker=voice_b,
            pace=narrator.pace,
            pitch=pitch_val,
        )
        if translated_ok:
            write_cache(path, pcm)
        logger.info("Voice B cache miss %s [%s]", block["block_id"], zoom_tag)

    if not pcm:
        return
    for chunk in chunk_pcm(pcm):
        await narrator.push_frame(
            OutputAudioRawFrame(audio=chunk, sample_rate=SAMPLE_RATE, num_channels=1),
            FrameDirection.DOWNSTREAM,
        )
    # why: let Voice B block audio finish before highlighting next step or resuming prose
    await asyncio.sleep(len(pcm) / (SAMPLE_RATE * 2))
