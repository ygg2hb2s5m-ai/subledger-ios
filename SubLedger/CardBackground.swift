import Combine
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

enum CardBackgroundGroup: String, CaseIterable, Identifiable {
    case category, solid, landscape, abstract, metal, tech, texture, gradient, dynamic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .category: return LedgerLocalization.text("分类")
        case .solid: return LedgerLocalization.text("纯色")
        case .landscape: return LedgerLocalization.text("自然风景")
        case .abstract: return LedgerLocalization.text("抽象艺术")
        case .metal: return LedgerLocalization.text("金属材质")
        case .tech: return LedgerLocalization.text("科技视觉")
        case .texture: return LedgerLocalization.text("质感纹理")
        case .gradient: return LedgerLocalization.text("渐变光影")
        case .dynamic: return LedgerLocalization.text("动态主题")
        }
    }
}

struct CardBackgroundPreset: Identifiable {
    fileprivate enum Pattern: Equatable {
        case engraved(SubscriptionCategory)
        case plain, mountains, sea, forest, dunes, aurora, horizon, clouds
        case flow, facets, ink, prism, waves, folded, orbit
        case brushed, satin, grid, stars, fiber, particles, marble, leather, silk, frost, carbon, paper
    }

    let id: String
    fileprivate let titleKey: String
    let group: CardBackgroundGroup
    fileprivate let start: UInt32
    fileprivate let end: UInt32
    fileprivate let accent: UInt32
    fileprivate let pattern: Pattern
    fileprivate var prefersDarkInk = false

    var title: String { LedgerLocalization.text(titleKey) }
    var isAnimated: Bool { group == .dynamic }
}

enum CardBackgroundCatalog {
    static let presets: [CardBackgroundPreset] = SubscriptionCategory.allCases.map(recommended) + [
        solid("obsidian", "深黑", 0x191A1E, 0xBCC4DD),
        solid("graphite", "石墨灰", 0x333A43, 0xC6D4DD),
        solid("ivory", "象牙白", 0xF2E8D8, 0x897356, darkInk: true),
        solid("deep-sea", "深海蓝", 0x162D4A, 0xA7C8F0),
        solid("forest-green", "墨绿色", 0x233F35, 0xA9DBC4),
        solid("wine", "酒红", 0x512E40, 0xEFC1D2),
        solid("clay", "陶土", 0xCEB59F, 0x775043, darkInk: true),

        preset("alpine", "雪线", .landscape, 0x243448, 0x162238, 0xA9C5DA, .mountains),
        preset("tideline", "潮汐", .landscape, 0x145160, 0x142B4D, 0x91D3D4, .sea),
        preset("cedar-dusk", "杉林暮色", .landscape, 0x304E40, 0x172A27, 0xA9C49C, .forest),
        preset("dune", "远沙", .landscape, 0x633E38, 0x3C2832, 0xF2BA90, .dunes),
        preset("polar-sky", "极地夜空", .landscape, 0x272A52, 0x14243B, 0x79D6BE, .aurora),
        preset("sunset", "暮日", .landscape, 0x643C48, 0x302C4B, 0xFCC194, .horizon),
        preset("cloud-bank", "云海", .landscape, 0xE3E4E9, 0xAEBFD1, 0xFFFFFF, .clouds, darkInk: true),

        preset("liquid", "液态光谱", .abstract, 0x463366, 0x1E3051, 0xBAA9DB, .flow),
        preset("geometry", "几何切面", .abstract, 0x3A455E, 0x232C3D, 0x9AB0C4, .facets),
        preset("ink", "墨迹", .abstract, 0x2E3037, 0x191C23, 0xA0B7B2, .ink),
        preset("prism", "棱镜", .abstract, 0x423D59, 0x233E50, 0xE9A9B8, .prism),
        preset("ripple", "余波", .abstract, 0x1E4D51, 0x1F343B, 0x93CDC5, .waves),
        preset("folded", "折叠色域", .abstract, 0x674550, 0x382D44, 0xD8AFAA, .folded),
        preset("orbit", "轨道", .abstract, 0x30364B, 0x282733, 0xC8B4D8, .orbit),

        preset("titanium", "钛金属", .metal, 0x424F58, 0x27323D, 0xCFD5D3, .brushed),
        preset("satin-silver", "磨砂银", .metal, 0xEBEFF0, 0xAEBBC4, 0xFFFFFF, .satin, darkInk: true),
        preset("brushed-steel", "拉丝钢", .metal, 0x4D556D, 0x292E40, 0xDDE3EC, .brushed),
        preset("champagne", "香槟金", .metal, 0xE3C6A2, 0xB49D7D, 0xFFF4DC, .satin, darkInk: true),
        preset("black-alloy", "黑色合金", .metal, 0x383B45, 0x1A1D26, 0x9FA3B5, .brushed),
        preset("bronze", "暖铜", .metal, 0x644539, 0x342C2C, 0xE9B691, .satin),

        preset("starfield", "星尘", .tech, 0x222B48, 0x171D32, 0xDAE1ED, .stars),
        preset("fiber", "光纤", .tech, 0x2A4857, 0x182D41, 0x8DE0D5, .fiber),
        preset("grid", "远景网格", .tech, 0x343A56, 0x232538, 0xA8BCE3, .grid),
        preset("pulse", "脉冲", .tech, 0x534062, 0x252742, 0xFAB5BB, .fiber),
        preset("particles", "微光粒子", .tech, 0x1F4548, 0x1D3138, 0xBADAD6, .particles),

        preset("marble", "大理石", .texture, 0xE6E6DF, 0xBCC6C3, 0x657778, .marble, darkInk: true),
        preset("leather", "皮纹", .texture, 0x5B4339, 0x322A2B, 0xC79E7F, .leather),
        preset("silk", "丝绸", .texture, 0x54475E, 0x352C47, 0xD6B6D6, .silk),
        preset("frosted", "磨砂玻璃", .texture, 0xDFE8E9, 0xAFC7CF, 0xFFFFFF, .frost, darkInk: true),
        preset("carbon", "碳纤维", .texture, 0x333740, 0x20242B, 0x96A1AD, .carbon),
        preset("paper", "细颗粒纸", .texture, 0xEEE3CE, 0xD6C1A2, 0x9D795A, .paper, darkInk: true),

        preset("ocean", "海洋渐变", .gradient, 0x1D5364, 0x243B5F, 0x8FC6DF, .plain),
        preset("dawn", "晨曦渐变", .gradient, 0xF0C8AB, 0xBFAFC8, 0xFEE3C7, .plain, darkInk: true),
        preset("night", "暗夜渐变", .gradient, 0x34304A, 0x1B253C, 0xBEB4EA, .plain),
        preset("iridescent", "虹彩渐变", .gradient, 0x58647F, 0x3D334F, 0xDCA9D6, .plain),
        preset("aurora", "极光渐变", .gradient, 0x356368, 0x26324E, 0xA5DAC8, .plain),
        preset("ember", "余烬渐变", .gradient, 0x674533, 0x4B3243, 0xE9AE8C, .plain),

        preset("flow-motion", "流体微动", .dynamic, 0x42395E, 0x25354E, 0xC8A3DD, .flow),
        preset("metal-motion", "钛光流转", .dynamic, 0x46505D, 0x242C3B, 0xD3DAEB, .brushed),
        preset("aurora-motion", "浮动极光", .dynamic, 0x294658, 0x1C2946, 0x88DDC2, .aurora),
        preset("stars-motion", "星尘漂移", .dynamic, 0x293658, 0x1A213A, 0xE3E6EF, .stars),
        preset("prism-motion", "虹彩折射", .dynamic, 0x534461, 0x2B3C56, 0xE6B4C7, .prism),
        preset("horizon-motion", "浮光地平线", .dynamic, 0x604355, 0x302D4A, 0xF0BF9B, .horizon),
        preset("wave-motion", "缓慢浪涌", .dynamic, 0x295864, 0x1E374E, 0xACD7DA, .sea),
        preset("grid-motion", "远景网格微动", .dynamic, 0x393C59, 0x24253A, 0xBAC7EA, .grid),
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: presets.map { ($0.id, $0) })

