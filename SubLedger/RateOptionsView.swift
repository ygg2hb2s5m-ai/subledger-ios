import SwiftUI

/// Per-device defaults do not enter the ledger. A confirmed settlement
/// travels with the original payment through backups and synchronization.
@MainActor struct RateOptionsView: View {
    @ObservedObject var store: LedgerStore
    @EnvironmentObject private var book: LedgerRateBook
    @Environment(\.overviewCurrency) private var currency
    @State private var preview: Preview?
    @State private var message: String?

    private struct Preview: Identifiable {
        let id = UUID()
        let rows: [LedgerPayment]
        let changes: [UUID: LedgerPayment.Settlement]
        let currency: String
        let newer: Int
    }

    var body: some View {
        Form {
            RatePreferences(book: book, currency: currency)
            Section(header: Text(featureText("Older transactions", "历史交易")),
                    footer: Text(featureText("Review estimates before applying. Existing settlements and the original amounts never change. A saved conversion applies only to its target currency.", "先预览再确认。不会更改原始金额或已有结算。锁定结果只用于对应的汇总币种。"))) {
                Button { prepare() } label: {
                    Label(featureText("Review unconverted payments", "检查未锁定的交易"), systemImage: "lock.shield")
                }
                if let message = message {
                    Text(message).font(.footnote).foregroundColor(LedgerPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle("汇率与换算")
        .ledgerInlineTitle()
        .alert(item: $preview) { item in
            let count = featureText("Payments and refunds", "付款及退款") + " · \(item.changes.count) · \(item.currency)"
            let text = featureText("Dates without an earlier table use the current reference rate. Review the bank amount in each transaction if needed.", "找不到交易日或更早汇率的记录将使用当前参考汇率。可在每笔交易中改填银行实际金额。")
            let fallback = featureText("Using a later quote", "使用晚于交易日的汇率") + " · \(item.newer)"
            return Alert(title: Text(count), message: Text(text + "\n\n" + fallback),
                         primaryButton: .default(Text(featureText("Lock estimates", "锁定估算"))) { save(item) },
                         secondaryButton: .cancel(Text("取消")))
        }
    }

    private func prepare() {
        let rows = store.snapshot.payments
        let changes = book.history.changes(for: rows, target: currency, today: Date(), calendar: LedgerCalendar.current)
        let outstanding = rows.filter { row in
            row.settlement == nil && row.currencyCode != currency && row.amount > 0 && row.date <= Date()
        }
        guard !changes.isEmpty else {
            message = outstanding.isEmpty
                ? featureText("No eligible transactions for this currency.", "当前币种没有待锁定的交易。")
                : featureText("No rate is available. Enter the actual amount on each transaction.", "没有可用汇率，请进入交易填写实际结算金额。")
            return
        }
        let newer = outstanding.filter { row in
            guard let quote = changes[row.id]?.reference else { return false }
            return quote.day.isoString > row.dateText
        }.count
        preview = Preview(rows: rows, changes: changes, currency: currency, newer: newer)
    }

    private func save(_ item: Preview) {
        do {
            try store.saveSettlements(item.changes, expected: item.rows)
            message = featureText("Saved conversions", "已锁定结算") + " · \(item.changes.count) · \(item.currency)"
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Shared by Settings and the reference-rate sheet in Overview.
struct RatePreferences: View {
    @ObservedObject var book: LedgerRateBook
    let currency: String
    @AppStorage("overviewCurrencyOverride") private var overrideCode = ""
    @AppStorage(LedgerRatePolicy.automaticKey) private var automatic = false

    var body: some View {
        Section(header: Text("统计币种"), footer: Text(featureText("Choose a fixed currency or follow the app language and iPhone region. Plans use current quotes. Transactions use their saved settlement for that currency when available.", "可单独选择汇总币种，或跟随应用语言和 iPhone 地区。计划使用参考汇率，交易优先使用同币种的已锁定结算。"))) {
            NavigationLink(destination: SubscriptionCurrencyPicker(selection: $overrideCode)) {
                HStack {
                    Text(featureText("Overview currency", "概览币种"))
                    Spacer(minLength: 8)
                    Text(verbatim: overrideCode.isEmpty ? currency : overrideCode).font(.headline)
                }
            }
            if !overrideCode.isEmpty {
                Button(featureText("Follow language and region", "跟随语言与地区")) { overrideCode = "" }
            }
        }
        Section(header: Text(LedgerLocalization.format("参考汇率 · %@", book.rates.date)),
                footer: Text(featureText("Manual or optional daily updates fetch the full USD rate table from jsDelivr. No amounts, currencies you chose, or ledger details are sent. The provider sees your IP address.", "手动更新或开启每日更新时，从 jsDelivr 获取完整美元汇率表。不会发送金额、所选币种或账本资料，服务商会看到你的 IP 地址。"))) {
            Toggle(featureText("Update daily when active", "每日打开时自动更新"), isOn: $automatic)
                .onChange(of: automatic) { enabled in
                    if enabled { book.refreshIfNeeded() }
                }
            Button(action: book.refresh) {
                HStack {
                    Label("更新汇率", systemImage: "arrow.clockwise")
                    Spacer()
                    if book.updating { ProgressView() }
                }
            }
            .disabled(book.updating)
            if let result = book.result {
                Text(LedgerLocalization.text(result)).font(.footnote).foregroundColor(LedgerPalette.muted)
            }
        }
        Section(footer: Text(featureText("Keep up to 30 earlier rate tables locally. New transactions use the latest table available on or before the transaction day, or the current dated rate if no earlier table is saved.", "本机最多保留 30 份历史汇率。新交易优先使用交易日当天或此前最近的汇率。没有更早记录时，使用标有日期的当前参考汇率。"))) {
            if book.savedDates.isEmpty {
                Text(featureText("Earlier tables appear here after updates.", "更新汇率后，历史汇率将显示在这里。"))
                    .foregroundColor(LedgerPalette.muted)
            } else {
                DisclosureGroup(featureText("Saved quote dates", "已保存的汇率日期") + " · \(book.savedDates.count)") {
                    ForEach(book.savedDates, id: \.self) { date in Text(verbatim: date).font(.body.monospacedDigit()) }
                }
            }
        }
    }
}

extension LedgerStatement {
    func conversionCaption(includingComparison: Bool, localization: LedgerLocalization = .current) -> String {
        let locked = hasLockedPayments || (includingComparison && hasLockedComparison)
        let live = hasLivePayments || (includingComparison && hasLiveComparison)
        let format = LedgerLocalization.text("参考汇率 · %@", language: localization.language)
        let estimated = String(format: format, locale: localization.locale, rateDate)
        guard locked else { return estimated }
        let saved = featureText("Saved settlements", "已锁定结算")
        return live ? saved + " · " + estimated : saved
    }
}
