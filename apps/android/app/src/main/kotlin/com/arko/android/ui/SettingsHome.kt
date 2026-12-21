package com.arko.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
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
import com.arko.design.TextRole

private class RootEntry(
    val pane: SettingsPane,
    val tint: SettingsBadgeTint,
    val vector: ImageVector?,
    val keywords: String = "",
)

private fun homeRows(sync: AndroidSync?, canAskDefault: Boolean) = listOfNotNull(
    sync?.let {
        val drive = if (it.offersGoogleDrive) " Google Drive" else ""
        RootEntry(SettingsPane.Sync, SettingsBadgeTints.blue, ArkoSymbols.macbookAndIphone, "connect pair devices folder recovery phrase QR code$drive")
    },
    RootEntry(SettingsPane.General, SettingsBadgeTints.blue, ArkoSymbols.gearshapeFill, "open app links privacy clear data on exit share anonymous usage stats set up again" + if (canAskDefault) " default browser" else ""),
    RootEntry(SettingsPane.Passwords, SettingsBadgeTints.green, ArkoSymbols.keyFill, "autofill save logins biometrics fingerprint screen lock"),
    RootEntry(SettingsPane.Tabs, SettingsBadgeTints.amber, ArkoSymbols.squareFillOnSquareFill, "tab view grid stack archive inactive archived export open"),
    RootEntry(SettingsPane.Appearance, SettingsBadgeTints.peach, ArkoSymbols.circleLefthalfFilled, "color light dark mode interface style classic glass material you wallpaper dynamic colors bar tint"),
    RootEntry(SettingsPane.Search, SettingsBadgeTints.sky, ArkoSymbols.magnifyingglass, "engine suggestions"),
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
            Column(
                Modifier
                    .fillMaxWidth()
                    .settingsMargins()
                    .padding(top = 6.dp)
                    .clip(Corners.field)
                    .background(MaterialTheme.colorScheme.surfaceBright),
            ) {
                rows.forEachIndexed { index, entry ->
                    key(entry.pane) {
                        SettingsHomeRow(entry, entry.pane == selectedCategory, updateDot, sync) {
                            focus.clearFocus()
                            open(entry.pane)
                        }
                        if (index < rows.lastIndex) {
                            androidx.compose.material3.HorizontalDivider(
                                modifier = Modifier.padding(start = SettingsLayout.rowInset + SettingsLayout.badge + Spacing.small),
                                thickness = 0.5.dp,
                                color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.45f),
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SettingsHomeRow(entry: RootEntry, selected: Boolean, updateDot: Boolean, sync: AndroidSync?, open: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = SettingsLayout.rowMinHeight)
            .background(if (selected) scheme.secondaryContainer else Color.Transparent)
            .selectable(selected, role = Role.Button, onClick = open)
            .padding(horizontal = SettingsLayout.rowInset, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SettingsIconBadge(entry.tint, tonal = true) { ink ->
            if (entry.vector == null) HalfFilledCircle(SettingsLayout.badgeIcon, ink) else Symbol(entry.vector, size = SettingsLayout.badgeIcon, tint = ink)
        }
        FlowRow(
            Modifier.weight(1f),
            horizontalArrangement = Arrangement.SpaceBetween,
            itemVerticalAlignment = Alignment.CenterVertically,
        ) {
            Text(entry.pane.title, style = MaterialType.bodyMedium, color = if (selected) scheme.onSecondaryContainer else scheme.onSurface)
            if (entry.pane == SettingsPane.Sync) syncStateOf(sync)?.let { SyncStatus(it) }
        }
        if (updateDot && (entry.pane == SettingsPane.General || entry.pane == SettingsPane.About)) NoticeDot()
        Symbol(ArkoSymbols.chevronRight, size = 14.dp, tint = scheme.onSurfaceVariant.copy(alpha = 0.7f))
    }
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
    Text(status, style = TextRole.Supporting.style, color = if (warning) scheme.error else scheme.onSurfaceVariant)
}

@Composable
private fun SettingsSearch(query: String, onQuery: (String) -> Unit) {
    val focus = LocalFocusManager.current
    val scheme = MaterialTheme.colorScheme
    val label = "Search Settings"
    Row(
        Modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))
            .settingsMargins()
            .padding(vertical = 8.dp)
            .heightIn(min = 40.dp)
            .clip(Corners.pill)
            .background(scheme.surfaceBright)
            .padding(horizontal = 14.dp, vertical = 8.dp)
            .semantics { contentDescription = label },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Symbol(ArkoSymbols.magnifyingglass, size = 16.dp, tint = scheme.onSurfaceVariant)
        androidx.compose.foundation.layout.Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (query.isEmpty()) {
                Text(label, style = MaterialType.bodyMedium, color = scheme.onSurfaceVariant)
            }
            androidx.compose.foundation.text.BasicTextField(
                value = query,
                onValueChange = onQuery,
                singleLine = true,
                textStyle = MaterialType.bodyMedium.copy(color = scheme.onSurface),
                cursorBrush = androidx.compose.ui.graphics.SolidColor(scheme.primary),
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (query.isNotEmpty()) {
            BarIconButton(ArkoSymbols.xmarkCircleFill, "Clear Search", { onQuery("") }, size = 16.dp, width = 28.dp)
        }
    }
}
