package com.arko.android.ui

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Test

class FlatClassicGuardTest {
    private val raised = Regex("""shadowElevation = (?!lift)|\.shadow\(""")

    @Test
    fun everyRaisedSurfaceAsksTheStyleForItsShadow() {
        val root = File("src/main/kotlin/com/arko/android")
        val own = root.walkTopDown().filter { it.extension == "kt" }.flatMap { file ->
            file.readLines().filter(raised::containsMatchIn).map { "${file.name}: ${it.trim()}" }
        }.toList()
        assertEquals("Classic has no shadows. Use liftOf(...) or Modifier.lifted(...).", emptyList<String>(), own)
    }
}
