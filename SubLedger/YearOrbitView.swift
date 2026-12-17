import SwiftUI

// Keep the schedule above the selection binding. A turn of the dial needs only
// twelve monthly aggregates, never a new projection of the user's whole ledger.
struct YearOrbitView: View {
    let year: LedgerRenewalYear
    let calendar: Calendar
    @Binding var turn: Int
    @Binding var exclusions: Set<UUID>
    @Binding var trialsOnly: Bool
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void

    @Environment(\.overviewCurrency) private var currency
    @EnvironmentObject private var rateBook: LedgerRateBook
    @State private var choosing = false

    var body: some View {
        let money = RenewalMoney(rates: rateBook.rates, currency: currency)
        let forecast = year.preview(excluding: exclusions)
        let savings = exclusions.isEmpty ? [:] : year.savings(excluding: exclusions)
        return Group {
            if forecast.months.count == 12 {
                YearOrbitContents(forecast: forecast, money: money, savings: savings,
                                  calendar: calendar, turn: $turn, trialsOnly: $trialsOnly,
                                  onChoose: { choosing = true }, onReset: { exclusions.removeAll() },
                                  onCalendar: onCalendar, onSubscription: onSubscription)
            } else {
                Text("总额暂不可用")
            }
        }
        .sheet(isPresented: $choosing) {
            OrbitSavings(year: year, money: money, exclusions: $exclusions)
        }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--year-smoke")) {
            if LedgerSimulatorSmoke.arguments.contains("--savings-orbit-smoke") {
                if let option = year.options.first { exclusions.insert(option.id) }
            } else {
                LedgerSimulatorSmoke.mark("year-orbit")
            }
        }
        .onChange(of: exclusions) { ids in
            if LedgerSimulatorSmoke.arguments.contains("--savings-orbit-smoke"), !ids.isEmpty,
               !year.savings(excluding: ids).isEmpty {
                LedgerSimulatorSmoke.mark("year-orbit", presentation: "savings")
            }
        }
        #endif
    }
}

private struct YearOrbitContents: View {
    let forecast: LedgerRenewalYear
    let money: RenewalMoney
    let savings: [String: Decimal]
    let calendar: Calendar
    @Binding var turn: Int
    @Binding var trialsOnly: Bool
    let onChoose: () -> Void
    let onReset: () -> Void
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardHaptics") private var haptics = true

    private var index: Int { (turn % 12 + 12) % 12 }
    private var month: LedgerRenewalYear.Month { forecast.months[index] }
    private var large: Bool {
        sizeCategory.isAccessibilityCategory || [.extraExtraLarge, .extraExtraExtraLarge].contains(sizeCategory)
    }

