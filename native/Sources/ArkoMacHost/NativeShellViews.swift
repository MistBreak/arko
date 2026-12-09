import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import ArkoBrowserCore

extension Color {
    init(arkoHex raw: String, opacity: Double = 1.0) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        var val: UInt64 = 0
        if clean.count == 6, Scanner(string: clean).scanHexInt64(&val) {
            let r = Double((val >> 16) & 0xFF) / 255.0
            let g = Double((val >> 8) & 0xFF) / 255.0
            let b = Double(val & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
        } else {
            self.init(.sRGB, red: 0.31, green: 0.27, blue: 0.90, opacity: opacity)
        }
    }
}

// MARK: - 1. Left Arc & Dia Vertical Sidebar (120Hz GPU Space Carousel + Zero-Lag Direct Pointer Pin/Tab Drag)

struct SidebarInsertionHint: Equatable {
    let tabId: String
    let after: Bool
}

/// Bridges folder context-menu & inline-rename actions from inside the GPU-hosted Space slide back to `ArcVerticalSidebarView`.
@MainActor
final class SidebarFolderActionBridge {
    var onBeginInlineRename: ((ArkoTabFolderRecord) -> Void)?
    var onCommitInlineRename: ((ArkoTabFolderRecord, String) -> Void)?
    var onCancelInlineRename: (() -> Void)?
}

/// Isolates sidebar pointer-hover state so only the 18pt divider row (`Tidy` / `Clear` pills) observes it —
/// eliminating `NSHostingView.rootView` replacement and whole-sidebar diffing on mouse enter/exit!
@MainActor
@Observable
final class SidebarHoverStateBridge {
    var isHovered: Bool = false
}

/// Drives 120Hz ProMotion horizontal Space/Profile slide translation directly on AppKit `NSHostingView` layers
/// inside `CATransaction` — achieving **0 SwiftUI `body` evaluations per frame** during swipe & spring settle!
@MainActor
final class SidebarCarouselDriver {
    private struct WeakCanvas {
        weak var view: SidebarCarouselCanvasNSView?
    }

    private(set) var visualOffset: CGFloat = 0.0
    var isProfileScope: Bool = false
    private(set) var neighborSpace: ArcSpaceModel? = nil
    private(set) var includeFavoritesInSlides: Bool = false
    private var canvases: [WeakCanvas] = []

    var isAnimating: Bool {
        Swift.abs(visualOffset) > 0.35 || neighborSpace != nil
    }

    func register(_ canvas: SidebarCarouselCanvasNSView) {
        canvases.removeAll { $0.view == nil || $0.view === canvas }
        canvases.append(WeakCanvas(view: canvas))
    }

    func unregister(_ canvas: SidebarCarouselCanvasNSView) {
        canvases.removeAll { $0.view == nil || $0.view === canvas }
    }

    func prewarmAdjacentSlidesNow() {
        canvases.removeAll { $0.view == nil }
        for box in canvases {
            box.view?.prewarmNeighborsImmediately()
        }
    }

    func updateGestureFrame(
        offset: CGFloat,
        activeSpace: ArcSpaceModel,
        neighbor: ArcSpaceModel?,
        includeFavoritesInSlides: Bool,
        previewHex: String?,
        progress: Double
    ) {
        self.visualOffset = offset
        self.neighborSpace = neighbor
        self.includeFavoritesInSlides = includeFavoritesInSlides
        canvases.removeAll { $0.view == nil }
        for box in canvases {
            box.view?.applySwipeFrame(
                offset: offset,
                activeSpace: activeSpace,
                neighbor: neighbor,
                includeFavorites: includeFavoritesInSlides
            )
        }
    }

    func prepareCommitHandoff(
        newActiveSpace: ArcSpaceModel,
        outgoingSpace: ArcSpaceModel,
        preCommitOffset: CGFloat,
        step: Int,
        sidebarWidth: CGFloat,
        includeFavoritesInSlides: Bool
    ) {
        let fallbackStride = max(160.0, sidebarWidth) + 8.0
        var resolvedHandoff = (step > 0 ? fallbackStride : -fallbackStride) + preCommitOffset
        self.neighborSpace = outgoingSpace
        self.includeFavoritesInSlides = includeFavoritesInSlides

        canvases.removeAll { $0.view == nil }
        for box in canvases {
            if let canvas = box.view {
                let exactHandoff = canvas.swapHostsForCommit(
                    newActiveSpace: newActiveSpace,
                    outgoingSpace: outgoingSpace,
                    preCommitOffset: preCommitOffset,
                    step: step,
                    includeFavorites: includeFavoritesInSlides
                )
                if canvas.bounds.width > 40 {
                    resolvedHandoff = exactHandoff
                }
            }
        }
        self.visualOffset = resolvedHandoff
    }

    func seedProgrammaticSwitch(
        seedOffset: CGFloat,
        activeSpace: ArcSpaceModel,
        previousSpace: ArcSpaceModel?
    ) {
        let includeFavs = !activeSpace.id.isEmpty && (canvases.first(where: { $0.view != nil })?.view.map { !$0.vm.shouldAnchorFavoritesAboveCarousel } ?? (previousSpace?.profileId != activeSpace.profileId))
        self.visualOffset = seedOffset
        self.neighborSpace = previousSpace
        self.includeFavoritesInSlides = includeFavs
        canvases.removeAll { $0.view == nil }
        for box in canvases {
            box.view?.applySwipeFrame(
                offset: seedOffset,
                activeSpace: activeSpace,
                neighbor: previousSpace,
                includeFavorites: includeFavs
            )
        }
    }

    func updateSettleOffset(_ offset: CGFloat) {
        self.visualOffset = offset
        canvases.removeAll { $0.view == nil }
        for box in canvases {
            box.view?.applySettleOffset(offset)
        }
    }

    func finishSettle(activeSpace: ArcSpaceModel) {
        self.visualOffset = 0.0
        self.neighborSpace = nil
        self.isProfileScope = false
        self.includeFavoritesInSlides = false
        canvases.removeAll { $0.view == nil }
        for box in canvases {
            box.view?.resetToIdle(activeSpace: activeSpace)
        }
    }
}

/// 120Hz Direct-Manipulation Pointer Drag Controller for Pinned Favorite Glass Tiles & Sidebar Tab Rows (Dia / Arc Feel).
/// Eliminates macOS `NSDraggingSession` pasteboard lag, `.eventTracking` frame drops, and 350ms gap snap-back ghosts!
@MainActor
@Observable
final class SidebarDragController {
    struct DraggedItemSnapshot: Equatable {
        let tab: ArkoTabRecord
        let originTier: ArcTabTier
        let originFolderId: String?
        let isFavoriteTileStyle: Bool
    }

    // Discrete state (changes only on drag start, zone transition, or drop)
    var activeItem: DraggedItemSnapshot? = nil
    var insertionHint: SidebarInsertionHint? = nil
    var dropTargetFolderId: String? = nil
    var dropTargetSpaceId: String? = nil
    var favZoneDropHovered: Bool = false

    // High-frequency 120Hz state (observed ONLY by `SidebarFloatingDragOverlayView`!)
    var floatingRect: CGRect = .zero
    var isSettlingToSlot: Bool = false

    var isActive: Bool { activeItem != nil }
    var activeTabId: String? { activeItem?.tab.id }

    struct FavoritesGridMetrics {
        var rawFrame: CGRect
        var inSlideSpace: Bool
        var colCount: Int
        var tileHeight: CGFloat
    }

    // Non-observable geometry caches (zero @Observable invalidation overhead!)
    @ObservationIgnored var activeDragSpaceId: String = ""
    @ObservationIgnored var favoritesMetricsBySpace: [String: FavoritesGridMetrics] = [:]
    @ObservationIgnored var carouselStageFrame: CGRect = .zero
    @ObservationIgnored var newTabRowFrameInSlide: CGRect = .zero
    @ObservationIgnored var tabRowFramesInSlide: [String: CGRect] = [:]
    @ObservationIgnored var folderHeaderFramesInSlide: [String: (rect: CGRect, tier: ArcTabTier)] = [:]
    @ObservationIgnored var spaceDockFrames: [String: CGRect] = [:]

    @ObservationIgnored private var dragInitialRect: CGRect = .zero
    @ObservationIgnored private var lastSwapTimestamp: CFTimeInterval = 0.0
    @ObservationIgnored private var settleCleanupTask: Task<Void, Never>?

    func resolvedFavoritesGridFrame(for spaceId: String) -> (frame: CGRect, colCount: Int, tileHeight: CGFloat) {
        guard let m = favoritesMetricsBySpace[spaceId], m.rawFrame.width > 20 else {
            return (.zero, 4, 40)
        }
        let rect = m.inSlideSpace
            ? m.rawFrame.offsetBy(dx: carouselStageFrame.minX, dy: carouselStageFrame.minY)
            : m.rawFrame
        return (rect, m.colCount, m.tileHeight)
    }

    func favoriteSlotRect(at index: Int, totalCount: Int, spaceId: String) -> CGRect {
        let grid = resolvedFavoritesGridFrame(for: spaceId)
        guard grid.frame.width > 20, totalCount > 0 else { return .zero }
        let cols = max(1, totalCount <= 3 ? totalCount : min(grid.colCount, totalCount))
        let spacing: CGFloat = 7.0
        let cellW = max(24.0, (grid.frame.width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        let cellH = grid.tileHeight
        let col = index % cols
        let row = index / cols
        return CGRect(
            x: grid.frame.minX + CGFloat(col) * (cellW + spacing),
            y: grid.frame.minY + CGFloat(row) * (cellH + spacing),
            width: cellW,
            height: cellH
        )
    }

    func beginDragIfNeeded(
        tab: ArkoTabRecord,
        initialRect: CGRect,
        isFavoriteTile: Bool,
        vm: ArkoBrowserViewModel
    ) {
        if activeItem?.tab.id == tab.id && !isSettlingToSlot {
            return
        }
        settleCleanupTask?.cancel()
        settleCleanupTask = nil
        isSettlingToSlot = false
        activeDragSpaceId = vm.activeSpace.id
        dragInitialRect = initialRect
        floatingRect = initialRect
        lastSwapTimestamp = 0.0
        insertionHint = nil
        dropTargetFolderId = nil
        dropTargetSpaceId = nil
        favZoneDropHovered = false
        activeItem = DraggedItemSnapshot(
            tab: tab,
            originTier: tab.tier,
            originFolderId: tab.folderId,
            isFavoriteTileStyle: isFavoriteTile
        )
        vm.draggingTabId = tab.id
    }

    func updateDrag(translation: CGSize, pointerInSidebar: CGPoint, vm: ArkoBrowserViewModel) {
        guard let active = activeItem, !isSettlingToSlot else { return }
        let nextRect = CGRect(
            x: dragInitialRect.minX + translation.width,
            y: dragInitialRect.minY + translation.height,
            width: dragInitialRect.width,
            height: dragInitialRect.height
        )
        floatingRect = nextRect

        // 1. Bottom Space Switcher Dots hit-test (Drag-Tab-to-Space)
        var matchedSpaceId: String? = nil
        var bestSpaceDist = CGFloat.greatestFiniteMagnitude
        for sp in vm.spaces where sp.id != vm.activeSpace.id {
            if let spRect = spaceDockFrames[sp.id],
               spRect.insetBy(dx: -1.5, dy: -5).contains(pointerInSidebar) {
                let d = hypot(pointerInSidebar.x - spRect.midX, pointerInSidebar.y - spRect.midY)
                if d < bestSpaceDist {
                    bestSpaceDist = d
                    matchedSpaceId = sp.id
                }
            }
        }
        if let spId = matchedSpaceId {
            if dropTargetSpaceId != spId {
                dropTargetSpaceId = spId
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            }
            if dropTargetFolderId != nil { dropTargetFolderId = nil }
            if insertionHint != nil { insertionHint = nil }
            if favZoneDropHovered { favZoneDropHovered = false }
            return
        }
        if dropTargetSpaceId != nil { dropTargetSpaceId = nil }

        // 2. Top Favorites / Pin Grid hit-test (with 32% deadband hysteresis so tiles NEVER ping-pong!)
        let curSpaceId = vm.activeSpace.id
        let favGrid = resolvedFavoritesGridFrame(for: curSpaceId).frame
        let favHitZone: CGRect = favGrid.width > 20
            ? favGrid.insetBy(dx: -18, dy: -14)
            : CGRect(x: 8, y: 42, width: max(180, vm.preferences.sidebarWidth - 16), height: 48)
        let tileCenter = CGPoint(x: nextRect.midX, y: nextRect.midY)
        let inFavZone = active.isFavoriteTileStyle
            ? (tileCenter.y <= favHitZone.maxY + 4 && tileCenter.y >= favHitZone.minY - 20)
            : favHitZone.contains(pointerInSidebar)

        if inFavZone {
            if dropTargetFolderId != nil { dropTargetFolderId = nil }
            if insertionHint != nil { insertionHint = nil }

            let favs = vm.favoriteTabs(forSpace: vm.activeSpace)
            if active.originTier == .favorites {
                if favZoneDropHovered { favZoneDropHovered = false }
                let now = CACurrentMediaTime()
                guard now - lastSwapTimestamp >= 0.045, favs.count > 1 else { return }
                for idx in 0..<favs.count {
                    let sRect = favoriteSlotRect(at: idx, totalCount: favs.count, spaceId: curSpaceId)
                    let core = sRect.insetBy(dx: sRect.width * 0.16, dy: sRect.height * 0.15)
                    if core.contains(tileCenter) {
                        let targetFav = favs[idx]
                        if targetFav.id != active.tab.id,
                           let curIdx = favs.firstIndex(where: { $0.id == active.tab.id }) {
                            lastSwapTimestamp = now
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                            withAnimation(.spring(response: 0.21, dampingFraction: 0.86)) {
                                vm.reorderTab(
                                    sourceTabId: active.tab.id,
                                    targetTabId: targetFav.id,
                                    insertAfter: idx > curIdx,
                                    targetTier: .favorites,
                                    targetFolderId: .some(nil),
                                    persistImmediately: false
                                )
                            }
                        }
                        break
                    }
                }
            } else {
                if !favZoneDropHovered {
                    favZoneDropHovered = true
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                }
            }
            return
        }

        if favZoneDropHovered { favZoneDropHovered = false }

        // 3. Scrollable Folder & Tab Zones hit-test (converted into slide coordinate space)
        let ptInSlide = CGPoint(
            x: pointerInSidebar.x - carouselStageFrame.minX,
            y: pointerInSidebar.y - carouselStageFrame.minY
        )

        for (fId, meta) in folderHeaderFramesInSlide {
            if meta.rect.insetBy(dx: 0, dy: 3).contains(ptInSlide) {
                if dropTargetFolderId != fId { dropTargetFolderId = fId }
                if insertionHint != nil { insertionHint = nil }
                return
            }
        }
        if dropTargetFolderId != nil { dropTargetFolderId = nil }

        for (rId, rRect) in tabRowFramesInSlide {
            if ptInSlide.y >= rRect.minY - 2.5 && ptInSlide.y <= rRect.maxY + 2.5 {
                if rId == active.tab.id {
                    if insertionHint != nil { insertionHint = nil }
                    return
                }
                guard let targetTab = vm.tabs.first(where: { $0.id == rId }) else { return }
                let curSrc = vm.tabs.first(where: { $0.id == active.tab.id }) ?? active.tab

                if curSrc.tier == targetTab.tier && curSrc.folderId == targetTab.folderId && curSrc.tier != .favorites {
                    if insertionHint != nil { insertionHint = nil }
                    let core = rRect.insetBy(dx: 0, dy: rRect.height * 0.18)
                    let now = CACurrentMediaTime()
                    if ptInSlide.y >= core.minY && ptInSlide.y <= core.maxY && (now - lastSwapTimestamp) >= 0.045 {
                        let peerTabs = vm.tabs(forSpace: vm.activeSpace)
                            .filter { $0.tier == targetTab.tier && $0.folderId == targetTab.folderId }
                        let curIdx = peerTabs.firstIndex(where: { $0.id == active.tab.id }) ?? 0
                        let dstIdx = peerTabs.firstIndex(where: { $0.id == targetTab.id }) ?? 0
                        lastSwapTimestamp = now
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                        withAnimation(.spring(response: 0.21, dampingFraction: 0.86)) {
                            vm.reorderTab(
                                sourceTabId: active.tab.id,
                                targetTabId: targetTab.id,
                                insertAfter: dstIdx > curIdx,
                                targetTier: targetTab.tier,
                                targetFolderId: .some(targetTab.folderId),
                                persistImmediately: false
                            )
                        }
                    }
                } else {
                    let after = ptInSlide.y >= rRect.midY
                    let nextHint = SidebarInsertionHint(tabId: targetTab.id, after: after)
                    if insertionHint != nextHint { insertionHint = nextHint }
                }
                return
            }
        }

        if insertionHint != nil { insertionHint = nil }
    }

    func finishDrag(pointerInSidebar: CGPoint, vm: ArkoBrowserViewModel) {
        guard let active = activeItem, !isSettlingToSlot else { return }
        let draggedId = active.tab.id

        // A. Drop onto Bottom Space Switcher Icon
        if let targetSpaceId = dropTargetSpaceId {
            clearImmediate(vm: vm)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                vm.moveTabToSpace(draggedId, targetSpaceId: targetSpaceId)
            }
            return
        }

        // B. Drop into Colored Folder
        if let folderId = dropTargetFolderId, let meta = folderHeaderFramesInSlide[folderId] {
            clearImmediate(vm: vm)
            withAnimation(.spring(response: 0.23, dampingFraction: 0.86)) {
                vm.reorderTab(
                    sourceTabId: draggedId,
                    targetTabId: nil,
                    insertAfter: true,
                    targetTier: meta.tier,
                    targetFolderId: .some(folderId),
                    persistImmediately: true
                )
            }
            return
        }

        // C. Cross-Zone Pin into Favorites Grid (from Pinned/Today tab)
        let curSpaceId = vm.activeSpace.id
        let favGrid = resolvedFavoritesGridFrame(for: curSpaceId).frame
        if favZoneDropHovered {
            let favs = vm.favoriteTabs(forSpace: vm.activeSpace)
            var nearestFavId: String? = nil
            var insertAfter = true
            if !favs.isEmpty {
                var bestDist = CGFloat.greatestFiniteMagnitude
                for idx in 0..<favs.count {
                    let sRect = favoriteSlotRect(at: idx, totalCount: favs.count, spaceId: curSpaceId)
                    let dx = pointerInSidebar.x - sRect.midX
                    let dy = pointerInSidebar.y - sRect.midY
                    let d = hypot(dx, dy)
                    if d < bestDist {
                        bestDist = d
                        nearestFavId = favs[idx].id
                        insertAfter = pointerInSidebar.x >= sRect.midX
                    }
                }
            }
            clearImmediate(vm: vm)
            withAnimation(.spring(response: 0.23, dampingFraction: 0.85)) {
                vm.reorderTab(
                    sourceTabId: draggedId,
                    targetTabId: nearestFavId,
                    insertAfter: insertAfter,
                    targetTier: .favorites,
                    targetFolderId: .some(nil),
                    persistImmediately: true
                )
            }
            return
        }

        // D. Cross-Zone Insertion onto Pinned / Today Tab Row
        if let hint = insertionHint, let targetTab = vm.tabs.first(where: { $0.id == hint.tabId }) {
            clearImmediate(vm: vm)
            withAnimation(.spring(response: 0.22, dampingFraction: 0.87)) {
                vm.reorderTab(
                    sourceTabId: draggedId,
                    targetTabId: targetTab.id,
                    insertAfter: hint.after,
                    targetTier: targetTab.tier,
                    targetFolderId: .some(targetTab.folderId),
                    persistImmediately: true
                )
            }
            return
        }

        // E. Dragged Favorite icon clearly out of Favorites Grid into empty Pinned / Today area
        if active.originTier == .favorites && favGrid.width > 20 && pointerInSidebar.y > favGrid.maxY + 24 {
            let ptInSlideY = pointerInSidebar.y - carouselStageFrame.minY
            let targetTier: ArcTabTier = (newTabRowFrameInSlide.height > 0 && ptInSlideY < newTabRowFrameInSlide.minY) ? .pinned : .today
            clearImmediate(vm: vm)
            withAnimation(.spring(response: 0.23, dampingFraction: 0.86)) {
                vm.reorderTab(
                    sourceTabId: draggedId,
                    targetTabId: nil,
                    insertAfter: true,
                    targetTier: targetTier,
                    targetFolderId: .some(nil),
                    persistImmediately: true
                )
            }
            return
        }

        // F. Silky Dia-Style Spring Settle Directly Into Resting Slot (Zero AppKit Snap-Back Ghost!)
        vm.commitPendingTabOrderIfNeeded()
        if active.isFavoriteTileStyle {
            let favs = vm.favoriteTabs(forSpace: vm.activeSpace)
            if let finalIdx = favs.firstIndex(where: { $0.id == draggedId }) {
                let destRect = favoriteSlotRect(at: finalIdx, totalCount: favs.count, spaceId: curSpaceId)
                if destRect.width > 10 {
                    animateSettleAndClear(to: destRect, durationNs: 145_000_000, vm: vm)
                    return
                }
            }
        } else if let rowSlideRect = tabRowFramesInSlide[draggedId] {
            let destRect = rowSlideRect.offsetBy(dx: carouselStageFrame.minX, dy: carouselStageFrame.minY)
            animateSettleAndClear(to: destRect, durationNs: 135_000_000, vm: vm)
            return
        }

        clearImmediate(vm: vm)
    }

    private func animateSettleAndClear(to destRect: CGRect, durationNs: UInt64, vm: ArkoBrowserViewModel) {
        insertionHint = nil
        dropTargetFolderId = nil
        dropTargetSpaceId = nil
        favZoneDropHovered = false
        withAnimation(.spring(response: 0.155, dampingFraction: 0.90)) {
            isSettlingToSlot = true
            floatingRect = destRect
        }
        settleCleanupTask?.cancel()
        settleCleanupTask = Task { @MainActor [weak self, weak vm] in
            try? await Task.sleep(nanoseconds: durationNs)
            guard let self, !Task.isCancelled else { return }
            self.activeItem = nil
            self.activeDragSpaceId = ""
            self.isSettlingToSlot = false
            vm?.draggingTabId = nil
        }
    }

    func clearImmediate(vm: ArkoBrowserViewModel?) {
        settleCleanupTask?.cancel()
        settleCleanupTask = nil
        activeItem = nil
        activeDragSpaceId = ""
        isSettlingToSlot = false
        insertionHint = nil
        dropTargetFolderId = nil
        dropTargetSpaceId = nil
        favZoneDropHovered = false
        vm?.draggingTabId = nil
    }
}

/// Isolated 120Hz Floating Drag Overlay — ONLY this lightweight view updates its `.position` per cursor pixel!
private struct SidebarFloatingDragOverlayView: View {
    let drag: SidebarDragController
    @Bindable var vm: ArkoBrowserViewModel

