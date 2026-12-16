import SwiftUI

/// The receipt uses the payment's own currency. Only the drawing converts
/// decimals to floating point. Existing refunds and this draft have distinct arcs.
struct RefundReceipt: View {
    let original: LedgerPayment
    let available: Decimal
    let draft: Decimal?
    let invalid: Bool
    @Environment(\.sizeCategory) private var size
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.layoutDirection) private var direction

    private var validAmount: Decimal { invalid ? 0 : min(available, max(0, draft ?? 0)) }
    private var after: Decimal? {
        guard !invalid, (draft ?? 0) <= available else { return nil }
        return available - validAmount
    }
    private var existing: Decimal { original.amount - available }
    private let mint = LedgerPalette.rgb(0x8FE3D9)
    private let gold = LedgerPalette.rgb(0xFFDAA1)
    private let faint = LedgerPalette.rgb(0xCBDAEE)
    private var stacked: Bool { size.isAccessibilityCategory || size == .extraExtraExtraLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(original.subscriptionName).font(.headline).lineLimit(stacked ? nil : 2)
                    Text(LedgerLocalization.text("原付款") + " · " + LedgerLocalization.date(original.date, template: "yMMMd"))
                        .foregroundColor(faint).font(.footnote)
                    Text(price(original.amount))
                        .font(.title.monospacedDigit().weight(.semibold))
                        .minimumScaleFactor(0.58).lineLimit(stacked ? nil : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !stacked {
                    RefundOrbit(credited: fraction(existing), pending: fraction(validAmount), mint: mint, gold: gold)
                        .frame(width: 80, height: 80)
                        .animation(reduce ? nil : .spring(response: 0.38, dampingFraction: 0.88))
                        .accessibilityHidden(true)
                        .environment(\.layoutDirection, .leftToRight)
                        .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
                }
            }
            Rectangle().fill(Color.white.opacity(0.17)).frame(height: 1)
            if stacked {
                VStack(alignment: .leading, spacing: 10) { first; second }
            } else {
                HStack(alignment: .top, spacing: 12) { first; second }
            }
        }
        .foregroundColor(.white)
        .padding(18)
        .background(LinearGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x161B37),
            LedgerPalette.rgb(0x23375B), LedgerPalette.rgb(0x245462)]),
            startPoint: .bottomLeading, endPoint: .topTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var first: some View {
        number(draft == nil ? "已退款" : "可退余额", amount: draft == nil ? existing : available, accent: mint)
    }

    private var second: some View {
        number(draft == nil ? "可退余额" : "保存后可退", amount: after, accent: gold)
    }

    private func number(_ key: LocalizedStringKey, amount: Decimal?, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(key).font(.footnote).foregroundColor(faint)
            Text(amount.map(price) ?? "—").font(.headline.monospacedDigit()).foregroundColor(accent)
                .minimumScaleFactor(0.54).lineLimit(stacked ? nil : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fraction(_ value: Decimal) -> CGFloat {
        guard original.amount > 0 else { return 0 }
        return CGFloat(NSDecimalNumber(decimal: value / original.amount).doubleValue)
    }

    private func price(_ amount: Decimal) -> String {
        LedgerFormatting.amount(amount, currencyCode: original.currencyCode)
    }
}

private struct RefundOrbit: View, Animatable {
    var credited: CGFloat
    var pending: CGFloat
    let mint: Color
    let gold: Color

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(credited, pending) }
        set { credited = newValue.first; pending = newValue.second }
    }

    var body: some View {
        let start = min(1, max(0, credited))
        let end = min(1, max(start, start + pending))
        return ZStack {
            Circle().stroke(Color.white.opacity(0.32), style: StrokeStyle(lineWidth: 3, dash: [1, 4]))
            Circle().inset(by: 8).stroke(Color.white.opacity(0.16), lineWidth: 4)
            Circle().inset(by: 8).trim(from: 0, to: start).stroke(mint, lineWidth: 4)
            Circle().inset(by: 8).trim(from: start, to: end).stroke(gold, lineWidth: 4)
            Circle().fill(gold).frame(width: 8, height: 8).shadow(color: gold, radius: 4)
                .offset(x: 32).rotationEffect(.degrees(Double(end) * 360))
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 23, weight: .medium)).rotationEffect(.degrees(90))
        }
        .rotationEffect(.degrees(-90))
    }
}
