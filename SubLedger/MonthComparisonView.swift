import SwiftUI

/// A comparison is a lens on the open receipt. Its cursor and expanded rows
/// never change the statement's dates, search, export, or ledger.
struct MonthComparisonView: View {
    let index: LedgerMonthComparison
    let statement: LedgerStatement
    let scope: String?
    let subscriptions: [Subscription]
    let payments: [LedgerPayment]
    let onSave: (LedgerPayment) throws -> Void
    let onDelete: (UUID) throws -> Void

    @State private var cursor: Int?
    @State private var wholeMonth: Bool?
    @State private var expanded: UUID?
    @State private var editing: LedgerPayment?
    @Environment(\.sizeCategory) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardHaptics") private var haptics = true

    private var full: Bool { wholeMonth ?? (index.lastDay == index.currentLength) }
    private var large: Bool { size.isAccessibilityCategory || size == .extraExtraExtraLarge }

    var body: some View {
        let report = index.breakdown(through: cursor, fullPrevious: full)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let name = scope {
                    Text(name).font(.headline).foregroundColor(LedgerPalette.ink)
                }
                periodPicker
                ComparisonSummary(index: index, report: report, full: full, onSelect: select)
                notes(report)
                if !report.changes.isEmpty {
                    header
                    changes(report)
                } else {
                    Text("暂无支付或退款记录").foregroundColor(LedgerPalette.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                }
            }
            .frame(maxWidth: 530)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .navigationTitle("月度对比")
        .ledgerInlineTitle()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if report.currentDay != index.lastDay {
                    Button { select(index.lastDay) } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }.accessibilityLabel(Text("回到期末"))
                }
            }
        }
        .sheet(item: $editing) { entry in
            LedgerSheetNavigation {
                PaymentEntryView(payment: entry, selected: nil, subscriptions: subscriptions,
                                 showsCancel: true, payments: payments, onSave: onSave, onDelete: onDelete)
            }
        }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesStatement) { verify(report) }
        #endif
    }

    @ViewBuilder private var periodPicker: some View {
        let mode = Binding(get: { full }, set: { value in
            if value != full && haptics { LedgerPlatform.selectionFeedback() }
            wholeMonth = value
        })
        if large {
            Menu {
                Picker("月度对比", selection: mode) { options }
            } label: {
                HStack {
                    Text(full ? LedgerLocalization.text("上月整月") : LedgerLocalization.text("上月同期"))
                    Image(systemName: "chevron.down")
                }.frame(minHeight: 44)
            }
        } else {
            Picker("月度对比", selection: mode) { options }
                .pickerStyle(SegmentedPickerStyle())
        }
    }

    @ViewBuilder private var options: some View {
        Text("上月同期").tag(false)
        Text("上月整月").tag(true)
    }

    private func select(_ day: Int) {
        let next = min(index.lastDay, max(1, day))
        guard next != (cursor ?? index.lastDay) else { return }
        if haptics { LedgerPlatform.selectionFeedback() }
        cursor = next == index.lastDay ? nil : next
    }

    private func notes(_ report: LedgerMonthComparison.Breakdown) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !report.missing.isEmpty {
                Label(LedgerLocalization.format("缺少汇率 · %@", report.missing.joined(separator: ", ")),
                      systemImage: "exclamationmark.triangle").foregroundColor(LedgerPalette.warning)
            }
            if report.currentCount == 0 || report.previousCount == 0 {
                Text("两段日期都有记录后才会显示差额。")
            }
            if statement.isFiltered { Text("沿用月度账单的筛选条件。") }
            if let value = report.roundingAdjustment {
                Text(LedgerLocalization.format("汇率换算舍入差额 %@", signedChange(value, currency: index.currency)))
            }
            Text("横向拖动查看每天的累计净支出。")
        }
        .font(.footnote)
        .foregroundColor(LedgerPalette.muted)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("按订阅查看").font(.title3.bold()).foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("按金额变化排序，点开可看原始记录。").font(.footnote).foregroundColor(LedgerPalette.muted)
            if statement.showsRateDate || statement.previousRows.contains(where: { $0.currencyCode != index.currency }) {
                Text(LedgerLocalization.format("参考汇率 · %@", statement.rateDate))
                    .font(.footnote.monospacedDigit()).foregroundColor(LedgerPalette.muted)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private func changes(_ report: LedgerMonthComparison.Breakdown) -> some View {
        let records = Dictionary(subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let month = LedgerLocalization.date(index.currentMonth, template: "MMM")
        let previous = LedgerLocalization.date(index.previousMonth, template: "MMM")
        return LazyVStack(spacing: 0) {
            ForEach(report.changes) { change in
                let open = expanded == change.id
                Button {
                    if haptics { LedgerPlatform.selectionFeedback() }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9)) {
                        expanded = open ? nil : change.id
                    }
                } label: {
                    ChangeRow(change: change, currency: index.currency, open: open, large: large, month: month, previous: previous,
                              comparing: report.currentCount > 0 && report.previousCount > 0)
                }
                .buttonStyle(PlainButtonStyle())
                if open {
                    transactionRows(change.currentRows, record: records[change.id])
                    transactionRows(change.previousRows, record: records[change.id])
                }
                if change.id != report.changes.last?.id {
                    Divider().padding(.leading, 16)
                }
            }
        }
        .background(LedgerPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func transactionRows(_ rows: [LedgerPayment], record: Subscription?) -> some View {
        ForEach(rows) { entry in
            Button { editing = entry } label: {
                StatementTransactionRow(payment: entry, subscription: record, showYear: true)
                    .background(LedgerPalette.accentFill.opacity(0.42))
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityHint(Text("编辑支付记录"))
        }
    }

    #if DEBUG
    private func verify(_ report: LedgerMonthComparison.Breakdown) {
        guard report.current == statement.net, report.delta != nil,
              let first = report.changes.first, report.currentCount == statement.rows.count else { return }
        if LedgerSimulatorSmoke.arguments.contains("--compare-detail-smoke") {
            expanded = first.id
            wholeMonth = true
            LedgerSimulatorSmoke.mark("compare", presentation: "expanded")
        } else {
            LedgerSimulatorSmoke.mark("compare")
        }
    }
    #endif
}

private func signedChange(_ value: Decimal, currency: String) -> String {
    (value > 0 ? "+" : "") + LedgerFormatting.amount(value, currencyCode: currency)
}

private struct ChangeRow: View {
    let change: LedgerMonthComparison.Change
    let currency: String
    let open: Bool
    let large: Bool
    let month: String
    let previous: String
    let comparing: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                if large {
                    name
                    amount
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        name
                        Spacer(minLength: 0)
                        amount.layoutPriority(1)
                    }
                }
                Text(subtitle).font(.footnote.monospacedDigit()).foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: open ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.bold)).foregroundColor(LedgerPalette.muted).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16).padding(.vertical, 15)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(change.name).foregroundColor(LedgerPalette.ink).font(.body.weight(.semibold))
            .lineLimit(large ? nil : 2)
    }

    private var amount: some View {
        let value = comparing ? change.delta : (change.currentCount > 0 ? change.current : change.previous)
        return Text(value.map { comparing ? signedChange($0, currency: currency) : money($0) } ?? "—")
            .font(.headline.monospacedDigit()).foregroundColor(LedgerPalette.accent)
            .lineLimit(large ? nil : 1).minimumScaleFactor(0.62)
    }

    private var subtitle: String {
        if change.currentCount == 0 { return LedgerLocalization.text("仅上期有记录") }
        if change.previousCount == 0 { return LedgerLocalization.text("仅此期间有记录") }
        if change.delta == 0 { return LedgerLocalization.text("支出持平") }
        return previous + " " + (change.previous.map(money) ?? "—")
            + "  ·  " + month + " " + (change.current.map(money) ?? "—")
    }

    private func money(_ value: Decimal) -> String {
        LedgerFormatting.amount(value, currencyCode: currency)
    }
}