    var body: some View {
        if let active = drag.activeItem {
            let rect = drag.floatingRect
            let settling = drag.isSettlingToSlot
            let isDark = vm.effectiveIsDark

            Group {
                if active.isFavoriteTileStyle {
                    let cacheKey = ArkoFaviconCache.cacheKey(explicitFaviconURL: active.tab.faviconURL, pageURL: active.tab.url)
                    let tint = ArkoFaviconCache.shared.cachedBrandTint(forKey: cacheKey)
                    let brandColor: Color? = (tint?.isVibrant == true)
                        ? Color(.sRGB, red: tint!.r, green: tint!.g, blue: tint!.b, opacity: 1.0)
                        : nil
                    ZStack {
                        RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                            .fill(
                                isDark
                                    ? Color(white: 0.22).opacity(0.95)
                                    : Color.white.opacity(0.96)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                                    .strokeBorder(
                                        (brandColor ?? (isDark ? Color.white : Color.black)).opacity(isDark ? 0.36 : 0.16),
                                        lineWidth: 1.25
                                    )
                            )
                        TabLeadingGlyph(tab: active.tab, size: 16)
                    }
                    .frame(width: max(28, rect.width), height: max(28, rect.height))
                    .scaleEffect(settling ? 1.0 : 1.05)
                    .shadow(
                        color: .black.opacity(settling ? 0.10 : (isDark ? 0.40 : 0.16)),
                        radius: settling ? 2.5 : 10,
                        y: settling ? 1 : 4
                    )
                } else {
                    HStack(spacing: 9.5) {
                        TabLeadingGlyph(tab: active.tab, size: 15.5)
                        Text(active.tab.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: active.tab.url) : active.tab.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isDark ? Color.white.opacity(0.96) : Color(white: 0.08))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(width: max(120, rect.width), height: max(32, rect.height))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isDark ? Color(white: 0.20).opacity(0.94) : Color.white.opacity(0.96))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.08), lineWidth: 0.75)
                    )
                    .scaleEffect(settling ? 1.0 : 1.02)
                    .shadow(
                        color: .black.opacity(settling ? 0.08 : (isDark ? 0.34 : 0.12)),
                        radius: settling ? 2 : 9,
                        y: settling ? 1 : 3.5
                    )
                }
            }
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
        }
    }
}

/// Hardware-backed AppKit `NSView` stage hosting three pre-mounted `NSHostingView<SidebarSpaceSlideView>` slides
/// (`leadingHost`, `primaryHost`, `trailingHost`).
/// Pre-warms adjacent Spaces asynchronously during idle and translates `CALayer.transform` directly at 120Hz —
/// eliminating Frame-1 SwiftUI builds, `NSView.frame` notifications, and `shouldRasterize` offscreen allocation spikes!
@MainActor
final class SidebarCarouselCanvasNSView: NSView {
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }
    override var fittingSize: NSSize { .zero }

    let vm: ArkoBrowserViewModel
    let drag: SidebarDragController
    let folderActions: SidebarFolderActionBridge
    let hoverState: SidebarHoverStateBridge
    var renamingFolderId: String? = nil

    private var leadingHost: NSHostingView<SidebarSpaceSlideView>
    private var primaryHost: NSHostingView<SidebarSpaceSlideView>
    private var trailingHost: NSHostingView<SidebarSpaceSlideView>

    private var mountedLeadingSpace: ArcSpaceModel? = nil
    private var mountedLeadingIncludeFavs: Bool = false
    private var mountedPrimarySpace: ArcSpaceModel
    private var mountedPrimaryIncludeFavs: Bool
    private var mountedTrailingSpace: ArcSpaceModel? = nil
    private var mountedTrailingIncludeFavs: Bool = false

    private var lastLaidOutSize: NSSize = .zero
    private var neighborPrewarmWorkItem: DispatchWorkItem?

    init(
        vm: ArkoBrowserViewModel,
        drag: SidebarDragController,
        folderActions: SidebarFolderActionBridge,
        hoverState: SidebarHoverStateBridge,
        initialIncludeFavorites: Bool
    ) {
        self.vm = vm
        self.drag = drag
        self.folderActions = folderActions
        self.hoverState = hoverState
        let initSpace = vm.activeSpace
        self.mountedPrimarySpace = initSpace
        self.mountedPrimaryIncludeFavs = initialIncludeFavorites

        let makeSlide = { (sp: ArcSpaceModel) in
            makeChromelessHostingView(
                rootView: SidebarSpaceSlideView(
                    vm: vm,
                    space: sp,
                    includeFavorites: initialIncludeFavorites,
                    isInteractive: true,
                    renamingFolderId: nil,
                    drag: drag,
                    folderActions: folderActions,
                    hoverState: hoverState
                )
            )
        }
        self.leadingHost = makeSlide(initSpace)
        self.primaryHost = makeSlide(initSpace)
        self.trailingHost = makeSlide(initSpace)

        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true

        for host in [leadingHost, trailingHost, primaryHost] {
            host.wantsLayer = true
            addSubview(host)
        }
        leadingHost.isHidden = true
        trailingHost.isHidden = true
        vm.sidebarCarousel.register(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            vm.sidebarCarousel.register(self)
            scheduleNeighborPrewarm()
        } else {
            neighborPrewarmWorkItem?.cancel()
            neighborPrewarmWorkItem = nil
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Gate click/hover hit-testing during active horizontal swipe, and route exclusively to `primaryHost` at rest!
        // AppKit passes `point` in `superview`'s coordinate space (`PlatformViewHost`, unflipped), so convert from `superview` first.
        if Swift.abs(vm.sidebarCarousel.visualOffset) > 1.5 {
            return nil
        }
        let ptInSelf = convert(point, from: superview)
        guard bounds.contains(ptInSelf) else {
            return nil
        }
        return primaryHost.hitTest(ptInSelf)
    }

    private func ensureHostBoundsSize(_ size: NSSize) {
        guard size.width > 10 && size.height > 10 else { return }
        let targetRect = NSRect(origin: .zero, size: size)
        let isSwiping = Swift.abs(vm.sidebarCarousel.visualOffset) > 0.5 || vm.sidebarCarousel.isAnimating
        let inLiveResize = window?.inLiveResize == true
        if primaryHost.frame != targetRect {
            primaryHost.frame = targetRect
        }
        // During live window resize at rest, skip synchronous SwiftUI re-layout on the 2 hidden neighbor Space slides!
        if !inLiveResize || isSwiping {
            lastLaidOutSize = size
            for host in [leadingHost, trailingHost] where host.frame != targetRect {
                host.frame = targetRect
            }
        }
    }

    override func layout() {
        super.layout()
        let size = bounds.size
        guard size.width > 10 && size.height > 10 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ensureHostBoundsSize(size)
        applyLayerTranslations(offset: vm.sidebarCarousel.visualOffset, width: size.width)
        CATransaction.commit()
    }

    func syncIdleRootViewIfNeeded(
        activeSpace: ArcSpaceModel,
        includeFavorites: Bool,
        renamingFolderId: String?
    ) {
        let renameChanged = (self.renamingFolderId != renamingFolderId)
        self.renamingFolderId = renamingFolderId

        guard !vm.sidebarCarousel.isAnimating else { return }
        let changed = mountedPrimarySpace != activeSpace ||
            mountedPrimaryIncludeFavs != includeFavorites ||
            renameChanged
        if changed {
            mountedPrimarySpace = activeSpace
            mountedPrimaryIncludeFavs = includeFavorites
            primaryHost.rootView = SidebarSpaceSlideView(
                vm: vm,
                space: activeSpace,
                includeFavorites: includeFavorites,
                isInteractive: true,
                renamingFolderId: renamingFolderId,
                drag: drag,
                folderActions: folderActions,
                hoverState: hoverState
            )
            scheduleNeighborPrewarm()
        } else if mountedLeadingSpace == nil && vm.spaces.count > 1 && neighborPrewarmWorkItem == nil {
            scheduleNeighborPrewarm()
        }
    }

    private func cancelNeighborPrewarm() {
        neighborPrewarmWorkItem?.cancel()
        neighborPrewarmWorkItem = nil
    }

    /// Pre-mounts adjacent Spaces (`activeIndex - 1` and `activeIndex + 1`) asynchronously after calm idle
    /// (staggered across two runloop turns so launch & active interaction never pay a double-Space SwiftUI build!).
    private func scheduleNeighborPrewarm(delaySeconds: TimeInterval = 1.15) {
        cancelNeighborPrewarm()
        guard window != nil, !vm.sidebarCarousel.isAnimating else { return }

        let item = DispatchWorkItem { [weak self] in
            self?.mountNeighborSlides(staggerTrailing: true)
        }
        neighborPrewarmWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delaySeconds, execute: item)
    }

    /// Explicitly pre-mounts primary + adjacent Space slides during the Browser Import preloading animation
    /// so entering the browser enjoys instant 120Hz trackpad swipes with zero post-entry build work!
    func prewarmNeighborsImmediately() {
        cancelNeighborPrewarm()
        let cur = vm.activeSpace
        let includeFavs = !vm.shouldAnchorFavoritesAboveCarousel
        if mountedPrimarySpace != cur || mountedPrimaryIncludeFavs != includeFavs {
            mountedPrimarySpace = cur
            mountedPrimaryIncludeFavs = includeFavs
            primaryHost.rootView = SidebarSpaceSlideView(
                vm: vm,
                space: cur,
                includeFavorites: includeFavs,
                isInteractive: true,
                renamingFolderId: renamingFolderId,
                drag: drag,
                folderActions: folderActions,
                hoverState: hoverState
            )
            primaryHost.layoutSubtreeIfNeeded()
        }
        mountNeighborSlides(staggerTrailing: false)
    }

    private func mountNeighborSlides(staggerTrailing: Bool) {
        guard window != nil, !vm.sidebarCarousel.isAnimating else { return }
        let spaces = vm.spaces
        let cur = vm.activeSpace
        guard spaces.count > 1, let curIdx = spaces.firstIndex(where: { $0.id == cur.id }) else { return }
        let includeFavs = !vm.shouldAnchorFavoritesAboveCarousel
        let size = bounds.size
        if size.width > 10 && size.height > 10 {
            ensureHostBoundsSize(size)
        }

        let prevSp: ArcSpaceModel? = curIdx > 0 ? spaces[curIdx - 1] : nil
        if let prevSp {
            if mountedLeadingSpace != prevSp || mountedLeadingIncludeFavs != includeFavs {
                mountedLeadingSpace = prevSp
                mountedLeadingIncludeFavs = includeFavs
                leadingHost.rootView = SidebarSpaceSlideView(
                    vm: vm,
                    space: prevSp,
                    includeFavorites: includeFavs,
                    isInteractive: true,
                    renamingFolderId: nil,
                    drag: drag,
                    folderActions: folderActions,
                    hoverState: hoverState
                )
                leadingHost.layoutSubtreeIfNeeded()
            }
        } else {
            mountedLeadingSpace = nil
        }

        if staggerTrailing {
            DispatchQueue.main.async { [weak self] in
                self?.mountTrailingSpaceIfNeeded()
            }
        } else {
            mountTrailingSpaceIfNeeded()
        }
    }

    private func mountTrailingSpaceIfNeeded() {
        guard window != nil, !vm.sidebarCarousel.isAnimating else { return }
        let liveSpaces = vm.spaces
        let liveCur = vm.activeSpace
        guard liveSpaces.count > 1, let liveIdx = liveSpaces.firstIndex(where: { $0.id == liveCur.id }) else { return }
        let liveIncludeFavs = !vm.shouldAnchorFavoritesAboveCarousel
        let nextSp: ArcSpaceModel? = (liveIdx + 1 < liveSpaces.count) ? liveSpaces[liveIdx + 1] : nil
        if let nextSp {
            if mountedTrailingSpace != nextSp || mountedTrailingIncludeFavs != liveIncludeFavs {
                mountedTrailingSpace = nextSp
                mountedTrailingIncludeFavs = liveIncludeFavs
                trailingHost.rootView = SidebarSpaceSlideView(
                    vm: vm,
                    space: nextSp,
                    includeFavorites: liveIncludeFavs,
                    isInteractive: true,
                    renamingFolderId: nil,
                    drag: drag,
                    folderActions: folderActions,
                    hoverState: hoverState
                )
                trailingHost.layoutSubtreeIfNeeded()
            }
        } else {
            mountedTrailingSpace = nil
        }
    }

    func applySwipeFrame(
        offset: CGFloat,
        activeSpace: ArcSpaceModel,
        neighbor: ArcSpaceModel?,
        includeFavorites: Bool
    ) {
        let size = bounds.size
        guard size.width > 10 && size.height > 10 else { return }
        cancelNeighborPrewarm()
        ensureHostBoundsSize(size)

        if mountedPrimarySpace != activeSpace || mountedPrimaryIncludeFavs != includeFavorites {
            mountedPrimarySpace = activeSpace
            mountedPrimaryIncludeFavs = includeFavorites
            primaryHost.rootView = SidebarSpaceSlideView(
                vm: vm,
                space: activeSpace,
                includeFavorites: includeFavorites,
                isInteractive: true,
                renamingFolderId: nil,
                drag: drag,
                folderActions: folderActions,
                hoverState: hoverState
            )
            primaryHost.layoutSubtreeIfNeeded()
        }

        if let neighbor, neighbor.id != activeSpace.id {
            if offset < 0 {
                if mountedTrailingSpace != neighbor || mountedTrailingIncludeFavs != includeFavorites {
                    mountedTrailingSpace = neighbor
                    mountedTrailingIncludeFavs = includeFavorites
                    trailingHost.rootView = SidebarSpaceSlideView(
                        vm: vm,
                        space: neighbor,
                        includeFavorites: includeFavorites,
                        isInteractive: true,
                        renamingFolderId: nil,
                        drag: drag,
                        folderActions: folderActions,
                        hoverState: hoverState
                    )
                    trailingHost.layoutSubtreeIfNeeded()
                }
                trailingHost.isHidden = false
                leadingHost.isHidden = true
            } else {
                if mountedLeadingSpace != neighbor || mountedLeadingIncludeFavs != includeFavorites {
                    mountedLeadingSpace = neighbor
                    mountedLeadingIncludeFavs = includeFavorites
                    leadingHost.rootView = SidebarSpaceSlideView(
                        vm: vm,
                        space: neighbor,
                        includeFavorites: includeFavorites,
                        isInteractive: true,
                        renamingFolderId: nil,
                        drag: drag,
                        folderActions: folderActions,
                        hoverState: hoverState
                    )
                    leadingHost.layoutSubtreeIfNeeded()
                }
                leadingHost.isHidden = false
                trailingHost.isHidden = true
            }
        } else {
            leadingHost.isHidden = true
            trailingHost.isHidden = true
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyLayerTranslations(offset: offset, width: size.width)
        CATransaction.commit()
    }

    func swapHostsForCommit(
        newActiveSpace: ArcSpaceModel,
        outgoingSpace: ArcSpaceModel,
        preCommitOffset: CGFloat,
        step: Int,
        includeFavorites: Bool
    ) -> CGFloat {
        cancelNeighborPrewarm()
        let w = max(160.0, bounds.width)
        let h = bounds.height
        let stride = w + 8.0
        let handoffOffset = (step > 0 ? stride : -stride) + preCommitOffset

        if step > 0, mountedTrailingSpace?.id == newActiveSpace.id {
            let recycled = leadingHost
            leadingHost = primaryHost
            mountedLeadingSpace = outgoingSpace
            mountedLeadingIncludeFavs = mountedPrimaryIncludeFavs

            primaryHost = trailingHost
            mountedPrimarySpace = newActiveSpace
            mountedPrimaryIncludeFavs = mountedTrailingIncludeFavs

            trailingHost = recycled
            primaryHost.isHidden = false
            leadingHost.isHidden = false
            trailingHost.isHidden = true
        } else if step < 0, mountedLeadingSpace?.id == newActiveSpace.id {
            let recycled = trailingHost
            trailingHost = primaryHost
            mountedTrailingSpace = outgoingSpace
            mountedTrailingIncludeFavs = mountedPrimaryIncludeFavs

            primaryHost = leadingHost
            mountedPrimarySpace = newActiveSpace
            mountedPrimaryIncludeFavs = mountedLeadingIncludeFavs

            leadingHost = recycled
            primaryHost.isHidden = false
            trailingHost.isHidden = false
            leadingHost.isHidden = true
        } else {
            mountedPrimarySpace = newActiveSpace
            mountedPrimaryIncludeFavs = includeFavorites
            primaryHost.rootView = SidebarSpaceSlideView(
                vm: vm,
                space: newActiveSpace,
                includeFavorites: includeFavorites,
                isInteractive: true,
                renamingFolderId: nil,
                drag: drag,
                folderActions: folderActions,
                hoverState: hoverState
            )
            primaryHost.isHidden = false
            if handoffOffset >= 0 {
                mountedLeadingSpace = outgoingSpace
                mountedLeadingIncludeFavs = includeFavorites
                leadingHost.rootView = SidebarSpaceSlideView(
                    vm: vm,
                    space: outgoingSpace,
                    includeFavorites: includeFavorites,
                    isInteractive: true,
                    renamingFolderId: nil,
                    drag: drag,
                    folderActions: folderActions,
                    hoverState: hoverState
                )
                leadingHost.isHidden = false
                trailingHost.isHidden = true
            } else {
                mountedTrailingSpace = outgoingSpace
                mountedTrailingIncludeFavs = includeFavorites
                trailingHost.rootView = SidebarSpaceSlideView(
                    vm: vm,
                    space: outgoingSpace,
                    includeFavorites: includeFavorites,
                    isInteractive: true,
                    renamingFolderId: nil,
                    drag: drag,
                    folderActions: folderActions,
                    hoverState: hoverState
                )
                trailingHost.isHidden = false
                leadingHost.isHidden = true
            }
        }

        if h > 10 {
            ensureHostBoundsSize(bounds.size)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyLayerTranslations(offset: handoffOffset, width: bounds.width)
            CATransaction.commit()
        }
        return handoffOffset
    }

    func applySettleOffset(_ offset: CGFloat) {
        let w = bounds.width
        let h = bounds.height
        guard w > 10 && h > 10 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyLayerTranslations(offset: offset, width: w)
        CATransaction.commit()
    }

    private func applyLayerTranslations(offset: CGFloat, width w: CGFloat) {
        let stride = max(160.0, w) + 8.0
        primaryHost.layer?.transform = Swift.abs(offset) < 0.05
            ? CATransform3DIdentity
            : CATransform3DMakeTranslation(offset, 0, 0)

        if !trailingHost.isHidden {
            let tx = stride + offset
            trailingHost.layer?.transform = CATransform3DMakeTranslation(tx, 0, 0)
        }
        if !leadingHost.isHidden {
            let lx = -stride + offset
            leadingHost.layer?.transform = CATransform3DMakeTranslation(lx, 0, 0)
        }
    }

    func resetToIdle(activeSpace: ArcSpaceModel) {
        let expectedIncludeFavs = !vm.shouldAnchorFavoritesAboveCarousel
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leadingHost.isHidden = true
        trailingHost.isHidden = true
        primaryHost.isHidden = false
        primaryHost.layer?.transform = CATransform3DIdentity
        leadingHost.layer?.transform = CATransform3DIdentity
        trailingHost.layer?.transform = CATransform3DIdentity
        CATransaction.commit()

        if mountedPrimarySpace != activeSpace || mountedPrimaryIncludeFavs != expectedIncludeFavs {
            mountedPrimarySpace = activeSpace
            mountedPrimaryIncludeFavs = expectedIncludeFavs
            primaryHost.rootView = SidebarSpaceSlideView(
                vm: vm,
                space: activeSpace,
                includeFavorites: expectedIncludeFavs,
                isInteractive: true,
                renamingFolderId: renamingFolderId,
                drag: drag,
                folderActions: folderActions,
                hoverState: hoverState
            )
        }
        scheduleNeighborPrewarm()
    }
}

