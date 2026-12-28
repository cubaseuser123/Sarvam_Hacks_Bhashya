import asyncio

from backend import db as backend_db
from backend.services import memory as backend_memory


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
