import SwiftUI

// The selected category lives one level below the billing projection. Scrubbing
// changes the readout and the visible bills without rerunning the ledger.
struct SpendOrbitView: View {
    let snapshot: LedgerSnapshot
    @State var remaining: Bool
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void

    @State private var today = Date()
    @Environment(\.presentationMode) private var presentation
    @Environment(\.overviewCurrency) private var currency
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sizeCategory) private var sizeCategory
    @EnvironmentObject private var rateBook: LedgerRateBook

    var body: some View {
        let calendar = LedgerCalendar.current
        let mix = LedgerSpendMix(snapshot: snapshot, on: today, calendar: calendar,
                                 rates: rateBook.rates, currency: currency, remaining: remaining)
        return VStack(spacing: 0) {
            if !sizeCategory.isAccessibilityCategory { controls }
            ScrollView {
                if sizeCategory.isAccessibilityCategory { controls }
                SpendOrbitContent(mix: mix, remaining: remaining, rateDate: rateBook.rates.date,
                                  onCalendar: onCalendar, onSubscription: onSubscription)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
            }
            .id(remaining)
        }
        .foregroundColor(LedgerPalette.ink)
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .onChange(of: scenePhase) { if $0 == .active { today = Date() } }
    }

    // At the largest text sizes the controls can consume a short iPhone's
    // whole viewport. Let them scroll away along with the figures.
    @ViewBuilder private var controls: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("支出星图").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(LedgerLocalization.date(today, template: "yMMMM") + " · " + currency)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(LedgerPalette.muted)
            }
            Spacer(minLength: 0)
            Button { presentation.wrappedValue.dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(LedgerPalette.divider))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text("关闭"))
            .keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 12)
        modePicker
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
    }

    @ViewBuilder private var modePicker: some View {
        if sizeCategory.isAccessibilityCategory {
            Button { remaining.toggle() } label: {
                HStack {
                    Text(remaining ? LedgerLocalization.text("尚待支付") : LedgerLocalization.text("本月计划"))
                    Spacer()
                    Image(systemName: "arrow.left.arrow.right").accessibilityHidden(true)
                }
                .font(.headline)
                .frame(minHeight: 44)
            }
            .accessibilityHint(Text(remaining ? LedgerLocalization.text("本月计划") : LedgerLocalization.text("尚待支付")))
        } else {
            Picker("支出星图", selection: $remaining) {
                Text("本月计划").tag(false)
                Text("尚待支付").tag(true)
            }
            .pickerStyle(SegmentedPickerStyle())
        }
    }
}

private struct SpendOrbitContent: View {
    let mix: LedgerSpendMix
    let remaining: Bool
    let rateDate: String
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void

    @State private var focus: SubscriptionCategory?
    // Only the winding number is remembered. The fractional position always
    // follows the selected sector, including after a rate or date change.
    @State private var lastTurn = 0.0
    private var pointer: Double {
        mix.sectors.first { $0.id == selected?.id }?.nearestTurn(to: lastTurn) ?? lastTurn.rounded()
    }
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @AppStorage("cardHaptics") private var haptics = true

    private var selected: LedgerSpendMix.Slice? { mix.slices.first { $0.id == focus } }
    private var title: String { selected?.id.title ?? LedgerLocalization.text("全部分类") }
    private var large: Bool {
        sizeCategory.isAccessibilityCategory || [.extraExtraLarge, .extraExtraExtraLarge].contains(sizeCategory)
    }

