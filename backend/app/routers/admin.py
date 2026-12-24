"""Administration: accounts, regions, phones and the tracking policy. Administrators only."""

import uuid
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import UTC, datetime
from typing import Annotated, Any, Literal

from fastapi import APIRouter, Depends, Request
from pydantic import BaseModel, ConfigDict, StringConstraints
from sqlalchemy import delete, func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.db import DB
from app.errors import ApiError
from app.models import (
    AuditLog,
    Device,
    Engineer,
    ManagerRegion,
    RefreshToken,
    Region,
    Role,
    User,
)
from app.security import hash_password, require_admin
from app.services import policy
from app.services.policy import TrackingPolicy

router = APIRouter(prefix="/admin", tags=["admin"])

Admin = Annotated[User, Depends(require_admin)]
Db = Annotated[Session, DB]
Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]
Password = Annotated[str, StringConstraints(min_length=10, max_length=500)]
RoleCode = Literal["ENGINEER", "MANAGER", "ADMIN"]
EngineerType = Literal["SALES", "SERVICE"]


class Body(BaseModel):
    model_config = ConfigDict(extra="forbid")


class NewUser(Body):
    username: Text
    display_name: Text
    password: Password
    role: RoleCode
    employee_code: Text | None = None
    engineer_type: EngineerType = "SERVICE"
    region_id: uuid.UUID | None = None  # engineers
    region_ids: list[uuid.UUID] = []  # managers


class UserChange(Body):
    """Only the fields that are sent change.

    The username is not among them: the phone files unsent records under it. Neither is the role,
    because an engineer's travel history belongs to the engineer profile.
    """

    display_name: Text = None
    password: Password = None
    status: Literal["ACTIVE", "DISABLED"] = None
    employee_code: Text = None
    engineer_type: EngineerType = None
    region_id: uuid.UUID | None = None
    region_ids: list[uuid.UUID] = None


class RegionBody(Body):
    region_code: Text
    region_name: Text
    parent_region_id: uuid.UUID | None = None


class DeviceChange(Body):
    status: Literal["ACTIVE", "REVOKED"]


TAKEN = {
    "users_username_key": ("USERNAME_TAKEN", "Another account already has this username."),
    "engineers_employee_code_key": (
        "EMPLOYEE_CODE_TAKEN",
        "Another engineer already has this employee code.",
    ),
    "regions_region_code_key": ("REGION_CODE_TAKEN", "Another region already has this code."),
}


@contextmanager
def _unique(db: Session) -> Iterator[None]:
    """Send the changes to the database, explaining a value that is already in use."""
    try:
        yield
        db.flush()
    except IntegrityError as exc:
        taken = TAKEN.get(exc.orig.diag.constraint_name)
        if taken is None:
            raise
        raise ApiError(409, *taken) from None


def _audit(
    db: Session, request: Request, actor: User, action: str, kind: str, entity: Any, **details: Any
) -> None:
    db.add(
        AuditLog(
            actor_user_id=actor.user_id,
            action=action,
            entity_type=kind,
            entity_id=str(entity),
            ip_address=request.client.host if request.client else None,
            details=details,
        )
    )


def _sign_out(db: Session, user_id: uuid.UUID) -> None:
    db.execute(
        update(RefreshToken)
        .where(RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None))
        .values(revoked_at=datetime.now(UTC))
    )


# Tracking policy


@router.get("/tracking-policy")
def get_policy(user: Admin, db: Db) -> TrackingPolicy:
    return policy.load(db)


@router.put("/tracking-policy")
def put_policy(body: TrackingPolicy, request: Request, user: Admin, db: Db) -> TrackingPolicy:
    before = policy.load(db)
    policy.save(db, body, user)
    _audit(
        db,
        request,
        user,
        "TRACKING_POLICY_CHANGED",
        "app_configuration",
        policy.KEY,
        before=before.model_dump(),
        after=body.model_dump(),
    )
    return body


# Users


def _role(user: User) -> str | None:
    codes = {role.role_code for role in user.roles}
    return next((code for code in ("ADMIN", "MANAGER", "ENGINEER") if code in codes), None)


def _user_out(user: User, region_ids: list[uuid.UUID]) -> dict[str, Any]:
    engineer = user.engineer
    return {
        "user_id": user.user_id,
        "username": user.username,
        "display_name": user.display_name,
        "role": _role(user),
        "status": user.status,
        "employee_code": engineer.employee_code if engineer else None,
        "engineer_type": engineer.engineer_type if engineer else None,
        "region_id": engineer.region_id if engineer else None,
        "region_ids": region_ids,
    }


