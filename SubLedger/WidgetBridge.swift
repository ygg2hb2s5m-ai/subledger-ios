import Foundation
import WidgetKit
import Combine

@MainActor final class WidgetBridge: ObservableObject {
    static let optIn = "shareOrbitDigest"
    static var available: Bool { OrbitDigest.url != nil }
    private let queue = DispatchQueue(label: "orbidue.widget.project", qos: .utility)
    private var revision = UUID()
    private var work: DispatchWorkItem?

    static func erase() {
        guard let file = OrbitDigest.url else { return }
        if FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.removeItem(at: file) }
            catch { try? Data().write(to: file, options: .atomic) }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "Orbidue.Renewals")
    }

    func update(_ ledger: LedgerSnapshot?, rates: LedgerExchangeRates, currency: String) {
        work?.cancel()
        let token = UUID()
        revision = token
        guard let ledger = ledger, UserDefaults.standard.bool(forKey: Self.optIn),
              !UserDefaults.standard.bool(forKey: LedgerAccess.enabledKey), let file = OrbitDigest.url else {
            if UserDefaults.standard.bool(forKey: Self.optIn) || ledger == nil { Self.erase() }
            return
        }
        let locale = LedgerLocalization.current
        let calendar = locale.calendar
        let task = DispatchWorkItem { [weak self] in
            let digest = OrbitDigest.project(ledger, now: Date(), rates: rates, currency: currency,
                                             calendar: calendar, locale: locale.locale)
            let bytes = digest.flatMap { try? JSONEncoder().encode($0) }
            DispatchQueue.main.async {
                guard let self = self, self.revision == token,
                      UserDefaults.standard.bool(forKey: Self.optIn),
                      !UserDefaults.standard.bool(forKey: LedgerAccess.enabledKey) else { return }
                guard let bytes = bytes else { Self.erase(); return }
                do {
                    try bytes.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    WidgetCenter.shared.reloadTimelines(ofKind: "Orbidue.Renewals")
                } catch { Self.erase() }
            }
        }
        work = task
        queue.asyncAfter(deadline: .now() + 0.45, execute: task)
    }
}
