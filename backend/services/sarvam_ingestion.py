import asyncio
import base64
from html.parser import HTMLParser
import json
import logging
import os
from pathlib import Path
import re
import zipfile
import xml.etree.ElementTree as ET

import httpx
from sarvamai import AsyncSarvamAI

from backend import db
from backend.db import new_id
from backend.models import BookStatus, CodeSpec, Completeness, DiagramSpec, SourceType
from backend.services import books as books_service
from backend.services.ingestion import IngestionService, _looks_like_paywall, build_paywall_fixture

logger = logging.getLogger(__name__)

UPLOAD_ASSETS_DIR = Path(__file__).resolve().parents[1] / "assets" / "uploads"

SUPPORTED_VISION_LANGS = {
    "hi-IN",
    "en-IN",
    "bn-IN",
    "gu-IN",
    "kn-IN",
    "ml-IN",
    "mr-IN",
    "or-IN",
    "pa-IN",
    "ta-IN",
    "te-IN",
    "ur-IN",
    "as-IN",
    "bodo-IN",
    "doi-IN",
    "ks-IN",
    "kok-IN",
    "mai-IN",
    "mni-IN",
    "ne-IN",
    "sa-IN",
    "sat-IN",
    "sd-IN",
}

_ABBREVS = ("dr.", "mr.", "mrs.", "ms.", "prof.", "fig.", "eq.", "e.g.", "i.e.", "vs.", "etc.")
_FURNITURE_TAGS = {"page_number", "footer", "running_header"}
_HEADING_TAGS = {"title", "header", "section_header", "headline", "chapter_title"}
_DIAGRAM_TAGS = {"image", "figure", "chart", "diagram", "picture"}
_CITATION_TAGS = {"footnote", "reference", "citation", "bibliography"}
_VALID_DIAGRAM_TYPES = {"pipeline", "layered_arch", "chart", "cycle", "matrix", "other"}

_WEB_PAYWALL_PHRASES = (
    "subscribe to continue reading",
    "members-only story",
    "create a free account to read",
    "already a subscriber? sign in",
)


def _vision_language(lang):
    code = str(lang or "").strip()
    if code in SUPPORTED_VISION_LANGS:
        return code
    return "en-IN"


def _ends_with_abbreviation(text):
    lowered = text.rstrip().lower()
    for abbr in _ABBREVS:
        if lowered.endswith(abbr):
            return True
    return False


def split_sentences(text):
    cleaned = re.sub(r"\s+", " ", (text or "")).strip()
    if not cleaned:
        return []

    sentences = []
    start = 0
    length = len(cleaned)
    i = 0
    while i < length:
        ch = cleaned[i]
        is_sep = ch in (".", "!", "?", "।")
        at_end = i == length - 1
        next_is_space = (i + 1 < length) and cleaned[i + 1].isspace()
        if is_sep and (at_end or next_is_space):
            # why: avoid splitting decimals like 3.14 or abbreviations like Fig. / Dr.
            is_decimal = ch == "." and i > 0 and cleaned[i - 1].isdigit() and (i + 1 < length and cleaned[i + 1].isdigit())
            candidate = cleaned[start : i + 1].strip()
            if not is_decimal and not (ch == "." and _ends_with_abbreviation(candidate)):
                if candidate:
                    sentences.append(candidate)
                start = i + 1
                while start < length and cleaned[start].isspace():
                    start += 1
                i = start
                continue
        i += 1

    tail = cleaned[start:].strip()
    if tail:
        sentences.append(tail)
    return sentences


def extract_md_images(md_text, book_id, assets_dir=UPLOAD_ASSETS_DIR):
    pattern = re.compile(r"!\[[^\]]*\]\(data:image/([a-zA-Z0-9+.-]+);base64,([A-Za-z0-9+/=\s]+)\)")
    matches = pattern.findall(md_text or "")
    if not matches:
        return []

    target_dir = Path(assets_dir) / book_id
    target_dir.mkdir(parents=True, exist_ok=True)
    urls = []
    idx = 1
    for fmt, b64_data in matches:
        ext = fmt.lower().replace("jpeg", "jpg").split("+")[0]
        if ext not in ("png", "jpg", "webp", "gif"):
            ext = "png"
        try:
            raw_bytes = base64.b64decode(re.sub(r"\s+", "", b64_data))
        except Exception:
            continue
        filename = "fig_" + str(idx) + "." + ext
        (target_dir / filename).write_bytes(raw_bytes)
        urls.append("/assets/uploads/" + book_id + "/" + filename)
        idx += 1
    return urls