    static func preset(withID id: String) -> CardBackgroundPreset? { byID[id] }
    static func contains(id: String) -> Bool { byID[id] != nil }

    static func recommended(for category: SubscriptionCategory) -> CardBackgroundPreset {
        func printEdition(_ start: UInt32, _ end: UInt32, _ foil: UInt32, darkInk: Bool = false) -> CardBackgroundPreset {
            preset("print-\(category.rawValue)", category.titleKey, .category, start, end, foil,
                   .engraved(category), darkInk: darkInk)
        }
        switch category {
        case .entertainment: return printEdition(0xA44534, 0x762C2A, 0xFFD7AB)
        case .education: return printEdition(0xF6EACF, 0xE6C995, 0x64442D, darkInk: true)
        case .productivity: return printEdition(0x116156, 0x093E3B, 0xB6F1D6)
        case .health: return printEdition(0x8A364F, 0x56253F, 0xFFD3D4)
        case .utilities: return printEdition(0x504593, 0x2C2A66, 0xDDD6FF)
        case .storage: return printEdition(0x255F9C, 0x153969, 0xCBE9FF)
        case .other: return printEdition(0x434B54, 0x282C37, 0xEDDDB7)
        }
    }

    static func resolved(appearance: CardAppearance?, defaultID: String, category: SubscriptionCategory) -> CardBackgroundPreset {
        if let selected = appearance?.preset, let preset = byID[selected] { return preset }
        return byID[defaultID] ?? recommended(for: category)
    }

    private static func solid(_ id: String, _ title: String, _ color: UInt32, _ accent: UInt32,
                              darkInk: Bool = false) -> CardBackgroundPreset {
        preset(id, title, .solid, color, color, accent, .plain, darkInk: darkInk)
    }

