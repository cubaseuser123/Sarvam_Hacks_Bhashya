# Bhashya: Sarvam Hackathon Ideation (Voice Reading & Memory App)

> **Track:** Resolution: Read More Books ("build something that helps people read more and remember it")  
> **Repo:** https://github.com/cubaseuser123/Sarvam_Hacks_Bhashya  
> **Credits:** 1,100 Sarvam credits (cache Voice A audio by block, voice, and pace on disk + cache `Sarvam Vision` parses by file hash so repeated testing costs 0 after the first run)  
> **Context:** Rough working doc for the 4 of us to discuss, tweak, and finalize before we start building (Dec 25 to 30). Evolved from [voice-article-agent-handoff.md](file:///d:/Hackathon%20Project/AWS%20Plan/voice-article-agent-handoff.md).

---

## The spark (and why this track)

Normal audiobooks and TTS apps break down the moment you try reading a real non-fiction or technical book while cooking or commuting. They skip diagrams or read garbled labels around charts, mangle code blocks, paraphrase the author instead of reading what is actually written, and give you no way to pause and ask a question in your own language. Even when you finish a chapter, half of it evaporates by the next day.

Our original notes were around web articles, so for the hackathon we are bending the input slightly toward books (PDFs, EPUBs, plus public web articles) and adding a light recall loop so it hits both halves of *Read More Books*. Using Sarvam's multilingual stack also makes this way more interesting than English-only readers like Speechify or ElevenReader: you can listen to a book word-for-word in its original language, interrupt in Hinglish or Hindi, and actually retain what you heard.

---

## How the experience should feel

The core idea is simple: preserve the author's prose, use AI only where audio falls short (diagrams, code, Q&A, recall), and keep your hands free.

* **Two voices + subtle cues:** `Bulbul` Voice A reads the book word-for-word in its source language without any LLM rewriting. Whenever the app pauses to explain a diagram, unpack code, or answer you, it plays a short audio cue and switches to `Bulbul` Voice B so you never confuse the author with the AI.
* **Cut in anytime (in your language):** Interrupt mid-sentence in English, Hinglish, Hindi, or another Indian language (`saaras:v4`). Playback freezes at that exact sentence, Voice B answers from the chapter context, and the mic stays open for 3 seconds in case you want to follow up (`"save this"`, `"explain that simpler in Hindi"`). Saying `"continue"` or staying quiet for 3 seconds picks up the book right where you stopped.
* **Normal vs. Busy mode:** Normal mode briefly invites choices around diagrams (`"Want the walkthrough, or keep reading?"`, moving on after 2.5s of silence). Busy mode skips prompts and keeps reading unless something blocks it, though voice commands always stay active.
* **Book-first Q&A, code, and citations:** Answers come from the book first; if you ask for outside info or current facts, it runs a web search, warns you it is checking outside the book, and lets you cancel if it takes more than 3 seconds. Code blocks get explained by purpose and flow (literal code only if you ask), and inline citations are skipped unless you ask to hear them.

![Live Reading, Diagram Walkthrough, and Hinglish Barge-In Flow](./diagrams/live-voice-flow.png)

If we pitch this in a **3-minute live demo**, the cleanest flow looks like:
1. Open the app with a couple of pre-loaded technical/non-fiction chapters (or share a link/PDF via Android Share Sheet).
2. Play verbatim prose in Voice A, hit a diagram, hear Voice B give a quick mental anchor + walkthrough while spotlighting the figure on screen.
3. Interrupt in Hinglish (`"ruko, yeh step simple mein samjhao"`), save the diagram with a spoken reason (`"system design ke liye useful hai"`), then say `"continue"` to resume verbatim.
4. Trigger a quick 2-minute Voice Recall check-in where the app brings back what you saved and asks you to explain it back.

---

## The coolest problem to crack: explaining diagrams out loud

(Side note: Getting diagrams to actually click in your head over audio is the part I care about most and want us to brainstorm and iterate on together.)

Normal AI image descriptions fail in audio because they dump visual trivia ("there is a blue box on the top left connected by a dotted arrow...") or repeat what the author is already about to say in the next paragraph. Our current thinking is a **2-stage, 3-Zoom flow**:

1. **Prep with surrounding context:** At ingestion, we pass the cropped diagram image plus its caption and the 2 paragraphs before and after it into `Sarvam Vision` and `Sarvam 105B`. That lets us figure out the diagram type (pipeline, layered architecture, trend chart, cycle, matrix), write a 1-sentence spatial anchor, separate what the surrounding text already explains from what is unique to the picture, and map approximate regions on the image.
2. **3-Zoom playback:**
   * **Zoom 0 (auto, ~15 seconds):** Give the listener a spatial shape to hold first ("Picture a 4-stage horizontal assembly line..."), then state only the 1 or 2 takeaways unique to the visual.
   * **Zoom 1 (on request, `"walk me through it"`):** Walk through causal chunks of 2 to 3 steps. Pipelines go start to main path to branches/loops; charts go plain-English axes to curve shape to crossover points (raw numbers only on request). While explaining a step, the UI highlights that region on the figure.
   * **Zoom 2 (interactive):** Let the user ask about a specific arrow or ask for a Hinglish analogy, then jump back into reading.
3. **Honesty over guessing:** If text inside a figure is blurry or unreadable, the agent admits it cannot read those labels, logs it as unresolved, and moves on.

---

## Making it stick ("remember it")

Every passage or diagram you save (along with your spoken reason why) and every question you ask creates a memory anchor tied to that spot in the book. Instead of boring flashcards, we can weave recall into three light moments:

* **Quick resume recap (~20s):** When reopening a paused book, give a quick recap of where you left off and ask one light question from something you saved or asked about last time.
* **Chapter-end "explain it back" (~45s):** Pick 2 concepts from the chapter (prioritizing things you asked questions about or saved, quoting your own spoken reason) and ask you to explain them back. Voice B confirms what you got right, fills in any missed nuance, and tags it `solid`, `shaky`, or `revisit`.
* **On-demand 2-minute recall:** Triggered anytime by voice (`"test me on what I read"`) or from the Memory tab, which also doubles as our live demo hook.

---

## Sarvam stack & rough architecture

| Piece | Sarvam tool / model | Role |
| :--- | :--- | :--- |
| **PDF & layout parsing** | `Sarvam Vision` (`sarvam-vision-v1`) | Turns PDFs and scanned Indic/English pages into reading-order Markdown, strips headers/footers, reads tables and visuals. |
| **Voices** | `Bulbul` (`bulbul:v4-flash`) | Low-latency streaming TTS (<250ms) for Voice A (verbatim prose) and Voice B (diagrams, Q&A, recall in your language). |
| **Live speech input** | `Saaras` (`saaras:v4`) | Realtime WebSocket STT with server-side endpointing and `codemix` support for Hinglish/regional barge-in. |
| **Reasoning & tools** | `Sarvam 105B` (`sarvam-105b-conversations`) | Fast dialogue LLM (extended thinking off for live turns) for diagram prep, grounded Q&A, voice commands, and recall. |
| **Optional translation** | `Mayura` (`mayura:v1`) | Only if someone asks to translate a tough paragraph into colloquial Hindi/Tamil; verbatim stays the default. |

![System Architecture](./diagrams/system-architecture.png)

Running both playback and mic capture through one Pipecat WebRTC session (`pipecat-ai[sarvam]`) gives us hardware echo cancellation on Android so speaker audio does not falsely trigger barge-in. Inside Pipecat, a lightweight `BookNarrator` controller streams verbatim blocks straight to Voice A without hitting the LLM, tracks the exact paused block, and hands off to `Saaras -> Sarvam 105B -> Voice B` on interruption.

(Side note: If `flutter_webrtc` audio routing fights us on real Android hardware during early testing, our escape hatch is swapping just the transport to WebSocket PCM with tap-to-interrupt while keeping the rest of Pipecat and the UI untouched.)

---

## What we need from the Flutter app

So our Flutter dev can picture the exact app without guessing what belongs where, here is the discrete screen map and what each screen needs to have. Visual style, colors, typography, and any extra polish on top are completely up to you.

![Flutter Android App 4-Screen Blueprint](./diagrams/flutter-app-screens.png)

### Screen 1: Library & Import (Tab 1 / Home)
* **Top bar:** App title + a `+ Add` button that opens a bottom sheet with 3 choices: `Upload PDF / EPUB`, `Paste Web URL`, and `Pick a Demo Book`.
* **Android Share Sheet:** Wire `receive_sharing_intent` so sharing a PDF or URL from Chrome or Files drops a new card at the top of Library with a live prep bar (`Preparing Chapter 1...` to `Ready to play`).
* **Book cards:** Each card shows the book title, source pill (`PDF` / `EPUB` / `Web`), language tag (`EN` / `HI`), reading progress (`Chapter 2 · 40%`), completeness badge (`Complete` or amber `Partial / Paywall`), and a direct Resume button. Pre-populate 2 to 3 demo books on first launch.

### Screen 2: Live Reader (Main Screen, opens when tapping any book)
* **Top bar:** Back button, Book + Chapter title (tapping opens a simple Chapter drawer), a `Normal | Busy` toggle pill, and a compact completeness pill (`12 read · 1 skipped · 1 unresolved`) that jumps to Memory.
* **Middle reading canvas (renders inline based on what block is playing):**
  * **Prose:** Scrollable text where the sentence currently being read highlights and auto-scrolls near the upper-middle of the screen. Small inline citation chips (`[12]`) open a quick citation bottom sheet on tap.
  * **Diagram Card:** Full-width cropped figure image + caption. Support pinch-to-zoom (no manual box drawing). When the backend sends normalized `x, y, w, h` region coordinates during Zoom 1 walkthroughs or Q&A, draw a translucent animated spotlight box over that exact region of the image.
  * **Code Card:** Dark monospace horizontally-scrollable block with a small tag (`Explaining purpose` or `Reading literal code`).
  * **Live Q&A Banner:** Whenever the user interrupts, slide in a compact dismissible card showing their spoken transcript + Voice B's reply + a `From Book` or `Web Search` pill, collapsing quietly when reading resumes.
* **Pinned Bottom Voice Dock:**
  * **Live State Strip** showing 6 clear visual states: (1) `Reading` (Voice A accent + subtle waveform), (2) `Explaining` (distinct Voice B accent), (3) `Listening...` (pulsing mic ring), (4) `Follow-up open` (thin 3-second shrinking bar), (5) `Checking web...` (spinner + tap-to-cancel button), and (6) `Recall mode` (distinct recall badge).
  * **Controls row (4 buttons only, no typed chat box):** `Repeat`, center `Play / Pause`, big `Mic` button (tap to interrupt or mute), and `Skip`.

### Screen 3: Memory & Recall (Tab 2)
* **Top CTA card:** Big `"Start 2-Min Voice Recall"` button (starts Recall mode right in the Voice Dock) plus the count of items ready to review.
* **3 separate segmented tabs:**
  * **Saved:** Saved passage text, diagram thumbnail, or code snippet + the user's **spoken reason** in italics + mastery pill (`Untested` / `Solid` / `Shaky` / `Revisit`) + tap to jump back to that spot in the book.
  * **Q&A History:** Past spoken questions and answers tagged `From Book` or `Web Search`, linked to their source passage.
  * **Unresolved & Skipped:** Keep this separate from Saved. Lists unreadable diagrams, paywall gaps, and skipped sections with clear tags (`Unreadable` / `Partial` / `Skipped`).

### Screen 4: Activity & Preferences (Tab 3)
* **Top section (Preferences):** Removable chips split into `This Book` vs. `Always` (pace, mode, diagram depth, explanation language), tap to clear/reset.
* **Bottom section (Action Timeline):** Timestamped vertical feed of jumps, mode switches, preference changes (`Normal -> Busy`), saves, and **red-badged failed actions** so failures never hide.

### Audio Plumbing & What You Do NOT Need to Build
* **Keep transport swappable:** Wrap the `flutter_webrtc` connection (audio stream + JSON data channel for highlights and states) inside one isolated Dart transport service. If Android WebRTC echo/routing fights us early on, we can swap that service to WebSocket PCM without touching any screen.
* **Skip completely for Dec 30:** No login/auth screens, no typed chat input, no manual diagram drawing, no background/lock-screen audio service, no wake-word engine, no Bluetooth headset button mapping, and no offline download manager.

---

## Rough scope, work buckets & open questions

**What we are skipping for the 5-day build:**
* Firefox Android extension and paywalled publisher login capture
* Custom wake-word (Porcupine), locked-screen background playback, and Bluetooth headset button/mic routing
* Offline audio downloads, outage replay buffering, and cross-book queues

**How we can split ownership across the 4 of us:**
* **Ingestion & Verbal Diagrams:** `Sarvam Vision` PDF parsing + `PyMuPDF` figure cropping, EPUB/URL extraction, paywall checks, 2-stage diagram/code prompts, and picking our demo chapters.
* **Pipecat + Sarvam Voice Core:** `BookNarrator` controller, `saaras:v4`, `sarvam-105b-conversations`, dual `bulbul:v4-flash` voices, audio cues, WebRTC transport, and exact pause/resume + 3s follow-up window.
* **Backend API, Tools & Memory/Recall:** FastAPI routes, SQLite state, voice command handlers (save, preferences for this book vs. always, web search, navigation, diagram/code actions), Action Timeline, and the 3-moment Recall loop.
* **Flutter Android App:** The 4 screens above + Android Share Sheet + isolated WebRTC transport service + whatever UX polish you want to bring in.

**Open questions for us to settle together:**
1. Which 2 or 3 books/chapters (ideally mixing a good diagram, a code block, and an Indian-language or Hinglish-friendly topic) make the strongest demo?
2. How should we tune the 3-Zoom verbal diagram prompts so Zoom 0 feels punchy (~15s) and Zoom 1 helps you visualize a chart or architecture without looking at the phone?
3. Are there any extra voice tools, recall twists, or Flutter UX touches anyone wants to add before we lock our build plan?
4. Who wants to claim which of the four buckets?