def _split_fenced_code_items(text):
    pattern = re.compile(r"```([a-zA-Z0-9_+-]*)\n(.*?)```", re.DOTALL)
    items = []
    pos = 0
    for match in pattern.finditer(text or ""):
        before = (text[pos : match.start()] or "").strip()
        if before:
            items.append({"kind": "paragraph", "text": before})
        code_body = (match.group(2) or "").strip()
        if code_body:
            items.append({"kind": "code", "text": code_body, "language": match.group(1) or "text"})
        pos = match.end()
    after = ((text or "")[pos:] or "").strip()
    if after:
        items.append({"kind": "paragraph", "text": after})
    return items


def _parse_markdown_fallback(md_text, image_urls):
    cleaned = re.sub(r"!\[[^\]]*\]\(data:image/[^)]+\)", "[DIAGRAM_IMAGE]", md_text or "")
    lines = cleaned.splitlines()
    items = []
    img_idx = 0
    in_code = False
    code_lang = "text"
    code_lines = []
    para_lines = []

    def flush_para():
        if para_lines:
            joined = " ".join(para_lines).strip()
            if joined:
                items.append({"kind": "paragraph", "text": joined})
            para_lines.clear()

    for line in lines:
        stripped = line.strip()
        if stripped.startswith("```"):
            flush_para()
            if not in_code:
                in_code = True
                code_lang = stripped[3:].strip() or "text"
                code_lines = []
            else:
                in_code = False
                code_text = "\n".join(code_lines).strip()
                if code_text:
                    items.append({"kind": "code", "text": code_text, "language": code_lang})
                code_lines = []
            continue

        if in_code:
            code_lines.append(line)
            continue

        if "[DIAGRAM_IMAGE]" in stripped:
            flush_para()
            asset_url = image_urls[img_idx] if img_idx < len(image_urls) else None
            img_idx += 1
            items.append({"kind": "diagram", "vision_text": stripped.replace("[DIAGRAM_IMAGE]", "").strip(), "asset_url": asset_url, "confidence": 1.0})
            continue

        if stripped.startswith("#"):
            flush_para()
            heading_text = stripped.lstrip("#").strip()
            if heading_text:
                items.append({"kind": "heading", "text": heading_text})
            continue

        if not stripped:
            flush_para()
        else:
            para_lines.append(stripped)

    flush_para()
    return items


def parse_vision_zip(zip_path, book_id, assets_dir=UPLOAD_ASSETS_DIR):
    items = []
    pages_failed = 0
    page_count = 0

    with zipfile.ZipFile(zip_path, "r") as zf:
        names = zf.namelist()
        if "manifest.json" in names:
            try:
                manifest = json.loads(zf.read("manifest.json").decode("utf-8"))
                pages_failed = int(manifest.get("pages_failed") or 0)
                page_count = int(manifest.get("page_count") or 0)
            except Exception:
                pages_failed = 0

        image_urls = []
        md_texts = []
        for name in sorted(names):
            if name.lower().endswith(".md"):
                md_text = zf.read(name).decode("utf-8", errors="replace")
                md_texts.append(md_text)
                extracted = extract_md_images(md_text, book_id, assets_dir=assets_dir)
                for u in extracted:
                    image_urls.append(u)

        page_entries = []
        for name in names:
            norm = name.replace("\\", "/")
            if "/metadata/page_" in norm or norm.startswith("metadata/page_"):
                if norm.endswith(".json"):
                    try:
                        page_data = json.loads(zf.read(name).decode("utf-8"))
                        page_num = int(page_data.get("page_num") or 0)
                        page_entries.append((page_num, norm, page_data))
                    except Exception:
                        continue

        page_entries.sort(key=lambda entry: (entry[0], entry[1]))
        img_cursor = 0

        if page_entries:
            for _, _, page_data in page_entries:
                blocks = list(page_data.get("blocks") or [])
                blocks.sort(key=lambda b: int(b.get("reading_order") or 0))
                for block in blocks:
                    tag = str(block.get("layout_tag") or "").strip().lower()
                    text = (block.get("text") or "").strip()
                    conf = float(block.get("confidence") if block.get("confidence") is not None else 1.0)
                    if tag in _FURNITURE_TAGS:
                        continue
                    if tag in _HEADING_TAGS:
                        if text:
                            items.append({"kind": "heading", "text": text})
                    elif tag in _DIAGRAM_TAGS:
                        asset_url = image_urls[img_cursor] if img_cursor < len(image_urls) else None
                        img_cursor += 1
                        items.append(
                            {
                                "kind": "diagram",
                                "vision_text": text,
                                "asset_url": asset_url,
                                "confidence": conf,
                            }
                        )
                    elif tag == "code":
                        if text:
                            items.append({"kind": "code", "text": text, "language": "text"})
                    elif tag == "table":
                        if text:
                            items.append({"kind": "table", "text": text})
                    elif tag in _CITATION_TAGS:
                        if text:
                            items.append({"kind": "citation", "text": text})
                    else:
                        if text:
                            if (
                                len(text) <= 100
                                and "\n" not in text
                                and not text.endswith((".", "!", "?", "।"))
                                and _is_chapter_heading(text)
                            ):
                                items.append({"kind": "heading", "text": text})
                            else:
                                for split_item in _split_fenced_code_items(text):
                                    items.append(split_item)
        else:
            for md_text in md_texts:
                for parsed_item in _parse_markdown_fallback(md_text, image_urls):
                    items.append(parsed_item)

    return {
        "items": items,
        "pages_failed": pages_failed,
        "page_count": page_count,
    }


