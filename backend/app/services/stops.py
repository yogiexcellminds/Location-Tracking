"""Finds stops and repeated routes. Pure functions: no database, no clock.

These describe where a phone was. They are indicators, not proof that a customer was visited.
"""

import math
from collections.abc import Collection, Iterable, Iterator, Sequence
from dataclasses import dataclass
from datetime import datetime
from typing import Protocol

METRES_PER_DEGREE = 111_320
CELL_M = 100
_ROW = 1_000_000  # more than the number of cells around the earth


class Point(Protocol):
    event_time: datetime
    latitude: float
    longitude: float
    gap_before: bool


@dataclass(frozen=True)
class Stop:
    started_at: datetime
    ended_at: datetime
    latitude: float
    longitude: float

    @property
    def seconds(self) -> float:
        return (self.ended_at - self.started_at).total_seconds()


def _metres(lat: float, lon: float, point: Point) -> float:
    """Flat, which is exact enough within a few hundred metres."""
    east = (point.longitude - lon) * math.cos(math.radians(lat))
    return math.hypot(point.latitude - lat, east) * METRES_PER_DEGREE


def find_stops(points: Sequence[Point], radius_m: float, seconds: float) -> list[Stop]:
    """Stays within `radius_m` of their own centre for at least `seconds`.

    `points` are the accepted points of one trip, in time order. A stop never spans a gap, because
    nobody knows where the phone was. A rare single point outside, with one inside after it, is GPS
    drift.
    """
    stops: list[Stop] = []
    first = 0
    while first < len(points):
        lat, lon = points[first].latitude, points[first].longitude
        count, last, strays = 1, first, 0
        for index in range(first + 1, len(points)):
            point = points[index]
            if point.gap_before:
                break
            if _metres(lat, lon, point) <= radius_m:
                count += 1
                lat += (point.latitude - lat) / count
                lon += (point.longitude - lon) / count
                last = index
            else:
                strays += 1
                if index - last > 1 or strays > 1 + count // 10:
                    break
        stop = Stop(points[first].event_time, points[last].event_time, lat, lon)
        if last > first and stop.seconds >= seconds:
            stops.append(stop)
            first = last + 1
        else:
            first += 1
    return stops


def cell(latitude: float, longitude: float) -> int:
    """The number of a square of about 100 m. Squares are even within one degree of latitude."""
    size = CELL_M / METRES_PER_DEGREE
    width = size / max(0.01, math.cos(math.radians(math.floor(latitude) + 0.5)))
    return math.floor(latitude / size) * _ROW + math.floor(longitude / width) + _ROW // 2


def path_cells(points: Iterable[Point]) -> list[int]:
    """Every square the lines between the points pass through, in the order first entered."""
    cells: dict[int, None] = {}
    previous = None
    for point in points:
        if previous is None or point.gap_before:
            cells[cell(point.latitude, point.longitude)] = None
        else:
            steps = max(
                1,
                math.ceil(_metres(previous.latitude, previous.longitude, point) / (CELL_M / 2)),
            )
            for step in range(1, steps + 1):
                part = step / steps
                lat = previous.latitude + (point.latitude - previous.latitude) * part
                lon = previous.longitude + (point.longitude - previous.longitude) * part
                cells[cell(lat, lon)] = None
        previous = point
    return list(cells)


def _around(cells: Iterable[int]) -> Iterator[int]:
    for number in cells:
        for row in (-_ROW, 0, _ROW):
            yield from (number + row - 1, number + row, number + row + 1)


def share_repeated(path: Collection[int], earlier: Iterable[int]) -> float:
    """The share of `path`, from 0 to 1, that lies on or right beside the `earlier` one."""
    if not path:
        return 0.0
    near = set(_around(earlier))
    return sum(number in near for number in path) / len(path)
