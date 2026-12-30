"""Trips: every Start and Stop of tracking, seen by the engineer and in the portal."""

import uuid
from datetime import UTC, datetime, timedelta

import pytest
from conftest import PASSWORD, Phone, add_user, point

from app.models import ManagerRegion, Region

# 07:10 on 25 December in Asia/Kolkata, which is still 24 December's evening in New York.
MORNING = datetime(2025, 12, 25, 1, 40, tzinfo=UTC)
DAY = "2025-12-25"


def sign_in(client, username):
    tokens = client.post("/auth/token", json={"username": username, "password": PASSWORD})
    headers = {"Authorization": f"Bearer {tokens.json()['access_token']}"}
    return lambda path, **params: client.get(path, params=params, headers=headers)


def drive(phone, start, minutes=5, end=True):
    trip_id = phone.start(start)
    points = [point(start + timedelta(minutes=i), lat=18.5 + i * 0.005) for i in range(minutes)]
    points[-1]["accuracy_m"] = 500  # not good enough to count
    phone.batch("/locations/batch", points, trip_id)
    if end:
        body = {"ended_at": (start + timedelta(minutes=minutes)).isoformat()}
        ended = phone.client.patch(
            f"/tracking/sessions/{trip_id}", json=body, headers=phone.headers
        )
        assert ended.status_code == 200, ended.text
    return trip_id


@pytest.fixture
def rahul(db, client):
    add_user(db, "rahul", "ENGINEER")
    return Phone(client, "rahul")


@pytest.fixture
def priya(db, client):
    user = add_user(db, "priya", "ENGINEER")
    user.display_name = " Priya  Rao "
    db.commit()
    return Phone(client, "priya")


def test_each_start_is_a_new_trip_named_after_its_start(client, rahul):
    first = drive(rahul, MORNING)
    second = drive(rahul, MORNING + timedelta(minutes=30), end=False)
    reply = sign_in(client, "rahul")("/mobile/trips").json()
    assert reply["more"] is False
    assert [(t["trip_id"], t["name"], t["status"]) for t in reply["items"]] == [
        (second, "Trip, 25 Dec 2025, 7:40 AM", "ACTIVE"),
        (first, "Trip, 25 Dec 2025, 7:10 AM", "ENDED"),
    ]


def test_engineers_see_only_their_own_trips(client, rahul, priya):
    mine, other = drive(rahul, MORNING), drive(priya, MORNING)
    get = sign_in(client, "rahul")
    assert [t["trip_id"] for t in get("/mobile/trips").json()["items"]] == [mine]
    assert get(f"/mobile/trips/{other}").status_code == 404
    assert get(f"/mobile/trips/{uuid.uuid4()}").status_code == 404
    assert get("/trips").status_code == get(f"/trips/{mine}").status_code == 403
    assert client.get("/mobile/trips").status_code == 401


def test_own_trip_details(client, rahul):
    trip = sign_in(client, "rahul")(f"/mobile/trips/{drive(rahul, MORNING)}").json()
    assert trip["distance_m"] == pytest.approx(3 * 553, rel=0.01)
    assert (trip["points_used"], trip["points_not_used"]) == (4, 1)
    assert trip["device"] == "Samsung SM-A546E"
    assert datetime.fromisoformat(trip["ended_at"]) == MORNING + timedelta(minutes=5)


def test_a_trip_without_points_is_listed(client, rahul):
    trip_id = rahul.start(MORNING)
    get = sign_in(client, "rahul")
    assert get("/mobile/trips").json()["items"][0]["distance_m"] == 0
    assert get(f"/mobile/trips/{trip_id}").json()["points_used"] == 0


def test_own_trips_come_in_pages(client, rahul):
    ids = [rahul.start(MORNING + timedelta(hours=i)) for i in range(3)][::-1]
    get = sign_in(client, "rahul")
    first = get("/mobile/trips", limit=2).json()
    last = get("/mobile/trips", limit=2, offset=2).json()
    assert ([t["trip_id"] for t in first["items"]], first["more"]) == (ids[:2], True)
    assert ([t["trip_id"] for t in last["items"]], last["more"]) == (ids[2:], False)


def test_admin_sees_every_trip_and_its_points(db, client, rahul, priya):
    add_user(db, "boss", "ADMIN")
    ids = {drive(rahul, MORNING), drive(priya, MORNING)}
    get = sign_in(client, "boss")
    page = get("/trips").json()
    assert page["total"] == 2
    assert {t["trip_id"] for t in page["items"]} == ids
    for row in page["items"]:
        trip = get(f"/trips/{row['trip_id']}").json()
        assert len(trip.pop("points")) == 5
        assert trip.pop("photos") == []
        assert trip == row


def test_portal_filters(db, client, rahul, priya):
    add_user(db, "boss", "ADMIN")
    # Just before midnight in Asia/Kolkata: it belongs to the day it started.
    late = drive(rahul, datetime(2025, 12, 25, 18, 28, tzinfo=UTC))
    drive(rahul, datetime(2025, 12, 25, 18, 31, tzinfo=UTC))
    drive(priya, MORNING)
    get = sign_in(client, "boss")
    items = get("/trips").json()["items"]
    engineer = next(t["engineer_id"] for t in items if t["engineer"] == "Rahul")
    found = get("/trips", from_date=DAY, to_date=DAY, engineer_id=engineer).json()
    assert ([t["trip_id"] for t in found["items"]], found["total"]) == ([late], 1)


