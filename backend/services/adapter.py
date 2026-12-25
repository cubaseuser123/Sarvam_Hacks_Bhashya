"""SqliteAdapter — the BackendAdapter used by the voice agent.

Every method delegates to the same service functions as the REST routes and
runs in a worker thread with its own short-lived SQLite connection, so voice
calls and HTTP calls never share a connection.

Error rule: this adapter NEVER raises. Missing rows and bad input come back as
``{"ok": False, "error": "..."}`` after the connection context has rolled back.
"""
from __future__ import annotations

import asyncio
import logging
import sqlite3
from collections.abc import Callable
from pathlib import Path

from backend import db
from backend.models import (
    AnchorKind,
    CursorBlockStatus,
    EventStatus,
    EventType,
    Mastery,
    PreferenceKey,
    PreferenceScope,
    QASource,
)
from backend.services import books, memory, preferences, timeline
from backend.services.errors import NotFoundError

logger = logging.getLogger(__name__)


class SqliteAdapter:
    def __init__(self, db_path: str | Path | None = None) -> None:
        self.db_path = db_path

    async def _call(self, fn: Callable[[sqlite3.Connection], dict]) -> dict:
        def run() -> dict:
            with db.connection(self.db_path) as conn:
                return fn(conn)

        try:
            return await asyncio.to_thread(run)
        except (NotFoundError, ValueError) as exc:
            return {"ok": False, "error": str(exc)}
        except Exception as exc:  # noqa: BLE001 - the contract forbids raising
            logger.exception("SqliteAdapter call failed")
            return {"ok": False, "error": f"internal error: {exc}"}

    async def get_chapter_blocks(self, book_id: str, chapter_idx: int) -> dict:
        def op(conn: sqlite3.Connection) -> dict:
            return {"ok": True, **books.get_chapter_blocks(conn, book_id, chapter_idx)}

        return await self._call(op)

    async def save_memory_anchor(
        self,
        book_id: str,
        block_id: str,
        kind: AnchorKind | str = AnchorKind.SAVED,
        spoken_reason: str | None = None,
    ) -> dict:
        return await self._call(
            lambda conn: memory.save_anchor(conn, book_id, block_id, kind, spoken_reason)
        )

    async def update_anchor_mastery(self, anchor_id: str, mastery: Mastery | str) -> dict:
        def op(conn: sqlite3.Connection) -> dict:
            result = memory.set_mastery(conn, anchor_id, mastery, allow_untested=False)
            return {"ok": True, "anchor_id": result["anchor_id"], "mastery": result["mastery"]}

        return await self._call(op)

    async def log_qa(
        self,
        book_id: str,
        block_id: str | None,
        question: str,
        answer: str,
        source: QASource | str,
        language: str = "en-IN",
    ) -> dict:
        return await self._call(
            lambda conn: memory.log_qa(conn, book_id, block_id, question, answer, source, language)
        )

    async def get_preferences(self, book_id: str) -> dict:
        def op(conn: sqlite3.Connection) -> dict:
            return {"ok": True, "preferences": preferences.get_preferences(conn, book_id)["effective"]}

        return await self._call(op)

    async def set_preference(
        self,
        book_id: str,
        key: PreferenceKey | str,
        value: str,
        scope: PreferenceScope | str,
    ) -> dict:
        def op(conn: sqlite3.Connection) -> dict:
            result = preferences.set_preference(conn, book_id, key, value, scope)
            return {
                "ok": True,
                "before": result["before"],
                "after": result["after"],
                "effective": result["effective"],
            }

        return await self._call(op)

    async def log_action_event(
        self,
        book_id: str | None,
        block_id: str | None,
        event_type: EventType | str,
        detail: str | None = None,
        status: EventStatus | str = EventStatus.OK,
    ) -> dict:
        def op(conn: sqlite3.Connection) -> dict:
            event = timeline.log_event(
                conn,
                event_type=event_type,
                book_id=book_id,
                block_id=block_id,
                detail=detail,
                status=status,
            )
            return {"ok": True, "event_id": event["event_id"], "label": event["label"]}

        return await self._call(op)

    async def update_session_cursor(
        self,
        book_id: str,
        chapter_idx: int,
        block_id: str,
        block_status: CursorBlockStatus | str,
    ) -> dict:
        return await self._call(
            lambda conn: books.update_session_cursor(conn, book_id, chapter_idx, block_id, block_status)
        )
