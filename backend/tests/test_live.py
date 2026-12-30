import random
import uuid
from datetime import UTC, datetime, timedelta

import pytest
from conftest import Phone, add_user, point
from sqlalchemy import select, update
from sqlalchemy.orm import Session
from test_portal import Portal, world  # noqa: F401

from app.db import get_engine
from app.models import (
    AuditLog,
    DailyActivity,
    DailySummary,
    Device,
    Engineer,
    GpsPoint,
    Stop,
    TrackingSession,
    TripPath,
)
from app.services import activity, live, policy, summaries
from app.services.days import today


def now():
    return datetime.now(UTC)


@pytest.fixture
def phones(db, client, world):  # noqa: F811
    """asha (Pune, below West) and ravi (South), each without a trip in progress."""
    db.execute(update(TrackingSession).values(status="ENDED", ended_at=TrackingSession.started_at))
    db.commit()
    return {name: Phone(client, name) for name in ("asha", "ravi")}


def at(client, name, username="boss", **filters):
    reply = Portal(client, username).get("/live", **filters)
    assert reply.status_code == 200, reply.text
    return next((i for i in reply.json()["items"] if i["engineer"] == name), None)


def send(phone, trip, *points):
    reply = phone.batch("/locations/batch", list(points), trip)
    assert reply.status_code == 200, reply.text
    assert reply.json()["rejected_count"] == 0


# Live positions


def test_a_point_is_live_as_soon_as_it_is_uploaded(client, phones):
    trip = phones["asha"].start(now(), interval=5)
    send(phones["asha"], trip, point(now(), 18.6, 73.9, speed_mps=1.5, battery_percent=71))
    row = at(client, "Asha")
    assert (row["status"], row["live"], row["region"]) == ("STOPPED", True, "Pune")
    assert (row["latitude"], row["longitude"]) == (18.6, 73.9)
    assert (row["speed_mps"], row["battery_percent"]) == (1.5, 71)
    send(phones["asha"], trip, point(now() + timedelta(seconds=5), 18.6005, 73.9))
    assert at(client, "Asha")["latitude"] == 18.6005


def test_moving_and_stopped_follow_the_counted_distance(client, phones):
    start = now() - timedelta(minutes=6)
    trip = phones["asha"].start(start, interval=10)
    drive = [point(start + timedelta(seconds=10 * i), 18.6 + i * 0.001) for i in range(18)]
    send(phones["asha"], trip, *drive)
    last = 18.617
    send(phones["asha"], trip, point(now() - timedelta(seconds=5), last + 0.001))
    row = at(client, "Asha")
    assert row["status"] == "MOVING"
    assert row["today_distance_m"] > 0 or start.date() != now().date()
    # Drift of a few metres for longer than the time looked back at.
    still = [
        point(now() + timedelta(seconds=10 * i), last + 0.001 + (i % 2) * 0.00005)
        for i in range(1, 9)
    ]
    send(phones["asha"], trip, *still)
    assert at(client, "Asha")["status"] == "STOPPED"


@pytest.mark.parametrize("interval", policy.INTERVALS)
def test_an_old_position_is_never_live(client, phones, interval):
    limit = live.fresh_seconds(interval)
    trip = phones["asha"].start(now() - timedelta(hours=1), interval=interval)
    send(phones["asha"], trip, point(now() - timedelta(seconds=limit + 5), 18.6))
    row = at(client, "Asha")
    assert (row["status"], row["live"], row["latitude"]) == ("OFFLINE", False, 18.6)
    # It has just been in touch, so the portal can say that only the location is missing.
    assert row["connected"] is True
    send(phones["asha"], trip, point(now() - timedelta(seconds=limit - 10), 18.6001))
    assert at(client, "Asha")["live"] is True


def test_a_late_upload_does_not_move_the_marker_back(client, phones):
    trip = phones["asha"].start(now() - timedelta(hours=1), interval=5)
    send(phones["asha"], trip, point(now(), 18.7))
    send(phones["asha"], trip, point(now() - timedelta(minutes=30), 18.6))
    assert at(client, "Asha")["latitude"] == 18.7


def test_fake_and_rough_locations_are_not_shown(client, phones):
    trip = phones["asha"].start(now(), interval=5)
    send(phones["asha"], trip, point(now(), 18.6))
    later = now() + timedelta(seconds=5)
    send(phones["asha"], trip, point(later, 28.6, is_mock=True), point(later, 19, accuracy_m=900))
    assert at(client, "Asha")["latitude"] == 18.6


def test_after_the_stop_only_the_last_position_remains(client, phones):
    trip = phones["asha"].start(now(), interval=5)
    send(phones["asha"], trip, point(now(), 18.6))
    phones["asha"].client.patch(
        f"/tracking/sessions/{trip}",
        json={"ended_at": now().isoformat()},
        headers=phones["asha"].headers,
    )
    row = at(client, "Asha")
    assert (row["status"], row["live"], row["latitude"]) == ("NOT_TRACKING", False, 18.6)


