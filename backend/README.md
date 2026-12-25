# Bhashya / READMORE — Main Python Backend

FastAPI + SQLite backend for the voice-first reading and memory app. It is the
source of truth for books, reader blocks, memory anchors, Q&A history,
preferences and the action timeline, and it implements the 8-method
`BackendAdapter` contract consumed by `bhashya_voice/`.

> New here? [`SCRIPTS.md`](SCRIPTS.md) explains every single file in `backend/`
> (what each script does, its functions/routes and how they connect).

## Run

```bash
python3 -m pip install -r requirements.txt
uvicorn backend.main:app --reload --host 0.0.0.0 --port 8000
# from the repo root (backend/ is the import root)
```

- Interactive docs: http://localhost:8000/docs
- Health: `GET /api/health`
- First start creates `data/bhashya.db`, seeds 3 demo books and writes uploads to `data/uploads/`.

### Smoke check

```bash
python -m compileall backend
python backend/smoke.py
```

`smoke.py` uses a throw-away temp DB + upload dir (never touches `data/`) and
exercises seed data, reader payloads, upload/URL stub ingestion, preference
merge + timeline labels, all 8 adapter methods (including failure cases),
recall, validations, delete/re-add demo flows, and concurrent REST + adapter
writes.

## Environment variables

| Variable | Default | Meaning |
| :--- | :--- | :--- |
| `BHASHYA_DB_PATH` | `data/bhashya.db` | SQLite file (relative to repo root unless absolute) |
| `BHASHYA_UPLOAD_DIR` | `data/uploads` | Stored uploads |
| `BHASHYA_CORS_ORIGINS` | `*` | Comma-separated origins |
| `BHASHYA_SEED_DEMO` | `true` | Seed demo books when the library is empty on startup |
| `BHASHYA_MAX_UPLOAD_MB` | `50` | Upload size limit (413 when exceeded) |
| `BHASHYA_STUB_PREP_DELAY` | `0.4` | Seconds the stub parser "prepares" before marking a book ready |

## Layout

```
backend/
  main.py            FastAPI app, CORS, static /assets, router mounting, seed on startup
  config.py          env settings
  db.py              stdlib sqlite3 helpers, WAL + busy_timeout, schema migrations
  models.py          shared enums, preference value rules, Pydantic request/response models
  seed.py            demo books + blocks + anchors + Q&A + timeline fixtures
  routers/           books.py, memory.py, preferences.py, timeline.py, voice.py, deps.py
  services/
    books.py         books, chapters, blocks, progress, counts, update_session_cursor
    memory.py        anchors, QA log, memory view, recall
    preferences.py   defaults <- always <- book merge + pref + mode events
    timeline.py      event labels + feeds
    ingestion.py     IngestionService ABC + StubIngestionService (parser handoff)
    adapter.py       SqliteAdapter (BackendAdapter implementation)
    errors.py        NotFoundError / InvalidInputError
  adapters/protocol.py   BackendAdapter Protocol + TypedDicts (BookBlock, DiagramSpec, CodeSpec…)
  assets/demo/       two generated diagram placeholders served at /assets/demo/...
  smoke.py           end-to-end smoke checks
  SCRIPTS.md         file-by-file guide to every script in backend/
```

## REST API (prefix `/api`)

List endpoints return `{"items": [...], "total": n}` (except chapters, which is a
plain array as specified). Errors are `{"detail": "..."}` with 404 for missing
rows, 422 for validation, 413 for oversized uploads.

### Library / ingestion

