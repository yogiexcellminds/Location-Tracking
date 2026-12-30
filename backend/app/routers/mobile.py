"""Endpoints the phone uses. Every one is limited to the signed-in engineer's own records."""

import uuid
from collections.abc import Callable
from datetime import UTC, datetime
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Header, Query, Request, Response
from pydantic import BaseModel, ValidationError
from sqlalchemy import Select, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.config import get_settings
from app.db import DB
from app.errors import ApiError
from app.models import (
    AppErrorLog,
    AuditLog,
    Device,
    DeviceEvent,
    Engineer,
    GpsPoint,
    SyncBatch,
    TrackingSession,
    TripPhoto,
)
from app.schemas import (
    Batch,
    BatchResult,
    DeviceRegistered,
    DeviceRegistration,
    EventIn,
    Heartbeat,
    LogIn,
    PointBatch,
    PointIn,
    RecordResult,
    SessionEnd,
    SessionOut,
    SessionStart,
    TripName,
)
from app.security import current_engineer
from app.services import alerts, photos, policy, reports, routes, summaries

router = APIRouter(tags=["mobile"])

CurrentEngineer = Annotated[Engineer, Depends(current_engineer)]
Db = Annotated[Session, DB]
BatchId = Annotated[uuid.UUID, Header(alias="Idempotency-Key")]


@router.get("/mobile/configuration")
def configuration(engineer: CurrentEngineer, db: Db) -> dict[str, Any]:
    rules = policy.load(db)
    return {
        "interval_seconds": rules.interval_seconds,
        "foot_interval_seconds": rules.foot_interval_seconds,
        "interval_options": policy.INTERVALS,
        "photo_id": engineer.photo_id,
    }


@router.post("/devices/register")
def register_device(
    body: DeviceRegistration, engineer: CurrentEngineer, db: Db
) -> DeviceRegistered:
    values = body.model_dump()
    created_id = db.scalar(
        insert(Device)
        .values(device_id=uuid.uuid4(), engineer_id=engineer.engineer_id, **values)
        .on_conflict_do_nothing(index_elements=["device_key"])
        .returning(Device.device_id)
    )
    device = db.scalars(
        select(Device).where(Device.device_key == body.device_key).with_for_update()
    ).one()
    if device.status == "REVOKED":
        raise ApiError(403, "DEVICE_REVOKED", "This device has been deactivated.")
    if created_id or device.engineer_id != engineer.engineer_id:
        db.add(
            AuditLog(
                actor_user_id=engineer.user_id,
                action="DEVICE_REGISTERED" if created_id else "DEVICE_REASSIGNED",
                entity_type="device",
                entity_id=str(device.device_id),
                details={"previous_engineer_id": None if created_id else str(device.engineer_id)},
            )
        )
    for key, value in values.items():
        setattr(device, key, value)
    device.engineer_id = engineer.engineer_id
    device.last_seen_at = datetime.now(UTC)
    return DeviceRegistered(device_id=device.device_id)


def _own_device(db: Session, engineer: Engineer, device_id: uuid.UUID) -> Device:
    """Lock and return the device, if this engineer uses it now or used it before.

    A shared phone can still hold records of its previous engineer, who must be able to upload them.
    """
    device = db.scalar(select(Device).where(Device.device_id == device_id).with_for_update())
    if device is None or (
        device.engineer_id != engineer.engineer_id
        and not db.scalar(
            select(TrackingSession.session_id)
            .where(
                TrackingSession.device_id == device_id,
                TrackingSession.engineer_id == engineer.engineer_id,
            )
            .limit(1)
        )
    ):
        raise ApiError(404, "DEVICE_NOT_FOUND", "Device is not registered to this engineer.")
    if device.status == "REVOKED":
        raise ApiError(403, "DEVICE_REVOKED", "This device has been deactivated.")
    return device


def _own_session(db: Session, engineer: Engineer, session_id: uuid.UUID) -> TrackingSession | None:
    session = db.get(TrackingSession, session_id)
    return session if session and session.engineer_id == engineer.engineer_id else None


@router.post("/devices/heartbeat", status_code=204)
def heartbeat(body: Heartbeat, engineer: CurrentEngineer, db: Db) -> None:
    device = _own_device(db, engineer, body.device_id)
    device.last_seen_at = datetime.now(UTC)
    device.app_version = body.app_version
    device.android_version = body.android_version
    device.battery_percent = body.battery_percent
    device.pending_records = body.pending_records


