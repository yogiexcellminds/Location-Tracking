# Backend

Python 3.12 or newer and PostgreSQL 16 with PostGIS.

```sh
python -m venv .venv && . .venv/bin/activate
pip install -e '.[dev]'
cp .env.example .env                # set DATABASE_URL and JWT_SECRET
alembic upgrade head                # the database role must be allowed to create PostGIS
python -m app.cli create-user --help
uvicorn app.main:app --reload --host 0.0.0.0
python -m app.jobs.infer_interruptions   # second terminal: alerts for silent phones, daily activity
python -m app.jobs.match_routes          # third: routes on roads, if VALHALLA_URL is set
```

Tests wipe the database they use, which must have a name ending in `_test`:

```sh
TEST_DATABASE_URL=postgresql+psycopg://tracking:tracking@localhost:5432/tracking_test pytest
```

## Layout

| Path | Contents |
|---|---|
| `app/routers/` | HTTP endpoints: `auth`, `mobile`, `portal`, `admin` (accounts, regions, phones, tracking policy) |
| `app/services/gps.py` | Point quality and distance rules, without database access |
| `app/services/summaries.py` | Recalculation of sessions and daily summaries |
| `app/services/live.py` | Latest positions, and whether they are live |
| `app/services/stops.py` | Finding stops and repeated routes, without database access |
| `app/services/activity.py` | Each day's stops, travel time and gaps, kept up to date in the background |
| `app/services/alerts.py` | Which events raise alerts; silent phones |
| `app/services/matching.py` | Placing routes on roads and paths, without database access |
| `app/services/routes.py` | The queue for matching, stored routes, and what maps draw |
| `app/services/scope.py` | Which engineers a manager may see |
| `app/services/photos.py` | Checking, cleaning and storing pictures in `PHOTO_FOLDER` (default `photos/`) |
| `app/services/reports.py` | Queries behind the portal's tables and exports |
| `app/services/exports.py` | Excel, CSV and PDF files |
| `app/services/policy.py` | Configurable thresholds |
| `migrations/` | Database schema |

## Before production

- Back up `PHOTO_FOLDER` as well as the database. A proxy in front must let 10 MB uploads through
  (nginx: `client_max_body_size 11m`).
- Replace the built-in sign-in with the chosen identity provider (`app/security.py`).
- Put a TLS proxy in front, with rate limits, above all on `/api/v1/auth/token`.
- Set `FORWARDED_ALLOW_IPS` to the proxy's address. Until then the audit log records the proxy's IP
  address for portal users instead of their own.
- Monthly region totals count an engineer's whole distance for the region they belong to now.
- PDF exports use a built-in font that covers Latin script only. Excel and CSV have no such limit.
- The tracking success rate counts every interval between start and end of a session. Grace
  periods and excused time still have to be agreed.
