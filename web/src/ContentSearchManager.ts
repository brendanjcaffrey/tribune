import axios from "axios";
import library from "./Library";
import { buildWorkerMessage, type ContentSearchResult } from "./WorkerTypes";
import type { APIContentSearch } from "./APIContentSearch";

export class ContentSearchManager {
  private authToken: string | null = null;
  private abortController: AbortController | null = null;
  private latestSearch: number = 0;

  public setAuthToken(authToken: string) {
    this.authToken = authToken;
  }

  public clearAuthToken() {
    this.authToken = null;
    if (this.abortController) {
      this.abortController.abort();
      this.abortController = null;
    }
  }

  public async search(query: string): Promise<void> {
    const searchText = query.trim();
    if (searchText === "") {
      return;
    }

    if (this.authToken === null) {
      this.reportFailure(searchText, "not signed in");
      return;
    }

    // a newer query supersedes whatever is in flight
    if (this.abortController) {
      this.abortController.abort();
    }
    const abortController = new AbortController();
    this.abortController = abortController;
    const search = ++this.latestSearch;

    try {
      const { data } = await axios.get<APIContentSearch>("/search", {
        signal: abortController.signal,
        headers: { Authorization: `Bearer ${this.authToken}` },
        params: { query: searchText },
      });
      if (this.abandoned(search, abortController)) {
        return;
      }
      postMessage(
        buildWorkerMessage("content search results", {
          query: searchText,
          results: await this.joinAgainstLibrary(data),
        }),
      );
    } catch (error) {
      if (this.abandoned(search, abortController)) {
        return;
      }
      console.error(error);
      this.reportFailure(
        searchText,
        error instanceof Error ? error.message : "unknown error",
      );
    } finally {
      if (this.abortController === abortController) {
        this.abortController = null;
      }
    }
  }

  // either a newer search replaced this one or the reader logged out while it
  // was in flight
  private abandoned(search: number, abortController: AbortController): boolean {
    return search !== this.latestSearch || abortController.signal.aborted;
  }

  // the response carries ids, ranks and excerpts only, so title, author and
  // dates come from the local library
  private async joinAgainstLibrary(
    data: APIContentSearch,
  ): Promise<ContentSearchResult[]> {
    const results: ContentSearchResult[] = [];
    for (const row of data.result) {
      const newsletter = await library().getNewsletter(row.id);
      if (newsletter === undefined || newsletter.deleted) {
        continue;
      }
      results.push({ newsletter, rank: row.rank, excerpt: row.excerpt });
    }
    return results;
  }

  private reportFailure(query: string, error: string) {
    postMessage(buildWorkerMessage("content search failed", { query, error }));
  }
}
