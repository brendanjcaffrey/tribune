#if DEBUG
import Combine
import SwiftData
import SwiftUI
import UIKit

// deterministic fixtures for exercising the real search sheet, gestures and previews
@MainActor
struct NewsletterInteractionTestHost: View {
    @StateObject private var fixture = InteractionTestFixture()
    @State private var showingSearch = false

    var body: some View {
        Button("Show Search") { showingSearch = true }
            .sheet(isPresented: $showingSearch) {
                ContentSearchPanel { _ in
                    [ContentSearchHit(id: -910001, rank: 1, excerpt: "A matching passage.")]
                }
                .safeAreaInset(edge: .bottom) {
                    InteractionDownloadCounts(fetcher: fixture.fetcher)
                }
                .environmentObject(fixture.downloads)
                .modelContainer(fixture.container)
            }
    }
}

@MainActor
private struct InteractionDownloadCounts: View {
    @ObservedObject var fetcher: InteractionTestFetcher
    var body: some View {
        Text("epubs: \(fetcher.epubs), sources: \(fetcher.sources)")
            .accessibilityIdentifier("download-counts")
    }
}

@MainActor
private final class InteractionTestFixture: ObservableObject {
    let container: ModelContainer
    let downloads: DownloadManager
    let fetcher: InteractionTestFetcher

    init() {
        let container = try! ModelContainer(for: Newsletter.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let n = Newsletter(id: -910001, title: "Interaction fixture", author: "Test author",
            sourceId: nil, sourceMimeType: "application/pdf", read: false, deleted: false,
            progress: "", createdAt: .now, updatedAt: "1", epubUpdatedAt: "1", sourceUpdatedAt: "1")
        if ProcessInfo.processInfo.arguments.contains("--downloaded-epub") {
            n.epubVersion = n.epubUpdatedAt
        }
        container.mainContext.insert(n)
        try! container.mainContext.save()
        Files.deleteFile(type: .pdf, id: n.id)
        Files.deleteFile(type: .epub, id: n.id)
        let fetcher = InteractionTestFetcher()
        self.container = container
        self.downloads = DownloadManager(library: Library(context: container.mainContext),
            fetcher: fetcher, monitorReachability: false)
        self.fetcher = fetcher
    }
}

@MainActor
private final class InteractionTestFetcher: ObservableObject, NewsletterFileFetching {
    @Published var epubs = 0
    @Published var sources = 0

    func fetch(type: APIFileType, id: Int) async throws -> Data {
        switch type {
        case .epub:
            epubs += 1
            // leave the epub unavailable so an accidental tap is always observable
            throw URLError(.notConnectedToInternet)
        case .source:
            sources += 1
            try await Task.sleep(for: .milliseconds(100))
            return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600))
                .pdfData { context in
                    context.beginPage()
                    ("Source preview fixture" as NSString).draw(at: CGPoint(x: 20, y: 20),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
                }
        }
    }
}
#endif
