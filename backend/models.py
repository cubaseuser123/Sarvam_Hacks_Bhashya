"""Shared enums, preference value rules and Pydantic request/response models."""
from __future__ import annotations

import re
from enum import Enum
from typing import Any
from urllib.parse import urlparse

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


# --------------------------------------------------------------------------- enums
class SourceType(str, Enum):
    PDF = "pdf"
    EPUB = "epub"
    WEB = "web"
    DEMO = "demo"


class BookStatus(str, Enum):
    PREPARING = "preparing"
    READY = "ready"
    FAILED = "failed"


class Completeness(str, Enum):
    COMPLETE = "complete"
    PARTIAL = "partial"
    PAYWALL = "paywall"


class BlockType(str, Enum):
    HEADING = "heading"
    PROSE_SENTENCE = "prose_sentence"
    DIAGRAM = "diagram"
    CODE = "code"
    CITATION = "citation"
    TABLE = "table"


class BlockStatus(str, Enum):
    UNREAD = "unread"
    READ = "read"
    EXPLAINED = "explained"
    SKIPPED = "skipped"
    UNAVAILABLE = "unavailable"


class CursorBlockStatus(str, Enum):
    """Statuses the voice agent is allowed to write via update_session_cursor."""

    READ = "read"
    EXPLAINED = "explained"
    SKIPPED = "skipped"
    UNAVAILABLE = "unavailable"


class AnchorKind(str, Enum):
    SAVED = "saved"
    QA_FRICTION = "qa_friction"


class Mastery(str, Enum):
    UNTESTED = "untested"
    SOLID = "solid"
    SHAKY = "shaky"
    REVISIT = "revisit"


GRADED_MASTERY: frozenset[Mastery] = frozenset({Mastery.SOLID, Mastery.SHAKY, Mastery.REVISIT})
RECALL_MASTERY: frozenset[Mastery] = frozenset({Mastery.UNTESTED, Mastery.SHAKY})


class QASource(str, Enum):
    BOOK = "book"
    WEB_SEARCH = "web_search"


class UnresolvedKind(str, Enum):
    UNREADABLE = "unreadable"
    PARTIAL = "partial"
    SKIPPED = "skipped"
    PAYWALL = "paywall"


class EventStatus(str, Enum):
    OK = "ok"
    FAILED = "failed"


class EventType(str, Enum):
    SAVE_PASSAGE = "save_passage"
    PREFERENCE_SET = "preference_set"
    MODE_CHANGED = "mode_changed"
    READ_FINISHED = "read_finished"
    QUESTION_ASKED = "question_asked"
    BLOCK_UNAVAILABLE = "block_unavailable"
    TOOL_FAILED = "tool_failed"


class PreferenceScope(str, Enum):
    BOOK = "book"
    ALWAYS = "always"


class PreferenceKey(str, Enum):
    PACE = "pace"
    MODE = "mode"
    DIAGRAM_DEPTH = "diagram_depth"
    EXPLANATION_LANGUAGE = "explanation_language"


class RecallScope(str, Enum):
    CHAPTER = "chapter"
    SAVED = "saved"
    ON_DEMAND = "on_demand"


class BookSort(str, Enum):
    RECENT = "recent"
    TITLE = "title"
    PROGRESS = "progress"


class DiagramStatus(str, Enum):
    READY = "ready"
    UNAVAILABLE = "unavailable"


class DiagramType(str, Enum):
    PIPELINE = "pipeline"
    LAYERED_ARCH = "layered_arch"
    CHART = "chart"
    CYCLE = "cycle"
    MATRIX = "matrix"
    OTHER = "other"


# ------------------------------------------------------------- preference values
LANGUAGE_TAG_PATTERN = re.compile(r"^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})*$")

# None means "any BCP-47-like tag" (e.g. en-IN, hi-IN, ta-IN); other keys are closed sets.
PREFERENCE_CHOICES: dict[PreferenceKey, frozenset[str] | None] = {
    PreferenceKey.PACE: frozenset({"normal", "slow", "fast"}),
    PreferenceKey.MODE: frozenset({"normal", "busy"}),
    PreferenceKey.DIAGRAM_DEPTH: frozenset({"zoom0", "zoom1"}),
    PreferenceKey.EXPLANATION_LANGUAGE: None,
}