def _managed(db: Session, user_id: uuid.UUID) -> list[uuid.UUID]:
    query = select(ManagerRegion.region_id).where(ManagerRegion.user_id == user_id)
    return sorted(db.scalars(query))


def _check_regions(db: Session, ids: set[uuid.UUID]) -> None:
    found = db.scalar(select(func.count()).where(Region.region_id.in_(ids)))
    if found != len(ids):
        raise ApiError(422, "UNKNOWN_REGION", "A chosen region does not exist any more.")


def _set_managed(db: Session, user: User, region_ids: list[uuid.UUID]) -> None:
    ids = set(region_ids)
    if not ids:
        raise ApiError(
            422, "REGION_REQUIRED", "Choose at least one region. It decides whom a manager sees."
        )
    _check_regions(db, ids)
    db.execute(delete(ManagerRegion).where(ManagerRegion.user_id == user.user_id))
    db.add_all(ManagerRegion(user_id=user.user_id, region_id=region_id) for region_id in ids)
    db.flush()


@router.get("/users")
def list_users(user: Admin, db: Db) -> dict[str, Any]:
    managed: dict[uuid.UUID, list[uuid.UUID]] = {}
    for row in db.scalars(select(ManagerRegion).order_by(ManagerRegion.region_id)):
        managed.setdefault(row.user_id, []).append(row.region_id)
    users = db.scalars(
        select(User)
        .options(selectinload(User.roles), selectinload(User.engineer))
        .order_by(User.display_name, User.username)
    )
    return {"items": [_user_out(row, managed.get(row.user_id, [])) for row in users]}


@router.post("/users", status_code=201)
def create_user(body: NewUser, request: Request, actor: Admin, db: Db) -> dict[str, Any]:
    if body.role == "ENGINEER" and body.employee_code is None:
        raise ApiError(422, "EMPLOYEE_CODE_REQUIRED", "Enter the engineer's employee code.")
    user = User(
        user_id=uuid.uuid4(),
        username=body.username,
        display_name=body.display_name,
        password_hash=hash_password(body.password),
        roles=[db.scalars(select(Role).where(Role.role_code == body.role)).one()],
    )
    if body.role == "ENGINEER":
        if body.region_id:
            _check_regions(db, {body.region_id})
        user.engineer = Engineer(
            employee_code=body.employee_code,
            engineer_type=body.engineer_type,
            region_id=body.region_id,
        )
    with _unique(db):
        db.add(user)
    if body.role == "MANAGER":
        _set_managed(db, user, body.region_ids)
    _audit(
        db,
        request,
        actor,
        "USER_CREATED",
        "user",
        user.user_id,
        **body.model_dump(mode="json", exclude={"password"}, exclude_none=True),
    )
    return _user_out(user, _managed(db, user.user_id))


