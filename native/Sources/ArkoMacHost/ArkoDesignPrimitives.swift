import AppKit
import CryptoKit
import Foundation
import SwiftUI
import ArkoBrowserCore

// MARK: - 1. Native Window Drag Handle (`app-drag` parity with double-click zoom)

@MainActor
private final class WindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }
    override var fittingSize: NSSize { .zero }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.performZoom(nil)
            return
        }
        window?.performDrag(with: event)
    }
}

struct ArkoWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = WindowDragNSView(frame: .zero)
        v.wantsLayer = false
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

// MARK: - 2. Tactile Arc/Dia Pressable Button Styles & Hover Toolbar Buttons

struct ArcPressableButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(.spring(response: 0.16, dampingFraction: 0.82), value: configuration.isPressed)
    }
}

/// Crisp Retina 2-Track Page Controls Sliders Glyph (`1:1` Dia URL Bar Site Controls Icon).
struct ArkoSiteControlsSlidersIcon: View {
    var color: Color
    var size: CGFloat = 13.5

    var body: some View {
        Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let lineW: CGFloat = 1.3
            let r: CGFloat = 1.95
            let y1 = (h * 0.31).rounded(.toNearestOrEven)
            let y2 = (h * 0.69).rounded(.toNearestOrEven)
            let xLeft: CGFloat = 1.2
            let xRight: CGFloat = w - 1.2
            let cx1 = w * 0.37
            let cx2 = w * 0.65

            var tracks = Path()
            if cx1 - r - 0.6 > xLeft {
                tracks.move(to: CGPoint(x: xLeft, y: y1))
                tracks.addLine(to: CGPoint(x: cx1 - r - 0.3, y: y1))
            }
            if cx1 + r + 0.3 < xRight {
                tracks.move(to: CGPoint(x: cx1 + r + 0.3, y: y1))
                tracks.addLine(to: CGPoint(x: xRight, y: y1))
            }
            if cx2 - r - 0.3 > xLeft {
                tracks.move(to: CGPoint(x: xLeft, y: y2))
                tracks.addLine(to: CGPoint(x: cx2 - r - 0.3, y: y2))
            }
            if cx2 + r + 0.6 < xRight {
                tracks.move(to: CGPoint(x: cx2 + r + 0.3, y: y2))
                tracks.addLine(to: CGPoint(x: xRight, y: y2))
            }
            ctx.stroke(tracks, with: .color(color), style: StrokeStyle(lineWidth: lineW, lineCap: .round))

            let knob1 = Path(ellipseIn: CGRect(x: cx1 - r, y: y1 - r, width: r * 2, height: r * 2))
            let knob2 = Path(ellipseIn: CGRect(x: cx2 - r, y: y2 - r, width: r * 2, height: r * 2))
            ctx.stroke(knob1, with: .color(color), lineWidth: 1.25)
            ctx.stroke(knob2, with: .color(color), lineWidth: 1.25)
        }
        .frame(width: size, height: size)
    }
}

struct ArkoHoverIconButton: View {
    let systemName: String
    var size: CGFloat = 13.5
    var boxSize: CGFloat = 28
    var cornerRadius: CGFloat = 7
    var weight: Font.Weight = .medium
    var isDark: Bool = true
    var enabled: Bool = true
    var isActive: Bool = false
    var activeTint: Color? = nil
    var isSpinning: Bool = false
    var helpText: String = ""
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        let baseFg = isDark ? Color(white: 0.86) : Color(white: 0.24)
        let hoverFg = isDark ? Color.white : Color(white: 0.06)
        let resolvedFg: Color = {
            if !enabled {
                return baseFg.opacity(0.28)
            }
            if let activeTint, isActive {
                return activeTint
            }
            return (hovered || isActive) ? hoverFg : baseFg
        }()
        let bgFill: Color = {
            guard enabled else { return .clear }
            if isActive {
                if let activeTint {
                    return activeTint.opacity(isDark ? 0.16 : 0.12)
                }
                return isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)
            }
            if hovered {
                return isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
            }
            return .clear
        }()

        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(resolvedFg)
                .contentTransition(.symbolEffect(.replace))
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(
                    isSpinning
                        ? .linear(duration: 0.85).repeatForever(autoreverses: false)
                        : .default,
                    value: isSpinning
                )
                .frame(width: boxSize, height: boxSize)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(bgFill)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ArcPressableButtonStyle(pressedScale: 0.94))
        .disabled(!enabled)
        .onHover { inside in
            hovered = inside
        }
        .help(helpText)
    }
}

/// Sleek Dia-style minimal circular arc loading spinner (replaces clunky 8-spoke AppKit gear ProgressView).
struct ArkoMinimalSpinner: View {
    var size: CGFloat = 13.5
    var lineWidth: CGFloat = 1.6
    var color: Color = .secondary.opacity(0.72)

    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.14, to: 0.82)
            .stroke(
                color,
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(
                .linear(duration: 0.78).repeatForever(autoreverses: false),
                value: spinning
            )
            .onAppear {
                spinning = true
            }
    }
}

// MARK: - 3. Signature Dia Blue Bubble Glyph & Arko Architectural "A" Vector Mark (`AppIcon.tsx` 1:1)

struct ArkoChatBubbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16.0
        let sy = rect.height / 16.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var p = Path()
        p.move(to: pt(8.0, 1.75))
        p.addCurve(to: pt(1.25, 7.65), control1: pt(4.272, 1.75), control2: pt(1.25, 4.39))
        p.addCurve(to: pt(3.305, 11.88), control1: pt(1.25, 9.31), control2: pt(2.036, 10.81))
        p.addCurve(to: pt(2.185, 14.12), control1: pt(3.165, 12.70), control2: pt(2.775, 13.54))
        p.addCurve(to: pt(2.475, 14.77), control1: pt(2.02, 14.34), control2: pt(2.18, 14.78))
        p.addCurve(to: pt(6.065, 13.62), control1: pt(3.855, 14.71), control2: pt(5.155, 14.23))
        p.addCurve(to: pt(8.0, 13.85), control1: pt(6.675, 13.77), control2: pt(7.325, 13.85))
        p.addCurve(to: pt(14.75, 7.95), control1: pt(11.728, 13.85), control2: pt(14.75, 11.21))
        p.addCurve(to: pt(8.0, 1.75), control1: pt(14.75, 4.55), control2: pt(11.728, 1.75))
        p.closeSubpath()
        return p
    }
}

/// Exact geometric ribbon "A" silhouette ported from `src/renderer/src/components/AppIcon.tsx` (`ARKO_MARK_PATH`).
struct ArkoArchitecturalMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Original viewBox mark bounds roughly span [200..824, 195..805] inside 1024x1024
        let originX: CGFloat = 196.0
        let originY: CGFloat = 192.0
        let span: CGFloat = 632.0
        let sx = rect.width / span
        let sy = rect.height / span
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - originX) * sx, y: rect.minY + (y - originY) * sy)
        }

        var p = Path()
        // Outer arch silhouette
        p.move(to: pt(214, 726))
        p.addCurve(to: pt(512, 204), control1: pt(242, 482), control2: pt(322, 204))
        p.addCurve(to: pt(810, 726), control1: pt(702, 204), control2: pt(782, 482))
        p.addCurve(to: pt(730, 792), control1: pt(816, 774), control2: pt(780, 800))
        p.addCurve(to: pt(652, 762), control1: pt(704, 788), control2: pt(678, 776))
        p.addLine(to: pt(400, 628))
        p.addQuadCurve(to: pt(383, 637), control: pt(385, 620))
        p.addLine(to: pt(376, 728))
        p.addCurve(to: pt(308, 794), control1: pt(372, 769), control2: pt(348, 794))
        p.addLine(to: pt(280, 794))
        p.addCurve(to: pt(214, 726), control1: pt(235, 794), control2: pt(208, 768))
        p.closeSubpath()

        // Inner counter cutout (rendered with `FillStyle(eoFill: true)`)
        p.move(to: pt(512, 358))
        p.addCurve(to: pt(401, 492), control1: pt(450, 358), control2: pt(415, 426))
        p.addQuadCurve(to: pt(413, 519), control: pt(397, 510))
        p.addLine(to: pt(617, 627))
        p.addQuadCurve(to: pt(631, 617), control: pt(634, 636))
        p.addCurve(to: pt(512, 358), control1: pt(610, 472), control2: pt(574, 358))
        p.closeSubpath()
        return p
    }
}

/// Calm Tonal Monochrome or Full-Brand Arko Tile Emblem (`1:1` with `<AppIcon monochrome />` in `NewTabView.tsx`).
struct ArkoCalmBrandEmblemView: View {
    let size: CGFloat
    let isDark: Bool
    var monochrome: Bool = true

