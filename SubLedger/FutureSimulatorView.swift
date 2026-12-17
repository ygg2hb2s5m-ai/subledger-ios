import SwiftUI

private extension FutureSimulator.Horizon {
    var label: String {
        switch self {
        case .one: return featureText("1 year", "1 年")
        case .three: return featureText("3 years", "3 年")
        case .five: return featureText("5 years", "5 年")
        }
    }
}

private enum FutureChoice: CaseIterable, Identifiable {
    case keep, cancel, downgrade, increase, annual
    var id: Self { self }
    var label: String {
        switch self {
        case .keep: return featureText("Keep plan", "维持原计划")
        case .cancel: return featureText("Cancel renewal", "取消续费")
        case .downgrade: return featureText("Downgrade", "降低套餐档位")
        case .increase: return featureText("Price increase", "订阅涨价")
        case .annual: return featureText("Switch to annual", "转为年付")
        }
    }

    static func choice(_ action: FutureSimulator.Change?) -> Self {
        switch action {
        case .cancel?: return .cancel
        case .downgrade?: return .downgrade
        case .increase?: return .increase
        case .annual?: return .annual
        case nil: return .keep
        }
    }
}

private func futureAmount(_ amount: Decimal?, _ currency: String) -> String {
    guard let amount = amount else { return LedgerLocalization.text("总额暂不可用") }
    return LedgerFormatting.amount(amount, currencyCode: currency)
}

private extension FutureSimulator.Comparison {
    func impact(_ currency: String) -> String {
        guard let delta = difference else { return LedgerLocalization.text("总额暂不可用") }
        if delta == 0 { return LedgerLocalization.text("支出持平") }
        let label = delta < 0 ? LedgerLocalization.text("预计可省") : featureText("Projected increase", "预计多付")
        return label + "  " + futureAmount(abs(delta), currency)
    }
}

private final class FutureWorksheet: ObservableObject {
    @Published private(set) var model: FutureSimulator?
    @Published var changes: [UUID: FutureSimulator.Change] = [:]
    private let worker = DispatchQueue(label: "app.orbidue.future", qos: .userInitiated)
    private var revision = 0

    func reload(_ ledger: LedgerSnapshot) {
        revision &+= 1
        let requested = revision
        let calendar = LedgerCalendar.current
        worker.async { [weak self] in
            let result = FutureSimulator(ledger, calendar: calendar)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, requested == self.revision else { return }
                // Discard drafts for changed plans, even if their UUID survives a restore.
                let prior = self.model
                var edits: [UUID: FutureSimulator.Change] = [:]
                for item in result.options {
                    if let edit = self.changes[item.id], item.allows(edit),
                       let old = prior?.options.first(where: { $0.id == item.id }),
                       item.plan == old.plan, item.effective == old.effective, item.nextBalance == old.nextBalance {
                        edits[item.id] = edit
                    }
                }
                #if DEBUG
                if prior == nil && LedgerSimulatorSmoke.arguments.contains("--future-smoke") {
                    if let one = result.options.first { edits[one.id] = .cancel }
                    if let another = result.options.dropFirst().first(where: { $0.offersAnnual }) {
                        edits[another.id] = .annual(79)
                    }
                }
                #endif
                self.changes = edits
                self.model = result
            }
        }
    }
}

struct FutureSimulatorView: View {
    @ObservedObject var store: LedgerStore
    @StateObject private var worksheet = FutureWorksheet()
    @EnvironmentObject private var book: LedgerRateBook
    @Environment(\.presentationMode) private var presentation
    @Environment(\.overviewCurrency) private var currency
    @Environment(\.sizeCategory) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardHaptics") private var haptics = true
    @State private var horizon = FutureSimulator.Horizon.one
    @State private var editing: FutureSimulator.Option?

