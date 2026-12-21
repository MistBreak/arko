package com.arko.browser.android.system

import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import com.arko.android.system.ArkoTileService
import com.arko.android.system.MacTabsWidget
import com.arko.android.system.SearchWidget
import com.arko.android.telemetry.Counted
import com.arko.appmodel.SystemLink

class SearchTileService : ArkoTileService(SystemLink.Search(null), Counted.SearchTileTaps, 41)

class VoiceSearchTileService : ArkoTileService(SystemLink.VoiceSearch, Counted.VoiceTileTaps, 42)

class IncognitoTileService : ArkoTileService(SystemLink.Incognito, Counted.IncognitoTileTaps, 43)

class SearchWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = SearchWidget()
}

class MacTabsWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = MacTabsWidget()
}
