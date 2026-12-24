import uuid

import pytest
from conftest import PASSWORD, Phone, add_user, point
from sqlalchemy import func, select, update

from app.models import AuditLog, Device, Region, TrackingAlert, User
from app.services.alerts import infer_interruptions
from app.services.policy import TrackingPolicy


class Admin:
    def __init__(self, client, username="boss"):
        self.client = client
        reply = client.post("/auth/token", json={"username": username, "password": PASSWORD})
        self.headers = {"Authorization": f"Bearer {reply.json()['access_token']}"}

    def __call__(self, method, path, body=None):
        return self.client.request(method, f"/admin{path}", json=body, headers=self.headers)

    def region(self, code, parent=None):
        body = {"region_code": code, "region_name": code.title(), "parent_region_id": parent}
        reply = self("POST", "/regions", body)
        assert reply.status_code == 201, reply.text
        return reply.json()["region_id"]

    def user(self, username, role, **extra):
        body = {"username": username, "display_name": username, "password": PASSWORD, "role": role}
        return self("POST", "/users", body | extra)


@pytest.fixture
def admin(db, client):
    add_user(db, "boss", "ADMIN")
    return Admin(client)


def code(reply):
    return reply.status_code, reply.json()["error"]["code"]


def sign_in(client, username, password=PASSWORD):
    return client.post("/auth/token", json={"username": username, "password": password})


def test_only_administrators(db, client, admin):
    add_user(db, "mira", "MANAGER")
    add_user(db, "asha", "ENGINEER")
    some_id = uuid.uuid4()
    calls = [
        ("GET", "/users", None),
        ("POST", "/users", {}),
        ("PATCH", f"/users/{some_id}", {}),
        ("GET", "/regions", None),
        ("POST", "/regions", {}),
        ("PUT", f"/regions/{some_id}", {}),
        ("GET", "/devices", None),
        ("PATCH", f"/devices/{some_id}", {"status": "REVOKED"}),
        ("GET", "/tracking-policy", None),
    ]
    for name in ("mira", "asha"):
        other = Admin(client, name)
        for call in calls:
            assert other(*call).status_code == 403, (name, call)
    assert client.get("/admin/users").status_code == 401


def test_created_accounts_work_and_see_their_region(client, admin):
    west = admin.region("WEST")
    pune = admin.region("PUNE", west)
    asha = admin.user("asha", "ENGINEER", employee_code="E-1", region_id=pune)
    assert asha.status_code == 201, asha.text
    assert "password" not in asha.text
    assert admin.user("ravi", "ENGINEER", employee_code="E-2").status_code == 201
    assert admin.user("mira", "MANAGER", region_ids=[west]).status_code == 201
    Phone(client, "asha")
    seen = client.get("/devices", headers=Admin(client, "mira").headers).json()["items"]
    assert [row["engineer"] for row in seen] == ["asha"]


def test_refused_accounts_leave_nothing_behind(db, admin):
    west = admin.region("WEST")
    assert admin.user("asha", "ENGINEER", employee_code="E-1").status_code == 201
    unknown = str(uuid.uuid4())
    refused = [
        (admin.user("ASHA", "ADMIN"), 409, "USERNAME_TAKEN"),
        (admin.user("x", "ENGINEER", employee_code="E-1"), 409, "EMPLOYEE_CODE_TAKEN"),
        (admin.user("x", "ENGINEER"), 422, "EMPLOYEE_CODE_REQUIRED"),
        (admin.user("x", "MANAGER"), 422, "REGION_REQUIRED"),
        (admin.user("x", "MANAGER", region_ids=[west, unknown]), 422, "UNKNOWN_REGION"),
        (
            admin.user("x", "ENGINEER", employee_code="E-2", region_id=unknown),
            422,
            "UNKNOWN_REGION",
        ),
        (admin.user("x", "ADMIN", password="short"), 422, "VALIDATION_ERROR"),
        (admin.user("  ", "ADMIN"), 422, "VALIDATION_ERROR"),
    ]
    for reply, status, expected in refused:
        assert code(reply) == (status, expected)
    assert db.scalar(select(func.count()).select_from(User)) == 2


def test_user_changes(db, admin):
    west, south = admin.region("WEST"), admin.region("SOUTH")
    engineer = admin.user("asha", "ENGINEER", employee_code="E-1", region_id=west).json()
    manager = admin.user("mira", "MANAGER", region_ids=[west]).json()
    path = f"/users/{engineer['user_id']}"
    changed = admin("PATCH", path, {"display_name": "Asha P", "region_id": south}).json()
    assert changed == engineer | {"display_name": "Asha P", "region_id": south}
    assert admin("PATCH", path, {"region_id": None}).json()["region_id"] is None
    path = f"/users/{manager['user_id']}"
    reply = admin("PATCH", path, {"region_ids": [west, south]})
    assert set(reply.json()["region_ids"]) == {west, south}
    assert code(admin("PATCH", path, {"region_ids": []})) == (422, "REGION_REQUIRED")
    assert code(admin("PATCH", path, {"employee_code": "E-9"})) == (422, "NOT_AN_ENGINEER")
    assert code(admin("PATCH", path, {"display_name": None})) == (422, "VALIDATION_ERROR")
    assert admin("PATCH", f"/users/{uuid.uuid4()}", {}).status_code == 404
    listed = {row["username"]: row for row in admin("GET", "/users").json()["items"]}
    assert set(listed) == {"boss", "asha", "mira"}
    assert set(listed["mira"]["region_ids"]) == {west, south}