    private static func preset(_ id: String, _ title: String, _ group: CardBackgroundGroup,
                               _ start: UInt32, _ end: UInt32, _ accent: UInt32, _ pattern: CardBackgroundPreset.Pattern,
                               darkInk: Bool = false) -> CardBackgroundPreset {
        CardBackgroundPreset(id: id, titleKey: title, group: group, start: start, end: end,
                             accent: accent, pattern: pattern, prefersDarkInk: darkInk)
    }
}

struct CardBackgroundInk {
    let isDark: Bool
    let seal: Color
    let stamp: Color
    private let needsStrongScrim: Bool

    init(preset: CardBackgroundPreset, appearance: CardAppearance?) {
        let hasImage = appearance?.imageData != nil
        let overlayOpacity = appearance?.overlayOpacity ?? 0
        let hasStrongOverlay = overlayOpacity >= 0.46
        let isLightOverlay = appearance?.overlay == "light"
        let automaticDark: Bool
        if let data = appearance?.imageData, let cover = CardCoverCache.cover(data) {
            let brightness = min(1, max(0, cover.brightness + (appearance?.brightness ?? 0)))
            let tinted = brightness * (1 - overlayOpacity) + (isLightOverlay ? overlayOpacity : 0)
            automaticDark = tinted > 0.57
        } else {
            automaticDark = hasStrongOverlay ? isLightOverlay : preset.prefersDarkInk
        }
        switch appearance?.textTone {
        case "dark": isDark = true
        case "light": isDark = false
        default: isDark = automaticDark
        }
        needsStrongScrim = hasImage || hasStrongOverlay || isDark != preset.prefersDarkInk
            || abs(appearance?.brightness ?? 0) > 0.08
            || abs((appearance?.contrast ?? 1) - 1) > 0.12
        if preset.group == .category && !needsStrongScrim {
            seal = cardRGB(preset.accent)
            stamp = cardRGB(preset.end)
        } else {
            seal = cardRGB(isDark ? 0x202B32 : 0xF8F5ED)
            stamp = cardRGB(isDark ? 0xF8F5ED : 0x202B32)
        }
    }

    var primary: Color { cardRGB(isDark ? 0x131923 : 0xFAF9F6) }
    var secondary: Color { cardRGB(isDark ? 0x303745 : 0xF0F1F3) }
    var accent: Color { cardRGB(isDark ? 0x243E52 : 0xE5F3FA) }
    var information: Color { cardRGB(isDark ? 0x243C69 : 0xDEEBFF) }
    var warning: Color { cardRGB(isDark ? 0x552F15 : 0xFFEACC) }
    var critical: Color { cardRGB(isDark ? 0x651C27 : 0xFFE5DF) }

    func scrim(increasedContrast: Bool) -> Color {
        let color = isDark ? Color.white : Color.black
        if needsStrongScrim { return color.opacity(increasedContrast ? 0.78 : 0.69) }
        return color.opacity(increasedContrast ? 0.32 : 0.16)
    }
}

struct CardBackgroundView: View {
    let preset: CardBackgroundPreset
    var appearance: CardAppearance? = nil
    var allowsMotion = false
    var allowsLighting = false
    var lightOffset: CGSize = .zero
    var identitySeed = ""
    var protectsText = false
    var softensPrint = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorContrast
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("cardDynamicBackgrounds") private var dynamicBackgrounds = true
    @AppStorage("cardGloss") private var gloss = true
    #if os(macOS)
    @AppStorage("cardParallax") private var parallax = true
    #endif
    @AppStorage("cardReduceOnLowPower") private var reduceOnLowPower = true
    @State private var visible = false
    @State private var lowPower = false

    private var motionKey: String { preset.id + ":" + identitySeed }

    private var seed: UInt64 {
        motionKey.utf8.reduce(14_695_981_039_346_656_037) {
            ($0 ^ UInt64($1)) &* 1_099_511_628_211
        }
    }

    private var isLive: Bool {
        allowsMotion && preset.isAnimated && appearance?.imageData == nil && dynamicBackgrounds
            && visible && scenePhase == .active && !reduceMotion && !(reduceOnLowPower && lowPower)
    }

    private var pointer: CGSize {
        #if os(macOS)
        guard allowsLighting, parallax, !reduceMotion, !(reduceOnLowPower && lowPower) else { return .zero }
        return CGSize(width: min(1, max(-1, lightOffset.width)), height: min(1, max(-1, lightOffset.height)))
        #else
        return .zero
        #endif
    }

