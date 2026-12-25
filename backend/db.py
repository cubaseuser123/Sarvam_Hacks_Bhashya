"""SQLite connection helpers, schema and simple versioned migrations.

Design choices:
- stdlib sqlite3 with short-lived connections (one per request / adapter call).
- WAL + busy_timeout so the voice agent (adapter) and REST routes can write
  concurrently.
- Every `connection()` starts with BEGIN IMMEDIATE: the write lock is taken
  up-front (waiting up to busy_timeout) instead of upgrading a deferred lock
  mid-transaction, which is what triggers immediate "database is locked" under
  concurrent writers.
- All writes happen inside the caller's transaction (see `connection()`).
"""
from __future__ import annotations

import sqlite3
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterator

from backend.config import get_settings

BUSY_TIMEOUT_MS = 5000


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def new_id() -> str:
    return uuid.uuid4().hex[:12]


_MIGRATION_1 = """
CREATE TABLE books (
    book_id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    author TEXT NOT NULL DEFAULT '',
    source_type TEXT NOT NULL CHECK (source_type IN ('pdf', 'epub', 'web', 'demo')),
    source_url TEXT,
    source_path TEXT,
    language TEXT NOT NULL DEFAULT 'en-IN',
    status TEXT NOT NULL DEFAULT 'preparing' CHECK (status IN ('preparing', 'ready', 'failed')),
    prep_message TEXT,
    completeness TEXT NOT NULL DEFAULT 'complete' CHECK (completeness IN ('complete', 'partial', 'paywall')),
    cover_url TEXT,
    chapter_count INTEGER NOT NULL DEFAULT 0,
    current_chapter_idx INTEGER NOT NULL DEFAULT 1,
    last_block_id TEXT,
    progress_pct REAL NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE chapters (
    book_id TEXT NOT NULL REFERENCES books(book_id) ON DELETE CASCADE,
    chapter_idx INTEGER NOT NULL,
    title TEXT NOT NULL,
    outline TEXT,
    PRIMARY KEY (book_id, chapter_idx)
);

CREATE TABLE blocks (
    block_id TEXT PRIMARY KEY,
    book_id TEXT NOT NULL REFERENCES books(book_id) ON DELETE CASCADE,
    chapter_idx INTEGER NOT NULL,
    order_idx INTEGER NOT NULL,
    type TEXT NOT NULL CHECK (type IN ('heading', 'prose_sentence', 'diagram', 'code', 'citation', 'table')),
    raw_text TEXT NOT NULL,
    language TEXT NOT NULL DEFAULT 'en-IN',
    asset_url TEXT,
    diagram_spec TEXT,
    code_spec TEXT,
    block_status TEXT NOT NULL DEFAULT 'unread'
        CHECK (block_status IN ('unread', 'read', 'explained', 'skipped', 'unavailable')),
    updated_at TEXT NOT NULL,
    UNIQUE (book_id, chapter_idx, order_idx),
    FOREIGN KEY (book_id, chapter_idx) REFERENCES chapters(book_id, chapter_idx) ON DELETE CASCADE
);
CREATE INDEX idx_blocks_book_chapter ON blocks (book_id, chapter_idx, order_idx);

CREATE TABLE memory_anchors (
    anchor_id TEXT PRIMARY KEY,
    book_id TEXT NOT NULL REFERENCES books(book_id) ON DELETE CASCADE,
    chapter_idx INTEGER NOT NULL,
    block_id TEXT NOT NULL REFERENCES blocks(block_id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('saved', 'qa_friction')),
    spoken_reason TEXT,
    created_at TEXT NOT NULL,
    mastery TEXT NOT NULL DEFAULT 'untested' CHECK (mastery IN ('untested', 'solid', 'shaky', 'revisit')),
    tested_at TEXT
);
CREATE INDEX idx_anchors_book_chapter ON memory_anchors (book_id, chapter_idx);
CREATE INDEX idx_anchors_block_kind ON memory_anchors (block_id, kind);

CREATE TABLE qa_history (
    qa_id TEXT PRIMARY KEY,
    book_id TEXT NOT NULL REFERENCES books(book_id) ON DELETE CASCADE,
    block_id TEXT REFERENCES blocks(block_id) ON DELETE SET NULL,
    question TEXT NOT NULL,
    answer TEXT NOT NULL,
    source TEXT NOT NULL CHECK (source IN ('book', 'web_search')),
    language TEXT NOT NULL DEFAULT 'en-IN',
    created_at TEXT NOT NULL
);
CREATE INDEX idx_qa_book ON qa_history (book_id, created_at);

CREATE TABLE unresolved_items (
    item_id TEXT PRIMARY KEY,
    book_id TEXT NOT NULL REFERENCES books(book_id) ON DELETE CASCADE,
    chapter_idx INTEGER NOT NULL,
    block_id TEXT REFERENCES blocks(block_id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('unreadable', 'partial', 'skipped', 'paywall')),
    detail TEXT,
    created_at TEXT NOT NULL
);
-- One auto-managed unresolved item per block; book-level items (paywall) use NULL.
CREATE UNIQUE INDEX idx_unresolved_block ON unresolved_items (block_id) WHERE block_id IS NOT NULL;
CREATE INDEX idx_unresolved_book ON unresolved_items (book_id, created_at);

CREATE TABLE action_events (
    event_id TEXT PRIMARY KEY,
    book_id TEXT REFERENCES books(book_id) ON DELETE CASCADE,
    block_id TEXT,
    event_type TEXT NOT NULL,
    label TEXT NOT NULL,
    detail TEXT,
    status TEXT NOT NULL DEFAULT 'ok' CHECK (status IN ('ok', 'failed')),
    created_at TEXT NOT NULL
);
CREATE INDEX idx_events_book_created ON action_events (book_id, created_at);
CREATE INDEX idx_events_created ON action_events (created_at);

CREATE TABLE preferences (
    scope TEXT NOT NULL CHECK (scope IN ('book', 'always')),
    book_id TEXT REFERENCES books(book_id) ON DELETE CASCADE,
    key TEXT NOT NULL CHECK (key IN ('pace', 'mode', 'diagram_depth', 'explanation_language')),
    value TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE (scope, book_id, key),
    CHECK ((scope = 'always' AND book_id IS NULL) OR (scope = 'book' AND book_id IS NOT NULL))
);
-- SQLite treats NULLs as distinct in UNIQUE, so guard the 'always' rows explicitly.
CREATE UNIQUE INDEX idx_preferences_always ON preferences (key) WHERE scope = 'always';
"""

