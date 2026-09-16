import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useWindowSize } from "@react-hook/window-size";
import { useAtomValue, useSetAtom } from "jotai";
import { Book, FileEarmarkText, Link45deg } from "react-bootstrap-icons";
import Spinner from "react-bootstrap/Spinner";
import { enqueueToast } from "./Toasts";
import { useColorScheme } from "./useColorScheme";
import { readThemeColors } from "./Theme";
import { AgGridReact, CustomCellRendererProps } from "ag-grid-react";
import {
  ModuleRegistry,
  AllCommunityModule,
  type GridOptions,
  themeQuartz,
  type CellContextMenuEvent,
} from "ag-grid-community";

import { WorkerInstance } from "./WorkerInstance";
import library, { Newsletter } from "./Library";
import {
  newsletterClickedCallbackAtom,
  showNewsletterFileCallbackAtom,
  filterAtom,
  showNewsletterContextMenuCallbackAtom,
  downloadingNewsletterIdsAtom,
  store,
} from "./State";
import { SortableNewsletter } from "./SortableNewsletter";
import { buildMainMessage, FileType } from "./WorkerTypes";
import { files } from "./Files";
import { compareNewslettersForDisplay } from "./compareNewsletters";
import {
  actionForNewsletterClick,
  downloadingNewsletterIds,
  isDownloaded,
  isSourceDownloaded,
  sameNewsletterIds,
  type ClickableNewsletter,
} from "./Downloaded";
import {
  downloadedOnlyAtom,
  newslettersForLibraryList,
} from "./DownloadedOnly";
import { authorWithDomain, sourceUrl } from "./Util";
import { GetBodyHeight } from "./Height";
import {
  NewsletterContextMenu,
  NewsletterContextMenuData,
} from "./NewsletterContextMenu";

ModuleRegistry.registerModules([AllCommunityModule]);

