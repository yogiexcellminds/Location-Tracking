import unicodedata
import uuid
from datetime import datetime
from typing import Annotated, Any, Literal

from pydantic import AfterValidator, AwareDatetime, BaseModel, ConfigDict, Field, StringConstraints

from app.services.policy import Interval, TravelMode

ShortText = Annotated[str, StringConstraints(min_length=1, max_length=200)]
Battery = Annotated[int, Field(ge=0, le=100)]


class Strict(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False)


class SignIn(BaseModel):
    username: ShortText
    password: Annotated[str, StringConstraints(min_length=1, max_length=500)]


class RefreshRequest(BaseModel):
    refresh_token: Annotated[str, StringConstraints(min_length=1, max_length=500)]


class AccessToken(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int


class Tokens(AccessToken):
    refresh_token: str
    display_name: str
    employee_code: str | None
    # What the phone app offers. The server checks it again on every request.
    role: str | None


class DeviceRegistration(BaseModel):
    device_key: ShortText
    manufacturer: ShortText
    model: ShortText
    android_version: ShortText
    app_version: ShortText


class DeviceRegistered(BaseModel):
    device_id: uuid.UUID


class Heartbeat(BaseModel):
    device_id: uuid.UUID
    app_version: ShortText
    android_version: ShortText
    battery_percent: Battery | None = None
    pending_records: Annotated[int, Field(ge=0)] = 0


class SessionStart(BaseModel):
    # Generated on the phone, so that tracking can start without a network.
    session_id: uuid.UUID
    device_id: uuid.UUID
    started_at: AwareDatetime
    interval_seconds: Interval
    # Older app versions do not send it.
    travel_mode: TravelMode | None = None


class SessionEnd(BaseModel):
    ended_at: AwareDatetime


def _trip_name(value: str) -> str:
    value = " ".join(value.split())
    # Invisible characters, such as a zero-width space, do not make a name.
    if all(unicodedata.category(c)[0] in "CZ" for c in value):
        raise ValueError("The name is blank.")
    if len(value) > 60:
        raise ValueError("The name is longer than 60 characters.")
    if any(unicodedata.category(c) == "Cc" for c in value):
        raise ValueError("The name has characters that cannot be shown.")
    return value


class TripName(BaseModel):
    name: Annotated[str, StringConstraints(max_length=500), AfterValidator(_trip_name)]


class SessionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    session_id: uuid.UUID
    status: str
    started_at: datetime
    ended_at: datetime | None


class PointIn(Strict):
    client_record_id: uuid.UUID
    event_time: AwareDatetime
    latitude: Annotated[float, Field(ge=-90, le=90)]
    longitude: Annotated[float, Field(ge=-180, le=180)]
    accuracy_m: Annotated[float, Field(ge=0)] | None = None
    speed_mps: Annotated[float, Field(ge=0)] | None = None
    bearing_deg: float | None = None
    altitude_m: float | None = None
    is_mock: bool = False
    battery_percent: Battery | None = None


class EventIn(Strict):
    client_record_id: uuid.UUID
    session_id: uuid.UUID | None = None
    event_type: Annotated[str, StringConstraints(pattern=r"^[A-Z][A-Z0-9_]{1,63}$")]
    event_time: AwareDatetime
    detection_source: Literal["CONFIRMED", "INFERRED"]
    payload: dict[str, Any] = {}


class LogIn(Strict):
    client_record_id: uuid.UUID
    occurred_at: AwareDatetime
    severity: Literal["INFO", "WARNING", "ERROR", "FATAL"]
    error_code: ShortText
    message: Annotated[str, StringConstraints(max_length=2000)]
    app_version: ShortText | None = None
    details: dict[str, Any] = {}


class Batch(BaseModel):
    """Records stay raw here so one bad record is reported on its own, not as a failed batch."""

    device_id: uuid.UUID
    records: Annotated[list[dict[str, Any]], Field(min_length=1)]


class PointBatch(Batch):
    session_id: uuid.UUID


class RecordResult(BaseModel):
    client_record_id: str | None
    status: Literal["ACCEPTED", "REJECTED"]
    duplicate: bool = False
    reason: str | None = None


class BatchResult(BaseModel):
    """ACCEPTED means safely stored: the phone may delete its copy. GPS quality is judged later."""

    batch_id: uuid.UUID
    status: Literal["ACCEPTED", "PARTIALLY_ACCEPTED", "REJECTED"]
    received_count: int
    accepted_count: int
    rejected_count: int
    results: list[RecordResult]
