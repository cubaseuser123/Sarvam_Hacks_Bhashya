import asyncio
import base64
import hashlib
from html.parser import HTMLParser
import io
import json
import logging
import os
from pathlib import Path
import re
from urllib.parse import urljoin
import zipfile
import xml.etree.ElementTree as ET

import httpx
from PIL import Image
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
_HEADING_TAGS = {
    "title",
    "header",
    "section_header",
    "headline",
    "chapter_title",
    "section-title",
    "sub-header",
    "subheading",
    "chapter-title",
}
_DIAGRAM_TAGS = {
    "image",
    "figure",
    "chart",
    "diagram",
    "picture",
    "graphic",
    "drawing",
    "illustration",
    "flowchart",
    "plot",
    "graph",
}
_CAPTION_TAGS = {"image-caption", "figure-caption", "caption"}
_CITATION_TAGS = {"footnote", "reference", "citation", "bibliography"}
_VALID_DIAGRAM_TYPES = {"pipeline", "layered_arch", "chart", "cycle", "matrix", "other"}
_DIAGRAM_TYPE_ALIASES = {
    "flowchart": "pipeline",
    "workflow": "pipeline",
    "sequence": "pipeline",
    "architecture": "layered_arch",
    "system_architecture": "layered_arch",
    "network": "layered_arch",
    "graph": "chart",
    "plot": "chart",
    "bar_chart": "chart",
    "line_chart": "chart",
    "loop": "cycle",
    "table": "matrix",
}

VISION_CHAT_URL = "https://api.sarvam.ai/v2/chat/completions"
VISION_CHAT_MODELS = ("glm5.3-flash", "gemma4")

_WEB_PAYWALL_PHRASES = (
    "subscribe to continue reading",
    "members-only story",
    "create a free account to read",
    "already a subscriber? sign in",
)

_PUBLISHING_BOILERPLATE_PHRASES = (
    "all rights reserved",
    "library of congress",
    "no part of this publication",
    "no part of this book",
    "permission in writing from the publisher",
    "printed in the",
    "published by ",
    "isbn",
    "issn",
    "cataloging-in-publication",
    "typeset in ",
)
_BOILERPLATE_SHORT_TITLES = {"copyright", "copyright notice", "credits", "imprint", "title page", "half title"}
_FRONT_MATTER_CHAPTER_EXACT = {
    "contents",
    "cover",
    "praise",
    "credits",
    "copyright",
    "preface",
    "foreword",
    "prologue",
    "dedication",
    "acknowledgments",
    "acknowledgements",
    "abstract",
    "keywords",
    "errata",
    "colophon",
    "disclaimer",
    "testimonials",
}
_FRONT_MATTER_CHAPTER_SUBS = (
    "table of contents",
    "about the author",
    "about this book",
    "praise for",
    "conventions used",
    "title page",
    "half title",
    "author bio",
    "copyright",
    "preface",
    "foreword",
    "prologue",
    "dedication",
    "acknowledgment",
    "acknowledgement",
    "disclaimer",
    "colophon",
    "errata",
    "isbn",
)
_BACK_MATTER_CHAPTER_SUBS = (
    "references",
    "bibliography",
    "appendix",
    "glossary",
    "endnotes",
    "further reading",
    "index",
)
_CHAPTER_NUM_WORDS = (
    "one|two|three|four|five|six|seven|eight|nine|ten|"
    "eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty"
)
_CHAPTER_FRONT_RE = re.compile(
    r"^(foreword|preface|prologue|acknowledgments?|dedication|"
    r"table of contents|about the author|epilogue|afterword|appendix(?:\s+[a-z0-9]+)?)\b",
    re.IGNORECASE,
)

SYSTEMONE_URL = "https://api.sarvam.ai/v2/systemone"
DIAGRAM_RELEVANCE_THRESHOLD = 0.60
IMAGE_KIND_CRITERIA = {
    "diagram": "technical diagram, architecture, flowchart, chart, graph, cycle, or labeled figure worth explaining aloud",
    "unreadable_diagram": "a genuine technical diagram or chart whose text labels are too blurry or small to read",
    "logo_or_icon": "publisher logo, brand badge, bullet icon, QR code, or watermark",
    "decorative": "decorative art, stock photo, author portrait, divider, or book cover graphic",
}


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


def image_dimensions(image_bytes):
    if not image_bytes:
        return (0, 0)
    try:
        with Image.open(io.BytesIO(image_bytes)) as img:
            return img.size
    except Exception:
        return (0, 0)


def passes_image_prefilter(bbox_norm=None, image_bytes=None, duplicate_count=1):
    # why: logos/watermarks repeat across pages and divider bars have extreme aspect ratios
    if duplicate_count >= 2:
        return (False, "duplicate_across_pages")

    if isinstance(bbox_norm, (list, tuple)) and len(bbox_norm) == 4:
        w = abs(float(bbox_norm[2]) - float(bbox_norm[0]))
        h = abs(float(bbox_norm[3]) - float(bbox_norm[1]))
        if w > 0 and h > 0:
            if w * h < 0.015:
                return (False, "tiny_bbox")
            if (w / h > 12.0) or (h / w > 12.0):
                return (False, "thin_divider")

    width, height = image_dimensions(image_bytes)
    if width > 0 and height > 0:
        if width < 80 or height < 80:
            return (False, "tiny_image")
        if (width / height > 12.0) or (height / width > 12.0):
            return (False, "thin_image")

    return (True, "ok")


