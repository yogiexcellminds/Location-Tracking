import csv
import io
import uuid
from datetime import UTC, date, datetime, timedelta

import pytest
from conftest import PASSWORD, Phone, add_user, point
from openpyxl import load_workbook
from pypdf import PdfReader
from sqlalchemy import func, select, update

from app.models import (
    AuditLog,
    DailySummary,
    Device,
    Engineer,
    ManagerRegion,
    Region,
    TrackingAlert,
    User,
)
from app.services import exports
from app.services.days import today

# Noon in Asia/Kolkata on a past day, so no trip in these tests crosses midnight.
DAY = today() - timedelta(days=3)
NOON = datetime(DAY.year, DAY.month, DAY.day, 6, 30, tzinfo=UTC)
SPAN = {"from_date": str(DAY), "to_date": str(DAY)}
ALL_REPORTS = list(exports.COLUMNS)


class Portal:
    def __init__(self, client, username):
        self.client = client
        tokens = client.post("/auth/token", json={"username": username, "password": PASSWORD})
        self.headers = {"Authorization": f"Bearer {tokens.json()['access_token']}"}

    def get(self, path, **params):
        return self.client.get(path, params=params, headers=self.headers)

    def export(self, report, file_format, **filters):
        return self.client.post(
            "/exports",
            json={"report": report, "format": file_format, **filters},
            headers=self.headers,
        )


def drive(minutes, km_north=0.5, **extra):
    step = km_north / 111.2
    return [
        point(NOON + timedelta(minutes=i), lat=18.5 + i * step, **extra) for i in range(minutes)
    ]


def event(kind, at=NOON):
    return {
        "client_record_id": str(uuid.uuid4()),
        "event_type": kind,
        "event_time": at.isoformat(),
        "detection_source": "CONFIRMED",
    }


@pytest.fixture
def world(db, client):
    """asha is in PUNE (below WEST) and ravi in SOUTH; mira manages WEST and boss is admin."""
    west = Region(region_id=uuid.uuid4(), region_code="WEST", region_name="West")
    south = Region(region_id=uuid.uuid4(), region_code="SOUTH", region_name="South")
    db.add_all([west, south])
    db.flush()
    pune = Region(
        region_id=uuid.uuid4(),
        region_code="PUNE",
        region_name="Pune",
        parent_region_id=west.region_id,
    )
    db.add(pune)
    db.flush()
    ids = {"west": str(west.region_id), "south": str(south.region_id)}
    for name, region in (("asha", pune), ("ravi", south)):
        user = add_user(db, name, "ENGINEER")
        user.engineer.region_id = region.region_id
        ids[name] = str(user.engineer.engineer_id)
        db.commit()
    mira = add_user(db, "mira", "MANAGER")
    db.add(ManagerRegion(user_id=mira.user_id, region_id=ids["west"]))
    add_user(db, "boss", "ADMIN")
    db.commit()
    for name, minutes in (("asha", 11), ("ravi", 21)):
        phone = Phone(client, name)
        phone.batch("/locations/batch", drive(minutes), phone.start(NOON))
        phone.batch("/device-events/batch", [event("GPS_DISABLED"), event("GPS_ENABLED")])
        phone.batch(
            "/application-logs/batch",
            [
                {
                    "client_record_id": str(uuid.uuid4()),
                    "occurred_at": NOON.isoformat(),
                    "severity": "ERROR",
                    "error_code": "SYNC_FAILED",
                    "message": "=HYPERLINK(1)",
                }
            ],
        )
        ids[f"{name}_phone"] = phone
    return ids


@pytest.fixture
def manager(client, world):
    return Portal(client, "mira")


@pytest.fixture
def admin(client, world):
    return Portal(client, "boss")


def people(response):
    assert response.status_code == 200, response.text
    return {item["engineer"] for item in response.json()["items"]}


def test_engineers_cannot_use_the_portal(client, world):
    asha = Portal(client, "asha")
    for path in ("/me", "/devices", "/alerts", "/logs", "/reports/daily-distance"):
        assert asha.get(path, **SPAN).status_code == 403, path
    assert asha.export("devices", "csv").status_code == 403
    assert client.get("/me").status_code == 401


def test_manager_sees_only_engineers_below_their_region(manager, admin):
    month = f"{DAY:%Y-%m}"
    for path, params in (
        ("/devices", {}),
        ("/alerts", {}),
        ("/logs", SPAN),
        ("/reports/daily-distance", SPAN),
        ("/reports/tracking-health", SPAN),
        ("/reports/monthly-engineer-distance", {"month": month}),
    ):
        assert people(manager.get(path, **params)) == {"Asha"}, path
        assert people(admin.get(path, **params)) == {"Asha", "Ravi"}, path
    regions = manager.get("/reports/monthly-region-distance", month=month).json()["items"]
    assert [r["region"] for r in regions] == ["Pune"]
    me = manager.get("/me").json()
    assert {r["region_name"] for r in me["regions"]} == {"West", "Pune"}
    assert [e["display_name"] for e in me["engineers"]] == ["Asha"]


