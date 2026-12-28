"""Places a trip on the roads and paths of OpenStreetMap. No database, no clock.

The result is a list of pieces in time order. A MATCHED piece follows roads or paths; a GPS piece
follows the recorded points, because no road fits them. Nothing is guessed: the route is never
planned from start to end, and a stretch where the road would be much longer than what was
recorded stays GPS.
"""

import math
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from datetime import datetime
from statistics import median
from typing import Any, Protocol

from app.services.valhalla import NoMatch, decode

MATCHED = "MATCHED"
GPS = "GPS"
COSTING = {"WALKING": "pedestrian", "RUNNING": "pedestrian", "DRIVING": "auto"}

# How far from a point its road may be. GPS between buildings is often 30 m off.
SEARCH_RADIUS_M = 50
# Valhalla reads this as the usual error of a point. Phones report better values than they deliver.
MIN_ACCURACY_M = 5
MAX_ACCURACY_M = 30
# Points on either side that help to place a point, so that long trips can be matched in parts.
CONTEXT = 10
WINDOW = 1000
# Valhalla refuses traces longer than 200 km.
WINDOW_M = 100_000
# A road may be this much longer than the line between the points before it counts as a wrong turn.
DETOUR_FACTOR = 2.0
DETOUR_M = 60

Position = tuple[float, float]
_METRES = math.pi / 180 * 6_371_000


class Point(Protocol):
    event_time: datetime
    latitude: float
    longitude: float
    accuracy_m: float | None
    segment_distance_m: float
    gap_before: bool


@dataclass
class Piece:
    kind: str
    line: list[Position]
    starts_at: datetime
    ends_at: datetime
    distance_m: float


@dataclass
class Result:
    pieces: list[Piece]
    # Later points no longer change the pieces that end here or before. None: there are none.
    settled_until: datetime | None


Ask = Callable[[dict[str, Any]], dict[str, Any]]


def match(
    points: Sequence[Point], travel_mode: str, ask: Ask, after: datetime | None = None
) -> Result:
    """Match the accepted `points` of one trip, in time order.

    With `after`, a time an earlier result was settled until, only what follows is returned.
    `points` then need to include only `CONTEXT` counted points before it.
    """
    pieces: list[Piece] = []
    settled = after
    for run in _runs(points):
        if after and run[-1].event_time <= after:
            continue
        knots = _knots(run)
        first = 0
        if after:
            first = max((i for i, k in enumerate(knots) if k.event_time <= after), default=0)
        settles = max(first, len(knots) - 1 - CONTEXT)
        pieces += _match_run(knots, first, settles, COSTING[travel_mode], ask)
        if settles > first:
            settled = knots[settles].event_time
    return Result(pieces, settled)


def _runs(points: Sequence[Point]) -> list[list[Point]]:
    runs: list[list[Point]] = []
    for point in points:
        if point.gap_before or not runs:
            runs.append([])
        runs[-1].append(point)
    return runs


def _knots(run: list[Point]) -> list[Point]:
    """The points at which movement was counted. The rest are a standing phone's drift, which
    would be matched as walking up and down the street."""
    knots = [run[0], *(p for p in run[1:-1] if p.segment_distance_m > 0)]
    return [*knots, run[-1]] if len(run) > 1 else knots


def _match_run(knots: list[Point], first: int, settles: int, costing: str, ask: Ask) -> list[Piece]:
    if len(knots) == 1:
        return [_piece(GPS, [_at(knots[0])] * 2, knots[0], knots[0], 0)]
    pieces: list[Piece] = []
    done = first
    while done < len(knots) - 1:
        start = max(0, done - CONTEXT)
        end = _window_end(knots, start, done)
        # The last points of a part are placed better by the next part.
        until = end if end == len(knots) - 1 else end - CONTEXT
        places = _places(knots[start : end + 1], costing, ask)
        pieces += _pieces(knots, places, start, done, until, settles, pieces)
        done = until
    return pieces


def _window_end(knots: list[Point], start: int, done: int) -> int:
    length = 0.0
    end = start
    while end < len(knots) - 1 and end - start < WINDOW:
        length += metres(_at(knots[end]), _at(knots[end + 1]))
        if length > WINDOW_M and end > done + CONTEXT:
            break
        end += 1
    return end


@dataclass
class _Places:
    """Where Valhalla put each point: how far along `line`, or None for no road."""

    line: list[Position]
    along: list[float]
    points: list[float | None]
    breaks: set[int]  # the route is unknown between this point and the next one


def _places(knots: list[Point], costing: str, ask: Ask) -> _Places | None:
    start = knots[0].event_time
    accuracy = median(k.accuracy_m or MAX_ACCURACY_M for k in knots)
    request = {
        "shape": [
            {
                "lat": k.latitude,
                "lon": k.longitude,
                "time": round((k.event_time - start).total_seconds()),
            }
            for k in knots
        ],
        "costing": costing,
        "shape_match": "map_snap",
        "trace_options": {
            "search_radius": SEARCH_RADIUS_M,
            "gps_accuracy": min(MAX_ACCURACY_M, max(MIN_ACCURACY_M, accuracy)),
        },
    }
    try:
        reply = ask(request)
    except NoMatch:
        return None
    line = decode(reply.get("shape", ""))
    edges = reply.get("edges", [])
    matched = reply.get("matched_points", [])
    if len(line) < 2 or len(matched) != len(knots):
        return None
    along = [0.0]
    for a, b in zip(line, line[1:], strict=False):
        along.append(along[-1] + metres(a, b))
    places: list[float | None] = []
    breaks = set()
    previous = 0.0
    for index, point in enumerate(matched):
        edge = point.get("edge_index")
        if point.get("begin_route_discontinuity"):
            breaks.add(index)
        if point.get("end_route_discontinuity"):
            breaks.add(index - 1)
        if point["type"] == "unmatched" or edge is None or edge >= len(edges):
            places.append(None)
            continue
        begin, end = edges[edge]["begin_shape_index"], edges[edge]["end_shape_index"]
        place = _nearest((point["lat"], point["lon"]), line, along, begin, end)
        # Two points on one road can be placed in the wrong order by a few metres of GPS error.
        previous = max(previous, place)
        places.append(previous)
    return _Places(line, along, places, breaks)


