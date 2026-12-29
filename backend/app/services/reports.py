"""Queries behind the portal's tables. Screens and exports share them, so their figures agree.

Each function takes `who`, the engineers the user may see (services/scope.py).
"""

import uuid
from datetime import UTC, date, datetime, timedelta

from sqlalchemy import (
    Date,
    DateTime,
    Select,
    String,
    and_,
    case,
    cast,
    func,
    literal,
    null,
    or_,
    select,
    union_all,
)

from app.config import get_settings
from app.models import (
    AppErrorLog,
    DailyActivity,
    DailySummary,
    Device,
    DeviceEvent,
    Engineer,
    GpsPoint,
    Region,
    Stop,
    TrackingAlert,
    TrackingSession,
    TripPhoto,
    User,
)
from app.services.days import day_start, today
from app.services.policy import TrackingPolicy

_PERSON = (
    Engineer.engineer_id,
    User.display_name.label("engineer"),
    Engineer.employee_code,
    Region.region_name.label("region"),
)
_DEVICE = func.concat(Device.manufacturer, " ", Device.model).label("device")


def _people(query: Select, link=None) -> Select:
    """Join name and region; `link` is the engineer_id column of the table already selected."""
    if link is not None:
        query = query.join(Engineer, Engineer.engineer_id == link)
    return query.join(User, User.user_id == Engineer.user_id).outerjoin(
        Region, Region.region_id == Engineer.region_id
    )


def _between(column, first: date | None, last: date | None):
    conditions = []
    if first:
        conditions.append(column >= day_start(first))
    if last:
        conditions.append(column < day_start(last + timedelta(days=1)))
    return and_(True, *conditions)


def month_range(month: str) -> tuple[date, date]:
    first = date.fromisoformat(f"{month}-01")
    return first, (first + timedelta(days=32)).replace(day=1) - timedelta(days=1)


def devices(who: Select, policy: TrackingPolicy) -> Select:
    """One row per active engineer and phone; an engineer without a phone still has a row."""
    recent = datetime.now(UTC) - timedelta(seconds=policy.heartbeat_timeout_seconds)
    in_session = (
        select(TrackingSession.session_id)
        .where(
            TrackingSession.device_id == Device.device_id,
            TrackingSession.engineer_id == Engineer.engineer_id,
            TrackingSession.status == "ACTIVE",
        )
        .exists()
    )
    status = case(
        (Device.device_id.is_(None), "NO_DEVICE"),
        (~in_session, "NOT_TRACKING"),
        (Device.last_seen_at >= recent, "TRACKING"),
        else_="SILENT",
    )
    open_alerts = (
        select(func.count())
        .where(TrackingAlert.engineer_id == Engineer.engineer_id, TrackingAlert.status == "OPEN")
        .scalar_subquery()
    )
    query = (
        _people(
            select(
                *_PERSON,
                Engineer.engineer_type,
                status.label("status"),
                Device.device_id,
                Device.manufacturer,
                Device.model,
                Device.android_version,
                Device.app_version,
                Device.battery_percent,
                Device.pending_records,
                Device.last_seen_at,
                Device.last_sync_at,
                func.coalesce(DailySummary.total_distance_m, 0).label("today_distance_m"),
                open_alerts.label("open_alerts"),
            ).select_from(Engineer)
        )
        .outerjoin(
            Device,
            and_(Device.engineer_id == Engineer.engineer_id, Device.status == "ACTIVE"),
        )
        .outerjoin(
            DailySummary,
            and_(
                DailySummary.engineer_id == Engineer.engineer_id,
                DailySummary.device_id == Device.device_id,
                DailySummary.summary_date == today(),
            ),
        )
    )
    return query.where(Engineer.engineer_id.in_(who), Engineer.status == "ACTIVE").order_by(
        User.display_name, Engineer.employee_code, Device.registered_at
    )


def daily_distance(who: Select, first: date, last: date) -> Select:
    return (
        _people(
            select(
                DailySummary.summary_date.label("date"),
                *_PERSON,
                func.sum(DailySummary.total_distance_m).label("distance_m"),
            ),
            DailySummary.engineer_id,
        )
        .where(DailySummary.engineer_id.in_(who), DailySummary.summary_date.between(first, last))
        .group_by(DailySummary.summary_date, *_PERSON)
        .order_by(DailySummary.summary_date.desc(), User.display_name, Engineer.employee_code)
    )