    var body: some View {
        let entries = selected?.entries ?? mix.entries
        return VStack(alignment: .leading, spacing: 14) {
            if entries.isEmpty {
                empty
            } else {
                if mix.sectors.isEmpty || large {
                    expandedReadout
                } else {
                    dial
                }
                if !mix.missing.isEmpty {
                    Label(LedgerLocalization.format("缺少汇率 · %@", mix.missing.joined(separator: ", ")),
                          systemImage: "exclamationmark.triangle")
                        .foregroundColor(LedgerPalette.warning).font(.footnote)
                }
                legend
                billHeader(entries.count)
                .frame(minHeight: 44)
                .padding(.horizontal, 4)
                .padding(.bottom, -12)
                SpendOrbitBills(entries: entries, onCalendar: onCalendar, onSubscription: onSubscription)
                footnote
            }
        }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--spend-smoke")) {
            if LedgerSimulatorSmoke.arguments.contains("--category-smoke") {
                if let first = mix.sectors.first {
                    select(LedgerSpendMix.category(at: first.midpoint, in: mix.sectors))
                }
            } else if mix.total != nil, remaining || !entries.isEmpty {
                LedgerSimulatorSmoke.mark("spending-orbit", presentation: remaining ? "remaining" : "plan")
            }
        }
        .onChange(of: focus) { choice in
            if LedgerSimulatorSmoke.arguments.contains("--category-smoke"),
               let id = choice, let slice = selected, slice.id == id, slice.amount != nil,
               !slice.entries.isEmpty, slice.entries.allSatisfy({ $0.event.subscription.category == id }) {
                if let arc = mix.sectors.first(where: { $0.id == id }) {
                    LedgerSimulatorSmoke.mark("spending-orbit", presentation: "category", orbitTurn: arc.midpoint)
                }
            }
        }
        #endif
    }

    @ViewBuilder private func billHeader(_ count: Int) -> some View {
        let title = Text(LedgerLocalization.format("%lld 笔计划扣费", count))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
        let reset = Button("全部分类") { select(nil) }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.accent)
            .frame(minHeight: 44)
        if large {
            VStack(alignment: .leading, spacing: 6) {
                title
                if selected != nil { reset }
            }
        } else {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 0)
                if selected != nil { reset }
            }
        }
    }

    private func select(_ id: SubscriptionCategory?) {
        guard id != focus else { return }
        if haptics { LedgerPlatform.selectionFeedback() }
        let target = mix.sectors.first { $0.id == id }?.nearestTurn(to: pointer) ?? pointer.rounded()
        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88)) {
            lastTurn = target
            focus = id
        }
    }

    private func step(_ direction: AccessibilityAdjustmentDirection) {
        let order: [SubscriptionCategory?] = [nil] + mix.slices.map { Optional($0.id) }
        let current = order.firstIndex(of: selected?.id) ?? 0
        switch direction {
        case .increment: select(order[(current + 1) % order.count])
        case .decrement: select(order[(current + order.count - 1) % order.count])
        @unknown default: break
        }
    }

    private func formatted(_ amount: Decimal?) -> String {
        guard let amount = amount else { return LedgerLocalization.text("总额暂不可用") }
        return LedgerFormatting.amount(amount, currencyCode: mix.currency)
    }

    private var amount: Decimal? {
        if let slice = selected { return slice.amount }
        return mix.total
    }

    private var comparison: String? {
        guard !remaining, let current = amount else { return nil }
        let prior = selected == nil ? mix.previous : selected?.previousAmount
        guard let prior = prior else { return nil }
        let difference = current - prior
        if difference == 0 { return LedgerLocalization.text("与上月计划持平") }
        let direction = difference > 0 ? "较上月计划增加" : "较上月计划减少"
        return LedgerLocalization.text(direction) + " " + formatted(abs(difference))
    }

    private func percent(_ fraction: Double) -> String {
        let number = NumberFormatter()
        number.locale = LedgerLocalization.locale
        number.numberStyle = .percent
        number.maximumFractionDigits = 1
        return number.string(from: NSNumber(value: fraction)) ?? "—"
    }

    private var subtitle: String {
        if let share = selected?.share {
            return remaining ? percent(share) : LedgerLocalization.format("本月占比 %@", percent(share))
        }
        return remaining ? LedgerLocalization.text("本月剩余应付") : LedgerLocalization.format("%lld 笔计划扣费", mix.entries.count)
    }

    private var dial: some View {
        let ink = selected?.id.orbitInk ?? Color.white
        let readout = VStack(spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundColor(ink)
            Text(formatted(amount))
                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(.white)
                .minimumScaleFactor(0.44)
            Text(subtitle).font(.footnote.weight(.medium)).foregroundColor(.white.opacity(0.82))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .multilineTextAlignment(.center)
        return VStack(spacing: 9) {
            SpendOrbitDial(sectors: mix.sectors, selection: selected?.id, position: pointer,
                           readout: readout, choose: select)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(formatted(amount) + " · " + subtitle))
                .accessibilityHint(Text("沿圆环滑动切换分类，轻点中心查看全部。"))
                .accessibilityAdjustableAction(step)
                .accessibilityAction { select(nil) }
            if let comparison = comparison {
                Text(comparison)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(LedgerPalette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var expandedReadout: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(formatted(amount)).font(.title.bold().monospacedDigit())
            if let comparison = comparison { Text(comparison) }
            if selected?.share != nil || remaining { Text(subtitle) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundColor(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.rgb(0x151B30)))
        .accessibilityElement(children: .combine)
        .accessibilityAdjustableAction(step)
        .accessibilityAction(named: Text("全部分类")) { select(nil) }
    }

    private var legend: some View {
        let count = large || differentiate ? 1 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: count)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
            ForEach(mix.slices) { slice in
                categoryButton(slice)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(LedgerPalette.panel))
    }

    private func categoryButton(_ slice: LedgerSpendMix.Slice) -> some View {
        let active = slice.id == selected?.id
        let value = formatted(slice.amount)
        return Button { select(active ? nil : slice.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                if differentiate {
                    Image(systemName: slice.id.symbol)
                        .font(.subheadline)
                        .frame(minWidth: 22)
                        .accessibilityHidden(true)
                } else {
                    Circle().fill(slice.id.orbitInk)
                        .frame(width: 9, height: 9)
                        .padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(slice.id.title)
                        .font(.caption.weight(.medium))
                        .foregroundColor(LedgerPalette.muted)
                    Text(value)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                    if (differentiate || large), let share = slice.share {
                        Text(percent(share)).font(.caption.weight(.medium))
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundColor(LedgerPalette.accent)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(active ? slice.id.orbitInk.opacity(0.18) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(slice.id.title))
        .accessibilityValue(Text(value + (slice.share.map { " · " + percent($0) } ?? "")))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: remaining ? "checkmark.circle" : "calendar")
                .font(.largeTitle).foregroundColor(LedgerPalette.accent)
            Text(remaining ? LedgerLocalization.text("本月没有待扣账单") : LedgerLocalization.text("本月没有计划扣费"))
                .font(.headline)
            footnote
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 40).padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.panel))
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(remaining ? LedgerLocalization.text("从今天到月底，仅计入扣除预付款后的未付余额。")
                           : LedgerLocalization.text("按计划扣费日统计，包含已付账单。"))
            if mix.entries.contains(where: { $0.currencyCode != mix.currency }) {
                Text(LedgerLocalization.format("参考汇率 · %@", rateDate))
            }
        }
        .font(.footnote)
        .foregroundColor(LedgerPalette.muted)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
}