def _pieces(
    knots: list[Point],
    places: _Places | None,
    start: int,
    done: int,
    until: int,
    settles: int,
    before: list[Piece],
) -> list[Piece]:
    """The route from knot `done` to knot `until`, in as few pieces as possible."""
    pieces: list[Piece] = []
    last = (before[-1].line[-1]) if before else None
    index = done
    while index < until:
        end, road = _step(knots, places, start, index, until)
        if road is None:
            line = [_at(k) for k in knots[index : end + 1]]
            # GPS starts and ends where the road was left and is reached again.
            if last:
                line[0] = last
            elif (place := _placed(places, index - start)) is not None:
                line[0] = place
            if (place := _placed(places, end - start)) is not None:
                line[-1] = place
            length = sum(k.segment_distance_m for k in knots[index + 1 : end + 1])
        else:
            line = road
            length = _length(road)
            if last and metres(last, line[0]) > 0.5:
                line = [last, *line]
        kind = GPS if road is None else MATCHED
        if pieces and pieces[-1].kind == kind and index != settles:
            pieces[-1].line += line[1:]
            pieces[-1].ends_at = knots[end].event_time
            pieces[-1].distance_m += length
        else:
            pieces.append(_piece(kind, line, knots[index], knots[end], length))
        last = line[-1]
        index = end
    return pieces


def _step(
    knots: list[Point], places: _Places | None, start: int, index: int, until: int
) -> tuple[int, list[Position] | None]:
    """The next knot, and the road to it. None if the recorded points must be shown instead."""
    if places is None or places.points[index - start] is None:
        return index + 1, None
    end = index + 1
    while end < until and places.points[end - start] is None:
        end += 1
    if places.points[end - start] is None:
        return index + 1, None
    a, b = places.points[index - start], places.points[end - start]
    recorded = sum(
        metres(_at(k), _at(n)) for k, n in zip(knots[index:end], knots[index + 1 :], strict=False)
    )
    broken = any(i in places.breaks for i in range(index - start, end - start))
    if broken or b - a > DETOUR_FACTOR * recorded + DETOUR_M:
        return index + 1, None
    road = _cut(places, a, b)
    # Points without a road of their own must at least lie near the one the others are on.
    for k in knots[index + 1 : end]:
        if min(_distance_to(_at(k), p, q)[0] for p, q in _pairs(road)) > SEARCH_RADIUS_M:
            return index + 1, None
    return end, road


def _placed(places: _Places | None, index: int) -> Position | None:
    if places is None or (place := places.points[index]) is None:
        return None
    return _cut(places, place, place)[0]


def _cut(places: _Places, a: float, b: float) -> list[Position]:
    line, along = places.line, places.along

    def at(distance: float) -> tuple[int, Position]:
        low, high = 0, len(along) - 2
        while low < high:
            middle = (low + high + 1) // 2
            if along[middle] <= distance:
                low = middle
            else:
                high = middle - 1
        length = along[low + 1] - along[low]
        share = min(1.0, (distance - along[low]) / length) if length else 0.0
        (lat, lon), (to_lat, to_lon) = line[low], line[low + 1]
        return low, (lat + share * (to_lat - lat), lon + share * (to_lon - lon))

    (i, first), (j, last) = at(a), at(b)
    return [first, *line[i + 1 : j + 1], last]


def _nearest(
    position: Position, line: list[Position], along: list[float], begin: int, end: int
) -> float:
    end = min(end, len(line) - 1)
    begin = min(begin, end)
    best = (math.inf, along[begin])
    for i in range(begin, end):
        off, share = _distance_to(position, line[i], line[i + 1])
        best = min(best, (off, along[i] + share * (along[i + 1] - along[i])))
    return best[1]


def _distance_to(p: Position, a: Position, b: Position) -> tuple[float, float]:
    """Metres from p to the line from a to b, and where along it the nearest place is (0 to 1)."""
    east = _METRES * math.cos(math.radians(a[0]))
    dx, dy = (b[1] - a[1]) * east, (b[0] - a[0]) * _METRES
    px, py = (p[1] - a[1]) * east, (p[0] - a[0]) * _METRES
    length = dx * dx + dy * dy
    share = min(1.0, max(0.0, (px * dx + py * dy) / length)) if length else 0.0
    return math.hypot(px - share * dx, py - share * dy), share


def metres(a: Position, b: Position) -> float:
    """Exact enough for the short distances between points of one trip."""
    east = _METRES * math.cos(math.radians((a[0] + b[0]) / 2))
    return math.hypot((b[1] - a[1]) * east, (b[0] - a[0]) * _METRES)


def _length(line: list[Position]) -> float:
    return sum(metres(a, b) for a, b in _pairs(line))


def _pairs(line: list[Position]):
    return zip(line, line[1:], strict=False)


def _at(point: Point) -> Position:
    return point.latitude, point.longitude


def _piece(kind: str, line: list[Position], first: Point, last: Point, length: float) -> Piece:
    return Piece(kind, line, first.event_time, last.event_time, length)
