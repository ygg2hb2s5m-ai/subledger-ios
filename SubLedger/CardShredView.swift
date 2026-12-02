import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum LedgerCardShredStyle: String {
    case shred
    case pixels = "pixel"
    case paper
    case fade
    case none
}

private let shredCutProgress: CGFloat = 0.59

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

        #if os(macOS)
        let host = NSHostingView(rootView: content)
        host.frame = bounds
        host.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: max(1, Int(ceil(width * backingScale))),
            pixelsHigh: max(1, Int(ceil(height * backingScale))), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = size
        host.cacheDisplay(in: bounds, to: bitmap)
        let image = bitmap.cgImage.flatMap { hasPixels($0) ? $0 : nil } ?? swiftUIImage(content, scale: backingScale)
        guard let image = image else { return nil }
        #else
        let controller = UIHostingController(rootView: content)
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
        var image = layered ?? hierarchy.flatMap { hasPixels($0) ? $0 : nil }
        if #available(iOS 16, *), image == nil { image = swiftUIImage(content, scale: backingScale) }
        guard let image = image else { return nil }
        #endif
        return Self(image: image)
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    private static func swiftUIImage<Face: View>(_ face: Face, scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: face)
        renderer.scale = scale
        return renderer.cgImage.flatMap { hasPixels($0) ? $0 : nil }
    }

    private static func hasPixels(_ image: CGImage) -> Bool {
        var pixel: [UInt8] = [0, 0, 0, 0]
        return pixel.withUnsafeMutableBytes { bytes in
            guard let sample = image.cropping(to: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1)),
                  let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                              | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return bytes[3] > 16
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
    private var timer: Timer?
    private var player: AVAudioPlayer?
    private var redraw: (() -> Void)?
    private var started: TimeInterval?
    private var sentCut = false
    private var playedSound = false
    private var progress: CGFloat = 0
    var cardFrame: CGRect

    init(_ effect: LedgerCardShredView) {
        style = effect.style
        scene = ShredScene(image: effect.snapshot.image, style: effect.style)
        cardFrame = effect.cardFrame
        duration = effect.duration.isFinite ? min(1.6, max(0.08, effect.duration)) : 1.1
        sound = effect.sound
        onCut = effect.onCut
        onComplete = effect.onComplete
    }

    func start(redraw: @escaping () -> Void) {
        guard timer == nil, progress < 1 else { return }
        if style == .none {
            progress = 1
            DispatchQueue.main.async { [weak self] in
                self?.onCut()
                self?.onComplete()
            }
            return
        }
        started = started ?? ProcessInfo.processInfo.systemUptime
        self.redraw = redraw
        redraw()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            DispatchQueue.main.async { self.advance() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        redraw = nil
    }

    func draw(in context: CGContext, bounds: CGRect) {
        scene.draw(in: context, bounds: bounds, card: cardFrame, progress: progress)
    }

    private func advance() {
        guard timer != nil, let started = started else { return }
        progress = min(1, CGFloat((ProcessInfo.processInfo.systemUptime - started) / duration))
        if sound && !playedSound && style != .fade && style != .none && progress >= 0.15 {
            playedSound = true
            player = ShredPaperSound.play()
        }
        if progress >= shredCutProgress && !sentCut {
            sentCut = true
            onCut()
        }
        redraw?()
        if progress >= 1 {
            stop()
            onComplete()
        }
    }
}

#if os(macOS)
private struct ShredRepresentable: NSViewRepresentable {
    let effect: LedgerCardShredView

    func makeNSView(context: Context) -> ShredSurface { ShredSurface(playback: ShredPlayback(effect)) }
    func updateNSView(_ surface: ShredSurface, context: Context) { surface.playback.cardFrame = effect.cardFrame }
    static func dismantleNSView(_ surface: ShredSurface, coordinator: ()) { surface.playback.stop() }
}

private final class ShredSurface: NSView {
    let playback: ShredPlayback
    override var isFlipped: Bool { true }

    init(playback: ShredPlayback) {
        self.playback = playback
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { return nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { playback.stop() }
        else { playback.start { [weak self] in self?.needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        playback.draw(in: context, bounds: bounds)
    }
}
#else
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
        else { playback.start { [weak self] in self?.setNeedsDisplay() } }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        playback.draw(in: context, bounds: bounds)
    }
}
#endif

private struct ShredScene {
    let image: CGImage
    let style: LedgerCardShredStyle
    private let strips: [Strip]
    private let fragments: [Fragment]

    init(image: CGImage, style: LedgerCardShredStyle) {
        self.image = image
        self.style = style
        var random = ShredRandom(seed: UInt64(image.width) &* 9_701 &+ UInt64(image.height))
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let capacity = cores <= 4 ? 112 : (cores <= 8 ? 176 : 252)
        let cutStrips = style == .shred ? Self.strips(in: image, count: cores <= 4 ? 19 : 25, random: &random) : []
        strips = cutStrips
        switch style {
        case .shred: fragments = Self.flakes(in: image, strips: cutStrips, count: capacity, random: &random)
        case .pixels: fragments = Self.tiles(in: image, count: capacity, paper: false, random: &random)
        case .paper: fragments = Self.tiles(in: image, count: max(72, capacity / 2), paper: true, random: &random)
        case .fade, .none: fragments = []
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

        let region = CGRect(x: card.minX - card.width * 0.22, y: card.minY - 20,
                            width: card.width * 1.44, height: card.height * 1.86 + 20).intersection(bounds)
        guard !region.isNull, !region.isEmpty else { return }
        context.saveGState()
        context.clip(to: region)
        let blade = card.maxY + 1
        drawFace(in: context, card: card, blade: blade, progress: progress)

        if progress >= 0.14 {
            context.saveGState()
            context.clip(to: CGRect(x: region.minX, y: blade, width: region.width, height: max(0, region.maxY - blade)))
            for strip in strips { drawStrip(strip, in: context, card: card, blade: blade, progress: progress) }
            context.restoreGState()
        }
        for fragment in fragments { drawFragment(fragment, in: context, card: card, blade: blade, progress: progress) }
        context.restoreGState()
    }

    private func drawFace(in context: CGContext, card: CGRect, blade: CGFloat, progress: CGFloat) {
        guard progress < shredCutProgress else { return }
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

    private func drawStrip(_ strip: Strip, in context: CGContext, card: CGRect, blade: CGFloat, progress: CGFloat) {
        let transported = Self.smooth((progress - 0.14 - strip.delay) / 0.41)
        let age = max(0, progress - 0.23 - strip.delay)
        let opacity = 1 - Self.smooth((progress - strip.breakAt) / 0.22)
        guard transported > 0, opacity > 0 else { return }
        let center = CGPoint(
            x: card.minX + card.width * (strip.center + strip.drift * age * 0.15),
            y: blade + card.height * (transported - 0.5 + age * age * 1.54)
        )
        let sway = CGFloat(sin(Double(age * 10 + strip.center * 6))) * age
        drawPiece(strip.image, in: context, center: center,
                  size: CGSize(width: card.width * strip.width * (1 - age * 0.42), height: card.height),
                  angle: strip.drift * age * 0.56 + sway * 0.11, opacity: opacity, jagged: false)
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

    private struct Strip {
        let image: CGImage
        let center: CGFloat
        let width: CGFloat
        let delay: CGFloat
        let drift: CGFloat
        let breakAt: CGFloat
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

    private static func strips(in image: CGImage, count: Int, random: inout ShredRandom) -> [Strip] {
        let weights = (0..<count).map { _ in random.between(0.65, 1.4) }
        let total = weights.reduce(0, +)
        let fullWidth = CGFloat(image.width)
        var edge: CGFloat = 0
        var previous = 0
        var output: [Strip] = []
        for weight in weights {
            edge += weight / total * fullWidth
            let end = min(image.width, Int(edge.rounded()))
            let width = end - previous
            defer { previous = end }
            guard width > 0,
                  let pixel = image.cropping(to: CGRect(x: previous, y: 0, width: width, height: image.height)) else { continue }
            output.append(Strip(image: pixel, center: (CGFloat(previous) + CGFloat(width) / 2) / fullWidth,
                                width: CGFloat(width) / fullWidth, delay: random.between(-0.014, 0.035),
                                drift: random.between(-1, 1), breakAt: random.between(0.48, 0.64)))
        }
        return output
    }

    private static func flakes(in image: CGImage, strips: [Strip], count: Int, random: inout ShredRandom) -> [Fragment] {
        guard !strips.isEmpty else { return [] }
        return (0..<count).compactMap { index in
            let strip = strips[index % strips.count]
            let birth = strip.breakAt + random.between(-0.025, 0.056)
            let age = max(0, birth - 0.23 - strip.delay)
            let stripTop = smooth((birth - 0.14 - strip.delay) / 0.41) - 1 + age * age * 1.54
            let width = min(strip.width * 0.7, random.between(0.009, 0.034))
            let height = random.between(0.015, 0.062)
            let x = strip.center + random.between(-0.13, 0.13) * strip.width
            let y = random.between(max(0.035, -stripTop + height / 2), 0.96)
            let patch = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
            guard let sample = crop(image, normalized: patch) else { return nil }
            return Fragment(image: sample, x: x + strip.drift * age * 0.15, width: width, height: height,
                            depth: stripTop + y, birth: birth, life: random.between(0.17, 0.27),
                            jagged: true, random: &random)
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
        #if !os(macOS)
        guard !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return nil }
        #endif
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
