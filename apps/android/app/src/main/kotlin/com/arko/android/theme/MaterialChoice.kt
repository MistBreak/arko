package com.arko.android.theme

import com.arko.mobile.SettingKey
import com.arko.mobile.SettingValue

fun materialYouOn(values: Map<SettingKey, SettingValue>): Boolean =
    (values[SettingKey.MATERIAL_YOU] as? SettingValue.Bool)?.v1 == true ||
        (values[SettingKey.INTERFACE_STYLE] as? SettingValue.Text)?.v1 != "classic"
