from collections.abc import Iterator
from functools import lru_cache

from fastapi import Depends
from sqlalchemy import Engine, create_engine
from sqlalchemy.orm import Session

from app.config import get_settings


@lru_cache
def get_engine() -> Engine:
    return create_engine(get_settings().database_url, pool_pre_ping=True)


def get_db() -> Iterator[Session]:
    """One transaction per request: commits on success, rolls back on any exception."""
    with Session(get_engine()) as session, session.begin():
        yield session


# "function" scope commits before the reply is sent. By default FastAPI commits afterwards, and a
# phone would delete records the server had confirmed but then failed to store.
DB = Depends(get_db, scope="function")
