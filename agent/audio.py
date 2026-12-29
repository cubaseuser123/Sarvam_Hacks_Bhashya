import asyncio
import base64
import hashlib
import json
import logging
import os
import re
from pathlib import Path

SAMPLE_RATE = 24000
CHUNK_BYTES = 960
TTS_TEMPERATURE = 0.25
PRONUNCIATION_DICT_STATE_PATH = Path("data/tts_pronunciation_dict.json")
_ACTIVE_DICT_ID = None

TECH_PRONUNCIATION_DICT = {
    "en-IN": {
        "Kubernetes": "Koo ber net eez",
        "Postgres": "Post gress",
        "PyTorch": "Pie Torch",
        "NumPy": "Num Pie",
        "SciPy": "Sigh Pie",
        "Hashnode": "Hash node",
        "Bhashya": "Bhaash yaa",
        "Sarvam": "Sar vam",
        "Uvicorn": "You vee corn",
        "Pipecat": "Pipe cat",
        "Pydantic": "Pie dan tik",
        "Asyncio": "Ay sink eye oh",
        "Docker": "Dock er",
        "Redis": "Red iss",
        "Kafka": "Kahf kah",
        "WebSocket": "Web Sock it",
        "TypeScript": "Type Script",
        "JavaScript": "Jah vah Script",
        "Prometheus": "Pro mee thee us",
        "Terraform": "Terra form",
        "Memcached": "Mem cashed",
        "RabbitMQ": "Rabbit M Q",
        "Elasticsearch": "Elastic search",
        "MongoDB": "Mongo D B",
        "DynamoDB": "Die namo D B",
        "Supabase": "Soo pah base",
        "Cloudflare": "Cloud flare",
        "Flutter": "Flut ter",
        "Gradle": "Gray dul",
        "Linux": "Lin uks",
        "Ubuntu": "Oo boon too",
        "Webhook": "Web hook",
        "CORS": "Corz",
        "CRUD": "Crud",
        "ACID": "Ass id",
        "Mutex": "Mew teks",
        "Trie": "Try",
        "Deque": "Deck",
        "Quorum": "Kwor um",
        "Idempotent": "Eye dem po tent",
        "Memoization": "Mem oh eye zay shun",
        "Daemon": "Dee mun",
    },
    "hi-IN": {
        "Kubernetes": "कूबरनेटीज़",
        "Postgres": "पोस्टग्रेस",
        "PyTorch": "पाईटॉर्च",
        "Hashnode": "हैशनोड",
        "Bhashya": "भाष्य",
        "Sarvam": "सर्वम",
        "Docker": "डॉकर",
        "Redis": "रेडिस",
        "Kafka": "काफ्का",
        "WebSocket": "वेबसॉकेट",
        "TypeScript": "टाइपस्क्रिप्ट",
        "JavaScript": "जावास्क्रिप्ट",
        "MongoDB": "मोंगो डी बी",
        "Flutter": "फ्लटर",
        "Linux": "लिनक्स",
    },
}

_UNIT_WORDS = {
    "ms": "milliseconds",
    "us": "microseconds",
    "µs": "microseconds",
    "ns": "nanoseconds",
    "rps": "requests per second",
    "qps": "queries per second",
    "kbps": "kilobits per second",
    "mbps": "megabits per second",
    "gbps": "gigabits per second",
    "kb": "kilobytes",
    "mb": "megabytes",
    "gb": "gigabytes",
    "tb": "terabytes",
    "ghz": "gigahertz",
    "mhz": "megahertz",
    "hz": "hertz",
}

_SLASH_PHRASES = (
    (re.compile(r"\bCI/CD\b", re.IGNORECASE), "C I C D"),
    (re.compile(r"\bTCP/IP\b", re.IGNORECASE), "T C P I P"),
    (re.compile(r"\bUI/UX\b", re.IGNORECASE), "U I U X"),
    (re.compile(r"\bI/O\b", re.IGNORECASE), "I O"),
    (re.compile(r"\bHTTP/1\.1\b", re.IGNORECASE), "H T T P 1.1"),
    (re.compile(r"\bHTTP/2\b", re.IGNORECASE), "H T T P 2"),
    (re.compile(r"\bHTTP/3\b", re.IGNORECASE), "H T T P 3"),
    (re.compile(r"\bR/W\b", re.IGNORECASE), "read write"),
    (re.compile(r"\bA/B\b", re.IGNORECASE), "A B"),
    (re.compile(r"\bkey/value\b", re.IGNORECASE), "key value"),
    (re.compile(r"\bread/write\b", re.IGNORECASE), "read write"),
    (re.compile(r"\bclient/server\b", re.IGNORECASE), "client server"),
    (re.compile(r"\bpub/sub\b", re.IGNORECASE), "pub sub"),
)

