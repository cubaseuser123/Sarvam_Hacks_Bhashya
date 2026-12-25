"""Memory anchors, Q&A history, unresolved items and the Recall engine."""
from __future__ import annotations

import sqlite3

from backend.db import new_id, utc_now_iso
from backend.models import (
    GRADED_MASTERY,
    AnchorKind,
    BlockType,
    Mastery,
    QASource,
    RecallScope,
    UnresolvedKind,
    is_valid_language_tag,
)
from backend.services import books as books_service
from backend.services.errors import InvalidInputError, NotFoundError

UNRESOLVED_LABELS: dict[UnresolvedKind, str] = {
    UnresolvedKind.UNREADABLE: "Unreadable",
    UnresolvedKind.PARTIAL: "Partial",
    UnresolvedKind.SKIPPED: "Skipped",
    UnresolvedKind.PAYWALL: "Paywall",
}
QA_SOURCE_LABELS: dict[QASource, str] = {
    QASource.BOOK: "From Book",
    QASource.WEB_SEARCH: "Web Search",
}

_ANCHOR_JOIN = (
    "FROM memory_anchors a JOIN blocks b ON b.block_id = a.block_id "
    "JOIN books bk ON bk.book_id = a.book_id"
)
_ANCHOR_COLUMNS = (
    "a.*, bk.title AS book_title, b.type AS type, b.raw_text, b.asset_url, b.diagram_spec, b.code_spec, b.order_idx"
)


# ----------------------------------------------------------------------- anchors
def save_anchor(
    conn: sqlite3.Connection,
    book_id: str,
    block_id: str,
    kind: AnchorKind | str = AnchorKind.SAVED,
    spoken_reason: str | None = None,
) -> dict:
    """Create (or refresh) an anchor. One anchor per (block_id, kind): saving the
    same block again only updates spoken_reason and keeps existing mastery.
    Logs no timeline event — save_passage events belong to the voice agent tool.
    """
    try:
        anchor_kind = AnchorKind(kind)
    except ValueError as exc:
        raise InvalidInputError("kind must be 'saved' or 'qa_friction'") from exc
    books_service.require_book(conn, book_id)
    block = conn.execute("SELECT * FROM blocks WHERE block_id = ?", (block_id,)).fetchone()
    if block is None:
        raise NotFoundError(f"block {block_id!r} not found")
    if block["book_id"] != book_id:
        raise InvalidInputError(f"block {block_id!r} does not belong to book {book_id!r}")

    reason = spoken_reason.strip() if isinstance(spoken_reason, str) else None
    if reason == "":
        reason = None

    existing = conn.execute(
        "SELECT anchor_id FROM memory_anchors WHERE block_id = ? AND kind = ? "
        "ORDER BY created_at DESC, rowid DESC LIMIT 1",
        (block_id, anchor_kind.value),
    ).fetchone()
    if existing is not None:
        if reason is not None:
            conn.execute(
                "UPDATE memory_anchors SET spoken_reason = ? WHERE anchor_id = ?",
                (reason, existing["anchor_id"]),
            )
        return {"ok": True, "anchor_id": existing["anchor_id"]}

    anchor_id = new_id()
    conn.execute(
        "INSERT INTO memory_anchors (anchor_id, book_id, chapter_idx, block_id, kind, spoken_reason, "
        "created_at, mastery) VALUES (?, ?, ?, ?, ?, ?, ?, 'untested')",
        (anchor_id, book_id, block["chapter_idx"], block_id, anchor_kind.value, reason, utc_now_iso()),
    )
    return {"ok": True, "anchor_id": anchor_id}


def delete_anchor(conn: sqlite3.Connection, anchor_id: str) -> dict:
    row = conn.execute("SELECT anchor_id FROM memory_anchors WHERE anchor_id = ?", (anchor_id,)).fetchone()
    if row is None:
        raise NotFoundError(f"anchor {anchor_id!r} not found")
    conn.execute("DELETE FROM memory_anchors WHERE anchor_id = ?", (anchor_id,))
    return {"ok": True, "anchor_id": anchor_id}


def set_mastery(
    conn: sqlite3.Connection, anchor_id: str, mastery: Mastery | str, *, allow_untested: bool = True
) -> dict:
    try:
        parsed = Mastery(mastery)
    except ValueError as exc:
        raise InvalidInputError("mastery must be one of untested, solid, shaky, revisit") from exc
    if not allow_untested and parsed not in GRADED_MASTERY:
        raise InvalidInputError("mastery must be one of solid, shaky, revisit")
    anchor = conn.execute("SELECT anchor_id FROM memory_anchors WHERE anchor_id = ?", (anchor_id,)).fetchone()
    if anchor is None:
        raise NotFoundError(f"anchor {anchor_id!r} not found")
    tested_at = None if parsed is Mastery.UNTESTED else utc_now_iso()
    conn.execute(
        "UPDATE memory_anchors SET mastery = ?, tested_at = ? WHERE anchor_id = ?",
        (parsed.value, tested_at, anchor_id),
    )
    return {"ok": True, "anchor_id": anchor_id, "mastery": parsed.value, "tested_at": tested_at}