    var body: some View {
        artwork
            .background(powerObserver)
            .onAppear {
                lowPower = Self.currentLowPowerMode
                visible = true
            }
            .onDisappear { visible = false }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    lowPower = Self.currentLowPowerMode
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var powerObserver: some View {
        if protectsText, #available(macOS 12, *) {
            Color.clear.onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = Self.currentLowPowerMode
            }
        }
    }

    private static var currentLowPowerMode: Bool {
        if #available(macOS 12, *) { return ProcessInfo.processInfo.isLowPowerModeEnabled }
        return false
    }

    @ViewBuilder private var presetArtwork: some View {
        if preset.isAnimated {
            AnimatedCardPresetArtwork(preset: preset, key: motionKey, seed: seed, isLive: isLive)
                .id(motionKey)
        } else {
            CardPresetArtwork(preset: preset, seed: seed, phase: 0,
                              softensPrint: softensPrint || colorContrast == .increased)
        }
    }

    private var artwork: some View {
        let ink = CardBackgroundInk(preset: preset, appearance: appearance)
        let cover = appearance?.imageData.flatMap(CardCoverCache.cover)
        return GeometryReader { proxy in
            ZStack {
                Group {
                    if let cover = cover {
                        photo(cover.image, in: proxy.size)
                    } else {
                        presetArtwork
                            .frame(width: proxy.size.width + parallaxMargin * 2, height: proxy.size.height + parallaxMargin * 2)
                            .offset(x: pointer.width * parallaxMargin, y: pointer.height * parallaxMargin)
                    }
                }
                .saturation(control(appearance?.saturation, 0...1.6, fallback: 1))
                .contrast(control(appearance?.contrast, 0.7...1.4, fallback: 1))
                .brightness(control(appearance?.brightness, -0.35...0.35, fallback: 0))
                .blur(radius: control(appearance?.blur, 0...12, fallback: 0), opaque: true)

                (appearance?.overlay == "light" ? Color.white : Color.black)
                    .opacity(control(appearance?.overlayOpacity, 0...0.8, fallback: 0))

                if protectsText && gloss && colorContrast != .increased {
                    shine
                }
                if protectsText {
                    ink.scrim(increasedContrast: colorContrast == .increased)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }

    private var parallaxMargin: CGFloat {
        #if os(macOS)
        // Keep the cover crop unchanged when pointer motion is turned off.
        return protectsText ? 6 : 0
        #else
        return 0
        #endif
    }

    private var shine: some View {
        let x = pointer.width
        let y = pointer.height
        return LinearGradient(
            gradient: Gradient(stops: [
                .init(color: .white.opacity(0.14), location: 0),
                .init(color: .white.opacity(0), location: 0.30),
                .init(color: .white.opacity(0), location: 0.64),
                .init(color: .black.opacity(0.12), location: 1)
            ]),
            startPoint: UnitPoint(x: 0.05 + x * 0.15, y: y * 0.15),
            endPoint: UnitPoint(x: 0.95 + x * 0.15, y: 1 + y * 0.15)
        )
    }

    private func photo(_ image: CGImage, in size: CGSize) -> some View {
        let rotation = control(appearance?.rotation, -180...180, fallback: 0)
        let viewport = CGSize(width: size.width + parallaxMargin * 2, height: size.height + parallaxMargin * 2)
        let crop = CardCoverCrop(
            image: CGSize(width: CGFloat(image.width), height: CGFloat(image.height)), viewport: viewport,
            zoom: control(appearance?.zoom, 1...3, fallback: 1), rotation: rotation,
            pan: CGSize(
                width: control(appearance?.panX, -1...1, fallback: 0),
                height: control(appearance?.panY, -1...1, fallback: 0)
            )
        )
        return Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.medium)
            .frame(width: crop.size.width, height: crop.size.height)
            .offset(crop.offset)
            .rotationEffect(.degrees(rotation))
            .offset(x: pointer.width * parallaxMargin, y: pointer.height * parallaxMargin)
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private func control(_ value: Double?, _ limits: ClosedRange<Double>, fallback: Double) -> Double {
        guard let value = value, value.isFinite else { return fallback }
        return min(limits.upperBound, max(limits.lowerBound, value))
    }
}

private struct AnimatedCardPresetArtwork: View {
    let preset: CardBackgroundPreset
    let key: String
    let seed: UInt64
    let isLive: Bool
    @State private var livePhase: Double?

    private var phase: Double {
        if isLive, let livePhase = livePhase { return livePhase }
        return CardMotionClock.stillPhase(key: key, seed: seed)
    }

    var body: some View {
        CardPresetArtwork(preset: preset, seed: seed, phase: phase)
            .background(Group {
                if isLive {
                    CardMotionFrames { timestamp in
                        livePhase = CardMotionClock.advance(key: key, seed: seed, now: timestamp)
                    }
                }
            })
    }
}

@MainActor
private final class CardMotionHost: LedgerDisplayHost {
    private let clock = LedgerDisplayClock()
    var onFrame: ((TimeInterval) -> Void)? {
        didSet { updateClock() }
    }

    private func updateClock() {
        if let onFrame = onFrame {
            clock.start(for: self, onFrame: onFrame)
        } else {
            clock.stop()
        }
    }

    #if os(macOS)
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateClock()
    }
    #else
    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateClock()
    }
    #endif
}

#if os(macOS)
private struct CardMotionFrames: NSViewRepresentable {
    let onFrame: (TimeInterval) -> Void

    func makeNSView(context: Context) -> CardMotionHost {
        let host = CardMotionHost(frame: .zero)
        host.onFrame = onFrame
        return host
    }

