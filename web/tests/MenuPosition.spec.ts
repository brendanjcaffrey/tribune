import { describe, expect, it } from "vitest";
import { menuPlacement } from "../src/MenuPosition";

const VIEWPORT = { width: 1000, height: 800 };
const MENU = { width: 200, height: 300 };

describe("menuPlacement", () => {
  it("opens at the cursor when there is room", () => {
    expect(menuPlacement({ x: 100, y: 100 }, MENU, VIEWPORT)).toEqual({
      left: 100,
      top: 100,
    });
  });

  it("pulls a menu opened near the bottom back inside the screen", () => {
    // 700 + 300 would run 200px past the bottom
    const { top } = menuPlacement({ x: 100, y: 700 }, MENU, VIEWPORT);
    expect(top).toBe(496);
    expect(top + MENU.height).toBeLessThanOrEqual(VIEWPORT.height);
  });

  it("pulls a menu opened near the right edge back inside the screen", () => {
    const { left } = menuPlacement({ x: 950, y: 100 }, MENU, VIEWPORT);
    expect(left).toBe(796);
    expect(left + MENU.width).toBeLessThanOrEqual(VIEWPORT.width);
  });

  it("pulls back on both axes at once in the bottom corner", () => {
    expect(menuPlacement({ x: 990, y: 790 }, MENU, VIEWPORT)).toEqual({
      left: 796,
      top: 496,
    });
  });

  it("leaves a menu that ends exactly at the margin where it is", () => {
    expect(menuPlacement({ x: 796, y: 496 }, MENU, VIEWPORT)).toEqual({
      left: 796,
      top: 496,
    });
  });

  // the last items are unreachable either way, but the first ones should not be
  // pushed off the top as well
  it("starts a menu taller than the screen at the top", () => {
    const tall = { width: 200, height: 900 };
    expect(menuPlacement({ x: 100, y: 400 }, tall, VIEWPORT).top).toBe(4);
  });

  it("never places a menu off the top or left", () => {
    expect(menuPlacement({ x: 0, y: 0 }, MENU, VIEWPORT)).toEqual({
      left: 4,
      top: 4,
    });
  });
});
