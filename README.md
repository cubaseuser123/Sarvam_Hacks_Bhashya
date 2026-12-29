# Bhashya

**Track:** Resolution: Read More Books · Sarvam AI Hackathon

**The problem:** Everyone wants to read more books, but few find the time and energy to sit down and open one consistently. So for the New Year resolution of reading more books, we built a smart helping hand on your palm, **Bhashya** (`app/` + `backend/` + `agent/`).

**Our solution:** Upload a PDF, EPUB, or web link, and Bhashya finds the right voice for that book and reads the author's prose out loud word-for-word. What sets us apart is how we adapt across fiction, non-fiction, story, and technical material, and how we narrate diagrams, illustrations, and, for developers, code. Since our demo video is capped at two minutes, here is the full breakdown.

---

## How We Narrate Diagrams & Code (Our Moat)

Most audio tools skip figures, read box labels randomly, or spell raw Python punctuation out loud. Bhashya acts like a friend sitting next to you: explain the big picture in two plain sentences first, pause to ask if you want the breakdown, and trace the actual flow only when you ask for it.

### Diagrams
- **Drop clutter first:** During ingestion, `clef` (`sarvam-prism` fallback) filters out logos, UI icons, and decorative banners before spending vision tokens. Blurry figures get logged under **Missed** instead of being guessed.
- **Extract flow, not pixel layout:** Sarvam Document Intelligence extracts PDF/EPUB figures (and our HTML parser reads `<figcaption>` hints), then `glm5.3-flash` / `gemma4` builds a structured `DiagramSpec`: a 2-sentence overview (`zoom0_text`), named `regions` (`[x, y, w, h]`), and ordered `zoom1_steps` covering execution order, side dependencies, branches, and loops.
- **Two-stage listening + live highlights:** A subtle earcon (`enter_ai`) signals the switch from author prose, Bhashya speaks `zoom0_text`, and opens a 5-second choice window. Say "walk me through" to hear `zoom1_steps` with live WebRTC `highlight_region` overlays (cached as PCM on disk), ask a question right against `DiagramSpec`, or stay quiet to keep reading.

### Code
- **Purpose before syntax:** `sarvam-105b-conversations` turns each snippet into a plain-English `purpose_explanation` plus 3 to 5 execution-order `walkthrough_steps` with no markdown or raw symbols.
- **Three hands-free choices:** Bhashya explains what the snippet does first and asks whether you want the step-by-step breakdown, raw line-by-line reading ("read literal"), or to continue the chapter.
- **Readable tech speech:** `prepare_tech_speech` splits `snake_case` / `camelCase`, expands `O(n log n)`, `CI/CD`, and `HTTP/2`, and pairs with a 57-term Sarvam Pronunciation Dictionary (`temperature=0.25`) so Bulbul sounds natural; mid-snippet questions receive the full `CodeSpec` in context.