@router.post("/tracking/sessions")
def start_session(body: SessionStart, engineer: CurrentEngineer, db: Db) -> SessionOut:
    device = _own_device(db, engineer, body.device_id)
    db.execute(
        insert(TrackingSession)
        .values(engineer_id=engineer.engineer_id, status="ACTIVE", **body.model_dump())
        .on_conflict_do_nothing(index_elements=["session_id"])
    )
    session = _own_session(db, engineer, body.session_id)
    if session is None:
        raise ApiError(409, "SESSION_CONFLICT", "Session belongs to another engineer.")
    device.last_seen_at = datetime.now(UTC)
    return SessionOut.model_validate(session)


@router.patch("/tracking/sessions/{session_id}")
def end_session(
    session_id: uuid.UUID, body: SessionEnd, engineer: CurrentEngineer, db: Db
) -> SessionOut:
    session = _own_session(db, engineer, session_id)
    if session is None:
        raise ApiError(404, "SESSION_NOT_FOUND", "Tracking session was not found.")
    _own_device(db, engineer, session.device_id)
    if session.status != "ENDED":
        # A clock corrected during the trip can put the end before the start.
        session.ended_at = max(body.ended_at, session.started_at)
        session.status = "ENDED"
        db.flush()
        summaries.recalculate(db, session, policy.load(db))
        routes.request(db, session)
    return SessionOut.model_validate(session)


def _own(engineer: Engineer) -> Select:
    return select(Engineer.engineer_id).where(Engineer.engineer_id == engineer.engineer_id)


@router.get("/mobile/trips")
def list_own_trips(
    engineer: CurrentEngineer,
    db: Db,
    limit: Annotated[int, Query(ge=1, le=100)] = 30,
    offset: Annotated[int, Query(ge=0, le=10_000_000)] = 0,
) -> dict[str, Any]:
    # One more than asked for tells whether there is another page.
    query = reports.trips(_own(engineer)).limit(limit + 1).offset(offset)
    rows = [dict(row) for row in db.execute(query).mappings()]
    return {"items": rows[:limit], "more": len(rows) > limit}


@router.get("/mobile/trips/{trip_id}")
def get_own_trip(trip_id: uuid.UUID, engineer: CurrentEngineer, db: Db) -> dict[str, Any]:
    trip = db.execute(reports.trip(_own(engineer), trip_id)).mappings().first()
    if trip is None:
        raise ApiError(404, "TRIP_NOT_FOUND", "Trip was not found.")
    south, west, north, east = db.execute(reports.trip_area(trip_id)).one()
    return {
        **trip,
        **db.execute(reports.trip_point_counts(trip_id)).mappings().one(),
        # Lets the phone show the right part of the map before it has the route.
        "area": None if south is None else [[south, west], [north, east]],
        "map": _map(),
        "matching": routes.state(db, trip_id),
        "photos": [dict(row) for row in db.execute(reports.trip_photos(trip_id)).mappings()],
    }


def _own_trip(db: Session, engineer: Engineer, trip_id: uuid.UUID) -> TrackingSession:
    trip = _own_session(db, engineer, trip_id)
    if trip is None:
        raise ApiError(404, "TRIP_NOT_FOUND", "Trip was not found.")
    return trip


@router.patch("/mobile/trips/{trip_id}", status_code=204)
def rename_trip(trip_id: uuid.UUID, body: TripName, engineer: CurrentEngineer, db: Db) -> None:
    """Changes only the name: nothing is recalculated."""
    _own_trip(db, engineer, trip_id).name = body.name


async def _content(request: Request) -> bytes:
    return await request.body()


Content = Annotated[bytes, Depends(_content)]


def _check_unused(db: Session, photo_id: uuid.UUID) -> None:
    """The ID names a file, which must not replace somebody else's."""
    if db.get(TripPhoto, photo_id) or db.scalar(
        select(Engineer.engineer_id).where(Engineer.photo_id == photo_id)
    ):
        raise ApiError(409, "PHOTO_CONFLICT", "The photo is already in use.")


