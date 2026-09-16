import { atom } from "jotai";
import { isDownloaded } from "./Downloaded";
import type { Newsletter } from "./Library";

type EpubVersions = Pick<Newsletter, "epubVersion" | "epubUpdatedAt">;

const DOWNLOADED_ONLY_KEY = "downloadedOnly";

export function getPersistedDownloadedOnly(): boolean {
  return localStorage.getItem(DOWNLOADED_ONLY_KEY) === "true";
}

export function persistDownloadedOnly(value: boolean) {
  localStorage.setItem(DOWNLOADED_ONLY_KEY, value.toString());
}

const downloadedOnlyValueAtom = atom(getPersistedDownloadedOnly());

export const downloadedOnlyAtom = atom(
  (get) => get(downloadedOnlyValueAtom),
  (_get, set, value: boolean) => {
    set(downloadedOnlyValueAtom, value);
    persistDownloadedOnly(value);
  },
);

export function newslettersForLibraryList<T extends EpubVersions>(
  newsletters: T[],
  downloadedOnly: boolean,
): T[] {
  if (!downloadedOnly) {
    return newsletters;
  }
  return newsletters.filter((newsletter) => isDownloaded(newsletter));
}
