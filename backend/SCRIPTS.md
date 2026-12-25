# Backend Script-by-Script Guide

This document explains **every file under `backend/`**: what it is responsible
for, the important functions/classes/routes in it, and how it connects to the
other files. For the quick-start, endpoint summary and design-decision list see
[`README.md`](README.md).

- Runtime entry point: `backend.main:app` (FastAPI)
- Verification script: `python3 backend/smoke.py`
- Everything is synchronous SQLite access behind either sync FastAPI routes or
  `asyncio.to_thread` inside the async adapter; there is no ORM and no async DB
  driver.

---

## 1. Big picture

```
                      ┌────────────────────────────────────────────┐
  HTTP / browser ───► │ backend/main.py  (create_app)              │
  curl / frontend     │  CORS → exception handlers → routers        │
                      └───────────────┬────────────────────────────┘
                                      │ Depends(get_conn)  (one transaction per request)
                                      ▼
   ┌──────────────────────┐   ┌──────────────────────────────────────┐   ┌────────────────────────┐
   │ routers/             │──►│ services/                            │──►│ backend/db.py          │
   │  books.py            │   │  books.py  memory.py  preferences.py │   │  connection():         │
   │  memory.py           │   │  timeline.py  ingestion.py           │   │  BEGIN IMMEDIATE ...   │
   │  preferences.py      │   └───────────────▲──────────────────────┘   │  COMMIT / ROLLBACK     │
   │  timeline.py         │                   │                          └───────────┬────────────┘
   │  voice.py            │                   │ shared service calls                 ▼
   └──────────────────────┘   ┌───────────────┴──────────────┐            SQLite file
                              │ services/adapter.py          │            data/bhashya.db
  voice agent (bhashya_voice) │  SqliteAdapter (8 async)     │───► same services in
  ──────────────────────────► │  never raises, {ok: False}   │    asyncio.to_thread
                              └──────────────────────────────┘
```

Layering rule: **routers and the adapter only translate** (HTTP shapes / async
contract ↔ service calls). All business rules and SQL live in `services/`.
`models.py` is the shared vocabulary (enums, validation, request/response
shapes) and `db.py` is the only file that opens SQLite connections.

Dependency direction:

```
models.py  ◄── protocol.py ◄── seed.py
   ▲              ▲              │
   │              │              ▼
routers/* ──► services/* ──► db.py ──► config.py
   ▲              ▲
   └── main.py ───┴── adapter.py (services/adapter.py)
```

---

## 2. File tree

```
backend/
├── __init__.py                    empty package marker
├── main.py                        FastAPI app factory + module-level `app`
├── config.py                      environment-driven settings
├── db.py                          SQLite helpers, schema, migrations, transactions
├── models.py                      enums, preference rules, Pydantic models
├── seed.py                        demo books / blocks / anchors / Q&A / events
├── smoke.py                       end-to-end test script (temp DB)
├── README.md                      run guide + API reference + design choices
├── SCRIPTS.md                     this document
├── assets/
│   └── demo/
│       ├── doet_ch2_fig1.png      diagram placeholder served at /assets/demo/...
│       └── ml_ch2_fig1.png        diagram placeholder served at /assets/demo/...
├── adapters/
│   ├── __init__.py                empty package marker
│   └── protocol.py                BackendAdapter Protocol + wire TypedDicts
├── routers/
│   ├── __init__.py                empty package marker
│   ├── deps.py                    get_conn dependency + Conn annotation
│   ├── books.py                   library, ingestion, reader, progress, counts
│   ├── memory.py                  memory screen, anchors, recall, Q&A
│   ├── preferences.py             book/always preference endpoints
│   ├── timeline.py                activity feeds + event creation
│   └── voice.py                   optional mount of bhashya_voice.router
└── services/
    ├── __init__.py                empty package marker
    ├── errors.py                  NotFoundError / InvalidInputError
    ├── books.py                   books, chapters, blocks, progress, cursor
    ├── memory.py                  anchors, Q&A, unresolved items, recall engine
    ├── preferences.py             merge logic + preference timeline events
    ├── timeline.py                event labels, logging, listing
    ├── ingestion.py               uploads/URLs + stub parser handoff point
    └── adapter.py                 SqliteAdapter (BackendAdapter implementation)
```

`tests` live in `smoke.py` only; there is no `pytest` suite.

---

## 3. Entry points and support files

### 3.1 `backend/__init__.py`, `backend/routers/__init__.py`, `backend/adapters/__init__.py`, `backend/services/__init__.py`

Empty files (0 lines). They exist only so Python treats each folder as an
importable package (`backend.routers.books`, `backend.services.memory`, ...).
Nothing imports anything from them.

### 3.2 `backend/config.py` — runtime settings

Loads every tunable from environment variables once per process.

| Symbol | What it is |
| :--- | :--- |
| `REPO_ROOT` | Absolute path to the repository (two levels above `config.py`). Used to resolve relative paths, so the server works when started from any directory. |
| `_as_bool(raw)` | Accepts `1/true/yes/on` (case-insensitive) as `True`. |
| `_resolve_path(raw)` | Expands `~` and anchors relative paths at `REPO_ROOT`. |
| `Settings` | Frozen dataclass: `db_path`, `upload_dir`, `cors_origins` (tuple), `seed_demo`, `max_upload_mb`, `stub_prep_delay`. |
| `get_settings()` | `@lru_cache(maxsize=1)` factory; parses env vars, splits `BHASHYA_CORS_ORIGINS` on commas (falls back to `("*",)`). |

Environment variables:

| Variable | Default | Used by |
| :--- | :--- | :--- |
| `BHASHYA_DB_PATH` | `data/bhashya.db` | `db.init_db`, `db.connect` |
| `BHASHYA_UPLOAD_DIR` | `data/uploads` | upload storage, delete cleanup |
| `BHASHYA_CORS_ORIGINS` | `*` | `main.create_app` CORS middleware |
| `BHASHYA_SEED_DEMO` | `true` | `main.create_app` startup seeding |
| `BHASHYA_MAX_UPLOAD_MB` | `50` | `routers/books.py` + `services/ingestion.py` |
| `BHASHYA_STUB_PREP_DELAY` | `0.4` | `StubIngestionService.prep_delay` |

Because `get_settings()` is cached, tests that need different paths must set
environment variables **before** importing `backend.main` (that is exactly what
`smoke.py` does). `db.init_db(db_path)` / `SqliteAdapter(db_path)` accept an
explicit path override for the same reason.

### 3.3 `backend/db.py` — SQLite schema, migrations and transactions

The only file that creates connections.

| Symbol | Purpose |
| :--- | :--- |
| `BUSY_TIMEOUT_MS = 5000` | How long a connection waits for a lock. |
| `utc_now_iso()` | Current UTC timestamp as ISO-8601 string (all `*_at` columns are text like this). |
| `new_id()` | `uuid4().hex[:12]` — short ID for runtime rows (anchors, events, QA, uploads, books added via URL/demo). |
| `_MIGRATION_1` | Full initial schema (all tables, checks, indexes). |
| `MIGRATIONS` | Ordered list `[(1, _MIGRATION_1)]`; add `(2, "...")` and append rather than editing released migrations. |
| `init_db(db_path=None)` | Creates parent dir, opens a plain connection, sets `PRAGMA journal_mode = WAL`, creates `schema_migrations`, applies any version not yet recorded, commits each migration. |
| `connect(db_path=None)` | Returns a connection with: `row_factory = sqlite3.Row`, `isolation_level=None` (autocommit; transactions are explicit), `check_same_thread=False`, `busy_timeout = 5000`, `foreign_keys = ON`. |
| `connection(db_path=None)` | Context manager for one transaction. Runs `BEGIN IMMEDIATE`, yields the connection, `COMMIT`s on success, `ROLLBACK`s on any exception, always closes. |

Why the connection settings are what they are:

- **`BEGIN IMMEDIATE`** — the write lock is acquired up front and waits up to
  `busy_timeout`. With a deferred transaction, a request that reads and then
  writes can hit `SQLITE_BUSY` instantly when another writer is active (lock
  upgrade failure that busy_timeout does not cover). Every route/service writes
  inside `connection()`, so all writes queue cleanly.
- **`check_same_thread=False`** — FastAPI may create a sync generator dependency
  (`get_conn`) in one threadpool worker and run the route handler in another.
  A single connection is still only used by one request at a time.
- **WAL** — set once in `init_db` and persisted in the database file; lets the
  voice adapter and REST readers proceed with fewer lock conflicts. Concurrent
  writers still serialise through `BEGIN IMMEDIATE`.

Schema created by `_MIGRATION_1`:

