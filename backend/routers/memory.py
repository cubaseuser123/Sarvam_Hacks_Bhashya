"""Memory recall screen: saved anchors, Q&A history, unresolved items, recall."""
from __future__ import annotations

from fastapi import APIRouter, Query, status

from backend.models import (
    AnchorCreateResponse,
    AnchorDeleteResponse,
    MasteryResponse,
    MasteryUpdate,
    MemoryAnchorCreate,
    MemoryResponse,
    QACreate,
    QACreateResponse,
    RecallResultRequest,
    RecallStartRequest,
    RecallStartResponse,
)
from backend.routers.deps import Conn
from backend.services import memory as memory_service

router = APIRouter(prefix="/api", tags=["memory"])


@router.get("/books/{book_id}/memory", response_model=MemoryResponse)
def get_book_memory(book_id: str, conn: Conn) -> dict:
    return memory_service.get_memory(conn, book_id)


@router.get("/memory", response_model=MemoryResponse)
def get_memory(conn: Conn, book_id: str | None = Query(default=None)) -> dict:
    """Cross-book memory view; pass ?book_id= to mirror /books/{book_id}/memory."""
    return memory_service.get_memory(conn, book_id)


@router.post("/memory/anchors", status_code=status.HTTP_201_CREATED, response_model=AnchorCreateResponse)
def create_anchor(payload: MemoryAnchorCreate, conn: Conn) -> dict:
    return memory_service.save_anchor(
        conn, payload.book_id, payload.block_id, payload.kind, payload.spoken_reason
    )


@router.delete("/memory/anchors/{anchor_id}", response_model=AnchorDeleteResponse)
def delete_anchor(anchor_id: str, conn: Conn) -> dict:
    return memory_service.delete_anchor(conn, anchor_id)


@router.patch("/memory/anchors/{anchor_id}/mastery", response_model=MasteryResponse)
def update_anchor_mastery(anchor_id: str, payload: MasteryUpdate, conn: Conn) -> dict:
    return memory_service.set_mastery(conn, anchor_id, payload.mastery)


@router.post("/recall/start", response_model=RecallStartResponse)
def start_recall(payload: RecallStartRequest, conn: Conn) -> dict:
    return memory_service.recall_start(conn, payload.book_id, payload.scope, payload.chapter_idx)


@router.post("/recall/result", response_model=MasteryResponse)
def record_recall_result(payload: RecallResultRequest, conn: Conn) -> dict:
    return memory_service.recall_result(conn, payload.anchor_id, payload.mastery)


@router.post("/qa", status_code=status.HTTP_201_CREATED, response_model=QACreateResponse)
def log_qa(payload: QACreate, conn: Conn) -> dict:
    return memory_service.log_qa(
        conn,
        payload.book_id,
        payload.block_id,
        payload.question,
        payload.answer,
        payload.source,
        payload.language,
    )
