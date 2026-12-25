"""IngestionService: upload storage + URL import + the parser handoff point.

=== HANDOFF POINT (Teammate 1 / Sarvam Vision pipeline) ===
Everything around parsing is done: validation, file storage, book rows in
`preparing` status, the /status polling endpoint, chapter/block storage helpers
and the voice adapter. To plug in the real PDF/EPUB/URL parser, subclass
`IngestionService` and override the single method `async prepare(book_id)`.
`StubIngestionService.prepare` below is the only function that needs replacing.

Until then the stub waits `BHASHYA_STUB_PREP_DELAY` seconds and writes a clearly
labelled fixture chapter set, so upload -> ready -> blocks works end to end.
"""
from __future__ import annotations

import abc
import asyncio
import logging
import sqlite3
from pathlib import Path
from urllib.parse import urlparse

from backend import db, seed
from backend.config import get_settings
from backend.db import new_id
from backend.models import BookStatus, Completeness, SourceType
from backend.services import books as books_service

logger = logging.getLogger(__name__)

ALLOWED_EXTENSIONS = {".pdf": SourceType.PDF, ".epub": SourceType.EPUB}
PAYWALL_MARKERS = ("paywall", "premium", "subscribe", "subscriber")


class IngestionError(ValueError):
    """Invalid upload / URL input -> HTTP 422."""

    status_code = 422


class UploadTooLargeError(IngestionError):
    """Upload exceeds BHASHYA_MAX_UPLOAD_MB -> HTTP 413."""

    status_code = 413


def _looks_like_paywall(url: str) -> bool:
    parsed = urlparse(url)
    haystack = f"{parsed.netloc}{parsed.path}{parsed.query}".lower()
    return any(marker in haystack for marker in PAYWALL_MARKERS)


def _parse_http_url(url: str) -> str:
    cleaned = url.strip()
    parsed = urlparse(cleaned)
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        raise IngestionError("url must be an http(s) URL")
    return cleaned


class IngestionService(abc.ABC):
    """Storage, book creation and validation shared by every ingestion backend."""

    def __init__(self, *, prep_delay: float = 0.0) -> None:
        self.prep_delay = prep_delay

    # ------------------------------------------------------------------ upload
    def create_upload(
        self,
        *,
        filename: str | None,
        content: bytes,
        title: str | None = None,
        author: str | None = None,
        language: str = "en-IN",
    ) -> dict:
        ext = Path(filename or "").suffix.lower()
        if ext not in ALLOWED_EXTENSIONS:
            raise IngestionError("Only PDF and EPUB files are supported")
        if not content:
            raise IngestionError("The uploaded file is empty")
        max_bytes = get_settings().max_upload_mb * 1024 * 1024
        if len(content) > max_bytes:
            raise UploadTooLargeError(f"File is larger than the {get_settings().max_upload_mb} MB limit")

        book_id = new_id()
        upload_dir = get_settings().upload_dir
        upload_dir.mkdir(parents=True, exist_ok=True)
        stored_path = upload_dir / f"{book_id}{ext}"
        stored_path.write_bytes(content)

        stem = Path(filename or "").stem.replace("_", " ").replace("-", " ").strip()
        with db.connection() as conn:
            return books_service.create_book(
                conn,
                book_id=book_id,
                title=(title or "").strip() or (stem.title() if stem else "Untitled book"),
                author=(author or "").strip() or "Unknown author",
                source_type=ALLOWED_EXTENSIONS[ext],
                language=language,
                source_path=str(stored_path),
                status=BookStatus.PREPARING,
                prep_message="Preparing Chapter 1...",
            )

    # ------------------------------------------------------------------- URL
    def create_from_url(self, *, url: str, language: str = "en-IN", title: str | None = None) -> dict:
        cleaned_url = _parse_http_url(url)
        hostname = (urlparse(cleaned_url).hostname or urlparse(cleaned_url).netloc).removeprefix("www.")
        with db.connection() as conn:
            return books_service.create_book(
                conn,
                title=(title or "").strip() or hostname,
                author=hostname,
                source_type=SourceType.WEB,
                language=language,
                source_url=cleaned_url,
                status=BookStatus.PREPARING,
                prep_message="Fetching the page and preparing Chapter 1...",
            )

    # ------------------------------------------------------------------ demos
    def create_demo(self, demo_key: str) -> tuple[dict, bool]:
        with db.connection() as conn:
            return seed.ensure_demo_book(conn, demo_key)

    # --------------------------------------------------------------- handoff
    @abc.abstractmethod
    async def prepare(self, book_id: str) -> None:
        """Turn a `preparing` book into chapters + ordered blocks (status ready)."""
        raise NotImplementedError


