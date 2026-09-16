import Foundation
import Testing
@testable import Tribune

// MARK: - mocks

/// just the versions the decisions read, so these tests don't need a
/// newsletter or a view
struct MockFileVersions: FileVersioned {
    var epubVersion: String?
    var epubUpdatedAt: String
    var sourceVersion: String?
    var sourceUpdatedAt: String
}

// MARK: - tests

@MainActor
struct DownloadedTests {
    static let version = "2025-09-01 12:00:00.000000+00"
    static let newerVersion = "2025-09-02 12:00:01.000000+00"

    /// the source is never downloaded here & the epub is never downloaded in
    /// sourceVersions, so neither set of tests can pass by reading the other
    /// file's pair
    private func versions(_ epubVersion: String?, _ epubUpdatedAt: String) -> MockFileVersions {
        MockFileVersions(
            epubVersion: epubVersion,
            epubUpdatedAt: epubUpdatedAt,
            sourceVersion: nil,
            sourceUpdatedAt: Self.version
        )
    }

    private func sourceVersions(_ sourceVersion: String?, _ sourceUpdatedAt: String)
        -> MockFileVersions
    {
        MockFileVersions(
            epubVersion: nil,
            epubUpdatedAt: Self.version,
            sourceVersion: sourceVersion,
            sourceUpdatedAt: sourceUpdatedAt
        )
    }

    // MARK: - isDownloaded

    @Test func isNotDownloadedWhenItNeverWas() {
        #expect(!isDownloaded(versions(nil, Self.version)))
    }

    @Test func isDownloadedWhenHoldingTheCurrentEpub() {
        #expect(isDownloaded(versions(Self.version, Self.version)))
    }

    @Test func isNotDownloadedWhenTheServerReplacedTheEpub() {
        #expect(!isDownloaded(versions(Self.version, Self.newerVersion)))
    }

    @Test func isNotDownloadedOnceTheEpubHasBeenEvicted() {
        // eviction clears the downloaded version along with the file
        #expect(!isDownloaded(versions(nil, Self.newerVersion)))
    }

    // MARK: - isSourceDownloaded

    @Test func theSourceIsNotDownloadedWhenItNeverWas() {
        #expect(!isSourceDownloaded(sourceVersions(nil, Self.version)))
    }

    @Test func theSourceIsDownloadedWhenHoldingTheCurrentOne() {
        #expect(isSourceDownloaded(sourceVersions(Self.version, Self.version)))
    }

    @Test func theSourceIsNotDownloadedWhenTheServerReplacedIt() {
        #expect(!isSourceDownloaded(sourceVersions(Self.version, Self.newerVersion)))
    }

    @Test func theTwoFilesAreAnsweredSeparately() {
        // a downloaded epub says nothing about the source, and the other way round
        #expect(isDownloaded(versions(Self.version, Self.version)))
        #expect(!isSourceDownloaded(versions(Self.version, Self.version)))
    }

    // MARK: - actionForNewsletterTap

    @Test func downloadsANewsletterThatIsNotDownloaded() {
        #expect(
            actionForNewsletterTap(versions(nil, Self.version), downloadInProgress: false)
                == .download)
    }

    @Test func downloadsANewsletterWhoseEpubHasBeenReplaced() {
        #expect(
            actionForNewsletterTap(
                versions(Self.version, Self.newerVersion), downloadInProgress: false) == .download)
    }

    @Test func opensANewsletterThatIsAlreadyDownloaded() {
        #expect(
            actionForNewsletterTap(versions(Self.version, Self.version), downloadInProgress: false)
                == .open)
    }

    @Test func opensADownloadedNewsletterWithoutDownloadingIt() {
        // a downloaded newsletter opens whatever else is going on, and never
        // asks for a download of its own
        #expect(
            actionForNewsletterTap(versions(Self.version, Self.version), downloadInProgress: true)
                == .open)
    }

    @Test func doesNothingWhileTheDownloadItWouldStartIsRunning() {
        #expect(
            actionForNewsletterTap(versions(nil, Self.version), downloadInProgress: true)
                == .nothing)
    }

    // MARK: - a real newsletter

    @Test func readsTheVersionsOffANewsletter() {
        let n = Newsletter(
            id: 1,
            title: "newsletter 1",
            author: "author",
            sourceId: "https://example.com/1",
            sourceMimeType: "text/html",
            read: false,
            deleted: false,
            progress: "",
            createdAt: .now,
            updatedAt: Self.version,
            epubUpdatedAt: Self.version,
            sourceUpdatedAt: Self.version,
        )

        #expect(!isDownloaded(n))
        #expect(actionForNewsletterTap(n, downloadInProgress: false) == .download)

        n.epubVersion = Self.version

        #expect(isDownloaded(n))
        #expect(actionForNewsletterTap(n, downloadInProgress: false) == .open)

        #expect(!isSourceDownloaded(n))
        n.sourceVersion = Self.version
        #expect(isSourceDownloaded(n))
    }
}