def _in_month(month: str):
    return and_(
        DailySummary.engineer_id == Engineer.engineer_id,
        DailySummary.summary_date.between(*month_range(month)),
    )


def monthly_engineer_distance(who: Select, month: str) -> Select:
    """Engineers with no travel are listed with 0 km; former engineers only if they travelled."""
    return (
        _people(
            select(
                *_PERSON,
                func.count(DailySummary.summary_date.distinct()).label("days"),
                func.coalesce(func.sum(DailySummary.total_distance_m), 0).label("distance_m"),
            ).select_from(Engineer)
        )
        .outerjoin(DailySummary, _in_month(month))
        .where(Engineer.engineer_id.in_(who))
        .group_by(*_PERSON, Engineer.status)
        .having(or_(Engineer.status == "ACTIVE", func.count(DailySummary.summary_id) > 0))
        .order_by(func.coalesce(func.sum(DailySummary.total_distance_m), 0).desc(), "engineer")
    )


def monthly_region_distance(who: Select, month: str) -> Select:
    """Distance counts for the region an engineer belongs to now."""
    return (
        select(
            func.coalesce(Region.region_name, "No region").label("region"),
            func.count(Engineer.engineer_id.distinct()).label("engineers"),
            func.coalesce(func.sum(DailySummary.total_distance_m), 0).label("distance_m"),
        )
        .select_from(Engineer)
        .outerjoin(Region, Region.region_id == Engineer.region_id)
        .outerjoin(DailySummary, _in_month(month))
        .where(
            Engineer.engineer_id.in_(who),
            or_(Engineer.status == "ACTIVE", DailySummary.summary_id.is_not(None)),
        )
        .group_by(Region.region_id, Region.region_name)
        .order_by(func.coalesce(func.sum(DailySummary.total_distance_m), 0).desc(), "region")
    )


def tracking_health(who: Select, first: date, last: date) -> Select:
    """Success rate and battery used, per engineer, phone and day.

    Battery used adds up the drops between consecutive samples of a session, so charging during
    the day does not hide consumption. It is the whole phone's use, not this app's alone.
    """
    day = cast(func.timezone(get_settings().org_timezone, GpsPoint.event_time), Date)
    samples = (
        select(
            GpsPoint.engineer_id,
            GpsPoint.device_id,
            day.label("day"),
            (
                func.lag(GpsPoint.battery_percent).over(
                    partition_by=(GpsPoint.session_id, day),
                    order_by=(GpsPoint.event_time, GpsPoint.client_record_id),
                )
                - GpsPoint.battery_percent
            ).label("drop"),
        )
        .where(
            GpsPoint.engineer_id.in_(who),
            _between(GpsPoint.event_time, first, last),
            GpsPoint.battery_percent.is_not(None),
        )
        .subquery()
    )
    battery = (
        select(
            samples.c.engineer_id,
            samples.c.device_id,
            samples.c.day,
            func.sum(func.greatest(samples.c.drop, 0)).label("used"),
        )
        # Without a second sample there is nothing to compare: unknown, not zero.
        .where(samples.c.drop.is_not(None))
        .group_by(samples.c.engineer_id, samples.c.device_id, samples.c.day)
        .subquery()
    )
    rate = (
        100.0 * DailySummary.successful_intervals / func.nullif(DailySummary.expected_intervals, 0)
    )
    return (
        _people(
            select(
                DailySummary.summary_date.label("date"),
                *_PERSON,
                _DEVICE,
                DailySummary.expected_intervals,
                DailySummary.successful_intervals,
                rate.label("success_rate"),
                battery.c.used.label("battery_used_percent"),
                DailySummary.valid_points,
                DailySummary.rejected_points,
            ),
            DailySummary.engineer_id,
        )
        .join(Device, Device.device_id == DailySummary.device_id)
        .outerjoin(
            battery,
            and_(
                battery.c.engineer_id == DailySummary.engineer_id,
                battery.c.device_id == DailySummary.device_id,
                battery.c.day == DailySummary.summary_date,
            ),
        )
        .where(DailySummary.engineer_id.in_(who), DailySummary.summary_date.between(first, last))
        .order_by(
            DailySummary.summary_date.desc(),
            User.display_name,
            Engineer.employee_code,
            DailySummary.device_id,
        )
    )


