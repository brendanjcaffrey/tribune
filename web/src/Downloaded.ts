import type { Newsletter } from "./Library";
import type { FileType } from "./WorkerTypes";

type EpubVersions = Pick<Newsletter, "epubVersion" | "epubUpdatedAt">;

// whether this device is holding the newsletter's epub, so it can be read
// without a network request. checks that the most recently updated version
// we know about is what's actually downloaded.
export function isDownloaded(newsletter: EpubVersions): boolean {
  return (
    newsletter.epubVersion !== null &&
    newsletter.epubVersion === newsletter.epubUpdatedAt
  );
}

type SourceVersions = Pick<Newsletter, "sourceVersion" | "sourceUpdatedAt">;

export function isSourceDownloaded(newsletter: SourceVersions): boolean {
  return (
    newsletter.sourceVersion !== null &&
    newsletter.sourceVersion === newsletter.sourceUpdatedAt
  );
}

export type ClickableNewsletter = EpubVersions &
  Pick<Newsletter, "id" | "sourceMimeType">;

export type NewletterClickAction = "open" | "download" | "nothing";

// how to handle a click on the newsletter row
//   * if downloaded, open it
//   * if download in progress, do nothing
//   * else, start download
export function actionForNewsletterClick(
  newsletter: EpubVersions,
  downloadInProgress: boolean,
): NewletterClickAction {
  if (isDownloaded(newsletter)) {
    return "open";
  }
  return downloadInProgress ? "nothing" : "download";
}

export function downloadingNewsletterIds(
  transferring: ReadonlyMap<number, ReadonlySet<FileType>>,
  requestedId: number | null,
): ReadonlySet<number> {
  const ids = new Set<number>();
  for (const [id, fileTypes] of transferring) {
    if (fileTypes.size > 0) {
      ids.add(id);
    }
  }
  if (requestedId !== null) {
    ids.add(requestedId);
  }
  return ids;
}

export function sameNewsletterIds(
  a: ReadonlySet<number>,
  b: ReadonlySet<number>,
): boolean {
  return a.size === b.size && [...a].every((id) => b.has(id));
}
