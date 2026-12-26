import base64
import logging

VOICE_A_SPEAKER = "shubh_en_narration_gentle"
SAMPLE_RATE = 24000
CHUNK_BYTES = 960

logger = logging.getLogger(__name__)


async def synthesize_pcm(client, text, language="en-IN", speaker=VOICE_A_SPEAKER, pace=1.0):
    if not text or not text.strip():
        return b""
    try:
        res = await client.text_to_speech.convert(
            text=text,
            target_language_code=language,
            speaker=speaker,
            model="bulbul:v4-flash",
            pace=pace,
            speech_sample_rate=SAMPLE_RATE,
            output_audio_codec="linear16",
        )
    except Exception as exc:
        logger.warning("TTS synthesis failed: %s", exc)
        return b""

    if not res or not getattr(res, "audios", None):
        return b""
    return base64.b64decode(res.audios[0])


def chunk_pcm(pcm):
    chunks = []
    for i in range(0, len(pcm), CHUNK_BYTES):
        chunks.append(pcm[i : i + CHUNK_BYTES])
    return chunks
