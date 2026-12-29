"""Run continuously: python -m app.jobs.infer_interruptions

Raises alerts for silent phones, and keeps the daily activity (stops, gaps) up to date.
"""

import logging
import time

from sqlalchemy.orm import Session

from app.db import get_engine
from app.services import activity, alerts, policy

PERIOD_SECONDS = 60
# Leaves time for the alerts when many days are out of date, such as after an update.
ACTIVITY_SECONDS = 30
log = logging.getLogger("app.jobs")


def run_once() -> int:
    with Session(get_engine()) as db, db.begin():
        return alerts.infer_interruptions(db, policy.load(db))


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    while True:
        try:
            if count := run_once():
                log.info("Raised %d interruption alert(s)", count)
        except Exception:
            log.exception("Interruption check failed; retrying")
        try:
            activity.update_changed(lambda: Session(get_engine()), policy.load, ACTIVITY_SECONDS)
        except Exception:
            log.exception("Daily activity failed; retrying")
        time.sleep(PERIOD_SECONDS)