def _activity(who: Select, first: date, last: date, policy: TrackingPolicy):
    """One row per engineer and day. Distance and coverage are those of the other reports."""
    day = (
        select(
            DailySummary.engineer_id,
            DailySummary.summary_date.label("date"),
            func.sum(DailySummary.total_distance_m).label("distance_m"),
            func.sum(DailySummary.expected_intervals).label("expected"),
            func.sum(DailySummary.successful_intervals).label("successful"),
        )
        .where(DailySummary.engineer_id.in_(who), DailySummary.summary_date.between(first, last))
        .group_by(DailySummary.engineer_id, DailySummary.summary_date)
        .subquery()
    )
    a = DailyActivity
    return (
        select(
            day,
            a.started_at,
            a.ended_at,
            a.travel_seconds,
            a.stopped_seconds,
            a.stop_count,
            a.longest_stop_seconds,
            a.gap_count,
            a.gap_seconds,
            a.repeated_trips,
            func.coalesce(a.longest_stop_seconds >= policy.long_stop_seconds, False).label(
                "long_stop"
            ),
            func.coalesce(a.repeated_trips > 0, False).label("repeated_route"),
            func.coalesce(
                100.0 * day.c.successful / func.nullif(day.c.expected, 0)
                < policy.low_coverage_percent,
                False,
            ).label("low_coverage"),
        )
        .outerjoin(a, and_(a.engineer_id == day.c.engineer_id, a.activity_date == day.c.date))
        .subquery()
    )


def daily_activity(who: Select, first: date, last: date, policy: TrackingPolicy) -> Select:
    day = _activity(who, first, last, policy)
    columns = [c for c in day.c if c.name not in ("engineer_id", "expected", "successful")]
    return _people(
        select(
            *columns,
            *_PERSON,
            (100.0 * day.c.successful / func.nullif(day.c.expected, 0)).label("success_rate"),
        ),
        day.c.engineer_id,
    ).order_by(day.c.date.desc(), User.display_name, Engineer.employee_code)


def _compared(day, period: str) -> list:
    """The columns both comparisons share. A week starts on Monday."""

    def total(name: str):
        return func.coalesce(func.sum(day.c[name]), 0).label(name)

    def days_with(name: str):
        return func.count().filter(day.c[name]).label(f"{name}_days")

    return [
        cast(func.date_trunc(period, cast(day.c.date, DateTime)), Date).label("period"),
        func.count().label("days"),
        total("distance_m"),
        total("travel_seconds"),
        total("stopped_seconds"),
        total("stop_count"),
        total("gap_count"),
        total("gap_seconds"),
        # Days count alike. Adding up intervals would let one phone that records every 5 seconds
        # outweigh ten that record every minute.
        func.avg(100.0 * day.c.successful / func.nullif(day.c.expected, 0)).label("success_rate"),
        days_with("long_stop"),
        days_with("repeated_route"),
        days_with("low_coverage"),
    ]


def engineer_activity(
    who: Select, first: date, last: date, period: str, policy: TrackingPolicy
) -> Select:
    day = _activity(who, first, last, policy)
    columns = _compared(day, period)
    return (
        _people(select(*columns, *_PERSON), day.c.engineer_id)
        .group_by(columns[0], *_PERSON)
        .order_by(columns[0].desc(), func.sum(day.c.distance_m).desc(), User.display_name)
    )


def region_activity(
    who: Select, first: date, last: date, period: str, policy: TrackingPolicy
) -> Select:
    """Activity counts for the region an engineer belongs to now. `days` are engineer days."""
    day = _activity(who, first, last, policy)
    columns = _compared(day, period)
    region = func.coalesce(Region.region_name, "No region").label("region")
    return (
        select(*columns, region, func.count(day.c.engineer_id.distinct()).label("engineers"))
        .join(Engineer, Engineer.engineer_id == day.c.engineer_id)
        .outerjoin(Region, Region.region_id == Engineer.region_id)
        .group_by(columns[0], Region.region_id, Region.region_name)
        .order_by(columns[0].desc(), func.sum(day.c.distance_m).desc(), region)
    )


