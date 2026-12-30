"""Walking and running. The numbers in the names are those of the agreed test cases."""

import math
import random
from dataclasses import dataclass

import pytest
from test_gps import METRES_PER_DEGREE_LAT, P

from app.services import foot
from app.services.policy import TrackingPolicy
from app.services.smoothing import smooth

WALKING, RUNNING = "WALKING", "RUNNING"
SPEED = {WALKING: 5 / 3.6, RUNNING: 12 / 3.6}


@dataclass
class Drawn:
    event_time: object
    latitude: float
    longitude: float
    accuracy_m: float
    segment_distance_m: float
    gap_before: bool


def assess(points, mode=WALKING, interval=10):
    return foot.assess(points, TrackingPolicy().for_trip(mode, interval))


def accepted(points, results):
    return [
        Drawn(
            p.event_time,
            p.latitude,
            p.longitude,
            p.accuracy_m,
            r.segment_distance_m,
            r.gap_before,
        )
        for p, r in zip(points, results, strict=True)
        if r.status == "ACCEPTED"
    ]


def metres(place):
    return (place[1] - 73.85) * 105_600, (place[0] - 18.52) * METRES_PER_DEGREE_LAT


def drawn(points, results, mode=WALKING):
    return [metres(place) for place in smooth(accepted(points, results), mode)]


def off(place, path):
    """Metres from a place to the nearest part of a path."""
    best = math.inf
    for (ax, ay), (bx, by) in zip(path, path[1:], strict=False):
        dx, dy = bx - ax, by - ay
        length = dx * dx + dy * dy
        t = ((place[0] - ax) * dx + (place[1] - ay) * dy) / length if length else 0
        t = min(1, max(0, t))
        best = min(best, math.hypot(place[0] - ax - t * dx, place[1] - ay - t * dy))
    return best


def straight(mode=WALKING, count=60, interval=10, accuracy=8, seed=None):
    rng = random.Random(seed)
    error = accuracy / 1.5 if seed is not None else 0
    return [
        P(
            i * interval,
            i * interval * SPEED[mode] + rng.gauss(0, error),
            rng.gauss(0, error),
            accuracy_m=accuracy,
        )
        for i in range(count)
    ]


def reasons(results):
    return [r.reason for r in results if r.reason]


def total(results):
    return sum(r.segment_distance_m for r in results)


