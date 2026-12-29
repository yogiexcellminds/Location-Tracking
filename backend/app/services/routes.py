"""Stored routes: which trips wait for matching, what was found, and what a map should draw."""

import json
import uuid
from collections.abc import Callable
from datetime import UTC, datetime, timedelta
from enum import Enum
from typing import Any

from sqlalchemy import delete, func, or_, select, text, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.config import get_settings
from app.models import GpsPoint, RouteMatch, RoutePiece, TrackingSession
from app.services import gps, matching, reports, valhalla

# At street level this is about the width of the drawn line.
GPS_TOLERANCE_M = 10
# A road must stay on the road.
ROAD_TOLERANCE_M = 2
LEASE = timedelta(minutes=10)
# While Valhalla as a whole does not answer. This is no trip's fault, so it never gives up.
OUTAGE_WAIT = timedelta(minutes=1)
STATUS_TIMEOUT_SECONDS = 5
# For a trip that fails although Valhalla answers: about four hours of trying.
LONGEST_WAIT = timedelta(minutes=30)
MAX_ATTEMPTS = 15
# Points that arrive late can change how the ones shortly before them were placed.
LATE_MARGIN = timedelta(minutes=5)


# Phones upload every few seconds during a trip. Matching that often would keep Valhalla busy.
PAUSE_DURING_TRIP = timedelta(seconds=30)


def request(
    db: Session, session: TrackingSession, since: datetime | None = None, *, again: bool = False
) -> None:
    """Ask for the trip to be matched, as part of storing what changed from `since` on."""
    if session.travel_mode is None:
        return
    now = datetime.now(UTC)
    ended = session.status == "ENDED"
    turn = now if ended else func.greatest(now, RouteMatch.matched_at + PAUSE_DURING_TRIP)
    values: dict[str, Any] = {
        "is_final": False,
        "revision": RouteMatch.revision + 1,
        # Null does not count in LEAST. While Valhalla cannot be reached, its next turn stays.
        "rematch_from": func.least(RouteMatch.rematch_from, since),
        "next_attempt_at": func.coalesce(RouteMatch.next_attempt_at, turn),
        "updated_at": now,
    }
    if again:
        values |= {"attempts": 0, "next_attempt_at": now, "settled_until": None}
    db.execute(
        insert(RouteMatch)
        .values(session_id=session.session_id, rematch_from=since, next_attempt_at=now)
        .on_conflict_do_update(index_elements=["session_id"], set_=values)
    )


# region The worker


class Outcome(Enum):
    HANDLED = "handled"
    NONE_WAITING = "none waiting"
    OUTAGE = "outage"