| Table | Key columns | Notes |
| :--- | :--- | :--- |
| `schema_migrations` | `version`, `applied_at` | Created in `init_db`. |
| `books` | `book_id` PK, `title`, `author`, `source_type` (`pdf`/`epub`/`web`/`demo`), `source_url`, `source_path`, `language`, `status` (`preparing`/`ready`/`failed`), `prep_message`, `completeness` (`complete`/`partial`/`paywall`), `cover_url`, `chapter_count`, `current_chapter_idx`, `last_block_id`, `progress_pct`, `created_at`, `updated_at` | One row per book. |
| `chapters` | `(book_id, chapter_idx)` PK, `title`, `outline` (JSON text or NULL) | FK to `books` `ON DELETE CASCADE`. |
| `blocks` | `block_id` PK, `book_id`, `chapter_idx`, `order_idx`, `type`, `raw_text`, `language`, `asset_url`, `diagram_spec` (JSON), `code_spec` (JSON), `block_status`, `updated_at` | Composite FK `(book_id, chapter_idx)` → `chapters` cascade; `UNIQUE (book_id, chapter_idx, order_idx)`; `block_status` in `unread/read/explained/skipped/unavailable`. |
| `memory_anchors` | `anchor_id` PK, `book_id`, `chapter_idx`, `block_id` FK cascade, `kind` (`saved`/`qa_friction`), `spoken_reason`, `created_at`, `mastery` (`untested`/`solid`/`shaky`/`revisit`), `tested_at` | Saved items and "paused with a question" friction anchors. |
| `qa_history` | `qa_id` PK, `book_id`, `block_id` FK `ON DELETE SET NULL`, `question`, `answer`, `source` (`book`/`web_search`), `language`, `created_at` | Q&A turns shown on the Memory screen. |
| `unresolved_items` | `item_id` PK, `book_id`, `chapter_idx`, `block_id` FK cascade NULL-able, `kind` (`unreadable`/`partial`/`skipped`/`paywall`), `detail`, `created_at` | Partial unique index `idx_unresolved_block` on `block_id` where not NULL = one auto-managed item per block; `paywall` items use `block_id NULL` and are book-level. |
| `action_events` | `event_id` PK, `book_id` FK cascade NULL-able, `block_id` (no FK), `event_type`, `label`, `detail`, `status` (`ok`/`failed`), `created_at` | Append-only activity timeline. |
| `preferences` | `scope` (`book`/`always`), `book_id` FK cascade, `key`, `value`, `updated_at` | CHECK: `book` scope has a `book_id`, `always` scope has NULL. Unique partial index `idx_preferences_always` on `key` for `always` rows + `UNIQUE(scope, book_id, key)` for book rows. |

### 3.4 `backend/models.py` — enums, validation and API shapes

Everything shared between routers, services, seed and adapter.

**Enums** (all `str, Enum` so they serialise to plain strings):

| Enum | Values |
| :--- | :--- |
| `SourceType` | `pdf`, `epub`, `web`, `demo` |
| `BookStatus` | `preparing`, `ready`, `failed` |
| `Completeness` | `complete`, `partial`, `paywall` |
| `BlockType` | `heading`, `prose_sentence`, `diagram`, `code`, `citation`, `table` |
| `BlockStatus` | `unread`, `read`, `explained`, `skipped`, `unavailable` |
| `CursorBlockStatus` | `read`, `explained`, `skipped`, `unavailable` (what the voice agent may set; `unread` is not allowed as a cursor write) |
| `AnchorKind` | `saved`, `qa_friction` |
| `Mastery` | `untested`, `solid`, `shaky`, `revisit`; helpers `GRADED_MASTERY = {solid, shaky, revisit}`, `RECALL_MASTERY = {untested, shaky}` |
| `QASource` | `book`, `web_search` |
| `UnresolvedKind` | `unreadable`, `partial`, `skipped`, `paywall` |
| `EventStatus` | `ok`, `failed` |
| `EventType` | `save_passage`, `preference_set`, `mode_changed`, `read_finished`, `question_asked`, `block_unavailable`, `tool_failed` |
| `PreferenceScope` | `book`, `always` |
| `PreferenceKey` | `pace`, `mode`, `diagram_depth`, `explanation_language` |
| `RecallScope` | `chapter`, `saved`, `on_demand` |
| `BookSort` | `recent`, `title`, `progress` |
| `DiagramStatus` | `ready`, `unavailable` |
| `DiagramType` | `pipeline`, `layered_arch`, `chart`, `cycle`, `matrix`, `other` |

**Preference rules**

- `LANGUAGE_TAG_PATTERN = ^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})*$`, checked by
  `is_valid_language_tag(value)` (used for `explanation_language`, book
  `language`, upload form `language`, QA/URL requests).
- `PREFERENCE_CHOICES`: `pace` ∈ `normal|slow|fast`, `mode` ∈ `normal|busy`,
  `diagram_depth` ∈ `zoom0|zoom1`, `explanation_language` → `None` meaning "any
  valid language tag".
- `DEFAULT_PREFERENCES`: `pace=normal`, `mode=normal`, `diagram_depth=zoom0`.
  (`explanation_language` defaults to the book's own `language`; that default is
  applied in `services/preferences.py`.)
- `validate_preference_value(key, value)`: raises `ValueError` for unknown key,
  empty/whitespace-padded value, or value outside the allowed set/tag pattern.

**Validation helpers and base**

- `StrictModel(BaseModel)`: `extra="forbid"` — request bodies with unexpected
  fields get HTTP 422.
- `_validate_bbox(value)`: a bbox is `[x, y, w, h]` with all values in `0..1`,
  `w > 0`, `h > 0`, and `x+w`, `y+h` within the image (small tolerance 1.0001).
- `_non_empty(value)`: strips and rejects blank strings.

**Reader payload models**

- `DiagramStep`: `step_id`, `text`, `region_id`, optional validated `bbox`.
- `DiagramRegion`: `region_id`, `label`, optional validated `bbox`.
- `DiagramSpec`: `status`, `diagram_type`, `zoom0_text`, `zoom1_steps`,
  `regions`, `unreadable_notes`.
- `CodeSpec`: `language`, `purpose_explanation` (non-empty), `raw_code`.
- `BookBlock`: the exact wire shape shared by `/blocks` and the adapter:
  `block_id, chapter_idx, order_idx, type, raw_text, language, asset_url,
  diagram_spec, code_spec, block_status`. Model validator enforces
  `diagram_spec != null` when `type == "diagram"` and `code_spec != null` when
  `type == "code"`.

**Response models**

- Library: `BookCard`, `ContinueBook` (adds `chapter_title`), `BookListResponse`,
  `ContinueListResponse`, `BookDetail` (adds `source_url`, `created_at`,
  `chapters`), `ChapterSummary` (`chapter_idx, title, has_outline`),
  `ChapterBrief`, `BookRef`, `ChapterMeta`, `ChapterBlocksResponse`
  (`book, chapter, last_block_id, outline, blocks`), `BlockWithBook`,
  `BookStatusResponse`, `ProgressResponse`, `ChapterCounts`,
  `CursorUpdateResponse`, `DeleteBookResponse`, `DemoBookInfo`,
  `DemoBookListResponse`.
- Memory: `SavedItem`, `QAItem`, `UnresolvedItem`, `MemoryCounts`,
  `MemoryResponse`, `AnchorCreateResponse`, `AnchorDeleteResponse`,
  `MasteryResponse`, `QACreateResponse`, `RecallAnchor`, `RecallStartResponse`.
- Preferences: `PreferenceGetResponse`, `PreferenceSetResponse`,
  `PreferenceDeleteResponse`.
- Timeline/meta: `TimelineEvent`, `TimelineResponse`, `EventCreateResponse`,
  `HealthResponse`, `VoiceStatusResponse`.

**Request body models** (all `StrictModel`)

| Model | Fields and validation |
| :--- | :--- |
| `UrlImportRequest` | `url` (http/https + netloc), `language` (tag), `title` (optional, non-blank). |
| `DemoBookRequest` | `demo_key` (non-empty). |
| `ProgressUpdate` | `chapter_idx >= 1`, optional `block_id`. |
| `MemoryAnchorCreate` | `book_id`, `block_id`, `kind` (default `saved`), optional `spoken_reason` ≤ 1000 chars. |
| `MasteryUpdate` | `mastery: Mastery` (any of the four; REST-only endpoint may reset to `untested`). |
| `RecallStartRequest` | `book_id`, `scope: RecallScope`, optional `chapter_idx >= 1`. |
| `RecallResultRequest` | `anchor_id`, `mastery` restricted to `GRADED_MASTERY` (`solid`, `shaky`, `revisit`). |
| `QACreate` | `book_id`, `block_id`, `question`/`answer` non-blank (stripped), `source` (default `book`), `language` (default `en-IN`, validated tag). |
| `PreferenceSetRequest` | `key`, `value`, `scope` (default `book`); model validator calls `validate_preference_value`. |
| `ActionEventCreate` | optional `book_id`, optional `block_id`, `event_type`, optional `detail` ≤ 1000, `status` (default `ok`). |