def test_disabled_account_is_locked_out_until_enabled(db, client, admin, start_time):
    add_user(db, "asha", "ENGINEER")
    phone = Phone(client, "asha")
    phone.start(start_time)
    users = {row["username"]: row["user_id"] for row in admin("GET", "/users").json()["items"]}
    path = f"/users/{users['asha']}"
    assert admin("PATCH", path, {"status": "DISABLED"}).status_code == 200
    assert client.get("/mobile/configuration", headers=phone.headers).status_code == 401
    assert sign_in(client, "asha").status_code == 401
    refresh = {"refresh_token": phone.tokens["refresh_token"]}
    assert client.post("/auth/refresh", json=refresh).status_code == 401
    db.execute(update(Device).values(last_seen_at=start_time))
    assert infer_interruptions(db, TrackingPolicy()) == 0
    db.commit()
    assert client.get("/devices", headers=admin.headers).json()["items"] == []

    assert admin("PATCH", path, {"status": "ACTIVE"}).status_code == 200
    Phone(client, "asha")
    own = f"/users/{users['boss']}"
    assert code(admin("PATCH", own, {"status": "DISABLED"})) == (409, "OWN_ACCOUNT")


def test_password_reset_ends_old_sign_ins(db, client, admin):
    asha = add_user(db, "asha", "ENGINEER")
    old = sign_in(client, "asha").json()["refresh_token"]
    new = "a different password"
    reply = admin("PATCH", f"/users/{asha.user_id}", {"password": new})
    assert reply.status_code == 200 and new not in reply.text
    assert client.post("/auth/refresh", json={"refresh_token": old}).status_code == 401
    assert sign_in(client, "asha").status_code == 401
    assert sign_in(client, "asha", new).status_code == 200
    entry = db.scalars(select(AuditLog).where(AuditLog.action == "USER_CHANGED")).one()
    assert entry.details == {"before": {}, "after": {}, "password_reset": True}


def test_regions_cannot_form_a_circle(db, admin):
    west = admin.region("WEST")
    pune = admin.region("PUNE", west)
    city = admin.region("CITY", pune)

    def move(region, name, parent):
        body = {"region_code": name, "region_name": name, "parent_region_id": parent}
        return admin("PUT", f"/regions/{region}", body)

    for parent in (west, pune, city):
        assert code(move(west, "WEST", parent)) == (422, "REGION_CIRCLE")
    assert code(move(city, "WEST", west)) == (409, "REGION_CODE_TAKEN")
    assert code(move(city, "CITY", str(uuid.uuid4()))) == (422, "UNKNOWN_REGION")
    assert move(uuid.uuid4(), "X", None).status_code == 404
    assert move(city, "CITY", west).status_code == 200
    assert str(db.get(Region, uuid.UUID(city)).parent_region_id) == west


def test_deactivated_phone_is_locked_out_and_can_return(db, client, admin, start_time):
    add_user(db, "asha", "ENGINEER")
    phone = Phone(client, "asha", "key-1")
    session = phone.start(start_time)
    path = f"/devices/{phone.device_id}"
    off = admin("PATCH", path, {"status": "REVOKED"})
    assert off.status_code == 200 and off.json()["status"] == "REVOKED"
    assert admin("PATCH", path, {"status": "REVOKED"}).status_code == 200  # a second click

    points = [point(start_time)]
    assert code(phone.batch("/locations/batch", points, session)) == (403, "DEVICE_REVOKED")
    refresh = {"refresh_token": phone.tokens["refresh_token"]}
    assert client.post("/auth/refresh", json=refresh).status_code == 401
    replacement = Phone(client, "asha", "key-2")
    listed = {r["device_id"]: r["status"] for r in admin("GET", "/devices").json()["items"]}
    assert listed == {phone.device_id: "REVOKED", replacement.device_id: "ACTIVE"}

    db.execute(update(Device).values(last_seen_at=start_time))
    assert infer_interruptions(db, TrackingPolicy()) == 0
    assert db.scalar(select(func.count()).select_from(TrackingAlert)) == 0
    db.commit()

    assert admin("PATCH", path, {"status": "ACTIVE"}).status_code == 200
    phone = Phone(client, "asha", "key-1")
    assert phone.batch("/locations/batch", points, session).json()["accepted_count"] == 1
    actions = db.scalars(select(AuditLog.action).where(AuditLog.action.like("DEVICE_%ACTIVATED")))
    assert sorted(actions) == ["DEVICE_DEACTIVATED", "DEVICE_REACTIVATED"]
    assert admin("PATCH", f"/devices/{uuid.uuid4()}", {"status": "REVOKED"}).status_code == 404
