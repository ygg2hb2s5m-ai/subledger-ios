import SwiftUI

/// Keep the two routes separate. The date jumps to Calendar, and the charge
/// leads to the corresponding card, even for a past or archived subscription.
struct SpendOrbitBills: View {
    let entries: [LedgerSpendMix.Entry]
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void

    @Environment(\.layoutDirection) private var direction
    @Environment(\.sizeCategory) private var sizeCategory

    private var stacked: Bool {
        sizeCategory.isAccessibilityCategory || [.extraExtraLarge, .extraExtraExtraLarge].contains(sizeCategory)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(entries) { bill in
                line(bill)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            }
        }
        .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(LedgerPalette.panel))
    }

    private func line(_ entry: LedgerSpendMix.Entry) -> some View {
        let charge = entry.event
        let subscription = charge.subscription
        let price = LedgerFormatting.amount(entry.amount, currencyCode: entry.currencyCode)
        let date = Button { onCalendar(charge.date) } label: {
            Text(LedgerLocalization.date(charge.date, template: "MMMd"))
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundColor(LedgerPalette.accent)
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(LedgerPalette.accentFill))
        }
        .accessibilityLabel(Text(LedgerLocalization.date(charge.date, dateStyle: .long)))
        .accessibilityHint(Text("查看当天账单"))
        let card = Button { onSubscription(subscription) } label: {
            HStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(subscription.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(stacked ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        Circle().fill(subscription.category.orbitInk)
                            .frame(width: 7, height: 7)
                        Text(subscription.category.title)
                    }
                    .foregroundColor(LedgerPalette.muted)
                    .font(.caption)
                    if stacked { Text(price).font(.headline.monospacedDigit()) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                if !stacked {
                    Text(price)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .minimumScaleFactor(0.72)
                        .lineLimit(2)
                }
                Image(systemName: direction.ledgerForwardChevron)
                    .font(.caption.weight(.bold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(subscription.name + " · " + subscription.category.title))
        .accessibilityValue(Text(price))
        .accessibilityHint(Text("查看订阅详情"))
        return Group {
            if stacked {
                VStack(alignment: .leading, spacing: 8) { date; card }
            } else {
                HStack(spacing: 10) { date; card }
            }
        }
        .buttonStyle(LedgerCapsulePressStyle())
    }
}
