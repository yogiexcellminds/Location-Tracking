from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import HTMLResponse
from sqlalchemy import text
from sqlalchemy.orm import Session

from app import errors
from app.db import DB
from app.routers import admin, auth, mobile, portal

_PRIVACY_POLICY = Path(__file__).with_name("privacy.html")

app = FastAPI(title="Location Tracking API", version="0.1.0")
# Before the others, which pass replies on in pieces: then it cannot see that one is small.
app.add_middleware(GZipMiddleware, minimum_size=1000)
errors.install(app)
for module in (auth, mobile, portal, admin):
    app.include_router(module.router, prefix="/api/v1")


@app.get("/health", tags=["operations"])
def health(db: Session = DB) -> dict[str, str]:
    db.execute(text("SELECT 1"))
    return {"status": "ok"}


@app.get("/api/v1/privacy", tags=["operations"], response_class=HTMLResponse)
def privacy_policy() -> str:
    """Public: the apps link to it, and the app stores ask for its address."""
    policy = _PRIVACY_POLICY.read_text(encoding="utf-8")
    if "[" in policy:
        raise errors.ApiError(404, "NOT_PUBLISHED", "The privacy policy is not published yet.")
    return policy
