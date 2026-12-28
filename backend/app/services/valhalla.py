"""Client for the organisation's own Valhalla server, which knows the roads and paths."""

import json
import urllib.error
import urllib.request
from typing import Any

# Valhalla's reply holds only what services/matching.py reads.
_ATTRIBUTES = [
    "shape",
    "edge.begin_shape_index",
    "edge.end_shape_index",
    "matched.point",
    "matched.type",
    "matched.edge_index",
    "matched.begin_route_discontinuity",
    "matched.end_route_discontinuity",
]


class Unavailable(Exception):
    """Valhalla could not be asked. The same request may succeed later."""


class NoMatch(Exception):
    """Valhalla answered that these points do not follow its roads and paths."""


def trace_attributes(url: str, request: dict[str, Any], timeout: float) -> dict[str, Any]:
    return _call(
        f"{url.rstrip('/')}/trace_attributes",
        request | {"filters": {"attributes": _ATTRIBUTES, "action": "include"}},
        timeout,
    )


def status(url: str, timeout: float) -> dict[str, Any]:
    return _call(f"{url.rstrip('/')}/status", None, timeout)


def _call(url: str, body: dict[str, Any] | None, timeout: float) -> dict[str, Any]:
    request = urllib.request.Request(
        url,
        None if body is None else json.dumps(body).encode(),
        {"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as reply:
            return json.load(reply)
    except urllib.error.HTTPError as exc:
        with exc:
            text = exc.read(500).decode(errors="replace")
        # Busy, or its roads are not built yet: not an answer about these points.
        if exc.code >= 500 or exc.code in (404, 408, 429):
            raise Unavailable(f"HTTP {exc.code}: {text}") from None
        raise NoMatch(text) from None
    except (OSError, ValueError) as exc:  # includes timeouts and replies that are not JSON
        raise Unavailable(f"{type(exc).__name__}: {exc}") from None


def decode(shape: str) -> list[tuple[float, float]]:
    """Valhalla's encoded line with six decimals, as [latitude, longitude]."""
    line = []
    value = shift = 0
    numbers: list[int] = []
    totals = [0, 0]
    for character in shape:
        bits = ord(character) - 63
        value |= (bits & 31) << shift
        shift += 5
        if bits < 32:
            numbers.append(~(value >> 1) if value & 1 else value >> 1)
            value = shift = 0
        if len(numbers) == 2:
            totals = [totals[0] + numbers[0], totals[1] + numbers[1]]
            line.append((totals[0] / 1e6, totals[1] / 1e6))
            numbers = []
    return line
