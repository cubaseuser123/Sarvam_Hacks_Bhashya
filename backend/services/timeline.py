"""Action timeline: append-only events with backend-composed labels.

Label rule: ``<base label> · <detail>`` (detail omitted when empty), e.g.
  event_type=mode_changed, detail="Normal → Busy" -> "Mode changed · Normal → Busy"
  event_type=read_finished, detail="Chapter 2"    -> "Finished reading · Chapter 2"

The backend logs only what the spec assigns to it:
  * preference changes (preference_set) and effective mode flips (mode_changed)
  * explicit calls from the voice agent's `action_event` tool (save_passage,
    question_asked, read_finished, tool_failed, block_unavailable, ...).
``save_memory_anchor`` does NOT auto-log save_passage: the voice tool emits that
event itself, so auto-logging would duplicate it.
"""
from __future__ import annotations

import sqlite3

from backend.db import new_id, utc_now_iso
from backend.models import EventStatus, EventType, TimelineEvent
from backend.services.errors import InvalidInputError, NotFoundError

EVENT_LABEL_BASE: dict[EventType, str] = {
    EventType.SAVE_PASSAGE: "Saved a passage",
    EventType.PREFERENCE_SET: "Preference updated",
    EventType.MODE_CHANGED: "Mode changed",
    EventType.READ_FINISHED: "Finished reading",
    EventType.QUESTION_ASKED: "Asked a question",
    EventType.BLOCK_UNAVAILABLE: "Couldn't read a block",
    EventType.TOOL_FAILED: "Tool failed",
}


def compose_label(event_type: EventType, detail: str | None) -> str:
    base = EVENT_LABEL_BASE[event_type]
    cleaned = (detail or "").strip()
    return f"{base} · {cleaned}" if cleaned else base


def _event_from_row(row: sqlite3.Row) -> dict:
    return TimelineEvent.model_validate(dict(row)).model_dump(mode="json")


def log_event(
    conn: sqlite3.Connection,
    *,
    event_type: EventType | str,
    book_id: str | None = None,
    block_id: str | None = None,
    detail: str | None = None,
    status: EventStatus | str = EventStatus.OK,
    label: str | None = None,
    created_at: str | None = None,
) -> dict:
    try:
        etype = EventType(event_type)
    except ValueError as exc:
        raise InvalidInputError(f"unknown event_type: {event_type!r}") from exc
    try:
        estatus = EventStatus(status)
    except ValueError as exc:
        raise InvalidInputError(f"status must be 'ok' or 'failed', got {status!r}") from exc

    cleaned_detail = detail.strip() if isinstance(detail, str) else None
    if cleaned_detail == "":
        cleaned_detail = None

    if book_id is not None:
        if conn.execute("SELECT 1 FROM books WHERE book_id = ?", (book_id,)).fetchone() is None:
            raise NotFoundError(f"book {book_id!r} not found")
    if block_id is not None:
        block = conn.execute("SELECT book_id FROM blocks WHERE block_id = ?", (block_id,)).fetchone()
        if block is None:
            raise NotFoundError(f"block {block_id!r} not found")
        if book_id is None:
            book_id = block["book_id"]
        elif block["book_id"] != book_id:
            raise InvalidInputError(f"block {block_id!r} does not belong to book {book_id!r}")

    event_id = new_id()
    event = TimelineEvent(
        event_id=event_id,
        book_id=book_id,
        block_id=block_id,
        event_type=etype,
        label=label or compose_label(etype, cleaned_detail),
        detail=cleaned_detail,
        status=estatus,
        created_at=created_at or utc_now_iso(),
    )
    conn.execute(
        "INSERT INTO action_events (event_id, book_id, block_id, event_type, label, detail, status, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        (
            event.event_id,
            event.book_id,
            event.block_id,
            event.event_type.value,
            event.label,
            event.detail,
            event.status.value,
            event.created_at,
        ),
    )
    return event.model_dump(mode="json")


def list_events(
    conn: sqlite3.Connection,
    *,
    book_id: str | None = None,
    limit: int = 50,
    status: EventStatus | str | None = None,
) -> dict:
    where: list[str] = []
    params: list[object] = []
    if book_id is not None:
        if conn.execute("SELECT 1 FROM books WHERE book_id = ?", (book_id,)).fetchone() is None:
            raise NotFoundError(f"book {book_id!r} not found")
        where.append("book_id = ?")
        params.append(book_id)
    if status is not None:
        try:
            estatus = EventStatus(status)
        except ValueError as exc:
            raise InvalidInputError(f"status must be 'ok' or 'failed', got {status!r}") from exc
        where.append("status = ?")
        params.append(estatus.value)

    clause = f"WHERE {' AND '.join(where)}" if where else ""
    total = conn.execute(f"SELECT COUNT(*) AS n FROM action_events {clause}", params).fetchone()["n"]
    rows = conn.execute(
        f"SELECT * FROM action_events {clause} ORDER BY created_at DESC, rowid DESC LIMIT ?",
        [*params, limit],
    ).fetchall()
    return {"items": [_event_from_row(row) for row in rows], "total": total}
