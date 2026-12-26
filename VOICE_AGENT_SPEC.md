# Bhashya — Voice AI Agent Spec

> **Track:** Resolution: Read More Books (*"build something that helps people read more and remember it"*)  
> **Repo:** https://github.com/cubaseuser123/Sarvam_Hacks_Bhashya  
> **Owner:** Aaryan (`bhashya_voice/`) | **Date:** Dec 25, 2026 | **Overview:** [PRD.md](./PRD.md)

---

## Quick Map: How This Module Connects to Everyone Else

* **If you're doing Ingestion (Teammate 1):** Hand us ordered `BookBlock` items with optional `DiagramSpec` and `CodeSpec` payloads (see Section 5). Missing `bbox` coordinates won't break audio.
* **If you're doing the Main Python Backend (Teammate 2):** Mount our FastAPI `router` (`POST /api/offer`, `PATCH /api/offer`) inside your FastAPI app and hand us an 8-method async `BackendAdapter` backed by SQLite (see Section 7).
* **If you're doing Flutter (Teammate 3):** Connect to `POST /api/offer` / `PATCH /api/offer` over WebRTC, listen for 6 Server → Client JSON events, and send 4 Client → Server commands over the data channel (see Section 8).

---

## 1. Module Packaging & Ownership Boundary

`bhashya_voice/` lives as a self-contained Python package so Voice AI work, prompt tuning, and latency testing run independently from Day 1 and plug straight into the main backend later.

| Workstream | Owner | Owns | Connects Via |
| :--- | :--- | :--- | :--- |
| **Voice AI Agent (`bhashya_voice/`)** | **Aaryan** | Pipecat pipeline, `BookNarrator` 7-state machine, 3-tier `sarvam-prism` routing, disk audio cache + prefetching, 4 PCM earcons, Zoom 0–2 playback, live prompts, 8 tools, Exa search, 3-moment Recall, WebRTC signaling router | Mountable FastAPI `APIRouter`, `BackendAdapter` protocol, Data Channel JSON events |
| **Ingestion & Diagram Prep** | Teammate 1 | `Sarvam Vision` PDF parsing, `PyMuPDF` figure crops, EPUB/URL extraction, paywall checks, `DiagramSpec` & `CodeSpec` generation | `BookBlock`, `DiagramSpec`, and `CodeSpec` records |
| **Main Python Backend** | Teammate 2 | FastAPI CRUD routes, SQLite schema, upload & Share Sheet endpoints, Memory/Timeline REST APIs | Mounts `bhashya_voice.router` and provides `SqliteAdapter` (or `HttpAdapter`) |
| **Flutter Android App** | Teammate 3 | 4-screen UI, Android Share Sheet (`receive_sharing_intent`), diagram spotlight overlay, isolated WebRTC/WS client | `POST /api/offer`, `PATCH /api/offer`, Data Channel JSON contract |

**Standalone vs. Merged Runtime:**
* **Standalone dev:** `bhashya_voice` boots its own FastAPI app with `POST /api/offer`, `PATCH /api/offer`, and an optional fallback WebSocket route, backed by an in-memory/JSON `LocalFixtureAdapter` with sample chapters, diagrams, and code.
* **Merged production:** The main backend mounts `bhashya_voice.router` in the same FastAPI process (zero inter-service hop) and passes a `SqliteAdapter` (or `HttpAdapter` if ever split) implementing `BackendAdapter`.

---

## 2. Sarvam AI Stack (One Single Multilingual Pipeline)

Everything runs inside **one Pipecat pipeline per active listening session**. We do **not** spin up separate STT/LLM/TTS pipelines per language, and we do **not** wire a separate `Mayura` (`mayura:v1`) client.

