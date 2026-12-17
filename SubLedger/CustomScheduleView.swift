import SwiftUI

/// Drafts stay here until Done. The subscription editor owns the final save.
struct CustomScheduleView: View {
    let plan: Subscription
    @Binding var customSchedule: LedgerCustomSchedule?
    @Environment(\.presentationMode) private var presentation
    @Environment(\.sizeCategory) private var size
    @State private var kind: LedgerCustomSchedule.Kind
    @State private var spacing: String
    @State private var months: Set<Int>
    @State private var dates: Set<BillingDay>
    @State private var dateToAdd: Date
    @State private var changesCycle: Bool
    @State private var transitionDate: Date
    @State private var transitionCycle: BillingCycle
    @State private var confirmDiscard = false
    @State private var today = Date()

    private var calendar: Calendar { LedgerCalendar.current }

    init(plan: Subscription, customSchedule: Binding<LedgerCustomSchedule?>) {
        self.plan = plan
        _customSchedule = customSchedule
        let cal = LedgerCalendar.current
        let anchor = plan.renewalDate
        let schedule = customSchedule.wrappedValue
        let first = BillingDay(anchor, calendar: cal)
        let start = max(anchor, cal.startOfDay(for: Date()))
        let following = cal.date(byAdding: .day, value: 1, to: start) ?? start
        let next = plan.nextRenewal(on: following, calendar: cal) ?? following
        _kind = State(initialValue: schedule?.kind ?? .standard)
        _spacing = State(initialValue: String(schedule?.interval ?? 10))
        _months = State(initialValue: Set(schedule?.months ?? [first.month]))
        _dates = State(initialValue: Set(schedule?.dates ?? [first]))
        _dateToAdd = State(initialValue: next)
        _changesCycle = State(initialValue: schedule?.transition != nil)
        _transitionDate = State(initialValue: schedule?.transition?.effectiveOn.date(in: cal) ?? next)
        _transitionCycle = State(initialValue: schedule?.transition?.cycle ?? (plan.cycle == .yearly ? .monthly : .yearly))
    }

    private var draft: Subscription {
        var value = plan
        var rule = LedgerCustomSchedule(kind: kind)
        switch kind {
        case .standard: break
        case .dayInterval, .monthInterval: rule.interval = interval
        case .selectedMonths: rule.months = months.sorted()
        case .dates: rule.dates = orderedDates
        }
        if changesCycle {
            rule.transition = .init(effectiveOn: BillingDay(transitionDate, calendar: calendar), cycle: transitionCycle)
        }
        value.customSchedule = kind == .standard && !changesCycle ? nil : rule
        return value
    }

    private var orderedDates: [BillingDay] {
        dates.sorted { ($0.year, $0.month, $0.day) < ($1.year, $1.month, $1.day) }
    }

    private var interval: Int? {
        let digits = spacing.compactMap(\.wholeNumberValue)
        guard digits.count == spacing.count, (1...4).contains(digits.count) else { return nil }
        return Int(digits.map(String.init).joined())
    }

    private var range: ClosedRange<Int> {
        kind == .dayInterval ? LedgerCustomSchedule.dayRange : LedgerCustomSchedule.monthRange
    }

