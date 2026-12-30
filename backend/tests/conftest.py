"""Tests need PostgreSQL with PostGIS. TEST_DATABASE_URL names a database they may wipe."""

import os
import tempfile
import uuid
from datetime import UTC, datetime, timedelta

import pytest

os.environ["DATABASE_URL"] = os.environ.get(
    "TEST_DATABASE_URL", "postgresql+psycopg://tracking:tracking@localhost:5432/tracking_test"
)
os.environ["JWT_SECRET"] = "test-secret-that-is-long-enough-for-hs256"
os.environ["ORG_TIMEZONE"] = "Asia/Kolkata"
os.environ["PHOTO_FOLDER"] = tempfile.mkdtemp(prefix="photos-")

from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import select, text  # noqa: E402
from sqlalchemy.orm import Session  # noqa: E402

from app.db import get_engine  # noqa: E402
from app.main import app  # noqa: E402
from app.models import Base, Engineer, Role, User  # noqa: E402
from app.security import hash_password  # noqa: E402

PASSWORD = "correct horse battery"
PASSWORD_HASH = hash_password(PASSWORD)


@pytest.fixture(scope="session", autouse=True)
def schema():
    name = get_engine().url.database
    assert name.endswith("_test"), f"refusing to wipe database {name!r}"
    config = Config("alembic.ini")
    command.upgrade(config, "head")
    command.downgrade(config, "base")
    command.upgrade(config, "head")


@pytest.fixture
def db():
    tables = ", ".join(t for t in Base.metadata.tables if t != "roles")
    with Session(get_engine(), expire_on_commit=True) as session:
        session.execute(text(f"TRUNCATE {tables}"))
        session.commit()
        yield session


@pytest.fixture
def client(db):
    with TestClient(app, base_url="http://test/api/v1") as test_client:
        yield test_client


def add_user(db: Session, username: str, role: str) -> User:
    user = User(
        username=username,
        display_name=username.title(),
        password_hash=PASSWORD_HASH,
        roles=[db.scalars(select(Role).where(Role.role_code == role)).one()],
    )
    if role == "ENGINEER":
        user.engineer = Engineer(employee_code=f"E-{username}", engineer_type="SERVICE")
    db.add(user)
    db.commit()
    return user


class Phone:
    """Plays the part of the mobile app for one engineer."""

    def __init__(self, client: TestClient, username: str, device_key: str | None = None):
        self.client = client
        tokens = client.post("/auth/token", json={"username": username, "password": PASSWORD})
        assert tokens.status_code == 200, tokens.text
        self.tokens = tokens.json()
        self.headers = {"Authorization": f"Bearer {self.tokens['access_token']}"}
        response = self.post(
            "/devices/register",
            {
                "device_key": device_key or str(uuid.uuid4()),
                "manufacturer": "Samsung",
                "model": "SM-A546E",
                "android_version": "15",
                "app_version": "0.1.0",
            },
        )
        assert response.status_code == 200, response.text
        self.device_id = response.json()["device_id"]

    def post(self, path: str, body: dict, **headers: str):
        return self.client.post(path, json=body, headers=self.headers | headers)

    def start(self, started_at: datetime, interval: int = 60, mode: str | None = None) -> str:
        session_id = str(uuid.uuid4())
        response = self.post(
            "/tracking/sessions",
            {
                "session_id": session_id,
                "device_id": self.device_id,
                "started_at": started_at.isoformat(),
                "interval_seconds": interval,
                "travel_mode": mode,
            },
        )
        assert response.status_code == 200, response.text
        return session_id

    def batch(self, path: str, records: list[dict], session_id: str | None = None):
        body = {"device_id": self.device_id, "records": records}
        if session_id:
            body["session_id"] = session_id
        return self.post(path, body, **{"Idempotency-Key": str(uuid.uuid4())})


def point(at: datetime, lat: float = 18.52, lon: float = 73.85, **extra) -> dict:
    return {
        "client_record_id": str(uuid.uuid4()),
        "event_time": at.isoformat(),
        "latitude": lat,
        "longitude": lon,
        "accuracy_m": 8.0,
        **extra,
    }


@pytest.fixture
def start_time() -> datetime:
    return datetime.now(UTC).replace(microsecond=0) - timedelta(hours=2)
