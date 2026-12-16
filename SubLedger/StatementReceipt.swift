import SwiftUI

/// The summary is based on the same immutable set of transactions as the export.
/// No line in the receipt is derived from a subscription's current list price.
struct StatementReceipt: View {
    let statement: LedgerStatement
    let scope: String?
    let onStep: (Int) -> Void
    let onCompare: () -> Void
    @Environment(\.layoutDirection) private var direction
    @Environment(\.sizeCategory) private var sizeCategory
    @ScaledMetric(relativeTo: .largeTitle) private var priceSize: CGFloat = 42

    private var stacks: Bool {
        sizeCategory.isAccessibilityCategory || sizeCategory == .extraExtraExtraLarge
    }

    var body: some View {
        let total = statement.net.map(money)
        let needsFullWidth = stacks || (total?.count ?? 0) > 13
        return VStack(spacing: 0) {
            balance(total)
                .padding(.trailing, needsFullWidth ? 0 : 100)
                .padding(.horizontal, 20)
                .padding(.vertical, 19)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StatementSky(date: statement.month).opacity(needsFullWidth ? 0.18 : 1).accessibilityHidden(true))
            tearLine
            subtotals
                .padding(.vertical, 15)
                .padding(.horizontal, 20)
            if statement.canCompare {
                Button(action: onCompare) {
                    HStack(spacing: 8) {
                        Image(systemName: "chart.bar.fill").accessibilityHidden(true)
                        Text("月度对比")
                        Image(systemName: direction.ledgerForwardChevron).font(.caption2.bold()).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.rgb(0xE3E9FF))
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.white.opacity(0.08))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .foregroundColor(.white)
        .background(LedgerPalette.rgb(0x191F3A))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 18).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > abs(value.translation.height) * 1.35,
                  abs(dx) > 54 || (abs(dx) > 24 && dx * value.predictedEndTranslation.width > 3600) else { return }
            onStep((dx < 0) == (direction == .leftToRight) ? 1 : -1)
        })
    }

    private func balance(_ total: String?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let name = scope {
                Text(name).font(.headline).lineLimit(2)
            }
            Text(LedgerLocalization.text("净支出") + " · " + statement.currency)
                .font(.subheadline.weight(.medium))
                .foregroundColor(LedgerPalette.rgb(0xDBE2FF))
            if let total = total {
                Text(total)
                    .font(.system(size: priceSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(stacks ? 2 : 1)
                    .minimumScaleFactor(0.45)
                    .shadow(color: .black.opacity(0.26), radius: 5)
            } else {
                Text(statement.hasEntries ? LedgerLocalization.text("总额暂不可用") : LedgerLocalization.text("暂无记录"))
                    .font(.title2.bold())
                    .padding(.vertical, 6)
            }
            if let prior = statement.previousNet {
                Text(LedgerLocalization.text("上月整月净支出") + "  " + money(prior))
                    .font(.footnote.monospacedDigit())
                    .foregroundColor(LedgerPalette.rgb(0xD5DCF8))
            } else {
                Text(LedgerLocalization.format("共 %lld 笔", statement.rows.count))
                    .font(.footnote.monospacedDigit())
                    .foregroundColor(LedgerPalette.rgb(0xD5DCF8))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tearLine: some View {
        ZStack {
            GeometryReader { geo in
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 0))
                    path.addLine(to: CGPoint(x: geo.size.width, y: 0))
                }
                .stroke(Color.white.opacity(0.29), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            .frame(height: 0)
            .padding(.horizontal, 12)
            HStack {
                Circle().frame(width: 15, height: 15)
                Spacer()
                Circle().frame(width: 15, height: 15)
            }
            .padding(.horizontal, -7.5)
            .foregroundColor(LedgerPalette.canvas)
        }
        .frame(height: 1)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var subtotals: some View {
        if stacks {
            VStack(alignment: .leading, spacing: 15) { paid; refunded }
        } else {
            HStack(alignment: .top, spacing: 15) { paid; refunded }
        }
    }

    private var paid: some View {
        amountColumn("已支付", amount: statement.paid, symbol: "arrow.up.right",
                     color: LedgerPalette.rgb(0xF6CE92))
    }

    private var refunded: some View {
        amountColumn("已退款", amount: statement.refunded, symbol: "arrow.down.left",
                     color: LedgerPalette.rgb(0x86DFD0))
    }

    private func amountColumn(_ label: LocalizedStringKey, amount: Decimal?, symbol: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.caption.weight(.bold)).foregroundColor(color)
                    .accessibilityHidden(true)
                Text(label).foregroundColor(LedgerPalette.rgb(0xD5DCF8)).font(.footnote)
            }
            Text(amount.map(money) ?? "—")
                .font(.headline.monospacedDigit())
                .lineLimit(stacks ? nil : 1)
                .minimumScaleFactor(0.58)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func money(_ amount: Decimal) -> String {
        LedgerFormatting.amount(amount, currencyCode: statement.currency)
    }
}

// A still orbital engraving: the gold marker advances on the same ellipse
// as the month selector. It does not imply a monetary scale.
private struct StatementSky: View {
    let date: Date?
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            // Keep all twelve points of the tilted ellipse inside the ticket,
            // including the glow at its high and low points in June and December.
            let size = min(width * 0.53, geometry.size.height * 1.48)
            ZStack {
                RadialGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x61558A), LedgerPalette.rgb(0x2B335F),
                                                            LedgerPalette.rgb(0x191F3A)]),
                               center: UnitPoint(x: 0.9, y: 0.16), startRadius: 0, endRadius: size * 0.87)
                chart(size: size)
                    .position(x: width * 0.795, y: geometry.size.height * 0.5)
            }
            .frame(width: width, height: geometry.size.height)
            .clipped()
            .opacity(contrast == .increased ? 0.52 : 1)
        }
        // SwiftUI mirrors position and offset in RTL. Draw the complete
        // engraving in a single coordinate space, then reflect it just once.
        .environment(\.layoutDirection, .leftToRight)
        .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
    }

    private func chart(size: CGFloat) -> some View {
        let month = date.map { LedgerCalendar.current.component(.month, from: $0) } ?? 1
        let turn = (Double(month - 1) / 12) * 2 * Double.pi
        let gold = LedgerPalette.rgb(0xFFD9A1)
        return ZStack {
            ForEach(0..<10, id: \.self) { slot in
                let diameter = size * (0.36 + CGFloat(slot) * 0.085)
                Ellipse()
                    .stroke(Color.white.opacity(slot == 4 ? 0.64 : 0.22), lineWidth: slot == 4 ? 1 : 0.6)
                    .frame(width: diameter, height: diameter * 0.47)
            }
            ForEach(0..<12, id: \.self) { tick in
                let theta = Double(tick) / 6 * Double.pi
                Circle().fill(Color.white.opacity(0.85)).frame(width: 2, height: 2)
                    .offset(x: size * 0.35 * CGFloat(cos(theta)), y: size * 0.1645 * CGFloat(sin(theta)))
            }
            Circle().fill(gold).frame(width: 9, height: 9)
                .shadow(color: gold, radius: 5)
                .offset(x: size * 0.35 * CGFloat(cos(turn)), y: size * 0.1645 * CGFloat(sin(turn)))
            ZStack {
                Circle().fill(gold.opacity(0.22)).frame(width: 26, height: 26)
                Circle().fill(gold).frame(width: 12, height: 12)
                    .shadow(color: gold, radius: 6)
            }
        }
        .rotationEffect(.degrees(-37))
    }
}
