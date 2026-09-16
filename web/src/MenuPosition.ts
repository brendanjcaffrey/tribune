// the gap kept between the menu and the edge of the screen
const VIEWPORT_MARGIN = 4;

export interface Point {
  x: number;
  y: number;
}

export interface Size {
  width: number;
  height: number;
}

export interface MenuPlacement {
  left: number;
  top: number;
}

export function menuPlacement(
  cursor: Point,
  menu: Size,
  viewport: Size,
): MenuPlacement {
  return {
    left: withinViewport(cursor.x, menu.width, viewport.width),
    top: withinViewport(cursor.y, menu.height, viewport.height),
  };
}

function withinViewport(at: number, size: number, available: number): number {
  const furthest = available - size - VIEWPORT_MARGIN;
  return Math.max(VIEWPORT_MARGIN, Math.min(at, furthest));
}
