import Foundation

/// Only presentation data is shared with the extension. Never copy ledger IDs,
/// full backups, notes, payment details or artwork to the App Group.
struct OrbitDigest: Codable, Equatable {
    struct Bill: Codable, Equatable {
        let name: String
        let amount: String
        let when: String
    }
    struct Page: Codable, Equatable {
        let day: Date
        let month: String
        let forecast: String
        let available: String?
        let bills: [Bill]
    }

    let zone: String
    let expires: Date
    let pages: [Page]
    let next: String
    let balance: String
    let empty: String
    let rtl: Bool

    func page(on date: Date, zone: TimeZone) -> Page? {
        guard self.zone == zone.identifier, date < expires else { return nil }
        return pages.last { $0.day <= date }
    }

    static var url: URL? {
        #if os(iOS)
        guard let group = Bundle.main.object(forInfoDictionaryKey: "OrbitGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("orbit-digest-v1.json")
        #else
        return nil
        #endif
    }
}
