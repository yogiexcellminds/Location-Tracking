"""Point quality and distance calculation. Pure functions: no database, no clock.

Rules, applied in time order within one tracking session:

1. Mock locations and future timestamps are rejected.
2. Points with poor or missing accuracy are LOW_CONFIDENCE and add no distance.
3. A long silence between usable points is a gap: the route breaks and nothing is added across it.
4. A jump faster than the maximum plausible speed is rejected.
5. Movement is counted only once the engineer is outside the stationary radius of the last counted
   position (or outside the reported accuracy, if that is larger). A parked phone jittering inside
   that circle adds nothing, while slow real movement is counted when it leaves the circle.
6. Leaving the circle only narrowly (less than twice its radius) must be confirmed by the next
   accepted point also being outside. A single stray reading that returns adds nothing.
"""

import math
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Protocol

from geographiclib.geodesic import Geodesic

from app.services.policy import TrackingPolicy

ALGORITHM_VERSION = "1.0"


class Point(Protocol):
    event_time: datetime
    received_at: datetime
    latitude: float
    longitude: float
    accuracy_m: float | None
    is_mock: bool


@dataclass(frozen=True)
class Assessment:
    status: str
    reason: str | None = None
    segment_distance_m: float = 0.0
    gap_before: bool = False


def distance_m(a: Point, b: Point) -> float:
    return Geodesic.WGS84.Inverse(
        a.latitude, a.longitude, b.latitude, b.longitude, Geodesic.DISTANCE
    )["s12"]


def assess(points: Sequence[Point], policy: TrackingPolicy) -> list[Assessment]:
    """Assess `points`, which must be sorted by event_time, returning one result per point."""
    results: list[Assessment] = []
    previous: Point | None = None  # last accepted point
    anchor: Point | None = None  # last position from which distance was counted
    unconfirmed: int | None = None  # index of a narrow departure awaiting confirmation

    for index, point in enumerate(points):
        if point.is_mock:
            results.append(Assessment("REJECTED", "MOCK_LOCATION"))
            continue
        if point.event_time - point.received_at > timedelta(seconds=policy.max_future_skew_seconds):
            results.append(Assessment("REJECTED", "FUTURE_TIMESTAMP"))
            continue
        if point.accuracy_m is None or point.accuracy_m > policy.max_accuracy_m:
            results.append(Assessment("LOW_CONFIDENCE", "POOR_ACCURACY"))
            continue
        if previous is None or anchor is None:
            results.append(Assessment("ACCEPTED"))
            previous = anchor = point
            continue

        elapsed = (point.event_time - previous.event_time).total_seconds()
        if elapsed > policy.gap_threshold_seconds:
            results.append(Assessment("ACCEPTED", gap_before=True))
            previous = anchor = point
            unconfirmed = None
            continue
        if elapsed <= 0:
            results.append(Assessment("REJECTED", "DUPLICATE_TIMESTAMP"))
            continue

        noise = max(policy.stationary_radius_m, point.accuracy_m, anchor.accuracy_m or 0)
        jump = distance_m(previous, point)
        # Within the noise radius a high apparent speed is jitter, not an implausible jump.
        if jump > noise and jump / elapsed > policy.max_speed_mps:
            results.append(Assessment("REJECTED", "IMPLAUSIBLE_SPEED"))
            continue

        moved = distance_m(anchor, point)
        if moved <= noise:
            results.append(Assessment("ACCEPTED"))
            unconfirmed = None
        elif unconfirmed is None and moved <= 2 * noise:
            results.append(Assessment("ACCEPTED"))
            unconfirmed = index
        else:
            if unconfirmed is not None:
                departure = points[unconfirmed]
                results[unconfirmed] = Assessment(
                    "ACCEPTED", segment_distance_m=distance_m(anchor, departure)
                )
                moved = distance_m(departure, point)
                anchor = departure
                unconfirmed = None
            if moved > noise:
                anchor = point
            else:
                moved = 0.0
            results.append(Assessment("ACCEPTED", segment_distance_m=moved))
        previous = point
    return results


def simplify(line: Sequence[tuple[float, float]], tolerance_m: float) -> list[tuple[float, float]]:
    """The points of a [latitude, longitude] line that give it its shape (Douglas-Peucker).

    Every point left out lies within `tolerance_m` of the line that remains. For drawing only:
    distances are calculated from all points.
    """
    if len(line) < 3:
        return list(line)
    # A flat map is exact enough for deciding about metres within one trip.
    metres = math.pi / 180 * 6_371_000
    east = metres * math.cos(math.radians(line[0][0]))
    flat = [(lon * east, lat * metres) for lat, lon in line]
    keep = {0, len(line) - 1}
    stretches = [(0, len(line) - 1)]
    while stretches:
        first, last = stretches.pop()
        (x, y), (end_x, end_y) = flat[first], flat[last]
        dx, dy = end_x - x, end_y - y
        length = dx * dx + dy * dy
        farthest, index = tolerance_m, None
        for i in range(first + 1, last):
            px, py = flat[i][0] - x, flat[i][1] - y
            # Where along the stretch the point lies, from 0 to 1.
            along = min(1.0, max(0.0, (px * dx + py * dy) / length)) if length else 0.0
            off = math.hypot(px - along * dx, py - along * dy)
            if off > farthest:
                farthest, index = off, i
        if index is not None:
            keep.add(index)
            stretches += [(first, index), (index, last)]
    return [line[i] for i in sorted(keep)]


def interval_counts(
    start: datetime, end: datetime, interval_seconds: int, accepted_times: Sequence[datetime]
) -> tuple[int, int]:
    """Expected intervals between start and end, and how many hold at least one accepted point."""
    expected = max(0, int((end - start).total_seconds() // interval_seconds))
    hit = {int((t - start).total_seconds() // interval_seconds) for t in accepted_times}
    return expected, sum(1 for i in hit if 0 <= i < expected)