| Role | Sarvam Model | Pipecat / SDK Component | Exact Runtime Setup |
| :--- | :--- | :--- | :--- |
| **Realtime STT** | `saaras:v4` | `SarvamRealtimeSTTService` | `language=None` (per-utterance auto-detect across 22 Indian languages + English), `stream_type="fast"`, `endpointing="vad"`, `should_interrupt=True`. Pushes up to **50 chapter `keyterms`** (headings, diagram labels, code terms) on chapter load via `STTUpdateSettingsFrame`. |
| **System-1 Router & Grader** | `sarvam-prism` | `decisions.create()` via `POST /v2/systemone` | ~44 ms pass (₹4/1M input tokens). Filters coughs/fillers (`noul`), classifies single-intent English/Hinglish shortcuts (`choice`, `>= 0.80` confidence), and serves as fallback Recall mastery grader (`score`). |
| **Dialogue, Tools & Translation** | `sarvam-105b-conversations` | `SarvamLLMService` | `reasoning_effort="none"` default (~2–3s turns). Handles grounded Q&A, Zoom 2 analogies, multi-intent utterances, 8 tools, Recall conversations, and rare on-demand translation instead of `Mayura`. *(Day-1 check: confirm Hinglish tool accuracy with `"none"` vs. low reasoning.)* |
| **Voice B TTS (AI Companion)** | `bulbul:v4-flash` | `SarvamTTSService` | Single instance using one Hinglish-capable `_enhi_` persona. Mirrors the user's detected language **for that turn only** by pushing `TTSUpdateSettingsFrame` across all 11 supported languages (`en-IN`, `hi-IN`, `mr-IN`, `ta-IN`, `te-IN`, `bn-IN`, `kn-IN`, `ml-IN`, `gu-IN`, `pa-IN`, `od-IN`) for proper text/number normalization—zero reconnects. Only persists a language override when asked. |
| **Voice A TTS (Verbatim Prose)** | `bulbul:v4-flash` | Direct Sarvam TTS call on cache miss → `CachedAudioStreamer` | Bypasses `SarvamLLMService` completely. Synthesizes verbatim text once per block to disk and streams 20ms `OutputAudioRawFrame` chunks directly to `transport.output()`. |

---

## 3. Dual-Voice Audio, Disk Caching & Local Earcons

`Bulbul v4-flash` (~₹2.00 / 1,000 chars) is our main burn against the **1,100 Sarvam Indus credits**, so disk caching runs from Day 1:

* **Voice A Prose Cache:** Keyed by `(book_id, chapter_idx, block_id, voice, pace)` and stored as normalized PCM/WAV matching `SmallWebRTCTransport` output rate. A **2–3 block background lookahead prefetcher** stays ahead of the cursor so sentence transitions have no gap on first play. Changing pace mid-book (`"read faster"`) does not re-render the chapter upfront—it applies lazily starting on the **next sentence**.
* **Voice B Zoom 0 / Zoom 1 Cache:** Keyed by `(book_id, chapter_idx, block_id, zoom_level, voice, language)` for default-language Zoom 0 and Zoom 1 audio so repeated demo runs cost ₹0. Live Q&A, translations, and Recall stream through `SarvamTTSService` without caching.
* **4 Pre-Baked Local PCM Earcons (<250 ms each, ₹0 TTS cost):** Bundled static PCM clips pushed directly as `OutputAudioRawFrame`:
  * `enter_ai` (~180 ms): Voice A pauses and Voice B takes over (diagrams, code, or Q&A).
  * `exit_ai` (~180 ms): Voice B finishes and verbatim Voice A resumes.
  * `listening_saved` (~150 ms): Confirms `save_passage` or `set_preference`.
  * `blocker_searching` (~220 ms): Signals an unreadable figure (`status: "unavailable"`), a failed tool/adapter action, or an external `web_search` start.

---

## 4. `BookNarrator` 7-State Machine, Modes & Barge-In Resume

### The 7 Explicit States

