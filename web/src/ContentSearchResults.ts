import library from "./Library";
import type { ContentSearchResult } from "./WorkerTypes";

export async function refreshResults(
  results: ContentSearchResult[],
): Promise<ContentSearchResult[]> {
  const refreshed: ContentSearchResult[] = [];
  for (const result of results) {
    const newsletter = await library().getNewsletter(result.newsletter.id);
    if (newsletter === undefined) {
      refreshed.push(result);
      continue;
    }
    if (newsletter.deleted) {
      continue;
    }
    refreshed.push({ ...result, newsletter });
  }
  return refreshed;
}
