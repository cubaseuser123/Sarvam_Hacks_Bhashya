import asyncio
import logging
import re

from pipecat.frames.frames import OutputAudioRawFrame
from pipecat.processors.frame_processor import FrameDirection

from agent.audio import SAMPLE_RATE, chunk_pcm, resolve_pitch, resolve_voices, synthesize_pcm
from agent.cache import read_cache, write_cache, zoom_cache_path
from agent.translate import normalize_language_tag

logger = logging.getLogger(__name__)

_LITERAL_CHOICE_PHRASES = (
    "read literal",
    "literal code",
    "read raw code",
    "read the code",
    "exact code",
    "read exact code",
    "verbatim",
    "code padho",
)
_WALKTHROUGH_PHRASES = (
    "walkthrough",
    "walk me through",
    "step by step",
    "zoom 1",
    "zoom one",
    "break down",
    "break it down",
    "stage two",
    "stage 2",
    "detail mein",
    "line by line",
    "code breakdown",
    "walk through the code",
)
_DECLINE_CHOICE_PHRASES = (
    "keep reading",
    "skip it",
    "move on",
    "go on",
    "carry on",
    "leave it",
    "not now",
    "rehne do",
    "aage padho",
    "aage badho",
    "chalo aage",
)
_DECLINE_CHOICE_WORDS = {
    "no",
    "nope",
    "nah",
    "nahi",
    "nahin",
    "skip",
    "continue",
    "next",
    "later",
    "chodo",
    "chhodo",
    "aage",
}
_ACCEPT_CHOICE_PHRASES = (
    "go ahead",
    "do it",
    "explain it",
    "explain more",
    "more detail",
    "go deeper",
    "haan ji",
    "theek hai",
    "thik hai",
    "poora batao",
)
_ACCEPT_CHOICE_WORDS = {
    "yes",
    "yeah",
    "yep",
    "yup",
    "sure",
    "ok",
    "okay",
    "haan",
    "ha",
    "han",
    "ji",
    "bilkul",
    "karo",
    "explain",
    "details",
    "deeper",
    "samjhao",
    "batao",
    "breakdown",
}
_CHOICE_QUESTION_WORDS = {
    "what",
    "why",
    "how",
    "when",
    "where",
    "who",
    "which",
    "kya",
    "kyun",
    "kaise",
}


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


def format_literal_code_speech(raw_code, language="text"):
    lines = (raw_code or "").splitlines()
    spoken_lines = []
    for line in lines:
        trimmed = line.strip()
        if not trimmed:
            continue
        if trimmed.startswith("#"):
            comment_body = trimmed.lstrip("#").strip()
            if comment_body:
                spoken_lines.append("comment: " + comment_body)
            continue
        if trimmed.startswith("//"):
            comment_body = trimmed[2:].strip()
            if comment_body:
                spoken_lines.append("comment: " + comment_body)
            continue
        if trimmed.startswith("async def "):
            trimmed = "async define " + trimmed[10:]
        elif trimmed.startswith("def "):
            trimmed = "define " + trimmed[4:]
        elif trimmed.startswith("elif "):
            trimmed = "else if " + trimmed[5:]
        trimmed = trimmed.rstrip(":;").strip()
        if trimmed:
            spoken_lines.append(trimmed)
    return ". ".join(spoken_lines)


def format_code_speech(block, literal=False):
    spec = block.get("code_spec") or {}
    if literal:
        raw = (spec.get("raw_code") or "").strip()
        if raw:
            return format_literal_code_speech(raw, language=spec.get("language") or "text")
    purpose = (spec.get("purpose_explanation") or "").strip()
    if purpose:
        return purpose
    return (block.get("raw_text") or "").strip()


