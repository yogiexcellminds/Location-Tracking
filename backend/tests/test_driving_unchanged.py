"""Driving must give exactly what it gave before walking and running got rules of their own.

The expected values were recorded with version 0.9.0, before that change.
"""

import hashlib
import math
import random
from collections import Counter

import pytest
from test_gps import P

from app.services.gps import assess
from app.services.policy import TrackingPolicy


def drive(seed, interval):
    """An hour at up to 80 km/h, with turns, halts, rough points, jumps and silences."""
    rng = random.Random(seed)
    north = east = heading = 0.0
    seconds, points = 0, []
    while seconds < 3600:
        halted = seconds % 900 > 780
        speed = 0 if halted else 22.2 * rng.uniform(0.8, 1)
        heading += rng.gauss(0, 0.1)
        north += speed * interval * math.cos(heading)
        east += speed * interval * math.sin(heading)
        accuracy = rng.uniform(4, 60)
        jump = 30_000 if rng.random() < 0.02 else 0
        points.append(
            P(
                seconds,
                north + rng.gauss(0, accuracy / 2) + jump,
                east + rng.gauss(0, accuracy / 2),
                accuracy_m=accuracy,
            )
        )
        seconds += interval if rng.random() > 0.01 else 1200
    return points


@pytest.mark.parametrize(
    ("seed", "interval", "metres", "counts", "digest"),
    [
        (
            1,
            5,
            19605.8,
            {"ACCEPTED": 189, "POOR_ACCURACY": 42, "IMPLAUSIBLE_SPEED": 4},
            "dab526c23081064f",
        ),
        (2, 10, 31738.1, {"ACCEPTED": 149, "POOR_ACCURACY": 32}, "f59c74148a90360c"),
        (3, 60, 42926.2, {"ACCEPTED": 34, "POOR_ACCURACY": 7}, "e33c3def5c205dc6"),
    ],
)
def test_driving_is_the_same_as_before(seed, interval, metres, counts, digest):
    results = assess(drive(seed, interval), TrackingPolicy())
    assert sum(r.segment_distance_m for r in results) == pytest.approx(metres, abs=0.1)
    assert Counter(r.reason or r.status for r in results) == counts
    text = "\n".join(
        f"{r.status} {r.reason} {r.segment_distance_m:.2f} {r.gap_before}" for r in results
    )
    assert hashlib.sha256(text.encode()).hexdigest()[:16] == digest
