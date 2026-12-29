"""Matched routes: the queue, what is stored, and what the phone and the portal get."""

import uuid
from datetime import UTC, datetime, timedelta

import pytest
from conftest import PASSWORD, Phone, add_user, point
from roads import ROAD_LON, Roads
from sqlalchemy import func, select, text

from app.config import get_settings
from app.jobs import match_routes
from app.models import GpsPoint, ManagerRegion, Region, RouteMatch, RoutePiece
from app.services import routes, valhalla

MORNING = datetime(2025, 12, 25, 1, 40, tzinfo=UTC)
METRE = 1 / 111_195
RAW_LON = ROAD_LON + 0.0002  # about 20 m beside the road


@pytest.fixture
def roads(monkeypatch):
    roads = Roads()
    monkeypatch.setattr(get_settings(), "valhalla_url", "http://valhalla.test")
    monkeypatch.setattr(valhalla, "trace_attributes", roads.trace_attributes)
    monkeypatch.setattr(valhalla, "status", roads.status)
    # These tests match a trip several times within a second.
    monkeypatch.setattr(routes, "PAUSE_DURING_TRIP", timedelta(0))
    return roads


@pytest.fixture
def rahul(db, client):
    add_user(db, "rahul", "ENGINEER")
    return Phone(client, "rahul")


def start(phone, mode="WALKING"):
    trip_id = str(uuid.uuid4())
    body = {
        "session_id": trip_id,
        "device_id": phone.device_id,
        "started_at": MORNING.isoformat(),
        "interval_seconds": 30,
    }
    reply = phone.post("/tracking/sessions", body | ({"travel_mode": mode} if mode else {}))
    assert reply.status_code == 200, reply.text
    return trip_id


def walk(phone, trip_id, first, last, lon=RAW_LON):
    """Points `first` to `last`, 50 m and 30 s apart."""
    records = [
        point(MORNING + timedelta(seconds=30 * i), lat=18.5 + 50 * i * METRE, lon=lon)
        for i in range(first, last)
    ]
    reply = phone.batch("/locations/batch", records, trip_id)
    assert reply.json()["accepted_count"] == last - first, reply.text
    return records


def stop(phone, trip_id, after=100):
    body = {"ended_at": (MORNING + timedelta(seconds=30 * after)).isoformat()}
    path = f"/tracking/sessions/{trip_id}"
    assert phone.client.patch(path, json=body, headers=phone.headers).status_code == 200


def get(phone, path, status=200, **params):
    reply = phone.client.get(path, params=params, headers=phone.headers)
    assert reply.status_code == status, reply.text
    return reply.json()


def route(phone, trip_id, **params):
    return get(phone, f"/mobile/trips/{trip_id}/route", **params)


def lons(line):
    return {lon for _, lon in line}


def due(db, trip_id):
    db.expire_all()
    return db.get_one(RouteMatch, uuid.UUID(trip_id))


def test_a_finished_trip_is_shown_on_the_road(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 30)
    stop(rahul, trip_id)
    before = route(rahul, trip_id)
    assert (before["matching"]["status"], before["kinds"]) == ("PENDING", ["GPS"])

    assert match_routes.run_once() == 1
    after = route(rahul, trip_id)
    assert after["kinds"] == ["MATCHED"]
    assert lons(after["lines"][0]) == {ROAD_LON}
    assert after["lines"][0][0][0] == pytest.approx(18.5)
    assert after["matching"]["status"] == "MATCHED"
    assert after["matching"]["final"] is True
    assert after["matching"]["distance_m"] == pytest.approx(29 * 50, rel=0.01)
    assert get(rahul, f"/mobile/trips/{trip_id}")["matching"] == after["matching"]
    assert match_routes.run_once() == 0

    match = due(db, trip_id)
    assert match.engine_version == "3.9.3-test"
    assert match.map_data_at is not None


