package com.arko.android

import android.content.Context
import com.arko.android.browse.AirTrafficStore
import com.arko.android.browse.SitePermissions
import com.arko.android.reading.ReadingChoices
import com.arko.android.telemetry.PreferencesTelemetryStore
import com.arko.browser.PageMediaSettingsStore

internal object SettingsFiles {
    private val readAtLaunch = listOf(
        ReadingChoices.FILE,
        AirTrafficStore.PREFERENCES,
        SitePermissions.PREFERENCES,
        PageMediaSettingsStore.FILE,
        PreferencesTelemetryStore.FILE,
    )

    fun load(context: Context) {
        val opened = readAtLaunch.map { name -> runCatching { context.getSharedPreferences(name, Context.MODE_PRIVATE) } }
        opened.forEach { file -> file.mapCatching { it.all } }
    }
}
