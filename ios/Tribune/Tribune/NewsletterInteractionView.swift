import AlertToast
import SwiftData
import SwiftUI
import QuickLook

struct NewsletterActions {
    let tap: (Newsletter) -> Void
    let openEpub: (Newsletter) -> Void
    let openSource: (Newsletter) -> Void
    let openURL: (Newsletter) -> Void
    let delete: (Newsletter) -> Void
    let toggleRead: (Newsletter) -> Void

    func row(for n: Newsletter, excerpt: String? = nil) -> NewsletterRow {
        NewsletterRow(n: n, tapNewsletter: { tap(n) }, openEpub: { openEpub(n) },
            openSource: { openSource(n) }, openURL: { openURL(n) },
            deleteNewsletter: { delete(n) }, toggleRead: { toggleRead(n) }, excerpt: excerpt)
    }
}

// each surface presents its reader above itself so search remains underneath
struct NewsletterInteractionView<Content: View>: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURLAction
    @EnvironmentObject private var downloadManager: DownloadManager
    @State private var presentedEpub: Newsletter?
    @State private var presentedSourceURL: URL?
    @State private var showDownloadToast = false
    @State private var lastDownloadError: String?
    @ViewBuilder let content: (NewsletterActions) -> Content

    var body: some View {
        content(NewsletterActions(tap: tapNewsletter, openEpub: openEpub,
            openSource: openSource, openURL: openURL, delete: delete, toggleRead: toggleRead))
        .fullScreenCover(item: $presentedEpub) { n in
            ZStack(alignment: .bottomTrailing) {
                ReaderWebView(newsletter: n, library: Library(context: modelContext))
                HStack(spacing: 12) {
                    ReadStatusButton(n: n)
                    ReaderOverlayButton(systemName: "xmark") { presentedEpub = nil }
                }
                .padding(.trailing, 16)
                .padding(.bottom, 44)
            }
            .ignoresSafeArea()
        }
        .quickLookPreview($presentedSourceURL)
        .toast(isPresenting: $showDownloadToast) {
            AlertToast(displayMode: .alert, type: .error(.red),
                title: "Download error", subTitle: lastDownloadError ?? "")
        }
    }

    @MainActor
    func tapNewsletter(_ n: Newsletter) {
        let inProgress = downloadManager.currentEpubDownloadId == n.id
        switch actionForNewsletterTap(n, downloadInProgress: inProgress) {
        case .open:
            downloadManager.touchEpub(newsletter: n)
            presentedEpub = n
        case .download:
            downloadManager.startEpubDownload(newsletter: n) { error in
                lastDownloadError = error.localizedDescription
                showDownloadToast = true
            }
        case .nothing:
            break
        }
    }

    @MainActor
    func openEpub(_ n: Newsletter) {
        Task {
            if isDownloaded(n) {
                downloadManager.touchEpub(newsletter: n)
                presentedEpub = n
                return
            }
            do {
                try await downloadManager.downloadEpub(newsletter: n)
                presentedEpub = n
            } catch {
                lastDownloadError = error.localizedDescription
                showDownloadToast = true
            }
        }
    }

    @MainActor
    func openSource(_ n: Newsletter) {
        Task {
            if isSourceDownloaded(n) {
                downloadManager.touchSource(newsletter: n)
                presentedSourceURL = Files.getFile(type: n.sourceFileType, id: n.id)
                return
            }
            do {
                try await downloadManager.downloadSource(newsletter: n)
                presentedSourceURL = Files.getFile(type: n.sourceFileType, id: n.id)
            } catch {
                lastDownloadError = error.localizedDescription
                showDownloadToast = true
            }
        }
    }

    /// newsletters saved from a web page keep the page url as their source id, so it can be
    /// handed off to the browser
    @MainActor
    func openURL(_ n: Newsletter) {
        guard let url = n.sourceURL else { return }
        openURLAction(url)
    }

    @MainActor
    func toggleRead(_ item: Newsletter) {
        if item.read {
            Task { try? await Library(context: modelContext).markNewsletterUnread(item) }
        } else {
            Task { try? await Library(context: modelContext).markNewsletterRead(item) }
        }
    }

    @MainActor
    func delete(_ item: Newsletter) {
        if !item.deleted {
            Task { try? await Library(context: modelContext).markNewsletterDeleted(item) }
        }
    }
}
