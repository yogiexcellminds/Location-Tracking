"""The rules for placing points on roads. The last part needs a real Valhalla: VALHALLA_TEST_URL,
with roads that include Pune."""

import math
import os
import random
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import pytest
from roads import ROAD_LON, Roads, encode

from app.services import gps, matching, valhalla
from app.services.matching import GPS, MATCHED, metres
from app.services.policy import TrackingPolicy

START = datetime(2025, 12, 25, 1, 40, tzinfo=UTC)
METRE = 1 / 111_195


@dataclass
class P:
    event_time: datetime
    latitude: float
    longitude: float
    accuracy_m: float | None = 10
    is_mock: bool = False
    segment_distance_m: float = 0
    gap_before: bool = False
    received_at: datetime = START + timedelta(days=1)


def accepted(points, **policy):
    """As the server stores them."""
    kept = []
    for p, result in zip(points, gps.assess(points, TrackingPolicy(**policy)), strict=True):
        if result.status == "ACCEPTED":
            p.segment_distance_m, p.gap_before = result.segment_distance_m, result.gap_before
            kept.append(p)
    return kept


def north(count, step_m=50, off_m=lambda i: 0, every=10):
    return [
        P(
            START + timedelta(seconds=i * every),
            18.5 + i * step_m * METRE,
            ROAD_LON + off_m(i) * METRE / math.cos(math.radians(18.5)),
        )
        for i in range(count)
    ]


def ask(roads):
    return lambda request: roads.trace_attributes("", request, 1)


def test_the_encoded_line_is_read():
    line = [(18.5, 73.85), (18.501234, 73.849999), (-3.2, 0.000001)]
    assert valhalla.decode(encode(line)) == line


def test_drift_beside_a_road_is_moved_onto_it():
    points = accepted(north(30, off_m=lambda i: 15 * (-1) ** i))
    result = matching.match(points, "WALKING", ask(Roads()))
    assert [p.kind for p in result.pieces if p.distance_m][:1] == [MATCHED]
    assert {lon for p in result.pieces for _, lon in p.line} == {ROAD_LON}
    assert sum(p.distance_m for p in result.pieces) == pytest.approx(29 * 50, rel=0.01)


def test_where_there_is_no_road_the_recorded_points_are_kept():
    # Into a yard 200 m from the road and back.
    points = accepted(north(40, off_m=lambda i: 200 if 10 <= i < 20 else 0, every=30))
    pieces = matching.match(points, "WALKING", ask(Roads())).pieces[:3]
    assert [p.kind for p in pieces] == [MATCHED, GPS, MATCHED]
    assert len(pieces[1].line) == 12
    for before, after in zip(pieces, pieces[1:], strict=False):
        assert before.line[-1] == after.line[0]
        assert before.ends_at == after.starts_at


def test_no_road_at_all_is_never_called_matched():
    roads = Roads()
    roads.no_match = True
    points = accepted(north(20))
    pieces = matching.match(points, "DRIVING", ask(roads)).pieces
    assert {p.kind for p in pieces} == {GPS}
    assert sum(p.distance_m for p in pieces) == pytest.approx(
        sum(p.segment_distance_m for p in points)
    )


def test_a_long_way_round_is_not_believed():
    """The road between two points is ten times what was recorded."""
    points = accepted(north(2, step_m=100))
    a, b = ((p.latitude, p.longitude) for p in points)
    reply = {
        "shape": encode([a, (a[0], a[1] + 0.005), b]),
        "edges": [{"begin_shape_index": 0, "end_shape_index": 2}],
        "matched_points": [
            {"lat": lat, "lon": lon, "type": "matched", "edge_index": 0} for lat, lon in (a, b)
        ],
    }
    assert [p.kind for p in matching.match(points, "DRIVING", lambda _: reply).pieces] == [GPS]


def test_a_break_reported_by_valhalla_is_not_drawn_as_a_road():
    points = accepted(north(4))
    roads = Roads()

    def broken(request):
        reply = roads.trace_attributes("", request, 1)
        reply["matched_points"][1]["begin_route_discontinuity"] = True
        reply["matched_points"][2]["end_route_discontinuity"] = True
        return reply

    kinds = [p.kind for p in matching.match(points, "WALKING", broken).pieces]
    assert kinds == [MATCHED, GPS, MATCHED]


def test_nothing_joins_the_two_sides_of_a_signal_gap():
    points = north(20)
    for p in points[10:]:
        p.event_time += timedelta(hours=1)
    pieces = matching.match(accepted(points), "WALKING", ask(Roads())).pieces
    gap = [(a, b) for a, b in zip(pieces, pieces[1:], strict=False) if a.ends_at != b.starts_at]
    assert len(gap) == 1
    assert gap[0][1].starts_at - gap[0][0].ends_at > timedelta(hours=1)


