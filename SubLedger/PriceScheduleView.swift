import SwiftUI

/// Changes belong to the parent editor's draft until the subscription is saved.
struct PriceScheduleView: View {
    let plan: Subscription
    let name: String
    @Binding var changes: [LedgerPriceChange]
    @Environment(\.sizeCategory) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardHaptics") private var haptics = true
    @State private var today = Date()
    @State private var editor: PriceEditorTarget?

    private var draft: Subscription {
        var value = plan
        value.priceChanges = changes.isEmpty ? nil : changes
        return value
    }

    var body: some View {
        let current = draft
        let calendar = LedgerCalendar.current
        let projection = LedgerPriceProjection(plan: current, on: today, calendar: calendar)
        let dates = LedgerDraftSchedule.charges(for: current, on: today, calendar: calendar)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PriceSkyline(estimate: projection, currency: plan.currencyCode)
                Text("从今天算到第 12 个月末，按计划价估算，不扣除预付款。")
                    .font(.footnote).foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)

                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text(name.isEmpty ? LedgerLocalization.text("起始价格") : name)
                            .font(.headline).lineLimit(size.isAccessibilityCategory ? nil : 2)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            if !name.isEmpty {
                                Text("起始价格").font(.footnote).foregroundColor(LedgerPalette.muted)
                            }
                            Text(money(plan.amount)).font(.headline.monospacedDigit())
                                .lineLimit(size.isAccessibilityCategory ? nil : 1).minimumScaleFactor(0.55)
                        }
                    }
                    .padding(16)
                    .accessibilityElement(children: .combine)
                    ForEach(changes) { change in
                        Divider().padding(.leading, 16)
                        changeButton(change, in: current, calendar: calendar)
                    }
                    Divider().padding(.leading, 16)
                    if changes.count < LedgerPriceChange.limit {
                        Button {
                            editor = PriceEditorTarget(original: nil)
                        } label: {
                            Label("添加调价", systemImage: "plus.circle.fill")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(LedgerCapsulePressStyle())
                        .foregroundColor(LedgerPalette.accent)
                    } else {
                        Text("最多可设置 48 次调价。").font(.footnote).padding()
                    }
                }
                .foregroundColor(LedgerPalette.ink)
                .background(LedgerPalette.panel)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                if !dates.isEmpty {
                    Text("接下来的扣费日期")
                        .font(.headline).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 14) { PriceChargeRows(plan: current, dates: dates) }
                        .padding(16)
                        .background(LedgerPalette.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                Text("保存订阅后生效，已记录的付款和退款不受影响。")
                    .font(.footnote).foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
            .frame(maxWidth: 530)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .padding(.bottom, 24).frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .navigationTitle("调价计划")
        .ledgerInlineTitle()
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .sheet(item: $editor) { target in
            PriceChangeEditor(plan: current, original: target.original, today: today) { updated in
                if haptics { LedgerPlatform.selectionFeedback() }
                withAnimation(reduceMotion ? nil : .spring(response: 0.37, dampingFraction: 0.92)) {
                    changes = updated
                }
            }
        }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesEditor) {
            guard changes.count == 2, dates.count == 3, let first = dates.first,
                  current.price(on: first) == plan.amount - 4, projection.months.count == 12 else { return }
            if LedgerSimulatorSmoke.arguments.contains("--price-change-smoke") {
                DispatchQueue.main.async { editor = PriceEditorTarget(original: changes.last) }
            } else {
                LedgerSimulatorSmoke.mark("subscription-editor", presentation: "price-schedule")
            }
        }
        #endif
    }

    private func changeButton(_ change: LedgerPriceChange, in current: Subscription, calendar: Calendar) -> some View {
        let date = change.effectiveOn.date(in: calendar)
        let first = LedgerPriceProjection.firstCharge(for: change, in: current, calendar: calendar)
        let start = date.map { LedgerLocalization.date($0) } ?? change.effectiveOn.isoString
        return Button { editor = PriceEditorTarget(original: change) } label: {
            HStack(spacing: 10) {
                Image(systemName: "circle.fill").font(.caption2)
                    .foregroundColor(LedgerPalette.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    if size.isAccessibilityCategory {
                        Text(LedgerLocalization.format("从 %@ 起", start))
                        price(change)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(LedgerLocalization.format("从 %@ 起", start)).font(.subheadline)
                            Spacer(minLength: 0)
                            price(change).layoutPriority(1)
                        }
                    }
                    if let first = first, first != date {
                        Text(LedgerLocalization.text("首次适用") + " · " + LedgerLocalization.date(first))
                            .font(.footnote).foregroundColor(LedgerPalette.muted)
                    } else if first == nil {
                        Text("生效期间没有计划扣费。").font(.footnote).foregroundColor(LedgerPalette.warning)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "pencil").font(.footnote.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 15)
            .contentShape(Rectangle()).multilineTextAlignment(.leading)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityHint(Text("编辑调价"))
    }

    private func price(_ change: LedgerPriceChange) -> some View {
        Text(money(change.amount)).font(.headline.monospacedDigit())
            .lineLimit(size.isAccessibilityCategory ? nil : 1).minimumScaleFactor(0.55)
    }

    private func money(_ amount: Decimal) -> String {
        LedgerFormatting.amount(amount, currencyCode: plan.currencyCode)
    }
}

struct PriceChargeRows: View {
    let plan: Subscription
    let dates: [Date]
    @Environment(\.sizeCategory) private var size

    var body: some View {
        ForEach(dates, id: \.self) { date in
            let day = Text(LedgerLocalization.date(date)).font(.subheadline).foregroundColor(LedgerPalette.muted)
            let amount = Text(LedgerFormatting.amount(plan.price(on: date), currencyCode: plan.currencyCode))
                .font(.body.weight(.semibold).monospacedDigit()).minimumScaleFactor(0.6)
            Group {
                if size.isAccessibilityCategory {
                    VStack(alignment: .leading, spacing: 4) { day; amount }
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) { day; Spacer(minLength: 0); amount }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct PriceEditorTarget: Identifiable {
    let id = UUID()
    let original: LedgerPriceChange?
}

private struct PriceChangeEditor: View {
    let plan: Subscription
    let original: LedgerPriceChange?
    let today: Date
    let apply: ([LedgerPriceChange]) -> Void
    private let initialDate: BillingDay
    private let initialText: String
    @State private var date: Date
    @State private var text: String
    @State private var prompt: Prompt?
    @Environment(\.presentationMode) private var presentation
    @Environment(\.sizeCategory) private var size

    private enum Prompt: String, Identifiable {
        case remove, discard
        var id: String { rawValue }
    }

    init(plan: Subscription, original: LedgerPriceChange?, today: Date, apply: @escaping ([LedgerPriceChange]) -> Void) {
        self.plan = plan
        self.original = original
        self.today = today
        self.apply = apply
        let calendar = LedgerCalendar.current
        let effective = original?.effectiveOn.date(in: calendar)
            ?? LedgerPriceProjection.suggestedDate(in: plan, on: today, calendar: calendar)
        let amount = original.map { LedgerAmountInput.format($0.amount) } ?? ""
        initialDate = BillingDay(effective, calendar: calendar)
        initialText = amount
        _date = State(initialValue: effective)
        _text = State(initialValue: amount)
    }

    private var dirty: Bool {
        text != initialText || BillingDay(date, calendar: LedgerCalendar.current) != initialDate
    }

    private var other: [LedgerPriceChange] {
        (plan.priceChanges ?? []).filter { $0.id != original?.id }
    }

    private var duplicate: Bool {
        let key = BillingDay(date, calendar: LedgerCalendar.current)
        return other.contains { $0.id == key }
    }

    private var candidate: Subscription? {
        guard let amount = LedgerValidation.parseAmount(text) else { return nil }
        let change = LedgerPriceChange(date: date, amount: amount)
        guard let updated = LedgerPriceProjection.applying(change, replacing: original, to: plan.priceChanges ?? []) else { return nil }
        var draft = plan
        draft.priceChanges = updated
        return draft
    }

    var body: some View {
        let updated = candidate
        return LedgerSheetNavigation {
            Form {
                Section(footer: Text("新价格适用于生效日当天及之后的扣费，直到下次调价。")) {
                    DatePicker("生效日期", selection: $date, displayedComponents: .date)
                    if duplicate {
                        Text("该日期已有调价，请选择其他日期。").font(.footnote).foregroundColor(LedgerPalette.warning)
                    }
                    HStack {
                        Text("新价格")
                        Text(plan.currencyCode).font(.footnote).foregroundColor(.secondary)
                        TextField(LedgerAmountInput.format(0), text: $text)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel(Text("新价格"))
                            .ledgerDecimalInput()
                    }
                    if !text.isEmpty, LedgerValidation.parseAmount(text) == nil {
                        Text("按系统数字格式输入 0 至 999999999 之间的金额，最多四位小数。")
                            .font(.footnote).foregroundColor(LedgerPalette.warning)
                    }
                }
                if let updated = updated {
                    preview(updated)
                }
                if original != nil {
                    Section {
                        Button("移除调价") { prompt = .remove }.foregroundColor(.red)
                    }
                }
            }
            .navigationTitle(original == nil ? LedgerLocalization.text("添加调价") : LedgerLocalization.text("编辑调价"))
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if dirty { prompt = .discard } else { presentation.wrappedValue.dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if let changes = candidate?.priceChanges { finish(changes) }
                    }
                    .font(.body.bold()).disabled(updated == nil)
                }
            }
            .alert(item: $prompt, content: alert)
        }
        .ledgerProtectedEditor(dirty, onClose: { prompt = .discard })
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesEditor) {
            guard original != nil, updated?.priceChanges == plan.priceChanges, !duplicate else { return }
            LedgerSimulatorSmoke.mark("subscription-editor", presentation: "price-adjustment")
        }
        #endif
    }

    @ViewBuilder private func preview(_ updated: Subscription) -> some View {
        let cal = LedgerCalendar.current
        let key = BillingDay(date, calendar: cal)
        let active = updated.priceChanges?.first { $0.id == key }
        let first = active.flatMap { LedgerPriceProjection.firstCharge(for: $0, in: updated, calendar: cal) }
        let estimate = LedgerPriceProjection(plan: updated, on: today, calendar: cal)
        Section {
            if let first = first {
                fact("首次适用", value: LedgerLocalization.date(first))
            } else {
                Text("生效期间没有计划扣费。").foregroundColor(LedgerPalette.warning)
            }
            fact("未来 12 个月计划支出", value: money(estimate.total))
            let delta = estimate.difference
            fact("与维持起始价格相比", value: (delta > 0 ? "+" : "") + money(delta))
        }
    }

    private func fact(_ title: LocalizedStringKey, value: String) -> some View {
        let figure = Text(value).font(.body.weight(.semibold).monospacedDigit())
        return Group {
            if size.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 4) { Text(title); figure }
            } else {
                HStack { Text(title); Spacer(minLength: 5); figure.minimumScaleFactor(0.65).layoutPriority(1) }
            }
        }.accessibilityElement(children: .combine)
    }

    private func money(_ value: Decimal) -> String {
        LedgerFormatting.amount(value, currencyCode: plan.currencyCode)
    }

    private func finish(_ values: [LedgerPriceChange]) {
        apply(values)
        presentation.wrappedValue.dismiss()
    }

    private func alert(_ item: Prompt) -> Alert {
        switch item {
        case .discard:
            return Alert(title: Text("放弃未保存的修改？"),
                         primaryButton: .destructive(Text("放弃修改")) { presentation.wrappedValue.dismiss() },
                         secondaryButton: .cancel(Text("继续编辑")))
        case .remove:
            return Alert(title: Text("移除这次调价？"),
                         message: Text("取消调价会重新计算计划支出，已记录的付款和退款不受影响。"),
                         primaryButton: .destructive(Text("移除调价")) { finish(other) },
                         secondaryButton: .cancel(Text("保留")))
        }
    }
}

