import Foundation
import Persistence
import Testing
@testable import CloudCore

@Suite struct CloudTimelineIndexTests {
    private actor Source: CloudTimelineBrowsing {
        let pages: [[String]]
        let rawCounts: [Int]
        let cancelAfterPage: Int?
        private(set) var bucketReads = 0
        private(set) var reads: [Int] = []

        init(_ pages: [[String]], rawCounts: [Int]? = nil, cancelAfterPage: Int? = nil) {
            self.pages = pages
            self.rawCounts = rawCounts ?? pages.map(\.count)
            self.cancelAfterPage = cancelAfterPage
        }
        func timelineBuckets(_ query: CloudTimelineQuery) -> [CloudTimelineBucket] {
            bucketReads += 1
            return rawCounts.enumerated().map { .init(timeBucket: String($0.offset), count: $0.element) }
        }
        func timelineItems(_ bucket: CloudTimelineBucket, query: CloudTimelineQuery) -> [TimelineItem] {
            let page = Int(bucket.timeBucket)!
            reads.append(page)
            if page == cancelAfterPage { withUnsafeCurrentTask { $0?.cancel() } }
            return pages[page].map {
                TimelineItem(id: $0, date: .distantPast, isVideo: false, durationMs: nil, isFavorite: true,
                             isLivePhoto: false, thumbhash: nil, aspectRatio: 1)
            }
        }
    }

    private func query(_ filter: CloudTimelineFilter = .favourites) -> CloudTimelineQuery {
        .init(userID: "owner", filter: filter, addedOrder: false, showScreenshots: true, showShared: true)
    }

    @Test func emptyAndSingleton() async throws {
        let empty = try await CloudTimelineIndex(source: Source([]), query: query())
        #expect(empty.items.isEmpty)
        #expect(empty.randomIndex(previousID: nil) == nil)
        let single = try await CloudTimelineIndex(source: Source([["only"]]), query: query())
        #expect(single.items.map(\.id) == ["only"])
        #expect(single.randomIndex(previousID: "only") == 0)
    }

    @Test func allRowsAreAvailableInOrderBeforeTheFirstDraw() async throws {
        let pages = [["a", "b"], [], ["c"], ["d", "e", "f"]]
        let source = Source(pages)
        let index = try await CloudTimelineIndex(source: source, query: query())
        let expected = pages.flatMap { $0 }
        #expect(index.items.map(\.id) == expected)
        #expect(await source.reads == [0, 2, 3])

        for ordinal in expected.indices {
            let selected = try #require(index.randomIndex(previousID: nil) { _ in ordinal })
            #expect(index.items[selected].id == expected[ordinal])
        }
        #expect(await source.bucketReads == 1)
        #expect(await source.reads == [0, 2, 3])
    }

    @Test func twoItemsNeverRepeatAcrossBuckets() async throws {
        let index = try await CloudTimelineIndex(source: Source([["a"], ["b"]]), query: query())
        for previous in ["a", "b", "a", "b"] {
            let selected = try #require(index.randomIndex(previousID: previous))
            #expect(index.items[selected].id == (previous == "a" ? "b" : "a"))
        }
    }

    @Test func aDrawHittingThePreviousItemCanPickAnyOtherOrdinal() async throws {
        let index = try await CloudTimelineIndex(source: Source([["a", "b"], ["c", "d"]]), query: query())
        for (alternative, expected) in [0, 2, 3].enumerated() {
            let selected = index.randomIndex(previousID: "b") { count in count == 4 ? 1 : alternative }
            #expect(selected == expected)
        }
    }

    @Test func clientFilterUsesOnlyMatchingRowsAcrossAllBuckets() async throws {
        let source = Source([["old edit"], [], ["new edit"]], rawCounts: [50, 31, 8])
        let index = try await CloudTimelineIndex(source: source, query: query(.edited))
        #expect(index.items.map(\.id) == ["old edit", "new edit"])
        #expect(index.randomIndex(previousID: "new edit") == 0)
        #expect(await source.reads == [0, 1, 2])

        let noMatches = try await CloudTimelineIndex(source: Source([[]], rawCounts: [8]), query: query(.edited))
        #expect(noMatches.items.isEmpty)
        #expect(noMatches.randomIndex(previousID: nil) == nil)
    }

    @Test func changedBucketCountRejectsTheIndexDuringLoading() async throws {
        let source = Source([["one"], ["two"], ["three"]], rawCounts: [1, 2, 1])
        await #expect(throws: CloudError.self) {
            _ = try await CloudTimelineIndex(source: source, query: query())
        }
        #expect(await source.reads == [0, 1])
    }

    @Test(arguments: [0, 1]) func cancellationDuringABucketReadDiscardsTheIndex(page: Int) async {
        let source = Source([["one"], ["two"]], cancelAfterPage: page)
        let request = query()
        let load = Task { try await CloudTimelineIndex(source: source, query: request) }
        await #expect(throws: CancellationError.self) { _ = try await load.value }
        #expect(await source.reads == Array(0...page))
    }
}
