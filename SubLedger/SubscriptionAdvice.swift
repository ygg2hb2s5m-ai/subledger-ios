import Foundation

/// Only statements supplied by the owner. No device usage is collected.
struct SubscriptionAdvice: Codable, Equatable {
    enum Usage: String, Codable, CaseIterable, Identifiable {
        case often, occasionally, rarely, unused
        var id: String { rawValue }
    }

    var usage: Usage?
    var usageRecorded: BillingDay?
    var followUp: BillingDay?
    var previousMode: SubscriptionLifecycle.RenewalMode?

    init(usage: Usage? = nil, usageRecorded: BillingDay? = nil, followUp: BillingDay? = nil,
         previousMode: SubscriptionLifecycle.RenewalMode? = nil) {
        self.usage = usage
        self.usageRecorded = usageRecorded
        self.followUp = followUp
        self.previousMode = previousMode
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        usage = try values.decodeIfPresent(Usage.self, forKey: .usage)
        usageRecorded = try values.decodeIfPresent(BillingDay.self, forKey: .usageRecorded)
        followUp = try values.decodeIfPresent(BillingDay.self, forKey: .followUp)
        previousMode = try values.decodeIfPresent(SubscriptionLifecycle.RenewalMode.self, forKey: .previousMode)
        guard usageRecorded?.isValid != false, followUp?.isValid != false, previousMode != .pendingCancellation else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                     debugDescription: "Invalid advisor dates or prior renewal mode"))
        }
    }
}
