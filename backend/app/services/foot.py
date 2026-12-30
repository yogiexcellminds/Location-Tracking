"""Point quality and distance for walking and running. Pure: no database, no clock.

People on foot are slow and GPS errs by as much as they move, so they need stricter rules than
gps.Assessor has for driving:

1. A point must be reachable at the mode's top speed, plus what the accuracies of both points allow.
   This also holds after a gap, and over half a minute, so that a vehicle does not pass in steps.
2. Three such rejected points in a row that agree with each other are accepted: then the points
   before them were the wrong ones. The way between is unknown, so it is a gap.
3. If only the first points of the trip came before, those are rejected and the trip starts anew.
4. Two minutes in one place is standing still. Its drift is not counted, also not what was counted
   before it was recognised, until the phone has clearly left.
"""

from collections.abc import Sequence
from dataclasses import dataclass
from statistics import median

from app.services import gps
from app.services.gps import Assessment, Assessor, Point, distance_m
from app.services.policy import TrackingPolicy

VERSION = "foot-1"
AGREEING = 3
STANDING_SECONDS = 120
STANDING_POINTS = 5
# Phones measure speed much better than small movements. Slow walking is about 0.8 m/s.
WALKING_MPS = 0.7
STEADY_SECONDS = 30
# Phones that claim a few metres are often wrong by more.
LEAST_ERROR_M = 10.0


@dataclass(frozen=True)
class Place:
    """The middle of where a phone stands still, and how much is known about it."""

    latitude: float
    longitude: float
    weight: float


