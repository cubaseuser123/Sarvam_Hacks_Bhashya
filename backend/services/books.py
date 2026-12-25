"""Books, chapters, blocks, reading progress and session cursor.

Every function takes an open sqlite3 connection so a REST route and the voice
adapter exercise the exact same code path inside one transaction.
"""
from __future__ import annotations

import json
import logging
import sqlite3
from pathlib import Path

from backend.config import get_settings
from backend.db import new_id, utc_now_iso
from backend.models import (
    BookBlock,
    BookStatus,
    BlockStatus,
    BlockType,
    BookSort,
    Completeness,
    CursorBlockStatus,
    SourceType,
    UnresolvedKind,
)
from backend.services.errors import InvalidInputError, NotFoundError

logger = logging.getLogger(__name__)

CARD_FIELDS = (
    "book_id",
    "title",
    "author",
    "source_type",
    "language",
    "status",
    "prep_message",
    "completeness",
    "cover_url",
    "chapter_count",
    "current_chapter_idx",
    "progress_pct",
    "last_block_id",
    "updated_at",
)


def snippet(text: str, limit: int = 120) -> str:
    collapsed = " ".join(text.split())
    if len(collapsed) <= limit:
        return collapsed
    return collapsed[: limit - 1].rstrip() + "…"


# ------------------------------------------------------------------------- books
def require_book(conn: sqlite3.Connection, book_id: str) -> sqlite3.Row:
    row = conn.execute("SELECT * FROM books WHERE book_id = ?", (book_id,)).fetchone()
    if row is None:
        raise NotFoundError(f"book {book_id!r} not found")
    return row


def book_card(row: sqlite3.Row) -> dict:
    return {field: row[field] for field in CARD_FIELDS}


def create_book(
    conn: sqlite3.Connection,
    *,
    book_id: str | None = None,
    title: str,
    author: str,
    source_type: SourceType | str,
    language: str = "en-IN",
    source_url: str | None = None,
    source_path: str | None = None,
    status: BookStatus | str = BookStatus.PREPARING,
    prep_message: str | None = None,
    completeness: Completeness | str = Completeness.COMPLETE,
    cover_url: str | None = None,
    created_at: str | None = None,
    updated_at: str | None = None,
) -> dict:
    book_id = book_id or new_id()
    now = utc_now_iso()
    created = created_at or now
    updated = updated_at or created
    conn.execute(
        "INSERT INTO books (book_id, title, author, source_type, source_url, source_path, language, "
        "status, prep_message, completeness, cover_url, created_at, updated_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (
            book_id,
            title,
            author,
            SourceType(source_type).value,
            source_url,
            source_path,
            language,
            BookStatus(status).value,
            prep_message,
            Completeness(completeness).value,
            cover_url,
            created,
            updated,
        ),
    )
    return dict(require_book(conn, book_id))


def list_books(
    conn: sqlite3.Connection,
    *,
    search: str | None = None,
    source_type: SourceType | str | None = None,
    sort: BookSort | str = BookSort.RECENT,
) -> list[dict]:
    order_by = {
        BookSort.RECENT: "updated_at DESC, rowid DESC",
        BookSort.TITLE: "title COLLATE NOCASE ASC, updated_at DESC",
        BookSort.PROGRESS: "progress_pct DESC, updated_at DESC",
    }[BookSort(sort)]
    where: list[str] = []
    params: list[object] = []
    if search and search.strip():
        term = f"%{search.strip().lower()}%"
        where.append("(LOWER(title) LIKE ? OR LOWER(author) LIKE ?)")
        params.extend([term, term])
    if source_type is not None:
        where.append("source_type = ?")
        params.append(SourceType(source_type).value)
    clause = f"WHERE {' AND '.join(where)}" if where else ""
    rows = conn.execute(f"SELECT * FROM books {clause} ORDER BY {order_by}", params).fetchall()
    return [book_card(row) for row in rows]


def continue_reading(conn: sqlite3.Connection) -> list[dict]:
    rows = conn.execute(
        "SELECT b.*, c.title AS chapter_title FROM books b "
        "LEFT JOIN chapters c ON c.book_id = b.book_id AND c.chapter_idx = b.current_chapter_idx "
        "WHERE b.status = 'ready' AND b.progress_pct > 0 AND b.progress_pct < 100 "
        "ORDER BY b.updated_at DESC, b.rowid DESC"
    ).fetchall()
    return [{**book_card(row), "chapter_title": row["chapter_title"]} for row in rows]