def test_own_trips_of_chosen_dates(client, rahul):
    # Both around midnight in Asia/Kolkata, which decides, not UTC.
    late = drive(rahul, datetime(2025, 12, 25, 18, 28, tzinfo=UTC))
    after = drive(rahul, datetime(2025, 12, 25, 18, 31, tzinfo=UTC))
    get = sign_in(client, "rahul")

    def ids(**dates):
        return [t["trip_id"] for t in get("/mobile/trips", **dates).json()["items"]]

    assert ids(from_date=DAY, to_date=DAY) == [late]
    assert ids(from_date="2025-12-26") == [after]
    assert ids(to_date="2025-12-24") == []
    assert ids(from_date=DAY, to_date="2025-12-26") == ids() == [after, late]
    assert get("/mobile/trips", from_date="yesterday").status_code == 422


def test_trip_details_without_points_are_those_of_the_phone(db, client, rahul):
    add_user(db, "boss", "ADMIN")
    trip = drive(rahul, MORNING)
    light = sign_in(client, "boss")(f"/trips/{trip}", points=False).json()
    assert "points" not in light
    assert light == sign_in(client, "rahul")(f"/mobile/trips/{trip}").json()


@pytest.mark.parametrize("role", ["ENGINEER", "MANAGER", "ADMIN"])
def test_sign_in_tells_the_role(db, client, role):
    add_user(db, "someone", role)
    body = {"username": "someone", "password": PASSWORD}
    assert client.post("/auth/token", json=body).json()["role"] == role


def test_manager_sees_only_trips_of_their_regions(db, client, rahul, priya):
    west = Region(region_id=uuid.uuid4(), region_code="WEST", region_name="West")
    db.add(west)
    db.flush()
    mira = add_user(db, "mira", "MANAGER")
    db.add(ManagerRegion(user_id=mira.user_id, region_id=west.region_id))
    engineer = add_user(db, "asha", "ENGINEER").engineer
    engineer.region_id = west.region_id
    db.commit()
    theirs, other = drive(Phone(client, "asha"), MORNING), drive(rahul, MORNING)
    get = sign_in(client, "mira")
    page = get("/trips").json()
    assert ([t["trip_id"] for t in page["items"]], page["total"]) == ([theirs], 1)
    assert get(f"/trips/{theirs}").status_code == 200
    assert get(f"/trips/{other}", points=False).status_code == 404
    assert get(f"/trips/{other}").status_code == 404


def test_route_of_a_day_names_its_trips(db, client, rahul, priya):
    add_user(db, "boss", "ADMIN")
    # 23:58 the evening before until 00:02, then two trips on the day itself.
    overnight = drive(rahul, datetime(2025, 12, 24, 18, 28, tzinfo=UTC))
    first = drive(rahul, MORNING)
    second = drive(rahul, MORNING + timedelta(hours=1), end=False)
    drive(rahul, MORNING + timedelta(days=1))
    drive(priya, MORNING)
    get = sign_in(client, "boss")
    engineer = next(
        t["engineer_id"] for t in get("/trips").json()["items"] if t["engineer"] == "Rahul"
    )
    route = get("/routes", engineer_id=engineer, day=DAY).json()
    assert [t["trip_id"] for t in route["trips"]] == [overnight, first, second]
    assert route["trips"][1]["name"] == "Trip, 25 Dec 2025, 7:10 AM"
    assert {p["session_id"] for p in route["points"]} == {overnight, first, second}


def test_alerts_say_which_trip_they_belong_to(db, client, rahul):
    add_user(db, "boss", "ADMIN")
    trip_id = drive(rahul, MORNING)
    event = {
        "client_record_id": str(uuid.uuid4()),
        "session_id": trip_id,
        "event_type": "GPS_DISABLED",
        "event_time": MORNING.isoformat(),
        "detection_source": "CONFIRMED",
    }
    rahul.batch("/device-events/batch", [event])
    assert sign_in(client, "boss")("/alerts").json()["items"][0]["session_id"] == trip_id


def test_own_route_is_broken_where_it_is_unknown(client, rahul, priya):
    trip_id = drive(rahul, MORNING)  # the last of its five points does not count
    later = MORNING + timedelta(hours=2)
    rahul.batch("/locations/batch", [point(later), point(later + timedelta(minutes=1))], trip_id)
    path = f"/mobile/trips/{trip_id}/route"
    route = sign_in(client, "rahul")(path).json()
    # Straight on, so only the ends of the four used points are needed.
    assert route["lines"][0] == [[18.5, 73.85], [18.515, 73.85]]
    assert len(route["lines"]) == 2
    assert "{z}" in route["map"]["tile_url"]
    assert sign_in(client, "priya")(path).status_code == 404
    assert client.get(path).status_code == 401


def test_route_of_a_trip_without_points_is_empty(client, rahul):
    trip_id = rahul.start(MORNING)
    assert sign_in(client, "rahul")(f"/mobile/trips/{trip_id}/route").json()["lines"] == []
    details = sign_in(client, "rahul")(f"/mobile/trips/{trip_id}").json()
    assert details["area"] is None


def test_details_say_which_part_of_the_map_the_trip_covers(client, rahul):
    details = sign_in(client, "rahul")(f"/mobile/trips/{drive(rahul, MORNING)}").json()
    assert details["area"] == [[18.5, 73.85], [18.515, 73.85]]
    assert "{z}" in details["map"]["tile_url"]


def test_large_replies_are_compressed(client, rahul):
    for i in range(5):
        drive(rahul, MORNING + timedelta(hours=i))
    get = sign_in(client, "rahul")
    assert get("/mobile/trips").headers["content-encoding"] == "gzip"
    assert "content-encoding" not in get("/mobile/configuration").headers