# ------------------------------------------------------------ stub fixtures
def _fixture_block(block_type: str, raw_text: str, **extra: object) -> dict:
    return {"type": block_type, "raw_text": raw_text, **extra}


_UPLOAD_DIAGRAM = {
    "status": "ready",
    "diagram_type": "pipeline",
    "zoom0_text": (
        "A three-stage pipeline that turns a source document into chapters, then ordered reader blocks, "
        "then a voice reading session."
    ),
    "zoom1_steps": [
        {
            "step_id": "s1",
            "text": "The source document is parsed into its chapters and their reading order.",
            "region_id": "parse",
            "bbox": [0.39, 0.34, 0.22, 0.26],
        },
        {
            "step_id": "s2",
            "text": "Each chapter is split into ordered blocks: prose, diagrams, code, and citations.",
            "region_id": "blocks",
            "bbox": [0.74, 0.34, 0.22, 0.26],
        },
        {
            "step_id": "s3",
            "text": "The reader and the voice agent consume those blocks one sentence at a time.",
            "region_id": "reader",
            "bbox": [0.39, 0.68, 0.22, 0.24],
        },
    ],
    "regions": [
        {"region_id": "source", "label": "Source file", "bbox": [0.04, 0.34, 0.22, 0.26]},
        {"region_id": "parse", "label": "Parser", "bbox": [0.39, 0.34, 0.22, 0.26]},
        {"region_id": "blocks", "label": "Reader blocks", "bbox": [0.74, 0.34, 0.22, 0.26]},
        {"region_id": "reader", "label": "Reader session", "bbox": [0.39, 0.68, 0.22, 0.24]},
    ],
    "unreadable_notes": None,
}

_UPLOAD_CODE = {
    "language": "python",
    "purpose_explanation": (
        "It keeps the reading cursor moving: given the ordered block ids and the current block, it returns "
        "the next block id, or None when the chapter is finished."
    ),
    "raw_code": (
        "def next_block(block_ids: list[str], current: str) -> str | None:\n"
        "    index = block_ids.index(current)\n"
        "    return block_ids[index + 1] if index + 1 < len(block_ids) else None\n"
    ),
}


def build_stub_fixture(book: sqlite3.Row) -> list[dict]:
    """Placeholder chapter content for uploads and non-paywalled URLs."""
    title = book["title"]
    return [
        {
            "chapter_idx": 1,
            "title": "Overview",
            "outline": ["What this book covers", "How to read it"],
            "blocks": [
                _fixture_block("heading", "Chapter 1 · Overview"),
                _fixture_block(
                    "prose_sentence",
                    f'These sample blocks were generated for "{title}" while the real document parser is not connected.',
                ),
                _fixture_block(
                    "prose_sentence",
                    "Connect the real ingestion pipeline to replace them with this book's own words.",
                ),
                _fixture_block(
                    "prose_sentence",
                    "Until then, reading, saving and recall can be demonstrated end to end.",
                ),
                _fixture_block(
                    "diagram",
                    "Figure 1.1 · The reading pipeline from source document to reader blocks.",
                    diagram_spec=_UPLOAD_DIAGRAM,
                ),
                _fixture_block(
                    "code",
                    "Listing 1.1 · A tiny helper that moves the cursor to the next block.",
                    code_spec=_UPLOAD_CODE,
                ),
                _fixture_block(
                    "citation",
                    "Placeholder citation — replaced by the parsed source once real ingestion is connected.",
                ),
            ],
        },
        {
            "chapter_idx": 2,
            "title": "Key Ideas",
            "outline": None,
            "blocks": [
                _fixture_block("heading", "Chapter 2 · Key Ideas"),
                _fixture_block(
                    "prose_sentence",
                    "A second chapter lets the library card show a real chapter count and lets the reader jump between chapters.",
                ),
                _fixture_block(
                    "prose_sentence",
                    "Replace StubIngestionService.prepare with the real parser to fill every chapter from the source.",
                ),
            ],
        },
    ]