def get_book_detail(conn: sqlite3.Connection, book_id: str) -> dict:
    row = require_book(conn, book_id)
    chapters = conn.execute(
        "SELECT chapter_idx, title FROM chapters WHERE book_id = ? ORDER BY chapter_idx", (book_id,)
    ).fetchall()
    return {
        **book_card(row),
        "source_url": row["source_url"],
        "created_at": row["created_at"],
        "chapters": [{"chapter_idx": c["chapter_idx"], "title": c["title"]} for c in chapters],
    }


def get_book_status(conn: sqlite3.Connection, book_id: str) -> dict:
    row = require_book(conn, book_id)
    return {
        "book_id": row["book_id"],
        "status": row["status"],
        "prep_message": row["prep_message"],
        "completeness": row["completeness"],
    }


def delete_book(conn: sqlite3.Connection, book_id: str) -> dict:
    row = require_book(conn, book_id)
    conn.execute("DELETE FROM books WHERE book_id = ?", (book_id,))
    source_path = row["source_path"]
    if source_path:
        try:
            candidate = Path(source_path).resolve()
            upload_dir = get_settings().upload_dir.resolve()
            if candidate.is_relative_to(upload_dir) and candidate.is_file():
                candidate.unlink()
        except OSError:
            logger.warning("could not remove upload file for deleted book %s", book_id)
    return {"ok": True, "book_id": book_id}


def update_book_prepared(
    conn: sqlite3.Connection,
    book_id: str,
    *,
    chapter_count: int,
    prep_message: str = "Ready to read",
    completeness: Completeness | str | None = None,
) -> None:
    now = utc_now_iso()
    if completeness is None:
        conn.execute(
            "UPDATE books SET status = 'ready', prep_message = ?, chapter_count = ?, updated_at = ? "
            "WHERE book_id = ?",
            (prep_message, chapter_count, now, book_id),
        )
    else:
        conn.execute(
            "UPDATE books SET status = 'ready', prep_message = ?, chapter_count = ?, completeness = ?, "
            "updated_at = ? WHERE book_id = ?",
            (prep_message, chapter_count, Completeness(completeness).value, now, book_id),
        )


def mark_book_failed(conn: sqlite3.Connection, book_id: str, prep_message: str) -> None:
    conn.execute(
        "UPDATE books SET status = 'failed', prep_message = ?, updated_at = ? WHERE book_id = ?",
        (prep_message, utc_now_iso(), book_id),
    )


# ------------------------------------------------------------- chapters / blocks
def insert_chapter(
    conn: sqlite3.Connection,
    book_id: str,
    chapter_idx: int,
    title: str,
    outline: object | None = None,
) -> None:
    conn.execute(
        "INSERT INTO chapters (book_id, chapter_idx, title, outline) VALUES (?, ?, ?, ?)",
        (book_id, chapter_idx, title, json.dumps(outline, ensure_ascii=False) if outline is not None else None),
    )


def get_chapters(conn: sqlite3.Connection, book_id: str) -> list[dict]:
    require_book(conn, book_id)
    rows = conn.execute(
        "SELECT chapter_idx, title, outline FROM chapters WHERE book_id = ? ORDER BY chapter_idx", (book_id,)
    ).fetchall()
    return [
        {"chapter_idx": row["chapter_idx"], "title": row["title"], "has_outline": row["outline"] is not None}
        for row in rows
    ]


def block_from_row(row: sqlite3.Row) -> dict:
    data = dict(row)
    data["diagram_spec"] = json.loads(data["diagram_spec"]) if data.get("diagram_spec") else None
    data["code_spec"] = json.loads(data["code_spec"]) if data.get("code_spec") else None
    return BookBlock.model_validate(data).model_dump(mode="json")


