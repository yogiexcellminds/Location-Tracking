import math
import random
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import pytest

from app.services.stops import cell, find_stops, path_cells, share_repeated

T0 = datetime(2026, 12, 23, 4, 0, tzinfo=UTC)
LAT = 111_320
LON = 111_320 * math.cos(math.radians(18.52))


@dataclass
class P:
    seconds: float
    north_m: float = 0
    east_m: float = 0
    gap_before: bool = False

    @property
    def event_time(self):
        return T0 + timedelta(seconds=self.seconds)

    @property
    def latitude(self):
        return 18.52 + self.north_m / LAT

    @property
    def longitude(self):
        return 73.85 + self.east_m / LON


def stay(first, minutes, north=0.0, drift=8, every=30):
    rng = random.Random(first)
    return [
        P(first + i * every, north + rng.gauss(0, drift), rng.gauss(0, drift))
        for i in range(minutes * 60 // every + 1)
    ]


def drive(first, start_m, end_m, speed=10.0, every=30):
    step = speed * every
    count = int(abs(end_m - start_m) / step)
    sign = 1 if end_m > start_m else -1
    return [P(first + i * every, start_m + sign * i * step) for i in range(1, count + 1)]


def find(points):
    return find_stops(points, 100, 600)


def test_a_stop_between_two_drives():
    there = drive(0, 0, 3000)
    halt = stay(there[-1].seconds + 30, 25, north=3000)
    away = drive(halt[-1].seconds, 3000, 6000)
    (stop,) = find(there + halt + away)
    assert stop.seconds == pytest.approx(25 * 60, abs=60)
    assert abs(stop.latitude - P(0, 3000).latitude) * LAT < 15


@pytest.mark.parametrize(("minutes", "count"), [(9, 0), (10, 1), (60, 1)])
def test_the_configured_time_decides(minutes, count):
    assert len(find(stay(0, minutes))) == count


def test_the_configured_radius_decides():
    pacing = [P(i * 60, north_m=(i % 2) * 150) for i in range(30)]
    assert find_stops(pacing, 60, 600) == []
    assert len(find_stops(pacing, 200, 600)) == 1


def test_one_stray_point_does_not_split_a_stop():
    points = stay(0, 30)
    points[20] = P(points[20].seconds, 180, 0)
    assert len(find(points)) == 1


def test_two_customers_in_a_row_are_two_stops():
    first = stay(0, 15)
    second = stay(first[-1].seconds + 120, 15, north=600)
    assert len(find(first + second)) == 2


def test_a_gap_is_never_part_of_a_stop():
    after = stay(5000, 8)
    after[0].gap_before = True
    assert find(stay(0, 8) + after) == []


def test_a_slow_walk_is_not_a_stop():
    assert find([P(i * 5, north_m=i * 5 * 0.8) for i in range(700)]) == []


def test_a_stop_at_the_longest_interval():
    assert len(find(stay(0, 20, every=300))) == 1


def test_nothing_to_find():
    assert find([]) == []
    assert find([P(0)]) == []


def path(east=0.0, first=0, last=5000, every=300):
    return path_cells([P(i, m, east) for i, m in enumerate(range(first, last + 1, every))])


def test_the_same_road_again_repeats_even_with_other_points_and_drift():
    assert share_repeated(path(every=170, east=30), path(every=430)) > 0.95


def test_a_route_elsewhere_does_not_repeat():
    assert share_repeated(path(east=1000), path()) == 0


def test_half_the_way_is_half():
    assert share_repeated(path(), path(last=2500)) == pytest.approx(0.5, abs=0.08)


def test_a_path_has_no_line_across_a_gap():
    a, b = P(0), P(1, north_m=5000, gap_before=True)
    assert path_cells([a, b]) == [cell(a.latitude, a.longitude), cell(b.latitude, b.longitude)]


def test_no_path_repeats_nothing():
    assert share_repeated([], path()) == 0