# --------------------------------------------------------------------------- Q&A
def log_qa(
    conn: sqlite3.Connection,
    book_id: str,
    block_id: str | None,
    question: str,
    answer: str,
    source: QASource | str,
    language: str = "en-IN",
) -> dict:
    books_service.require_book(conn, book_id)
    try:
        qa_source = QASource(source)
    except ValueError as exc:
        raise InvalidInputError("source must be 'book' or 'web_search'") from exc
    cleaned_question = (question or "").strip()
    cleaned_answer = (answer or "").strip()
    if not cleaned_question:
        raise InvalidInputError("question must not be blank")
    if not cleaned_answer:
        raise InvalidInputError("answer must not be blank")
    if not is_valid_language_tag(language):
        raise InvalidInputError("language must be a tag like 'en-IN' or 'hi-IN'")
    if block_id is not None:
        block = conn.execute("SELECT book_id FROM blocks WHERE block_id = ?", (block_id,)).fetchone()
        if block is None:
            raise NotFoundError(f"block {block_id!r} not found")
        if block["book_id"] != book_id:
            raise InvalidInputError(f"block {block_id!r} does not belong to book {book_id!r}")

    qa_id = new_id()
    conn.execute(
        "INSERT INTO qa_history (qa_id, book_id, block_id, question, answer, source, language, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        (qa_id, book_id, block_id, cleaned_question, cleaned_answer, qa_source.value, language, utc_now_iso()),
    )
    return {"ok": True, "qa_id": qa_id}


# ------------------------------------------------------------------ memory view
def get_memory(conn: sqlite3.Connection, book_id: str | None = None) -> dict:
    if book_id is not None:
        books_service.require_book(conn, book_id)
    where = "WHERE a.book_id = ?" if book_id is not None else ""
    params: list[object] = [book_id] if book_id is not None else []

    anchor_rows = conn.execute(
        f"SELECT {_ANCHOR_COLUMNS} {_ANCHOR_JOIN} {where} ORDER BY a.created_at DESC, a.rowid DESC", params
    ).fetchall()
    saved = [
        {
            "anchor_id": row["anchor_id"],
            "book_id": row["book_id"],
            "book_title": row["book_title"],
            "chapter_idx": row["chapter_idx"],
            "block_id": row["block_id"],
            "block_type": row["type"],
            "kind": row["kind"],
            "text": books_service.display_text_for_block_row(row),
            "asset_url": row["asset_url"],
            "spoken_reason": row["spoken_reason"],
            "mastery": row["mastery"],
            "created_at": row["created_at"],
            "source_label": f"From {row['book_title']}",
        }
        for row in anchor_rows
    ]

    qa_where = "WHERE q.book_id = ?" if book_id is not None else ""
    qa_rows = conn.execute(
        f"SELECT q.*, bk.title AS book_title FROM qa_history q JOIN books bk ON bk.book_id = q.book_id "
        f"{qa_where} ORDER BY q.created_at DESC, q.rowid DESC",
        params,
    ).fetchall()
    qa_history = [
        {
            "qa_id": row["qa_id"],
            "book_id": row["book_id"],
            "book_title": row["book_title"],
            "block_id": row["block_id"],
            "question": row["question"],
            "answer": row["answer"],
            "source": row["source"],
            "source_label": QA_SOURCE_LABELS[QASource(row["source"])],
            "language": row["language"],
            "created_at": row["created_at"],
        }
        for row in qa_rows
    ]

    unresolved_where = "WHERE u.book_id = ?" if book_id is not None else ""
    unresolved_rows = conn.execute(
        "SELECT u.*, bk.title AS book_title FROM unresolved_items u JOIN books bk ON bk.book_id = u.book_id "
        f"{unresolved_where} ORDER BY u.created_at DESC, u.rowid DESC",
        params,
    ).fetchall()
    unresolved = [
        {
            "item_id": row["item_id"],
            "book_id": row["book_id"],
            "book_title": row["book_title"],
            "block_id": row["block_id"],
            "chapter_idx": row["chapter_idx"],
            "kind": row["kind"],
            "detail": row["detail"],
            "created_at": row["created_at"],
            "label": UNRESOLVED_LABELS[UnresolvedKind(row["kind"])],
        }
        for row in unresolved_rows
    ]

    return {
        "saved": saved,
        "qa_history": qa_history,
        "unresolved": unresolved,
        "counts": {
            "ready_to_review": sum(1 for row in anchor_rows if row["mastery"] in {"untested", "shaky"}),
            "saved": len(saved),
            "qa": len(qa_history),
            "unresolved": len(unresolved),
        },
    }