### 3.5 `backend/main.py` — application assembly

`create_app()` is the only function; `app = create_app()` runs at import time.

Startup steps inside `create_app()`:

1. `settings = get_settings()`.
2. `db.init_db()` — create DB file/migrations at the configured path.
3. If `settings.seed_demo` is true, `seed.seed_default_database()` — seeds the
   three demo books only when the `books` table is empty.
4. Creates `FastAPI(title="Bhashya — READMORE backend", version="1.0.0", ...)`.
5. Adds `CORSMiddleware`: origins from settings; `allow_credentials` is `False`
   when origins contain `"*"` (wildcard + credentials is invalid in browsers),
   otherwise `True`; all methods/headers allowed.
6. Registers three exception handlers:
   - `NotFoundError` → `404 {"detail": str(exc)}`
   - `InvalidInputError` → `422 {"detail": str(exc)}`
   - `IngestionError` → `exc.status_code` (`422` by default, `413` for
     `UploadTooLargeError`) with `{"detail": str(exc)}`
   FastAPI/Pydantic request validation errors keep FastAPI's normal 422 shape.
7. Registers `GET /api/health` → `{"status": "ok"}` (`tag: meta`).
8. Includes routers in order: `books.router`, `books.blocks_router`,
   `memory.router`, `preferences.router`, `timeline.router`, `voice.router`.
9. If `backend/assets/` exists, mounts it at `/assets` via `StaticFiles`
   (serves `doet_ch2_fig1.png`, `ml_ch2_fig1.png` used by seeded diagram blocks).
10. Calls `voice.mount_voice(app, SqliteAdapter())` and stores the returned
    status dict on `app.state.voice_status` for `GET /api/voice/status`.

Module import side effects: `logging.basicConfig(level=logging.INFO)` and
`app = create_app()`. Anything importing `backend.main` (uvicorn, `smoke.py`)
initialises the database and seeds it. Run with:

```bash
uvicorn backend.main:app --reload --port 8000
```

---

## 4. Routers (`backend/routers/`)

Routers are thin. They declare paths, status codes and response models, then
call one service function with the request's connection. None of them contain
SQL.

### 4.1 `backend/routers/deps.py` — request-scoped connection

| Symbol | Purpose |
| :--- | :--- |
| `get_conn()` | Sync generator dependency: `with db.connection() as conn: yield conn`. Opens a transaction before the handler, commits after a successful response, rolls back on any exception, and closes the connection in all cases. |
| `Conn` | `Annotated[sqlite3.Connection, Depends(get_conn)]` — every route parameter typed `conn: Conn` receives the open transaction. |

One request = one connection = one `BEGIN IMMEDIATE` transaction, regardless of
how many service functions the route calls.

### 4.2 `backend/routers/books.py` — library, ingestion and reader

Two routers are defined here:

- `router = APIRouter(prefix="/api/books", tags=["books"])`
- `blocks_router = APIRouter(prefix="/api", tags=["reader"])` (just `GET /blocks/{block_id}`).

| Method + path | Handler → service | Status | Notes |
| :--- | :--- | :--- | :--- |
| `GET /api/books` | `list_books` → `books_service.list_books` | 200 | Query: `search` (title/author, case-insensitive), `source_type`, `sort` (`recent` default / `title` / `progress`). Returns `{items, total}`. |
| `GET /api/books/continue` | `continue_reading` → `books_service.continue_reading` | 200 | Ready books with `0 < progress_pct < 100`, each card plus `chapter_title`. |
| `POST /api/books/upload` | `upload_book` → `ingestion.get_ingestion_service().create_upload` + background `prepare` | 202 `BookCard` | Multipart `file` (required) + optional form `title`, `author`, `language` (`en-IN`). Validates language tag up front; reads at most `max_bytes + 1` bytes to detect oversize without buffering unlimited data; raises `UploadTooLargeError` (413). The response is the `preparing` book; polling `/status` shows progress. |
| `POST /api/books/from-url` | `import_from_url` → `create_from_url` + background `prepare` | 202 `BookCard` | Body `UrlImportRequest`. |
| `GET /api/books/demo-books` | `list_demo_books` → `seed.list_demo_books` | 200 | Registry with `in_library` flag. |
| `POST /api/books/demo` | `add_demo_book` → `_add_demo_book(payload.demo_key)` | 201 created / 200 already present | Body `DemoBookRequest`. `_add_demo_book` calls `ingestion.create_demo` and overrides `response.status_code` based on the `created` flag. |
| `POST /api/books/demo/{demo_key}` | `add_demo_book_by_key` | 201 / 200 | Path variant of the above. |
| `GET /api/books/{book_id}` | `get_book` → `books_service.get_book_detail` | 200 | Card + `source_url`, `created_at`, `chapters`. |
| `GET /api/books/{book_id}/status` | `get_book_status` → `books_service.get_book_status` | 200 | `{book_id, status, prep_message, completeness}`. |
| `DELETE /api/books/{book_id}` | `delete_book` → `books_service.delete_book` | 200 | Cascades DB rows and removes the stored upload file. |
| `GET /api/books/{book_id}/chapters` | `list_chapters` → `books_service.get_chapters` | 200 | Bare JSON array (not wrapped in `items`) of `{chapter_idx, title, has_outline}`. |
| `GET /api/books/{book_id}/chapters/{chapter_idx}/blocks` | `get_chapter_blocks` → `books_service.get_chapter_blocks` | 200 | Same payload as adapter `get_chapter_blocks` (without `ok`). |
| `GET /api/books/{book_id}/chapters/{chapter_idx}/counts` | `get_chapter_counts` → `books_service.chapter_counts` | 200 | Chapter pill counts + `current_block_id`. |
| `PUT /api/books/{book_id}/progress` | `update_progress` → `books_service.update_progress` | 200 | Body `ProgressUpdate`; sets cursor and recomputes `progress_pct`. |
| `GET /api/blocks/{block_id}` (on `blocks_router`) | `get_block` → `books_service.get_block` | 200 | Single `BookBlock` + `book_id`, `book_title`. |

Ordering note: static paths (`/continue`, `/demo-books`, `/upload`, ...) are
declared before `/{book_id}` so FastAPI does not treat them as book IDs.

How uploads flow through the router:

1. `upload_book` checks `language` with `is_valid_language_tag` (raises
   `IngestionError` → 422).
2. Reads the `UploadFile` up to limit + 1, closes it, checks size.
3. `service.create_upload(...)` writes the file and inserts a `preparing` book
   inside its own short transaction.
4. `background_tasks.add_task(service.prepare, book_id)` schedules parsing after
   the 202 response is sent. The route's own connection commits/closes before
   the background task runs; `prepare` opens its own connection.

### 4.3 `backend/routers/memory.py` — Memory screen and recall

`router = APIRouter(prefix="/api", tags=["memory"])`

| Method + path | Handler → service | Status | Notes |
| :--- | :--- | :--- | :--- |
| `GET /api/books/{book_id}/memory` | `get_book_memory` → `memory.get_memory(conn, book_id)` | 200 | 404 if book missing. |
| `GET /api/memory` | `get_memory` → `memory.get_memory(conn, book_id?)` | 200 | Cross-book feed; `?book_id=` scopes it like the path variant. |
| `POST /api/memory/anchors` | `create_anchor` → `memory.save_anchor` | 201 | Body `MemoryAnchorCreate`; returns `{ok, anchor_id}`. |
| `DELETE /api/memory/anchors/{anchor_id}` | `delete_anchor` → `memory.delete_anchor` | 200 | `{ok, anchor_id}`; 404 if unknown. |
| `PATCH /api/memory/anchors/{anchor_id}/mastery` | `update_anchor_mastery` → `memory.set_mastery` | 200 | Body `MasteryUpdate`; accepts all four masteries (REST may reset to `untested`). |
| `POST /api/recall/start` | `start_recall` → `memory.recall_start` | 200 | Body `RecallStartRequest`. |
| `POST /api/recall/result` | `record_recall_result` → `memory.recall_result` | 200 | Body `RecallResultRequest`; graded mastery only (422 for `untested`). |
| `POST /api/qa` | `log_qa` → `memory.log_qa` | 201 | Body `QACreate`; returns `{ok, qa_id}`. |

### 4.4 `backend/routers/preferences.py` — This Book / Always

`router = APIRouter(prefix="/api/books", tags=["preferences"])`

