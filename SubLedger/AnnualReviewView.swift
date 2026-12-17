import SwiftUI

/// Unlike Year Orbit, this sheet looks backwards at actual ledger entries.
struct AnnualReviewView: View {
    let snapshot: LedgerSnapshot
    @EnvironmentObject private var book: LedgerRateBook
    @Environment(\.overviewCurrency) private var currency
    @Environment(\.presentationMode) private var presentation
    @State private var request = UUID()
    @State private var report: AnnualReview?
    @State private var selectedYear: Int?

    var body: some View {
        LedgerSheetNavigation {
            ScrollView {
                if let annual = report {
                    AnnualPages(annual: annual)
                        .id(annual.year)
                        .frame(maxWidth: 550)
                        .padding(16)
                        .frame(maxWidth: .infinity)
                        #if DEBUG
                        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--annual-smoke")) {
                            if annual.hasEntries, annual.net != nil, annual.largest != nil, !annual.categories.isEmpty {
                                LedgerSimulatorSmoke.mark("annual-review")
                            }
                        }
                        #endif
                } else {
                    ProgressView().padding(40)
                }
            }
            .background(LedgerPalette.canvas.ignoresSafeArea())
            .navigationTitle(featureText("Year in review", "年度回顾"))
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if let annual = report {
                        Menu {
                            ForEach(annual.years, id: \.self) { year in
                                Button {
                                    selectedYear = year
                                    refresh(year)
                                } label: {
                                    if year == annual.year {
                                        Label(String(year), systemImage: "checkmark")
                                    } else {
                                        Text(verbatim: String(year))
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: String(annual.year)).font(.headline)
                                Image(systemName: "chevron.down").font(.caption)
                            }.frame(minHeight: 44)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { presentation.wrappedValue.dismiss() }
                }
            }
        }
        .onAppear { refresh(selectedYear) }
        .onChange(of: snapshot) { _ in refresh(selectedYear) }
        .onChange(of: currency) { _ in refresh(selectedYear) }
        .onChange(of: book.rates.unitsPerUSD) { _ in refresh(selectedYear) }
        .onChange(of: book.rates.date) { _ in refresh(selectedYear) }
        .onReceive(LedgerPlatform.dateChanges) { _ in refresh(selectedYear) }
        .onDisappear { request = UUID() }
    }

    private func refresh(_ year: Int?) {
        let source = snapshot
        let table = book.rates
        let target = currency
        let token = UUID()
        request = token
        DispatchQueue.global(qos: .userInitiated).async {
            let output = AnnualReview(snapshot: source, year: year, rates: table, currency: target)
            DispatchQueue.main.async {
                guard request == token else { return }
                report = output
            }
        }
    }
}

private struct AnnualPages: View {
    let annual: AnnualReview
    @Environment(\.sizeCategory) private var type
    @Environment(\.layoutDirection) private var direction
    @State private var priceLimit = 4
    @State private var discountLimit = 4

    private var large: Bool { type.isAccessibilityCategory || type == .extraExtraExtraLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            AnnualConstellation(annual: annual)
            if !annual.missing.isEmpty {
                Text(LedgerLocalization.format("缺少汇率 · %@", annual.missing.joined(separator: ", ")))
                    .foregroundColor(LedgerPalette.warning)
            }
            if let first = annual.largest {
                panel {
                    heading(featureText("Largest subscription", "净支出最高的订阅"), "star.fill")
                    pair(first.name, amount: annual.money(first.amount))
                }
            }
            if !annual.categories.isEmpty { categories }
            discounts
            prices
            VStack(alignment: .leading, spacing: 5) {
                Text("实际支出来自你确认的支付和退款记录。")
                if let rate = annual.rateDate { Text(LedgerLocalization.format("参考汇率 · %@", rate)) }
            }
            .font(.footnote).foregroundColor(LedgerPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
        }
        .foregroundColor(LedgerPalette.ink)
    }

