"""A stand-in for Valhalla with one straight north-south road, and helpers for real ones."""

from app.services import valhalla

ROAD_LON = 73.85


def encode(line):
    out, before = "", (0, 0)
    for lat, lon in line:
        now = (round(lat * 1e6), round(lon * 1e6))
        for value in (now[0] - before[0], now[1] - before[1]):
            value = ~(value << 1) if value < 0 else value << 1
            while value >= 32:
                out += chr((32 | (value & 31)) + 63)
                value >>= 5
            out += chr(value + 63)
        before = now
    return out


class Roads:
    """Answers like Valhalla. Points more than about 50 m from the road have no match."""

    def __init__(self):
        self.requests = []
        self.down = False
        self.no_match = False

    def status(self, url, timeout):
        if self.down:
            raise valhalla.Unavailable("URLError: connection refused")
        return {"version": "3.9.3-test", "tileset_last_modified": 1_798_474_580}

    def trace_attributes(self, url, request, timeout):
        self.requests.append(request)
        if self.down:
            raise valhalla.Unavailable("URLError: connection refused")
        near = [p for p in request["shape"] if abs(p["lon"] - ROAD_LON) < 0.0005]
        if self.no_match or not near:
            raise valhalla.NoMatch("No suitable edges near location")
        line, points = [], []
        for p in request["shape"]:
            if p not in near:
                points.append({"lat": p["lat"], "lon": p["lon"], "type": "unmatched"})
                continue
            line.append((p["lat"], ROAD_LON))
            points.append(
                {
                    "lat": p["lat"],
                    "lon": ROAD_LON,
                    "type": "matched",
                    "edge_index": max(0, len(line) - 2),
                }
            )
        if len(line) == 1:
            line *= 2
        edges = [{"begin_shape_index": i, "end_shape_index": i + 1} for i in range(len(line) - 1)]
        return {"shape": encode(line), "edges": edges, "matched_points": points}
