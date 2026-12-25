"""Optional mount of the teammate-owned `bhashya_voice` package.

Rules (Section 7 of the backend brief):
- Never vendor or edit bhashya_voice; only consume `bhashya_voice.router`.
- The REST API must boot and pass smoke checks when the package is absent.
- GET /api/voice/status always answers so the team can see the wiring.

Adapter handoff used when bhashya_voice IS installed (first match wins):
1. callable `set_adapter` / `configure_adapter` / `set_backend_adapter` /
   `register_adapter` / `init_adapter` on `bhashya_voice` or `bhashya_voice.app`,
   called as `fn(SqliteAdapter())`.
2. FastAPI dependency override for a callable `get_adapter` / `get_backend_adapter`
   found on those modules: `app.dependency_overrides[dep] = lambda: adapter`.
3. module-level global `adapter` / `backend_adapter` on `bhashya_voice`, assigned
   the adapter instance.
The chosen hook is reported in GET /api/voice/status as `integration`.
"""
from __future__ import annotations

import importlib
import logging
from typing import Any

from fastapi import APIRouter, FastAPI, Request

from backend.models import VoiceStatusResponse

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/voice", tags=["voice"])

_SETTER_NAMES = ("set_adapter", "configure_adapter", "set_backend_adapter", "register_adapter", "init_adapter")
_DEPENDENCY_NAMES = ("get_adapter", "get_backend_adapter")
_GLOBAL_NAMES = ("adapter", "backend_adapter")

_NOT_MOUNTED: dict[str, Any] = {"mounted": False, "adapter": "sqlite", "integration": None}


@router.get("/status", response_model=VoiceStatusResponse)
def voice_status(request: Request) -> dict:
    return getattr(request.app.state, "voice_status", _NOT_MOUNTED)


def mount_voice(app: FastAPI, adapter: Any) -> dict:
    """Mount bhashya_voice.router and hand it the adapter. Returns the status dict."""
    try:
        voice = importlib.import_module("bhashya_voice")
    except Exception as exc:  # noqa: BLE001 - the REST API must boot without the voice package
        logger.info("bhashya_voice not installed; voice routes disabled (%s)", exc)
        return dict(_NOT_MOUNTED)

    voice_router = getattr(voice, "router", None)
    if voice_router is None:
        logger.info("bhashya_voice has no 'router'; voice routes disabled")
        return dict(_NOT_MOUNTED)

    modules = [voice]
    try:
        app_module = importlib.import_module("bhashya_voice.app")
    except Exception:  # noqa: BLE001 - optional module
        app_module = None
    if app_module is not None and app_module is not voice:
        modules.append(app_module)

    integration = _wire_adapter(app, modules, voice, adapter)
    if integration is None:
        logger.warning("bhashya_voice router mounted but no adapter hook was found")
        integration = "unwired"

    app.include_router(voice_router)
    logger.info("bhashya_voice router mounted (%s)", integration)
    return {"mounted": True, "adapter": "sqlite", "integration": integration}


def _wire_adapter(app: FastAPI, modules: list[Any], voice: Any, adapter: Any) -> str | None:
    for module in modules:
        for name in _SETTER_NAMES:
            setter = getattr(module, name, None)
            if callable(setter):
                setter(adapter)
                return f"{module.__name__}.{name}(adapter)"

    for module in modules:
        for name in _DEPENDENCY_NAMES:
            dependency = getattr(module, name, None)
            if callable(dependency):
                app.dependency_overrides[dependency] = lambda: adapter
                return f"app.dependency_overrides[{module.__name__}.{name}] = lambda: adapter"

    for name in _GLOBAL_NAMES:
        if hasattr(voice, name):
            setattr(voice, name, adapter)
            return f"{voice.__name__}.{name} = adapter"
    return None
