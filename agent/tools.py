import asyncio
from datetime import datetime, timezone
import logging
import os
import re
import time

from exa_py import Exa
from pipecat.adapters.llm.schemas.function_schema import FunctionSchema
from pipecat.adapters.llm.schemas.tools_schema import ToolsSchema
from pipecat.frames.frames import (
    FunctionCallResultProperties,
    OutputTransportMessageFrame,
    TTSSpeakFrame,
    TTSUpdateSettingsFrame,
)
from pipecat.processors.frame_processor import FrameDirection
from pipecat.services.sarvam.tts import SarvamTTSService

from agent.audio import format_pace_label, normalize_pace_preference, resolve_pace, step_pace
from agent.blocks import find_region_label, format_code_speech
from agent.translate import language_display_name, normalize_language_tag, tts_language_code

logger = logging.getLogger(__name__)


def _get_tool_call_id(tc):
    if isinstance(tc, dict):
        return tc.get("id")
    return getattr(tc, "id", None)


def strip_dangling_tool_calls(context):
    msgs = list(context.get_messages())
    answered_ids = set()
    for msg in msgs:
        if msg.get("role") == "tool" and msg.get("tool_call_id"):
            answered_ids.add(msg.get("tool_call_id"))

    kept_call_ids = set()
    cleaned = []
    for msg in msgs:
        role = msg.get("role")
        tool_calls = msg.get("tool_calls")
        if role == "assistant" and tool_calls:
            all_answered = True
            call_ids = []
            for tc in tool_calls:
                tc_id = _get_tool_call_id(tc)
                if not tc_id or tc_id not in answered_ids:
                    all_answered = False
                    break
                call_ids.append(tc_id)
            if not all_answered:
                continue
            for tc_id in call_ids:
                kept_call_ids.add(tc_id)
            cleaned.append(msg)
        elif role == "tool":
            tc_id = msg.get("tool_call_id")
            if tc_id and tc_id in kept_call_ids:
                cleaned.append(msg)
        else:
            cleaned.append(msg)

    # why: keep LLMContext history valid after cancelling an in-flight tool call
    context.set_messages(cleaned)


def _exa_search_sync(key, query, num_results, timeout):
    client = Exa(api_key=key)
    response = client.search(
        query,
        num_results=num_results,
        contents={"text": {"max_characters": 600}},
        timeout=timeout,
    )
    items = []
    for item in getattr(response, "results", []) or []:
        text = (getattr(item, "text", None) or "").strip()
        if len(text) > 400:
            text = text[:400]
        items.append(
            {
                "title": getattr(item, "title", None) or "",
                "url": getattr(item, "url", None) or "",
                "snippet": text,
            }
        )
    return items


async def run_exa_search(query, api_key=None, num_results=3, timeout=10.0):
    key = api_key or os.getenv("EXA_API_KEY")
    if not key:
        raise RuntimeError("EXA_API_KEY is not configured")
    return await asyncio.to_thread(_exa_search_sync, key, query, num_results, timeout)


async def emit_action_event(narrator, event_id, label, status="ok"):
    await narrator.push_frame(
        OutputTransportMessageFrame(
            {
                "type": "action_event",
                "event_id": event_id or "",
                "label": label,
                "status": status,
                "timestamp": datetime.now(timezone.utc).isoformat(),
            }
        ),
        FrameDirection.DOWNSTREAM,
    )


async def fail_tool(narrator, tool_name, error_msg):
    msg = str(error_msg)
    await narrator._play_earcon("blocker_searching")
    block_id = narrator.interrupted_block_id or narrator._current_block_id()
    event_id = ""
    try:
        ev = await narrator.adapter.log_action_event(
            narrator.book_id,
            block_id,
            "tool_failed",
            detail=tool_name + ": " + msg,
            status="failed",
        )
        if isinstance(ev, dict):
            event_id = ev.get("event_id") or ""
    except Exception as exc:
        logger.warning("log_action_event tool_failed failed: %s", exc)

    await emit_action_event(narrator, event_id, tool_name + " failed: " + msg, status="failed")
    await narrator.push_frame(
        OutputTransportMessageFrame(
            {
                "type": "error_notice",
                "code": "tool_failed",
                "message": msg,
                "recoverable": True,
            }
        ),
        FrameDirection.DOWNSTREAM,
    )
    return {"ok": False, "error": msg}


