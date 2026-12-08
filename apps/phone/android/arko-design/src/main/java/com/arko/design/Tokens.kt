package com.arko.design

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

object Palette {
    val accent = adaptive(arkoColor(0x6395FC), arkoColor(0x4A77D4))
    val formAccent = adaptive(arkoColor(0x007AFF), arkoColor(0x0A84FF))
    val primaryAction = adaptive(arkoColor(0x0F182C), arkoColor(0xDCCBD8))
    val onPrimaryAction = adaptive(Color.White, Color.Black)
    val success = adaptive(arkoColor(0x34C759), arkoColor(0x30D158))
    val panel = adaptive(Color.White, arkoColor(0x2A2A2A))
    val panelBorder = adaptive(Color.Black.copy(alpha = 0.1f), Color.White.copy(alpha = 0.1f))
    val toast = adaptive(Color.White.copy(alpha = 0.92f), arkoColor(0x2C2A2B, 0.9f))
    val toastShadow = adaptive(Color.Black.copy(alpha = 0.18f), Color.Black.copy(alpha = 0.5f))
}

object Spacing {
    val hairline = 4.dp
    val tight = 8.dp
    val small = 12.dp
    val page = 16.dp
    val medium = 20.dp
    val large = 24.dp
    val section = 32.dp
}

object Radius {
    val field = 16.dp
    val card = 20.dp
    val sheet = 32.dp

    fun concentric(outer: Dp, inset: Dp): Dp = (outer - inset).coerceAtLeast(0.dp)
}

object Layout {
    const val swipeParallax = -0.33f
    val swipeCommit = 75.dp
    val swipeFlickCommit = 50.dp
}

object SystemPalette {
    val label = adaptive(arkoColor(0x000000), arkoColor(0xFFFFFF))
    val secondaryLabel = adaptive(arkoColor(0x3C3C43, 0.6f), arkoColor(0xEBEBF5, 0.6f))
    val tertiaryLabel = adaptive(arkoColor(0x3C3C43, 0.3f), arkoColor(0xEBEBF5, 0.3f))
    val separator = adaptive(arkoColor(0x3C3C43, 0.29f), arkoColor(0x545458, 0.6f))
    val tertiaryFill = adaptive(arkoColor(0x767680, 0.12f), arkoColor(0x767680, 0.24f))
    val background = adaptive(arkoColor(0xFFFFFF), arkoColor(0x000000))
    val secondaryBackground = adaptive(arkoColor(0xF2F2F7), arkoColor(0x1C1C1E))
    val groupedBackground = adaptive(arkoColor(0xF2F2F7), arkoColor(0x000000))
    val secondaryGroupedBackground = adaptive(arkoColor(0xFFFFFF), arkoColor(0x1C1C1E))
    val green = adaptive(arkoColor(0x34C759), arkoColor(0x30D158))
    val red = adaptive(arkoColor(0xFF3B30), arkoColor(0xFF453A))
}
