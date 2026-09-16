import Foundation

protocol FileVersioned {
    var epubVersion: String? { get }
    var epubUpdatedAt: String { get }
    var sourceVersion: String? { get }
    var sourceUpdatedAt: String { get }
}

extension Newsletter: FileVersioned {}

/// whether this device is holding the newsletter's epub, so it can be read
/// without reaching the server. the downloaded version is nil until a download
/// lands, and stops matching once the server regenerates the epub
func isDownloaded(_ newsletter: FileVersioned) -> Bool {
    holdsCurrentVersion(newsletter.epubVersion, newsletter.epubUpdatedAt)
}

func isSourceDownloaded(_ newsletter: FileVersioned) -> Bool {
    holdsCurrentVersion(newsletter.sourceVersion, newsletter.sourceUpdatedAt)
}

private func holdsCurrentVersion(_ version: String?, _ updatedAt: String) -> Bool {
    guard let version = version else { return false }
    return version == updatedAt
}

/// what a tap on a newsletter row does
enum NewsletterTapAction {
    case open
    case download
    case nothing
}

/// how to handle a tap on a newsletter row
///   * if downloaded, open it
///   * if a download is already running, do nothing
///   * else, start a download and stop - nothing opens when it arrives
func actionForNewsletterTap(
    _ newsletter: FileVersioned,
    downloadInProgress: Bool
) -> NewsletterTapAction {
    if isDownloaded(newsletter) {
        return .open
    }
    return downloadInProgress ? .nothing : .download
}