| State | What Audio Plays | What Can Happen | Next State |
| :--- | :--- | :--- | :--- |
| `IDLE` | Silent | Play command or `start_recall` | `NARRATING_PROSE` or `RECALL_CHECKIN` |
| `NARRATING_PROSE` | Cached Voice A PCM chunks | VAD soft-pauses; hits `diagram`/`code`; real barge-in | `EXPLAINING_BLOCK`, `CONVERSING`, or `RECALL_CHECKIN` (at chapter end) |
| `EXPLAINING_BLOCK` | `enter_ai` + Voice B (Zoom 0/1 or Code) | VAD barge-in interrupts | Normal Zoom 0 → `INVITING_CHOICE`; Busy Zoom 0 or Zoom 1/Code → `exit_ai` + `NARRATING_PROSE` |
| `INVITING_CHOICE` | Short prompt (*"Want the walkthrough, or keep reading?"*) | User says `"walkthrough"`, `"continue"`, or asks a question | **2.5s silence** → `NARRATING_PROSE`; speech → 3-tier router |
| `CONVERSING` | `SarvamTTSService` Voice B (Q&A, tools, Zoom 2) | User can cut in mid-reply | When Voice B finishes → `FOLLOWUP_WINDOW` |
| `FOLLOWUP_WINDOW` | Silent (Flutter shows 3s shrinking bar) | Mic stays open without wake word | **3.0s silence** or `"continue"` → `exit_ai` + `NARRATING_PROSE`; new speech → `CONVERSING` |
| `RECALL_CHECKIN` | Voice B (Resume, Chapter-End, or 2-Min Recall) | Evaluates spoken recall & records mastery | Done or `"skip"`/`"continue"` → `NARRATING_PROSE` or `IDLE` |

### Normal vs. Busy Mode

| Moment | Normal Mode | Busy Mode |
| :--- | :--- | :--- |
| **Diagram arrival** | Plays Zoom 0 (~15s) → enters `INVITING_CHOICE` (2.5s silence continues) | Plays Zoom 0 (~15s) → skips choice prompt → resumes `NARRATING_PROSE` |
| **Resume Check-In** | 2-sentence recap + 1 optional prompt quoting saved reason | 1-sentence location recap only → starts `NARRATING_PROSE` immediately |
| **Chapter-End Recall** | Offers up to 2 "explain it back" prompts | Skipped automatically |
| **Barge-in & blockers** | Always active; `blocker_searching` + admits unreadable figure + logs Unresolved | Always active; `blocker_searching` + brief notice + logs Unresolved |

### Barge-In & Exact Sentence Resume

1. **VAD Speech Start:** Immediately soft-pauses Voice A and saves `interrupted_block_id`, without entering `CONVERSING` yet.
2. **Noise / Filler Guard:** If `Saaras v4` + Tier 0/1 classify the audio as empty, noise, or filler (`"hmm"`, `"uh-huh"`, `"acha"`, cough), Voice A auto-resumes cleanly without touching `LLMContext`.
3. **Exact Sentence Resume:** On `"continue"` or 3.0s `FOLLOWUP_WINDOW` expiry, Voice A restarts from the **start of `interrupted_block_id`** (never mid-word, never whole-paragraph rewind).

### 3-Tier Transcript Router

Every final `Saaras v4` transcript passes sequentially through three tiers:
1. **Tier 0 (0 ms regex):** Standalone single-word transport commands (`pause`, `continue`, `resume`, `skip`, `next`, `repeat`, `ruko`, `chalo`).
2. **Tier 1 (~44 ms `sarvam-prism`):** One `decisions.create()` call evaluating `is_real_interruption` (`noul` — filters coughs/backchannels) and `intent` (`choice` across `continue`, `pause`, `repeat`, `skip`, `walkthrough_diagram`, `read_literal_code`, `read_citation`, `toggle_busy_mode`, `speed_up`, `slow_down`, `needs_llm`). **Strict rule:** shortcut only fires when `prob >= 0.80`; anything lower or `needs_llm` falls through to Tier 2.
3. **Tier 2 (`sarvam-105b-conversations`):** Handles Q&A, multi-intent utterances (*"ruko, yeh diagram simple mein samjhao aur save kar lo"*), saving with a spoken reason, nuanced preferences, Zoom 2 analogies, on-demand translation, and Recall.

**Grounded Context Window:** Each `105B` turn receives a bounded slice refreshed around the active block: book/chapter title + chapter outline (if present) + active `DiagramSpec`/`CodeSpec` + **previous 5 blocks** + **current block** + **next 1 block explicitly fenced as do-not-spoil** + **last 4 Q&A turns** + active preferences.

---

## 5. Ingestion Contract & 3-Zoom Diagram Runtime

*(For Teammate 1 & their agent)* — `BackendAdapter.get_chapter_blocks()` supplies an ordered list of `BookBlock` objects. Missing optional fields like `bbox` simply skip visual spotlighting without breaking audio.

