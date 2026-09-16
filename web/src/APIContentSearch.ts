export interface APIContentSearch {
  result: APIContentSearchResult[];
}

export interface APIContentSearchResult {
  id: number;
  rank: number;
  excerpt: string;
}
