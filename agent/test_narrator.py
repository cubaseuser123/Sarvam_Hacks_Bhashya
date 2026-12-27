"""Playback checks with the Sarvam voice faked: python -m agent.test_narrator"""

import asyncio
import os
import tempfile

tmp = tempfile.mkdtemp()
os.environ.update(BHASHYA_DB_PATH=tmp + "/test.db", BHASHYA_UPLOAD_DIR=tmp + "/uploads")

from pipecat.processors.aggregators.llm_context import LLMContext

import agent.blocks
import agent.narrator
from agent.audio import VoiceUnavailable
from backend import db, seed
from backend.services.adapter import SqliteAdapter

voice_down = False


async def fake_tts(client, text, **kwargs):
    if voice_down:
        raise VoiceUnavailable()
    return b"\x00" * 9600  # 0.2 s


agent.narrator.synthesize_pcm = agent.blocks.synthesize_pcm = fake_tts


def make():
    narrator = agent.narrator.BookNarrator(SqliteAdapter(), "x", LLMContext(), cache_dir=tempfile.mkdtemp())
    narrator.sent = []

    async def push_frame(frame, direction=None):
        if isinstance(getattr(frame, "message", None), dict):
            narrator.sent.append(frame.message)

    narrator.push_frame = push_frame
    return narrator


def sent(narrator, kind, key, since=0):
    return [m[key] for m in narrator.sent[since:] if m["type"] == kind]


async def open_block(narrator, block_id, book_id="demo_doet"):
    await narrator._handle_client_message(
        {"type": "jump_to_block", "book_id": book_id, "chapter_idx": 2, "block_id": block_id}
    )


async def control(narrator, action):
    await narrator._handle_client_message({"type": "control", "action": action})


async def resumes_where_paused():
    n = make()
    await open_block(n, "doet_ch2_b001")
    await asyncio.sleep(0.75)
    await control(n, "pause")
    paused_on, mark = sent(n, "active_block", "block_id")[-1], len(n.sent)
    await control(n, "play")
    await asyncio.sleep(0.1)
    assert sent(n, "active_block", "block_id", mark)[0] == paused_on
    await n.stop_all()


async def stops_a_walkthrough(action):
    n = make()
    await open_block(n, "doet_ch2_b006")
    await asyncio.sleep(0.05)
    await n._handle_client_message({"type": "diagram_action", "action": "walkthrough"})
    await asyncio.sleep(0.45)
    mark = len(n.sent)
    await control(n, action)
    await asyncio.sleep(1.2)
    assert sent(n, "highlight_region", "region_id", mark) == [], action
    await n.stop_all()


async def waits_when_the_voice_is_down():
    global voice_down
    voice_down = True
    n = make()
    await open_block(n, "doet_ch2_b001")
    await asyncio.sleep(0.6)
    assert sent(n, "active_block", "block_id") == ["doet_ch2_b001"]
    assert sent(n, "error_notice", "code") == ["transport_error"]
    assert n.state == "IDLE" and n.current_idx == 0
    voice_down = False
    await control(n, "play")
    await asyncio.sleep(0.5)
    assert len(sent(n, "active_block", "block_id")) > 2
    await n.stop_all()


async def keeps_the_asked_for_book():
    for client_first in (True, False):
        n = make()
        calls = [open_block(n, "ml_ch2_b001", "demo_ml"), n.start_default()]
        await asyncio.gather(*(calls if client_first else reversed(calls)))
        await asyncio.sleep(0.1)
        assert n.book_id == "demo_ml", client_first
        await n.stop_all()


async def main():
    db.init_db()
    seed.seed_default_database()
    await resumes_where_paused()
    await stops_a_walkthrough("pause")
    await stops_a_walkthrough("interrupt")
    await waits_when_the_voice_is_down()
    await keeps_the_asked_for_book()
    print("narrator checks passed")


if __name__ == "__main__":
    asyncio.run(main())