def _strip_code_fences(raw_text):
    cleaned = (raw_text or "").strip()
    if cleaned.startswith("```"):
        lines = cleaned.splitlines()
        if lines and lines[0].startswith("```"):
            lines = lines[1:]
        if lines and lines[-1].strip() == "```":
            lines = lines[:-1]
        cleaned = "\n".join(lines).strip()
    return cleaned


def normalize_diagram_spec(raw, fallback_text="", low_confidence=False):
    data = raw if isinstance(raw, dict) else {}
    unreadable_notes = data.get("unreadable_notes")
    if isinstance(unreadable_notes, str):
        unreadable_notes = unreadable_notes.strip() or None
    else:
        unreadable_notes = None

    status = str(data.get("status") or "ready").strip().lower()
    if low_confidence or status == "unavailable":
        status = "unavailable"
        if not unreadable_notes:
            unreadable_notes = "Key diagram labels are too blurry or incomplete to explain reliably."
    else:
        status = "ready"

    dtype = str(data.get("diagram_type") or "other").strip().lower()
    if dtype not in _VALID_DIAGRAM_TYPES:
        dtype = "other"

    zoom0_text = str(data.get("zoom0_text") or "").strip()
    if not zoom0_text:
        fallback_sents = split_sentences(fallback_text)
        if fallback_sents:
            zoom0_text = " ".join(fallback_sents[:2])
        else:
            zoom0_text = "Diagram extracted from the document."

    raw_regions = data.get("regions") or []
    regions = []
    for idx in range(len(raw_regions)):
        reg = raw_regions[idx]
        if not isinstance(reg, dict):
            continue
        rid = str(reg.get("region_id") or ("r" + str(idx + 1))).strip() or ("r" + str(idx + 1))
        label = str(reg.get("label") or rid).strip() or rid
        regions.append({"region_id": rid, "label": label, "bbox": None})

    raw_steps = data.get("zoom1_steps") or []
    zoom1_steps = []
    for idx in range(len(raw_steps)):
        st = raw_steps[idx]
        if not isinstance(st, dict):
            continue
        text = str(st.get("text") or "").strip()
        if not text:
            continue
        step_id = str(st.get("step_id") or ("s" + str(idx + 1))).strip() or ("s" + str(idx + 1))
        region_id = str(st.get("region_id") or ("r" + str(idx + 1))).strip() or ("r" + str(idx + 1))
        zoom1_steps.append(
            {
                "step_id": step_id,
                "text": text,
                "region_id": region_id,
                "bbox": None,
            }
        )

    if status == "ready" and not zoom1_steps and fallback_text:
        sents = split_sentences(fallback_text)
        for idx in range(min(4, len(sents))):
            rid = "r" + str(idx + 1)
            zoom1_steps.append(
                {
                    "step_id": "s" + str(idx + 1),
                    "text": sents[idx],
                    "region_id": rid,
                    "bbox": None,
                }
            )
            regions.append({"region_id": rid, "label": "Step " + str(idx + 1), "bbox": None})

    spec_dict = {
        "status": status,
        "diagram_type": dtype,
        "zoom0_text": zoom0_text,
        "zoom1_steps": zoom1_steps,
        "regions": regions,
        "unreadable_notes": unreadable_notes,
    }
    return DiagramSpec.model_validate(spec_dict).model_dump(mode="json")


