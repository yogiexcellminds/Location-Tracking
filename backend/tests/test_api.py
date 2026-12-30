import uuid
from datetime import UTC, datetime, timedelta

import pytest
from conftest import PASSWORD, Phone, add_user, point
from sqlalchemy import event as event_api
from sqlalchemy import func, select, text, update

from app.db import get_engine
from app.jobs.infer_interruptions import run_once
from app.models import (
    AppConfiguration,
    AuditLog,
    DailySummary,
    Device,
    DeviceEvent,
    GpsPoint,
    TrackingAlert,
    TrackingSession,
)
from app.services import policy


@pytest.fixture
def phone(db, client):
    add_user(db, "asha", "ENGINEER")
    return Phone(client, "asha")


def drive(start, minutes, step=0.005):
    """One point a minute heading north, about 550 m apart."""
    return [point(start + timedelta(minutes=i), lat=18.52 + i * step) for i in range(minutes)]


def test_sign_in_failures_look_the_same(db, client):
    add_user(db, "asha", "ENGINEER")
    wrong = client.post("/auth/token", json={"username": "asha", "password": "nope"})
    unknown = client.post("/auth/token", json={"username": "nobody", "password": "nope"})
    assert wrong.status_code == unknown.status_code == 401
    assert wrong.json()["error"]["message"] == unknown.json()["error"]["message"]


def test_refresh_works_until_logout(client, phone):
    body = {"refresh_token": phone.tokens["refresh_token"]}
    assert client.post("/auth/refresh", json=body).status_code == 200
    assert client.post("/auth/logout", json=body).status_code == 204
    assert client.post("/auth/refresh", json=body).status_code == 401


def test_validation_errors_do_not_echo_the_password(client):
    response = client.post("/auth/token", json={"username": "", "password": PASSWORD})
    assert response.status_code == 422
    assert PASSWORD not in response.text


def test_endpoints_need_a_token(client):
    assert client.get("/mobile/configuration").status_code == 401


def test_points_become_a_daily_distance(db, phone, start_time):
    session = phone.start(start_time)
    response = phone.batch("/locations/batch", drive(start_time, 11), session)
    assert response.json()["accepted_count"] == 11
    assert db.scalar(select(func.sum(DailySummary.total_distance_m))) == pytest.approx(
        5533, rel=0.005
    )


def test_an_interval_longer_than_the_gap_limit_still_counts_distance(db, phone, start_time):
    """The engineer chooses the interval, but the administrator sets the limit."""
    db.add(AppConfiguration(config_key=policy.KEY, config_value={"gap_threshold_seconds": 120}))
    db.commit()
    records = [
        point(start_time + timedelta(minutes=5 * i), lat=18.52 + i * 0.005) for i in range(4)
    ]
    phone.batch("/locations/batch", records, phone.start(start_time, interval=300))
    assert db.scalar(select(func.sum(DailySummary.total_distance_m))) == pytest.approx(
        3 * 553.3, rel=0.005
    )


@pytest.mark.parametrize("seconds", policy.INTERVALS)
def test_every_offered_interval_can_be_recorded(db, phone, start_time, seconds):
    """At about 40 km/h. A short step must still leave the stationary radius in the end."""
    start_time -= timedelta(hours=6)  # The longest of these trips takes five hours.
    assert (
        seconds
        in phone.client.get("/mobile/configuration", headers=phone.headers).json()[
            "interval_options"
        ]
    )
    records = [
        point(start_time + timedelta(seconds=seconds * i), lat=18.52 + seconds * i * 0.0001)
        for i in range(61)
    ]
    phone.batch("/locations/batch", records, phone.start(start_time, seconds))
    assert db.scalar(select(func.sum(DailySummary.total_distance_m))) == pytest.approx(
        60 * seconds * 11.07, rel=0.02
    )


def test_engine_distance_agrees_with_postgis(db, phone, start_time):
    phone.batch("/locations/batch", drive(start_time, 11), phone.start(start_time))
    postgis = db.scalar(
        text(
            "SELECT sum(ST_Distance(geom, prev)) FROM (SELECT geom, lag(geom) OVER "
            "(ORDER BY event_time) prev FROM gps_points) s"
        )
    )
    assert db.scalar(select(func.sum(GpsPoint.segment_distance_m))) == pytest.approx(postgis)


