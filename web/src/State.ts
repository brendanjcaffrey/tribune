import { atom, createStore } from "jotai";
import { SortableNewsletter } from "./SortableNewsletter";
import { NewsletterContextMenuData } from "./NewsletterContextMenu";
import { FileType } from "./WorkerTypes";

export const store = createStore();

export const authVerifiedAtom = atom(false);
export const filterAtom = atom("");
export const anyDownloadErrorsAtom = atom(false);

// opening a newsletter's file: fetch it if it isn't here, then show it
export const showNewsletterFileCallbackAtom = atom({
  fn: (_: SortableNewsletter, __: FileType) => {}, // eslint-disable-line
});

// download a newsletter without opening it afterwards
export const downloadNewsletterCallbackAtom = atom({
  fn: (_: SortableNewsletter) => {}, // eslint-disable-line
});

export const showNewsletterContextMenuCallbackAtom = atom({
  fn: (_: NewsletterContextMenuData) => {}, // eslint-disable-line
});

export const clearAuthFnAtom = atom({ fn: () => {} });
export const clearSettingsFnAtom = atom({ fn: () => {} });