def normalize_code_spec(raw, raw_code, lang_hint="text"):
    data = raw if isinstance(raw, dict) else {}
    language = str(data.get("language") or lang_hint or "text").strip() or "text"
    purpose = str(data.get("purpose_explanation") or "").strip()
    if not purpose:
        purpose = "Code listing in " + language + " showing an implementation step from the book."
    code_text = str(raw_code or "").strip() or "# empty code block"
    spec_dict = {
        "language": language,
        "purpose_explanation": purpose,
        "raw_code": code_text,
    }
    return CodeSpec.model_validate(spec_dict).model_dump(mode="json")


async def build_diagram_spec(client, vision_text, confidence=1.0):
    cleaned = (vision_text or "").strip()
    if confidence < 0.35 or not cleaned:
        return normalize_diagram_spec(
            {
                "status": "unavailable",
                "unreadable_notes": "Low OCR confidence or missing figure description.",
            },
            fallback_text=cleaned,
            low_confidence=True,
        )

    prompt = (
        "Convert this technical diagram description into strict JSON matching DiagramSpec.\n"
        "Follow these 4 rules:\n"
        "1. Start with purpose in 1-2 plain sentences in zoom0_text; never mention pixel coordinates "
        "or spatial directions like top-left or box on the right.\n"
        "2. Order zoom1_steps along the causal execution or data flow from input to output.\n"
        "3. Explicitly call out side dependencies, decision branches, and feedback loops.\n"
        "4. If key labels are blurry or illegible in the description, set status to \"unavailable\" "
        "and list what cannot be read in unreadable_notes. Never guess labels.\n"
        "Return ONLY valid JSON with keys: status, diagram_type "
        "(pipeline|layered_arch|chart|cycle|matrix|other), zoom0_text, "
        "zoom1_steps ([{step_id, text, region_id}]), regions ([{region_id, label}]), unreadable_notes.\n\n"
        "Diagram description:\n"
        + cleaned[:3500]
    )
    try:
        resp = await client.chat.completions(
            model="sarvam-105b-conversations",
            max_tokens=700,
            messages=[{"role": "user", "content": prompt}],
        )
        content = resp.choices[0].message.content
        parsed = json.loads(_strip_code_fences(content))
        return normalize_diagram_spec(parsed, fallback_text=cleaned)
    except Exception as exc:
        logger.warning("build_diagram_spec LLM fallback: %s", exc)
        return normalize_diagram_spec({}, fallback_text=cleaned)


async def build_code_spec(client, raw_code, lang_hint="text"):
    cleaned = (raw_code or "").strip()
    prompt = (
        "Explain this code snippet concisely in 1-2 plain sentences (what its purpose is, key operations, "
        "and what it returns or changes). Return ONLY valid JSON with keys: language, purpose_explanation.\n\n"
        + cleaned[:2500]
    )
    try:
        resp = await client.chat.completions(
            model="sarvam-105b-conversations",
            max_tokens=250,
            messages=[{"role": "user", "content": prompt}],
        )
        content = resp.choices[0].message.content
        parsed = json.loads(_strip_code_fences(content))
        return normalize_code_spec(parsed, cleaned, lang_hint=lang_hint)
    except Exception as exc:
        logger.warning("build_code_spec LLM fallback: %s", exc)
        return normalize_code_spec({}, cleaned, lang_hint=lang_hint)