MIGRATIONS: list[tuple[int, str]] = [
    (1, _MIGRATION_1),
]


def init_db(db_path: str | Path | None = None) -> None:
    """Create the database file if missing and apply pending migrations."""
    path = Path(db_path) if db_path is not None else get_settings().db_path
    path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path, timeout=BUSY_TIMEOUT_MS / 1000)
    try:
        conn.execute("PRAGMA journal_mode = WAL")
        conn.execute(
            "CREATE TABLE IF NOT EXISTS schema_migrations "
            "(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)"
        )
        applied = {row[0] for row in conn.execute("SELECT version FROM schema_migrations")}
        for version, sql in MIGRATIONS:
            if version in applied:
                continue
            conn.executescript(sql)
            conn.execute(
                "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)",
                (version, utc_now_iso()),
            )
            conn.commit()
    finally:
        conn.close()


def connect(db_path: str | Path | None = None) -> sqlite3.Connection:
    path = Path(db_path) if db_path is not None else get_settings().db_path
    path.parent.mkdir(parents=True, exist_ok=True)
    # isolation_level=None: autocommit; `connection()` manages BEGIN/COMMIT itself.
    # check_same_thread=False: FastAPI may open a sync generator dependency and run
    # the route handler on different threadpool threads; one connection is still
    # only ever used by one request at a time.
    conn = sqlite3.connect(
        path,
        timeout=BUSY_TIMEOUT_MS / 1000,
        isolation_level=None,
        check_same_thread=False,
    )
    conn.row_factory = sqlite3.Row
    conn.execute(f"PRAGMA busy_timeout = {BUSY_TIMEOUT_MS}")
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


@contextmanager
def connection(db_path: str | Path | None = None) -> Iterator[sqlite3.Connection]:
    """Short-lived connection wrapping one transaction.

    Starts with BEGIN IMMEDIATE so busy_timeout applies to acquiring the write
    lock; deferred read-then-write transactions would fail instantly on lock
    upgrade when two writers overlap. Commits on success, rolls back on error.
    """
    conn = connect(db_path)
    try:
        conn.execute("BEGIN IMMEDIATE")
        try:
            yield conn
            conn.execute("COMMIT")
        except BaseException:
            if conn.in_transaction:
                try:
                    conn.execute("ROLLBACK")
                except sqlite3.Error:
                    pass
            raise
    finally:
        conn.close()