def insert_block(
    conn: sqlite3.Connection,
    *,
    book_id: str,
    chapter_idx: int,
    type: BlockType | str,
    raw_text: str,
    order_idx: int | None = None,
    block_id: str | None = None,
    language: str = "en-IN",
    asset_url: str | None = None,
    diagram_spec: object | None = None,
    code_spec: object | None = None,
    block_status: BlockStatus | str = BlockStatus.UNREAD,
    updated_at: str | None = None,
) -> dict:
    if order_idx is None:
        last = conn.execute(
            "SELECT COALESCE(MAX(order_idx), 0) AS last_idx FROM blocks WHERE book_id = ? AND chapter_idx = ?",
            (book_id, chapter_idx),
        ).fetchone()
        order_idx = last["last_idx"] + 1
    block = BookBlock(
        block_id=block_id or new_id(),
        chapter_idx=chapter_idx,
        order_idx=order_idx,
        type=BlockType(type),
        raw_text=raw_text,
        language=language,
        asset_url=asset_url,
        diagram_spec=diagram_spec,
        code_spec=code_spec,
        block_status=BlockStatus(block_status),
    )
    payload = block.model_dump(mode="json")
    conn.execute(
        "INSERT INTO blocks (block_id, book_id, chapter_idx, order_idx, type, raw_text, language, asset_url, "
        "diagram_spec, code_spec, block_status, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (
            payload["block_id"],
            book_id,
            chapter_idx,
            payload["order_idx"],
            payload["type"],
            payload["raw_text"],
            payload["language"],
            payload["asset_url"],
            json.dumps(payload["diagram_spec"], ensure_ascii=False) if payload["diagram_spec"] is not None else None,
            json.dumps(payload["code_spec"], ensure_ascii=False) if payload["code_spec"] is not None else None,
            payload["block_status"],
            updated_at or utc_now_iso(),
        ),
    )
    return payload


def get_chapter_blocks(conn: sqlite3.Connection, book_id: str, chapter_idx: int) -> dict:
    """Shared by REST GET .../blocks and BackendAdapter.get_chapter_blocks."""
    book = require_book(conn, book_id)
    chapter = conn.execute(
        "SELECT * FROM chapters WHERE book_id = ? AND chapter_idx = ?", (book_id, chapter_idx)
    ).fetchone()
    if chapter is None:
        raise NotFoundError(f"chapter {chapter_idx} not found in book {book_id!r}")
    rows = conn.execute(
        "SELECT * FROM blocks WHERE book_id = ? AND chapter_idx = ? ORDER BY order_idx", (book_id, chapter_idx)
    ).fetchall()
    return {
        "book": {"book_id": book["book_id"], "title": book["title"], "language": book["language"]},
        "chapter": {"chapter_idx": chapter["chapter_idx"], "title": chapter["title"]},
        "last_block_id": book["last_block_id"],
        "outline": json.loads(chapter["outline"]) if chapter["outline"] else None,
        "blocks": [block_from_row(row) for row in rows],
    }


def get_block(conn: sqlite3.Connection, block_id: str) -> dict:
    row = conn.execute(
        "SELECT b.*, bk.title AS book_title FROM blocks b JOIN books bk ON bk.book_id = b.book_id "
        "WHERE b.block_id = ?",
        (block_id,),
    ).fetchone()
    if row is None:
        raise NotFoundError(f"block {block_id!r} not found")
    return {**block_from_row(row), "book_id": row["book_id"], "book_title": row["book_title"]}


def display_text_for_block_row(row: sqlite3.Row, limit: int | None = None) -> str:
    """diagram -> zoom0_text / caption, code -> purpose_explanation, else raw_text."""
    text = row["raw_text"]
    if row["type"] == BlockType.DIAGRAM.value and row["diagram_spec"]:
        text = json.loads(row["diagram_spec"]).get("zoom0_text") or text
    elif row["type"] == BlockType.CODE.value and row["code_spec"]:
        text = json.loads(row["code_spec"]).get("purpose_explanation") or text
    return snippet(text, limit) if limit is not None else text


