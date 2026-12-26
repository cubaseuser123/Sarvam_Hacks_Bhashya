from pathlib import Path

from fastapi import APIRouter, BackgroundTasks
from fastapi.responses import HTMLResponse
from pipecat.transports.smallwebrtc.request_handler import (
    SmallWebRTCPatchRequest,
    SmallWebRTCRequest,
    SmallWebRTCRequestHandler,
)

from agent.bot import run_bot

router = APIRouter(tags=["voice"])
webrtc_handler = SmallWebRTCRequestHandler()


@router.get("/voice-test", response_class=HTMLResponse)
async def voice_test():
    return Path(__file__).with_name("test_client.html").read_text(encoding="utf-8")


@router.post("/api/offer")
async def offer(request: SmallWebRTCRequest, background_tasks: BackgroundTasks):
    async def on_connection(connection):
        background_tasks.add_task(run_bot, connection)

    return await webrtc_handler.handle_web_request(request, on_connection)


@router.patch("/api/offer")
async def offer_patch(request: SmallWebRTCPatchRequest):
    await webrtc_handler.handle_patch_request(request)
    return {"status": "ok"}


@router.on_event("shutdown")
async def on_shutdown():
    # why: backend/main.py has no lifespan hook yet, so clean up WebRTC peers here
    await webrtc_handler.close()