| Method + path | Handler → service | Notes |
| :--- | :--- | :--- |
| `GET /api/books/{book_id}/preferences` | `get_preferences` → `preferences_service.get_preferences` | Returns `{effective, book, always}`. |
| `PUT /api/books/{book_id}/preferences` | `set_preference` → `preferences_service.set_preference` | Body `PreferenceSetRequest`. Returns `{ok, key, value, scope, before, after, effective}`. |
| `DELETE /api/books/{book_id}/preferences/{key}` | `reset_preference` → `preferences_service.delete_preference` | Query `scope` (`book` default or `always`). `key` is typed as `PreferenceKey`, so invalid keys get 422. Returns `{ok, key, scope, removed, after: null, effective}`. |

### 4.5 `backend/routers/timeline.py` — activity feeds

`router = APIRouter(prefix="/api", tags=["activity"])`

| Method + path | Handler → service | Notes |
| :--- | :--- | :--- |
| `GET /api/books/{book_id}/timeline` | `get_book_timeline` → `timeline.list_events(book_id=...)` | Query `limit` 1–500 (default 50), `status` (`ok`/`failed`). 404 for unknown book. |
| `GET /api/timeline` | `get_timeline` → `timeline.list_events(book_id=?)` | Cross-book feed; optional `book_id`, `limit`, `status`. |
| `POST /api/timeline` | `create_event` → `timeline.log_event` | 201. Body `ActionEventCreate`. REST mirror of the adapter's `log_action_event` (for tools/tests); returns `{ok, event}`. |

Both list endpoints return `{items, total}` newest first.

### 4.6 `backend/routers/voice.py` — optional `bhashya_voice` mount

Never vendors or edits the voice package; only consumes it if present.

| Symbol | Purpose |
| :--- | :--- |
| `router` | `APIRouter(prefix="/api/voice", tags=["voice"])` with `GET /status`. |
| `voice_status(request)` | Reads `request.app.state.voice_status`, falling back to `{mounted: false, adapter: "sqlite", integration: null}`. Always answers. |
| `mount_voice(app, adapter)` | Imports `bhashya_voice` inside `try/except`. On import failure logs one info line and returns the not-mounted dict. Requires a `bhashya_voice.router`; also looks at optional `bhashya_voice.app` module. Calls `_wire_adapter`, then `app.include_router(voice_router)`, logs, and returns `{mounted: true, adapter: "sqlite", integration: <hook>}`. If mounted but no hook matched, logs a warning and reports `integration: "unwired"`. |
| `_wire_adapter(app, modules, voice, adapter)` | Tries adapter handoff hooks in order; returns a description of the first match. |

Adapter handoff priority (checked on `bhashya_voice`, then `bhashya_voice.app`):

1. **Setter function** — first callable named `set_adapter`, `configure_adapter`,
   `set_backend_adapter`, `register_adapter` or `init_adapter`; called as
   `setter(adapter)`. Reported as `"<module>.<name>(adapter)"`.
2. **FastAPI dependency** — first callable named `get_adapter` or
   `get_backend_adapter`; installed as
   `app.dependency_overrides[dependency] = lambda: adapter`. Reported as
   `"app.dependency_overrides[<module>.<name>] = lambda: adapter"`.
3. **Module global** — if the root `bhashya_voice` module has an attribute
   `adapter` or `backend_adapter`, it is assigned the adapter instance. Reported
   as `"bhashya_voice.<name> = adapter"`.

Log messages: `bhashya_voice not installed; voice routes disabled (...)` on
missing package; `bhashya_voice has no 'router'; voice routes disabled`;
`bhashya_voice router mounted (<hook>)`.

---

## 5. Services (`backend/services/`)

All service functions take an open `sqlite3.Connection` as their first
argument and never commit/rollback themselves — the caller's `db.connection()`
owns the transaction. They raise `NotFoundError` (→ 404 / `{ok: False}`) or
`InvalidInputError` (→ 422 / `{ok: False}`).

### 5.1 `backend/services/errors.py`

| Class | Base | Meaning |
| :--- | :--- | :--- |
| `NotFoundError` | `LookupError` | Row or parent resource does not exist → HTTP 404. |
| `InvalidInputError` | `ValueError` | Business validation failure → HTTP 422. |

`main.py` maps them to HTTP responses; `SqliteAdapter._call` maps them to
`{"ok": False, "error": ...}`. `ingestion.py` defines its own `IngestionError`
(also a `ValueError` subclass) with an HTTP `status_code` attribute.

### 5.2 `backend/services/books.py` — the largest service

Owns books, chapters, blocks, reading position, progress and unresolved sync.

**Constants / small helpers**

- `CARD_FIELDS` — columns that form a `BookCard` (see `book_card`).
- `snippet(text, limit=120)` — collapses whitespace and truncates with `…`.
- `require_book(conn, book_id)` — `SELECT * FROM books WHERE book_id = ?`,
  raises `NotFoundError` if missing. Most other functions call this first.

**Books**

| Function | What it does |
| :--- | :--- |
| `book_card(row)` | Picks `CARD_FIELDS` from a `books` row into a dict. |
| `create_book(conn, *, book_id=None, title, author, source_type, language="en-IN", source_url=None, source_path=None, status="preparing", prep_message=None, completeness="complete", cover_url=None, created_at=None, updated_at=None)` | Inserts a book row (generates `book_id` if absent, timestamps if absent); returns the full row dict. |
| `list_books(conn, *, search=None, source_type=None, sort="recent")` | Filters with `LOWER(title) LIKE %term% OR LOWER(author) LIKE %term%` and optional `source_type`. Sort map: `recent` → `updated_at DESC, rowid DESC`; `title` → `title COLLATE NOCASE ASC, updated_at DESC`; `progress` → `progress_pct DESC, updated_at DESC`. Returns card dicts. |
| `continue_reading(conn)` | Joins the current chapter title; selects `status='ready' AND progress_pct > 0 AND progress_pct < 100`; returns card + `chapter_title`. |
| `get_book_detail(conn, book_id)` | Card + `source_url`, `created_at`, ordered `chapters: [{chapter_idx, title}]`. |
| `get_book_status(conn, book_id)` | `{book_id, status, prep_message, completeness}`. |
| `delete_book(conn, book_id)` | `DELETE FROM books` (FK cascade removes chapters, blocks, anchors, QA, unresolved items, events, book prefs). Then removes `source_path` **only if** its resolved location is inside the configured upload dir and is a file; returns `{ok: True, book_id}`. |
| `update_book_prepared(conn, book_id, *, chapter_count, prep_message="Ready to read", completeness=None)` | Sets `status='ready'`, message, chapter count, optional completeness, `updated_at`. Called by ingestion when parsing finishes. |
| `mark_book_failed(conn, book_id, prep_message)` | Sets `status='failed'`, message, `updated_at`. Called by ingestion on parse failure. |

**Chapters and blocks**

| Function | What it does |
| :--- | :--- |
| `insert_chapter(conn, book_id, chapter_idx, title, outline=None)` | Inserts a chapter; `outline` is JSON-encoded when not `None`. |
| `get_chapters(conn, book_id)` | Requires the book; returns `[{chapter_idx, title, has_outline}]` ordered by index. |
| `block_from_row(row)` | Converts a `blocks` row to the `BookBlock` wire dict: JSON-decodes `diagram_spec`/`code_spec` and validates through `BookBlock` (so invalid stored specs fail loudly). |
| `insert_block(conn, *, book_id, chapter_idx, type, raw_text, order_idx=None, block_id=None, language="en-IN", asset_url=None, diagram_spec=None, code_spec=None, block_status="unread", updated_at=None)` | If `order_idx` is omitted, appends after `MAX(order_idx)` in that chapter. Validates via `BookBlock` (spec required for diagram/code), JSON-encodes specs, inserts, returns the wire dict. |
| `get_chapter_blocks(conn, book_id, chapter_idx)` | Requires book and chapter; returns `{book: {book_id, title, language}, chapter: {chapter_idx, title}, last_block_id, outline, blocks: [BookBlock...]}` ordered by `order_idx`. Shared by REST and adapter. |
| `get_block(conn, block_id)` | Block wire dict + `book_id`, `book_title`; 404 if unknown. |
| `display_text_for_block_row(row, limit=None)` | Human-readable text used by recall/memory: diagrams prefer `diagram_spec.zoom0_text`, code prefers `code_spec.purpose_explanation`, otherwise `raw_text`. Applies `snippet` when `limit` is given. |

**Progress and chapter pills**

