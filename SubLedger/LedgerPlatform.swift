import Combine
import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
import CoreVideo
#else
import UIKit
#endif

enum LedgerPlatform {
    #if os(macOS)
    static let dayChanged = Notification.Name.NSCalendarDayChanged
    static let notificationsSettings: URL? = nil
    #else
    static let dayChanged = UIApplication.significantTimeChangeNotification
    static let notificationsSettings = URL(string: UIApplication.openSettingsURLString)
    #endif

    static var dateChanges: AnyPublisher<Notification, Never> {
        #if os(macOS)
        return NotificationCenter.default.publisher(for: dayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: RunLoop.main)
            .eraseToAnyPublisher()
        #else
        return NotificationCenter.default.publisher(for: dayChanged).eraseToAnyPublisher()
        #endif
    }

    static func selectionFeedback() {
        DispatchQueue.main.async {
            #if os(macOS)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            #else
            UISelectionFeedbackGenerator().selectionChanged()
            #endif
        }
    }

    static func announce(_ message: String) {
        DispatchQueue.main.async {
            #if os(macOS)
            guard NSWorkspace.shared.isVoiceOverEnabled else { return }
            NSAccessibility.post(
                element: NSApplication.shared,
                notification: .announcementRequested,
                userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
            )
            #else
            guard UIAccessibility.isVoiceOverRunning else { return }
            UIAccessibility.post(notification: .announcement, argument: message)
            #endif
        }
    }

    static func moveAccessibilityFocus() {
        DispatchQueue.main.async {
            #if os(macOS)
            guard NSWorkspace.shared.isVoiceOverEnabled, let window = NSApp.keyWindow else { return }
            NSAccessibility.post(element: window, notification: .layoutChanged)
            #else
            guard UIAccessibility.isVoiceOverRunning else { return }
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            #endif
        }
    }
}

#if os(macOS)
typealias LedgerDisplayHost = NSView
private typealias LedgerDisplayWindow = NSWindow
#else
typealias LedgerDisplayHost = UIView
private typealias LedgerDisplayWindow = UIWindow
#endif

@MainActor
final class LedgerDisplayClock {
    private weak var host: LedgerDisplayHost?
    private weak var window: LedgerDisplayWindow?
    private var cancelDriver: (() -> Void)?
    private var onFrame: ((TimeInterval) -> Void)?
    #if os(macOS)
    private var screenChanges: AnyCancellable?
    #endif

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

        #if os(macOS)
        if #available(macOS 14, *) {
            let target = makeTarget()
            let link = host.displayLink(target: target, selector: #selector(LedgerDisplayTarget.advance(_:)))
            configure(link, peak: 120)
        } else {
            startLegacyLink(for: window)
            screenChanges = NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification, object: window)
                .sink { [weak self, weak window] _ in
                    if let window = window { self?.startLegacyLink(for: window) }
                }
        }
        #else
        let screen = window.windowScene?.screen ?? window.screen
        let target = makeTarget()
        let selector = #selector(LedgerDisplayTarget.advance(_:))
        let link = screen.displayLink(withTarget: target, selector: selector)
            ?? CADisplayLink(target: target, selector: selector)
        let maximum = screen.maximumFramesPerSecond
        configure(link, peak: maximum > 0 ? min(120, maximum) : 60)
        #endif
    }

    func stop() {
        #if os(macOS)
        screenChanges = nil
        #endif
        cancelDriver?()
        cancelDriver = nil
        onFrame = nil
        host = nil
        window = nil
    }

    deinit { cancelDriver?() }

    @available(macOS 14, *)
    private func makeTarget() -> LedgerDisplayTarget {
        LedgerDisplayTarget { [weak self] timestamp in self?.onFrame?(timestamp) }
    }

    @available(macOS 14, *)
    private func configure(_ link: CADisplayLink, peak: Int) {
        if #available(iOS 15, macOS 14, *) {
            let maximum = Float(peak)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
        } else {
            #if !os(macOS)
            link.preferredFramesPerSecond = peak
            #endif
        }
        link.add(to: .main, forMode: .common)
        cancelDriver = { link.invalidate() }
    }

    #if os(macOS)
    private func startLegacyLink(for window: NSWindow) {
        cancelDriver?()
        cancelDriver = nil
        let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = window.screen ?? NSScreen.main
        guard let number = screen?.deviceDescription[screenNumber] as? NSNumber else { return }
        var displayLink: CVDisplayLink?
        guard CVDisplayLinkCreateWithCGDisplay(number.uint32Value, &displayLink) == kCVReturnSuccess,
              let displayLink = displayLink else { return }

        // Coalesce callbacks when the main thread is busy instead of queuing one redraw per missed frame.
        let frames = DispatchSource.makeUserDataAddSource(queue: .main)
        frames.setEventHandler { [weak self] in self?.onFrame?(CACurrentMediaTime()) }
        frames.resume()
        guard CVDisplayLinkSetOutputHandler(displayLink, { _, _, _, _, _ in
            frames.add(data: 1)
            return kCVReturnSuccess
        }) == kCVReturnSuccess, CVDisplayLinkStart(displayLink) == kCVReturnSuccess else {
            frames.cancel()
            return
        }
        cancelDriver = {
            CVDisplayLinkStop(displayLink)
            frames.cancel()
        }
    }
    #endif
}