def match_next(open_session: Callable[[], Session]) -> Outcome:
    """Match the trip that has waited longest.

    No transaction is open while Valhalla works, so an upload never waits for it.
    """
    settings = get_settings()
    now = datetime.now(UTC)
    lease = now + LEASE
    with open_session() as db, db.begin():
        waiting = (
            select(RouteMatch.session_id)
            .where(
                RouteMatch.next_attempt_at <= now,
                or_(RouteMatch.locked_until.is_(None), RouteMatch.locked_until < now),
            )
            .order_by(RouteMatch.next_attempt_at)
            .limit(1)
            .with_for_update(skip_locked=True)
        )
        job = db.scalar(waiting)
        if job is None:
            return Outcome.NONE_WAITING
        db.execute(
            update(RouteMatch).where(RouteMatch.session_id == job).values(locked_until=lease)
        )
    with open_session() as db, db.begin():
        match = db.get_one(RouteMatch, job)
        trip = db.get_one(TrackingSession, job)
        revision, mode, ended = match.revision, trip.travel_mode, trip.status == "ENDED"
        after = None if ended else _continue_from(db, match)
        points = _points(db, job, after)

    def ask(body: dict[str, Any]) -> dict[str, Any]:
        return valhalla.trace_attributes(
            settings.valhalla_url, body, settings.valhalla_timeout_seconds
        )

    result = error = None
    engine: dict[str, Any] = {}
    try:
        engine = valhalla.status(settings.valhalla_url, STATUS_TIMEOUT_SECONDS)
        result = matching.match(points, mode, ask, after)
    except valhalla.Unavailable as exc:
        error = str(exc)
    except Exception as exc:
        # One strange trip must not stop the others. No message: it could contain a location.
        error = f"Unexpected {type(exc).__name__}"

    with open_session() as db, db.begin():
        match = db.scalar(select(RouteMatch).where(RouteMatch.session_id == job).with_for_update())
        if match is None or match.locked_until != lease:
            return Outcome.HANDLED  # took so long that another worker has taken over
        now = datetime.now(UTC)
        match.locked_until = None
        match.updated_at = now
        if result is None:
            match.status, match.error = "FAILED", error[:500]
            if not engine:
                match.next_attempt_at = now + OUTAGE_WAIT
                return Outcome.OUTAGE
            wait = min(LONGEST_WAIT, timedelta(seconds=10) * 2 ** min(match.attempts, 10))
            match.attempts += 1
            match.next_attempt_at = now + wait if match.attempts < MAX_ATTEMPTS else None
            return Outcome.HANDLED
        _store(db, job, after, result.pieces)
        match.settled_until = result.settled_until
        _summarise(db, match)
        match.error, match.attempts, match.matched_at = None, 0, now
        match.engine_version = engine.get("version")
        if built := engine.get("tileset_last_modified"):
            match.map_data_at = datetime.fromtimestamp(built, UTC)
        # More can have arrived meanwhile. Then the trip keeps its place in the queue.
        if match.revision == revision:
            match.is_final = ended
            match.next_attempt_at = match.rematch_from = None
        else:
            match.next_attempt_at = now
        return Outcome.HANDLED


def _continue_from(db: Session, match: RouteMatch) -> datetime | None:
    """Up to where the earlier result still holds."""
    settled, changed = match.settled_until, match.rematch_from
    if settled is None or changed is None or changed > settled:
        return settled
    return db.scalar(
        select(func.max(RoutePiece.ends_at)).where(
            RoutePiece.session_id == match.session_id,
            RoutePiece.ends_at <= changed - LATE_MARGIN,
        )
    )


def _points(db: Session, trip_id: uuid.UUID, after: datetime | None) -> list[Any]:
    accepted = (GpsPoint.session_id == trip_id, GpsPoint.validation_status == "ACCEPTED")
    query = (
        select(
            GpsPoint.event_time,
            GpsPoint.latitude,
            GpsPoint.longitude,
            GpsPoint.accuracy_m,
            GpsPoint.segment_distance_m,
            GpsPoint.gap_before,
        )
        .where(*accepted)
        .order_by(GpsPoint.event_time, GpsPoint.client_record_id)
    )
    if after:
        context = (
            select(GpsPoint.event_time)
            .where(
                *accepted,
                GpsPoint.event_time <= after,
                or_(GpsPoint.segment_distance_m > 0, GpsPoint.gap_before),
            )
            .order_by(GpsPoint.event_time.desc())
            .limit(matching.CONTEXT + 1)
            .subquery()
        )
        first = db.scalar(select(func.min(context.c.event_time)))
        query = query.where(GpsPoint.event_time >= (first or after))
    return list(db.execute(query))


def _store(
    db: Session, trip_id: uuid.UUID, after: datetime | None, pieces: list[matching.Piece]
) -> None:
    old = delete(RoutePiece).where(RoutePiece.session_id == trip_id)
    db.execute(old if after is None else old.where(RoutePiece.ends_at > after))
    if pieces:
        db.execute(
            text("""
                INSERT INTO route_pieces (session_id, kind, starts_at, ends_at, distance_m, geom)
                VALUES (:trip_id, :kind, :starts_at, :ends_at, :distance_m,
                        ST_GeogFromText(:line))
            """),
            [
                {
                    "trip_id": trip_id,
                    "kind": p.kind,
                    "starts_at": p.starts_at,
                    "ends_at": p.ends_at,
                    "distance_m": p.distance_m,
                    "line": "LINESTRING("
                    + ",".join(f"{lon:.7f} {lat:.7f}" for lat, lon in p.line)
                    + ")",
                }
                for p in pieces
            ],
        )


