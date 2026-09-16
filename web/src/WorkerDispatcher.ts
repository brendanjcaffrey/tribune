import { Mutex } from "async-mutex";
import { DownloadManager } from "./DownloadManager";
import library from "./Library";
import { ContentSearchManager } from "./ContentSearchManager";
import { SyncManager } from "./SyncManager";
import { UpdateManager } from "./UpdateManager";
import { MainToWorkerMessage } from "./WorkerTypes";
import axios from "axios";

axios.defaults.headers.common["X-Requested-With"] = "XMLHttpRequest";

const mutex = new Mutex();
const downloadManager = new DownloadManager(mutex);
const syncManager = new SyncManager(downloadManager, mutex);
const updateManager = new UpdateManager();
const contentSearchManager = new ContentSearchManager();

library().setInitializedListener(async () => {
  syncManager.setLibraryInitialized();
  updateManager.setLibraryInitialized();
  downloadManager.setLibraryInitialized();
});

onmessage = async (ev: MessageEvent<MainToWorkerMessage>) => {
  const msg = ev.data;

  switch (msg.type) {
    case "set auth token":
      syncManager.setAuthToken(msg.authToken);
      downloadManager.setAuthToken(msg.authToken);
      updateManager.setAuthToken(msg.authToken);
      contentSearchManager.setAuthToken(msg.authToken);
      break;
    case "clear auth token":
      syncManager.clearAuthToken();
      downloadManager.clearAuthToken();
      updateManager.clearAuthToken();
      contentSearchManager.clearAuthToken();
      break;
    case "start sync":
      syncManager.forceSyncLibrary(!msg.background);
      break;
    case "download file":
      downloadManager.startDownload(msg);
      break;
    case "set download mode":
      downloadManager.setDownloadMode(msg.enabled);
      break;
    case "set download pdfs":
      downloadManager.setDownloadPDFs(msg.enabled);
      break;
    case "run content search":
      contentSearchManager.search(msg.query);
      break;
    case "mark newsletter as read":
      updateManager.markNewsletterAsRead(msg.id);
      break;
    case "mark newsletter as unread":
      await updateManager.markNewsletterAsUnread(msg.id);
      downloadManager.checkForDownloads();
      break;
    case "mark newsletter as deleted":
      updateManager.markNewsletterAsDeleted(msg.id);
      break;
    case "update newsletter progress":
      updateManager.updateNewsletterProgress(msg.id, msg.progress);
      break;
    default:
      console.error("Unknown message type:", msg);
      break;
  }
};