    // The artwork is identified by its motion key, so the callback uses the same State storage while mounted.
    func updateNSView(_ host: CardMotionHost, context: Context) {}
    static func dismantleNSView(_ host: CardMotionHost, coordinator: ()) { host.onFrame = nil }
}
#else
private struct CardMotionFrames: UIViewRepresentable {
    let onFrame: (TimeInterval) -> Void

    func makeUIView(context: Context) -> CardMotionHost {
        let host = CardMotionHost(frame: .zero)
        host.isOpaque = false
        host.isUserInteractionEnabled = false
        host.onFrame = onFrame
        return host
    }

    func updateUIView(_ host: CardMotionHost, context: Context) {}
    static func dismantleUIView(_ host: CardMotionHost, coordinator: ()) { host.onFrame = nil }
}
#endif

private enum CardMotionClock {
    final class Frame: NSObject {
        var elapsed: TimeInterval
        var sampledAt: TimeInterval

        init(elapsed: TimeInterval, sampledAt: TimeInterval) {
            self.elapsed = elapsed
            self.sampledAt = sampledAt
        }

        var phase: Double { CardMotionClock.phase(at: elapsed) }
    }

    private static let period: TimeInterval = 18
    private static let frames: NSCache<NSString, Frame> = {
        let frames = NSCache<NSString, Frame>()
        frames.countLimit = 512
        return frames
    }()

    private static func initialElapsed(seed: UInt64) -> TimeInterval { Double(seed % 97) / 97 * period }

    private static func phase(at elapsed: TimeInterval) -> Double { sin(elapsed / period * 2 * .pi) }

    static func stillPhase(key: String, seed: UInt64) -> Double {
        frames.object(forKey: key as NSString)?.phase ?? phase(at: initialElapsed(seed: seed))
    }

    static func advance(key: String, seed: UInt64, now: TimeInterval) -> Double {
        let cacheKey = key as NSString
        if let frame = frames.object(forKey: cacheKey) {
            let gap = now - frame.sampledAt
            guard gap > 0 else { return frame.phase }
            // Static peeks and a detail transition share the last painted frame.
            if gap <= 0.18 { frame.elapsed = (frame.elapsed + gap).truncatingRemainder(dividingBy: period) }
            frame.sampledAt = now
            return frame.phase
        }
        let frame = Frame(elapsed: initialElapsed(seed: seed), sampledAt: now)
        frames.setObject(frame, forKey: cacheKey)
        return frame.phase
    }
}

struct CardCoverCrop {
    let size: CGSize
    let offset: CGSize

    init(image: CGSize, viewport: CGSize, zoom: Double, rotation: Double, pan: CGSize) {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else {
            size = .zero
            offset = .zero
            return
        }
        // Measure the card in the image's local axes so a rotated cover still fills all four corners.
        let radians = rotation * .pi / 180
        let cosine = abs(cos(radians))
        let sine = abs(sin(radians))
        let requiredWidth = viewport.width * cosine + viewport.height * sine
        let requiredHeight = viewport.width * sine + viewport.height * cosine
        let scale = max(requiredWidth / image.width, requiredHeight / image.height) * zoom
        size = CGSize(width: image.width * scale, height: image.height * scale)
        offset = CGSize(width: max(0, size.width - requiredWidth) / 2 * pan.width,
                        height: max(0, size.height - requiredHeight) / 2 * pan.height)
    }
}

private enum CardCoverCache {
    final class Cover: NSObject {
        let image: CGImage
        let brightness: Double

        init(_ image: CGImage) {
            self.image = image
            brightness = CardCoverCache.meanBrightness(of: image)
        }
    }

    private static let cache: NSCache<NSData, Cover> = {
        let cache = NSCache<NSData, Cover>()
        cache.totalCostLimit = 18 * 1_024 * 1_024
        cache.countLimit = 12
        return cache
    }()

    static func cover(_ data: Data) -> Cover? {
        guard data.count <= CardAppearance.maximumImageBytes else { return nil }
        let key = data as NSData
        if let cover = cache.object(forKey: key) { return cover }
        let settings: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: CardAppearance.maximumImageDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, settings as CFDictionary) else { return nil }
        let cover = Cover(image)
        cache.setObject(cover, forKey: key, cost: image.bytesPerRow * image.height + data.count)
        return cover
    }

    private static func meanBrightness(of image: CGImage) -> Double {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0.5 }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)))
            let channels = bytes.bindMemory(to: UInt8.self)
            var total: Double = 0
            for index in stride(from: 0, to: channels.count, by: 4) {
                let red = Double(channels[index]) * 0.2126
                let green = Double(channels[index + 1]) * 0.7152
                let blue = Double(channels[index + 2]) * 0.0722
                total += red + green + blue
            }
            return total / Double(side * side * 255)
        }
    }
}

private func cardRGB(_ hex: UInt32) -> Color {
    Color(red: Double((hex >> 16) & 255) / 255,
          green: Double((hex >> 8) & 255) / 255,
          blue: Double(hex & 255) / 255)
}