### `BookBlock` Fields

| Field | Type / Values | Notes |
| :--- | :--- | :--- |
| `block_id` | `string` | Unique block ID (e.g., `"ch2_b014"`) used as exact playback/resume cursor |
| `chapter_idx` | `int` | 1-based chapter index |
| `order_idx` | `int` | Reading-order position within chapter |
| `type` | `heading \| prose_sentence \| diagram \| code \| citation \| table` | Determines Voice A vs. Voice B vs. silent skip |
| `raw_text` | `string` | Verbatim prose sentence, heading, caption, or citation text |
| `language` | `string` | BCP-47 tag (e.g., `"en-IN"`, `"hi-IN"`) |
| `asset_url` | `string \| null` | Cropped diagram PNG path/URL for Flutter |
| `diagram_spec` | `DiagramSpec \| null` | Required when `type == "diagram"` |
| `code_spec` | `CodeSpec \| null` | Required when `type == "code"` |

### `DiagramSpec` & `CodeSpec` Fields

* **`DiagramSpec`:** `status` (`ready | unavailable`), `diagram_type` (`pipeline | layered_arch | chart | cycle | matrix | other`), `zoom0_text` (1-sentence spatial anchor + 1–2 takeaways unique to the visual), `zoom1_steps` (list of `{step_id, text, region_id, bbox?}` where optional `bbox` is normalized `[x, y, w, h]`), `regions` (list of `{region_id, label, bbox?}`), and `unreadable_notes` (nullable string listing blurry/illegible labels).
* **`CodeSpec`:** `language` (e.g., `"python"`), `purpose_explanation` (purpose → key operations → established result), and `raw_code`.

### Runtime Behavior