Test both flows back-to-back in 60 seconds by importing our live sample page: [https://bhashya-crawler-demo.vercel.app/](https://bhashya-crawler-demo.vercel.app/).

---

## What Else It Does

- **Dynamic per-book voice casting:** Pick Male or Female once and leave Style on `auto`. Bhashya classifies each book once into `dramatic`, `story`, or `clear` inside your chosen gender pack (`girish_en_devotional`, `nachiket_hi_devotional`, `kalpit_en_edtech` for male; `chandrika_en_stories`, `ishita_en_stories`, `simran_en_sales` for female, plus `deep` pitch on dramatic fiction like *Meluha*).
- **Live WebRTC barge-in:** Interrupt mid-sentence just by talking (`saaras:v4` VAD, no wake word) for chapter-grounded Q&A or explicit Exa `web_search`. Runs one unified voice per session + short earcons instead of jarring speaker swaps.
- **11 Indian languages + Hinglish:** Switch mid-sentence ("switch to Marathi", "read in Hindi") across `en-IN`, `hi-IN`, `hi-Latn`, `mr-IN`, `ta-IN`, `te-IN`, `bn-IN`, `kn-IN`, `ml-IN`, `gu-IN`, `pa-IN`, and `od-IN` via Mayura `classic-colloquial` (`code-mixed` for Hinglish).
- **Voice navigation & real imports:** Jump by passage, section, or "main section" (skips front matter), set `0.5x`-`2.0x` pace, toggle `Normal`/`Busy` mode, strip publishing boilerplate, flag paywalls under **Missed**, and preview cached AI chapter summaries.
- **Memory & end-of-page quiz:** Tracks `Saved`, `Questions`, and `Missed`. At chapter or page end, offers a spoken quiz (auto-generating 1 to 2 fallback questions even on fresh web pages with zero bookmarks) and grades answers via `sarvam-prism` (`solid`, `shaky`, `revisit`).
- **Flutter Android app (`app/`, v1.0.1):** Animated splash screen, Peacock/Royal light & dark themes, pre-listen chapter picker, streak calendar, swipeable Memory deck, standalone voice quiz, and live WebRTC audio ring.

---

## Sarvam Products Used

| Product / Model | Where Used | Role |
| :--- | :--- | :--- |
| **Saaras v4** (`saaras:v4`) | `agent/bot.py` | Streaming STT with VAD barge-in and per-chapter technical keyterms. |
| **Bulbul v4 Flash** (`bulbul:v4-flash`) | `agent/bot.py`, `agent/audio.py` | Expressive TTS (`temperature=0.25`) across 6 speakers + 57-term `en-IN` / `hi-IN` pronunciation dict. |
| **Sarvam 105B** (`sarvam-105b-conversations`) | `agent/`, `backend/` | Grounded Q&A (9 tools), code walkthroughs, chapter summaries, and 1-shot book voice casting. |
| **Mayura** (`mayura:v1`) | `agent/translate.py` | Translation across 10 regional languages (`classic-colloquial`) and Hinglish (`code-mixed`). |
| **Sarvam Prism** (`sarvam-prism` `/v2/systemone`) | `agent/prism.py`, `backend/` | VAD noise filtering, Tier-1 command shortcuts, recall mastery grading, and diagram fallback gating. |
| **Document Intelligence + Vision / Clef** (`clef`, `glm5.3-flash`, `gemma4`) | `backend/services/sarvam_ingestion.py` | PDF/EPUB extraction, logo/icon filtering, and `DiagramSpec` generation with region boxes. |

```text
Flutter App / Web Client  <-- SmallWebRTC + REST -->  FastAPI + SQLite (backend/)
  -> Pipecat (agent/bot.py): Saaras v4 -> BookNarrator [Regex | Prism | 105B + 9 tools]
                                       -> Mayura v1 + prepare_tech_speech + Bulbul v4 Flash + PCM Cache
```

---

## How to Run It

**No API keys or passwords are in this repo.** Configuration loads from `.env` (gitignored; see [.env.example](.env.example)).

```bash
git clone https://github.com/cubaseuser123/Sarvam_Hacks_Bhashya.git && cd Sarvam_Hacks_Bhashya
python -m venv .venv
# Linux/macOS: source .venv/bin/activate   |   Windows PowerShell: .\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
cp .env.example .env            # add SARVAM_API_KEY (EXA_API_KEY optional for web search)

python -m backend.smoke         # runs 122 offline checks on a temp SQLite DB (zero API keys needed)
uvicorn backend.main:app --host 127.0.0.1 --port 8000
```

- Open `agent/test_client.html` in a browser to test a live voice session against `http://127.0.0.1:8000`, or import `https://bhashya-crawler-demo.vercel.app/` via the app / API.
- **Flutter Android app (`app/`):** `cd app && flutter pub get && flutter build apk --release --dart-define=SERVER_URL=http://YOUR_SERVER_IP:8000` (omit `--dart-define` for offline sample mode).

```text
agent/              Pipecat SmallWebRTC voice pipeline, BookNarrator, 9 tools, PCM cache, browser test client
backend/            FastAPI server, SQLite schema/demos, Sarvam Vision/HTML ingestion, chapter summaries
app/                Flutter Android client (v1.0.1+2)
.github/workflows/  CI smoke checks + zero-SSH AWS SSM deploy on push to main
```