| Function | What it does |
| :--- | :--- |
| `compute_progress(conn, book_id, chapter_idx, block_id)` | `round(100 * done / total, 1)` over all blocks in the book. With a `block_id`, `done` counts blocks in earlier chapters plus blocks in the same chapter up to and including that block's `order_idx` (so the cursor block counts as reached). With `block_id=None`, counts all blocks in chapters before `chapter_idx`. Returns `0.0` if the book has no blocks or the block is unknown. |
| `update_progress(conn, book_id, chapter_idx, block_id=None)` | Validates book/chapter; if `block_id` is given it must exist and belong to that book+chapter (else `InvalidInputError`); if omitted, falls back to the chapter's first block. Updates `current_chapter_idx`, `last_block_id`, `progress_pct`, `updated_at`; returns `{ok, book_id, current_chapter_idx, last_block_id, progress_pct}`. Does not touch block statuses or unresolved items. |
| `chapter_counts(conn, book_id, chapter_idx)` | Groups block statuses: `read = read + explained`, `skipped = skipped`, `unresolved = unavailable`, `total` all; `current_block_id` from `_current_block_in_chapter`. |
| `_current_block_in_chapter(conn, book, chapter_idx)` | Returns `book.last_block_id` if it is in this chapter; else the first `unread` block in the chapter; else the chapter's first block; else `None`. |
| `update_session_cursor(conn, book_id, chapter_idx, block_id, block_status)` | The adapter's cursor write (see below). |

`update_session_cursor` step by step:

1. Requires the book; parses `block_status` as `CursorBlockStatus`
   (`read`, `explained`, `skipped`, `unavailable`) — anything else is
   `InvalidInputError`.
2. Requires the chapter, requires the block, and requires the block to belong
   to that book + chapter.
3. Sets `blocks.block_status` and `updated_at`.
4. Recomputes progress and updates the book's cursor (`current_chapter_idx`,
   `last_block_id`, `progress_pct`).
5. Calls `_sync_unresolved` and returns
   `{ok, book_id, chapter_idx, block_id, block_status, progress_pct,
   unresolved_item_id}`. It logs **no** timeline event; the voice agent logs
   `block_unavailable` etc. itself.
6. `_sync_unresolved(conn, block, status, now)`:
   - `unavailable` → upsert (by `block_id`) an unresolved item of kind
     `unreadable` with detail `"Couldn't read this <type>: <snippet>"`.
   - `skipped` → upsert an item of kind `skipped` with detail
     `"Skipped during narration: <snippet>"`.
   - `read` / `explained` → delete unresolved items for that block whose kind
     is `unreadable`, `skipped` or `partial` (book-level `paywall` items are not
     touched) and return `None`.
   - Upsert reuses the existing `item_id` so the one-item-per-block index is
     preserved, updating chapter, kind, detail and `created_at`.

### 5.3 `backend/services/memory.py` — anchors, Q&A, unresolved items, recall

**Constants**

- `UNRESOLVED_LABELS`: `unreadable → "Unreadable"`, `partial → "Partial"`,
  `skipped → "Skipped"`, `paywall → "Paywall"`.
- `QA_SOURCE_LABELS`: `book → "From Book"`, `web_search → "Web Search"`.
- `_ANCHOR_JOIN` / `_ANCHOR_COLUMNS`: shared join of `memory_anchors` →
  `blocks` → `books` with the block columns needed for prompts.

**Anchors**

| Function | What it does |
| :--- | :--- |
| `save_anchor(conn, book_id, block_id, kind="saved", spoken_reason=None)` | Validates `kind` (`saved`/`qa_friction`), requires book and block, checks block belongs to book. Blank reason becomes `None`. **One anchor per (block_id, kind)**: if one exists, a non-null `spoken_reason` updates it and the existing `anchor_id` is returned (mastery and created_at preserved); otherwise inserts a new `untested` anchor. Does **not** log `save_passage` (the voice tool does that). Returns `{ok, anchor_id}`. |
| `delete_anchor(conn, anchor_id)` | 404 if missing; deletes and returns `{ok, anchor_id}`. |
| `set_mastery(conn, anchor_id, mastery, *, allow_untested=True)` | Parses mastery; if `allow_untested=False` and mastery is not in `GRADED_MASTERY`, raises `InvalidInputError`. Requires anchor. Sets `mastery` and `tested_at` (current time, or `NULL` for `untested`). Returns `{ok, anchor_id, mastery, tested_at}`. REST uses the default (`untested` allowed); the adapter and `recall_result` pass `allow_untested=False`. |

**Q&A**

- `log_qa(conn, book_id, block_id, question, answer, source, language="en-IN")`
  requires the book, validates `source` (`book`/`web_search`), strips and
  requires non-empty question and answer, validates the language tag, and when
  `block_id` is provided checks the block exists and belongs to the book. It
  inserts into `qa_history` and returns `{ok, qa_id}`. Q&A never creates anchors
  or events here.

**Memory screen**

`get_memory(conn, book_id=None)` returns one payload used by both
`GET /api/books/{book_id}/memory` and `GET /api/memory`:

- `saved`: anchor rows joined with block/book, newest first. Each item carries
  `anchor_id, book_id, book_title, chapter_idx, block_id, block_type, kind,
  text` (via `display_text_for_block_row`), `asset_url, spoken_reason, mastery,
  created_at, source_label` (`"From <book title>"`).
- `qa_history`: Q&A rows newest first with `qa_id, book_id, book_title,
  block_id, question, answer, source, source_label, language, created_at`.
- `unresolved`: unresolved rows newest first with `item_id, book_id,
  book_title, block_id, chapter_idx, kind, detail, created_at, label`.
- `counts`: `ready_to_review` = anchors whose mastery is `untested` or `shaky`;
  `saved` = number of anchor rows; `qa` = number of QA rows; `unresolved` =
  number of unresolved rows.

With `book_id`, all three lists and counts are scoped to that book (404 if it
does not exist); without it they cover the whole library.

**Recall engine**

`recall_start(conn, book_id, scope, chapter_idx=None)` — picks anchors to quiz:

| Scope | Pool | Ordering | Limit | Empty reason |
| :--- | :--- | :--- | :--- | :--- |
| `chapter` | Anchors in the target chapter (uses `chapter_idx` if given, else `book.current_chapter_idx`; 404 if chapter missing) | `qa_friction` first, then saved non-diagram blocks, then diagram anchors; within each group newest first | 2 | `No memory anchors saved in Chapter <n> yet.` |
| `saved` | Book anchors with mastery `untested` or `shaky` (both anchor kinds) | `shaky` first, then `untested`; newest first within group | 4 | `No untested or shaky anchors to review yet.` |
| `on_demand` | Book anchors whose mastery is not `solid` | rank `shaky` (0) → `untested` (1) → `revisit` (2); newest first within rank | 3 | `Nothing to review yet — save a passage or ask a question first.` |

Returns `{anchors: [RecallAnchor...], total, scope, reason}` where `reason` is
`None` when at least one anchor is returned. `_recall_anchor(row)` builds each
entry: `anchor_id, prompt, quoted_reason (= spoken_reason), mastery, block_id,
block_type, chapter_idx, kind`. Prompt text is 180-char display text wrapped by
block type: diagrams → `"Explain what this diagram shows: \"...\""`, code →
`"Explain what this code does: \"...\""`, other prose → `"Explain in your own
words: \"...\""`; `qa_friction` anchors use `'You paused here with a question.
Now explain it back: "..."'`.

`recall_result(conn, anchor_id, mastery)` is just
`set_mastery(..., allow_untested=False)` — only `solid`, `shaky`, `revisit` are
accepted.

### 5.4 `backend/services/preferences.py` — merge and event logging

Merge rule: **effective = defaults ← always-scope rows ← book-scope rows**.
Defaults come from `DEFAULT_PREFERENCES` plus
`explanation_language = book.language`.

| Function | What it does |
| :--- | :--- |
| `_defaults_for_book(book)` | Defaults dict with the book-language fallback. |
| `_scoped_map(conn, scope, book_id)` | `{key: value}` for `always` (`book_id IS NULL`) or `book` scope. |
| `_effective(book, book_map, always_map)` | Dict merge `defaults | always | book`. |
| `_parse_key(key)` / `_parse_scope(scope)` | Enum conversion with `InvalidInputError` on bad values. |
| `get_preferences(conn, book_id)` | Requires book; returns `{effective, book, always}`. |
| `_current_effective(conn, book)` | Recomputes effective map for an already-fetched book row (used after writes). |
| `_log_mode_change(conn, book_id, before, after)` | If `before["mode"] != after["mode"]`, logs a `mode_changed` event with detail `f"{before.title()} → {after.title()}"` (e.g. `Normal → Busy`). |
| `set_preference(conn, book_id, key, value, scope)` | Validates book, key, scope, value with `validate_preference_value`. Captures effective map before, and the raw value of the changed scope (`before`). Upserts the row (`UPDATE ... WHERE scope/key/book_id IS ?`, else `INSERT`). Captures effective map after. Always logs `preference_set` with detail `"<key> = <value>"`; then `_log_mode_change`. Returns `{ok, key, value, scope, before (raw scoped value or None), after (= value), effective (merged value for that key after)}`. |
| `delete_preference(conn, book_id, key, scope)` | Validates book/key/scope. Deletes the scoped row (`removed` = rowcount > 0). Recomputes effective. Only if a row was actually removed, logs `preference_set` with detail `"<key> cleared"` and `_log_mode_change`. Returns `{ok, key, scope, removed, after: None, effective (merged value after)}`. |