@available(macOS 14, *)
@MainActor
private final class LedgerDisplayTarget: NSObject {
    let onFrame: (TimeInterval) -> Void

    init(onFrame: @escaping (TimeInterval) -> Void) { self.onFrame = onFrame }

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
        #if os(macOS)
        NavigationStack { content }
            .frame(minWidth: 500, minHeight: 500)
        #else
        NavigationView { content }
            .navigationViewStyle(StackNavigationViewStyle())
        #endif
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
        if #available(iOS 15, macOS 12, *) {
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
            if #available(iOS 26, macOS 26, *) {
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
        if #available(iOS 15, macOS 12, *) {
            Capsule().fill(.regularMaterial)
        } else {
            #if os(macOS)
            Capsule().fill(LedgerPalette.panel)
            #else
            LedgerCompatibilityBlur().clipShape(Capsule())
            #endif
        }
    }
}

#if !os(macOS)
private struct LedgerCompatibilityBlur: UIViewRepresentable {
    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {}
}
#endif

struct LedgerCapsuleSearchEntry: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        #if os(macOS)
        LedgerFocusedSearchEntry(text: $text, placeholder: placeholder)
        #else
        if #available(iOS 15, *) {
            LedgerFocusedSearchEntry(text: $text, placeholder: placeholder)
        } else {
            LedgerCompatibleSearchEntry(text: $text, placeholder: placeholder)
        }
        #endif
    }
}

@available(iOS 15, macOS 12, *)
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

#if !os(macOS)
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
#endif

extension View {
    func ledgerCapsuleSurface(interactive: Bool = false) -> some View {
        modifier(LedgerCapsuleSurface(interactive: interactive))
    }

    @ViewBuilder
    func ledgerProtectedEditor(_ protects: Bool, onClose: @escaping () -> Void) -> some View {
        #if os(macOS)
        interactiveDismissDisabled(protects)
            .onExitCommand(perform: onClose)
        #else
        background(
            EditorSwipeGuard(protected: protects)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
        #endif
    }

    @ViewBuilder
    func ledgerInlineTitle() -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    func ledgerGroupedList() -> some View {
        #if os(macOS)
        listStyle(InsetListStyle())
        #else
        listStyle(InsetGroupedListStyle())
        #endif
    }

    @ViewBuilder
    func ledgerDecimalInput() -> some View {
        #if os(macOS)
        self
        #else
        keyboardType(.decimalPad)
        #endif
    }

    @ViewBuilder
    func ledgerURLInput() -> some View {
        #if os(macOS)
        self
        #else
        keyboardType(.URL)
        #endif
    }

    @ViewBuilder
    func ledgerNoCapitalization() -> some View {
        #if os(macOS)
        self
        #else
        autocapitalization(.none)
        #endif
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

    static func mark(_ route: String, presentation: String? = nil, subscriptionID: UUID? = nil, date: String? = nil) {
        guard arguments.contains("--verify-smoke") else { return }
        FileHandle.standardError.write(Data("SubLedger smoke presenting \(route)\n".utf8))
        let fileURL: URL
        if let path = ProcessInfo.processInfo.environment["SUBLEDGER_SMOKE_MARKER"], path.first == "/" {
            fileURL = URL(fileURLWithPath: path)
        } else if let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            fileURL = cache.appendingPathComponent("SubLedger-smoke.json")
        } else {
            return
        }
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
            #if os(macOS)
            onAppear(perform: action)
            #else
            background(
                LedgerSmokeVisibilityProbe(action: action)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            )
            #endif
        } else {
            self
        }
    }
}

#if !os(macOS)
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
#endif
