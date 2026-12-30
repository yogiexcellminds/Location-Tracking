"""Recalculates a session's points and the daily summaries they feed."""

import uuid
from datetime import UTC, date, datetime, timedelta
from typing import Any

from sqlalchemy import func, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import DailySummary, GpsPoint, TrackingSession
from app.services import foot, gps
from app.services.days import day_start as start_of
from app.services.policy import ON_FOOT, TrackingPolicy

# What gps.Assessor remembers, and the settings its results depend on.
_KEPT = ("previous", "anchor", "unconfirmed")
_KEPT_ON_FOOT = ("start", "suspects", "recent")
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
    policy = policy.for_trip(session.travel_mode, session.interval_seconds)
    on_foot = session.travel_mode in ON_FOOT
    version = foot.VERSION if on_foot else gps.ALGORITHM_VERSION
    rules = policy.model_dump(include=_RULES) | {"version": version}
    done = session.assessed
    until = datetime.fromisoformat(done["until"]) if done else None
    continues = since and until and since > until and done["rules"] == rules
    query = select(GpsPoint).where(GpsPoint.session_id == session.session_id)
    if continues:
        query = query.where(GpsPoint.event_time > until)
        assessor = _continue(db, policy, done, on_foot)
    else:
        assessor = (foot.FootAssessor if on_foot else gps.Assessor)(policy)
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
        if isinstance(assessor, foot.FootAssessor):
            centre = assessor.centre
            session.assessed |= {
                **{key: [_id(p) for p in getattr(assessor, key)] for key in _KEPT_ON_FOOT},
                "centre": centre and [centre.latitude, centre.longitude, centre.weight],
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


def _continue(
    db: Session, policy: TrackingPolicy, done: dict[str, Any], on_foot: bool
) -> gps.Assessor:
    """An assessor that remembers what the one of the last upload knew."""
    if not on_foot:
        kept = {key: done[key] and db.get(GpsPoint, uuid.UUID(done[key])) for key in _KEPT}
        return gps.Assessor(policy, **kept)
    ids = {done[key] for key in _KEPT if done[key]}.union(*(done[key] for key in _KEPT_ON_FOOT))
    found = db.scalars(select(GpsPoint).where(GpsPoint.location_id.in_(map(uuid.UUID, ids))))
    points = {_id(point): point for point in found}
    return foot.FootAssessor(
        policy,
        **{key: points.get(done[key]) for key in _KEPT},
        **{key: [points[i] for i in done[key]] for key in _KEPT_ON_FOOT},
        centre=foot.Place(*done["centre"]) if done["centre"] else None,
    )


def gap_seconds(session: TrackingSession, policy: TrackingPolicy) -> int:
    """How long a silence of this trip must be to count as a gap."""
    rules = (session.assessed or {}).get("rules", {})
    if session.travel_mode in ON_FOOT and rules.get("version") != foot.VERSION:
        # Worked out before walking and running had rules of their own, and left as it was.
        return policy.for_trip(None, session.interval_seconds).gap_threshold_seconds
    if session.travel_mode in ON_FOOT:
        return rules["gap_threshold_seconds"]
    return policy.for_trip(session.travel_mode, session.interval_seconds).gap_threshold_seconds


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
