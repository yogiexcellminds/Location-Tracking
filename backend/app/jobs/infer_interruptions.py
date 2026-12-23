"""Run continuously: python -m app.jobs.infer_interruptions"""

import logging
import time

from sqlalchemy.orm import Session

from app.db import get_engine
from app.services import alerts, policy

PERIOD_SECONDS = 60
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
        time.sleep(PERIOD_SECONDS)