    var body: some View {
        let radius = size * 0.245
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    monochrome
                        ? LinearGradient(
                            colors: isDark
                                ? [Color(red: 0.157, green: 0.157, blue: 0.184), Color(red: 0.114, green: 0.114, blue: 0.137)]
                                : [Color.white, Color(red: 0.953, green: 0.953, blue: 0.965)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        : LinearGradient(
                            colors: [
                                Color(arkoHex: "#9668FF"),
                                Color(arkoHex: "#6B53FF"),
                                Color(arkoHex: "#4B44E2"),
                                Color(arkoHex: "#29248F")
                            ],
                            startPoint: .topTrailing,
                            endPoint: .bottomLeading
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            monochrome
                                ? (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08))
                                : Color.white.opacity(0.28),
                            lineWidth: max(0.8, size * 0.014)
                        )
                )
                .shadow(
                    color: .black.opacity(isDark ? 0.38 : 0.09),
                    radius: size * 0.18,
                    y: size * 0.07
                )

            ArkoArchitecturalMarkShape()
                .fill(
                    monochrome
                        ? LinearGradient(
                            colors: isDark
                                ? [Color.white, Color(white: 0.78)]
                                : [Color(red: 0.094, green: 0.094, blue: 0.106), Color(red: 0.32, green: 0.32, blue: 0.36)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        : LinearGradient(
                            colors: [.white, Color(red: 0.86, green: 0.90, blue: 1.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                    style: FillStyle(eoFill: true)
                )
                .shadow(color: .black.opacity(isDark ? 0.35 : 0.12), radius: size * 0.06, y: size * 0.03)
                .padding(size * 0.19)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 4. High-DPI Native Favicon Cache + Brand Tint Extractor (`FaviconIcon.tsx` + `favicon-utils.ts` parity)

struct FaviconBrandTint: Codable, Sendable, Equatable {
    let r: Double
    let g: Double
    let b: Double
    let isVibrant: Bool
    let isOpaqueBrand: Bool

    init(r: Double, g: Double, b: Double, isVibrant: Bool, isOpaqueBrand: Bool = false) {
        self.r = r
        self.g = g
        self.b = b
        self.isVibrant = isVibrant
        self.isOpaqueBrand = isOpaqueBrand
    }
}

@MainActor
final class ArkoFaviconCache {
    static let shared = ArkoFaviconCache()

    private var memoryImages: [String: NSImage] = [:]
    private var memoryInsertionOrder: [String] = []
    private var brandTints: [String: FaviconBrandTint] = [:]
    private var knownDiskFilenames: Set<String> = []
    private var missingOnDiskKeys: Set<String> = []
    private var failedKeys: [String: Date] = [:]
    private var inFlightTasks: [String: Task<Void, Never>] = [:]
    private var activeNetworkFetchCount: Int = 0
    private var networkSlotWaiters: [CheckedContinuation<Void, Never>] = []
    private let maxConcurrentNetworkFetches: Int = 6
    private var brandTintSaveWorkItem: DispatchWorkItem?

    private let cacheDir: URL
    private let brandTintsManifestURL: URL
    private let networkSession: URLSession
    private let fastPreloadSession: URLSession

    private init() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = caches.appendingPathComponent("Arko/Favicons", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheDir = dir
        self.brandTintsManifestURL = dir.appendingPathComponent("brand-tints-v1.json")

        if let files = try? fm.contentsOfDirectory(atPath: dir.path) {
            self.knownDiskFilenames = Set(files.filter { $0.hasSuffix(".png") })
        }
        if let manifestData = try? Data(contentsOf: self.brandTintsManifestURL),
           let decoded = try? JSONDecoder().decode([String: FaviconBrandTint].self, from: manifestData) {
            self.brandTints = decoded
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4.0
        cfg.timeoutIntervalForResource = 5.5
        cfg.httpMaximumConnectionsPerHost = 6
        self.networkSession = URLSession(configuration: cfg)

        let preloadCfg = URLSessionConfiguration.ephemeral
        preloadCfg.timeoutIntervalForRequest = 2.4
        preloadCfg.timeoutIntervalForResource = 3.2
        preloadCfg.httpMaximumConnectionsPerHost = 6
        self.fastPreloadSession = URLSession(configuration: preloadCfg)
    }

    static func registrableHost(for rawURL: String) -> String? {
        ArkoNativeImporter.registrableHostKey(for: rawURL)
    }

    static func cacheKey(explicitFaviconURL: String?, pageURL: String) -> String {
        ArkoNativeImporter.faviconCacheKey(explicitFaviconURL: explicitFaviconURL, pageURL: pageURL)
    }

    /// Pure O(1) memory-only lookup safe for 120Hz SwiftUI `View.body` evaluation (zero disk I/O or bitmap sampling!).
    func memoryImage(forKey key: String) -> NSImage? {
        memoryImages[key]
    }

    func cachedImage(forKey key: String) -> NSImage? {
        memoryImages[key]
    }

    func cachedBrandTint(forKey key: String) -> FaviconBrandTint? {
        brandTints[key]
    }

    /// Releases all in-memory decoded favicon bitmaps under macOS memory pressure (disk cache & manifest remain warm).
    func purgeMemoryCache() {
        memoryImages.removeAll()
        memoryInsertionOrder.removeAll()
        if failedKeys.count > 256 {
            failedKeys.removeAll()
        }
        if missingOnDiskKeys.count > 512 {
            missingOnDiskKeys.removeAll()
        }
    }

    private struct DecodedFaviconBitmap: Sendable {
        let cgImage: CGImage?
        let fallbackData: Data?
        let pointSize: CGFloat

        nonisolated func makeNSImageForSampling() -> NSImage? {
            if let cgImage {
                return NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
            }
            if let fallbackData, let img = NSImage(data: fallbackData), img.size.width > 1 {
                return img
            }
            return nil
        }

        @MainActor
        func makeNSImage() -> NSImage? {
            if let cgImage {
                return NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
            }
            if let fallbackData, let img = NSImage(data: fallbackData), img.size.width > 1 {
                return img
            }
            return nil
        }
    }

    private struct WarmedFaviconEntry: Sendable {
        let key: String
        let filename: String
        let bitmap: DecodedFaviconBitmap
        let sampledTint: FaviconBrandTint?
    }

    /// Decodes compressed PNG/ICO/WebP bytes completely off-main-thread into an eager BGRA8888 `CGImage`
    /// (`Sendable` across macOS 15 Swift 6.0 & macOS 26 Swift 6.2) so `NSImage` first-paint CoreAnimation commit
    /// takes 0 µs on `@MainActor` and drops compressed `NSData`!
    nonisolated private static func decodeEagerBitmap(from data: Data, pointSize: CGFloat = 32.0) -> DecodedFaviconBitmap? {
        guard !data.isEmpty else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let src = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(pointSize * 2.0)
            ]
            if let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary),
               cgImg.width > 1, cgImg.height > 1 {
                return DecodedFaviconBitmap(cgImage: cgImg, fallbackData: nil, pointSize: pointSize)
            }
            if let cgImg = CGImageSourceCreateImageAtIndex(src, 0, options as CFDictionary),
               cgImg.width > 1, cgImg.height > 1 {
                return DecodedFaviconBitmap(cgImage: cgImg, fallbackData: nil, pointSize: pointSize)
            }
        }
        if let fallback = NSImage(data: data), fallback.size.width > 1 {
            return DecodedFaviconBitmap(cgImage: nil, fallbackData: data, pointSize: pointSize)
        }
        return nil
    }

    /// Pre-populates in-memory `NSImage` entries asynchronously off `@MainActor` (active Space prioritized at `.userInitiated`,
    /// remaining Spaces & bookmarks at `.utility`) so startup never blocks `applicationDidFinishLaunching` on disk I/O!
    func hydrateFromDiskForStartup(
        activeSpaceTabs: [ArkoTabRecord],
        allTabs: [ArkoTabRecord],
        bookmarks: [ArkoBookmarkRecord]
    ) {
        var priorityDiskItems: [(key: String, filename: String, fileURL: URL, needsTintSample: Bool)] = []
        var pendingDiskItems: [(key: String, filename: String, fileURL: URL, needsTintSample: Bool)] = []
        var seenKeys = Set(memoryImages.keys)

        for tab in activeSpaceTabs {
            guard priorityDiskItems.count < 48 else { break }
            guard !tab.url.isEmpty, tab.url != "arko://newtab", !tab.url.hasPrefix("arko://") else { continue }
            let key = Self.cacheKey(explicitFaviconURL: tab.faviconURL, pageURL: tab.url)
            guard seenKeys.insert(key).inserted else { continue }
            let filename = Self.diskFilename(forKey: key)
            guard knownDiskFilenames.contains(filename) else { continue }
            priorityDiskItems.append((key, filename, cacheDir.appendingPathComponent(filename), brandTints[key] == nil))
        }

        for tab in allTabs {
            guard pendingDiskItems.count < 320 else { break }
            guard !tab.url.isEmpty, tab.url != "arko://newtab", !tab.url.hasPrefix("arko://") else { continue }
            let key = Self.cacheKey(explicitFaviconURL: tab.faviconURL, pageURL: tab.url)
            guard seenKeys.insert(key).inserted else { continue }
            let filename = Self.diskFilename(forKey: key)
            guard knownDiskFilenames.contains(filename) else { continue }
            pendingDiskItems.append((key, filename, cacheDir.appendingPathComponent(filename), brandTints[key] == nil))
        }
        for bm in bookmarks.prefix(96) {
            guard pendingDiskItems.count < 360 else { break }
            let key = Self.cacheKey(explicitFaviconURL: bm.faviconURL, pageURL: bm.url)
            guard seenKeys.insert(key).inserted else { continue }
            let filename = Self.diskFilename(forKey: key)
            guard knownDiskFilenames.contains(filename) else { continue }
            pendingDiskItems.append((key, filename, cacheDir.appendingPathComponent(filename), brandTints[key] == nil))
        }

        func warmBatchAsync(
            _ items: [(key: String, filename: String, fileURL: URL, needsTintSample: Bool)],
            priority: TaskPriority
        ) {
            guard !items.isEmpty else { return }
            Task.detached(priority: priority) {
                var loadedBatch: [WarmedFaviconEntry] = []
                loadedBatch.reserveCapacity(items.count)
                for item in items {
                    guard let rawDisk = try? Data(contentsOf: item.fileURL), !rawDisk.isEmpty else { continue }
                    let data: Data
                    var sampled: FaviconBrandTint? = nil
                    if Self.isAlreadyNormalizedPNG(rawDisk) {
                        data = rawDisk
                    } else if let (upgraded, upgradedTint) = Self.normalizeAndPersistImageBytes(rawDisk, to: item.fileURL) {
                        data = upgraded
                        if item.needsTintSample {
                            sampled = upgradedTint
                        }
                    } else {
                        data = rawDisk
                    }
                    guard let decodedBitmap = Self.decodeEagerBitmap(from: data) else { continue }
                    if item.needsTintSample && sampled == nil,
                       let sampleImg = decodedBitmap.makeNSImageForSampling() {
                        sampled = Self.sampleBrandTint(from: sampleImg)
                    }
                    loadedBatch.append(
                        WarmedFaviconEntry(
                            key: item.key,
                            filename: item.filename,
                            bitmap: decodedBitmap,
                            sampledTint: sampled
                        )
                    )
                }
                guard !loadedBatch.isEmpty else { return }
                let finalizedBatch = loadedBatch
                await MainActor.run {
                    let cache = ArkoFaviconCache.shared
                    var didSampleNewTint = false
                    for entry in finalizedBatch {
                        guard cache.memoryImages[entry.key] == nil,
                              let image = entry.bitmap.makeNSImage()
                        else { continue }
                        let tint = cache.brandTints[entry.key]
                            ?? entry.sampledTint
                            ?? FaviconBrandTint(r: 0.5, g: 0.5, b: 0.55, isVibrant: false)
                        if entry.sampledTint != nil { didSampleNewTint = true }
                        cache.recordMemoryEntry(
                            image,
                            tint: tint,
                            forKey: entry.key,
                            filename: entry.filename,
                            persistManifest: false
                        )
                    }
                    if didSampleNewTint {
                        cache.scheduleBrandTintsManifestSave()
                    }
                }
            }
        }

        warmBatchAsync(priorityDiskItems, priority: .userInitiated)
        warmBatchAsync(pendingDiskItems, priority: .utility)
    }

    private func acquireNetworkFetchSlot() async {
        if activeNetworkFetchCount < maxConcurrentNetworkFetches {
            activeNetworkFetchCount += 1
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            networkSlotWaiters.append(cont)
        }
    }

    private func releaseNetworkFetchSlot() {
        if !networkSlotWaiters.isEmpty {
            let next = networkSlotWaiters.removeFirst()
            next.resume()
        } else {
            activeNetworkFetchCount = max(0, activeNetworkFetchCount - 1)
        }
    }

    func loadImage(explicitFaviconURL: String?, pageURL: String) async -> NSImage? {
        let key = Self.cacheKey(explicitFaviconURL: explicitFaviconURL, pageURL: pageURL)
        if let mem = memoryImages[key] {
            return mem
        }
        if let failedAt = failedKeys[key], Date().timeIntervalSince(failedAt) < 300 {
            return nil
        }
        if let existingTask = inFlightTasks[key] {
            await existingTask.value
            return memoryImages[key]
        }

        let filename = Self.diskFilename(forKey: key)
        let shouldCheckDisk = knownDiskFilenames.contains(filename) && !missingOnDiskKeys.contains(key)
        let diskURL = cacheDir.appendingPathComponent(filename)
        let existingTint = brandTints[key]
        let session = self.networkSession

        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            defer { self.inFlightTasks.removeValue(forKey: key) }

            // 0. Check disk cache off the main thread (decoding eager BGRA8888 bitmap off `@MainActor`!)
            if shouldCheckDisk {
                let diskLoaded: (DecodedFaviconBitmap, FaviconBrandTint)? = await Task.detached(priority: .utility) {
                    guard let rawDisk = try? Data(contentsOf: diskURL), !rawDisk.isEmpty else {
                        return nil
                    }
                    let resolvedData: Data
                    var resolvedTint = existingTint
                    if !Self.isAlreadyNormalizedPNG(rawDisk),
                       let (upgraded, upgradedTint) = Self.normalizeAndPersistImageBytes(rawDisk, to: diskURL) {
                        resolvedData = upgraded
                        if resolvedTint == nil { resolvedTint = upgradedTint }
                    } else {
                        resolvedData = rawDisk
                    }
                    guard let bitmap = Self.decodeEagerBitmap(from: resolvedData) else {
                        return nil
                    }
                    let tint: FaviconBrandTint
                    if let resolvedTint {
                        tint = resolvedTint
                    } else if let sampleImg = bitmap.makeNSImageForSampling() {
                        tint = Self.sampleBrandTint(from: sampleImg)
                    } else {
                        tint = FaviconBrandTint(r: 0.5, g: 0.5, b: 0.55, isVibrant: false)
                    }
                    return (bitmap, tint)
                }.value

                if let (bitmap, tint) = diskLoaded, let img = bitmap.makeNSImage() {
                    self.recordMemoryEntry(
                        img,
                        tint: tint,
                        forKey: key,
                        filename: filename,
                        persistManifest: existingTint == nil
                    )
                    return
                } else {
                    if self.missingOnDiskKeys.count > 2048 {
                        self.missingOnDiskKeys.removeAll(keepingCapacity: true)
                    }
                    self.missingOnDiskKeys.insert(key)
                    self.knownDiskFilenames.remove(filename)
                }
            }

            // 1. Decode `data:image/...` inline URI off the main thread without network round-trip
            if let explicit = explicitFaviconURL, explicit.lowercased().hasPrefix("data:image") {
                let decodedInline: (DecodedFaviconBitmap, FaviconBrandTint)? = await Task.detached(priority: .utility) {
                    guard let raw = Self.decodeDataURIRawBytes(explicit),
                          let (pngData, tint) = Self.normalizeAndPersistImageBytes(raw, to: diskURL),
                          let bitmap = Self.decodeEagerBitmap(from: pngData)
                    else { return nil }
                    return (bitmap, tint)
                }.value
                if let (bitmap, tint) = decodedInline, let img = bitmap.makeNSImage() {
                    self.recordMemoryEntry(img, tint: tint, forKey: key, filename: filename, persistManifest: true)
                    return
                }
            }

            // 2. Build ordered candidate URLs & fetch with bounded concurrency + off-main-thread eager bitmap decode
            let candidates = Self.buildCandidateURLs(explicitFaviconURL: explicitFaviconURL, pageURL: pageURL)
            guard !candidates.isEmpty else { return }

            await self.acquireNetworkFetchSlot()
            let fetched: (DecodedFaviconBitmap, FaviconBrandTint)? = await Task.detached(priority: .utility) {
                guard let (pngData, tint) = await Self.fetchDecodeAndPersistCandidates(candidates, session: session, to: diskURL),
                      let bitmap = Self.decodeEagerBitmap(from: pngData)
                else { return nil }
                return (bitmap, tint)
            }.value
            self.releaseNetworkFetchSlot()

            if let (bitmap, tint) = fetched, let img = bitmap.makeNSImage() {
                self.recordMemoryEntry(img, tint: tint, forKey: key, filename: filename, persistManifest: true)
                return
            }

            if self.failedKeys.count > 1024 {
                self.failedKeys.removeAll(keepingCapacity: true)
            }
            self.failedKeys[key] = Date()
        }

        inFlightTasks[key] = task
        await task.value
        return memoryImages[key]
    }

    /// Batch preloads & persists all site favicons and 16x16 vibrant brand tints during Browser Import
    /// (combining instant offline SQLite `Favicons` blobs with bounded concurrent network fill for remaining hosts)
    /// so entering the browser has 100% ready icons and zero post-launch prefetch stutter!
    func preloadWorkspaceAssets(
        tabs: [ArkoTabRecord],
        bookmarks: [ArkoBookmarkRecord],
        offlinePNGsByKey: [String: Data],
        onProgress: @escaping @MainActor (_ completed: Int, _ total: Int) -> Void
    ) async {
        struct PreloadTarget: Sendable {
            let key: String
            let filename: String
            let fileURL: URL
            let explicitFaviconURL: String?
            let pageURL: String
            let offlineBlob: Data?
        }

        // Prioritize Favorites -> Pinned -> Today tabs -> Top Bookmarks, deduplicating by cacheKey
        let orderedTabs = tabs.sorted { lhs, rhs in
            func rank(_ tier: ArcTabTier) -> Int {
                switch tier {
                case .favorites: return 0
                case .pinned: return 1
                case .today: return 2
                }
            }
            let rL = rank(lhs.tier)
            let rR = rank(rhs.tier)
            return rL != rR ? (rL < rR) : (lhs.sortOrder < rhs.sortOrder)
        }

        var targets: [PreloadTarget] = []
        var seenKeys = Set<String>()

        func appendCandidate(explicitFavicon: String?, url: String) {
            guard !url.isEmpty,
                  url != "arko://newtab",
                  !url.hasPrefix("arko://"),
                  (url.lowercased().hasPrefix("https://") || url.lowercased().hasPrefix("http://"))
            else { return }
            let key = Self.cacheKey(explicitFaviconURL: explicitFavicon, pageURL: url)
            guard seenKeys.insert(key).inserted else { return }

            let filename = Self.diskFilename(forKey: key)
            let fileURL = cacheDir.appendingPathComponent(filename)
            let offline = offlinePNGsByKey[key]

            // Already warm in memory AND brand tint computed? Still allow fresh offline blob upgrade if uncached on disk.
            if memoryImages[key] != nil && brandTints[key] != nil && knownDiskFilenames.contains(filename) {
                return
            }
            // Already on disk? Just hydrate off-main-thread without network!
            targets.append(
                PreloadTarget(
                    key: key,
                    filename: filename,
                    fileURL: fileURL,
                    explicitFaviconURL: explicitFavicon,
                    pageURL: url,
                    offlineBlob: offline
                )
            )
        }

        for tab in orderedTabs {
            appendCandidate(explicitFavicon: tab.faviconURL, url: tab.url)
        }
        for bm in bookmarks.prefix(96) {
            appendCandidate(explicitFavicon: bm.faviconURL, url: bm.url)
        }

        let totalCount = targets.count
        guard totalCount > 0 else {
            onProgress(1, 1)
            return
        }

        onProgress(0, totalCount)

        let existingDiskSet = self.knownDiskFilenames
        let existingTints = self.brandTints
        let session = self.fastPreloadSession
        let maxWorkers = min(8, totalCount)

        var completedCount = 0

        await withTaskGroup(of: ResolvedPreloadOutcome.self) { group in
            var nextIndex = 0
            while nextIndex < maxWorkers {
                let item = targets[nextIndex]
                nextIndex += 1
                let hasDisk = existingDiskSet.contains(item.filename)
                let savedTint = existingTints[item.key]
                group.addTask(priority: .utility) {
                    await Self.resolveSinglePreloadTarget(
                        key: item.key,
                        filename: item.filename,
                        fileURL: item.fileURL,
                        explicitFaviconURL: item.explicitFaviconURL,
                        pageURL: item.pageURL,
                        offlineBlob: item.offlineBlob,
                        hasDisk: hasDisk,
                        savedTint: savedTint,
                        session: session
                    )
                }
            }

            while let outcome = await group.next() {
                completedCount += 1
                if let pngData = outcome.pngData,
                   let tint = outcome.tint,
                   let img = NSImage(data: pngData),
                   img.size.width > 1 {
                    self.recordMemoryEntry(
                        img,
                        tint: tint,
                        forKey: outcome.key,
                        filename: outcome.filename,
                        persistManifest: false
                    )
                }
                onProgress(completedCount, totalCount)

                if nextIndex < totalCount {
                    let item = targets[nextIndex]
                    nextIndex += 1
                    let hasDisk = existingDiskSet.contains(item.filename)
                    let savedTint = existingTints[item.key]
                    group.addTask(priority: .utility) {
                        await Self.resolveSinglePreloadTarget(
                            key: item.key,
                            filename: item.filename,
                            fileURL: item.fileURL,
                            explicitFaviconURL: item.explicitFaviconURL,
                            pageURL: item.pageURL,
                            offlineBlob: item.offlineBlob,
                            hasDisk: hasDisk,
                            savedTint: savedTint,
                            session: session
                        )
                    }
                }
            }
        }

        flushBrandTintsManifestNow()
    }

    private func recordMemoryEntry(
        _ image: NSImage,
        tint: FaviconBrandTint,
        forKey key: String,
        filename: String,
        persistManifest: Bool
    ) {
        if memoryImages[key] == nil {
            memoryInsertionOrder.append(key)
            if memoryInsertionOrder.count > 640 {
                let dropCount = min(64, memoryInsertionOrder.count - 576)
                for i in 0..<dropCount {
                    memoryImages.removeValue(forKey: memoryInsertionOrder[i])
                }
                memoryInsertionOrder.removeFirst(dropCount)
            }
        }
        memoryImages[key] = image
        let tintChanged = (brandTints[key] != tint)
        if brandTints.count > 4096 && brandTints[key] == nil {
            brandTints.removeAll(keepingCapacity: true)
        }
        brandTints[key] = tint
        knownDiskFilenames.insert(filename)
        missingOnDiskKeys.remove(key)
        failedKeys.removeValue(forKey: key)
        if persistManifest && tintChanged {
            scheduleBrandTintsManifestSave()
        }
    }

    private func scheduleBrandTintsManifestSave() {
        brandTintSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.flushBrandTintsManifestNow()
        }
        brandTintSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.80, execute: item)
    }

    private func flushBrandTintsManifestNow() {
        brandTintSaveWorkItem?.cancel()
        brandTintSaveWorkItem = nil
        let snapshot = self.brandTints
        let targetURL = self.brandTintsManifestURL
        Task.detached(priority: .utility) {
            if let encoded = try? JSONEncoder().encode(snapshot) {
                try? encoded.write(to: targetURL, options: .atomic)
            }
        }
    }

    nonisolated private static func diskFilename(forKey key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "\(hex).png"
    }

    nonisolated private static func buildCandidateURLs(explicitFaviconURL: String?, pageURL: String) -> [URL] {
        var candidates: [URL] = []
        if let explicit = explicitFaviconURL,
           !explicit.isEmpty,
           !explicit.lowercased().hasPrefix("data:"),
           let u = URL(string: explicit) {
            candidates.append(u)
        }
        if let host = ArkoNativeImporter.registrableHostKey(for: pageURL),
           let encoded = host.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let s2 = URL(string: "https://www.google.com/s2/favicons?domain=\(encoded)&sz=64") {
            if !candidates.contains(s2) {
                candidates.append(s2)
            }
        }
        if let page = URL(string: pageURL),
           let scheme = page.scheme?.lowercased(),
           (scheme == "https" || scheme == "http"),
           let host = page.host,
           ArkoNativeImporter.registrableHostKey(for: pageURL) != nil {
            var comps = URLComponents()
            comps.scheme = scheme
            comps.host = host
            comps.port = page.port
            comps.path = "/favicon.ico"
            if let ico = comps.url, !candidates.contains(ico) {
                candidates.append(ico)
            }
        }
        return candidates
    }

    private struct ResolvedPreloadOutcome: Sendable {
        let key: String
        let filename: String
        let pngData: Data?
        let tint: FaviconBrandTint?
    }

    nonisolated private static func resolveSinglePreloadTarget(
        key: String,
        filename: String,
        fileURL: URL,
        explicitFaviconURL: String?,
        pageURL: String,
        offlineBlob: Data?,
        hasDisk: Bool,
        savedTint: FaviconBrandTint?,
        session: URLSession
    ) async -> ResolvedPreloadOutcome {
        if hasDisk, let diskData = try? Data(contentsOf: fileURL), !diskData.isEmpty {
            if !isAlreadyNormalizedPNG(diskData),
               let (upgraded, upgradedTint) = normalizeAndPersistImageBytes(diskData, to: fileURL) {
                return ResolvedPreloadOutcome(key: key, filename: filename, pngData: upgraded, tint: savedTint ?? upgradedTint)
            }
            if let savedTint {
                return ResolvedPreloadOutcome(key: key, filename: filename, pngData: diskData, tint: savedTint)
            }
            if let img = NSImage(data: diskData), img.size.width > 1 {
                return ResolvedPreloadOutcome(
                    key: key,
                    filename: filename,
                    pngData: diskData,
                    tint: sampleBrandTint(from: img)
                )
            }
        }
        // Use Retina-ready (>= 32px) offline Chromium Favicons immediately; hold < 32px (16x16) blobs as offline fallback
        var lowResOfflineBlob: Data? = nil
        if let blob = offlineBlob {
            if maxBitmapDimension(of: blob) >= 32,
               let (png, tint) = normalizeAndPersistImageBytes(blob, to: fileURL) {
                return ResolvedPreloadOutcome(key: key, filename: filename, pngData: png, tint: tint)
            }
            lowResOfflineBlob = blob
        }
        if let explicit = explicitFaviconURL,
           explicit.lowercased().hasPrefix("data:image"),
           let raw = decodeDataURIRawBytes(explicit),
           let (png, tint) = normalizeAndPersistImageBytes(raw, to: fileURL) {
            return ResolvedPreloadOutcome(key: key, filename: filename, pngData: png, tint: tint)
        }
        let cands = buildCandidateURLs(explicitFaviconURL: explicitFaviconURL, pageURL: pageURL)
        if !cands.isEmpty,
           let (png, tint) = await fetchDecodeAndPersistCandidates(cands, session: session, to: fileURL) {
            return ResolvedPreloadOutcome(key: key, filename: filename, pngData: png, tint: tint)
        }
        if let fallbackBlob = lowResOfflineBlob,
           let (png, tint) = normalizeAndPersistImageBytes(fallbackBlob, to: fileURL) {
            return ResolvedPreloadOutcome(key: key, filename: filename, pngData: png, tint: tint)
        }
        return ResolvedPreloadOutcome(key: key, filename: filename, pngData: nil, tint: nil)
    }

    nonisolated private static func isAlreadyNormalizedPNG(_ data: Data) -> Bool {
        guard data.count >= 24 else { return false }
        let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for i in 0..<8 where data[data.startIndex + i] != pngMagic[i] {
            return false
        }
        let base = data.startIndex
        let w = (UInt32(data[base + 16]) << 24)
            | (UInt32(data[base + 17]) << 16)
            | (UInt32(data[base + 18]) << 8)
            | UInt32(data[base + 19])
        let h = (UInt32(data[base + 20]) << 24)
            | (UInt32(data[base + 21]) << 16)
            | (UInt32(data[base + 22]) << 8)
            | UInt32(data[base + 23])
        return w >= 2 && w <= 64 && h >= 2 && h <= 64
    }

    nonisolated private static func maxBitmapDimension(of rawData: Data) -> Int {
        let reps = NSBitmapImageRep.imageReps(with: rawData).compactMap { $0 as? NSBitmapImageRep }
        if let best = reps.max(by: { ($0.pixelsWide * $0.pixelsHigh) < ($1.pixelsWide * $1.pixelsHigh) }) {
            return max(best.pixelsWide, best.pixelsHigh)
        }
        if let img = NSImage(data: rawData), img.size.width > 1 {
            return max(64, Int(max(img.size.width, img.size.height).rounded()))
        }
        return 0
    }

    nonisolated private static func rasterizeCGImageToPNG(_ cgImg: CGImage, targetWidth: Int, targetHeight: Int) -> Data? {
        let w = max(2, targetWidth)
        let h = max(2, targetHeight)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaledCG = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: scaledCG).representation(using: .png, properties: [:])
    }

    nonisolated private static func normalizeAndPersistImageBytes(_ rawData: Data, to fileURL: URL) -> (Data, FaviconBrandTint)? {
        guard !rawData.isEmpty, rawData.count <= 524_288,
              let img = NSImage(data: rawData),
              img.size.width > 1, img.size.height > 1
        else { return nil }

        let targetCap = 64
        let bitmapReps = NSBitmapImageRep.imageReps(with: rawData).compactMap { $0 as? NSBitmapImageRep }
        let bestRep = bitmapReps.max { ($0.pixelsWide * $0.pixelsHigh) < ($1.pixelsWide * $1.pixelsHigh) }

        let persisted: Data
        if let rep = bestRep {
            let pw = max(rep.pixelsWide, Int(rep.size.width.rounded()))
            let ph = max(rep.pixelsHigh, Int(rep.size.height.rounded()))
            if pw > targetCap || ph > targetCap, let cg = rep.cgImage {
                let scale = Double(targetCap) / Double(max(pw, ph))
                let tw = max(2, Int((Double(pw) * scale).rounded()))
                let th = max(2, Int((Double(ph) * scale).rounded()))
                if let downsampledPNG = rasterizeCGImageToPNG(cg, targetWidth: tw, targetHeight: th) {
                    persisted = downsampledPNG
                } else if let directPNG = rep.representation(using: .png, properties: [:]) {
                    persisted = directPNG
                } else {
                    return nil
                }
            } else if bitmapReps.count == 1 && isAlreadyNormalizedPNG(rawData) {
                persisted = rawData
            } else if let directPNG = rep.representation(using: .png, properties: [:]) {
                persisted = directPNG
            } else {
                return nil
            }
        } else {
            // Vector / SVG favicon without NSBitmapImageRep: rasterize cleanly at 64x64 (4x Retina)
            var proposed = CGRect(x: 0, y: 0, width: targetCap, height: targetCap)
            guard let vectorCG = img.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
                  let vectorPNG = rasterizeCGImageToPNG(vectorCG, targetWidth: targetCap, targetHeight: targetCap)
            else {
                return nil
            }
            persisted = vectorPNG
        }

        let tintSource = NSImage(data: persisted) ?? img
        let tint = sampleBrandTint(from: tintSource)
        try? persisted.write(to: fileURL, options: .atomic)
        return (persisted, tint)
    }

    nonisolated private static func fetchDecodeAndPersistCandidates(
        _ candidates: [URL],
        session: URLSession,
        to fileURL: URL
    ) async -> (Data, FaviconBrandTint)? {
        for cand in candidates {
            do {
                var req = URLRequest(url: cand)
                req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    continue
                }
                if let normalized = normalizeAndPersistImageBytes(data, to: fileURL) {
                    return normalized
                }
            } catch {
                continue
            }
        }
        return nil
    }