@router.put("/mobile/trips/{trip_id}/photos/{photo_id}", status_code=204)
def add_trip_photo(
    trip_id: uuid.UUID, photo_id: uuid.UUID, engineer: CurrentEngineer, db: Db, content: Content
) -> None:
    """Sending the same photo again changes nothing, and does not bring back a deleted one."""
    _own_trip(db, engineer, trip_id)
    # One photo of a trip at a time, so that two together cannot pass the limit.
    db.execute(
        select(TrackingSession.session_id)
        .where(TrackingSession.session_id == trip_id)
        .with_for_update()
    )
    known = db.get(TripPhoto, photo_id)
    if known:
        if known.session_id != trip_id:
            raise ApiError(409, "PHOTO_CONFLICT", "The photo belongs to another trip.")
        return
    _check_unused(db, photo_id)
    count = db.scalar(
        select(func.count()).where(TripPhoto.session_id == trip_id, TripPhoto.deleted_at.is_(None))
    )
    if count >= photos.MAX_PER_TRIP:
        raise ApiError(409, "TOO_MANY_PHOTOS", f"A trip has at most {photos.MAX_PER_TRIP} photos.")
    size = photos.save(photo_id, content)
    db.add(
        TripPhoto(
            photo_id=photo_id,
            session_id=trip_id,
            engineer_id=engineer.engineer_id,
            width=size.width,
            height=size.height,
            size_bytes=size.bytes,
        )
    )


def _own_photo(db: Session, engineer: Engineer, photo_id: uuid.UUID) -> TripPhoto:
    photo = db.get(TripPhoto, photo_id)
    if photo is None or photo.engineer_id != engineer.engineer_id or photo.deleted_at:
        raise photos.not_found()
    return photo


@router.get("/mobile/photos/{photo_id}", response_class=Response)
def get_own_photo(
    photo_id: uuid.UUID, engineer: CurrentEngineer, db: Db, small: bool = False
) -> Response:
    if photo_id != engineer.photo_id:
        _own_photo(db, engineer, photo_id)
    return photos.reply(photo_id, small)


@router.delete("/mobile/photos/{photo_id}", status_code=204)
def delete_own_photo(photo_id: uuid.UUID, engineer: CurrentEngineer, db: Db) -> None:
    _own_photo(db, engineer, photo_id).deleted_at = datetime.now(UTC)
    photos.delete(photo_id)


@router.put("/mobile/profile/photo/{photo_id}", status_code=204)
def set_profile_photo(
    photo_id: uuid.UUID, engineer: CurrentEngineer, db: Db, content: Content
) -> None:
    old = engineer.photo_id
    if photo_id == old:
        return
    _check_unused(db, photo_id)
    photos.save(photo_id, content)
    engineer.photo_id = photo_id
    if old:
        photos.delete(old)


@router.delete("/mobile/profile/photo", status_code=204)
def remove_profile_photo(engineer: CurrentEngineer, db: Db) -> None:
    if engineer.photo_id:
        photos.delete(engineer.photo_id)
        engineer.photo_id = None


def _map() -> dict[str, str]:
    settings = get_settings()
    return {"tile_url": settings.map_tile_url, "attribution": settings.map_attribution}


@router.get("/mobile/trips/{trip_id}/route")
def get_own_route(
    trip_id: uuid.UUID, engineer: CurrentEngineer, db: Db, original: bool = False
) -> dict[str, Any]:
    """The route as lines of [latitude, longitude], a new line wherever it is unknown.

    `kinds` says for each line whether it follows roads and paths (MATCHED) or the recorded points
    (GPS). Lines that touch belong together. `original` asks for the recorded points only.
    Points that do not change what is drawn are left out: a day has thousands.
    """
    if _own_session(db, engineer, trip_id) is None:
        raise ApiError(404, "TRIP_NOT_FOUND", "Trip was not found.")
    return {**routes.drawn(db, trip_id, original=original), "map": _map()}


