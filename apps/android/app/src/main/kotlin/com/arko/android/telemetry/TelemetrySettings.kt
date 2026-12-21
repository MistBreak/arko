package com.arko.android.telemetry

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.arko.android.browse.Browser
import com.arko.android.theme.MaterialType
import com.arko.android.ui.SettingsBadgeTints
import com.arko.android.ui.SettingsGroup
import com.arko.android.ui.SettingsGroupScope
import com.arko.android.ui.SettingsIconBadge
import com.arko.android.ui.SettingsLayout
import com.arko.android.ui.SettingsNavRow
import com.arko.android.ui.SettingsToggleRow
import com.arko.design.ArkoSymbols

internal fun SettingsGroupScope.usageSharingRows(browser: Browser, openWhatsSent: () -> Unit) {
    item {
        val values by browser.store.settingValues.collectAsState()
        SettingsToggleRow(
            TelemetryWords.toggle,
            NativeTelemetry.sharingOf(values),
            leading = { SettingsIconBadge(ArkoSymbols.checkmarkShieldFill, SettingsBadgeTints.blue) },
        ) { NativeTelemetry.setSharing(browser.store, it) }
    }
    item {
        SettingsNavRow(
            TelemetryWords.whatsSent,
            leading = { SettingsIconBadge(ArkoSymbols.info, SettingsBadgeTints.blue) },
            onClick = openWhatsSent,
        )
    }
}

@Composable
internal fun WhatsSentPane() {
    val scheme = MaterialTheme.colorScheme
    Text(
        TelemetryWords.summary,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp + SettingsLayout.rowInset),
        style = MaterialType.bodyMedium,
        color = scheme.onSurfaceVariant,
    )
    TelemetryWords.sections.forEachIndexed { index, section ->
        SettingsGroup(header = section.title, footer = if (index == TelemetryWords.sections.lastIndex) TelemetryWords.footnote else null) {
            section.items.forEach { item ->
                custom {
                    Text(
                        item.text,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = SettingsLayout.rowInset, vertical = 12.dp),
                        style = MaterialType.bodyLarge,
                        color = scheme.onSurface,
                    )
                }
            }
        }
    }
}