def test_a_new_trip_without_a_location_does_not_show_the_old_one_as_live(client, phones):
    first = phones["asha"].start(now() - timedelta(minutes=1), interval=60)
    send(phones["asha"], first, point(now(), 18.6))
    phones["asha"].client.patch(
        f"/tracking/sessions/{first}",
        json={"ended_at": now().isoformat()},
        headers=phones["asha"].headers,
    )
    phones["asha"].start(now(), interval=60)
    assert at(client, "Asha")["status"] == "OFFLINE"


def test_an_engineer_who_never_tracked_has_no_position(db, client, phones):
    add_user(db, "newcomer", "ENGINEER")
    row = at(client, "Newcomer")
    assert (row["status"], row["latitude"], row["recorded_at"]) == ("NOT_TRACKING", None, None)


def test_a_deactivated_phone_is_not_tracking(db, client, phones):
    trip = phones["asha"].start(now(), interval=5)
    send(phones["asha"], trip, point(now()))
    db.execute(update(Device).values(status="REVOKED"))
    db.commit()
    assert at(client, "Asha")["status"] == "NOT_TRACKING"


def test_a_manager_sees_only_their_regions_live(client, phones, world):  # noqa: F811
    for name in phones:
        trip = phones[name].start(now(), interval=5)
        send(phones[name], trip, point(now()))
    assert at(client, "Asha", "mira")["live"] is True
    assert at(client, "Ravi", "mira") is None
    assert at(client, "Ravi", "mira", engineer_id=world["ravi"]) is None
    assert at(client, "Ravi", "mira", region_id=world["south"]) is None
    assert at(client, "Ravi")["live"] is True
    assert at(client, "Asha", region_id=world["south"]) is None


def test_live_positions_need_a_portal_account(client, phones):
    assert client.get("/live").status_code == 401
    assert client.get("/live", headers=phones["asha"].headers).status_code == 403
    assert Portal(client, "boss").get("/live").headers["cache-control"] == "no-store"


# Uploads during a trip


def assessed(db, trip):
    db.expire_all()
    return [
        (p.validation_status, p.rejection_reason, round(p.segment_distance_m, 6), p.gap_before)
        for p in db.scalars(
            select(GpsPoint)
            .where(GpsPoint.session_id == uuid.UUID(trip))
            .order_by(GpsPoint.event_time, GpsPoint.client_record_id)
        )
    ]


def totals(db):
    return [
        (s.summary_date, round(s.total_distance_m, 6), s.valid_points, s.rejected_points,
         s.expected_intervals, s.successful_intervals)
        for s in db.scalars(select(DailySummary).order_by(DailySummary.summary_date))
    ]  # fmt: skip


@pytest.mark.parametrize("mode", [None, "WALKING", "RUNNING"])
@pytest.mark.parametrize("seed", range(6))
def test_adding_points_as_they_come_equals_calculating_the_whole_trip(db, client, seed, mode):
    """Random walks with drift, rough and fake points, jumps, gaps, late points and duplicates."""
    rng = random.Random(seed)
    add_user(db, "asha", "ENGINEER")
    phone = Phone(client, "asha")
    # Across midnight in India, so that two days are involved.
    midnight = datetime.combine(today(), datetime.min.time(), tzinfo=UTC) - timedelta(
        days=1, hours=5, minutes=30
    )
    clock = start = midnight - timedelta(minutes=8)
    trip = phone.start(start, interval=10, mode=mode)
    lat, points = 18.5, []
    for _ in range(120):
        clock += timedelta(
            seconds=rng.choice([10, 10, 10, 10, 30, 1000 if rng.random() < 0.1 else 10])
        )
        lat += rng.choice([0, 0, 0.0002, 0.0004, 0.001])
        jump = 1 if rng.random() < 0.03 else 0
        points.append(
            point(
                clock,
                lat + rng.gauss(0, 0.00006) + jump,
                accuracy_m=rng.choice([5, 8, 30, 45, 120]),
                is_mock=rng.random() < 0.03,
            )
        )
    late = points.pop(60)
    while points:
        size = rng.choice([1, 1, 1, 2, 7])
        batch, points = points[:size], points[size:]
        send(phone, trip, *batch)
        if rng.random() < 0.2:
            send(phone, trip, *batch)  # the reply was lost, so the phone sends it again
        if len(points) < 40 and late:
            send(phone, trip, late)
            late = None
    one_by_one = assessed(db, trip), totals(db)
    assert len(one_by_one[0]) == 120
    assert {status for status, *_ in one_by_one[0]} == {"ACCEPTED", "LOW_CONFIDENCE", "REJECTED"}
    summaries.recalculate(db, db.get(TrackingSession, uuid.UUID(trip)), policy.load(db))
    db.commit()
    assert (assessed(db, trip), totals(db)) == one_by_one