_COMPOUND_TECH = (
    ("WebRTC", "Web R T C"),
    ("FastAPI", "Fast A P I"),
    ("gRPC", "G R P C"),
    ("GraphQL", "Graph Q L"),
    ("PostgreSQL", "Postgres Q L"),
    ("MySQL", "My S Q L"),
    ("SQLite", "S Q Lite"),
    ("NoSQL", "No S Q L"),
    ("SQL", "S Q L"),
    ("JSON", "Jason"),
    ("YAML", "Yamel"),
    ("TOML", "Tommel"),
    ("kubectl", "kube control"),
    ("K8s", "Kubernetes"),
    ("k8s", "Kubernetes"),
    ("NGINX", "engine X"),
    ("nginx", "engine X"),
    ("OAuth2", "O Auth 2"),
    ("OAuth", "O Auth"),
    ("Node.js", "Node J S"),
    ("Next.js", "Next J S"),
    ("Vue.js", "View J S"),
    ("React.js", "React J S"),
    ("DevOps", "Dev Ops"),
    ("GitOps", "Git Ops"),
    ("MLOps", "M L Ops"),
    ("stdout", "standard out"),
    ("stderr", "standard error"),
    ("stdin", "standard in"),
    ("localhost", "local host"),
    ("RegEx", "regular expression"),
    ("regex", "regular expression"),
    ("APIs", "A P Is"),
    ("URLs", "U R Ls"),
    ("LLMs", "L L Ms"),
    ("SDKs", "S D Ks"),
    ("DBs", "databases"),
    ("CPUs", "C P Us"),
    ("GPUs", "G P Us"),
    ("PRs", "P Rs"),
    ("RPCs", "R P Cs"),
    ("IDs", "I Ds"),
)
_COMPOUND_PATTERNS = []
for _term, _spoken in _COMPOUND_TECH:
    _COMPOUND_PATTERNS.append((re.compile(r"\b" + re.escape(_term) + r"\b"), _spoken))

_PROTECTED_CAMEL_WORDS = {
    "PyTorch",
    "NumPy",
    "SciPy",
    "WebSocket",
    "TypeScript",
    "JavaScript",
    "RabbitMQ",
    "MongoDB",
    "DynamoDB",
    "GitHub",
    "GitLab",
    "Cloudflare",
    "Hashnode",
    "Asyncio",
    "Pydantic",
    "PostGres",
    "PostgreSQL",
    "FastAPI",
    "WebRTC",
    "GraphQL",
    "MySQL",
    "SQLite",
    "NoSQL",
    "OAuth",
    "OAuth2",
    "DevOps",
    "GitOps",
    "MLOps",
    "iOS",
    "macOS",
}