private struct SidebarCarouselStageView: NSViewRepresentable {
    let vm: ArkoBrowserViewModel
    let activeSpace: ArcSpaceModel
    let includeFavorites: Bool
    let renamingFolderId: String?
    let drag: SidebarDragController
    let folderActions: SidebarFolderActionBridge
    let hoverState: SidebarHoverStateBridge

    func makeNSView(context: Context) -> SidebarCarouselCanvasNSView {
        SidebarCarouselCanvasNSView(
            vm: vm,
            drag: drag,
            folderActions: folderActions,
            hoverState: hoverState,
            initialIncludeFavorites: includeFavorites
        )
    }

    func updateNSView(_ nsView: SidebarCarouselCanvasNSView, context: Context) {
        nsView.syncIdleRootViewIfNeeded(
            activeSpace: activeSpace,
            includeFavorites: includeFavorites,
            renamingFolderId: renamingFolderId
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SidebarCarouselCanvasNSView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width ?? CGFloat(vm.preferences.sidebarWidth),
            height: proposal.height ?? 320
        )
    }
}

struct ArcVerticalSidebarView: View {
    @Bindable var vm: ArkoBrowserViewModel
    var isFloatingPeek: Bool = false

    @State private var dragController = SidebarDragController()
    @State private var folderActions = SidebarFolderActionBridge()
    @State private var hoverState = SidebarHoverStateBridge()

    @State private var hoveredDotSpaceId: String?
    @State private var headerHovered: Bool = false
    @State private var compactBarHovered: Bool = false
    @State private var copiedSidebarURL: Bool = false

    // Inline Space rename (`Double-Click` on Space header pill)
    @State private var isRenamingSpaceInline: Bool = false
    @State private var inlineSpaceNameDraft: String = ""
    @FocusState private var inlineSpaceFieldFocused: Bool

    // Space switcher / Profile switcher / Footer utility popovers
    @State private var showSpacePopover: Bool = false
    @State private var spacePopoverMode: String = "menu"
    @State private var spacePopoverTargetId: String? = nil
    @State private var showProfilePopover: Bool = false
    @State private var showFooterUtilityPopover: Bool = false

    // Inline Omnibox editing inside compact sidebar address capsule (`⇧⌘B`)
    @State private var inlineOmniboxFocused: Bool = false
    @FocusState private var compactFieldFocused: Bool

    private var isDark: Bool { vm.effectiveIsDark }
    private var theme: ArcSpaceThemeTokens { vm.currentSpaceTheme }
    private var accent: Color { Color(arkoHex: vm.effectiveSpaceHex) }

    /// Space previewed in the top header during an active horizontal swipe past midpoint (discrete flip!)
    private var headerPreviewSpace: ArcSpaceModel {
        if let previewId = vm.spaceSwipeHeaderPreviewSpaceId,
           let sp = vm.spaces.first(where: { $0.id == previewId }) {
            return sp
        }
        return vm.activeSpace
    }

    private var shouldAnchorFavoritesAcrossSwipe: Bool {
        vm.shouldAnchorFavoritesAboveCarousel
    }

