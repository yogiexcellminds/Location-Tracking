"""The line drawn for a trip on foot. Pure functions: no database, no clock.

A Kalman filter for steady movement, run forwards and then backwards over the accepted points
(Rauch-Tung-Striebel). Going backwards, each place also knows what came after it, so the line
neither lags behind nor cuts corners as a filter that only looks back would. Accurate points pull
the line harder than rough ones.

For drawing only: recorded points stay as they are, and distance is calculated from those.
"""

import math
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import datetime
from typing import Protocol

Position = tuple[float, float]
_METRES = math.pi / 180 * 6_371_000

# How suddenly people change speed and direction, in m²/s³. Higher follows turns more closely,
# lower removes more noise. Chosen with tests/test_foot.py.
AGILITY = {"WALKING": 0.2, "RUNNING": 0.7}
FASTEST_START_MPS = {"WALKING": 1.5, "RUNNING": 4.0}
BEST_ACCURACY_M = 4.0
# This long without counted movement is drawn as one place.
HOLD_SECONDS = 120


class Point(Protocol):
    event_time: datetime
    latitude: float
    longitude: float
    accuracy_m: float | None
    segment_distance_m: float
    gap_before: bool


@dataclass
class _Reading:
    at: float
    x: float
    y: float
    error: float
    points: range  # which points it stands for


def smooth(points: Sequence[Point], travel_mode: str) -> list[Position]:
    """Where to draw each of a trip's accepted `points`, which must be in time order."""
    places: list[Position] = []
    first = 0
    for index in range(1, len(points) + 1):
        if index == len(points) or points[index].gap_before:
            places += _smooth_run(points[first:index], travel_mode)
            first = index
    return places


def _smooth_run(run: Sequence[Point], travel_mode: str) -> list[Position]:
    lat, lon = run[0].latitude, run[0].longitude
    east = _METRES * math.cos(math.radians(lat))
    readings = _readings(run, lat, lon, east)
    drawn: list[Position] = [(lat, lon)] * len(run)
    track = _kalman(readings, AGILITY[travel_mode], FASTEST_START_MPS[travel_mode])
    for reading, (x, y) in zip(readings, track, strict=True):
        if len(reading.points) > 1:
            x, y = reading.x, reading.y  # standing still
        for index in reading.points:
            drawn[index] = (lat + y / _METRES, lon + x / east)
    return drawn


def _readings(run: Sequence[Point], lat: float, lon: float, east: float) -> list[_Reading]:
    start = run[0].event_time
    single = [
        _Reading(
            (p.event_time - start).total_seconds(),
            (p.longitude - lon) * east,
            (p.latitude - lat) * _METRES,
            max(BEST_ACCURACY_M, p.accuracy_m or 0),
            range(i, i + 1),
        )
        for i, p in enumerate(run)
    ]
    readings: list[_Reading] = []
    first = 0
    while first < len(run):
        last = first
        while last + 1 < len(run) and run[last + 1].segment_distance_m == 0:
            last += 1
        # A counted point is where movement was, unless the run starts with it.
        begin = first if first == 0 else first + 1
        if last > begin and single[last].at - single[begin].at >= HOLD_SECONDS:
            readings += single[first:begin]
            readings += _held(single[begin : last + 1])
        else:
            readings += single[first : last + 1]
        first = last + 1
    return readings


def _held(still: list[_Reading]) -> list[_Reading]:
    """Standing still, as two readings of its middle: at arrival and at departure."""
    weights = [1 / r.error**2 for r in still]
    total = sum(weights)
    x = sum(w * r.x for w, r in zip(weights, still, strict=True)) / total
    y = sum(w * r.y for w, r in zip(weights, still, strict=True)) / total
    points = range(still[0].points.start, still[-1].points.stop)
    half = points.start + len(points) // 2
    return [
        _Reading(still[0].at, x, y, BEST_ACCURACY_M, range(points.start, half)),
        _Reading(still[-1].at, x, y, BEST_ACCURACY_M, range(half, points.stop)),
    ]


def _kalman(readings: list[_Reading], agility: float, start_mps: float) -> list[Position]:
    """Both directions share one covariance (a, b; b, c) of place and speed."""
    first = readings[0]
    x, y, vx, vy = first.x, first.y, 0.0, 0.0
    a, b, c = first.error**2, 0.0, start_mps**2
    known = [(x, y, vx, vy, a, b, c)]
    expected = [known[0]]
    steps = [0.0]
    for before, reading in zip(readings, readings[1:], strict=False):
        t = reading.at - before.at
        x, y = x + t * vx, y + t * vy
        a, b, c = (
            a + 2 * t * b + t * t * c + agility * t**3 / 3,
            b + t * c + agility * t * t / 2,
            c + agility * t,
        )
        expected.append((x, y, vx, vy, a, b, c))
        steps.append(t)
        whole = a + reading.error**2
        k, kv = a / whole, b / whole
        dx, dy = reading.x - x, reading.y - y
        x, y, vx, vy = x + k * dx, y + k * dy, vx + kv * dx, vy + kv * dy
        a, b, c = (1 - k) * a, (1 - k) * b, c - kv * b
        known.append((x, y, vx, vy, a, b, c))

    track = [(x, y)]
    for i in range(len(readings) - 2, -1, -1):
        kx, ky, kvx, kvy, a, b, c = known[i]
        ex, ey, evx, evy, ea, eb, ec = expected[i + 1]
        t = steps[i + 1]
        size = ea * ec - eb * eb
        # The gain: the covariance now, moved ahead by t, times the inverse of the expected one.
        p, q = a + t * b, b
        r, s = b + t * c, c
        g1, g2 = (p * ec - q * eb) / size, (q * ea - p * eb) / size
        g3, g4 = (r * ec - s * eb) / size, (s * ea - r * eb) / size
        dx, dy, dvx, dvy = x - ex, y - ey, vx - evx, vy - evy
        x, y = kx + g1 * dx + g2 * dvx, ky + g1 * dy + g2 * dvy
        vx, vy = kvx + g3 * dx + g4 * dvx, kvy + g3 * dy + g4 * dvy
        track.append((x, y))
    track.reverse()
    return track