# Defaults used when neither "book" nor "always" scope sets a key.
# explanation_language defaults to the book's own language (usually en-IN).
DEFAULT_PREFERENCES: dict[str, str] = {
    PreferenceKey.PACE.value: "normal",
    PreferenceKey.MODE.value: "normal",
    PreferenceKey.DIAGRAM_DEPTH.value: "zoom0",
}


def is_valid_language_tag(value: str) -> bool:
    return bool(LANGUAGE_TAG_PATTERN.fullmatch(value))


def validate_preference_value(key: str | PreferenceKey, value: str) -> None:
    """Raise ValueError for an unknown key or a value outside the allowed set."""
    try:
        pref_key = PreferenceKey(key)
    except ValueError as exc:
        raise ValueError(f"unknown preference key: {key!r}") from exc
    if not isinstance(value, str) or not value or value.strip() != value:
        raise ValueError("preference value must be a non-empty string without surrounding whitespace")
    choices = PREFERENCE_CHOICES[pref_key]
    if pref_key is PreferenceKey.EXPLANATION_LANGUAGE:
        if not is_valid_language_tag(value):
            raise ValueError("explanation_language must be a language tag like 'en-IN' or 'hi-IN'")
    elif choices is not None and value not in choices:
        raise ValueError(f"value for {pref_key.value} must be one of {sorted(choices)}")


# ------------------------------------------------------------------ shared bases
class StrictModel(BaseModel):
    """Request bodies reject unknown fields with 422."""

    model_config = ConfigDict(extra="forbid")


def _validate_bbox(value: list[float] | None) -> list[float] | None:
    if value is None:
        return None
    if len(value) != 4:
        raise ValueError("bbox must be [x, y, w, h]")
    x, y, w, h = value
    if not all(0.0 <= n <= 1.0 for n in value):
        raise ValueError("bbox values must be normalized to 0..1")
    if w <= 0 or h <= 0:
        raise ValueError("bbox width and height must be positive")
    if x + w > 1.0001 or y + h > 1.0001:
        raise ValueError("bbox must fit inside the image")
    return value


def _non_empty(value: str) -> str:
    stripped = value.strip()
    if not stripped:
        raise ValueError("must not be blank")
    return stripped


# --------------------------------------------------------------- reader payloads
class DiagramStep(BaseModel):
    step_id: str = Field(min_length=1)
    text: str = Field(min_length=1)
    region_id: str = Field(min_length=1)
    bbox: list[float] | None = None

    _check_bbox = field_validator("bbox")(_validate_bbox)


class DiagramRegion(BaseModel):
    region_id: str = Field(min_length=1)
    label: str = Field(min_length=1)
    bbox: list[float] | None = None

    _check_bbox = field_validator("bbox")(_validate_bbox)


class DiagramSpec(BaseModel):
    status: DiagramStatus
    diagram_type: DiagramType
    zoom0_text: str
    zoom1_steps: list[DiagramStep] = Field(default_factory=list)
    regions: list[DiagramRegion] = Field(default_factory=list)
    unreadable_notes: str | None = None


class CodeSpec(BaseModel):
    language: str = Field(min_length=1)
    purpose_explanation: str = Field(min_length=1)
    raw_code: str


class BookBlock(BaseModel):
    """Exact BookBlock wire shape shared by REST and the voice adapter."""

    block_id: str
    chapter_idx: int
    order_idx: int
    type: BlockType
    raw_text: str
    language: str
    asset_url: str | None = None
    diagram_spec: DiagramSpec | None = None
    code_spec: CodeSpec | None = None
    block_status: BlockStatus = BlockStatus.UNREAD

    @model_validator(mode="after")
    def _spec_required_for_media_blocks(self) -> "BookBlock":
        if self.type is BlockType.DIAGRAM and self.diagram_spec is None:
            raise ValueError("diagram_spec is required when type == 'diagram'")
        if self.type is BlockType.CODE and self.code_spec is None:
            raise ValueError("code_spec is required when type == 'code'")
        return self


