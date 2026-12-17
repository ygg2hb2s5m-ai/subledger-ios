import SwiftUI

/// A small, non-persisted draft, shared by onboarding and the voice shortcut.
struct QuickCardView: View {
    let snapshot: LedgerSnapshot
    let cover: String?
    let save: (Subscription) throws -> Void
    @Environment(\.presentationMode) private var presentation
    @Environment(\.sizeCategory) private var typeSize
    @State private var name: String
    @State private var amount: String
    @State private var currency: String
    @State private var date = Date()
    @State private var cycle = BillingCycle.monthly
    @State private var issue: String?
    @State private var saving = false

    init(snapshot: LedgerSnapshot, cover: String?, request: LedgerCommand, currency: String,
         save: @escaping (Subscription) throws -> Void) {
        self.snapshot = snapshot
        self.cover = cover
        self.save = save
        _currency = State(initialValue: currency)
        _name = State(initialValue: request.name)
        _amount = State(initialValue: request.amount.map { LedgerAmountInput.format($0) } ?? "")
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var suggestions: [ServiceRecord] {
        let matches = ServiceCatalog.all.filter { record in
            if trimmed.isEmpty { return ["Apple Music", "Netflix", "Spotify", "iCloud+", "YouTube Premium"].contains(record.name) }
            return ([record.name, record.displayName] + record.aliases).contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
        return Array(matches.prefix(6))
    }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(header: Text("订阅名称")) {
                    TextField("订阅名称，例如 iCloud+", text: $name).disableAutocorrection(true)
                    if !suggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: true) {
                            HStack(spacing: 12) {
                                ForEach(suggestions) { service in
                                    Button { name = service.displayName } label: {
                                        Label(service.displayName, systemImage: service.symbol)
                                            .font(.subheadline.weight(.medium))
                                            .padding(.horizontal, 13).frame(minHeight: 44)
                                            .background(Capsule().fill(LedgerPalette.accent.opacity(0.09)))
                                    }.buttonStyle(BorderlessButtonStyle())
                                }
                            }
                            .padding(.trailing, 24)
                            .padding(.bottom, 4)
                        }
                    }
                    if !trimmed.isEmpty && snapshot.subscriptions.contains(where: {
                        $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                    }) {
                        Label("已有同名订阅", systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundColor(LedgerPalette.warning)
                    }
                }
                Section(header: Text("金额")) {
                    TextField(LedgerAmountInput.format(0), text: $amount)
                        .keyboardType(.decimalPad).font(.title2.monospacedDigit())
                        .accessibilityLabel(Text("金额"))
                    NavigationLink(destination: SubscriptionCurrencyPicker(selection: $currency)) {
                        HStack { Text("币种"); Spacer(); Text(currency) }
                    }
                    Picker("扣费周期", selection: $cycle) {
                        ForEach(BillingCycle.allCases) { value in Text(value.title).tag(value) }
                    }
                    if typeSize.isAccessibilityCategory {
                        DatePicker("扣费日期", selection: $date, displayedComponents: .date).datePickerStyle(WheelDatePickerStyle())
                    } else {
                        DatePicker("扣费日期", selection: $date, displayedComponents: .date)
                    }
                }
                if let issue = issue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundColor(LedgerPalette.warning)
                }
            }
            .navigationTitle(featureText("Quick add", "快速添加")).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { presentation.wrappedValue.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: confirm).disabled(trimmed.isEmpty || amount.isEmpty || saving)
                }
            }
            #if DEBUG
            .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--quick-smoke")) {
                LedgerSimulatorSmoke.mark("quick")
            }
            #endif
        }
    }

    private func confirm() {
        guard !saving else { return }
        guard let price = LedgerValidation.parseAmount(amount) else {
            issue = LedgerLocalization.text("请输入 0 至 999,999,999 之间的金额。")
            return
        }
        let match = ServiceCatalog.all.first { service in
            ([service.name, service.displayName] + service.aliases).contains { $0.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
        }
        var record = ServiceDraft(service: match, name: trimmed, price: price, currency: currency,
                                  firstCharge: date, cycle: cycle).subscription
        record.name = trimmed
        record.appearance = cover.map { CardAppearance(preset: $0) }
        saving = true
        do {
            try LedgerValidation.validate(record)
            try save(record)
            presentation.wrappedValue.dismiss()
        } catch {
            issue = error.localizedDescription
            saving = false
        }
    }
}

struct AnalysisDestinations: View {
    let onAnnual: () -> Void
    let onFuture: () -> Void
    @Environment(\.sizeCategory) private var size
    var body: some View {
        Group {
            if size.isAccessibilityCategory {
                VStack(spacing: 8) { year; future }
            } else {
                HStack(spacing: 10) { year; future }
            }
        }
    }
    private var year: some View {
        entry(featureText("Year in review", "年度回顾"), symbol: "sparkles", action: onAnnual)
    }
    private var future: some View {
        entry(featureText("Future spending", "未来消费模拟器"), symbol: "chart.bar.fill", action: onFuture)
    }
    private func entry(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: symbol).foregroundColor(LedgerPalette.accent)
                    Spacer()
                    Image(systemName: "chevron.forward").font(.caption).foregroundColor(LedgerPalette.muted)
                }.accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold)).foregroundColor(LedgerPalette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(15).frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.panel))
        }.buttonStyle(PlainButtonStyle())
    }
}