def build_tools_schema():
    return ToolsSchema(
        standard_tools=[
            FunctionSchema(
                name="save_passage",
                description=(
                    "Save for the listener: the answer you just gave, or else the current book passage, "
                    "diagram, or code. Which one is worked out from what they asked."
                ),
                properties={
                    "block_id": {"type": "string", "description": "Optional block ID; defaults to active block."},
                    "spoken_reason": {"type": "string", "description": "Why the listener wants to remember this."},
                },
                required=[],
            ),
            FunctionSchema(
                name="set_preference",
                description="Update reading pace, mode, diagram depth, or explanation language.",
                properties={
                    "key": {
                        "type": "string",
                        "enum": ["pace", "mode", "diagram_depth", "explanation_language"],
                    },
                    "value": {
                        "type": "string",
                        "description": (
                            "For pace: 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, slow, normal, fast, slower, or faster. "
                            "For explanation_language: en-IN, hi-IN, hi-Latn, "
                            "mr-IN, ta-IN, te-IN, bn-IN, kn-IN, ml-IN, gu-IN, pa-IN, or od-IN."
                        ),
                    },
                    "scope": {
                        "type": "string",
                        "enum": ["book", "always"],
                        "description": "Use 'book' by default; use 'always' only if the listener asks to apply to all books.",
                    },
                },
                required=["key", "value"],
            ),
            FunctionSchema(
                name="navigate",
                description=(
                    "Move playback. pause: go quiet and listen. restart: read from start of chapter or "
                    "target_chapter. previous_passage/next_passage: move back or forward one sentence or passage. "
                    "previous_section/skip_section: move to previous or next heading section. "
                    "jump_main_section: skip front matter, contents, or intro to main content. "
                    "jump_section: jump to a named heading in section_query. jump_chapter: start another chapter."
                ),
                properties={
                    "action": {
                        "type": "string",
                        "enum": [
                            "continue",
                            "pause",
                            "restart",
                            "repeat",
                            "previous_passage",
                            "next_passage",
                            "previous_section",
                            "skip_section",
                            "jump_main_section",
                            "jump_section",
                            "jump_chapter",
                        ],
                    },
                    "target_chapter": {"type": "integer"},
                    "section_query": {
                        "type": "string",
                        "description": "Heading or topic name for jump_section.",
                    },
                },
                required=["action"],
            ),
            FunctionSchema(
                name="diagram_action",
                description="Control a diagram: start Zoom 1 walkthrough, spotlight a region, or skip.",
                properties={
                    "action": {
                        "type": "string",
                        "enum": ["walkthrough", "highlight_region", "skip"],
                    },
                    "region_id": {"type": "string"},
                },
                required=["action"],
            ),
            FunctionSchema(
                name="code_action",
                description="Control a code block: step-by-step walkthrough, read literal code, explain deeper, or skip.",
                properties={
                    "action": {
                        "type": "string",
                        "enum": ["walkthrough", "read_literal", "deeper", "skip"],
                    },
                },
                required=["action"],
            ),
            FunctionSchema(
                name="read_citation",
                description="Read a citation block from the chapter.",
                properties={
                    "block_id": {"type": "string"},
                },
                required=[],
            ),
            FunctionSchema(
                name="web_search",
                description="Search outside the book when the listener asks for external or current facts.",
                properties={
                    "query": {"type": "string"},
                },
                required=["query"],
            ),
            FunctionSchema(
                name="start_recall",
                description="Start a recall quiz session on saved or chapter anchors.",
                properties={
                    "scope": {
                        "type": "string",
                        "enum": ["chapter", "saved", "on_demand"],
                    },
                },
                required=["scope"],
            ),
            FunctionSchema(
                name="record_recall_result",
                description="Record mastery grade for a recall anchor after the listener answers.",
                properties={
                    "anchor_id": {"type": "string"},
                    "mastery": {
                        "type": "string",
                        "enum": ["solid", "shaky", "revisit"],
                    },
                },
                required=["anchor_id", "mastery"],
            ),
        ]
    )


