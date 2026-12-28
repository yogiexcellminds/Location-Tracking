"""Run continuously: python -m app.jobs.match_routes. Several can run side by side."""

import logging
import time

from sqlalchemy.orm import Session

from app.config import get_settings
from app.db import get_engine
from app.services import routes
from app.services.routes import Outcome

PAUSE_SECONDS = 2
log = logging.getLogger("app.jobs")


def run_once() -> int:
    """Match every trip that is waiting now, unless Valhalla does not answer."""
    count = 0
    while (outcome := routes.match_next(lambda: Session(get_engine()))) is Outcome.HANDLED:
        count += 1
    if outcome is Outcome.OUTAGE:
        log.warning("Valhalla does not answer. Trips wait until it does.")
    return count


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    if not get_settings().valhalla_url:
        log.warning("VALHALLA_URL is not set, so routes are not matched to roads.")
    while True:
        try:
            if get_settings().valhalla_url and (count := run_once()):
                log.info("Handled %d trip(s)", count)
        except Exception:
            log.exception("Route matching failed; retrying")
        time.sleep(PAUSE_SECONDS)
