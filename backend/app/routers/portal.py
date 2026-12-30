"""Endpoints of the web portal. Every query is limited to the engineers the user may see."""

import uuid
from datetime import UTC, date, datetime, timedelta
from typing import Annotated, Any, Literal

from fastapi import APIRouter, Depends, Query, Request, Response
from pydantic import AfterValidator, BaseModel
from sqlalchemy import Select, func, select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.db import DB
from app.errors import ApiError
from app.models import AuditLog, Engineer, Region, TrackingAlert, TrackingSession, User
from app.security import is_admin, require_portal_user
from app.services import alerts as alert_rules
from app.services import exports, live, photos, policy, reports, routes, scope
from app.services.days import today

router = APIRouter(tags=["portal"])

MAX_RANGE_DAYS = 92


def _valid_month(value: str) -> str:
    try:
        reports.month_range(value)
    except (ValueError, OverflowError):
        raise ValueError("must be a month such as 2026-12") from None
    return value


PortalUser = Annotated[User, Depends(require_portal_user)]
Db = Annotated[Session, DB]
Limit = Annotated[int, Query(ge=1, le=200)]
Offset = Annotated[int, Query(ge=0, le=10_000_000)]
Month = Annotated[str, AfterValidator(_valid_month)]
AlertStatus = Literal["OPEN", "ACKNOWLEDGED"]
LogKind = Literal["ACTIVITY", "APPLICATION"]
Period = Literal["day", "week", "month"]


class Filters(BaseModel):
    """What the user picked on screen. Each report uses the fields that apply to it."""

    engineer_id: uuid.UUID | None = None
    region_id: uuid.UUID | None = None
    from_date: date | None = None
    to_date: date | None = None
    month: Month | None = None
    status: AlertStatus | None = None
    kind: LogKind | None = None
    period: Period = "day"  # how a comparison groups its days
    code: str | None = None  # an alert type, event type or error code


class ExportRequest(Filters):
    report: Literal[tuple(exports.COLUMNS)]
    format: Literal["xlsx", "csv", "pdf"]


class AlertUpdate(BaseModel):
    status: Literal["ACKNOWLEDGED"]


def _range(filters: Filters) -> tuple[date, date]:
    first, last = filters.from_date, filters.to_date
    if first is None or last is None:
        raise ApiError(422, "DATES_REQUIRED", "Choose a start date and an end date.")
    if first > last:
        raise ApiError(422, "INVALID_RANGE", "The start date is after the end date.")
    if last - first >= timedelta(days=MAX_RANGE_DAYS):
        raise ApiError(422, "RANGE_TOO_LONG", f"Choose at most {MAX_RANGE_DAYS} days.")
    return first, last


def _month(filters: Filters) -> str:
    if filters.month is None:
        raise ApiError(422, "MONTH_REQUIRED", "Choose a month.")
    return filters.month


def _query(report: str, filters: Filters, user: User, db: Session) -> Select:
    who = scope.engineers(user, filters.engineer_id, filters.region_id)
    match report:
        case "devices":
            return reports.devices(who, policy.load(db))
        case "daily-distance":
            return reports.daily_distance(who, *_range(filters))
        case "monthly-engineer-distance":
            return reports.monthly_engineer_distance(who, _month(filters))
        case "monthly-region-distance":
            return reports.monthly_region_distance(who, _month(filters))
        case "tracking-health":
            return reports.tracking_health(who, *_range(filters))
        case "daily-activity":
            return reports.daily_activity(who, *_range(filters), policy.load(db))
        case "engineer-activity":
            return reports.engineer_activity(who, *_range(filters), filters.period, policy.load(db))
        case "region-activity":
            return reports.region_activity(who, *_range(filters), filters.period, policy.load(db))
        case "alerts":
            return reports.alerts(
                who, filters.from_date, filters.to_date, filters.status, filters.code
            )
        case "logs":
            return reports.logs(who, *_range(filters), filters.kind, filters.code)
    raise AssertionError(report)


def _rows(db: Session, query: Select) -> list[dict[str, Any]]:
    return [dict(row) for row in db.execute(query).mappings()]


@router.get("/me")
def me(user: PortalUser, db: Db) -> dict[str, Any]:
    """The signed-in user, and what the portal needs to know before it draws anything."""
    settings = get_settings()
    visible_regions = (
        select(Region.region_id, Region.region_name)
        .where(Region.region_id.in_(scope.regions(user)))
        .order_by(Region.region_name)
    )
    visible_engineers = (
        select(Engineer.engineer_id, User.display_name, Engineer.employee_code)
        .join(User, User.user_id == Engineer.user_id)
        .where(Engineer.engineer_id.in_(scope.engineers(user)))
        .order_by(User.display_name, Engineer.employee_code)
    )
    return {
        "username": user.username,
        "display_name": user.display_name,
        "role": "ADMIN" if is_admin(user) else "MANAGER",
        "timezone": settings.org_timezone,
        "map": routes.map_source(),
        "regions": _rows(db, visible_regions),
        "engineers": _rows(db, visible_engineers),
        "alert_types": list(alert_rules.SEVERITY),
        "event_labels": alert_rules.LABELS,
    }