def stops_of_day(who: Select, day: date) -> Select:
    return (
        select(Stop.session_id, Stop.started_at, Stop.ended_at, Stop.latitude, Stop.longitude)
        .where(Stop.engineer_id.in_(who), Stop.activity_date == day)
        .order_by(Stop.started_at)
    )


def alerts(
    who: Select,
    first: date | None = None,
    last: date | None = None,
    status: str | None = None,
    alert_type: str | None = None,
) -> Select:
    acknowledger = User.__table__.alias("acknowledger")
    query = (
        _people(
            select(
                TrackingAlert.alert_id,
                TrackingAlert.session_id,
                TrackingAlert.occurred_at,
                TrackingAlert.created_at.label("received_at"),
                *_PERSON,
                _DEVICE,
                TrackingAlert.alert_type,
                TrackingAlert.severity,
                TrackingAlert.source_type,
                TrackingAlert.delayed,
                TrackingAlert.status,
                TrackingAlert.acknowledged_at,
                acknowledger.c.display_name.label("acknowledged_by"),
            ),
            TrackingAlert.engineer_id,
        )
        .join(Device, Device.device_id == TrackingAlert.device_id)
        .outerjoin(acknowledger, acknowledger.c.user_id == TrackingAlert.acknowledged_by)
        .where(TrackingAlert.engineer_id.in_(who), _between(TrackingAlert.occurred_at, first, last))
    )
    if status:
        query = query.where(TrackingAlert.status == status)
    if alert_type:
        query = query.where(TrackingAlert.alert_type == alert_type)
    return query.order_by(TrackingAlert.occurred_at.desc(), TrackingAlert.alert_id)


def logs(
    who: Select, first: date, last: date, kind: str | None = None, code: str | None = None
) -> Select:
    """User and device activity together with application errors, newest first."""
    activity = select(
        DeviceEvent.event_id.label("log_id"),
        literal("ACTIVITY").label("kind"),
        DeviceEvent.engineer_id,
        DeviceEvent.device_id,
        DeviceEvent.event_time.label("occurred_at"),
        DeviceEvent.received_at,
        DeviceEvent.event_type.label("code"),
        cast(null(), String).label("severity"),
        DeviceEvent.detection_source.label("source"),
        cast(null(), String).label("message"),
        DeviceEvent.payload.label("details"),
    ).where(DeviceEvent.engineer_id.in_(who), _between(DeviceEvent.event_time, first, last))
    errors = select(
        AppErrorLog.error_id,
        literal("APPLICATION"),
        AppErrorLog.engineer_id,
        AppErrorLog.device_id,
        AppErrorLog.occurred_at,
        AppErrorLog.received_at,
        AppErrorLog.error_code,
        AppErrorLog.severity,
        cast(null(), String),
        AppErrorLog.message,
        AppErrorLog.details,
    ).where(AppErrorLog.engineer_id.in_(who), _between(AppErrorLog.occurred_at, first, last))
    entry = union_all(activity, errors).subquery()
    columns = [c for c in entry.c if c.name not in ("engineer_id", "device_id")]
    query = _people(select(*columns, *_PERSON, _DEVICE), entry.c.engineer_id).join(
        Device, Device.device_id == entry.c.device_id
    )
    if kind:
        query = query.where(entry.c.kind == kind)
    if code:
        query = query.where(entry.c.code == code)
    return query.order_by(entry.c.occurred_at.desc(), entry.c.log_id)


def trip_name():
    """What every screen calls a trip. Only one the server does not know yet is named by the phone,
    in the same way."""
    started = func.timezone(get_settings().org_timezone, TrackingSession.started_at)
    unnamed = func.concat("Trip, ", func.to_char(started, "FMDD Mon YYYY, FMHH12:MI AM"))
    return func.coalesce(TrackingSession.name, unnamed)


