// Shared entry for Vite (src/main.tsx) and Next.js (app-runtime, loaded with ssr:false).
// Picks the chat or the Meridian Console by pathname; react-router is used only inside
// the console chunk.
import { lazy, Suspense } from "react";
import ChatApp from "./chat/ChatApp";

const ConsoleApp = lazy(() => import("./apps/console/ConsoleApp"));

export default function AppRoot() {
  const path = typeof location !== "undefined" ? location.pathname : "/";
  if (path.startsWith("/apps/console")) {
    return (
      <Suspense fallback={<div className="so-loading">Loading Meridian Console…</div>}>
        <ConsoleApp />
      </Suspense>
    );
  }
  return <ChatApp />;
}