# ----------------------------------------------------------------------- recall
def recall_start(
    conn: sqlite3.Connection, book_id: str, scope: RecallScope | str, chapter_idx: int | None = None
) -> dict:
    """Pick anchors to quiz.

    chapter   -> up to 2: qa_friction, then saved prose/code, then diagram anchors
    saved     -> up to 4: shaky first, then untested
    on_demand -> up to 3: shaky, untested, then revisit ("test me")
    """
    book = books_service.require_book(conn, book_id)
    try:
        recall_scope = RecallScope(scope)
    except ValueError as exc:
        raise InvalidInputError("scope must be one of chapter, saved, on_demand") from exc

    if recall_scope is RecallScope.CHAPTER:
        target = chapter_idx if chapter_idx is not None else book["current_chapter_idx"]
        chapter = conn.execute(
            "SELECT 1 FROM chapters WHERE book_id = ? AND chapter_idx = ?", (book_id, target)
        ).fetchone()
        if chapter is None:
            raise NotFoundError(f"chapter {target} not found in book {book_id!r}")
        rows = conn.execute(
            f"SELECT {_ANCHOR_COLUMNS} {_ANCHOR_JOIN} WHERE a.book_id = ? AND a.chapter_idx = ?",
            (book_id, target),
        ).fetchall()
        by_newest = sorted(rows, key=lambda row: row["created_at"], reverse=True)
        ordered = sorted(
            by_newest,
            key=lambda row: 0
            if row["kind"] == AnchorKind.QA_FRICTION.value
            else (2 if row["type"] == BlockType.DIAGRAM.value else 1),
        )
        limit = 2
        empty_reason = f"No memory anchors saved in Chapter {target} yet."
    elif recall_scope is RecallScope.SAVED:
        rows = conn.execute(
            f"SELECT {_ANCHOR_COLUMNS} {_ANCHOR_JOIN} "
            "WHERE a.book_id = ? AND a.mastery IN ('untested', 'shaky')",
            (book_id,),
        ).fetchall()
        by_newest = sorted(rows, key=lambda row: row["created_at"], reverse=True)
        ordered = sorted(by_newest, key=lambda row: 0 if row["mastery"] == Mastery.SHAKY.value else 1)
        limit = 4
        empty_reason = "No untested or shaky anchors to review yet."
    else:
        rows = conn.execute(
            f"SELECT {_ANCHOR_COLUMNS} {_ANCHOR_JOIN} WHERE a.book_id = ? AND a.mastery != 'solid'",
            (book_id,),
        ).fetchall()
        rank = {Mastery.SHAKY.value: 0, Mastery.UNTESTED.value: 1, Mastery.REVISIT.value: 2}
        by_newest = sorted(rows, key=lambda row: row["created_at"], reverse=True)
        ordered = sorted(by_newest, key=lambda row: rank.get(row["mastery"], 3))
        limit = 3
        empty_reason = "Nothing to review yet — save a passage or ask a question first."

    anchors = [_recall_anchor(row) for row in ordered[:limit]]
    return {
        "anchors": anchors,
        "total": len(anchors),
        "scope": recall_scope.value,
        "reason": None if anchors else empty_reason,
    }


def _recall_anchor(row: sqlite3.Row) -> dict:
    text = books_service.display_text_for_block_row(row, limit=180)
    if row["type"] == BlockType.DIAGRAM.value:
        lead = "Explain what this diagram shows"
    elif row["type"] == BlockType.CODE.value:
        lead = "Explain what this code does"
    else:
        lead = "Explain in your own words"
    if row["kind"] == AnchorKind.QA_FRICTION.value:
        prompt = f'You paused here with a question. Now explain it back: "{text}"'
    else:
        prompt = f'{lead}: "{text}"'
    return {
        "anchor_id": row["anchor_id"],
        "prompt": prompt,
        "quoted_reason": row["spoken_reason"],
        "mastery": row["mastery"],
        "block_id": row["block_id"],
        "block_type": row["type"],
        "chapter_idx": row["chapter_idx"],
        "kind": row["kind"],
    }


def recall_result(conn: sqlite3.Connection, anchor_id: str, mastery: Mastery | str) -> dict:
    return set_mastery(conn, anchor_id, mastery, allow_untested=False)
