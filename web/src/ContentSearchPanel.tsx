import { useCallback, useEffect, useRef, useState } from "react";
import { useAtomValue } from "jotai";
import { Book } from "react-bootstrap-icons";
import { WorkerInstance } from "./WorkerInstance";
import { buildMainMessage, type ContentSearchResult } from "./WorkerTypes";
import {
  newsletterClickedCallbackAtom,
  downloadingNewsletterIdsAtom,
  showNewsletterContextMenuCallbackAtom,
} from "./State";
import { refreshResults } from "./ContentSearchResults";
import { isDownloaded } from "./Downloaded";
import { authorWithDomain } from "./Util";

import Modal from "react-bootstrap/Modal";
import Form from "react-bootstrap/Form";
import Button from "react-bootstrap/Button";
import Alert from "react-bootstrap/Alert";
import ListGroup from "react-bootstrap/ListGroup";
import Spinner from "react-bootstrap/Spinner";

type ContentSearchState =
  | { kind: "init" }
  | { kind: "in flight" }
  | { kind: "results"; query: string; results: ContentSearchResult[] }
  | { kind: "failed"; query: string; error: string };

function formatPublished(createdAt: string): string {
  return new Date(createdAt).toLocaleDateString();
}

interface ContentSearchPanelProps {
  showContentSearch: boolean;
  newsletterShown: boolean;
  toggleShowContentSearch: () => void;
}

function ContentSearchPanel({
  showContentSearch,
  newsletterShown,
  toggleShowContentSearch,
}: ContentSearchPanelProps) {
  const [query, setQuery] = useState("");
  const [state, setState] = useState<ContentSearchState>({
    kind: "init",
  });
  const shownResults = useRef<ContentSearchResult[] | null>(null);
  const searchGeneration = useRef(0);
  const newsletterClicked = useAtomValue(newsletterClickedCallbackAtom);
  const downloadingNewsletterIds = useAtomValue(downloadingNewsletterIdsAtom);
  const showNewsletterContextMenu = useAtomValue(
    showNewsletterContextMenuCallbackAtom,
  );

  const refresh = useCallback(async () => {
    const current = shownResults.current;
    if (current === null) {
      return;
    }
    const generation = searchGeneration.current;
    const refreshed = await refreshResults(current);
    if (searchGeneration.current !== generation) {
      return;
    }
    shownResults.current = refreshed;
    setState((previous) =>
      previous.kind === "results"
        ? { ...previous, results: refreshed }
        : previous,
    );
  }, []);

  useEffect(() => {
    const listener = WorkerInstance.addMessageListener(async (message) => {
      if (message.type === "content search results") {
        searchGeneration.current += 1;
        shownResults.current = message.results;
        setState({
          kind: "results",
          query: message.query,
          results: message.results,
        });
      } else if (message.type === "content search failed") {
        searchGeneration.current += 1;
        shownResults.current = null;
        setState({
          kind: "failed",
          query: message.query,
          error: message.error,
        });
      } else if (message.type === "newsletters updated") {
        await refresh();
      }
    });
    return () => {
      WorkerInstance.removeMessageListener(listener);
    };
  }, [refresh]);

  const submitContentSearch = (event: React.FormEvent) => {
    event.preventDefault();
    if (query.trim() === "") {
      return;
    }
    searchGeneration.current += 1;
    shownResults.current = null;
    setState({ kind: "in flight" });
    WorkerInstance.postMessage(
      buildMainMessage("run content search", { query }),
    );
  };

  return (
    // the panel is kept out of the way while a newsletter is being read rather
    // than closed, so it is still here with the same results, when the reader
    // comes back from one
    <Modal
      show={showContentSearch && !newsletterShown}
      onHide={toggleShowContentSearch}
      size="lg"
      centered
    >
      <Modal.Header closeButton>
        <Modal.Title>Search</Modal.Title>
      </Modal.Header>
      <Modal.Body>
        <Form onSubmit={submitContentSearch} className="d-flex gap-2 mb-3">
          <Form.Control
            placeholder="Search newsletter text…"
            aria-label="content search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
          <Button type="submit" variant="primary">
            Search
          </Button>
        </Form>
        {state.kind === "in flight" && (
          <div className="text-center">
            <Spinner animation="border" size="sm" />
          </div>
        )}
        {state.kind === "failed" && (
          <Alert variant="danger" className="mb-0">
            Couldn&rsquo;t search for &ldquo;{state.query}&rdquo;: {state.error}
          </Alert>
        )}
        {state.kind === "results" && state.results.length === 0 && (
          <p className="text-muted mb-0">
            No newsletters match &ldquo;{state.query}&rdquo;
          </p>
        )}
        {state.kind === "results" && state.results.length > 0 && (
          <ListGroup variant="flush">
            {state.results.map(({ newsletter, excerpt }) => (
              <ListGroup.Item
                key={newsletter.id}
                action
                onClick={() => newsletterClicked.fn(newsletter)}
                onContextMenu={(e) => {
                  e.preventDefault();
                  showNewsletterContextMenu.fn({
                    newsletter: newsletter,
                    mouseX: e.clientX + 2,
                    mouseY: e.clientY - 6,
                  });
                }}
              >
                {/* a read result is grayed out, the same as a read row in the
                    library list */}
                <div
                  className={
                    newsletter.read ? "fw-semibold is-read" : "fw-semibold"
                  }
                >
                  {newsletter.title}
                  {isDownloaded(newsletter) && (
                    <Book
                      size={13}
                      title="Downloaded"
                      style={{ verticalAlign: "middle", marginLeft: "3px" }}
                    />
                  )}
                  {downloadingNewsletterIds.has(newsletter.id) && (
                    <Spinner
                      animation="border"
                      title="Downloading"
                      style={{
                        width: 12,
                        height: 12,
                        borderWidth: 2,
                        marginLeft: 4,
                        verticalAlign: "middle",
                      }}
                    />
                  )}
                </div>
                <div className="small text-muted">
                  {authorWithDomain(newsletter.author, newsletter.sourceId)}{" "}
                  &middot; {formatPublished(newsletter.createdAt)}
                </div>
                <div className="small">{excerpt}</div>
              </ListGroup.Item>
            ))}
          </ListGroup>
        )}
      </Modal.Body>
    </Modal>
  );
}

export default ContentSearchPanel;