Because `always` rows are global, a book-scoped write still logs its events
under the book passed to the route (`book_id`), and whether `mode_changed` is
logged depends on the full effective mode for that book (so clearing a book
override can restore `always` mode and produce a `Mode changed · Busy → Normal`
event alongside `Preference updated · mode cleared`).

### 5.5 `backend/services/timeline.py` — labels and feeds

`EVENT_LABEL_BASE` maps event types to base labels:

| `event_type` | Base label (full label is `base · detail` when detail is non-empty) |
| :--- | :--- |
| `save_passage` | `Saved a passage` |
| `preference_set` | `Preference updated` |
| `mode_changed` | `Mode changed` |
| `read_finished` | `Finished reading` |
| `question_asked` | `Asked a question` |
| `block_unavailable` | `Couldn't read a block` |
| `tool_failed` | `Tool failed` |

| Function | What it does |
| :--- | :--- |
| `compose_label(event_type, detail)` | `"<base> · <detail>"` when cleaned detail is non-empty, otherwise just `"<base>"`. |
| `_event_from_row(row)` | Validates a row through `TimelineEvent` and returns its JSON-mode dict. |
| `log_event(conn, *, event_type, book_id=None, block_id=None, detail=None, status="ok", label=None, created_at=None)` | Validates `event_type` and `status` enums. Strips detail (blank → `None`). If `book_id` given, requires the book. If `block_id` given, requires the block, rejects a block that belongs to another book, and fills `book_id` from the block when omitted. Generates `event_id`, composes the label unless one is passed explicitly, inserts, returns the `TimelineEvent` dict (`event_id, book_id, block_id, event_type, label, detail, status, created_at`). |
| `list_events(conn, *, book_id=None, limit=50, status=None)` | Validates optional book (404 if unknown) and status. Builds a filtered query; `total` counts all matches, `items` applies `ORDER BY created_at DESC, rowid DESC LIMIT ?`. Returns `{items, total}`. |

Which side logs what: `memory.save_anchor` does **not** log `save_passage`;
`log_action_event` (HTTP `POST /api/timeline` or adapter) is the explicit path
for voice-agent events (`save_passage`, `question_asked`, `read_finished`,
`tool_failed`, `block_unavailable`). `preferences.set_preference` /
`delete_preference` are the only services that log automatically
(`preference_set` + `mode_changed`).

### 5.6 `backend/services/ingestion.py` — upload/URL intake + parser handoff

This file is the boundary between the backend and the real document parser
(Teammate 1 / Sarvam Vision pipeline). Everything except `prepare()` is done.

**Constants and errors**

- `ALLOWED_EXTENSIONS = {".pdf": SourceType.PDF, ".epub": SourceType.EPUB}`.
- `PAYWALL_MARKERS = ("paywall", "premium", "subscribe", "subscriber")`.
- `IngestionError(ValueError)` with class attribute `status_code = 422`.
- `UploadTooLargeError(IngestionError)` with `status_code = 413`.
- `_looks_like_paywall(url)`: lowercased `netloc + path + query` contains any
  marker (stub heuristic).
- `_parse_http_url(url)`: strips and requires scheme `http`/`https` and a netloc
  (else `IngestionError`).

**`IngestionService` (ABC)** — shared validation/storage; subclass and override
`prepare`.

| Method | Behaviour |
| :--- | :--- |
| `__init__(self, *, prep_delay=0.0)` | Stores delay used by the stub. |
| `create_upload(self, *, filename, content, title=None, author=None, language="en-IN")` | Checks extension (case-insensitive) in `ALLOWED_EXTENSIONS`, rejects empty content, rejects `len(content) > max_upload_mb * 1024 * 1024` (`UploadTooLargeError`). Creates `upload_dir` if needed, generates `book_id = new_id()`, writes `upload_dir/<book_id><ext>` **before** DB insert. Title fallback: cleaned filename stem with `_`/`-` turned into spaces and title-cased, else `"Untitled book"`; author fallback `"Unknown author"`. Inserts via `books_service.create_book` with `source_path=str(stored_path)`, `status="preparing"`, `prep_message="Preparing Chapter 1..."`. Returns the inserted book row dict. |
| `create_from_url(self, *, url, language="en-IN", title=None)` | Validates URL; hostname is `urlparse(url).hostname` (or netloc) without `www.`; default title = hostname, author = hostname; inserts a `web` book with `source_url`, `status="preparing"`, `prep_message="Fetching the page and preparing Chapter 1..."`. |
| `create_demo(self, demo_key)` | Delegates to `seed.ensure_demo_book(conn, demo_key)` → `(book_row, created)`. |
| `prepare(self, book_id)` | `@abstractmethod` — the single handoff point. |

**Stub fixtures**

- `_fixture_block(block_type, raw_text, **extra)` — helper dict.
- `_UPLOAD_DIAGRAM` — ready `pipeline` diagram: `zoom0_text`, 3 `zoom1_steps`
  (`s1` parse, `s2` blocks, `s3` reader) each with a normalized `bbox`, 4
  `regions` (source, parse, blocks, reader) with bboxes, `unreadable_notes=None`.
- `_UPLOAD_CODE` — Python `next_block(block_ids, current)` helper with
  `purpose_explanation`.
- `build_stub_fixture(book)` — two chapters for uploads/non-paywalled URLs:
  - Chapter 1 "Overview" (outline list, 7 blocks: heading, 3 prose sentences
    mentioning the book title, the pipeline diagram, the code block, a citation
    placeholder);
  - Chapter 2 "Key Ideas" (no outline; heading + 2 prose blocks).
- `build_paywall_fixture(book)` — Chapter 1 "Preview": heading + 2 prose blocks
  (one mentions the source URL, one says the rest is behind a paywall).

**`StubIngestionService(IngestionService)`**

`async prepare(book_id)` is marked `REPLACE ME (Teammate 1)`:

1. If `prep_delay > 0`, `await asyncio.sleep(prep_delay)` (lets the API show
   `preparing` before flipping to `ready`).
2. Opens a `db.connection()`, reloads the book. If missing or no longer
   `preparing`, returns quietly.
3. Decides paywall: `source_type == web` and `_looks_like_paywall(source_url)`.
4. Inserts chapters/blocks from the chosen fixture into the same transaction.
5. For paywall: inserts one unresolved item (`chapter_idx=1`, `block_id NULL`,
   `kind='paywall'`, detail about the paywall preview).
6. `books_service.update_book_prepared(...)`: `chapter_count`, `prep_message`
   `"Ready to read"` or `"Preview only · page is behind a paywall"`,
   completeness `complete` or `paywall`.
7. Any exception is logged with traceback; it then tries a fresh connection to
   `books_service.mark_book_failed(book_id, "Preparation failed: ...")` (failures
   there are logged too). The background task never propagates exceptions.

**Factory**

`_service` module global and `get_ingestion_service()` return the singleton
`StubIngestionService(prep_delay=get_settings().stub_prep_delay)`. To plug in a
real parser: subclass `IngestionService`, implement `async prepare(self,
book_id)` (write chapters/blocks with `books_service.insert_chapter` /
`insert_block` and finish with `update_book_prepared`, or `mark_book_failed`),
and either swap this factory or replace `StubIngestionService.prepare`.

### 5.7 `backend/services/adapter.py` — `SqliteAdapter`

Implements the 8-method `BackendAdapter` contract for the voice agent, reusing
the exact same service functions as REST.

| Symbol | Purpose |
| :--- | :--- |
| `SqliteAdapter(db_path=None)` | Stores an optional DB path override (defaults to settings when `None`). No connection is held between calls. |
| `_call(self, fn)` | Runs `fn(conn)` inside `db.connection(self.db_path)` in a worker thread via `asyncio.to_thread`. Catches `NotFoundError` and `ValueError` (includes `InvalidInputError`) → `{"ok": False, "error": str(exc)}`. Catches any other exception → logs the traceback and returns `{"ok": False, "error": "internal error: ..."}`. Never raises, and a failure rolls back because it happened inside the `with`. |
| `async get_chapter_blocks(book_id, chapter_idx)` | `{"ok": True, **books.get_chapter_blocks(...)}` — same payload as REST plus `ok`. |
| `async save_memory_anchor(book_id, block_id, kind="saved", spoken_reason=None)` | `memory.save_anchor` → `{ok, anchor_id}`. No timeline event is logged (voice tool logs `save_passage`). |
| `async update_anchor_mastery(anchor_id, mastery)` | `memory.set_mastery(..., allow_untested=False)` → `{ok, anchor_id, mastery}` (adapter strips `tested_at`). Rejects `untested`. |
| `async log_qa(book_id, block_id, question, answer, source, language="en-IN")` | `memory.log_qa` → `{ok, qa_id}`. Note the protocol lists `language` as required; the adapter supplies a default. `block_id` may be `None`. |
| `async get_preferences(book_id)` | `preferences.get_preferences(...)["effective"]` → `{ok, preferences: {key: value}}`. |
| `async set_preference(book_id, key, value, scope)` | `preferences.set_preference` → `{ok, before, after, effective}`. Logs `preference_set` (and `mode_changed` when effective mode flips), same as REST. |
| `async log_action_event(book_id, block_id, event_type, detail=None, status="ok")` | `timeline.log_event` → `{ok, event_id, label}`. |
| `async update_session_cursor(book_id, chapter_idx, block_id, block_status)` | `books.update_session_cursor` → `{ok, book_id, chapter_idx, block_id, block_status, progress_pct, unresolved_item_id}`. |