private struct CardPresetArtwork: View {
    let preset: CardBackgroundPreset
    let seed: UInt64
    let phase: Double
    var softensPrint = false

    private var accent: Color { cardRGB(preset.accent) }
    private var shade: Color { cardRGB(preset.end) }

    var body: some View {
        ZStack {
            LinearGradient(gradient: Gradient(colors: [cardRGB(preset.start), shade]),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if preset.group != .solid && preset.group != .category {
                RadialGradient(gradient: Gradient(colors: [accent.opacity(0.19), accent.opacity(0)]),
                               center: UnitPoint(x: 0.80 + phase * 0.05, y: 0.09),
                               startRadius: 4, endRadius: 240)
            }
            motifs
        }
    }

    @ViewBuilder private var motifs: some View {
        switch preset.pattern {
        case .engraved:
            shape(0).stroke(
                LinearGradient(gradient: Gradient(stops: [
                    .init(color: accent.opacity(0.16), location: 0),
                    .init(color: accent.opacity(0.11), location: 0.25),
                    .init(color: accent.opacity(0.18), location: 0.37),
                    .init(color: accent.opacity(softensPrint ? 0.18 : 0.54), location: 0.50),
                    .init(color: accent.opacity(0.10), location: 0.73),
                    .init(color: accent.opacity(0.14), location: 1)
                ]), startPoint: .top, endPoint: .bottom),
                lineWidth: 0.8
            )
        case .plain:
            EmptyView()
        case .mountains, .forest:
            shape(0).fill(accent.opacity(0.22))
            shape(1).fill(shade.opacity(0.72))
            shape(2).fill(accent.opacity(0.12))
        case .sea, .dunes, .flow, .silk, .aurora, .horizon:
            if preset.pattern == .horizon {
                shape(3).fill(accent.opacity(0.48))
            }
            shape(0).fill(LinearGradient(gradient: Gradient(colors: [accent.opacity(0.46), accent.opacity(0.03)]),
                                         startPoint: .topTrailing, endPoint: .bottomLeading))
            shape(1).fill(shade.opacity(0.53))
            shape(2).stroke(accent.opacity(0.27), lineWidth: 0.85)
        case .facets, .prism, .folded, .frost:
            shape(0).fill(accent.opacity(0.23))
            shape(1).fill(shade.opacity(0.30))
            shape(2).stroke(accent.opacity(0.28), lineWidth: 0.85)
        case .clouds, .ink:
            shape(0).fill(accent.opacity(preset.pattern == .clouds ? 0.65 : 0.25)).blur(radius: 13)
            shape(1).fill(shade.opacity(0.50)).blur(radius: 11)
            shape(2).fill(accent.opacity(0.24)).blur(radius: 16)
        case .brushed, .satin:
            LinearGradient(gradient: Gradient(stops: [
                .init(color: accent.opacity(0.02), location: 0),
                .init(color: accent.opacity(0.24), location: 0.49 + phase * 0.11),
                .init(color: accent.opacity(0.04), location: 0.68 + phase * 0.11),
                .init(color: .clear, location: 1)
            ]), startPoint: .topLeading, endPoint: .bottomTrailing)
            shape(0).stroke(accent.opacity(0.13), lineWidth: 0.45)
            shape(1).stroke(shade.opacity(0.24), lineWidth: 0.6)
        case .stars, .particles, .paper, .leather:
            shape(0).fill(accent.opacity(preset.pattern == .paper ? 0.23 : 0.60))
            shape(1).fill(accent.opacity(0.23))
            shape(2).fill(shade.opacity(0.30))
        case .orbit, .waves, .grid, .fiber, .marble, .carbon:
            shape(0).stroke(accent.opacity(0.30), lineWidth: 0.85)
            shape(1).stroke(accent.opacity(0.11), lineWidth: 1.8)
            shape(2).stroke(shade.opacity(0.30), lineWidth: 0.6)
        }
    }

    private func shape(_ layer: Int) -> CardMotif {
        CardMotif(pattern: preset.pattern, seed: seed, layer: layer, phase: phase)
    }
}

private struct CardMotif: Shape {
    let pattern: CardBackgroundPreset.Pattern
    let seed: UInt64
    let layer: Int
    let phase: Double

