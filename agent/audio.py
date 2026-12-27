import base64
import logging

SAMPLE_RATE = 24000
CHUNK_BYTES = 960

PACE_MAP = {"slow": 0.85, "normal": 1.0, "fast": 1.25}
PITCH_PRESETS = {"deep": -0.15, "normal": 0.0, "bright": 0.15}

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


def resolve_pace(value):
    if isinstance(value, str):
        key = value.strip().lower()
        if key in PACE_MAP:
            return PACE_MAP[key]
    try:
        num = float(value)
    except (TypeError, ValueError):
        return 1.0
    if num < 0.5:
        return 0.5
    if num > 2.0:
        return 2.0
    return num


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
