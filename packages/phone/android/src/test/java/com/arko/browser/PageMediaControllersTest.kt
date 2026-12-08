package com.arko.browser

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageMediaControllersTest {
    @Test
    fun onlyArkoItselfAndTheSystemsTrustedControllersMayConnect() {
        val arko = 10_207
        assertTrue(PageMediaControllers.accepts(controllerUid = arko, ownUid = arko, trusted = false))
        assertTrue(PageMediaControllers.accepts(controllerUid = 1_000, ownUid = arko, trusted = true))
        assertTrue(PageMediaControllers.accepts(controllerUid = 10_150, ownUid = arko, trusted = true))
        assertFalse(PageMediaControllers.accepts(controllerUid = 10_300, ownUid = arko, trusted = false))
        assertFalse(PageMediaControllers.accepts(controllerUid = -1, ownUid = arko, trusted = false))
    }
}