class _HtmlBlockParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.items = []
        self.text_parts = []
        self._skip_depth = 0
        self._cur_tag = None
        self._buf = []

    def handle_starttag(self, tag, attrs):
        tag_l = tag.lower()
        if tag_l in ("script", "style", "nav", "footer", "noscript"):
            self._skip_depth += 1
            return
        if self._skip_depth > 0:
            return
        if tag_l == "img":
            src = ""
            alt = ""
            for k, v in attrs:
                if k.lower() == "src" and v:
                    src = v.strip()
                elif k.lower() == "alt" and v:
                    alt = v.strip()
            if src:
                self.items.append({"kind": "diagram", "img_src": src, "vision_text": alt, "confidence": 1.0})
            return
        if tag_l in ("h1", "h2", "h3", "h4", "p", "li", "blockquote", "pre"):
            self._flush()
            self._cur_tag = tag_l
            self._buf = []

    def handle_endtag(self, tag):
        tag_l = tag.lower()
        if tag_l in ("script", "style", "nav", "footer", "noscript"):
            if self._skip_depth > 0:
                self._skip_depth -= 1
            return
        if self._skip_depth > 0:
            return
        if tag_l == self._cur_tag:
            self._flush()
            self._cur_tag = None

    def handle_data(self, data):
        if self._skip_depth > 0:
            return
        if self._cur_tag is not None:
            self._buf.append(data)

    def _flush(self):
        if self._cur_tag is None:
            return
        raw = "".join(self._buf)
        self._buf = []
        if self._cur_tag == "pre":
            code_text = raw.strip()
            if code_text:
                self.items.append({"kind": "code", "text": code_text, "language": "text"})
            return
        cleaned = re.sub(r"\s+", " ", raw).strip()
        if not cleaned:
            return
        self.text_parts.append(cleaned)
        if self._cur_tag in ("h1", "h2", "h3", "h4"):
            self.items.append({"kind": "heading", "text": cleaned})
        else:
            self.items.append({"kind": "paragraph", "text": cleaned})


def parse_epub_file(epub_path, book_id, assets_dir=UPLOAD_ASSETS_DIR):
    items = []
    with zipfile.ZipFile(epub_path, "r") as zf:
        names = zf.namelist()
        spine_paths = []
        if "META-INF/container.xml" in names:
            try:
                root = ET.fromstring(zf.read("META-INF/container.xml"))
                opf_path = ""
                for elem in root.iter():
                    if elem.tag.endswith("rootfile") and elem.attrib.get("full-path"):
                        opf_path = elem.attrib["full-path"]
                        break
                if opf_path and opf_path in names:
                    opf_dir = str(Path(opf_path).parent).replace("\\", "/")
                    if opf_dir == ".":
                        opf_dir = ""
                    opf_root = ET.fromstring(zf.read(opf_path))
                    manifest = {}
                    for elem in opf_root.iter():
                        if elem.tag.endswith("item") and elem.attrib.get("id") and elem.attrib.get("href"):
                            manifest[elem.attrib["id"]] = elem.attrib["href"]
                    for elem in opf_root.iter():
                        if elem.tag.endswith("itemref") and elem.attrib.get("idref"):
                            href = manifest.get(elem.attrib["idref"], "")
                            if href:
                                full = (opf_dir + "/" + href).lstrip("/") if opf_dir else href
                                spine_paths.append(full)
            except Exception:
                spine_paths = []

        if not spine_paths:
            for name in sorted(names):
                if name.lower().endswith((".xhtml", ".html", ".htm")):
                    spine_paths.append(name)

        img_idx = 1
        target_dir = Path(assets_dir) / book_id
        for html_path in spine_paths:
            if html_path not in names:
                continue
            html_text = zf.read(html_path).decode("utf-8", errors="replace")
            parser = _HtmlBlockParser()
            parser.feed(html_text)
            html_dir = str(Path(html_path).parent).replace("\\", "/")
            if html_dir == ".":
                html_dir = ""
            for item in parser.items:
                if item.get("kind") == "diagram" and item.get("img_src"):
                    src = item["img_src"].lstrip("/")
                    candidate = (html_dir + "/" + src).lstrip("/") if html_dir and src not in names else src
                    if candidate in names:
                        ext = Path(candidate).suffix.lstrip(".").lower() or "png"
                        target_dir.mkdir(parents=True, exist_ok=True)
                        fname = "fig_" + str(img_idx) + "." + ext
                        (target_dir / fname).write_bytes(zf.read(candidate))
                        item["asset_url"] = "/assets/uploads/" + book_id + "/" + fname
                        img_idx += 1
                    else:
                        item["asset_url"] = None
                items.append(item)

    return {"items": items, "pages_failed": 0, "page_count": len(spine_paths)}


def parse_web_html(html_text, url, title):
    parser = _HtmlBlockParser()
    parser.feed(html_text or "")
    body_lower = " ".join(parser.text_parts).lower()
    is_paywall = _looks_like_paywall(url)
    if not is_paywall:
        for phrase in _WEB_PAYWALL_PHRASES:
            if phrase in body_lower:
                is_paywall = True
                break
    return {
        "items": parser.items,
        "is_paywall": is_paywall,
        "title": title,
    }


