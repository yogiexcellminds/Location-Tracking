import random
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import pytest

from app.services.gps import assess, interval_counts, simplify
from app.services.policy import TrackingPolicy

T0 = datetime(2026, 12, 23, 4, 0, tzinfo=UTC)
METRES_PER_DEGREE_LAT = 110_650  # near Pune, 18.5 N
POLICY = TrackingPolicy()


@dataclass
class P:
    seconds: float
    north_m: float = 0
    east_m: float = 0
    accuracy_m: float | None = 8
    speed_mps: float | None = None
    is_mock: bool = False
    received_at: datetime = T0 + timedelta(days=1)

    @property
    def event_time(self):
        return T0 + timedelta(seconds=self.seconds)

    @property
    def latitude(self):
        return 18.52 + self.north_m / METRES_PER_DEGREE_LAT

    @property
    def longitude(self):
        return 73.85 + self.east_m / 105_600


def total(points):
    return sum(r.segment_distance_m for r in assess(points, POLICY))


def test_distance_follows_the_path_not_the_straight_line():
    # 1 km north, then 1 km back: the straight line from start to end is zero.
    out = [P(i * 60, north_m=i * 250) for i in range(5)]
    back = [P(300 + i * 60, north_m=750 - i * 250) for i in range(4)]
    assert total(out + back) == pytest.approx(2000, rel=0.01)


def test_parked_phone_adds_no_distance():
    rng = random.Random(1)
    points = [
        P(i * 30, rng.gauss(0, 5), rng.gauss(0, 5), accuracy_m=rng.uniform(5, 20))
        for i in range(960)
    ]
    assert total(points) == 0


def test_slow_walk_inside_the_radius_is_still_counted():
    points = [P(i * 30, north_m=i * 10) for i in range(101)]
    assert total(points) == pytest.approx(1000, rel=0.03)


def test_poor_accuracy_is_kept_but_not_counted():
    results = assess([P(0), P(60, 300, accuracy_m=400), P(120, accuracy_m=None), P(180)], POLICY)
    assert [r.status for r in results] == [
        "ACCEPTED",
        "LOW_CONFIDENCE",
        "LOW_CONFIDENCE",
        "ACCEPTED",
    ]
    assert sum(r.segment_distance_m for r in results) == 0


def test_implausible_jump_is_rejected_and_tracking_recovers():
    results = assess([P(0), P(60, 20_000), P(120, 500)], POLICY)
    assert results[1].reason == "IMPLAUSIBLE_SPEED"
    assert results[2].segment_distance_m == pytest.approx(500, rel=0.01)


def test_jump_after_a_long_stop_is_still_implausible():
    points = [P(i * 60) for i in range(120)] + [P(120 * 60, 20_000)]
    assert assess(points, POLICY)[-1].reason == "IMPLAUSIBLE_SPEED"


def test_mock_and_future_points_are_rejected():
    future = P(60, 100, received_at=T0 - timedelta(hours=1))
    results = assess([P(0), P(30, 100, is_mock=True), future], POLICY)
    assert [r.reason for r in results] == [None, "MOCK_LOCATION", "FUTURE_TIMESTAMP"]


def test_no_distance_is_invented_across_a_gap():
    results = assess([P(0), P(3600, 10_000), P(3660, 10_500)], POLICY)
    assert results[1].gap_before
    assert results[1].segment_distance_m == 0
    assert results[2].segment_distance_m == pytest.approx(500, rel=0.01)


def test_success_rate_counts_intervals_not_points():
    times = [T0, T0 + timedelta(seconds=5), T0 + timedelta(seconds=130)]
    assert interval_counts(T0, T0 + timedelta(minutes=4), 60, times) == (4, 2)


def test_policy_refuses_a_gap_shorter_than_the_interval():
    with pytest.raises(ValueError):
        TrackingPolicy(interval_seconds=300, gap_threshold_seconds=400)


def line(*metres):
    return [(P(0, north, east).latitude, P(0, north, east).longitude) for north, east in metres]


def test_a_simplified_line_keeps_ends_and_turns():
    north = [(i * 50, (i % 2) * 4) for i in range(20)]  # straight, with GPS noise
    then_east = [(950, i * 50) for i in range(1, 20)]
    route = line(*north, *then_east)
    kept = simplify(route, 10)
    assert kept[0] == route[0]
    assert kept[-1] == route[-1]
    assert len(kept) == 3
    assert simplify(route, 1)[5:] != kept[5:], "a small tolerance keeps the noise"


def test_a_simplified_round_trip_does_not_collapse():
    out = [(i * 50, 0) for i in range(20)]
    route = line(*out, *reversed(out))
    assert simplify(route, 10) == [route[0], route[19], route[-1]]


def test_simplifying_leaves_nothing_farther_away_than_promised():
    random.seed(3)
    north, east, places = 0.0, 0.0, []
    for _ in range(3000):
        north, east = north + random.uniform(-20, 40), east + random.uniform(-30, 30)
        places.append((north, east))
    route = line(*places)
    kept = [places[route.index(p)] for p in simplify(route, 10)]
    assert len(kept) < len(places) / 1.5

    def off(p, a, b):
        dx, dy = b[0] - a[0], b[1] - a[1]
        t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (dx * dx + dy * dy)
        t = min(1, max(0, t))
        return ((p[0] - a[0] - t * dx) ** 2 + (p[1] - a[1] - t * dy) ** 2) ** 0.5

    stretch = 0
    for p in places:
        if stretch + 1 < len(kept) - 1 and p == kept[stretch + 1]:
            stretch += 1
        assert off(p, kept[stretch], kept[stretch + 1]) < 10.2  # the two map scales differ a little


@pytest.mark.parametrize("metres", [[], [(0, 0)], [(0, 0), (1, 1)], [(5, 5)] * 4])
def test_very_short_lines_can_be_simplified(metres):
    assert len(simplify(line(*metres), 10)) == min(len(metres), 2)