def prepare_vision_data_uri(image_bytes, fallback_uri=None, max_side=1600):
    if not image_bytes:
        return fallback_uri
    try:
        with Image.open(io.BytesIO(image_bytes)) as img:
            # why: composite transparent PNG/WebP diagrams onto white so black strokes do not vanish
            if img.mode in ("RGBA", "LA") or "transparency" in img.info:
                rgba = img.convert("RGBA")
                canvas = Image.new("RGB", rgba.size, "white")
                canvas.paste(rgba, mask=rgba.split()[3])
                rgb = canvas
            elif img.mode != "RGB":
                rgb = img.convert("RGB")
            else:
                rgb = img.copy()

            width, height = rgb.size
            if max(width, height) > max_side:
                scale = max_side / float(max(width, height))
                new_size = (max(1, int(round(width * scale))), max(1, int(round(height * scale))))
                rgb = rgb.resize(new_size, Image.Resampling.LANCZOS)

            buf = io.BytesIO()
            rgb.save(buf, "JPEG", quality=88)
            encoded = base64.b64encode(buf.getvalue()).decode("ascii")
            return "data:image/jpeg;base64," + encoded
    except Exception:
        return fallback_uri


def extract_md_image_records(md_text):
    pattern = re.compile(r"!\[([^\]]*)\]\(data:image/([a-zA-Z0-9+.-]+);base64,([A-Za-z0-9+/=\s]+)\)")
    source = md_text or ""
    records = []
    for match in pattern.finditer(source):
        alt = (match.group(1) or "").strip().lower()
        fmt = match.group(2)
        b64_data = match.group(3)
        raw_fmt = fmt.lower().split("+")[0]
        ext = raw_fmt.replace("jpeg", "jpg")
        if ext not in ("png", "jpg", "webp", "gif"):
            ext = "png"
        mime = "image/jpeg" if ext == "jpg" else "image/" + ext
        clean_b64 = re.sub(r"\s+", "", b64_data)
        try:
            raw_bytes = base64.b64decode(clean_b64)
        except Exception:
            continue

        tail = source[match.end() : match.end() + 450]
        next_img = tail.find("![")
        if next_img >= 0:
            tail = tail[:next_img]
        clean_tail = re.sub(r"[*_#`]+", "", tail)
        clean_tail = re.sub(r"\s+", " ", clean_tail).strip().lower()
        records.append(
            {
                "alt": alt,
                "bytes": raw_bytes,
                "ext": ext,
                "mime": mime,
                "data_uri": "data:" + mime + ";base64," + clean_b64,
                "sha256": hashlib.sha256(raw_bytes).hexdigest(),
                "following_text": clean_tail,
            }
        )
    return records


def extract_md_images(md_text, book_id, assets_dir=UPLOAD_ASSETS_DIR):
    records = extract_md_image_records(md_text)
    if not records:
        return []

    target_dir = Path(assets_dir) / book_id
    target_dir.mkdir(parents=True, exist_ok=True)
    urls = []
    idx = 1
    for rec in records:
        filename = "fig_" + str(idx) + "." + rec["ext"]
        (target_dir / filename).write_bytes(rec["bytes"])
        urls.append("/assets/uploads/" + book_id + "/" + filename)
        idx += 1
    return urls


def _save_image_record(rec, book_id, fig_idx, assets_dir=UPLOAD_ASSETS_DIR):
    target_dir = Path(assets_dir) / book_id
    target_dir.mkdir(parents=True, exist_ok=True)
    filename = "fig_" + str(fig_idx) + "." + rec["ext"]
    (target_dir / filename).write_bytes(rec["bytes"])
    return "/assets/uploads/" + book_id + "/" + filename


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


def _natural_sort_key(name):
    parts = re.split(r"(\d+)", str(name))
    key = []
    for part in parts:
        if part.isdigit():
            key.append((0, int(part)))
        else:
            key.append((1, part.lower()))
    return key


def _page_sort_key(entry):
    return (entry[0], entry[1])


def _block_order_key(block):
    return int(block.get("reading_order") or 0)


def _overlap_score(a, b):
    wa = set(re.findall(r"[a-z0-9]+", (a or "").lower()))
    wb = set(re.findall(r"[a-z0-9]+", (b or "").lower()))
    if not wa or not wb:
        return 0.0
    common = len(wa & wb)
    union = len(wa | wb)
    return common / float(union) if union else 0.0


def _pick_image_record(image_records, used_indices, cursor, block_text, block_tag):
    cleaned_block = re.sub(r"[*_#`]+", "", (block_text or ""))
    cleaned_block = re.sub(r"\s+", " ", cleaned_block).strip().lower()

    # why: match diagram JSON block against unused markdown images by text overlap first so missing/extra images never cause a 1-off shift
    if cleaned_block:
        best_idx = None
        best_score = 0.0
        order = list(range(cursor, len(image_records))) + list(range(0, min(cursor, len(image_records))))
        for idx in order:
            if idx in used_indices:
                continue
            ftext = image_records[idx].get("following_text") or ""
            if not ftext:
                continue
            if ftext.startswith(cleaned_block[:48]) or cleaned_block.startswith(ftext[:48]):
                used_indices.add(idx)
                return image_records[idx], max(cursor, idx + 1)
            score = _overlap_score(cleaned_block[:250], ftext[:250])
            if score >= 0.45 and score > best_score:
                best_score = score
                best_idx = idx
        if best_idx is not None:
            used_indices.add(best_idx)
            return image_records[best_idx], max(cursor, best_idx + 1)

    tag_l = (block_tag or "").lower()
    for idx in range(cursor, len(image_records)):
        if idx in used_indices:
            continue
        alt = image_records[idx].get("alt") or ""
        if tag_l == "chart" and "chart" in alt:
            used_indices.add(idx)
            return image_records[idx], idx + 1

    for idx in range(cursor, len(image_records)):
        if idx not in used_indices:
            used_indices.add(idx)
            return image_records[idx], idx + 1

    return None, cursor