private struct PriceSkyline: View {
    let estimate: LedgerPriceProjection
    let currency: String
    @State private var focus: Date?
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 37
    @Environment(\.sizeCategory) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardHaptics") private var haptics = true

    private var selected: LedgerPriceProjection.Month? { estimate.months.first { $0.id == focus } }

    var body: some View {
        let active = selected
        let maximum = estimate.months.reduce(Decimal.zero) { max($0, max($1.amount, $1.baseline)) }
        let delta = active.map { $0.amount - $0.baseline } ?? estimate.difference
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(active.map { LedgerLocalization.date($0.start, template: "yMMMM") }
                     ?? LedgerLocalization.text("未来 12 个月计划支出"))
                    .font(.subheadline.weight(.medium)).foregroundColor(.white.opacity(0.87))
                Text(money(active?.amount ?? estimate.total))
                    .font(.system(size: min(60, amountSize), weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.38)
                comparison(delta)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(estimate.months) { month in
                    column(month, maximum: maximum)
                }
            }
            .frame(height: 78)
            .padding(.horizontal, -4)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let start = estimate.months.first {
                    Text(LedgerLocalization.date(start.start, template: "yMMM"))
                }
                Spacer(minLength: 4)
                if let end = estimate.months.last {
                    Text(LedgerLocalization.date(end.start, template: "yMMM"))
                }
            }
            .font(.caption).foregroundColor(.white.opacity(0.82)).padding(.top, -10)
            .accessibilityHidden(true)
        }
        .foregroundColor(.white)
        .padding(20)
        .background(sky)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onChange(of: estimate.months.first?.start) { _ in focus = nil }
    }

    @ViewBuilder private func comparison(_ delta: Decimal) -> some View {
        let caption = Text("与维持起始价格相比").font(.footnote).foregroundColor(.white.opacity(0.84))
        let value = Text(signed(delta)).font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundColor(tint(delta))
        if size.isAccessibilityCategory {
            value
            caption
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                value.layoutPriority(1).lineLimit(1).minimumScaleFactor(0.6)
                caption.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sky: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x242647), LedgerPalette.rgb(0x111526)]),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0xAF725F).opacity(0.48), .clear]),
                           center: .topTrailing, startRadius: 0, endRadius: 175)
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    Ellipse().stroke(Color.white.opacity(0.22 - Double(index) * 0.06), lineWidth: 0.8)
                        .frame(width: 146 + CGFloat(index) * 49, height: 70 + CGFloat(index) * 26)
                }
                Circle().fill(LedgerPalette.rgb(0xFFDC9D)).frame(width: 7, height: 7)
                    .shadow(color: .orange, radius: 7).offset(x: -52, y: 24)
            }
            .rotationEffect(.degrees(-31))
            .frame(width: 24, height: 18)
            .padding(.trailing, 12)
        }
        .accessibilityHidden(true)
    }

    private func column(_ month: LedgerPriceProjection.Month, maximum: Decimal) -> some View {
        let chosen = focus == month.id
        let delta = month.amount - month.baseline
        let color = tint(delta)
        let height = level(month.amount, maximum)
        let base = level(month.baseline, maximum)
        return Button {
            if haptics { LedgerPlatform.selectionFeedback() }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                focus = chosen ? nil : month.id
            }
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(LinearGradient(gradient: Gradient(colors: [color, color.opacity(0.45)]),
                                         startPoint: .top, endPoint: .bottom))
                    .frame(maxWidth: 19).frame(height: height)
                if delta != 0 {
                    Capsule().fill(Color.white.opacity(0.84))
                        .frame(maxWidth: 19).frame(height: 1.5).offset(y: -base)
                }
                if chosen {
                    Circle().fill(Color.white).frame(width: 5, height: 5)
                        .shadow(color: color, radius: 4).offset(y: -max(base, height) - 6)
                }
            }
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .opacity(selected == nil || chosen ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(LedgerLocalization.date(month.start, template: "yMMMM")))
        .accessibilityValue(Text(money(month.amount) + ", " + LedgerLocalization.text("与维持起始价格相比") + " " + signed(delta)))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func level(_ amount: Decimal, _ maximum: Decimal) -> CGFloat {
        guard maximum > 0, amount > 0 else { return 2 }
        return max(5, CGFloat(NSDecimalNumber(decimal: amount / maximum).doubleValue) * 64)
    }

    private func tint(_ delta: Decimal) -> Color {
        LedgerPalette.rgb(delta > 0 ? 0xFFD099 : (delta < 0 ? 0x80E6D0 : 0xB2BDFB))
    }

    private func signed(_ delta: Decimal) -> String { (delta > 0 ? "+" : "") + money(delta) }
    private func money(_ amount: Decimal) -> String { LedgerFormatting.amount(amount, currencyCode: currency) }
}
