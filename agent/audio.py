import base64
import logging
import re

SAMPLE_RATE = 24000
CHUNK_BYTES = 960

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
VOICE_PACKS = {
    "male": {
        "default_style": "dramatic",
        "styles": {
            "dramatic": "shubh_hi_stories_dramatic",
            "audiobook": "shubh_en_audiobook",
            "narration": "shubh_en_narration",
            "gentle": "shubh_en_narration_gentle",
        },
        "companion": "ratan_hi_documentary",
    },
    "female": {
        "default_style": "stories",
        "styles": {
            "stories": "ishita_en_stories",
            "edtech": "ishita_hi_edtech",
            "companion": "ishita_enhi_companion",
            "clear": "ishita_en_customer",
        },
        "companion": "simran_en_sales",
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


def resolve_voices(pack_name, style_name=None):
    pack = VOICE_PACKS.get(pack_name)
    if pack is None:
        pack = VOICE_PACKS[DEFAULT_VOICE_PACK]
    styles = pack["styles"]
    voice_a = styles.get(style_name)
    if not voice_a:
        voice_a = styles[pack["default_style"]]
    return voice_a, pack["companion"]


async def synthesize_pcm(
    client,
    text,
    language="en-IN",
    speaker=VOICE_A_SPEAKER,
    pace=1.0,
    pitch=0.0,
):
    if not text or not text.strip():
        return b""
    try:
        res = await client.text_to_speech.convert(
            text=text,
            target_language_code=language,
            speaker=speaker,
            model="bulbul:v4-flash",
            pace=pace,
            pitch=pitch,
            speech_sample_rate=SAMPLE_RATE,
            output_audio_codec="linear16",
        )
    except Exception as exc:
        logger.warning("TTS synthesis failed: %s", exc)
        code = "quota_exhausted" if getattr(exc, "status_code", None) == 429 else "transport_error"
        raise VoiceUnavailable(code) from exc

    if not res or not getattr(res, "audios", None):
        raise VoiceUnavailable()
    return base64.b64decode(res.audios[0])


def chunk_pcm(pcm):
    chunks = []
    for i in range(0, len(pcm), CHUNK_BYTES):
        chunks.append(pcm[i : i + CHUNK_BYTES])
    return chunks