_INITIALISMS = {
    "API": "A P I",
    "URL": "U R L",
    "URI": "U R I",
    "DNS": "D N S",
    "HTML": "H T M L",
    "HTTP": "H T T P",
    "HTTPS": "H T T P S",
    "CSS": "C S S",
    "DOM": "D O M",
    "LLM": "L L M",
    "TTS": "T T S",
    "STT": "S T T",
    "VAD": "V A D",
    "SDK": "S D K",
    "CLI": "C L I",
    "RPC": "R P C",
    "TCP": "T C P",
    "UDP": "U D P",
    "TLS": "T L S",
    "SSL": "S S L",
    "SSH": "S S H",
    "JWT": "J W T",
    "ORM": "O R M",
    "CDN": "C D N",
    "VPC": "V P C",
    "AWS": "A W S",
    "GCP": "G C P",
    "CPU": "C P U",
    "GPU": "G P U",
    "TPU": "T P U",
    "SSD": "S S D",
    "HDD": "H D D",
    "DB": "database",
    "UI": "U I",
    "UX": "U X",
    "OS": "O S",
    "VM": "V M",
    "IP": "I P",
    "ML": "M L",
    "AI": "A I",
    "DL": "D L",
    "NLP": "N L P",
    "OCR": "O C R",
    "PDF": "P D F",
    "CSV": "C S V",
    "XML": "X M L",
    "SVG": "S V G",
    "PNG": "P N G",
    "JPG": "J P G",
    "JPEG": "J peg",
    "APK": "A P K",
    "PCM": "P C M",
    "RTC": "R T C",
    "SLA": "S L A",
    "SLO": "S L O",
    "RPS": "R P S",
    "QPS": "Q P S",
    "TTL": "T T L",
    "LRU": "L R U",
    "FIFO": "F I F O",
    "LIFO": "L I F O",
    "UUID": "U U I D",
    "ISBN": "I S B N",
    "TOC": "table of contents",
}
_INITIALISM_RE = re.compile(r"\b(" + "|".join(sorted(_INITIALISMS.keys(), key=len, reverse=True)) + r")\b")
_UNIT_RE = re.compile(
    r"\b(\d+(?:\.\d+)?)\s*(ms|us|µs|ns|rps|qps|kbps|mbps|gbps|kb|mb|gb|tb|ghz|mhz|hz)\b",
    re.IGNORECASE,
)
_SNAKE_RE = re.compile(r"\b[A-Za-z0-9]+(?:_[A-Za-z0-9]+)+\b")
_CAMEL_RE = re.compile(r"\b[A-Za-z][A-Za-z0-9]*\b")

PACE_STEPS = (0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0)
PACE_STRINGS = ("0.5", "0.75", "1.0", "1.25", "1.5", "1.75", "2.0")
# why: 0.85 sounded nearly identical to 1.0x in bulbul:v4-flash, so slow maps to 0.75x
PACE_MAP = {"slow": 0.75, "normal": 1.0, "default": 1.0, "regular": 1.0, "fast": 1.25, "half": 0.5, "double": 2.0}
PITCH_PRESETS = {"deep": -0.15, "normal": 0.0, "bright": 0.15}

_SPOKEN_PACES = (
    ("zero point seven five", 0.75),
    ("point seven five", 0.75),
    ("one point two five", 1.25),
    ("one point seven five", 1.75),
    ("zero point five", 0.5),
    ("one and a half", 1.5),
    ("one point five", 1.5),
    ("point five", 0.5),
    ("double speed", 2.0),
    ("half speed", 0.5),
    ("normal speed", 1.0),
    ("default speed", 1.0),
    ("regular speed", 1.0),
)
_PACE_REJECT_WORDS = {
    "what",
    "why",
    "how",
    "when",
    "where",
    "who",
    "explain",
    "meaning",
    "means",
    "translate",
    "translation",
    "save",
    "bookmark",
    "quiz",
    "test",
    "diagram",
    "code",
    "chapter",
    "section",
    "kya",
    "kyun",
    "kaise",
    "matlab",
}
_DECREASE_PACE_PHRASES = (
    "decrease speed",
    "decrease the speed",
    "reduce speed",
    "reduce the speed",
    "lower speed",
    "lower the speed",
    "drop speed",
    "drop the speed",
    "make speed slower",
    "make the speed slower",
    "make it slower",
    "read slower",
    "go slower",
    "speak slower",
)

DEFAULT_VOICE_PACK = "male"
AUTO_VOICE_STYLE = "auto"
VOICE_STYLE_ALIASES = {
    "auto": "auto",
    "dramatic": "dramatic",
    "story": "story",
    "clear": "clear",
    # legacy APK aliases
    "stories": "story",
    "audiobook": "story",
    "narration": "story",
    "gentle": "story",
    "companion": "story",
    "edtech": "clear",
}
VOICE_CAST_LABELS = {
    "dramatic": "Dramatic",
    "story": "Story",
    "clear": "Clear",
}
VOICE_PACKS = {
    "male": {
        "default_style": "story",
        "styles": {
            "dramatic": "girish_en_devotional",
            "story": "nachiket_hi_devotional",
            "clear": "kalpit_en_edtech",
        },
        "companion": "nachiket_hi_devotional",
    },
    "female": {
        "default_style": "story",
        "styles": {
            "dramatic": "chandrika_en_stories",
            "story": "ishita_en_stories",
            "clear": "simran_en_sales",
        },
        "companion": "ishita_en_stories",
    },
}

VOICE_A_SPEAKER = VOICE_PACKS[DEFAULT_VOICE_PACK]["styles"][
    VOICE_PACKS[DEFAULT_VOICE_PACK]["default_style"]
]