def test_out_of_scope_engineer_is_refused(db, manager, world):
    ravi = world["ravi"]
    assert manager.get("/routes", engineer_id=ravi, day=str(DAY)).status_code == 404
    assert people(manager.get("/logs", engineer_id=ravi, **SPAN)) == set()
    assert people(manager.get("/alerts", region_id=world["south"])) == set()
    assert people(manager.get("/alerts", region_id=world["west"])) == {"Asha"}
    exported = manager.export("daily-distance", "csv", engineer_id=ravi, **SPAN)
    assert "Ravi" not in exported.text
    alert = db.scalar(select(TrackingAlert.alert_id).where(TrackingAlert.engineer_id == ravi))
    refused = manager.client.patch(
        f"/alerts/{alert}", json={"status": "ACKNOWLEDGED"}, headers=manager.headers
    )
    assert refused.status_code == 404


def test_manager_without_regions_sees_nobody(db, client, world):
    add_user(db, "newbie", "MANAGER")
    assert people(Portal(client, "newbie").get("/devices")) == set()


def test_reports_reconcile_with_each_other_and_with_the_route(admin, world):
    month = f"{DAY:%Y-%m}"
    daily = admin.get("/reports/daily-distance", **SPAN).json()
    monthly = admin.get("/reports/monthly-engineer-distance", month=month).json()
    regions = admin.get("/reports/monthly-region-distance", month=month).json()
    route = admin.get("/routes", engineer_id=world["asha"], day=str(DAY)).json()
    by_engineer = {r["engineer"]: r["distance_m"] for r in daily["items"]}
    assert by_engineer["Asha"] == pytest.approx(5000, rel=0.01)
    assert by_engineer["Ravi"] == pytest.approx(10000, rel=0.01)
    assert route["distance_m"] == pytest.approx(by_engineer["Asha"])
    assert {r["engineer"]: r["distance_m"] for r in monthly["items"]} == pytest.approx(by_engineer)
    assert {r["region"]: r["distance_m"] for r in regions["items"]} == pytest.approx(
        {"Pune": by_engineer["Asha"], "South": by_engineer["Ravi"]}
    )
    for report in (daily, monthly, regions):
        assert report["total_distance_m"] == pytest.approx(sum(by_engineer.values()))


def test_total_covers_all_pages(admin):
    page = admin.get("/reports/daily-distance", limit=1, offset=1, **SPAN).json()
    assert page["total"] == 2 and len(page["items"]) == 1
    assert page["total_distance_m"] == pytest.approx(15000, rel=0.01)


def test_month_lists_engineers_without_travel(db, admin):
    db.execute(update(DailySummary).values(summary_date=date(2020, 1, 5)))
    db.commit()
    rows = admin.get("/reports/monthly-engineer-distance", month=f"{DAY:%Y-%m}").json()["items"]
    assert {r["engineer"]: r["distance_m"] for r in rows} == {"Asha": 0, "Ravi": 0}
    db.execute(update(Engineer).values(status="INACTIVE"))
    db.commit()
    assert not admin.get("/reports/monthly-engineer-distance", month="2020-02").json()["items"]
    assert (
        len(admin.get("/reports/monthly-engineer-distance", month="2020-01").json()["items"]) == 2
    )


def test_route_keeps_points_that_do_not_count(client, admin, world):
    phone = world["asha_phone"]
    late = NOON + timedelta(hours=2)
    phone.batch(
        "/locations/batch",
        [
            point(late + timedelta(minutes=2)),
            point(late, lat=18.7, accuracy_m=300),
            point(late + timedelta(minutes=1), is_mock=True),
        ],
        phone.start(late),
    )
    points = admin.get("/routes", engineer_id=world["asha"], day=str(DAY)).json()["points"]
    assert [p["event_time"] for p in points] == sorted(p["event_time"] for p in points)
    assert [(p["status"], p["reason"]) for p in points[-3:]] == [
        ("LOW_CONFIDENCE", "POOR_ACCURACY"),
        ("REJECTED", "MOCK_LOCATION"),
        ("ACCEPTED", None),
    ]


def test_device_status(db, admin):
    def statuses():
        return {i["engineer"]: i["status"] for i in admin.get("/devices").json()["items"]}

    assert statuses() == {"Asha": "TRACKING", "Ravi": "TRACKING"}
    db.execute(update(Device).values(last_seen_at=datetime.now(UTC) - timedelta(hours=1)))
    db.commit()
    assert statuses() == {"Asha": "SILENT", "Ravi": "SILENT"}
    add_user(db, "zoya", "ENGINEER")
    assert statuses()["Zoya"] == "NO_DEVICE"


