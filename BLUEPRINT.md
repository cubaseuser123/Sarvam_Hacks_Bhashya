# Bhashya — Day 1 Blueprint

**What:** A voice reading app for non-fiction and technical books. It reads the book as written, explains diagrams and code when it reaches them, lets you interrupt and ask questions in your own language, and quizzes you later on what you saved and asked.

**Who:** People who want to read more but have their hands full — on a commute, cooking, walking. Also readers who read English books but think and ask in Hindi/Hinglish.

**Why:** Audiobooks skip diagrams, mangle code, paraphrase the author, and don't let you stop and ask anything. And most of the chapter is gone by next week. Bhashya keeps the author's words and only adds help where audio falls short.

**Track:** Resolution: Read More Books.

**Main screen — Live Reader (rough sketch):**

```text
┌─────────────────────────────────┐
│ ←  Book title · Ch. 2  [Normal] │
│    3 read · 1 skipped · 1 open  │
├─────────────────────────────────┤
│                                 │
│  Text being read aloud...       │
│  ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔  │ ← current line highlighted
│  ...next sentence...            │
│                                 │
│  ┌─ Diagram 2.1 ──────────────┐ │
│  │  goal → plan → do → check  │ │
│  │  step 2 of 5 highlighted   │ │
│  └────────────────────────────┘ │
│  guide explains it step by step │
│                                 │
├─────────────────────────────────┤
│  [Play]  [Hold to ask]  [Save]  │
│  [Memory]              [Test me]│
└─────────────────────────────────┘
```

**Demo flow:** Play a chapter word-for-word → diagram opens and gets a walkthrough → interrupt in Hinglish, save it with a reason → "continue" → "test me" brings it back as a recall question.

**Day 1 status:** We have started with the backend, and the screen designs are fixed.

![Bhashya Day 1 screen designs — Library & Import, Live Reader, Memory & Recall, Activity & Preferences](design/00_wireframe_overview.svg)

Repo: [github.com/cubaseuser123/Sarvam_Hacks_Bhashya](https://github.com/cubaseuser123/Sarvam_Hacks_Bhashya)