Argument order for `update_session_cursor` is `(book_id, chapter_idx, block_id,
block_status)` per `VOICE_AGENT_SPEC.md` line 181.

Concurrency: each adapter call gets its own connection from `db.connection()`
(`BEGIN IMMEDIATE` + `busy_timeout`), so simultaneous voice-tool writes and REST
writes serialise cleanly instead of failing with "database is locked".

### 5.8 `backend/adapters/protocol.py` — the contract

Typing-only module (no FastAPI, no SQLite imports; it does import enum names
from `backend.models`). Used by `bhashya_voice` to type against the adapter; the
implementation lives in `services/adapter.py`.

**Wire TypedDicts**

- `DiagramStepDict` (`step_id, text, region_id, bbox?`),
  `DiagramRegionDict` (`region_id, label, bbox?`),
  `DiagramSpecDict` (`status, diagram_type, zoom0_text, zoom1_steps, regions,
  unreadable_notes`), `CodeSpecDict` (`language, purpose_explanation, raw_code`).
- `BookBlockDict`: `block_id, chapter_idx, order_idx, type, raw_text, language,
  asset_url, diagram_spec, code_spec, block_status`.
- `BookRefDict` (`book_id, title, language`), `ChapterRefDict` (`chapter_idx,
  title`), `ChapterBlocksPayload` (`book, chapter, last_block_id, outline,
  blocks`).

**Result TypedDicts** (all `total=False`, success fields plus `ok` / `error`):

- `ChapterBlocksResult`, `AnchorResult`, `MasteryResult`, `LogQaResult`,
  `PreferencesResult`, `SetPreferenceResult`, `ActionResult`, `CursorResult`.

**`BackendAdapter(Protocol)`** — `@runtime_checkable`, all methods `async`:

1. `get_chapter_blocks(book_id, chapter_idx)`
2. `save_memory_anchor(book_id, block_id, kind=AnchorKind.SAVED, spoken_reason=None)`
3. `update_anchor_mastery(anchor_id, mastery)`
4. `log_qa(book_id, block_id, question, answer, source, language)`
5. `get_preferences(book_id)`
6. `set_preference(book_id, key, value, scope)`
7. `log_action_event(book_id, block_id, event_type, detail=None, status=EventStatus.OK)`
8. `update_session_cursor(book_id, chapter_idx, block_id, block_status)`

Docstring contract: never raise for normal failures (missing row, bad input, DB
error); catch, roll back and return `{"ok": False, "error": ...}`.

---

## 6. Seed data (`backend/seed.py`)

Runs once on startup when the `books` table is empty and
`BHASHYA_SEED_DEMO=true`; also backs the "Add demo book" endpoints. All demo
rows use fixed readable IDs (`demo_doet`, `doet_ch2_b006`, ...); timestamps are
relative to seed time via `_ago(now, days=..., hours=..., minutes=...)` so the
timeline looks recent. Prose is original fixture copy written for the demo.

**Registry**

`DemoBook` dataclass: `demo_key, book_id, title, author, source_type, language,
description, chapter_count`.

`DEMO_BOOKS` maps three keys:

| `demo_key` | `book_id` | Title / author | Type | Chapters |
| :--- | :--- | :--- | :--- | :--- |
| `design-of-everyday-things` | `demo_doet` | The Design of Everyday Things — Don Norman | `demo` | 3 |
| `intro-to-ml` | `demo_ml` | Introduction to Machine Learning — Bhashya Demo Notes | `demo` | 3 |
| `atomic-habits` | `demo_atomic` | Atomic Habits — James Clear | `web` | 1 |

**Insert helpers** (thin wrappers around `books_service.insert_block` /
`timeline.log_event` using fixed IDs and explicit timestamps)

- `_heading(conn, book_id, ch, block_id, text, status="unread")`,
  `_prose(...)` (`prose_sentence`), `_citation(...)`.
- `_insert_anchor(conn, *, anchor_id, book_id, block_id, kind, spoken_reason,
  mastery, created_at, tested_at=None)`.
- `_insert_qa(conn, *, qa_id, book_id, block_id, question, answer, source,
  created_at, language="en-IN")`.
- `_insert_unresolved(conn, *, item_id, book_id, chapter_idx, block_id, kind,
  detail, created_at)`.
- `_insert_pref(conn, *, scope, book_id, key, value, updated_at)`.
- `_event(conn, *, event_type, book_id, block_id, detail, created_at, status="ok")`
  — calls `timeline.log_event` so labels are composed by the same rule as
  runtime events.
- `_stamp_book(conn, book_id, *, created_at, updated_at)` — overrides the
  auto timestamps on the book row after blocks are inserted.

**Builders** (`_build_doet`, `_build_ml`, `_build_atomic`, dispatched through
`_BUILDERS` keyed by `demo_key`)

1. `_build_doet` — `demo_doet`, 3 chapters (5 + 10 + 4 = 19 blocks).
   Chapter 2 is the showcase (10 blocks): prose, the action-cycle diagram
   (`doet_ch2_fig1.png`, `DiagramSpec` with 5 `zoom1_steps` and 5 region
   bboxes) and a small code listing (`doet_ch2_b007`, Python). Reading state is
   mid-Chapter 2: `current_chapter_idx=2`, cursor block `doet_ch2_b004`,
   `progress_pct=47.4`. Seeds 4 memory anchors (3 `saved` with
   `solid`/`untested`/`shaky` mastery + 1 `qa_friction` `untested`, all in
   Chapter 2), 3 Q&A rows (one `web_search`), and 13 timeline events (reading
   finished, saved passages, questions, preference/mode changes, one failed
   `tool_failed`). Preferences: `always` mode `busy`, pace `normal`,
   explanation language `en-IN`; book-scope mode `normal` (so this book is the
   one in Normal mode).
2. `_build_ml` — `demo_ml`, 3 chapters (5 + 8 + 6 = 19 blocks).
   Chapter 2 has the ML pipeline diagram (4 steps, 5 regions) plus a
   gradient-descent code block. Chapter 3 includes an `unavailable` diagram
   (`ml_ch3_b004`) and a `skipped` table (`ml_ch3_b005`), mirrored by two
   `unresolved_items` (kinds `unreadable` and `skipped`, so the Unresolved /
   Memory screen has data). Cursor `ml_ch2_b003`, `progress_pct=42.1`; 3 anchors
   (2 saved in Chapter 2, 1 `qa_friction` in Chapter 3), 2 Q&A rows, 5 timeline
   events.
3. `_build_atomic` — `demo_atomic`, `source_type="web"`,
   `completeness="paywall"`, `status="ready"`, 1 preview chapter with a heading
   and two prose blocks, one book-level unresolved item (`kind="paywall"`,
   `block_id=NULL`, `chapter_idx=1`), and 1 timeline event. Used to show the
   Paywall/Unresolved state.

**Public functions**

| Function | Purpose |
| :--- | :--- |
| `list_demo_books(conn)` | All `DEMO_BOOKS` as dicts (`demo_key, book_id, title, author, source_type, language, chapter_count, description, in_library`), where `in_library` checks the current `books` table. |
| `ensure_demo_book(conn, demo_key)` | Looks up the spec (404 `NotFoundError` if unknown). If the book row already exists returns `(row, False)`; otherwise runs its builder and returns `(row, True)`. Used by `POST /api/books/demo...`. |
| `seed_if_empty(conn)` | If `books` count > 0 returns `False`; else runs every builder with one shared `now` and returns `True`. |
| `seed_default_database()` | Opens a `db.connection()` and calls `seed_if_empty`. Called from `main.create_app`. |

Non-code assets: `backend/assets/demo/doet_ch2_fig1.png` and
`ml_ch2_fig1.png` are 640×400 placeholder PNGs generated for the seed blocks'
`asset_url` (`/assets/demo/...`) and served by the `/assets` static mount.

---

## 7. Verification script (`backend/smoke.py`)

Run from anywhere (it adds the repo root to `sys.path`):

```bash
python backend/smoke.py
```

What it does before importing the app:

