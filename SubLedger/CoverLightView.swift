import QuartzCore
import SwiftUI
import UIKit

// The root supplies this flag only to the deck. A modal editor has its own
// eligible preview, and a covered or inactive deck should never animate behind it.
private struct DeckMotionKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var deckMotionEnabled: Bool {
        get { self[DeckMotionKey.self] }
        set { self[DeckMotionKey.self] = newValue }
    }
}

struct CoverLightView: UIViewRepresentable {
    let key: String
    let replay: Int
    let speed: String
    let profile: OrbitDissolve?
    let cue: OrbitCue
    let scene: () -> OrbitScene

    func makeUIView(context: Context) -> CoverLightSurface {
        CoverLightSurface(frame: .zero)
    }

    func updateUIView(_ view: CoverLightSurface, context: Context) {
        view.configure(key: key, replay: replay, speed: speed, profile: profile, cue: cue, build: scene)
    }

    static func dismantleUIView(_ view: CoverLightSurface, coordinator: ()) {
        view.clear()
    }
}

// No display link or timer drives the cover. Core Animation interpolates the
// paths. Only this transparent sublayer moves, below the card label and scrim.
final class CoverLightSurface: UIView {
    private var request: (key: String, replay: Int, speed: String, profile: OrbitDissolve?, cue: OrbitCue)?
    private var pending: (() -> OrbitScene)?
    private var stage: CALayer?
    private var cleanup: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        isOpaque = false
        clipsToBounds = true
        backgroundColor = .clear
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(discardLighting),
                           name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        center.addObserver(self, selector: #selector(discardLighting),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { return nil }

    func configure(key: String, replay: Int, speed: String, profile: OrbitDissolve?,
                   cue: OrbitCue, build: @escaping () -> OrbitScene) {
        if let last = request, last.key == key, last.replay == replay, last.speed == speed { return }
        let isReplay = request?.key == key && request?.replay != replay
        clear()
        request = (key, replay, speed, profile, isReplay ? .select : cue)
        pending = build
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            setNeedsLayout()
        } else if stage != nil {
            clear()
        }
    }

    func clear() {
        request = nil
        discardLighting()
    }

    // Keep the request identity under pressure to avoid rebuilding on the
    // next unrelated SwiftUI update. A deliberate replay still works.
    @objc private func discardLighting() {
        cleanup?.cancel()
        cleanup = nil
        pending = nil
        stage?.removeFromSuperlayer()
        stage = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let window = window, !bounds.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let build = pending {
            pending = nil
            let budget = LedgerMotionBudget.current
            guard !budget.hot else { return }
            let scene = build()
            let canvas = CALayer()
            canvas.anchorPoint = .zero
            canvas.bounds = CGRect(x: 0, y: 0, width: 900, height: 540)
            stage = canvas
            layer.addSublayer(canvas)
            let speed: Float
            switch request?.speed {
            case "simple": speed = 1.35
            case "immersive": speed = 0.88
            default: speed = 1
            }
            var painter = OrbitPainter(peak: budget.peak(for: window.screen.maximumFramesPerSecond))
            canvas.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            canvas.speed = speed
            let focus = CALayer()
            focus.frame = canvas.bounds
            canvas.addSublayer(focus)
            var delay = 0.0
            if let request = request, let profile = request.profile,
               request.cue == .arrive || request.cue == .transfer {
                let intro = OrbitScene(profile, cue: request.cue)
                for track in intro.tracks { painter.draw(track, on: focus) }
                delay = intro.duration * 0.64
            }
            let finish = delay + scene.duration
            #if DEBUG && targetEnvironment(simulator)
            // Freeze a real animation, not a second rendering of the design.
            if LedgerSimulatorSmoke.arguments.contains("--verify-smoke"),
               LedgerSimulatorSmoke.arguments.contains("--cover-frame") {
                canvas.speed = 0
                canvas.timeOffset = delay + 1.58
            }
            #endif
            for track in scene.tracks { painter.draw(track, on: focus, after: delay) }
            if canvas.speed != 0 {
                // Keep only two small sprites at rest. The deck cancels them
                // when covered, folded, backgrounded or no longer focused.
                let rests = !budget.lowPower && request?.speed != "simple" && request?.profile != nil
                if rests, let profile = request?.profile {
                    let idle = OrbitScene(profile, cue: .idle)
                    for track in idle.tracks {
                        painter.draw(track, on: canvas, after: finish - 0.2, period: idle.duration)
                    }
                }
                let item = DispatchWorkItem { [weak self, weak canvas, weak focus] in
                    guard let self = self, let canvas = canvas, self.stage === canvas else { return }
                    focus?.removeFromSuperlayer()
                    if !rests {
                        canvas.removeFromSuperlayer()
                        self.stage = nil
                    }
                    self.cleanup = nil
                    // Keep request so later layout or data updates don't replay.
                }
                cleanup = item
                DispatchQueue.main.asyncAfter(deadline: .now() + finish / Double(speed) + 0.1, execute: item)
            }
        }
        stage?.setAffineTransform(CGAffineTransform(scaleX: bounds.width / 900, y: bounds.height / 540))
    }
}

