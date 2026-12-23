"""Calendar days of the organisation, whatever timezone the phone or the server is in."""

from datetime import UTC, date, datetime, time

from app.config import get_settings


def day_start(day: date) -> datetime:
    return datetime.combine(day, time.min, get_settings().tz).astimezone(UTC)


def today() -> date:
    return datetime.now(get_settings().tz).date()
