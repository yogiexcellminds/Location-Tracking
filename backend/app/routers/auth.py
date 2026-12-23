from datetime import UTC, datetime

from fastapi import APIRouter, Depends, Request
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app import security
from app.config import get_settings
from app.db import get_db
from app.errors import ApiError
from app.models import AuditLog, RefreshToken, User
from app.schemas import AccessToken, RefreshRequest, SignIn, Tokens

router = APIRouter(prefix="/auth", tags=["auth"])


def _audit(db: Session, request: Request, user: User, action: str) -> None:
    db.add(
        AuditLog(
            actor_user_id=user.user_id,
            action=action,
            entity_type="user",
            entity_id=str(user.user_id),
            ip_address=request.client.host if request.client else None,
            details={},
        )
    )


def _expires_in() -> int:
    return get_settings().access_token_minutes * 60


@router.post("/token")
def sign_in(body: SignIn, request: Request, db: Session = Depends(get_db)) -> Tokens:
    user = db.scalar(select(User).where(func.lower(User.username) == body.username.lower()))
    if not security.verify_password(user, body.password) or user.status != "ACTIVE":
        raise ApiError(401, "INVALID_CREDENTIALS", "Username or password is incorrect.")
    _audit(db, request, user, "LOGIN")
    return Tokens(
        access_token=security.create_access_token(user),
        expires_in=_expires_in(),
        refresh_token=security.create_refresh_token(db, user),
        display_name=user.display_name,
        employee_code=user.engineer.employee_code if user.engineer else None,
    )


@router.post("/refresh")
def refresh(body: RefreshRequest, db: Session = Depends(get_db)) -> AccessToken:
    # Not rotated: a phone that loses signal before the reply arrives would be locked out, and its
    # queued GPS points stranded, until the engineer signed in again.
    token = db.get(RefreshToken, security.hash_token(body.refresh_token))
    user = db.get(User, token.user_id) if token else None
    if (
        token is None
        or token.revoked_at is not None
        or token.expires_at <= datetime.now(UTC)
        or user.status != "ACTIVE"
    ):
        raise ApiError(401, "INVALID_REFRESH_TOKEN", "Sign in again.")
    return AccessToken(access_token=security.create_access_token(user), expires_in=_expires_in())


@router.post("/logout", status_code=204)
def logout(body: RefreshRequest, request: Request, db: Session = Depends(get_db)) -> None:
    token = db.get(RefreshToken, security.hash_token(body.refresh_token))
    if token and token.revoked_at is None:
        token.revoked_at = datetime.now(UTC)
        _audit(db, request, db.get(User, token.user_id), "LOGOUT")
