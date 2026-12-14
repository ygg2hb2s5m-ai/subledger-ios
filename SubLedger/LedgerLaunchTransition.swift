import SwiftUI
import UIKit

// Keep the launch surface outside the tab and language identities. The real
// destination mounts immediately, including when a reminder opens the app.
struct LedgerLaunchTransition: View {
    @Environment(\.scenePhase) private var phase
    @State private var visible = true

    var body: some View {
        Group {
            if visible {
                LaunchBridge { visible = false }
                    .transition(.identity)
            }
        }
        .onChange(of: phase) { if $0 == .background { visible = false } }
    }
}

private struct LaunchBridge: UIViewRepresentable {
    let finished: () -> Void

    func makeUIView(context: Context) -> LaunchSurface {
        let surface = LaunchSurface(frame: .zero)
        surface.finished = finished
        return surface
    }

    func updateUIView(_ uiView: LaunchSurface, context: Context) {
        // The storyboard follows the device. The incoming deck can have its own theme.
        let traits = UITraitCollection(userInterfaceStyle: context.environment.colorScheme == .dark ? .dark : .light)
        uiView.destinationColor = UIColor(LedgerPalette.canvas).resolvedColor(with: traits)
    }
}

private final class LaunchSurface: UIView {
    var finished: (() -> Void)?
    var destinationColor: UIColor = .systemBackground
    private let mark = UIImageView(image: UIImage(named: "LaunchMark"))
    private let orbit = CALayer()
    private var started = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = UIColor(named: "LaunchCanvas") ?? .systemBackground
        layer.addSublayer(orbit)
        mark.contentMode = .scaleAspectFit
        mark.bounds.size = CGSize(width: 160, height: 160)
        addSubview(mark)
    }

    required init?(coder: NSCoder) { return nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window = window else { return }
        // The system paints the storyboard before the in-app theme is known.
        overrideUserInterfaceStyle = window.windowScene?.traitCollection.userInterfaceStyle ?? .unspecified
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        mark.center = middle
        orbit.position = middle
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

    private func reveal() {
        let savePower = UserDefaults.standard.object(forKey: "cardReduceOnLowPower") as? Bool ?? true
        let reduce = UIAccessibility.isReduceMotionEnabled || UIAccessibility.isVoiceOverRunning
            || (savePower && ProcessInfo.processInfo.isLowPowerModeEnabled)
        let duration = reduce ? 0.15 : 0.76
        if !reduce { traceOrbit(duration: duration) }
        UIView.animateKeyframes(withDuration: duration, delay: 0, options: [.allowUserInteraction], animations: {
            if !reduce {
                UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.44) {
                    self.backgroundColor = self.destinationColor
                    self.mark.transform = CGAffineTransform(scaleX: 1.025, y: 1.025)
                }
            }
            UIView.addKeyframe(withRelativeStartTime: reduce ? 0 : 0.44, relativeDuration: reduce ? 1 : 0.56) {
                if !reduce { self.mark.transform = CGAffineTransform(scaleX: 1.10, y: 1.10) }
                self.alpha = 0
            }
        }, completion: { [weak self] _ in self?.finished?() })
    }

    // Follow both edges of the loop back to the renewal star. The compositor
    // interpolates these short paths without a timer or per-frame layout.
    private func traceOrbit(duration: TimeInterval) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let colors: [UInt32] = dark ? [0x92B8FF, 0xBD9AFF, 0xFFD37B] : [0x455AD6, 0x7343CE, 0xC47307]
        let palette = colors.map { rgb in
            UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1).cgColor
        }
        let tilt: CGFloat = -0.68
        let dx = cos(tilt), dy = sin(tilt)
        let start = orbit.convertTime(CACurrentMediaTime(), from: nil)
        for index in 0..<72 {
            let side: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            let spread = CGFloat((index * 31) % 73) / 73
            let trail = CGFloat((index * 13) % 73) / 73
            let radius = 0.45 + 0.80 * spread
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            dot.cornerRadius = radius
            dot.backgroundColor = palette[index.isMultiple(of: 5) ? 2 : (index / 2) % 2]
            dot.opacity = 0
            orbit.addSublayer(dot)

            let path = CAKeyframeAnimation(keyPath: "position")
            path.values = (0...12).map { step -> NSValue in
                let t = CGFloat(step) / 12
                let angle = side * (0.9 + trail * 2.6) * (1 - t)
                let offset = (8 + spread * 19) * (1 - t)
                let x = (68 + offset) * cos(angle)
                let y = (45 + offset) * sin(angle)
                return NSValue(cgPoint: CGPoint(x: dx * x - dy * y, y: dy * x + dx * y))
            }
            path.calculationMode = .cubic
            let shine = CAKeyframeAnimation(keyPath: "opacity")
            shine.values = [0, 0.75, 0.92, 0]
            shine.keyTimes = [0, 0.18, 0.68, 1]
            let flight = CAAnimationGroup()
            flight.duration = duration * (0.66 + 0.12 * Double(spread))
            flight.beginTime = start + duration * 0.10 * Double(trail)
            path.duration = flight.duration
            shine.duration = flight.duration
            flight.animations = [path, shine]
            flight.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.add(flight, forKey: "flight")
        }
    }
}