    private var activeDownloadCount: Int {
        vm.downloads.filter { !$0.isFinished }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            topSpaceHeaderRow

            if vm.preferences.compactTopBar {
                compactSidebarAddressCapsule
            }

            if shouldAnchorFavoritesAcrossSwipe {
                SidebarFavoritesGridSectionView(
                    vm: vm,
                    space: vm.activeSpace,
                    isInteractive: true,
                    drag: dragController
                )
            }

            SidebarCarouselStageView(
                vm: vm,
                activeSpace: vm.activeSpace,
                includeFavorites: !shouldAnchorFavoritesAcrossSwipe,
                renamingFolderId: vm.sidebarRenamingFolderId,
                drag: dragController,
                folderActions: folderActions,
                hoverState: hoverState
            )
            .background(
                GeometryReader { geo in
                    let stageRect = geo.frame(in: .named("arkoSidebarSpace"))
                    Color.clear
                        .onAppear { dragController.carouselStageFrame = stageRect }
                        .onChange(of: stageRect) { _, next in dragController.carouselStageFrame = next }
                }
            )

            bottomCalmDockRow
        }
        .coordinateSpace(name: "arkoSidebarSpace")
        .overlay(alignment: .topLeading) {
            SidebarFloatingDragOverlayView(drag: dragController, vm: vm)
        }
        .ignoresSafeArea()
        .onAppear {
            wireFolderActionBridge()
        }
        .onHover { inside in
            if hoverState.isHovered != inside {
                hoverState.isHovered = inside
            }
        }
        .onChange(of: vm.draggingTabId) { _, next in
            if next == nil && !dragController.isSettlingToSlot {
                dragController.clearImmediate(vm: nil)
            }
        }
        .background {
            if isFloatingPeek {
                ZStack(alignment: .topLeading) {
                    LinearGradient(
                        stops: [
                            .init(color: Color(arkoRGBA: theme.sidebarTopMix), location: 0.0),
                            .init(color: Color(arkoRGBA: theme.sidebarMidMix), location: 0.54),
                            .init(color: Color(arkoRGBA: theme.sidebarBotMix), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [Color(arkoRGBA: theme.sidebarRadialAura), .clear],
                        center: UnitPoint(x: 0.16, y: 0.0),
                        startRadius: 8,
                        endRadius: 240
                    )
                }
            } else {
                // Docked sidebar floats directly on unified window vibrancy + Space atmosphere
                Color.clear
            }
        }
        .overlay {
            if isFloatingPeek {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(arkoRGBA: theme.sidebarBorder), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private func wireFolderActionBridge() {
        folderActions.onBeginInlineRename = { folder in
            vm.sidebarRenamingFolderId = folder.id
        }
        folderActions.onCommitInlineRename = { folder, draft in
            let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            vm.sidebarRenamingFolderId = nil
            guard !trimmed.isEmpty, trimmed != folder.title else { return }
            vm.updateFolder(id: folder.id, title: trimmed, color: folder.groupColor, parentId: folder.parentId)
        }
        folderActions.onCancelInlineRename = {
            vm.sidebarRenamingFolderId = nil
        }
    }

    // MARK: Row 1 — Dia Minimalist Top-Left Space Header Beside macOS Traffic Lights (`h: 42pt`)

    @ViewBuilder
    private var topSpaceHeaderRow: some View {
        let previewSp = headerPreviewSpace
        let activeProf = vm.profile(for: previewSp)

        HStack(spacing: 4) {
            if isRenamingSpaceInline {
                TextField(vm.isZh ? "空间名称" : "Space name", text: $inlineSpaceNameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 9)
                    .frame(height: 25)
                    .background(
                        Capsule()
                            .fill(isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.96))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.18), lineWidth: 1)
                    )
                    .focused($inlineSpaceFieldFocused)
                    .onSubmit {
                        commitInlineSpaceRename()
                    }
                    .onExitCommand {
                        isRenamingSpaceInline = false
                    }
            } else {
                // Dia Pure Typographic Space Title (No Emoji Clutter, Never Truncates Prematurely!)
                Button {
                    spacePopoverMode = "menu"
                    spacePopoverTargetId = vm.activeSpace.id
                    showSpacePopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        if previewSp.incognito {
                            Image(systemName: "eyeglasses")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text(previewSp.name)
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(-0.15)
                            .foregroundStyle(isDark ? Color.white.opacity(0.93) : Color(white: 0.12))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if headerHovered || showSpacePopover {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.secondary.opacity(0.72))
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 25)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(
                                showSpacePopover
                                    ? (isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.07))
                                    : (headerHovered ? (isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.045)) : Color.clear)
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.97))
                .animation(.easeOut(duration: 0.14), value: previewSp.id)
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        inlineSpaceNameDraft = vm.activeSpace.name
                        isRenamingSpaceInline = true
                        DispatchQueue.main.async {
                            inlineSpaceFieldFocused = true
                        }
                    }
                )
                .help(vm.isZh
                    ? "\(previewSp.name) — 点击切换空间或档案 · 双击重命名 · 双指横滑切换空间"
                    : "\(previewSp.name) — Click to switch Space or Profile · Double-click to rename · Swipe to switch Space")
                .contextMenu {
                    Button {
                        spacePopoverMode = "edit"
                        spacePopoverTargetId = vm.activeSpace.id
                        showSpacePopover = true
                    } label: {
                        Label(vm.isZh ? "编辑空间图标与主题色…" : "Customize Space…", systemImage: "paintbrush")
                    }
                    Button {
                        inlineSpaceNameDraft = vm.activeSpace.name
                        isRenamingSpaceInline = true
                        DispatchQueue.main.async { inlineSpaceFieldFocused = true }
                    } label: {
                        Label(vm.isZh ? "重命名空间" : "Rename Space", systemImage: "pencil")
                    }
                    Button {
                        spacePopoverMode = "create"
                        spacePopoverTargetId = vm.activeSpace.id
                        showSpacePopover = true
                    } label: {
                        Label(vm.isZh ? "新建独立空间…" : "New Space…", systemImage: "plus.circle")
                    }
                    if vm.profiles.count > 1 {
                        Divider()
                        Menu(vm.isZh ? "快速切换会话档案 (Profile)" : "Switch Profile") {
                            ForEach(vm.profiles) { prof in
                                Button {
                                    vm.switchProfile(to: prof.id)
                                } label: {
                                    HStack {
                                        Text("\(prof.iconEmoji) \(prof.name)")
                                        if prof.id == activeProf.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    Button {
                        vm.createFolderAndBeginRename(parentId: nil, zone: "pinned")
                    } label: {
                        Label(vm.isZh ? "新建文件夹" : "New Folder", systemImage: "folder.badge.plus")
                    }
                    Divider()
                    ArkoSidebarBatchActionsMenuSection(vm: vm)
                }
                .popover(isPresented: $showSpacePopover, arrowEdge: .bottom) {
                    ArkoSpaceEditorPopoverView(
                        vm: vm,
                        initialMode: spacePopoverMode,
                        initialSpaceId: spacePopoverTargetId ?? vm.activeSpace.id,
                        onClose: { showSpacePopover = false }
                    )
                }
            }

            Spacer(minLength: 2)

            if isFloatingPeek {
                ArkoHoverIconButton(
                    systemName: "sidebar.left",
                    size: 12.5,
                    boxSize: 24,
                    cornerRadius: 6,
                    isDark: isDark,
                    helpText: vm.isZh ? "固定展开侧边栏 (⌘S)" : "Pin Sidebar Open (⌘S)"
                ) {
                    vm.toggleSidebarCollapsed()
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, isFloatingPeek ? 12 : 76)
        .padding(.trailing, 9)
        .frame(height: 42)
        .background {
            if !isFloatingPeek {
                ArkoWindowDragArea()
            }
        }
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                headerHovered = inside
            }
        }
    }

    private func commitInlineSpaceRename() {
        let trimmed = inlineSpaceNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isRenamingSpaceInline = false
        guard !trimmed.isEmpty, trimmed != vm.activeSpace.name else { return }
        vm.updateSpace(
            id: vm.activeSpace.id,
            name: trimmed,
            emoji: vm.activeSpace.iconEmoji,
            themeHex: vm.activeSpace.themeHex
        )
    }

    // Arc-style frosted glass Sidebar URL Pill (shown when top bar is hidden via `⇧⌘B`)
    @ViewBuilder
    private var compactSidebarAddressCapsule: some View {
        let isWeb = vm.activeTab.map { !ArkoBrowserViewModel.isInternalURL($0.url) } ?? false
        let isEditingInPlace = vm.commandBarOpen && !vm.commandBarCreatesNewTab
        let probeSignature = "\(vm.preferences.layoutMode.rawValue)-\(vm.preferences.compactTopBar)-\(vm.preferences.sidebarCollapsed)-\(Int(vm.preferences.sidebarWidth))"

        HStack(spacing: 4) {
            Button {
                vm.openCommandBar(forNewTab: false)
            } label: {
                HStack(spacing: 6.5) {
                    Image(systemName: vm.activeTab?.url.hasPrefix("https://") == true ? "lock.fill" : "magnifyingglass")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.8))
                    SoftFadeTitleText(
                        text: sidebarAddressLabel,
                        font: .system(size: 12.5, weight: .medium),
                        color: .primary.opacity(0.88),
                        fadeWidth: 14
                    )
                    .equatable()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isWeb && compactBarHovered {
                Button {
                    if let u = vm.activeTab?.url {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(u, forType: .string)
                        copiedSidebarURL = true
                        vm.showToast(vm.isZh ? "🔗 已复制当前网址" : "🔗 Copied URL")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            copiedSidebarURL = false
                        }
                    }
                } label: {
                    Image(systemName: copiedSidebarURL ? "checkmark" : "link")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(copiedSidebarURL ? .green : .secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(vm.isZh ? "复制网址 (⇧⌘C)" : "Copy URL (⇧⌘C)")
            } else {
                Text("⌘L")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.5))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .opacity(isEditingInPlace ? 0.0 : 1.0)
        .allowsHitTesting(!isEditingInPlace)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isEditingInPlace
                        ? Color.clear
                        : (isDark ? Color.white.opacity(compactBarHovered ? 0.115 : 0.08) : Color.white.opacity(compactBarHovered ? 0.82 : 0.65))
                )
        )
        .background(
            OmniboxAnchorProbeView(
                isActiveAnchor: !isFloatingPeek && vm.preferences.layoutMode == .vertical && vm.preferences.compactTopBar && !vm.preferences.sidebarCollapsed,
                layoutSignature: probeSignature
            ) { rect in
                vm.omniboxAnchorRect = rect
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isEditingInPlace
                        ? Color.clear
                        : (isDark ? Color.white.opacity(compactBarHovered ? 0.16 : 0.09) : Color.black.opacity(compactBarHovered ? 0.10 : 0.05)),
                    lineWidth: 0.75
                )
        )
        .onHover { compactBarHovered = $0 }
        .padding(.horizontal, 9)
        .padding(.bottom, 6)
    }

    // MARK: Row 4 — Dia Minimalist Bottom Dock (`[Library / Downloads]` · `[Space Pagination Dots]` · `[⋯]`)

    @ViewBuilder
    private var bottomCalmDockRow: some View {
        ZStack(alignment: .top) {
            // Hovered Space Floating Pill (`● Personal  ⌃1`)
            if let hovId = hoveredDotSpaceId,
               let idx = vm.spaces.firstIndex(where: { $0.id == hovId }) {
                let sp = vm.spaces[idx]
                let prof = vm.profile(for: sp)
                HStack(spacing: 5.5) {
                    Circle()
                        .fill(Color(arkoHex: sp.themeHex))
                        .frame(width: 7, height: 7)
                        .overlay(
                            Circle()
                                .strokeBorder(isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.14), lineWidth: 0.75)
                        )
                    Text(sp.name)
                        .font(.system(size: 11, weight: .medium))
                    if vm.profiles.count > 1 && prof.name.lowercased() != sp.name.lowercased() {
                        Text("· \(prof.name)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    if idx < 9 {
                        Text("⌃\(idx + 1)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary.opacity(0.75))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.10), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.20), radius: 10, y: 3)
                .offset(y: -28)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            HStack(spacing: 4) {
                // Left: Calm Archive / Library + Active Downloads
                Button {
                    if activeDownloadCount > 0 {
                        vm.downloadsPopoverOpen.toggle()
                    } else {
                        vm.libraryOpen = true
                        vm.onLayoutChangeRequested?(false, false)
                    }
                } label: {
                    Image(systemName: activeDownloadCount > 0 ? "arrow.down.circle.fill" : "archivebox")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(activeDownloadCount > 0 ? accent : .primary.opacity(0.52))
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(vm.downloadsPopoverOpen ? Color.primary.opacity(0.08) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(ArcPressableButtonStyle())
                .help(activeDownloadCount > 0
                    ? (vm.isZh ? "查看正在进行的下载" : "Downloads in progress")
                    : (vm.isZh ? "归档、历史记录与收藏夹 (⌘Y)" : "Archive, History & Bookmarks (⌘Y)"))
                .popover(isPresented: $vm.downloadsPopoverOpen) {
                    DownloadsListPopover(vm: vm)
                }

                Spacer(minLength: 2)

                // Center: Dia-Authentic Minimalist Space Pagination Dots (Supports Drag-Tab-to-Space!)
                HStack(spacing: 2) {
                    ForEach(vm.spaces) { sp in
                        let isSelected = sp.id == headerPreviewSpace.id
                        let isDotHovered = hoveredDotSpaceId == sp.id
                        let isDropTarget = dragController.dropTargetSpaceId == sp.id
                        let spColor = Color(arkoHex: sp.themeHex)

                        Button {
                            hoveredDotSpaceId = nil
                            if sp.id == vm.activeSpace.id {
                                spacePopoverMode = "menu"
                                spacePopoverTargetId = sp.id
                                showSpacePopover = true
                            } else {
                                vm.switchSpace(to: sp.id)
                            }
                        } label: {
                            ZStack {
                                if isDropTarget {
                                    Circle()
                                        .strokeBorder(spColor.opacity(0.48), lineWidth: 1.5)
                                        .frame(width: 12, height: 12)
                                }
                                Circle()
                                    .fill(
                                        isDropTarget
                                            ? spColor
                                            : (isSelected
                                                ? (isDark ? Color.white : Color(white: 0.12))
                                                : (isDark
                                                    ? Color.white.opacity(isDotHovered ? 0.62 : 0.26)
                                                    : Color.black.opacity(isDotHovered ? 0.55 : 0.22)))
                                    )
                                    .frame(
                                        width: isDropTarget ? 7.5 : (isSelected ? 6.0 : 5.5),
                                        height: isDropTarget ? 7.5 : (isSelected ? 6.0 : 5.5)
                                    )
                                    .scaleEffect(isDotHovered && !isSelected && !isDropTarget ? 1.12 : 1.0)
                                    .shadow(
                                        color: isSelected && isDark ? Color.white.opacity(0.22) : .clear,
                                        radius: 2.5
                                    )
                            }
                            .frame(width: 14, height: 22)
                            .contentShape(Rectangle())
                            .animation(.easeOut(duration: 0.16), value: isSelected)
                            .animation(.easeOut(duration: 0.14), value: isDotHovered)
                            .animation(.spring(response: 0.18, dampingFraction: 0.78), value: isDropTarget)
                        }
                        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.90))
                        .background(
                            GeometryReader { geo in
                                let rect = geo.frame(in: .named("arkoSidebarSpace"))
                                Color.clear
                                    .onAppear { dragController.spaceDockFrames[sp.id] = rect }
                                    .onChange(of: rect) { _, next in dragController.spaceDockFrames[sp.id] = next }
                                    .onDisappear { dragController.spaceDockFrames.removeValue(forKey: sp.id) }
                            }
                        )
                        .onHover { inside in
                            withAnimation(.easeOut(duration: 0.12)) {
                                hoveredDotSpaceId = inside ? sp.id : (hoveredDotSpaceId == sp.id ? nil : hoveredDotSpaceId)
                            }
                        }
                        .onDrop(of: [.text, .url], isTargeted: nil) { providers in
                            guard sp.id != vm.activeSpace.id else { return false }
                            if let draggedId = vm.draggingTabId {
                                vm.draggingTabId = nil
                                vm.moveTabToSpace(draggedId, targetSpaceId: sp.id)
                                return true
                            }
                            return false
                        }
                        .contextMenu {
                            Button {
                                spacePopoverMode = "edit"
                                spacePopoverTargetId = sp.id
                                showSpacePopover = true
                            } label: {
                                Label(vm.isZh ? "编辑「\(sp.name)」外观…" : "Edit \"\(sp.name)\"…", systemImage: "paintbrush")
                            }
                            Button {
                                spacePopoverMode = "create"
                                spacePopoverTargetId = vm.activeSpace.id
                                showSpacePopover = true
                            } label: {
                                Label(vm.isZh ? "新建独立空间…" : "New Space…", systemImage: "plus.circle")
                            }
                            if vm.spaces.count > 1 {
                                Divider()
                                Button(role: .destructive) {
                                    vm.deleteSpaceAndSwitch(id: sp.id)
                                } label: {
                                    Label(vm.isZh ? "删除空间" : "Delete Space", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .onHover { inside in
                    if !inside {
                        withAnimation(.easeOut(duration: 0.12)) {
                            hoveredDotSpaceId = nil
                        }
                    }
                }

                Spacer(minLength: 2)

                // Right: Calm Utility, Profile & Layout Menu
                Button {
                    showFooterUtilityPopover.toggle()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(showFooterUtilityPopover ? 0.92 : 0.52))
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(showFooterUtilityPopover ? Color.primary.opacity(0.08) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(ArcPressableButtonStyle())
                .help(vm.isZh ? "工作区、档案与设置菜单" : "Workspace, Profiles & Settings")
                .popover(isPresented: $showFooterUtilityPopover, arrowEdge: .top) {
                    sidebarFooterMenuContent
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 38)
        }
    }

    @ViewBuilder
    private var sidebarFooterMenuContent: some View {
        let curProf = vm.profile(for: vm.activeSpace)
        VStack(alignment: .leading, spacing: 3) {
            if vm.profiles.count > 1 {
                Text(vm.isZh ? "会话档案 (Profiles · ⌥+横滑)" : "Profiles (⌥+Swipe)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.top, 3)

                ForEach(vm.profiles) { prof in
                    footerMenuButton(
                        icon: prof.id == curProf.id ? "checkmark.circle.fill" : "person.crop.circle",
                        title: "\(prof.iconEmoji) \(prof.name)",
                        shortcut: prof.id == curProf.id ? (vm.isZh ? "当前" : "Active") : nil
                    ) {
                        showFooterUtilityPopover = false
                        vm.switchProfile(to: prof.id)
                    }
                }
                Divider().padding(.vertical, 3)
            }

            footerMenuButton(
                icon: "books.vertical",
                title: vm.isZh ? "归档、历史与书签资料库" : "Library, History & Archive",
                shortcut: "⌘Y"
            ) {
                showFooterUtilityPopover = false
                vm.libraryOpen = true
                vm.onLayoutChangeRequested?(false, false)
            }

            footerMenuButton(
                icon: "arrow.down.circle",
                title: vm.isZh ? "下载管理" : "Downloads",
                shortcut: vm.downloads.isEmpty ? nil : "\(vm.downloads.count)"
            ) {
                showFooterUtilityPopover = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    vm.downloadsPopoverOpen = true
                }
            }

            footerMenuButton(
                icon: "link.badge.plus",
                title: vm.isZh ? "已连接工作流工具" : "Connected Tools",
                shortcut: "⇧⌘K"
            ) {
                showFooterUtilityPopover = false
                vm.connectToolsOpen = true
                vm.onLayoutChangeRequested?(false, false)
            }

            Divider().padding(.vertical, 3)

            footerMenuButton(
                icon: "plus",
                title: vm.isZh ? "新建独立空间…" : "New Space…",
                shortcut: nil
            ) {
                showFooterUtilityPopover = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    spacePopoverMode = "create"
                    spacePopoverTargetId = vm.activeSpace.id
                    showSpacePopover = true
                }
            }

            footerMenuButton(
                icon: "slider.horizontal.3",
                title: vm.isZh ? "当前空间与档案设置…" : "Customize Space & Profile…",
                shortcut: nil
            ) {
                showFooterUtilityPopover = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    spacePopoverMode = "edit"
                    spacePopoverTargetId = vm.activeSpace.id
                    showSpacePopover = true
                }
            }

            if !isFloatingPeek {
                footerMenuButton(
                    icon: "sidebar.left",
                    title: vm.isZh ? "收起左侧标签栏" : "Hide Sidebar",
                    shortcut: "⌘S"
                ) {
                    showFooterUtilityPopover = false
                    vm.toggleSidebarCollapsed()
                }
            }

            footerMenuButton(
                icon: "menubar.rectangle",
                title: vm.isZh ? "切换 Chrome 经典水平顶栏" : "Chrome Horizontal Tabs",
                shortcut: "⇧⌘L"
            ) {
                showFooterUtilityPopover = false
                vm.setLayoutMode(.horizontal)
            }

            Divider().padding(.vertical, 3)

            footerMenuButton(
                icon: "gearshape",
                title: vm.isZh ? "浏览器设置" : "Settings",
                shortcut: "⌘,"
            ) {
                showFooterUtilityPopover = false
                vm.settingsSelectedTab = "general"
                vm.settingsOpen = true
                vm.onLayoutChangeRequested?(false, false)
            }
        }
        .padding(8)
        .frame(width: 238)
    }

    @ViewBuilder
    private func footerMenuButton(
        icon: String,
        title: String,
        shortcut: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.65))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sidebarAddressLabel: String {
        guard let tab = vm.activeTab else {
            return vm.isZh ? "搜索或输入网址…" : "Search or enter URL…"
        }
        if tab.url == "arko://newtab" {
            return vm.isZh ? "搜索或向 Arko 提问…" : "Search or ask anything…"
        }
        return ArkoBrowserViewModel.displayDomain(for: tab.url)
    }
}

// MARK: - 1a. Extracted Zero-Churn Favorites Grid, Slide Body, Folder Tree & Tab Row Views

private struct SidebarFavoritesGridSectionView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let space: ArcSpaceModel
    let isInteractive: Bool
    let drag: SidebarDragController
    var inSlideSpace: Bool = false

    private var isDark: Bool { vm.effectiveIsDark }
    private var theme: ArcSpaceThemeTokens { vm.spaceTheme(forHex: space.themeHex, isDark: isDark) }
    private var accent: Color { Color(arkoHex: space.themeHex) }

    var body: some View {
        let favs = vm.favoriteTabs(forSpace: space)
        let isDraggingInThisSpace = isInteractive && vm.draggingTabId != nil && drag.activeDragSpaceId == space.id

        if !favs.isEmpty || isDraggingInThisSpace {
            let sidebarW = vm.preferences.sidebarWidth
            let maxCols = sidebarW >= 340 && favs.count >= 5 ? 5 : (sidebarW < 216 ? 3 : 4)
            let count = max(1, favs.count)
            let colCount = count <= 3 ? count : min(maxCols, count)
            let tileHeight: CGFloat = colCount <= 2 ? 42 : 40
            let dropHovered = isDraggingInThisSpace && drag.favZoneDropHovered

            Group {
                if favs.isEmpty {
                    emptyDropPlaceholder(colCount: colCount, tileHeight: tileHeight, dropHovered: dropHovered)
                } else {
                    populatedGrid(favs: favs, colCount: colCount, tileHeight: tileHeight, dropHovered: dropHovered)
                }
            }
            .padding(.horizontal, 9.5)
            .padding(.top, 2)
            .padding(.bottom, 10)
            .background {
                if isInteractive {
                    Color.clear
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button {
                                vm.openCommandBar(forNewTab: true)
                            } label: {
                                Label(vm.isZh ? "新建标签页" : "New Tab", systemImage: "plus")
                            }

                            Button {
                                vm.createFolderAndBeginRename(parentId: nil, zone: "pinned")
                            } label: {
                                Label(vm.isZh ? "新建文件夹" : "New Folder", systemImage: "folder.badge.plus")
                            }

                            Divider()

                            ArkoSidebarBatchActionsMenuSection(vm: vm)
                        }
                }
            }
        }
    }

    @ViewBuilder
    private func emptyDropPlaceholder(colCount: Int, tileHeight: CGFloat, dropHovered: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "pin.fill")
                .font(.system(size: 10.5, weight: .semibold))
            Text(vm.isZh ? "拖放到此处固定为顶部常驻图标" : "Drop here to pin to Favorites")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(dropHovered ? accent : .secondary)
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(
            RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                .fill(dropHovered ? accent.opacity(0.10) : (isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.025)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                .strokeBorder(
                    dropHovered ? accent.opacity(0.55) : Color.primary.opacity(0.16),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
        )
        .background {
            if isInteractive {
                gridGeometryProbe(colCount: colCount, tileHeight: tileHeight)
            }
        }
        .onDrop(of: [.text, .url], isTargeted: nil) { providers in
            ArkoSidebarDropPayloadHelper.consumeProviders(
                providers,
                vm: vm,
                targetTabId: nil,
                insertAfter: true,
                targetTier: .favorites,
                folderId: nil
            )
        }
    }

    @ViewBuilder
    private func populatedGrid(favs: [ArkoTabRecord], colCount: Int, tileHeight: CGFloat, dropHovered: Bool) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 7), count: colCount)
        let spaceSplit = vm.splitBySpace[space.id] ?? ArkoSplitViewRecord(spaceId: space.id)
        let selectedId = vm.resolvedActiveTabId(forSpace: space)
        let favIds = favs.map(\.id)

        LazyVGrid(columns: cols, spacing: 7) {
            ForEach(Array(favs.enumerated()), id: \.element.id) { idx, fav in
                let isSel = !vm.commandBarOpen && (selectedId == fav.id)
                let inSplit = spaceSplit.enabled && (spaceSplit.leftTabId == fav.id || spaceSplit.rightTabId == fav.id)
                FavoriteGlassTileView(
                    vm: vm,
                    fav: fav,
                    spaceId: space.id,
                    slotIndex: idx,
                    totalFavCount: favs.count,
                    tileHeight: tileHeight,
                    isSelected: isSel,
                    isBeingDragged: vm.draggingTabId == fav.id,
                    inSplit: inSplit,
                    isInteractive: isInteractive,
                    inSlideSpace: inSlideSpace,
                    theme: theme,
                    accent: accent,
                    drag: drag,
                    onSelect: {
                        guard isInteractive else { return }
                        vm.selectTab(fav.id)
                    }
                )
            }
        }
        .animation(.spring(response: 0.21, dampingFraction: 0.86), value: favIds)
        .background {
            if isInteractive {
                gridGeometryProbe(colCount: colCount, tileHeight: tileHeight)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                .strokeBorder(dropHovered ? accent.opacity(0.42) : Color.clear, lineWidth: 1.25)
                .padding(-3)
                .allowsHitTesting(false)
        )
    }

    private func gridGeometryProbe(colCount: Int, tileHeight: CGFloat) -> some View {
        let coordSpaceName = inSlideSpace ? "arkoSlideSpace" : "arkoSidebarSpace"
        return GeometryReader { geo in
            let rect = geo.frame(in: .named(coordSpaceName))
            Color.clear
                .onAppear {
                    drag.favoritesMetricsBySpace[space.id] = .init(
                        rawFrame: rect,
                        inSlideSpace: inSlideSpace,
                        colCount: colCount,
                        tileHeight: tileHeight
                    )
                }
                .onChange(of: rect) { _, next in
                    drag.favoritesMetricsBySpace[space.id] = .init(
                        rawFrame: next,
                        inSlideSpace: inSlideSpace,
                        colCount: colCount,
                        tileHeight: tileHeight
                    )
                }
                .onChange(of: colCount) { _, next in
                    drag.favoritesMetricsBySpace[space.id]?.colCount = next
                }
                .onChange(of: tileHeight) { _, next in
                    drag.favoritesMetricsBySpace[space.id]?.tileHeight = next
                }
        }
    }
}

/// Calm 18pt Dia divider hairline separating Pinned tabs from Today tabs, with hover-only `Tidy` / `Clear` pills.
private struct SidebarSpaceDividerRowView: View {
    let dividerColor: ArkoRGBA
    let hoverState: SidebarHoverStateBridge
    let isInteractive: Bool
    let isDark: Bool
    let isZh: Bool
    let canTidy: Bool
    let canClear: Bool
    let onTidy: () -> Void
    let onClear: () -> Void

    @State private var rowHovered: Bool = false

    var body: some View {
        let showPills = isInteractive && hoverState.isHovered && (canTidy || canClear)

        HStack(spacing: 5) {
            Rectangle()
                .fill(Color(arkoRGBA: dividerColor))
                .frame(height: 1)

            if showPills {
                if canTidy && rowHovered {
                    Button(action: onTidy) {
                        Text(isZh ? "整理" : "Tidy")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(isDark ? Color.white.opacity(0.68) : Color.black.opacity(0.60))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                            )
                    }
                    .buttonStyle(.plain)
                    .help(isZh ? "智能归类临时标签页" : "Tidy tabs into folders")
                }

                if canClear {
                    Button(action: onClear) {
                        Text(isZh ? "清理" : "Clear")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(isDark ? Color.white.opacity(rowHovered ? 0.80 : 0.45) : Color.black.opacity(rowHovered ? 0.72 : 0.42))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(rowHovered ? (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(isZh ? "清理下方临时标签页" : "Clear Today tabs")
                }
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { inside in
            guard isInteractive else { return }
            rowHovered = inside
        }
    }
}

struct SidebarSpaceSlideView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let space: ArcSpaceModel
    let includeFavorites: Bool
    let isInteractive: Bool
    let renamingFolderId: String?
    let drag: SidebarDragController
    let folderActions: SidebarFolderActionBridge
    let hoverState: SidebarHoverStateBridge

    @State private var newTabRowHovered: Bool = false

    private var isDark: Bool { vm.effectiveIsDark }

    @ViewBuilder
    private var sidebarWorkspaceContextMenu: some View {
        Button {
            vm.openCommandBar(forNewTab: true)
        } label: {
            Label(vm.isZh ? "新建标签页" : "New Tab", systemImage: "plus")
        }

        Button {
            vm.createFolderAndBeginRename(parentId: nil, zone: "pinned")
        } label: {
            Label(vm.isZh ? "新建文件夹" : "New Folder", systemImage: "folder.badge.plus")
        }

        Divider()

        ArkoSidebarBatchActionsMenuSection(vm: vm)
    }

    var body: some View {
        let spaceTabs = vm.tabs(forSpace: space)
        let spaceFolders = vm.folders(forSpace: space)
        let foldersByParent = Dictionary(grouping: spaceFolders, by: \.parentId)
        let rootFolders = foldersByParent[nil] ?? []
        let spacePinnedFolders = rootFolders.filter { $0.zone != "unpinned" }
        let spaceUnpinnedFolders = rootFolders.filter { $0.zone == "unpinned" }

        let nonFavTabs = spaceTabs.filter { $0.tier != .favorites }
        let tabsByFolder = Dictionary(grouping: nonFavTabs, by: \.folderId)
        let ungroupedNonFav = tabsByFolder[nil] ?? []
        let ungroupedPinned = ungroupedNonFav.filter { $0.tier == .pinned }
        let ungroupedToday = ungroupedNonFav.filter { $0.tier == .today }

        let resolvedActiveTabId: String? = vm.resolvedActiveTabId(forSpace: space)
        let selectedTabId: String? = vm.commandBarOpen ? nil : resolvedActiveTabId
        let spaceSplit = vm.splitBySpace[space.id] ?? ArkoSplitViewRecord(spaceId: space.id)

        let slideTheme = vm.spaceTheme(forHex: space.themeHex, isDark: isDark)
        let accent = Color(arkoHex: space.themeHex)
        let isNewTabActive = isInteractive && vm.commandBarOpen && vm.commandBarCreatesNewTab
        let isActiveDragSlide = isInteractive && drag.isActive && drag.activeDragSpaceId == space.id

        VStack(spacing: 0) {
            if includeFavorites {
                SidebarFavoritesGridSectionView(
                    vm: vm,
                    space: space,
                    isInteractive: isInteractive,
                    drag: drag,
                    inSlideSpace: true
                )
            }

            GeometryReader { scrollGeo in
                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: scrollGeo.size.height)
                            .contentShape(Rectangle())
                            .contextMenu {
                                sidebarWorkspaceContextMenu
                            }

                        VStack(alignment: .leading, spacing: 3) {
                            // 1. Pinned Folders (Dia Lightweight Outline Folder Style)
                            ForEach(spacePinnedFolders) { folder in
                                SidebarFolderTreeNodeView(
                                    vm: vm,
                                    folder: folder,
                                    space: space,
                                    foldersByParent: foldersByParent,
                                    tabsByFolder: tabsByFolder,
                                    selectedTabId: selectedTabId,
                                    resolvedActiveTabId: resolvedActiveTabId,
                                    spaceSplit: spaceSplit,
                                    depth: 0,
                                    tierForDrops: .pinned,
                                    isInteractive: isInteractive,
                                    renamingFolderId: renamingFolderId,
                                    theme: slideTheme,
                                    accent: accent,
                                    drag: drag,
                                    folderActions: folderActions
                                )
                            }

                            // 2. Ungrouped Pinned Tabs
                            ForEach(ungroupedPinned) { tab in
                                SidebarTabRowView(
                                    vm: vm,
                                    tab: tab,
                                    space: space,
                                    selectedTabId: selectedTabId,
                                    spaceSplit: spaceSplit,
                                    indentDepth: 0,
                                    isInteractive: isInteractive,
                                    theme: slideTheme,
                                    accent: accent,
                                    drag: drag
                                )
                            }

                            // 3. Dia Calm Hairline Divider (with isolated hover Clear / Tidy pills)
                            let ungroupedWebCount = ungroupedToday.filter { !ArkoBrowserViewModel.isInternalURL($0.url) }.count
                            let canClearToday = !ungroupedToday.isEmpty || !spaceUnpinnedFolders.isEmpty
                            SidebarSpaceDividerRowView(
                                dividerColor: slideTheme.divider,
                                hoverState: hoverState,
                                isInteractive: isInteractive && space.id == vm.activeSpace.id,
                                isDark: isDark,
                                isZh: vm.isZh,
                                canTidy: ungroupedWebCount >= 3,
                                canClear: canClearToday,
                                onTidy: {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                        vm.organizeOpenTabsIntoTopicFolders()
                                    }
                                },
                                onClear: {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                                        vm.clearTodayTabs()
                                    }
                                }
                            )
                            .contextMenu {
                                sidebarWorkspaceContextMenu
                            }

                            // 4. Dia Minimal `+ New Tab` Row (`1:1` icon column alignment + `⌘T` badge)
                            Button {
                                guard isInteractive else { return }
                                vm.openCommandBar(forNewTab: true)
                            } label: {
                                HStack(spacing: 9.5) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(
                                            isDark
                                                ? Color.white.opacity((newTabRowHovered || isNewTabActive) ? 0.92 : 0.58)
                                                : Color.black.opacity((newTabRowHovered || isNewTabActive) ? 0.86 : 0.54)
                                        )
                                        .frame(width: 17.5, height: 17.5)

                                    Text(vm.isZh ? "新建标签页" : "New Tab")
                                        .font(.system(size: 13, weight: isNewTabActive ? .medium : .regular))
                                        .foregroundStyle(
                                            isDark
                                                ? Color.white.opacity((newTabRowHovered || isNewTabActive) ? 0.95 : 0.64)
                                                : Color.black.opacity((newTabRowHovered || isNewTabActive) ? 0.88 : 0.60)
                                        )

                                    Spacer(minLength: 4)

                                    if newTabRowHovered || isNewTabActive {
                                        Text("⌘T")
                                            .font(.system(size: 10, weight: .medium, design: .rounded))
                                            .foregroundStyle(.secondary.opacity(0.55))
                                    }
                                }
                                .padding(.leading, 10)
                                .padding(.trailing, 9)
                                .frame(height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(
                                            isNewTabActive
                                                ? Color(arkoRGBA: slideTheme.activeTabBg)
                                                : (newTabRowHovered ? (isDark ? Color.white.opacity(0.065) : Color.white.opacity(0.50)) : Color.clear)
                                        )
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.985))
                            .background {
                                if isActiveDragSlide {
                                    GeometryReader { geo in
                                        let r = geo.frame(in: .named("arkoSlideSpace"))
                                        Color.clear
                                            .onAppear { drag.newTabRowFrameInSlide = r }
                                            .onChange(of: r) { _, next in drag.newTabRowFrameInSlide = next }
                                    }
                                }
                            }
                            .onHover { inside in
                                guard isInteractive else { return }
                                newTabRowHovered = inside
                            }
                            .onDrop(of: [.text, .url], isTargeted: nil) { providers in
                                ArkoSidebarDropPayloadHelper.consumeProviders(
                                    providers,
                                    vm: vm,
                                    targetTabId: nil,
                                    insertAfter: false,
                                    targetTier: .today,
                                    folderId: nil
                                )
                            }
                            .contextMenu {
                                sidebarWorkspaceContextMenu
                            }

                            // 5. Unpinned Topic Folders (`/organize` — Unified Shape & Monochrome Color)
                            ForEach(spaceUnpinnedFolders) { folder in
                                SidebarFolderTreeNodeView(
                                    vm: vm,
                                    folder: folder,
                                    space: space,
                                    foldersByParent: foldersByParent,
                                    tabsByFolder: tabsByFolder,
                                    selectedTabId: selectedTabId,
                                    resolvedActiveTabId: resolvedActiveTabId,
                                    spaceSplit: spaceSplit,
                                    depth: 0,
                                    tierForDrops: .today,
                                    isInteractive: isInteractive,
                                    renamingFolderId: renamingFolderId,
                                    theme: slideTheme,
                                    accent: accent,
                                    drag: drag,
                                    folderActions: folderActions
                                )
                            }

                            // 6. Ungrouped Today Tabs
                            ForEach(ungroupedToday) { tab in
                                SidebarTabRowView(
                                    vm: vm,
                                    tab: tab,
                                    space: space,
                                    selectedTabId: selectedTabId,
                                    spaceSplit: spaceSplit,
                                    indentDepth: 0,
                                    isInteractive: isInteractive,
                                    theme: slideTheme,
                                    accent: accent,
                                    drag: drag
                                )
                            }
                        }
                        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: spaceTabs.map(\.id))
                        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: spaceFolders.map(\.id))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                    }
                    .onAppear {
                        if isInteractive, let targetId = renamingFolderId {
                            DispatchQueue.main.async {
                                scrollProxy.scrollTo(targetId)
                            }
                        }
                    }
                    .onChange(of: renamingFolderId) { _, nextId in
                        if isInteractive, let targetId = nextId {
                            withAnimation(.easeOut(duration: 0.16)) {
                                scrollProxy.scrollTo(targetId)
                            }
                        }
                    }
                }
                }
            }
        }
        .coordinateSpace(name: "arkoSlideSpace")
    }
}

/// Unified monochrome folder tree node view with O(1) pre-grouped child/tab lookups and isolated hover state.
private struct SidebarFolderTreeNodeView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let folder: ArkoTabFolderRecord
    let space: ArcSpaceModel
    let foldersByParent: [String?: [ArkoTabFolderRecord]]
    let tabsByFolder: [String?: [ArkoTabRecord]]
    let selectedTabId: String?
    let resolvedActiveTabId: String?
    let spaceSplit: ArkoSplitViewRecord
    let depth: Int
    let tierForDrops: ArcTabTier
    let isInteractive: Bool
    let renamingFolderId: String?
    let theme: ArcSpaceThemeTokens
    let accent: Color
    let drag: SidebarDragController
    let folderActions: SidebarFolderActionBridge

