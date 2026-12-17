import SwiftUI
import WidgetKit

private struct OrbitEntry: TimelineEntry {
    let date: Date
    let summary: OrbitWidgetPage?
    init(date: Date, digest: OrbitDigest?) {
        self.date = date
        summary = digest.flatMap { OrbitWidgetPage(digest: $0, at: date) }
    }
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
    private var face: OrbitWidgetFace { OrbitWidgetFace(family: family, entry: entry.summary) }

    @ViewBuilder var body: some View {
        if #available(iOSApplicationExtension 17, *) {
            face.privacySensitive().containerBackground(for: .widget) { face.background }
        } else if #available(iOSApplicationExtension 15, *) {
            face.padding(14).privacySensitive().background(face.background)
        } else {
            face.padding(14).background(face.background)
        }
    }
}

@main
struct OrbidueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Orbidue.Renewals", provider: OrbitProvider()) { entry in OrbitFace(entry: entry) }
            .configurationDisplayName(OrbitWidgetCopy.current.title)
            .description(OrbitWidgetCopy.current.description)
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