def build_paywall_fixture(book: sqlite3.Row) -> list[dict]:
    return [
        {
            "chapter_idx": 1,
            "title": "Preview",
            "outline": None,
            "blocks": [
                _fixture_block("heading", "Chapter 1 · Preview"),
                _fixture_block(
                    "prose_sentence",
                    f"This opening preview was imported from {book['source_url']}.",
                ),
                _fixture_block(
                    "prose_sentence",
                    "The rest of the page looks like it sits behind a paywall, so it was not imported.",
                ),
            ],
        }
    ]


class StubIngestionService(IngestionService):
    async def prepare(self, book_id: str) -> None:
        """REPLACE ME (Teammate 1): real parsing goes here.

        Stub behaviour: after `prep_delay` seconds, write fixture chapters and
        mark the book ready. Paywalled URLs become a one-chapter preview with
        completeness='paywall' plus a book-level unresolved item.
        """
        if self.prep_delay > 0:
            await asyncio.sleep(self.prep_delay)
        try:
            with db.connection() as conn:
                book = conn.execute("SELECT * FROM books WHERE book_id = ?", (book_id,)).fetchone()
                if book is None or book["status"] != BookStatus.PREPARING.value:
                    return
                is_paywall = book["source_type"] == SourceType.WEB.value and _looks_like_paywall(
                    book["source_url"] or ""
                )
                chapters = build_paywall_fixture(book) if is_paywall else build_stub_fixture(book)
                for chapter in chapters:
                    books_service.insert_chapter(
                        conn, book_id, chapter["chapter_idx"], chapter["title"], chapter["outline"]
                    )
                    for block in chapter["blocks"]:
                        books_service.insert_block(
                            conn,
                            book_id=book_id,
                            chapter_idx=chapter["chapter_idx"],
                            language=book["language"],
                            **block,
                        )
                if is_paywall:
                    conn.execute(
                        "INSERT INTO unresolved_items (item_id, book_id, chapter_idx, block_id, kind, detail, "
                        "created_at) VALUES (?, ?, 1, NULL, 'paywall', ?, ?)",
                        (
                            new_id(),
                            book_id,
                            "This page is behind a paywall; only the opening preview was imported.",
                            db.utc_now_iso(),
                        ),
                    )
                books_service.update_book_prepared(
                    conn,
                    book_id,
                    chapter_count=len(chapters),
                    prep_message="Preview only · page is behind a paywall" if is_paywall else "Ready to read",
                    completeness=Completeness.PAYWALL if is_paywall else Completeness.COMPLETE,
                )
        except Exception as exc:  # noqa: BLE001 - prepare runs in the background and must not explode
            logger.exception("stub preparation failed for book %s", book_id)
            try:
                with db.connection() as conn:
                    books_service.mark_book_failed(conn, book_id, f"Preparation failed: {exc}")
            except Exception:  # noqa: BLE001
                logger.exception("could not mark book %s as failed", book_id)


_service: IngestionService | None = None


def get_ingestion_service() -> IngestionService:
    """Swap this factory (or StubIngestionService.prepare) for the real parser."""
    global _service
    if _service is None:
        _service = StubIngestionService(prep_delay=get_settings().stub_prep_delay)
    return _service
