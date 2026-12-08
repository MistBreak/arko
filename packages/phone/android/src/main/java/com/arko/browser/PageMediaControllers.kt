package com.arko.browser

object PageMediaControllers {
    fun accepts(controllerUid: Int, ownUid: Int, trusted: Boolean): Boolean = controllerUid == ownUid || trusted
}