class FootAssessor[P: Point](Assessor[P]):
    def __init__(
        self,
        policy: TrackingPolicy,
        previous: P | None = None,
        anchor: P | None = None,
        unconfirmed: P | None = None,
        start: Sequence[P] = (),
        suspects: Sequence[P] = (),
        recent: Sequence[P] = (),
        centre: Place | None = None,
    ):
        super().__init__(policy, previous, anchor, unconfirmed)
        self.start = list(start)  # the first points, until there are enough to trust them
        self.suspects = list(suspects)  # rejected in a row, and agreeing with each other
        self.recent = list(recent)  # the last two minutes on the move
        self.centre = centre  # set while standing still

    def add(self, point: P) -> list[tuple[P, Assessment]]:
        if refused := self._refused(point):
            return [(point, refused)]
        if self.previous is None:
            self._begin(point)
            self.start = [point]
            return [(point, Assessment("ACCEPTED"))]
        latest = self.suspects[-1] if self.suspects else self.previous
        if _seconds(latest, point) <= 0:
            return [(point, Assessment("REJECTED", "DUPLICATE_TIMESTAMP"))]
        if not self._follows(point):
            return self._suspect(point)

        self.suspects = []
        if self.start:
            self.start = [*self.start, point] if len(self.start) + 1 < AGREEING else []
        if _seconds(self.previous, point) > self.policy.gap_threshold_seconds:
            self._begin(point)
            return [(point, Assessment("ACCEPTED", gap_before=True))]
        self.previous = point
        return self._move(point)

    def _begin(self, point: P) -> None:
        self.previous = self.anchor = point
        self.unconfirmed = self.centre = None
        self.recent = [point]

    def _follows(self, point: P) -> bool:
        earlier = next(
            (p for p in reversed(self.recent) if _seconds(p, point) >= STEADY_SECONDS), None
        )
        return self._reachable(self.previous, point) and (
            earlier is None or self._reachable(earlier, point)
        )

    def _reachable(self, a: P, b: P) -> bool:
        farthest = self.policy.max_speed_mps * _seconds(a, b)
        allowance = sum(max(LEAST_ERROR_M, p.accuracy_m or 0) for p in (a, b))
        return distance_m(a, b) <= farthest + allowance

    def _noise(self, *points: P) -> float:
        # The errors of both ends of a step add up. Many short steps between rough points would
        # make the way much longer than it was.
        return max(self.policy.stationary_radius_m, sum(p.accuracy_m or 0 for p in points))

    def _suspect(self, point: P) -> list[tuple[P, Assessment]]:
        agrees = all(
            self._reachable(p, point) and _seconds(p, point) <= self.policy.gap_threshold_seconds
            for p in self.suspects
        )
        self.suspects = [*self.suspects, point] if agrees else [point]
        if len(self.suspects) < AGREEING:
            return [(point, Assessment("REJECTED", "IMPLAUSIBLE_SPEED"))]
        wrong, (first, *rest) = self.start, self.suspects
        self.start, self.suspects = [], []
        self._begin(first)
        results = [(p, Assessment("REJECTED", "INACCURATE_START")) for p in wrong]
        results.append((first, Assessment("ACCEPTED", gap_before=not wrong)))
        for p in rest:
            self.previous = p
            results += self._move(p)
        return results

    def _move(self, point: P) -> list[tuple[P, Assessment]]:
        if self.centre:
            return self._stand(self.centre, point)
        self.recent.append(point)
        while (
            len(self.recent) > STANDING_POINTS
            and _seconds(self.recent[1], point) >= STANDING_SECONDS
        ):
            del self.recent[0]
        if not self._is_standing():
            return self._count(point)
        first, *rest = self.recent
        self.centre = _middle(self.recent)
        self.recent, self.unconfirmed = [], None
        # The last steps before standing still.
        arrival = distance_m(first, self.centre)
        if arrival <= self._noise(first, point):
            arrival = 0.0
        return [
            (rest[0], Assessment("ACCEPTED", segment_distance_m=arrival)),
            *((p, Assessment("ACCEPTED")) for p in rest[1:]),
        ]

    def _is_standing(self) -> bool:
        points = self.recent
        if len(points) < STANDING_POINTS or _seconds(points[0], points[-1]) < STANDING_SECONDS:
            return False
        speeds = [p.speed_mps for p in points if p.speed_mps is not None]
        if len(speeds) > len(points) / 2 and median(speeds) >= WALKING_MPS:
            return False
        middle = _middle(points)
        accuracy = median(p.accuracy_m or 0 for p in points)
        radius = 1.5 * max(self.policy.stationary_radius_m, accuracy)
        return all(distance_m(middle, p) <= radius for p in points)

    def _stand(self, centre: Place, point: P) -> list[tuple[P, Assessment]]:
        if distance_m(centre, point) <= 2 * self._noise(point):
            self.unconfirmed = None
            weight = _weight(point)
            total = centre.weight + weight
            share = weight / total
            self.centre = Place(
                centre.latitude + share * (point.latitude - centre.latitude),
                centre.longitude + share * (point.longitude - centre.longitude),
                total,
            )
            return [(point, Assessment("ACCEPTED"))]
        left = self.unconfirmed
        if left is None:
            self.unconfirmed = point
            return [(point, Assessment("ACCEPTED"))]
        away = Assessment("ACCEPTED", segment_distance_m=distance_m(centre, left))
        self._begin(left)
        self.previous = point
        return [(left, away), *self._move(point)]


def _seconds(a: Point, b: Point) -> float:
    return (b.event_time - a.event_time).total_seconds()


def _weight(point: Point) -> float:
    # A phone that claims two metres does not deserve to outvote all others.
    return 1 / max(5.0, point.accuracy_m or 0) ** 2


def _middle(points: Sequence[Point]) -> Place:
    weights = [_weight(p) for p in points]
    total = sum(weights)
    return Place(
        sum(w * p.latitude for w, p in zip(weights, points, strict=True)) / total,
        sum(w * p.longitude for w, p in zip(weights, points, strict=True)) / total,
        total,
    )


def assess(points: Sequence[Point], policy: TrackingPolicy) -> list[Assessment]:
    """Assess `points`, sorted by event_time, with a policy from TrackingPolicy.for_trip."""
    return gps.assess_with(FootAssessor(policy), points)
