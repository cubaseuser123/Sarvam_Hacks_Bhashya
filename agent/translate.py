import logging
import re

logger = logging.getLogger(__name__)

# Canonical tag -> (display name, TTS code, Mayura target code, Mayura mode)
SUPPORTED_LANGUAGES = {
    "en-IN": ("English", "en-IN", "en-IN", "classic-colloquial"),
    "hi-IN": ("Hindi", "hi-IN", "hi-IN", "classic-colloquial"),
    "hi-Latn": ("Hinglish", "hi-IN", "hi-IN", "code-mixed"),
    "mr-IN": ("Marathi", "mr-IN", "mr-IN", "classic-colloquial"),
    "ta-IN": ("Tamil", "ta-IN", "ta-IN", "classic-colloquial"),
    "te-IN": ("Telugu", "te-IN", "te-IN", "classic-colloquial"),
    "bn-IN": ("Bengali", "bn-IN", "bn-IN", "classic-colloquial"),
    "kn-IN": ("Kannada", "kn-IN", "kn-IN", "classic-colloquial"),
    "ml-IN": ("Malayalam", "ml-IN", "ml-IN", "classic-colloquial"),
    "gu-IN": ("Gujarati", "gu-IN", "gu-IN", "classic-colloquial"),
    "pa-IN": ("Punjabi", "pa-IN", "pa-IN", "classic-colloquial"),
    "od-IN": ("Odia", "od-IN", "od-IN", "classic-colloquial"),
}

SUPPORTED_TTS_LANGUAGES = {
    "en-IN",
    "hi-IN",
    "mr-IN",
    "ta-IN",
    "te-IN",
    "bn-IN",
    "kn-IN",
    "ml-IN",
    "gu-IN",
    "pa-IN",
    "od-IN",
}

LANGUAGE_ALIASES = {
    "en-in": "en-IN",
    "en": "en-IN",
    "english": "en-IN",
    "अंग्रेजी": "en-IN",
    "अंग्रेज़ी": "en-IN",
    "इंग्लिश": "en-IN",
    "hi-in": "hi-IN",
    "hi": "hi-IN",
    "hindi": "hi-IN",
    "हिंदी": "hi-IN",
    "हिन्दी": "hi-IN",
    "hi-latn": "hi-Latn",
    "hinglish": "hi-Latn",
    "हिंग्लिश": "hi-Latn",
    "mr-in": "mr-IN",
    "mr": "mr-IN",
    "marathi": "mr-IN",
    "marati": "mr-IN",
    "marathee": "mr-IN",
    "maraathi": "mr-IN",
    "मराठी": "mr-IN",
    "मराठीत": "mr-IN",
    "मराठीमध्ये": "mr-IN",
    "मराठीमधे": "mr-IN",
    "ta-in": "ta-IN",
    "ta": "ta-IN",
    "tamil": "ta-IN",
    "tamizh": "ta-IN",
    "thamizh": "ta-IN",
    "தமிழ்": "ta-IN",
    "तमिल": "ta-IN",
    "te-in": "te-IN",
    "te": "te-IN",
    "telugu": "te-IN",
    "telgu": "te-IN",
    "తెలుగు": "te-IN",
    "तेलुगु": "te-IN",
    "तेलुगू": "te-IN",
    "bn-in": "bn-IN",
    "bn": "bn-IN",
    "bengali": "bn-IN",
    "bangla": "bn-IN",
    "বাংলা": "bn-IN",
    "बंगाली": "bn-IN",
    "बांग्ला": "bn-IN",
    "kn-in": "kn-IN",
    "kn": "kn-IN",
    "kannada": "kn-IN",
    "kannad": "kn-IN",
    "ಕನ್ನಡ": "kn-IN",
    "कन्नड़": "kn-IN",
    "ml-in": "ml-IN",
    "ml": "ml-IN",
    "malayalam": "ml-IN",
    "malyalam": "ml-IN",
    "മലയാളം": "ml-IN",
    "मलयालम": "ml-IN",
    "gu-in": "gu-IN",
    "gu": "gu-IN",
    "gujarati": "gu-IN",
    "gujrati": "gu-IN",
    "ગુજરાતી": "gu-IN",
    "गुजराती": "gu-IN",
    "pa-in": "pa-IN",
    "pa": "pa-IN",
    "punjabi": "pa-IN",
    "panjabi": "pa-IN",
    "ਪੰਜਾਬੀ": "pa-IN",
    "पंजाबी": "pa-IN",
    "od-in": "od-IN",
    "od": "od-IN",
    "or": "od-IN",
    "odia": "od-IN",
    "oriya": "od-IN",
    "oodia": "od-IN",
    "udiya": "od-IN",
    "ଓଡ଼ିଆ": "od-IN",
    "ओड़िया": "od-IN",
    "उड़िया": "od-IN",
}

