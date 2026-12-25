"""Preferences split into "This Book" (book scope) and "Always" (global scope)."""
from __future__ import annotations

from fastapi import APIRouter, Query

from backend.models import (
    PreferenceDeleteResponse,
    PreferenceGetResponse,
    PreferenceKey,
    PreferenceScope,
    PreferenceSetRequest,
    PreferenceSetResponse,
)
from backend.routers.deps import Conn
from backend.services import preferences as preferences_service

router = APIRouter(prefix="/api/books", tags=["preferences"])


@router.get("/{book_id}/preferences", response_model=PreferenceGetResponse)
def get_preferences(book_id: str, conn: Conn) -> dict:
    """effective = defaults <- always <- book; raw scopes are returned alongside."""
    return preferences_service.get_preferences(conn, book_id)


@router.put("/{book_id}/preferences", response_model=PreferenceSetResponse)
def set_preference(book_id: str, payload: PreferenceSetRequest, conn: Conn) -> dict:
    """before/after are the raw value in the changed scope (null if unset);
    effective is the merged value for this key after the change."""
    return preferences_service.set_preference(conn, book_id, payload.key, payload.value, payload.scope)


@router.delete("/{book_id}/preferences/{key}", response_model=PreferenceDeleteResponse)
def reset_preference(
    book_id: str,
    key: PreferenceKey,
    conn: Conn,
    scope: PreferenceScope = Query(default=PreferenceScope.BOOK),
) -> dict:
    return preferences_service.delete_preference(conn, book_id, key, scope)