@pytest.mark.parametrize("interval", [5, 10])
@pytest.mark.parametrize("mode", [WALKING, RUNNING])
@pytest.mark.parametrize("seed", range(5))
def test_1_and_2_good_gps_keeps_every_point(mode, interval, seed):
    points = straight(mode, 1200 // interval, interval, 6, seed)
    results = assess(points, mode, interval)
    assert reasons(results) == []
    assert not any(r.gap_before for r in results)
    true = (len(points) - 1) * interval * SPEED[mode]
    assert total(results) == pytest.approx(true, rel=0.05)


@pytest.mark.parametrize(("mode", "metres_off"), [(WALKING, 3000), (RUNNING, 500), (WALKING, 500)])
def test_3_and_4_a_single_jump_is_rejected(mode, metres_off):
    points = straight(mode)
    clean = total(assess(points, mode))
    points[30] = P(300, points[30].north_m, metres_off)
    results = assess(points, mode)
    assert results[30].reason == "IMPLAUSIBLE_SPEED"
    assert reasons(results) == ["IMPLAUSIBLE_SPEED"]
    assert total(results) == pytest.approx(clean, rel=0.03)
    assert max(abs(x) for x, _ in drawn(points, results, mode)) < 1


def test_5_three_matching_points_are_accepted_and_the_route_goes_on():
    points = straight(count=30)
    points += [P(300 + i * 10, 2000 + i * 14, 0) for i in range(30)]
    results = assess(points)
    assert reasons(results) == []
    assert results[30].gap_before, "how the phone got there is not known"
    assert results[30].segment_distance_m == 0
    assert total(results) == pytest.approx(2 * 29 * 14, rel=0.08)


def test_5_two_matching_points_are_not_enough():
    points = straight()
    points[30] = P(300, 2000)
    points[31] = P(310, 2010)
    results = assess(points)
    assert reasons(results) == ["IMPLAUSIBLE_SPEED"] * 2


def test_6_scattered_points_stay_rejected():
    points = straight()
    for i, (north, east) in enumerate([(3000, 0), (0, -2500), (-1500, 1500)]):
        points[30 + i] = P(300 + i * 10, north, east)
    results = assess(points)
    assert [r.reason for r in results[30:33]] == ["IMPLAUSIBLE_SPEED"] * 3
    assert len(reasons(results)) == 3
    assert not any(r.gap_before for r in results)


@pytest.mark.parametrize("mode", [WALKING, RUNNING])
@pytest.mark.parametrize("interval", [5, 10])
def test_7_smoothing_comes_closer_to_the_true_path(mode, interval):
    raw_off, line_off = 0.0, 0.0
    for seed in range(20):
        rng = random.Random(seed)
        points = []
        for i in range(120):
            accuracy = rng.uniform(30, 50)
            points.append(
                P(
                    i * interval,
                    i * interval * SPEED[mode] + rng.gauss(0, accuracy / 1.5),
                    rng.gauss(0, accuracy / 1.5),
                    accuracy_m=accuracy,
                )
            )
        results = assess(points, mode, interval)
        raw_off += sum(abs(p.east_m) for p in points) / len(points)
        line = drawn(points, results, mode)
        line_off += sum(abs(x) for x, _ in line) / len(line)
    assert line_off < 0.6 * raw_off


@pytest.mark.parametrize("interval", [5, 10])
@pytest.mark.parametrize("seed", range(12))
def test_8_standing_still_draws_no_zigzag_and_adds_almost_nothing(seed, interval):
    rng = random.Random(seed)
    north = east = 0.0
    points = []
    keep = 0.9 ** (interval / 10)
    for i in range(1800 // interval):
        # Real drift wanders slowly instead of jumping around.
        north = keep * north + math.sqrt(1 - keep**2) * rng.gauss(0, 13)
        east = keep * east + math.sqrt(1 - keep**2) * rng.gauss(0, 13)
        points.append(P(i * interval, north, east, accuracy_m=20))
    results = assess(points, interval=interval)
    assert total(results) < 60
    line = drawn(points, results)
    assert len(set(line[len(line) // 4 : len(line) * 3 // 4])) == 1


def test_8_walking_on_after_standing_still_is_counted():
    walk = straight(count=40)
    end = walk[-1]
    rng = random.Random(4)
    still = [P(end.seconds + 10 * i, end.north_m + rng.gauss(0, 4), rng.gauss(0, 4), 8)
             for i in range(1, 60)]  # fmt: skip
    on = [P(still[-1].seconds + 10 * i, end.north_m + 14 * i, 0) for i in range(1, 40)]
    results = assess(walk + still + on)
    assert total(results) == pytest.approx(78 * 14, rel=0.05)


def test_8_walking_in_a_small_circle_is_not_standing_still():
    points = []
    for i in range(120):
        angle = i * 14 / 22
        points.append(
            P(i * 10, 22 * math.cos(angle), 22 * math.sin(angle), accuracy_m=5, speed_mps=1.4)
        )
    assert total(assess(points)) > 500


@pytest.mark.parametrize("mode", [WALKING, RUNNING])
@pytest.mark.parametrize("interval", [5, 10])
@pytest.mark.parametrize("seed", range(5))
def test_9_a_corner_is_not_cut(mode, interval, seed):
    rng = random.Random(seed)
    leg = 40 * interval * SPEED[mode]
    points = []
    for i in range(81):
        way = i * interval * SPEED[mode]
        north, east = min(way, leg), max(0, way - leg)
        points.append(
            P(i * interval, north + rng.gauss(0, 2), east + rng.gauss(0, 2), accuracy_m=5)
        )
    line = drawn(points, assess(points, mode, interval), mode)
    assert off((0, leg), line) < 10


@pytest.mark.parametrize(("silence", "dashed"), [(60, False), (120, True)])
def test_10_only_a_long_silence_is_a_gap(silence, dashed):
    points = straight(count=30)
    last = points[-1]
    later = last.seconds + silence
    points += [
        P(later + i * 10, last.north_m + (silence + i * 10) * SPEED[WALKING]) for i in range(20)
    ]
    results = assess(points)
    assert reasons(results) == []
    assert results[30].gap_before is dashed
    assert sum(r.gap_before for r in results) == dashed


def test_10_a_jump_after_a_silence_is_still_a_jump():
    points = [*straight(count=30), P(290 + 120, 3000), P(290 + 130, 29 * 14 + 150)]
    results = assess(points)
    assert reasons(results) == ["IMPLAUSIBLE_SPEED"]
    assert results[31].gap_before


@pytest.mark.parametrize("wrong", [1, 2])
def test_14_a_wrong_start_is_removed(wrong):
    points = straight()
    for i in range(wrong):
        points[i] = P(i * 10, 3000, 100)
    results = assess(points)
    assert reasons(results) == ["INACCURATE_START"] * wrong
    assert not any(r.gap_before for r in results)
    assert max(y for _, y in drawn(points, results)) < 60 * 14 + 5
    assert total(results) == pytest.approx((59 - wrong) * 14, rel=0.05)


def test_14_a_rough_start_does_not_count():
    points = straight()
    points[0] = P(0, 200, 200, accuracy_m=180)
    results = assess(points)
    assert [r.status for r in results[:2]] == ["LOW_CONFIDENCE", "ACCEPTED"]
    assert not results[1].gap_before


@pytest.mark.parametrize("interval", [5, 10])
def test_a_vehicle_does_not_pass_as_walking(interval):
    walk = straight(count=30, interval=interval, accuracy=15)
    end = walk[-1]
    ride = [
        P(end.seconds + i * interval, end.north_m + i * interval * 40 / 3.6, accuracy_m=15)
        for i in range(1, 60)
    ]
    results = assess(walk + ride, interval=interval)
    assert sum(r.status == "ACCEPTED" for r in results[30:]) <= 5
    assert total(results) < 29 * interval * SPEED[WALKING] + 150


def test_trips_of_older_apps_with_a_long_interval_are_not_all_gaps():
    results = assess(straight(count=30, interval=300), interval=300)
    assert not any(r.gap_before for r in results)
    assert total(results) == pytest.approx(29 * 300 * SPEED[WALKING], rel=0.01)


def test_driving_and_unknown_trips_keep_the_general_limits():
    policy = TrackingPolicy()
    for mode in ("DRIVING", None):
        assert policy.for_trip(mode, 60) == policy


def test_very_short_trips_can_be_drawn():
    assert smooth([], WALKING) == []
    points = straight(count=1)
    assert drawn(points, assess(points)) == [pytest.approx((0, 0), abs=0.01)]
