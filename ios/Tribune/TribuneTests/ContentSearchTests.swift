import Foundation
import Testing
@testable import Tribune

@MainActor
struct ContentSearchTests {
    private func newsletter(_ id: Int, read: Bool = false, deleted: Bool = false) -> Newsletter {
        Newsletter(id: id, title: "newsletter \(id)", author: "author", sourceId: nil,
            sourceMimeType: "text/html", read: read, deleted: deleted, progress: "",
            createdAt: .now, updatedAt: "v1", epubUpdatedAt: "v1", sourceUpdatedAt: "v1")
    }

    @Test func decodesServerResponseAndPreservesRelevanceOrder() throws {
        let data = Data(#"{"result":[{"id":2,"rank":0.8,"excerpt":"first passage"},{"id":1,"rank":0.2,"excerpt":"second passage"}]}"#.utf8)
        let response = try JSONDecoder().decode(ContentSearchResponse.self, from: data)
        let results = ContentSearchManager.results(response.result, in: [newsletter(1), newsletter(2)])
        #expect(results.map(\.id) == [2, 1])
        #expect(results.map(\.hit.excerpt) == ["first passage", "second passage"])
    }

    @Test func includesReadAndUndownloadedButDropsMissingAndDeleted() {
        let hits = (1...4).map { ContentSearchHit(id: $0, rank: 1, excerpt: "passage") }
        let results = ContentSearchManager.results(hits,
            in: [newsletter(1, read: true), newsletter(2), newsletter(3, deleted: true)])
        #expect(results.map(\.id) == [1, 2])
        #expect(results[0].newsletter.read)
        #expect(!isDownloaded(results[1].newsletter))
    }

    @Test func libraryChangesStayLiveWithoutChangingMatches() {
        let n = newsletter(1)
        let hits = [ContentSearchHit(id: 1, rank: 0.5, excerpt: "original passage")]
        let original = ContentSearchManager.results(hits, in: [n])
        n.read = true
        n.progress = "0.75"
        n.epubVersion = "v1"
        let refreshed = ContentSearchManager.results(hits, in: [n])
        #expect(refreshed[0].newsletter.read)
        #expect(refreshed[0].newsletter.progress == "0.75")
        #expect(isDownloaded(refreshed[0].newsletter))
        #expect(refreshed[0].hit == original[0].hit)
        n.deleted = true
        #expect(ContentSearchManager.results(hits, in: [n]).isEmpty)
    }

    @Test func onlyRequestsNonblankSubmittedQueries() async {
        var queries: [String] = []
        let manager = ContentSearchManager { query in
            queries.append(query)
            return []
        }
        #expect(queries.isEmpty)
        await manager.search(" \n ")
        #expect(queries.isEmpty)
        await manager.search("  remembered words\n")
        #expect(queries == ["remembered words"])
        guard case .results(let query, let hits) = manager.state else {
            Issue.record("expected successful empty results")
            return
        }
        #expect(query == "remembered words")
        #expect(hits.isEmpty)
    }

    @Test func failuresAreDistinctFromNoMatchesAndCanBeRetried() async {
        var shouldFail = true
        let manager = ContentSearchManager { _ in
            if shouldFail { throw URLError(.notConnectedToInternet) }
            return []
        }
        await manager.search("words")
        guard case .failed(let query, let message) = manager.state else {
            Issue.record("expected a visible failure")
            return
        }
        #expect(query == "words")
        #expect(!message.isEmpty)
        shouldFail = false
        await manager.search("words")
        guard case .results = manager.state else {
            Issue.record("expected retry to succeed")
            return
        }
    }

    @Test func lateResponseCannotReplaceNewerSearch() async {
        var firstResponse: CheckedContinuation<[ContentSearchHit], Error>?
        let manager = ContentSearchManager { query in
            if query == "first" {
                return try await withCheckedThrowingContinuation { firstResponse = $0 }
            }
            return [ContentSearchHit(id: 2, rank: 1, excerpt: "newer answer")]
        }
        let first = Task { await manager.search("first") }
        let started = await waitUntil { firstResponse != nil }
        #expect(started)
        await manager.search("second")
        firstResponse?.resume(returning: [ContentSearchHit(id: 1, rank: 1, excerpt: "old answer")])
        await first.value
        guard case .results(let query, let hits) = manager.state else {
            Issue.record("expected the latest results")
            return
        }
        #expect(query == "second")
        #expect(hits.map(\.id) == [2])
    }
}
