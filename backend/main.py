"""Bhashya / READMORE main backend.

Run from the repo root:
    uvicorn backend.main:app --reload --port 8000
"""
from __future__ import annotations

import logging
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from backend import db, seed
from backend.config import get_settings
from backend.models import HealthResponse
from backend.routers import books, memory, preferences, timeline, voice
from backend.services.adapter import SqliteAdapter
from backend.services.errors import InvalidInputError, NotFoundError
from backend.services.ingestion import IngestionError

logging.basicConfig(level=logging.INFO)

ASSETS_DIR = Path(__file__).resolve().parent / "assets"


def create_app() -> FastAPI:
    settings = get_settings()
    db.init_db()
    if settings.seed_demo:
        seed.seed_default_database()

    app = FastAPI(
        title="Bhashya — READMORE backend",
        description="Voice-first reading & memory app API (Sarvam hackathon).",
        version="1.0.0",
    )

    origins = list(settings.cors_origins)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=origins,
        allow_credentials="*" not in origins,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.exception_handler(NotFoundError)
    async def _not_found(_: Request, exc: NotFoundError) -> JSONResponse:
        return JSONResponse(status_code=404, content={"detail": str(exc)})

    @app.exception_handler(InvalidInputError)
    async def _invalid_input(_: Request, exc: InvalidInputError) -> JSONResponse:
        return JSONResponse(status_code=422, content={"detail": str(exc)})

    @app.exception_handler(IngestionError)
    async def _ingestion_error(_: Request, exc: IngestionError) -> JSONResponse:
        return JSONResponse(status_code=exc.status_code, content={"detail": str(exc)})

    @app.get("/api/health", response_model=HealthResponse, tags=["meta"])
    def health() -> dict:
        return {"status": "ok"}

    app.include_router(books.router)
    app.include_router(books.blocks_router)
    app.include_router(memory.router)
    app.include_router(preferences.router)
    app.include_router(timeline.router)
    app.include_router(voice.router)

    if ASSETS_DIR.is_dir():
        app.mount("/assets", StaticFiles(directory=ASSETS_DIR), name="assets")

    # Optional: mount bhashya_voice.router when the teammate package is importable.
    app.state.voice_status = voice.mount_voice(app, SqliteAdapter())
    return app


app = create_app()
