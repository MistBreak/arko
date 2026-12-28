package com.arko.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.arko.android.BuildConfig
import com.arko.android.browse.Browser
import com.arko.android.sync.AndroidSync
import com.arko.android.sync.SyncHealth
import com.arko.android.sync.SyncState
import com.arko.android.theme.LocalMaterialDesign
import com.arko.android.theme.MaterialType
import com.arko.android.update.AppUpdates
import com.arko.design.ArkoSymbols
import com.arko.design.Corners
import com.arko.design.Spacing

private class RootEntry(
    val pane: SettingsPane,
    val tint: SettingsBadgeTint,
    val vector: ImageVector?,
    val keywords: String = "",
)

private fun homeRows(sync: AndroidSync?, canAskDefault: Boolean) = listOfNotNull(
    sync?.let {
        val drive = if (it.offersGoogleDrive) " Google Drive" else ""
        RootEntry(SettingsPane.Sync, SettingsBadgeTints.blue, ArkoSymbols.macbookAndIphone, "Mac Linux Windows connect pair devices folder recovery phrase QR code$drive")
    },
    RootEntry(SettingsPane.General, SettingsBadgeTints.blue, ArkoSymbols.gearshapeFill, "open app links privacy clear data on exit share anonymous usage stats set up again" + if (canAskDefault) " default browser" else ""),
    RootEntry(SettingsPane.Passwords, SettingsBadgeTints.green, ArkoSymbols.keyFill, "autofill save logins biometrics fingerprint screen lock"),
    RootEntry(SettingsPane.Tabs, SettingsBadgeTints.amber, ArkoSymbols.squareFillOnSquareFill, "tab view grid stack archive inactive archived export open"),
    RootEntry(SettingsPane.Appearance, SettingsBadgeTints.peach, ArkoSymbols.circleLefthalfFilled, "color light dark mode interface style classic glass material you wallpaper dynamic colors bar tint"),
    RootEntry(SettingsPane.Search, SettingsBadgeTints.sky, ArkoSymbols.magnifyingglass, "engine suggestions switch to open tabs first auto open launch keyboard"),
    RootEntry(SettingsPane.AirTraffic, SettingsBadgeTints.blue, ArkoSymbols.airplane, "links routing rules spaces incognito external apps"),
    RootEntry(SettingsPane.PictureInPicture, SettingsBadgeTints.pink, ArkoSymbols.pipEnter, "PiP video keep playing in the background mini player skip length"),
    RootEntry(SettingsPane.SiteSettings, SettingsBadgeTints.teal, ArkoSymbols.globe, "content blocking adblock ads trackers cookie banners trusted sites permissions camera microphone location swipe navigate collapse bottom bar"),
    RootEntry(SettingsPane.Experimental, SettingsBadgeTints.purple, ArkoSymbols.sparkles),
    if (BuildConfig.DEBUG) RootEntry(SettingsPane.Debug, SettingsBadgeTints.purple, ArkoSymbols.gearshapeFill) else null,
)

private val wordBreak = Regex("\\s+")

