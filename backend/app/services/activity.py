"""Stops, travel time and gaps of each engineer's day, kept up to date in the background.

services/summaries.py marks a day as changed by writing its daily_summaries row. This recalculates
the days whose summary is newer than their activity, or that were worked out with other settings.
"""

import time
import uuid
from collections.abc import Callable
from datetime import date, datetime, timedelta
from itertools import groupby

from sqlalchemy import and_, delete, func, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.models import DailyActivity, DailySummary, GpsPoint, Stop, TrackingSession, TripPath
from app.services import stops
from app.services.days import day_start
from app.services.policy import TrackingPolicy

VERSION = 1
# A route repeats one that started at most this long before it.
REPEATED_WITHIN = timedelta(days=30)
# About one kilometre. Every short walk around the office would repeat the one before.
MIN_PATH_CELLS = 10


def rules(policy: TrackingPolicy) -> str:
    """What a stored day depends on besides its points. Another text means it is out of date."""
    parts = (
        VERSION,
        policy.stop_radius_m,
        policy.stop_seconds,
        policy.repeated_route_percent,
        policy.gap_threshold_seconds,
    )
    return "/".join(map(str, parts))


def update_changed(
    open_session: Callable[[], Session], load: Callable[[Session], TrackingPolicy], seconds: float
) -> int:
    """Recalculate changed days, newest first, for about `seconds`. Returns how many."""
    deadline = time.monotonic() + seconds
    done = 0
    while time.monotonic() < deadline:
        with open_session() as db, db.begin():
            policy = load(db)
            changed = _next_changed(db, policy)
            if changed is None:
                break
            recalculate(db, *changed, policy)
        done += 1
    return done


def _next_changed(db: Session, policy: TrackingPolicy) -> tuple[uuid.UUID, date, datetime] | None:
    updated = func.max(DailySummary.updated_at)
    return db.execute(
        select(DailySummary.engineer_id, DailySummary.summary_date, updated)
        .outerjoin(
            DailyActivity,
            and_(
                DailyActivity.engineer_id == DailySummary.engineer_id,
                DailyActivity.activity_date == DailySummary.summary_date,
            ),
        )
        .group_by(
            DailySummary.engineer_id,
            DailySummary.summary_date,
            DailyActivity.source_updated_at,
            DailyActivity.rules,
        )
        .having(
            or_(
                DailyActivity.source_updated_at.is_distinct_from(updated),
                DailyActivity.rules != rules(policy),
            )
        )
        .order_by(DailySummary.summary_date.desc(), updated)
        .limit(1)
    ).first()