| Method | Path | Notes |
| :--- | :--- | :--- |
| GET | `/health` | `{status: "ok"}` |
| GET | `/books?search=&source_type=&sort=` | `sort`: `recent` (default), `title`, `progress` |
| GET | `/books/continue` | ready books with 0 < `progress_pct` < 100; adds `chapter_title` |
| GET | `/books/demo-books` | demo registry with `in_library` flag |
| POST | `/books/demo` or `/books/demo/{demo_key}` | add demo book → 201 created / 200 already present |
| POST | `/books/upload` | multipart `file` (PDF/EPUB, ≤ 50 MB) + optional `title`, `author`, `language` → 202 preparing |
| POST | `/books/from-url` | `{url, language?, title?}` http(s) → 202 preparing |
| GET | `/books/{book_id}` | full detail incl. `source_url`, `created_at`, `chapters` |
| GET | `/books/{book_id}/status` | `{book_id, status, prep_message, completeness}` |
| DELETE | `/books/{book_id}` | cascades rows, removes stored upload file |

Demo keys: `design-of-everyday-things` (`demo_doet`), `intro-to-ml` (`demo_ml`),
`atomic-habits` (`demo_atomic`, web preview with paywall).

### Reader

| Method | Path | Notes |
| :--- | :--- | :--- |
| GET | `/books/{book_id}/chapters` | `[{chapter_idx, title, has_outline}]` |
| GET | `/books/{book_id}/chapters/{chapter_idx}/blocks` | `{book, chapter, last_block_id, outline, blocks: [BookBlock]}` — same payload as adapter `get_chapter_blocks` |
| GET | `/books/{book_id}/chapters/{chapter_idx}/counts` | `{read, skipped, unresolved, total, current_block_id}` |
| PUT | `/books/{book_id}/progress` | `{chapter_idx, block_id?}` → updates cursor + `progress_pct` |
| GET | `/blocks/{block_id}` | single `BookBlock` plus `book_id`, `book_title` |

`BookBlock` fields: `block_id, chapter_idx, order_idx, type, raw_text, language, asset_url, diagram_spec, code_spec, block_status`.
`diagram_spec` is validated as non-null for `diagram` blocks, `code_spec` for `code` blocks.

### Memory / Recall

| Method | Path | Notes |
| :--- | :--- | :--- |
| GET | `/books/{book_id}/memory` or `/memory?book_id=` | `{saved, qa_history, unresolved, counts}`; `/memory` without `book_id` is cross-book |
| POST | `/memory/anchors` | `{book_id, block_id, kind?, spoken_reason?}` → 201 `{ok, anchor_id}` |
| DELETE | `/memory/anchors/{anchor_id}` | removes a saved item |
| PATCH | `/memory/anchors/{anchor_id}/mastery` | `{mastery}` — `untested` resets `tested_at` |
| POST | `/recall/start` | `{book_id, scope, chapter_idx?}` → `{anchors, total, scope, reason}` |
| POST | `/recall/result` | `{anchor_id, mastery}` with `solid \| shaky \| revisit` |
| POST | `/qa` | `{book_id, block_id, question, answer, source, language?}` → 201 `{ok, qa_id}` |

### Preferences

| Method | Path | Notes |
| :--- | :--- | :--- |
| GET | `/books/{book_id}/preferences` | `{effective, book, always}` |
| PUT | `/books/{book_id}/preferences` | `{key, value, scope}` → `{ok, key, value, scope, before, after, effective}` |
| DELETE | `/books/{book_id}/preferences/{key}?scope=book\|always` | clears the scoped value |

### Timeline

| Method | Path | Notes |
| :--- | :--- | :--- |
| GET | `/books/{book_id}/timeline?limit=50&status=` | newest first; `status`: `ok \| failed` |
| GET | `/timeline?limit=50&status=&book_id=` | cross-book feed |
| POST | `/timeline` | `{book_id?, block_id?, event_type, detail?, status?}` → 201; REST mirror of `log_action_event` |

### Voice

| Method | Path | Notes |
| :--- | :--- | :--- |
| GET | `/voice/status` | `{mounted, adapter: "sqlite", integration}` |

## Semantics worth knowing

