"""Walking and running from the upload to every map. Pure rules are tested in test_foot.py."""

import math
import random
import uuid
from datetime import timedelta

import pytest
from conftest import Phone, add_user, point
from sqlalchemy import select
from test_live import at
from test_portal import Portal

from app.models import GpsPoint, TrackingSession
from app.services import activity, policy, summaries
from app.services.days import today

METRE = 1 / 111_000


@pytest.fixture
def phone(db, client):
    add_user(db, "asha", "ENGINEER")
    add_user(db, "boss", "ADMIN")
    return Phone(client, "asha")


def walk(start, count=60, seed=1, begin=0):
    """North, then a corner to the east, with one point far off and drift at the end."""
    rng = random.Random(seed)
    records = []
    for i in range(count):
        steps = min(i, count - 20)
        north, east = 14 * min(steps, count // 3), 14 * max(0, steps - count // 3)
        if i == count // 2:
            east += 3000
        records.append(
            point(
                start + timedelta(seconds=begin + 10 * i),
                18.52 + (north + rng.gauss(0, 6)) * METRE,
                73.85 + (east + rng.gauss(0, 6)) * METRE,
                accuracy_m=12.0,
            )
        )
    return records


def send(phone, trip, records):
    reply = phone.batch("/locations/batch", records, trip)
    assert reply.json()["accepted_count"] == len(records), reply.text


def get(phone, path):
    reply = phone.client.get(path, headers=phone.headers)
    assert reply.status_code == 200, reply.text
    return reply.json()


def fresh(records):
    return [record | {"client_record_id": str(uuid.uuid4())} for record in records]


def test_12_offline_late_and_repeated_uploads_give_the_same_route(phone, start_time):
    records = walk(start_time)
    trips = []
    for way in ("online", "offline", "mixed"):
        trip = phone.start(start_time, 10, "WALKING")
        own = fresh(records)
        if way == "online":
            for record in own:
                send(phone, trip, [record])
        elif way == "offline":
            send(phone, trip, own)
        else:
            random.Random(3).shuffle(own)
            for i in range(0, len(own), 7):
                send(phone, trip, own[i : i + 7])
                send(phone, trip, own[i : i + 7])  # the reply was lost
        trips.append(
            (
                get(phone, f"/mobile/trips/{trip}/route")["lines"],
                get(phone, f"/mobile/trips/{trip}")["distance_m"],
                get(phone, f"/mobile/trips/{trip}")["points_used"],
            )
        )
    assert trips[0] == trips[1] == trips[2]
    assert trips[0][2] == 59


def test_15_recorded_points_stay_as_they_were_sent(db, phone, start_time):
    records = walk(start_time)
    trip = phone.start(start_time, 10, "WALKING")
    send(phone, trip, records)
    get(phone, f"/mobile/trips/{trip}/route")
    db.expire_all()
    stored = {str(p.client_record_id): p for p in db.scalars(select(GpsPoint))}
    assert len(stored) == 60
    for record in records:
        kept = stored[record["client_record_id"]]
        assert (kept.latitude, kept.longitude, kept.accuracy_m) == (
            record["latitude"],
            record["longitude"],
            record["accuracy_m"],
        )
    far = stored[records[30]["client_record_id"]]
    assert (far.validation_status, far.rejection_reason) == ("REJECTED", "IMPLAUSIBLE_SPEED")


@pytest.mark.parametrize("mode", ["WALKING", "RUNNING"])
def test_every_map_draws_the_same_line(client, phone, start_time, mode):
    trip = phone.start(start_time, 10, mode)
    send(phone, trip, walk(start_time))
    boss = Portal(client, "boss")
    details = boss.get(f"/trips/{trip}").json()["points"]
    engineer = boss.get("/me").json()["engineers"][0]["engineer_id"]
    day = details[0]["event_time"][:10]
    days = [
        p
        for offset in (-1, 0, 1)
        for p in boss.get(
            "/routes",
            engineer_id=engineer,
            day=str(today().fromisoformat(day) + timedelta(days=offset)),
        ).json()["points"]
    ]
    line = [p["line"] for p in details]
    assert [p["line"] for p in days] == line
    assert line[30] is None, "the rejected point is not on the line"
    drawn = [place for place in line if place]
    phone_line = get(phone, f"/mobile/trips/{trip}/route")["lines"][0]
    for lat, lon in phone_line:
        assert min(math.dist((lat, lon), place) for place in drawn) < 2e-6
    # Standing still at the end is one place.
    assert len({tuple(place) for place in line[-8:]}) == 1


def test_driving_is_drawn_through_the_recorded_points(client, phone, start_time):
    trip = phone.start(start_time, 10, "DRIVING")
    send(phone, trip, walk(start_time))
    points = Portal(client, "boss").get(f"/trips/{trip}").json()["points"]
    assert {p["line"] for p in points} == {None}


def test_the_marker_of_someone_standing_still_does_not_wander(client, phone):
    from test_live import now

    start = now() - timedelta(minutes=10)
    trip = phone.start(start, 10, "WALKING")
    rng = random.Random(5)
    seen = set()
    for i in range(60):
        lat = 18.52 + rng.gauss(0, 10) * METRE
        send(phone, trip, [point(start + timedelta(seconds=10 * i + 9), lat, accuracy_m=15.0)])
        if i > 40:
            seen.add(at(client, "Asha")["latitude"])
    assert max(seen) - min(seen) < 2 * METRE
    assert at(client, "Asha")["status"] == "STOPPED"


def test_the_phone_gets_the_interval_for_walking_and_running(db, phone):
    assert get(phone, "/mobile/configuration")["foot_interval_seconds"] == 10
    boss = db.scalar(select(add_user.__globals__["User"]).filter_by(username="boss"))
    policy.save(db, policy.TrackingPolicy(foot_interval_seconds=5), boss)
    db.commit()
    assert get(phone, "/mobile/configuration")["foot_interval_seconds"] == 5


def test_trips_from_before_these_rules_keep_their_distance_and_gaps(db, phone, start_time):
    trip = phone.start(start_time, 10, "WALKING")
    send(phone, trip, walk(start_time))
    session = db.get_one(TrackingSession, uuid.UUID(trip))
    rules = policy.TrackingPolicy()
    assert summaries.gap_seconds(session, rules) == 90
    session.assessed = session.assessed | {"rules": session.assessed["rules"] | {"version": "1.0"}}
    assert summaries.gap_seconds(session, rules) == 900
    session.travel_mode = "DRIVING"
    assert summaries.gap_seconds(session, rules) == 900
    assert activity.VERSION == 1, "a new version would work out all past days again"