    @State private var isHovered: Bool = false
    @State private var inlineDraft: String = ""
    @State private var didAcquireInlineFocus: Bool = false
    @FocusState private var inlineFocused: Bool

    private var isDark: Bool { vm.effectiveIsDark }

    private var unifiedIconColor: Color {
        isDark
            ? Color.white.opacity(isHovered ? 0.86 : 0.66)
            : Color.black.opacity(isHovered ? 0.78 : 0.58)
    }

    var body: some View {
        let childFolders = foldersByParent[folder.id] ?? []
        let directTabs = tabsByFolder[folder.id] ?? []
        let isRenamingThis = isInteractive && renamingFolderId == folder.id
        let hasVisibleChildren = !folder.isCollapsed && (!childFolders.isEmpty || !directTabs.isEmpty)

        VStack(alignment: .leading, spacing: 2.5) {
            Group {
                if isRenamingThis {
                    inlineRenameHeaderRow
                } else {
                    normalFolderHeaderRow
                }
            }
            .id(folder.id)

            folderChildrenSection(childFolders: childFolders, directTabs: directTabs)
        }
        .padding(.bottom, hasVisibleChildren ? 2 : 0)
    }

    @ViewBuilder
    private var inlineRenameHeaderRow: some View {
        HStack(spacing: 9.5) {
            Image(systemName: "folder")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(unifiedIconColor)
                .frame(width: 17.5, height: 17.5)
            TextField(vm.isZh ? "文件夹名称" : "Folder name", text: $inlineDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 7)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.95))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.20), lineWidth: 1)
                )
                .focused($inlineFocused)
                .onAppear {
                    didAcquireInlineFocus = false
                    inlineDraft = folder.title
                    DispatchQueue.main.async {
                        inlineFocused = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                        if renamingFolderId == folder.id && !inlineFocused {
                            inlineFocused = true
                        }
                    }
                }
                .onChange(of: inlineFocused) { _, nowFocused in
                    if nowFocused {
                        didAcquireInlineFocus = true
                    } else if didAcquireInlineFocus {
                        folderActions.onCommitInlineRename?(folder, inlineDraft)
                    }
                }
                .onSubmit {
                    folderActions.onCommitInlineRename?(folder, inlineDraft)
                }
                .onExitCommand {
                    folderActions.onCancelInlineRename?()
                }
        }
        .padding(.leading, CGFloat(10.0 + Double(depth * 15)))
        .padding(.trailing, 9)
        .frame(height: 36)
    }

    @ViewBuilder
    private var normalFolderHeaderRow: some View {
        folderHeaderVisualBox
            .onHover { inside in
                guard isInteractive else { return }
                isHovered = inside
            }
            .onTapGesture {
                guard isInteractive else { return }
                if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                    folderActions.onBeginInlineRename?(folder)
                } else {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        vm.toggleFolderCollapsed(folder.id)
                    }
                }
            }
            .onDrag {
                vm.draggingFolderId = folder.id
                return NSItemProvider(object: "folder:\(folder.id)" as NSString)
            }
            .onDrop(
                of: [.text, .url],
                delegate: SidebarFolderExternalDropDelegate(
                    vm: vm,
                    folder: folder,
                    tierForDrops: tierForDrops,
                    drag: drag
                )
            )
            .onDisappear {
                drag.folderHeaderFramesInSlide.removeValue(forKey: folder.id)
            }
            .contextMenu {
                folderContextMenuItems
            }
    }

    @ViewBuilder
    private var folderHeaderVisualBox: some View {
        let isDropTarget = isInteractive && drag.dropTargetFolderId == folder.id
        let isBeingDragged = vm.draggingFolderId == folder.id
        let bgFill: Color = isDropTarget
            ? (isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.075))
            : (isHovered ? (isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.038)) : Color.clear)
        let borderStroke: Color = isDropTarget
            ? (isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.20))
            : Color.clear

        HStack(spacing: 9.5) {
            Image(systemName: "folder")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(unifiedIconColor)
                .frame(width: 17.5, height: 17.5)

            SoftFadeTitleText(
                text: folder.title,
                font: .system(size: 13, weight: .medium),
                color: isDark ? Color.white.opacity(isHovered ? 0.98 : 0.92) : Color(white: 0.10).opacity(isHovered ? 0.98 : 0.90),
                tracking: 0,
                fadeWidth: 16,
                guaranteedFitWidth: max(56, CGFloat(116 - min(depth, 4) * 15))
            )
            .equatable()

            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(folder.isCollapsed ? -90 : 0))
                .foregroundStyle(.secondary.opacity(isHovered ? 0.80 : 0.42))
        }
        .padding(.leading, CGFloat(10.0 + Double(depth * 15)))
        .padding(.trailing, 9.5)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(bgFill))
        .background {
            if isInteractive && drag.isActive && drag.activeDragSpaceId == space.id {
                folderHeaderGeometryProbe
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(borderStroke, lineWidth: 1))
        .opacity(isBeingDragged ? 0.42 : 1.0)
        .contentShape(Rectangle())
    }

    private var folderHeaderGeometryProbe: some View {
        GeometryReader { geo in
            let r = geo.frame(in: .named("arkoSlideSpace"))
            Color.clear
                .onAppear { drag.folderHeaderFramesInSlide[folder.id] = (rect: r, tier: tierForDrops) }
                .onChange(of: r) { _, next in drag.folderHeaderFramesInSlide[folder.id] = (rect: next, tier: tierForDrops) }
        }
    }

    @ViewBuilder
    private var folderContextMenuItems: some View {
        Button {
            folderActions.onBeginInlineRename?(folder)
        } label: {
            Label(vm.isZh ? "重命名文件夹" : "Rename Folder", systemImage: "character.cursor.ibeam")
        }

        Button {
            vm.createFolderAndBeginRename(parentId: nil, zone: folder.zone)
        } label: {
            Label(vm.isZh ? "新建文件夹" : "New Folder", systemImage: "folder.badge.plus")
        }

        Button {
            vm.createFolderAndBeginRename(parentId: folder.id, zone: folder.zone)
        } label: {
            Label(vm.isZh ? "新建嵌套子文件夹" : "New Subfolder", systemImage: "folder.badge.plus")
        }

        Divider()

        Button(role: .destructive) {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                vm.deleteFolder(folder.id)
            }
        } label: {
            Label(vm.isZh ? "解散此文件夹（保留标签）" : "Ungroup (Keep Tabs)", systemImage: "trash")
        }

        Divider()

        ArkoSidebarBatchActionsMenuSection(vm: vm)
    }

    @ViewBuilder
    private func folderChildrenSection(childFolders: [ArkoTabFolderRecord], directTabs: [ArkoTabRecord]) -> some View {
        if !folder.isCollapsed {
            if !childFolders.isEmpty {
                ForEach(childFolders) { sub in
                    AnyView(
                        SidebarFolderTreeNodeView(
                            vm: vm,
                            folder: sub,
                            space: space,
                            foldersByParent: foldersByParent,
                            tabsByFolder: tabsByFolder,
                            selectedTabId: selectedTabId,
                            resolvedActiveTabId: resolvedActiveTabId,
                            spaceSplit: spaceSplit,
                            depth: depth + 1,
                            tierForDrops: tierForDrops,
                            isInteractive: isInteractive,
                            renamingFolderId: renamingFolderId,
                            theme: theme,
                            accent: accent,
                            drag: drag,
                            folderActions: folderActions
                        )
                    )
                }
            }
            ForEach(directTabs) { tab in
                SidebarTabRowView(
                    vm: vm,
                    tab: tab,
                    space: space,
                    selectedTabId: selectedTabId,
                    spaceSplit: spaceSplit,
                    indentDepth: depth + 1,
                    isInteractive: isInteractive,
                    theme: theme,
                    accent: accent,
                    drag: drag
                )
            }
        } else if let resolvedActiveTabId,
                  let kept = directTabs.first(where: { $0.id == resolvedActiveTabId }) {
            SidebarTabRowView(
                vm: vm,
                tab: kept,
                space: space,
                selectedTabId: selectedTabId,
                spaceSplit: spaceSplit,
                indentDepth: depth + 1,
                isInteractive: isInteractive,
                theme: theme,
                accent: accent,
                drag: drag
            )
        }
    }
}