private enum ComparisonInk {
    static let current = LedgerPalette.rgb(0xFFD59C)
    static let previous = LedgerPalette.rgb(0x9FE6F0)
    static let label = LedgerPalette.rgb(0xDAE3FF)
}

private struct ComparisonSummary: View {
    let index: LedgerMonthComparison
    let report: LedgerMonthComparison.Breakdown
    let full: Bool
    let onSelect: (Int) -> Void

    @Environment(\.sizeCategory) private var size
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceTransparency) private var simple
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("cardHaptics") private var haptics = true
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 37
    @GestureState private var preview: Int? = nil

    // During direct manipulation only the two precomputed series update.
    // Re-rank the subscriptions once on release, never on a display tick.
    private var day: Int { min(preview ?? report.currentDay, index.lastDay) }
    private var priorDay: Int { full ? index.priorLength : min(day, index.priorLength) }
    private var point: LedgerMonthComparison.Point { index.points[day - 1] }
    private var previous: Decimal? { full ? report.previous : point.previous }
    private var hasPrior: Bool { (full ? report.previousCount : point.previousCount) > 0 }
    private var large: Bool { size.isAccessibilityCategory || size == .extraExtraExtraLarge }
    private var difference: String {
        if point.currentCount == 0 || !hasPrior { return "—" }
        guard let a = point.current, let b = previous else { return LedgerLocalization.text("总额暂不可用") }
        return a == b ? LedgerLocalization.text("支出持平") : signedChange(a - b, currency: index.currency)
    }

    var body: some View {
        let now = through(day, in: index.currentMonth)
        let prior = through(priorDay, in: index.previousMonth)
        let a = amount(point.current, recorded: point.currentCount > 0)
        let b = amount(previous, recorded: hasPrior)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(LedgerLocalization.text("净支出变化") + " · " + index.currency)
                    .font(.subheadline.weight(.medium)).foregroundColor(ComparisonInk.label)
                Text(difference)
                    .font(.system(size: amountSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.45).lineLimit(large ? nil : 1)
            }
            .accessibilityElement(children: .combine)
            plot
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("累计净支出"))
                .accessibilityValue(Text([now, a, prior, b, difference].joined(separator: ", ")))
                .accessibilityAdjustableAction { action in
                    switch action {
                    case .increment: onSelect(day + 1)
                    case .decrement: onSelect(day - 1)
                    @unknown default: break
                    }
                }
            if large {
                VStack(alignment: .leading, spacing: 12) {
                    legend(now, amount: a, solid: true)
                    legend(prior, amount: b, solid: false)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    legend(now, amount: a, solid: true)
                    legend(prior, amount: b, solid: false)
                }
            }
        }
        .padding(19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundColor(.white)
        .background(backdrop)
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
    }

    @ViewBuilder private var backdrop: some View {
        ZStack {
            LedgerPalette.rgb(0x141C34)
            if !simple && contrast != .increased {
                RadialGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x48446D), LedgerPalette.rgb(0x202946),
                                                            LedgerPalette.rgb(0x111C34)]),
                               center: .topTrailing, startRadius: 0, endRadius: 360)
                GeometryReader { geometry in
                    Path { path in
                        for i in 0..<8 {
                            let side = CGFloat(i) * 14
                            let box = CGRect(x: geometry.size.width - 124 - side, y: -25 - side / 2,
                                             width: 196 + 2 * side, height: 70 + side)
                            path.addEllipse(in: box)
                        }
                    }
                    .stroke(ComparisonInk.previous.opacity(0.13), lineWidth: 0.65)
                    .rotationEffect(.degrees(-28), anchor: .topTrailing)
                }
                .mask(LinearGradient(gradient: Gradient(colors: [.clear, .clear, .white]),
                                     startPoint: .leading, endPoint: .trailing))
            }
        }.accessibilityHidden(true)
    }

    private var plot: some View {
        let series = ComparisonPlot(index: index, full: full, day: day, previousDay: priorDay,
                                    hasCurrent: point.currentCount > 0, hasPrior: hasPrior)
        return GeometryReader { geometry in
            series
                .environment(\.layoutDirection, .leftToRight)
                .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
                .contentShape(Rectangle())
                .simultaneousGesture(slide(width: geometry.size.width, days: series.span))
        }.frame(height: 118)
    }

    private func slide(width: CGFloat, days: Int) -> some Gesture {
        func target(_ drag: DragGesture.Value) -> Int? {
            guard abs(drag.translation.width) >= abs(drag.translation.height), width > 20 else { return nil }
            let x = direction == .rightToLeft ? width - drag.location.x : drag.location.x
            let progress = min(1, max(0, (x - 9) / (width - 18)))
            return max(1, min(index.lastDay, Int((progress * CGFloat(days)).rounded())))
        }
        return DragGesture(minimumDistance: 8)
            .updating($preview) { drag, state, _ in
                guard let day = target(drag) else { return }
                if haptics && day != (state ?? report.currentDay) { LedgerPlatform.selectionFeedback() }
                state = day
            }
            .onEnded { drag in
                if let end = target(drag) { onSelect(end) }
            }
    }

    private func through(_ day: Int, in month: Date) -> String {
        var components = LedgerCalendar.current.dateComponents([.year, .month], from: month)
        components.hour = 12
        components.day = day
        let date = LedgerCalendar.current.date(from: components) ?? month
        return LedgerLocalization.format("截至 %@", LedgerLocalization.date(date, template: "yMMMd"))
    }

    private func amount(_ value: Decimal?, recorded: Bool) -> String {
        guard recorded else { return LedgerLocalization.text("暂无记录") }
        return value.map { LedgerFormatting.amount($0, currencyCode: index.currency) } ?? "—"
    }

    private func legend(_ label: String, amount: String, solid: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: solid ? "circle.fill" : "circle")
                    .font(.caption2.bold()).foregroundColor(solid ? ComparisonInk.current : ComparisonInk.previous)
                    .accessibilityHidden(true)
                Text(label).font(.footnote).foregroundColor(ComparisonInk.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(amount).font(.headline.monospacedDigit()).minimumScaleFactor(0.55).lineLimit(large ? nil : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Calendar-day steps avoid suggesting money was paid between transactions.
/// Draw both series in the same physical coordinates, then mirror exactly once.
private struct ComparisonPlot: View {
    let index: LedgerMonthComparison
    let full: Bool
    let day: Int
    let previousDay: Int
    let hasCurrent: Bool
    let hasPrior: Bool

    var span: Int { full ? max(index.priorLength, index.lastDay) : index.lastDay }

    var body: some View {
        let current = index.points.map(\.current)
        let prior = Array(index.priorSeries.prefix(span))
        let values = (current + prior).compactMap { $0 }
        let floorValue = min(0, values.min() ?? 0)
        let ceiling = max(0, values.max() ?? 0)
        return GeometryReader { proxy in
            let axes = Axis(size: proxy.size, lower: floorValue, upper: ceiling, days: span)
            ZStack(alignment: .topLeading) {
                axes.grid().stroke(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 0.7, dash: [2, 4]))
                axes.baseline().stroke(Color.white.opacity(0.38), lineWidth: 0.75)
                if index.points.last?.currentCount != 0 {
                    trace(current, through: day, axes: axes, solid: true)
                }
                if full ? hasPrior : (index.points.last?.previousCount ?? 0) > 0 {
                    trace(prior, through: previousDay, axes: axes, solid: false)
                }
                axes.cursor(day).stroke(Color.white.opacity(0.55), lineWidth: 0.8)
                if hasPrior, let value = prior[previousDay - 1] {
                    Circle().stroke(ComparisonInk.previous, lineWidth: 2)
                        .frame(width: 13, height: 13).position(axes.point(previousDay, value))
                }
                if hasCurrent, let value = current[day - 1] {
                    Circle().fill(ComparisonInk.current).frame(width: 8, height: 8)
                        .shadow(color: ComparisonInk.current.opacity(0.8), radius: 5)
                        .position(axes.point(day, value))
                }
            }
        }
    }

    private func trace(_ data: [Decimal?], through end: Int, axes: Axis, solid: Bool) -> some View {
        let color = solid ? ComparisonInk.current : ComparisonInk.previous
        let style = StrokeStyle(lineWidth: solid ? 2.5 : 1.9, lineCap: .round, lineJoin: .round,
                                dash: solid ? [] : [4, 5])
        let active = axes.line(data, through: end)
        return ZStack {
            if solid {
                active.stroke(color.opacity(0.2), lineWidth: 6).blur(radius: 4)
            }
            if end < data.count {
                axes.line(data, through: data.count).stroke(color.opacity(0.28), style: style)
            }
            active.stroke(color, style: style)
        }
    }

    private struct Axis {
        let size: CGSize
        let lower: Decimal
        let upper: Decimal
        let days: Int
        private var height: CGFloat { max(0, size.height - 20) }

        func point(_ day: Int, _ value: Decimal) -> CGPoint {
            let t = upper == lower ? 0.5 : NSDecimalNumber(decimal: (value - lower) / (upper - lower)).doubleValue
            return CGPoint(x: 9 + max(0, size.width - 18) * CGFloat(day) / CGFloat(days),
                           y: 10 + height * (1 - CGFloat(t)))
        }

        func line(_ values: [Decimal?], through day: Int) -> Path {
            var path = Path()
            var last: Decimal? = 0
            path.move(to: point(0, 0))
            for (i, item) in values.prefix(day).enumerated() {
                if let value = item {
                    if let level = last {
                        path.addLine(to: point(i + 1, level))
                        if value != level { path.addLine(to: point(i + 1, value)) }
                    } else { path.move(to: point(i + 1, value)) }
                }
                last = item
            }
            return path
        }

        func grid() -> Path {
            Path { path in
                for i in 0...4 {
                    let y = 10 + height * CGFloat(i) / 4
                    path.move(to: CGPoint(x: 9, y: y))
                    path.addLine(to: CGPoint(x: size.width - 9, y: y))
                }
            }
        }

        func baseline() -> Path {
            Path { path in
                path.move(to: point(0, 0))
                path.addLine(to: point(days, 0))
            }
        }

        func cursor(_ day: Int) -> Path {
            Path { path in
                let x = point(day, 0).x
                path.move(to: CGPoint(x: x, y: 2))
                path.addLine(to: CGPoint(x: x, y: size.height - 2))
            }
        }
    }
}
