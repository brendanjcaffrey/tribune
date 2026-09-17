import Foundation
import SwiftData
import SwiftUI

struct NewslettersList: View {
    @Environment(\.modelContext) private var modelContext

    let filterText: String
    let downloadedOnly: Bool
    let tapNewsletter: (_: Newsletter) -> Void
    let openEpub: (_: Newsletter) -> Void
    let openSource: (_: Newsletter) -> Void
    let openURL: (_: Newsletter) -> Void
    let deleteNewsletter: (_: Newsletter) -> Void
    let toggleRead: (_: Newsletter) -> Void

    @Query private var newsletters: [Newsletter]

    init(
        filterText: String,
        downloadedOnly: Bool,
        tapNewsletter: @escaping (_: Newsletter) -> Void,
        openEpub: @escaping (_: Newsletter) -> Void,
        openSource: @escaping (_: Newsletter) -> Void,
        openURL: @escaping (_: Newsletter) -> Void,
        deleteNewsletter: @escaping (_: Newsletter) -> Void,
        toggleRead: @escaping (_: Newsletter) -> Void
    ) {
        self.filterText = filterText
        self.downloadedOnly = downloadedOnly
        self.tapNewsletter = tapNewsletter
        self.openEpub = openEpub
        self.openSource = openSource
        self.openURL = openURL
        self.deleteNewsletter = deleteNewsletter
        self.toggleRead = toggleRead

        let predicate = #Predicate<Newsletter> { n in
            if n.deleted {
                return false
            } else if filterText.isEmpty {
                return true
            } else {
                return n.title.localizedStandardContains(filterText)
                    || n.author.localizedStandardContains(filterText)
            }
        }

        _newsletters = Query(
            filter: predicate,
            sort: Self.sortBy,
        )
    }

    private var visibleNewsletters: [Newsletter] {
        newsletters.filter { !downloadedOnly || isDownloaded($0) }
    }

    var body: some View {
        Group {
            if visibleNewsletters.isEmpty && !filterText.isEmpty {
                ContentUnavailableView(
                    "No Results",
                    systemImage: "magnifyingglass",
                    description: Text("No newsletters match '\(filterText)'")
                )
            } else if visibleNewsletters.isEmpty && filterText.isEmpty {
                ContentUnavailableView(
                    "No Newsletters",
                    systemImage: "tray",
                    description: Text(downloadedOnly ? "Download newsletters to read them here, or turn off the downloaded filter." : "Go add some!")
                )
            } else {
                List {
                    ForEach(visibleNewsletters) { n in
                        NewsletterRow(
                            n: n,
                            tapNewsletter: { tapNewsletter(n) },
                            openEpub: { openEpub(n) },
                            openSource: { openSource(n) },
                            openURL: { openURL(n) },
                            deleteNewsletter: { deleteNewsletter(n) },
                            toggleRead: { toggleRead(n) },
                        )
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    static let sortBy: [SortDescriptor<Newsletter>] = [
        .init(\.read, order: .forward),  // unread first
        .init(\.createdAt, order: .reverse),  // newest first
        .init(\.id, order: .forward),  // stable tiebreaker
    ]
}