# ------------------------------------------------------------------- progress
def compute_progress(conn: sqlite3.Connection, book_id: str, chapter_idx: int, block_id: str | None) -> float:
    total = conn.execute("SELECT COUNT(*) AS n FROM blocks WHERE book_id = ?", (book_id,)).fetchone()["n"]
    if total == 0:
        return 0.0
    if block_id is None:
        done = conn.execute(
            "SELECT COUNT(*) AS n FROM blocks WHERE book_id = ? AND chapter_idx < ?", (book_id, chapter_idx)
        ).fetchone()["n"]
    else:
        anchor = conn.execute(
            "SELECT chapter_idx, order_idx FROM blocks WHERE block_id = ? AND book_id = ?", (block_id, book_id)
        ).fetchone()
        if anchor is None:
            done = 0
        else:
            done = conn.execute(
                "SELECT COUNT(*) AS n FROM blocks WHERE book_id = ? AND "
                "(chapter_idx < ? OR (chapter_idx = ? AND order_idx <= ?))",
                (book_id, anchor["chapter_idx"], anchor["chapter_idx"], anchor["order_idx"]),
            ).fetchone()["n"]
    return round(100.0 * done / total, 1)


def update_progress(
    conn: sqlite3.Connection, book_id: str, chapter_idx: int, block_id: str | None = None
) -> dict:
    require_book(conn, book_id)
    chapter = conn.execute(
        "SELECT 1 FROM chapters WHERE book_id = ? AND chapter_idx = ?", (book_id, chapter_idx)
    ).fetchone()
    if chapter is None:
        raise NotFoundError(f"chapter {chapter_idx} not found in book {book_id!r}")
    if block_id is None:
        first = conn.execute(
            "SELECT block_id FROM blocks WHERE book_id = ? AND chapter_idx = ? ORDER BY order_idx LIMIT 1",
            (book_id, chapter_idx),
        ).fetchone()
        block_id = first["block_id"] if first else None
    else:
        block = conn.execute("SELECT book_id, chapter_idx FROM blocks WHERE block_id = ?", (block_id,)).fetchone()
        if block is None:
            raise NotFoundError(f"block {block_id!r} not found")
        if block["book_id"] != book_id or block["chapter_idx"] != chapter_idx:
            raise InvalidInputError(f"block {block_id!r} is not in chapter {chapter_idx} of book {book_id!r}")
    progress_pct = compute_progress(conn, book_id, chapter_idx, block_id)
    conn.execute(
        "UPDATE books SET current_chapter_idx = ?, last_block_id = ?, progress_pct = ?, updated_at = ? "
        "WHERE book_id = ?",
        (chapter_idx, block_id, progress_pct, utc_now_iso(), book_id),
    )
    return {
        "ok": True,
        "book_id": book_id,
        "current_chapter_idx": chapter_idx,
        "last_block_id": block_id,
        "progress_pct": progress_pct,
    }


def chapter_counts(conn: sqlite3.Connection, book_id: str, chapter_idx: int) -> dict:
    book = require_book(conn, book_id)
    chapter = conn.execute(
        "SELECT 1 FROM chapters WHERE book_id = ? AND chapter_idx = ?", (book_id, chapter_idx)
    ).fetchone()
    if chapter is None:
        raise NotFoundError(f"chapter {chapter_idx} not found in book {book_id!r}")
    rows = conn.execute(
        "SELECT block_status, COUNT(*) AS n FROM blocks WHERE book_id = ? AND chapter_idx = ? GROUP BY block_status",
        (book_id, chapter_idx),
    ).fetchall()
    by_status = {row["block_status"]: row["n"] for row in rows}
    total = sum(by_status.values())
    # "explained" means the reader heard the block, so it counts as read for the pill.
    read = by_status.get(BlockStatus.READ.value, 0) + by_status.get(BlockStatus.EXPLAINED.value, 0)
    skipped = by_status.get(BlockStatus.SKIPPED.value, 0)
    unresolved = by_status.get(BlockStatus.UNAVAILABLE.value, 0)
    return {
        "read": read,
        "skipped": skipped,
        "unresolved": unresolved,
        "total": total,
        "current_block_id": _current_block_in_chapter(conn, book, chapter_idx),
    }


def _current_block_in_chapter(conn: sqlite3.Connection, book: sqlite3.Row, chapter_idx: int) -> str | None:
    last_block_id = book["last_block_id"]
    if last_block_id:
        row = conn.execute(
            "SELECT chapter_idx FROM blocks WHERE block_id = ? AND book_id = ?", (last_block_id, book["book_id"])
        ).fetchone()
        if row is not None and row["chapter_idx"] == chapter_idx:
            return last_block_id
    first_unread = conn.execute(
        "SELECT block_id FROM blocks WHERE book_id = ? AND chapter_idx = ? AND block_status = 'unread' "
        "ORDER BY order_idx LIMIT 1",
        (book["book_id"], chapter_idx),
    ).fetchone()
    if first_unread is not None:
        return first_unread["block_id"]
    first = conn.execute(
        "SELECT block_id FROM blocks WHERE book_id = ? AND chapter_idx = ? ORDER BY order_idx LIMIT 1",
        (book["book_id"], chapter_idx),
    ).fetchone()
    return first["block_id"] if first else None