def test_retried_batch_is_not_stored_twice(db, phone, start_time):
    session = phone.start(start_time)
    records = drive(start_time, 5)
    phone.batch("/locations/batch", records, session)
    before = db.scalar(select(func.sum(DailySummary.total_distance_m)))
    retry = phone.batch("/locations/batch", records, session).json()
    db.expire_all()
    assert retry["accepted_count"] == 5
    assert all(r["duplicate"] for r in retry["results"])
    assert db.scalar(select(func.count(GpsPoint.location_id))) == 5
    assert db.scalar(select(func.sum(DailySummary.total_distance_m))) == before


def test_nothing_is_acknowledged_before_it_is_committed(db, phone, start_time):
    """The phone deletes what the server confirms, so a failed commit must not look like success."""
    session_id = phone.start(start_time)

    def fail(connection):
        raise RuntimeError("the disk is full")

    records = [point(start_time)]
    event_api.listen(get_engine(), "commit", fail)
    try:
        response = phone.batch("/locations/batch", records, session_id)
    finally:
        event_api.remove(get_engine(), "commit", fail)
    assert response.status_code == 500
    assert db.scalar(select(func.count()).select_from(GpsPoint)) == 0
    assert phone.batch("/locations/batch", records, session_id).json()["accepted_count"] == 1


def test_offline_points_arriving_late_and_out_of_order(db, phone, start_time):
    session = phone.start(start_time)
    records = drive(start_time, 20)
    phone.batch("/locations/batch", records[12:], session)
    phone.batch("/locations/batch", records[:6], session)
    phone.batch("/locations/batch", records[6:12], session)
    assert db.scalar(select(func.sum(DailySummary.total_distance_m))) == pytest.approx(
        19 * 553.3, rel=0.005
    )


def test_one_bad_record_does_not_block_the_others(db, phone, start_time):
    good, bad = point(start_time), point(start_time, lat=123)
    body = phone.batch("/locations/batch", [good, bad, {}], phone.start(start_time)).json()
    assert body["status"] == "PARTIALLY_ACCEPTED"
    assert [r["status"] for r in body["results"]] == ["ACCEPTED", "REJECTED", "REJECTED"]
    assert body["results"][1]["client_record_id"] == bad["client_record_id"]
    assert "latitude" in body["results"][1]["reason"]


def test_trip_across_midnight_is_split_by_organisation_day(db, phone):
    midnight = (datetime.now(UTC) - timedelta(days=2)).replace(
        hour=18, minute=30, second=0, microsecond=0
    )  # 00:00 in Asia/Kolkata
    start = midnight - timedelta(minutes=5)
    phone.batch("/locations/batch", drive(start, 11), phone.start(start))
    days = db.scalars(select(DailySummary).order_by(DailySummary.summary_date)).all()
    assert [round(d.total_distance_m / 553.3) for d in days] == [4, 6]


def test_ending_a_session_counts_missed_intervals(db, phone, start_time):
    session = phone.start(start_time)
    phone.batch("/locations/batch", drive(start_time, 5), session)
    ended = phone.client.patch(
        f"/tracking/sessions/{session}",
        json={"ended_at": (start_time + timedelta(minutes=10)).isoformat()},
        headers=phone.headers,
    )
    assert ended.json()["status"] == "ENDED"
    expected, successful = db.execute(
        select(
            func.sum(DailySummary.expected_intervals), func.sum(DailySummary.successful_intervals)
        )
    ).one()
    assert 9 <= expected <= 10  # one interval is lost if the test runs across local midnight
    assert successful in (4, 5)


def event(kind, at, **extra):
    return {
        "client_record_id": str(uuid.uuid4()),
        "event_type": kind,
        "event_time": at.isoformat(),
        "detection_source": "CONFIRMED",
        **extra,
    }


def test_events_raise_alerts_and_mark_late_ones(db, phone):
    now = datetime.now(UTC)
    records = [
        event("GPS_DISABLED", now),
        event("USER_LOGGED_OUT", now - timedelta(hours=3)),
        event("GPS_ENABLED", now),
    ]
    phone.batch("/device-events/batch", records)
    phone.batch("/device-events/batch", records)
    assert db.scalar(select(func.count(DeviceEvent.event_id))) == 3
    raised = db.execute(
        select(TrackingAlert.alert_type, TrackingAlert.severity, TrackingAlert.delayed)
    ).all()
    assert sorted(raised) == [("GPS_DISABLED", "HIGH", False), ("USER_LOGGED_OUT", "MEDIUM", True)]


