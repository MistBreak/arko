package com.arko.android.share

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.arko.android.R
import com.arko.android.ui.ExpressiveMenu
import com.arko.android.system.SystemDevice
import com.arko.design.ArkoLogoMark
import com.arko.design.ArkoSymbols
import com.arko.design.ArkoThemeState
import com.arko.design.ArkoType
import com.arko.design.BrowsePalette
import com.arko.design.Corners
import com.arko.design.LocalReduceMotion
import com.arko.design.Motion
import com.arko.design.Palette
import com.arko.design.Radius
import com.arko.design.Spacing
import com.arko.design.SystemPalette
import com.arko.design.adaptive
import com.arko.design.semibold

object SharePalette {
    val group = SystemPalette.tertiaryGroupedBackground
    val scrim = Color.Black.copy(alpha = 0.32f)
    val rowPressed = adaptive(Color.Black.copy(alpha = 0.05f), Color.White.copy(alpha = 0.08f))
}

object ShareWords {
    const val LINKS = "Links in This Text"
    const val PHONE_SPACE = "Add to a Space on This Phone"
    const val MAC_SPACE = "Space on Your Mac"
}

object ShareTags {
    const val CARD = "share.card"
    const val OPEN = "share.open"
    const val CLOSE = "share.close"
    const val TARGET = "share.target"
    const val DONE = "share.done"
    const val LINK = "share.link"
    const val PHONE_SPACE = "share.phoneSpace"
    const val MAC_SPACE = "share.macSpace"
}

@Composable
fun ShareSheetView(model: ShareSheetModel) {
    val reduceMotion = LocalReduceMotion.current
    val presented = remember { MutableTransitionState(false).apply { targetState = true } }
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(model.completions) { if (model.completions > 0) haptics.performHapticFeedback(HapticFeedbackType.Confirm) }
    LaunchedEffect(model.failures) { if (model.failures > 0) haptics.performHapticFeedback(HapticFeedbackType.Reject) }
    BackHandler(onBack = model.cancel)
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
        AnimatedVisibility(presented, enter = fadeIn(Motion.smooth.spec()), exit = fadeOut()) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(SharePalette.scrim)
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = model.cancel),
            )
        }
        AnimatedVisibility(
            presented,
            enter = if (reduceMotion) fadeIn(Motion.reducedFade.spec()) else slideInVertically(Motion.smooth.spec()) { it },
            exit = fadeOut(),
        ) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .windowInsetsPadding(WindowInsets.statusBars)
                    .padding(top = Spacing.section * 2)
                    .clip(Corners.top(Radius.sheet))
                    .background(ArkoThemeState.look.surface.current)
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {}
                    .verticalScroll(rememberScrollState())
                    .windowInsetsPadding(WindowInsets.navigationBars)
                    .padding(horizontal = Spacing.page, vertical = Spacing.medium)
                    .testTag(ShareTags.CARD),
                verticalArrangement = Arrangement.spacedBy(Spacing.medium),
            ) {
                ShareHeader(model)
                AnimatedContent(
                    targetState = model.phase,
                    contentKey = { it::class },
                    transitionSpec = {
                        if (reduceMotion) fadeIn() togetherWith fadeOut() else (fadeIn(Motion.snappy.spec()) + scaleIn(Motion.snappy.spec(), 0.92f)) togetherWith fadeOut()
                    },
                    label = "share-phase",
                ) { phase ->
                    when (phase) {
                        ShareSheetModel.Phase.Ready -> if (model.hasContent) ShareActions(model) else NothingToShare()
                        is ShareSheetModel.Phase.Sending -> Box(Modifier.fillMaxWidth().heightIn(min = 160.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator()
                        }
                        is ShareSheetModel.Phase.Done -> Confirmation(phase)
                    }
                }
            }
        }
    }
}