def update_session_cursor(
    conn: sqlite3.Connection,
    book_id: str,
    chapter_idx: int,
    block_id: str,
    block_status: CursorBlockStatus | str,
) -> dict:
    """BackendAdapter.update_session_cursor: cursor + block status + unresolved sync.

    Side effects: unavailable -> unresolved 'unreadable' item, skipped -> unresolved
    'skipped' item; read/explained clears that block's unresolved item(s). The
    backend logs no timeline event here (the voice agent logs block_unavailable /
    skip events itself through log_action_event).
    """
    require_book(conn, book_id)
    try:
        status = CursorBlockStatus(block_status)
    except ValueError as exc:
        raise InvalidInputError("block_status must be one of read, explained, skipped, unavailable") from exc
    chapter = conn.execute(
        "SELECT 1 FROM chapters WHERE book_id = ? AND chapter_idx = ?", (book_id, chapter_idx)
    ).fetchone()
    if chapter is None:
        raise NotFoundError(f"chapter {chapter_idx} not found in book {book_id!r}")
    block = conn.execute("SELECT * FROM blocks WHERE block_id = ?", (block_id,)).fetchone()
    if block is None:
        raise NotFoundError(f"block {block_id!r} not found")
    if block["book_id"] != book_id or block["chapter_idx"] != chapter_idx:
        raise InvalidInputError(f"block {block_id!r} is not in chapter {chapter_idx} of book {book_id!r}")

    now = utc_now_iso()
    conn.execute("UPDATE blocks SET block_status = ?, updated_at = ? WHERE block_id = ?", (status.value, now, block_id))
    progress_pct = compute_progress(conn, book_id, chapter_idx, block_id)
    conn.execute(
        "UPDATE books SET current_chapter_idx = ?, last_block_id = ?, progress_pct = ?, updated_at = ? "
        "WHERE book_id = ?",
        (chapter_idx, block_id, progress_pct, now, book_id),
    )
    unresolved_item_id = _sync_unresolved(conn, block, status, now)
    return {
        "ok": True,
        "book_id": book_id,
        "chapter_idx": chapter_idx,
        "block_id": block_id,
        "block_status": status.value,
        "progress_pct": progress_pct,
        "unresolved_item_id": unresolved_item_id,
    }


def _sync_unresolved(
    conn: sqlite3.Connection, block: sqlite3.Row, status: CursorBlockStatus, now: str
) -> str | None:
    if status is CursorBlockStatus.UNAVAILABLE:
        kind = UnresolvedKind.UNREADABLE
        detail = f"Couldn't read this {block['type'].replace('_', ' ')}: {snippet(block['raw_text'], 120)}"
    elif status is CursorBlockStatus.SKIPPED:
        kind = UnresolvedKind.SKIPPED
        detail = f"Skipped during narration: {snippet(block['raw_text'], 120)}"
    else:
        conn.execute(
            "DELETE FROM unresolved_items WHERE block_id = ? AND kind IN ('unreadable', 'skipped', 'partial')",
            (block["block_id"],),
        )
        return None
    existing = conn.execute(
        "SELECT item_id FROM unresolved_items WHERE block_id = ?", (block["block_id"],)
    ).fetchone()
    if existing is not None:
        item_id = existing["item_id"]
        conn.execute(
            "UPDATE unresolved_items SET chapter_idx = ?, kind = ?, detail = ?, created_at = ? WHERE item_id = ?",
            (block["chapter_idx"], kind.value, detail, now, item_id),
        )
        return item_id
    item_id = new_id()
    conn.execute(
        "INSERT INTO unresolved_items (item_id, book_id, chapter_idx, block_id, kind, detail, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        (item_id, block["book_id"], block["chapter_idx"], block["block_id"], kind.value, detail, now),
    )
    return item_id