/// Isolated Sidebar Tab Row (local `isHovered` + 120Hz Direct Pointer Drag — zero whole-sidebar hover re-renders!).
private struct SidebarTabRowView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let tab: ArkoTabRecord
    let space: ArcSpaceModel
    let selectedTabId: String?
    let spaceSplit: ArkoSplitViewRecord
    let indentDepth: Int
    let isInteractive: Bool
    let theme: ArcSpaceThemeTokens
    let accent: Color
    let drag: SidebarDragController

    @State private var isHovered: Bool = false
    @State private var isActionButtonHovered: Bool = false
    @State private var cachedSlideRect: CGRect = .zero
    @GestureState private var isGesturePressActive: Bool = false
    @State private var pressHandledInGesture: Bool = false
    @State private var wasSelectedAtGestureStart: Bool = false
    @State private var didCrossDragThreshold: Bool = false

    private var isDark: Bool { vm.effectiveIsDark }

    var body: some View {
        let isSelected = (selectedTabId == tab.id)
        let splitRole: String? = {
            guard spaceSplit.enabled else { return nil }
            if spaceSplit.leftTabId == tab.id { return vm.isZh ? "左" : "L" }
            if spaceSplit.rightTabId == tab.id { return vm.isZh ? "右" : "R" }
            return nil
        }()
        let activeHover = isInteractive && isHovered && !drag.isActive
        let isBeingDragged = vm.draggingTabId == tab.id
        let rowInsertionHint: SidebarInsertionHint? = (isInteractive && drag.insertionHint?.tabId == tab.id) ? drag.insertionHint : nil
        let slot = vm.tabSlot(for: tab.id)
        let hasLiveSurface = slot.hasLiveSurface
        let isPlayingAudio = slot.isAudioPlaying || tab.isAudioMuted
        let hasDivergedFromPinned = tab.tier == .pinned && ArkoBrowserViewModel.hasURLDivergedFromPinned(
            url: tab.url,
            pinnedURL: tab.pinnedUrl
        )
        let isPinnedOpen = tab.tier == .pinned && vm.isPinnedTabOpen(
            tab,
            hasLiveSurface: hasLiveSurface,
            isSelected: isSelected,
            inSplit: splitRole != nil
        )
        let isUnloadedToday = !isSelected && tab.tier == .today && vm.isTabSleeping(tab)
        let isClosedPinned = !isSelected && tab.tier == .pinned && !isPinnedOpen
        let titleColor: Color = {
            if isSelected {
                return isDark ? Color.white : Color(white: 0.06)
            }
            if activeHover {
                return isDark ? Color.white.opacity(0.96) : Color(white: 0.06).opacity(0.96)
            }
            if isClosedPinned {
                return isDark ? Color.white.opacity(0.76) : Color(white: 0.14).opacity(0.78)
            }
            if isUnloadedToday {
                return isDark ? Color.white.opacity(0.82) : Color(white: 0.12).opacity(0.84)
            }
            return isDark ? Color.white.opacity(0.90) : Color(white: 0.08).opacity(0.90)
        }()

        let hasTrailingActionButtons = isPlayingAudio || activeHover

        HStack(spacing: 4) {
            HStack(spacing: 9.5) {
                if slot.isLoading {
                    ArkoMinimalSpinner(
                        size: 14,
                        lineWidth: 1.5,
                        color: isDark ? Color.white.opacity(0.55) : Color.black.opacity(0.45)
                    )
                    .frame(width: 17.5, height: 17.5)
                } else {
                    TabLeadingGlyph(tab: tab, size: 15.5)
                        .opacity((isUnloadedToday || isClosedPinned) && !activeHover ? 0.88 : 1.0)
                        .overlay(alignment: .bottomTrailing) {
                            if isPinnedOpen && !isSelected && !activeHover {
                                Circle()
                                    .fill(hasDivergedFromPinned ? accent : Color.primary.opacity(0.55))
                                    .frame(width: 4, height: 4)
                                    .offset(x: 1, y: 1)
                            } else if hasDivergedFromPinned && !activeHover {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 4, height: 4)
                                    .offset(x: 1, y: 1)
                            }
                        }
                }

                SoftFadeTitleText(
                    text: tab.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: tab.url) : tab.title,
                    font: .system(size: 13, weight: isSelected ? .medium : .regular),
                    color: titleColor,
                    tracking: 0,
                    fadeWidth: 18,
                    guaranteedFitWidth: max(68, CGFloat(vm.preferences.sidebarWidth) - 104 - CGFloat(min(indentDepth, 5) * 15))
                )
                .equatable()

                if let splitRole {
                    Text(splitRole)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isDark ? Color.white.opacity(0.80) : Color.black.opacity(0.70))
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.10)))
                }
            }
            .padding(.leading, CGFloat(10.0 + Double(min(indentDepth, 5) * 15)))
            .padding(.trailing, hasTrailingActionButtons ? 5.5 : 8.5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0.0, coordinateSpace: .named("arkoSlideSpace"))
                    .onChanged { value in
                        guard isInteractive else { return }
                        if !isGesturePressActive {
                            pressHandledInGesture = false
                            didCrossDragThreshold = false
                            wasSelectedAtGestureStart = false
                        }
                        if !pressHandledInGesture {
                            pressHandledInGesture = true
                            didCrossDragThreshold = false
                            let liveSelected = !vm.commandBarOpen && (vm.resolvedActiveTabId(forSpace: space) == tab.id)
                            wasSelectedAtGestureStart = liveSelected
                            if !NSEvent.modifierFlags.contains(.control), !liveSelected, !drag.isActive {
                                // Instant 0ms Arc/Dia-grade tab activation on mouseDown!
                                vm.selectTab(tab.id)
                            }
                        }
                        let dist = hypot(value.translation.width, value.translation.height)
                        guard didCrossDragThreshold || dist >= 4.0 else { return }
                        didCrossDragThreshold = true
                        let stageOrigin = drag.carouselStageFrame.origin
                        let baseSlideRect = cachedSlideRect.width > 20
                            ? cachedSlideRect
                            : CGRect(x: 8, y: max(0, value.startLocation.y - 18.0), width: max(160, vm.preferences.sidebarWidth - 16), height: 36)
                        let startInSidebar = baseSlideRect.offsetBy(dx: stageOrigin.x, dy: stageOrigin.y)
                        drag.beginDragIfNeeded(tab: tab, initialRect: startInSidebar, isFavoriteTile: false, vm: vm)
                        let ptrInSidebar = CGPoint(x: value.location.x + stageOrigin.x, y: value.location.y + stageOrigin.y)
                        drag.updateDrag(translation: value.translation, pointerInSidebar: ptrInSidebar, vm: vm)
                    }
                    .updating($isGesturePressActive) { _, state, _ in
                        state = true
                    }
                    .onEnded { value in
                        let hadStartedSelected = wasSelectedAtGestureStart
                        let dragged = didCrossDragThreshold
                        pressHandledInGesture = false
                        wasSelectedAtGestureStart = false
                        didCrossDragThreshold = false
                        guard isInteractive else { return }
                        if dragged || drag.activeTabId == tab.id {
                            let stageOrigin = drag.carouselStageFrame.origin
                            let ptrInSidebar = CGPoint(x: value.location.x + stageOrigin.x, y: value.location.y + stageOrigin.y)
                            drag.finishDrag(pointerInSidebar: ptrInSidebar, vm: vm)
                        } else if hadStartedSelected && hasDivergedFromPinned && !NSEvent.modifierFlags.contains(.control) {
                            vm.resetPinnedTab(tab.id)
                        }
                    }
            )
            .onChange(of: isGesturePressActive) { _, active in
                if !active {
                    pressHandledInGesture = false
                    wasSelectedAtGestureStart = false
                    didCrossDragThreshold = false
                }
            }

            if isPlayingAudio {
                Button {
                    vm.toggleMuteTab(tab.id)
                } label: {
                    Image(systemName: tab.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(tab.isAudioMuted ? Color.secondary : Color.primary.opacity(0.75))
                        .frame(width: 21, height: 21)
                        .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help(tab.isAudioMuted ? (vm.isZh ? "取消静音" : "Unmute") : (vm.isZh ? "静音标签页" : "Mute"))
            }

            if tab.tier == .pinned {
                if activeHover {
                    Button {
                        if isPinnedOpen {
                            withAnimation(.spring(response: 0.18, dampingFraction: 0.9)) {
                                vm.closePinnedTabSession(tab.id)
                            }
                        } else {
                            withAnimation(.spring(response: 0.20, dampingFraction: 0.9)) {
                                vm.closeTab(tab.id)
                            }
                        }
                    } label: {
                        Image(systemName: isPinnedOpen ? "minus" : "xmark")
                            .font(.system(size: isPinnedOpen ? 10 : 9.5, weight: .bold))
                            .foregroundStyle(isActionButtonHovered ? Color.primary.opacity(0.92) : Color.secondary)
                            .frame(width: 21, height: 21)
                            .background(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(Color.primary.opacity(isActionButtonHovered ? 0.14 : 0.08))
                            )
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        isActionButtonHovered = inside
                    }
                    .help(
                        isPinnedOpen
                            ? (vm.isZh ? "关闭标签页（保留在书签固定区）" : "Close Tab (Keep Pinned)")
                            : (vm.isZh ? "从书签固定区移除" : "Remove Pinned Tab")
                    )
                }
            } else if activeHover {
                Button {
                    withAnimation(.spring(response: 0.20, dampingFraction: 0.9)) {
                        vm.closeTab(tab.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isActionButtonHovered ? Color.primary.opacity(0.92) : Color.secondary)
                        .frame(width: 21, height: 21)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(Color.primary.opacity(isActionButtonHovered ? 0.14 : 0.08))
                        )
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    isActionButtonHovered = inside
                }
                .help(vm.isZh ? "关闭标签页 (⌘W)" : "Close Tab (⌘W)")
            }
        }
        .padding(.trailing, hasTrailingActionButtons ? 8.5 : 0)
        .frame(height: 36)
        .background {
            if isBeingDragged {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.045) : Color.black.opacity(0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                Color.primary.opacity(0.20),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
            } else if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(arkoRGBA: theme.activeTabBg))
                    .shadow(color: .black.opacity(isDark ? 0.0 : 0.045), radius: 3, y: 1)
            } else if splitRole != nil {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.07) : Color.white.opacity(0.58))
            } else if activeHover {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.065) : Color.white.opacity(0.50))
            }
        }
        .background {
            if isInteractive && (isHovered || (drag.isActive && drag.activeDragSpaceId == space.id)) {
                GeometryReader { geo in
                    let r = geo.frame(in: .named("arkoSlideSpace"))
                    Color.clear
                        .onAppear {
                            cachedSlideRect = r
                            drag.tabRowFramesInSlide[tab.id] = r
                        }
                        .onChange(of: r) { _, next in
                            cachedSlideRect = next
                            drag.tabRowFramesInSlide[tab.id] = next
                        }
                }
            }
        }
        .overlay {
            if isSelected && !isBeingDragged {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(arkoRGBA: theme.activeTabBorder), lineWidth: 0.5)
            }
        }
        .overlay(alignment: rowInsertionHint?.after == true ? .bottom : .top) {
            if rowInsertionHint != nil {
                HStack(spacing: 0) {
                    Circle()
                        .fill(accent)
                        .frame(width: 5.5, height: 5.5)
                    Rectangle()
                        .fill(accent)
                        .frame(height: 2)
                }
                .padding(.horizontal, 6)
                .offset(y: rowInsertionHint?.after == true ? 2.0 : -2.0)
                .allowsHitTesting(false)
            }
        }
        .opacity(isBeingDragged ? 0.32 : 1.0)
        .contentShape(Rectangle())
        .onHover { inside in
            guard isInteractive else { return }
            isHovered = inside
            if !inside {
                isActionButtonHovered = false
            }
            vm.notifyTabHoverChanged(tab: tab, isHovered: inside)
        }
        .onDrop(of: [.text, .url], isTargeted: nil) { providers in
            ArkoSidebarDropPayloadHelper.consumeProviders(
                providers,
                vm: vm,
                targetTabId: tab.id,
                insertAfter: true,
                targetTier: tab.tier,
                folderId: tab.folderId
            )
        }
        .onDisappear {
            drag.tabRowFramesInSlide.removeValue(forKey: tab.id)
        }
        .contextMenu {
            ArkoTabContextMenuContent(vm: vm, tab: tab)
        }
    }
}

// MARK: - 1a-ext. External URL & Folder Reorder Drop Helpers

@MainActor
enum ArkoSidebarDropPayloadHelper {
    static func consumeProviders(
        _ providers: [NSItemProvider],
        vm: ArkoBrowserViewModel,
        targetTabId: String?,
        insertAfter: Bool?,
        targetTier: ArcTabTier,
        folderId: String?
    ) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { item, _ in
                    guard let str = item as? String else { return }
                    Task { @MainActor in
                        if str.hasPrefix("folder:") {
                            return
                        }
                        if vm.tabs.contains(where: { $0.id == str }) {
                            if str != targetTabId {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                                    vm.reorderTab(
                                        sourceTabId: str,
                                        targetTabId: targetTabId,
                                        insertAfter: insertAfter,
                                        targetTier: targetTier,
                                        targetFolderId: .some(folderId),
                                        persistImmediately: true
                                    )
                                }
                            } else {
                                vm.commitPendingTabOrderIfNeeded()
                            }
                        } else if str.contains(".") && !str.contains(" ") {
                            vm.dropExternalURL(str, tier: targetTier, insertBeforeTabId: targetTabId, folderId: folderId)
                        }
                    }
                }
                return true
            }
        }
        return false
    }
}

@MainActor
private struct SidebarFolderExternalDropDelegate: DropDelegate {
    let vm: ArkoBrowserViewModel
    let folder: ArkoTabFolderRecord
    let tierForDrops: ArcTabTier
    let drag: SidebarDragController

    func dropEntered(info: DropInfo) {
        if let draggedFolderId = vm.draggingFolderId {
            guard draggedFolderId != folder.id else { return }
            withAnimation(.spring(response: 0.23, dampingFraction: 0.85)) {
                vm.reorderFolder(sourceFolderId: draggedFolderId, targetFolderId: folder.id)
            }
            return
        }
        drag.dropTargetFolderId = folder.id
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: vm.draggingFolderId != nil ? .move : .copy)
    }

    func dropExited(info: DropInfo) {
        if drag.dropTargetFolderId == folder.id {
            drag.dropTargetFolderId = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        if drag.dropTargetFolderId == folder.id {
            drag.dropTargetFolderId = nil
        }
        if vm.draggingFolderId != nil {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                vm.draggingFolderId = nil
            }
            return true
        }
        return ArkoSidebarDropPayloadHelper.consumeProviders(
            info.itemProviders(for: [.text, .url]),
            vm: vm,
            targetTabId: nil,
            insertAfter: true,
            targetTier: tierForDrops,
            folderId: folder.id
        )
    }
}

// MARK: - 1b. Elevated 3D Specular Glass Favorite / Pin Tile (Dia Brand-Aware Active Surface + 120Hz Direct Pointer Drag)