def test_logs_are_stored(phone):
    record = {
        "client_record_id": str(uuid.uuid4()),
        "occurred_at": datetime.now(UTC).isoformat(),
        "severity": "ERROR",
        "error_code": "SYNC_FAILED",
        "message": "timeout",
    }
    assert phone.batch("/application-logs/batch", [record]).json()["accepted_count"] == 1


def test_engineers_cannot_touch_each_others_records(db, client, phone, start_time):
    add_user(db, "ravi", "ENGINEER")
    other = Phone(client, "ravi")
    session = phone.start(start_time)
    assert other.batch("/locations/batch", [point(start_time)], session).status_code == 404
    other.device_id = phone.device_id
    assert other.batch("/device-events/batch", [event("X_Y", start_time)]).status_code == 404
    assert (
        client.patch(
            f"/tracking/sessions/{session}",
            json={"ended_at": datetime.now(UTC).isoformat()},
            headers=other.headers,
        ).status_code
        == 404
    )


def test_shared_phone_keeps_accepting_the_previous_engineers_queue(db, client, start_time):
    add_user(db, "asha", "ENGINEER")
    add_user(db, "ravi", "ENGINEER")
    first = Phone(client, "asha", device_key="shared")
    session = first.start(start_time)
    second = Phone(client, "ravi", device_key="shared")
    assert second.device_id == first.device_id
    assert first.batch("/locations/batch", [point(start_time)], session).status_code == 200


def test_revoked_device_is_refused(db, phone, start_time):
    db.execute(update(Device).values(status="REVOKED"))
    db.commit()
    assert phone.batch("/device-events/batch", [event("X_Y", start_time)]).status_code == 403


def test_silent_device_raises_one_inferred_alert_per_silence(db, phone, start_time):
    phone.start(start_time)
    assert run_once() == 0
    for expected in (1, 0):
        db.execute(update(Device).values(last_seen_at=datetime.now(UTC) - timedelta(hours=1)))
        db.commit()
        assert run_once() == expected
    assert db.scalars(select(TrackingAlert.source_type)).all() == ["INFERRED"]
    db.execute(update(TrackingSession).values(status="ENDED"))
    db.commit()


def test_admin_sets_the_interval_phones_receive(db, client, phone):
    add_user(db, "boss", "ADMIN")
    token = client.post("/auth/token", json={"username": "boss", "password": PASSWORD}).json()
    headers = {"Authorization": f"Bearer {token['access_token']}"}
    changed = client.get("/admin/tracking-policy", headers=headers).json() | {
        "interval_seconds": 30
    }
    assert (
        client.put("/admin/tracking-policy", json=changed, headers=phone.headers).status_code == 403
    )
    assert client.put("/admin/tracking-policy", json=changed, headers=headers).status_code == 200
    invalid = changed | {"interval_seconds": 45}
    assert client.put("/admin/tracking-policy", json=invalid, headers=headers).status_code == 422
    config = client.get("/mobile/configuration", headers=phone.headers).json()
    assert config["interval_seconds"] == 30
    assert db.scalar(select(func.count()).where(AuditLog.action == "TRACKING_POLICY_CHANGED")) == 1


def test_health(client):
    assert client.get("http://test/health").json() == {"status": "ok"}


def test_the_privacy_policy_is_public_once_it_is_complete(client, monkeypatch, tmp_path):
    policy = tmp_path / "privacy.html"
    monkeypatch.setattr("app.main._PRIVACY_POLICY", policy)
    policy.write_text("<p>Written by [COMPANY NAME]</p>")
    assert client.get("/privacy").status_code == 404
    policy.write_text("<p>Written by Example Ltd</p>")
    reply = client.get("/privacy")
    assert reply.status_code == 200
    assert reply.headers["content-type"].startswith("text/html")
    assert "Example Ltd" in reply.text


def test_the_privacy_policy_is_complete(client):
    reply = client.get("/privacy")
    assert reply.status_code == 200
    assert "hr@excellminds.com" in reply.text