def recalculate(
    db: Session, engineer_id: uuid.UUID, day: date, updated: datetime, policy: TrackingPolicy
) -> None:
    start, end = day_start(day), day_start(day + timedelta(days=1))
    sessions = {
        s.session_id: s
        for s in db.scalars(
            select(TrackingSession)
            .where(
                TrackingSession.engineer_id == engineer_id,
                TrackingSession.started_at < end,
                or_(TrackingSession.ended_at.is_(None), TrackingSession.ended_at >= start),
            )
            .order_by(TrackingSession.started_at)
        )
    }
    rows = db.execute(
        select(
            GpsPoint.session_id,
            GpsPoint.event_time,
            GpsPoint.latitude,
            GpsPoint.longitude,
            GpsPoint.gap_before,
        )
        .where(
            GpsPoint.engineer_id == engineer_id,
            GpsPoint.event_time >= start,
            GpsPoint.event_time < end,
            GpsPoint.validation_status == "ACCEPTED",
        )
        .order_by(GpsPoint.session_id, GpsPoint.event_time, GpsPoint.client_record_id)
    ).all()
    points = {key: list(group) for key, group in groupby(rows, lambda row: row.session_id)}

    found: list[tuple[uuid.UUID, stops.Stop]] = []
    gaps: list[float] = []
    tracked = 0.0
    starts: list[datetime] = []
    ends: list[datetime] = []
    for session_id, session in sessions.items():
        own = points.get(session_id, [])
        began = max(session.started_at, start)
        # A trip in progress is known up to its newest point.
        stopped = session.ended_at or (own[-1].event_time if own else None)
        if stopped is None:
            continue
        stopped = min(stopped, end)
        starts.append(began)
        ends.append(stopped)
        tracked += max(0.0, (stopped - began).total_seconds())
        gaps += _gaps(own, began, stopped, session, policy)
        found += [
            (session_id, stop)
            for stop in stops.find_stops(own, policy.stop_radius_m, policy.stop_seconds)
        ]

    halted = sum(stop.seconds for _, stop in found)
    values = {
        "started_at": min(starts, default=None),
        "ended_at": max(ends, default=None),
        "travel_seconds": round(max(0.0, tracked - halted - sum(gaps))),
        "stopped_seconds": round(halted),
        "stop_count": len(found),
        "longest_stop_seconds": round(max((stop.seconds for _, stop in found), default=0)),
        "gap_count": len(gaps),
        "gap_seconds": round(sum(gaps)),
        "repeated_trips": sum(
            _find_repeat(db, session, policy)
            for session in sessions.values()
            if session.started_at >= start
        ),
        "source_updated_at": updated,
        "rules": rules(policy),
    }
    db.execute(delete(Stop).where(Stop.engineer_id == engineer_id, Stop.activity_date == day))
    db.add_all(
        Stop(
            engineer_id=engineer_id,
            session_id=session_id,
            activity_date=day,
            started_at=stop.started_at,
            ended_at=stop.ended_at,
            latitude=stop.latitude,
            longitude=stop.longitude,
        )
        for session_id, stop in found
    )
    db.execute(
        insert(DailyActivity)
        .values(engineer_id=engineer_id, activity_date=day, **values)
        .on_conflict_do_update(index_elements=["engineer_id", "activity_date"], set_=values)
    )


def _gaps(own, began: datetime, stopped: datetime, session, policy: TrackingPolicy) -> list[float]:
    """Silences in seconds, also before the first usable point and after the last."""
    threshold = max(policy.gap_threshold_seconds, 2 * session.interval_seconds)
    times = [began, *(point.event_time for point in own), stopped]
    silences = ((b - a).total_seconds() for a, b in zip(times, times[1:], strict=False))
    return [silence for silence in silences if silence > threshold]


def _path(db: Session, session_id: uuid.UUID) -> list[int]:
    return stops.path_cells(
        db.execute(
            select(GpsPoint.latitude, GpsPoint.longitude, GpsPoint.gap_before)
            .where(
                GpsPoint.session_id == session_id,
                GpsPoint.validation_status == "ACCEPTED",
                # Not the drift of a standing phone.
                or_(GpsPoint.segment_distance_m > 0, GpsPoint.gap_before),
            )
            .order_by(GpsPoint.event_time, GpsPoint.client_record_id)
        )
    )


def _store_path(db: Session, session: TrackingSession, cells: list[int], repeats=None) -> None:
    values = {"cells": cells, "repeats_session_id": repeats}
    db.execute(
        insert(TripPath)
        .values(
            session_id=session.session_id,
            engineer_id=session.engineer_id,
            started_at=session.started_at,
            **values,
        )
        .on_conflict_do_update(index_elements=["session_id"], set_=values)
    )


def _find_repeat(db: Session, session: TrackingSession, policy: TrackingPolicy) -> bool:
    """Store the trip's path, and which earlier trip it repeats, if any."""
    path = _path(db, session.session_id)
    repeats = None
    if len(path) >= MIN_PATH_CELLS:
        earlier = db.execute(
            select(TrackingSession, TripPath.cells)
            .outerjoin(TripPath, TripPath.session_id == TrackingSession.session_id)
            .where(
                TrackingSession.engineer_id == session.engineer_id,
                TrackingSession.started_at < session.started_at,
                TrackingSession.started_at >= session.started_at - REPEATED_WITHIN,
            )
            .order_by(TrackingSession.started_at.desc())
        ).all()
        for other, cells in earlier:
            if cells is None:  # its own day has not been worked out yet
                cells = _path(db, other.session_id)
                _store_path(db, other, cells)
            if 100 * stops.share_repeated(path, cells) >= policy.repeated_route_percent:
                repeats = other.session_id
                break
    _store_path(db, session, path, repeats)
    return repeats is not None