private struct FavoriteGlassTileView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let fav: ArkoTabRecord
    let spaceId: String
    let slotIndex: Int
    let totalFavCount: Int
    var tileHeight: CGFloat = 40
    let isSelected: Bool
    let isBeingDragged: Bool
    let inSplit: Bool
    let isInteractive: Bool
    var inSlideSpace: Bool = false
    let theme: ArcSpaceThemeTokens
    let accent: Color
    let drag: SidebarDragController
    let onSelect: () -> Void

    @State private var brandTint: FaviconBrandTint?
    @State private var isHovered: Bool = false
    @GestureState private var isGesturePressActive: Bool = false
    @State private var pressHandledInGesture: Bool = false
    @State private var didCrossDragThreshold: Bool = false

    private var isDark: Bool { vm.effectiveIsDark }

    private var hasDivergedFromPinned: Bool {
        guard let pinned = fav.pinnedUrl else { return false }
        let normA = pinned.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normB = fav.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return normA != normB && fav.url != "about:blank"
    }

    var body: some View {
        let slot = vm.tabSlot(for: fav.id)
        let isAudio = slot.isAudioPlaying || fav.isAudioMuted
        let activeHover = isInteractive && isHovered && !drag.isActive
        let cacheKey = ArkoFaviconCache.cacheKey(explicitFaviconURL: fav.faviconURL, pageURL: fav.url)
        let brandColor: Color? = {
            guard let t = brandTint, t.isVibrant else { return nil }
            return Color(.sRGB, red: t.r, green: t.g, blue: t.b, opacity: 1.0)
        }()

        ZStack(alignment: .topTrailing) {
            if isBeingDragged {
                RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                            .strokeBorder(
                                Color.primary.opacity(0.22),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
            } else {
                RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                    .fill(diaPinFillColor(brandTint: brandTint, hovered: activeHover))
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                                .strokeBorder(
                                    diaActivePinBorderColor(brandTint: brandTint),
                                    lineWidth: 1.75
                                )
                        } else if inSplit {
                            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                                .strokeBorder(
                                    isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.14),
                                    lineWidth: 1
                                )
                        }
                    }
            }

            Group {
                if slot.isLoading {
                    ArkoMinimalSpinner(
                        size: 14,
                        lineWidth: 1.6,
                        color: isDark ? Color.white.opacity(0.55) : Color.black.opacity(0.45)
                    )
                } else {
                    TabLeadingGlyph(tab: fav, size: 16) {
                        brandTint = ArkoFaviconCache.shared.cachedBrandTint(forKey: cacheKey)
                    }
                    .opacity(isBeingDragged ? 0.0 : 1.0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0.0, coordinateSpace: .named(inSlideSpace ? "arkoSlideSpace" : "arkoSidebarSpace"))
                    .onChanged { value in
                        guard isInteractive else { return }
                        if !isGesturePressActive {
                            pressHandledInGesture = false
                            didCrossDragThreshold = false
                        }
                        if !pressHandledInGesture {
                            pressHandledInGesture = true
                            didCrossDragThreshold = false
                            if !NSEvent.modifierFlags.contains(.control), !drag.isActive {
                                let liveSelected = !vm.commandBarOpen && (vm.resolvedActiveTabId(forSpace: vm.spaces.first(where: { $0.id == spaceId }) ?? vm.activeSpace) == fav.id)
                                if (NSApp.currentEvent?.clickCount ?? 1) >= 2 && hasDivergedFromPinned {
                                    vm.resetPinnedTab(fav.id)
                                } else if !liveSelected {
                                    // Instant 0ms Favorite tile activation on mouseDown!
                                    onSelect()
                                }
                            }
                        }
                        let dist = hypot(value.translation.width, value.translation.height)
                        guard didCrossDragThreshold || dist >= 3.5 else { return }
                        didCrossDragThreshold = true
                        let stageOrigin = inSlideSpace ? drag.carouselStageFrame.origin : .zero
                        let startInSidebar = CGPoint(x: value.startLocation.x + stageOrigin.x, y: value.startLocation.y + stageOrigin.y)
                        let ptrInSidebar = CGPoint(x: value.location.x + stageOrigin.x, y: value.location.y + stageOrigin.y)
                        let slotRect = drag.favoriteSlotRect(at: slotIndex, totalCount: totalFavCount, spaceId: spaceId)
                        let fallbackRect = CGRect(
                            x: max(9, startInSidebar.x - 24),
                            y: max(42, startInSidebar.y - tileHeight * 0.5),
                            width: 48,
                            height: tileHeight
                        )
                        let initRect = slotRect.width > 12 ? slotRect : fallbackRect
                        drag.beginDragIfNeeded(tab: fav, initialRect: initRect, isFavoriteTile: true, vm: vm)
                        drag.updateDrag(translation: value.translation, pointerInSidebar: ptrInSidebar, vm: vm)
                    }
                    .updating($isGesturePressActive) { _, state, _ in
                        state = true
                    }
                    .onEnded { value in
                        let dragged = didCrossDragThreshold
                        pressHandledInGesture = false
                        didCrossDragThreshold = false
                        guard isInteractive else { return }
                        if dragged || drag.activeTabId == fav.id {
                            let stageOrigin = inSlideSpace ? drag.carouselStageFrame.origin : .zero
                            let ptrInSidebar = CGPoint(x: value.location.x + stageOrigin.x, y: value.location.y + stageOrigin.y)
                            drag.finishDrag(pointerInSidebar: ptrInSidebar, vm: vm)
                        }
                    }
            )
            .onChange(of: isGesturePressActive) { _, active in
                if !active {
                    pressHandledInGesture = false
                    didCrossDragThreshold = false
                }
            }

            if isAudio && !isBeingDragged {
                Button {
                    vm.toggleMuteTab(fav.id)
                } label: {
                    Image(systemName: fav.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(fav.isAudioMuted ? Color.secondary : (isDark ? Color.white : Color.black))
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(isDark ? Color.black.opacity(0.65) : Color.white.opacity(0.88)))
                }
                .buttonStyle(.plain)
                .padding(3)
            }
        }
        .overlay(alignment: .bottom) {
            if hasDivergedFromPinned && !slot.isLoading && !isBeingDragged {
                Capsule()
                    .fill((brandColor ?? (isDark ? Color.white : Color.black)).opacity(isSelected ? 0.72 : 0.36))
                    .frame(width: 6, height: 2)
                    .padding(.bottom, 2.5)
            }
        }
        .frame(height: tileHeight)
        .contentShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
        .onHover { inside in
            guard isInteractive else { return }
            isHovered = inside
            vm.notifyTabHoverChanged(tab: fav, isHovered: inside)
        }
        .onDrop(of: [.text, .url], isTargeted: nil) { providers in
            ArkoSidebarDropPayloadHelper.consumeProviders(
                providers,
                vm: vm,
                targetTabId: fav.id,
                insertAfter: false,
                targetTier: .favorites,
                folderId: nil
            )
        }
        .help(
            (fav.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: fav.url) : fav.title) +
            (hasDivergedFromPinned ? (vm.isZh ? "（双击还原固定网址）" : " (Double-click to reset URL)") : "")
        )
        .onAppear {
            brandTint = ArkoFaviconCache.shared.cachedBrandTint(forKey: cacheKey)
        }
        .contextMenu {
            ArkoTabContextMenuContent(vm: vm, tab: fav)
        }
    }

    private func diaPinFillColor(brandTint: FaviconBrandTint?, hovered: Bool) -> Color {
        if isSelected {
            if let t = brandTint, t.isVibrant {
                if t.isOpaqueBrand {
                    return Color(.sRGB, red: t.r, green: t.g, blue: t.b, opacity: isDark ? 0.88 : 0.92)
                }
                if isDark {
                    let r = 0.173 * 0.66 + t.r * 0.34
                    let g = 0.176 * 0.66 + t.g * 0.34
                    let b = 0.188 * 0.66 + t.b * 0.34
                    return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
                } else {
                    let r = 0.965 * 0.80 + t.r * 0.20
                    let g = 0.965 * 0.80 + t.g * 0.20
                    let b = 0.973 * 0.80 + t.b * 0.20
                    return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
                }
            }
            return isDark ? Color.white.opacity(0.16) : Color.white.opacity(0.95)
        }
        if inSplit {
            return isDark ? Color.white.opacity(0.13) : Color.white.opacity(0.72)
        }
        if hovered {
            return isDark ? Color.white.opacity(0.13) : Color.white.opacity(0.76)
        }
        return isDark ? Color.white.opacity(0.088) : Color.white.opacity(0.56)
    }

    private func diaActivePinBorderColor(brandTint: FaviconBrandTint?) -> Color {
        if let t = brandTint, t.isVibrant {
            if t.isOpaqueBrand {
                return Color(
                    .sRGB,
                    red: t.r * 0.44 + 0.56,
                    green: t.g * 0.44 + 0.56,
                    blue: t.b * 0.44 + 0.56,
                    opacity: 0.95
                )
            }
            if isDark {
                return Color(
                    .sRGB,
                    red: t.r * 0.52 + 0.48,
                    green: t.g * 0.52 + 0.48,
                    blue: t.b * 0.52 + 0.48,
                    opacity: 0.86
                )
            }
            return Color(
                .sRGB,
                red: t.r * 0.88 + 0.12,
                green: t.g * 0.88 + 0.12,
                blue: t.b * 0.88 + 0.12,
                opacity: 0.60
            )
        }
        return isDark ? Color.white.opacity(0.46) : Color(white: 0.10).opacity(0.24)
    }
}

// MARK: - 1c. High-DPI Tab Favicon & Arko Vector Glyph (`FaviconIcon.tsx` parity)

struct TabLeadingGlyph: View {
    let tab: ArkoTabRecord
    let size: CGFloat
    var onLoadedBrandTint: (() -> Void)? = nil

    @State private var loadedImage: NSImage?

    private var cacheKey: String {
        ArkoFaviconCache.cacheKey(explicitFaviconURL: tab.faviconURL, pageURL: tab.url)
    }

    var body: some View {
        Group {
            if tab.url.isEmpty || tab.url == "arko://newtab" {
                ArkoArchitecturalMarkShape()
                    .fill(Color.primary.opacity(0.68), style: FillStyle(eoFill: true))
                    .frame(width: size, height: size)
            } else if ArkoBrowserViewModel.isChatURL(tab.url) {
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: size - 1.5, weight: .medium))
                    .foregroundStyle(Color(arkoHex: "#0A84FF"))
            } else if let img = loadedImage ?? ArkoFaviconCache.shared.cachedImage(forKey: cacheKey) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: max(3.0, size * 0.22), style: .continuous))
            } else {
                fallbackMonogramOrGlobe
            }
        }
        .frame(width: size + 2, height: size + 2)
        .task(id: cacheKey) {
            guard !tab.url.isEmpty,
                  tab.url != "arko://newtab",
                  !ArkoBrowserViewModel.isChatURL(tab.url)
            else { return }
            if let hit = ArkoFaviconCache.shared.cachedImage(forKey: cacheKey) {
                loadedImage = hit
                onLoadedBrandTint?()
                return
            }
            if let fetched = await ArkoFaviconCache.shared.loadImage(
                explicitFaviconURL: tab.faviconURL,
                pageURL: tab.url
            ) {
                loadedImage = fetched
                onLoadedBrandTint?()
            }
        }
    }

    @ViewBuilder
    private var fallbackMonogramOrGlobe: some View {
        let domain = ArkoBrowserViewModel.displayDomain(for: tab.url)
        if let firstAlpha = domain.first(where: { $0.isLetter }), size >= 15 {
            ZStack {
                RoundedRectangle(cornerRadius: max(3.5, size * 0.24), style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                Text(String(firstAlpha).uppercased())
                    .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.75))
            }
            .frame(width: size, height: size)
        } else {
            Image(systemName: "globe")
                .font(.system(size: size - 1, weight: .regular))
                .foregroundStyle(.secondary.opacity(0.65))
        }
    }
}

// MARK: - 2. Dia Adaptive Top Smart Bar (Breadcrumb Bar + Quick Profile Switcher + Blue Chat Pill)

struct ArkoAdaptiveTopBarView: View {
    @Bindable var vm: ArkoBrowserViewModel
    var isEmbeddedUnderHorizontalTabs: Bool = false

    @State private var urlBarHovered: Bool = false
    @State private var copiedTopURL: Bool = false
    @State private var showCollapsedSpacePopover: Bool = false
    @State private var showTopProfilePopover: Bool = false
    @State private var chatPillHovered: Bool = false
    @State private var hoveredToolbarExtId: String? = nil
    @State private var extensionsTriggerHovered: Bool = false
    @State private var installingActiveStoreExtId: String? = nil

    private var isTopDark: Bool {
        vm.isTopBarDark
    }

    private var fg: Color {
        isTopDark ? Color(red: 0.957, green: 0.957, blue: 0.961) : Color(red: 0.094, green: 0.094, blue: 0.106)
    }

    private var hasSampledWebThemeColor: Bool {
        guard let tab = vm.activeTab,
              !ArkoBrowserViewModel.isInternalURL(tab.url),
              let hex = tab.themeHex
        else { return false }
        return hex.hasPrefix("#")
    }

    private var activeZoomPercent: Int {
        guard let surf = vm.activeInteractiveSurface else { return 100 }
        return Int((surf.pageZoom * 100.0).rounded())
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 4) {
                // 1. Left Cluster: (Traffic Light Clearance + Space Pill when sidebar collapsed) + [◧] [<] [>] [↻]
                HStack(spacing: 2) {
                    if !isEmbeddedUnderHorizontalTabs && vm.preferences.sidebarCollapsed {
                        Spacer().frame(width: 72)

                        Button {
                            showCollapsedSpacePopover.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                if vm.activeSpace.incognito {
                                    Image(systemName: "eyeglasses")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(fg.opacity(0.65))
                                }
                                Text(vm.activeSpace.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .tracking(-0.12)
                                    .foregroundStyle(fg.opacity(0.92))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 25)
                            .background(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(fg.opacity(showCollapsedSpacePopover ? 0.12 : 0.055))
                            )
                        }
                        .buttonStyle(ArcPressableButtonStyle())
                        .popover(isPresented: $showCollapsedSpacePopover, arrowEdge: .bottom) {
                            ArkoSpaceEditorPopoverView(
                                vm: vm,
                                initialMode: "menu",
                                initialSpaceId: vm.activeSpace.id,
                                onClose: { showCollapsedSpacePopover = false }
                            )
                        }
                        .padding(.trailing, 2)
                    }

                    if !isEmbeddedUnderHorizontalTabs {
                        ArkoHoverIconButton(
                            systemName: "sidebar.left",
                            size: 13.5,
                            boxSize: 28,
                            cornerRadius: 7,
                            isDark: isTopDark,
                            helpText: vm.preferences.sidebarCollapsed
                                ? (vm.isZh ? "展开左侧标签栏 (⌘S)" : "Show Sidebar (⌘S)")
                                : (vm.isZh ? "收起左侧标签栏 (⌘S)" : "Hide Sidebar (⌘S)")
                        ) {
                            vm.toggleSidebarCollapsed()
                        }
                    }

                    ArkoHoverIconButton(
                        systemName: "chevron.left",
                        size: 13.5,
                        boxSize: 28,
                        cornerRadius: 7,
                        weight: .semibold,
                        isDark: isTopDark,
                        enabled: vm.activeTab.map { vm.tabSlot(for: $0.id).canGoBack } ?? false,
                        helpText: vm.isZh ? "后退 (⌘[)" : "Back (⌘[)"
                    ) {
                        vm.goBack()
                    }

                    ArkoHoverIconButton(
                        systemName: "chevron.right",
                        size: 13.5,
                        boxSize: 28,
                        cornerRadius: 7,
                        weight: .semibold,
                        isDark: isTopDark,
                        enabled: vm.activeTab.map { vm.tabSlot(for: $0.id).canGoForward } ?? false,
                        helpText: vm.isZh ? "前进 (⌘])" : "Forward (⌘])"
                    ) {
                        vm.goForward()
                    }

                    let isReloading = vm.activeTab.map { vm.tabSlot(for: $0.id).isLoading } ?? false
                    let canReloadOrStop = isReloading || (vm.activeTab.map { !ArkoBrowserViewModel.isInternalURL($0.url) } ?? false)
                    ArkoHoverIconButton(
                        systemName: isReloading ? "xmark" : "arrow.clockwise",
                        size: 12.5,
                        boxSize: 28,
                        cornerRadius: 7,
                        weight: .medium,
                        isDark: isTopDark,
                        enabled: canReloadOrStop,
                        helpText: isReloading
                            ? (vm.isZh ? "停止加载 (⌘.)" : "Stop Loading (⌘.)")
                            : (vm.isZh ? "刷新页面 (⌘R)" : "Reload (⌘R)")
                    ) {
                        if isReloading {
                            vm.stopLoadingActiveTab()
                        } else {
                            vm.reload()
                        }
                    }

                    if isEmbeddedUnderHorizontalTabs {
                        ArkoHoverIconButton(
                            systemName: "arrow.down.right.and.arrow.up.left",
                            size: 11.5,
                            boxSize: 26,
                            cornerRadius: 6.5,
                            isDark: isTopDark,
                            helpText: vm.isZh ? "收起为紧凑单层顶栏 (⇧⌘B)" : "Collapse to Compact Bar (⇧⌘B)"
                        ) {
                            vm.toggleCompactTopBar()
                        }
                    }
                }

                // 2. Dia Rounded Address Bar Pill (`domain/path` + Bookmark · Split · Copy Link · Site Controls)
                breadcrumbAddressBar

                // 3. Right Dia Toolbar Cluster: Default Pinned Extensions · Overflow/Manage Trigger · Profile Avatar · Blue `Chat` Pill
                HStack(spacing: 3) {
                    // Contextual 1-Click Install Pill when browsing a Chrome Web Store extension detail page
                    if let storeExtId = vm.activeTabChromeWebStoreExtensionId {
                        let alreadyAdded = vm.isActiveTabWebStoreExtensionInstalled
                        let isBusy = (installingActiveStoreExtId == storeExtId)
                        Button {
                            guard !alreadyAdded, !isBusy else {
                                vm.extensionsPopoverOpen = true
                                return
                            }
                            installingActiveStoreExtId = storeExtId
                            vm.installExtensionFromWebStoreAsync(input: storeExtId) { _ in
                                installingActiveStoreExtId = nil
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if isBusy {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.72)
                                        .frame(width: 11, height: 11)
                                } else {
                                    Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text(
                                    alreadyAdded
                                        ? (vm.isZh ? "已添加" : "Added")
                                        : (isBusy ? (vm.isZh ? "安装中…" : "Adding…") : (vm.isZh ? "添加插件" : "Add Extension"))
                                )
                                .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(
                                alreadyAdded
                                    ? Color.green
                                    : Color.white
                            )
                            .padding(.horizontal, 8.5)
                            .frame(height: 24)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        alreadyAdded
                                            ? Color.green.opacity(isTopDark ? 0.18 : 0.12)
                                            : Color(arkoHex: isTopDark ? "#0A84FF" : "#007AFF")
                                    )
                            )
                        }
                        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
                        .help(
                            alreadyAdded
                                ? (vm.isZh ? "该扩展已安装，点击查看管理" : "Extension already installed")
                                : (vm.isZh ? "一键从当前 Chrome 商店页面解包安装此插件" : "One-click install from this Chrome Web Store page")
                        )
                    }

                    // Default visible pinned toolbar extensions (up to `vm.inlineToolbarExtensionLimit` = 3)
                    ForEach(vm.visibleToolbarExtensions) { ext in
                        let nsImg = ArkoExtensionIconCache.shared.icon(for: ext)
                        let isPopupActive = vm.activeExtensionPopup?.extensionRecord.id == ext.id
                        let isExtHovered = hoveredToolbarExtId == ext.id
                        Button {
                            vm.siteControlsMenuOpen = false
                            vm.openExtensionActionPopup(ext)
                            vm.onLayoutChangeRequested?(false, false)
                        } label: {
                            Group {
                                if let nsImg {
                                    Image(nsImage: nsImg)
                                        .resizable()
                                        .interpolation(.high)
                                        .scaledToFit()
                                        .frame(width: 16, height: 16)
                                        .clipShape(RoundedRectangle(cornerRadius: 3.8, style: .continuous))
                                } else {
                                    Image(systemName: "puzzlepiece.extension.fill")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(fg.opacity(0.80))
                                }
                            }
                            .frame(width: 26, height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(
                                        isPopupActive
                                            ? fg.opacity(0.15)
                                            : (isExtHovered ? fg.opacity(isTopDark ? 0.10 : 0.065) : Color.clear)
                                    )
                            )
                        }
                        .buttonStyle(ArcPressableButtonStyle())
                        .onHover { inside in
                            hoveredToolbarExtId = inside ? ext.id : (hoveredToolbarExtId == ext.id ? nil : hoveredToolbarExtId)
                        }
                        .help("\(ext.name) (v\(ext.version))")
                        .contextMenu {
                            if ext.popupRelativePath != nil {
                                Button {
                                    vm.openExtensionActionPopup(ext)
                                } label: {
                                    Label(vm.isZh ? "打开插件面板" : "Open Extension Popup", systemImage: "macwindow")
                                }
                            }
                            if ext.optionsRelativePath != nil {
                                Button {
                                    vm.openExtensionOptionsPage(ext)
                                } label: {
                                    Label(vm.isZh ? "插件选项设置…" : "Extension Options…", systemImage: "slider.horizontal.3")
                                }
                            }
                            Button {
                                vm.toggleExtensionPinned(ext.id)
                            } label: {
                                Label(vm.isZh ? "从顶栏收起" : "Unpin from Toolbar", systemImage: "pin.slash")
                            }
                            Button {
                                vm.toggleExtensionEnabled(ext.id)
                            } label: {
                                Label(vm.isZh ? "停用此插件" : "Disable Extension", systemImage: "pause.circle")
                            }
                            Divider()
                            Button(role: .destructive) {
                                vm.removeExtension(ext.id)
                            } label: {
                                Label(vm.isZh ? "移除插件" : "Remove Extension", systemImage: "trash")
                            }
                            Divider()
                            Button {
                                vm.extensionsPopoverOpen = true
                            } label: {
                                Label(vm.isZh ? "显示全部与添加插件…" : "Show All & Add Extensions…", systemImage: "puzzlepiece.extension")
                            }
                        }
                    }

                    // Always-present Extensions & Overflow Trigger (`🧩` or `🧩 +N` when more extensions exist)
                    let overflowCount = vm.overflowExtensionsCount
                    Button {
                        vm.siteControlsMenuOpen = false
                        vm.extensionsPopoverOpen.toggle()
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: vm.extensionsPopoverOpen ? "puzzlepiece.extension.fill" : "puzzlepiece.extension")
                                .font(.system(size: 12.2, weight: .medium))
                                .foregroundStyle(fg.opacity(vm.extensionsPopoverOpen || extensionsTriggerHovered ? 0.94 : 0.74))

                            if overflowCount > 0 && !vm.visibleToolbarExtensions.isEmpty {
                                Text("+\(overflowCount)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(fg.opacity(0.84))
                            }
                        }
                        .padding(.horizontal, (overflowCount > 0 && !vm.visibleToolbarExtensions.isEmpty) ? 6.5 : 0)
                        .frame(minWidth: 26, minHeight: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(
                                    vm.extensionsPopoverOpen
                                        ? fg.opacity(isTopDark ? 0.16 : 0.10)
                                        : (extensionsTriggerHovered
                                            ? fg.opacity(isTopDark ? 0.10 : 0.065)
                                            : ((overflowCount > 0 && !vm.visibleToolbarExtensions.isEmpty)
                                                ? fg.opacity(isTopDark ? 0.06 : 0.04)
                                                : Color.clear))
                                )
                        )
                    }
                    .buttonStyle(ArcPressableButtonStyle())
                    .onHover { extensionsTriggerHovered = $0 }
                    .help(
                        overflowCount > 0 && !vm.visibleToolbarExtensions.isEmpty
                            ? (vm.isZh ? "展开其余 \(overflowCount) 个插件与添加管理" : "Show \(overflowCount) more extensions & add new")
                            : (vm.isZh ? "浏览器插件管理与添加" : "Browser Extensions & Chrome Web Store")
                    )
                    .popover(isPresented: $vm.extensionsPopoverOpen, arrowEdge: .bottom) {
                        ExtensionsQuickPopover(vm: vm)
                    }

