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
        if progress >= scene.cutProgress && !sentCut {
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
    private let sweepFragments: [SweepFragment]
    private let fragments: [Fragment]

    var cutProgress: CGFloat { style == .shred ? ShredSweep.end : 0.59 }

    init(image: CGImage, style: LedgerCardShredStyle) {
        self.image = image
        self.style = style
        var random = ShredRandom(seed: UInt64(image.width) &* 9_701 &+ UInt64(image.height))
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let capacity = cores <= 4 ? 112 : (cores <= 8 ? 176 : 252)
        sweepFragments = style == .shred ? Self.sweepPieces(in: image, count: capacity * 2, random: &random) : []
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

        if style == .shred {
            drawSweep(in: context, bounds: bounds, card: card, progress: progress)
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

    private func drawSweep(in context: CGContext, bounds: CGRect, card: CGRect, progress: CGFloat) {
        guard progress > ShredSweep.start else {
            drawUpright(image, in: card, context)
            return
        }

        let region = card.insetBy(dx: -card.width * 0.36, dy: -card.height * 0.36).intersection(bounds)
        guard !region.isNull, !region.isEmpty else { return }
        context.saveGState()
        context.clip(to: region)

        if progress < ShredSweep.end {
            let intact = CGMutablePath()
            intact.move(to: CGPoint(x: card.minX, y: card.minY))
            for row in 0...72 {
                let y = CGFloat(row) / 72
                let x = ShredSweep.front(progress: progress, y: y)
                intact.addLine(to: CGPoint(x: card.minX + x * card.width, y: card.minY + y * card.height))
            }
            intact.addLine(to: CGPoint(x: card.minX, y: card.maxY))
            intact.closeSubpath()

            context.saveGState()
            context.addPath(intact)
            context.clip()
            drawUpright(image, in: card, context)
            context.restoreGState()

            // Keep newly detached fragments away from the face that has yet to dissolve.
            let dissolved = CGMutablePath()
            dissolved.addRect(region)
            dissolved.addPath(intact)
            context.addPath(dissolved)
            context.clip(using: .evenOdd)
        }

        for fragment in sweepFragments {
            let age = (progress - fragment.birth) / fragment.life
            guard age >= 0, age < 1 else { continue }
            let drift = 1 - (1 - age) * (1 - age)
            let flutter = sin(fragment.phase + age * 8) * age
            let x = fragment.patch.midX + fragment.travel * drift + flutter * 0.011
            let y = fragment.patch.midY + fragment.spread * drift + 0.14 * age * age
            let center = CGPoint(x: card.minX + x * card.width, y: card.minY + y * card.height)
            let scale = 1 - 0.78 * Self.smooth(age)
            let size = CGSize(width: fragment.patch.width * card.width * scale,
                              height: fragment.patch.height * card.height * scale)
            let opacity = 1 - Self.smooth((age - 0.08) / 0.92)
            drawPiece(fragment.image, in: context, center: center, size: size,
                      angle: fragment.spin * age + flutter * 0.21, opacity: opacity, jagged: true)
        }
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

    private struct SweepFragment {
        let image: CGImage
        let patch: CGRect
        let birth: CGFloat
        let life: CGFloat
        let travel: CGFloat
        let spread: CGFloat
        let spin: CGFloat
        let phase: CGFloat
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

    private static func sweepPieces(in image: CGImage, count: Int, random: inout ShredRandom) -> [SweepFragment] {
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let columns = max(8, min(36, Int(sqrt(CGFloat(count) * aspect))))
        let rows = max(4, count / columns)
        return (0..<(columns * rows)).compactMap { index in
            let column = CGFloat(index % columns)
            let row = CGFloat(index / columns)
            let x = (column + random.between(0.16, 0.84)) / CGFloat(columns)
            let y = (row + random.between(0.14, 0.86)) / CGFloat(rows)
            let width = random.between(0.15, 0.64) / CGFloat(columns)
            let height = random.between(0.14, 0.66) / CGFloat(rows)
            let patch = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard let texture = crop(image, normalized: patch) else { return nil }
            let birth = ShredSweep.crossing(x: patch.midX, y: patch.midY)
            let life = min(1 - birth, random.between(0.20, 0.34))
            return SweepFragment(image: texture, patch: patch, birth: birth, life: life,
                                 travel: random.between(0.065, 0.30), spread: random.between(-0.16, 0.18),
                                 spin: random.between(-3.1, 3.1), phase: random.between(0, 2 * .pi))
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

private enum ShredSweep {
    static let start: CGFloat = 0.02
    static let end: CGFloat = 0.74

    static func front(progress: CGFloat, y: CGFloat) -> CGFloat {
        guard progress > start else { return 1 }
        guard progress < end else { return 0 }
        let travel = (progress - start) / (end - start)
        let broad = sin(y * 32 + 0.8) * 0.015
        let fine = sin(y * 88 + 1.9) * 0.008 + sin(y * 151) * 0.004
        return 1 - travel + (broad + fine) * sin(.pi * travel)
    }

    static func crossing(x: CGFloat, y: CGFloat) -> CGFloat {
        var before = start
        var after = end
        for _ in 0..<14 {
            let candidate = (before + after) / 2
            if front(progress: candidate, y: y) > x { before = candidate }
            else { after = candidate }
        }
        return after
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