@Composable
private fun settingsRows(browser: Browser, sync: AndroidSync?, query: String): List<RootEntry> {
    val context = LocalContext.current
    var canAskDefault by remember(context) { mutableStateOf(offeredBrowserRole(context) != null) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { canAskDefault = offeredBrowserRole(context) != null }
    val rows = remember(sync, canAskDefault) { homeRows(sync, canAskDefault) }
    val appIcon = offeredAppIcon()
    if (query.isBlank()) return rows
    val engines = remember(browser) { browser.store.omnibox.engines().filterNot { it.custom }.joinToString(" ") { it.name } }
    val blocking by browser.blocking.overview.collectAsState()
    val material = LocalMaterialDesign.current
    val talk by browser.reading.talk.collectAsState()
    val voice = if (talk != null) " Talk to Me voice download speed" else ""
    val updates = if (AppUpdates.offered) " updates" else ""
    val nested = buildList {
        add(RootEntry(SettingsPane.ClearData, SettingsBadgeTints.pink, ArkoSymbols.trash, "privacy delete history cookies cache archived tabs"))
        add(RootEntry(SettingsPane.WhatsSent, SettingsBadgeTints.blue, ArkoSymbols.handRaisedFill, "privacy telemetry anonymous usage stats analytics"))
        add(RootEntry(SettingsPane.About, SettingsBadgeTints.blue, ArkoSymbols.info, "version build release notes source code licenses$updates"))
        add(RootEntry(SettingsPane.Licenses, SettingsBadgeTints.blue, ArkoSymbols.docText, "open source acknowledgements third party notices"))
        if (!material) add(RootEntry(SettingsPane.Theme, SettingsBadgeTints.peach, ArkoSymbols.paintpaletteFill, "edit custom colors"))
        if (appIcon != null) add(RootEntry(SettingsPane.AppIcon, SettingsBadgeTints.peach, ArkoSymbols.squareStack))
        add(RootEntry(SettingsPane.SearchEngine, SettingsBadgeTints.sky, ArkoSymbols.magnifyingglass, engines))
        add(RootEntry(SettingsPane.CustomSiteSearches, SettingsBadgeTints.sky, ArkoSymbols.globe, "shortcuts keywords"))
        if (blocking.isEnabled) {
            add(RootEntry(SettingsPane.FilterLists, SettingsBadgeTints.teal, ArkoSymbols.line3HorizontalDecrease, "content blocking adblock"))
            add(RootEntry(SettingsPane.MyFilters, SettingsBadgeTints.teal, ArkoSymbols.docText, "custom rules"))
        }
        add(RootEntry(SettingsPane.BrowseForMe, SettingsBadgeTints.purple, ArkoSymbols.sparkles, "experimental assistant Gemini Nano ChatGPT$voice"))
        add(RootEntry(SettingsPane.PinchToSummarize, SettingsBadgeTints.purple, ArkoSymbols.sparkles, "experimental summary Gemini Nano ChatGPT"))
        if (BuildConfig.DEBUG) add(RootEntry(SettingsPane.DesignSystem, SettingsBadgeTints.purple, ArkoSymbols.paintpaletteFill, "debug gallery"))
    }
    val terms = query.trim().split(wordBreak)
    val (titles, others) = (rows + nested).partition { entry -> terms.all { entry.pane.title.contains(it, ignoreCase = true) } }
    return titles + others.filter { entry ->
        terms.all { entry.pane.title.contains(it, ignoreCase = true) || entry.keywords.contains(it, ignoreCase = true) }
    }
}

@Composable
internal fun SettingsHome(browser: Browser, sync: AndroidSync?, selectedCategory: SettingsPane?, open: (SettingsPane) -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    val focus = LocalFocusManager.current
    val scroll = key(query) { rememberScrollState() }
    val back: () -> Unit = {
        focus.clearFocus()
        if (query.isNotEmpty()) query = "" else browser.closeSettings()
    }
    BackHandler(enabled = selectedCategory == null && query.isNotEmpty(), onBack = back)
    val rows = settingsRows(browser, sync, query)
    val updateDot = rememberUpdateDot()
    SettingsFrame(
        title = SettingsPane.Root.title,
        back = null,
        close = back,
        bottomBar = { SettingsSearch(query) { query = it } },
        scrollState = scroll,
    ) {
        if (rows.isEmpty()) {
            EmptyState(ArkoSymbols.magnifyingglass, "No Results", "Try another search.")
        } else {
            SettingsGroup {
                rows.forEach { entry ->
                    item {
                        key(entry.pane) {
                            SettingsHomeRow(entry, entry.pane == selectedCategory, updateDot, sync) {
                                focus.clearFocus()
                                open(entry.pane)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingsHomeRow(entry: RootEntry, selected: Boolean, updateDot: Boolean, sync: AndroidSync?, open: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    SettingsSegmentedRow(
        title = entry.pane.title,
        onClick = open,
        selected = selected,
        leading = {
            SettingsIconBadge(entry.tint, tonal = true) { ink ->
                if (entry.vector == null) HalfFilledCircle(SettingsLayout.badgeIcon, ink) else Symbol(entry.vector, size = SettingsLayout.badgeIcon, tint = ink)
            }
        },
        trailing = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (entry.pane == SettingsPane.Sync) syncStateOf(sync)?.let { SyncStatus(it) }
                if (updateDot && (entry.pane == SettingsPane.General || entry.pane == SettingsPane.About)) NoticeDot()
                Symbol(ArkoSymbols.chevronRight, size = 18.dp, tint = scheme.onSurfaceVariant)
            }
        },
    )
}

@Composable
private fun SyncStatus(state: SyncState) {
    val warning = when (state.health) {
        SyncHealth.FolderProblem, SyncHealth.NeedsReset, SyncHealth.ChainMissing -> true
        else -> state.legacySyncProblem != null
    }
    val status = when {
        warning -> "Needs Attention"
        state.isEnabled -> "On"
        else -> "Off"
    }
    val scheme = MaterialTheme.colorScheme
    Text(status, style = MaterialType.bodyMedium, color = if (warning) scheme.error else scheme.onSurfaceVariant)
}

@Composable
private fun SettingsSearch(query: String, onQuery: (String) -> Unit) {
    val focus = LocalFocusManager.current
    val scheme = MaterialTheme.colorScheme
    val label = "Search Settings"
    TextField(
        value = query,
        onValueChange = onQuery,
        modifier = Modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))
            .settingsMargins()
            .padding(vertical = Spacing.tight),
        singleLine = true,
        textStyle = MaterialType.bodyLarge,
        label = { Text(label) },
        leadingIcon = { Symbol(ArkoSymbols.magnifyingglass, size = Bar.fieldIcon) },
        trailingIcon = if (query.isEmpty()) null else {
            { BarIconButton(ArkoSymbols.xmarkCircleFill, "Clear Search", { onQuery("") }) }
        },
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
        shape = Corners.pill,
        colors = TextFieldDefaults.colors(
            focusedContainerColor = scheme.surfaceBright,
            unfocusedContainerColor = scheme.surfaceBright,
            focusedIndicatorColor = Color.Transparent,
            unfocusedIndicatorColor = Color.Transparent,
        ),
    )
}
