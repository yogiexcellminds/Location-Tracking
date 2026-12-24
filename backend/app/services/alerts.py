from datetime import UTC, datetime, timedelta

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Device, DeviceEvent, Engineer, TrackingAlert, TrackingSession
from app.services.policy import TrackingPolicy

# HIGH = "Immediate" and MEDIUM = "Yes" in the requirements' alert table. Event types that are not
# listed (for example GPS_ENABLED) are stored as log entries without an alert.
SEVERITY = {
    "GPS_DISABLED": "HIGH",
    "GPS_BATTERY_SAVING_MODE": "HIGH",
    "LOCATION_PERMISSION_REVOKED": "HIGH",
    "LOCATION_PERMISSION_DOWNGRADED": "HIGH",
    "PRECISE_LOCATION_DISABLED": "HIGH",
    "MOCK_LOCATION_DETECTED": "HIGH",
    "APP_FORCE_STOPPED": "MEDIUM",
    "BATTERY_OPTIMIZATION_ENABLED": "MEDIUM",
    "BACKGROUND_RESTRICTED": "MEDIUM",
    "DEVICE_REBOOTED": "MEDIUM",
    "USER_LOGGED_OUT": "MEDIUM",
    "TRACKING_INTERRUPTED": "MEDIUM",
}
# What managers read on screen and in exports. A code without a label is shown as it is.
LABELS = {
    "GPS_DISABLED": "GPS turned off",
    "GPS_ENABLED": "GPS turned on",
    "GPS_BATTERY_SAVING_MODE": "GPS set to battery saving",
    "GPS_BATTERY_SAVING_MODE_OFF": "GPS battery saving ended",
    "LOCATION_PERMISSION_REVOKED": "Location permission removed",
    "LOCATION_PERMISSION_DOWNGRADED": "Location allowed only while using the app",
    "LOCATION_PERMISSION_ALL_THE_TIME": "Location allowed all the time",
    "PRECISE_LOCATION_DISABLED": "Precise location turned off",
    "PRECISE_LOCATION_ENABLED": "Precise location turned on",
    "MOCK_LOCATION_DETECTED": "Fake location detected",
    "APP_FORCE_STOPPED": "App force closed",
    "BATTERY_OPTIMIZATION_ENABLED": "Battery optimisation turned on",
    "BATTERY_OPTIMIZATION_DISABLED": "Battery optimisation turned off",
    "BACKGROUND_RESTRICTED": "Background activity restricted",
    "BACKGROUND_UNRESTRICTED": "Background activity allowed",
    "DEVICE_REBOOTED": "Phone restarted",
    "USER_LOGGED_OUT": "User logged out",
    "TRACKING_INTERRUPTED": "Tracking interrupted",
    "TRACKING_STARTED": "Tracking started",
    "TRACKING_STOPPED": "Tracking stopped",
}
DELAYED_AFTER = timedelta(minutes=5)


def alert_for(event: DeviceEvent) -> TrackingAlert | None:
    severity = SEVERITY.get(event.event_type)
    if severity is None:
        return None
    return TrackingAlert(
        event_id=event.event_id,
        session_id=event.session_id,
        engineer_id=event.engineer_id,
        device_id=event.device_id,
        alert_type=event.event_type,
        severity=severity,
        source_type=event.detection_source,
        delayed=event.received_at - event.event_time > DELAYED_AFTER,
        occurred_at=event.event_time,
    )


def infer_interruptions(db: Session, policy: TrackingPolicy) -> int:
    """Raise one alert per silence for active sessions whose device has stopped reporting.

    The cause is unknown (force stop, no network, flat battery), so these are always INFERRED.
    A deactivated phone or account is silent because an administrator made it so: no alert.
    """
    cutoff = datetime.now(UTC) - timedelta(seconds=policy.heartbeat_timeout_seconds)
    already_alerted = (
        select(TrackingAlert.alert_id)
        .where(
            TrackingAlert.session_id == TrackingSession.session_id,
            TrackingAlert.alert_type == "TRACKING_INTERRUPTED",
            TrackingAlert.event_id.is_(None),
            TrackingAlert.created_at > Device.last_seen_at,
        )
        .exists()
    )
    silent = db.execute(
        select(TrackingSession, Device.last_seen_at)
        .join(Device, Device.device_id == TrackingSession.device_id)
        .join(Engineer, Engineer.engineer_id == TrackingSession.engineer_id)
        .where(
            TrackingSession.status == "ACTIVE",
            Device.status == "ACTIVE",
            Engineer.status == "ACTIVE",
            Device.last_seen_at < cutoff,
            ~already_alerted,
        )
        .with_for_update(of=TrackingSession, skip_locked=True)
    ).all()
    for session, last_seen_at in silent:
        db.add(
            TrackingAlert(
                session_id=session.session_id,
                engineer_id=session.engineer_id,
                device_id=session.device_id,
                alert_type="TRACKING_INTERRUPTED",
                severity="MEDIUM",
                source_type="INFERRED",
                occurred_at=last_seen_at,
            )
        )
    return len(silent)