@router.patch("/users/{user_id}")
def change_user(
    user_id: uuid.UUID, body: UserChange, request: Request, actor: Admin, db: Db
) -> dict[str, Any]:
    user = db.scalar(
        select(User)
        .where(User.user_id == user_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    if user is None:
        raise ApiError(404, "USER_NOT_FOUND", "User was not found.")
    sent = body.model_dump(exclude_unset=True)
    profile = {k: sent[k] for k in ("employee_code", "engineer_type", "region_id") if k in sent}
    if profile and user.engineer is None:
        raise ApiError(422, "NOT_AN_ENGINEER", "This account is not an engineer.")
    if "region_ids" in sent and _role(user) != "MANAGER":
        raise ApiError(422, "NOT_A_MANAGER", "This account is not a manager.")
    # Also ensures that one administrator always remains.
    if sent.get("status") == "DISABLED" and user.user_id == actor.user_id:
        raise ApiError(409, "OWN_ACCOUNT", "You cannot disable your own account.")

    before = _user_out(user, _managed(db, user_id))
    if profile.get("region_id"):
        _check_regions(db, {profile["region_id"]})
    with _unique(db):
        for key, value in profile.items():
            setattr(user.engineer, key, value)
        if "display_name" in sent:
            user.display_name = sent["display_name"]
        if "status" in sent:
            user.status = sent["status"]
            if user.engineer:
                user.engineer.status = "ACTIVE" if user.status == "ACTIVE" else "INACTIVE"
        if "password" in sent:
            user.password_hash = hash_password(sent["password"])
        user.updated_at = datetime.now(UTC)
    if "region_ids" in sent:
        _set_managed(db, user, sent["region_ids"])
    if "password" in sent or user.status == "DISABLED":
        _sign_out(db, user_id)

    after = _user_out(user, _managed(db, user_id))
    changed = [key for key in after if after[key] != before[key]]
    _audit(
        db,
        request,
        actor,
        "USER_CHANGED",
        "user",
        user_id,
        before={key: _plain(before[key]) for key in changed},
        after={key: _plain(after[key]) for key in changed},
        password_reset="password" in sent,
    )
    return after


def _plain(value: Any) -> Any:
    """A value the audit log's JSON column can hold."""
    if isinstance(value, list):
        return [str(item) for item in value]
    return str(value) if isinstance(value, uuid.UUID) else value


# Regions


def _region_out(region: Region) -> dict[str, Any]:
    return {
        "region_id": region.region_id,
        "region_code": region.region_code,
        "region_name": region.region_name,
        "parent_region_id": region.parent_region_id,
    }


@router.get("/regions")
def list_regions(user: Admin, db: Db) -> dict[str, Any]:
    regions = db.scalars(select(Region).order_by(Region.region_name, Region.region_code))
    return {"items": [_region_out(region) for region in regions]}


@router.post("/regions", status_code=201)
def create_region(body: RegionBody, request: Request, actor: Admin, db: Db) -> dict[str, Any]:
    if body.parent_region_id:
        _check_regions(db, {body.parent_region_id})
    region = Region(region_id=uuid.uuid4(), **body.model_dump())
    with _unique(db):
        db.add(region)
    _audit(
        db,
        request,
        actor,
        "REGION_CREATED",
        "region",
        region.region_id,
        **body.model_dump(mode="json"),
    )
    return _region_out(region)


@router.put("/regions/{region_id}")
def change_region(
    region_id: uuid.UUID, body: RegionBody, request: Request, actor: Admin, db: Db
) -> dict[str, Any]:
    # All of them, so that two moves at the same moment cannot form a circle together.
    regions = {
        region.region_id: region
        for region in db.scalars(select(Region).order_by(Region.region_id).with_for_update())
    }
    region = regions.get(region_id)
    if region is None:
        raise ApiError(404, "REGION_NOT_FOUND", "Region was not found.")
    if body.parent_region_id and body.parent_region_id not in regions:
        raise ApiError(422, "UNKNOWN_REGION", "A chosen region does not exist any more.")
    above = body.parent_region_id
    while above:
        if above == region_id:
            raise ApiError(
                422, "REGION_CIRCLE", "A region cannot be placed below itself or its own subregion."
            )
        above = regions[above].parent_region_id
    before = {key: _plain(value) for key, value in _region_out(region).items()}
    with _unique(db):
        for key, value in body.model_dump().items():
            setattr(region, key, value)
    _audit(
        db,
        request,
        actor,
        "REGION_CHANGED",
        "region",
        region_id,
        before=before,
        after=body.model_dump(mode="json"),
    )
    return _region_out(region)


# Phones

_DEVICES = (
    select(
        Device.device_id,
        Device.manufacturer,
        Device.model,
        Device.android_version,
        Device.app_version,
        Device.registered_at,
        Device.last_seen_at,
        Device.pending_records,
        Device.status,
        User.display_name.label("engineer"),
        Engineer.employee_code,
    )
    .join(Engineer, Engineer.engineer_id == Device.engineer_id)
    .join(User, User.user_id == Engineer.user_id)
)


@router.get("/devices")
def list_devices(user: Admin, db: Db) -> dict[str, Any]:
    """Every phone ever registered, including deactivated ones."""
    rows = db.execute(_DEVICES.order_by(User.display_name, Device.registered_at.desc()))
    return {"items": [dict(row) for row in rows.mappings()]}


@router.patch("/devices/{device_id}")
def change_device(
    device_id: uuid.UUID, body: DeviceChange, request: Request, actor: Admin, db: Db
) -> dict[str, Any]:
    """Deactivate a lost or replaced phone, or allow it again.

    Sign-ins belong to a person, not to a phone, so deactivating signs the engineer out everywhere.
    Otherwise whoever holds the phone could keep using its stored sign-in.
    """
    device = db.scalar(select(Device).where(Device.device_id == device_id).with_for_update())
    if device is None:
        raise ApiError(404, "DEVICE_NOT_FOUND", "Phone was not found.")
    if device.status != body.status:
        device.status = body.status
        db.flush()
        if body.status == "REVOKED":
            _sign_out(db, db.get(Engineer, device.engineer_id).user_id)
        _audit(
            db,
            request,
            actor,
            "DEVICE_DEACTIVATED" if body.status == "REVOKED" else "DEVICE_REACTIVATED",
            "device",
            device_id,
            engineer_id=str(device.engineer_id),
        )
    return dict(db.execute(_DEVICES.where(Device.device_id == device_id)).mappings().one())