logger = logging.getLogger(__name__)


class VoiceUnavailable(Exception):
    """No audio came back. `code` is the error_notice code sent to the client."""

    def __init__(self, code="transport_error"):
        super().__init__("The voice service did not answer. Press play to try again.")
        self.code = code


def _snap_pace_index(value):
    best_idx = 2
    best_diff = 999.0
    for idx in range(len(PACE_STEPS)):
        diff = abs(PACE_STEPS[idx] - value)
        if diff < best_diff:
            best_diff = diff
            best_idx = idx
    return best_idx


def resolve_pace(value):
    if isinstance(value, str):
        key = value.strip().lower()
        if key in PACE_MAP:
            return PACE_MAP[key]
        cleaned = re.sub(r"\s*(?:x|times)\s*$", "", key)
        if cleaned.endswith("%"):
            try:
                value = float(cleaned[:-1].strip()) / 100.0
            except ValueError:
                return 1.0
        else:
            value = cleaned
    try:
        num = float(value)
    except (TypeError, ValueError):
        return 1.0
    if num < 0.5:
        return 0.5
    if num > 2.0:
        return 2.0
    return num


def format_pace_pref(pace_val):
    idx = _snap_pace_index(resolve_pace(pace_val))
    return PACE_STRINGS[idx]


def format_pace_label(pace_val):
    val = PACE_STEPS[_snap_pace_index(resolve_pace(pace_val))]
    if val == 1.0:
        return "1x"
    if val == 2.0:
        return "2x"
    return str(val) + "x"


def normalize_pace_preference(value):
    """Return (snapped_float, canonical_pref_string) or None for unrecognized pace inputs."""
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        clamped = min(2.0, max(0.5, float(value)))
        idx = _snap_pace_index(clamped)
        return (PACE_STEPS[idx], PACE_STRINGS[idx])

    raw = str(value).strip().lower()
    if not raw:
        return None
    if raw in PACE_MAP:
        idx = _snap_pace_index(PACE_MAP[raw])
        return (PACE_STEPS[idx], PACE_STRINGS[idx])
    for phrase, num in _SPOKEN_PACES:
        if raw == phrase:
            idx = _snap_pace_index(num)
            return (PACE_STEPS[idx], PACE_STRINGS[idx])

    if raw in ("two x", "two times"):
        return (2.0, "2.0")

    pct = re.fullmatch(r"(\d+(?:\.\d+)?)\s*(?:%|percent)", raw)
    if pct:
        clamped = min(2.0, max(0.5, float(pct.group(1)) / 100.0))
        idx = _snap_pace_index(clamped)
        return (PACE_STEPS[idx], PACE_STRINGS[idx])

    num_match = re.fullmatch(r"(\d*(?:\.\d+)?|\d+)\s*(?:x|times)?", raw)
    if num_match and num_match.group(1):
        try:
            num = float(num_match.group(1))
        except ValueError:
            return None
        clamped = min(2.0, max(0.5, num))
        idx = _snap_pace_index(clamped)
        return (PACE_STEPS[idx], PACE_STRINGS[idx])

    return None


def step_pace(current_pace, direction):
    idx = _snap_pace_index(resolve_pace(current_pace))
    if direction > 0:
        new_idx = min(len(PACE_STEPS) - 1, idx + 1)
    else:
        new_idx = max(0, idx - 1)
    return (PACE_STEPS[new_idx], PACE_STRINGS[new_idx])