    nonisolated private static func decodeDataURIRawBytes(_ uri: String) -> Data? {
        guard let comma = uri.firstIndex(of: ",") else { return nil }
        let meta = uri[..<comma].lowercased()
        let payload = String(uri[uri.index(after: comma)...])
        if meta.contains(";base64") {
            let cleaned = payload.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
            guard let data = Data(base64Encoded: cleaned), !data.isEmpty else { return nil }
            return data
        } else if let decoded = payload.removingPercentEncoding,
                  let data = decoded.data(using: .utf8), !data.isEmpty {
            return data
        }
        return nil
    }

    /// Samples a vibrant dominant brand color from a 16x16 downsampled bitmap (matching `VerticalSidebar.tsx`).
    nonisolated fileprivate static func sampleBrandTint(from image: NSImage) -> FaviconBrandTint {
        let sampleDim = 16
        guard let cgImg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return FaviconBrandTint(r: 0.5, g: 0.5, b: 0.55, isVibrant: false)
        }
        var pixels = [UInt8](repeating: 0, count: sampleDim * sampleDim * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleDim,
            height: sampleDim,
            bitsPerComponent: 8,
            bytesPerRow: sampleDim * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return FaviconBrandTint(r: 0.5, g: 0.5, b: 0.55, isVibrant: false)
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: sampleDim, height: sampleDim))

        var weightedR = 0.0
        var weightedG = 0.0
        var weightedB = 0.0
        var totalWeight = 0.0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Double(pixels[i + 3]) / 255.0
            guard a > 0.35 else { continue }
            let r = Double(pixels[i]) / 255.0 / max(a, 0.01)
            let g = Double(pixels[i + 1]) / 255.0 / max(a, 0.01)
            let b = Double(pixels[i + 2]) / 255.0 / max(a, 0.01)
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0.02 ? (maxC - minC) / maxC : 0.0
            // Ignore near-white / near-black background pixels
            if maxC > 0.94 && sat < 0.12 { continue }
            if maxC < 0.08 { continue }
            let w = a * (0.25 + sat * 1.75)
            weightedR += min(1.0, r) * w
            weightedG += min(1.0, g) * w
            weightedB += min(1.0, b) * w
            totalWeight += w
        }

        var opaqueEdgeCount = 0
        var edgeR = 0.0
        var edgeG = 0.0
        var edgeB = 0.0
        let edgeIndices: [(Int, Int)] = [
            (5, 2), (10, 2), (5, 13), (10, 13),
            (2, 5), (2, 10), (13, 5), (13, 10)
        ]
        for (ex, ey) in edgeIndices {
            let idx = (ey * sampleDim + ex) * 4
            let a = Double(pixels[idx + 3]) / 255.0
            if a >= 0.82 {
                opaqueEdgeCount += 1
                edgeR += Double(pixels[idx]) / 255.0 / a
                edgeG += Double(pixels[idx + 1]) / 255.0 / a
                edgeB += Double(pixels[idx + 2]) / 255.0 / a
            }
        }

        if opaqueEdgeCount >= 6 {
            let n = Double(opaqueEdgeCount)
            let er = min(1.0, edgeR / n)
            let eg = min(1.0, edgeG / n)
            let eb = min(1.0, edgeB / n)
            let maxE = max(er, eg, eb)
            let minE = min(er, eg, eb)
            let satE = maxE > 0.02 ? (maxE - minE) / maxE : 0.0
            let isNearWhite = maxE > 0.93 && satE < 0.12
            if !isNearWhite && satE > 0.16 {
                return FaviconBrandTint(r: er, g: eg, b: eb, isVibrant: true, isOpaqueBrand: true)
            }
        }

        guard totalWeight > 0.15 else {
            return FaviconBrandTint(r: 0.5, g: 0.5, b: 0.55, isVibrant: false, isOpaqueBrand: false)
        }
        let fr = weightedR / totalWeight
        let fg = weightedG / totalWeight
        let fb = weightedB / totalWeight
        let spread = max(fr, max(fg, fb)) - min(fr, min(fg, fb))
        return FaviconBrandTint(r: fr, g: fg, b: fb, isVibrant: spread > 0.14, isOpaqueBrand: false)
    }
}