def parse_vision_zip(zip_path, book_id, assets_dir=UPLOAD_ASSETS_DIR, save_images=True):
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

        image_records = []
        hash_counts = {}
        md_texts = []
        for name in sorted(names, key=_natural_sort_key):
            if name.lower().endswith(".md"):
                md_text = zf.read(name).decode("utf-8", errors="replace")
                md_texts.append(md_text)
                for rec in extract_md_image_records(md_text):
                    image_records.append(rec)
                    digest = rec["sha256"]
                    hash_counts[digest] = hash_counts.get(digest, 0) + 1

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

        page_entries.sort(key=_page_sort_key)
        img_cursor = 0
        used_img_indices = set()
        saved_fig_idx = 1

        if page_entries:
            for _, _, page_data in page_entries:
                blocks = list(page_data.get("blocks") or [])
                blocks.sort(key=_block_order_key)
                pending_caption = ""
                for block in blocks:
                    tag = str(block.get("layout_tag") or "").strip().lower()
                    text = (block.get("text") or "").strip()
                    conf = float(block.get("confidence") if block.get("confidence") is not None else 1.0)
                    bbox_norm = block.get("bbox_norm")
                    if tag in _FURNITURE_TAGS:
                        continue
                    if tag in _CAPTION_TAGS:
                        if text:
                            if items and items[-1].get("kind") == "diagram" and not items[-1].get("caption_hint"):
                                items[-1]["caption_hint"] = text
                            else:
                                pending_caption = text
                        continue
                    if tag in _DIAGRAM_TAGS:
                        rec, img_cursor = _pick_image_record(
                            image_records,
                            used_img_indices,
                            img_cursor,
                            text,
                            tag,
                        )
                        raw_bytes = rec["bytes"] if rec else None
                        dup_count = hash_counts.get(rec["sha256"], 1) if rec else 1
                        ok, reason = passes_image_prefilter(
                            bbox_norm=bbox_norm,
                            image_bytes=raw_bytes,
                            duplicate_count=dup_count,
                        )
                        if not ok:
                            pending_caption = ""
                            logger.info("Pre-filter skipped image (%s)", reason)
                            continue
                        asset_url = None
                        if rec and save_images and book_id:
                            asset_url = _save_image_record(rec, book_id, saved_fig_idx, assets_dir=assets_dir)
                            saved_fig_idx += 1
                        caption_hint = pending_caption
                        pending_caption = ""
                        items.append(
                            {
                                "kind": "diagram",
                                "vision_text": text,
                                "caption_hint": caption_hint,
                                "asset_url": asset_url,
                                "confidence": conf,
                                "bbox_norm": bbox_norm,
                                "image_bytes": raw_bytes,
                                "image_ext": rec["ext"] if rec else "png",
                                "image_data_uri": rec["data_uri"] if rec else None,
                            }
                        )
                        continue

                    if pending_caption:
                        items.append({"kind": "paragraph", "text": pending_caption})
                        pending_caption = ""

                    if tag in _HEADING_TAGS:
                        if text:
                            items.append({"kind": "heading", "text": text})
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
                if pending_caption:
                    items.append({"kind": "paragraph", "text": pending_caption})
        else:
            saved_urls = []
            for rec in image_records:
                ok, reason = passes_image_prefilter(
                    image_bytes=rec["bytes"],
                    duplicate_count=hash_counts.get(rec["sha256"], 1),
                )
                if not ok:
                    saved_urls.append(None)
                    continue
                url = (
                    _save_image_record(rec, book_id, saved_fig_idx, assets_dir=assets_dir)
                    if save_images and book_id
                    else None
                )
                if url:
                    saved_fig_idx += 1
                saved_urls.append((url, rec))
            md_cursor = 0
            for md_text in md_texts:
                for parsed_item in _parse_markdown_fallback(md_text, []):
                    if parsed_item.get("kind") == "diagram":
                        entry = saved_urls[md_cursor] if md_cursor < len(saved_urls) else None
                        md_cursor += 1
                        if entry is None:
                            continue
                        parsed_item["asset_url"] = entry[0]
                        parsed_item["image_bytes"] = entry[1]["bytes"]
                        parsed_item["image_ext"] = entry[1]["ext"]
                        parsed_item["image_data_uri"] = entry[1]["data_uri"]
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


def _extract_json_object(raw_text):
    cleaned = _strip_code_fences(raw_text)
    start = cleaned.find("{")
    if start < 0:
        raise ValueError("No JSON object found in model output")
    obj, _ = json.JSONDecoder().raw_decode(cleaned, start)
    if not isinstance(obj, dict):
        raise ValueError("Parsed JSON value is not an object")
    return obj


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
    dtype = _DIAGRAM_TYPE_ALIASES.get(dtype, dtype)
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
    seen_regions = set()
    for idx in range(len(raw_regions)):
        reg = raw_regions[idx]
        if not isinstance(reg, dict):
            continue
        rid = str(reg.get("region_id") or ("r" + str(idx + 1))).strip() or ("r" + str(idx + 1))
        label = str(reg.get("label") or rid).strip() or rid
        if rid not in seen_regions:
            seen_regions.add(rid)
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
        raw_sid = st.get("step_id")
        if raw_sid is None or str(raw_sid).strip() == "":
            step_id = "s" + str(idx + 1)
        elif str(raw_sid).strip().isdigit():
            step_id = "s" + str(raw_sid).strip()
        else:
            step_id = str(raw_sid).strip()
        region_id = str(st.get("region_id") or ("r" + str(idx + 1))).strip() or ("r" + str(idx + 1))
        if region_id not in seen_regions:
            seen_regions.add(region_id)
            regions.append({"region_id": region_id, "label": region_id.replace("_", " ").title(), "bbox": None})
        zoom1_steps.append(
            {
                "step_id": step_id,
                "text": text,
                "region_id": region_id,
                "bbox": None,
            }
        )

    if status == "ready" and not zoom1_steps and (fallback_text or zoom0_text):
        sents = split_sentences(fallback_text or zoom0_text)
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
            if rid not in seen_regions:
                seen_regions.add(rid)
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
    raw_steps = data.get("walkthrough_steps") or []
    walkthrough_steps = []
    if isinstance(raw_steps, list):
        for step in raw_steps:
            cleaned_step = str(step or "").strip()
            if cleaned_step:
                walkthrough_steps.append(cleaned_step)
    code_text = str(raw_code or "").strip() or "# empty code block"
    spec_dict = {
        "language": language,
        "purpose_explanation": purpose,
        "walkthrough_steps": walkthrough_steps,
        "raw_code": code_text,
    }
    return CodeSpec.model_validate(spec_dict).model_dump(mode="json")


