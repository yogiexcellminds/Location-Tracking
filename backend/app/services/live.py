"""Where every engineer is now, or was last seen."""

from datetime import UTC, datetime
from typing import Any

from sqlalchemy import Select, and_, func, literal_column, select, true
from sqlalchemy.orm import Session

from app.models import DailySummary, Device, Engineer, GpsPoint, Region, TrackingSession, User
from app.services.days import today
from app.services.reports import trip_name

# Twice the interval, because one location can be late, and time for a slow connection.
GRACE_SECONDS = 30


def fresh_seconds(interval_seconds: int) -> int:
    """How old a position may be and still count as live."""
    return 2 * interval_seconds + GRACE_SECONDS


def positions(
    db: Session, who: Select, now: datetime | None = None, *, tracking: bool = False
) -> list[dict[str, Any]]:
    """One row per active engineer, or only those with a trip in progress if `tracking`.

    `status` is one of:

    NOT_TRACKING  no trip is in progress
    OFFLINE       a trip is in progress, but no usable location arrived lately
    MOVING        distance was counted lately; drift of a standing phone is not
    STOPPED       live, without movement
    """
    now = now or datetime.now(UTC)
    trip = (
        select(
            TrackingSession.session_id,
            trip_name().label("name"),
            TrackingSession.interval_seconds,
            TrackingSession.started_at,
            Device.last_sync_at,
            TrackingSession.assessed["centre"].label("centre"),
        )
        .join(Device, Device.device_id == TrackingSession.device_id)
        .where(
            TrackingSession.engineer_id == Engineer.engineer_id,
            TrackingSession.status == "ACTIVE",
            Device.status == "ACTIVE",
        )
        .order_by(TrackingSession.started_at.desc())
        .limit(1)
        .lateral("trip")
    )
    latest = (
        select(
            GpsPoint.session_id,
            GpsPoint.event_time,
            GpsPoint.received_at,
            GpsPoint.latitude,
            GpsPoint.longitude,
            GpsPoint.accuracy_m,
            GpsPoint.speed_mps,
            GpsPoint.battery_percent,
        )
        .where(
            GpsPoint.engineer_id == Engineer.engineer_id,
            # A fake, impossible or very rough location is never shown.
            GpsPoint.validation_status == "ACCEPTED",
        )
        .order_by(GpsPoint.event_time.desc())
        .limit(1)
        .lateral("latest")
    )
    second = literal_column("interval '1 second'")
    recent_movement = (
        select(func.coalesce(func.sum(GpsPoint.segment_distance_m), 0))
        .where(
            GpsPoint.session_id == latest.c.session_id,
            GpsPoint.event_time
            > latest.c.event_time - func.greatest(60, 2 * trip.c.interval_seconds) * second,
        )
        .scalar_subquery()
    )
    distance = (
        select(func.coalesce(func.sum(DailySummary.total_distance_m), 0))
        .where(
            DailySummary.engineer_id == Engineer.engineer_id,
            DailySummary.summary_date == today(),
        )
        .scalar_subquery()
    )
    rows = db.execute(
        select(
            Engineer.engineer_id,
            User.display_name.label("engineer"),
            Engineer.employee_code,
            Region.region_name.label("region"),
            Engineer.region_id,
            Engineer.photo_id,
            trip.c.session_id.label("trip_id"),
            trip.c.name.label("trip_name"),
            trip.c.started_at.label("trip_started_at"),
            trip.c.interval_seconds,
            trip.c.last_sync_at,
            trip.c.centre,
            latest.c.session_id.label("position_trip_id"),
            latest.c.event_time.label("recorded_at"),
            latest.c.received_at,
            latest.c.latitude,
            latest.c.longitude,
            latest.c.accuracy_m,
            latest.c.speed_mps,
            latest.c.battery_percent,
            distance.label("today_distance_m"),
            recent_movement.label("recent_movement_m"),
        )
        .select_from(Engineer)
        .join(User, User.user_id == Engineer.user_id)
        .outerjoin(Region, Region.region_id == Engineer.region_id)
        .join(trip, true(), isouter=not tracking)
        .outerjoin(latest, true())
        .where(and_(Engineer.engineer_id.in_(who), Engineer.status == "ACTIVE"))
        .order_by(User.display_name, Engineer.employee_code)
    ).mappings()
    return [_with_status(dict(row), now) for row in rows]


def _with_status(row: dict[str, Any], now: datetime) -> dict[str, Any]:
    moved = row.pop("recent_movement_m")
    synced = row.pop("last_sync_at")
    centre = row.pop("centre")
    of_trip = row.pop("position_trip_id") == row["trip_id"]
    if of_trip and centre:
        # Standing still on foot: the middle, not the latest drift. See services/foot.py.
        row["latitude"], row["longitude"], _ = centre
    if row["trip_id"] is None:
        return row | {"status": "NOT_TRACKING", "live": False, "connected": False}
    limit = fresh_seconds(row["interval_seconds"])
    connected = synced is not None and (now - synced).total_seconds() <= limit
    live = bool(
        of_trip and row["recorded_at"] and (now - row["recorded_at"]).total_seconds() <= limit
    )
    status = "OFFLINE" if not live else "MOVING" if moved > 0 else "STOPPED"
    # Connected but offline: the phone reports, but has no usable location, such as indoors.
    return row | {"status": status, "live": live, "connected": connected}
