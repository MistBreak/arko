package com.arko.design

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Immutable
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sqrt

object SwiftEasing {
    val easeOut: Easing = CubicBezierEasing(0f, 0f, 0.58f, 1f)
    val easeIn: Easing = CubicBezierEasing(0.42f, 0f, 1f, 1f)
    val easeInOut: Easing = CubicBezierEasing(0.42f, 0f, 0.58f, 1f)
    val linear: Easing = LinearEasing
    val logoSpin: Easing = CubicBezierEasing(0.12f, 0.7f, 0.25f, 1f)
    val incognitoLidDrop: Easing = CubicBezierEasing(0.24f, 0.15f, 0.35f, 1f)
    val incognitoLidSettle: Easing = CubicBezierEasing(0.25f, 0f, 0.32f, 1f)
}

@Immutable
sealed interface ArkoMotion {
    fun <T> spec(visibilityThreshold: T? = null): FiniteAnimationSpec<T>
}

@Immutable
data class ArkoSpring(val response: Float, val dampingFraction: Float) : ArkoMotion {
    val stiffness: Float get() = (2.0 * PI / response).pow(2).toFloat()

    val dampingRatio: Float get() = dampingFraction

    val damping: Float get() = (2.0 * dampingFraction * sqrt(stiffness.toDouble())).toFloat()

    override fun <T> spec(visibilityThreshold: T?): FiniteAnimationSpec<T> =
        spring(dampingRatio = dampingRatio, stiffness = stiffness, visibilityThreshold = visibilityThreshold)

    companion object {
        fun withBounce(duration: Float, bounce: Float): ArkoSpring =
            ArkoSpring(response = duration, dampingFraction = if (bounce >= 0f) 1f - bounce else 1f / (1f + bounce))
    }
}

@Immutable
data class ArkoTween(val durationMillis: Int, val easing: Easing, val delayMillis: Int = 0) : ArkoMotion {
    override fun <T> spec(visibilityThreshold: T?): FiniteAnimationSpec<T> =
        tween(durationMillis = durationMillis, delayMillis = delayMillis, easing = easing)
}

object Motion {
    val snappy = ArkoSpring(response = 0.3f, dampingFraction = 0.86f)
    val smooth = ArkoSpring(response = 0.42f, dampingFraction = 0.9f)
    val tabStack = ArkoSpring.withBounce(duration = 0.4f, bounce = 0.2f)
    val modeToggle = ArkoSpring.withBounce(duration = 0.3f, bounce = 0.15f)

    val searchRise = ArkoSpring(response = 0.39f, dampingFraction = 1f)
    val surfaceSwap = ArkoTween(300, SwiftEasing.easeOut)
    val surfaceFade = ArkoTween(200, SwiftEasing.easeOut)
    val trayDim = ArkoTween(300, SwiftEasing.easeInOut)
    val trayDismiss = ArkoSpring(response = 0.32f, dampingFraction = 1f)
    val traySettle = ArkoSpring(response = 0.34f, dampingFraction = 0.86f)
    val resultsIn = ArkoTween(140, SwiftEasing.easeOut)
    val pager = ArkoSpring(response = 0.3f, dampingFraction = 0.9f)
    val press = ArkoSpring(response = 0.2f, dampingFraction = 0.7f)
    val barPressIn = ArkoSpring.withBounce(duration = 0.08f, bounce = 0f)
    val barPressOut = ArkoSpring.withBounce(duration = 0.16f, bounce = 0.1f)
    val barCollapse = ArkoSpring.withBounce(duration = 0.4f, bounce = 0f)
    val progressReveal = ArkoTween(200, SwiftEasing.easeOut)
    val progressAdvance = ArkoTween(450, SwiftEasing.easeOut)
    val progressFill = ArkoTween(200, SwiftEasing.easeOut)
    val progressFade = ArkoTween(250, SwiftEasing.easeOut)
    const val progressRevealDelayMillis = 150L
    const val placeholderDelayMillis = 300L
    val placeholderIn = ArkoTween(220, SwiftEasing.easeOut)
    val pagerSettle = ArkoSpring.withBounce(duration = 0.38f, bounce = 0f)
    val pagerFade = ArkoTween(200, SwiftEasing.easeOut)
    val barTone = ArkoTween(250, SwiftEasing.easeOut)
    val logoSpin = ArkoTween(2200, SwiftEasing.logoSpin)
    val reducedFade = ArkoTween(200, SwiftEasing.easeInOut)
    val reducedSettle = ArkoTween(200, SwiftEasing.easeOut)
    val logoReset = ArkoTween(300, SwiftEasing.easeOut)
    const val incognitoLidCloseMillis = 260
    const val incognitoLidOpenMillis = 280
}
