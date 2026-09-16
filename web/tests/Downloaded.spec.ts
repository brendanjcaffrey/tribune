import { describe, expect, it } from "vitest";
import {
  actionForNewsletterClick,
  downloadingNewsletterIds,
  isDownloaded,
  isSourceDownloaded,
  sameNewsletterIds,
} from "../src/Downloaded";
import { FileType } from "../src/WorkerTypes";

const VERSION = "2025-09-01 12:00:00.000000+00";
const NEWER_VERSION = "2025-09-02 12:00:01.000000+00";

describe("isDownloaded", () => {
  it("is false for a newsletter that has never been downloaded", () => {
    expect(isDownloaded({ epubVersion: null, epubUpdatedAt: VERSION })).toBe(
      false,
    );
  });

  it("is true for a newsletter holding the current epub", () => {
    expect(isDownloaded({ epubVersion: VERSION, epubUpdatedAt: VERSION })).toBe(
      true,
    );
  });

  it("is false for a newsletter holding an epub the server has replaced", () => {
    expect(
      isDownloaded({ epubVersion: VERSION, epubUpdatedAt: NEWER_VERSION }),
    ).toBe(false);
  });

  it("is false again once the epub has been evicted", () => {
    // eviction clears the downloaded version along with the file
    expect(
      isDownloaded({ epubVersion: null, epubUpdatedAt: NEWER_VERSION }),
    ).toBe(false);
  });
});

describe("isSourceDownloaded", () => {
  it("is false for a source that has never been downloaded", () => {
    expect(
      isSourceDownloaded({ sourceVersion: null, sourceUpdatedAt: VERSION }),
    ).toBe(false);
  });

  it("is true for a newsletter holding the current source", () => {
    expect(
      isSourceDownloaded({ sourceVersion: VERSION, sourceUpdatedAt: VERSION }),
    ).toBe(true);
  });

  it("is false for a source the server has replaced", () => {
    expect(
      isSourceDownloaded({
        sourceVersion: VERSION,
        sourceUpdatedAt: NEWER_VERSION,
      }),
    ).toBe(false);
  });

  it("is false again once the source has been evicted", () => {
    expect(
      isSourceDownloaded({
        sourceVersion: null,
        sourceUpdatedAt: NEWER_VERSION,
      }),
    ).toBe(false);
  });
});

describe("actionForNewsletterClick", () => {
  it("downloads a newsletter that is not downloaded", () => {
    expect(
      actionForNewsletterClick(
        { epubVersion: null, epubUpdatedAt: VERSION },
        false,
      ),
    ).toBe("download");
  });

  it("downloads a newsletter whose epub has been replaced", () => {
    expect(
      actionForNewsletterClick(
        { epubVersion: VERSION, epubUpdatedAt: NEWER_VERSION },
        false,
      ),
    ).toBe("download");
  });

  it("opens a newsletter that is already downloaded", () => {
    expect(
      actionForNewsletterClick(
        { epubVersion: VERSION, epubUpdatedAt: VERSION },
        true,
      ),
    ).toBe("open");
  });

  it("does nothing while the download it would start is already running", () => {
    expect(
      actionForNewsletterClick(
        { epubVersion: null, epubUpdatedAt: VERSION },
        true,
      ),
    ).toBe("nothing");
  });
});

// what the worker says is moving right now, keyed by newsletter
function transferring(
  entries: [number, FileType[]][],
): Map<number, Set<FileType>> {
  return new Map(entries.map(([id, fileTypes]) => [id, new Set(fileTypes)]));
}

describe("downloadingNewsletterIds", () => {
  it("is empty when nothing is on its way", () => {
    expect([...downloadingNewsletterIds(transferring([]), null)]).toEqual([]);
  });

  it("includes a newsletter the worker is transferring", () => {
    expect([
      ...downloadingNewsletterIds(transferring([[1, ["epub"]]]), null),
    ]).toEqual([1]);
  });

  it("includes a newsletter asked for but not yet transferring", () => {
    // the click has been made and the worker has not said anything back yet,
    // which is exactly when a reader is waiting for the row to react
    expect([...downloadingNewsletterIds(transferring([]), 7)]).toEqual([7]);
  });

  it("counts a newsletter both asked for and transferring once", () => {
    expect([
      ...downloadingNewsletterIds(transferring([[1, ["epub"]]]), 1),
    ]).toEqual([1]);
  });

  it("is downloading whichever file is moving", () => {
    // a row says the newsletter is busy, not which of its files is
    expect([
      ...downloadingNewsletterIds(transferring([[1, ["source"]]]), null),
    ]).toEqual([1]);
  });

  it("leaves out a newsletter whose transfers have all finished", () => {
    expect([
      ...downloadingNewsletterIds(transferring([[1, []]]), null),
    ]).toEqual([]);
  });

  it("answers for every newsletter on its way at once", () => {
    expect(
      [
        ...downloadingNewsletterIds(
          transferring([
            [1, ["epub"]],
            [2, ["source", "epub"]],
          ]),
          3,
        ),
      ].sort(),
    ).toEqual([1, 2, 3]);
  });
});

describe("sameNewsletterIds", () => {
  it("is true for two empty answers", () => {
    expect(sameNewsletterIds(new Set(), new Set())).toBe(true);
  });

  it("is true for the same newsletters in a different order", () => {
    expect(sameNewsletterIds(new Set([1, 2]), new Set([2, 1]))).toBe(true);
  });

  it("is false once a newsletter starts downloading", () => {
    expect(sameNewsletterIds(new Set([1]), new Set([1, 2]))).toBe(false);
  });

  it("is false once a newsletter has finished", () => {
    expect(sameNewsletterIds(new Set([1, 2]), new Set([1]))).toBe(false);
  });

  it("is false when one newsletter is swapped for another", () => {
    expect(sameNewsletterIds(new Set([1]), new Set([2]))).toBe(false);
  });
});
