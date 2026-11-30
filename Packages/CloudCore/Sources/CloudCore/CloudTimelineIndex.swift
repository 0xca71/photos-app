import Foundation
import Persistence

/// All matching timeline metadata for one query, in the source's oldest-first order.
public struct CloudTimelineIndex: Sendable {
    public let items: [TimelineItem]

    public init(source: any CloudTimelineBrowsing, query: CloudTimelineQuery) async throws {
        try Task.checkCancellation()
        let buckets = try await source.timelineBuckets(query)
        var items: [TimelineItem] = []
        for bucket in buckets where bucket.count > 0 {
            try Task.checkCancellation()
            let rows = try await source.timelineItems(bucket, query: query)
            // Client predicates can narrow a bucket. Otherwise a mismatch indicates a changed timeline.
            guard query.hasClientFilter || rows.count == bucket.count else {
                throw CloudError(kind: .decoding, message: String(localized: "The timeline changed. Please try again."))
            }
            items.append(contentsOf: rows)
        }
        try Task.checkCancellation()
        self.items = items
    }

    /// Samples all matching items uniformly, excluding the previous item when there's an alternative.
    public func randomIndex(previousID: String?) -> Int? {
        randomIndex(previousID: previousID) { Int.random(in: 0..<$0) }
    }

    func randomIndex(previousID: String?, draw: (Int) -> Int) -> Int? {
        let count = items.count
        guard count > 1 else { return items.indices.first }
        let first = draw(count)
        guard items[first].id == previousID else { return first }
        let other = draw(count - 1)
        return other >= first ? other + 1 : other
    }
}