1. Creates a temp directory `bhashya_smoke_*`.
2. Sets `BHASHYA_DB_PATH`, `BHASHYA_UPLOAD_DIR`, `BHASHYA_SEED_DEMO=true` and
   `BHASHYA_STUB_PREP_DELAY=0` in `os.environ` **before** importing
   `backend.main`, so `get_settings()` and the module-level `app` pick them up.
   It never touches `data/bhashya.db` or `data/uploads/`.
3. Uses `fastapi.testclient.TestClient(app)` as a context manager (runs app
   startup: migrate + seed + voice mount) and a `SqliteAdapter(DB_PATH)` pointed
   at the same temp DB.

Helpers: `section(title)` prints a heading; `check(condition, label, detail)`
increments the global `PASSED` counter or raises `AssertionError`; `call(coro)`
is a tiny `await` wrapper used for adapter calls.

Sections (122 checks at the time of writing):

1. **health, seeded library, continue reading** — `/api/health`, 3 seeded books,
   DOET card ready, continue list with progress and `chapter_title`, search /
   `source_type` filters, title sort, demo registry, `/api/voice/status`.
2. **demo reader payload** — chapters, chapter blocks payload for DOET
   chapter 2, `last_block_id` + outline, block ordering, diagram spec steps and
   bboxes, code spec, `BookBlock` field set, `/assets` PNG served, single block
   endpoint, seeded counts for DOET ch2 and ML ch3, `PUT /progress` cursor move
   and restore.
3. **upload + URL import (stub ingestion)** — rejects `.txt` and empty uploads,
   accepts a PDF with 202 `preparing`, stub finishes to `ready`, uploaded file
   lands in the temp upload dir, fixture chapters contain diagram + code and
   ordered blocks, non-http URL rejected, URL import becomes ready, paywalled
   URL (marker in URL) ends with `completeness=paywall` and an unresolved item.
4. **preferences: book overrides always, reset restores always** — seeded
   values, book-mode override, merged GET, deleting the book override returns
   the `always` effective value, timeline contains mode-change labels, clearing
   reveals `always` pace, invalid mode/diagram_depth/language/key/extra-field
   payloads return 422, setting `diagram_depth=zoom1`.
5. **SqliteAdapter: all 8 methods** — `get_chapter_blocks` equals REST blocks
   payload, `save_memory_anchor`, `log_action_event` label composition, `log_qa`,
   `update_session_cursor` with `unavailable` creates an `unreadable` item,
   memory lists it, skipping converts it to `skipped`, reading resolves it,
   mastery update, `get_preferences`, `set_preference` logging, etc.
6. **SqliteAdapter: failures return ok=False and never raise** — unknown
   book/block/anchor, bad enum values, mismatched chapter/block, invalid cursor
   status, bad QA, etc. all come back as `{"ok": False, "error": ...}`.
7. **recall** — `recall/start` and `recall/result` flows (chapter priorities,
   saved queue shaky/untested, solid anchors leaving the queue, empty-recall
   reason, rejecting `untested` result, seeded recall expectations).
8. **timeline + validations + delete** — per-book feed, newest-first order,
   `status=failed` filter, bad status 422, cross-book feed, `POST /api/timeline`,
   bad event type 422, 404s for unknown book/chapter/block/anchor/counts,
   bad anchor/mastery/preference values 422, `DELETE` book cascades, deleting
   an upload removes its stored file.
9. **demo book remove + re-add** — delete `demo_atomic`, its memory 404s,
   re-add by key returns 201, re-adding the same demo returns 200, paywall
   unresolved item is restored.
10. **concurrent writes (REST + adapter)** — 8 threads issue REST preference
    PUT + timeline GET pairs while 8 other threads run
    `asyncio.run(adapter...set_preference/log_action_event/get_preferences)`;
    all must succeed and merged preferences must still be valid afterwards.
    This is the regression check for SQLite threading/locking behaviour.

Output: one `ok  <label>` line per check, then
`SMOKE PASSED: <n> checks (temp DB /tmp/...)` and exit code 0. A failed check
prints `FAIL: ...` and exits 1. The temp directory is intentionally left in the
system temp folder. A harmless `StarletteDeprecationWarning` about `httpx2` may
appear on stderr from FastAPI's `TestClient`; it does not affect the checks.

---

## 8. How the pieces cooperate

### 8.1 A REST read request

`GET /api/books/demo_doet/chapters/2/blocks`

1. Uvicorn → FastAPI app → CORS middleware → route `books.get_chapter_blocks`.
2. FastAPI resolves `conn: Conn` via `deps.get_conn`, which opens
   `db.connection()` and executes `BEGIN IMMEDIATE`.
3. Route calls `books_service.get_chapter_blocks(conn, "demo_doet", 2)`.
4. Service validates book/chapter, reads ordered block rows, converts each via
   `block_from_row` (JSON decode + `BookBlock` validation), builds the payload.
5. FastAPI validates the result against `ChapterBlocksResponse`, serialises to
   JSON, and sends it.
6. `get_conn` exits: `COMMIT`, close connection.

Errors: `NotFoundError` inside the service bubbles out; the connection context
rolls back and the handler in `main.py` turns it into `404 {"detail": ...}`.

### 8.2 An adapter write

`await adapter.update_session_cursor("demo_ml", 2, "ml_ch2_b005", "unavailable")`

1. `SqliteAdapter.update_session_cursor` → `_call`.
2. `_call` schedules a worker thread that opens `db.connection(self.db_path)`
   and calls `books.update_session_cursor(conn, ...)`.
3. Service updates `blocks.block_status`, recomputes progress, updates the book
   cursor, and `_sync_unresolved` creates/upserts an `unreadable` item.
4. Transaction commits; the dict result is returned to the awaiting coroutine.
5. If any validation failed (`InvalidInputError`/`ValueError`), `_call` returns
   `{"ok": False, "error": "..."}` instead of raising; the voice agent never
   sees an exception.

### 8.3 Upload lifecycle

1. Client `POST /api/books/upload` (multipart file + optional fields).
2. Router validates language/size; `create_upload` writes
   `data/uploads/<book_id>.pdf` and inserts a `preparing` book in one
   transaction.
3. Router schedules `StubIngestionService.prepare(book_id)` as a FastAPI
   background task and responds `202` with the book card.
4. Client polls `GET /api/books/{id}/status` → `preparing` with
   `prep_message`.
5. After `BHASHYA_STUB_PREP_DELAY`, the background task opens a new transaction,
   validates the book is still `preparing`, inserts fixture (or paywall)
   chapters/blocks, optionally inserts the paywall unresolved item, and marks
   the book `ready` (`update_book_prepared`).
6. Blocks are then visible through `/chapters/{n}/blocks`, counts, progress and
   the adapter. Replacing `prepare()` swaps in the real parser.

### 8.4 Preferences write and timeline

1. `PUT /api/books/demo_doet/preferences` with `{key, value, scope}`.
2. `PreferenceSetRequest` validates key/value (422 on bad values).
3. `preferences.set_preference` computes effective before/after maps, upserts
   the row, logs `Preference updated · <key> = <value>`, and if the effective
   mode changed logs `Mode changed · <Old> → <New>`.
4. The same transaction commits; `GET .../timeline` shows the new events
   newest-first, and the `effective` field in the response tells the client
   what is now in force.

### 8.5 Recall

1. Client/agent calls `POST /api/recall/start` (or later the equivalent agent
   flow via adapter data).
2. `memory.recall_start` picks anchors per scope rules and returns prompts +
   quoted reasons (or an empty list with a `reason`).
3. After the reader answers, `POST /api/recall/result` with
   `{anchor_id, mastery: solid|shaky|revisit}` calls `set_mastery` with
   `allow_untested=False`, storing `tested_at`.

---

## 9. Quick reference: which file to edit for what

| Goal | File(s) |
| :--- | :--- |
| Add/change an HTTP endpoint | `routers/*.py` (+ request/response model in `models.py`) |
| Change business rules or SQL | `services/books.py`, `memory.py`, `preferences.py`, `timeline.py` |
| Add a column or table | `db.py` (`MIGRATIONS`: append a new version tuple) + `models.py` + relevant service |
| Change the voice-agent data contract | `adapters/protocol.py` + `services/adapter.py` |
| Replace the stub parser with the real pipeline | `services/ingestion.py` (`StubIngestionService.prepare` or subclass `IngestionService` and swap `get_ingestion_service`) |
| Adjust demo books/seed rows | `seed.py` |
| Wire the real `bhashya_voice` package | put it on `PYTHONPATH`; `routers/voice.py` auto-mounts `bhashya_voice.router` and reports the hook in `/api/voice/status` |
| Add config/env settings | `config.py` (`Settings` + `get_settings`) |
| Add a validation rule | `models.py` (Pydantic validators) or the owning service |
| Add regression checks | `smoke.py` |