    var body: some View {
        LedgerSheetNavigation {
            Group {
                if let model = worksheet.model {
                    content(model)
                        #if DEBUG
                        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--future-smoke")) {
                            guard !worksheet.changes.isEmpty else { return }
                            LedgerSimulatorSmoke.mark("future")
                        }
                        #endif
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(LedgerPalette.canvas.ignoresSafeArea())
            .navigationTitle(featureText("Future spending", "未来消费模拟器")).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { presentation.wrappedValue.dismiss() }
                }
            }
            .sheet(item: $editing) { item in
                FutureEditor(option: item, initial: worksheet.changes[item.id], rates: book.rates, currency: currency) { change in
                    worksheet.changes[item.id] = change
                    editing = nil
                }
            }
        }
        .accentColor(LedgerPalette.accent)
        .onReceive(store.$snapshot) { snapshot in
            editing = nil
            worksheet.reload(snapshot)
        }
        .onReceive(LedgerPlatform.dateChanges) { _ in
            editing = nil
            worksheet.reload(store.snapshot)
        }
    }

    private func content(_ model: FutureSimulator) -> some View {
        let totals = FutureSimulator.Horizon.allCases.map {
            model.compare(worksheet.changes, at: $0, rates: book.rates, currency: currency)
        }
        let selected = totals.first { $0.horizon == horizon } ?? totals[0]
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                FutureSky(summary: selected, currency: currency, start: model.start, end: model.ends[horizon])
                if size.isAccessibilityCategory {
                    VStack(spacing: 6) { periodButtons(totals) }
                } else {
                    HStack(spacing: 6) { periodButtons(totals) }
                }
                if model.options.isEmpty {
                    Text("没有可试算的周期订阅。").font(.headline).padding(.vertical)
                } else {
                    HStack {
                        Text("选择订阅").font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("重置") { worksheet.changes.removeAll() }
                            .disabled(worksheet.changes.isEmpty).frame(minHeight: 44)
                    }
                    Text(featureText("Combine changes across plans. Only this preview changes.",
                                     "可同时调整多项订阅。试算不会修改账本或实际订阅。"))
                        .font(.footnote).foregroundColor(LedgerPalette.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, -12)
                    LazyVStack(spacing: 0) {
                        ForEach(model.options) { item in
                            if item.id != model.options.first?.id { Divider().padding(.horizontal, 14) }
                            optionButton(item)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LedgerPalette.panel))
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(LedgerLocalization.format("参考汇率 · %@", book.rates.date))
                    Text(featureText("Unpaid bills at current rates. No cancellation fees or refunds assumed.",
                                     "待付款按当前参考汇率估算，不计取消费用或假设退款。"))
                }.font(.footnote).foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(LedgerPalette.ink)
            .frame(maxWidth: 560).padding(16).frame(maxWidth: .infinity)
        }
    }

    private func periodButtons(_ totals: [FutureSimulator.Comparison]) -> some View {
        ForEach(totals) { row in
            let selected = horizon == row.horizon
            Button {
                if haptics && !selected { LedgerPlatform.selectionFeedback() }
                withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)) {
                    horizon = row.horizon
                }
            } label: {
                VStack(spacing: 5) {
                    Text(row.horizon.label).font(.subheadline.bold())
                    Text(futureAmount(row.proposed, currency)).font(.caption.monospacedDigit())
                        .minimumScaleFactor(0.74).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 46).padding(6)
                .foregroundColor(selected ? LedgerPalette.accent : LedgerPalette.ink)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? LedgerPalette.accentFill : LedgerPalette.panel))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? LedgerPalette.accent : .clear, lineWidth: 1.5))
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(row.impact(currency)))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private func optionButton(_ option: FutureSimulator.Option) -> some View {
        let change = worksheet.changes[option.id]
        let result = option.compare(change, at: horizon, rates: book.rates, currency: currency)
        let action = FutureChoice.choice(change)
        return Button { editing = option } label: {
            HStack(spacing: 12) {
                if !size.isAccessibilityCategory {
                    Image(systemName: change == nil ? option.plan.category.symbol : "checkmark")
                        .foregroundColor(LedgerPalette.accent)
                        .frame(width: 36, height: 36).background(Circle().fill(LedgerPalette.accentFill))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(option.plan.name).font(.body.weight(.medium))
                    if let change = change {
                        Text(action.label + (change.price.map { " · " + futureAmount($0, option.plan.currencyCode) } ?? ""))
                            .font(.subheadline).foregroundColor(LedgerPalette.muted)
                        Text(result.impact(currency)).font(.footnote.weight(.semibold)).foregroundColor(LedgerPalette.accent)
                    } else {
                        Text(option.plan.billingCycleTitle + " · " + futureAmount(result.current, currency))
                            .font(.footnote).foregroundColor(LedgerPalette.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(14).contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityElement(children: .combine)
    }
}

/// A planet changes orbital position with the time horizon. The chart itself
/// uses a common zero baseline and a text equivalent for each bar.
private struct FutureSky: View {
    let summary: FutureSimulator.Comparison
    let currency: String
    let start: Date
    let end: Date?
    @Environment(\.layoutDirection) private var direction
    @Environment(\.sizeCategory) private var size
    private var gold: Color { LedgerPalette.rgb(0xFFDAA0) }
    private var ice: Color { LedgerPalette.rgb(0xA5E6F5) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(summary.horizon.label + "   ·   " + currency)
                .font(.subheadline.weight(.medium)).foregroundColor(ice)
            Text(futureAmount(summary.proposed, currency))
                .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                .minimumScaleFactor(0.68).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(LedgerLocalization.text("试算后待扣") + " " + futureAmount(summary.proposed, currency)))
            if summary.difference != nil {
                Text(summary.impact(currency)).font(.headline).foregroundColor(gold)
            }
            if let baseline = summary.current, let scenario = summary.proposed {
                let maximum = max(baseline, scenario)
                meter(LedgerLocalization.text("调整前"), value: baseline, limit: maximum, tint: .white.opacity(0.68))
                    .padding(.top, 8)
                meter(LedgerLocalization.text("调整后"), value: scenario, limit: maximum, tint: ice)
            }
            if let through = end {
                Text(LedgerLocalization.date(start) + " – " + LedgerLocalization.date(through))
                    .font(.caption).foregroundColor(.white.opacity(0.82)).padding(.top, 4)
            }
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        .background(sky)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var sky: some View {
        let flip: CGFloat = direction == .rightToLeft ? -1 : 1
        let shift = CGFloat(summary.horizon.rawValue - 3)
        return ZStack(alignment: .topTrailing) {
            LinearGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x192039), LedgerPalette.rgb(0x242A52),
                                                        LedgerPalette.rgb(0x131628)]),
                           startPoint: .bottomLeading, endPoint: .topTrailing)
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let diameter = CGFloat(118 + index * 43)
                    Circle().stroke(ice.opacity(0.21), lineWidth: 0.8)
                        .frame(width: diameter, height: diameter)
                }
                Circle().fill(gold).frame(width: 9, height: 9)
                    .shadow(color: gold.opacity(0.68), radius: 5)
                    .offset(x: -60 * flip, y: 54)
                    .rotationEffect(.degrees(Double(shift * 10 * flip)))
            }
            .frame(width: 1, height: 1)
            .offset(x: -12 * flip, y: -12)
        }
        .accessibilityHidden(true)
    }

    private func meter(_ label: String, value: Decimal, limit: Decimal, tint: Color) -> some View {
        let fraction = limit > 0 ? CGFloat(NSDecimalNumber(decimal: value / limit).doubleValue) : 0
        return VStack(alignment: .leading, spacing: 6) {
            if size.isAccessibilityCategory {
                Text(label)
                Text(futureAmount(value, currency))
            } else {
                HStack {
                    Text(label)
                    Spacer(minLength: 4)
                    Text(futureAmount(value, currency)).font(.footnote.monospacedDigit())
                }
            }
            GeometryReader { view in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(tint).frame(width: view.size.width * min(1, max(0, fraction)))
                }
            }.frame(height: 6)
        }
        .font(.footnote).accessibilityElement(children: .combine)
    }
}

