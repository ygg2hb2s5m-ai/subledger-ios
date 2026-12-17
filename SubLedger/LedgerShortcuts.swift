import SwiftUI
import Intents
import IntentsUI
#if canImport(AppIntents)
import AppIntents
#endif

/// The main app and its App Intents live in the same target. Keep cold-launch
/// requests until the active scene is unlocked, without storing any parameters.
@MainActor final class LedgerInbox: ObservableObject {
    static let shared = LedgerInbox()
    @Published private(set) var commands = [LedgerCommand]()

    func enqueue(_ value: LedgerCommand) {
        guard commands.count < 8 else { return }
        commands.append(value)
    }

    func take() -> LedgerCommand? {
        commands.isEmpty ? nil : commands.removeFirst()
    }
}

#if canImport(AppIntents)
@available(iOS 16.0, *)
private enum ShortcutReply {
    static func read(_ kind: LedgerCommand.Kind) -> String {
        let defaults = UserDefaults.standard
        let blocked = featureText("Open Orbidue and unlock your ledger.", "请打开星回并解锁账本。")
        // Do not initialize the store here. In particular, a read shortcut
        // must never schedule alerts, update widgets or initiate cloud sync.
        guard !defaults.bool(forKey: "ledgerLocalAuthentication") else { return blocked }
        let currency = LedgerExchangeRates.selectedCurrency(
            override: defaults.string(forKey: "overviewCurrencyOverride") ?? "",
            preference: defaults.string(forKey: LedgerLocalization.preferenceKey) ?? "",
            systemLocale: .current)
        guard let ledger = try? LedgerStorage().load(),
              let summary = LedgerCommand(kind).answer(in: ledger, rates: LedgerRateBook().rates, currency: currency)
        else { return featureText("Open Orbidue to check your ledger.", "请打开星回查看账本。") }
        return defaults.bool(forKey: "ledgerLocalAuthentication") ? blocked : summary
    }
}

@available(iOS 16.0, *)
struct UpcomingChargesIntent: AppIntent {
    static var title: LocalizedStringResource = "Upcoming charges"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let answer = ShortcutReply.read(.upcoming)
        return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
    }
}

@available(iOS 16.0, *)
struct MonthlySpendingIntent: AppIntent {
    static var title: LocalizedStringResource = "Monthly spending"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let answer = ShortcutReply.read(.month)
        return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
    }
}

@available(iOS 16.0, *)
struct AddSubscriptionIntent: AppIntent {
    static var title: LocalizedStringResource = "Add a subscription"
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Service name") var service: String
    @Parameter(title: "Amount") var amount: Double?

    @MainActor func perform() async throws -> some IntentResult {
        LedgerInbox.shared.enqueue(LedgerCommand(.add, service: service, amount: amount))
        return .result()
    }
}

@available(iOS 16.0, *)
struct LogPaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a payment"
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Service name") var service: String
    @Parameter(title: "Amount") var amount: Double?

    @MainActor func perform() async throws -> some IntentResult {
        LedgerInbox.shared.enqueue(LedgerCommand(.payment, service: service, amount: amount))
        return .result()
    }
}

@available(iOS 16.0, *)
struct OrbidueShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: UpcomingChargesIntent(),
                    phrases: ["Upcoming charges in \(.applicationName)"],
                    shortTitle: "Upcoming charges", systemImageName: "calendar")
        AppShortcut(intent: MonthlySpendingIntent(),
                    phrases: ["Monthly spending in \(.applicationName)"],
                    shortTitle: "Monthly spending", systemImageName: "chart.bar")
        AppShortcut(intent: AddSubscriptionIntent(),
                    phrases: ["Add a subscription in \(.applicationName)"],
                    shortTitle: "Add a subscription", systemImageName: "plus.circle")
        AppShortcut(intent: LogPaymentIntent(),
                    phrases: ["Log a payment in \(.applicationName)"],
                    shortTitle: "Log a payment", systemImageName: "checkmark.circle")
    }
}
#endif

struct LedgerShortcutGuide: View {
    @Environment(\.presentationMode) private var presentation
    @State private var registering: LedgerCommand.Kind?