async def build_diagram_spec(
    client,
    vision_text,
    confidence=1.0,
    api_key=None,
    image_data_uri=None,
    image_bytes=None,
    caption_hint="",
    context_hint="",
    http_client=None,
):
    cleaned = (vision_text or "").strip()
    vision_uri = prepare_vision_data_uri(image_bytes, fallback_uri=image_data_uri)

    # why: Sarvam Vision ZIPs often omit diagram descriptions or emit tables for charts, so inspect the image directly
    if api_key and vision_uri:
        hint_lines = []
        if context_hint:
            hint_lines.append("Section heading: " + str(context_hint)[:200])
        if caption_hint:
            hint_lines.append("Caption: " + str(caption_hint)[:300])
        if cleaned:
            hint_lines.append("Supplemental OCR text: " + cleaned[:1200])
        hints_block = ("\n\n" + "\n".join(hint_lines)) if hint_lines else ""

        vision_prompt = (
            "You are explaining a technical diagram in two stages to a listener who cannot see the page. "
            "Inspect the image directly and return ONLY valid JSON matching DiagramSpec.\n"
            "Rules:\n"
            "1. zoom0_text (Stage 1 Overview): Strictly 1 to 2 crisp spoken sentences giving ONLY the high-level big picture: "
            "what system or concept this diagram shows and its overall input-to-output purpose. "
            "Do NOT enumerate every box or branch here; save that detail for zoom1_steps. Never mention pixel coordinates or layout directions.\n"
            "2. zoom1_steps (Stage 2 Walkthrough): 4 to 8 natural spoken steps ordered strictly along the execution or data flow from start to end. "
            "Name every readable component label explicitly, explain what happens at each step in plain speech with no arrows or markdown, "
            "and explicitly call out side dependencies, decision branches (both outcomes), and feedback loops.\n"
            "3. regions: every labeled node or component in the diagram ([{region_id, label}]).\n"
            "4. diagram_type must be one of: pipeline, layered_arch, chart, cycle, matrix, other.\n"
            "5. Set status to \"ready\" whenever the main components and flow are readable from the image. "
            "ONLY set status to \"unavailable\" if the image itself is genuinely too blurry or corrupted to read labels; never guess illegible labels.\n"
            "Return ONLY a JSON object with keys: status, diagram_type, zoom0_text, "
            "zoom1_steps ([{step_id, text, region_id}]), regions ([{region_id, label}]), unreadable_notes."
            + hints_block
        )
        headers = {"api-subscription-key": api_key}
        owns_client = http_client is None or http_client.is_closed
        active_client = httpx.AsyncClient(timeout=45.0) if owns_client else http_client
        try:
            for model in VISION_CHAT_MODELS:
                try:
                    resp = await active_client.post(
                        VISION_CHAT_URL,
                        headers=headers,
                        json={
                            "model": model,
                            "max_tokens": 1800,
                            "messages": [
                                {
                                    "role": "user",
                                    "content": [
                                        {"type": "text", "text": vision_prompt},
                                        {"type": "image_url", "image_url": {"url": vision_uri}},
                                    ],
                                }
                            ],
                        },
                        timeout=45.0,
                    )
                    if resp.status_code != 200:
                        logger.warning("Vision chat %s HTTP %s: %s", model, resp.status_code, resp.text[:200])
                        continue
                    content = resp.json()["choices"][0]["message"].get("content") or ""
                    parsed = _extract_json_object(content)
                    return normalize_diagram_spec(parsed, fallback_text=cleaned or caption_hint)
                except Exception as exc:
                    logger.warning("Vision chat %s diagram parse failed: %s", model, exc)
        finally:
            if owns_client and not active_client.is_closed:
                await active_client.aclose()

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
        "Convert this technical diagram description into strict JSON matching DiagramSpec for two-stage audio explanation.\n"
        "Follow these 4 rules:\n"
        "1. zoom0_text (Stage 1 Overview): Strictly 1 to 2 plain spoken sentences giving ONLY the high-level purpose and end-to-end idea; "
        "save step-by-step details for zoom1_steps and never mention pixel coordinates or layout directions.\n"
        "2. zoom1_steps (Stage 2 Walkthrough): 4 to 8 natural spoken steps ordered strictly along the causal execution or data flow from input to output.\n"
        "3. Explicitly name component labels, side dependencies, decision branches (both outcomes), and feedback loops in plain speech with no arrows or markdown.\n"
        "4. Set status to \"ready\" unless the description explicitly states key labels are illegible; "
        "never guess unreadable labels.\n"
        "Return ONLY valid JSON with keys: status, diagram_type "
        "(pipeline|layered_arch|chart|cycle|matrix|other), zoom0_text, "
        "zoom1_steps ([{step_id, text, region_id}]), regions ([{region_id, label}]), unreadable_notes.\n\n"
        "Diagram description:\n"
        + cleaned[:3500]
    )
    try:
        resp = await client.chat.completions(
            model="sarvam-105b-conversations",
            max_tokens=1500,
            messages=[{"role": "user", "content": prompt}],
        )
        content = resp.choices[0].message.content
        parsed = _extract_json_object(content)
        return normalize_diagram_spec(parsed, fallback_text=cleaned)
    except Exception as exc:
        logger.warning("build_diagram_spec LLM fallback: %s", exc)
        return normalize_diagram_spec({}, fallback_text=cleaned)


