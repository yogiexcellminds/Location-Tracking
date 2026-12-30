"""Built-in username/password sign-in for development and QA.

The architecture calls for an OIDC provider in production. When the client chooses one, replace
`issue_tokens` and `current_user`; the rest of the API depends only on `current_user`.
"""

import hashlib
import secrets
from datetime import UTC, datetime, timedelta

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import VerificationError
from fastapi import Depends
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.config import get_settings
from app.db import DB
from app.errors import ApiError
from app.models import Engineer, RefreshToken, User

_hasher = PasswordHasher()
# Verified when the username is unknown, so response time does not reveal which usernames exist.
_DUMMY_HASH = _hasher.hash(secrets.token_urlsafe())
_bearer = HTTPBearer(auto_error=False)


def hash_password(password: str) -> str:
    return _hasher.hash(password)


def verify_password(user: User | None, password: str) -> bool:
    try:
        _hasher.verify((user and user.password_hash) or _DUMMY_HASH, password)
    except VerificationError:
        return False
    return bool(user and user.password_hash)


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def create_access_token(user: User) -> str:
    s = get_settings()
    now = datetime.now(UTC)
    return jwt.encode(
        {
            "sub": str(user.user_id),
            "iss": s.jwt_issuer,
            "aud": s.jwt_audience,
            "iat": now,
            "exp": now + timedelta(minutes=s.access_token_minutes),
        },
        s.jwt_secret,
        algorithm="HS256",
    )


def create_refresh_token(db: Session, user: User) -> str:
    token = secrets.token_urlsafe(48)
    db.add(
        RefreshToken(
            token_hash=hash_token(token),
            user_id=user.user_id,
            expires_at=datetime.now(UTC) + timedelta(days=get_settings().refresh_token_days),
        )
    )
    return token


def current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer),
    db: Session = DB,
) -> User:
    unauthorised = ApiError(401, "UNAUTHENTICATED", "Sign in again.")
    if credentials is None:
        raise unauthorised
    s = get_settings()
    try:
        claims = jwt.decode(
            credentials.credentials,
            s.jwt_secret,
            algorithms=["HS256"],
            audience=s.jwt_audience,
            issuer=s.jwt_issuer,
            options={"require": ["exp", "sub", "iss", "aud"]},
        )
    except jwt.InvalidTokenError:
        raise unauthorised from None
    user = db.get(User, claims["sub"])
    if user is None or user.status != "ACTIVE":
        raise unauthorised
    return user


def current_engineer(user: User = Depends(current_user)) -> Engineer:
    if user.engineer is None or user.engineer.status != "ACTIVE":
        raise ApiError(403, "NOT_AN_ENGINEER", "This account is not an active engineer.")
    return user.engineer


def is_admin(user: User) -> bool:
    return any(role.role_code == "ADMIN" for role in user.roles)


def role(user: User) -> str | None:
    """The one that allows the most."""
    codes = {role.role_code for role in user.roles}
    return next((code for code in ("ADMIN", "MANAGER", "ENGINEER") if code in codes), None)


def require_portal_user(user: User = Depends(current_user)) -> User:
    if not any(role.role_code in ("ADMIN", "MANAGER") for role in user.roles):
        raise ApiError(403, "NO_PORTAL_ACCESS", "This account cannot use the web portal.")
    return user


def require_admin(user: User = Depends(current_user)) -> User:
    if not is_admin(user):
        raise ApiError(403, "FORBIDDEN", "Administrator access is required.")
    return user
