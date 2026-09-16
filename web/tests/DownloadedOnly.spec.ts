import { beforeEach, describe, expect, it, vi } from "vitest";
import { createStore } from "jotai";
import {
  downloadedOnlyAtom,
  getPersistedDownloadedOnly,
  newslettersForLibraryList,
  persistDownloadedOnly,
} from "../src/DownloadedOnly";

const STORAGE_KEY = "downloadedOnly";

const VERSION = "2025-09-01 12:00:00.000000+00";
const NEWER_VERSION = "2025-09-02 12:00:01.000000+00";

// just enough of a newsletter to answer whether it is downloaded
function newsletter(
  id: number,
  epubVersion: string | null,
  epubUpdatedAt: string,
) {
  return { id, epubVersion, epubUpdatedAt };
}

const downloadedNewsletter = newsletter(1, VERSION, VERSION);
const neverDownloadedNewsletter = newsletter(2, null, VERSION);
const replacedNewsletter = newsletter(3, VERSION, NEWER_VERSION);
const evictedNewsletter = newsletter(4, null, NEWER_VERSION);

beforeEach(() => {
  localStorage.clear();
});

describe("newslettersForLibraryList", () => {
  it("shows everything while the toggle is off", () => {
    const newsletters = [downloadedNewsletter, neverDownloadedNewsletter];
    expect(newslettersForLibraryList(newsletters, false)).toEqual(newsletters);
  });

  it("shows only what the device is holding while the toggle is on", () => {
    expect(
      newslettersForLibraryList(
        [downloadedNewsletter, neverDownloadedNewsletter],
        true,
      ),
    ).toEqual([downloadedNewsletter]);
  });

  it("hides a newsletter whose epub the server has replaced", () => {
    // the device is holding a copy, but not the one a reader would get now
    expect(
      newslettersForLibraryList(
        [downloadedNewsletter, replacedNewsletter],
        true,
      ),
    ).toEqual([downloadedNewsletter]);
  });

  it("hides a newsletter whose epub has been evicted", () => {
    expect(
      newslettersForLibraryList(
        [downloadedNewsletter, evictedNewsletter],
        true,
      ),
    ).toEqual([downloadedNewsletter]);
  });

  it("shows nothing when the device is holding nothing", () => {
    expect(
      newslettersForLibraryList(
        [neverDownloadedNewsletter, evictedNewsletter],
        true,
      ),
    ).toEqual([]);
  });

  it("leaves the order it was given alone", () => {
    const later = newsletter(5, VERSION, VERSION);
    const earlier = newsletter(6, VERSION, VERSION);
    expect(
      newslettersForLibraryList(
        [later, neverDownloadedNewsletter, earlier],
        true,
      ),
    ).toEqual([later, earlier]);
  });

  it("copes with an empty library", () => {
    expect(newslettersForLibraryList([], true)).toEqual([]);
  });
});

describe("persisting the toggle", () => {
  it("is off for a reader who has never touched it", () => {
    expect(getPersistedDownloadedOnly()).toBe(false);
  });

  it("remembers being turned on", () => {
    persistDownloadedOnly(true);
    expect(getPersistedDownloadedOnly()).toBe(true);
  });

  it("remembers being turned off again", () => {
    persistDownloadedOnly(true);
    persistDownloadedOnly(false);
    expect(getPersistedDownloadedOnly()).toBe(false);
  });

  it("is off when local storage holds something it did not write", () => {
    localStorage.setItem(STORAGE_KEY, "yes");
    expect(getPersistedDownloadedOnly()).toBe(false);
  });
});

describe("downloadedOnlyAtom", () => {
  it("starts off", () => {
    expect(createStore().get(downloadedOnlyAtom)).toBe(false);
  });

  it("writes through to local storage when it is flipped", () => {
    const store = createStore();
    store.set(downloadedOnlyAtom, true);
    expect(store.get(downloadedOnlyAtom)).toBe(true);
    expect(getPersistedDownloadedOnly()).toBe(true);
  });

  it("writes through when it is flipped back off", () => {
    const store = createStore();
    store.set(downloadedOnlyAtom, true);
    store.set(downloadedOnlyAtom, false);
    expect(store.get(downloadedOnlyAtom)).toBe(false);
    expect(getPersistedDownloadedOnly()).toBe(false);
  });

  it("comes back on after a reload", async () => {
    localStorage.setItem(STORAGE_KEY, "true");
    // a fresh import is what a reload does: the atom reads local storage once,
    // when the module is first loaded
    vi.resetModules();
    const reloaded = await import("../src/DownloadedOnly");
    expect(createStore().get(reloaded.downloadedOnlyAtom)).toBe(true);
  });

  it("comes back off after a reload if that is how it was left", async () => {
    localStorage.setItem(STORAGE_KEY, "false");
    vi.resetModules();
    const reloaded = await import("../src/DownloadedOnly");
    expect(createStore().get(reloaded.downloadedOnlyAtom)).toBe(false);
  });
});