**Preferences.** Defaults: `pace=normal`, `mode=normal`, `diagram_depth=zoom0`,
`explanation_language=<book language>`. Effective = defaults ← `always` ← `book`.
Allowed values: pace `normal|slow|fast`; mode `normal|busy`; diagram_depth
`zoom0|zoom1`; explanation_language any BCP-47-like tag (e.g. `en-IN`, `hi-IN`).
In PUT responses `before`/`after` are the raw value in the changed scope (`null`
when unset); `effective` is the merged value for that key afterwards. DELETE
returns `after: null` and the merged `effective` value. Every preference write
logs `preference_set` (`Preference updated · mode = busy`); when the effective
mode actually flips it also logs `mode_changed` (`Mode changed · Normal → Busy`).

**Mastery & recall.** Anchor mastery: `untested` (default), `solid`, `shaky`,
`revisit`. Adapter `update_anchor_mastery` and `POST /recall/result` accept only
the graded three; REST `PATCH` also accepts `untested` (clears `tested_at`).
`recall/start`:
- `chapter` (defaults to `current_chapter_idx`) → up to 2 anchors, priority `qa_friction` → saved prose/code → saved diagram.
- `saved` → up to 4 anchors with mastery `shaky` then `untested` (book-scoped).
- `on_demand` → up to 3: `shaky`, `untested`, then `revisit` ("test me").
Each anchor carries `prompt` and `quoted_reason`; if nothing qualifies the list is
empty and `reason` explains why.

**Saving anchors.** One anchor per `(block_id, kind)`: saving the same block again
only refreshes a non-null `spoken_reason` and keeps existing mastery.

**Unresolved items.** `update_session_cursor` with `unavailable` upserts an
unresolved item (`unreadable`), `skipped` upserts (`skipped`); `read`/`explained`
deletes the auto-managed item for that block. `blocks.block_status` is the source
of truth for the chapter pill: `read` counts `read` + `explained`.

**Labels.** Event labels are `base · detail` (detail omitted when empty):
`save_passage` → "Saved a passage", `question_asked` → "Asked a question",
`mode_changed` → "Mode changed", `read_finished` → "Finished reading",
`preference_set` → "Preference updated", `block_unavailable` → "Couldn't read a
block", `tool_failed` → "Tool failed". Failed events keep `status: "failed"` (red badge).

**IDs & timestamps.** Runtime IDs are 12-char UUID hex; seeded demo rows use fixed
readable IDs (`demo_doet`, `doet_ch2_b006`, ...). Timestamps are UTC ISO-8601
strings (`datetime.now(timezone.utc).isoformat()`).

## Ingestion handoff (Teammate 1)

`backend/services/ingestion.py` owns validation, file storage, book rows and the
stub fixture. The single function to replace is
`StubIngestionService.prepare(book_id)` (marked `REPLACE ME`): write chapters via
`books_service.insert_chapter` / `insert_block` and finish with
`books_service.update_book_prepared`. Subclass `IngestionService` and swap the
instance returned by `get_ingestion_service()` if you prefer your own class.

The stub currently:
- stores the upload as `data/uploads/<book_id>.<ext>`, creates a `preparing` book, then writes 2 labelled fixture chapters (prose, one diagram with full `DiagramSpec` incl. bboxes, one code block, a citation) and marks it `ready`;
- for URLs, uses a marker heuristic (`paywall`, `premium`, `subscribe`, `subscriber` in URL) → completeness `paywall`, a one-chapter preview and a book-level unresolved item.

## Voice agent mount (`bhashya_voice/`)

`backend/routers/voice.py` always serves `GET /api/voice/status`. On startup
`mount_voice(app, SqliteAdapter())` tries to import `bhashya_voice`; if missing it
logs one info line (`bhashya_voice not installed; voice routes disabled`) and the
REST API boots normally. If present it includes `bhashya_voice.router` and wires
the adapter with the first hook found, in this order:

1. callable `set_adapter` / `configure_adapter` / `set_backend_adapter` / `register_adapter` / `init_adapter` on `bhashya_voice` or `bhashya_voice.app` → called as `fn(SqliteAdapter())`;
2. callable `get_adapter` / `get_backend_adapter` on those modules → `app.dependency_overrides[dep] = lambda: adapter`;
3. module global `adapter` or `backend_adapter` on `bhashya_voice` → assigned the adapter.

