import Combine
import QuartzCore
import SwiftUI
import UIKit

enum LedgerPlatform {
    static let dayChanged = UIApplication.significantTimeChangeNotification
    static var notificationsSettings: URL? {
        if #available(iOS 16.0, *) { return URL(string: UIApplication.openNotificationSettingsURLString) }
        return URL(string: UIApplication.openSettingsURLString)
    }

    static var dateChanges: AnyPublisher<Notification, Never> {
        return NotificationCenter.default.publisher(for: dayChanged).eraseToAnyPublisher()
    }

    static func selectionFeedback() {
        DispatchQueue.main.async {
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    static func announce(_ message: String) {
        DispatchQueue.main.async {
            guard UIAccessibility.isVoiceOverRunning else { return }
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    static func moveAccessibilityFocus() {
        DispatchQueue.main.async {
            guard UIAccessibility.isVoiceOverRunning else { return }
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }
}

typealias LedgerDisplayHost = UIView
private typealias LedgerDisplayWindow = UIWindow

// Read the system budget only at attachment and when a setting changes.
// There is no recurring timer or per-frame hardware query.
struct LedgerMotionBudget: Equatable {
    let lowPower: Bool
    let hot: Bool

    static var current: Self {
        let process = ProcessInfo.processInfo
        let temperature = process.thermalState
        return Self(lowPower: process.isLowPowerModeEnabled,
                    hot: temperature == .serious || temperature == .critical)
    }

    static var changes: AnyPublisher<LedgerMotionBudget, Never> {
        let center = NotificationCenter.default
        return center.publisher(for: .NSProcessInfoPowerStateDidChange)
            .merge(with: center.publisher(for: ProcessInfo.thermalStateDidChangeNotification))
            .receive(on: DispatchQueue.main)
            .map { _ in Self.current }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    func peak(for maximum: Int) -> Int {
        min(maximum > 0 ? maximum : 60, hot ? 30 : (lowPower ? 60 : 120))
    }
}

@MainActor
final class LedgerDisplayClock {
    private weak var host: LedgerDisplayHost?
    private weak var window: LedgerDisplayWindow?
    private var cancelDriver: (() -> Void)?
    private var onFrame: ((TimeInterval) -> Void)?

    func start(for host: LedgerDisplayHost, onFrame: @escaping (TimeInterval) -> Void) {
        guard let window = host.window else { stop(); return }
        if self.host === host, self.window === window, cancelDriver != nil {
            self.onFrame = onFrame
            return
        }
        stop()
        self.host = host
        self.window = window
        self.onFrame = onFrame

        let screen = window.windowScene?.screen ?? window.screen
        let target = makeTarget()
        let selector = #selector(LedgerDisplayTarget.advance(_:))
        let link = screen.displayLink(withTarget: target, selector: selector)
            ?? CADisplayLink(target: target, selector: selector)
        target.attach(link, to: window, maximum: screen.maximumFramesPerSecond)
        link.add(to: .main, forMode: .common)
        cancelDriver = { link.invalidate() }
    }

    func stop() {
        cancelDriver?()
        cancelDriver = nil
        onFrame = nil
        host = nil
        window = nil
    }

    deinit { cancelDriver?() }

    private func makeTarget() -> LedgerDisplayTarget {
        LedgerDisplayTarget { [weak self] timestamp in self?.onFrame?(timestamp) }
    }
}

@MainActor
private final class LedgerDisplayTarget: NSObject {
    private let onFrame: (TimeInterval) -> Void
    private var budgetObserver: AnyCancellable?

    init(onFrame: @escaping (TimeInterval) -> Void) { self.onFrame = onFrame }

    func attach(_ link: CADisplayLink, to window: UIWindow, maximum: Int) {
        configure(link, peak: LedgerMotionBudget.current.peak(for: maximum))
        budgetObserver = LedgerMotionBudget.changes.sink { [weak self, weak link] budget in
            guard let link = link else { return }
            self?.configure(link, peak: budget.peak(for: maximum))
        }
        if let scene = window.windowScene {
            driver = link
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(pause), name: UIScene.willDeactivateNotification, object: scene)
            center.addObserver(self, selector: #selector(resume), name: UIScene.didActivateNotification, object: scene)
            link.isPaused = scene.activationState != .foregroundActive
        }
    }

    private weak var driver: CADisplayLink?
    @objc private func pause() { driver?.isPaused = true }
    @objc private func resume() { driver?.isPaused = false }

    private func configure(_ link: CADisplayLink, peak: Int) {
        if #available(iOS 15, *) {
            let maximum = Float(peak)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
        } else {
            link.preferredFramesPerSecond = peak
        }
    }

    @objc func advance(_ link: CADisplayLink) {
        onFrame(link.targetTimestamp)
    }
}

struct LedgerSheetNavigation<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        NavigationView { content }
            .navigationViewStyle(StackNavigationViewStyle())
            // Keep a solid floor underneath the entire sheet, including the
            // safe areas and translucent system navigation chrome.
            .background(LedgerPalette.canvas.ignoresSafeArea())
    }
}

// A SwiftUI overlay on the root would sit behind presented sheets. Install
// the cover directly in this scene's window before UIKit takes its snapshot.
struct LedgerPrivacyShield: UIViewControllerRepresentable {
    static let preferenceKey = "hideLedgerInAppSwitcher"

    let access: LedgerAccess

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.access = access
        return controller
    }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.access = access }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.detach()
    }