    var body: some View {
        let peak = forecast.peakIndex(convert: money.value)
        return VStack(spacing: 14) {
            if !sizeCategory.isAccessibilityCategory {
                OrbitDial(months: forecast.months, money: money, calendar: calendar, peak: peak,
                          index: index, turn: turn, choose: choose)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 410)
                    .frame(maxWidth: .infinity)
            }
            summary(peak: peak)
            monthStepper
            RenewalAgenda(days: month.days, annual: true, trialsOnly: $trialsOnly,
                          onCalendar: onCalendar, onSubscription: onSubscription)
            explanation
        }
    }

    // The cursor follows the short arc across 11 ↔ 0. Keep the unwrapped
    // angle so repeated revolutions don't reverse the animation at midnight.
    private func choose(_ slot: Int) {
        guard slot != index, forecast.months.indices.contains(slot) else { return }
        let delta = (slot - index + 18) % 12 - 6
        if haptics { LedgerPlatform.selectionFeedback() }
        withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.89)) {
            turn += delta
        }
    }

    private func summary(peak: Int?) -> some View {
        VStack(spacing: 12) {
            if large {
                VStack(alignment: .leading, spacing: 14) {
                    annualAmount
                    if let peak = peak { peakButton(peak) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 10) {
                    annualAmount
                    Spacer(minLength: 0)
                    if let peak = peak { peakButton(peak) }
                }
            }
            if !savings.isEmpty {
                Divider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("预计可省").font(.footnote).foregroundColor(LedgerPalette.muted)
                        Text(verbatim: money.string(savings))
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                    }
                    Spacer()
                    Button("重置", action: onReset)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .foregroundColor(LedgerPalette.accent)
            }
            Button(action: onChoose) {
                Label("试算节省", systemImage: "minus.circle")
                    .font(.subheadline.weight(.semibold))
                    .padding(.vertical, 8).padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundColor(LedgerPalette.accent)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LedgerPalette.accentFill))
            }
            .buttonStyle(LedgerCapsulePressStyle())
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 23, style: .continuous).fill(LedgerPalette.panel))
    }

    private var annualAmount: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(savings.isEmpty ? LedgerLocalization.text("12 个月待扣") : LedgerLocalization.text("试算后待扣"))
                .font(.footnote).foregroundColor(LedgerPalette.muted)
            Text(verbatim: money.string(forecast.totals))
                .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                .lineLimit(large ? nil : 1).minimumScaleFactor(0.55)
        }
        .accessibilityElement(children: .combine)
    }

    private func peakButton(_ slot: Int) -> some View {
        Button { choose(slot) } label: {
            VStack(alignment: large ? .leading : .trailing, spacing: 4) {
                Text("最高月份").font(.footnote).foregroundColor(LedgerPalette.muted)
                HStack(spacing: 5) {
                    Text(LedgerLocalization.date(forecast.months[slot].date, template: "yMMM"))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(large ? nil : 1).minimumScaleFactor(0.72)
                    Image(systemName: direction == .rightToLeft ? "arrow.up.left" : "arrow.up.right")
                        .font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                .foregroundColor(LedgerPalette.accent)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(LedgerLocalization.text("最高月份") + " · " +
            LedgerLocalization.date(forecast.months[slot].date, template: "yMMMM")))
        .accessibilityValue(Text(money.string(forecast.months[slot].totals)))
        .accessibilityAddTraits(index == slot ? .isSelected : [])
    }

    @ViewBuilder private var monthStepper: some View {
        let readout = VStack(spacing: 3) {
            Text(LedgerLocalization.date(month.date, template: "yMMMM"))
                .font(.headline).accessibilityAddTraits(.isHeader)
            if large {
                Text(verbatim: money.string(month.totals))
                    .font(.system(.title2, design: .rounded).weight(.semibold))
            }
            Text(LedgerLocalization.format("%lld 笔预计扣费 · %lld 项试用结束", month.chargeCount, month.trialCount))
                .font(.footnote).foregroundColor(LedgerPalette.muted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        if sizeCategory.isAccessibilityCategory {
            // Keep the adjustable action when large type replaces the dial.
            VStack(spacing: 10) {
                readout
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAdjustableAction { action in
                        switch action {
                        case .increment: choose(index + 1)
                        case .decrement: choose(index - 1)
                        @unknown default: break
                        }
                    }
                HStack(spacing: 44) {
                    moveButton(forward: false)
                    moveButton(forward: true)
                }
            }
        } else {
            HStack(spacing: 6) {
                moveButton(forward: false)
                readout
                moveButton(forward: true)
            }
        }
    }

    private func moveButton(forward: Bool) -> some View {
        Button { choose(index + (forward ? 1 : -1)) } label: {
            Image(systemName: forward ? direction.ledgerForwardChevron : direction.ledgerBackChevron)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 34, height: 34)
                .background(Circle().fill(LedgerPalette.panel))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(forward ? LedgerLocalization.text("下个月") : LedgerLocalization.text("上个月")))
        .disabled(forward ? index == 11 : index == 0)
        .opacity((forward ? index == 11 : index == 0) ? 0.35 : 1)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let last = forecast.months.last,
               let end = calendar.dateInterval(of: .month, for: last.date)?.end {
                Text(LedgerLocalization.format("从今天到 %@，本月只计算剩余日期。",
                    LedgerLocalization.date(end.addingTimeInterval(-1), dateStyle: .medium)))
            }
            if forecast.totals.keys.contains(where: { $0 != money.currency }) ||
                savings.keys.contains(where: { $0 != money.currency }) {
                Text(LedgerLocalization.format("参考汇率 · %@", money.rates.date))
            }
            Text("已扣除关联的预付款。试用结束不计入待扣金额。")
        }
        .font(.footnote).foregroundColor(LedgerPalette.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 5)
    }
}

// The clock runs clockwise in every language. Month names, digits and the
// stepper outside the face still use the app's locale and reading direction.
private struct OrbitDial: View {
    typealias Month = LedgerRenewalYear.Month
    let months: [Month]
    let money: RenewalMoney
    let calendar: Calendar
    let peak: Int?
    let index: Int
    let turn: Int
    let choose: (Int) -> Void
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private let gold = LedgerPalette.rgb(0xFFDFAC)
    private let frost = LedgerPalette.rgb(0xA9CCFF)
    private var month: Month { months[index] }

    var body: some View {
        GeometryReader { geo in
            face(side: min(geo.size.width, geo.size.height))
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("年轮"))
        .accessibilityValue(Text(LedgerLocalization.date(month.date, template: "yMMMM") + " · " +
            money.string(month.totals) + " · " +
            LedgerLocalization.format("%lld 笔预计扣费 · %lld 项试用结束", month.chargeCount, month.trialCount)))
        .accessibilityHint(Text("点按或沿圆环滑动选择月份"))
        .accessibilityAdjustableAction { action in
            switch action {
            case .increment: choose(min(index + 1, 11))
            case .decrement: choose(max(index - 1, 0))
            @unknown default: break
            }
        }
    }

    private func face(side: CGFloat) -> some View {
        let amounts = months.map { money.value($0.totals) }
        let maxValue = peak.flatMap { amounts[$0] } ?? .zero
        let diameter = side * 0.828
        let size = min(side * 0.102, 39)
        return ZStack {
            Image("YearEclipse").resizable().scaledToFill()
                .frame(width: side, height: side)
            Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                .frame(width: side * 0.71, height: side * 0.71)
            ForEach(0..<12, id: \.self) { slot in
                rays(side: side, slot: slot, value: amounts[slot] ?? 0, maximum: maxValue)
            }
            Circle().fill(gold)
                .frame(width: size, height: size)
                .shadow(color: gold.opacity(0.46), radius: 9)
                .offset(y: -diameter / 2)
                .rotationEffect(.degrees(Double(turn) * 30))
            ForEach(0..<12, id: \.self) { slot in
                label(at: slot, side: side)
            }
            center(side: side).environment(\.layoutDirection, direction)
            // Reserve the middle for vertical scrolling on short screens.
            OrbitBand()
                .fill(Color.white.opacity(0.001), style: FillStyle(eoFill: true))
                .contentShape(OrbitBand(), eoFill: true)
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let x = value.location.x - side / 2
                    let y = value.location.y - side / 2
                    guard side > 0, hypot(x, y) >= side * 0.22 else { return }
                    let radians = atan2(Double(x), -Double(y))
                    choose((Int((radians * 6 / .pi).rounded()) + 12) % 12)
                })
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 29, style: .continuous))
    }

    private func rays(side: CGFloat, slot: Int, value: Decimal, maximum: Decimal) -> some View {
        let ratio = maximum > 0 ? CGFloat(NSDecimalNumber(decimal: value / maximum).doubleValue) : 0
        let height = side * (0.009 + ratio * 0.05)
        let ink = slot == peak ? gold : frost
        return Path { path in
            let r = side * 0.289
            if differentiate && slot == peak {
                // An outlined arrowhead still identifies the peak in grayscale.
                path.move(to: CGPoint(x: side * 0.467, y: side / 2 - r))
                path.addLine(to: CGPoint(x: side / 2, y: side / 2 - r - height))
                path.addLine(to: CGPoint(x: side * 0.533, y: side / 2 - r))
                path.closeSubpath()
                return
            }
            for step in -2...2 {
                let a = CGFloat(step) * 0.047
                let h = height * (1 - abs(CGFloat(step)) * 0.12)
                path.move(to: CGPoint(x: side / 2 + sin(a) * r, y: side / 2 - cos(a) * r))
                path.addLine(to: CGPoint(x: side / 2 + sin(a) * (r + h), y: side / 2 - cos(a) * (r + h)))
            }
        }
        .stroke(ink.opacity(value > 0 ? (index == slot ? 1 : 0.84) : 0.35),
                style: StrokeStyle(lineWidth: index == slot ? 2.7 : 1.9, lineCap: .round))
        .rotationEffect(.degrees(Double(slot) * 30))
    }

    private func label(at slot: Int, side: CGFloat) -> some View {
        let angle = CGFloat(slot) * .pi / 6
        let number = calendar.component(.month, from: months[slot].date)
        return Text("\(number)")
            .font(.system(size: min(17, side * 0.047), weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundColor(slot == index ? LedgerPalette.rgb(0x191420) : .white)
            .position(x: side * (0.5 + 0.414 * sin(angle)), y: side * (0.5 - 0.414 * cos(angle)))
    }

    private func center(side: CGFloat) -> some View {
        VStack(spacing: side * 0.014) {
            Text(LedgerLocalization.date(month.date, template: "yMMM"))
                .font(.system(size: side * 0.038, weight: .medium))
                .foregroundColor(Color.white.opacity(0.83))
            Text(verbatim: money.string(month.totals))
                .font(.system(size: side * 0.077, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(.white)
            Text(LedgerLocalization.format("%lld 笔待扣", month.chargeCount))
                .font(.system(size: side * 0.035, weight: .medium))
                .foregroundColor(gold)
        }
        .lineLimit(1).minimumScaleFactor(0.47)
        .frame(width: side * 0.395)
    }
}

private struct OrbitBand: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        path.addEllipse(in: rect.insetBy(dx: rect.width * 0.23, dy: rect.height * 0.23))
        return path
    }
}

private struct OrbitSavings: View {
    let year: LedgerRenewalYear
    let money: RenewalMoney
    @Binding var exclusions: Set<UUID>
    @Environment(\.presentationMode) private var presentation
    @Environment(\.sizeCategory) private var sizeCategory
    @AppStorage("cardHaptics") private var haptics = true

    var body: some View {
        let options = year.options.sorted {
            (money.value($0.totals) ?? -1) > (money.value($1.totals) ?? -1)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("重置") { exclusions.removeAll() }
                    .disabled(exclusions.isEmpty)
                    .frame(minHeight: 44)
                Spacer()
                Button("完成") { presentation.wrappedValue.dismiss() }
                    .font(.headline)
                    .frame(minHeight: 44)
            }
            if !sizeCategory.isAccessibilityCategory { savingsAmount }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if sizeCategory.isAccessibilityCategory { savingsAmount }
                    Text("勾选想停订的项目，查看少花多少钱。试算不会修改账本或取消订阅。")
                        .font(.subheadline)
                        .foregroundColor(LedgerPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 8)
                    if options.isEmpty { Text("没有可试算的周期订阅。") }
                    ForEach(options) { option in
                        row(option)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .padding(.horizontal, 20).padding(.top, 12)
        .foregroundColor(LedgerPalette.ink)
        .accentColor(LedgerPalette.accent)
        .background(LedgerPalette.canvas.ignoresSafeArea())
    }

    private var savingsAmount: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("预计可省").font(.subheadline.weight(.medium)).foregroundColor(LedgerPalette.muted)
            Text(verbatim: money.string(year.savings(excluding: exclusions)))
                .font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.52)
                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func row(_ option: LedgerRenewalYear.Option) -> some View {
        let selected = exclusions.contains(option.id)
        return Button {
            if haptics { LedgerPlatform.selectionFeedback() }
            if selected { exclusions.remove(option.id) } else { exclusions.insert(option.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundColor(selected ? LedgerPalette.accent : LedgerPalette.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: option.subscription.name).font(.headline)
                    Text(verbatim: money.string(option.totals))
                        .font(.subheadline.monospacedDigit()).foregroundColor(LedgerPalette.muted)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(14).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(selected ? LedgerPalette.accentFill : LedgerPalette.panel))
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
