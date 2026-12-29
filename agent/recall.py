import asyncio
import re

from backend import db as backend_db
from backend.services import memory as backend_memory


_CHAPTER_END_QUESTION_WORDS = {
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
_NEXT_CHAPTER_PHRASES = (
    "next chapter",
    "move on",
    "continue to next",
    "agla chapter",
    "next one",
)
_STOP_END_PHRASES = (
    "that's all",
    "thats all",
    "stop here",
    "not now",
    "leave it",
    "rehne do",
    "no thanks",
    "no thank you",
)
_STOP_END_WORDS = {
    "no",
    "nope",
    "nah",
    "nahi",
    "nahin",
    "stop",
    "done",
    "finish",
    "finished",
    "skip",
    "bas",
    "chodo",
    "chhodo",
    "close",
    "end",
}
_QUIZ_END_PHRASES = (
    "quiz me",
    "test me",
    "quick quiz",
    "go ahead",
    "do it",
    "ask me",
    "theek hai",
    "thik hai",
    "yes please",
)
_QUIZ_END_WORDS = {
    "yes",
    "yeah",
    "yep",
    "yup",
    "sure",
    "ok",
    "okay",
    "quiz",
    "recall",
    "haan",
    "ha",
    "han",
    "ji",
    "bilkul",
    "karo",
}


def build_chapter_fallback_anchors(blocks, chapter_idx, limit=2):
    """Build ephemeral quiz items from key blocks when a chapter has no saved anchors."""
    anchors = []
    used_ids = set()

    for idx in range(len(blocks)):
        if len(anchors) >= limit:
            break
        block = blocks[idx]
        if block.get("type") != "diagram":
            continue
        spec = block.get("diagram_spec") or {}
        if spec.get("status") == "unavailable":
            continue
        text = (spec.get("zoom0_text") or block.get("raw_text") or "").strip()
        if not text:
            continue
        block_id = block.get("block_id") or ("b_" + str(idx))
        used_ids.add(block_id)
        anchors.append(
            {
                "anchor_id": "auto_" + str(block_id),
                "prompt": 'In your own words, explain what this diagram shows: "' + text[:220] + '"',
                "quoted_reason": None,
                "mastery": "untested",
                "block_id": block.get("block_id"),
                "block_type": "diagram",
                "chapter_idx": chapter_idx,
                "kind": "chapter_fallback",
                "ephemeral": True,
            }
        )

    for idx in range(len(blocks)):
        if len(anchors) >= limit:
            break
        block = blocks[idx]
        if block.get("type") != "code":
            continue
        block_id = block.get("block_id") or ("b_" + str(idx))
        if block_id in used_ids:
            continue
        spec = block.get("code_spec") or {}
        text = (spec.get("purpose_explanation") or block.get("raw_text") or "").strip()
        if not text:
            continue
        used_ids.add(block_id)
        anchors.append(
            {
                "anchor_id": "auto_" + str(block_id),
                "prompt": 'In your own words, explain what this code does: "' + text[:220] + '"',
                "quoted_reason": None,
                "mastery": "untested",
                "block_id": block.get("block_id"),
                "block_type": "code",
                "chapter_idx": chapter_idx,
                "kind": "chapter_fallback",
                "ephemeral": True,
            }
        )

    # why: walk backwards for prose so remaining slots favor closing takeaways over intros
    for idx in range(len(blocks) - 1, -1, -1):
        if len(anchors) >= limit:
            break
        block = blocks[idx]
        if block.get("type") != "prose_sentence":
            continue
        block_id = block.get("block_id") or ("b_" + str(idx))
        if block_id in used_ids:
            continue
        text = (block.get("raw_text") or "").strip()
        if len(text.split()) < 10:
            continue
        used_ids.add(block_id)
        anchors.append(
            {
                "anchor_id": "auto_" + str(block_id),
                "prompt": 'In your own words, explain this key point: "' + text[:220] + '"',
                "quoted_reason": None,
                "mastery": "untested",
                "block_id": block.get("block_id"),
                "block_type": "prose_sentence",
                "chapter_idx": chapter_idx,
                "kind": "chapter_fallback",
                "ephemeral": True,
            }
        )

    return anchors[:limit]


def parse_chapter_end_response(text, has_next_chapter=False):
    """Interpret short answers to the end-of-chapter prompt while leaving questions for Q&A."""
    raw = (text or "").strip().lower().replace("’", "'")
    if not raw:
        return None
    cleaned = re.sub(r"[.,!?;:।\"'()\-]+", " ", raw)
    words = cleaned.split()
    if not words or len(words) > 10:
        return None
    norm = " ".join(words)

    has_next_phrase = False
    for phrase in _NEXT_CHAPTER_PHRASES:
        if phrase in norm:
            has_next_phrase = True
            break
    if has_next_chapter and (has_next_phrase or words == ["next"]):
        return "next_chapter"

    has_explicit_quiz = False
    for phrase in _QUIZ_END_PHRASES:
        if phrase in norm:
            has_explicit_quiz = True
            break
    if "quiz" in words or "recall" in words:
        has_explicit_quiz = True

    has_explicit_stop = False
    for phrase in _STOP_END_PHRASES:
        if phrase in norm:
            has_explicit_stop = True
            break

    has_question_word = False
    for word in words:
        if word in _CHAPTER_END_QUESTION_WORDS:
            has_question_word = True
            break

    if has_question_word and not (has_explicit_quiz or has_explicit_stop or has_next_phrase):
        return None

    if has_explicit_stop:
        return "stop"
    for word in words:
        if word in _STOP_END_WORDS:
            return "stop"

    if has_explicit_quiz:
        return "quiz"
    for word in words:
        if word in _QUIZ_END_WORDS:
            return "quiz"
    return None


def _load_recall_from_db(db_path, book_id, scope, chapter_idx):
    with backend_db.connection(db_path) as conn:
        return backend_memory.recall_start(conn, book_id, scope, chapter_idx)


async def fetch_recall_anchors(adapter, book_id, scope, chapter_idx=None):
    if adapter is None:
        return {"ok": False, "anchors": [], "total": 0, "scope": scope, "error": "Adapter not ready"}

    try:
        if hasattr(adapter, "start_recall"):
            return await adapter.start_recall(book_id, scope, chapter_idx)

        # shortcut: call backend.services.memory.recall_start until SqliteAdapter exposes start_recall
        db_path = getattr(adapter, "db_path", None)
        result = await asyncio.to_thread(_load_recall_from_db, db_path, book_id, scope, chapter_idx)
        return {"ok": True, **result}
    except Exception as exc:
        return {"ok": False, "anchors": [], "total": 0, "scope": scope, "error": str(exc)}


def should_run_resume_checkin(last_block_id, blocks, anchors):
    if not last_block_id or not blocks or not anchors:
        return False
    for idx in range(len(blocks)):
        if blocks[idx].get("block_id") == last_block_id:
            return idx > 0
    return False


def format_resume_recap(book_title, chapter_title, anchors, mode="normal"):
    title = book_title or "this book"
    chap = chapter_title or "your chapter"
    if mode == "busy":
        return f"Picking up {chap} in {title} where you left off."

    first = anchors[0]
    reason = (first.get("quoted_reason") or "").strip()
    if reason:
        prompt = f'Last time you saved something for "{reason}". '
    else:
        prompt = first.get("prompt") or "You saved a key point here last time. "
    return (
        f"Welcome back to {title}, {chap}. "
        + prompt
        + 'Tell me what you remember, or say "skip" to jump straight into reading.'
    )


def build_recall_system(
    book_title,
    chapter_title,
    anchor,
    moment,
    has_answer=False,
    remaining=0,
    reply_lang_name="English",
):
    lines = [
        "Recall Check-In",
        "Moment: " + str(moment),
        "Book: " + str(book_title or "Unknown"),
        "Chapter: " + str(chapter_title or "Unknown"),
        "Anchor ID: " + str(anchor.get("anchor_id") or ""),
        "Block ID: " + str(anchor.get("block_id") or ""),
        "Mastery: " + str(anchor.get("mastery") or "untested"),
        "Remaining anchors after this: " + str(remaining),
        "Prompt: " + str(anchor.get("prompt") or ""),
    ]
    reason = (anchor.get("quoted_reason") or "").strip()
    if reason:
        lines.append("Saved reason: " + reason)

    if not has_answer:
        lines.append(
            "Ask the listener briefly in 1-2 sentences to explain this point in their own words. "
            "Quote their saved reason if present."
        )
    else:
        lines.append(
            "Evaluate the listener's answer concisely in 1-2 sentences, and call "
            'record_recall_result(anchor_id="'
            + str(anchor.get("anchor_id") or "")
            + '", mastery=...) with "solid", "shaky", or "revisit".'
        )
        if remaining > 0:
            lines.append("After recording, introduce the next anchor briefly if one is returned.")

    lines.append(
        "Default reply language: "
        + str(reply_lang_name)
        + " (switch only if the listener asks for another language)."
    )
    return "\n".join(lines)


def build_recall_messages(
    book_title=None,
    chapter_title=None,
    anchor=None,
    moment=None,
    user_text=None,
    remaining=0,
):
    cleaned = (user_text or "").strip()
    if cleaned:
        return [{"role": "user", "content": cleaned}]
    return [{"role": "user", "content": "Ask me the recall question now."}]
