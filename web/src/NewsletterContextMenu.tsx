import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { WorkerInstance } from "./WorkerInstance";
import { buildMainMessage } from "./WorkerTypes";
import { useAtomValue } from "jotai";
import { showNewsletterFileCallbackAtom } from "./State";
import { openSourceUrl, sourceUrl } from "./Util";
import type { Newsletter } from "./Library";
import type { ClickableNewsletter } from "./Downloaded";
import { menuPlacement, type MenuPlacement } from "./MenuPosition";

import {
  Book,
  BoxArrowUpRight,
  Envelope,
  EnvelopeOpen,
  FileEarmarkText,
  Trash,
} from "react-bootstrap-icons";

export type ContextMenuNewsletter = ClickableNewsletter &
  Pick<Newsletter, "read" | "sourceId">;

export interface NewsletterContextMenuData {
  newsletter: ContextMenuNewsletter;
  mouseX: number;
  mouseY: number;
}

export interface NewsletterContextMenuProps {
  data: NewsletterContextMenuData | null;
  handleClose: () => void;
}

export function NewsletterContextMenu({
  data,
  handleClose,
}: NewsletterContextMenuProps) {
  const showNewsletterFileCallback = useAtomValue(
    showNewsletterFileCallbackAtom,
  );
  const menuRef = useRef<HTMLDivElement>(null);

  const showEpub = () => {
    if (!data) {
      return;
    }
    showNewsletterFileCallback.fn(data.newsletter, "epub");
    handleClose();
  };

  const showSource = () => {
    if (!data) {
      return;
    }
    showNewsletterFileCallback.fn(data.newsletter, "source");
    handleClose();
  };

  // newsletters saved from a web page keep the page url as their source id, so it can
  // be handed off to a new tab
  const url = sourceUrl(data?.newsletter.sourceId);

  const openUrl = () => {
    if (url === null) {
      return;
    }
    openSourceUrl(url);
    handleClose();
  };

  // the menu is laid out at the cursor, then measured & moved back inside the
  // screen if it would hang off an edge. it stays hidden until that has
  // happened, so it is never painted in the wrong place first
  const [placement, setPlacement] = useState<MenuPlacement | null>(null);
  useLayoutEffect(() => {
    const menu = menuRef.current;
    if (data === null || menu === null) {
      setPlacement(null);
      return;
    }
    const { width, height } = menu.getBoundingClientRect();
    setPlacement(
      menuPlacement(
        { x: data.mouseX, y: data.mouseY },
        { width: width, height: height },
        { width: window.innerWidth, height: window.innerHeight },
      ),
    );
  }, [data]);

  const [isRead, setIsRead] = useState(data?.newsletter.read ?? false);
  useEffect(() => {
    if (data) {
      setIsRead(data.newsletter.read);
    }
  }, [data]);

  // close on click outside or escape, mirroring the old mui menu backdrop
  useEffect(() => {
    if (data === null) {
      return;
    }
    const onPointerDown = (event: MouseEvent) => {
      if (menuRef.current && !menuRef.current.contains(event.target as Node)) {
        handleClose();
      }
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        handleClose();
      }
    };
    document.addEventListener("mousedown", onPointerDown);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("mousedown", onPointerDown);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [data, handleClose]);

  const markAsRead = () => {
    if (!data) {
      return;
    }
    WorkerInstance.postMessage(
      buildMainMessage("mark newsletter as read", {
        id: data.newsletter.id,
      }),
    );
    handleClose();
  };

  const markAsUnread = () => {
    if (!data) {
      return;
    }
    WorkerInstance.postMessage(
      buildMainMessage("mark newsletter as unread", {
        id: data.newsletter.id,
      }),
    );
    handleClose();
  };

  const markDeleted = () => {
    if (!data) {
      return;
    }
    WorkerInstance.postMessage(
      buildMainMessage("mark newsletter as deleted", {
        id: data.newsletter.id,
      }),
    );
    handleClose();
  };

  if (data === null) {
    return null;
  }

  const itemClass = "dropdown-item d-flex align-items-center gap-2";

  return (
    <div
      ref={menuRef}
      className="dropdown-menu show"
      style={{
        position: "fixed",
        top: placement?.top ?? data.mouseY,
        left: placement?.left ?? data.mouseX,
        visibility: placement === null ? "hidden" : "visible",
        zIndex: 1080,
      }}
    >
      {isRead ? (
        <button className={itemClass} onClick={markAsUnread}>
          <Envelope /> Mark as Unread
        </button>
      ) : (
        <button className={itemClass} onClick={markAsRead}>
          <EnvelopeOpen /> Mark as Read
        </button>
      )}
      <button className={itemClass} onClick={showEpub}>
        <Book /> Open in Reader
      </button>
      <button className={itemClass} onClick={showSource}>
        <FileEarmarkText /> Open Source
      </button>
      {url !== null && (
        <button className={itemClass} onClick={openUrl}>
          <BoxArrowUpRight /> Open URL
        </button>
      )}
      <button className={`${itemClass} text-danger`} onClick={markDeleted}>
        <Trash /> Delete
      </button>
    </div>
  );
}