    func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        guard width > 0, height > 0 else { return Path() }
        let depth = Double(layer)
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * width, y: rect.minY + y * height)
        }
        func ellipse(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> CGRect {
            CGRect(x: rect.minX + (x - rx) * width, y: rect.minY + (y - ry) * height,
                   width: rx * 2 * width, height: ry * 2 * height)
        }
        var result = Path()
        switch pattern {
        case .engraved(let category):
            return engraving(category, in: rect)
        case .plain:
            break
        case .mountains:
            let baseline = 0.68 + depth * 0.16
            result.move(to: point(-0.05, 1.08))
            result.addLines([point(-0.05, baseline - 0.11), point(0.12, baseline + 0.04),
                             point(0.30, baseline - 0.24 + depth * 0.07), point(0.43, baseline - 0.11),
                             point(0.63, baseline - 0.43 + depth * 0.10), point(0.75, baseline - 0.22),
                             point(0.87, baseline - 0.31), point(1.05, baseline - 0.04), point(1.05, 1.08)])
            result.closeSubpath()
        case .forest:
            let baseline = 0.70 + depth * 0.16
            result.addRect(CGRect(x: rect.minX, y: rect.minY + baseline * height, width: width, height: height))
            for index in 0..<25 {
                let x = Double(index) / 24 + random(index) * 0.035
                let treeHeight = 0.07 + random(index + 60) * 0.20 + x * 0.05
                let spread = 0.013 + random(index + 90) * 0.015
                result.move(to: point(x - spread, baseline + 0.02))
                result.addLines([point(x - spread * 0.40, baseline - treeHeight * 0.40),
                                 point(x - spread * 0.57, baseline - treeHeight * 0.41),
                                 point(x, baseline - treeHeight),
                                 point(x + spread * 0.61, baseline - treeHeight * 0.41),
                                 point(x + spread * 0.42, baseline - treeHeight * 0.40),
                                 point(x + spread, baseline + 0.02)])
                result.closeSubpath()
            }
        case .aurora, .dunes, .flow, .horizon, .sea, .silk:
            if pattern == .horizon && layer == 3 {
                result.addEllipse(in: ellipse(0.78 + phase * 0.025, 0.45, 0.13, 0.20))
                return result
            }
            let base = pattern == .aurora ? 0.48 : 0.74
            let lift = pattern == .silk || pattern == .flow ? 0.24 : 0.10
            let drift = phase * 0.055
            let y = base + depth * 0.11
            result.move(to: point(-0.16, y))
            result.addCurve(to: point(0.53, y - lift + drift), control1: point(0.06, y + 0.32),
                            control2: point(0.29 + drift, y - lift - 0.33))
            result.addCurve(to: point(1.18, y - 0.18), control1: point(0.77 - drift, y + 0.12),
                            control2: point(0.94, y - 0.15 + drift))
            if layer < 2 {
                if pattern == .aurora {
                    result.addCurve(to: point(-0.16, y + 0.13), control1: point(0.62, y + 0.42),
                                    control2: point(0.27, y - 0.19))
                } else {
                    result.addLines([point(1.18, 1.2), point(-0.16, 1.2)])
                }
                result.closeSubpath()
            }
        case .facets, .prism, .folded, .frost:
            let x = 0.51 + phase * 0.045 + depth * 0.12
            let tilt = pattern == .folded ? 0.20 : -0.07
            let edge = pattern == .frost ? 0.10 : 0.0
            result.move(to: point(x - 0.07, -0.10))
            result.addLines([point(1.12, -0.10), point(1.12 - edge, 0.53 + depth * 0.21),
                             point(x + 0.17 + tilt, 0.67), point(x - 0.25, 1.12),
                             point(x + tilt, 0.37)])
            result.closeSubpath()
        case .clouds, .ink:
            for index in 0..<6 {
                let x = 0.18 + Double(index) * 0.20 + random(index) * 0.16
                let y = 0.58 + depth * 0.08 + random(index + 45) * 0.26
                let radius = 0.17 + random(index + 77) * 0.12
                result.addEllipse(in: ellipse(x, y, radius, radius * 1.4))
            }
        case .brushed, .satin, .carbon:
            let count = pattern == .carbon ? 27 : 43
            for index in 0..<count {
                let y = Double(index) / Double(count - 1) + depth * 0.013
                let slant = pattern == .satin ? 0.04 : 0.18
                result.move(to: point(-0.07, y))
                result.addLine(to: point(1.08, y - slant + random(index) * 0.007))
                if pattern == .carbon {
                    result.move(to: point(y, -0.06))
                    result.addLine(to: point(y + 0.11, 1.11))
                }
            }
        case .stars, .particles, .paper, .leather:
            let count = pattern == .paper || pattern == .leather ? 55 : 22
            let scale = pattern == .particles ? 1.8 : 1
            let aspect = Double(width / height)
            for index in 0..<count {
                let x = random(index) + phase * 0.021 - 0.01
                let y = random(index + 83) + phase * 0.011
                let radius = (0.0015 + random(index + 141) * 0.0026) * scale / (1 + depth * 0.35)
                result.addEllipse(in: ellipse(x, y, radius, radius * aspect))
            }
        case .orbit, .waves:
            for index in 0..<4 {
                let radius = 0.13 + Double(index) * 0.064 + depth * 0.021
                result.addEllipse(in: ellipse(0.86 + phase * 0.052, 0.88, radius * 1.43, radius * 2.25))
            }
        case .grid:
            let shift = phase * 0.055
            let vanishing = 0.75 + depth * 0.025 + shift
            for index in 0..<13 {
                let x = -0.55 + Double(index) * 0.16
                result.move(to: point(vanishing, 0.36))
                result.addLine(to: point(x, 1.09))
            }
            for index in 1...7 {
                let spacing = Double(index) * Double(index) * 0.012
                let y = 0.38 + spacing + depth * 0.018 + shift * 0.45
                result.move(to: point(-0.07, y))
                result.addLine(to: point(1.07, y))
            }
        case .fiber, .marble:
            let count = pattern == .marble ? 7 : 10
            for index in 0..<count {
                let y = 0.20 + Double(index) * 0.072 + depth * 0.016
                let variation = (random(index) - 0.5) * 0.17
                result.move(to: point(-0.10, y + 0.30))
                result.addCurve(to: point(0.65, y + variation), control1: point(0.24, y + 0.31),
                                control2: point(0.35, y - 0.32 + variation))
                result.addCurve(to: point(1.10, y - 0.16), control1: point(0.82, y + 0.22),
                                control2: point(0.88, y - 0.01 + variation))
            }
        }
        return result
    }

    // One path per static print. Gallery thumbnails use fewer strokes, and a
    // subscription's seed holds the same registration through lifts and snapshots.
    private func engraving(_ category: SubscriptionCategory, in rect: CGRect) -> Path {
        let width = Double(rect.width)
        let height = min(Double(rect.height), width * 0.68)
        let count = width < 180 ? 12 : 28
        let registration = (random(0) - 0.5) * 0.12
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + width * (x + registration), y: rect.midY + height * (y - 0.5))
        }

        var path = Path()
        for index in 0...count {
            let t = Double(index) / Double(count)
            switch category {
            case .entertainment:
                // A record with a lead-in groove and wider spaces between tracks.
                if index % 7 == 1 { continue }
                let radius = width * (0.084 + 0.38 * t)
                let center = point(0.75, 0.52)
                path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                           width: 2 * radius, height: 2 * radius))
            case .productivity:
                path.move(to: point(-0.10, 0.71 + 0.44 * t))
                path.addCurve(to: point(0.46, 0.37 + 0.45 * t), control1: point(0.16, 0.8 + 0.11 * t),
                              control2: point(0.27, 0.16 + 0.70 * t))
                path.addCurve(to: point(0.73, 0.17 + 0.47 * t), control1: point(0.62, 0.55 + 0.24 * t),
                              control2: point(0.68, 0.35 + 0.31 * t))
                path.addCurve(to: point(1.10, -0.03 + 0.59 * t), control1: point(0.82, -0.154 + 0.758 * t),
                              control2: point(0.93, 0.03 + 0.54 * t))
            case .storage:
                path.move(to: point(-0.10, 0.57 + 0.21 * t))
                path.addCurve(to: point(0.52, 0.23 + 0.47 * t), control1: point(0.29, 0.72 + 0.44 * t),
                              control2: point(0.24, -0.12 + 0.64 * t))
                path.addCurve(to: point(1.10, 0.02 + 0.22 * t), control1: point(0.84, 0.63 + 0.26 * t),
                              control2: point(0.82, -0.05 + 0.54 * t))
            case .education:
                // The pages share a spine, but fan out toward both edges.
                path.move(to: point(-0.10, 0.17 + 0.20 * t))
                path.addCurve(to: point(0.52, 0.45 + 0.37 * t), control1: point(0.17, 0.55 + 0.36 * t),
                              control2: point(0.31, 0.12 + 0.40 * t))
                path.addCurve(to: point(1.10, -0.16 + 0.89 * t), control1: point(0.63, 0.11 + 0.56 * t),
                              control2: point(0.84, 0.25 + 0.14 * t))
            case .health:
                path.move(to: point(-0.10, 0.51 + 0.12 * t))
                path.addCurve(to: point(0.50, 0.51), control1: point(0.26, 1.18 - 1.12 * t),
                              control2: point(0.27, 0.28 - 0.28 * t))
                path.addCurve(to: point(1.10, 0.34 + 0.14 * t), control1: point(0.71, 0.72 + 0.26 * t),
                              control2: point(0.87, -0.45 + 1.24 * t))
            case .utilities:
                path.move(to: point(0.07 + 0.36 * t, 1.13))
                path.addLine(to: point(0.52 + 0.31 * t, 0.49))
                path.addLine(to: point(0.34 + 0.41 * t, 0.41))
                path.addLine(to: point(0.77 + 0.41 * t, -0.10))
            case .other:
                let inset = 0.29 * t
                path.move(to: point(0.37 + inset, 1.1))
                path.addLine(to: point(0.37 + inset, 0.56))
                path.addCurve(to: point(1.10 - inset, 0.56), control1: point(0.37 + inset, -0.18 + 0.62 * t),
                              control2: point(1.10 - inset, -0.18 + 0.62 * t))
                path.addLine(to: point(1.10 - inset, 1.1))
            }
        }
        return path
    }

    private func random(_ index: Int) -> Double {
        var value = seed &+ UInt64(index + layer * 191) &* 0x9E3779B97F4A7C15
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        value ^= value >> 31
        return Double(value & 0xFFFF) / 65_535
    }
}
