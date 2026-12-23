"""Sample data for trying the portal without phones: python -m app.cli load-demo-data"""

import math
import random
import secrets
import uuid
from datetime import UTC, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.db import get_engine
from app.models import (
    AppErrorLog,
    Device,
    DeviceEvent,
    Engineer,
    GpsPoint,
    ManagerRegion,
    Region,
    Role,
    TrackingSession,
    User,
)
from app.security import hash_password
from app.services import alerts, policy, summaries

DAYS = 14
# Name, type, region, phone, Android version, home position
ENGINEERS = [
    ("Asha Demo", "SERVICE", "WEST", "Samsung", "SM-A546E", "15", (18.5204, 73.8567)),
    ("Ravi Demo", "SALES", "WEST", "Xiaomi", "Redmi Note 13", "14", (19.9975, 73.7898)),
    ("Meera Demo", "SERVICE", "SOUTH", "Vivo", "V2322", "14", (12.9716, 77.5946)),
    ("Imran Demo", "SALES", "SOUTH", "OnePlus", "CPH2691", "16", (17.3850, 78.4867)),
]


def _trip(home: tuple[float, float], start: datetime, end: datetime, rng: random.Random):
    """One position a minute: drives between stops, with drift, a poor-signal patch and a gap."""
    lat, lon = home
    minute = heading = 0
    stop_left = 0
    length = int((end - start).total_seconds() // 60)
    gap = range(length // 2, length // 2 + 22)
    poor = range(length // 4, length // 4 + 6)
    for minute in range(length + 1):
        if stop_left > 0:
            stop_left -= 1
        elif rng.random() < 0.05:
            stop_left = rng.randint(10, 35)
        else:
            heading += rng.gauss(0, 0.35)
            metres = rng.uniform(250, 600)
            lat += metres * math.cos(heading) / 111_320
            lon += metres * math.sin(heading) / (111_320 * math.cos(math.radians(lat)))
        if minute in gap:
            continue
        spread = 90 if minute in poor else 4
        yield {
            "event_time": start + timedelta(minutes=minute),
            "latitude": lat + rng.gauss(0, spread) / 111_320,
            "longitude": lon + rng.gauss(0, spread) / 111_320,
            "accuracy_m": rng.uniform(80, 160) if minute in poor else rng.uniform(5, 18),
            "battery_percent": max(5, 96 - minute // 9),
        }


def load_demo_data() -> None:
    rng = random.Random(7)
    now = datetime.now(UTC).replace(microsecond=0)
    # Phones only need an account to exist here, so nobody can sign in as a demo engineer.
    passwords = {"demo-admin": secrets.token_urlsafe(9), "demo-manager": secrets.token_urlsafe(9)}
    with Session(get_engine()) as db, db.begin():
        if db.scalar(select(User.user_id).limit(1)):
            raise SystemExit("The database already has users. Demo data needs an empty one.")
        roles = {role.role_code: role for role in db.scalars(select(Role))}
        regions = {
            code: Region(region_id=uuid.uuid4(), region_code=code, region_name=code.capitalize())
            for code in ("WEST", "SOUTH")
        }
        db.add_all(regions.values())
        for name, role in (("demo-admin", "ADMIN"), ("demo-manager", "MANAGER")):
            db.add(
                User(
                    username=name,
                    display_name=name.replace("-", " ").title(),
                    password_hash=hash_password(passwords[name]),
                    roles=[roles[role]],
                )
            )
        db.flush()
        manager = db.scalars(select(User).where(User.username == "demo-manager")).one()
        db.add(ManagerRegion(user_id=manager.user_id, region_id=regions["WEST"].region_id))
        for number, person in enumerate(ENGINEERS, 1):
            _add_engineer(db, number, person, roles["ENGINEER"], regions, now, rng)
    print("Demo data loaded. Sign in to the portal with:")
    for name, password in passwords.items():
        print(f"  {name}  {password}")


def _add_engineer(db, number, person, role, regions, now, rng) -> None:
    name, kind, region, manufacturer, model, android, home = person
    engineer = Engineer(
        engineer_id=uuid.uuid4(),
        employee_code=f"DEMO-{number}",
        engineer_type=kind,
        region_id=regions[region].region_id,
    )
    user = User(username=name.lower().replace(" ", "-"), display_name=name, roles=[role])
    user.engineer = engineer
    db.add(user)
    silent = number == 4
    seen = now - (timedelta(minutes=50) if silent else timedelta(minutes=2))
    device = Device(
        device_id=uuid.uuid4(),
        engineer_id=engineer.engineer_id,
        device_key=str(uuid.uuid4()),
        manufacturer=manufacturer,
        model=model,
        android_version=android,
        app_version="0.1.0",
        last_seen_at=seen,
        last_sync_at=seen,
        battery_percent=rng.randint(35, 90),
        pending_records=0,
    )
    db.flush()
    db.add(device)
    db.flush()
    own = {"engineer_id": engineer.engineer_id, "device_id": device.device_id}
    rules = policy.load(db)
    local_today = now.astimezone(get_settings().tz).replace(hour=9, minute=0, second=0)
    # The newest trip ends now, so the overview shows phones that are being tracked.
    trips = [
        (day := local_today - timedelta(days=back), day + timedelta(hours=8), "ENDED")
        for back in range(DAYS, 0, -1)
        if (local_today - timedelta(days=back)).weekday() != 6
    ]
    trips.append((now - timedelta(hours=4), seen, "ENDED" if number == 3 else "ACTIVE"))
    for start, end, status in trips:
        session = TrackingSession(
            session_id=uuid.uuid4(),
            started_at=start,
            ended_at=end if status == "ENDED" else None,
            interval_seconds=60,
            status=status,
            **own,
        )
        db.add(session)
        db.flush()
        for position in _trip(home, start, end, rng):
            received = position["event_time"] + timedelta(seconds=30)
            db.add(
                GpsPoint(
                    client_record_id=uuid.uuid4(),
                    session_id=session.session_id,
                    received_at=received,
                    **own,
                    **position,
                )
            )
        db.flush()
        summaries.recalculate(db, session, rules)
        middle = start + (end - start) / 2
        _add_event(db, own, session, "TRACKING_STARTED", start)
        _add_event(db, own, session, "GPS_DISABLED", middle, late=rng.random() < 0.3)
        _add_event(db, own, session, "GPS_ENABLED", middle + timedelta(minutes=21))
        if status == "ENDED":
            _add_event(db, own, session, "TRACKING_STOPPED", end)
    _add_event(db, own, session, "BATTERY_OPTIMIZATION_ENABLED", now - timedelta(hours=1))
    db.add(
        AppErrorLog(
            client_event_id=uuid.uuid4(),
            occurred_at=now - timedelta(hours=2),
            severity="WARNING",
            error_code="SYNC_FAILED",
            message="timeout",
            app_version="0.1.0",
            details={},
            **own,
        )
    )


def _add_event(db, own, session, kind: str, at: datetime, late: bool = False) -> None:
    event = DeviceEvent(
        event_id=uuid.uuid4(),
        client_event_id=uuid.uuid4(),
        session_id=session.session_id,
        event_type=kind,
        event_time=at,
        received_at=at + (timedelta(minutes=40) if late else timedelta(seconds=5)),
        detection_source="CONFIRMED",
        payload={},
        **own,
    )
    db.add(event)
    db.flush()
    if alert := alerts.alert_for(event):
        alert.created_at = event.received_at
        db.add(alert)
