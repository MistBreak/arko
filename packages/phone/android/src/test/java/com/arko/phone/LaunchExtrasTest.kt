package com.arko.phone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LaunchExtrasTest {
    private val extras = mapOf<String, Any?>(
        "ArkoDemo" to true,
        "BrowseQuery" to "otters",
        "BrowseTab" to 2,
        "BrowseDelay" to 1.5f,
        "BrowseDeckOpen" to 3L,
        "ArkoColor" to "  green ",
        "com.arko.phone.PAGE_LAB" to true,
        "unrelated" to "x",
        "BrowseOverlay" to null,
    )

    @Test
    fun aLabOrTestBuildPassesEveryArkoAndBrowseExtraAsItCame() {
        assertEquals(
            mapOf("ArkoDemo" to true, "BrowseQuery" to "otters", "BrowseTab" to 2.0, "BrowseDelay" to 1.5, "BrowseDeckOpen" to 3.0, "ArkoColor" to "  green "),
            LaunchExtras.arguments(extras, allowed = true),
        )
    }

    @Test
    fun aStoreBuildPassesNone() {
        assertEquals(emptyMap<String, Any>(), LaunchExtras.arguments(extras, allowed = false))
        assertFalse(LaunchExtras.isDemo(extras, allowed = false))
    }

    @Test
    fun arkoDemoTurnsTheSyncDemoOnAsTheComposeAppReadsTheFlag() {
        assertTrue(LaunchExtras.isDemo(mapOf("ArkoDemo" to true), allowed = true))
        assertTrue(LaunchExtras.isDemo(mapOf("ArkoDemo" to "1"), allowed = true))
        assertFalse(LaunchExtras.isDemo(mapOf("ArkoDemo" to "false"), allowed = true))
        assertFalse(LaunchExtras.isDemo(mapOf("ArkoDemo" to "no"), allowed = true))
        assertFalse(LaunchExtras.isDemo(emptyMap(), allowed = true))
        assertTrue(LaunchExtras.isDemo(mapOf(PhoneSync.DEMO_EXTRA to true), allowed = true))
    }
}