    final class Controller: UIViewController {
        weak var access: LedgerAccess?
        private weak var host: UIWindow?
        private var cover: UIView?
        private let events = [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification,
                              UIScene.didActivateNotification, UIScene.didDisconnectNotification]

        override func loadView() {
            let probe = UIView()
            probe.isUserInteractionEnabled = false
            probe.accessibilityElementsHidden = true
            view = probe
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            // Remember the last host while a full-screen presentation temporarily
            // takes the underlying view out of the window hierarchy.
            guard let window = view.window, window !== host, let scene = window.windowScene else { return }
            detach()
            host = window
            for name in events {
                NotificationCenter.default.addObserver(self, selector: #selector(sceneChanged(_:)), name: name, object: scene)
            }
            if scene.activationState == .background { conceal() }
        }

        @objc private func sceneChanged(_ notification: Notification) {
            switch notification.name {
            case UIScene.willDeactivateNotification:
                conceal()
            case UIScene.didEnterBackgroundNotification:
                conceal()
                access?.background()
            case UIScene.didActivateNotification:
                // Evaluate the lock before exposing any already-presented editor.
                // A root SwiftUI overlay alone cannot cover a modal.
                access?.activate(in: host?.windowScene)
                reveal()
            default: reveal()
            }
        }

        private func conceal() {
            // Read the current setting even if SwiftUI has not rendered the
            // last switch change yet. Re-front the same cover on background.
            guard let window = host, UserDefaults.standard.bool(forKey: LedgerPrivacyShield.preferenceKey) || UserDefaults.standard.bool(forKey: LedgerAccess.enabledKey) else {
                reveal()
                return
            }
            let surface = cover ?? makeCover(in: window.bounds)
            cover = surface
            surface.frame = window.bounds
            window.addSubview(surface)
        }

        private func makeCover(in bounds: CGRect) -> UIView {
            let surface = UIView(frame: bounds)
            surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            surface.isUserInteractionEnabled = false
            surface.accessibilityElementsHidden = true
            surface.isOpaque = true
            surface.backgroundColor = UIColor(named: "LaunchCanvas") ?? .systemBackground
            let mark = UIImageView(image: UIImage(named: "LaunchMark"))
            mark.contentMode = .scaleAspectFit
            mark.bounds.size = CGSize(width: 160, height: 160)
            mark.center = CGPoint(x: bounds.midX, y: bounds.midY)
            mark.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
            surface.addSubview(mark)
            return surface
        }

        private func reveal() {
            cover?.removeFromSuperview()
            cover = nil
        }

        func detach() {
            for name in events { NotificationCenter.default.removeObserver(self, name: name, object: nil) }
            reveal()
            host = nil
        }
    }
}

struct LedgerCapsulePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let label = configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
            .opacity(isEnabled ? (pressed ? 0.83 : 1) : 0.48)
        let release: Animation? = reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.90)
        if #available(iOS 15, *) {
            label.animation(release, value: pressed)
        } else {
            label.animation(release)
        }
    }
}

private struct LedgerCapsuleSurface: ViewModifier {
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.background(Capsule().fill(LedgerPalette.panel))
                .overlay(Capsule().strokeBorder(LedgerPalette.divider).allowsHitTesting(false))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                content.glassEffect(.regular.interactive(interactive && !reduceMotion))
            } else {
                materialSurface(content)
            }
            #else
            materialSurface(content)
            #endif
        }
    }

    private func materialSurface(_ content: Content) -> some View {
        content
            .background(material.allowsHitTesting(false).accessibilityHidden(true))
            .overlay(Capsule().strokeBorder(LedgerPalette.divider.opacity(0.55)).allowsHitTesting(false))
    }

    @ViewBuilder private var material: some View {
        if #available(iOS 15, *) {
            Capsule().fill(.regularMaterial)
        } else {
            LedgerCompatibilityBlur().clipShape(Capsule())
        }
    }
}

private struct LedgerCompatibilityBlur: UIViewRepresentable {
    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {}
}

struct LedgerCapsuleSearchEntry: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        if #available(iOS 15, *) {
            LedgerFocusedSearchEntry(text: $text, placeholder: placeholder)
        } else {
            LedgerCompatibleSearchEntry(text: $text, placeholder: placeholder)
        }
    }
}

@available(iOS 15, *)
private struct LedgerFocusedSearchEntry: View {
    @Binding var text: String
    let placeholder: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(PlainTextFieldStyle())
            .disableAutocorrection(true)
            .focused($focused)
            .accessibilityLabel(Text(verbatim: placeholder))
            .task {
                if !reduceMotion { try? await Task.sleep(nanoseconds: 320_000_000) }
                if !Task.isCancelled { focused = true }
            }
    }
}