    private var categories: some View {
        let maximum = annual.categories.map { abs($0.amount) }.max() ?? 0
        return panel {
            heading(featureText("Spending by category", "分类净支出"), "chart.bar.fill")
            ForEach(annual.categories) { item in
                let fraction = maximum > 0 ? NSDecimalNumber(decimal: abs(item.amount) / maximum).doubleValue : 0
                VStack(alignment: .leading, spacing: 8) {
                    pair(item.category.title, amount: annual.money(item.amount), symbol: item.category.symbol)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(LedgerPalette.accentFill)
                            if fraction > 0 {
                                Capsule().fill(item.amount >= 0 ? LedgerPalette.accent : LedgerPalette.warning)
                                    .frame(width: proxy.size.width * CGFloat(fraction))
                            }
                        }
                    }
                    .frame(height: 5)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private var discounts: some View {
        panel {
            heading(featureText("Savings on paid bills", "已付账单累计节省"), "tag.fill")
            Text(annual.money(annual.savings))
                .font(.system(.title2, design: .rounded).weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            note(featureText("Discounts versus the current base price, by bill year. Only fully paid, linked bills without refunds count.", "按账单年份累计相对当前基础价的折扣。只计已关联、全额支付且未退款的账单。"))
            if !annual.missingSavings.isEmpty {
                Text(LedgerLocalization.format("缺少汇率 · %@", annual.missingSavings.joined(separator: ", ")))
                    .foregroundColor(LedgerPalette.warning)
            }
            ForEach(Array(annual.discounts.prefix(discountLimit))) { saving in
                VStack(alignment: .leading, spacing: 5) {
                    note(LedgerLocalization.date(saving.date))
                    pair(saving.name, amount: LedgerFormatting.amount(saving.amount, currencyCode: saving.currency))
                }
            }
            more(annual.discounts.count - discountLimit) { discountLimit += 12 }
        }
    }

    private var prices: some View {
        panel {
            heading(featureText("Price history", "价格变化"), "arrow.up.arrow.down")
            if annual.prices.isEmpty { note(LedgerLocalization.text("暂无记录")) }
            ForEach(Array(annual.prices.prefix(priceLimit))) { move in
                VStack(alignment: .leading, spacing: 6) {
                    let title = LedgerLocalization.text(move.edited ? "调整订阅价格" : "调价计划")
                    note(LedgerLocalization.date(move.date) + " · " + title)
                    Text(verbatim: move.name).font(.headline)
                    let old = LedgerFormatting.amount(move.from, currencyCode: move.currency)
                    let new = LedgerFormatting.amount(move.to, currencyCode: move.newCurrency)
                    if large {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: old)
                            Image(systemName: "arrow.down")
                            Text(verbatim: new).bold()
                        }
                    } else {
                        HStack(spacing: 8) {
                            Text(verbatim: old)
                            Image(systemName: direction.ledgerForwardChevron).font(.caption)
                            Text(verbatim: new).bold()
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }.accessibilityElement(children: .combine)
            }
            more(annual.prices.count - priceLimit) { priceLimit += 12 }
        }
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.panel))
    }

    private func heading(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.accent)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundColor(LedgerPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func more(_ count: Int, action: @escaping () -> Void) -> some View {
        if count > 0 {
            Button(LedgerLocalization.format("显示更多 · 还有 %lld 项", Int64(count)), action: action)
                .frame(minHeight: 44)
        }
    }

    private func pair(_ name: String, amount: String, symbol: String? = nil) -> some View {
        let label = HStack(spacing: 8) {
            if let symbol = symbol {
                Image(systemName: symbol).frame(width: 24).foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            Text(verbatim: name)
        }
        let value = Text(verbatim: amount).font(.system(.body, design: .rounded).weight(.semibold))
        return Group {
            if large {
                VStack(alignment: .leading, spacing: 6) { label; value }
            } else {
                HStack(spacing: 8) { label; Spacer(minLength: 0); value.layoutPriority(1) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private extension AnnualReview {
    func money(_ value: Decimal?) -> String {
        value.map { LedgerFormatting.amount($0, currencyCode: currency) } ?? "—"
    }
}

/// Each light represents one month. A hollow circle is a missing entry,
/// a filled star is a month with transactions, even when the net is zero.
private struct AnnualConstellation: View {
    let annual: AnnualReview
    @Environment(\.layoutDirection) private var direction
    @Environment(\.sizeCategory) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var month: Int?
    @GestureState private var dragging: Int?
    private var index: Int { dragging ?? month ?? annual.peak ?? annual.recordedMonths.min() ?? 0 }
    private var large: Bool { type.isAccessibilityCategory || type == .extraExtraExtraLarge }
    private var monthLabel: String {
        let date = LedgerCalendar.current.date(from: DateComponents(year: annual.year, month: index + 1, day: 1))
        return date.map { LedgerLocalization.date($0, template: "MMM") } ?? String(index + 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(annual.year) + "  ·  " + LedgerLocalization.text("净支出") + "  ·  " + annual.currency)
                .font(.subheadline.weight(.semibold))
            Text(annual.hasEntries ? annual.money(annual.net) : LedgerLocalization.text("暂无记录"))
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            if !annual.hasEntries {
                Text("实际支出来自你确认的支付和退款记录。")
                    .font(.body).padding(.top, 30)
            } else {
                if large {
                    VStack(alignment: .leading, spacing: 12) { cash }
                } else {
                    HStack(alignment: .top, spacing: 24) { cash }
                }
                sky
                monthReader
            }
        }
        .foregroundColor(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(backdrop)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    @ViewBuilder private var cash: some View {
        metric("已支付", annual.paid)
        metric("已退款", annual.refunded)
    }

    private func metric(_ title: String, _ amount: Decimal?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(LedgerLocalization.text(title)).font(.caption)
            Text(annual.money(amount)).font(.system(.subheadline, design: .rounded).weight(.semibold))
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var backdrop: some View {
        ZStack(alignment: .topTrailing) {
            RadialGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x464581), LedgerPalette.rgb(0x20244C),
                                                        LedgerPalette.rgb(0x0A1024)]),
                           center: .topTrailing, startRadius: 0, endRadius: 360)
            if !large && contrast != .increased {
                ZStack {
                    Ellipse().stroke(Color.white.opacity(0.28), lineWidth: 0.8).frame(width: 211, height: 52)
                    Circle().fill(LinearGradient(gradient: Gradient(colors: [
                        LedgerPalette.rgb(0xFFD9AC), LedgerPalette.rgb(0x9B80D0), LedgerPalette.rgb(0x1D2453),
                        LedgerPalette.rgb(0x0E1732)
                    ]), startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 114, height: 114)
                    Ellipse().trim(from: 0, to: 0.5)
                        .stroke(Color.white.opacity(0.46), lineWidth: 1).frame(width: 211, height: 52)
                }
                .rotationEffect(.degrees(-28))
                .frame(width: 48, height: 56)
                .opacity(0.72)
            }
        }.accessibilityHidden(true)
    }

    private var sky: some View {
        GeometryReader { geometry in
            AnnualSky(months: annual.months, selected: index)
                .environment(\.layoutDirection, .leftToRight)
                .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
                .contentShape(Rectangle())
                .simultaneousGesture(slide(width: geometry.size.width))
        }
        .frame(height: 106)
        .accessibilityHidden(true)
    }

    private func slide(width: CGFloat) -> some Gesture {
        func target(_ drag: DragGesture.Value) -> Int? {
            guard abs(drag.translation.width) >= abs(drag.translation.height), width > 20 else { return nil }
            let x = direction == .rightToLeft ? width - drag.location.x : drag.location.x
            let fraction = min(1, max(0, (x - 10) / (width - 20)))
            return Int((fraction * 11).rounded())
        }
        return DragGesture(minimumDistance: 8)
            .updating($dragging) { drag, state, _ in
                if let point = target(drag) { state = point }
            }.onEnded { drag in
                if let point = target(drag) { month = point }
            }
    }

    private var monthReader: some View {
        let label = annual.peak == index ? LedgerLocalization.text("最高月份") + " · " + monthLabel : monthLabel
        let amount = annual.recordedMonths.contains(index) ?
            annual.money(annual.months[index]) : LedgerLocalization.text("暂无记录")
        return HStack(spacing: 0) {
            Button { select(index - 1) } label: {
                Image(systemName: direction.ledgerBackChevron).frame(width: 44, height: 44)
            }.disabled(index == 0)
            VStack(spacing: 3) {
                Text(label).font(.caption)
                Text(amount).font(.headline)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            Button { select(index + 1) } label: {
                Image(systemName: direction.ledgerForwardChevron).frame(width: 44, height: 44)
            }.disabled(index >= 11)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(amount))
        .accessibilityAdjustableAction { action in
            switch action {
            case .increment: select(index + 1)
            case .decrement: select(index - 1)
            @unknown default: break
            }
        }
    }

    private func select(_ position: Int) {
        guard annual.months.indices.contains(position) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { month = position }
    }
}

private struct AnnualSky: View {
    let months: [Decimal?]
    let selected: Int

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let points = coordinates(size)
            let chosen = points[selected]
            ZStack {
                Path { path in
                    for i in 0..<45 {
                        let x = CGFloat((i * 193 + 53) % 241) / 241 * size.width
                        let y = CGFloat((i * i * 79 + 13) % 157) / 157 * size.height
                        let dot: CGFloat = i % 4 == 0 ? 1.7 : 1.1
                        path.addEllipse(in: CGRect(x: x, y: y, width: dot, height: dot))
                    }
                }.fill(Color.white.opacity(0.43))
                Path { path in
                    for index in points.indices where index > 0 {
                        path.move(to: points[index - 1])
                        path.addLine(to: points[index])
                    }
                }.stroke(Color.white.opacity(0.24), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                Path { path in
                    for index in points.indices where index > 0 && months[index] != nil && months[index - 1] != nil {
                        path.move(to: points[index - 1])
                        path.addLine(to: points[index])
                    }
                }.stroke(Color.white, lineWidth: 1.5)
                ForEach(points.indices, id: \.self) { i in
                    Circle().fill(months[i] == nil ? LedgerPalette.rgb(0x171D40) : .white)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1))
                        .position(points[i])
                }
                Circle().stroke(LedgerPalette.rgb(0xFFD590), lineWidth: 2)
                    .frame(width: 16, height: 16).position(chosen)
            }
        }
    }

    private func coordinates(_ size: CGSize) -> [CGPoint] {
        let values = months.map { NSDecimalNumber(decimal: $0 ?? 0).doubleValue }
        let ceiling = max(values.max() ?? 0, 0)
        let floor = min(values.min() ?? 0, 0)
        return values.enumerated().map { index, value in
            let ratio = ceiling > floor ? (ceiling - value) / (ceiling - floor) : 0.5
            return CGPoint(x: 10 + CGFloat(index) / 11 * max(0, size.width - 20),
                           y: 12 + CGFloat(ratio) * max(0, size.height - 24))
        }
    }
}
