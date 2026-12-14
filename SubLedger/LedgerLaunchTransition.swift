import SwiftUI
import UIKit

// These views exist only during an opening. Resolve them in the same window
// after layout, without observing scroll position or copying a subscription.
final class LedgerLaunchTargets {
    weak var card: UIView?
    weak var pin: UIView?
}

struct LedgerLaunchAnchor: UIViewRepresentable {
    enum Role { case card, pin }
    let targets: LedgerLaunchTargets
    let role: Role

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        switch role {
        case .card: targets.card = view
        case .pin: targets.pin = view
        }
    }
}

struct LedgerLaunchTransition: View {
    let targets: LedgerLaunchTargets
    let finished: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LaunchBridge(targets: targets, finished: finished)
            .transition(.identity)
            .onChange(of: phase) { if $0 == .background { finished() } }
            .onChange(of: reduceMotion) { if $0 { finished() } }
    }
}

private struct LaunchBridge: UIViewRepresentable {
    let targets: LedgerLaunchTargets
    let finished: () -> Void

    func makeUIView(context: Context) -> LaunchSurface {
        let surface = LaunchSurface(frame: .zero)
        surface.targets = targets
        surface.finished = finished
        return surface
    }

    func updateUIView(_ view: LaunchSurface, context: Context) {
        view.reduceMotion = context.environment.accessibilityReduceMotion
    }

    static func dismantleUIView(_ view: LaunchSurface, coordinator: ()) {
        view.stop()
    }
}

private final class LaunchSurface: UIView {
    var finished: (() -> Void)?
    weak var targets: LedgerLaunchTargets?
    var reduceMotion = false
    private let mark = UIImageView(image: UIImage(named: "LaunchMark"))
    private var started = false
    private var playingSize: CGSize?
    #if DEBUG && targetEnvironment(simulator)
    private var landing = "fade"
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = UIColor(named: "LaunchCanvas") ?? .systemBackground
        mark.contentMode = .scaleAspectFit
        mark.bounds.size = CGSize(width: 160, height: 160)
        addSubview(mark)
    }

    required init?(coder: NSCoder) { return nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window = window else { return }
        // Match the system storyboard even if the deck has an in-app theme.
        overrideUserInterfaceStyle = window.windowScene?.traitCollection.userInterfaceStyle ?? .unspecified
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        mark.center = CGPoint(x: bounds.midX, y: bounds.midY)
        if let size = playingSize, size != bounds.size {
            // Rotation during the reveal invalidates the measured endpoints.
            isHidden = true
            DispatchQueue.main.async { [weak self] in self?.complete() }
            return
        }
        guard !started, window != nil, !bounds.isEmpty else { return }
        started = true
        DispatchQueue.main.async { [weak self] in
            #if DEBUG && targetEnvironment(simulator)
            if LedgerSimulatorSmoke.arguments.contains("--verify-smoke"),
               LedgerSimulatorSmoke.arguments.contains("--launch-smoke"),
               let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                self?.waitForRecorder(cache.appendingPathComponent("SubLedger-launch-go"), until: Date().addingTimeInterval(240))
                return
            }
            #endif
            self?.reveal()
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    // Keep the first frame available for both appearance checks on a slow CI host.
    private func waitForRecorder(_ signal: URL, until deadline: Date) {
        guard window != nil else { return }
        if Date() >= deadline || FileManager.default.fileExists(atPath: signal.path) {
            reveal()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.waitForRecorder(signal, until: deadline)
            }
        }
    }
    #endif

    func stop() {
        finished = nil
        isHidden = true
        layer.removeAllAnimations()
        layer.sublayers?.forEach { $0.removeAllAnimations() }
    }

    private func complete() {
        guard let callback = finished else { return }
        #if DEBUG && targetEnvironment(simulator)
        if LedgerSimulatorSmoke.arguments.contains("--verify-smoke"),
           LedgerSimulatorSmoke.arguments.contains("--launch-smoke"),
           let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            try? landing.write(to: folder.appendingPathComponent("SubLedger-launch-landing"), atomically: true, encoding: .utf8)
        }
        #endif
        stop()
        callback()
    }

    private func frame(of view: UIView?) -> CGRect? {
        guard let view = view, view.window === window, !view.bounds.isEmpty else { return nil }
        return convert(view.bounds, from: view)
    }

    private func reveal() {
        guard window != nil, finished != nil else { return }
        playingSize = bounds.size
        let savePower = UserDefaults.standard.object(forKey: "cardReduceOnLowPower") as? Bool ?? true
        if reduceMotion || UIAccessibility.isReduceMotionEnabled || UIAccessibility.isVoiceOverRunning
            || (savePower && ProcessInfo.processInfo.isLowPowerModeEnabled) {
            UIView.animate(withDuration: 0.15, animations: { self.alpha = 0 },
                           completion: { [weak self] _ in self?.complete() })
            return
        }

        let point = frame(of: targets?.pin).map { CGPoint(x: $0.midX, y: $0.midY) }
        let geometry = OrbitEntrance(bounds: bounds, card: frame(of: targets?.card), pin: point,
                                     radius: SubscriptionCardFace.cornerRadius)
        #if DEBUG && targetEnvironment(simulator)
        landing = geometry.pin != nil ? "pin" : (geometry.revealsCard ? "card" : "center")
        #endif
        let canvas = (backgroundColor ?? .systemBackground).resolvedColor(with: traitCollection)
        let scene = OrbitLight(orbit: geometry, dark: traitCollection.userInterfaceStyle == .dark)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in self?.complete() }
        backgroundColor = .clear
        scene.install(on: layer, mark: mark.layer, canvas: canvas)
        CATransaction.commit()
    }
}