@MainActor
final class ArkoExtensionIconCache {
    static let shared = ArkoExtensionIconCache()
    private var iconsByKey: [String: NSImage] = [:]
    private var missingKeys: Set<String> = []

    func purgeMemoryCache() {
        iconsByKey.removeAll()
        missingKeys.removeAll()
    }

    func icon(for ext: ArkoExtensionRecord) -> NSImage? {
        guard let rel = ext.iconRelativePath?.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")),
              !rel.isEmpty
        else { return nil }
        let key = "\(ext.id)|\(ext.directoryPath)|\(rel)"
        if let cached = iconsByKey[key] {
            return cached
        }
        if missingKeys.contains(key) {
            return nil
        }
        let fileURL = URL(fileURLWithPath: ext.directoryPath).appendingPathComponent(rel)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64
        ]
        if let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
           let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
            let img = NSImage(cgImage: cgImg, size: NSSize(width: 32, height: 32))
            iconsByKey[key] = img
            return img
        }
        if let img = NSImage(contentsOf: fileURL) {
            iconsByKey[key] = img
            return img
        }
        missingKeys.insert(key)
        return nil
    }
}

// MARK: - 5. Arc & Dia Full-Bleed Soft-Fade Tab Title (Zero Hard Ellipsis `…`)

struct SoftFadeTitleText: View, Equatable {
    let text: String
    var font: Font = .system(size: 13, weight: .regular)
    var color: Color = .primary
    var tracking: CGFloat = -0.08
    var fadeWidth: CGFloat = 18
    var guaranteedFitWidth: CGFloat = 68

