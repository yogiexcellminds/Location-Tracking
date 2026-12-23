# Backend

Python 3.12 or newer and PostgreSQL 16 with PostGIS.

```sh
python -m venv .venv && . .venv/bin/activate
pip install -e '.[dev]'
cp .env.example .env                # set DATABASE_URL and JWT_SECRET
alembic upgrade head                # the database role must be allowed to create PostGIS
python -m app.cli create-user --help
uvicorn app.main:app --reload --host 0.0.0.0
python -m app.jobs.infer_interruptions   # second terminal: alerts for phones that go silent
```

Tests wipe the database they use, which must have a name ending in `_test`:

```sh
TEST_DATABASE_URL=postgresql+psycopg://tracking:tracking@localhost:5432/tracking_test pytest
```

## Layout

| Path | Contents |
|---|---|
| `app/routers/` | HTTP endpoints: `auth`, `mobile`, `admin` |
| `app/services/gps.py` | Point quality and distance rules, without database access |
| `app/services/summaries.py` | Recalculation of sessions and daily summaries |
| `app/services/alerts.py` | Which events raise alerts; silent phones |
| `app/services/policy.py` | Configurable thresholds |
| `migrations/` | Database schema |

## Before production

- Replace the built-in sign-in with the chosen identity provider (`app/security.py`).
- Put a TLS proxy in front, with rate limits, above all on `/api/v1/auth/token`.
- The tracking success rate counts every interval between start and end of a session. Grace
  periods and excused time still have to be agreed.
