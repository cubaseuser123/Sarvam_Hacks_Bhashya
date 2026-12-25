"""Domain errors mapped to HTTP codes (in main.py) or {ok: False} (in the adapter)."""
from __future__ import annotations


class NotFoundError(LookupError):
    """Missing book / chapter / block / anchor -> 404."""


class InvalidInputError(ValueError):
    """Service-level validation failure (bad enum value, blank text, mismatch) -> 422."""
