# Matching routes to roads and paths

GPS is often 5 to 30 m off, so a line through the recorded points crosses buildings. Our own
[Valhalla](https://valhalla.github.io/valhalla/) server places each trip on the roads and paths of
OpenStreetMap. The recorded points are never changed or deleted, and the reported distance is still
calculated from them, as the SRS requires.

## How it works

```mermaid
flowchart LR
  phone[Phone: records, stores, uploads] -->|points in batches| api[FastAPI]
  api -->|points, place in the queue| db[(PostgreSQL + PostGIS)]
  matcher[route-matcher] -->|waiting trips, results| db
  matcher -->|trace_attributes| valhalla[Valhalla, no public port]
  api -->|matched route| phone
  api -->|matched route| portal[Web portal]
```

1. The engineer picks Walking, Running or Driving before Start. Walking and Running use
   Valhalla's `pedestrian` costing, Driving uses `auto`.
2. Storing points also puts the trip in the queue (`route_matches`), in the same transaction. No
   upload ever waits for Valhalla.
3. During a trip, `route-matcher` matches only what is new, with 10 counted points before it as
   context. When the trip has ended, it matches the whole trip once more.
4. Only points at which movement was counted are sent. The others are the drift of a standing phone,
   which would become walking up and down the street. Walking and running are
   [filtered and smoothed](walking-and-running.md) before.
5. The result is stored as pieces (`route_pieces`): `MATCHED` on roads, `GPS` where none fit.

A stretch stays `GPS` when Valhalla finds no road within 50 m, reports a break, or proposes a road
more than twice as long as the recorded line plus 60 m. The route is never planned from start to end,
and a gap in the signal stays a gap. The rules are in
[`matching.py`](../backend/app/services/matching.py).

| Status | Meaning | The map shows |
|---|---|---|
| `PENDING` | Waiting | Recorded points |
| `MATCHED` | All of it is on roads | Blue |
| `PARTLY_MATCHED` | Some of it is | Blue on roads, orange elsewhere |
| `NOT_MATCHED` | No road fits | Recorded points, orange |
| `FAILED` | Valhalla did not answer; tried again by itself | What was matched before, orange for the rest |

If Valhalla is down, trips wait and are tried every minute. A trip that fails although Valhalla
answers is tried 15 times over about four hours; after that, **Try now** in the portal starts again.

Trips without a way of travelling (from app versions before this one) are not matched.

While an engineer looks at the map of a trip in progress, the app uploads and refreshes every 15
seconds. Otherwise it uploads each location as it is recorded. During a trip, matching pauses for 30
seconds after each run, so that frequent uploads do not keep Valhalla busy.

## Switching it on

It is off until `VALHALLA_URL` is set. The first start downloads the map (about 220 MB) and builds
the roads. Measured for western India: 1.5 to 2 minutes of building on a fast computer with two
threads, up to about 3 GB of memory while building and 130 MB afterwards, 1.6 GB of disk. Plan for
4 GB of free memory. All of India is a file seven times as large and has not been measured.

With the repository's `docker-compose.yml`, add to `.env` and run `docker compose up -d --build`:

```sh
COMPOSE_PROFILES=matching
VALHALLA_URL=http://valhalla:8002
```

### With `compose.prod.yml` on the server

1. Check the room: `free -g` should show at least 4 GB available, `df -h /` at least 5 GB. With less
   memory, **do not build on the server**: it can stop the other programs there. Use the ready-built
   roads below instead.
2. Get the new version: `sudo git pull --ff-only`
3. In `compose.prod.yml`, add under `MAP_ATTRIBUTION:`, with the same indentation:

   ```yaml
       VALHALLA_URL: ${VALHALLA_URL:-}
   ```

   and under `services:`

   ```yaml
     route-matcher:
       <<: *backend
       command: python -m app.jobs.match_routes
       restart: unless-stopped
       depends_on:
         migrate: { condition: service_completed_successfully }

     valhalla:
       image: ghcr.io/valhalla/valhalla-scripted:3.9.3
       environment:
         tile_urls: ${VALHALLA_MAP_URL:-https://download.geofabrik.de/asia/india/western-zone-latest.osm.pbf}
         server_threads: ${VALHALLA_THREADS:-2}
         build_elevation: "False"
         build_time_zones: "False"
         use_default_speeds_config: "False"
       volumes: [valhalla:/custom_files]
       mem_limit: ${VALHALLA_MEMORY:-4g}
       restart: unless-stopped
       healthcheck:
         test: ["CMD", "curl", "-sf", "-m", "5", "http://localhost:8002/status"]
         interval: 30s
         timeout: 10s
         retries: 3
         start_period: 60m
   ```

   and at the end of the file, with no indentation:

   ```yaml
   volumes:
     valhalla:
   ```

4. Add `VALHALLA_URL=http://valhalla:8002` to `.env`.
5. `sudo docker compose up -d --build`. The `migrate` service adds the new tables.
6. `sudo docker compose ps` shows `valhalla` as `healthy` when the roads are ready. Trips recorded
   before that wait and are matched then.

### With ready-built roads, for a server with less than 4 GB free

Only building needs much memory. Build on another computer, with the repository's
`docker-compose.yml` as above, and copy the one resulting file (about 670 MB for western India):

```sh
docker cp location-tracking-valhalla-1:/custom_files/valhalla_tiles.tar .
scp valhalla_tiles.tar USER@SERVER:/tmp/
```

On the server:

```sh
sudo mkdir -p /opt/fieldtracker-roads
sudo mv /tmp/valhalla_tiles.tar /opt/fieldtracker-roads/
```

Follow the steps for `compose.prod.yml`, but use this `valhalla` service, and leave out the
`volumes:` at the end of the file. It has no map address, so it can never start building:

```yaml
  valhalla:
    image: ghcr.io/valhalla/valhalla-scripted:3.9.3
    environment:
      tile_urls: ""
      server_threads: 1
      build_admins: "False"
      build_elevation: "False"
      build_time_zones: "False"
      use_default_speeds_config: "False"
    volumes: ["/opt/fieldtracker-roads:/custom_files"]
    mem_limit: 768m
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "curl", "-sf", "-m", "5", "http://localhost:8002/status"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 2m
```

To update the map, build again, replace the file and run `sudo docker compose restart valhalla`.

Update the server before the app. The new app also works with an old server, and old apps with the
new server.

Do not add `ports:` to `valhalla`. It has no sign-in, and questions to it contain locations.

| Variable | Default | |
|---|---|---|
| `VALHALLA_URL` | empty | Empty switches matching off |
| `VALHALLA_TIMEOUT_SECONDS` | 15 | For one question, about 1,000 points |
| `VALHALLA_MAP_URL` | Western India | Any `.osm.pbf` of <https://download.geofabrik.de/asia/india.html> |
| `VALHALLA_MEMORY` | `4g` | The build is stopped above this |
| `VALHALLA_THREADS` | 2 | More builds faster and needs more memory |

**To update the map, change the area, or repair an interrupted first start**, remove Valhalla's data
and let it start again. Trips wait meanwhile. `docker volume ls` shows the exact volume name:

```sh
sudo docker compose rm -sf valhalla
sudo docker volume rm fieldtracker_valhalla
sudo docker compose up -d
```

Several `route-matcher` containers can run side by side (`--scale route-matcher=2`).

## API

All under `/api/v1`, with the existing sign-in. Engineers reach only their own trips, managers those
of their regions. Uploading (`POST /locations/batch`) has not changed: at most 500 points and 1 MB.

`POST /tracking/sessions` accepts one more, optional field:

```json
{"session_id": "…", "device_id": "…", "started_at": "2026-12-28T15:21:00Z",
 "interval_seconds": 5, "travel_mode": "WALKING"}
```

`GET /mobile/trips/{id}/route`, or `/trips/{id}/route` in the portal:

```json
{"lines": [[[18.55604, 73.77999], [18.55576, 73.78002]], [[18.55576, 73.78002], [18.55645, 73.77944]]],
 "kinds": ["MATCHED", "GPS"],
 "matching": {"status": "PARTLY_MATCHED", "final": true, "distance_m": 2936.0,
              "matched_distance_m": 2902.0, "matched_at": "2026-12-28T16:52:10Z"},
 "map": {"tile_url": "…", "attribution": "…"}}
```

Lines that touch belong together. `matching` is null for trips that are not matched. For the phone,
`?original=true` returns the recorded points only. The portal's reply has no `map`, and its
`matching` also has `error`, `attempts`, `next_attempt_at`, `engine_version` and `map_data_at`.
`GET /mobile/trips/{id}` contains `matching` as well.

`POST /trips/{id}/match` (portal) matches a whole trip again and replies 202. It replies 409
`TRAVEL_MODE_UNKNOWN` or `MATCHING_OFF` if that is not possible.

## Results so far

Simulated trips in Baner, Pune, with drifting GPS error, three runs each. Reproduce with
`VALHALLA_TEST_URL=http://… pytest -rP tests/test_matching.py`.

| Trip | True length | Line through GPS | Matched | Average error, GPS → matched |
|---|---|---|---|---|
| Walking | 3,076 m | 3,184–3,249 m | 3,070–3,106 m | 4 → 0.2 m |
| Walking, much drift | 3,076 m | 4,008–4,179 m | 3,026–3,239 m | 9 → 0.7 m |
| Walking, standing for 10 minutes | 3,076 m | 4,820–4,892 m | 3,072–3,131 m | 9 → 0.3 m |
| Running | 3,076 m | 3,026–3,047 m | 3,068–3,166 m | 4 → 0.2 m |
| Driving, much drift | 11,296 m | 11,186–11,278 m | 11,297–11,663 m | 9 → 0.7 m |

"Line through GPS" is the length of the drawn line, not the reported distance, which already leaves
out drift. In places the matched line was still up to 57 m off, for example on a parallel road. The
true paths were planned with the same map, so real trips will do somewhat worse. An 8-hour trip with
a point every 5 seconds takes well under a second.

**Not tested yet:** a real walk, run or drive on a phone, battery use, and many engineers at once.
Paths that OpenStreetMap lacks, such as those inside housing societies, stay orange.