@pytest.mark.parametrize(
    ("mode", "costing"),
    [("WALKING", "pedestrian"), ("RUNNING", "pedestrian"), ("DRIVING", "auto")],
)
def test_each_way_of_travelling_uses_its_own_roads(mode, costing):
    roads = Roads()
    matching.match(accepted(north(5)), mode, ask(roads))
    assert {r["costing"] for r in roads.requests} == {costing}


def test_a_single_point_and_no_point():
    roads = Roads()
    assert matching.match([], "WALKING", ask(roads)).pieces == []
    (piece,) = matching.match(accepted(north(1)), "WALKING", ask(roads)).pieces
    assert (piece.kind, piece.distance_m) == (GPS, 0)
    assert roads.requests == []


def test_long_trips_are_sent_in_parts_and_stay_whole():
    roads = Roads()
    points = accepted(north(2500, step_m=100))
    pieces = matching.match(points, "DRIVING", ask(roads)).pieces
    assert len(roads.requests) > 2
    for request in roads.requests:
        shape = request["shape"]
        assert len(shape) <= matching.WINDOW + 1
        assert metres((shape[0]["lat"], 0), (shape[-1]["lat"], 0)) < 200_000
    assert {p.kind for p in pieces} == {MATCHED}
    assert sum(p.distance_m for p in pieces) == pytest.approx(2499 * 100, rel=0.001)
    for a, b in zip(pieces, pieces[1:], strict=False):
        assert (a.ends_at, a.line[-1]) == (b.starts_at, b.line[0])


def in_steps(points, mode, ask, step):
    """As the worker does during a trip."""
    pieces, settled, sizes = [], None, []
    for count in [*range(step, len(points), step), len(points)]:
        seen = points[:count]
        if settled:
            counted = [p for p in seen if p.event_time <= settled and p.segment_distance_m > 0]
            first = counted[-matching.CONTEXT :][0].event_time if counted else settled
            seen = [p for p in seen if p.event_time >= first]
        sizes.append(len(seen))
        result = matching.match(seen, mode, ask, settled)
        pieces = [p for p in pieces if settled and p.ends_at <= settled] + result.pieces
        settled = result.settled_until
    return pieces, sizes


def test_matching_during_the_trip_gives_the_same_route_without_starting_over():
    points = accepted(north(400, off_m=lambda i: 10 * math.sin(i)))
    whole = matching.match(points, "WALKING", ask(Roads())).pieces
    pieces, sizes = in_steps(points, "WALKING", ask(Roads()), 12)
    assert max(sizes) <= 12 + 3 * matching.CONTEXT
    for a, b in zip(pieces, pieces[1:], strict=False):
        assert a.ends_at == b.starts_at
        assert metres(a.line[-1], b.line[0]) < 1
    length = sum(p.distance_m for p in pieces)
    assert length == pytest.approx(sum(p.distance_m for p in whole), rel=0.001)


# region With real roads

URL = os.environ.get("VALHALLA_TEST_URL")
real = pytest.mark.skipif(not URL, reason="VALHALLA_TEST_URL is not set")
WALK = [(18.5560, 73.7800), (18.5600, 73.7815), (18.5588, 73.7842), (18.5560, 73.7800)]
DRIVE = [(18.5560, 73.7800), (18.5700, 73.7750), (18.5300, 73.8300)]


def really(request):
    return valhalla.trace_attributes(URL, request, 15)


def planned(stops, costing):
    """A path that is certain to exist, to walk along with an error added."""
    places = [{"lat": a, "lon": b, "type": "through"} for a, b in stops]
    places[0]["type"] = places[-1]["type"] = "break"
    reply = valhalla._call(f"{URL}/route", {"locations": places, "costing": costing}, 15)
    return [p for leg in reply["trip"]["legs"] for p in valhalla.decode(leg["shape"])]


def travel(line, speed, every, error_m, seed=1, stop_s=0, silent=None):
    """Points along the line. The error drifts, as it does between buildings."""
    chance = random.Random(seed)
    east = METRE / math.cos(math.radians(line[0][0]))
    dx = dy = 0.0
    points, seconds, left = [], 0, 0.0
    total = sum(metres(a, b) for a, b in zip(line, line[1:], strict=False))
    travelled = [(a, b, metres(a, b)) for a, b in zip(line, line[1:], strict=False)]
    covered, stopped = 0.0, 0
    while covered < total:
        left = covered
        for a, b, length in travelled:  # noqa: B007
            if left <= length and length:
                break
            left -= length
        share = left / length
        dx, dy = (0.9 * d + 0.436 * chance.gauss(0, error_m) for d in (dx, dy))
        at = START + timedelta(seconds=seconds)
        if not (silent and silent[0] <= covered / total < silent[1]):
            points.append(
                P(
                    at,
                    a[0] + share * (b[0] - a[0]) + dy * METRE,
                    a[1] + share * (b[1] - a[1]) + dx * east,
                    error_m * 1.5,
                )
            )
        seconds += every
        if covered > total / 2 and stopped < stop_s:
            stopped += every
        else:
            covered += speed * every
    return points


