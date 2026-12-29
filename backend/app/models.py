"""ORM mapping of the schema in migrations/versions. The migration is the source of truth."""

import uuid
from datetime import date, datetime
from typing import Any

from sqlalchemy import BigInteger, ForeignKey, text
from sqlalchemy.dialects.postgresql import ARRAY, JSONB, TIMESTAMP
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship


class Base(DeclarativeBase):
    type_annotation_map = {datetime: TIMESTAMP(timezone=True), dict[str, Any]: JSONB}


NOW = text("now()")


class User(Base):
    __tablename__ = "users"
    user_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    username: Mapped[str]
    display_name: Mapped[str]
    email: Mapped[str | None]
    password_hash: Mapped[str | None]
    status: Mapped[str] = mapped_column(default="ACTIVE")
    created_at: Mapped[datetime] = mapped_column(server_default=NOW)
    updated_at: Mapped[datetime] = mapped_column(server_default=NOW)
    roles: Mapped[list["Role"]] = relationship(secondary="user_roles")
    engineer: Mapped["Engineer | None"] = relationship(back_populates="user")


class Role(Base):
    __tablename__ = "roles"
    role_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    role_code: Mapped[str]
    role_name: Mapped[str]


class UserRole(Base):
    __tablename__ = "user_roles"
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"), primary_key=True)
    role_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("roles.role_id"), primary_key=True)


class RefreshToken(Base):
    __tablename__ = "refresh_tokens"
    token_hash: Mapped[str] = mapped_column(primary_key=True)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    created_at: Mapped[datetime] = mapped_column(server_default=NOW)
    expires_at: Mapped[datetime]
    revoked_at: Mapped[datetime | None]


class Region(Base):
    __tablename__ = "regions"
    region_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    parent_region_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("regions.region_id"))
    region_code: Mapped[str]
    region_name: Mapped[str]
    status: Mapped[str] = mapped_column(default="ACTIVE")


class ManagerRegion(Base):
    """A manager sees the engineers of these regions and of every region below them."""

    __tablename__ = "manager_regions"
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"), primary_key=True)
    region_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("regions.region_id"), primary_key=True)


class Engineer(Base):
    __tablename__ = "engineers"
    engineer_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.user_id"))
    employee_code: Mapped[str]
    engineer_type: Mapped[str]
    region_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("regions.region_id"))
    status: Mapped[str] = mapped_column(default="ACTIVE")
    # The profile picture's file, services/photos.py.
    photo_id: Mapped[uuid.UUID | None]
    user: Mapped[User] = relationship(back_populates="engineer")


class Device(Base):
    __tablename__ = "devices"
    device_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    device_key: Mapped[str]
    manufacturer: Mapped[str]
    model: Mapped[str]
    android_version: Mapped[str]
    app_version: Mapped[str]
    registered_at: Mapped[datetime] = mapped_column(server_default=NOW)
    last_seen_at: Mapped[datetime | None]
    last_sync_at: Mapped[datetime | None]
    battery_percent: Mapped[int | None]
    pending_records: Mapped[int | None]
    status: Mapped[str] = mapped_column(default="ACTIVE")


class TrackingSession(Base):
    __tablename__ = "tracking_sessions"
    session_id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    device_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("devices.device_id"))
    started_at: Mapped[datetime]
    ended_at: Mapped[datetime | None]
    interval_seconds: Mapped[int]
    travel_mode: Mapped[str | None]
    status: Mapped[str] = mapped_column(default="ACTIVE")
    # As the engineer typed it. services/reports.py names the trips without one.
    name: Mapped[str | None]
    # Written and read by services/summaries.py only.
    assessed: Mapped[dict[str, Any] | None]


class TripPhoto(Base):
    __tablename__ = "trip_photos"
    photo_id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    session_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("tracking_sessions.session_id"))
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    width: Mapped[int]
    height: Mapped[int]
    size_bytes: Mapped[int]
    uploaded_at: Mapped[datetime] = mapped_column(server_default=NOW)
    deleted_at: Mapped[datetime | None]


class GpsPoint(Base):
    __tablename__ = "gps_points"
    location_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    client_record_id: Mapped[uuid.UUID]
    session_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("tracking_sessions.session_id"))
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    device_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("devices.device_id"))
    event_time: Mapped[datetime]
    received_at: Mapped[datetime] = mapped_column(server_default=NOW)
    latitude: Mapped[float]
    longitude: Mapped[float]
    accuracy_m: Mapped[float | None]
    speed_mps: Mapped[float | None]
    bearing_deg: Mapped[float | None]
    altitude_m: Mapped[float | None]
    is_mock: Mapped[bool] = mapped_column(default=False)
    battery_percent: Mapped[int | None]
    # Derived by services/gps.py; recalculated whenever the session receives more points.
    validation_status: Mapped[str] = mapped_column(default="PENDING")
    rejection_reason: Mapped[str | None]
    segment_distance_m: Mapped[float] = mapped_column(default=0)
    gap_before: Mapped[bool] = mapped_column(default=False)
    # `geom` is a generated column in the database and is deliberately not mapped.