// All layers share a single Core Animation transaction. Supply path knots once,
// letting the compositor interpolate at the current display refresh rate.
private struct OrbitLight {
    let orbit: OrbitEntrance
    let dark: Bool

    private func animate(_ layer: CALayer, _ key: String, _ values: [Any], at times: [NSNumber]? = nil) {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.duration = OrbitEntrance.duration
        animation.keyTimes = times
        animation.values = values
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: key)
    }

    private func path(_ points: [CGPoint]) -> CGPath {
        let result = CGMutablePath()
        result.move(to: points[0])
        for end in stride(from: 3, to: points.count, by: 3) {
            result.addCurve(to: points[end], control1: points[end - 2], control2: points[end - 1])
        }
        result.closeSubpath()
        return result
    }

    private func ink(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    func install(on root: CALayer, mark: CALayer, canvas: UIColor) {
        let frames = (0...32).map { CGFloat($0) / 32 }
        let curves = frames.map { path(orbit.contour(at: $0)) }

        // The card appears through the orbit first. The rest of the live
        // screen follows, with no snapshots and no pause for ledger loading.
        let backdrop = CALayer()
        backdrop.frame = root.bounds
        backdrop.backgroundColor = canvas.cgColor
        root.insertSublayer(backdrop, below: mark)
        if orbit.revealsCard {
            let surround = CAShapeLayer()
            surround.frame = root.bounds
            surround.fillRule = .evenOdd
            surround.fillColor = canvas.cgColor
            let cutouts = curves.map { curve -> CGPath in
                let cutout = CGMutablePath()
                cutout.addRect(root.bounds)
                cutout.addPath(curve)
                return cutout
            }
            root.insertSublayer(surround, below: mark)
            animate(surround, "path", cutouts)
            animate(surround, "opacity", [1, 1, 0, 0], at: [0, 0.68, 0.92, 1])
            animate(backdrop, "opacity", [1, 1, 0, 0], at: [0, 0.46, 0.73, 1])
        } else {
            animate(backdrop, "opacity", [1, 1, 0, 0], at: [0, 0.56, 0.88, 1])
        }
        animate(mark, "opacity", [1, 1, 0, 0], at: [0, 0.16, 0.39, 1])

        let iris = ink(dark ? 0xAE90FF : 0x6842E6)
        let sky = ink(dark ? 0x79CDFF : 0x276FE7)
        let pearl = ink(dark ? 0xF2EEFF : 0x8C87FF)
        let gold = ink(dark ? 0xFFCA72 : 0xDE820C)
        for lane: CGFloat in [-1, 1, 0] {
            let primary = lane == 0
            let shape = CAShapeLayer()
            shape.frame = root.bounds
            shape.fillColor = primary ? iris.withAlphaComponent(orbit.revealsCard ? 0.07 : 0.22).cgColor : nil
            shape.lineJoin = .round
            shape.strokeColor = (lane < 0 ? iris : sky).cgColor
            if primary {
                let ribbon = CAGradientLayer()
                ribbon.frame = root.bounds
                ribbon.startPoint = CGPoint(x: 0, y: 0.42)
                ribbon.endPoint = CGPoint(x: 1, y: 0.58)
                ribbon.colors = [iris.cgColor, pearl.cgColor, sky.cgColor, iris.cgColor, pearl.cgColor]
                ribbon.mask = shape
                root.addSublayer(ribbon)
                animate(shape, "path", curves)
                animate(shape, "lineWidth", [2, 2, 11, 5, 1.3, 1], at: [0, 0.16, 0.32, 0.49, 0.73, 1])
                animate(ribbon, "opacity", [0, 0, 1, 1, 0, 0], at: [0, 0.15, 0.34, 0.71, 0.92, 1])
                let glint = CAShapeLayer()
                glint.frame = root.bounds
                glint.fillColor = nil
                glint.strokeColor = UIColor.white.cgColor
                glint.lineWidth = 0.9
                glint.lineCap = .round
                root.addSublayer(glint)
                animate(glint, "path", curves)
                animate(glint, "strokeStart", [0, 0, 0.85, 1], at: [0, 0.30, 0.80, 1])
                animate(glint, "strokeEnd", [0, 0, 1, 1], at: [0, 0.20, 0.72, 1])
                animate(glint, "opacity", [0, 0.8, 0.65, 0, 0], at: [0, 0.37, 0.63, 0.83, 1])
            } else {
                root.addSublayer(shape)
                let traces = frames.map { path(orbit.contour(at: $0, lane: lane)) }
                animate(shape, "path", traces)
                animate(shape, "lineWidth", [1, 3.5, 0.8, 0.5], at: [0, 0.35, 0.62, 1])
                animate(shape, "opacity", [0, 0, 0.8, 0.42, 0, 0], at: [0, 0.23, 0.42, 0.65, 0.82, 1])
            }
        }
        monthLights(on: root, colors: [gold, iris, sky])
        renewalStar(on: root, gold: gold)
    }

    // Twelve lights mark a year's cycle. Smaller grains drift into each light
    // before the orbit opens, leaving the actual amounts unobstructed.
    private func monthLights(on root: CALayer, colors: [UIColor]) {
        for i in 0..<36 {
            let month = i % 12
            let accent = i < 12
            let phase = CGFloat(month) * .pi / 6
            let seed = CGFloat((i * 17) % 37) / 37
            let size: CGFloat = accent ? 2.7 : 0.9 + seed
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            dot.cornerRadius = size * 0.5
            dot.backgroundColor = colors[accent && month % 3 == 0 ? 0 : 1 + i % 2].cgColor
            root.addSublayer(dot)
            let positions = (0...12).map { step -> NSValue in
                let t = CGFloat(step) / 12
                let lift = OrbitEntrance.ease(t, 0, 0.28)
                let release = OrbitEntrance.ease(t, 0.29, 0.75)
                let distance = 1.28 + (1 - lift) * (accent ? 0.12 : seed * 0.85) + release * 1.25
                let angle = phase - lift * 0.38 - release * (0.58 + seed)
                let dx = 51.4 * cos(angle) + 27 * sin(angle)
                let dy = -41.4 * cos(angle) + 33.5 * sin(angle)
                return NSValue(cgPoint: CGPoint(x: orbit.center.x + dx * distance, y: orbit.center.y + dy * distance))
            }
            animate(dot, "position", positions)
            let delay = Double(seed) * 0.14 + 0.01
            let strength = accent ? 0.93 : 0.52
            animate(dot, "opacity", [0, 0, strength, 0, 0],
                    at: [0, NSNumber(value: delay), 0.27, NSNumber(value: 0.49 + delay), 1])
        }
    }

    private func renewalStar(on root: CALayer, gold: UIColor) {
        let points = (0...60).map { orbit.star(at: CGFloat($0) / 60) }
        if let pin = orbit.pin {
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: -10, y: -10, width: 20, height: 20), transform: nil)
            ring.position = pin
            ring.fillColor = nil
            ring.strokeColor = gold.cgColor
            ring.lineWidth = 1
            root.addSublayer(ring)
            animate(ring, "opacity", [0, 0, 0.9, 0], at: [0, 0.83, 0.90, 1])
            animate(ring, "transform.scale", [0.32, 0.32, 1.35], at: [0, 0.84, 1])
        }
        // Delayed samples make a short taper that follows the changing path.
        for i in (1...12).reversed() {
            let dot = CALayer()
            let r = 3.25 - CGFloat(i) * 0.21
            dot.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
            dot.cornerRadius = r
            dot.backgroundColor = gold.withAlphaComponent(1 - CGFloat(i) / 13).cgColor
            root.addSublayer(dot)
            let trail = points.indices.map { step -> NSValue in
                let fraction = max(0, CGFloat(step) - CGFloat(i) * 0.46)
                let a = points[Int(fraction)], b = points[min(60, Int(fraction) + 1)]
                let u = fraction - floor(fraction)
                return NSValue(cgPoint: CGPoint(x: a.x + u * (b.x - a.x), y: a.y + u * (b.y - a.y)))
            }
            animate(dot, "position", trail)
            animate(dot, "opacity", [0, 0, 0.92, 0.72, 0, 0], at: [0, 0.17, 0.34, 0.71, 0.95, 1])
        }
        let head = CALayer()
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.frame = CGRect(x: -44, y: -44, width: 88, height: 88)
        glow.colors = [gold.cgColor, gold.withAlphaComponent(0.27).cgColor, gold.withAlphaComponent(0).cgColor]
        glow.locations = [0, 0.31, 1]
        head.addSublayer(glow)
        let star = CAShapeLayer()
        let shape = CGMutablePath()
        shape.move(to: CGPoint(x: 0, y: -21))
        for point in [CGPoint(x: 21, y: 0), CGPoint(x: 0, y: 21), CGPoint(x: -21, y: 0), CGPoint(x: 0, y: -21)] {
            shape.addQuadCurve(to: point, control: .zero)
        }
        star.path = shape
        star.fillColor = ink(0xFFFCDF).cgColor
        star.strokeColor = gold.cgColor
        star.lineWidth = 0.65
        head.addSublayer(star)
        root.addSublayer(head)
        animate(head, "position", points.map { NSValue(cgPoint: $0) })
        animate(head, "opacity", [0, 1, 1, 0], at: [0, 0.13, 0.91, 1])
        animate(head, "transform.scale", [0.56, 1.28, 0.62, 0.46, 0.38, 0.52, 0.14],
                at: [0, 0.15, 0.32, 0.65, 0.84, 0.9, 1])
    }
}