def format_code_walkthrough_steps(block):
    spec = block.get("code_spec") or {}
    stored = spec.get("walkthrough_steps") or []
    steps = []
    for step in stored:
        cleaned = str(step or "").strip()
        if cleaned:
            steps.append(cleaned)
    if steps:
        return steps

    raw = (spec.get("raw_code") or "").strip()
    if not raw:
        purpose = (spec.get("purpose_explanation") or "").strip()
        return [purpose] if purpose else []

    derived = []
    for line in raw.splitlines():
        trimmed = line.strip()
        if not trimmed or trimmed.startswith(("#", "//")):
            continue
        if trimmed.startswith("async def "):
            derived.append("First, define async function " + trimmed[10:].split("(")[0].strip() + ".")
        elif trimmed.startswith("def "):
            derived.append("First, define function " + trimmed[4:].split("(")[0].strip() + ".")
        elif trimmed.startswith("for "):
            derived.append("Next, loop over items with " + trimmed[4:].rstrip(":") + ".")
        elif trimmed.startswith("if "):
            derived.append("Check condition " + trimmed[3:].rstrip(":") + ".")
        elif trimmed.startswith("elif "):
            derived.append("Otherwise check " + trimmed[5:].rstrip(":") + ".")
        elif trimmed.startswith("return "):
            derived.append("Finally, return " + trimmed[7:].rstrip(";") + ".")
        elif len(derived) < 4:
            derived.append("Then run " + trimmed.rstrip(":;") + ".")
        if len(derived) >= 5:
            break

    if not derived:
        purpose = (spec.get("purpose_explanation") or "").strip()
        if purpose:
            return [purpose]
    return derived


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
        ]
        steps = spec.get("walkthrough_steps") or []
        if steps:
            lines.append("Walkthrough steps:")
            for s in steps:
                lines.append("- " + str(s))
        lines.append("Raw code:\n" + (spec.get("raw_code") or ""))
        return "\n".join(lines)

    return ""


def parse_choice_response(text):
    """Interpret short Stage-2 accept/decline/literal answers while leaving questions for the LLM."""
    raw = (text or "").strip().lower().replace("’", "'")
    if not raw:
        return None
    cleaned = re.sub(r"[.,!?;:।\"'()\-]+", " ", raw)
    words = cleaned.split()
    if not words or len(words) > 10:
        return None
    norm = " ".join(words)

    for phrase in _LITERAL_CHOICE_PHRASES:
        if phrase in norm:
            return "read_literal"

    has_walkthrough = False
    for phrase in _WALKTHROUGH_PHRASES:
        if phrase in norm:
            has_walkthrough = True
            break

    has_question_word = False
    for word in words:
        if word in _CHOICE_QUESTION_WORDS:
            has_question_word = True
            break

    # why: "yes what is DNS resolver?" must go to the Q&A model rather than triggering a canned decline/accept
    if has_question_word and not has_walkthrough:
        return None

    for phrase in _DECLINE_CHOICE_PHRASES:
        if phrase in norm:
            return "decline"
    for word in words:
        if word in _DECLINE_CHOICE_WORDS:
            return "decline"

    if has_walkthrough:
        return "accept"
    for phrase in _ACCEPT_CHOICE_PHRASES:
        if phrase in norm:
            return "accept"
    if len(words) == 1 and words[0] == "please":
        return "accept"
    for word in words:
        if word in _ACCEPT_CHOICE_WORDS:
            return "accept"
    return None


def parse_block_command(text):
    cleaned = text.strip().lower().strip(".!?,;:")
    for phrase in (
        "walkthrough",
        "walk me through",
        "step by step",
        "zoom 1",
        "zoom one",
        "break down the diagram",
        "explain the diagram",
        "explain the code",
        "code breakdown",
        "code walkthrough",
        "line by line",
    ):
        if phrase in cleaned:
            return "walkthrough"
    for phrase in ("read literal", "literal code", "read raw code", "read the code", "exact code", "read exact code"):
        if phrase in cleaned:
            return "read_literal"
    if cleaned == "citation" or "read citation" in cleaned or "read the citation" in cleaned:
        return "read_citation"
    return None


async def speak_cached_block_audio(narrator, block, zoom_tag, text, translate=True):
    if not text or not text.strip():
        return
    if hasattr(narrator, "effective_voice_settings"):
        _, voice_b, pitch_val, _ = narrator.effective_voice_settings()
    else:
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
