import Combine
import SwiftUI
#if os(macOS)
import AppKit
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

extension View {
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

    static func mark(_ route: String, presentation: String? = nil, subscriptionID: UUID? = nil) {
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
