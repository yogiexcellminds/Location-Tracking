package com.excellminds.fieldtracker.tracking

import org.junit.Assert.assertEquals
import org.junit.Test

class HealthTest {
    private val good = Health()

    @Test
    fun `each setting in the requirements produces its event`() {
        fun changes(now: Health) = now.changesSince(good)

        assertEquals(listOf("GPS_DISABLED"), changes(good.copy(gpsOn = false)))
        assertEquals(
            listOf("GPS_BATTERY_SAVING_MODE"), changes(good.copy(batterySavingLocation = true)),
        )
        assertEquals(
            listOf("LOCATION_PERMISSION_DOWNGRADED"), changes(good.copy(backgroundLocation = false)),
        )
        assertEquals(
            listOf("PRECISE_LOCATION_DISABLED"), changes(good.copy(preciseLocation = false)),
        )
        assertEquals(
            listOf("BATTERY_OPTIMIZATION_ENABLED"), changes(good.copy(batteryOptimised = true)),
        )
        assertEquals(
            listOf("BACKGROUND_RESTRICTED"), changes(good.copy(backgroundRestricted = true)),
        )
    }

    @Test
    fun `revoking location is one event, not three`() {
        val revoked =
            good.copy(anyLocation = false, preciseLocation = false, backgroundLocation = false)
        assertEquals(listOf("LOCATION_PERMISSION_REVOKED"), revoked.changesSince(good))
    }

    @Test
    fun `no change means no event`() = assertEquals(emptyList<String>(), good.changesSince(good))

    @Test
    fun `backoff grows, stays bounded and never reaches zero`() {
        assertEquals(0L, TrackingService.uploadDelay(0, savingBattery = false))
        assertEquals(300_000L, TrackingService.uploadDelay(0, savingBattery = true))
        repeat(50) { failures ->
            val delay = TrackingService.uploadDelay(failures + 1, savingBattery = false)
            assert(delay in 15_000L..1_800_000L) { "failure $failures gave $delay" }
        }
        assert(TrackingService.uploadDelay(50, savingBattery = false) >= 900_000L)
    }
}
