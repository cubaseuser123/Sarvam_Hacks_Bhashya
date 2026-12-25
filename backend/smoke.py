"""End-to-end smoke check against a throw-away SQLite DB.

Run from the repo root:
    python backend/smoke.py
It never touches data/bhashya.db or data/uploads/.
"""
from __future__ import annotations

import asyncio
import concurrent.futures
import os
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

TMP = Path(tempfile.mkdtemp(prefix="bhashya_smoke_"))
os.environ["BHASHYA_DB_PATH"] = str(TMP / "smoke.db")
os.environ["BHASHYA_UPLOAD_DIR"] = str(TMP / "uploads")
os.environ["BHASHYA_SEED_DEMO"] = "true"
os.environ["BHASHYA_STUB_PREP_DELAY"] = "0"

import logging  # noqa: E402

logging.getLogger("httpx").setLevel(logging.WARNING)

from fastapi.testclient import TestClient  # noqa: E402

from backend.main import app  # noqa: E402
from backend.services.adapter import SqliteAdapter  # noqa: E402

DB_PATH = TMP / "smoke.db"
UPLOAD_DIR = TMP / "uploads"
PASSED = 0


def section(title: str) -> None:
    print(f"\n[{title}]")


def check(condition: bool, label: str, detail: object = "") -> None:
    global PASSED
    if not condition:
        raise AssertionError(f"FAIL: {label} {detail}")
    PASSED += 1
    print(f"  ok  {label}")


async def call(coro):
    """Await an adapter method; the contract says it must never raise."""
    return await coro