# ------------------------------------------------------------------ books / reader
class BookCard(BaseModel):
    book_id: str
    title: str
    author: str
    source_type: SourceType
    language: str
    status: BookStatus
    prep_message: str | None
    completeness: Completeness
    cover_url: str | None
    chapter_count: int
    current_chapter_idx: int
    progress_pct: float
    last_block_id: str | None
    updated_at: str


class ContinueBook(BookCard):
    chapter_title: str | None = None


class BookListResponse(BaseModel):
    items: list[BookCard]
    total: int


class ContinueListResponse(BaseModel):
    items: list[ContinueBook]
    total: int


class ChapterSummary(BaseModel):
    chapter_idx: int
    title: str
    has_outline: bool


class ChapterBrief(BaseModel):
    chapter_idx: int
    title: str


class BookDetail(BookCard):
    source_url: str | None
    created_at: str
    chapters: list[ChapterBrief]


class BookRef(BaseModel):
    book_id: str
    title: str
    language: str


class ChapterMeta(BaseModel):
    chapter_idx: int
    title: str


class ChapterBlocksResponse(BaseModel):
    book: BookRef
    chapter: ChapterMeta
    last_block_id: str | None
    outline: Any | None
    blocks: list[BookBlock]


class BlockWithBook(BookBlock):
    book_id: str
    book_title: str


class BookStatusResponse(BaseModel):
    book_id: str
    status: BookStatus
    prep_message: str | None
    completeness: Completeness


class ProgressResponse(BaseModel):
    ok: bool = True
    book_id: str
    current_chapter_idx: int
    last_block_id: str | None
    progress_pct: float


class ChapterCounts(BaseModel):
    read: int
    skipped: int
    unresolved: int
    total: int
    current_block_id: str | None


class CursorUpdateResponse(BaseModel):
    ok: bool = True
    book_id: str
    chapter_idx: int
    block_id: str
    block_status: CursorBlockStatus
    progress_pct: float
    unresolved_item_id: str | None = None


class DeleteBookResponse(BaseModel):
    ok: bool = True
    book_id: str


class DemoBookInfo(BaseModel):
    demo_key: str
    book_id: str
    title: str
    author: str
    source_type: SourceType
    language: str
    chapter_count: int
    description: str
    in_library: bool


class DemoBookListResponse(BaseModel):
    items: list[DemoBookInfo]
    total: int


# -------------------------------------------------------------------- memory / Q&A
class SavedItem(BaseModel):
    anchor_id: str
    book_id: str
    book_title: str
    chapter_idx: int
    block_id: str
    block_type: BlockType
    kind: AnchorKind
    text: str
    asset_url: str | None
    spoken_reason: str | None
    mastery: Mastery
    created_at: str
    source_label: str


class QAItem(BaseModel):
    qa_id: str
    book_id: str
    book_title: str
    block_id: str | None
    question: str
    answer: str
    source: QASource
    source_label: str
    language: str
    created_at: str


class UnresolvedItem(BaseModel):
    item_id: str
    book_id: str
    book_title: str
    block_id: str | None
    chapter_idx: int
    kind: UnresolvedKind
    detail: str | None
    created_at: str
    label: str


class MemoryCounts(BaseModel):
    ready_to_review: int
    saved: int
    qa: int
    unresolved: int


class MemoryResponse(BaseModel):
    saved: list[SavedItem]
    qa_history: list[QAItem]
    unresolved: list[UnresolvedItem]
    counts: MemoryCounts


class AnchorCreateResponse(BaseModel):
    ok: bool = True
    anchor_id: str


class AnchorDeleteResponse(BaseModel):
    ok: bool = True
    anchor_id: str


class MasteryResponse(BaseModel):
    ok: bool = True
    anchor_id: str
    mastery: Mastery
    tested_at: str | None


class QACreateResponse(BaseModel):
    ok: bool = True
    qa_id: str


class RecallAnchor(BaseModel):
    anchor_id: str
    prompt: str
    quoted_reason: str | None
    mastery: Mastery
    block_id: str
    block_type: BlockType
    chapter_idx: int
    kind: AnchorKind


class RecallStartResponse(BaseModel):
    anchors: list[RecallAnchor]
    total: int
    scope: RecallScope
    reason: str | None = None


