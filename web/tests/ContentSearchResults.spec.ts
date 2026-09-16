import { describe, it, expect, vi, beforeEach } from "vitest";
import library, { Newsletter } from "../src/Library";
import { refreshResults } from "../src/ContentSearchResults";
import { ContentSearchResult } from "../src/WorkerTypes";

vi.mock("../src/Library", () => {
  const MockLibrary = vi.fn();
  MockLibrary.prototype.setInitializedListener = vi.fn();
  MockLibrary.prototype.getNewsletter = vi.fn();

  const mockLibrary = new MockLibrary();
  return {
    default: vi.fn(() => mockLibrary),
  };
});

const EPUB_VERSION = "2025-01-03 06:00:01.456789+00";

function newsletter(id: number, overrides: Partial<Newsletter> = {}) {
  return {
    id,
    title: `t${id}`,
    author: `a${id}`,
    sourceId: "https://example.com/page",
    sourceMimeType: "text/html",
    read: false,
    deleted: false,
    progress: "",
    createdAt: "2025-01-01 06:00:01.456789+00",
    updatedAt: "2025-01-02 06:00:01.456789+00",
    epubUpdatedAt: EPUB_VERSION,
    sourceUpdatedAt: "2025-01-04 06:00:01.456789+00",
    epubVersion: null,
    sourceVersion: null,
    epubLastAccessedAt: null,
    sourceLastAccessedAt: null,
    ...overrides,
  } as Newsletter;
}

function result(
  n: Newsletter,
  rank: number,
  excerpt: string = `excerpt ${n.id}`,
): ContentSearchResult {
  return { newsletter: n, rank, excerpt };
}

// the library the device is holding, keyed by id
function mockLibraryContents(newsletters: Newsletter[]) {
  const byId = new Map(newsletters.map((n) => [n.id, n]));
  vi.mocked(library().getNewsletter).mockImplementation((id: number) => {
    return Promise.resolve(byId.get(id));
  });
}

describe("refreshResults", () => {
  beforeEach(() => {
    vi.mocked(library().getNewsletter).mockReset();
  });

  it("shows a result read since the search as read", async () => {
    const shown = newsletter(1);
    mockLibraryContents([newsletter(1, { read: true })]);

    const refreshed = await refreshResults([result(shown, 0.5)]);

    expect(refreshed.map((r) => r.newsletter.read)).toEqual([true]);
  });

  it("shows a result downloaded since the search as downloaded", async () => {
    const shown = newsletter(1);
    mockLibraryContents([newsletter(1, { epubVersion: EPUB_VERSION })]);

    const refreshed = await refreshResults([result(shown, 0.5)]);

    expect(refreshed.map((r) => r.newsletter.epubVersion)).toEqual([
      EPUB_VERSION,
    ]);
  });

  it("leaves rank, excerpt and order as the search answered them", async () => {
    const first = newsletter(1);
    const second = newsletter(2);
    // the library now says the reader is done with the better match
    mockLibraryContents([newsletter(1, { read: true }), newsletter(2)]);

    const refreshed = await refreshResults([
      result(first, 0.9),
      result(second, 0.2),
    ]);

    expect(refreshed).toEqual([
      {
        newsletter: newsletter(1, { read: true }),
        rank: 0.9,
        excerpt: "excerpt 1",
      },
      { newsletter: newsletter(2), rank: 0.2, excerpt: "excerpt 2" },
    ]);
  });

  it("drops a result deleted since the search", async () => {
    const first = newsletter(1);
    const second = newsletter(2);
    mockLibraryContents([newsletter(1, { deleted: true }), newsletter(2)]);

    const refreshed = await refreshResults([
      result(first, 0.9),
      result(second, 0.2),
    ]);

    expect(refreshed).toEqual([
      { newsletter: newsletter(2), rank: 0.2, excerpt: "excerpt 2" },
    ]);
  });

  it("leaves a result the library no longer answers for as it was", async () => {
    const shown = newsletter(1);
    mockLibraryContents([]);

    const refreshed = await refreshResults([result(shown, 0.9)]);

    expect(refreshed).toEqual([result(shown, 0.9)]);
  });

  it("asks the library nothing when there are no results", async () => {
    mockLibraryContents([]);

    expect(await refreshResults([])).toEqual([]);
    expect(library().getNewsletter).not.toHaveBeenCalled();
  });
});