def trips(who: Select, first: date | None = None, last: date | None = None) -> Select:
    """One row per Start and Stop of tracking, newest first.

    A trip belongs to the day it started.
    """
    distance = (
        select(func.coalesce(func.sum(GpsPoint.segment_distance_m), 0))
        .where(GpsPoint.session_id == TrackingSession.session_id)
        .scalar_subquery()
    )
    return (
        _people(
            select(
                TrackingSession.session_id.label("trip_id"),
                trip_name().label("name"),
                *_PERSON,
                _DEVICE,
                TrackingSession.started_at,
                TrackingSession.ended_at,
                TrackingSession.status,
                TrackingSession.interval_seconds,
                TrackingSession.travel_mode,
                distance.label("distance_m"),
            ),
            TrackingSession.engineer_id,
        )
        .join(Device, Device.device_id == TrackingSession.device_id)
        .where(
            TrackingSession.engineer_id.in_(who),
            _between(TrackingSession.started_at, first, last),
        )
        .order_by(TrackingSession.started_at.desc(), TrackingSession.session_id)
    )


def trip(who: Select, trip_id: uuid.UUID) -> Select:
    return trips(who).where(TrackingSession.session_id == trip_id)


def trip_photos(trip_id: uuid.UUID) -> Select:
    return (
        select(TripPhoto.photo_id, TripPhoto.width, TripPhoto.height, TripPhoto.uploaded_at)
        .where(TripPhoto.session_id == trip_id, TripPhoto.deleted_at.is_(None))
        .order_by(TripPhoto.uploaded_at, TripPhoto.photo_id)
    )


def trips_of_day(who: Select, day: date) -> Select:
    """Trips with points on the day, in time order, including one that began the day before."""
    recorded = select(GpsPoint.session_id).where(
        GpsPoint.engineer_id.in_(who), _between(GpsPoint.event_time, day, day)
    )
    return (
        trips(who)
        .where(TrackingSession.session_id.in_(recorded))
        .order_by(None)
        .order_by(TrackingSession.started_at, TrackingSession.session_id)
    )


def trip_point_counts(trip_id: uuid.UUID) -> Select:
    used = GpsPoint.validation_status == "ACCEPTED"
    return select(
        func.count().filter(used).label("points_used"),
        func.count().filter(~used).label("points_not_used"),
    ).where(GpsPoint.session_id == trip_id)


def trip_area(trip_id: uuid.UUID) -> Select:
    """The corners of the area the trip's route covers; all null without a usable point."""
    return select(
        func.min(GpsPoint.latitude),
        func.min(GpsPoint.longitude),
        func.max(GpsPoint.latitude),
        func.max(GpsPoint.longitude),
    ).where(GpsPoint.session_id == trip_id, GpsPoint.validation_status == "ACCEPTED")


def trip_line(trip_id: uuid.UUID, after: datetime | None = None) -> Select:
    """Only what drawing the route needs."""
    query = (
        select(GpsPoint.latitude, GpsPoint.longitude, GpsPoint.gap_before, GpsPoint.event_time)
        .where(GpsPoint.session_id == trip_id, GpsPoint.validation_status == "ACCEPTED")
        .order_by(GpsPoint.event_time, GpsPoint.client_record_id)
    )
    return query if after is None else query.where(GpsPoint.event_time > after)


def _points(who: Select) -> Select:
    """Every point, including the ones that do not count, with the reason."""
    return (
        select(
            GpsPoint.session_id,
            GpsPoint.event_time,
            GpsPoint.received_at,
            GpsPoint.latitude,
            GpsPoint.longitude,
            GpsPoint.accuracy_m,
            GpsPoint.speed_mps,
            GpsPoint.battery_percent,
            GpsPoint.validation_status.label("status"),
            GpsPoint.rejection_reason.label("reason"),
            GpsPoint.segment_distance_m,
            GpsPoint.gap_before,
        )
        .where(GpsPoint.engineer_id.in_(who))
        .order_by(GpsPoint.event_time, GpsPoint.client_record_id)
    )


def route_points(who: Select, day: date) -> Select:
    return _points(who).where(_between(GpsPoint.event_time, day, day))


def trip_points(who: Select, trip_id: uuid.UUID) -> Select:
    return _points(who).where(GpsPoint.session_id == trip_id)