def main() -> int:
    adapter = SqliteAdapter(DB_PATH)
    with TestClient(app) as c:
        # ------------------------------------------------------------ health/seed
        section("health, seeded library, continue reading")
        check(c.get("/api/health").json() == {"status": "ok"}, "GET /api/health")
        books = c.get("/api/books").json()
        ids = {b["book_id"] for b in books["items"]}
        check(
            {"demo_doet", "demo_ml", "demo_atomic"} <= ids and books["total"] == len(books["items"]),
            "GET /api/books lists 3 seeded demo books",
            ids,
        )
        doe = next(b for b in books["items"] if b["book_id"] == "demo_doet")
        check(doe["title"] == "The Design of Everyday Things" and doe["status"] == "ready", "DOET card is ready")
        cont = c.get("/api/books/continue").json()
        check(cont["total"] >= 1 and all(0 < b["progress_pct"] < 100 for b in cont["items"]), "continue has in-progress books")
        first = cont["items"][0]
        check(first["book_id"] == "demo_doet" and first["chapter_title"] == "The Psychology of Everyday Actions",
              "continue card carries chapter_title + progress", first)
        check(c.get("/api/books?search=design").json()["total"] == 1, "search filter")
        check([b["book_id"] for b in c.get("/api/books?source_type=web").json()["items"]] == ["demo_atomic"], "source_type filter")
        check(c.get("/api/books?sort=title").json()["items"][0]["title"].startswith("Atomic"), "title sort")
        demo_list = c.get("/api/books/demo-books").json()
        check(demo_list["total"] == 3 and all(d["in_library"] for d in demo_list["items"]), "GET /api/books/demo-books")
        status_msgs = c.get("/api/voice/status").json()
        check(status_msgs["adapter"] == "sqlite" and "mounted" in status_msgs, "GET /api/voice/status", status_msgs)

        # ---------------------------------------------------------------- reader
        section("demo reader payload")
        chs = c.get("/api/books/demo_doet/chapters").json()
        check(
            [ch["chapter_idx"] for ch in chs] == [1, 2, 3] and chs[0]["has_outline"] is False and chs[1]["has_outline"] is True,
            "GET chapters",
            chs,
        )
        payload = c.get("/api/books/demo_doet/chapters/2/blocks").json()
        check(payload["book"] == {"book_id": "demo_doet", "title": "The Design of Everyday Things", "language": "en-IN"}, "blocks book meta")
        check(payload["chapter"]["title"] == "The Psychology of Everyday Actions", "blocks chapter meta")
        check(payload["last_block_id"] == "doet_ch2_b004" and isinstance(payload["outline"], list), "last_block_id + outline")
        check([b["order_idx"] for b in payload["blocks"]] == list(range(1, len(payload["blocks"]) + 1)), "blocks ordered by order_idx")
        diagram = next(b for b in payload["blocks"] if b["type"] == "diagram")
        check(
            diagram["diagram_spec"]["status"] == "ready"
            and len(diagram["diagram_spec"]["zoom1_steps"]) == 5
            and diagram["diagram_spec"]["zoom1_steps"][0]["bbox"] == [0.36, 0.05, 0.28, 0.13]
            and diagram["asset_url"] == "/assets/demo/doet_ch2_fig1.png",
            "diagram has DiagramSpec with zoom1_steps + bbox",
        )
        code_block = next(b for b in payload["blocks"] if b["type"] == "code")
        check("def door_action" in code_block["code_spec"]["raw_code"] and code_block["code_spec"]["purpose_explanation"], "code block has CodeSpec")
        check(set(payload["blocks"][0]) == {"block_id", "chapter_idx", "order_idx", "type", "raw_text", "language", "asset_url", "diagram_spec", "code_spec", "block_status"}, "BookBlock field set")
        check(c.get("/assets/demo/doet_ch2_fig1.png").status_code == 200, "diagram asset served")
        one = c.get("/api/blocks/doet_ch2_b006").json()
        check(one["book_id"] == "demo_doet" and one["diagram_spec"]["zoom1_steps"], "GET /api/blocks/{id}")
        counts = c.get("/api/books/demo_doet/chapters/2/counts").json()
        check(counts == {"read": 3, "skipped": 0, "unresolved": 0, "total": 10, "current_block_id": "doet_ch2_b004"}, "chapter counts DOET ch2", counts)
        ml_counts = c.get("/api/books/demo_ml/chapters/3/counts").json()
        check((ml_counts["read"], ml_counts["skipped"], ml_counts["unresolved"], ml_counts["total"]) == (3, 1, 1, 6), "chapter counts ML ch3", ml_counts)
        progress = c.put("/api/books/demo_doet/progress", json={"chapter_idx": 2, "block_id": "doet_ch2_b007"}).json()
        check(progress["last_block_id"] == "doet_ch2_b007" and progress["progress_pct"] > doe["progress_pct"], "PUT progress moves cursor", progress)
        c.put("/api/books/demo_doet/progress", json={"chapter_idx": 2, "block_id": "doet_ch2_b004"})
        check(c.get("/api/books/demo_doet/chapters/2/blocks").json()["last_block_id"] == "doet_ch2_b004", "cursor restored")

        # -------------------------------------------------------------- ingestion
        section("upload + URL import (stub ingestion)")
        dummy_pdf = b"%PDF-1.4\n% bhashya smoke test\n%%EOF\n"
        bad = c.post("/api/books/upload", files={"file": ("notes.txt", b"hello", "text/plain")})
        check(bad.status_code == 422, "non PDF/EPUB upload rejected", bad.status_code)
        empty = c.post("/api/books/upload", files={"file": ("empty.pdf", b"", "application/pdf")})
        check(empty.status_code == 422, "empty upload rejected", empty.status_code)
        up = c.post(
            "/api/books/upload",
            files={"file": ("Smoke Upload.pdf", dummy_pdf, "application/pdf")},
            data={"title": "Smoke Test Book", "author": "Tester", "language": "en-IN"},
        )
        check(up.status_code == 202, "POST /api/books/upload -> 202", up.status_code)
        uploaded = up.json()
        upload_id = uploaded["book_id"]
        check(uploaded["status"] == "preparing" and uploaded["source_type"] == "pdf", "upload response is a preparing book", uploaded)
        st = c.get(f"/api/books/{upload_id}/status").json()
        check(st["status"] == "ready" and st["completeness"] == "complete", "stub finishes -> ready", st)
        check(any(p.name.startswith(upload_id) for p in UPLOAD_DIR.iterdir()), "uploaded file stored under upload dir")
        up_chapters = c.get(f"/api/books/{upload_id}/chapters").json()
        up_payload = c.get(f"/api/books/{upload_id}/chapters/1/blocks").json()
        up_blocks = up_payload["blocks"]
        check(len(up_chapters) == 2 and any(b["type"] == "diagram" for b in up_blocks) and any(b["type"] == "code" for b in up_blocks), "stub chapters have diagram + code blocks")
        check(c.get(f"/api/books/{upload_id}").json()["chapter_count"] == 2, "chapter_count updated")
        check([b["order_idx"] for b in up_blocks] == list(range(1, len(up_blocks) + 1)), "stub blocks ordered")

        check(c.post("/api/books/from-url", json={"url": "ftp://example.com/x"}).status_code == 422, "non-http URL rejected")
        url_res = c.post("/api/books/from-url", json={"url": "https://example.com/a-clean-article"}).json()
        check(c.get(f"/api/books/{url_res['book_id']}/status").json()["status"] == "ready", "URL import becomes ready")
        pay = c.post("/api/books/from-url", json={"url": "https://example.com/premium/paywall-preview"}).json()
        pay_status = c.get(f"/api/books/{pay['book_id']}/status").json()
        pay_mem = c.get(f"/api/books/{pay['book_id']}/memory").json()
        check(pay_status["completeness"] == "paywall" and any(u["kind"] == "paywall" for u in pay_mem["unresolved"]), "paywalled URL -> completeness paywall + unresolved item", pay_status)

        # ------------------------------------------------------------ preferences
        section("preferences: book overrides always, reset restores always")
        c.delete(f"/api/books/{upload_id}/preferences/mode?scope=always")
        r1 = c.put(f"/api/books/{upload_id}/preferences", json={"key": "mode", "value": "busy", "scope": "always"}).json()
        check((r1["before"], r1["after"], r1["effective"]) == (None, "busy", "busy"), "always mode=busy", r1)
        r2 = c.put(f"/api/books/{upload_id}/preferences", json={"key": "mode", "value": "normal", "scope": "book"}).json()
        check((r2["before"], r2["after"], r2["effective"]) == (None, "normal", "normal"), "book mode=normal overrides always", r2)
        eff = c.get(f"/api/books/{upload_id}/preferences").json()
        check(eff["effective"]["mode"] == "normal" and eff["book"] == {"mode": "normal"} and eff["always"]["mode"] == "busy", "GET preferences merge", eff)
        r3 = c.delete(f"/api/books/{upload_id}/preferences/mode?scope=book").json()
        check(r3["removed"] is True and r3["effective"] == "busy", "delete book-scope -> effective returns busy", r3)
        check(c.get(f"/api/books/{upload_id}/preferences").json()["effective"]["mode"] == "busy", "effective after reset")
        tl = c.get(f"/api/books/{upload_id}/timeline?limit=50").json()
        mode_labels = [e["label"] for e in tl["items"] if e["event_type"] == "mode_changed"]
        check("Mode changed · Normal → Busy" in mode_labels and "Mode changed · Busy → Normal" in mode_labels, "timeline has mode change labels", mode_labels)
        c.put(f"/api/books/{upload_id}/preferences", json={"key": "pace", "value": "fast", "scope": "book"})
        r4 = c.put(f"/api/books/{upload_id}/preferences", json={"key": "pace", "value": "slow", "scope": "always"}).json()
        check(r4["effective"] == "fast", "book pace still overrides always pace", r4)
        check(c.delete(f"/api/books/{upload_id}/preferences/pace?scope=book").json()["effective"] == "slow", "removing book pace reveals always slow")
        check(c.put(f"/api/books/{upload_id}/preferences", json={"key": "mode", "value": "turbo", "scope": "book"}).status_code == 422, "bad mode value -> 422")
        check(c.put(f"/api/books/{upload_id}/preferences", json={"key": "diagram_depth", "value": "zoom9", "scope": "book"}).status_code == 422, "bad diagram_depth -> 422")
        check(c.put(f"/api/books/{upload_id}/preferences", json={"key": "explanation_language", "value": "not a tag", "scope": "book"}).status_code == 422, "bad language tag -> 422")
        check(c.put(f"/api/books/{upload_id}/preferences", json={"key": "theme", "value": "dark", "scope": "book"}).status_code == 422, "unknown key -> 422")
        check(c.put(f"/api/books/{upload_id}/preferences", json={"key": "mode", "value": "busy", "scope": "book", "extra": 1}).status_code == 422, "unknown field -> 422")
        zoom = c.put(f"/api/books/{upload_id}/preferences", json={"key": "diagram_depth", "value": "zoom1", "scope": "book"}).json()
        check(zoom["effective"] == "zoom1" and zoom["before"] is None, "diagram_depth zoom1", zoom)

        # -------------------------------------------------------------- adapter
        section("SqliteAdapter: all 8 methods")
        rest_blocks = c.get(f"/api/books/{upload_id}/chapters/1/blocks").json()["blocks"]
        target = next(b for b in rest_blocks if b["type"] == "prose_sentence")
        code_target = next(b for b in rest_blocks if b["type"] == "code")

        res = asyncio.run(call(adapter.get_chapter_blocks(upload_id, 1)))
        check(res["ok"] and res["blocks"] == rest_blocks and res["book"]["book_id"] == upload_id, "get_chapter_blocks matches REST payload")

        saved = asyncio.run(call(adapter.save_memory_anchor(upload_id, target["block_id"], "saved", "Smoke reason: remember this line.")))
        anchor_id = saved["anchor_id"]
        check(saved["ok"] and anchor_id, "save_memory_anchor", saved)
        event = asyncio.run(call(adapter.log_action_event(upload_id, target["block_id"], "save_passage", "'Smoke test passage…'", "ok")))
        check(event["ok"] and event["label"] == "Saved a passage · 'Smoke test passage…'", "log_action_event composes label", event)
        qa = asyncio.run(call(adapter.log_qa(upload_id, target["block_id"], "What is this book about?", "It is a smoke-test fixture.", "book", "en-IN")))
        check(qa["ok"] and qa["qa_id"], "log_qa", qa)

        cursor = asyncio.run(call(adapter.update_session_cursor(upload_id, 1, target["block_id"], "unavailable")))
        check(cursor["ok"] and cursor["unresolved_item_id"], "update_session_cursor(unavailable) creates unresolved item", cursor)
        mem = c.get(f"/api/books/{upload_id}/memory").json()
        saved_item = next(s for s in mem["saved"] if s["anchor_id"] == anchor_id)
        check(
            saved_item["block_type"] == "prose_sentence"
            and saved_item["text"] == target["raw_text"]
            and saved_item["spoken_reason"] == "Smoke reason: remember this line."
            and saved_item["mastery"] == "untested"
            and saved_item["source_label"] == "From Smoke Test Book",
            "memory saved item",
            saved_item,
        )
        check(
            any(u["block_id"] == target["block_id"] and u["kind"] == "unreadable" and u["label"] == "Unreadable" for u in mem["unresolved"]),
            "memory shows unresolved(unreadable) item",
            mem["unresolved"],
        )
        qa_item = next(q for q in mem["qa_history"] if q["qa_id"] == qa["qa_id"])
        check(qa_item["source_label"] == "From Book" and qa_item["source"] == "book", "memory Q&A item", qa_item)
        check(mem["counts"] == {"ready_to_review": 1, "saved": 1, "qa": 1, "unresolved": 1}, "memory counts", mem["counts"])
        check(c.get("/api/books/demo_doet/memory").json()["counts"]["saved"] == 4, "seeded DOET has 4 anchors")

        cursor = asyncio.run(call(adapter.update_session_cursor(upload_id, 1, target["block_id"], "skipped")))
        mem = c.get(f"/api/books/{upload_id}/memory").json()
        check(cursor["ok"] and mem["unresolved"][0]["kind"] == "skipped" and mem["unresolved"][0]["label"] == "Skipped", "skipped status turns item into skipped", mem["unresolved"])
        cursor = asyncio.run(call(adapter.update_session_cursor(upload_id, 1, target["block_id"], "read")))
        check(cursor["ok"] and cursor["unresolved_item_id"] is None and c.get(f"/api/books/{upload_id}/memory").json()["unresolved"] == [], "read status resolves unresolved item")
        cursor = asyncio.run(call(adapter.update_session_cursor(upload_id, 1, code_target["block_id"], "explained")))
        check(cursor["ok"] and c.get(f"/api/blocks/{code_target['block_id']}").json()["block_status"] == "explained", "explained status stored")
        check(c.get(f"/api/books/{upload_id}").json()["last_block_id"] == code_target["block_id"], "cursor updated on book")

        updated = asyncio.run(call(adapter.update_anchor_mastery(anchor_id, "shaky")))
        check(updated["ok"], "update_anchor_mastery", updated)
        prefs_adapter = asyncio.run(call(adapter.get_preferences(upload_id)))
        check(prefs_adapter["ok"] and prefs_adapter["preferences"]["diagram_depth"] == "zoom1", "adapter.get_preferences", prefs_adapter)
        pref_set = asyncio.run(call(adapter.set_preference(upload_id, "explanation_language", "hi-IN", "book")))
        check(pref_set["ok"] and (pref_set["before"], pref_set["after"], pref_set["effective"]) == (None, "hi-IN", "hi-IN"), "adapter.set_preference", pref_set)

        section("SqliteAdapter: failures return ok=False and never raise")
        failures = {
            "get_chapter_blocks missing book": asyncio.run(call(adapter.get_chapter_blocks("missing", 1))),
            "save_memory_anchor missing block": asyncio.run(call(adapter.save_memory_anchor(upload_id, "missing"))),
            "save_memory_anchor bad kind": asyncio.run(call(adapter.save_memory_anchor(upload_id, target["block_id"], "bogus"))),
            "update_anchor_mastery missing anchor": asyncio.run(call(adapter.update_anchor_mastery("missing", "solid"))),
            "update_anchor_mastery accepts only graded values": asyncio.run(call(adapter.update_anchor_mastery(anchor_id, "untested"))),
            "log_qa missing book": asyncio.run(call(adapter.log_qa("missing", None, "q", "a", "book", "en-IN"))),
            "log_qa blank question": asyncio.run(call(adapter.log_qa(upload_id, target["block_id"], "  ", "a", "book", "en-IN"))),
            "get_preferences missing book": asyncio.run(call(adapter.get_preferences("missing"))),
            "set_preference missing book": asyncio.run(call(adapter.set_preference("missing", "mode", "busy", "book"))),
            "set_preference bad value": asyncio.run(call(adapter.set_preference(upload_id, "mode", "turbo", "book"))),
            "set_preference bad scope": asyncio.run(call(adapter.set_preference(upload_id, "mode", "busy", "global"))),
            "log_action_event missing book": asyncio.run(call(adapter.log_action_event("missing", None, "save_passage", None, "ok"))),
            "log_action_event bad type": asyncio.run(call(adapter.log_action_event(upload_id, None, "made_up", None, "ok"))),
            "log_action_event bad status": asyncio.run(call(adapter.log_action_event(upload_id, None, "save_passage", None, "maybe"))),
            "update_session_cursor missing book": asyncio.run(call(adapter.update_session_cursor("missing", 1, target["block_id"], "read"))),
            "update_session_cursor bad status": asyncio.run(call(adapter.update_session_cursor(upload_id, 1, target["block_id"], "bogus"))),
            "update_session_cursor wrong chapter": asyncio.run(call(adapter.update_session_cursor(upload_id, 2, target["block_id"], "read"))),
        }
        for label, result in failures.items():
            check(result["ok"] is False and bool(result.get("error")), f"{label} -> ok=False", result)

        # ---------------------------------------------------------------- recall
        section("recall")
        start = c.post("/api/recall/start", json={"book_id": upload_id, "scope": "saved"}).json()
        check(start["total"] == 1 and start["anchors"][0]["anchor_id"] == anchor_id, "recall/start(saved) returns shaky anchor", start)
        check(
            start["anchors"][0]["mastery"] == "shaky"
            and start["anchors"][0]["quoted_reason"] == "Smoke reason: remember this line."
            and target["raw_text"][:30] in start["anchors"][0]["prompt"],
            "recall anchor has prompt + quoted_reason",
        )
        result = c.post("/api/recall/result", json={"anchor_id": anchor_id, "mastery": "solid"}).json()
        check(result["ok"] and result["mastery"] == "solid" and result["tested_at"], "recall/result stores mastery", result)
        check(c.post("/api/recall/start", json={"book_id": upload_id, "scope": "saved"}).json()["total"] == 0, "solid anchor leaves the saved queue")
        empty = c.post("/api/recall/start", json={"book_id": upload_id, "scope": "chapter", "chapter_idx": 2}).json()
        check(empty["anchors"] == [] and empty["reason"], "empty chapter recall explains itself", empty)
        check(c.post("/api/recall/result", json={"anchor_id": anchor_id, "mastery": "untested"}).status_code == 422, "recall/result rejects untested")
        seeded = c.post("/api/recall/start", json={"book_id": "demo_doet", "scope": "saved"}).json()
        check(seeded["total"] >= 1 and all(a["mastery"] in {"untested", "shaky"} for a in seeded["anchors"]), "seeded saved recall = untested/shaky only", seeded)
        ch_recall = c.post("/api/recall/start", json={"book_id": "demo_doet", "scope": "chapter"}).json()
        check(ch_recall["total"] == 2 and ch_recall["anchors"][0]["kind"] == "qa_friction", "chapter recall prioritises qa_friction, max 2", ch_recall)

        # -------------------------------------------------------------- timeline
        section("timeline + validations + delete")
        tl = c.get(f"/api/books/{upload_id}/timeline?limit=50").json()
        labels = [e["label"] for e in tl["items"]]
        check("Saved a passage · 'Smoke test passage…'" in labels and tl["total"] >= 5, "per-book timeline feed", labels)
        check(all(tl["items"][i]["created_at"] >= tl["items"][i + 1]["created_at"] for i in range(len(tl["items"]) - 1)), "timeline newest first")
        failed = c.get("/api/books/demo_doet/timeline?status=failed").json()
        check(failed["total"] == 1 and failed["items"][0]["status"] == "failed" and failed["items"][0]["event_type"] == "tool_failed", "timeline status=failed filter", failed)
        check(c.get("/api/books/demo_doet/timeline?status=weird").status_code == 422, "bad timeline status -> 422")
        cross = c.get("/api/timeline?limit=5").json()
        check(len(cross["items"]) == 5 and cross["total"] > 5, "cross-book timeline feed")
        posted = c.post("/api/timeline", json={"book_id": upload_id, "event_type": "question_asked", "detail": "'Smoke question?'"}).json()
        check(posted["ok"] and posted["event"]["label"] == "Asked a question · 'Smoke question?'", "POST /api/timeline")
        check(c.post("/api/timeline", json={"event_type": "nope"}).status_code == 422, "bad event_type -> 422")

        check(c.get("/api/books/nope").status_code == 404, "unknown book -> 404")
        check(c.get("/api/books/demo_doet/chapters/99/blocks").status_code == 404, "unknown chapter -> 404")
        check(c.get("/api/blocks/nope").status_code == 404, "unknown block -> 404")
        check(c.post("/api/memory/anchors", json={"book_id": "nope", "block_id": target["block_id"]}).status_code == 404, "anchor on unknown book -> 404")
        check(c.post("/api/memory/anchors", json={"book_id": upload_id, "block_id": target["block_id"], "kind": "bogus"}).status_code == 422, "bad anchor kind -> 422")
        check(c.patch("/api/memory/anchors/nope/mastery", json={"mastery": "solid"}).status_code == 404, "mastery on unknown anchor -> 404")
        check(c.patch(f"/api/memory/anchors/{anchor_id}/mastery", json={"mastery": "legendary"}).status_code == 422, "bad mastery -> 422")
        check(c.delete("/api/memory/anchors/nope").status_code == 404, "delete unknown anchor -> 404")
        check(c.post("/api/books/demo/unknown-key").status_code == 404, "unknown demo_key -> 404")
        check(c.put("/api/books/nope/preferences", json={"key": "pace", "value": "slow"}).status_code == 404, "prefs on unknown book -> 404")
        check(c.get("/api/books/nope/timeline").status_code == 404, "timeline on unknown book -> 404")
        check(c.delete(f"/api/books/{upload_id}/preferences/theme").status_code == 422, "delete bad preference key -> 422")
        check(c.delete(f"/api/books/{upload_id}/preferences/mode?scope=global").status_code == 422, "delete bad scope -> 422")

        deleted = c.delete(f"/api/books/{upload_id}").json()
        check(deleted["ok"] and c.get(f"/api/books/{upload_id}").status_code == 404, "DELETE /api/books/{id}")
        check(not any(p.name.startswith(upload_id) for p in UPLOAD_DIR.iterdir()), "delete removes uploaded file")

        section("demo book remove + re-add")
        check(c.delete("/api/books/demo_atomic").status_code == 200, "delete demo_atomic")
        check(c.get("/api/books/demo_atomic/memory").status_code == 404, "deleted book memory -> 404")
        readd = c.post("/api/books/demo/atomic-habits")
        check(readd.status_code == 201 and readd.json()["book_id"] == "demo_atomic", "re-add demo -> 201", readd.status_code)
        again = c.post("/api/books/demo", json={"demo_key": "atomic-habits"})
        check(again.status_code == 200, "re-add existing demo -> 200", again.status_code)
        check(any(u["kind"] == "paywall" for u in c.get("/api/books/demo_atomic/memory").json()["unresolved"]), "re-added demo restores paywall item")

        section("concurrent writes (REST + adapter)")
        def http_worker(i: int) -> bool:
            depth = "zoom1" if i % 2 else "zoom0"
            r = c.put("/api/books/demo_ml/preferences", json={"key": "diagram_depth", "value": depth, "scope": "book"})
            t = c.get("/api/books/demo_ml/timeline?limit=5")
            return r.status_code == 200 and t.status_code == 200

        async def adapter_worker(i: int) -> bool:
            pace = "slow" if i % 2 else "fast"
            a = await adapter.set_preference("demo_ml", "pace", pace, "book")
            e = await adapter.log_action_event("demo_ml", None, "tool_failed", f"smoke concurrent {i}", "failed")
            g = await adapter.get_preferences("demo_ml")
            return bool(a.get("ok") and e.get("ok") and g.get("ok"))

        with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
            http_futs = [pool.submit(http_worker, i) for i in range(8)]
            adapter_futs = [pool.submit(asyncio.run, adapter_worker(i)) for i in range(8)]
            http_ok = [f.result() for f in http_futs]
            adapter_ok = [f.result() for f in adapter_futs]
        check(all(http_ok), "8 concurrent REST write/read pairs")
        check(all(adapter_ok), "8 concurrent adapter write/read pairs")
        merged = c.get("/api/books/demo_ml/preferences").json()["effective"]
        check(merged["pace"] in {"slow", "fast"} and merged["diagram_depth"] in {"zoom0", "zoom1"}, "merged prefs intact after concurrent writes", merged)

    print(f"\nSMOKE PASSED: {PASSED} checks (temp DB {DB_PATH})")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except AssertionError as exc:
        print(exc)
        sys.exit(1)