                    // Dia Circular Profile Avatar Badge (Always visible right next to `Chat` pill)
                    Button {
                        vm.siteControlsMenuOpen = false
                        showTopProfilePopover.toggle()
                    } label: {
                        let prof = vm.profile(for: vm.activeSpace)
                        let initial = String(prof.name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
                        ZStack {
                            Circle()
                                .fill(
                                    showTopProfilePopover
                                        ? fg.opacity(0.16)
                                        : (isTopDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                                )
                                .frame(width: 21, height: 21)
                                .overlay {
                                    if prof.incognito || vm.activeSpace.incognito {
                                        Image(systemName: "eyeglasses")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(fg.opacity(0.86))
                                    } else if !prof.iconEmoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Text(prof.iconEmoji)
                                            .font(.system(size: 11.5))
                                    } else {
                                        Text(initial.isEmpty ? "P" : initial)
                                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                            .foregroundStyle(fg.opacity(0.85))
                                    }
                                }
                                .overlay(
                                    Circle().strokeBorder(fg.opacity(0.13), lineWidth: 0.75)
                                )
                        }
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                    }
                    .buttonStyle(ArcPressableButtonStyle())
                    .help(vm.isZh ? "当前档案：\(vm.profile(for: vm.activeSpace).name) · 点击切换 Profile" : "Profile: \(vm.profile(for: vm.activeSpace).name) · Click to switch Profile")
                    .popover(isPresented: $showTopProfilePopover, arrowEdge: .bottom) {
                        ArkoQuickProfilePopoverView(vm: vm) {
                            showTopProfilePopover = false
                        }
                    }

                    // Signature Dia Blue Bubble `Chat` Pill (`#0A84FF` / `#0088FF`)
                    diaBlueChatPillButton
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 38)
            .background {
                ZStack {
                    if hasSampledWebThemeColor, let hex = vm.activeTab?.themeHex {
                        Color(arkoHex: hex)
                    } else {
                        isTopDark
                            ? Color(red: 0.067, green: 0.067, blue: 0.075) // `#111113`
                            : Color.white
                    }
                    ArkoWindowDragArea()
                }
            }

            // Bottom 1px Crisp Hairline (loading progress sweeps inside the address bar pill)
            Rectangle()
                .fill(isTopDark ? Color.white.opacity(0.08) : Color.black.opacity(0.065))
                .frame(height: 1)
        }
        .ignoresSafeArea()
    }

    private var urlBarPillFill: Color {
        if hasSampledWebThemeColor {
            if urlBarHovered || vm.siteControlsMenuOpen {
                return isTopDark ? Color.white.opacity(0.125) : Color.black.opacity(0.075)
            }
            return isTopDark ? Color.white.opacity(0.085) : Color.black.opacity(0.048)
        }
        if isTopDark {
            return (urlBarHovered || vm.siteControlsMenuOpen)
                ? Color.white.opacity(0.105)
                : Color.white.opacity(0.075)
        }
        return (urlBarHovered || vm.siteControlsMenuOpen)
            ? Color(red: 0.922, green: 0.927, blue: 0.937) // `#EBECF0`
            : Color(red: 0.945, green: 0.949, blue: 0.957) // `#F1F2F4`
    }

    @ViewBuilder
    private var breadcrumbAddressBar: some View {
        let parts = diaURLDisplayParts
        let activeTabId = vm.activeTab?.id
        let activeSlot = activeTabId.map { vm.tabSlot(for: $0) }
        let isBarLoading = activeSlot?.isLoading ?? false
        let barRawProgress = activeSlot?.progress ?? 0.0
        let isWebTab = vm.activeTab.map { !ArkoBrowserViewModel.isInternalURL($0.url) } ?? false
        let isEditingInPlace = vm.commandBarOpen && !vm.commandBarCreatesNewTab
        let isThisBarActive = !vm.preferences.compactTopBar && (
            (isEmbeddedUnderHorizontalTabs && vm.preferences.layoutMode == .horizontal) ||
            (!isEmbeddedUnderHorizontalTabs && vm.preferences.layoutMode == .vertical)
        )
        let probeSignature = "\(vm.preferences.layoutMode.rawValue)-\(vm.preferences.sidebarCollapsed)-\(Int(vm.preferences.sidebarWidth))-\(vm.isAISidebarDocked)-\(Int(vm.preferences.aiSidebarWidth))-\(vm.activeSplitView.enabled)-\(vm.pinnedToolbarExtensions.count)"

        HStack(spacing: 4) {
            Button {
                vm.siteControlsMenuOpen = false
                vm.openCommandBar(forNewTab: false)
            } label: {
                HStack(spacing: 6) {
                    if parts.isPlaceholder {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isTopDark ? Color(white: 0.46) : Color(white: 0.56))
                            .frame(width: 15, alignment: .center)
                        Text(parts.pathSuffix)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(isTopDark ? Color(white: 0.48) : Color(white: 0.56))
                            .lineLimit(1)
                    } else {
                        let rawURL = vm.activeTab?.url ?? ""
                        if ArkoBrowserViewModel.isChatURL(rawURL) {
                            ArkoChatBubbleShape()
                                .fill(Color(arkoHex: "#0A84FF"))
                                .frame(width: 11.5, height: 11.5)
                        } else if rawURL.lowercased().hasPrefix("http://") && !vm.isCurrentSiteLocalhost {
                            Image(systemName: "lock.open")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(fg.opacity(0.45))
                        }

                        // `wexplore.world/auth/login` — bold/medium domain concatenated directly with muted `/path`
                        HStack(spacing: 0) {
                            Text(parts.domain)
                                .font(.system(size: 13, weight: .medium))
                                .tracking(-0.08)
                                .foregroundStyle(fg)
                                .lineLimit(1)
                                .layoutPriority(1)

                            if !parts.pathSuffix.isEmpty {
                                Text(parts.pathSuffix)
                                    .font(.system(size: 13, weight: .regular))
                                    .tracking(-0.05)
                                    .foregroundStyle(
                                        isTopDark
                                            ? Color.white.opacity(0.45)
                                            : Color(red: 0.557, green: 0.565, blue: 0.592) // `#8E9097`
                                    )
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if activeZoomPercent != 100 {
                Button {
                    vm.resetZoom()
                } label: {
                    Text("\(activeZoomPercent)%")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(fg.opacity(0.8))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(fg.opacity(0.09)))
                }
                .buttonStyle(.plain)
                .help(vm.isZh ? "恢复 100% 缩放 (⌘0)" : "Reset zoom to 100% (⌘0)")
            }

            // Dia Inline Right Action Icons (`Bookmark` · `Split View` · `Copy Link` · `Site Controls`)
            if isWebTab {
                HStack(spacing: 2) {
                    inlineAddressIcon(
                        vm.isCurrentTabBookmarked ? "bookmark.fill" : "bookmark",
                        tint: vm.isCurrentTabBookmarked ? Color(arkoHex: "#F59E0B") : nil,
                        help: vm.isZh ? "收藏网页 (⌘D)" : "Bookmark (⌘D)"
                    ) {
                        vm.toggleBookmarkCurrentPage()
                    }

                    inlineAddressIcon(
                        "rectangle.split.2x1",
                        tint: vm.activeSplitView.enabled ? Color(arkoHex: vm.effectiveSpaceHex) : nil,
                        isActive: vm.activeSplitView.enabled,
                        help: vm.isZh ? "左右并排分屏 (⌃⇧\\)" : "Split View (⌃⇧\\)"
                    ) {
                        vm.siteControlsMenuOpen = false
                        vm.toggleSplitView()
                    }

                    inlineAddressIcon(
                        copiedTopURL ? "checkmark" : "link",
                        tint: copiedTopURL ? .green : nil,
                        help: vm.isZh ? "复制链接 (⇧⌘C)" : "Copy Link (⇧⌘C)"
                    ) {
                        if let u = vm.activeTab?.url {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(u, forType: .string)
                            copiedTopURL = true
                            vm.showToast(vm.isZh ? "🔗 已复制链接" : "🔗 Copied Link")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                                copiedTopURL = false
                            }
                        }
                    }

                    siteControlsTriggerButton(isThisBarActive: isThisBarActive, probeSignature: probeSignature)
                }
            } else if urlBarHovered || vm.activeSplitView.enabled {
                inlineAddressIcon(
                    "rectangle.split.2x1",
                    tint: vm.activeSplitView.enabled ? Color(arkoHex: vm.effectiveSpaceHex) : nil,
                    isActive: vm.activeSplitView.enabled,
                    help: vm.isZh ? "左右并排分屏 (⌃⇧\\)" : "Split View (⌃⇧\\)"
                ) {
                    vm.toggleSplitView()
                }
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, 5)
        .frame(maxWidth: .infinity)
        .frame(height: 29)
        .opacity(isEditingInPlace ? 0.0 : 1.0)
        .allowsHitTesting(!isEditingInPlace)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isEditingInPlace ? Color.clear : urlBarPillFill)
                ArkoFluorescentAddressProgressOverlay(
                    tabId: activeTabId,
                    isLoading: isBarLoading,
                    rawProgress: barRawProgress,
                    isDark: isTopDark,
                    cornerRadius: 8
                )
            }
        )
        .background(
            OmniboxAnchorProbeView(
                isActiveAnchor: isThisBarActive,
                layoutSignature: probeSignature
            ) { rect in
                vm.omniboxAnchorRect = rect
            }
        )
        .onHover { inside in
            urlBarHovered = inside
        }
    }

    @ViewBuilder
    private func siteControlsTriggerButton(isThisBarActive: Bool, probeSignature: String) -> some View {
        let isOpen = vm.siteControlsMenuOpen
        Button {
            withAnimation(.spring(response: 0.16, dampingFraction: 0.90)) {
                vm.siteControlsMenuOpen.toggle()
            }
        } label: {
            ArkoSiteControlsSlidersIcon(
                color: isOpen ? fg.opacity(0.95) : fg.opacity(0.64),
                size: 13.5
            )
            .frame(width: 24, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(
                        isOpen
                            ? (isTopDark ? Color.white.opacity(0.18) : Color.black.opacity(0.11))
                            : Color.clear
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ArcPressableButtonStyle())
        .help(vm.isZh ? "页面控制与隐私设置" : "Page Controls & Site Settings")
        .background(
            OmniboxAnchorProbeView(
                isActiveAnchor: isThisBarActive,
                layoutSignature: "site-ctrl-\(probeSignature)"
            ) { rect in
                vm.siteControlsAnchorRect = rect
            }
        )
    }

    @ViewBuilder
    private func inlineAddressIcon(
        _ symbol: String,
        tint: Color? = nil,
        isActive: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        InlineAddressActionButton(
            symbol: symbol,
            fg: fg,
            isTopDark: isTopDark,
            tint: tint,
            isActive: isActive,
            help: help,
            action: action
        )
    }

    @ViewBuilder
    private var diaBlueChatPillButton: some View {
        let isOpen = vm.preferences.aiSidebarOpen
        let blueHex = isTopDark ? "#0A84FF" : "#0088FF"
        let pillBg: Color = {
            if isOpen {
                return Color(arkoHex: blueHex).opacity(isTopDark ? 0.22 : 0.12)
            }
            if chatPillHovered {
                return isTopDark ? Color.white.opacity(0.16) : Color(red: 0.898, green: 0.910, blue: 0.925)
            }
            return isTopDark ? Color.white.opacity(0.10) : Color(red: 0.945, green: 0.953, blue: 0.961)
        }()
        let textCol: Color = {
            if isOpen {
                return isTopDark ? Color(arkoHex: "#64D2FF") : Color(arkoHex: "#0066CC")
            }
            return fg
        }()

        Button {
            vm.toggleAISidebar()
        } label: {
            HStack(spacing: 5.5) {
                ArkoChatBubbleShape()
                    .fill(Color(arkoHex: blueHex))
                    .frame(width: 13, height: 13)
                Text("Chat")
                    .font(.system(size: 12.5, weight: .medium))
                    .tracking(-0.1)
                    .foregroundStyle(textCol)
            }
            .padding(.horizontal, 10)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(pillBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isOpen ? Color(arkoHex: blueHex).opacity(isTopDark ? 0.40 : 0.25) : Color.clear,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.96))
        .onHover { chatPillHovered = $0 }
        .help(vm.isZh ? "切换右侧对话侧栏 (⌘E)" : "Toggle Chat Sidebar (⌘E)")
        .padding(.leading, 2)
    }

    private var diaURLDisplayParts: (domain: String, pathSuffix: String, isPlaceholder: Bool) {
        guard let tab = vm.activeTab, !tab.url.isEmpty, tab.url != "arko://newtab" else {
            return (
                domain: "",
                pathSuffix: vm.isZh ? "搜索网页、输入网址，或直接提问…" : "Search, enter a URL, or ask anything…",
                isPlaceholder: true
            )
        }
        if ArkoBrowserViewModel.isChatURL(tab.url) {
            let suffix = tab.title.isEmpty ? (vm.isZh ? "/对话" : "/chat") : "/\(tab.title)"
            return (
                domain: "Arko",
                pathSuffix: suffix,
                isPlaceholder: false
            )
        }
        return Self.formatURLDomainAndPath(tab.url)
    }

    static func formatURLDomainAndPath(_ rawURL: String) -> (domain: String, pathSuffix: String, isPlaceholder: Bool) {
        guard let parsed = URL(string: rawURL), let rawHost = parsed.host, !rawHost.isEmpty else {
            let stripped = ArkoBrowserViewModel.stripDisplayProtocol(rawURL)
            if let slashIdx = stripped.firstIndex(of: "/") {
                let dom = String(stripped[..<slashIdx])
                let rest = String(stripped[slashIdx...])
                return (domain: dom, pathSuffix: rest == "/" ? "" : rest, isPlaceholder: false)
            }
            return (domain: stripped.isEmpty ? rawURL : stripped, pathSuffix: "", isPlaceholder: false)
        }
        let cleanHost = rawHost.lowercased().hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        let domainWithPort: String
        if let port = parsed.port {
            domainWithPort = "\(cleanHost):\(port)"
        } else {
            domainWithPort = cleanHost
        }

        var suffix = ""
        if !parsed.path.isEmpty && parsed.path != "/" {
            suffix += parsed.path.removingPercentEncoding ?? parsed.path
        }
        if let query = parsed.query, !query.isEmpty {
            if suffix.isEmpty { suffix = "/" }
            suffix += "?\(query.removingPercentEncoding ?? query)"
        }
        if let fragment = parsed.fragment, !fragment.isEmpty {
            if suffix.isEmpty { suffix = "/" }
            suffix += "#\(fragment.removingPercentEncoding ?? fragment)"
        }
        return (domain: domainWithPort, pathSuffix: suffix, isPlaceholder: false)
    }
}

private struct InlineAddressActionButton: View {
    let symbol: String
    let fg: Color
    let isTopDark: Bool
    var tint: Color? = nil
    var isActive: Bool = false
    let help: String
    let action: () -> Void

    @State private var hovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tint ?? (hovered || isActive ? fg.opacity(0.92) : fg.opacity(0.60)))
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(
                            isActive
                                ? (tint ?? fg).opacity(isTopDark ? 0.18 : 0.11)
                                : (hovered ? (isTopDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)) : Color.clear)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ArcPressableButtonStyle())
        .onHover { hovered = $0 }
        .help(help)
    }
}

// MARK: - 3. Arc-Style Floating Find-in-Page Pill (`⌘F` · Zero Viewport Reflow)

struct ArkoFindBarView: View {
    @Bindable var vm: ArkoBrowserViewModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField(vm.isZh ? "在页面中查找…" : "Find in page…", text: $vm.findQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .frame(minWidth: 140)
                .focused($focused)
                .onSubmit {
                    vm.runFindInPage(forward: true)
                }
                .onChange(of: vm.findQuery) { _, _ in
                    vm.runFindInPage(forward: true)
                }
                .onExitCommand {
                    vm.closeFindBar()
                }

            if let matched = vm.findMatched, !vm.findQuery.isEmpty {
                Text(matched
                    ? (vm.findMatchCount > 0 ? "\(max(1, vm.findActiveOrdinal)) / \(vm.findMatchCount)" : (vm.isZh ? "已匹配" : "Match"))
                    : (vm.isZh ? "0 项匹配" : "0/0")
                )
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(matched ? Color.secondary : Color.red)
            }

            Divider().frame(height: 14)

            Button { vm.runFindInPage(forward: false) } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("⇧⌘G")

            Button { vm.runFindInPage(forward: true) } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("⌘G")

            Button { vm.closeFindBar() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.22), radius: 14, y: 5)
        .ignoresSafeArea()
        .onAppear {
            requestFindFieldFocus()
        }
        .onChange(of: vm.findFocusGeneration) { _, _ in
            requestFindFieldFocus()
        }
    }

    private func requestFindFieldFocus() {
        focused = false
        DispatchQueue.main.async {
            focused = true
            if !vm.findQuery.isEmpty {
                DispatchQueue.main.async {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            }
        }
    }
}

// MARK: - 4. Internal Surface Host (`arko://chat/<id>`) — `ArkoNewTabSurfaceView` lives in `OmniboxAndNewTabViews.swift`

struct ArkoChatSurfaceView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let threadId: String?

    var body: some View {
        ArkoConversationPanel(vm: vm, explicitThreadId: threadId, isFullTab: true)
            .background(vm.effectiveIsDark ? Color(red: 0.098, green: 0.098, blue: 0.106) : Color(red: 0.980, green: 0.980, blue: 0.984))
            .ignoresSafeArea()
    }
}