@Composable
private fun ShareHeader(model: ShareSheetModel) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.small)) {
        ArkoLogoMark(Modifier.size(width = 40.dp, height = 32.dp))
        Column(Modifier.weight(1f)) {
            Text(
                model.page.displayTitle.ifEmpty { stringResource(R.string.app_name) },
                style = ArkoType.headline,
                color = BrowsePalette.foregroundPrimary.current,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            model.page.host?.let {
                Text(it, style = ArkoType.subheadline, color = BrowsePalette.foregroundSecondary.current, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        val close = stringResource(R.string.share_close)
        Box(
            Modifier
                .size(30.dp)
                .clip(CircleShape)
                .background(BrowsePalette.fieldFill.current)
                .clickable(onClickLabel = close, role = Role.Button, onClick = model.cancel)
                .testTag(ShareTags.CLOSE),
            contentAlignment = Alignment.Center,
        ) {
            com.arko.android.ui.Symbol(ArkoSymbols.xmark, size = 14.dp, tint = BrowsePalette.foregroundSecondary.current)
        }
    }
}

@Composable
private fun ShareActions(model: ShareSheetModel) {
    Column(verticalArrangement = Arrangement.spacedBy(Spacing.medium)) {
        if (model.links.isNotEmpty()) ShareLinkPicker(model)
        ShareGroup {
            ShareRow(
                title = stringResource(if (model.opensPage) R.string.share_open_in_arko else R.string.share_search_in_arko),
                icon = if (model.opensPage) ArkoSymbols.arrowUpForwardAppFill else ArkoSymbols.magnifyingglass,
                modifier = Modifier.testTag(ShareTags.OPEN),
                onClick = model::openInArko,
            )
            if (model.phoneSpaces.isNotEmpty()) {
                HorizontalDivider(Modifier.padding(start = ShareRowLayout.dividerInset))
                SharePicker(
                    title = ShareWords.PHONE_SPACE,
                    icon = ArkoSymbols.iphone,
                    tag = ShareTags.PHONE_SPACE,
                    choices = model.phoneSpaces.map { it.id to it.name },
                    choose = model::addToPhoneSpace,
                )
            }
        }
        val targets = model.sendTargets
        if (targets.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(Spacing.tight)) {
                ShareHeading(stringResource(if (model.sendsOnlyToMacs) R.string.share_send_to_your_mac else R.string.share_send_to_your_devices))
                if (model.shareSpaces.size > 1) {
                    ShareGroup {
                        SharePicker(
                            title = stringResource(R.string.share_space, model.selectedSpaceName.orEmpty()),
                            icon = ArkoSymbols.squareStack,
                            tag = ShareTags.MAC_SPACE,
                            choices = model.shareSpaces.map { it.id to it.name },
                            selected = model.selectedSpaceId,
                            choose = model::selectSpace,
                        )
                    }
                }
                ShareGroup {
                    targets.forEachIndexed { index, device ->
                        if (index > 0) HorizontalDivider(Modifier.padding(start = ShareRowLayout.dividerInset))
                        ShareRow(device.name, deviceIcon(device), Modifier.testTag(ShareTags.TARGET)) { model.send(device) }
                    }
                }
            }
        } else if (model.offersSyncHint) {
            Text(
                stringResource(R.string.share_sync_hint),
                style = ArkoType.footnote,
                color = BrowsePalette.foregroundSecondary.current,
                modifier = Modifier.padding(horizontal = Spacing.page),
            )
        }
    }
}

@Composable
private fun ShareHeading(text: String) {
    Text(
        text,
        style = ArkoType.footnote.semibold,
        color = BrowsePalette.foregroundSecondary.current,
        modifier = Modifier.padding(start = Spacing.page).semantics { heading() },
    )
}

@Composable
private fun ShareLinkPicker(model: ShareSheetModel) {
    Column(verticalArrangement = Arrangement.spacedBy(Spacing.tight)) {
        ShareHeading(ShareWords.LINKS)
        ShareGroup {
            model.links.forEachIndexed { index, link ->
                if (index > 0) HorizontalDivider(Modifier.padding(start = ShareRowLayout.dividerInset))
                val chosen = link == model.page.url
                ShareRow(
                    title = ShareLinks.shown(link),
                    icon = if (chosen) ArkoSymbols.checkmark else ArkoSymbols.link,
                    modifier = Modifier.testTag(ShareTags.LINK).semantics { selected = chosen },
                ) { model.chooseLink(link) }
            }
        }
    }
}

@Composable
private fun SharePicker(title: String, icon: ImageVector, tag: String, choices: List<Pair<String, String>>, selected: String? = null, choose: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        ShareRow(title = title, icon = icon, modifier = Modifier.testTag(tag)) { expanded = true }
        ExpressiveMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            choices.forEach { (id, name) ->
                menuItem(
                    text = { Text(name) },
                    selected = selected?.let { id == it },
                    onClick = {
                        expanded = false
                        choose(id)
                    },
                )
            }
        }
    }
}

object ShareLinks {
    private const val LONGEST_SHOWN = 80

    fun shown(link: String): String {
        val bare = link.substringAfter("://").removePrefix("www.").trimEnd('/')
        return if (bare.length <= LONGEST_SHOWN) bare else bare.take(LONGEST_SHOWN - 1) + "\u2026"
    }
}

private fun deviceIcon(device: SystemDevice): ImageVector = if (device.isMac) ArkoSymbols.laptopcomputer else ArkoSymbols.iphone

object ShareRowLayout {
    val tile = 30.dp
    val dividerInset = Spacing.page + tile + Spacing.small
}

@Composable
private fun ShareGroup(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().clip(Corners.card).background(SharePalette.group.current)) { content() }
}

@Composable
private fun ShareRow(title: String, icon: ImageVector, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Row(
        modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = Spacing.page, vertical = Spacing.small),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.size(ShareRowLayout.tile).clip(Corners.of(Radius.concentric(Radius.card, Spacing.page))).background(Palette.formAccent.current),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(15.dp), tint = Color.White)
        }
        Spacer(Modifier.width(Spacing.small))
        Text(title, style = ArkoType.body, color = BrowsePalette.foregroundPrimary.current, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun NothingToShare() {
    Box(Modifier.fillMaxWidth().heightIn(min = 120.dp), contentAlignment = Alignment.Center) {
        Text(stringResource(R.string.share_nothing), style = ArkoType.body, color = BrowsePalette.foregroundSecondary.current, textAlign = TextAlign.Center)
    }
}

@Composable
private fun Confirmation(phase: ShareSheetModel.Phase.Done) {
    val message = when (val text = phase.message) {
        is ShareSheetModel.Message.Sent -> stringResource(R.string.share_sent_to, text.deviceName)
        is ShareSheetModel.Message.CouldNotSend -> stringResource(R.string.share_could_not_send, text.deviceName)
        ShareSheetModel.Message.CouldNotOpen -> stringResource(R.string.share_could_not_open)
    }
    Column(
        Modifier.fillMaxWidth().heightIn(min = 160.dp).testTag(ShareTags.DONE),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(Spacing.small, Alignment.CenterVertically),
    ) {
        Icon(
            if (phase.succeeded) ArkoSymbols.checkmarkCircleFill else ArkoSymbols.exclamationmarkTriangleFill,
            contentDescription = null,
            modifier = Modifier.size(44.dp),
            tint = if (phase.succeeded) Palette.success.current else BrowsePalette.findError,
        )
        Text(message, style = ArkoType.headline, color = BrowsePalette.foregroundPrimary.current, textAlign = TextAlign.Center)
    }
}