async def build_code_spec(client, raw_code, lang_hint="text"):
    cleaned = (raw_code or "").strip()
    prompt = (
        "You are explaining a code snippet in two stages to a listener without a screen. "
        "Return ONLY valid JSON with keys: language, purpose_explanation, walkthrough_steps.\n"
        "Rules:\n"
        "1. purpose_explanation (Stage 1 Overview): 2 plain spoken sentences stating what the code accomplishes, "
        "what inputs it takes, and what it returns or updates. Never use raw code syntax or markdown.\n"
        "2. walkthrough_steps (Stage 2 Walkthrough): JSON list of 3 to 6 concise plain-English spoken steps "
        "tracing the code logic in execution order (setup or checks, loops and branches, edge cases, return or side effect), "
        "written for listening aloud without code symbols.\n\n"
        + cleaned[:2500]
    )
    try:
        resp = await client.chat.completions(
            model="sarvam-105b-conversations",
            max_tokens=900,
            messages=[{"role": "user", "content": prompt}],
        )
        content = resp.choices[0].message.content
        parsed = _extract_json_object(content)
        return normalize_code_spec(parsed, cleaned, lang_hint=lang_hint)
    except Exception as exc:
        logger.warning("build_code_spec LLM fallback: %s", exc)
        return normalize_code_spec({}, cleaned, lang_hint=lang_hint)


def _extract_code_lang_from_attrs(attrs):
    for k, v in attrs:
        kl = k.lower()
        val = (v or "").strip()
        if not val:
            continue
        if kl == "data-lang":
            return val.lower()
        if kl == "class":
            for part in val.split():
                pl = part.lower()
                if pl.startswith("language-"):
                    return pl[9:] or "text"
                if pl.startswith("lang-"):
                    return pl[5:] or "text"
    return ""


class _HtmlBlockParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.items = []
        self.text_parts = []
        self._skip_depth = 0
        self._cur_tag = None
        self._buf = []
        self._in_pre = False
        self._code_lang = "text"

    def handle_starttag(self, tag, attrs):
        tag_l = tag.lower()
        if tag_l in ("script", "style", "nav", "footer", "noscript", "aside"):
            self._skip_depth += 1
            return
        if self._skip_depth > 0:
            return
        if tag_l == "img":
            self._flush()
            self._cur_tag = None
            src = ""
            alt = ""
            for k, v in attrs:
                kl = k.lower()
                if kl == "src" and v:
                    src = v.strip()
                elif kl == "data-src" and v and not src:
                    src = v.strip()
                elif kl == "alt" and v:
                    alt = v.strip()
            if src:
                self.items.append({"kind": "diagram", "img_src": src, "vision_text": alt, "confidence": 1.0})
            return
        if tag_l == "code" and self._in_pre:
            lang = _extract_code_lang_from_attrs(attrs)
            if lang:
                self._code_lang = lang
            return
        if tag_l in ("h1", "h2", "h3", "h4", "p", "li", "blockquote", "pre", "figcaption"):
            self._flush()
            self._cur_tag = tag_l
            self._buf = []
            if tag_l == "pre":
                self._in_pre = True
                self._code_lang = _extract_code_lang_from_attrs(attrs) or "text"

    def handle_endtag(self, tag):
        tag_l = tag.lower()
        if tag_l in ("script", "style", "nav", "footer", "noscript", "aside"):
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
            lang = self._code_lang or "text"
            self._in_pre = False
            self._code_lang = "text"
            if code_text:
                self.items.append({"kind": "code", "text": code_text, "language": lang})
            return
        cleaned = re.sub(r"\s+", " ", raw).strip()
        if not cleaned:
            return
        self.text_parts.append(cleaned)
        if self._cur_tag == "figcaption":
            if self.items and self.items[-1].get("kind") == "diagram" and not self.items[-1].get("caption_hint"):
                self.items[-1]["caption_hint"] = cleaned
            else:
                self.items.append({"kind": "paragraph", "text": cleaned})
            return
        if self._cur_tag in ("h1", "h2", "h3", "h4"):
            self.items.append({"kind": "heading", "text": cleaned})
        else:
            self.items.append({"kind": "paragraph", "text": cleaned})


def parse_epub_file(epub_path, book_id, assets_dir=UPLOAD_ASSETS_DIR, save_images=True):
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

        raw_items = []
        hash_counts = {}
        multi_spine = len(spine_paths) > 1
        for spine_idx in range(len(spine_paths)):
            html_path = spine_paths[spine_idx]
            if html_path not in names:
                continue
            html_text = zf.read(html_path).decode("utf-8", errors="replace")
            parser = _HtmlBlockParser()
            parser.feed(html_text)
            html_dir = str(Path(html_path).parent).replace("\\", "/")
            if html_dir == ".":
                html_dir = ""
            marked_break = False
            for item in parser.items:
                if multi_spine and spine_idx > 0 and item.get("kind") == "heading" and not marked_break:
                    item["chapter_break"] = True
                    marked_break = True
                if item.get("kind") == "diagram" and item.get("img_src"):
                    src = item["img_src"].lstrip("/")
                    candidate = (html_dir + "/" + src).lstrip("/") if html_dir and src not in names else src
                    if candidate in names:
                        raw_bytes = zf.read(candidate)
                        ext = Path(candidate).suffix.lstrip(".").lower() or "png"
                        if ext == "jpeg":
                            ext = "jpg"
                        mime = "image/jpeg" if ext == "jpg" else "image/" + ext
                        digest = hashlib.sha256(raw_bytes).hexdigest()
                        hash_counts[digest] = hash_counts.get(digest, 0) + 1
                        item["image_bytes"] = raw_bytes
                        item["image_ext"] = ext
                        item["image_data_uri"] = "data:" + mime + ";base64," + base64.b64encode(raw_bytes).decode("ascii")
                        item["_sha256"] = digest
                raw_items.append(item)

        img_idx = 1
        for item in raw_items:
            if item.get("kind") == "diagram":
                raw_bytes = item.get("image_bytes")
                dup_count = hash_counts.get(item.pop("_sha256", ""), 1) if raw_bytes else 1
                ok, reason = passes_image_prefilter(image_bytes=raw_bytes, duplicate_count=dup_count)
                if not ok:
                    logger.info("Pre-filter skipped EPUB image (%s)", reason)
                    continue
                if raw_bytes and save_images and book_id:
                    rec = {"bytes": raw_bytes, "ext": item.get("image_ext") or "png"}
                    item["asset_url"] = _save_image_record(rec, book_id, img_idx, assets_dir=assets_dir)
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