const gridOptions: GridOptions = {
  suppressCellFocus: true,
  columnDefs: [
    {
      field: "id",
      hide: true,
    },
    {
      field: "sortIndex",
      headerName: "Sort",
      filter: false,
      sort: "asc",
      hide: true,
    },
    {
      field: "title",
      cellClassRules: {
        "is-read": (p) => !!p.data?.read,
      },
      flex: 4,
      valueGetter: (p) => ({
        title: p.data.title,
        isDownloaded: isDownloaded(p.data),
        hasSource: isSourceDownloaded(p.data),
        isLink: sourceUrl(p.data.sourceId) !== null,
        isDownloading: p.data.downloadInProgress,
      }),
      // the value is an object for the cell renderer, so tell the quick filter
      // to index the title string instead of "[object Object]"
      getQuickFilterText: (p) => p.value?.title ?? "",
      equals: (a, b) =>
        a?.title === b?.title &&
        a?.isDownloaded === b?.isDownloaded &&
        a?.hasSource === b?.hasSource &&
        a?.isLink === b?.isLink &&
        a?.isDownloading === b?.isDownloading,
      cellRenderer: (params: CustomCellRendererProps<SortableNewsletter>) => {
        return (
          <>
            {params.value.title}
            {params.value.isDownloaded && (
              <Book
                size={13}
                title="Downloaded"
                style={{ verticalAlign: "middle", marginLeft: "3px" }}
              />
            )}
            {params.value.hasSource && (
              <FileEarmarkText
                size={13}
                style={{ verticalAlign: "middle", marginLeft: "3px" }}
              />
            )}
            {params.value.isLink && (
              <Link45deg
                size={13}
                style={{ verticalAlign: "middle", marginLeft: "3px" }}
              />
            )}
            {params.value.isDownloading && (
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
          </>
        );
      },
    },
    {
      field: "author",
      cellClassRules: {
        "is-read": (p) => !!p.data?.read,
      },
      flex: 4,
      // pages saved from the browser show their domain, since the author is often
      // missing or unhelpful for them
      valueGetter: (p) => authorWithDomain(p.data.author, p.data.sourceId),
    },
    {
      field: "createdAt",
      cellDataType: "dateTime",
      cellClassRules: {
        "is-read": (p) => !!p.data?.read,
      },
      flex: 2,
      headerName: "Published",
    },
  ],
  defaultColDef: {
    filter: true,
    onCellContextMenu: (event: CellContextMenuEvent) => {
      // calling event.preventDefault() here doesn't work, have to do it in a click listener on the table wrapper element
      if (event.event === null) {
        return;
      }
      const mouseEvent = event.event as MouseEvent;
      const data: NewsletterContextMenuData = {
        newsletter: event.data as SortableNewsletter,
        mouseX: mouseEvent.clientX + 2,
        mouseY: mouseEvent.clientY - 6,
      };
      store.get(showNewsletterContextMenuCallbackAtom).fn(data);
    },
  },
  onRowClicked: (event) => {
    store
      .get(newsletterClickedCallbackAtom)
      .fn(event.data as SortableNewsletter);
  },
};

interface NewsletterListProps {
  setNewsletterData: (newsletter: Newsletter, contents: ArrayBuffer) => void;
}

interface PendingRequest {
  id: number;
  fileType: FileType;
  // whether the reader opens once the file is here. a newsletter downloaded on
  // demand from the list does not open; the context menu always opens
  open: boolean;
}

function NewsletterList({
  setNewsletterData: setDisplayedNewsletterData,
}: NewsletterListProps) {
  const gridRef = useRef<AgGridReact>(null);
  const pendingRequest = useRef<PendingRequest | null>(null);
  const [newsletters, setNewsletters] = useState<SortableNewsletter[]>([]);
  const [windowWidth, windowHeight] = useWindowSize();
  const inProgressDownloads = useRef<Map<number, Set<FileType>>>(new Map());
  const [contextMenuData, setContextMenuData] =
    useState<NewsletterContextMenuData | null>(null);

  const filter = useAtomValue(filterAtom);
  const downloadedOnly = useAtomValue(downloadedOnlyAtom);
  const setShowNewsletterFileCallback = useSetAtom(
    showNewsletterFileCallbackAtom,
  );
  const setNewsletterClickedCallback = useSetAtom(
    newsletterClickedCallbackAtom,
  );
  const setShowNewsletterContextMenuCallback = useSetAtom(
    showNewsletterContextMenuCallbackAtom,
  );
  const setDownloadingNewsletterIds = useSetAtom(downloadingNewsletterIdsAtom);

  // recompute when the os color scheme flips so the grid tracks bootstrap's
  // light/dark css variables
  const colorScheme = useColorScheme();
  const agTheme = useMemo(() => {
    const colors = readThemeColors();
    return themeQuartz.withParams({
      backgroundColor: colors.bodyBg,
      foregroundColor: colors.bodyColor,
      headerTextColor: colors.bodyColor,
      headerBackgroundColor: colors.bodyBg,
      oddRowBackgroundColor: colors.secondaryBg,
      headerColumnResizeHandleColor: colors.primary,
    });
    // colorScheme drives the re-read of the dom css vars, which the linter can't see
  }, [colorScheme]); // eslint-disable-line react-hooks/exhaustive-deps

  const downloadingIds = useCallback(
    () =>
      downloadingNewsletterIds(
        inProgressDownloads.current,
        pendingRequest.current?.id ?? null,
      ),
    [],
  );

  // the same thing the spinner is drawn from: something is already on its way
  // for this newsletter
  const downloadInProgress = useCallback(
    (id: number) => downloadingIds().has(id),
    [downloadingIds],
  );

  const publishedDownloads = useRef<ReadonlySet<number> | null>(null);
  const publishDownloadingNewsletters = useCallback(() => {
    const ids = downloadingIds();
    const published = publishedDownloads.current;
    if (published !== null && sameNewsletterIds(published, ids)) {
      return;
    }
    publishedDownloads.current = ids;
    setDownloadingNewsletterIds(ids);
  }, [downloadingIds, setDownloadingNewsletterIds]);

  const updateNewsletterDownloadStatus = useCallback(
    (id: number) => {
      publishDownloadingNewsletters();
      setNewsletters((newsletters) => {
        const idx = newsletters.findIndex((n) => n.id === id);
        if (idx >= 0) {
          const updated = [...newsletters];
          updated[idx] = {
            ...updated[idx],
            downloadInProgress: downloadInProgress(id),
          };
          return updated;
        } else {
          return newsletters;
        }
      });
    },
    [setNewsletters, downloadInProgress, publishDownloadingNewsletters],
  );

  const requestFile = useCallback(
    (newsletter: ClickableNewsletter, fileType: FileType, open: boolean) => {
      // a download asked for while an open is already waiting on the same file
      // must not cancel that open
      const pending = pendingRequest.current;
      const openIsPending =
        pending !== null &&
        pending.id === newsletter.id &&
        pending.fileType === fileType &&
        pending.open;
      pendingRequest.current = {
        id: newsletter.id,
        fileType: fileType,
        open: open || openIsPending,
      };
      updateNewsletterDownloadStatus(newsletter.id);
      WorkerInstance.postMessage(
        buildMainMessage("download file", {
          id: newsletter.id,
          fileType: fileType,
          mime:
            fileType == "epub"
              ? "application/epub+zip"
              : newsletter.sourceMimeType,
        }),
      );
    },
    [updateNewsletterDownloadStatus],
  );

  useEffect(() => {
    setShowNewsletterFileCallback({
      fn: (newsletter: ClickableNewsletter, fileType: FileType) => {
        requestFile(newsletter, fileType, true);
      },
    });
  }, [setShowNewsletterFileCallback, requestFile]);

  useEffect(() => {
    setNewsletterClickedCallback({
      fn: (newsletter: ClickableNewsletter) => {
        switch (
          actionForNewsletterClick(
            newsletter,
            downloadInProgress(newsletter.id),
          )
        ) {
          case "open":
            requestFile(newsletter, "epub", true);
            break;
          case "download":
            // the download leaves the list, or the search panel it was clicked
            // in, where it is, so the reader is not dropped into an article
            // minutes after asking for it
            requestFile(newsletter, "epub", false);
            break;
          case "nothing":
            break;
        }
      },
    });
  }, [setNewsletterClickedCallback, requestFile, downloadInProgress]);

  useEffect(() => {
    setShowNewsletterContextMenuCallback({
      fn: (d: NewsletterContextMenuData) => {
        setContextMenuData(d);
      },
    });
  }, [setShowNewsletterContextMenuCallback, setContextMenuData]);

  const updateNewsletters = useCallback(async () => {
    const newsletters = await library().getAllNewsletters();
    const downloading = downloadingIds();
    setNewsletters(
      newsletters
        .filter((n) => !n.deleted)
        .sort(compareNewslettersForDisplay)
        .map((n, i) => {
          return {
            ...n,
            createdAt: new Date(n.createdAt),
            sortIndex: i,
            downloadInProgress: downloading.has(n.id),
          };
        }),
    );
    // the grid won't update after a big download mode pull without this
    setTimeout(() => {
      gridRef.current?.api.refreshCells({ force: true });
    }, 1);
  }, [setNewsletters, downloadingIds]);

  useEffect(() => {
    const listener = WorkerInstance.addMessageListener(async (message) => {
      if (message.type == "newsletters updated") {
        updateNewsletters();
      } else if (message.type == "file fetched") {
        const pending = pendingRequest.current;
        if (
          pending !== null &&
          message.fileType === pending.fileType &&
          message.id === pending.id
        ) {
          pendingRequest.current = null;
          updateNewsletterDownloadStatus(message.id);
          if (!pending.open) {
            return;
          }
          if (message.fileType === "epub") {
            const file = await files().tryReadFile(
              message.fileType,
              message.id,
            );
            const newsletter = await library().getNewsletter(message.id);
            if (file !== null && newsletter !== undefined) {
              const contents = await file.arrayBuffer();
              setDisplayedNewsletterData(newsletter, contents);
            }
          } else {
            const url = await files().tryGetFileURL(
              message.fileType,
              message.id,
            );
            if (url !== null) {
              const handle = window.open(url, "_blank");
              if (handle === null) {
                enqueueToast(
                  "Failed to open source, check popup blocker settings",
                  { variant: "error" },
                );
                URL.revokeObjectURL(url);
              } else {
                handle.addEventListener("unload", () => {
                  URL.revokeObjectURL(url);
                });
              }
            }
          }
        }
      } else if (message.type === "file download status") {
        const downloads = inProgressDownloads.current;
        if (message.status === "in progress") {
          if (!downloads.has(message.id)) {
            downloads.set(message.id, new Set());
          }
          downloads.get(message.id)?.add(message.fileType);
          // a download this client never asked for - one download mode started -
          // becomes visible here, so the published set has to keep up with it
          publishDownloadingNewsletters();
        } else {
          if (
            message.status === "error" ||
            (message.status === "canceled" &&
              pendingRequest.current?.id === message.id &&
              pendingRequest.current?.fileType === message.fileType)
          ) {
            pendingRequest.current = null;
          }
          if (downloads.has(message.id)) {
            downloads.get(message.id)?.delete(message.fileType);
            if (downloads.get(message.id)?.size === 0) {
              downloads.delete(message.id);
            }
          }
          updateNewsletterDownloadStatus(message.id);
        }
      }
    });
    updateNewsletters();
    publishDownloadingNewsletters();
    return () => {
      WorkerInstance.removeMessageListener(listener);
    };
  }, [
    updateNewsletters,
    setDisplayedNewsletterData,
    updateNewsletterDownloadStatus,
    publishDownloadingNewsletters,
  ]);

  useEffect(() => {
    if (gridRef.current && gridRef.current.api) {
      gridRef.current.api.setGridOption("quickFilterText", filter);
    }
  }, [filter]);

  const shownNewsletters = useMemo(
    () => newslettersForLibraryList(newsletters, downloadedOnly),
    [newsletters, downloadedOnly],
  );

  return (
    <>
      <div
        style={{
          height: `${GetBodyHeight(windowHeight)}px`,
          width: `${windowWidth}px`,
        }}
        onContextMenu={(e) => {
          // this doesn't work in the ag grid handlers, so we have to do it here
          e.preventDefault();
        }}
      >
        <AgGridReact
          ref={gridRef}
          theme={agTheme}
          gridOptions={gridOptions}
          rowData={shownNewsletters}
          getRowId={(n) => n.data.id.toString()}
        />
      </div>
      <NewsletterContextMenu
        data={contextMenuData}
        handleClose={() => setContextMenuData(null)}
      />
    </>
  );
}

export default NewsletterList;
