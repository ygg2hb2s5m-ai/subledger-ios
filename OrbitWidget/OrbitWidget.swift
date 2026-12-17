import SwiftUI
import WidgetKit

private struct OrbitEntry: TimelineEntry {
    let date: Date
    let digest: OrbitDigest?
    var page: OrbitDigest.Page? { digest?.page(on: date, zone: .current) }
}

private struct OrbitProvider: TimelineProvider {
    func placeholder(in context: Context) -> OrbitEntry { OrbitEntry(date: Date(), digest: nil) }
    private func load() -> OrbitDigest? {
        guard let url = OrbitDigest.url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OrbitDigest.self, from: data)
    }
    func getSnapshot(in context: Context, completion: @escaping (OrbitEntry) -> Void) {
        completion(OrbitEntry(date: Date(), digest: context.isPreview ? nil : load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<OrbitEntry>) -> Void) {
        let now = Date()
        guard let digest = load(), digest.page(on: now, zone: .current) != nil else {
            completion(Timeline(entries: [OrbitEntry(date: now, digest: nil)], policy: .never))
            return
        }
        let future = digest.pages.filter { $0.day > now }.map { OrbitEntry(date: $0.day, digest: digest) }
        let entries = [OrbitEntry(date: now, digest: digest)] + future + [OrbitEntry(date: digest.expires, digest: nil)]
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private struct OrbitFace: View {
    @Environment(\.widgetFamily) private var family
    let entry: OrbitEntry
    private var chinese: Bool { Locale.preferredLanguages.first?.hasPrefix("zh") == true }
    private var background: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(gradient: Gradient(colors: [Color(red: 0.19, green: 0.20, blue: 0.37),
                Color(red: 0.06, green: 0.06, blue: 0.13)]), startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                Ellipse().stroke(Color.white.opacity(0.22), lineWidth: 0.8).frame(width: 112, height: 52)
                Ellipse().stroke(Color.white.opacity(0.12), lineWidth: 0.8).frame(width: 154, height: 76)
                Circle().fill(Color(red: 1, green: 0.84, blue: 0.6)).frame(width: 7, height: 7).offset(x: -34, y: 20)
            }.rotationEffect(.degrees(-34)).frame(width: 18, height: 20)
        }
    }

    @ViewBuilder private var content: some View {
        if let digest = entry.digest, let page = entry.page {
            VStack(alignment: .leading, spacing: family == .systemLarge ? 11 : 4) {
                Text(page.month).font(.caption.weight(.medium)).foregroundColor(.white.opacity(0.84))
                Text(page.forecast).font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                if let balance = page.available, family != .systemSmall {
                    Text(digest.balance + "  " + balance).font(.caption).foregroundColor(Color(red: 0.65, green: 0.90, blue: 0.88))
                }
                Spacer(minLength: 2)
                if page.bills.isEmpty {
                    Text(digest.empty).font(.caption).lineLimit(2)
                } else if family == .systemSmall, let bill = page.bills.first {
                    Text(bill.when + "  ·  " + digest.next).font(.caption2).opacity(0.8)
                    Text(bill.name).font(.caption.bold())
                    Text(bill.amount).font(.caption.monospacedDigit())
                } else {
                    if family == .systemLarge {
                        Text(digest.next).font(.headline)
                    }
                    ForEach(0..<min(page.bills.count, family == .systemLarge ? 5 : 2), id: \.self) { i in
                        let bill = page.bills[i]
                        HStack {
                            Text(bill.when).font(.caption2).opacity(0.78)
                            Text(bill.name).font(.caption.weight(.medium))
                            Spacer(minLength: 2)
                            Text(bill.amount).font(.caption.weight(.semibold).monospacedDigit()).layoutPriority(1)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            .environment(\.layoutDirection, digest.rtl ? .rightToLeft : .leftToRight)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "sparkles").font(.title2)
                Text(chinese ? "星回" : "Orbidue").font(.headline)
                Text(chinese ? "打开星回，在设置中启用或刷新小组件。" : "Open Orbidue to enable or refresh widgets in Settings.")
                    .font(.caption).lineLimit(4)
            }
        }
    }

    private var face: some View {
        content.foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.65)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder var body: some View {
        if #available(iOSApplicationExtension 17, *) {
            face.privacySensitive().containerBackground(for: .widget) { background }
        } else if #available(iOSApplicationExtension 15, *) {
            face.padding(14).privacySensitive().background(background)
        } else {
            face.padding(14).background(background)
        }
    }
}

@main
struct OrbidueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Orbidue.Renewals", provider: OrbitProvider()) { entry in OrbitFace(entry: entry) }
            .configurationDisplayName(Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "星回 · 近期扣费" : "Orbidue · Renewals")
            .description(Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "本月计划支出、预算余额与近期扣费。" : "Monthly forecast, budget left and upcoming bills.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
