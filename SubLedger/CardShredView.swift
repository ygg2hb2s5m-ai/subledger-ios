import AVFoundation
import QuartzCore
import SwiftUI
import UIKit

enum LedgerCardShredStyle: String {
    case shred
    case pixels = "pixel"
    case paper
    case fade
    case none
}

struct LedgerCardShredSnapshot {
    fileprivate let image: CGImage

    @MainActor
    static func capture<Face: View>(_ face: Face, size: CGSize, scale: CGFloat = 2) -> Self? {
        let width = size.width
        let height = size.height
        guard width.isFinite, height.isFinite, scale.isFinite, width >= 8, height >= 8 else { return nil }
        let backingScale = min(max(1, scale), 2, 1_440 / max(width, height), sqrt(1_500_000 / (width * height)))
        guard backingScale > 0 else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        let content = face.frame(width: width, height: height).clipped()

        // The face is already laid out in card coordinates. An offscreen host can
        // inherit the phone's top inset and shift the bottom line out of the image.
        if #available(iOS 16, *), let image = swiftUIImage(content, size: size, scale: backingScale) {
            return Self(image: image)
        }
        let controller = UIHostingController(rootView: content.ignoresSafeArea())
        if #available(iOS 16.4, *) { controller.safeAreaRegions = [] }
        let host = controller.view!
        host.frame = bounds
        host.backgroundColor = .clear
        host.isOpaque = false
        host.setNeedsLayout()
        host.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = backingScale
        format.opaque = false
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let raster = renderer.image { context in
            host.layer.render(in: context.cgContext)
        }
        let layered = raster.cgImage.flatMap { hasPixels($0) ? $0 : nil }
        let hierarchy = layered == nil ? renderer.image { _ in
            host.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }.cgImage : nil
        guard let image = layered ?? hierarchy.flatMap({ hasPixels($0) ? $0 : nil }) else { return nil }
        return Self(image: image)
    }

    @available(iOS 16, *)
    @MainActor
    private static func swiftUIImage<Face: View>(_ face: Face, size: CGSize, scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: face)
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        renderer.scale = scale
        return renderer.cgImage.flatMap { hasPixels($0) ? $0 : nil }
    }

    private static func hasPixels(_ image: CGImage) -> Bool {
        var pixel: [UInt8] = [0, 0, 0, 0]
        return pixel.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                              | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            let pixelRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            context.setBlendMode(.copy)
            // All faces are opaque on their center line, including photo cards.
            for y in [image.height / 12, image.height / 2, image.height * 11 / 12] {
                guard let sample = image.cropping(to: CGRect(x: image.width / 2, y: y, width: 1, height: 1)) else { return false }
                context.draw(sample, in: pixelRect)
                guard bytes[3] > 16 else { return false }
            }
            return true
        }
    }
}

struct LedgerCardShredView: View {
    let snapshot: LedgerCardShredSnapshot
    let cardFrame: CGRect
    let style: LedgerCardShredStyle
    var duration: TimeInterval = 1.1
    var sound = false
    let onCut: () -> Void
    let onComplete: () -> Void