    var body: some View {
        LedgerSheetNavigation {
            List {
                Section(footer: Text(featureText("Review and save additions and payments in the app. App lock prevents spoken balances.",
                                              "添加和记账需在应用内确认保存。启用应用锁后，Siri 不会播报账本金额。"))) {
                    ForEach(LedgerCommand.Kind.allCases) { kind in
                        if #available(iOS 16.0, *) {
                            description(kind)
                        } else {
                            Button { registering = kind } label: {
                                HStack {
                                    description(kind)
                                    Spacer()
                                    Image(systemName: "plus.circle")
                                }
                            }
                        }
                    }
                }
                if #available(iOS 16.0, *) {
                    Section {
                        Text(featureText("Find Orbidue in Shortcuts. Use Siri in your system language, or assign your own phrases.",
                                         "在「快捷指令」中查找星回。可用系统语言呼叫 Siri，也可以设置自己的短语。"))
                    }
                } else {
                    Text(featureText("Tap an action to add it to Siri. It opens the matching screen on this iPhone.",
                                     "轻点操作即可添加到 Siri，运行时会打开星回的对应页面。"))
                }
            }
            .listStyle(InsetGroupedListStyle())
            .navigationTitle(featureText("Siri & Shortcuts", "Siri 与快捷指令")).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { presentation.wrappedValue.dismiss() } }
            }
            .sheet(item: $registering) { kind in
                LegacyVoiceShortcut(kind: kind) { registering = nil }
            }
            #if DEBUG
            .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--shortcuts-smoke")) {
                LedgerSimulatorSmoke.mark("shortcuts")
            }
            #endif
        }
    }

    private func description(_ kind: LedgerCommand.Kind) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 6) {
                Text(kind.title).font(.headline).foregroundColor(LedgerPalette.ink)
                if #available(iOS 16.0, *) {
                    Text(phrase(kind)).font(.subheadline).foregroundColor(LedgerPalette.muted)
                }
            }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 7)
        } icon: { Image(systemName: kind.icon).foregroundColor(LedgerPalette.accent) }
            .accessibilityElement(children: .combine)
    }

    private func phrase(_ kind: LedgerCommand.Kind) -> String {
        let key: String
        switch kind {
        case .add: key = "Add a subscription in ${applicationName}"
        case .payment: key = "Log a payment in ${applicationName}"
        case .month: key = "Monthly spending in ${applicationName}"
        case .upcoming: key = "Upcoming charges in ${applicationName}"
        }
        let lang = LedgerLocalization.current.language.rawValue
        let bundle = Bundle.main.path(forResource: lang, ofType: "lproj").flatMap { Bundle(path: $0) } ?? Bundle.main
        let title = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Orbidue"
        return bundle.localizedString(forKey: key, value: key, table: "AppShortcuts")
            .replacingOccurrences(of: "${applicationName}", with: title)
    }
}

/// Legacy shortcuts donate only a route. No payment amount, name or account
/// identifier is included in the NSUserActivity or its suggested phrase.
private struct LegacyVoiceShortcut: UIViewControllerRepresentable {
    let kind: LedgerCommand.Kind
    let dismiss: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }
    func makeUIViewController(context: Context) -> INUIAddVoiceShortcutViewController {
        let activity = NSUserActivity(activityType: kind.activity)
        activity.title = kind.title
        activity.suggestedInvocationPhrase = kind.title
        activity.isEligibleForPrediction = true
        activity.isEligibleForHandoff = false
        activity.isEligibleForSearch = false
        let controller = INUIAddVoiceShortcutViewController(shortcut: INShortcut(userActivity: activity))
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: INUIAddVoiceShortcutViewController, context: Context) {}
    final class Coordinator: NSObject, INUIAddVoiceShortcutViewControllerDelegate {
        let dismiss: () -> Void
        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }
        func addVoiceShortcutViewController(_ controller: INUIAddVoiceShortcutViewController,
                                             didFinishWith voiceShortcut: INVoiceShortcut?, error: Error?) { dismiss() }
        func addVoiceShortcutViewControllerDidCancel(_ controller: INUIAddVoiceShortcutViewController) { dismiss() }
    }
}