    var body: some View {
        let preview = draft
        let valid = preview.hasValidCustomSchedule
        let dirty = preview.customSchedule != customSchedule
        return Form {
            Section(footer: Text(explanation)) {
                Picker("扣费周期", selection: $kind) {
                    ForEach(LedgerCustomSchedule.Kind.allCases, id: \.self) { choice in
                        Text(label(for: choice)).tag(choice)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                if kind == .dayInterval || kind == .monthInterval {
                    intervalPicker
                } else if kind == .selectedMonths {
                    monthGrid
                }
            }
            if kind == .dates { datesSection }
            switchSection
            if valid {
                charges(preview)
            } else {
                Text(issue).foregroundColor(LedgerPalette.warning)
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if preview.customSchedule != nil {
                Button(featureText("Use the standard cycle", "恢复常规周期")) {
                    changesCycle = false
                    kind = .standard
                }
            }
        }
        .navigationTitle(featureText("Custom schedule", "自定义周期"))
        .ledgerInlineTitle()
        .navigationBarBackButtonHidden(dirty)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if dirty { Button("取消") { confirmDiscard = true } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    customSchedule = preview.customSchedule
                    presentation.wrappedValue.dismiss()
                }
                .disabled(!valid)
                .font(.body.bold())
            }
        }
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .alert(isPresented: $confirmDiscard) {
            Alert(title: Text("放弃未保存的修改？"),
                  primaryButton: .destructive(Text("放弃修改")) { presentation.wrappedValue.dismiss() },
                  secondaryButton: .cancel(Text("继续编辑")))
        }
    }

    private func label(for item: LedgerCustomSchedule.Kind) -> String {
        switch item {
        case .standard: return plan.cycle.title
        case .dayInterval: return featureText("Every N days", "按天间隔")
        case .monthInterval: return featureText("Every N months", "按月间隔")
        case .selectedMonths: return featureText("Selected months", "指定月份")
        case .dates: return featureText("Specific dates", "指定日期")
        }
    }

    private var explanation: String {
        let anchor = LedgerLocalization.date(plan.renewalDate)
        switch kind {
        case .standard, .dayInterval:
            return LedgerLocalization.format("从 %@ 起", anchor)
        case .monthInterval, .selectedMonths:
            return LedgerLocalization.format("从 %@ 起", anchor) + " · " +
                featureText("Shorter months use the last day, then return to the original day.",
                            "短月份按月末扣费，之后恢复原定日期。")
        case .dates:
            return featureText("Only the dates in this list are billed. The list does not repeat.",
                               "仅在列出的日期扣费，不会重复。")
        }
    }

    private var intervalPicker: some View {
        let title = kind == .dayInterval ? featureText("Days", "间隔天数") : featureText("Months", "间隔月数")
        let step = Binding<Int>(
            get: { min(range.upperBound, max(1, interval ?? 1)) },
            set: { spacing = String($0) }
        )
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                TextField("1–\(range.upperBound)", text: $spacing)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .accessibilityLabel(Text(title))
                    .frame(minWidth: 72)
                Stepper(title, value: step, in: range).labelsHidden()
            }
            if kind == .dayInterval {
                HStack(spacing: 10) {
                    ForEach([10, 28, 45], id: \.self) { value in
                        Button {
                            spacing = String(value)
                        } label: {
                            Text(LedgerLocalization.format("%lld 天", value))
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(interval == value ? LedgerPalette.accentFill : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .accessibilityAddTraits(interval == value ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.vertical, 5)
    }

    private var monthGrid: some View {
        let short = calendar.shortMonthSymbols
        let full = calendar.monthSymbols
        let minimum: CGFloat = size.isAccessibilityCategory ? 118 : 64
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 6)], spacing: 6) {
            ForEach(1...12, id: \.self) { month in
                let selected = months.contains(month)
                Button {
                    if selected { months.remove(month) } else { months.insert(month) }
                } label: {
                    VStack(spacing: 3) {
                        Text(short[month - 1]).font(.subheadline.weight(.medium))
                        Circle().fill(selected ? LedgerPalette.accent : Color.clear)
                            .frame(width: 5, height: 5)
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(selected ? LedgerPalette.accentFill : LedgerPalette.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text(full[month - 1]))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }

    private var datesSection: some View {
        let day = BillingDay(dateToAdd, calendar: calendar)
        let full = dates.count >= LedgerCustomSchedule.dateLimit
        return Section(header: Text("计划扣费日期")) {
            ForEach(orderedDates, id: \.self) { date in
                let label = date.date(in: calendar).map { LedgerLocalization.date($0) } ?? date.isoString
                HStack {
                    Text(label)
                    Spacer()
                    Button { dates.remove(date) } label: {
                        Image(systemName: "minus.circle").foregroundColor(.red)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityLabel(Text(LedgerLocalization.text("删除") + " " + label))
                }
            }
            if !full {
                DatePicker("扣费日期", selection: $dateToAdd, in: plan.renewalDate..., displayedComponents: .date)
                Button {
                    dates.insert(day)
                    if let next = calendar.date(byAdding: .day, value: 1, to: dateToAdd) { dateToAdd = next }
                } label: {
                    Label(featureText("Add date", "添加日期"), systemImage: "plus.circle.fill")
                }
                .disabled(dates.contains(day))
            } else {
                Text(featureText("This list can hold up to 96 dates.", "最多可添加 96 个日期。"))
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
    }

    private var switchSection: some View {
        Section(footer: Text(changesCycle ? featureText(
            "The new cycle starts with a charge on this date. Set any new price in Price schedule.",
            "新周期从生效日当天开始扣费。价格变化请在调价计划中设置。") : "")) {
            Toggle(featureText("Switch cycle on a date", "按日期切换周期"), isOn: $changesCycle)
            if changesCycle {
                DatePicker("生效日期", selection: $transitionDate, displayedComponents: .date)
                Picker(featureText("New cycle", "新周期"), selection: $transitionCycle) {
                    ForEach(BillingCycle.allCases.filter { $0 != .once }) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(MenuPickerStyle())
            }
        }
    }

    private var issue: String {
        if (kind == .dayInterval || kind == .monthInterval) && !range.contains(interval ?? 0) {
            return featureText("Enter an interval in this range", "请输入范围内的间隔") + " 1–\(range.upperBound)"
        }
        if kind == .selectedMonths && months.isEmpty {
            return featureText("Choose at least one month.", "请至少选择一个月份。")
        }
        if kind == .dates {
            if dates.isEmpty { return featureText("Add at least one date.", "请至少添加一个日期。") }
            if orderedDates.first?.isoString ?? "" < plan.renewalDateText {
                return featureText("Remove dates before the first billing day.", "请移除首次扣费日之前的日期。")
            }
        }
        return featureText("The switch must follow the first billing day and any dates you listed.",
                           "切换日应晚于首次扣费日和所有指定日期。")
    }

    private func charges(_ draft: Subscription) -> some View {
        let dates = LedgerDraftSchedule.charges(for: draft, on: today, calendar: calendar)
        return Section(header: Text("接下来的扣费日期"),
                       footer: Text("保存订阅后生效，已记录的付款和退款不受影响。")) {
            if dates.isEmpty {
                Text("没有计划扣费").foregroundColor(.secondary)
            } else {
                ForEach(dates, id: \.self) { date in Text(LedgerLocalization.date(date)) }
            }
        }
    }
}
