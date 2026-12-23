from fastapi import Depends, FastAPI
from sqlalchemy import text
from sqlalchemy.orm import Session

from app import errors
from app.db import get_db
from app.routers import admin, auth, mobile, portal

app = FastAPI(title="Location Tracking API", version="0.1.0")
errors.install(app)
for module in (auth, mobile, portal, admin):
    app.include_router(module.router, prefix="/api/v1")


@app.get("/health", tags=["operations"])
def health(db: Session = Depends(get_db)) -> dict[str, str]:
    db.execute(text("SELECT 1"))
    return {"status": "ok"}
