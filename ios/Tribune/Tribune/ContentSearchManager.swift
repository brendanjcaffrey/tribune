import Foundation
import Combine

struct ContentSearchResponse: Decodable {
    let result: [ContentSearchHit]
}

struct ContentSearchHit: Decodable, Identifiable, Equatable {
    let id: Int
    let rank: Double
    let excerpt: String
}

struct ContentSearchResult: Identifiable {
    let newsletter: Newsletter
    let hit: ContentSearchHit
    var id: Int { hit.id }
}

@MainActor
final class ContentSearchManager: ObservableObject {
    enum State {
        case idle
        case searching
        case results(query: String, hits: [ContentSearchHit])
        case failed(query: String, message: String)
    }

    @Published private(set) var state: State = .idle
    private let fetch: (String) async throws -> [ContentSearchHit]
    private var generation = 0

    init(fetch: @escaping (String) async throws -> [ContentSearchHit] = APIClient.searchContent) {
        self.fetch = fetch
    }

    func search(_ query: String) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        generation += 1
        let request = generation
        state = .searching
        do {
            let hits = try await fetch(query)
            guard request == generation, !Task.isCancelled else { return }
            state = .results(query: query, hits: hits)
        } catch {
            guard request == generation, !Task.isCancelled else { return }
            state = .failed(query: query, message: error.localizedDescription)
        }
    }

    // join each render against live library models without changing rank or excerpts
    static func results(_ hits: [ContentSearchHit], in newsletters: [Newsletter]) -> [ContentSearchResult] {
        let byID = Dictionary(newsletters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return hits.compactMap { hit in
            guard let newsletter = byID[hit.id], !newsletter.deleted else { return nil }
            return ContentSearchResult(newsletter: newsletter, hit: hit)
        }
    }
}
