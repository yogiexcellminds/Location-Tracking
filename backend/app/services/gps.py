"""Point quality and distance calculation. Pure functions: no database, no clock.

For driving, and for trips of older apps that did not say how the engineer travelled. Walking and
running follow services/foot.py.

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
    speed_mps: float | None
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


class Assessor[P: Point]:
    """Assesses a session's points one after the other, in order of event_time.

    Its three fields are all it remembers, so a later upload can continue where it stopped.
    """

    def __init__(
        self,
        policy: TrackingPolicy,
        previous: P | None = None,
        anchor: P | None = None,
        unconfirmed: P | None = None,
    ):
        self.policy = policy
        self.previous = previous  # last accepted point
        self.anchor = anchor  # last position from which distance was counted
        self.unconfirmed = unconfirmed  # a narrow departure awaiting confirmation

    def add(self, point: P) -> list[tuple[P, Assessment]]:
        """The point's result, after that of the departure it confirms, if any."""
        policy = self.policy
        if refused := self._refused(point):
            return [(point, refused)]
        if self.previous is None or self.anchor is None:
            self.previous = self.anchor = point
            return [(point, Assessment("ACCEPTED"))]

        elapsed = (point.event_time - self.previous.event_time).total_seconds()
        if elapsed > policy.gap_threshold_seconds:
            self.previous = self.anchor = point
            self.unconfirmed = None
            return [(point, Assessment("ACCEPTED", gap_before=True))]
        if elapsed <= 0:
            return [(point, Assessment("REJECTED", "DUPLICATE_TIMESTAMP"))]

        noise = self._noise(point, self.anchor)
        jump = distance_m(self.previous, point)
        # Within the noise radius a high apparent speed is jitter, not an implausible jump.
        if jump > noise and jump / elapsed > policy.max_speed_mps:
            return [(point, Assessment("REJECTED", "IMPLAUSIBLE_SPEED"))]

        self.previous = point
        return self._count(point)

    def _refused(self, point: P) -> Assessment | None:
        """Why the point is of no use, whatever came before it."""
        if point.is_mock:
            return Assessment("REJECTED", "MOCK_LOCATION")
        skew = timedelta(seconds=self.policy.max_future_skew_seconds)
        if point.event_time - point.received_at > skew:
            return Assessment("REJECTED", "FUTURE_TIMESTAMP")
        if point.accuracy_m is None or point.accuracy_m > self.policy.max_accuracy_m:
            return Assessment("LOW_CONFIDENCE", "POOR_ACCURACY")
        return None

    def _noise(self, *points: P) -> float:
        return max(self.policy.stationary_radius_m, *(p.accuracy_m or 0 for p in points))

    def _count(self, point: P) -> list[tuple[P, Assessment]]:
        noise = self._noise(point, self.anchor)
        moved = distance_m(self.anchor, point)
        if moved <= noise:
            self.unconfirmed = None
            return [(point, Assessment("ACCEPTED"))]
        if self.unconfirmed is None and moved <= 2 * noise:
            self.unconfirmed = point
            return [(point, Assessment("ACCEPTED"))]
        results = []
        if departure := self.unconfirmed:
            counted = Assessment("ACCEPTED", segment_distance_m=distance_m(self.anchor, departure))
            results.append((departure, counted))
            moved = distance_m(departure, point)
            self.anchor = departure
            self.unconfirmed = None
        if moved > noise:
            self.anchor = point
        else:
            moved = 0.0
        return [*results, (point, Assessment("ACCEPTED", segment_distance_m=moved))]


def assess(points: Sequence[Point], policy: TrackingPolicy) -> list[Assessment]:
    """Assess `points`, which must be sorted by event_time, returning one result per point."""
    return assess_with(Assessor(policy), points)


def assess_with(assessor: Assessor, points: Sequence[Point]) -> list[Assessment]:
    # By identity: two points can be equal. A confirmed departure replaces its first result.
    results = {id(p): result for point in points for p, result in assessor.add(point)}
    return [results[id(point)] for point in points]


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