def test_an_upload_reads_only_what_is_new(db, client, start_time, monkeypatch):
    add_user(db, "asha", "ENGINEER")
    phone = Phone(client, "asha")
    trip = phone.start(start_time, interval=5)
    seen = []
    add = summaries.gps.Assessor.add
    monkeypatch.setattr(
        summaries.gps.Assessor, "add", lambda self, p: seen.append(p) or add(self, p)
    )
    for i in range(30):
        send(phone, trip, point(start_time + timedelta(seconds=5 * i), 18.5 + i * 0.001))
    assert len(seen) == 30
    # Other settings apply to the whole trip.
    boss = add_user(db, "boss", "ADMIN")
    policy.save(db, policy.TrackingPolicy(max_accuracy_m=5), boss)
    db.commit()
    send(phone, trip, point(start_time + timedelta(seconds=200), 18.6))
    assert len(seen) == 61
    assert {status for status, *_ in assessed(db, trip)} == {"LOW_CONFIDENCE"}


# Daily activity


# 9:30 in Asia/Kolkata on a past day.
DAY = today() - timedelta(days=2)
MORNING = datetime(DAY.year, DAY.month, DAY.day, 4, 0, tzinfo=UTC)


def update_activity(db):
    count = activity.update_changed(lambda: Session(get_engine()), policy.load, 20)
    db.expire_all()
    return count


def visit(phone, begin=MORNING, north=0.03, halt=30, silence=0):
    """Drives north for 10 min, stops for `halt` min, loses signal, and drives on for 10 min."""
    trip = phone.start(begin, interval=60)
    points = [point(begin + timedelta(minutes=i), 18.5 + north * i / 10) for i in range(11)]
    points += [
        point(begin + timedelta(minutes=10 + i), 18.5 + north + (i % 2) * 0.00005)
        for i in range(1, halt + 1)
    ]
    leave = 10 + halt + silence
    points += [
        point(begin + timedelta(minutes=leave + i), 18.5 + north * (1 + i / 10))
        for i in range(1, 11)
    ]
    send(phone, trip, *points)
    end = begin + timedelta(minutes=leave + 10)
    phone.client.patch(
        f"/tracking/sessions/{trip}", json={"ended_at": end.isoformat()}, headers=phone.headers
    )
    return trip


@pytest.fixture
def asha(db, client):
    add_user(db, "asha", "ENGINEER")
    return Phone(client, "asha")


def day_of(db, day=DAY):
    return db.scalars(select(DailyActivity).where(DailyActivity.activity_date == day)).one()


def test_a_day_is_split_into_travel_stops_and_gaps(db, asha):
    visit(asha, silence=40)
    assert update_activity(db) == 1
    day = day_of(db)
    assert (day.started_at, day.ended_at) == (MORNING, MORNING + timedelta(minutes=90))
    assert (day.stop_count, day.gap_count) == (1, 1)
    assert day.stopped_seconds == pytest.approx(30 * 60, abs=90)
    assert day.gap_seconds == pytest.approx(41 * 60, abs=90)
    total = day.travel_seconds + day.stopped_seconds + day.gap_seconds
    assert total == pytest.approx(90 * 60, abs=2)
    stop = db.scalars(select(Stop)).one()
    assert stop.latitude == pytest.approx(18.53, abs=0.0005)


def test_only_changed_days_are_worked_out_again(db, asha):
    trip = visit(asha)
    assert update_activity(db) == 1
    assert update_activity(db) == 0
    send(asha, trip, point(MORNING + timedelta(minutes=50, seconds=30), 18.561))
    assert update_activity(db) == 1
    assert db.scalars(select(Stop)).one()  # replaced, not added


def test_other_settings_apply_to_past_days_too(db, asha):
    visit(asha)
    update_activity(db)
    boss = add_user(db, "boss", "ADMIN")
    policy.save(db, policy.TrackingPolicy(stop_seconds=3600), boss)
    db.commit()
    assert update_activity(db) == 1
    assert day_of(db).stop_count == 0


def test_a_trip_in_progress_counts_up_to_its_newest_point(db, asha):
    begin = now() - timedelta(minutes=30)
    trip = asha.start(begin, interval=60)
    send(asha, trip, *[point(begin + timedelta(minutes=i), 18.5) for i in range(16)])
    update_activity(db)
    days = db.scalars(select(DailyActivity)).all()
    assert max(d.ended_at for d in days) == begin + timedelta(minutes=15)
    assert sum(d.stopped_seconds for d in days) <= 15 * 60


