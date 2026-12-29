from functools import lru_cache
from zoneinfo import ZoneInfo

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str
    jwt_secret: str = Field(min_length=32)
    jwt_issuer: str = "location-tracking"
    jwt_audience: str = "location-tracking-api"
    access_token_minutes: int = 30
    refresh_token_days: int = 30
    org_timezone: str = "Asia/Kolkata"
    # Map background of the web portal. Agree a provider and its terms before production.
    map_tile_url: str = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
    map_attribution: str = "© OpenStreetMap contributors"
    # Places routes on roads and paths. Without it, trips show the recorded points only.
    valhalla_url: str = ""
    valhalla_timeout_seconds: float = Field(default=15, gt=0, le=120)
    # Private: never a folder that a web server shows. Needs its own backup.
    photo_folder: str = "photos"
    max_batch_records: int = 500
    max_body_bytes: int = 1_000_000

    @property
    def tz(self) -> ZoneInfo:
        return ZoneInfo(self.org_timezone)


@lru_cache
def get_settings() -> Settings:
    return Settings()
