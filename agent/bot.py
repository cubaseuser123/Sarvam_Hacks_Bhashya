import logging
import os

from dotenv import load_dotenv
from pipecat.pipeline.pipeline import Pipeline
from pipecat.pipeline.runner import PipelineRunner
from pipecat.pipeline.task import PipelineParams, PipelineTask
from pipecat.processors.aggregators.llm_context import LLMContext
from pipecat.processors.aggregators.llm_response_universal import LLMContextAggregatorPair
from pipecat.services.sarvam.llm import SarvamLLMService
from pipecat.services.sarvam.stt import SarvamRealtimeSTTService
from pipecat.services.sarvam.tts import SarvamTTSService
from pipecat.transports.base_transport import TransportParams
from pipecat.transports.smallwebrtc.transport import SmallWebRTCTransport

from agent import get_adapter
from agent.audio import (
    DEFAULT_VOICE_PACK,
    TTS_TEMPERATURE,
    ensure_tech_pronunciation_dict,
    prepare_tech_speech,
    resolve_voices,
)
from agent.narrator import BookNarrator, SYSTEM_PROMPT
from agent.tools import build_tools_schema, register_voice_tools

load_dotenv()
logger = logging.getLogger(__name__)

VOICE_B_SPEAKER = resolve_voices(DEFAULT_VOICE_PACK)[1]


async def normalize_tts_text(text, text_type):
    return prepare_tech_speech(text)


async def run_bot(webrtc_connection):
    api_key = os.getenv("SARVAM_API_KEY")
    if not api_key:
        logger.error("SARVAM_API_KEY missing; cannot start voice pipeline")
        return

    transport = SmallWebRTCTransport(
        webrtc_connection=webrtc_connection,
        params=TransportParams(audio_in_enabled=True, audio_out_enabled=True),
    )
    stt = SarvamRealtimeSTTService(
        api_key=api_key,
        endpointing="vad",
        should_interrupt=True,
        settings=SarvamRealtimeSTTService.Settings(
            model="saaras:v4",
            language=None,
            stream_type="fast",
        ),
    )
    llm = SarvamLLMService(
        api_key=api_key,
        settings=SarvamLLMService.Settings(
            model="sarvam-105b-conversations",
            system_instruction=SYSTEM_PROMPT,
        ),
    )
    context = LLMContext(tools=build_tools_schema())
    context_aggregator = LLMContextAggregatorPair(context)
    narrator = BookNarrator(adapter=get_adapter(), api_key=api_key, context=context)
    register_voice_tools(llm, narrator)

    dict_id = await ensure_tech_pronunciation_dict(narrator._client)
    tts_settings = SarvamTTSService.Settings(
        model="bulbul:v4-flash",
        voice=VOICE_B_SPEAKER,
        temperature=TTS_TEMPERATURE,
    )
    if dict_id:
        tts_settings = SarvamTTSService.Settings(
            model="bulbul:v4-flash",
            voice=VOICE_B_SPEAKER,
            temperature=TTS_TEMPERATURE,
            dict_id=dict_id,
        )
    tts = SarvamTTSService(
        api_key=api_key,
        settings=tts_settings,
        text_transforms=[("*", normalize_tts_text)],
    )

    pipeline = Pipeline(
        [
            transport.input(),
            stt,
            narrator,
            context_aggregator.user(),
            llm,
            tts,
            transport.output(),
            context_aggregator.assistant(),
        ]
    )
    # why: disable RTVI so custom Bhashya data-channel JSON reaches BookNarrator untouched
    task = PipelineTask(
        pipeline,
        params=PipelineParams(allow_interruptions=True),
        enable_rtvi=False,
    )

    @transport.event_handler("on_client_connected")
    async def on_client_connected(transport_obj, client):
        if narrator.adapter is not None:
            await narrator.start_default()

    @transport.event_handler("on_client_disconnected")
    async def on_client_disconnected(transport_obj, client):
        await narrator.stop_all()
        await task.cancel()

    try:
        # why: handle_sigint=False lets FastAPI/Uvicorn own Ctrl-C signal handling
        await PipelineRunner(handle_sigint=False).run(task)
    except Exception as exc:
        logger.exception("Voice pipeline failed: %s", exc)
