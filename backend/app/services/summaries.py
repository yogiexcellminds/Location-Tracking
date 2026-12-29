"""Recalculates a session's points and the daily summaries they feed."""

import uuid
from datetime import UTC, date, datetime, timedelta

from sqlalchemy import func, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import DailySummary, GpsPoint, TrackingSession
from app.services import gps
from app.services.days import day_start as start_of
from app.services.policy import TrackingPolicy

# What gps.Assessor remembers, and the settings its results depend on.
_KEPT = ("previous", "anchor", "unconfirmed")
_RULES = {
    "max_accuracy_m",
    "stationary_radius_m",
    "max_speed_mps",
    "gap_threshold_seconds",
    "max_future_skew_seconds",
}


def recalculate(
    db: Session,
    session: TrackingSession,
    policy: TrackingPolicy,
    since: datetime | None = None,
) -> None:
    """Assess a session's points and bring its days up to date.

    With `since`, the time of the earliest new point, only what is new is assessed if everything
    before it already was, under the same policy. Phones upload every few seconds, so repeating a
    whole trip each time would be far too slow. Late or out-of-order points can change earlier
    results: then, and without `since`, the whole session is redone.

    The caller must hold the device row lock, which serialises recalculation per device.
    """
    # Engineers choose their own interval, so the policy's check that a gap is at least two of them
    # does not cover it. Without this, every point of a slow trip would be a gap: no distance.
    gap = max(policy.gap_threshold_seconds, 2 * session.interval_seconds)
    policy = policy.model_copy(update={"gap_threshold_seconds": gap})
    rules = policy.model_dump(include=_RULES) | {"version": gps.ALGORITHM_VERSION}
    done = session.assessed
    until = datetime.fromisoformat(done["until"]) if done else None
    continues = since and until and since > until and done["rules"] == rules
    query = select(GpsPoint).where(GpsPoint.session_id == session.session_id)
    if continues:
        query = query.where(GpsPoint.event_time > until)
        kept = {key: done[key] and db.get(GpsPoint, uuid.UUID(done[key])) for key in _KEPT}
        assessor = gps.Assessor(policy, **kept)
    else:
        assessor = gps.Assessor(policy)
    points = db.scalars(query.order_by(GpsPoint.event_time, GpsPoint.client_record_id)).all()
    results = {p.location_id: (p, result) for point in points for p, result in assessor.add(point)}
    changes = []
    for point, result in results.values():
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
    if points:
        session.assessed = {
            "until": points[-1].event_time.isoformat(),
            "rules": rules,
            **{key: _id(getattr(assessor, key)) for key in _KEPT},
        }

    tz = get_settings().tz
    # A future-dated point must not create a summary for a day that has not happened.
    days = {
        p.event_time.astimezone(tz).date()
        for p, result in results.values()
        if result.reason != "FUTURE_TIMESTAMP"
    }
    days.add(session.started_at.astimezone(tz).date())
    if session.ended_at:
        days.add(session.ended_at.astimezone(tz).date())
    for day in days:
        _summarise_day(db, session.engineer_id, session.device_id, day)


def _id(point: GpsPoint | None) -> str | None:
    return str(point.location_id) if point else None


def _summarise_day(db: Session, engineer_id: uuid.UUID, device_id: uuid.UUID, day: date) -> None:
    day_start = start_of(day)
    day_end = start_of(day + timedelta(days=1))
    of_day = (
        GpsPoint.engineer_id == engineer_id,
        GpsPoint.device_id == device_id,
        GpsPoint.event_time >= day_start,
        GpsPoint.event_time < day_end,
    )
    used = GpsPoint.validation_status == "ACCEPTED"
    # The database adds up: a day can hold thousands of points and this runs at every upload.
    distance, valid, rejected = db.execute(
        select(
            func.coalesce(func.sum(GpsPoint.segment_distance_m), 0),
            func.count().filter(used),
            func.count().filter(~used),
        ).where(*of_day)
    ).one()

    expected = successful = 0
    sessions = db.scalars(
        select(TrackingSession).where(
            TrackingSession.engineer_id == engineer_id,
            TrackingSession.device_id == device_id,
            TrackingSession.started_at < day_end,
            (TrackingSession.ended_at.is_(None)) | (TrackingSession.ended_at >= day_start),
        )
    ).all()
    for s in sessions:
        in_session = (*of_day, GpsPoint.session_id == s.session_id)
        # An open session is measured up to its newest point; silence after that is reported by
        # the interruption alert, and is included here once the session ends.
        end = s.ended_at or db.scalar(select(func.max(GpsPoint.event_time)).where(*in_session))
        if end is None:
            continue
        e, ok = gps.interval_counts(
            max(s.started_at, day_start),
            min(end, day_end),
            s.interval_seconds,
            db.scalars(select(GpsPoint.event_time).where(*in_session, used)).all(),
        )
        expected += e
        successful += ok

    values = {
        "total_distance_m": distance,
        "valid_points": valid,
        "rejected_points": rejected,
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
