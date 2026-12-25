"""Activity timeline feeds (per book and cross-book)."""
from __future__ import annotations

from fastapi import APIRouter, Query, status

from backend.models import (
    ActionEventCreate,
    EventCreateResponse,
    EventStatus,
    TimelineResponse,
)
from backend.routers.deps import Conn
from backend.services import timeline as timeline_service

router = APIRouter(prefix="/api", tags=["activity"])


@router.get("/books/{book_id}/timeline", response_model=TimelineResponse)
def get_book_timeline(
    book_id: str,
    conn: Conn,
    limit: int = Query(default=50, ge=1, le=500),
    status: EventStatus | None = Query(default=None),
) -> dict:
    return timeline_service.list_events(conn, book_id=book_id, limit=limit, status=status)


@router.get("/timeline", response_model=TimelineResponse)
def get_timeline(
    conn: Conn,
    limit: int = Query(default=50, ge=1, le=500),
    status: EventStatus | None = Query(default=None),
    book_id: str | None = Query(default=None),
) -> dict:
    return timeline_service.list_events(conn, book_id=book_id, limit=limit, status=status)


@router.post("/timeline", status_code=status.HTTP_201_CREATED, response_model=EventCreateResponse)
def create_event(payload: ActionEventCreate, conn: Conn) -> dict:
    """REST mirror of BackendAdapter.log_action_event (useful for tests/tools)."""
    event = timeline_service.log_event(
        conn,
        event_type=payload.event_type,
        book_id=payload.book_id,
        block_id=payload.block_id,
        detail=payload.detail,
        status=payload.status,
    )
    return {"ok": True, "event": event}
