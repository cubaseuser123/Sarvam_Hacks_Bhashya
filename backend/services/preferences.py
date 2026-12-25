"""Preferences: merge rule is effective = defaults <- always <- book.

Defaults: pace=normal, mode=normal, diagram_depth=zoom0, explanation_language=<book language>.
Writes log timeline events (preference_set, plus mode_changed when the effective
mode actually flips) so the Activity screen and the adapter stay consistent.
"""
from __future__ import annotations

import sqlite3

from backend.services.errors import InvalidInputError
from backend.db import utc_now_iso
from backend.models import (
    DEFAULT_PREFERENCES,
    EventType,
    PreferenceKey,
    PreferenceScope,
    validate_preference_value,
)
from backend.services import books as books_service
from backend.services import timeline


def _defaults_for_book(book: sqlite3.Row) -> dict[str, str]:
    return {
        **DEFAULT_PREFERENCES,
        PreferenceKey.EXPLANATION_LANGUAGE.value: book["language"],
    }


def _scoped_map(conn: sqlite3.Connection, scope: PreferenceScope, book_id: str | None) -> dict[str, str]:
    if scope is PreferenceScope.ALWAYS:
        rows = conn.execute(
            "SELECT key, value FROM preferences WHERE scope = 'always' AND book_id IS NULL"
        ).fetchall()
    else:
        rows = conn.execute(
            "SELECT key, value FROM preferences WHERE scope = 'book' AND book_id = ?", (book_id,)
        ).fetchall()
    return {row["key"]: row["value"] for row in rows}


def _effective(book: sqlite3.Row, book_map: dict[str, str], always_map: dict[str, str]) -> dict[str, str]:
    return {**_defaults_for_book(book), **always_map, **book_map}


def _parse_key(key: str | PreferenceKey) -> PreferenceKey:
    try:
        return PreferenceKey(key)
    except ValueError as exc:
        raise InvalidInputError(f"unknown preference key: {key!r}") from exc


def _parse_scope(scope: str | PreferenceScope) -> PreferenceScope:
    try:
        return PreferenceScope(scope)
    except ValueError as exc:
        raise InvalidInputError(f"scope must be 'book' or 'always', got {scope!r}") from exc


def get_preferences(conn: sqlite3.Connection, book_id: str) -> dict:
    book = books_service.require_book(conn, book_id)
    always_map = _scoped_map(conn, PreferenceScope.ALWAYS, None)
    book_map = _scoped_map(conn, PreferenceScope.BOOK, book_id)
    return {"effective": _effective(book, book_map, always_map), "book": book_map, "always": always_map}


def _current_effective(conn: sqlite3.Connection, book: sqlite3.Row) -> dict[str, str]:
    book_map = _scoped_map(conn, PreferenceScope.BOOK, book["book_id"])
    always_map = _scoped_map(conn, PreferenceScope.ALWAYS, None)
    return _effective(book, book_map, always_map)


def _log_mode_change(conn: sqlite3.Connection, book_id: str, before: dict[str, str], after: dict[str, str]) -> None:
    if before["mode"] != after["mode"]:
        timeline.log_event(
            conn,
            event_type=EventType.MODE_CHANGED,
            book_id=book_id,
            detail=f"{before['mode'].title()} → {after['mode'].title()}",
        )


def set_preference(
    conn: sqlite3.Connection,
    book_id: str,
    key: str | PreferenceKey,
    value: str,
    scope: str | PreferenceScope,
) -> dict:
    book = books_service.require_book(conn, book_id)
    pref_key = _parse_key(key)
    pref_scope = _parse_scope(scope)
    validate_preference_value(pref_key, value)

    always_before = _scoped_map(conn, PreferenceScope.ALWAYS, None)
    book_before = _scoped_map(conn, PreferenceScope.BOOK, book_id)
    effective_before = _effective(book, book_before, always_before)
    scoped_before = (book_before if pref_scope is PreferenceScope.BOOK else always_before).get(pref_key.value)

    now = utc_now_iso()
    scoped_book_id = book_id if pref_scope is PreferenceScope.BOOK else None
    updated = conn.execute(
        "UPDATE preferences SET value = ?, updated_at = ? WHERE scope = ? AND key = ? AND book_id IS ?",
        (value, now, pref_scope.value, pref_key.value, scoped_book_id),
    )
    if updated.rowcount == 0:
        conn.execute(
            "INSERT INTO preferences (scope, book_id, key, value, updated_at) VALUES (?, ?, ?, ?, ?)",
            (pref_scope.value, scoped_book_id, pref_key.value, value, now),
        )

    effective_after = _current_effective(conn, book)
    timeline.log_event(
        conn, event_type=EventType.PREFERENCE_SET, book_id=book_id, detail=f"{pref_key.value} = {value}"
    )
    _log_mode_change(conn, book_id, effective_before, effective_after)
    return {
        "ok": True,
        "key": pref_key.value,
        "value": value,
        "scope": pref_scope.value,
        "before": scoped_before,
        "after": value,
        "effective": effective_after[pref_key.value],
    }


def delete_preference(
    conn: sqlite3.Connection, book_id: str, key: str | PreferenceKey, scope: str | PreferenceScope
) -> dict:
    book = books_service.require_book(conn, book_id)
    pref_key = _parse_key(key)
    pref_scope = _parse_scope(scope)

    always_before = _scoped_map(conn, PreferenceScope.ALWAYS, None)
    book_before = _scoped_map(conn, PreferenceScope.BOOK, book_id)
    effective_before = _effective(book, book_before, always_before)

    scoped_book_id = book_id if pref_scope is PreferenceScope.BOOK else None
    deleted = conn.execute(
        "DELETE FROM preferences WHERE scope = ? AND key = ? AND book_id IS ?",
        (pref_scope.value, pref_key.value, scoped_book_id),
    )
    removed = deleted.rowcount > 0

    effective_after = _current_effective(conn, book)
    if removed:
        timeline.log_event(
            conn, event_type=EventType.PREFERENCE_SET, book_id=book_id, detail=f"{pref_key.value} cleared"
        )
        _log_mode_change(conn, book_id, effective_before, effective_after)
    return {
        "ok": True,
        "key": pref_key.value,
        "scope": pref_scope.value,
        "removed": removed,
        "after": None,
        "effective": effective_after[pref_key.value],
    }
