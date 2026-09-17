import SwiftData
import SwiftUI

struct ContentSearchPanel: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var manager: ContentSearchManager
    @State private var query = ""
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var queryFocused: Bool
    @Query private var newsletters: [Newsletter]

    init(fetch: @escaping (String) async throws -> [ContentSearchHit] = { try await APIClient.searchContent(query: $0) }) {
        _manager = StateObject(wrappedValue: ContentSearchManager(fetch: fetch))
    }

    var body: some View {
        NavigationStack {
            NewsletterInteractionView { actions in
                List {
                    if case .results(_, let hits) = manager.state {
                        ForEach(ContentSearchManager.results(hits, in: newsletters)) { result in
                            actions.row(for: result.newsletter, excerpt: result.hit.excerpt)
                                .buttonStyle(.plain)
                                .padding(.vertical, 6)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.interactively)
                .overlay { searchStatus }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search newsletter text")
            .searchFocused($queryFocused)
            .onSubmit(of: .search, submit)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear { searchTask?.cancel() }
    }

    @ViewBuilder
    private var searchStatus: some View {
        switch manager.state {
        case .idle:
            ContentUnavailableView("Search your library", systemImage: "text.magnifyingglass",
                description: Text("Find words and phrases in all your newsletters."))
        case .searching:
            ProgressView("Searching…")
        case .failed(let submittedQuery, let message):
            ContentUnavailableView {
                Label("Couldn’t Search", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") {
                    query = submittedQuery
                    submit()
                }
                .buttonStyle(.bordered)
            }
        case .results(let submittedQuery, let hits):
            if ContentSearchManager.results(hits, in: newsletters).isEmpty {
                ContentUnavailableView.search(text: submittedQuery)
            }
        }
    }

    private func submit() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        queryFocused = false
        searchTask?.cancel()
        let submittedQuery = query
        searchTask = Task { await manager.search(submittedQuery) }
    }
}
