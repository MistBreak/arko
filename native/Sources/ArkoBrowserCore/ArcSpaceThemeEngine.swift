import Foundation

/// Browser shell layout mode aligned 1:1 with `main` branch (`LayoutMode = 'horizontal' | 'vertical'`).
public enum ArkoLayoutMode: String, Codable, Sendable, CaseIterable {
    case vertical
    case horizontal
}

/// Tab folder / group palette aligned 1:1 with `main` branch (`TabGroupColor`).
public enum ArkoTabGroupColor: String, Codable, Sendable, CaseIterable {
    case indigo
    case emerald
    case amber
    case rose
    case sky
    case violet

    public var hex: String {
        switch self {
        case .indigo: return "#6366F1"
        case .emerald: return "#10B981"
        case .amber: return "#F59E0B"
        case .rose: return "#F43F5E"
        case .sky: return "#0EA5E9"
        case .violet: return "#8B5CF6"
        }
    }

    public func label(isZh: Bool) -> String {
        switch self {
        case .indigo: return isZh ? "靛蓝" : "Indigo"
        case .emerald: return isZh ? "翡翠" : "Emerald"
        case .amber: return isZh ? "琥珀" : "Amber"
        case .rose: return isZh ? "珊瑚" : "Rose"
        case .sky: return isZh ? "晴空" : "Sky"
        case .violet: return isZh ? "紫罗兰" : "Violet"
        }
    }

    public static func from(hex rawHex: String) -> ArkoTabGroupColor {
        let norm = ArcSpaceThemeEngine.normalizeSpaceHex(rawHex, fallback: "#6366F1")
        for c in allCases where c.hex == norm {
            return c
        }
        return .indigo
    }
}

/// User-defined or builtin slash skill aligned 1:1 with `main` branch (`SlashSkill`).
public struct ArkoCustomSlashSkill: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var command: String
    public var icon: String
    public var label: String
    public var description: String
    public var promptTemplate: String
    public var contextScope: String // "active" | "all-tabs" | "none"
    public var executionKind: String // "ai" | "local-markdown" | "local-screenshot" | "organize-tabs"
    public var isBuiltin: Bool

    public init(
        id: String = "skill-\(UUID().uuidString.prefix(8).lowercased())",
        command: String,
        icon: String = "✨",
        label: String,
        description: String = "",
        promptTemplate: String,
        contextScope: String = "active",
        executionKind: String = "ai",
        isBuiltin: Bool = false
    ) {
        self.id = id
        self.command = Self.normalizeCommand(command)
        self.icon = icon.isEmpty ? "✨" : icon
        self.label = label
        self.description = description
        self.promptTemplate = promptTemplate
        self.contextScope = contextScope
        self.executionKind = executionKind
        self.isBuiltin = isBuiltin
    }

    public static func normalizeCommand(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out = String.UnicodeScalarView()
        out.reserveCapacity(trimmed.utf8.count)
        var started = false
        var pendingHyphen = false
        for s in trimmed.unicodeScalars {
            if !started && s == "/" {
                continue
            }
            started = true
            if s.properties.isWhitespace {
                if !out.isEmpty { pendingHyphen = true }
                continue
            }
            let v = s.value
            let allowed = (v >= 0x61 && v <= 0x7A)
                || (v >= 0x30 && v <= 0x39)
                || v == 0x5F
                || v == 0x2D
                || (v >= 0x4E00 && v <= 0x9FA5)
            if allowed {
                if pendingHyphen {
                    out.append("-")
                    pendingHyphen = false
                }
                out.append(s)
            }
        }
        let cleaned = String(out)
        return cleaned.isEmpty ? "" : "/\(cleaned)"
    }
}

/// Normalized sRGB color value in `[0.0, 1.0]` for direct AppKit `NSColor` / `CGColor` / SwiftUI `Color` creation.
public struct ArkoRGBA: Sendable, Equatable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = max(0.0, min(1.0, r))
        self.g = max(0.0, min(1.0, g))
        self.b = max(0.0, min(1.0, b))
        self.a = max(0.0, min(1.0, a))
    }

    public init(r255: Int, g255: Int, b255: Int, alpha: Double = 1.0) {
        self.init(
            r: Double(r255) / 255.0,
            g: Double(g255) / 255.0,
            b: Double(b255) / 255.0,
            a: alpha
        )
    }
}

public struct ArkoSpaceAccentPreset: Identifiable, Sendable, Equatable {
    public var id: String { hex }
    public let hex: String
    public let nameEn: String
    public let nameZh: String