# ------------------------------------------------------------------- preferences
class PreferenceGetResponse(BaseModel):
    effective: dict[str, str]
    book: dict[str, str]
    always: dict[str, str]


class PreferenceSetResponse(BaseModel):
    ok: bool = True
    key: PreferenceKey
    value: str
    scope: PreferenceScope
    before: str | None
    after: str
    effective: str


class PreferenceDeleteResponse(BaseModel):
    ok: bool = True
    key: PreferenceKey
    scope: PreferenceScope
    removed: bool
    after: None
    effective: str


# ---------------------------------------------------------------------- timeline
class TimelineEvent(BaseModel):
    event_id: str
    book_id: str | None
    block_id: str | None
    event_type: EventType
    label: str
    detail: str | None
    status: EventStatus
    created_at: str


class TimelineResponse(BaseModel):
    items: list[TimelineEvent]
    total: int


class EventCreateResponse(BaseModel):
    ok: bool = True
    event: TimelineEvent


class HealthResponse(BaseModel):
    status: str


class VoiceStatusResponse(BaseModel):
    mounted: bool
    adapter: str
    integration: str | None = None


# ------------------------------------------------------------------ request bodies
class UrlImportRequest(StrictModel):
    url: str
    language: str = "en-IN"
    title: str | None = None

    @field_validator("url")
    @classmethod
    def _check_url(cls, value: str) -> str:
        cleaned = value.strip()
        parsed = urlparse(cleaned)
        if parsed.scheme not in {"http", "https"} or not parsed.netloc:
            raise ValueError("url must be an http(s) URL")
        return cleaned

    @field_validator("language")
    @classmethod
    def _check_language(cls, value: str) -> str:
        if not is_valid_language_tag(value):
            raise ValueError("language must be a tag like 'en-IN' or 'hi-IN'")
        return value

    @field_validator("title")
    @classmethod
    def _clean_title(cls, value: str | None) -> str | None:
        if value is None:
            return None
        return _non_empty(value)


class DemoBookRequest(StrictModel):
    demo_key: str = Field(min_length=1)


class ProgressUpdate(StrictModel):
    chapter_idx: int = Field(ge=1)
    block_id: str | None = None


class MemoryAnchorCreate(StrictModel):
    book_id: str = Field(min_length=1)
    block_id: str = Field(min_length=1)
    kind: AnchorKind = AnchorKind.SAVED
    spoken_reason: str | None = Field(default=None, max_length=1000)


class MasteryUpdate(StrictModel):
    mastery: Mastery


class RecallStartRequest(StrictModel):
    book_id: str = Field(min_length=1)
    scope: RecallScope
    chapter_idx: int | None = Field(default=None, ge=1)


class RecallResultRequest(StrictModel):
    anchor_id: str = Field(min_length=1)
    mastery: Mastery

    @field_validator("mastery")
    @classmethod
    def _graded_only(cls, value: Mastery) -> Mastery:
        if value not in GRADED_MASTERY:
            raise ValueError("recall results must be one of 'solid', 'shaky', 'revisit'")
        return value


class QACreate(StrictModel):
    book_id: str = Field(min_length=1)
    block_id: str = Field(min_length=1)
    question: str
    answer: str
    source: QASource = QASource.BOOK
    language: str = "en-IN"

    _clean_question = field_validator("question")(_non_empty)
    _clean_answer = field_validator("answer")(_non_empty)

    @field_validator("language")
    @classmethod
    def _check_language(cls, value: str) -> str:
        if not is_valid_language_tag(value):
            raise ValueError("language must be a tag like 'en-IN' or 'hi-IN'")
        return value


class PreferenceSetRequest(StrictModel):
    key: PreferenceKey
    value: str
    scope: PreferenceScope = PreferenceScope.BOOK

    @model_validator(mode="after")
    def _check_value(self) -> "PreferenceSetRequest":
        validate_preference_value(self.key, self.value)
        return self


class ActionEventCreate(StrictModel):
    book_id: str | None = None
    block_id: str | None = None
    event_type: EventType
    detail: str | None = Field(default=None, max_length=1000)
    status: EventStatus = EventStatus.OK
