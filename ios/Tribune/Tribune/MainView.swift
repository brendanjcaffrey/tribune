import AlertToast
import SwiftUI

struct MainView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var session: Session
    @EnvironmentObject private var syncManager: SyncManager

    @State private var filterText: String = ""
    @State private var showSyncToast = false
    @State private var lastSyncStatus: SyncStatus?
    @State private var showingSettings = false
    @State private var showingContentSearch = false
    @AppStorage("downloadedOnly") private var downloadedOnly = false

    var body: some View {
        NewsletterInteractionView { actions in
            NewslettersList(
                filterText: filterText,
                downloadedOnly: downloadedOnly,
                tapNewsletter: actions.tap,
                openEpub: actions.openEpub,
                openSource: actions.openSource,
                openURL: actions.openURL,
                deleteNewsletter: actions.delete,
                toggleRead: actions.toggleRead
            )
        }
        .navigationTitle("Newsletters")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { libraryToolbar }
        .refreshable { await runLibrarySync() }
        .searchable(text: $filterText, prompt: "Filter newsletters...")
        .sheet(isPresented: $showingSettings) { settingsSheet }
        .sheet(isPresented: $showingContentSearch) { ContentSearchPanel() }
        .toast(
            isPresenting: $showSyncToast,
            alert: {
                makeSyncToast(for: lastSyncStatus)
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
    private var libraryToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings") { showingSettings = true }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { showingContentSearch = true } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            Button { downloadedOnly.toggle() } label: {
                Label("Downloaded only", systemImage: downloadedOnly ? "book.closed.fill" : "book.closed")
            }
            .tint(downloadedOnly ? .accentColor : .secondary)
            .accessibilityValue(downloadedOnly ? "On" : "Off")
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

}

extension MainView {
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

}
