from fastapi import FastAPI
from fastapi.middleware.gzip import GZipMiddleware
from sqlalchemy import text
from sqlalchemy.orm import Session

from app import errors
from app.db import DB
from app.routers import admin, auth, mobile, portal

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