    public func label(isZh: Bool) -> String {
        isZh ? nameZh : nameEn
    }
}

/// Complete atmospheric glass & frame tokens ported 1:1 from `main:src/shared/space-theme.ts`.
public struct ArcSpaceThemeTokens: Sendable, Equatable {
    public let accentHex: String
    public let accentRGBA: ArkoRGBA

    // Vertical Sidebar multi-stop atmospheric gradient + radial top-left aura
    public let sidebarRadialAura: ArkoRGBA
    public let sidebarTopMix: ArkoRGBA
    public let sidebarMidMix: ArkoRGBA
    public let sidebarBotMix: ArkoRGBA
    public let sidebarBorder: ArkoRGBA

    // Adaptive Top Bar & Horizontal Chrome header gradients
    public let topBarLeft: ArkoRGBA
    public let topBarMid: ArkoRGBA
    public let topBarRight: ArkoRGBA
    public let topBarBorder: ArkoRGBA

    public let horizontalHeaderTop: ArkoRGBA
    public let horizontalHeaderBot: ArkoRGBA

    // Dividers, Space Badges, HUDs, Tabs & Favorites Tiles
    public let divider: ArkoRGBA
    public let spaceBadgeBg: ArkoRGBA
    public let spaceBadgeBorder: ArkoRGBA
    public let hudBackground: ArkoRGBA
    public let hudBorder: ArkoRGBA

    public let activeTabBg: ArkoRGBA
    public let activeTabBorder: ArkoRGBA
    public let favIdleTop: ArkoRGBA
    public let favIdleBot: ArkoRGBA
    public let favActiveTop: ArkoRGBA
    public let favActiveBot: ArkoRGBA
    public let favActiveBorder: ArkoRGBA
}

public enum ArcSpaceThemeEngine {
    public static let fallbackHex = "#4F46E5"

    public static let accentPresets: [ArkoSpaceAccentPreset] = [
        .init(hex: "#4F46E5", nameEn: "Indigo", nameZh: "靛蓝"),
        .init(hex: "#0EA5E9", nameEn: "Ocean", nameZh: "海蔚"),
        .init(hex: "#10B981", nameEn: "Emerald", nameZh: "翡翠"),
        .init(hex: "#F59E0B", nameEn: "Amber", nameZh: "琥珀"),
        .init(hex: "#F43F5E", nameEn: "Rose", nameZh: "玫瑰"),
        .init(hex: "#8B5CF6", nameEn: "Violet", nameZh: "紫罗兰"),
        .init(hex: "#EC4899", nameEn: "Magenta", nameZh: "品红"),
        .init(hex: "#14B8A6", nameEn: "Teal", nameZh: "青碧"),
        .init(hex: "#F97316", nameEn: "Sunset", nameZh: "落日橙"),
        .init(hex: "#64748B", nameEn: "Slate", nameZh: "岩灰")
    ]

    public static let emojiPresets: [String] = [
        "🌿", "⚡️", "🚀", "💻", "🎨", "📚", "🔬", "🎯",
        "🌐", "🧠", "🛠️", "📈", "🎵", "🏠", "✈️", "🎮",
        "📝", "💡", "🔒", "☕️", "🌟", "🧪", "📦", "🔥"
    ]

    private static let themeCacheLock = NSLock()
    nonisolated(unsafe) private static var themeCache: [String: ArcSpaceThemeTokens] = [:]

    @inline(__always)
    private static func hexNibble(_ b: UInt8) -> Int? {
        if b >= 0x30 && b <= 0x39 { return Int(b - 0x30) }
        if b >= 0x41 && b <= 0x46 { return Int(b - 0x41 + 10) }
        if b >= 0x61 && b <= 0x66 { return Int(b - 0x61 + 10) }
        return nil
    }

    @inline(__always)
    private static func hexUpperChar(_ nibble: Int) -> UInt8 {
        nibble < 10 ? UInt8(0x30 + nibble) : UInt8(0x41 + nibble - 10)
    }

