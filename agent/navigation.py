import re

_FRONT_MATTER_EXACT = {
    "contents",
    "cover",
    "praise",
    "credits",
    "copyright",
    "preface",
    "foreword",
    "dedication",
    "acknowledgments",
    "acknowledgements",
    "introduction",
    "intro",
    "abstract",
    "keywords",
    "errata",
    "colophon",
    "disclaimer",
    "newsletter",
    "subscribe",
    "testimonials",
}

_FRONT_MATTER_SUBSTRINGS = (
    "table of contents",
    "about the author",
    "about this book",
    "praise for",
    "conventions used",
    "title page",
    "half title",
    "author bio",
    "all rights reserved",
    "published by",
    "isbn",
    "copyright",
    "preface",
    "foreword",
    "dedication",
    "acknowledgment",
    "acknowledgement",
    "disclaimer",
    "colophon",
    "errata",
)

_BACK_MATTER_EXACT = {
    "references",
    "bibliography",
    "index",
    "appendix",
    "further reading",
    "glossary",
    "notes",
    "endnotes",
}

_BACK_MATTER_SUBSTRINGS = (
    "bibliography",
    "further reading",
    "references",
    "appendix",
    "glossary",
    "endnotes",
)

_READABLE_TYPES = ("heading", "prose_sentence", "diagram", "code")

_QUESTION_OR_OTHER_WORDS = {
    "what",
    "why",
    "how",
    "when",
    "where",
    "who",
    "which",
    "explain",
    "meaning",
    "means",
    "mean",
    "define",
    "example",
    "compare",
    "difference",
    "summarize",
    "summary",
    "translate",
    "translation",
    "anuvad",
    "anubad",
    "save",
    "bookmark",
    "quiz",
    "test",
    "search",
    "walkthrough",
    "diagram",
    "code",
    "citation",
    "samjhao",
    "samjha",
    "batao",
    "kya",
    "kyun",
    "kyu",
    "kaise",
    "matlab",
}
_QUESTION_OR_OTHER_NATIVE = ("समझाओ", "क्या", "क्यों", "कैसे", "मतलब", "अनुवाद")

_MAIN_SECTION_PHRASES = (
    "main section",
    "main content",
    "main part",
    "main body",
    "skip front matter",
    "skip the front matter",
    "skip preface",
    "skip the preface",
    "skip table of contents",
    "skip contents",
    "skip the intro",
    "skip intro",
    "skip introduction",
    "skip metadata",
    "main section se",
)

_PREV_SECTION_PHRASES = (
    "previous section",
    "last section",
    "earlier section",
    "back to the previous section",
    "pichla section",
    "पिछला सेक्शन",
)

_NEXT_SECTION_PHRASES = (
    "next section",
    "skip section",
    "skip this section",
    "move to the next section",
    "go to the next section",
    "agla section",
    "अगला सेक्शन",
)

_PREV_PASSAGE_PHRASES = (
    "previous passage",
    "previous paragraph",
    "previous sentence",
    "previous line",
    "go back",
    "move back",
    "step back",
    "back one",
    "back a sentence",
    "back a passage",
    "back a paragraph",
    "back to the previous",
    "pichli line",
    "pichla paragraph",
    "pichla passage",
    "पिछली लाइन",
    "वापस जाओ",
)

_NEXT_PASSAGE_PHRASES = (
    "next passage",
    "next paragraph",
    "next sentence",
    "next line",
    "move to the next passage",
    "go to the next passage",
    "skip this passage",
    "skip this paragraph",
    "skip this sentence",
    "agli line",
    "अगली लाइन",
)


def _clean_text(text):
    return re.sub(r"[.,!?;:।\"'()\-]+", " ", (text or "").lower().replace("’", "'")).strip()


def _words(text):
    return _clean_text(text).split()


def is_front_matter_title(text):
    cleaned = " ".join(_words(text))
    if not cleaned:
        return False
    if cleaned in _FRONT_MATTER_EXACT:
        return True
    for sub in _FRONT_MATTER_SUBSTRINGS:
        if sub in cleaned:
            return True
    return False


def is_back_matter_title(text):
    cleaned = " ".join(_words(text))
    if not cleaned:
        return False
    if cleaned in _BACK_MATTER_EXACT:
        return True
    for sub in _BACK_MATTER_SUBSTRINGS:
        if sub in cleaned:
            return True
    return False


def is_boilerplate_line(text):
    raw = (text or "").strip()
    if not raw:
        return True
    low = raw.lower()
    if " " not in raw and (low.startswith(("http://", "https://")) or "@" in raw):
        return True
    # why: table-of-contents lines end with dot leaders and a page number
    if re.search(r"\.{3,}\s*\d+\s*$", raw):
        return True
    if len(raw) <= 180:
        for cue in ("©", "all rights reserved", "isbn", "min read", "published on", "updated on"):
            if cue in low:
                return True
    return False