    /// Fast O(N) conservative upper-bound width check: short titles bypass `ViewThatFits` double-layout
    /// and CoreAnimation offscreen `.mask` allocation completely!
    private var definitelyFitsWithoutFade: Bool {
        guard guaranteedFitWidth > 0 else { return false }
        var estWidth: CGFloat = 0
        for scalar in text.unicodeScalars {
            estWidth += scalar.value <= 0x024F ? 7.6 : 13.4
            if estWidth > guaranteedFitWidth {
                return false
            }
        }
        return true
    }

    var body: some View {
        if definitelyFitsWithoutFade {
            Text(text)
                .font(font)
                .tracking(tracking)
                .foregroundStyle(color)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(text)
                    .font(font)
                    .tracking(tracking)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Color.clear
                    .frame(height: 20)
                    .overlay(alignment: .leading) {
                        Text(text)
                            .font(font)
                            .tracking(tracking)
                            .foregroundStyle(color)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .clipped()
                    .mask(
                        HStack(spacing: 0) {
                            Color.black
                            LinearGradient(
                                colors: [.black, .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: fadeWidth)
                        }
                    )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 6. Quick 1-Click Browser Profile Switcher Popover (Arc & Dia Profile Isolation)

struct ArkoQuickProfilePopoverView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let onClose: () -> Void

    @State private var isCreatingProfile = false
    @State private var newProfileName = ""
    @State private var newProfileEmoji = "💼"

    private let profileEmojis = ["🌿", "💼", "🚀", "🔬", "🎨", "🏠", "🧪", "🔒"]

    var body: some View {
        let activeProf = vm.profile(for: vm.activeSpace)
        let accent = Color(arkoHex: vm.effectiveSpaceHex)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(vm.isZh ? "切换会话档案 (Profiles)" : "Switch Profile")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(vm.isZh ? "独立 Cookie 登录态与常驻图标 · ⌥+双指横滑快速切换" : "Isolated cookies & Favorites · ⌥+Swipe sidebar")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            VStack(spacing: 4) {
                ForEach(vm.profiles) { prof in
                    let isCurrent = prof.id == activeProf.id
                    let linkedSpaces = vm.spaces.filter { $0.profileId == prof.id }
                    let spaceSummary = linkedSpaces.isEmpty
                        ? (vm.isZh ? "点击自动创建空间" : "Creates Space on switch")
                        : linkedSpaces.map(\.name).joined(separator: " · ")

                    Button {
                        if !isCurrent {
                            vm.switchProfile(to: prof.id)
                        }
                        onClose()
                    } label: {
                        HStack(spacing: 9) {
                            ZStack {
                                Circle()
                                    .fill(isCurrent ? accent.opacity(0.22) : Color.primary.opacity(0.07))
                                    .frame(width: 28, height: 28)
                                Text(prof.iconEmoji)
                                    .font(.system(size: 13.5))
                            }
                            VStack(alignment: .leading, spacing: 1.5) {
                                HStack(spacing: 4) {
                                    Text(prof.name)
                                        .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if prof.incognito {
                                        Text(vm.isZh ? "无痕" : "Private")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 4.5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.primary.opacity(0.09)))
                                    }
                                }
                                Text(spaceSummary)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if isCurrent {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(accent)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isCurrent ? accent.opacity(0.12) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(isCurrent ? accent.opacity(0.36) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if isCreatingProfile {
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Menu {
                            ForEach(profileEmojis, id: \.self) { em in
                                Button(em) { newProfileEmoji = em }
                            }
                        } label: {
                            Text(newProfileEmoji)
                                .font(.system(size: 14))
                                .frame(width: 28, height: 26)
                        }
                        .frame(width: 44)

                        TextField(vm.isZh ? "档案名称（如：客户、副业）" : "Profile Name", text: $newProfileName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                commitNewProfile()
                            }
                    }
                    HStack {
                        Spacer()
                        Button(vm.isZh ? "取消" : "Cancel") {
                            isCreatingProfile = false
                        }
                        .controlSize(.small)
                        Button(vm.isZh ? "创建并切换" : "Create & Switch") {
                            commitNewProfile()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                Divider()
                VStack(spacing: 2) {
                    Button {
                        withAnimation(.spring(response: 0.20, dampingFraction: 0.88)) {
                            isCreatingProfile = true
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 12))
                                .frame(width: 16)
                                .foregroundStyle(.secondary)
                            Text(vm.isZh ? "新建独立档案与空间…" : "New Isolated Profile & Space…")
                                .font(.system(size: 11.5))
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        let color = ArcSpaceThemeEngine.pickNextDistinctSpaceColor(existingColors: vm.spaces.map(\.themeHex))
                        vm.createSpace(
                            name: vm.isZh ? "无痕空间" : "Incognito",
                            emoji: "🕶️",
                            themeHex: color,
                            incognito: true
                        )
                        onClose()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "eyeglasses")
                                .font(.system(size: 12))
                                .frame(width: 16)
                                .foregroundStyle(.secondary)
                            Text(vm.isZh ? "新建无痕会话空间" : "New Incognito Space")
                                .font(.system(size: 11.5))
                            Spacer()
                            Text("⇧⌘N")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary.opacity(0.65))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        onClose()
                        vm.settingsSelectedTab = "spaces"
                        vm.settingsOpen = true
                        vm.onLayoutChangeRequested?(false, false)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12))
                                .frame(width: 16)
                                .foregroundStyle(.secondary)
                            Text(vm.isZh ? "管理全部空间与档案设置…" : "Manage Spaces & Profiles…")
                                .font(.system(size: 11.5))
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(width: 276)
    }

    private func commitNewProfile() {
        let clean = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let prof = vm.createProfile(name: clean, emoji: newProfileEmoji, incognito: false)
        let color = ArcSpaceThemeEngine.pickNextDistinctSpaceColor(existingColors: vm.spaces.map(\.themeHex))
        vm.createSpace(name: clean, emoji: newProfileEmoji, themeHex: color, profileId: prof.id, incognito: false)
        onClose()
    }
}

// MARK: - 7. Live Top URL Bar Geometry Probe & Native AppKit Omnibox Field (0ms Select-All + IME Safe)

@MainActor
private final class OmniboxAnchorProbeNSView: NSView {
    var isActiveAnchor: Bool = true
    var onRectChange: ((NSRect) -> Void)?
    private var lastReportedRect: NSRect = .zero
    nonisolated(unsafe) private var resizeObserver: NSObjectProtocol?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
            self.resizeObserver = nil
        }
        if let win = window {
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reportIfNeeded()
                }
            }
            reportIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.reportIfNeeded()
            }
        }
    }

    override func layout() {
        super.layout()
        reportIfNeeded()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        reportIfNeeded()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        reportIfNeeded()
    }

    func reportIfNeeded() {
        guard isActiveAnchor,
              !isHiddenOrHasHiddenAncestor,
              let win = window,
              let contentView = win.contentView,
              bounds.width >= 16,
              bounds.height >= 10
        else { return }

        let rectInRoot = convert(bounds, to: contentView)
        guard rectInRoot.width >= 16, rectInRoot.height >= 10 else { return }

        let delta = abs(rectInRoot.minX - lastReportedRect.minX)
            + abs(rectInRoot.minY - lastReportedRect.minY)
            + abs(rectInRoot.width - lastReportedRect.width)
            + abs(rectInRoot.height - lastReportedRect.height)
        guard delta > 0.5 else { return }

        lastReportedRect = rectInRoot
        onRectChange?(rectInRoot)
    }

    deinit {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
    }
}

struct OmniboxAnchorProbeView: NSViewRepresentable {
    var isActiveAnchor: Bool = true
    var layoutSignature: String = ""
    let onRectChange: (NSRect) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = OmniboxAnchorProbeNSView(frame: .zero)
        v.isActiveAnchor = isActiveAnchor
        v.onRectChange = onRectChange
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let probe = nsView as? OmniboxAnchorProbeNSView else { return }
        probe.isActiveAnchor = isActiveAnchor
        probe.onRectChange = onRectChange
        probe.reportIfNeeded()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

@MainActor
private final class OmniboxFieldEditorTextView: NSTextView {
    var fullURLOverrideProvider: (() -> String?)?

    override func copy(_ sender: Any?) {
        let sel = selectedRange()
        let fullLen = (string as NSString).length
        if sel.location == 0,
           sel.length == fullLen,
           fullLen > 0,
           let fullURL = fullURLOverrideProvider?(),
           !fullURL.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(fullURL, forType: .string)
            return
        }
        super.copy(sender)
    }
}

@MainActor
private final class OmniboxTextFieldCell: NSTextFieldCell {
    lazy var customFieldEditor: OmniboxFieldEditorTextView = {
        let editor = OmniboxFieldEditorTextView(frame: .zero)
        editor.isFieldEditor = true
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        customFieldEditor
    }
}

@MainActor
private final class OmniboxAppKitTextField: NSTextField {
    var onMovedToWindow: (() -> Void)?

    override class var cellClass: AnyClass? {
        get { OmniboxTextFieldCell.self }
        set {}
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onMovedToWindow?()
        }
    }
}

struct OmniboxNativeTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let fontSize: CGFloat
    let fontWeight: NSFont.Weight
    let isDark: Bool
    let focusTrigger: Int
    let selectAllOnFocus: Bool
    let unchangedFullURL: String?
    let onUserEdited: (String) -> Void
    let onSubmit: (_ openInSplit: Bool) -> Void
    let onMoveSelection: (_ delta: Int) -> Void
    let onTabToggle: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let tf = OmniboxAppKitTextField(frame: .zero)
        let cell = OmniboxTextFieldCell(textCell: "")
        cell.wraps = false
        cell.isScrollable = true
        cell.usesSingleLineMode = true
        cell.lineBreakMode = .byClipping
        cell.isEditable = true
        cell.isSelectable = true
        tf.cell = cell

        tf.isBordered = false
        tf.isBezeled = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.usesSingleLineMode = true
        tf.maximumNumberOfLines = 1
        tf.delegate = context.coordinator
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tf.setContentHuggingPriority(.required, for: .vertical)

        context.coordinator.configureAppearanceAndValue(tf, from: self)
        tf.onMovedToWindow = { [weak tf, weak coord = context.coordinator] in
            guard let tf, let coord else { return }
            coord.focusIfNeeded(tf, force: true)
        }
        DispatchQueue.main.async { [weak tf, weak coord = context.coordinator] in
            guard let tf, let coord else { return }
            coord.focusIfNeeded(tf, force: false)
        }
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.configureAppearanceAndValue(nsView, from: self)
        context.coordinator.focusIfNeeded(nsView, force: false)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: OmniboxNativeTextField
        var isProgrammaticSync = false
        var lastHandledFocusTrigger: Int = -1

        init(parent: OmniboxNativeTextField) {
            self.parent = parent
        }

        func configureAppearanceAndValue(_ tf: NSTextField, from spec: OmniboxNativeTextField) {
            let font = NSFont.systemFont(ofSize: spec.fontSize, weight: spec.fontWeight)
            if tf.font != font {
                tf.font = font
            }
            let textColor = spec.isDark
                ? NSColor(calibratedWhite: 0.96, alpha: 1.0)
                : NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.11, alpha: 1.0)
            if tf.textColor != textColor {
                tf.textColor = textColor
            }
            let placeholderColor = spec.isDark
                ? NSColor.white.withAlphaComponent(0.38)
                : NSColor.black.withAlphaComponent(0.38)
            tf.placeholderAttributedString = NSAttributedString(
                string: spec.placeholder,
                attributes: [
                    .font: font,
                    .foregroundColor: placeholderColor
                ]
            )

            if let cell = tf.cell as? OmniboxTextFieldCell {
                let editor = cell.customFieldEditor
                editor.insertionPointColor = textColor
                editor.selectedTextAttributes = [
                    .backgroundColor: spec.isDark
                        ? NSColor.white.withAlphaComponent(0.22)
                        : NSColor.systemBlue.withAlphaComponent(0.20),
                    .foregroundColor: textColor
                ]
                editor.fullURLOverrideProvider = { [weak self] in
                    self?.parent.unchangedFullURL
                }
            }

            if tf.stringValue != spec.text {
                if let editor = tf.currentEditor() as? NSTextView, editor.hasMarkedText() {
                    return
                }
                isProgrammaticSync = true
                tf.stringValue = spec.text
                isProgrammaticSync = false
            }
        }