The hook used is reported as `integration` in `/api/voice/status` (currently
`null` because the package is not in the repo yet). The adapter matches
`backend/adapters/protocol.py`; `bhashya_voice` can import that module or keep its
own copy of the same shape.

## BackendAdapter (`SqliteAdapter`)

All 8 methods are async, run in a worker thread on their own short-lived
connection (WAL + `busy_timeout=5000`), reuse the REST service functions, and
never raise: failures roll back and return `{ok: false, error}`.

| Method | Delegates to | Side effects |
| :--- | :--- | :--- |
| `get_chapter_blocks(book_id, chapter_idx)` | `services.books.get_chapter_blocks` | none |
| `save_memory_anchor(book_id, block_id, kind, spoken_reason)` | `services.memory.save_anchor` | none (agent logs `save_passage` itself) |
| `update_anchor_mastery(anchor_id, mastery)` | `services.memory.set_mastery` | sets `tested_at` |
| `log_qa(book_id, block_id, question, answer, source, language)` | `services.memory.log_qa` | none |
| `get_preferences(book_id)` | `services.preferences.get_preferences` | returns merged map |
| `set_preference(book_id, key, value, scope)` | `services.preferences.set_preference` | logs `preference_set` + effective `mode_changed` |
| `log_action_event(book_id, block_id, event_type, detail, status)` | `services.timeline.log_event` | composes label, appends event |
| `update_session_cursor(book_id, chapter_idx, block_id, block_status)` | `services.books.update_session_cursor` | cursor + unresolved sync |

## Demo seed (first run, empty library)

- **The Design of Everyday Things** — Don Norman, 3 chapters, cursor in Chapter 2 (`doet_ch2_b004`, 47.4%). Chapter 2 has prose, the action-cycle diagram (`zoom1_steps` with 5 steps + region bboxes, asset PNG), a small door-affordance code listing, citation. 4 anchors (solid/untested/shaky), 3 Q&A rows (incl. one `web_search`), saved reasons, 13 timeline events including `Mode changed · Normal → Busy`, `... Busy → Normal`, a failed tool event.
- **Introduction to Machine Learning** — 3 chapters, cursor at `ml_ch2_b003` (42.1%). Chapter 2: ML pipeline diagram + gradient-descent code block. Chapter 3: an `unavailable` diagram and a `skipped` table, both mirrored in `unresolved_items`. 3 anchors, 2 Q&A rows.
- **Atomic Habits** (web preview) — completeness `paywall`, 1 preview chapter, paywall unresolved item.

Seeded preferences: `always` mode `busy`, pace `normal`, explanation `en-IN`; DOET book-scope mode `normal` (so DOET is Normal, ML inherits Busy). All seed prose is original fixture copy written for the demo, not book text.

## Choices made where the brief was silent

- **sqlite3 over aiosqlite/SQLAlchemy**: fewer dependencies; sync routes run in FastAPI's threadpool and async adapter calls use `asyncio.to_thread` with one connection per call. Each `db.connection()` opens with `BEGIN IMMEDIATE` (so `busy_timeout=5000` applies to lock acquisition instead of failing on a deferred lock upgrade) and connections use `check_same_thread=False` because FastAPI can run a sync dependency and the route handler on different threadpool threads. A REST call and an adapter call writing at the same moment queue cleanly rather than raising "database is locked".
- **Preferences "always" rows are global** (not per book); writes on behalf of a book attach the resulting `preference_set`/`mode_changed` event to that book.
- **`POST /api/books/demo`** (body `{demo_key}`) exists alongside the path variant; demo re-add returns 200 when already present.
- **Recall `saved` includes both anchor kinds** (`saved` + `qa_friction`), since both live in the Saved tab; solid anchors are excluded.
- **Stub URL paywall detection** is a URL-marker heuristic; replace it with real detection in `prepare()`.
- **`blocks.block_status` seeded as `read`** for everything before the seeded cursor so chapter pills look sane on first run.