class RouteMatch(Base):
    """The state of one trip's route on roads and paths, and its place in the queue."""

    __tablename__ = "route_matches"
    session_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("tracking_sessions.session_id"), primary_key=True
    )
    status: Mapped[str] = mapped_column(default="PENDING")
    is_final: Mapped[bool] = mapped_column(default=False)
    matched_distance_m: Mapped[float] = mapped_column(default=0)
    route_distance_m: Mapped[float] = mapped_column(default=0)
    settled_until: Mapped[datetime | None]
    error: Mapped[str | None]
    engine_version: Mapped[str | None]
    map_data_at: Mapped[datetime | None]
    matched_at: Mapped[datetime | None]
    next_attempt_at: Mapped[datetime | None] = mapped_column(server_default=NOW)
    rematch_from: Mapped[datetime | None]
    revision: Mapped[int] = mapped_column(default=1)
    attempts: Mapped[int] = mapped_column(default=0)
    locked_until: Mapped[datetime | None]
    created_at: Mapped[datetime] = mapped_column(server_default=NOW)
    updated_at: Mapped[datetime] = mapped_column(server_default=NOW)


class RoutePiece(Base):
    """Has a `geom` column as well, which services/routes.py reads and writes with PostGIS."""

    __tablename__ = "route_pieces"
    piece_id: Mapped[int] = mapped_column(primary_key=True)
    session_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("route_matches.session_id"))
    kind: Mapped[str]
    starts_at: Mapped[datetime]
    ends_at: Mapped[datetime]
    distance_m: Mapped[float]


class DeviceEvent(Base):
    __tablename__ = "device_events"
    event_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    client_event_id: Mapped[uuid.UUID]
    session_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("tracking_sessions.session_id"))
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    device_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("devices.device_id"))
    event_type: Mapped[str]
    event_time: Mapped[datetime]
    received_at: Mapped[datetime] = mapped_column(server_default=NOW)
    detection_source: Mapped[str]
    payload: Mapped[dict[str, Any]]


class AppErrorLog(Base):
    __tablename__ = "app_error_logs"
    error_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    client_event_id: Mapped[uuid.UUID]
    device_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("devices.device_id"))
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    occurred_at: Mapped[datetime]
    received_at: Mapped[datetime] = mapped_column(server_default=NOW)
    severity: Mapped[str]
    error_code: Mapped[str]
    message: Mapped[str]
    app_version: Mapped[str | None]
    details: Mapped[dict[str, Any]]


class SyncBatch(Base):
    __tablename__ = "sync_batches"
    batch_id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    device_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("devices.device_id"))
    kind: Mapped[str]
    started_at: Mapped[datetime] = mapped_column(server_default=NOW)
    completed_at: Mapped[datetime | None]
    item_count: Mapped[int]
    accepted_count: Mapped[int]
    rejected_count: Mapped[int]
    status: Mapped[str]
    error_summary: Mapped[str | None]


class TrackingAlert(Base):
    __tablename__ = "tracking_alerts"
    alert_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    event_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("device_events.event_id"))
    session_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("tracking_sessions.session_id"))
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    device_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("devices.device_id"))
    alert_type: Mapped[str]
    severity: Mapped[str]
    source_type: Mapped[str]
    delayed: Mapped[bool] = mapped_column(default=False)
    occurred_at: Mapped[datetime]
    created_at: Mapped[datetime] = mapped_column(server_default=NOW)
    acknowledged_at: Mapped[datetime | None]
    acknowledged_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.user_id"))
    status: Mapped[str] = mapped_column(default="OPEN")


class DailySummary(Base):
    __tablename__ = "daily_summaries"
    summary_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    device_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("devices.device_id"))
    summary_date: Mapped[date]
    total_distance_m: Mapped[float]
    valid_points: Mapped[int]
    rejected_points: Mapped[int]
    expected_intervals: Mapped[int]
    successful_intervals: Mapped[int]
    algorithm_version: Mapped[str]
    updated_at: Mapped[datetime] = mapped_column(server_default=NOW)


class DailyActivity(Base):
    """What an engineer's day looked like. Distance and coverage are in DailySummary."""

    __tablename__ = "daily_activity"
    engineer_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("engineers.engineer_id"), primary_key=True
    )
    activity_date: Mapped[date] = mapped_column(primary_key=True)
    started_at: Mapped[datetime | None]
    ended_at: Mapped[datetime | None]
    travel_seconds: Mapped[int]
    stopped_seconds: Mapped[int]
    stop_count: Mapped[int]
    longest_stop_seconds: Mapped[int]
    gap_count: Mapped[int]
    gap_seconds: Mapped[int]
    repeated_trips: Mapped[int]
    source_updated_at: Mapped[datetime]
    rules: Mapped[str]


class Stop(Base):
    __tablename__ = "stops"
    stop_id: Mapped[int] = mapped_column(primary_key=True)
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    session_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("tracking_sessions.session_id"))
    activity_date: Mapped[date]
    started_at: Mapped[datetime]
    ended_at: Mapped[datetime]
    latitude: Mapped[float]
    longitude: Mapped[float]


class TripPath(Base):
    __tablename__ = "trip_paths"
    session_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("tracking_sessions.session_id"), primary_key=True
    )
    engineer_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("engineers.engineer_id"))
    started_at: Mapped[datetime]
    cells: Mapped[list[int]] = mapped_column(ARRAY(BigInteger))
    repeats_session_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("tracking_sessions.session_id")
    )


class AppConfiguration(Base):
    __tablename__ = "app_configuration"
    config_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    config_key: Mapped[str]
    config_value: Mapped[dict[str, Any]]
    effective_from: Mapped[datetime] = mapped_column(server_default=NOW)
    updated_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.user_id"))
    updated_at: Mapped[datetime] = mapped_column(server_default=NOW)


class AuditLog(Base):
    __tablename__ = "audit_logs"
    audit_id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    actor_user_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("users.user_id"))
    action: Mapped[str]
    entity_type: Mapped[str]
    entity_id: Mapped[str | None]
    occurred_at: Mapped[datetime] = mapped_column(server_default=NOW)
    ip_address: Mapped[str | None]
    details: Mapped[dict[str, Any]]