        func focusIfNeeded(_ tf: NSTextField, force: Bool) {
            guard force || lastHandledFocusTrigger != parent.focusTrigger else { return }
            guard let win = tf.window else { return }
            lastHandledFocusTrigger = parent.focusTrigger

            let shouldSelectAll = parent.selectAllOnFocus
            let applyFocus = { [weak tf, weak win] in
                guard let tf, let win else { return }
                let alreadyEditingThis = (win.firstResponder as? NSView)?.isDescendant(of: tf) == true
                if !alreadyEditingThis {
                    win.makeFirstResponder(tf)
                }
                if let editor = tf.currentEditor() as? NSTextView {
                    let len = (tf.stringValue as NSString).length
                    if shouldSelectAll && len > 0 {
                        editor.setSelectedRange(NSRange(location: 0, length: len))
                    } else if !alreadyEditingThis {
                        editor.setSelectedRange(NSRange(location: len, length: 0))
                    }
                }
            }
            applyFocus()
            DispatchQueue.main.async {
                applyFocus()
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard !isProgrammaticSync, let tf = obj.object as? NSTextField else { return }
            let next = tf.stringValue
            if parent.text != next {
                parent.text = next
            }
            parent.onUserEdited(next)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Respect CJK IME composition window (Enter/Arrows/Tab/Esc belong to Pinyin/IME while marked text is active)
            if textView.hasMarkedText() {
                return false
            }

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let openInSplit = NSEvent.modifierFlags.contains(.option)
                parent.onSubmit(openInSplit)
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                parent.onMoveSelection(1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                parent.onMoveSelection(-1)
                return true
            }
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                parent.onTabToggle()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

// MARK: - 10. Dia Fluorescent Sweep Address Bar Progress Loader (120Hz Canvas + Critically-Damped Physics)

/// Pure frame-delta physics driver for `ArkoFluorescentAddressProgressOverlay`.
/// Kept non-`@Observable` so 120Hz `Canvas` frame stepping never triggers SwiftUI view-tree diffing.
@MainActor
private final class ArkoFluorescentSweepPhysics {
    var activeTabId: String? = nil
    var isRunning: Bool = false
    var isFinishing: Bool = false
    var isCompleted: Bool = true
    var didScheduleStop: Bool = false

    private var lastTimestamp: TimeInterval = 0
    private var loadStartedAt: TimeInterval = 0
    private var maxEngineProgress: Double = 0.0

    var displayProgress: Double = 0.0
    private var velocity: Double = 0.0
    var masterOpacity: Double = 0.0
    var wavePhase: Double = 0.0

    func beginOrResume(tabId: String?, rawProgress: Double, now: TimeInterval) {
        // Seamless continuation across HTTP/SPA redirects or brief `isLoading` bounces on the same tab:
        // never snap a mid-flight beam back to 0%!
        if isRunning && activeTabId == tabId && displayProgress < 0.93 && masterOpacity > 0.14 {
            isFinishing = false
            isCompleted = false
            didScheduleStop = false
            lastTimestamp = now

            // Re-anchor trickle start time so the analytic curve matches `displayProgress` without dipping
            let frac = min(0.96, max(0.0, (displayProgress - 0.08) / 0.82))
            let eqElapsed = -2.15 * Foundation.log(max(0.02, 1.0 - frac))
            loadStartedAt = now - eqElapsed
            if rawProgress > displayProgress && rawProgress < 0.96 {
                maxEngineProgress = rawProgress
            } else {
                maxEngineProgress = displayProgress
            }
            return
        }

        activeTabId = tabId
        isRunning = true
        isFinishing = false
        isCompleted = false
        didScheduleStop = false
        lastTimestamp = now
        loadStartedAt = now
        maxEngineProgress = (rawProgress > 0.01 && rawProgress < 0.88) ? rawProgress : 0.08
        displayProgress = 0.025
        velocity = 0.55
        masterOpacity = max(masterOpacity, 0.16)
        wavePhase = 0.0
    }

    func updateEngineProgress(_ rawProgress: Double) {
        guard isRunning, !isFinishing else { return }
        if rawProgress > maxEngineProgress && rawProgress < 0.99 {
            maxEngineProgress = rawProgress
        }
    }

    func beginFinish(now: TimeInterval) {
        guard isRunning, !isFinishing else { return }
        isFinishing = true
        if lastTimestamp <= 0 {
            lastTimestamp = now
        }
    }

    func resetImmediate(for tabId: String?) {
        activeTabId = tabId
        isRunning = false
        isFinishing = false
        isCompleted = true
        didScheduleStop = false
        lastTimestamp = 0
        maxEngineProgress = 0.0
        displayProgress = 0.0
        velocity = 0.0
        masterOpacity = 0.0
        wavePhase = 0.0
    }

    func step(now: TimeInterval, isLoading: Bool, rawProgress: Double) {
        guard isRunning else { return }
        let dt = (lastTimestamp > 0) ? min(0.05, max(0.001, now - lastTimestamp)) : (1.0 / 120.0)
        lastTimestamp = now

        let wavePeriod = isFinishing ? 0.90 : 1.32
        wavePhase = (wavePhase + dt / wavePeriod).truncatingRemainder(dividingBy: 1.0)

        if !isFinishing && isLoading {
            if rawProgress > maxEngineProgress && rawProgress < 0.99 {
                maxEngineProgress = rawProgress
            }
            let elapsed = max(0.0, now - loadStartedAt)
            let trickle = 0.08 + 0.82 * (1.0 - Foundation.exp(-elapsed / 2.15))
            let target = min(0.93, max(0.08, max(maxEngineProgress, trickle)))

            // Critically-damped 2nd-order spring (`C¹`-continuous velocity, zero step-stutter, zero overshoot)
            let omega = 7.4
            let expTerm = Foundation.exp(-omega * dt)
            let x0 = displayProgress - target
            let c2 = velocity + omega * x0
            let nextX = target + (x0 + c2 * dt) * expTerm
            let nextV = (velocity - c2 * omega * dt) * expTerm

            displayProgress = max(displayProgress, min(0.94, nextX))
            velocity = max(0.0, nextV)
            masterOpacity += (1.0 - masterOpacity) * (1.0 - Foundation.exp(-20.0 * dt))
        } else {
            isFinishing = true
            let target = 1.045
            let omega = 15.5
            let expTerm = Foundation.exp(-omega * dt)
            let launchV = max(velocity, 1.20)
            let x0 = displayProgress - target
            let c2 = launchV + omega * x0
            let nextX = target + (x0 + c2 * dt) * expTerm
            let nextV = (launchV - c2 * omega * dt) * expTerm

            displayProgress = max(displayProgress, nextX)
            velocity = max(0.35, nextV)

            // Keep full luminescence until the beam sweeps all the way to the right end (>= 90%), then dissolve
            if displayProgress < 0.90 {
                masterOpacity += (1.0 - masterOpacity) * (1.0 - Foundation.exp(-18.0 * dt))
            } else {
                masterOpacity *= Foundation.exp(-13.5 * dt)
                if displayProgress >= 1.015 {
                    masterOpacity = max(0.0, masterOpacity - 2.5 * dt)
                }
            }

            if masterOpacity <= 0.005 && displayProgress >= 0.98 {
                masterOpacity = 0.0
                isRunning = false
                isCompleted = true
            }
        }
    }
}

/// Renders Dia's low-slung cyan/aqua fluorescent sweep progress beam along the bottom rim of the address bar.
/// Uses a single full-width GPU `Canvas` so traveling shimmer waves glide across 100% of the bar with zero mid-bar clipping.
struct ArkoFluorescentAddressProgressOverlay: View {
    let tabId: String?
    let isLoading: Bool
    let rawProgress: Double
    let isDark: Bool
    var cornerRadius: CGFloat = 7.5

    @State private var isAnimating: Bool = false
    @State private var mountedOnce: Bool = false
    @State private var physics = ArkoFluorescentSweepPhysics()

    var body: some View {
        ZStack {
            if isAnimating {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    Canvas(rendersAsynchronously: true) { context, size in
                        drawFluorescentFrame(
                            in: &context,
                            size: size,
                            now: timeline.date.timeIntervalSinceReferenceDate
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            syncForTabSwitch(isInitialMount: !mountedOnce)
            mountedOnce = true
        }
        .onChange(of: tabId) { _, _ in
            syncForTabSwitch(isInitialMount: false)
        }
        .onChange(of: isLoading) { _, loading in
            let now = Date.timeIntervalSinceReferenceDate
            if loading {
                physics.beginOrResume(tabId: tabId, rawProgress: rawProgress, now: now)
                if !isAnimating {
                    isAnimating = true
                }
            } else if isAnimating {
                physics.beginFinish(now: now)
            }
        }
        .onChange(of: rawProgress) { _, nextP in
            if isLoading {
                physics.updateEngineProgress(nextP)
            }
        }
    }

    private func syncForTabSwitch(isInitialMount: Bool) {
        let now = Date.timeIntervalSinceReferenceDate
        if isLoading {
            physics.resetImmediate(for: tabId)
            physics.beginOrResume(tabId: tabId, rawProgress: rawProgress, now: now)
            if !isInitialMount && rawProgress > 0.18 && rawProgress < 0.95 {
                physics.displayProgress = rawProgress
                physics.masterOpacity = 1.0
            }
            isAnimating = true
        } else {
            physics.resetImmediate(for: tabId)
            isAnimating = false
        }
    }

    private func drawFluorescentFrame(
        in context: inout GraphicsContext,
        size: CGSize,
        now: TimeInterval
    ) {
        let w = size.width
        let h = size.height
        guard w > 8, h > 6 else { return }

        physics.step(now: now, isLoading: isLoading, rawProgress: rawProgress)

        if physics.isCompleted {
            if !physics.didScheduleStop {
                physics.didScheduleStop = true
                DispatchQueue.main.async {
                    if !self.isLoading && self.physics.isCompleted {
                        self.isAnimating = false
                    }
                }
            }
            return
        }

        let opacity = min(1.0, max(0.0, physics.masterOpacity))
        guard opacity > 0.003 else { return }

        let fullRect = CGRect(origin: .zero, size: size)
        let pillPath = Path(roundedRect: fullRect, cornerRadius: cornerRadius, style: .continuous)

        context.clip(to: pillPath)
        context.opacity = opacity

        let p = CGFloat(min(1.045, max(0.025, physics.displayProgress)))
        let headX = max(24.0, w * p)
        let featherW = min(30.0, max(15.0, headX * 0.14))

        // Full-span traveling Gaussian wave (`sin(π * phase)` envelope -> 0 pop-in, glides 100% to `headX`, 0 snap-back)
        let waveStart = -0.14 * headX
        let waveEnd = headX + 0.06 * headX
        let waveCenterX = waveStart + CGFloat(physics.wavePhase) * (waveEnd - waveStart)
        let waveSigma = max(48.0, headX * 0.23)
        let waveAmp = CGFloat(Foundation.sin(Double.pi * physics.wavePhase))

        let crestCenterX = headX - featherW * 0.42
        let crestSigma = max(18.0, min(42.0, headX * 0.14))

        let stopCount = 18
        let tailLimit = headX + 6.0
        let solidLimit = headX - featherW
        let maxU = min(1.0, max(0.02, tailLimit / w))

        var bloomStops: [Gradient.Stop] = []
        var rimStops: [Gradient.Stop] = []
        bloomStops.reserveCapacity(stopCount + 2)
        rimStops.reserveCapacity(stopCount + 2)

        for i in 0...stopCount {
            let u = maxU * (CGFloat(i) / CGFloat(stopCount))
            let x = u * w

            // Smoothstep leading-edge envelope `E(x)` (silky C¹ feather to 0 ahead of `headX`)
            let env: CGFloat
            if x <= solidLimit {
                env = 1.0
            } else if x >= tailLimit {
                env = 0.0
            } else {
                let t = (tailLimit - x) / max(1.0, tailLimit - solidLimit)
                env = t * t * (3.0 - 2.0 * t)
            }

            if env <= 0.001 {
                bloomStops.append(.init(color: .clear, location: u))
                rimStops.append(.init(color: .clear, location: u))
                continue
            }

            // Base comet gradient: calm anchored left tail -> brighter toward advancing front
            let spanRatio = min(1.0, max(0.0, x / max(1.0, headX)))
            let baseBody = 0.36 + 0.42 * CGFloat(Foundation.pow(Double(spanRatio), 1.30))

            // Leading comet crest glow
            let dCrest = (x - crestCenterX) / crestSigma
            let crest = CGFloat(Foundation.exp(-Double(dCrest * dCrest)))

            // Traveling fluorescent pulse across the full active span
            let dWave = (x - waveCenterX) / waveSigma
            let wave = waveAmp * CGFloat(Foundation.exp(-Double(dWave * dWave)))

            let energy = env * min(1.38, baseBody + 0.34 * crest + 0.48 * wave)
            let hotness = min(1.0, 0.62 * crest + 0.56 * wave)

            // Interpolate from electric cyan-aqua -> luminous icy cyan-white at wave & crest peaks
            let rBase: Double = isDark ? 0.11 : 0.04
            let gBase: Double = isDark ? 0.82 : 0.72
            let bBase: Double = isDark ? 0.94 : 0.88

            let rHot: Double = isDark ? 0.64 : 0.30
            let gHot: Double = isDark ? 0.97 : 0.89
            let bHot: Double = 1.00

            let hFrac = Double(hotness)
            let r = rBase + (rHot - rBase) * hFrac
            let g = gBase + (gHot - gBase) * hFrac
            let b = bBase + (bHot - bBase) * hFrac

            let bloomAlpha = min(isDark ? 0.25 : 0.17, Double(energy) * (isDark ? 0.185 : 0.125))
            let rimAlpha = min(1.0, Double(energy) * (isDark ? 0.86 : 0.80) + Double(hotness * env) * 0.22)

            bloomStops.append(.init(color: Color(.sRGB, red: r, green: g, blue: b, opacity: bloomAlpha), location: u))
            rimStops.append(.init(color: Color(.sRGB, red: r, green: g, blue: b, opacity: rimAlpha), location: u))
        }

        if maxU < 0.999 {
            let clearLoc = min(1.0, maxU + 0.001)
            bloomStops.append(.init(color: .clear, location: clearLoc))
            rimStops.append(.init(color: .clear, location: clearLoc))
        }

        // 1. Low-slung bottom fluorescent aurora bloom (confined to bottom ~10.5pt so upper text stays crystal-clear!)
        let bloomHeight = min(h * 0.39, 10.5)
        let bloomTopCut = max(0.0, min(0.95, (h - bloomHeight) / h))
        context.drawLayer { layer in
            let bloomRect = CGRect(x: 0, y: h - bloomHeight, width: w, height: bloomHeight)
            layer.fill(
                Path(bloomRect),
                with: .linearGradient(
                    Gradient(stops: bloomStops),
                    startPoint: CGPoint(x: 0, y: h),
                    endPoint: CGPoint(x: w, y: h)
                )
            )
            layer.blendMode = .destinationIn
            layer.fill(
                Path(fullRect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: bloomTopCut),
                        .init(color: .white.opacity(0.20), location: bloomTopCut + (1.0 - bloomTopCut) * 0.42),
                        .init(color: .white.opacity(0.62), location: bloomTopCut + (1.0 - bloomTopCut) * 0.76),
                        .init(color: .white, location: 1.0)
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: h)
                )
            )
        }

        // 2. Crisp 1.45pt bottom neon filament wrapping delicately up the lower rounded corners
        let rimCornerHeight = min(h * 0.30, 8.0)
        let rimTopCut = max(0.0, min(0.95, (h - rimCornerHeight) / h))
        context.drawLayer { layer in
            let insetRect = fullRect.insetBy(dx: 0.65, dy: 0.65)
            let insetPill = Path(
                roundedRect: insetRect,
                cornerRadius: max(1.0, cornerRadius - 0.65),
                style: .continuous
            )
            layer.stroke(
                insetPill,
                with: .linearGradient(
                    Gradient(stops: rimStops),
                    startPoint: CGPoint(x: 0, y: h),
                    endPoint: CGPoint(x: w, y: h)
                ),
                lineWidth: 1.45
            )
            layer.blendMode = .destinationIn
            layer.fill(
                Path(fullRect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: rimTopCut),
                        .init(color: .white.opacity(0.42), location: rimTopCut + (1.0 - rimTopCut) * 0.48),
                        .init(color: .white, location: rimTopCut + (1.0 - rimTopCut) * 0.84),
                        .init(color: .white, location: 1.0)
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: h)
                )
            )
        }
    }
}