def test_recorded_points_and_their_distance_do_not_change(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    stop(rahul, trip_id)

    def recorded():
        db.expire_all()
        columns = GpsPoint.__table__.columns
        return db.execute(select(*columns).order_by(GpsPoint.event_time)).all()

    before, distance = recorded(), get(rahul, f"/mobile/trips/{trip_id}")["distance_m"]
    match_routes.run_once()
    assert recorded() == before
    assert get(rahul, f"/mobile/trips/{trip_id}")["distance_m"] == distance
    original = route(rahul, trip_id, original=True)
    assert original["kinds"] == ["GPS"]
    assert lons(original["lines"][0]) == {RAW_LON}


def test_the_route_grows_during_the_trip_without_starting_over(db, rahul, roads):
    trip_id = start(rahul)
    for first in range(0, 60, 6):
        walk(rahul, trip_id, first, first + 6)
        assert match_routes.run_once() == 1
        now = route(rahul, trip_id)
        assert now["kinds"] == ["MATCHED"]
        assert now["matching"]["final"] is False
        assert now["lines"][0][-1][0] == pytest.approx(18.5 + 50 * (first + 5) * METRE, abs=1e-5)
    assert max(len(r["shape"]) for r in roads.requests) <= 30

    # What has not been matched yet is shown as recorded, attached to the rest.
    walk(rahul, trip_id, 60, 64)
    now = route(rahul, trip_id)
    assert now["kinds"] == ["MATCHED", "GPS"]
    assert now["lines"][0][-1] == now["lines"][1][0]

    roads.requests.clear()
    stop(rahul, trip_id)
    match_routes.run_once()
    assert [len(r["shape"]) for r in roads.requests] == [64], "the whole trip once more"
    assert route(rahul, trip_id)["matching"]["final"] is True


def test_points_that_arrive_late_are_fitted_in(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    walk(rahul, trip_id, 40, 60)
    match_routes.run_once()
    walk(rahul, trip_id, 20, 40)
    match_routes.run_once()
    length = route(rahul, trip_id)["matching"]["distance_m"]
    assert length == pytest.approx(59 * 50, rel=0.01)
    stop(rahul, trip_id)
    match_routes.run_once()
    walk(rahul, trip_id, 60, 70)
    assert route(rahul, trip_id)["matching"]["final"] is False
    match_routes.run_once()
    now = route(rahul, trip_id)["matching"]
    assert (now["final"], now["distance_m"]) == (True, pytest.approx(69 * 50, rel=0.01))


def test_valhalla_down_keeps_the_trip_and_tries_again(db, rahul, roads):
    roads.down = True
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    stop(rahul, trip_id)
    assert match_routes.run_once() == 0
    now = route(rahul, trip_id)
    assert (now["matching"]["status"], now["kinds"]) == ("FAILED", ["GPS"])
    assert "connection refused" not in str(now), "not the engineer's concern"
    match = due(db, trip_id)
    assert (match.attempts, match.error) == (0, "URLError: connection refused")
    wait = match.next_attempt_at - datetime.now(UTC)
    assert timedelta(seconds=50) < wait <= timedelta(minutes=1)
    assert match_routes.run_once() == 0, "it waits"

    # Uploads work as usual, and do not make it ask more often.
    walk(rahul, trip_id, 20, 30)
    assert match_routes.run_once() == 0

    roads.down = False
    match = due(db, trip_id)
    match.next_attempt_at = datetime.now(UTC)
    db.commit()
    assert match_routes.run_once() == 1
    now = route(rahul, trip_id)
    assert (now["matching"]["status"], now["kinds"]) == ("MATCHED", ["MATCHED"])
    assert due(db, trip_id).attempts == 0


def test_a_failure_during_the_trip_keeps_what_was_matched(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    match_routes.run_once()
    roads.down = True
    walk(rahul, trip_id, 20, 30)
    match_routes.run_once()
    now = route(rahul, trip_id)
    assert (now["matching"]["status"], now["kinds"]) == ("FAILED", ["MATCHED", "GPS"])


def test_an_outage_is_noticed_once_and_not_for_every_trip(db, rahul, roads):
    trips = [start(rahul) for _ in range(3)]
    for trip_id in trips:
        walk(rahul, trip_id, 0, 5)
    roads.down = True
    match_routes.run_once()
    assert sorted(due(db, t).status for t in trips) == ["FAILED", "PENDING", "PENDING"]


def test_a_trip_that_keeps_failing_is_given_up(db, rahul, roads, monkeypatch):
    def hopeless(*_):
        raise valhalla.Unavailable("TimeoutError: timed out")

    monkeypatch.setattr(valhalla, "trace_attributes", hopeless)
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    waits = []
    while (match := due(db, trip_id)).next_attempt_at and len(waits) < 50:
        match.next_attempt_at = datetime.now(UTC)
        db.commit()
        assert match_routes.run_once() == 1
        if after := due(db, trip_id).next_attempt_at:
            waits.append((after - datetime.now(UTC)).total_seconds())
    assert len(waits) == routes.MAX_ATTEMPTS - 1
    assert waits[0] == pytest.approx(10, abs=2)
    assert waits[-1] == pytest.approx(1800, abs=2)
    assert route(rahul, trip_id)["kinds"] == ["GPS"]


def test_no_road_nearby(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20, lon=ROAD_LON + 0.01)
    stop(rahul, trip_id)
    match_routes.run_once()
    now = route(rahul, trip_id)
    assert (now["matching"]["status"], now["kinds"]) == ("NOT_MATCHED", ["GPS"])
    assert now["matching"]["matched_distance_m"] == 0
    assert due(db, trip_id).next_attempt_at is None


def test_partly_on_roads(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    walk(rahul, trip_id, 20, 30, lon=ROAD_LON + 0.002)
    stop(rahul, trip_id)
    match_routes.run_once()
    now = route(rahul, trip_id)
    assert now["matching"]["status"] == "PARTLY_MATCHED"
    assert now["kinds"] == ["MATCHED", "GPS"]
    assert 0 < now["matching"]["matched_distance_m"] < now["matching"]["distance_m"]


def test_one_strange_trip_does_not_stop_the_others(db, rahul, roads, monkeypatch):
    first = start(rahul)
    walk(rahul, first, 0, 20)
    monkeypatch.setattr(valhalla, "trace_attributes", lambda *_: {"edges": 1, "shape": 5})
    match_routes.run_once()
    match = due(db, first)
    assert (match.status, match.error) == ("FAILED", "Unexpected TypeError")


def test_older_apps_and_servers_without_valhalla_work_as_before(db, rahul, roads, monkeypatch):
    trip_id = start(rahul, mode=None)
    walk(rahul, trip_id, 0, 20)
    stop(rahul, trip_id)
    assert match_routes.run_once() == 0
    assert db.scalar(select(func.count()).select_from(RouteMatch)) == 0
    now = route(rahul, trip_id)
    assert (now["matching"], now["kinds"], lons(now["lines"][0])) == (None, ["GPS"], {RAW_LON})

    other = start(rahul)
    walk(rahul, other, 0, 20)
    monkeypatch.setattr(get_settings(), "valhalla_url", "")
    assert route(rahul, other)["matching"] is None


def test_an_unknown_way_of_travelling_is_refused(rahul):
    body = {
        "session_id": str(uuid.uuid4()),
        "device_id": rahul.device_id,
        "started_at": MORNING.isoformat(),
        "interval_seconds": 30,
        "travel_mode": "FLYING",
    }
    assert rahul.post("/tracking/sessions", body).status_code == 422


def test_two_workers_do_not_take_the_same_trip(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 5)
    match = due(db, trip_id)
    match.locked_until = datetime.now(UTC) + timedelta(minutes=1)
    db.commit()
    assert match_routes.run_once() == 0
    match.locked_until = datetime.now(UTC) - timedelta(seconds=1)  # that worker has died
    db.commit()
    assert match_routes.run_once() == 1


def test_points_arriving_while_valhalla_works_are_not_forgotten(db, rahul, roads, monkeypatch):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    answer, late = roads.trace_attributes, [True]

    def slow(*args):
        if late.pop() if late else False:
            walk(rahul, trip_id, 20, 25)
            stop(rahul, trip_id)
        return answer(*args)

    monkeypatch.setattr(valhalla, "trace_attributes", slow)
    assert match_routes.run_once() == 2
    now = route(rahul, trip_id)["matching"]
    assert (now["final"], now["distance_m"]) == (True, pytest.approx(24 * 50, rel=0.01))


def test_routes_are_stored_as_geography(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    match_routes.run_once()
    pieces = db.execute(
        text("SELECT ST_SRID(geom::geometry), ST_Length(geom), distance_m FROM route_pieces")
    ).all()
    assert {srid for srid, _, _ in pieces} == {4326}
    for _, measured, stored in pieces:
        assert stored == pytest.approx(measured, rel=0.01)


# region Portal


def portal(client, username):
    tokens = client.post("/auth/token", json={"username": username, "password": PASSWORD})
    return {"Authorization": f"Bearer {tokens.json()['access_token']}"}


def test_the_portal_shows_the_route_and_can_match_again(db, client, rahul, roads):
    add_user(db, "boss", "ADMIN")
    headers = portal(client, "boss")
    roads.down = True
    trip_id = start(rahul, "DRIVING")
    walk(rahul, trip_id, 0, 20)
    stop(rahul, trip_id)
    match_routes.run_once()
    reply = client.get(f"/trips/{trip_id}/route", headers=headers).json()
    assert reply["matching"]["error"] == "URLError: connection refused"
    assert client.get(f"/trips/{trip_id}", headers=headers).json()["travel_mode"] == "DRIVING"

    roads.down = False
    reply = client.post(f"/trips/{trip_id}/match", headers=headers)
    assert reply.status_code == 202, reply.text
    assert match_routes.run_once() == 1
    reply = client.get(f"/trips/{trip_id}/route", headers=headers).json()
    assert (reply["kinds"], reply["matching"]["status"]) == (["MATCHED"], "MATCHED")
    assert reply["matching"]["error"] is None


def test_trips_that_cannot_be_matched_say_why(db, client, rahul, roads, monkeypatch):
    add_user(db, "boss", "ADMIN")
    headers = portal(client, "boss")
    old = start(rahul, mode=None)
    reply = client.post(f"/trips/{old}/match", headers=headers)
    assert (reply.status_code, reply.json()["error"]["code"]) == (409, "TRAVEL_MODE_UNKNOWN")
    monkeypatch.setattr(get_settings(), "valhalla_url", "")
    reply = client.post(f"/trips/{old}/match", headers=headers)
    assert (reply.status_code, reply.json()["error"]["code"]) == (409, "MATCHING_OFF")


def test_routes_of_others_are_not_found(db, client, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 5)
    add_user(db, "priya", "ENGINEER")
    other = Phone(client, "priya")
    get(other, f"/mobile/trips/{trip_id}/route", status=404)
    get(rahul, f"/trips/{trip_id}/route", status=403)
    assert rahul.post(f"/trips/{trip_id}/match", {}).status_code == 403

    west = Region(region_id=uuid.uuid4(), region_code="WEST", region_name="West")
    db.add(west)
    db.flush()
    manager = add_user(db, "meera", "MANAGER")
    db.add(ManagerRegion(user_id=manager.user_id, region_id=west.region_id))
    db.commit()
    headers = portal(client, "meera")
    assert client.get(f"/trips/{trip_id}/route", headers=headers).status_code == 404
    assert client.post(f"/trips/{trip_id}/match", headers=headers).status_code == 404
    assert client.get(f"/trips/{trip_id}/route").status_code == 401


# endregion


def test_pieces_go_with_their_match(db, rahul, roads):
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 20)
    match_routes.run_once()
    db.delete(due(db, trip_id))
    db.commit()
    assert db.scalar(select(func.count()).select_from(RoutePiece)) == 0
    assert routes.state(db, uuid.UUID(trip_id)) is None


def test_a_trip_in_progress_is_not_matched_at_every_upload(db, rahul, roads, monkeypatch):
    monkeypatch.setattr(routes, "PAUSE_DURING_TRIP", timedelta(seconds=30))
    trip_id = start(rahul)
    walk(rahul, trip_id, 0, 10)
    assert match_routes.run_once() == 1
    walk(rahul, trip_id, 10, 12)
    assert match_routes.run_once() == 0
    db.expire_all()
    match = db.get(RouteMatch, uuid.UUID(trip_id))
    wait = match.next_attempt_at - match.matched_at
    assert wait == timedelta(seconds=30)