private struct LedgerCompatibleSearchEntry: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextField {
        let field = SearchField()
        field.focusDelay = reduceMotion ? 0 : 0.32
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocorrectionType = .no
        field.returnKeyType = .search
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.updateText), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.text = $text
        field.placeholder = placeholder
        field.accessibilityLabel = placeholder
        if field.text != text { field.text = text }
    }

    final class Coordinator: NSObject {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        @objc func updateText(_ field: UITextField) { text.wrappedValue = field.text ?? "" }
    }

    private final class SearchField: UITextField {
        private var requestedFocus = false
        var focusDelay: TimeInterval = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !requestedFocus else { return }
            requestedFocus = true
            DispatchQueue.main.asyncAfter(deadline: .now() + focusDelay) { [weak self] in
                if let self = self, self.window != nil { self.becomeFirstResponder() }
            }
        }
    }
}

extension View {
    func ledgerCapsuleSurface(interactive: Bool = false) -> some View {
        modifier(LedgerCapsuleSurface(interactive: interactive))
    }

    @ViewBuilder
    func ledgerProtectedEditor(_ protects: Bool, onClose: @escaping () -> Void) -> some View {
        background(
            EditorSwipeGuard(protected: protects)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }

    @ViewBuilder
    func ledgerInlineTitle() -> some View {
        navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    func ledgerGroupedList() -> some View {
        listStyle(InsetGroupedListStyle())
    }

    @ViewBuilder
    func ledgerDecimalInput() -> some View {
        keyboardType(.decimalPad)
    }

    @ViewBuilder
    func ledgerURLInput() -> some View {
        keyboardType(.URL)
    }

    @ViewBuilder
    func ledgerNoCapitalization() -> some View {
        autocapitalization(.none)
    }
}

#if DEBUG
enum LedgerSimulatorSmoke {
    static let arguments = ProcessInfo.processInfo.arguments
    static var verifiesLifecycle: Bool {
        arguments.contains("--verify-smoke") && arguments.contains("--lifecycle-smoke")
    }
    static var verifiesAppearance: Bool {
        arguments.contains("--verify-smoke") && arguments.contains("--appearance-smoke")
    }
    static var verifiesStatement: Bool {
        arguments.contains("--verify-smoke") && arguments.contains("--statement-smoke")
    }
    static var verifiesEditor: Bool {
        arguments.contains("--verify-smoke") && arguments.contains("--editor-smoke")
    }
    static var verifiesCalendarPayment: Bool {
        arguments.contains("--verify-smoke") && arguments.contains("--calendar-payment-smoke")
    }
    static var verifiesDeletion: Bool {
        #if targetEnvironment(simulator)
        return arguments.contains("--verify-smoke") && arguments.contains("--delete-effect-smoke")
            && ProcessInfo.processInfo.environment["SUBLEDGER_SMOKE_DELETION"] == "1"
        #else
        return false
        #endif
    }

    static var storage: LedgerStorage {
        if arguments.contains("--verify-smoke"),
           let path = ProcessInfo.processInfo.environment["SUBLEDGER_SMOKE_LEDGER"],
           path.first == "/" {
            return LedgerStorage(fileURL: URL(fileURLWithPath: path))
        }
        return LedgerStorage()
    }

    static var markerURL: URL? {
        guard arguments.contains("--verify-smoke") else { return nil }
        if let path = ProcessInfo.processInfo.environment["SUBLEDGER_SMOKE_MARKER"], path.first == "/" {
            return URL(fileURLWithPath: path)
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SubLedger-smoke.json")
    }

    static func mark(_ route: String, presentation: String? = nil, subscriptionID: UUID? = nil,
                     date: String? = nil, orbitTurn: Double? = nil) {
        guard let fileURL = markerURL else { return }
        FileHandle.standardError.write(Data("SubLedger smoke presenting \(route)\n".utf8))
        let localization = LedgerLocalization.current
        var value = [
            "route": route,
            "pid": String(ProcessInfo.processInfo.processIdentifier),
            "language": localization.language.rawValue,
            "direction": localization.language.isRightToLeft ? "rtl" : "ltr",
            "financeTitle": LedgerLocalization.text("财务概览", language: localization.language)
        ]
        value["presentation"] = presentation
        value["subscriptionID"] = subscriptionID?.uuidString
        value["date"] = date
        if let turn = orbitTurn { value["orbitTurn"] = String(turn) }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("SubLedger smoke marker failed: %@", error.localizedDescription)
        }
    }
}

extension View {
    @ViewBuilder
    func ledgerSmokeVisibility(_ enabled: Bool, perform action: @escaping () -> Void) -> some View {
        if enabled {
            background(
                LedgerSmokeVisibilityProbe(action: action)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            )
        } else {
            self
        }
    }
}

private struct LedgerSmokeVisibilityProbe: UIViewControllerRepresentable {
    let action: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.action = action
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.action = action
    }

    final class Controller: UIViewController {
        var action: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard view.window != nil else { return }
            action?()
        }
    }
}
#endif