def _find_diagram_block(narrator):
    return narrator.find_nearby_block("diagram", max_distance=2, allow_active_in_chapter=True)


def _find_code_block(narrator):
    return narrator.find_nearby_block("code", max_distance=2, allow_active_in_chapter=True)


def _find_citation_block(narrator, block_id):
    if block_id:
        for block in narrator.blocks:
            if block.get("block_id") == block_id and block.get("type") == "citation":
                return block
    if narrator.last_citation_block:
        return narrator.last_citation_block
    nearest = None
    best_dist = None
    for idx in range(len(narrator.blocks)):
        block = narrator.blocks[idx]
        if block.get("type") == "citation":
            dist = abs(idx - narrator.current_idx)
            if best_dist is None or dist < best_dist:
                best_dist = dist
                nearest = block
    return nearest


def _find_region_bbox(spec, region_id):
    for region in spec.get("regions") or []:
        if region.get("region_id") == region_id and region.get("bbox") is not None:
            return region.get("bbox")
    for step in spec.get("zoom1_steps") or []:
        if step.get("region_id") == region_id and step.get("bbox") is not None:
            return step.get("bbox")
    return None


def _advance_past_block(narrator, block):
    block_id = block.get("block_id")
    if block_id:
        idx = narrator._find_block_index(block_id)
        if idx + 1 < len(narrator.blocks):
            narrator.current_idx = idx + 1
            narrator.interrupted_block_id = narrator.blocks[narrator.current_idx].get("block_id")
        else:
            narrator.current_idx = len(narrator.blocks)
            narrator.interrupted_block_id = None


def answer_to_save(narrator):
    """The companion's last answer when that is what was asked to be saved, else ""."""
    asked = narrator.last_user_question.lower()
    if not narrator.qa_history:
        return ""
    names_answer = re.search(r"\b(explain\w*|explanation|response|answer|you said)\b", asked)
    names_book = re.search(r"\b(passage|line|sentence|paragraph|para|quote)\b", asked)
    fresh = time.monotonic() - narrator.answered_at < 30
    if names_answer or (fresh and not names_book):
        return narrator.qa_history[-1][1]
    return ""


def card_text(answer):
    """A spoken answer as it should sit on a Memory card: no markdown, no closing offer."""
    plain = " ".join(re.sub(r"[*#`]+", "", answer).split())
    return re.sub(r"\s*(Would you like|Do you want|Shall)\b[^.!?]*\?$", "", plain)