def test_a_trip_without_any_location_is_one_gap(db, asha):
    trip = asha.start(MORNING, interval=60)
    asha.client.patch(
        f"/tracking/sessions/{trip}",
        json={"ended_at": (MORNING + timedelta(hours=1)).isoformat()},
        headers=asha.headers,
    )
    update_activity(db)
    day = day_of(db)
    assert (day.travel_seconds, day.gap_seconds, day.gap_count) == (0, 3600, 1)


def test_a_repeated_route_names_the_earlier_trip(db, asha):
    first = visit(asha, MORNING - timedelta(days=1))
    again = visit(asha)
    visit(asha, MORNING + timedelta(hours=3), north=-0.03)  # the other way
    update_activity(db)  # the newest day first
    assert day_of(db).repeated_trips == 1
    assert db.get(TripPath, uuid.UUID(again)).repeats_session_id == uuid.UUID(first)


# Reports


def test_highlights_and_comparisons(db, client, phones):
    visit(phones["asha"], halt=70, silence=40)
    visit(phones["ravi"], halt=5)
    update_activity(db)
    boss = Portal(client, "boss")
    span = {"from_date": str(DAY), "to_date": str(DAY)}
    rows = {r["engineer"]: r for r in boss.get("/reports/daily-activity", **span).json()["items"]}
    asha, ravi = rows["Asha"], rows["Ravi"]
    assert (asha["long_stop"], asha["low_coverage"], asha["repeated_route"]) == (True, True, False)
    assert (ravi["long_stop"], ravi["low_coverage"], ravi["stop_count"]) == (False, False, 0)
    for period in ("day", "week", "month"):
        found = boss.get("/reports/region-activity", period=period, **span).json()["items"]
        assert {r["region"]: r["long_stop_days"] for r in found} == {"Pune": 1, "South": 0}
        start = date_of(found[0]["period"])
        assert start <= DAY
        assert {"day": start == DAY, "week": start.weekday() == 0, "month": start.day == 1}[period]
    engineers = boss.get("/reports/engineer-activity", period="week", **span).json()
    daily = boss.get("/reports/daily-distance", **span).json()
    assert engineers["total_distance_m"] == pytest.approx(daily["total_distance_m"])


def test_coverage_of_a_region_counts_every_day_alike(db, client, phones, world):  # noqa: F811
    db.execute(update(Engineer).values(region_id=uuid.UUID(world["west"])))
    db.commit()
    half = MORNING + timedelta(minutes=30)
    for name, interval, count in (("asha", 60, 30), ("ravi", 5, 36)):
        trip = phones[name].start(MORNING, interval=interval)
        points = [point(MORNING + timedelta(seconds=interval * i)) for i in range(count)]
        send(phones[name], trip, *points)
        phones[name].client.patch(
            f"/tracking/sessions/{trip}",
            json={"ended_at": half.isoformat()},
            headers=phones[name].headers,
        )
    span = {"from_date": str(DAY), "to_date": str(DAY)}
    (west,) = Portal(client, "boss").get("/reports/region-activity", **span).json()["items"]
    assert west["success_rate"] == pytest.approx((100 + 10) / 2)


def date_of(text):
    return datetime.fromisoformat(text).date()


def test_a_manager_sees_only_their_regions_activity(db, client, phones, world):  # noqa: F811
    for phone in phones.values():
        visit(phone)
    update_activity(db)
    mira = Portal(client, "mira")
    span = {"from_date": str(DAY), "to_date": str(DAY)}
    for report in ("daily-activity", "engineer-activity"):
        items = mira.get(f"/reports/{report}", **span).json()["items"]
        assert [r["engineer"] for r in items] == ["Asha"]
        assert (
            mira.get(f"/reports/{report}", engineer_id=world["ravi"], **span).json()["total"] == 0
        )
        assert b"Ravi" not in mira.export(report, "csv", **span).content
    items = mira.get("/reports/region-activity", **span).json()["items"]
    assert [r["region"] for r in items] == ["Pune"]
    assert mira.get("/routes", engineer_id=world["ravi"], day=str(DAY)).status_code == 404
    route = mira.get("/routes", engineer_id=world["asha"], day=str(DAY)).json()
    assert len(route["stops"]) == 1


@pytest.mark.parametrize("report", ["daily-activity", "engineer-activity", "region-activity"])
def test_exports_say_what_they_are_and_are_recorded(db, client, phones, report):
    visit(phones["asha"])
    update_activity(db)
    span = {"from_date": str(DAY), "to_date": str(DAY)}
    text = Portal(client, "boss").export(report, "csv", **span).content.decode("utf-8-sig")
    assert "not proof that a customer was visited" in text
    entry = db.scalars(select(AuditLog).where(AuditLog.action == "REPORT_EXPORTED")).one()
    assert entry.entity_id == report
    assert entry.details["rows"] >= 1
