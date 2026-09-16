import AlertToast
internal import Builders
import SwiftData
import SwiftUI
import TextBuilder
import WebKit
import QuickLook
import BackgroundTasks

struct MainView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURLAction
    @EnvironmentObject var session: Session
    @EnvironmentObject private var syncManager: SyncManager
    @EnvironmentObject private var downloadManager: DownloadManager

    @State private var searchText: String = ""
    @State private var presentedEpub: Newsletter?
    @State private var presentedSourceURL: URL?
    @State private var showSyncToast = false
    @State private var lastSyncStatus: SyncStatus?
    @State private var showDownloadToast = false
    @State private var lastDownloadError: String?
    @State private var showingSettings = false

    var body: some View {
        NewslettersList(
            searchText: searchText,
            tapNewsletter: { n in tapNewsletter(n) },
            openEpub: { n in openEpub(n) },
            openSource: { n in openSource(n) },
            openURL: { n in openURL(n) },
            deleteNewsletter: { n in delete(n) },
            toggleRead: { n in toggleRead(n) },
        )
        .navigationTitle("Newsletters")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { settingsToolbar }
        .refreshable { await runLibrarySync() }
        .searchable(text: $searchText, prompt: "Search newsletters...")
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
        .sheet(isPresented: $showingSettings) { settingsSheet }
        .toast(
            isPresenting: $showSyncToast,
            alert: {
                makeSyncToast(for: lastSyncStatus)
            }
        )
        .toast(
            isPresenting: $showDownloadToast,
            alert: {
                makeDownloadToast(message: lastDownloadError)
            }
        )
        .onAppear {
            triggerBackgroundSync()
            UpdateManager.shared.flushPending()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                triggerBackgroundSync()
                UpdateManager.shared.flushPending()
            }
        }
    }

    @ToolbarContentBuilder
    private var settingsToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Settings") { showingSettings = true }
        }
    }

    @ViewBuilder
    private var settingsSheet: some View {
        SettingsView()
            .onDisappear { triggerBackgroundSync() }
    }

    private func makeSyncToast(for status: SyncStatus?) -> AlertToast {
        switch status {
        case .blocked:
            return AlertToast(displayMode: .alert, type: .error(.red), title: "Sync blocked!")
        case .error(let msg):
            return AlertToast(
                displayMode: .alert, type: .error(.red), title: "Sync error", subTitle: msg)
        case .success:
            return AlertToast(
                displayMode: .banner(.slide), type: .complete(.green), title: "Sync success!")
        case .none:
            return AlertToast(displayMode: .alert, type: .error(.red), title: "Unknown error")
        }
    }

    private func makeDownloadToast(message: String?) -> AlertToast {
        AlertToast(
            displayMode: .alert, type: .error(.red),
            title: "Download error", subTitle: message ?? "")
    }
}

extension MainView {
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
    func triggerBackgroundSync() {
        Task { await doBackgroundSync() }
    }

    @MainActor
    func runLibrarySync() async {
        lastSyncStatus = await syncManager.syncLibrary()
        showSyncToast = true
    }

    private func doBackgroundSync() async {
        _ = await syncManager.syncLibrary()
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
