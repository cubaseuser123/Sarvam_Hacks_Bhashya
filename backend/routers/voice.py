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
    voice = None
    module_name = "agent"
    try:
        voice = importlib.import_module("agent")
    except ModuleNotFoundError:
        try:
            voice = importlib.import_module("bhashya_voice")
            module_name = "bhashya_voice"
        except Exception as exc:  # noqa: BLE001
            logger.info("agent/bhashya_voice not installed; voice routes disabled (%s)", exc)
            return dict(_NOT_MOUNTED)
    except Exception as exc:  # noqa: BLE001
        logger.info("agent not mounted; voice routes disabled (%s)", exc)
        return dict(_NOT_MOUNTED)

    voice_router = getattr(voice, "router", None)
    if voice_router is None:
        logger.info("%s has no 'router'; voice routes disabled", module_name)
        return dict(_NOT_MOUNTED)

    modules = [voice]
    try:
        app_module = importlib.import_module(f"{module_name}.app")
    except Exception:  # noqa: BLE001
        app_module = None
    if app_module is not None and app_module is not voice:
        modules.append(app_module)

    integration = _wire_adapter(app, modules, voice, adapter)
    if integration is None:
        logger.warning("%s router mounted but no adapter hook was found", module_name)
        integration = "unwired"

    app.include_router(voice_router)
    logger.info("%s router mounted (%s)", module_name, integration)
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
