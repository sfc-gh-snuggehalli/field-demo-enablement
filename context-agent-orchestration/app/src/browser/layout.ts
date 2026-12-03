import { useCallback, useEffect, useState } from "react";

// Width of the console drawer (px; undefined = the default 44%) and whether it fills the window.
// The width is remembered across sessions; full screen is not.
const KEY = "meridian.console.width";
export const MIN_CONSOLE = 380;
const MIN_CHAT = 320;
const NAV = 260;

const clamp = (w: number) => Math.round(Math.max(MIN_CONSOLE, Math.min(w, window.innerWidth - NAV - MIN_CHAT)));

export function useConsoleLayout() {
  const [width, setRaw] = useState<number | undefined>(() => {
    const v = Number(localStorage.getItem(KEY));
    return Number.isFinite(v) && v > 0 ? v : undefined;
  });
  const [full, setFull] = useState(false);

  const setWidth = useCallback((w: number | undefined) => {
    const next = w === undefined ? undefined : clamp(w);
    setRaw(next);
    if (next === undefined) localStorage.removeItem(KEY);
    else localStorage.setItem(KEY, String(next));
  }, []);

  // Keep a remembered width valid when the window shrinks; Esc leaves full screen.
  useEffect(() => {
    const onResize = () => setRaw((w) => (w === undefined ? w : clamp(w)));
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setFull(false);
    window.addEventListener("resize", onResize);
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("resize", onResize);
      window.removeEventListener("keydown", onKey);
    };
  }, []);

  return { width, setWidth, full, setFull };
}