def is_publishing_boilerplate(text):
    raw = (text or "").strip()
    if not raw:
        return True
    if re.fullmatch(r"\d+\.?", raw):
        return True
    low = raw.lower()
    if " " not in raw and (low.startswith(("http://", "https://")) or "@" in raw):
        return True
    # why: table-of-contents lines end with dot leaders (or page number after them)
    if re.search(r"\.{2,}\s*(?:\d+\.?)?\s*$", raw):
        return True
    clean_short = re.sub(r"[.,!?;:।\"'()\-]+", " ", low).strip()
    if len(raw) <= 40 and clean_short in _BOILERPLATE_SHORT_TITLES:
        return True
    if len(raw) <= 220 and "©" in raw:
        return True
    if len(raw) <= 260:
        for phrase in _PUBLISHING_BOILERPLATE_PHRASES:
            if phrase in low:
                return True
    return False


def is_front_matter_heading(text):
    cleaned = re.sub(r"[.,!?;:।\"'()\-]+", " ", (text or "").lower()).strip()
    cleaned = " ".join(cleaned.split())
    if not cleaned:
        return False
    if re.match(r"^(chapter|part)\s+", cleaned):
        return False
    if cleaned in _FRONT_MATTER_CHAPTER_EXACT:
        return True
    for sub in _FRONT_MATTER_CHAPTER_SUBS:
        if sub in cleaned:
            return True
    return False


def is_back_matter_heading(text):
    cleaned = re.sub(r"[.,!?;:।\"'()\-]+", " ", (text or "").lower()).strip()
    cleaned = " ".join(cleaned.split())
    if not cleaned:
        return False
    for sub in _BACK_MATTER_CHAPTER_SUBS:
        if sub in cleaned:
            return True
    return False


def _is_chapter_heading(text):
    cleaned = (text or "").strip()
    if not cleaned:
        return False
    if re.match(r"^(?:chapter|part)\s+(?:\d+|[ivxlcdm]+|" + _CHAPTER_NUM_WORDS + r")\b", cleaned, re.IGNORECASE):
        return True
    if len(cleaned) <= 60 and _CHAPTER_FRONT_RE.match(cleaned):
        return True
    return False


def pick_initial_reading_position(inserted_chapters):
    """Pick the opening main-section (chapter_idx, block_id) after front matter."""
    if not inserted_chapters:
        return (None, None)

    for ch in inserted_chapters:
        ch_title = ch.get("title") or ""
        blocks = ch.get("blocks") or []
        if not blocks:
            continue
        if is_front_matter_heading(ch_title) or is_back_matter_heading(ch_title):
            continue

        # Split chapter blocks into heading sections to skip inline prefaces before main content
        boundaries = []
        for idx in range(len(blocks)):
            if blocks[idx].get("type") == "heading":
                boundaries.append(idx)

        sections = []
        if not boundaries:
            sections.append((0, len(blocks), ch_title))
        else:
            if boundaries[0] > 0:
                sections.append((0, boundaries[0], ""))
            for bidx in range(len(boundaries)):
                start = boundaries[bidx]
                end = boundaries[bidx + 1] if bidx + 1 < len(boundaries) else len(blocks)
                sections.append((start, end, blocks[start].get("raw_text") or ""))

        for start, end, sec_title in sections:
            if is_front_matter_heading(sec_title) or is_back_matter_heading(sec_title):
                continue
            words = 0
            media = 0
            for pos in range(start, end):
                blk = blocks[pos]
                if blk.get("type") == "prose_sentence":
                    words += len((blk.get("raw_text") or "").split())
                elif blk.get("type") in ("diagram", "code"):
                    media += 1
            if words >= 6 or media > 0:
                return (ch["chapter_idx"], blocks[start]["block_id"])

    first = inserted_chapters[0]
    first_blocks = first.get("blocks") or []
    return (first["chapter_idx"], first_blocks[0]["block_id"] if first_blocks else None)


def parse_diagram_relevance(data, threshold=DIAGRAM_RELEVANCE_THRESHOLD):
    answers = (data or {}).get("answers") or {}
    exp_ans = answers.get("is_explanatory") or {}
    is_explanatory = float(exp_ans.get("noul", 1.0))

    kind_ans = answers.get("kind") or {}
    kind = kind_ans.get("choice") or "diagram"
    probs = kind_ans.get("probabilities") or {}
    kind_prob = float(probs.get(kind, 0.0)) if kind else 0.0

    if kind == "unreadable_diagram":
        keep = True
    elif kind in ("logo_or_icon", "decorative"):
        keep = False
    else:
        keep = is_explanatory >= threshold

    return {
        "keep": keep,
        "is_explanatory": is_explanatory,
        "kind": kind,
        "kind_prob": kind_prob,
    }