    private static func parseAndNormalizeHexBytes(_ raw: String?) -> (hex: String, rgb: (Int, Int, Int))? {
        guard let raw else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(7)
        for b in raw.utf8 {
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { continue }
            bytes.append(b)
            if bytes.count > 8 { return nil }
        }
        guard bytes.first == 0x23 else { return nil }
        if bytes.count == 7 {
            guard let n0 = hexNibble(bytes[1]), let n1 = hexNibble(bytes[2]),
                  let n2 = hexNibble(bytes[3]), let n3 = hexNibble(bytes[4]),
                  let n4 = hexNibble(bytes[5]), let n5 = hexNibble(bytes[6])
            else { return nil }
            let out: [UInt8] = [
                0x23,
                hexUpperChar(n0), hexUpperChar(n1),
                hexUpperChar(n2), hexUpperChar(n3),
                hexUpperChar(n4), hexUpperChar(n5)
            ]
            return (String(decoding: out, as: UTF8.self), ((n0 << 4) | n1, (n2 << 4) | n3, (n4 << 4) | n5))
        } else if bytes.count == 4 {
            guard let n0 = hexNibble(bytes[1]),
                  let n1 = hexNibble(bytes[2]),
                  let n2 = hexNibble(bytes[3])
            else { return nil }
            let c0 = hexUpperChar(n0)
            let c1 = hexUpperChar(n1)
            let c2 = hexUpperChar(n2)
            let out: [UInt8] = [0x23, c0, c0, c1, c1, c2, c2]
            return (String(decoding: out, as: UTF8.self), ((n0 << 4) | n0, (n1 << 4) | n1, (n2 << 4) | n2))
        }
        return nil
    }

    public static func normalizeSpaceHex(_ raw: String?, fallback: String = fallbackHex) -> String {
        parseAndNormalizeHexBytes(raw)?.hex ?? fallback
    }

    public static func parseHexRGB(_ hex: String?) -> (Int, Int, Int) {
        parseAndNormalizeHexBytes(hex)?.rgb ?? (79, 70, 229)
    }

    public static func rgbToHex(_ r: Double, _ g: Double, _ b: Double) -> String {
        let clamp: (Double) -> Int = { max(0, min(255, Int($0.rounded()))) }
        return String(format: "#%02X%02X%02X", clamp(r), clamp(g), clamp(b))
    }

    /// Smoothly interpolates between two Space accent colors during two-finger trackpad swipes.
    public static func interpolateSpaceHex(_ hexA: String, _ hexB: String, progress: Double) -> String {
        let t = max(0.0, min(1.0, progress))
        if t <= 0.001 { return normalizeSpaceHex(hexA) }
        if t >= 0.999 { return normalizeSpaceHex(hexB) }
        let (r1, g1, b1) = parseHexRGB(hexA)
        let (r2, g2, b2) = parseHexRGB(hexB)
        return rgbToHex(
            Double(r1) + Double(r2 - r1) * t,
            Double(g1) + Double(g2 - g1) * t,
            Double(b1) + Double(b2 - b1) * t
        )
    }

    public static func pickNextDistinctSpaceColor(existingColors: [String]) -> String {
        let used = Set(existingColors.map { normalizeSpaceHex($0) })
        let vibrant = accentPresets.filter { $0.hex != "#64748B" }
        if let unused = vibrant.first(where: { !used.contains($0.hex) }) {
            return unused.hex
        }
        guard !vibrant.isEmpty else { return fallbackHex }
        return vibrant[existingColors.count % vibrant.count].hex
    }

    private static func mixRGBA(
        base: (Int, Int, Int),
        tint: (Int, Int, Int),
        weight: Double,
        alpha: Double
    ) -> ArkoRGBA {
        let w = max(0.0, min(1.0, weight))
        let r = Double(base.0) * (1.0 - w) + Double(tint.0) * w
        let g = Double(base.1) * (1.0 - w) + Double(tint.1) * w
        let b = Double(base.2) * (1.0 - w) + Double(tint.2) * w
        return ArkoRGBA(r: r / 255.0, g: g / 255.0, b: b / 255.0, a: alpha)
    }

    private static func softenTint(
        _ rgb: (Int, Int, Int),
        toward target: (Double, Double, Double),
        amount: Double
    ) -> (Int, Int, Int) {
        let t = max(0.0, min(1.0, amount))
        let clamp: (Double) -> Int = { max(0, min(255, Int($0.rounded()))) }
        return (
            clamp(Double(rgb.0) * (1.0 - t) + target.0 * t),
            clamp(Double(rgb.1) * (1.0 - t) + target.1 * t),
            clamp(Double(rgb.2) * (1.0 - t) + target.2 * t)
        )
    }

    public static func computeTheme(accentHex: String?, isDark: Bool) -> ArcSpaceThemeTokens {
        let parsed = parseAndNormalizeHexBytes(accentHex) ?? (fallbackHex, (79, 70, 229))
        let norm = parsed.hex
        let cacheKey = isDark ? "D:\(norm)" : "L:\(norm)"
        themeCacheLock.lock()
        if let cached = themeCache[cacheKey] {
            themeCacheLock.unlock()
            return cached
        }
        themeCacheLock.unlock()

        let computed = computeThemeUncached(norm: norm, rgb: parsed.rgb, isDark: isDark)

        themeCacheLock.lock()
        if themeCache.count >= 128 {
            themeCache.removeAll(keepingCapacity: true)
        }
        themeCache[cacheKey] = computed
        themeCacheLock.unlock()
        return computed
    }