def register_voice_tools(llm, narrator):
    async def handle_save_passage(params):
        args = params.arguments or {}
        block_id = args.get("block_id") or narrator.interrupted_block_id or narrator._current_block_id()
        if not block_id:
            err = await fail_tool(narrator, "save_passage", "No active block to save")
            await params.result_callback(err)
            return

        reason_raw = args.get("spoken_reason")
        spoken_reason = str(reason_raw).strip() if reason_raw is not None else ""
        if not spoken_reason:
            spoken_reason = None

        res = await narrator.adapter.save_memory_anchor(
            narrator.book_id,
            block_id,
            "saved",
            spoken_reason,
        )
        if not res.get("ok"):
            err = await fail_tool(narrator, "save_passage", res.get("error") or "Failed to save passage")
            await params.result_callback(err)
            return

        ev = await narrator.adapter.log_action_event(
            narrator.book_id,
            block_id,
            "save_passage",
            detail=spoken_reason,
            status="ok",
        )
        await narrator._play_earcon("listening_saved")
        answer = card_text(answer_to_save(narrator))
        narrator.saved_this_turn = True
        await narrator.send_memory(
            "saved", answer or narrator.block_words(block_id), spoken_reason or "You asked to save this."
        )
        ev_id = ev.get("event_id") if isinstance(ev, dict) else ""
        ev_label = ev.get("label") if isinstance(ev, dict) else "Saved a passage"
        await emit_action_event(narrator, ev_id, ev_label or "Saved a passage", status="ok")
        await params.result_callback(
            {
                "ok": True,
                "anchor_id": res.get("anchor_id"),
                "block_id": block_id,
                "saved": "your last answer" if answer else "the book passage",
            }
        )

    async def handle_set_preference(params):
        args = params.arguments or {}
        key = str(args.get("key") or "")
        value = str(args.get("value") or "")
        scope = str(args.get("scope") or "book")
        if key == "pace":
            low_val = value.strip().lower()
            if low_val in ("faster", "speed_up", "speed up", "increase", "up"):
                _, value = step_pace(narrator.pace, 1)
            elif low_val in ("slower", "slow_down", "slow down", "decrease", "reduce", "lower", "down"):
                _, value = step_pace(narrator.pace, -1)
            else:
                norm_pace = normalize_pace_preference(value)
                if norm_pace is None:
                    err = await fail_tool(narrator, "set_preference", "Unsupported pace: " + value)
                    await params.result_callback(err)
                    return
                value = norm_pace[1]
        elif key == "explanation_language":
            canonical = normalize_language_tag(value)
            if canonical is None:
                err = await fail_tool(narrator, "set_preference", "Unsupported language: " + value)
                await params.result_callback(err)
                return
            value = canonical

        res = await narrator.adapter.set_preference(narrator.book_id, key, value, scope)
        if not res.get("ok"):
            err = await fail_tool(narrator, "set_preference", res.get("error") or "Failed to set preference")
            await params.result_callback(err)
            return

        effective = res.get("effective", value)
        if scope == "always" and effective != value:
            # why: a previous book-level override (e.g. hi-IN) would silently mask an 'always' change on this book
            book_res = await narrator.adapter.set_preference(narrator.book_id, key, value, "book")
            if book_res.get("ok"):
                effective = book_res.get("effective", value)
        narrator.prefs[key] = effective
        if key == "pace":
            narrator.pace = resolve_pace(effective)
            narrator._cancel_task(narrator._prefetch_task)
            narrator._prefetch_task = None
            await narrator.push_frame(
                TTSUpdateSettingsFrame(delta=SarvamTTSService.Settings(pace=narrator.pace)),
                FrameDirection.DOWNSTREAM,
            )
        elif key == "mode":
            narrator.mode = effective
        elif key == "diagram_depth":
            narrator.diagram_depth = effective
        elif key == "explanation_language":
            narrator.reading_language = effective
            narrator._advance_after_turn = False
            narrator._cancel_task(narrator._prefetch_task)
            narrator._prefetch_task = None
            await narrator.push_frame(
                TTSUpdateSettingsFrame(
                    delta=SarvamTTSService.Settings(language=tts_language_code(effective))
                ),
                FrameDirection.DOWNSTREAM,
            )

        await narrator._play_earcon("listening_saved")
        if key == "pace":
            event_label = "Pace: " + format_pace_label(narrator.pace)
        elif key == "explanation_language":
            event_label = "Language: " + language_display_name(effective)
        else:
            event_label = "Preference updated: " + key + "=" + str(effective)
        await emit_action_event(
            narrator,
            "",
            event_label,
            status="ok",
        )
        result_payload = {"ok": True, "key": key, "value": value, "scope": scope, "effective": effective}
        if key == "explanation_language":
            result_payload["language_name"] = language_display_name(effective)
            result_payload["note"] = (
                "Narration will continue in this language automatically; "
                "do not read or translate upcoming book text yourself."
            )
            if narrator.state == "CONVERSING":
                narrator._choice_block = None
                await narrator._resume_from_interrupted(play_exit_earcon=False)
                await params.result_callback(
                    result_payload,
                    properties=FunctionCallResultProperties(run_llm=False),
                )
                return
        await params.result_callback(result_payload)

    async def handle_navigate(params):
        args = params.arguments or {}
        action = args.get("action")
        no_llm = FunctionCallResultProperties(run_llm=False)

        if action == "continue":
            await narrator._resume_from_interrupted(play_exit_earcon=True)
            await params.result_callback({"ok": True, "action": "continue"}, properties=no_llm)
            return

        if action == "pause":
            await narrator._apply_transport_command("interrupt")
            await params.result_callback({"ok": True, "action": "pause"}, properties=no_llm)
            return

        if action == "repeat":
            await narrator.repeat_current(from_tool=True)
            await params.result_callback({"ok": True, "action": "repeat"}, properties=no_llm)
            return

        if action == "previous_passage":
            await narrator.step_passage(-1, from_tool=True)
            await params.result_callback({"ok": True, "action": "previous_passage"}, properties=no_llm)
            return

        if action == "next_passage":
            await narrator.step_passage(1, from_tool=True)
            await params.result_callback({"ok": True, "action": "next_passage"}, properties=no_llm)
            return

        if action == "previous_section":
            await narrator.previous_section(from_tool=True)
            await params.result_callback({"ok": True, "action": "previous_section"}, properties=no_llm)
            return

        if action == "skip_section":
            await narrator.skip_section()
            await params.result_callback({"ok": True, "action": "skip_section"}, properties=no_llm)
            return

        if action == "jump_main_section":
            res = await narrator.jump_to_main_section(from_tool=True)
            if not res.get("ok"):
                err = await fail_tool(narrator, "navigate", res.get("error") or "No main section found")
                await params.result_callback(err)
                return
            await params.result_callback(res, properties=no_llm)
            return

        if action == "jump_section":
            query = str(args.get("section_query") or "").strip()
            if not query:
                err = await fail_tool(narrator, "navigate", "section_query is required")
                await params.result_callback(err)
                return
            res = await narrator.jump_to_section(query, from_tool=True)
            if not res.get("ok"):
                await params.result_callback(res)
                return
            await params.result_callback(res, properties=no_llm)
            return

        if action in ("jump_chapter", "restart"):
            raw_target = args.get("target_chapter")
            if raw_target is None and action == "restart":
                raw_target = narrator.chapter_idx
            if raw_target is None:
                err = await fail_tool(narrator, "navigate", "target_chapter is required")
                await params.result_callback(err)
                return
            try:
                target_chapter = int(raw_target)
            except (TypeError, ValueError):
                err = await fail_tool(narrator, "navigate", "Invalid target_chapter")
                await params.result_callback(err)
                return

            res = await narrator.jump_to_chapter(target_chapter)
            if not res.get("ok"):
                err = await fail_tool(narrator, "navigate", res.get("error") or "Chapter not found")
                await params.result_callback(err)
                return
            await params.result_callback(
                {"ok": True, "action": action, "chapter_idx": target_chapter},
                properties=no_llm,
            )
            return

        err = await fail_tool(narrator, "navigate", "Unknown navigate action: " + str(action))
        await params.result_callback(err)

    async def handle_diagram_action(params):
        args = params.arguments or {}
        action = args.get("action")
        block = _find_diagram_block(narrator)
        if not block:
            err = await fail_tool(narrator, "diagram_action", "No active diagram")
            await params.result_callback(err)
            return

        no_llm = FunctionCallResultProperties(run_llm=False)
        if action == "walkthrough":
            narrator._cancel_task(narrator._block_task)
            narrator._block_task = asyncio.create_task(narrator._run_walkthrough(block))
            await params.result_callback({"ok": True, "action": "walkthrough"}, properties=no_llm)
            return

        if action == "highlight_region":
            region_id = str(args.get("region_id") or "").strip()
            if not region_id:
                err = await fail_tool(narrator, "diagram_action", "region_id is required")
                await params.result_callback(err)
                return
            spec = block.get("diagram_spec") or {}
            label = find_region_label(spec, region_id)
            bbox = _find_region_bbox(spec, region_id)
            await narrator.push_frame(
                OutputTransportMessageFrame(
                    {
                        "type": "highlight_region",
                        "block_id": block["block_id"],
                        "region_id": region_id,
                        "label": label,
                        "bbox": bbox,
                    }
                ),
                FrameDirection.DOWNSTREAM,
            )
            await params.result_callback({"ok": True, "region_id": region_id, "label": label})
            return

        if action == "skip":
            await narrator.adapter.update_session_cursor(
                narrator.book_id,
                narrator.chapter_idx,
                block["block_id"],
                "skipped",
            )
            _advance_past_block(narrator, block)
            await narrator._play_earcon("exit_ai")
            if narrator.current_idx < len(narrator.blocks):
                narrator._start_prose_loop()
            else:
                await narrator._set_state("IDLE")
            await params.result_callback({"ok": True, "action": "skip"}, properties=no_llm)
            return

        err = await fail_tool(narrator, "diagram_action", "Unknown diagram action: " + str(action))
        await params.result_callback(err)

    async def handle_code_action(params):
        args = params.arguments or {}
        action = args.get("action")
        block = _find_code_block(narrator)
        if not block:
            err = await fail_tool(narrator, "code_action", "No active code block")
            await params.result_callback(err)
            return

        no_llm = FunctionCallResultProperties(run_llm=False)
        if action == "walkthrough":
            narrator._cancel_task(narrator._block_task)
            narrator._block_task = asyncio.create_task(narrator._run_code_walkthrough(block))
            await params.result_callback({"ok": True, "action": "walkthrough"}, properties=no_llm)
            return

        if action == "read_literal":
            narrator._cancel_task(narrator._block_task)
            narrator._block_task = asyncio.create_task(
                narrator._speak_code_literal_and_advance(block)
            )
            await params.result_callback({"ok": True, "action": "read_literal"}, properties=no_llm)
            return

        if action == "deeper":
            await params.result_callback({"ok": True, "code_spec": block.get("code_spec") or {}})
            return

        if action == "skip":
            await narrator.adapter.update_session_cursor(
                narrator.book_id,
                narrator.chapter_idx,
                block["block_id"],
                "skipped",
            )
            _advance_past_block(narrator, block)
            await narrator._play_earcon("exit_ai")
            if narrator.current_idx < len(narrator.blocks):
                narrator._start_prose_loop()
            else:
                await narrator._set_state("IDLE")
            await params.result_callback({"ok": True, "action": "skip"}, properties=no_llm)
            return

        err = await fail_tool(narrator, "code_action", "Unknown code action: " + str(action))
        await params.result_callback(err)

    async def handle_read_citation(params):
        args = params.arguments or {}
        block = _find_citation_block(narrator, args.get("block_id"))
        if not block:
            err = await fail_tool(narrator, "read_citation", "No citation block found")
            await params.result_callback(err)
            return

        narrator._cancel_task(narrator._block_task)
        narrator._block_task = asyncio.create_task(
            narrator._speak_once_and_resume(
                block,
                "citation",
                block.get("raw_text") or "",
            )
        )
        await params.result_callback(
            {"ok": True, "block_id": block["block_id"]},
            properties=FunctionCallResultProperties(run_llm=False),
        )

    async def _web_progress_nudge():
        try:
            await asyncio.sleep(3.0)
            await narrator.push_frame(
                TTSSpeakFrame("Still checking...", append_to_context=False),
                FrameDirection.DOWNSTREAM,
            )
        except asyncio.CancelledError:
            return

    async def handle_web_search(params):
        args = params.arguments or {}
        query = str(args.get("query") or "").strip()
        if not query:
            err = await fail_tool(narrator, "web_search", "Search query is empty")
            await params.result_callback(err)
            return

        await narrator._play_earcon("blocker_searching")
        await narrator.push_frame(
            OutputTransportMessageFrame(
                {
                    "type": "voice_state",
                    "state": "checking_web",
                    "followup_ms": int(narrator.followup_seconds * 1000),
                }
            ),
            FrameDirection.DOWNSTREAM,
        )
        await narrator.push_frame(
            TTSSpeakFrame("Checking outside the book...", append_to_context=False),
            FrameDirection.DOWNSTREAM,
        )

        narrator._web_cancelled = False
        narrator._cancel_task(narrator._web_task)
        narrator._web_task = asyncio.create_task(run_exa_search(query, timeout=10.0))
        nudge_task = asyncio.create_task(_web_progress_nudge())

        try:
            results = await asyncio.wait_for(narrator._web_task, timeout=10.0)
        except asyncio.CancelledError:
            await params.result_callback(
                {"ok": False, "cancelled": True},
                properties=FunctionCallResultProperties(run_llm=False),
            )
            strip_dangling_tool_calls(narrator.context)
            await narrator.push_frame(
                TTSSpeakFrame("Cancelled, continuing.", append_to_context=False),
                FrameDirection.DOWNSTREAM,
            )
            await narrator._resume_from_interrupted(play_exit_earcon=False)
            return
        except Exception as exc:
            err = await fail_tool(narrator, "web_search", str(exc) or "Web search timed out")
            await params.result_callback(err)
            return
        finally:
            if not nudge_task.done():
                nudge_task.cancel()
            narrator._web_task = None

        narrator.last_qa_source = "web_search"
        await narrator._set_state("CONVERSING")
        await params.result_callback(
            {"ok": True, "source": "web_search", "query": query, "results": results}
        )

    async def handle_start_recall(params):
        args = params.arguments or {}
        scope = str(args.get("scope") or "on_demand")
        res = await narrator.prepare_recall(scope, moment="on_demand")
        if not res.get("ok"):
            err = await fail_tool(narrator, "start_recall", res.get("error") or "Failed to start recall")
            await params.result_callback(err)
            return
        await params.result_callback(
            {"ok": True, "anchors": res.get("anchors") or [], "reason": res.get("reason")}
        )

    async def handle_record_recall_result(params):
        args = params.arguments or {}
        anchor_id = str(args.get("anchor_id") or "").strip()
        mastery = str(args.get("mastery") or "").strip()
        if not anchor_id or not mastery:
            err = await fail_tool(narrator, "record_recall_result", "anchor_id and mastery are required")
            await params.result_callback(err)
            return

        res = await narrator.record_recall_grade(anchor_id, mastery)
        if not res.get("ok"):
            err = await fail_tool(
                narrator,
                "record_recall_result",
                res.get("error") or "Failed to record recall result",
            )
            await params.result_callback(err)
            return

        await narrator._play_earcon("listening_saved")
        await emit_action_event(
            narrator,
            "",
            "Recall graded: " + mastery,
            status="ok",
        )
        await params.result_callback(res)

    llm.register_function("save_passage", handle_save_passage)
    llm.register_function("set_preference", handle_set_preference)
    llm.register_function("navigate", handle_navigate)
    llm.register_function("diagram_action", handle_diagram_action)
    llm.register_function("code_action", handle_code_action)
    llm.register_function("read_citation", handle_read_citation)
    llm.register_function("web_search", handle_web_search)
    llm.register_function("start_recall", handle_start_recall)
    llm.register_function("record_recall_result", handle_record_recall_result)