async def score_diagram_relevance(
    api_key,
    vision_text="",
    image_data_uri=None,
    bbox_norm=None,
    caption_hint="",
    http_client=None,
    timeout=15.0,
):
    lines = ["Evaluate this image extracted from a technical book."]
    if caption_hint:
        lines.append("Nearby section/caption: " + str(caption_hint)[:200])
    if isinstance(bbox_norm, (list, tuple)) and len(bbox_norm) == 4:
        w = abs(float(bbox_norm[2]) - float(bbox_norm[0]))
        h = abs(float(bbox_norm[3]) - float(bbox_norm[1]))
        lines.append("Page area share: " + str(round(w * h * 100, 1)) + "%")
    cleaned = (vision_text or "").strip()
    if cleaned:
        lines.append("OCR description: " + cleaned[:1500])

    # why: use multimodal clef on actual image bytes when available, else text prism
    payload = {
        "model": "clef" if image_data_uri else "sarvam-prism",
        "state": "\n".join(lines),
        "questions": {
            "is_explanatory": {
                "type": "noul",
                "instructions": (
                    "Does this image teach technical or conceptual content (architecture diagram, "
                    "flowchart, chart, graph, cycle, or labeled figure) rather than a publisher logo, "
                    "icon, cover graphic, decorative art, or stock photo?"
                ),
            },
            "kind": {
                "type": "choice",
                "instructions": "Classify what this image is.",
                "criteria": IMAGE_KIND_CRITERIA,
            },
        },
    }
    if image_data_uri:
        payload["images"] = [image_data_uri]

    headers = {"api-subscription-key": api_key}
    try:
        if http_client is not None and not http_client.is_closed:
            resp = await http_client.post(SYSTEMONE_URL, headers=headers, json=payload, timeout=timeout)
        else:
            async with httpx.AsyncClient(timeout=timeout) as temp_client:
                resp = await temp_client.post(SYSTEMONE_URL, headers=headers, json=payload)
        if resp.status_code != 200:
            logger.warning("Diagram relevance check HTTP %s: %s", resp.status_code, resp.text[:200])
            return {"keep": True, "is_explanatory": 1.0, "kind": "diagram", "kind_prob": 1.0}
        return parse_diagram_relevance(resp.json())
    except Exception as exc:
        logger.warning("Diagram relevance check failed (failing open): %s", exc)
        return {
            "keep": True,
            "is_explanatory": 1.0,
            "kind": "diagram",
            "kind_prob": 1.0,
            "error": str(exc),
        }


async def enrich_web_images(items, base_url, http_client, max_images=20):
    downloaded = []
    hash_counts = {}
    fetched_count = 0

    for item in items:
        if item.get("kind") != "diagram":
            downloaded.append(item)
            continue

        raw_src = (item.get("img_src") or "").strip()
        if not raw_src:
            continue
        raw_bytes = item.get("image_bytes")
        ext = item.get("image_ext") or "png"

        if raw_bytes is None and raw_src.startswith("data:image/"):
            match = re.match(r"^data:image/([a-zA-Z0-9+.-]+);base64,(.+)$", raw_src, re.DOTALL)
            if match and "svg" not in match.group(1).lower():
                ext = match.group(1).lower().split("+")[0].replace("jpeg", "jpg")
                try:
                    raw_bytes = base64.b64decode(re.sub(r"\s+", "", match.group(2)))
                except Exception:
                    raw_bytes = None
        elif raw_bytes is None and fetched_count < max_images:
            resolved = urljoin(base_url, raw_src)
            if resolved.startswith(("http://", "https://")) and not resolved.lower().split("?")[0].endswith(".svg"):
                fetched_count += 1
                try:
                    img_resp = await http_client.get(resolved, timeout=10.0)
                    if img_resp.status_code == 200 and 0 < len(img_resp.content) <= 5_000_000:
                        ctype = (img_resp.headers.get("content-type") or "").lower()
                        if "image/" in ctype and "svg" not in ctype:
                            raw_bytes = img_resp.content
                            sub = ctype.split("/", 1)[1].split(";")[0].split("+")[0].strip()
                            ext = "jpg" if sub == "jpeg" else (sub if sub in ("png", "jpg", "webp", "gif") else "png")
                except Exception as exc:
                    logger.debug("Web image download failed for %s: %s", resolved, exc)

        if not raw_bytes:
            continue
        width, height = image_dimensions(raw_bytes)
        if width == 0 or height == 0:
            continue

        digest = hashlib.sha256(raw_bytes).hexdigest()
        hash_counts[digest] = hash_counts.get(digest, 0) + 1
        item["image_bytes"] = raw_bytes
        item["image_ext"] = ext
        mime = "image/jpeg" if ext == "jpg" else "image/" + ext
        item["image_data_uri"] = "data:" + mime + ";base64," + base64.b64encode(raw_bytes).decode("ascii")
        item["_sha256"] = digest
        downloaded.append(item)

    filtered = []
    for item in downloaded:
        if item.get("kind") != "diagram":
            filtered.append(item)
            continue
        digest = item.pop("_sha256", "")
        ok, reason = passes_image_prefilter(
            image_bytes=item.get("image_bytes"),
            duplicate_count=hash_counts.get(digest, 1),
        )
        if not ok:
            logger.info("Pre-filter skipped web image (%s)", reason)
            continue
        filtered.append(item)
    return filtered


