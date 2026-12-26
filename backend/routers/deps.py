from __future__ import annotations

import sqlite3
from collections.abc import Iterator
from typing import Annotated

from fastapi import Depends

from backend import db


def get_conn() -> Iterator[sqlite3.Connection]:
    with db.connection() as conn:
        yield conn


Conn = Annotated[sqlite3.Connection, Depends(get_conn)]