private struct OrbitPainter {
    let peak: Int
    // The layer retains the bitmap. Particles of one colour share the same
    // texture, and the dictionary itself is only needed during setup.
    private var sprites: [String: CGImage] = [:]

    init(peak: Int) { self.peak = peak }

    mutating func draw(_ track: OrbitTrack, on canvas: CALayer, after delay: Double = 0, period: Double? = nil) {
        let color = ink(track.color)
        var positions = [CGPoint]()
        positions.reserveCapacity(track.points.count / 2)
        for i in stride(from: 0, to: track.points.count, by: 2) {
            positions.append(CGPoint(x: track.points[i], y: track.points[i + 1]))
        }
        switch track.kind {
        case .trail, .beam:
            let path = CGMutablePath()
            path.addLines(between: positions)
            // Restrict rasterisation to the local stroke, even for the smallest
            // prominence or crack. No full-card shadow filters are needed.
            let padding = CGFloat(track.width * 2.2 + 2)
            let box = path.boundingBoxOfPath.insetBy(dx: -padding, dy: -padding)
            var translation = CGAffineTransform(translationX: -box.minX, y: -box.minY)
            guard let local = path.copy(using: &translation) else { return }
            for (weight, opacity) in [(3.4, 0.16), (1.0, 1.0)] {
                let stroke = CAShapeLayer()
                stroke.frame = box
                stroke.contentsScale = 1.5
                stroke.fillColor = nil
                stroke.strokeColor = color.cgColor
                stroke.lineWidth = CGFloat(track.width * weight)
                stroke.lineJoin = .round
                stroke.lineCap = .round
                stroke.path = local
                var parts: [CAAnimation] = []
                if track.kind == .trail {
                    let span = track.duration / (1 + track.tail)
                    for name in ["strokeStart", "strokeEnd"] {
                        let trim = CABasicAnimation(keyPath: name)
                        trim.fromValue = 0
                        trim.toValue = 1
                        trim.duration = span
                        trim.beginTime = name == "strokeStart" ? track.duration - span : 0
                        trim.fillMode = .both
                        parts.append(trim)
                    }
                }
                play(parts, track: track, alpha: track.alpha * opacity, on: stroke, in: canvas, after: delay, period: period)
            }
        default:
            let sprite = CALayer()
            let texture = track.kind.rawValue + String(track.color)
            if sprites[texture] == nil { sprites[texture] = spriteImage(track.kind, color: color) }
            sprite.contents = sprites[texture]
            sprite.bounds = CGRect(x: 0, y: 0, width: track.width, height: track.width * track.aspect)
            sprite.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(track.angle)))
            let motion = CAKeyframeAnimation(keyPath: "position")
            motion.values = positions.map { NSValue(cgPoint: $0) }
            motion.duration = track.duration
            let scale = keyframes("transform.scale", [0.48, 1, 0.90, 0.32], track.duration)
            play([motion, scale], track: track, alpha: track.alpha, on: sprite, in: canvas, after: delay, period: period)
        }
    }

    private func keyframes(_ name: String, _ values: [Double], _ duration: TimeInterval) -> CAKeyframeAnimation {
        let keys = CAKeyframeAnimation(keyPath: name)
        keys.keyTimes = [0, 0.15, 0.68, 1]
        keys.values = values
        keys.duration = duration
        return keys
    }

    private func play(_ parts: [CAAnimation], track: OrbitTrack, alpha: Double, on layer: CALayer, in canvas: CALayer,
                      after delay: Double, period: Double?) {
        layer.opacity = 0
        canvas.addSublayer(layer)
        let group = CAAnimationGroup()
        group.animations = parts + [keyframes("opacity", [0, alpha, 0.88 * alpha, 0], track.duration)]
        group.duration = period ?? track.duration
        if period != nil { group.repeatCount = .infinity }
        // Zero is CA's implicit start time. Use an explicit local start so
        // every layer shares the same origin including on a paused timebase.
        group.beginTime = max(0.0001, track.start + delay)
        if #available(iOS 15.0, *) {
            let hz = Float(peak)
            group.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, hz), maximum: hz, preferred: hz)
        }
        layer.add(group, forKey: "cover")
    }

    private func ink(_ rgb: UInt32) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private func spriteImage(_ kind: OrbitTrack.Kind, color: UIColor) -> CGImage? {
        let side: CGFloat = kind == .dust ? 24 : 128
        let r = side / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { output in
            let c = output.cgContext
            c.translateBy(x: r, y: r)
            let space = CGColorSpaceCreateDeviceRGB()
            let white = UIColor.white
            let end = color.withAlphaComponent(0)
            func gradient(_ stops: [CGFloat], _ colors: [UIColor]) -> CGGradient? {
                CGGradient(colorsSpace: space, colors: colors.map(\.cgColor) as CFArray, locations: stops)
            }
            func halo(_ stops: [CGFloat], _ colors: [UIColor], height: CGFloat = 1) {
                guard let g = gradient(stops, colors) else { return }
                c.saveGState()
                c.scaleBy(x: 1, y: height)
                c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: r, options: [])
                c.restoreGState()
            }
            switch kind {
            case .dust:
                halo([0, 0.26, 0.5, 0.77, 1], [white, white, color.withAlphaComponent(0.86),
                                               color.withAlphaComponent(0.30), end])
            case .star:
                halo([0, 0.07, 0.15, 0.32, 0.7, 1], [white, white, color.withAlphaComponent(0.81),
                                                     color.withAlphaComponent(0.39), color.withAlphaComponent(0.07), end])
                guard let g = gradient([0, 0.32, 0.66, 1], [white, white.withAlphaComponent(0.88),
                                                            color.withAlphaComponent(0.53), end]) else { return }
                for _ in 0..<4 {
                    c.saveGState()
                    c.move(to: CGPoint(x: 0, y: -r * 0.078))
                    c.addLine(to: CGPoint(x: r, y: 0))
                    c.addLine(to: CGPoint(x: 0, y: r * 0.078))
                    c.closePath()
                    c.clip()
                    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: r, y: 0), options: [])
                    c.restoreGState()
                    c.rotate(by: .pi / 2)
                }
            default:
                halo([0, 0.15, 0.43, 0.72, 1], [color, color.withAlphaComponent(0.88),
                                               color.withAlphaComponent(0.42), color.withAlphaComponent(0.106), end])
                if kind == .ray {
                    halo([0, 0.23, 0.52, 1], [white, white.withAlphaComponent(0.66),
                                              color.withAlphaComponent(0.38), end], height: 0.34)
                }
            }
        }.cgImage
    }
}
