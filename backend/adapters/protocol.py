"""BackendAdapter contract consumed by the bhashya_voice package.

This module is intentionally dependency-free apart from shared enum names so the
voice agent can import it without pulling in FastAPI or the SQLite layer.

All 8 methods are async and NEVER raise for normal failures (missing row, bad
input, DB error): they catch, roll back and return ``{"ok": False, "error": ...}``.
"""
from __future__ import annotations

from typing import Any, NotRequired, Protocol, TypedDict, runtime_checkable

from backend.models import (
    AnchorKind,
    BlockStatus,
    BlockType,
    CursorBlockStatus,
    DiagramStatus,
    DiagramType,
    EventStatus,
    EventType,
    Mastery,
    PreferenceKey,
    PreferenceScope,
    QASource,
)


# ----------------------------------------------------------- wire payload shapes
class DiagramStepDict(TypedDict):
    step_id: str
    text: str
    region_id: str
    bbox: NotRequired[list[float] | None]


class DiagramRegionDict(TypedDict):
    region_id: str
    label: str
    bbox: NotRequired[list[float] | None]


class DiagramSpecDict(TypedDict):
    status: DiagramStatus
    diagram_type: DiagramType
    zoom0_text: str
    zoom1_steps: list[DiagramStepDict]
    regions: list[DiagramRegionDict]
    unreadable_notes: str | None


class CodeSpecDict(TypedDict):
    language: str
    purpose_explanation: str
    raw_code: str


class BookBlockDict(TypedDict):
    block_id: str
    chapter_idx: int
    order_idx: int
    type: BlockType
    raw_text: str
    language: str
    asset_url: str | None
    diagram_spec: DiagramSpecDict | None
    code_spec: CodeSpecDict | None
    block_status: BlockStatus


class BookRefDict(TypedDict):
    book_id: str
    title: str
    language: str


class ChapterRefDict(TypedDict):
    chapter_idx: int
    title: str


class ChapterBlocksPayload(TypedDict):
    book: BookRefDict
    chapter: ChapterRefDict
    last_block_id: str | None
    outline: Any | None
    blocks: list[BookBlockDict]


# ------------------------------------------------------------------ method results
class ChapterBlocksResult(TypedDict, total=False):
    ok: bool
    error: str
    book: BookRefDict
    chapter: ChapterRefDict
    last_block_id: str | None
    outline: Any | None
    blocks: list[BookBlockDict]


class AnchorResult(TypedDict, total=False):
    ok: bool
    anchor_id: str
    error: str


class MasteryResult(TypedDict, total=False):
    ok: bool
    error: str


class LogQaResult(TypedDict, total=False):
    ok: bool
    qa_id: str
    error: str


class PreferencesResult(TypedDict, total=False):
    ok: bool
    preferences: dict[str, str]
    error: str


class SetPreferenceResult(TypedDict, total=False):
    ok: bool
    before: str | None
    after: str
    effective: str
    error: str


class ActionResult(TypedDict, total=False):
    ok: bool
    event_id: str
    label: str
    error: str


class CursorResult(TypedDict, total=False):
    ok: bool
    book_id: str
    chapter_idx: int
    block_id: str
    block_status: str
    progress_pct: float
    unresolved_item_id: str | None
    error: str


# --------------------------------------------------------------------- the contract
@runtime_checkable
class BackendAdapter(Protocol):
    async def get_chapter_blocks(self, book_id: str, chapter_idx: int) -> ChapterBlocksResult:
        """Return ordered blocks + metadata for a chapter, or {ok: False, error}."""
        ...

    async def save_memory_anchor(
        self,
        book_id: str,
        block_id: str,
        kind: AnchorKind = AnchorKind.SAVED,
        spoken_reason: str | None = None,
    ) -> AnchorResult:
        """Persist (or refresh) a saved / qa_friction anchor. Does not log an event."""
        ...

    async def update_anchor_mastery(self, anchor_id: str, mastery: Mastery) -> MasteryResult:
        """Store a Recall grading (solid | shaky | revisit)."""
        ...

    async def log_qa(
        self,
        book_id: str,
        block_id: str,
        question: str,
        answer: str,
        source: QASource,
        language: str,
    ) -> LogQaResult:
        """Persist a Q&A turn (source: book | web_search)."""
        ...

    async def get_preferences(self, book_id: str) -> PreferencesResult:
        """Return merged preferences where 'book' scope overrides 'always'."""
        ...

    async def set_preference(
        self,
        book_id: str,
        key: PreferenceKey,
        value: str,
        scope: PreferenceScope,
    ) -> SetPreferenceResult:
        """Upsert a scoped preference; logs preference_set / mode_changed events."""
        ...

    async def log_action_event(
        self,
        book_id: str | None,
        block_id: str | None,
        event_type: EventType,
        detail: str | None = None,
        status: EventStatus = EventStatus.OK,
    ) -> ActionResult:
        """Append to the Action Timeline; the backend composes the human label."""
        ...

    async def update_session_cursor(
        self,
        book_id: str,
        chapter_idx: int,
        block_id: str,
        block_status: CursorBlockStatus,
    ) -> CursorResult:
        """Save cursor + block status; unavailable/skipped sync unresolved items."""
        ...