private struct FutureEditor: View {
    let option: FutureSimulator.Option
    let rates: LedgerExchangeRates
    let currency: String
    let apply: (FutureSimulator.Change?) -> Void
    @State private var choice: FutureChoice
    @State private var prices: [FutureChoice: String]
    @Environment(\.presentationMode) private var presentation

    init(option: FutureSimulator.Option, initial: FutureSimulator.Change?, rates: LedgerExchangeRates,
         currency: String, apply: @escaping (FutureSimulator.Change?) -> Void) {
        self.option = option
        self.rates = rates
        self.currency = currency
        self.apply = apply
        let selected = FutureChoice.choice(initial)
        _choice = State(initialValue: selected)
        _prices = State(initialValue: initial?.price.map { [selected: LedgerAmountInput.format($0)] } ?? [:])
    }

    private var choices: [FutureChoice] {
        FutureChoice.allCases.filter { action in
            switch action {
            case .keep, .cancel: return true
            case .downgrade: return (option.firstPrice ?? 0) > 0
            case .increase: return option.firstPrice != nil
            case .annual: return option.offersAnnual
            }
        }
    }

    private var change: FutureSimulator.Change? {
        if choice == .cancel { return .cancel }
        guard let price = LedgerValidation.parseAmount(prices[choice] ?? "") else { return nil }
        switch choice {
        case .increase: return .increase(price)
        case .downgrade: return .downgrade(price)
        case .annual: return .annual(price)
        default: return nil
        }
    }

