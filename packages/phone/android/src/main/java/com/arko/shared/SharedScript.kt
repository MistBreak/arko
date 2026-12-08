package com.arko.shared

enum class SharedScript(val fileName: String, val global: String) {
    SYNC("arko-sync", "ArkoSync"),
    SYNC_CHECKS("arko-sync-checks", "ArkoSyncChecks");

    val assetName: String get() = "$fileName.hbc"
}