@router.get("/devices")
def list_devices(user: PortalUser, db: Db, filters: Annotated[Filters, Query()]) -> dict[str, Any]:
    return {"items": _rows(db, _query("devices", filters, user, db))}


@router.get("/live")
def live_positions(
    user: PortalUser,
    db: Db,
    response: Response,
    engineer_id: uuid.UUID | None = None,
    region_id: uuid.UUID | None = None,
    tracking: bool = False,
) -> dict[str, Any]:
    """The latest position of each engineer, or only of those with `tracking` on.

    The portal asks again every few seconds, and what the user may see is worked out anew each time.
    """
    response.headers["Cache-Control"] = "no-store"
    now = datetime.now(UTC)
    return {
        "now": now,
        "items": live.positions(
            db, scope.engineers(user, engineer_id, region_id), now, tracking=tracking
        ),
    }


@router.get("/engineer-photos")
def list_engineer_photos(user: PortalUser, db: Db) -> dict[str, Any]:
    """Which engineers have a profile picture. A changed picture has another ID."""
    query = select(Engineer.engineer_id, Engineer.employee_code, Engineer.photo_id).where(
        Engineer.photo_id.is_not(None), Engineer.engineer_id.in_(scope.engineers(user))
    )
    return {"items": _rows(db, query)}


@router.get("/engineers/{engineer_id}/photo", response_class=Response)
def get_engineer_photo(
    engineer_id: uuid.UUID, user: PortalUser, db: Db, small: bool = False
) -> Response:
    photo_id = db.scalar(
        select(Engineer.photo_id).where(
            Engineer.engineer_id.in_(scope.engineers(user, engineer_id))
        )
    )
    if photo_id is None:
        raise photos.not_found()
    return photos.reply(photo_id, small)


@router.get("/routes")
def get_route(engineer_id: uuid.UUID, day: date, user: PortalUser, db: Db) -> dict[str, Any]:
    who = scope.engineers(user, engineer_id)
    if db.scalar(who) is None:
        raise ApiError(404, "ENGINEER_NOT_FOUND", "Engineer was not found.")
    points = routes.add_lines(db, _rows(db, reports.route_points(who, day)))
    return {
        "distance_m": sum(p["segment_distance_m"] for p in points),
        "trips": _rows(db, reports.trips_of_day(who, day)),
        "points": points,
        "stops": _rows(db, reports.stops_of_day(who, day)),
    }


class PageQuery(Filters):
    limit: Limit = 50
    offset: Offset = 0


@router.get("/trips")
def list_trips(user: PortalUser, db: Db, query: Annotated[PageQuery, Query()]) -> dict[str, Any]:
    who = scope.engineers(user, query.engineer_id, query.region_id)
    trips = reports.trips(who, query.from_date, query.to_date)
    # Not _page: its total distance would add up every point of every trip.
    return {
        "total": db.scalar(select(func.count()).select_from(trips.order_by(None).subquery())),
        "items": _rows(db, trips.limit(query.limit).offset(query.offset)),
    }


@router.get("/trips/{trip_id}")
def get_trip(trip_id: uuid.UUID, user: PortalUser, db: Db, points: bool = True) -> dict[str, Any]:
    """With every recorded point, or without them as the phone app shows a trip."""
    who = scope.engineers(user)
    trip = db.execute(reports.trip(who, trip_id)).mappings().first()
    if trip is None:
        raise ApiError(404, "TRIP_NOT_FOUND", "Trip was not found.")
    if not points:
        return routes.trip_details(db, trip)
    return {
        **trip,
        "points": routes.add_lines(db, _rows(db, reports.trip_points(who, trip_id))),
        "photos": _rows(db, reports.trip_photos(trip_id)),
    }


@router.get("/trips/{trip_id}/photos/{photo_id}", response_class=Response)
def get_trip_photo(
    trip_id: uuid.UUID, photo_id: uuid.UUID, user: PortalUser, db: Db, small: bool = False
) -> Response:
    _visible_trip(db, user, trip_id)
    if photo_id not in db.scalars(reports.trip_photos(trip_id)):
        raise photos.not_found()
    return photos.reply(photo_id, small)


def _visible_trip(db: Session, user: User, trip_id: uuid.UUID) -> TrackingSession:
    trip = db.scalar(
        select(TrackingSession).where(
            TrackingSession.session_id == trip_id,
            TrackingSession.engineer_id.in_(scope.engineers(user)),
        )
    )
    if trip is None:
        raise ApiError(404, "TRIP_NOT_FOUND", "Trip was not found.")
    return trip


@router.get("/trips/{trip_id}/route")
def get_trip_route(trip_id: uuid.UUID, user: PortalUser, db: Db) -> dict[str, Any]:
    """The route on roads and paths. GET /trips/{trip_id} has the recorded points."""
    _visible_trip(db, user, trip_id)
    route = routes.drawn(db, trip_id)
    if route["matching"]:
        route["matching"] |= routes.diagnosis(db, trip_id)
    return route