    private var valid: Bool { choice == .keep || (change.map(option.allows) ?? false) }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(header: Text(option.plan.billingCycleTitle)) {
                    ForEach(choices) { action in
                        Button { choice = action } label: {
                            HStack {
                                Text(action.label).foregroundColor(LedgerPalette.ink).multilineTextAlignment(.leading)
                                Spacer(minLength: 6)
                                Image(systemName: choice == action ? "checkmark.circle.fill" : "circle")
                                    .accessibilityHidden(true)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                        .accessibilityAddTraits(action == choice ? .isSelected : [])
                    }
                }
                if choice == .cancel {
                    Section {
                        Text(LedgerLocalization.format("生效日 · %@", LedgerLocalization.date(option.nextBalance)))
                        Text(featureText("Remove all unpaid renewals, including any remaining balance.",
                                         "假设所有尚未支付的续费及未付余额均可免除。"))
                            .font(.footnote).foregroundColor(LedgerPalette.muted)
                    }
                } else if choice != .keep, let when = option.effective, let price = option.firstPrice {
                    priceInput(when, price: price)
                }
                if valid {
                    Section(header: Text(LedgerLocalization.text("试算后待扣") + " · " + currency)) {
                        ForEach(FutureSimulator.Horizon.allCases) { horizon in
                            let result = option.compare(change, at: horizon, rates: rates, currency: currency)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(horizon.label + "  ·  " + futureAmount(result.proposed, currency)).font(.headline)
                                Text(result.impact(currency)).font(.subheadline).foregroundColor(LedgerPalette.muted)
                            }.padding(.vertical, 4).accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle(option.plan.name).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { presentation.wrappedValue.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(featureText("Apply", "应用")) { if valid { apply(change) } }.disabled(!valid)
                }
            }
        }
        .accentColor(LedgerPalette.accent)
    }

    private func priceInput(_ when: Date, price: Decimal) -> some View {
        let code = option.plan.currencyCode
        let label = choice == .annual ? featureText("Annual price", "年付价格") : LedgerLocalization.text("新价格")
        let activeChoice = choice
        let input = Binding<String>(get: { prices[activeChoice] ?? "" }, set: { prices[activeChoice] = $0 })
        return Section(header: Text(LedgerLocalization.format("生效日 · %@", LedgerLocalization.date(when))),
                       footer: Text(featureText("Starts after prepaid or reviewed bills. Replaces later scheduled prices.",
                                                "从预付或核对过的账单之后开始，以新价格替代后续调价。"))) {
            Text(featureText("Plan price", "计划价格") + "  ·  " + futureAmount(price, code))
            VStack(alignment: .leading, spacing: 5) {
                Text(label + "  ·  " + code).font(.subheadline)
                TextField("输入金额", text: input)
                    .ledgerDecimalInput().font(.title3.monospacedDigit())
                    .frame(minHeight: 44).accessibilityLabel(Text(label + " " + code))
            }
            if !valid && !input.wrappedValue.isEmpty {
                Text(validationMessage).font(.footnote).foregroundColor(LedgerPalette.warning)
            }
        }
    }

    private var validationMessage: String {
        if change != nil && choice == .downgrade { return featureText("Enter a lower price.", "请输入比计划价格低的金额。") }
        if change != nil && choice == .increase { return featureText("Enter a higher price.", "请输入比计划价格高的金额。") }
        return LedgerLocalization.text("请按系统数字格式填写有效的金额。")
    }
}