    var body: some View {
        ShredRepresentable(effect: self)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

@MainActor
private final class ShredPlayback {
    private let scene: ShredScene
    private let style: LedgerCardShredStyle
    private let duration: TimeInterval
    private let sound: Bool
    private let onCut: () -> Void
    private let onComplete: () -> Void
    private let clock = LedgerDisplayClock()
    private var player: AVAudioPlayer?
    private var redraw: (() -> Void)?
    private var lastTick: TimeInterval?
    private var elapsed: TimeInterval = 0
    private var recoveredDelay: TimeInterval = 0
    private var sentCut = false
    private var playedSound = false
    private var progress: CGFloat = 0
    var cardFrame: CGRect

    init(_ effect: LedgerCardShredView) {
        style = effect.style
        scene = ShredScene(image: effect.snapshot.image, style: effect.style)
        cardFrame = effect.cardFrame
        let longest = effect.style == .shred ? 3.2 : 1.6
        let fallback = effect.style == .shred ? 2.6 : 1.1
        duration = effect.duration.isFinite ? min(longest, max(0.08, effect.duration)) : fallback
        sound = effect.sound
        onCut = effect.onCut
        onComplete = effect.onComplete
    }

    func start(for surface: ShredSurface, redraw: @escaping () -> Void) {
        guard progress < 1 else { return }
        if style == .none {
            progress = 1
            DispatchQueue.main.async { [weak self] in
                self?.onCut()
                self?.onComplete()
            }
            return
        }
        let needsInitialDraw = self.redraw == nil
        self.redraw = redraw
        if needsInitialDraw { redraw() }
        clock.start(for: surface) { [weak self] timestamp in self?.advance(to: timestamp) }
    }

    func stop() {
        clock.stop()
        lastTick = nil
        player?.stop()
        player = nil
        redraw = nil
    }

    func draw(in context: CGContext, bounds: CGRect) {
        scene.draw(in: context, bounds: bounds, card: cardFrame, progress: progress)
    }

    private func advance(to timestamp: TimeInterval) {
        guard redraw != nil else { return }
        // Start with the first display tick. A long layout or snapshot stall must
        // not consume the entire dissolve before the user sees the moving edge.
        let delta = max(0, timestamp - (lastTick ?? timestamp))
        lastTick = timestamp
        let recovery = style == .shred ? min(max(0, delta - 0.08), max(0, duration - recoveredDelay)) : 0
        recoveredDelay += recovery
        elapsed += delta - recovery
        progress = min(1, CGFloat(elapsed / duration))
        let soundStart = style == .shred ? ShredDissolveTiming.eraseStart : 0.15
        if sound && !playedSound && style != .fade && style != .none && progress >= soundStart {
            playedSound = true
            player = ShredPaperSound.play()
        }
        if progress >= scene.cutProgress && !sentCut {
            sentCut = true
            onCut()
        }
        redraw?()
        if progress >= 1 {
            stop()
            #if DEBUG && targetEnvironment(simulator)
            if style == .shred && LedgerSimulatorSmoke.verifiesDeletion {
                do { try captureDissolveSamples() }
                catch { NSLog("Dissolve sampling failed: %@", error.localizedDescription) }
            }
            #endif
            onComplete()
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    // A busy hosted simulator can skip the entire dissolve in its screen recording.
    // Sample the same scene at fixed times, independently of the screen recorder.
    private func captureDissolveSamples() throws {
        let directory = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appendingPathComponent("SubLedger-dissolve", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bounds = CGRect(x: 0, y: 0, width: 440, height: 280)
        let height = 360 * CGFloat(scene.image.height) / CGFloat(scene.image.width)
        let card = CGRect(x: 40, y: bounds.midY - height / 2, width: 360, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let exportFrames = ProcessInfo.processInfo.environment["SUBLEDGER_EXPORT_FRAMES"] == "1"
        for index in exportFrames ? Array(0...78) : [0, 37, 78] {
            try autoreleasepool {
                let data = renderer.jpegData(withCompressionQuality: 0.94) { output in
                    output.cgContext.setFillColor(red: 0.021, green: 0.024, blue: 0.035, alpha: 1)
                    output.cgContext.fill(bounds)
                    scene.draw(in: output.cgContext, bounds: bounds, card: card, progress: CGFloat(index) / 78)
                }
                try data.write(to: directory.appendingPathComponent(String(format: "%03d.jpg", index)))
            }
        }
    }
    #endif
}

private struct ShredRepresentable: UIViewRepresentable {
    let effect: LedgerCardShredView

    func makeUIView(context: Context) -> ShredSurface { ShredSurface(playback: ShredPlayback(effect)) }
    func updateUIView(_ surface: ShredSurface, context: Context) { surface.playback.cardFrame = effect.cardFrame }
    static func dismantleUIView(_ surface: ShredSurface, coordinator: ()) { surface.playback.stop() }
}

private final class ShredSurface: UIView {
    let playback: ShredPlayback

    init(playback: ShredPlayback) {
        self.playback = playback
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { return nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { playback.stop() }
        else { playback.start(for: self) { [weak self] in self?.setNeedsDisplay() } }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        playback.draw(in: context, bounds: bounds)
    }
}

private struct ShredScene {
    let image: CGImage
    let style: LedgerCardShredStyle
    private let dissolve: ShredDissolve?
    private let fragments: [Fragment]

    var cutProgress: CGFloat { style == .shred ? ShredDissolveTiming.release : 0.59 }

    init(image: CGImage, style: LedgerCardShredStyle) {
        self.image = image
        self.style = style
        var random = ShredRandom(seed: UInt64(image.width) &* 9_701 &+ UInt64(image.height))
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let capacity = cores <= 4 ? 112 : (cores <= 8 ? 176 : 252)
        dissolve = style == .shred ? ShredDissolve(image: image, count: capacity * 56, random: &random) : nil
        switch style {
        case .pixels: fragments = Self.tiles(in: image, count: capacity, paper: false, random: &random)
        case .paper: fragments = Self.tiles(in: image, count: max(72, capacity / 2), paper: true, random: &random)
        case .shred, .fade, .none: fragments = []
        }
    }

    func draw(in context: CGContext, bounds: CGRect, card: CGRect, progress: CGFloat) {
        guard card.width.isFinite, card.height.isFinite, card.width > 0, card.height > 0,
              progress < 1, style != .none else { return }
        if style == .fade {
            context.saveGState()
            context.setAlpha(1 - Self.smooth(progress))
            drawUpright(image, in: card, context)
            context.restoreGState()
            return
        }

        if let dissolve = dissolve {
            drawDissolve(dissolve, in: context, bounds: bounds, card: card, progress: progress)
            return
        }

        let region = CGRect(x: card.minX - card.width * 0.22, y: card.minY - 20,
                            width: card.width * 1.44, height: card.height * 1.86 + 20).intersection(bounds)
        guard !region.isNull, !region.isEmpty else { return }
        context.saveGState()
        context.clip(to: region)
        let blade = card.maxY + 1
        drawFace(in: context, card: card, blade: blade, progress: progress)

        for fragment in fragments { drawFragment(fragment, in: context, card: card, blade: blade, progress: progress) }
        context.restoreGState()
    }

    private func drawDissolve(_ dissolve: ShredDissolve, in context: CGContext, bounds: CGRect,
                              card: CGRect, progress: CGFloat) {
        context.saveGState()
        context.clip(to: bounds)
        context.setFillColor(red: 0.031, green: 0.035, blue: 0.078,
                             alpha: ShredDissolveTiming.backdropOpacity(at: progress))
        context.fill(bounds)

        let focused = ShredDissolveTiming.cardFrame(from: card, in: bounds, at: progress)
        if progress < ShredDissolveTiming.eraseStart {
            drawUpright(image, in: focused, context)
        } else if progress < ShredDissolveTiming.eraseEnd {
            context.saveGState()
            if let mask = dissolve.mask(at: progress) {
                let imageRect = CGRect(origin: .zero, size: focused.size)
                context.translateBy(x: focused.minX, y: focused.maxY)
                context.scaleBy(x: 1, y: -1)
                context.clip(to: imageRect, mask: mask)
                context.draw(image, in: imageRect)
            } else {
                let edge = min(1, max(0, ShredDissolveTiming.front(at: progress)))
                context.clip(to: CGRect(x: focused.minX, y: focused.minY,
                                        width: focused.width * (1 - edge), height: focused.height))
                drawUpright(image, in: focused, context)
            }
            context.restoreGState()
        }
        dissolve.drawDust(in: context, card: focused, progress: progress)
        context.restoreGState()
    }

    private func drawFace(in context: CGContext, card: CGRect, blade: CGFloat, progress: CGFloat) {
        guard progress < cutProgress else { return }
        let lift = Self.smooth(progress / 0.14) * (1 - Self.smooth((progress - 0.14) / 0.17))
        let size = 1 + lift * 0.02
        let feed = Self.smooth((progress - 0.14) / 0.43)
        let width = card.width * size
        let height = card.height * size
        let moving = CGRect(x: card.midX - width / 2, y: card.minY - lift * 7 + (card.height + 2) * feed,
                            width: width, height: height)
        context.saveGState()
        context.clip(to: CGRect(x: card.minX - width * 0.04, y: card.minY - 18,
                                width: card.width + width * 0.08, height: blade - card.minY + 18))
        drawUpright(image, in: moving, context)
        context.restoreGState()
    }

    private func drawFragment(_ fragment: Fragment, in context: CGContext, card: CGRect, blade: CGFloat, progress: CGFloat) {
        let elapsed = progress - fragment.birth
        let age = elapsed / fragment.life
        guard age > 0, age < 1 else { return }
        let ease = 1 - CGFloat(exp(Double(-2.5 * age)))
        let flutter = CGFloat(sin(Double(fragment.phase + age * 7))) * age
        let center = CGPoint(
            x: card.minX + card.width * (fragment.x + fragment.drift * ease + flutter * 0.013),
            y: blade + card.height * (fragment.depth + fragment.fall * age + 0.29 * age * age)
        )
        let size = 1 - Self.smooth(age) * (style == .paper ? 0.49 : 0.72)
        let opacity = Self.smooth(age * 12) * (1 - Self.smooth((age - 0.33) / 0.67))
        drawPiece(fragment.image, in: context, center: center,
                  size: CGSize(width: card.width * fragment.width * size, height: card.height * fragment.height * size),
                  angle: fragment.spin * age + flutter * 0.17, opacity: opacity, jagged: fragment.jagged)
    }

    private func drawPiece(_ image: CGImage, in context: CGContext, center: CGPoint, size: CGSize,
                           angle: CGFloat, opacity: CGFloat, jagged: Bool) {
        guard size.width >= 0.35, size.height >= 0.35 else { return }
        context.saveGState()
        context.setAlpha(opacity)
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: angle)
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        if jagged {
            context.move(to: CGPoint(x: rect.minX, y: rect.minY + size.height * 0.17))
            context.addLine(to: CGPoint(x: rect.maxX - size.width * 0.19, y: rect.minY))
            context.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - size.height * 0.24))
            context.addLine(to: CGPoint(x: rect.minX + size.width * 0.11, y: rect.maxY))
            context.closePath()
            context.clip()
        }
        drawUpright(image, in: rect, context)
        context.restoreGState()
    }

    private func drawUpright(_ image: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static func smooth(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    private struct Fragment {
        let image: CGImage
        let x: CGFloat
        let width: CGFloat
        let height: CGFloat
        let depth: CGFloat
        let birth: CGFloat
        let life: CGFloat
        let drift: CGFloat
        let fall: CGFloat
        let spin: CGFloat
        let phase: CGFloat
        let jagged: Bool

        init(image: CGImage, x: CGFloat, width: CGFloat, height: CGFloat, depth: CGFloat, birth: CGFloat,
             life: CGFloat, jagged: Bool, random: inout ShredRandom) {
            self.image = image
            self.x = x
            self.width = width
            self.height = height
            self.depth = depth
            self.birth = birth
            self.life = life
            self.jagged = jagged
            drift = random.between(-0.17, 0.17)
            fall = random.between(0.06, 0.26)
            spin = random.between(jagged ? -2.4 : -1.3, jagged ? 2.4 : 1.3)
            phase = random.between(0, .pi * 2)
        }
    }

    private static func tiles(in image: CGImage, count: Int, paper: Bool, random: inout ShredRandom) -> [Fragment] {
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let columns = max(4, min(23, Int(sqrt(CGFloat(count) * aspect))))
        let rows = max(3, count / columns)
        var output: [Fragment] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let width = 1 / CGFloat(columns)
                let height = 1 / CGFloat(rows)
                let x = CGFloat(column) * width
                let y = CGFloat(row) * height
                guard let sample = crop(image, normalized: CGRect(x: x, y: y, width: width, height: height)) else {
                    continue
                }
                let birth = 0.15 + (1 - y - height / 2) * 0.37 + random.between(0, 0.037)
                output.append(Fragment(image: sample, x: x + width / 2, width: width * 0.92, height: height * 0.95,
                                       depth: 0, birth: birth, life: random.between(0.23, 0.39),
                                       jagged: paper, random: &random))
            }
        }
        return output
    }

    private static func crop(_ image: CGImage, normalized rect: CGRect) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        let pixels = CGRect(x: rect.minX * size.width, y: rect.minY * size.height,
                            width: rect.width * size.width, height: rect.height * size.height).integral
        let slice = pixels.intersection(CGRect(origin: .zero, size: size))
        guard slice.width > 0, slice.height > 0 else { return nil }
        return image.cropping(to: slice)
    }
}

private enum ShredDissolveTiming {
    static let focusEnd: CGFloat = 0.13
    static let eraseStart: CGFloat = 0.25
    static let eraseEnd: CGFloat = 0.70
    static let release: CGFloat = 0.74
    static let reveal: CGFloat = 0.77
    private static let halfBand: CGFloat = 0.052
    static let grainJitter: CGFloat = 0.044
    private static let ripple: CGFloat = 0.035
    private static let detail: CGFloat = 0.010
    private static let overscan: CGFloat = 0.15

    static func cardFrame(from card: CGRect, in bounds: CGRect, at progress: CGFloat) -> CGRect {
        let focus = smooth(progress / focusEnd)
        guard focus > 0 else { return card }
        let targetScale = min(0.89, bounds.width * 0.86 / card.width, bounds.height * 0.80 / card.height)
        let scale = 1 + (targetScale - 1) * focus
        let width = card.width * scale
        let height = card.height * scale
        let centerX = card.midX + (bounds.midX - card.midX) * focus
        let centerY = card.midY + (bounds.midY - card.midY) * focus
        return CGRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
    }

    static func backdropOpacity(at progress: CGFloat) -> CGFloat {
        0.99 * smooth(progress / focusEnd) * (1 - smooth((progress - reveal) / (1 - reveal)))
    }

    static func front(at progress: CGFloat) -> CGFloat {
        (progress - eraseStart) / (eraseEnd - eraseStart) * (1 + 2 * overscan) - overscan
    }

    static func threshold(x: CGFloat, y: CGFloat, grain: CGFloat) -> CGFloat {
        let phase = y + 0.24 * (1 - x)
        let broad = sin(phase * 8.1 + 0.1) * ripple
        let fine = sin(phase * 29 - 1.2) * detail
        // Use the distance from the right edge for both ink removal and particle birth.
        return (1 - x) + broad + fine + grain
    }

    // Outside this narrow strip the mask is already fully opaque or clear.
    static func activeColumns(front: CGFloat, width: Int) -> Range<Int> {
        let margin = halfBand + grainJitter + ripple + detail
        let left = Int(floor((1 - front - margin) * CGFloat(width)))
        let right = Int(ceil((1 - front + margin) * CGFloat(width)))
        return max(0, min(width, left))..<max(0, min(width, right))
    }

    static func opacity(threshold: CGFloat, front: CGFloat) -> CGFloat {
        smooth((threshold - front + halfBand) / (2 * halfBand))
    }

    static func birth(threshold: CGFloat) -> CGFloat {
        eraseStart + (threshold + overscan) / (1 + 2 * overscan) * (eraseEnd - eraseStart)
    }

    static func smooth(_ value: CGFloat) -> CGFloat {
        let fraction = min(1, max(0, value))
        return fraction * fraction * (3 - 2 * fraction)
    }
}

private final class ShredDissolve {
    private struct Grain {
        let origin: CGPoint
        let birth: CGFloat
        let rate: CGFloat
        let opacity: CGFloat
        let size: CGFloat
        let travel: CGFloat
        let rise: CGFloat
        let curvature: CGFloat
        let laneOffset: CGFloat
        let scatter: CGFloat
        let glint: CGFloat

        init(x: CGFloat, y: CGFloat, birth: CGFloat, alpha: Int, spark: Bool, random: inout ShredRandom) {
            origin = CGPoint(x: x, y: y)
            self.birth = birth
            rate = 1 / min(0.995 - birth, random.between(0.25, 0.39))
            opacity = CGFloat(alpha) / 255 * random.between(0.70, 1)
            size = spark ? 0.84 : random.between(0.42, 0.86)
            glint = spark ? random.between(0.17, 0.66) : 0

            // Use a common family of parabolas in normalized card space. Grains
            // released at different times converge on the same tilted rings.
            let family = random.between(0, 1)
            let far = family < 0.22
            let loose = family > 0.75
            let slope: CGFloat = far ? -2.34 : 0.27
            let bend: CGFloat = far ? 1.02 : -0.93
            let gap: CGFloat = far ? 0.285 : 0.21
            let speed = (far ? 0.70 : 0.57) * (1 - 0.65 * x) * random.between(0.81, 1.21)
            let spread: CGFloat = loose ? 0.14 : 0.018
            travel = speed
            rise = speed * (slope + 2 * bend * x) + random.between(-spread, spread)
            curvature = bend * speed * speed
            scatter = random.between(-0.20, 0.20)
            if loose {
                laneOffset = random.between(-0.085, 0.085)
            } else {
                let track = (y - x * (slope + bend * x)) / gap
                let lane = track.rounded()
                laneOffset = (lane - track) * gap + 0.039 * cos(4.45 * lane) + 0.008 * sin(32 * y + 14 * x)
            }
        }
    }

    private struct GrainColor {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var grains: [Grain] = []

        mutating func append(_ grain: Grain, red: Int, green: Int, blue: Int) {
            self.red += CGFloat(red)
            self.green += CGFloat(green)
            self.blue += CGFloat(blue)
            grains.append(grain)
        }

        mutating func prepare() {
            let divisor = CGFloat(grains.count) * 255
            // Lift shadows once per color so even dark sky samples remain visible.
            func illuminate(_ sum: CGFloat) -> CGFloat {
                let value = sum / divisor
                return min(1, (47 + 55 * value + 153 * sqrt(value)) / 255)
            }
            red = illuminate(red)
            green = illuminate(green)
            blue = illuminate(blue)
            grains.sort { $0.birth < $1.birth }
        }
    }

    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                                                  | CGBitmapInfo.byteOrder32Big.rawValue)

    private let width: Int
    private let height: Int
    private let thresholds: [CGFloat]
    private let grainColors: [GrainColor]
    private var rectanglesByOpacity = [[CGRect]](repeating: [], count: 8)

    init(image: CGImage, count: Int, random: inout ShredRandom) {
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let width = 376
        let height = max(160, min(400, Int(CGFloat(width) / aspect)))
        self.width = width
        self.height = height
        var thresholds = [CGFloat]()
        thresholds.reserveCapacity(width * height)
        for row in 0..<height {
            let y = (CGFloat(row) + 0.5) / CGFloat(height)
            for column in 0..<width {
                let x = (CGFloat(column) + 0.5) / CGFloat(width)
                let jitter = ShredDissolveTiming.grainJitter
                thresholds.append(ShredDissolveTiming.threshold(x: x, y: y, grain: random.between(-jitter, jitter)))
            }
        }
        self.thresholds = thresholds

        let pixels = Self.sample(image, width: width, height: height)
        let columns = max(32, min(176, Int(sqrt(CGFloat(count) * aspect))))
        let rows = max(14, count / columns)
        // Bound draw calls even for photos. Preserve the actual mean tint in each bin.
        var palette = [GrainColor](repeating: GrainColor(), count: 64)
        for index in 0..<(columns * rows) {
            let x = (CGFloat(index % columns) + random.between(0.03, 0.97)) / CGFloat(columns)
            let y = (CGFloat(index / columns) + random.between(0.03, 0.97)) / CGFloat(rows)
            let cell = min(width - 1, Int(x * CGFloat(width))) + width * min(height - 1, Int(y * CGFloat(height)))
            let pixel = cell * 4
            let alpha = Int(pixels[pixel + 3])
            guard alpha >= 48 else { continue }
            let tint = random.between(0, 1)
            let red: Int, green: Int, blue: Int
            if tint < 0.11 {
                (red, green, blue) = (255, 199, 122)
            } else if tint < 0.19 {
                (red, green, blue) = (255, 249, 237)
            } else {
                red = Self.channel(pixels[pixel], alpha: alpha)
                green = Self.channel(pixels[pixel + 1], alpha: alpha)
                blue = Self.channel(pixels[pixel + 2], alpha: alpha)
            }
            let birth = ShredDissolveTiming.birth(threshold: thresholds[cell])
            let grain = Grain(x: x, y: y, birth: birth, alpha: alpha, spark: tint < 0.013, random: &random)
            let bin = ((red >> 6) << 4) | ((green >> 6) << 2) | (blue >> 6)
            palette[bin].append(grain, red: red, green: green, blue: blue)
        }
        for i in palette.indices where !palette[i].grains.isEmpty {
            palette[i].prepare()
        }
        grainColors = palette.filter { !$0.grains.isEmpty }
    }

    func mask(at progress: CGFloat) -> CGImage? {
        let front = ShredDissolveTiming.front(at: progress)
        let band = ShredDissolveTiming.activeColumns(front: front, width: width)
        var bitmap = Data(count: thresholds.count)
        bitmap.withUnsafeMutableBytes { bytes in
            let pixels = bytes.bindMemory(to: UInt8.self)
            guard let base = pixels.baseAddress else { return }
            for row in 0..<height {
                let offset = row * width
                // Quartz masks use inverse alpha. Leave the intact left side at zero.
                if band.upperBound < width {
                    memset(base + offset + band.upperBound, 255, width - band.upperBound)
                }
                for column in band {
                    let index = offset + column
                    let alpha = ShredDissolveTiming.opacity(threshold: thresholds[index], front: front)
                    pixels[index] = 255 - UInt8(255 * alpha)
                }
            }
        }
        guard let provider = CGDataProvider(data: bitmap as CFData) else { return nil }
        return CGImage(maskWidth: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       provider: provider, decode: nil, shouldInterpolate: true)
    }

    func drawDust(in context: CGContext, card: CGRect, progress: CGFloat) {
        guard progress >= ShredDissolveTiming.eraseStart else { return }
        let displayScale = min(1.08, max(0.88, card.width / 255))
        // The sample colors are sorted once. Reuse the alpha buckets in the same drawing order each frame.
        for color in grainColors {
            for grain in color.grains {
                if grain.birth >= progress { break }
                let age = (progress - grain.birth) * grain.rate
                guard age < 1 else { continue }
                let opacity = grain.opacity * ShredDissolveTiming.smooth(age / 0.05) * (1 - ShredDissolveTiming.smooth(age))
                let level = Int((opacity * 7).rounded())
                guard level > 0 else { continue }
                let drift = age * (1.48 - 0.48 * age)
                let remainder = (1 - age) * (1 - age)
                let arc = drift * (grain.rise + drift * grain.curvature)
                let attraction = (1 - remainder * remainder * remainder) * grain.laneOffset
                let tail = age * age * age * age * grain.scatter
                let x = card.minX + (grain.origin.x + grain.travel * drift) * card.width
                let y = card.minY + (grain.origin.y + arc + attraction + tail) * card.height
                let side = grain.size * displayScale * (1 - age * 0.12)
                rectanglesByOpacity[level].append(CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
                if grain.glint > 0 {
                    let pulse = 1 - 9 * abs(age - grain.glint)
                    guard pulse > 0 else { continue }
                    let radius = 2.4 * displayScale * pulse * pulse
                    let half = side * 0.23
                    guard radius > side else { continue }
                    rectanglesByOpacity[level].append(CGRect(x: x - half, y: y - radius, width: 2 * half, height: 2 * radius))
                    rectanglesByOpacity[level].append(CGRect(x: x - radius, y: y - half, width: 2 * radius, height: 2 * half))
                }
            }
            for level in 1..<rectanglesByOpacity.count where !rectanglesByOpacity[level].isEmpty {
                context.setFillColor(red: color.red, green: color.green, blue: color.blue, alpha: CGFloat(level) / 7)
                context.fill(rectanglesByOpacity[level])
                rectanglesByOpacity[level].removeAll(keepingCapacity: true)
            }
        }
    }

    private static func channel(_ component: UInt8, alpha: Int) -> Int {
        min(255, (Int(component) * 255 + alpha / 2) / alpha)
    }

    private static func sample(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
                                          bitmapInfo: bitmapInfo.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }
}

private struct ShredRandom {
    var seed: UInt64

    mutating func between(_ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        seed = (seed &* 2_862_933_555_777_941_757) &+ 3_037_000_493
        let fraction = CGFloat((seed >> 32) & 0xFFFF_FFFF) / CGFloat(UInt32.max)
        return lower + (upper - lower) * fraction
    }
}

@MainActor
private enum ShredPaperSound {
    private static let waveform = makeWaveform()

    static func play() -> AVAudioPlayer? {
        guard !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return nil }
        guard let audio = try? AVAudioPlayer(data: waveform) else { return nil }
        audio.volume = 0.48
        audio.play()
        return audio
    }

    private static func makeWaveform() -> Data {
        let sampleRate: UInt32 = 22_050
        let count: UInt32 = 3_200
        let length = count * 2
        var data = Data("RIFF".utf8)
        append(length + 36, to: &data)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16), to: &data)
        append(UInt16(1), to: &data)
        append(UInt16(1), to: &data)
        append(sampleRate, to: &data)
        append(sampleRate * 2, to: &data)
        append(UInt16(2), to: &data)
        append(UInt16(16), to: &data)
        data.append(contentsOf: "data".utf8)
        append(length, to: &data)

        var seed = ShredRandom(seed: 71_587)
        var previous: CGFloat = 0
        for index in 0..<count {
            let t = Double(index) / Double(count)
            let envelope = sin(.pi * t) * (0.75 + 0.25 * sin(t * 38))
            let sample = seed.between(-1, 1)
            previous = previous * 0.70 + sample * 0.30
            let paper = Double(sample - previous) * envelope * 2_400
            append(Int16(paper), to: &data)
        }
        return data
    }

    private static func append<Value: FixedWidthInteger>(_ value: Value, to data: inout Data) {
        var word = value.littleEndian
        withUnsafeBytes(of: &word) { data.append(contentsOf: $0) }
    }
}