def extract_sections(blocks):
    """Split chapter blocks into sections labeled 'front_matter', 'main', or 'back_matter'."""
    if not blocks:
        return []

    boundaries = []
    for idx in range(len(blocks)):
        if blocks[idx].get("type") == "heading":
            boundaries.append(idx)

    if not boundaries:
        starts = [(0, "", False)]
    else:
        starts = []
        if boundaries[0] > 0:
            starts.append((0, "", False))
        for bidx in boundaries:
            title = (blocks[bidx].get("raw_text") or "").strip()
            starts.append((bidx, title, True))

    sections = []
    for sec_idx in range(len(starts)):
        start_idx, title, has_heading = starts[sec_idx]
        end_idx = starts[sec_idx + 1][0] if sec_idx + 1 < len(starts) else len(blocks)

        prose_words = 0
        media_count = 0
        for pos in range(start_idx, end_idx):
            blk = blocks[pos]
            btype = blk.get("type")
            if btype == "prose_sentence":
                txt = blk.get("raw_text") or ""
                if not is_boilerplate_line(txt):
                    prose_words += len(txt.split())
            elif btype in ("diagram", "code"):
                media_count += 1

        if is_front_matter_title(title):
            role = "front_matter"
        elif is_back_matter_title(title):
            role = "back_matter"
        elif prose_words < 6 and media_count == 0:
            role = "front_matter"
        else:
            role = "main"

        sections.append(
            {
                "section_idx": sec_idx,
                "start_idx": start_idx,
                "end_idx": end_idx,
                "block_id": blocks[start_idx].get("block_id"),
                "title": title or ("Opening" if sec_idx == 0 else "Section " + str(sec_idx + 1)),
                "has_heading": has_heading,
                "prose_words": prose_words,
                "media_count": media_count,
                "role": role,
            }
        )
    return sections


def format_section_outline(blocks, current_idx):
    sections = extract_sections(blocks)
    if not sections:
        return ""
    has_any_heading = False
    for sec in sections:
        if sec["has_heading"]:
            has_any_heading = True
            break
    if not has_any_heading and len(sections) <= 1:
        return ""

    lines = ["Sections in this chapter:"]
    for sec in sections[:20]:
        marker = " (CURRENT)" if sec["start_idx"] <= current_idx < sec["end_idx"] else ""
        lines.append("- " + sec["title"] + " [" + sec["role"] + "]" + marker)
    return "\n".join(lines)


def find_main_section(blocks, current_idx=0):
    """Pick the main content section to jump to, skipping front matter and stubs."""
    sections = extract_sections(blocks)
    main_sections = []
    for sec in sections:
        if sec["role"] == "main":
            main_sections.append(sec)
    if not main_sections:
        return None

    cur_sec = None
    for sec in sections:
        if sec["start_idx"] <= current_idx < sec["end_idx"]:
            cur_sec = sec
            break

    if cur_sec is None or cur_sec["role"] != "main":
        for sec in main_sections:
            if sec["start_idx"] >= current_idx:
                return sec
        return main_sections[0]

    if cur_sec["section_idx"] == 0 and len(main_sections) > 1:
        for sec in main_sections:
            if sec["start_idx"] > cur_sec["start_idx"]:
                return sec
    return main_sections[0]


def _chapter_sort_key(ch):
    return int(ch.get("chapter_idx") or 0)


def find_main_chapter(chapters, current_chapter_idx=0):
    """Find the first non-front-matter chapter in a multi-chapter book."""
    ordered = sorted(chapters or [], key=_chapter_sort_key)
    for ch in ordered:
        ch_idx = int(ch.get("chapter_idx") or 0)
        title = (ch.get("title") or "").strip()
        if ch_idx > current_chapter_idx and not is_front_matter_title(title) and not is_back_matter_title(title):
            return ch_idx
    for ch in ordered:
        title = (ch.get("title") or "").strip()
        if not is_front_matter_title(title) and not is_back_matter_title(title):
            return int(ch.get("chapter_idx") or 0)
    return None


def find_section_by_query(blocks, query):
    sections = extract_sections(blocks)
    q_words = []
    skip_words = {"section", "the", "a", "an", "part", "heading", "topic", "chapter", "to", "on", "about", "in"}
    for w in _words(query):
        if w not in skip_words:
            q_words.append(w)
    if not q_words:
        q_words = _words(query)
    if not q_words:
        return None
    clean_q = " ".join(q_words)

    for sec in sections:
        sec_clean = " ".join(_words(sec["title"]))
        if clean_q and clean_q in sec_clean:
            return sec

    q_set = set(q_words)
    best_sec = None
    best_score = 0.0
    for sec in sections:
        sec_words = set(_words(sec["title"]))
        if not sec_words:
            continue
        overlap = len(q_set & sec_words) / float(len(q_set))
        if overlap >= 0.5 and overlap > best_score:
            best_score = overlap
            best_sec = sec
    return best_sec


def parse_navigation_command(text):
    """Parse spoken passage/section navigation phrases; return (action, arg) or None."""
    raw = (text or "").strip()
    if not raw:
        return None
    words = _words(raw)
    if not words or len(words) > 16:
        return None

    for w in words:
        if w in _QUESTION_OR_OTHER_WORDS:
            return None
    for sub in _QUESTION_OR_OTHER_NATIVE:
        if sub in raw:
            return None

    norm = " ".join(words)
    for phrase in _MAIN_SECTION_PHRASES:
        if phrase in norm:
            return ("jump_main_section", None)

    for phrase in _PREV_SECTION_PHRASES:
        if phrase in norm:
            return ("previous_section", None)

    for phrase in _NEXT_SECTION_PHRASES:
        if phrase in norm:
            return ("skip_section", None)

    for phrase in _PREV_PASSAGE_PHRASES:
        if phrase in norm:
            return ("previous_passage", None)
    if norm in ("back", "previous", "pichla", "पिछला"):
        return ("previous_passage", None)

    for phrase in _NEXT_PASSAGE_PHRASES:
        if phrase in norm:
            return ("next_passage", None)
    if norm in ("agla", "अगला"):
        return ("next_passage", None)

    return None


def is_readable_block(block):
    return bool(block) and block.get("type") in _READABLE_TYPES