* **Zoom 0 (Deterministic, ~15s):** Plays `enter_ai` → cached/synthesized `zoom0_text` → `INVITING_CHOICE` (Normal) or `NARRATING_PROSE` (Busy).
* **Zoom 1 (Deterministic Walkthrough + Spotlight):** Runs `zoom1_steps` in order, emitting `highlight_region` right before each step whenever `bbox` is present.
* **Zoom 2 (Conversational Q&A):** Handled live by `sarvam-105b-conversations`, which can call `diagram_action(action="highlight_region", region_id=...)` while explaining in English or Hinglish.
* **Honesty Rule (`status == "unavailable"`):** Never guess blurry labels. Play `blocker_searching`, explicitly tell the user what cannot be read, log `unavailable` + `action_event` via `BackendAdapter` (appears in Flutter's Unresolved tab), and keep reading.
* **Code & Citations:** `code` blocks play `purpose_explanation` by default (`raw_code` only via `code_action("read_literal")`). `citation` blocks are skipped in narration and read only via `read_citation`.

---

## 6. Voice Tools, Exa Search & 3-Moment Recall

### 8 Deterministic Tools (`sarvam-105b-conversations`)

| Tool | Parameters | Effect |
| :--- | :--- | :--- |
| `save_passage` | `block_id`, `spoken_reason` | Saves prose/diagram/code + spoken reason via `save_memory_anchor`; plays `listening_saved` + emits `action_event` |
| `set_preference` | `key`, `value`, `scope` (`book \| always`) | Sets `pace`, `mode` (`normal`/`busy`), `diagram_depth` (`zoom0`/`zoom1`), or `explanation_language`; **`book` temporarily overrides `always`** |
| `navigate` | `action` (`continue \| repeat \| skip_section \| jump_chapter`), `target_chapter?` | Moves cursor deterministically and updates `active_block` + `update_session_cursor` |
| `diagram_action` | `action` (`walkthrough \| highlight_region \| skip`), `region_id?` | Triggers Zoom 1, emits `highlight_region` during Zoom 2, or skips diagram |
| `code_action` | `action` (`read_literal \| deeper \| skip`) | Reads `raw_code`, expands on `CodeSpec`, or skips block |
| `read_citation` | `block_id?` | Reads the citation attached to current or specified block |
| `web_search` | `query` | Searches outside the book (only when asked or current outside info is needed) |
| `start_recall` / `record_recall_result` | `scope` (`chapter \| saved \| on_demand`) / `anchor_id`, `mastery` (`solid \| shaky \| revisit`) | Enters `RECALL_CHECKIN` or stores mastery for an anchor |

**Never-Silent Failure Rule:** If any tool or `BackendAdapter` call fails, it returns `ok: false` with `error`, emits a red `action_event` (`status: "failed"`), plays `blocker_searching`, and Voice B tells the user what failed.

### Exa Web Search & Cancellation

* **Provider:** **Exa Search API** (`EXA_API_KEY`) primary, with automatic zero-key **DuckDuckGo (`ddgs`)** fallback if `EXA_API_KEY` is unset or errors.
* **Flow:** Plays `blocker_searching`, speaks `"Checking outside the book..."`, and emits `voice_state: "checking_web"` (showing Flutter's Cancel button). Runs inside a cancellable `asyncio.Task` with a **3.0s progress check** (`"Still checking..."`) and **10.0s hard timeout**. On spoken `"cancel"` or Flutter `cancel_web_search`, cancels the task, **strips the dangling tool call from `LLMContext`**, speaks `"Cancelled, continuing"`, and resumes `NARRATING_PROSE`. Completed answers attach `source: "web_search"` in `qa_banner`.

### 3-Moment Recall Engine (`RECALL_CHECKIN`)

Every `save_passage` and substantive Q&A interruption creates a **Memory Anchor**.

* **1. Resume Check-In (~20s):** Fires on book reopen only if `last_block_id > 0` and ≥1 anchor exists. Normal mode gives a 2-sentence recap + 1 optional prompt quoting your saved reason (`"skip"` jumps straight to reading); Busy mode gives a 1-sentence recap only and starts reading.
* **2. Chapter-End (~45s):** Picks up to **2 anchors** (priority: Q&A friction → saved passages → key diagram) and asks you to explain them back. Skipped in Busy mode.
* **3. On-Demand 2-Min Recall:** Triggered by `"test me"` or Flutter CTA (`start_recall`); runs **3–4 `untested` or `shaky` anchors**, quoting your spoken reasons.
* **Mastery Grading (`solid | shaky | revisit`):** `105B` evaluates conversationally and calls `record_recall_result(anchor_id, mastery)` inline. If `105B` forgets the tool call, a `sarvam-prism` `score` fallback writes the mastery tag automatically.

---

## 7. Backend Adapter Contract (`BackendAdapter`)

*(For Teammate 2 & their agent)* — `bhashya_voice` depends strictly on these **8 async methods** (implemented by `LocalFixtureAdapter` standalone, then `SqliteAdapter` / `HttpAdapter` on merge):

| Async Method | Inputs | Expected Output / Behavior |
| :--- | :--- | :--- |
| `get_chapter_blocks` | `book_id`, `chapter_idx` | Returns book/chapter metadata, `last_block_id`, optional `outline`, and ordered `BookBlock` list |
| `save_memory_anchor` | `book_id`, `block_id`, `kind`, `spoken_reason?` | Persists saved item or Q&A friction anchor; returns `{ok, anchor_id, error?}` |
| `update_anchor_mastery` | `anchor_id`, `mastery` (`solid \| shaky \| revisit`) | Updates anchor mastery after Recall; returns `{ok, error?}` |
| `log_qa` | `book_id`, `block_id`, `question`, `answer`, `source`, `language` | Persists Q&A turn (`source`: `book \| web_search`); returns `{ok, qa_id, error?}` |
| `get_preferences` | `book_id` | Returns merged preferences where `book` scope overrides `always` |
| `set_preference` | `book_id`, `key`, `value`, `scope` (`book \| always`) | Persists preference; returns `{ok, before, after, error?}` |
| `log_action_event` | `book_id`, `block_id`, `event_type`, `detail`, `status` (`ok \| failed`) | Appends to Action Timeline (mode switches, saves, unresolved figures, failed actions) |
| `update_session_cursor` | `book_id`, `chapter_idx`, `block_id`, `block_status` | Saves exact `block_id` and status (`read \| explained \| skipped \| unavailable`) |

---

## 8. Flutter Transport & Data Channel Contract

*(For Teammate 3 & their agent)* — Voice audio + JSON events share one transport behind a swappable `TransportFactory`:
* **Default:** `SmallWebRTCTransport` via `POST /api/offer` and `PATCH /api/offer` (gives Android hardware AEC for hands-free barge-in).
* **Day-2 Fallback:** `FastAPIWebsocketTransport` (raw PCM + JSON over one WebSocket with tap-to-interrupt). `BookNarrator` never changes if we swap.

### Server → Client (6 JSON Events via `OutputTransportMessageFrame`)

| `type` | Fields | When Sent |
| :--- | :--- | :--- |
| `voice_state` | `state` (`reading \| explaining \| listening \| followup \| checking_web \| recall \| paused`), `followup_ms` (`3000`) | Every state transition |
| `active_block` | `block_id`, `chapter_idx`, `block_type`, `status` (`read \| explained \| skipped \| unavailable`) | On every block start/update for auto-scroll & sentence highlight |
| `highlight_region` | `block_id`, `region_id`, `label`, `bbox` (`[x, y, w, h] \| null`) | Right before each Zoom 1 step or Zoom 2 region answer |
| `qa_banner` | `question`, `answer`, `source` (`book \| web_search`), `language` | When Voice B answers a spoken question |
| `action_event` | `event_id`, `label`, `status` (`ok \| failed`), `timestamp` | Saves, preference changes, mode flips, or failed actions |
| `error_notice` | `code` (`vision_unreadable \| quota_exhausted \| tool_failed \| transport_error`), `message`, `recoverable` (`bool`) | Unreadable figures, quota hits, or unrecovered API/tool errors |

### Client → Server (4 JSON Commands via `InputTransportMessageFrame`)

| `type` | Fields | Effect |
| :--- | :--- | :--- |
| `control` | `action` (`play \| pause \| interrupt \| repeat \| skip \| cancel_web_search`) | Drives playback, manual mic interrupt, or web-search cancel |
| `set_mode` | `mode` (`normal \| busy`) | Switches `Normal` / `Busy` toggle live |
| `jump_to_block` | `chapter_idx`, `block_id` | Jumps cursor from Chapter drawer or Memory tab |
| `start_recall` | `scope` (`chapter \| saved \| on_demand`) | Enters `RECALL_CHECKIN` from Memory CTA |

---

## 9. Guardrails, Telemetry & Day-1 Checks

### Error & Recovery Rules

| Failure | Agent Behavior |
| :--- | :--- |
| **Unreadable diagram (`status: "unavailable"`)** | Plays `blocker_searching`, states explicitly what cannot be read, logs `unavailable` + `action_event`, and continues reading |
| **Transient Sarvam STT/LLM/TTS error** | Retries **once**; if retry fails, freezes `interrupted_block_id`, plays `blocker_searching`, emits `error_notice` (`recoverable: true`), and preserves cursor |
| **`402 insufficient_quota_error`** | Freezes `block_id`, emits `error_notice` (`code: "quota_exhausted"`, `recoverable: false`), logs `failed` action event, stops cleanly |
| **Exa timeout (>10s) or failure** | Falls back once to `ddgs`; on timeout or double failure, strips dangling tool call, speaks `"Couldn't reach web search right now"`, resumes reading |

### Per-Session Credit & Cache Telemetry

Logged every 10 blocks and on disconnect:
* `blocks_served_from_cache`, `blocks_synthesized`, `bulbul_chars_billed` (Voice A)
* `zoom_cache_hits`, `live_bulbul_chars_billed` (Voice B)
* `saaras_audio_seconds`, `prism_calls`, `llm_input_tokens`, `llm_output_tokens`, plus estimated INR burn against the 1,100-credit budget.

### Day-1 / Day-2 Verification Checklist

1. Confirm `SARVAM_API_KEY` draws from the 1,100 Sarvam Indus credits with a 1-call smoke test.
2. Test `sarvam-prism` on 10 real Hinglish commands + 5 cough/filler clips to verify `>= 0.80` shortcut accuracy and zero dropped real barge-ins.
3. Verify all 8 tools on `sarvam-105b-conversations` with `reasoning_effort="none"` across English + Hinglish inputs.
4. Run the Dec 26 real-device Android `SmallWebRTCTransport` speaker AEC gate; switch `TransportFactory` to `FastAPIWebsocketTransport` if Android audio routing stalls.