def parse_pace_command(text):
    """Parse explicit numeric speed requests (like 'make the speed as 2x') and decrease phrases."""
    raw = (text or "").strip().lower()
    if not raw:
        return None
    cleaned = re.sub(r"[,!?;:।\"'()\-]+", " ", raw.replace("’", "'"))
    words = cleaned.split()
    if not words or len(words) > 14:
        return None

    for w in words:
        if w in _PACE_REJECT_WORDS:
            return None

    norm = " ".join(words)
    for phrase, num in _SPOKEN_PACES:
        if phrase in norm:
            return ("set", PACE_STEPS[_snap_pace_index(num)])

    has_speed_word = any(w in ("speed", "pace", "rate") for w in words)

    pct_match = re.search(r"\b(\d+(?:\.\d+)?)\s*(?:%|percent)\b", raw)
    if pct_match and has_speed_word:
        clamped = min(2.0, max(0.5, float(pct_match.group(1)) / 100.0))
        return ("set", PACE_STEPS[_snap_pace_index(clamped)])

    spoken_two = re.search(r"\btwo\s*(?:x|times)\b", norm)
    if spoken_two:
        return ("set", 2.0)

    # why: require an x/times suffix OR a speed/pace keyword so "read line 2" is never treated as 2x speed
    num_match = re.search(r"(?:^|\s)(\d*\.\d+|\d+)\s*(x|times)?(?=\s|$)", cleaned)
    if num_match:
        has_multiplier = bool(num_match.group(2))
        if has_multiplier or has_speed_word:
            try:
                num = float(num_match.group(1))
            except ValueError:
                num = 0.0
            if 0.25 <= num <= 3.0:
                clamped = min(2.0, max(0.5, num))
                return ("set", PACE_STEPS[_snap_pace_index(clamped)])

    for phrase in _DECREASE_PACE_PHRASES:
        if phrase in norm:
            return ("step", -1.0)

    return None


def resolve_pitch(value):
    if isinstance(value, str):
        key = value.strip().lower()
        if key in PITCH_PRESETS:
            return PITCH_PRESETS[key]
    return 0.0


def normalize_voice_style(style_name):
    if not isinstance(style_name, str):
        return None
    key = style_name.strip().lower()
    return VOICE_STYLE_ALIASES.get(key)


def resolve_voices(pack_name, style_name=None, auto_style=None):
    pack = VOICE_PACKS.get(pack_name)
    if pack is None:
        pack = VOICE_PACKS[DEFAULT_VOICE_PACK]
    styles = pack["styles"]
    canonical = normalize_voice_style(style_name)
    if canonical is None or canonical == AUTO_VOICE_STYLE:
        auto_norm = normalize_voice_style(auto_style)
        if auto_norm in styles:
            voice_a = styles[auto_norm]
        else:
            voice_a = styles[pack["default_style"]]
    else:
        voice_a = styles.get(canonical) or styles[pack["default_style"]]
    return voice_a, voice_a


def resolve_effective_pitch(pitch_pref, style_pref=None, auto_style=None):
    style_norm = normalize_voice_style(style_pref) or AUTO_VOICE_STYLE
    auto_norm = normalize_voice_style(auto_style)
    pitch_key = str(pitch_pref or "normal").strip().lower()
    # why: epic/mythology auto-casts default to deep pitch unless the user picked Bright/Deep
    if style_norm == AUTO_VOICE_STYLE and pitch_key == "normal" and auto_norm == "dramatic":
        return PITCH_PRESETS["deep"]
    return resolve_pitch(pitch_pref)


_TECH_TITLE_CUES = (
    "crawler",
    "algorithm",
    "database",
    "system design",
    "architecture",
    "machine learning",
    "distributed",
    "compiler",
    "kubernetes",
    "python",
    "javascript",
    "programming",
    "engineering",
    "textbook",
    "protocol",
    "api",
    "http",
    "sql",
    "docker",
    "cloud",
    "software",
)
_TECH_TEXT_CUES = (
    "algorithm",
    "database",
    "queue",
    "url",
    "html",
    "dns",
    "parser",
    "function",
    "latency",
    "throughput",
    "server",
    "client",
    "cache",
    "index",
    "matrix",
    "gradient",
    "neural",
    "protocol",
    "compiler",
    "thread",
    "process",
    "container",
)
_DRAMA_CUES = (
    "meluha",
    "shiva",
    "mahabharata",
    "ramayana",
    "warrior",
    "sword",
    "throne",
    "kingdom",
    "empire",
    "prophecy",
    "murder",
    "detective",
    "mystery",
    "thriller",
    "trilogy",
    "chronicles",
    "mythology",
    "battle",
    "revenge",
    "novel",
    "immortals",
    "legend",
    "curse",
    "shadow",
    "king",
    "queen",
    "ancient",
    "whispered",
    "blood",
)


