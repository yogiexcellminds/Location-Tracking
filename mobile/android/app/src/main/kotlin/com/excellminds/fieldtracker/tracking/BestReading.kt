package com.excellminds.fieldtracker.tracking

import android.location.Location

/**
 * Keeps the most accurate of the readings of each interval. Intervals are counted from the start
 * of the trip, as the server does when it works out how complete the trip is.
 */
class BestReading(private val startedAt: Long, private val intervalMs: Long) {
    private var best: Location? = null
    private var current = Long.MIN_VALUE

    /** The best reading of the interval before, once a reading of a later one arrives. */
    fun add(location: Location): Location? {
        val interval = Math.floorDiv(location.time - startedAt, intervalMs)
        // Late readings of an interval already saved would put two points into it. Much earlier
        // ones mean that the phone's clock was set back.
        if (interval < current && interval >= current - 2) return null
        val done = if (interval != current) take() else null
        current = interval
        val before = best
        if (before == null || accuracy(location) < accuracy(before)) best = location
        return done
    }

    /** What waits, when no more readings of its interval can come. */
    fun takeIfOver(now: Long): Location? =
        if (Math.floorDiv(now - startedAt, intervalMs) > current) take() else null

    fun take(): Location? = best.also { best = null }

    private fun accuracy(location: Location) =
        if (location.hasAccuracy()) location.accuracy else Float.MAX_VALUE
}
