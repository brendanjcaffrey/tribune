internal import Builders
import SwiftUI
import TextBuilder

struct NewsletterRow: View {
    @EnvironmentObject private var downloadManager: DownloadManager

    let n: Newsletter
    let tapNewsletter: () -> Void
    let openEpub: () -> Void
    let openSource: () -> Void
    let openURL: () -> Void
    let deleteNewsletter: () -> Void
    let toggleRead: () -> Void
    var excerpt: String? = nil

    var body: some View {
        Button(action: tapNewsletter) {
            VStack(alignment: .leading, spacing: 4) {
                titleLine
                    .font(.headline)
                Text(n.authorDisplay)
                    .font(.subheadline)
                HStack {
                    Text(Newsletter.displayFormatter.string(from: n.createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if downloadManager.currentEpubDownloadId == n.id
                        || downloadManager.currentSourceDownloadId == n.id
                    {
                        ProgressView().controlSize(.small)
                    }
                }
                if let excerpt {
                    Text(excerpt)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(n.read ? 0.6 : 1)
        }
        .contentShape(Rectangle())  // ensures the whole row is swipeable
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive, action: deleteNewsletter) {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(action: toggleRead) {
                Label(
                    n.read ? "Mark Unread" : "Mark Read",
                    systemImage: n.read ? "envelope.badge.fill" : "envelope.open")
            }
            .tint(.blue)
        }
        .contextMenu {
            contextMenuActions()
        }
    }

    @ViewBuilder
    private var titleLine: some View {
        Text(separator: " ") {
            Text(n.title)
            if isDownloaded(n) {
                Text(Image(systemName: "book.closed"))
            }
            if isSourceDownloaded(n) {
                Text(Image(systemName: "folder"))
            }
            if n.sourceURL != nil {
                Text(Image(systemName: "link"))
            }
        }
    }

    @ViewBuilder
    private func contextMenuActions() -> some View {
        Button("Mark as \(n.read ? "Unread" : "Read")", action: { toggleRead() })
        Button("Open ePub", action: { openEpub() })
        Button("Open Source", action: { openSource() })
        if n.sourceURL != nil {
            Button("Open URL", action: { openURL() })
        }
        Button("Delete", role: .destructive, action: { deleteNewsletter() })
    }
}
