import { useEffect, useState } from "react";
import { WorkerInstance } from "./WorkerInstance";
import { buildMainMessage, type ContentSearchResult } from "./WorkerTypes";
import { authorWithDomain } from "./Util";

import Modal from "react-bootstrap/Modal";
import Form from "react-bootstrap/Form";
import Button from "react-bootstrap/Button";
import Alert from "react-bootstrap/Alert";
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
  toggleShowContentSearch: () => void;
}

function ContentSearchPanel({
  showContentSearch,
  toggleShowContentSearch,
}: ContentSearchPanelProps) {
  const [query, setQuery] = useState("");
  const [state, setState] = useState<ContentSearchState>({
    kind: "init",
  });

  useEffect(() => {
    const listener = WorkerInstance.addMessageListener((message) => {
      if (message.type === "content search results") {
        setState({
          kind: "results",
          query: message.query,
          results: message.results,
        });
      } else if (message.type === "content search failed") {
        setState({
          kind: "failed",
          query: message.query,
          error: message.error,
        });
      }
    });
    return () => {
      WorkerInstance.removeMessageListener(listener);
    };
  }, []);

  const submitContentSearch = (event: React.FormEvent) => {
    event.preventDefault();
    if (query.trim() === "") {
      return;
    }
    setState({ kind: "in flight" });
    WorkerInstance.postMessage(
      buildMainMessage("run content search", { query }),
    );
  };

  return (
    <Modal
      show={showContentSearch}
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
            No newsletters say &ldquo;{state.query}&rdquo;
          </p>
        )}
        {state.kind === "results" &&
          state.results.map(({ newsletter, excerpt }) => (
            <div key={newsletter.id} className="mb-3">
              <div className="fw-semibold">{newsletter.title}</div>
              <div className="small text-muted">
                {authorWithDomain(newsletter.author, newsletter.sourceId)}{" "}
                &middot; {formatPublished(newsletter.createdAt)}
              </div>
              <div className="small">{excerpt}</div>
            </div>
          ))}
      </Modal.Body>
    </Modal>
  );
}

export default ContentSearchPanel;
