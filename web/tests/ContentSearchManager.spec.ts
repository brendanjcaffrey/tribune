import { describe, it, expect, vi, beforeEach } from "vitest";
import axios from "axios";
import library, { Newsletter } from "../src/Library";
import { ContentSearchManager } from "../src/ContentSearchManager";
import { APIContentSearchResult } from "../src/APIContentSearch";
import { buildWorkerMessage, ContentSearchResult } from "../src/WorkerTypes";

vi.mock("axios", () => ({
  default: {
    get: vi.fn(),
  },
}));

vi.mock("../src/Library", () => {
  const MockLibrary = vi.fn();
  MockLibrary.prototype.setInitializedListener = vi.fn();
  MockLibrary.prototype.getNewsletter = vi.fn();

  const mockLibrary = new MockLibrary();
  return {
    default: vi.fn(() => mockLibrary),
  };
});

vi.stubGlobal("postMessage", vi.fn());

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
    epubUpdatedAt: "2025-01-03 06:00:01.456789+00",
    sourceUpdatedAt: "2025-01-04 06:00:01.456789+00",
    epubVersion: null,
    sourceVersion: null,
    epubLastAccessedAt: null,
    sourceLastAccessedAt: null,
    ...overrides,
  } as Newsletter;
}

function apiResult(
  id: number,
  rank: number,
  excerpt: string = `excerpt ${id}`,
): APIContentSearchResult {
  return { id, rank, excerpt };
}

// the library the device is holding, keyed by id. anything not in here is a
// newsletter the client hasn't synced yet
function mockLibraryContents(newsletters: Newsletter[]) {
  const byId = new Map(newsletters.map((n) => [n.id, n]));
  vi.mocked(library().getNewsletter).mockImplementation((id: number) => {
    return Promise.resolve(byId.get(id));
  });
}

function mockSearchResponse(result: APIContentSearchResult[]) {
  vi.mocked(axios.get).mockImplementationOnce(() => {
    return Promise.resolve({ data: { result } });
  });
}

function mockSearchResponseAfterDelay(
  result: APIContentSearchResult[],
  delayMs: number,
) {
  vi.mocked(axios.get).mockImplementationOnce(() => {
    return new Promise((resolve) => {
      setTimeout(() => resolve({ data: { result } }), delayMs);
    });
  });
}

function mockSearchError(message: string = "network down") {
  vi.mocked(axios.get).mockImplementationOnce(() => {
    return Promise.reject(new Error(message));
  });
}

function expectResultsMessage(query: string, results: ContentSearchResult[]) {
  expect(postMessage).toHaveBeenCalledWith(
    buildWorkerMessage("content search results", { query, results }),
  );
}

function buildManager() {
  const manager = new ContentSearchManager();
  manager.setAuthToken("test-token");
  return manager;
}

describe("ContentSearchManager", () => {
  beforeEach(() => {
    vi.mocked(axios.get).mockReset();
    vi.mocked(library().getNewsletter).mockReset();
    vi.mocked(postMessage).mockClear();
    vi.useRealTimers();
  });

  it("asks the server for the query with the auth token", async () => {
    mockLibraryContents([]);
    mockSearchResponse([]);

    await buildManager().search("hydroelectric dams");

    expect(axios.get).toHaveBeenCalledTimes(1);
    expect(axios.get).toHaveBeenCalledWith(
      "/search",
      expect.objectContaining({
        headers: expect.objectContaining({
          Authorization: "Bearer test-token",
        }),
        params: { query: "hydroelectric dams" },
      }),
    );
  });

  it("joins the returned ids against the library, keeping the server's order", async () => {
    const n1 = newsletter(1);
    const n2 = newsletter(2);
    mockLibraryContents([n1, n2]);
    mockSearchResponse([apiResult(2, 0.9), apiResult(1, 0.3)]);

    await buildManager().search("dams");

    expectResultsMessage("dams", [
      { newsletter: n2, rank: 0.9, excerpt: "excerpt 2" },
      { newsletter: n1, rank: 0.3, excerpt: "excerpt 1" },
    ]);
  });

  it("drops a returned id the client hasn't synced yet", async () => {
    const n1 = newsletter(1);
    mockLibraryContents([n1]);
    mockSearchResponse([apiResult(7, 0.9), apiResult(1, 0.3)]);

    await buildManager().search("dams");

    expectResultsMessage("dams", [
      { newsletter: n1, rank: 0.3, excerpt: "excerpt 1" },
    ]);
  });

  it("drops a newsletter the reader deleted locally", async () => {
    const n1 = newsletter(1);
    const n2 = newsletter(2, { deleted: true });
    mockLibraryContents([n1, n2]);
    mockSearchResponse([apiResult(2, 0.9), apiResult(1, 0.3)]);

    await buildManager().search("dams");

    expectResultsMessage("dams", [
      { newsletter: n1, rank: 0.3, excerpt: "excerpt 1" },
    ]);
  });

  it("reports a query that matched nothing as an empty result, not a failure", async () => {
    mockLibraryContents([]);
    mockSearchResponse([]);

    await buildManager().search("sourdough");

    expect(postMessage).toHaveBeenCalledTimes(1);
    expectResultsMessage("sourdough", []);
  });

  it("reports a search it couldn't send as a failure", async () => {
    mockLibraryContents([]);
    mockSearchError("network down");

    await buildManager().search("dams");

    expect(postMessage).toHaveBeenCalledTimes(1);
    expect(postMessage).toHaveBeenCalledWith(
      buildWorkerMessage("content search failed", {
        query: "dams",
        error: "network down",
      }),
    );
  });

  it("reports a failure rather than searching without an auth token", async () => {
    mockLibraryContents([]);

    await new ContentSearchManager().search("dams");

    expect(axios.get).not.toHaveBeenCalled();
    expect(postMessage).toHaveBeenCalledTimes(1);
    expect(postMessage).toHaveBeenCalledWith(
      expect.objectContaining({ type: "content search failed", query: "dams" }),
    );
  });

  it("asks nothing of the server for a blank query", async () => {
    mockLibraryContents([]);

    await buildManager().search("   ");

    expect(axios.get).not.toHaveBeenCalled();
    expect(postMessage).not.toHaveBeenCalled();
  });

  it("ignores the answer to a search a newer one superseded", async () => {
    const n1 = newsletter(1);
    const n2 = newsletter(2);
    mockLibraryContents([n1, n2]);
    mockSearchResponseAfterDelay([apiResult(1, 0.3)], 20);
    mockSearchResponse([apiResult(2, 0.9)]);

    const manager = buildManager();
    const first = manager.search("dams");
    await manager.search("silting");
    await first;

    expect(postMessage).toHaveBeenCalledTimes(1);
    expectResultsMessage("silting", [
      { newsletter: n2, rank: 0.9, excerpt: "excerpt 2" },
    ]);
  });

  it("says nothing about a search abandoned when the reader logged out", async () => {
    mockLibraryContents([]);
    mockSearchResponseAfterDelay([apiResult(1, 0.3)], 20);

    const manager = buildManager();
    const search = manager.search("dams");
    manager.clearAuthToken();
    await search;

    expect(postMessage).not.toHaveBeenCalled();
  });
});