    private static func computeThemeUncached(
        norm: String,
        rgb: (Int, Int, Int),
        isDark: Bool
    ) -> ArcSpaceThemeTokens {
        let (r, g, b) = rgb
        let accent = ArkoRGBA(r255: r, g255: g, b255: b, alpha: 1.0)
        let isNeutral = (max(r, max(g, b)) - min(r, min(g, b))) < 24

        if isDark {
            // Balanced Arc ↔ Dia midpoint: lighter, breathable frosted graphite-slate glass
            // with pastel-softened Space hue (less neon than Arc, noticeably lighter & warmer than Dia's obsidian)
            let softDarkTint = softenTint(rgb, toward: (218.0, 222.0, 232.0), amount: 0.18)

            let topMix = mixRGBA(base: (38, 40, 46), tint: softDarkTint, weight: isNeutral ? 0.075 : 0.175, alpha: 0.74)
            let midMix = mixRGBA(base: (34, 36, 42), tint: softDarkTint, weight: isNeutral ? 0.050 : 0.120, alpha: 0.78)
            let botMix = mixRGBA(base: (31, 32, 38), tint: softDarkTint, weight: isNeutral ? 0.032 : 0.078, alpha: 0.82)

            let barLeft = mixRGBA(base: (37, 39, 45), tint: softDarkTint, weight: isNeutral ? 0.070 : 0.160, alpha: 0.76)
            let barMid = mixRGBA(base: (34, 36, 42), tint: softDarkTint, weight: isNeutral ? 0.048 : 0.110, alpha: 0.80)
            let barRight = mixRGBA(base: (32, 33, 39), tint: softDarkTint, weight: isNeutral ? 0.030 : 0.070, alpha: 0.83)

            let horizTop = mixRGBA(base: (38, 40, 46), tint: softDarkTint, weight: isNeutral ? 0.075 : 0.170, alpha: 0.76)
            let horizBot = mixRGBA(base: (33, 35, 41), tint: softDarkTint, weight: isNeutral ? 0.045 : 0.105, alpha: 0.82)

            return ArcSpaceThemeTokens(
                accentHex: norm,
                accentRGBA: accent,
                sidebarRadialAura: ArkoRGBA(
                    r255: softDarkTint.0,
                    g255: softDarkTint.1,
                    b255: softDarkTint.2,
                    alpha: isNeutral ? 0.06 : 0.145
                ),
                sidebarTopMix: topMix,
                sidebarMidMix: midMix,
                sidebarBotMix: botMix,
                sidebarBorder: isNeutral
                    ? ArkoRGBA(r: 1, g: 1, b: 1, a: 0.10)
                    : mixRGBA(base: (255, 255, 255), tint: softDarkTint, weight: 0.42, alpha: 0.145),
                topBarLeft: barLeft,
                topBarMid: barMid,
                topBarRight: barRight,
                topBarBorder: isNeutral
                    ? ArkoRGBA(r: 1, g: 1, b: 1, a: 0.085)
                    : mixRGBA(base: (255, 255, 255), tint: softDarkTint, weight: 0.36, alpha: 0.12),
                horizontalHeaderTop: horizTop,
                horizontalHeaderBot: horizBot,
                divider: isNeutral
                    ? ArkoRGBA(r: 1, g: 1, b: 1, a: 0.08)
                    : mixRGBA(base: (255, 255, 255), tint: softDarkTint, weight: 0.35, alpha: 0.11),
                spaceBadgeBg: isNeutral
                    ? ArkoRGBA(r: 1, g: 1, b: 1, a: 0.10)
                    : ArkoRGBA(r255: softDarkTint.0, g255: softDarkTint.1, b255: softDarkTint.2, alpha: 0.18),
                spaceBadgeBorder: isNeutral
                    ? ArkoRGBA(r: 1, g: 1, b: 1, a: 0.15)
                    : ArkoRGBA(r255: softDarkTint.0, g255: softDarkTint.1, b255: softDarkTint.2, alpha: 0.34),
                hudBackground: mixRGBA(base: (34, 35, 41), tint: softDarkTint, weight: isNeutral ? 0.07 : 0.15, alpha: 0.92),
                hudBorder: isNeutral
                    ? ArkoRGBA(r: 1, g: 1, b: 1, a: 0.14)
                    : mixRGBA(base: (255, 255, 255), tint: softDarkTint, weight: 0.40, alpha: 0.22),
                activeTabBg: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.14),
                activeTabBorder: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.10),
                favIdleTop: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.09),
                favIdleBot: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.08),
                favActiveTop: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.18),
                favActiveBot: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.15),
                favActiveBorder: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.46)
            )
        } else {
            // Balanced Arc ↔ Dia midpoint in light mode: airy pastel milk-glass
            // (cleaner & lighter than Dia's grey stone, calmer than Arc's candy wash)
            let softLightTint = softenTint(rgb, toward: (255.0, 255.0, 255.0), amount: 0.24)

            let topMix = mixRGBA(base: (250, 251, 254), tint: softLightTint, weight: isNeutral ? 0.065 : 0.145, alpha: 0.73)
            let midMix = mixRGBA(base: (249, 250, 253), tint: softLightTint, weight: isNeutral ? 0.045 : 0.100, alpha: 0.77)
            let botMix = mixRGBA(base: (248, 249, 252), tint: softLightTint, weight: isNeutral ? 0.028 : 0.065, alpha: 0.81)

            let barLeft = mixRGBA(base: (250, 251, 254), tint: softLightTint, weight: isNeutral ? 0.058 : 0.130, alpha: 0.75)
            let barMid = mixRGBA(base: (249, 250, 253), tint: softLightTint, weight: isNeutral ? 0.040 : 0.088, alpha: 0.79)
            let barRight = mixRGBA(base: (250, 250, 253), tint: softLightTint, weight: isNeutral ? 0.022 : 0.050, alpha: 0.83)

            let horizTop = mixRGBA(base: (250, 251, 254), tint: softLightTint, weight: isNeutral ? 0.065 : 0.140, alpha: 0.75)
            let horizBot = mixRGBA(base: (249, 250, 253), tint: softLightTint, weight: isNeutral ? 0.040 : 0.088, alpha: 0.81)

            return ArcSpaceThemeTokens(
                accentHex: norm,
                accentRGBA: accent,
                sidebarRadialAura: ArkoRGBA(
                    r255: softLightTint.0,
                    g255: softLightTint.1,
                    b255: softLightTint.2,
                    alpha: isNeutral ? 0.055 : 0.135
                ),
                sidebarTopMix: topMix,
                sidebarMidMix: midMix,
                sidebarBotMix: botMix,
                sidebarBorder: isNeutral
                    ? ArkoRGBA(r255: 15, g255: 23, b255: 42, alpha: 0.08)
                    : mixRGBA(base: (15, 23, 42), tint: rgb, weight: 0.55, alpha: 0.13),
                topBarLeft: barLeft,
                topBarMid: barMid,
                topBarRight: barRight,
                topBarBorder: isNeutral
                    ? ArkoRGBA(r255: 15, g255: 23, b255: 42, alpha: 0.07)
                    : mixRGBA(base: (15, 23, 42), tint: rgb, weight: 0.50, alpha: 0.115),
                horizontalHeaderTop: horizTop,
                horizontalHeaderBot: horizBot,
                divider: isNeutral
                    ? ArkoRGBA(r255: 15, g255: 23, b255: 42, alpha: 0.07)
                    : mixRGBA(base: (15, 23, 42), tint: rgb, weight: 0.52, alpha: 0.115),
                spaceBadgeBg: ArkoRGBA(r255: r, g255: g, b255: b, alpha: 0.125),
                spaceBadgeBorder: ArkoRGBA(r255: r, g255: g, b255: b, alpha: 0.26),
                hudBackground: mixRGBA(base: (255, 255, 255), tint: softLightTint, weight: 0.10, alpha: 0.92),
                hudBorder: isNeutral
                    ? ArkoRGBA(r255: 15, g255: 23, b255: 42, alpha: 0.10)
                    : mixRGBA(base: (15, 23, 42), tint: rgb, weight: 0.55, alpha: 0.18),
                activeTabBg: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.88),
                activeTabBorder: ArkoRGBA(r255: 15, g255: 23, b255: 42, alpha: 0.055),
                favIdleTop: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.60),
                favIdleBot: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.48),
                favActiveTop: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.96),
                favActiveBot: ArkoRGBA(r: 1, g: 1, b: 1, a: 0.92),
                favActiveBorder: ArkoRGBA(r255: 24, g255: 24, b255: 27, alpha: 0.20)
            )
        }
    }
}