def _summarise(db: Session, match: RouteMatch) -> None:
    on_roads = RoutePiece.kind == matching.MATCHED
    matched, total = db.execute(
        select(
            func.coalesce(func.sum(RoutePiece.distance_m).filter(on_roads), 0),
            func.coalesce(func.sum(RoutePiece.distance_m), 0),
        ).where(RoutePiece.session_id == match.session_id)
    ).one()
    match.matched_distance_m, match.route_distance_m = matched, total
    if not matched:
        match.status = "NOT_MATCHED"
    else:
        match.status = "MATCHED" if total - matched < 1 else "PARTLY_MATCHED"


# endregion
# region Reading


def state(db: Session, trip_id: uuid.UUID) -> dict[str, Any] | None:
    """What the phone shows about matching. None if this trip is not going to be matched."""
    if not get_settings().valhalla_url:
        return None
    match = db.get(RouteMatch, trip_id, populate_existing=True)
    if match is None:
        return None
    return {
        "status": match.status,
        # False while the trip goes on, or while anything still waits to be matched.
        "final": match.is_final,
        # On roads where they were found, and between recorded points elsewhere.
        "distance_m": match.route_distance_m,
        "matched_distance_m": match.matched_distance_m,
        "matched_at": match.matched_at,
    }


def diagnosis(db: Session, trip_id: uuid.UUID) -> dict[str, Any]:
    match = db.get_one(RouteMatch, trip_id)
    return {
        "error": match.error,
        "attempts": match.attempts,
        "next_attempt_at": match.next_attempt_at,
        "engine_version": match.engine_version,
        "map_data_at": match.map_data_at,
    }


def drawn(db: Session, trip_id: uuid.UUID, *, original: bool = False) -> dict[str, Any]:
    """Lines to draw, with the kind of each, and the state of matching."""
    matching_state = state(db, trip_id)
    lines: list[list[matching.Position]] = []
    kinds: list[str] = []
    until = None
    if matching_state and not original:
        pieces = (
            select(
                RoutePiece.kind,
                RoutePiece.starts_at,
                RoutePiece.ends_at,
                func.ST_AsGeoJSON(text("route_pieces.geom"), 7),
            )
            .where(RoutePiece.session_id == trip_id)
            .order_by(RoutePiece.starts_at, RoutePiece.piece_id)
        )
        for kind, starts_at, ends_at, shape in db.execute(pieces):
            line = [(lat, lon) for lon, lat in json.loads(shape)["coordinates"]]
            if starts_at == until:
                if kinds[-1] == kind:
                    lines[-1] += line
                    until = ends_at
                    continue
                line = [lines[-1][-1], *line]
            lines.append(line)
            kinds.append(kind)
            until = ends_at
    # Recorded points that were not matched yet, or all of them.
    first = True
    for latitude, longitude, gap_before, _ in db.execute(reports.trip_line(trip_id, until)):
        if gap_before or not lines or (first and kinds[-1] != matching.GPS):
            lines.append([lines[-1][-1]] if lines and not gap_before else [])
            kinds.append(matching.GPS)
        first = False
        lines[-1].append((latitude, longitude))
    return {
        "lines": [_simplified(line, kind) for line, kind in zip(lines, kinds, strict=True)],
        "kinds": kinds,
        "matching": matching_state,
    }


def _simplified(line: list[matching.Position], kind: str) -> list[matching.Position]:
    tolerance = ROAD_TOLERANCE_M if kind == matching.MATCHED else GPS_TOLERANCE_M
    return [(round(lat, 6), round(lon, 6)) for lat, lon in gps.simplify(line, tolerance)]


# endregion