@router.post("/trips/{trip_id}/match", status_code=202)
def match_trip_again(trip_id: uuid.UUID, user: PortalUser, db: Db) -> dict[str, Any]:
    """Match the whole trip again, after a failure or a map update."""
    trip = _visible_trip(db, user, trip_id)
    if not get_settings().valhalla_url:
        raise ApiError(409, "MATCHING_OFF", "Road matching is not set up on this server.")
    if trip.travel_mode is None:
        raise ApiError(
            409, "TRAVEL_MODE_UNKNOWN", "The app did not record how the engineer travelled."
        )
    routes.request(db, trip, trip.started_at, again=True)
    return {"matching": routes.state(db, trip_id)}


@router.get("/reports/{report}")
def get_report(
    report: Literal[
        "daily-distance",
        "monthly-engineer-distance",
        "monthly-region-distance",
        "tracking-health",
        "daily-activity",
        "engineer-activity",
        "region-activity",
    ],
    user: PortalUser,
    db: Db,
    query: Annotated[PageQuery, Query()],
) -> dict[str, Any]:
    return _page(db, _query(report, query, user, db), query)


@router.get("/alerts")
def list_alerts(user: PortalUser, db: Db, query: Annotated[PageQuery, Query()]) -> dict[str, Any]:
    return _page(db, _query("alerts", query, user, db), query)


@router.get("/logs")
def list_logs(user: PortalUser, db: Db, query: Annotated[PageQuery, Query()]) -> dict[str, Any]:
    return _page(db, _query("logs", query, user, db), query)


def _page(db: Session, statement: Select, page: PageQuery) -> dict[str, Any]:
    everything = statement.order_by(None).subquery()
    totals = [func.count()]
    has_distance = "distance_m" in everything.c
    if has_distance:
        totals += [
            func.coalesce(func.sum(everything.c.distance_m), 0),
            func.coalesce(func.max(everything.c.distance_m), 0),
        ]
    counted = db.execute(select(*totals).select_from(everything)).one()
    result = {
        "total": counted[0],
        "items": _rows(db, statement.limit(page.limit).offset(page.offset)),
    }
    if has_distance:
        result |= {"total_distance_m": counted[1], "max_distance_m": counted[2]}
    return result


@router.patch("/alerts/{alert_id}")
def acknowledge_alert(
    alert_id: uuid.UUID, body: AlertUpdate, user: PortalUser, db: Db
) -> dict[str, Any]:
    alert = db.scalar(
        select(TrackingAlert)
        .where(
            TrackingAlert.alert_id == alert_id,
            TrackingAlert.engineer_id.in_(scope.engineers(user)),
        )
        .with_for_update()
    )
    if alert is None:
        raise ApiError(404, "ALERT_NOT_FOUND", "Alert was not found.")
    # A second click, or a second manager, keeps the first acknowledgement.
    if alert.status == "OPEN":
        alert.status = body.status
        alert.acknowledged_at = datetime.now(UTC)
        alert.acknowledged_by = user.user_id
        db.add(
            AuditLog(
                actor_user_id=user.user_id,
                action="ALERT_ACKNOWLEDGED",
                entity_type="tracking_alert",
                entity_id=str(alert_id),
                details={"alert_type": alert.alert_type},
            )
        )
    return {
        "status": alert.status,
        "acknowledged_at": alert.acknowledged_at,
        "acknowledged_by": db.get(User, alert.acknowledged_by).display_name,
    }


TITLES = {
    "devices": "Engineers and devices",
    "daily-distance": "Daily distance",
    "monthly-engineer-distance": "Monthly distance by engineer",
    "monthly-region-distance": "Monthly distance by region",
    "tracking-health": "Tracking health",
    "daily-activity": "Daily activity",
    "engineer-activity": "Activity by engineer",
    "region-activity": "Activity by region",
    "alerts": "Alerts",
    "logs": "Activity and error logs",
}


@router.post("/exports", response_class=Response)
def export(body: ExportRequest, request: Request, user: PortalUser, db: Db) -> Response:
    most = exports.MAX_ROWS[body.format]
    rows = _rows(db, _query(body.report, body, user, db).limit(most + 1))
    if len(rows) > most:
        raise ApiError(
            413,
            "EXPORT_TOO_LARGE",
            f"This selection has more than {most:,} rows. Choose fewer days or one engineer"
            + (", or use Excel or CSV." if body.format == "pdf" else "."),
        )
    if body.report.startswith("monthly"):
        period = body.month
    elif body.from_date and body.to_date:
        period = f"{body.from_date} to {body.to_date}"
    else:
        period = str(today())
    content = exports.render(body.report, body.format, f"{TITLES[body.report]}, {period}", rows)
    db.add(
        AuditLog(
            actor_user_id=user.user_id,
            action="REPORT_EXPORTED",
            entity_type="report",
            entity_id=body.report,
            ip_address=request.client.host if request.client else None,
            details=body.model_dump(mode="json", exclude_none=True) | {"rows": len(rows)},
        )
    )
    name = f"{body.report}_{period.replace(' ', '_')}.{body.format}"
    return Response(
        content,
        media_type=exports.MEDIA_TYPES[body.format],
        headers={"Content-Disposition": f'attachment; filename="{name}"'},
    )
