"""Tracking policy: the thresholds the documents mark as "to confirm with the client"."""

from datetime import UTC, datetime
from typing import Literal, Self, get_args

from pydantic import BaseModel, ConfigDict, Field, model_validator
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import AppConfiguration, User

KEY = "tracking_policy"
# Also in the database's check on tracking_sessions, and in the portal's tracking settings.
Interval = Literal[5, 10, 30, 60, 120, 300]
INTERVALS: tuple[int, ...] = get_args(Interval)
# Also in the database's check on tracking_sessions, and in the app's start screen.
TravelMode = Literal["WALKING", "RUNNING", "DRIVING"]


class TrackingPolicy(BaseModel):
    """Defaults are starting points for field testing, not approved acceptance values."""

    model_config = ConfigDict(extra="forbid")

    interval_seconds: Interval = 60
    max_accuracy_m: float = Field(default=50, gt=0, le=500)
    stationary_radius_m: float = Field(default=25, ge=0, le=500)
    max_speed_mps: float = Field(default=55, gt=0, le=350)
    gap_threshold_seconds: int = Field(default=900, ge=60, le=86_400)
    heartbeat_timeout_seconds: int = Field(default=1200, ge=300, le=86_400)
    max_future_skew_seconds: int = Field(default=300, ge=0, le=86_400)
    # Activity insights. A stop is staying within the radius for at least the time.
    stop_radius_m: float = Field(default=100, ge=30, le=1000)
    stop_seconds: int = Field(default=600, ge=120, le=14_400)
    long_stop_seconds: int = Field(default=3600, ge=300, le=86_400)
    low_coverage_percent: int = Field(default=80, ge=1, le=100)
    repeated_route_percent: int = Field(default=80, ge=50, le=100)

    @model_validator(mode="after")
    def gap_longer_than_interval(self) -> Self:
        # Otherwise every normal pair of points would count as a gap and distance would be zero.
        if self.gap_threshold_seconds < 2 * self.interval_seconds:
            raise ValueError("gap_threshold_seconds must be at least twice interval_seconds")
        return self


def load(db: Session) -> TrackingPolicy:
    row = db.scalar(select(AppConfiguration).where(AppConfiguration.config_key == KEY))
    return TrackingPolicy.model_validate(row.config_value) if row else TrackingPolicy()


def save(db: Session, policy: TrackingPolicy, user: User) -> None:
    row = db.scalar(select(AppConfiguration).where(AppConfiguration.config_key == KEY))
    if row is None:
        row = AppConfiguration(config_key=KEY)
        db.add(row)
    row.config_value = policy.model_dump()
    row.updated_by = user.user_id
    row.updated_at = row.effective_from = datetime.now(UTC)