def _is_chapter_heading(text):
    return bool(re.match(r"^(chapter|part)\s+\d+\b", (text or "").strip(), re.IGNORECASE))


async def build_chapters_from_items(client, book_title, items):
    chapters = []
    cur_idx = 1
    cur_title = book_title or "Chapter 1"
    cur_outline = []
    cur_blocks = []

    def push_current_chapter():
        if cur_blocks:
            chapters.append(
                {
                    "chapter_idx": cur_idx,
                    "title": cur_title,
                    "outline": cur_outline[:] if cur_outline else None,
                    "blocks": cur_blocks[:],
                }
            )

    for item in items:
        kind = item.get("kind")
        if kind == "heading":
            text = (item.get("text") or "").strip()
            if not text:
                continue
            if _is_chapter_heading(text) and cur_blocks:
                push_current_chapter()
                cur_idx += 1
                cur_title = text
                cur_outline = []
                cur_blocks = []
            elif len(cur_blocks) == 0:
                cur_title = text
            else:
                cur_outline.append(text)
            cur_blocks.append({"type": "heading", "raw_text": text})
            continue

        if kind == "paragraph":
            for sent in split_sentences(item.get("text") or ""):
                cur_blocks.append({"type": "prose_sentence", "raw_text": sent})
            continue

        if kind == "diagram":
            vtext = (item.get("vision_text") or "").strip()
            conf = float(item.get("confidence") if item.get("confidence") is not None else 1.0)
            if client is not None:
                spec = await build_diagram_spec(client, vtext, confidence=conf)
            else:
                spec = normalize_diagram_spec({}, fallback_text=vtext, low_confidence=conf < 0.35 or not vtext)
            caption = split_sentences(vtext)[0] if vtext else "Figure from chapter"
            cur_blocks.append(
                {
                    "type": "diagram",
                    "raw_text": caption,
                    "asset_url": item.get("asset_url"),
                    "diagram_spec": spec,
                }
            )
            continue

        if kind == "code":
            raw_code = (item.get("text") or "").strip()
            if not raw_code:
                continue
            lang_hint = item.get("language") or "text"
            if client is not None:
                spec = await build_code_spec(client, raw_code, lang_hint=lang_hint)
            else:
                spec = normalize_code_spec({}, raw_code, lang_hint=lang_hint)
            cur_blocks.append(
                {
                    "type": "code",
                    "raw_text": "Code listing (" + spec["language"] + ").",
                    "code_spec": spec,
                }
            )
            continue

        if kind in ("citation", "table"):
            text = (item.get("text") or "").strip()
            if text:
                cur_blocks.append({"type": kind, "raw_text": text})

    push_current_chapter()
    if not chapters:
        chapters.append(
            {
                "chapter_idx": 1,
                "title": book_title or "Chapter 1",
                "outline": None,
                "blocks": [
                    {
                        "type": "prose_sentence",
                        "raw_text": "No readable text blocks could be extracted from this source.",
                    }
                ],
            }
        )
    return chapters