def error(line, other):
    """Average and largest distance of `line` from `other`."""
    offs = [
        min(matching._distance_to(p, a, b)[0] for a, b in zip(other, other[1:], strict=False))
        for p in line
    ]
    return sum(offs) / len(offs), max(offs)


def dense(line):
    out = []
    for a, b in zip(line, line[1:], strict=False):
        parts = max(1, int(metres(a, b) / 10))
        out += [
            (a[0] + (b[0] - a[0]) * i / parts, a[1] + (b[1] - a[1]) * i / parts)
            for i in range(parts)
        ]
    return [*out, line[-1]]


SCENARIOS = {
    "walking": (WALK, "WALKING", 1.4, 5, 5, {}),
    "running": (WALK, "RUNNING", 3, 5, 5, {}),
    "walking, much drift": (WALK, "WALKING", 1.4, 5, 12, {}),
    "standing for ten minutes": (WALK, "WALKING", 1.4, 5, 12, {"stop_s": 600}),
    "walking, every 30 s": (WALK, "WALKING", 1.4, 30, 8, {}),
    "driving": (DRIVE, "DRIVING", 9, 5, 8, {}),
    "driving, much drift": (DRIVE, "DRIVING", 9, 5, 12, {}),
}


@real
@pytest.mark.parametrize("name", SCENARIOS)
def test_real_roads(name):
    stops, mode, speed, every, error_m, more = SCENARIOS[name]
    true = planned(stops, matching.COSTING[mode])
    length = matching._length(true)
    for seed in range(3):
        points = accepted(travel(true, speed, every, error_m, seed, **more))
        pieces = matching.match(points, mode, really).pieces
        line = dense([p for piece in pieces for p in piece.line])
        recorded = dense([(p.latitude, p.longitude) for p in points])
        before, after = error(recorded, true), error(line, true)
        drawn = matching._length(line)
        print(
            f"{name}: true {length:.0f} m, GPS line {matching._length(recorded):.0f} m, "
            f"matched {drawn:.0f} m; error {before[0]:.1f} -> {after[0]:.1f} m, "
            f"largest {before[1]:.0f} -> {after[1]:.0f} m"
        )
        assert after[0] < before[0] / 2
        assert after[1] < 80
        # Neither a shortcut nor a way round.
        assert drawn == pytest.approx(length, rel=0.08)


@real
def test_real_roads_signal_loss_is_not_filled_in():
    true = planned(DRIVE, "auto")
    points = accepted(
        travel(true, 9, 5, 5, silent=(0.3, 0.6)), interval_seconds=5, gap_threshold_seconds=60
    )
    pieces = matching.match(points, "DRIVING", really).pieces
    assert sum(a.ends_at != b.starts_at for a, b in zip(pieces, pieces[1:], strict=False)) == 1
    drawn = sum(p.distance_m for p in pieces)
    assert drawn == pytest.approx(0.7 * matching._length(true), rel=0.05)


@real
def test_real_roads_during_the_trip_and_afterwards_agree():
    points = accepted(travel(planned(WALK, "pedestrian"), 1.4, 5, 10))
    whole = matching.match(points, "WALKING", really).pieces
    pieces, _ = in_steps(points, "WALKING", really, 12)
    for a, b in zip(pieces, pieces[1:], strict=False):
        assert metres(a.line[-1], b.line[0]) < 25
    average, _ = error(
        dense([p for x in pieces for p in x.line]), [p for x in whole for p in x.line]
    )
    assert average < 3


@real
def test_real_roads_eight_hours_every_five_seconds():
    once = planned(WALK, "pedestrian")
    points = accepted(travel(once * 13, 1.4, 5, 8))
    assert len(points) > 5000
    began = datetime.now()
    pieces = matching.match(points, "WALKING", really).pieces
    took = (datetime.now() - began).total_seconds()
    print(f"{len(points)} points in {took:.2f} s")
    assert took < 10
    assert sum(p.distance_m for p in pieces if p.kind == MATCHED) > 0.9 * 13 * 3000


@real
def test_real_roads_open_sea_has_none():
    with pytest.raises(valhalla.NoMatch):
        really(
            {
                "shape": [{"lat": 17, "lon": 70}, {"lat": 17.001, "lon": 70}],
                "costing": "auto",
                "shape_match": "map_snap",
            }
        )


# endregion