async def build_chapters_from_items(
    client,
    book_title,
    items,
    api_key=None,
    book_id=None,
    assets_dir=UPLOAD_ASSETS_DIR,
):
    chapters = []
    cur_idx = 1
    cur_title = book_title or "Chapter 1"
    cur_outline = []
    cur_blocks = []
    last_heading = book_title or ""
    fig_counter = 1
    http_client = httpx.AsyncClient(timeout=15.0) if api_key else None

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

    try:
        for item in items:
            kind = item.get("kind")
            if kind == "heading":
                text = (item.get("text") or "").strip()
                if not text or is_publishing_boilerplate(text):
                    continue
                last_heading = text
                if (_is_chapter_heading(text) or item.get("chapter_break")) and cur_blocks:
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
                    if not is_publishing_boilerplate(sent):
                        cur_blocks.append({"type": "prose_sentence", "raw_text": sent})
                continue

            if kind == "diagram":
                vtext = (item.get("vision_text") or "").strip()
                caption_hint = (item.get("caption_hint") or "").strip()
                conf = float(item.get("confidence") if item.get("confidence") is not None else 1.0)
                has_image = bool(item.get("image_data_uri") or item.get("image_bytes"))
                rel = {"keep": True, "kind": "diagram", "is_explanatory": 1.0}
                if api_key and (vtext or has_image):
                    rel = await score_diagram_relevance(
                        api_key,
                        vision_text=vtext,
                        image_data_uri=item.get("image_data_uri"),
                        bbox_norm=item.get("bbox_norm"),
                        caption_hint=caption_hint or last_heading,
                        http_client=http_client,
                    )
                    if not rel["keep"]:
                        logger.info(
                            "Filtered non-explanatory image kind=%s score=%.2f",
                            rel["kind"],
                            rel["is_explanatory"],
                        )
                        continue

                asset_url = item.get("asset_url")
                if not asset_url and item.get("image_bytes") and book_id:
                    rec = {
                        "bytes": item["image_bytes"],
                        "ext": item.get("image_ext") or "png",
                    }
                    asset_url = _save_image_record(rec, book_id, fig_counter, assets_dir=assets_dir)
                    fig_counter += 1

                # why: only force unavailable from clef when we lack raw image bytes for multimodal inspection
                effective_conf = 0.0 if (rel["kind"] == "unreadable_diagram" and not has_image) else conf
                if client is not None or (api_key and has_image):
                    spec = await build_diagram_spec(
                        client,
                        vtext,
                        confidence=effective_conf,
                        api_key=api_key,
                        image_data_uri=item.get("image_data_uri"),
                        image_bytes=item.get("image_bytes"),
                        caption_hint=caption_hint,
                        context_hint=last_heading,
                        http_client=http_client,
                    )
                else:
                    spec = normalize_diagram_spec(
                        {},
                        fallback_text=vtext or caption_hint,
                        low_confidence=effective_conf < 0.35 or not (vtext or caption_hint),
                    )
                caption = caption_hint
                if not caption:
                    if spec.get("status") == "ready" and spec.get("zoom0_text"):
                        caption = split_sentences(spec["zoom0_text"])[0]
                    elif vtext:
                        caption = split_sentences(vtext)[0]
                    else:
                        caption = "Figure from chapter"
                cur_blocks.append(
                    {
                        "type": "diagram",
                        "raw_text": caption,
                        "asset_url": asset_url,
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
    finally:
        if http_client is not None and not http_client.is_closed:
            await http_client.aclose()

    push_current_chapter()
    non_empty = []
    for ch in chapters:
        has_content = False
        for blk in ch.get("blocks") or []:
            if blk.get("type") in ("prose_sentence", "diagram", "code"):
                has_content = True
                break
        if has_content:
            non_empty.append(ch)
    if non_empty:
        chapters = non_empty
    for idx in range(len(chapters)):
        chapters[idx]["chapter_idx"] = idx + 1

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
                parsed = await asyncio.to_thread(parse_vision_zip, zip_path, book_id, save_images=False)
                pages_failed = parsed.get("pages_failed", 0)
                chapters = await build_chapters_from_items(
                    client,
                    book["title"],
                    parsed["items"],
                    api_key=api_key,
                    book_id=book_id,
                )
            elif source_type == SourceType.EPUB.value:
                self._set_prep_message(book_id, "Parsing EPUB chapters...")
                parsed = await asyncio.to_thread(parse_epub_file, Path(book["source_path"]), book_id, save_images=False)
                chapters = await build_chapters_from_items(
                    client,
                    book["title"],
                    parsed["items"],
                    api_key=api_key,
                    book_id=book_id,
                )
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
                        if not parsed["is_paywall"]:
                            parsed["items"] = await enrich_web_images(parsed["items"], url, http_client)
                    if parsed["is_paywall"]:
                        is_paywall = True
                        chapters = build_paywall_fixture(book)
                    else:
                        chapters = await build_chapters_from_items(
                            client,
                            book["title"],
                            parsed["items"],
                            api_key=api_key,
                            book_id=book_id,
                        )

            with db.connection() as conn:
                inserted_chapters = []
                for chapter in chapters:
                    books_service.insert_chapter(
                        conn,
                        book_id,
                        chapter["chapter_idx"],
                        chapter["title"],
                        chapter["outline"],
                    )
                    inserted_blocks = []
                    for block in chapter["blocks"]:
                        inserted = books_service.insert_block(
                            conn,
                            book_id=book_id,
                            chapter_idx=chapter["chapter_idx"],
                            language=book["language"],
                            **block,
                        )
                        inserted_blocks.append(inserted)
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
                    inserted_chapters.append(
                        {
                            "chapter_idx": chapter["chapter_idx"],
                            "title": chapter["title"],
                            "blocks": inserted_blocks,
                        }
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
                if not is_paywall:
                    start_ch, start_block_id = pick_initial_reading_position(inserted_chapters)
                    if start_ch is not None and start_block_id is not None:
                        # why: land on the opening main section while keeping progress_pct at 0%
                        conn.execute(
                            "UPDATE books SET current_chapter_idx = ?, last_block_id = ? WHERE book_id = ?",
                            (start_ch, start_block_id, book_id),
                        )
        except Exception as exc:  # noqa: BLE001
            logger.exception("sarvam ingestion failed for book %s", book_id)
            try:
                with db.connection() as conn:
                    books_service.mark_book_failed(conn, book_id, f"Preparation failed: {exc}")
            except Exception:  # noqa: BLE001
                logger.exception("could not mark book %s as failed", book_id)
