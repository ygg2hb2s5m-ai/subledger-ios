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
            // An interrupted opt-out can leave an old digest behind on disk.
            Self.erase()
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

import SwiftUI

/// This on-device preview uses the extension's own view without writing to the group.
struct OrbitWidgetPreview: View {
    @ObservedObject var store: LedgerStore
    @EnvironmentObject private var rates: LedgerRateBook
    @Environment(\.overviewCurrency) private var currency
    @Environment(\.presentationMode) private var presentation
    @State private var page: OrbitWidgetPage?
    @State private var prepared = false

    var body: some View {
        LedgerSheetNavigation {
            ScrollView {
                if prepared {
                    VStack(alignment: .leading, spacing: 16) {
                        tile(.systemSmall, height: 164).frame(width: 164)
                        tile(.systemMedium, height: 164)
                        tile(.systemLarge, height: 336)
                    }
                    .frame(maxWidth: 360)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    #if DEBUG
                    .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--widgets-smoke")) {
                        if page != nil { LedgerSimulatorSmoke.mark("widgets") }
                    }
                    #endif
                } else {
                    ProgressView().padding(30)
                }
            }
            .background(LedgerPalette.canvas.ignoresSafeArea())
            .navigationTitle(featureText("Widget preview", "小组件预览")).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { presentation.wrappedValue.dismiss() } }
            }
        }
        .onAppear {
            let ledger = store.readableSnapshot
            let date = Date()
            let table = rates.rates
            let target = currency
            let language = LedgerLocalization.current
            DispatchQueue.global(qos: .userInitiated).async {
                let digest = ledger.flatMap { OrbitDigest.project($0, now: date, rates: table, currency: target,
                                                                  calendar: language.calendar, locale: language.locale) }
                DispatchQueue.main.async {
                    page = digest.flatMap { OrbitWidgetPage(digest: $0, at: date) }
                    prepared = true
                }
            }
        }
    }

    private func tile(_ family: WidgetFamily, height: CGFloat) -> some View {
        let face = OrbitWidgetFace(family: family, entry: page)
        return face.padding(15).frame(height: height).background(face.background)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