def _ingest(
    db: Session,
    batch_id: uuid.UUID,
    device: Device,
    kind: str,
    raw_records: list[dict[str, Any]],
    schema: type[BaseModel],
    store: Callable[[Any], RecordResult],
) -> BatchResult:
    limit = get_settings().max_batch_records
    if len(raw_records) > limit:
        raise ApiError(413, "BATCH_TOO_LARGE", f"A batch can hold at most {limit} records.")
    results = []
    for raw in raw_records:
        try:
            results.append(store(schema.model_validate(raw)))
        except ValidationError as exc:
            first = exc.errors()[0]
            field = ".".join(map(str, first["loc"])) or "record"
            record_id = raw.get("client_record_id")
            results.append(
                RecordResult(
                    client_record_id=record_id if isinstance(record_id, str) else None,
                    status="REJECTED",
                    reason=f"{field}: {first['msg']}",
                )
            )
    now = datetime.now(UTC)
    accepted = sum(r.status == "ACCEPTED" for r in results)
    rejected = len(results) - accepted
    status = "ACCEPTED" if not rejected else "PARTIALLY_ACCEPTED" if accepted else "REJECTED"
    reasons = sorted({r.reason for r in results if r.reason})
    db.execute(
        insert(SyncBatch)
        .values(
            batch_id=batch_id,
            device_id=device.device_id,
            kind=kind,
            completed_at=now,
            item_count=len(results),
            accepted_count=accepted,
            rejected_count=rejected,
            status=status,
            error_summary="; ".join(reasons)[:1000] or None,
        )
        .on_conflict_do_nothing(index_elements=["batch_id"])
    )
    device.last_seen_at = device.last_sync_at = now
    return BatchResult(
        batch_id=batch_id,
        status=status,
        received_count=len(results),
        accepted_count=accepted,
        rejected_count=rejected,
        results=results,
    )


def _accepted(record_id: uuid.UUID, inserted: Any) -> RecordResult:
    return RecordResult(
        client_record_id=str(record_id), status="ACCEPTED", duplicate=inserted is None
    )


@router.post("/locations/batch")
def upload_locations(
    body: PointBatch, batch_id: BatchId, engineer: CurrentEngineer, db: Db
) -> BatchResult:
    device = _own_device(db, engineer, body.device_id)
    session = _own_session(db, engineer, body.session_id)
    if session is None or session.device_id != device.device_id:
        raise ApiError(404, "SESSION_NOT_FOUND", "Tracking session was not found.")

    def store(record: PointIn) -> RecordResult:
        inserted = db.scalar(
            insert(GpsPoint)
            .values(
                location_id=uuid.uuid4(),
                session_id=session.session_id,
                engineer_id=engineer.engineer_id,
                device_id=device.device_id,
                **record.model_dump(),
            )
            .on_conflict_do_nothing(index_elements=["client_record_id"])
            .returning(GpsPoint.location_id)
        )
        if inserted:
            new.append(record.event_time)
        return _accepted(record.client_record_id, inserted)

    new: list[datetime] = []
    result = _ingest(db, batch_id, device, "LOCATIONS", body.records, PointIn, store)
    if new:
        summaries.recalculate(db, session, policy.load(db), min(new))
        routes.request(db, session, min(new))
    return result


@router.post("/device-events/batch")
def upload_events(body: Batch, batch_id: BatchId, engineer: CurrentEngineer, db: Db) -> BatchResult:
    device = _own_device(db, engineer, body.device_id)

    def store(record: EventIn) -> RecordResult:
        if record.session_id and _own_session(db, engineer, record.session_id) is None:
            return RecordResult(
                client_record_id=str(record.client_record_id),
                status="REJECTED",
                reason="session_id: unknown session",
            )
        event = db.scalar(
            insert(DeviceEvent)
            .values(
                event_id=uuid.uuid4(),
                client_event_id=record.client_record_id,
                engineer_id=engineer.engineer_id,
                device_id=device.device_id,
                **record.model_dump(exclude={"client_record_id"}),
            )
            .on_conflict_do_nothing(index_elements=["client_event_id"])
            .returning(DeviceEvent)
        )
        if event and (alert := alerts.alert_for(event)):
            db.add(alert)
        return _accepted(record.client_record_id, event)

    return _ingest(db, batch_id, device, "EVENTS", body.records, EventIn, store)


@router.post("/application-logs/batch")
def upload_logs(body: Batch, batch_id: BatchId, engineer: CurrentEngineer, db: Db) -> BatchResult:
    device = _own_device(db, engineer, body.device_id)

    def store(record: LogIn) -> RecordResult:
        inserted = db.scalar(
            insert(AppErrorLog)
            .values(
                error_id=uuid.uuid4(),
                client_event_id=record.client_record_id,
                engineer_id=engineer.engineer_id,
                device_id=device.device_id,
                **record.model_dump(exclude={"client_record_id"}),
            )
            .on_conflict_do_nothing(index_elements=["client_event_id"])
            .returning(AppErrorLog.error_id)
        )
        return _accepted(record.client_record_id, inserted)

    return _ingest(db, batch_id, device, "LOGS", body.records, LogIn, store)