def _token_len(item):
    return len(item[0])


def _hit_pos(item):
    return item[0]


# Only unambiguous names/tags/scripts for scanning free speech ("hi" or "or" would hit greetings/conjunctions)
_SPEECH_TOKENS = []
for _alias, _canon in LANGUAGE_ALIASES.items():
    if len(_alias) <= 2 and _alias.isascii():
        continue
    _SPEECH_TOKENS.append((_alias, _canon))
_SPEECH_TOKENS.sort(key=_token_len, reverse=True)

_NEGATED_PREFIX_WORDS = {"from", "not", "don't", "dont", "no", "stop", "mat"}
_NEGATED_PREFIX_PHRASES = ("instead of", "rather than")

_ANSWER_OR_META_PHRASES = (
    "what you said",
    "what you just said",
    "you just said",
    "your answer",
    "your reply",
    "last reply",
    "last answer",
    "that answer",
    "instructions",
    "rules",
    "prompt",
    "system",
)

_NON_SWITCH_WORDS = {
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
    "save",
    "bookmark",
    "quiz",
    "test",
    "search",
    "walkthrough",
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
_NON_SWITCH_NATIVE = ("समझाओ", "क्या", "क्यों", "कैसे", "मतलब")

_REVERT_PHRASES = (
    "stop translating",
    "stop translation",
    "original language",
    "back to original",
    "no translation",
    "turn off translation",
)

_STEP_BACK_WORDS = {
    "previous",
    "last",
    "earlier",
    "pichla",
    "pichli",
    "pichle",
    "पिछला",
    "पिछली",
    "पिछले",
}

_SWITCH_VERBS = {
    "translate",
    "translation",
    "read",
    "narrate",
    "continue",
    "resume",
    "switch",
    "change",
    "set",
    "use",
    "make",
    "convert",
    "put",
    "language",
    "bhasha",
    "भाषा",
    "speak",
    "talk",
    "keep",
    "repeat",
    "padho",
    "padhna",
    "bolo",
    "bolna",
    "sunao",
    "anuvad",
    "anubad",
    "vach",
    "vacha",
    "vaach",
    "waach",
    "bola",
    "sanga",
    "sang",
    "kara",
    "पढ़ो",
    "पढो",
    "पढ़िए",
    "बोलो",
    "बोलिए",
    "सुनाओ",
    "सुनाइए",
    "अनुवाद",
    "वाच",
    "वाचा",
    "सांगा",
    "बोला",
    "करा",
    "बदला",
    "बदलो",
}
_SWITCH_PREPS = {"in", "into", "to", "mein", "me", "madhe", "madhye", "में", "मे", "मध्ये", "मधे"}
_SWITCH_PHRASES = ("go on", "back to", "switch to", "change to")
_BARE_LANG_FILLER = {
    "please",
    "now",
    "okay",
    "ok",
    "only",
    "language",
    "bhasha",
    "भाषा",
    "in",
    "into",
    "to",
    "mein",
    "me",
    "madhe",
    "madhye",
    "में",
    "मे",
    "मध्ये",
    "मधे",
}


def _word_is_indic_lang(word):
    if word.isascii():
        return False
    for token, _ in _SPEECH_TOKENS:
        if not token.isascii() and token in word:
            return True
    return False


def normalize_language_tag(value):
    """Map BCP-47 tags, short codes, or language names to canonical Bhashya tags."""
    if value is None:
        return None
    if hasattr(value, "value"):
        value = value.value
    cleaned = str(value).strip().lower().replace("_", "-")
    if not cleaned:
        return None
    return LANGUAGE_ALIASES.get(cleaned)


def tts_language_code(tag):
    canon = normalize_language_tag(tag)
    if canon and canon in SUPPORTED_LANGUAGES:
        return SUPPORTED_LANGUAGES[canon][1]
    return "en-IN"


def language_display_name(tag):
    canon = normalize_language_tag(tag)
    if canon and canon in SUPPORTED_LANGUAGES:
        return SUPPORTED_LANGUAGES[canon][0]
    return str(tag or "English")


def _clean_words(text):
    cleaned = re.sub(r"[.,!?;:।\"'()\-]", " ", text.lower().replace("’", "'"))
    return cleaned.split()


def _is_negated_match(low, start):
    prefix = low[max(0, start - 24) : start].strip()
    for phrase in _NEGATED_PREFIX_PHRASES:
        if prefix.endswith(phrase):
            return True
    prefix_words = _clean_words(prefix)
    if prefix_words and prefix_words[-1] in _NEGATED_PREFIX_WORDS:
        return True
    return False


def extract_requested_language(text):
    """Return the last non-negated language named in listener speech, or None."""
    low = (text or "").strip().lower()
    if not low:
        return None

    hits = []
    occupied = []
    for token, canon in _SPEECH_TOKENS:
        if token.isascii():
            pattern = r"\b" + re.escape(token) + r"\b"
            for match in re.finditer(pattern, low):
                hits.append((match.start(), match.end(), canon))
        else:
            start = 0
            while True:
                idx = low.find(token, start)
                if idx < 0:
                    break
                hits.append((idx, idx + len(token), canon))
                start = idx + len(token)

    # Longer tokens ran first; skip shorter sub-matches inside the same span
    chosen = []
    for start, end, canon in hits:
        overlap = False
        for o_start, o_end in occupied:
            if not (end <= o_start or start >= o_end):
                overlap = True
                break
        if overlap:
            continue
        occupied.append((start, end))
        if not _is_negated_match(low, start):
            chosen.append((start, canon))

    if not chosen:
        return None
    chosen.sort(key=_hit_pos)
    return chosen[-1][1]


def parse_language_switch_command(text):
    """Return (target_tag_or_'__original__', step_back) for direct reading-language switches."""
    raw = (text or "").strip()
    if not raw:
        return None
    low = raw.lower()
    words = _clean_words(low)
    if not words or len(words) > 16:
        return None

    for phrase in _ANSWER_OR_META_PHRASES:
        if phrase in low:
            return None
    for word in words:
        if word in _NON_SWITCH_WORDS:
            return None
    for sub in _NON_SWITCH_NATIVE:
        if sub in raw:
            return None

    step_back = False
    for word in words:
        if word in _STEP_BACK_WORDS:
            step_back = True
            break

    normalized_text = " ".join(words)
    for phrase in _REVERT_PHRASES:
        if phrase in normalized_text:
            return ("__original__", step_back)

    target = extract_requested_language(raw)
    if not target:
        return None

    has_cue = False
    for word in words:
        if word in _SWITCH_VERBS or word in _SWITCH_PREPS:
            has_cue = True
            break
    if not has_cue:
        for phrase in _SWITCH_PHRASES:
            if phrase in normalized_text:
                has_cue = True
                break
    if not has_cue:
        for word in words:
            if not word.isascii():
                for token, _ in _SPEECH_TOKENS:
                    # why: Indic postpositions attach to the language name (e.g. मराठीमध्ये, मराठीत)
                    if not token.isascii() and token in word and len(word) > len(token):
                        has_cue = True
                        break
            if has_cue:
                break
    if not has_cue and len(words) <= 3:
        all_bare_lang = True
        for word in words:
            if word not in LANGUAGE_ALIASES and word not in _BARE_LANG_FILLER and not _word_is_indic_lang(word):
                all_bare_lang = False
                break
        if all_bare_lang:
            has_cue = True
    if not has_cue:
        return None

    return (target, step_back)


def asks_block_translation(text):
    """True when a mixed LLM utterance asks to translate the current book text, not an old reply."""
    low = (text or "").strip().lower()
    if not low:
        return False
    for phrase in _ANSWER_OR_META_PHRASES:
        if phrase in low:
            return False
    words = _clean_words(low)
    for word in words:
        if word in ("translate", "translation", "anuvad", "anubad"):
            return True
    return "अनुवाद" in text


def chunk_text_for_translate(text, limit=900):
    """Split text under Mayura's 1000-character limit on sentence boundaries when possible."""
    cleaned = " ".join((text or "").split())
    if not cleaned:
        return []
    if len(cleaned) <= limit:
        return [cleaned]

    parts = re.split(r"(?<=[.?!।])\s+", cleaned)
    chunks = []
    current = ""
    for part in parts:
        if not part:
            continue
        if len(part) <= limit:
            candidate = (current + " " + part).strip() if current else part
            if len(candidate) <= limit:
                current = candidate
            else:
                if current:
                    chunks.append(current)
                current = part
            continue

        # Fall back to word boundaries for oversized single sentences
        if current:
            chunks.append(current)
            current = ""
        words = part.split()
        piece = ""
        for word in words:
            if len(word) > limit:
                if piece:
                    chunks.append(piece)
                    piece = ""
                for idx in range(0, len(word), limit):
                    chunks.append(word[idx : idx + limit])
                continue
            cand = (piece + " " + word).strip() if piece else word
            if len(cand) <= limit:
                piece = cand
            else:
                if piece:
                    chunks.append(piece)
                piece = word
        if piece:
            current = piece

    if current:
        chunks.append(current)
    return chunks


async def translate_for_speech(client, text, source_lang="en-IN", target_lang="en-IN", cache=None):
    """Translate text with Sarvam mayura:v1 for Bulbul TTS; returns (spoken_text, tts_lang, ok)."""
    src = normalize_language_tag(source_lang) or "en-IN"
    tgt = normalize_language_tag(target_lang) or src
    if not text or not text.strip():
        return ("", tts_language_code(tgt), True)

    if tgt == src or (src == "hi-IN" and tgt == "hi-Latn"):
        return (text, tts_language_code(tgt), True)

    key = (src, tgt, text)
    if cache is not None and key in cache:
        return (cache[key], tts_language_code(tgt), True)

    _, tts_code, mayura_target, mayura_mode = SUPPORTED_LANGUAGES.get(
        tgt, ("English", "en-IN", "en-IN", "classic-colloquial")
    )
    mayura_source = src if src in SUPPORTED_TTS_LANGUAGES else "auto"
    chunks = chunk_text_for_translate(text, limit=900)
    translated_parts = []
    try:
        for chunk in chunks:
            resp = await client.text.translate(
                input=chunk,
                source_language_code=mayura_source,
                target_language_code=mayura_target,
                model="mayura:v1",
                mode=mayura_mode,
            )
            part = (getattr(resp, "translated_text", None) or "").strip()
            if not part:
                raise RuntimeError("Empty translation from Sarvam mayura:v1")
            translated_parts.append(part)
    except Exception as exc:
        logger.warning("Sarvam translation (%s -> %s) failed: %s", src, tgt, exc)
        return (text, tts_language_code(src), False)

    translated = " ".join(translated_parts).strip()
    if not translated:
        return (text, tts_language_code(src), False)

    if cache is not None:
        if len(cache) >= 512:
            oldest = next(iter(cache))
            del cache[oldest]
        cache[key] = translated
    return (translated, tts_code, True)
