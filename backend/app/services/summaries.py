"""Recalculates a session's points and the daily summaries they feed."""

import uuid
from datetime import UTC, date, datetime, time, timedelta

from sqlalchemy import select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import DailySummary, GpsPoint, TrackingSession
from app.services import gps
from app.services.policy import TrackingPolicy


def recalculate(db: Session, session: TrackingSession, policy: TrackingPolicy) -> None:
    """Late or out-of-order uploads can change earlier results, so the whole session is redone.

    The caller must hold the device row lock, which serialises recalculation per device.
    """
    points = db.scalars(
        select(GpsPoint)
        .where(GpsPoint.session_id == session.session_id)
        .order_by(GpsPoint.event_time, GpsPoint.client_record_id)
    ).all()
    changes = []
    for point, result in zip(points, gps.assess(points, policy), strict=True):
        new = {
            "validation_status": result.status,
            "rejection_reason": result.reason,
            "segment_distance_m": result.segment_distance_m,
            "gap_before": result.gap_before,
        }
        if any(getattr(point, key) != value for key, value in new.items()):
            changes.append({"location_id": point.location_id, **new})
    if changes:
        db.execute(update(GpsPoint), changes)

    tz = get_settings().tz
    # A future-dated point must not create a summary for a day that has not happened.
    days = {
        p.event_time.astimezone(tz).date()
        for p in points
        if p.rejection_reason != "FUTURE_TIMESTAMP"
    }
    days.add(session.started_at.astimezone(tz).date())
    if session.ended_at:
        days.add(session.ended_at.astimezone(tz).date())
    for day in days:
        _summarise_day(db, session.engineer_id, session.device_id, day)


def _summarise_day(db: Session, engineer_id: uuid.UUID, device_id: uuid.UUID, day: date) -> None:
    tz = get_settings().tz
    day_start = datetime.combine(day, time.min, tz).astimezone(UTC)
    day_end = datetime.combine(day + timedelta(days=1), time.min, tz).astimezone(UTC)
    points = db.execute(
        select(
            GpsPoint.session_id,
            GpsPoint.event_time,
            GpsPoint.validation_status,
            GpsPoint.segment_distance_m,
        ).where(
            GpsPoint.engineer_id == engineer_id,
            GpsPoint.device_id == device_id,
            GpsPoint.event_time >= day_start,
            GpsPoint.event_time < day_end,
        )
    ).all()
    accepted: dict[uuid.UUID, list[datetime]] = {}
    latest: dict[uuid.UUID, datetime] = {}
    for p in points:
        latest[p.session_id] = max(latest.get(p.session_id, p.event_time), p.event_time)
        if p.validation_status == "ACCEPTED":
            accepted.setdefault(p.session_id, []).append(p.event_time)

    expected = successful = 0
    sessions = db.scalars(
        select(TrackingSession).where(
            TrackingSession.engineer_id == engineer_id,
            TrackingSession.device_id == device_id,
            TrackingSession.started_at < day_end,
            (TrackingSession.ended_at.is_(None)) | (TrackingSession.ended_at >= day_start),
        )
    )
    for s in sessions:
        # An open session is measured up to its newest point; silence after that is reported by
        # the interruption alert, and is included here once the session ends.
        end = s.ended_at or latest.get(s.session_id)
        if end is None:
            continue
        e, ok = gps.interval_counts(
            max(s.started_at, day_start),
            min(end, day_end),
            s.interval_seconds,
            accepted.get(s.session_id, []),
        )
        expected += e
        successful += ok

    values = {
        "total_distance_m": sum(p.segment_distance_m for p in points),
        "valid_points": sum(len(times) for times in accepted.values()),
        "rejected_points": sum(p.validation_status != "ACCEPTED" for p in points),
        "expected_intervals": expected,
        "successful_intervals": successful,
        "algorithm_version": gps.ALGORITHM_VERSION,
        "updated_at": datetime.now(UTC),
    }
    db.execute(
        insert(DailySummary)
        .values(
            summary_id=uuid.uuid4(),
            engineer_id=engineer_id,
            device_id=device_id,
            summary_date=day,
            **values,
        )
        .on_conflict_do_update(
            index_elements=["engineer_id", "device_id", "summary_date"], set_=values
        )
    )
