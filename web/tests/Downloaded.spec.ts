import { describe, expect, it } from "vitest";
import {
  actionForNewsletterClick,
  isDownloaded,
  isSourceDownloaded,
} from "../src/Downloaded";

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