class SarvamIngestionService(IngestionService):
    def __init__(self, *, prep_delay: float = 0.0) -> None:
        super().__init__(prep_delay=prep_delay)
        try:
            from dotenv import load_dotenv

            load_dotenv()
        except ImportError:
            pass

    def _set_prep_message(self, book_id: str, msg: str) -> None:
        with db.connection() as conn:
            conn.execute(
                "UPDATE books SET prep_message = ?, updated_at = ? WHERE book_id = ?",
                (msg, db.utc_now_iso(), book_id),
            )

    async def prepare(self, book_id: str) -> None:
        if self.prep_delay > 0:
            await asyncio.sleep(self.prep_delay)
        try:
            with db.connection() as conn:
                book = conn.execute("SELECT * FROM books WHERE book_id = ?", (book_id,)).fetchone()
            if book is None or book["status"] != BookStatus.PREPARING.value:
                return

            api_key = os.getenv("SARVAM_API_KEY")
            client = AsyncSarvamAI(api_subscription_key=api_key) if api_key else None
            source_type = book["source_type"]
            pages_failed = 0
            is_paywall = False

            if source_type == SourceType.PDF.value:
                if not api_key:
                    raise RuntimeError("SARVAM_API_KEY missing for PDF Sarvam Vision ingestion")
                self._set_prep_message(book_id, "Running Sarvam Vision on PDF...")
                job = await client.document_intelligence.create_job(
                    language=_vision_language(book["language"]),
                    output_format="md",
                )
                await job.upload_file(book["source_path"])
                await job.start()
                await job.wait_until_complete(poll_interval=2.0, timeout=180.0)
                zip_path = Path(book["source_path"]).with_suffix(".vision.zip")
                await job.download_output(str(zip_path))
                self._set_prep_message(book_id, "Building chapters and diagrams...")
                parsed = await asyncio.to_thread(parse_vision_zip, zip_path, book_id)
                pages_failed = parsed.get("pages_failed", 0)
                chapters = await build_chapters_from_items(client, book["title"], parsed["items"])
            elif source_type == SourceType.EPUB.value:
                self._set_prep_message(book_id, "Parsing EPUB chapters...")
                parsed = await asyncio.to_thread(parse_epub_file, Path(book["source_path"]), book_id)
                chapters = await build_chapters_from_items(client, book["title"], parsed["items"])
            else:
                url = book["source_url"] or ""
                if _looks_like_paywall(url):
                    is_paywall = True
                    chapters = build_paywall_fixture(book)
                else:
                    self._set_prep_message(book_id, "Fetching article text...")
                    async with httpx.AsyncClient(timeout=15.0, follow_redirects=True) as http_client:
                        resp = await http_client.get(url)
                        resp.raise_for_status()
                        parsed = parse_web_html(resp.text, url, book["title"])
                    if parsed["is_paywall"]:
                        is_paywall = True
                        chapters = build_paywall_fixture(book)
                    else:
                        chapters = await build_chapters_from_items(client, book["title"], parsed["items"])

            with db.connection() as conn:
                for chapter in chapters:
                    books_service.insert_chapter(
                        conn,
                        book_id,
                        chapter["chapter_idx"],
                        chapter["title"],
                        chapter["outline"],
                    )
                    for block in chapter["blocks"]:
                        inserted = books_service.insert_block(
                            conn,
                            book_id=book_id,
                            chapter_idx=chapter["chapter_idx"],
                            language=book["language"],
                            **block,
                        )
                        spec = block.get("diagram_spec") or {}
                        if block.get("type") == "diagram" and spec.get("status") == "unavailable":
                            conn.execute(
                                "INSERT INTO unresolved_items (item_id, book_id, chapter_idx, block_id, kind, detail, "
                                "created_at) VALUES (?, ?, ?, ?, 'unreadable', ?, ?)",
                                (
                                    new_id(),
                                    book_id,
                                    chapter["chapter_idx"],
                                    inserted["block_id"],
                                    spec.get("unreadable_notes") or "Diagram could not be read reliably.",
                                    db.utc_now_iso(),
                                ),
                            )

                if pages_failed > 0:
                    conn.execute(
                        "INSERT INTO unresolved_items (item_id, book_id, chapter_idx, block_id, kind, detail, "
                        "created_at) VALUES (?, ?, 1, NULL, 'partial', ?, ?)",
                        (
                            new_id(),
                            book_id,
                            f"{pages_failed} page(s) failed during Sarvam Vision extraction.",
                            db.utc_now_iso(),
                        ),
                    )
                if is_paywall:
                    conn.execute(
                        "INSERT INTO unresolved_items (item_id, book_id, chapter_idx, block_id, kind, detail, "
                        "created_at) VALUES (?, ?, 1, NULL, 'paywall', ?, ?)",
                        (
                            new_id(),
                            book_id,
                            "This page is behind a paywall; only the opening preview was imported.",
                            db.utc_now_iso(),
                        ),
                    )

                if is_paywall:
                    completeness = Completeness.PAYWALL
                    prep_msg = "Preview only · page is behind a paywall"
                elif pages_failed > 0:
                    completeness = Completeness.PARTIAL
                    prep_msg = f"Ready with {pages_failed} unreadable page(s)"
                else:
                    completeness = Completeness.COMPLETE
                    prep_msg = "Ready to read"

                books_service.update_book_prepared(
                    conn,
                    book_id,
                    chapter_count=len(chapters),
                    prep_message=prep_msg,
                    completeness=completeness,
                )
        except Exception as exc:  # noqa: BLE001
            logger.exception("sarvam ingestion failed for book %s", book_id)
            try:
                with db.connection() as conn:
                    books_service.mark_book_failed(conn, book_id, f"Preparation failed: {exc}")
            except Exception:  # noqa: BLE001
                logger.exception("could not mark book %s as failed", book_id)
