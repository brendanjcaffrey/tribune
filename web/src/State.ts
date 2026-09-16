import { atom, createStore } from "jotai";
import { SortableNewsletter } from "./SortableNewsletter";
import { NewsletterContextMenuData } from "./NewsletterContextMenu";
import { ClickableNewsletter } from "./Downloaded";
import { FileType } from "./WorkerTypes";

export const store = createStore();

export const authVerifiedAtom = atom(false);
export const filterAtom = atom("");
export const anyDownloadErrorsAtom = atom(false);

// opening a newsletter's file: fetch it if it isn't here, then show it
export const showNewsletterFileCallbackAtom = atom({
  fn: (_: SortableNewsletter, __: FileType) => {}, // eslint-disable-line
});

// download a newsletter if it isn't, otherwise open
export const newsletterClickedCallbackAtom = atom({
  fn: (_: ClickableNewsletter) => {}, // eslint-disable-line
});

// the newsletters we have download requests in flight for
export const downloadingNewsletterIdsAtom = atom<ReadonlySet<number>>(
  new Set<number>(),
);

export const showNewsletterContextMenuCallbackAtom = atom({
  fn: (_: NewsletterContextMenuData) => {}, // eslint-disable-line
});

export const clearAuthFnAtom = atom({ fn: () => {} });
export const clearSettingsFnAtom = atom({ fn: () => {} });
