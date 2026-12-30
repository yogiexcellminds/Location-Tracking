# Location Tracking

GPS location tracking for sales and service engineers.

| Folder | What it is | State |
|---|---|---|
| `mobile/` | Android app: Flutter screens, Kotlin tracking service | First working version |
| `backend/` | FastAPI + PostgreSQL/PostGIS API used by the app | First working version |
| `web/` | Track Sales, the Angular portal for managers and administrators: trips, route playback, reports, alerts, logs, exports, administration | First working version |

## Run the backend

With Docker:

```sh
cp .env.example .env      # then fill in the two empty values
docker compose up --build
docker compose exec api python -m app.cli create-user \
  --username asha --name "Asha Patil" --role ENGINEER --employee-code SE-104 --region WEST
docker compose exec api python -m app.cli create-user \
  --username mira --name "Mira Rao" --role MANAGER --region WEST
```

The web portal is then at <http://localhost:8080>. A manager sees the engineers of their regions
and of the regions below them; an administrator sees everyone.

The first administrator is created the same way, with `--role ADMIN`. After that, accounts, regions
and phones are managed in the portal, under Admin. A lost or replaced phone is deactivated there:
the server then refuses what it sends, and its engineer is signed out everywhere.

To look at the portal before any phone has reported, load two weeks of sample trips into an
**empty** database. The command prints the two sign-ins it creates:

```sh
docker compose exec api python -m app.cli load-demo-data
```

API documentation is then at <http://localhost:8000/docs>. For running without Docker, and for
tests, see [backend/README.md](backend/README.md) and [web/README.md](web/README.md). For the app,
see [mobile/README.md](mobile/README.md).

## How a location becomes a distance

1. The Kotlin service receives a location at the configured interval and writes it, encrypted, to
   a queue on the phone.
2. The queue is uploaded as each location is recorded, when a network returns, and at once after an
   alert event. Below 20% battery and not charging, it is uploaded every five minutes. A record is deleted from the phone only after the server confirms it. Repeated uploads
   are recognised by the record's ID.
3. The server judges the points in time order and adds up the distance between accepted ones. The
   rules are described in [`backend/app/services/gps.py`](backend/app/services/gps.py). Rejected
   points are kept, with the reason.

## Trips

Each Start and Stop of tracking is one trip, named after its start, such as
`Trip, 29 Dec 2026, 10:30 AM`. Its engineer can give it another name of up to 60 characters, during
the trip or later; the route, distance and time stay as they are. Engineers see
their own trips in the app, under My trips; administrators see everyone's in the portal, and
managers those of their regions. The app shows a trip on a map as well, with the same map provider as the portal. Route playback shows an engineer's whole day or one of its trips. A trip stays "in progress" until the phone has uploaded its end.

Routes can be placed on roads and paths with a Valhalla server of your own. This is off by default;
see [docs/route-matching.md](docs/route-matching.md).

## Photos

Engineers can have a profile picture, and add up to 10 photos to each of their own trips. Without a
picture, the first letter of the name is shown. Photos are cropped and turned on the phone and only
the result is uploaded, as a JPG under 1 MB without hidden data such as the location. Without a
connection they wait on the phone, and they never go before locations.

The server accepts JPG, PNG and WebP up to 10 MB, checks what the file really is and stores its own
clean copy. There are no public links: each request is checked. Engineers get their own photos,
managers those of their regions, administrators all.

The files are **not in the database**. Docker keeps them in the `photos` volume, otherwise they are
in `PHOTO_FOLDER`; back them up together with the database. Copy the volume's files with:

```sh
docker compose cp api:/srv/photos ./photos-backup
```

## Live map and insights

The portal's Live map page shows the engineers whose tracking is on, and asks for new positions every 3 seconds. A new point is uploaded as soon as
it is recorded, but how often one is recorded is the interval: with one a minute, a marker moves
once a minute. Below 20% battery and not charging, uploads are five minutes apart to save the
battery, so those positions arrive later. A position counts as live for twice the interval plus 30 seconds. After that it is
grey and marked "last seen", also when the browser itself loses its connection.

Insights show each day's start and end, distance, travel and stopped time, stops and gaps, and
compare engineers and regions by day, week and month. They are worked out in the background, about
a minute after the points arrive, by the `interruption-checker` service. They come from phone
locations only: **indicators, not proof of a sales visit**.

| Term | Meaning |
|---|---|
| Stop | The phone stayed within the radius for at least the time, without a gap |
| Travel | Tracked time that is neither a stop nor a gap; short halts are included |
| Gap | A silence long enough to break the route |
| Coverage | Share of expected locations that arrived and could be used; comparisons show the average of the days. Not the share of a sales area visited: regions have no borders in this system |
| Repeated route | A trip of a kilometre or more of which at least 80% follows another trip of the 30 days before it, within 100 to 200 m. The way back along the same road counts too |

## Values that need a decision

These have working defaults, which are starting points for field tests and not approved values. An
administrator changes them in the portal, under Admin > Tracking settings.

| Setting | Default |
|---|---|
| Interval (5, 10, 30, 60, 120 or 300 s), unless the engineer chooses another in the app | 60 s |
| Worst accuracy that still counts | 50 m |
| Movement treated as standing still | 25 m |
| Fastest plausible speed when driving | 55 m/s (198 km/h) |
| Walking and running: interval, speed limits and gap | 10 s, 11 and 25 km/h, 90 s: see [docs/walking-and-running.md](docs/walking-and-running.md) |
| Silence after which the route is broken | 15 min |
| Silence after which an interruption alert is raised | 20 min |
| Stop: radius and shortest time | 100 m, 10 min |
| Highlight a long stop from | 60 min |
| Highlight coverage below | 80% |
| Highlight a repeated route from | 80% |

Also open: the map provider (`MAP_TILE_URL`; the default public OpenStreetMap server is for
development only, and it can see which map areas are viewed, in the portal and in the app), production sign-in (the built-in one is for development), how long location history is
kept, tracking hours and employee notice, supported phones, and the permanent application ID
(`com.excellminds.fieldtracker`).

## What Android does not allow

- An app cannot report its own force stop as it happens. The server raises an *inferred* alert
  when the phone goes silent, and the app reports what Android recorded the next time it opens.
- After a force stop, Android does not let the app restart by itself.
- An alert raised offline arrives when the phone is online again, and is marked as delayed.
