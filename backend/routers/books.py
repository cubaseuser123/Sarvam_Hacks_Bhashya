"""Library, ingestion, reader blocks, progress and counts."""
from __future__ import annotations

from fastapi import APIRouter, BackgroundTasks, File, Form, Query, Response, UploadFile, status

from backend.config import get_settings
from backend.models import (
    BookCard,
    BookDetail,
    BookListResponse,
    BookSort,
    BlockWithBook,
    BookStatusResponse,
    ChapterBlocksResponse,
    ChapterCounts,
    ChapterSummary,
    ContinueListResponse,
    DeleteBookResponse,
    DemoBookListResponse,
    DemoBookRequest,
    ProgressResponse,
    ProgressUpdate,
    SourceType,
    UrlImportRequest,
    is_valid_language_tag,
)
from backend.routers.deps import Conn
from backend.services import books as books_service
from backend import seed
from backend.services import ingestion
from backend.services.ingestion import IngestionError, UploadTooLargeError

router = APIRouter(prefix="/api/books", tags=["books"])
blocks_router = APIRouter(prefix="/api", tags=["reader"])


# ----------------------------------------------------------------------- library
@router.get("", response_model=BookListResponse)
def list_books(
    conn: Conn,
    search: str | None = Query(default=None, description="Case-insensitive title/author search"),
    source_type: SourceType | None = Query(default=None),
    sort: BookSort = Query(default=BookSort.RECENT),
) -> dict:
    items = books_service.list_books(conn, search=search, source_type=source_type, sort=sort)
    return {"items": items, "total": len(items)}


@router.get("/continue", response_model=ContinueListResponse)
def continue_reading(conn: Conn) -> dict:
    items = books_service.continue_reading(conn)
    return {"items": items, "total": len(items)}


# --------------------------------------------------------------------- ingestion
@router.post("/upload", status_code=status.HTTP_202_ACCEPTED, response_model=BookCard)
async def upload_book(
    background_tasks: BackgroundTasks,
    file: UploadFile = File(...),
    title: str | None = Form(default=None),
    author: str | None = Form(default=None),
    language: str = Form(default="en-IN"),
) -> dict:
    if not is_valid_language_tag(language):
        raise IngestionError("language must be a tag like 'en-IN' or 'hi-IN'")
    max_bytes = get_settings().max_upload_mb * 1024 * 1024
    content = await file.read(max_bytes + 1)
    await file.close()
    if len(content) > max_bytes:
        raise UploadTooLargeError(f"File is larger than the {get_settings().max_upload_mb} MB limit")
    service = ingestion.get_ingestion_service()
    row = service.create_upload(
        filename=file.filename, content=content, title=title, author=author, language=language
    )
    background_tasks.add_task(service.prepare, row["book_id"])
    return row


@router.post("/from-url", status_code=status.HTTP_202_ACCEPTED, response_model=BookCard)
async def import_from_url(payload: UrlImportRequest, background_tasks: BackgroundTasks) -> dict:
    service = ingestion.get_ingestion_service()
    row = service.create_from_url(url=payload.url, language=payload.language, title=payload.title)
    background_tasks.add_task(service.prepare, row["book_id"])
    return row


@router.get("/demo-books", response_model=DemoBookListResponse)
def list_demo_books(conn: Conn) -> dict:
    items = seed.list_demo_books(conn)
    return {"items": items, "total": len(items)}


def _add_demo_book(demo_key: str, response: Response) -> dict:
    row, created = ingestion.get_ingestion_service().create_demo(demo_key)
    response.status_code = status.HTTP_201_CREATED if created else status.HTTP_200_OK
    return row


@router.post("/demo", status_code=status.HTTP_201_CREATED, response_model=BookCard)
def add_demo_book(payload: DemoBookRequest, response: Response) -> dict:
    return _add_demo_book(payload.demo_key, response)


@router.post("/demo/{demo_key}", status_code=status.HTTP_201_CREATED, response_model=BookCard)
def add_demo_book_by_key(demo_key: str, response: Response) -> dict:
    return _add_demo_book(demo_key, response)


# ------------------------------------------------------------------- book detail
@router.get("/{book_id}", response_model=BookDetail)
def get_book(book_id: str, conn: Conn) -> dict:
    return books_service.get_book_detail(conn, book_id)


@router.get("/{book_id}/status", response_model=BookStatusResponse)
def get_book_status(book_id: str, conn: Conn) -> dict:
    return books_service.get_book_status(conn, book_id)


@router.delete("/{book_id}", response_model=DeleteBookResponse)
def delete_book(book_id: str, conn: Conn) -> dict:
    return books_service.delete_book(conn, book_id)


# ------------------------------------------------------------------------ reader
@router.get("/{book_id}/chapters", response_model=list[ChapterSummary])
def list_chapters(book_id: str, conn: Conn) -> list[dict]:
    return books_service.get_chapters(conn, book_id)


@router.get("/{book_id}/chapters/{chapter_idx}/blocks", response_model=ChapterBlocksResponse)
def get_chapter_blocks(book_id: str, chapter_idx: int, conn: Conn) -> dict:
    """Same payload as BackendAdapter.get_chapter_blocks (shared service call)."""
    return books_service.get_chapter_blocks(conn, book_id, chapter_idx)


@router.get("/{book_id}/chapters/{chapter_idx}/counts", response_model=ChapterCounts)
def get_chapter_counts(book_id: str, chapter_idx: int, conn: Conn) -> dict:
    return books_service.chapter_counts(conn, book_id, chapter_idx)


@router.put("/{book_id}/progress", response_model=ProgressResponse)
def update_progress(book_id: str, payload: ProgressUpdate, conn: Conn) -> dict:
    return books_service.update_progress(conn, book_id, payload.chapter_idx, payload.block_id)


@blocks_router.get("/blocks/{block_id}", response_model=BlockWithBook)
def get_block(block_id: str, conn: Conn) -> dict:
    return books_service.get_block(conn, block_id)