def infer_book_voice_style_heuristic(title="", author="", chapter_title="", blocks=None):
    blocks = blocks or []
    has_code = False
    sample_parts = []
    for block in blocks:
        btype = block.get("type")
        if btype == "code":
            has_code = True
        if btype in ("heading", "prose_sentence") and len(" ".join(sample_parts)) < 500:
            raw = (block.get("raw_text") or "").strip()
            if raw:
                sample_parts.append(raw)

    if has_code:
        return "clear"

    meta_text = (str(title or "") + " " + str(author or "") + " " + str(chapter_title or "")).lower()
    body_text = " ".join(sample_parts).lower()
    combined = meta_text + " " + body_text

    for cue in _TECH_TITLE_CUES:
        if re.search(r"\b" + re.escape(cue) + r"\b", meta_text):
            return "clear"

    tech_hits = 0
    for cue in _TECH_TEXT_CUES:
        if re.search(r"\b" + re.escape(cue) + r"\b", combined):
            tech_hits += 1
            if tech_hits >= 2:
                return "clear"

    for cue in _DRAMA_CUES:
        if re.search(r"\b" + re.escape(cue) + r"\b", combined):
            return "dramatic"

    return "story"


def _load_cached_voice_cast(cache_dir, book_id):
    if not cache_dir or not book_id:
        return None
    cache_path = Path(cache_dir) / "voice_casts.json"
    try:
        if not cache_path.exists():
            return None
        data = json.loads(cache_path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            style = data.get(book_id)
            if style in VOICE_CAST_LABELS:
                return style
    except Exception:
        return None
    return None


def _save_cached_voice_cast(cache_dir, book_id, style):
    if not cache_dir or not book_id or style not in VOICE_CAST_LABELS:
        return
    cache_path = Path(cache_dir) / "voice_casts.json"
    try:
        cache_path.parent.mkdir(parents=True, exist_ok=True)
        data = {}
        if cache_path.exists():
            loaded = json.loads(cache_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                data = loaded
        data[book_id] = style
        cache_path.write_text(json.dumps(data, indent=2), encoding="utf-8")
    except Exception as exc:
        logger.warning("Failed saving voice cast cache: %s", exc)


async def classify_book_voice_style(
    client,
    book_id,
    title="",
    author="",
    chapter_title="",
    blocks=None,
    api_key="",
    cache_dir=None,
):
    """Classify a book once into dramatic, story, or clear and cache by book_id."""
    cached = _load_cached_voice_cast(cache_dir, book_id)
    if cached in VOICE_CAST_LABELS:
        return cached

    blocks = blocks or []
    code_count = 0
    diag_count = 0
    sample_parts = []
    for block in blocks:
        btype = block.get("type")
        if btype == "code":
            code_count += 1
        elif btype == "diagram":
            diag_count += 1
        elif btype in ("heading", "prose_sentence") and len(" ".join(sample_parts)) < 450:
            raw = (block.get("raw_text") or "").strip()
            if raw:
                sample_parts.append(raw)

    style = None
    key = str(api_key or "").strip()
    if client is not None and key and key != "test_key" and not key.startswith("dummy"):
        prompt = (
            "Choose the best audiobook narration style for this book or article.\n"
            "Options:\n"
            "- dramatic: fiction, mythology, epics, thrillers, historical drama, suspense, poetry\n"
            "- clear: technical books, programming, system design, science/math textbooks, engineering docs, tutorials\n"
            "- story: narrative non-fiction, self-help, psychology, design, business, biographies, essays\n\n"
            "Return ONLY a JSON object like {\"style\": \"dramatic\"}.\n"
            "Title: " + str(title or "") + "\n"
            "Author: " + str(author or "") + "\n"
            "Chapter: " + str(chapter_title or "") + "\n"
            "Media counts: code=" + str(code_count) + ", diagrams=" + str(diag_count) + "\n"
            "Opening text: " + " ".join(sample_parts)[:450]
        )
        try:
            resp = await asyncio.wait_for(
                client.chat.completions(
                    model="sarvam-105b-conversations",
                    max_tokens=40,
                    temperature=0.0,
                    messages=[{"role": "user", "content": prompt}],
                ),
                timeout=4.0,
            )
            raw_reply = (resp.choices[0].message.content or "").strip()
            start = raw_reply.find("{")
            if start >= 0:
                parsed, _ = json.JSONDecoder().raw_decode(raw_reply, start)
                cand = str(parsed.get("style") or "").strip().lower()
                if cand in VOICE_CAST_LABELS:
                    style = cand
        except Exception as exc:
            logger.warning("Book voice classification fell back to heuristic: %s", exc)

    if style not in VOICE_CAST_LABELS:
        style = infer_book_voice_style_heuristic(
            title=title,
            author=author,
            chapter_title=chapter_title,
            blocks=blocks,
        )

    _save_cached_voice_cast(cache_dir, book_id, style)
    return style


def _replace_unit(match):
    unit = match.group(2).lower()
    return match.group(1) + " " + _UNIT_WORDS.get(unit, unit)


def _split_snake_token(match):
    raw = match.group(0).replace("_", " ")
    # why: separate attached digits like zoom0_text -> zoom 0 text without touching Devanagari
    return re.sub(r"([A-Za-z])(\d)", r"\1 \2", raw)


def _split_camel_token(match):
    token = match.group(0)
    if token in _PROTECTED_CAMEL_WORDS:
        return token
    if token.isupper() or token.islower():
        return token
    # why: split acronym boundaries (HTMLDownloader -> HTML Downloader) and camelCase (parseResponse -> parse Response)
    spaced = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1 \2", token)
    return re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", spaced)


def _replace_initialism(match):
    return _INITIALISMS.get(match.group(1), match.group(1))


def prepare_tech_speech(text, language="en-IN"):
    """Normalize ASCII tech tokens, operators, and markdown into speakable prose."""
    if not text or not text.strip():
        return text or ""

    out = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    out = out.replace("```", " ").replace("`", "")
    out = re.sub(r"\*\*([^*\n]+)\*\*", r"\1", out)
    out = re.sub(r"(^|\s)__([^_\n]+)__(?=\s|[.,!?;:]|$)", r"\1\2", out)
    out = re.sub(r"(^|\s)\*([^*\s][^*\n]*?)\*(?=\s|[.,!?;:]|$)", r"\1\2", out)

    out = re.sub(r"\bO\(\s*n\s*log\s*n\s*\)", "big O of n log n", out)
    out = re.sub(r"\bO\(\s*log\s*n\s*\)", "big O of log n", out)
    out = re.sub(r"\bO\(\s*n\^2\s*\)", "big O of n squared", out)
    out = re.sub(r"\bO\(\s*n\s*\)", "big O of n", out)
    out = re.sub(r"\bO\(\s*1\s*\)", "big O of 1", out)

    for op, spoken in (
        ("-->", " to "),
        ("->", " to "),
        ("→", " to "),
        ("=>", " to "),
        ("⇒", " to "),
        ("!==", " not equal to "),
        ("!=", " not equal to "),
        ("<=", " less than or equal to "),
        (">=", " greater than or equal to "),
        ("===", " equals "),
        ("==", " equals "),
        ("&&", " and "),
        ("||", " or "),
        ("::", " "),
    ):
        out = out.replace(op, spoken)

    for pat, spoken in _SLASH_PHRASES:
        out = pat.sub(spoken, out)

    out = re.sub(r"\b[vV](\d+(?:\.\d+)*)\b", r"version \1", out)
    out = _UNIT_RE.sub(_replace_unit, out)

    # why: map hard compounds before camelCase splitting so WebRTC/FastAPI/gRPC don't break into pieces
    for pat, spoken in _COMPOUND_PATTERNS:
        out = pat.sub(spoken, out)

    out = _SNAKE_RE.sub(_split_snake_token, out)
    out = _CAMEL_RE.sub(_split_camel_token, out)
    out = _INITIALISM_RE.sub(_replace_initialism, out)

    return re.sub(r"[ \t]{2,}", " ", out).strip()


def _dict_payload_and_hash():
    payload = {"pronunciations": TECH_PRONUNCIATION_DICT}
    raw = json.dumps(payload, sort_keys=True, ensure_ascii=False)
    digest = hashlib.sha256(raw.encode("utf-8")).hexdigest()
    return raw.encode("utf-8"), digest


def get_active_dict_id():
    global _ACTIVE_DICT_ID
    env_id = (os.getenv("SARVAM_TTS_DICT_ID") or "").strip()
    if env_id:
        _ACTIVE_DICT_ID = env_id
        return env_id
    if _ACTIVE_DICT_ID:
        return _ACTIVE_DICT_ID
    if PRONUNCIATION_DICT_STATE_PATH.exists():
        try:
            saved = json.loads(PRONUNCIATION_DICT_STATE_PATH.read_text(encoding="utf-8"))
            saved_id = (saved.get("dict_id") or "").strip()
            _, expected_hash = _dict_payload_and_hash()
            if saved_id and saved.get("hash") == expected_hash:
                _ACTIVE_DICT_ID = saved_id
                return saved_id
        except Exception as exc:
            logger.warning("Failed to read pronunciation dictionary cache: %s", exc)
    return None


async def ensure_tech_pronunciation_dict(client):
    global _ACTIVE_DICT_ID
    env_id = (os.getenv("SARVAM_TTS_DICT_ID") or "").strip()
    if env_id:
        _ACTIVE_DICT_ID = env_id
        return env_id

    payload_bytes, payload_hash = _dict_payload_and_hash()
    saved_id = None
    if PRONUNCIATION_DICT_STATE_PATH.exists():
        try:
            saved = json.loads(PRONUNCIATION_DICT_STATE_PATH.read_text(encoding="utf-8"))
            saved_id = (saved.get("dict_id") or "").strip() or None
            if saved_id and saved.get("hash") == payload_hash:
                _ACTIVE_DICT_ID = saved_id
                return saved_id
        except Exception as exc:
            logger.warning("Failed to read pronunciation dictionary cache: %s", exc)

    if _ACTIVE_DICT_ID and saved_id == _ACTIVE_DICT_ID:
        return _ACTIVE_DICT_ID

    pd = getattr(client, "pronunciation_dictionary", None)
    if pd is None:
        return None

    try:
        listed = await pd.list()
        existing = list(getattr(listed, "dictionaries", None) or [])
        target_id = saved_id if saved_id in existing else (existing[0] if existing else None)
        file_tuple = ("bhashya_tech.json", payload_bytes, "application/json")
        if target_id:
            await pd.update(dict_id=target_id, file=file_tuple)
            dict_id = target_id
        else:
            created = await pd.create(file=file_tuple)
            dict_id = getattr(created, "dictionary_id", None)
        if not dict_id:
            return None
        PRONUNCIATION_DICT_STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
        PRONUNCIATION_DICT_STATE_PATH.write_text(
            json.dumps({"dict_id": dict_id, "hash": payload_hash}, indent=2),
            encoding="utf-8",
        )
        _ACTIVE_DICT_ID = dict_id
        return dict_id
    except Exception as exc:
        logger.warning("Pronunciation dictionary sync skipped: %s", exc)
        return None


async def synthesize_pcm(
    client,
    text,
    language="en-IN",
    speaker=VOICE_A_SPEAKER,
    pace=1.0,
    pitch=0.0,
    temperature=TTS_TEMPERATURE,
    dict_id=None,
):
    global _ACTIVE_DICT_ID
    spoken_text = prepare_tech_speech(text, language=language)
    if not spoken_text or not spoken_text.strip():
        return b""

    active_dict_id = dict_id if dict_id is not None else get_active_dict_id()
    kwargs = {
        "text": spoken_text,
        "target_language_code": language,
        "speaker": speaker,
        "model": "bulbul:v4-flash",
        "pace": pace,
        "pitch": pitch,
        "temperature": temperature,
        "speech_sample_rate": SAMPLE_RATE,
        "output_audio_codec": "linear16",
    }
    if active_dict_id:
        kwargs["dict_id"] = active_dict_id

    try:
        res = await client.text_to_speech.convert(**kwargs)
    except Exception as exc:
        status = getattr(exc, "status_code", None)
        if active_dict_id and status in (400, 404):
            logger.warning("Retrying TTS without dict_id %s after status %s: %s", active_dict_id, status, exc)
            _ACTIVE_DICT_ID = None
            kwargs.pop("dict_id", None)
            try:
                res = await client.text_to_speech.convert(**kwargs)
            except Exception as retry_exc:
                logger.warning("TTS synthesis failed: %s", retry_exc)
                code = "quota_exhausted" if getattr(retry_exc, "status_code", None) == 429 else "transport_error"
                raise VoiceUnavailable(code) from retry_exc
        else:
            logger.warning("TTS synthesis failed: %s", exc)
            code = "quota_exhausted" if status == 429 else "transport_error"
            raise VoiceUnavailable(code) from exc

    if not res or not getattr(res, "audios", None):
        raise VoiceUnavailable()
    return base64.b64decode(res.audios[0])


def chunk_pcm(pcm):
    chunks = []
    for i in range(0, len(pcm), CHUNK_BYTES):
        chunks.append(pcm[i : i + CHUNK_BYTES])
    return chunks