def test_battery_use_ignores_charging(client, admin, world):
    phone = world["asha_phone"]
    start = NOON + timedelta(hours=3)
    levels = [80, 78, 90, 85]
    phone.batch(
        "/locations/batch",
        [
            point(start + timedelta(minutes=i), battery_percent=level)
            for i, level in enumerate(levels)
        ],
        phone.start(start),
    )
    rows = admin.get("/reports/tracking-health", **SPAN).json()["items"]
    used = {r["engineer"]: r["battery_used_percent"] for r in rows}
    assert used == {"Asha": 7, "Ravi": None}
    assert all(0 < r["success_rate"] <= 100 for r in rows)


def test_acknowledging_an_alert_is_recorded_once(db, manager, admin):
    alert = manager.get("/alerts", status="OPEN").json()["items"][0]
    path = f"/alerts/{alert['alert_id']}"
    for portal in (manager, admin):
        answer = portal.client.patch(path, json={"status": "ACKNOWLEDGED"}, headers=portal.headers)
        assert answer.json()["acknowledged_by"] == "Mira"
    assert manager.get("/alerts", status="OPEN").json()["total"] == 0
    audited = select(func.count()).where(AuditLog.action == "ALERT_ACKNOWLEDGED")
    assert db.scalar(audited) == 1


def test_logs_mix_activity_and_errors(admin, world):
    asha = {"engineer_id": world["asha"], **SPAN}
    items = admin.get("/logs", **asha).json()["items"]
    assert {(i["kind"], i["code"]) for i in items} == {
        ("ACTIVITY", "GPS_DISABLED"),
        ("ACTIVITY", "GPS_ENABLED"),
        ("APPLICATION", "SYNC_FAILED"),
    }
    assert admin.get("/logs", kind="APPLICATION", **asha).json()["total"] == 1
    assert admin.get("/logs", code="GPS_ENABLED", **asha).json()["total"] == 1


@pytest.mark.parametrize(
    "params",
    [
        {},
        {"from_date": "2026-02-02", "to_date": "2026-02-01"},
        {"from_date": "2026-01-01", "to_date": "2026-12-01"},
    ],
)
def test_unusable_dates_are_explained(admin, params):
    response = admin.get("/reports/daily-distance", **params)
    assert response.status_code == 422
    assert "date" in response.json()["error"]["message"] or "days" in response.text


@pytest.mark.parametrize("month", ["2026-13", "x", "9999-12"])
def test_bad_month_is_refused(admin, month):
    assert admin.get("/reports/monthly-engineer-distance", month=month).status_code == 422


@pytest.mark.parametrize("file_format", ["xlsx", "csv", "pdf"])
@pytest.mark.parametrize("report", ALL_REPORTS)
def test_every_report_exports_in_every_format(db, manager, report, file_format):
    response = manager.export(report, file_format, month=f"{DAY:%Y-%m}", **SPAN)
    assert response.status_code == 200, response.text
    assert response.headers["content-disposition"].endswith(f'.{file_format}"')
    if file_format == "csv":
        text = "\n".join(map(",".join, csv.reader(io.StringIO(response.content.decode()))))
    elif file_format == "xlsx":
        sheet = load_workbook(io.BytesIO(response.content)).active
        text = "\n".join(str(row) for row in sheet.values)
    else:
        text = "\n".join(p.extract_text() for p in PdfReader(io.BytesIO(response.content)).pages)
    assert ("Pune" if report == "monthly-region-distance" else "Asha") in text
    assert "Ravi" not in text
    if report == "daily-distance":
        assert "4.98" in text
    entry = db.scalars(select(AuditLog).where(AuditLog.action == "REPORT_EXPORTED")).one()
    assert entry.entity_id == report and entry.details["format"] == file_format


def test_exported_text_is_never_a_formula(admin):
    filters = {"kind": "APPLICATION", **SPAN}
    rows = list(
        csv.reader(io.StringIO(admin.export("logs", "csv", **filters).content.decode("utf-8-sig")))
    )
    assert rows[1][-1] == "'=HYPERLINK(1)"
    sheet = load_workbook(io.BytesIO(admin.export("logs", "xlsx", **filters).content)).active
    cell = sheet.cell(2, sheet.max_column)
    assert cell.value == "=HYPERLINK(1)" and cell.data_type == "s"


def test_too_large_export_is_refused_not_cut(admin, monkeypatch):
    monkeypatch.setitem(exports.MAX_ROWS, "pdf", 1)
    response = admin.export("daily-distance", "pdf", **SPAN)
    assert response.status_code == 413
    assert "more than 1 rows" in response.json()["error"]["message"]


def test_export_times_are_in_the_organisation_timezone(admin):
    text = admin.export("alerts", "csv", **SPAN).content.decode("utf-8-sig")
    assert f"{DAY} 12:00:00" in text


def test_disabled_manager_loses_access(db, manager):
    db.execute(update(User).where(User.username == "mira").values(status="DISABLED"))
    db.commit()
    assert manager.get("/devices").status_code == 401
