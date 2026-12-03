"use client";
// One UI: the shared AppRoot (chat or Meridian Console by pathname), client-only.
import dynamic from "next/dynamic";
import { setDefaultBrand } from "../../meridian/src/brand/brand.config";

setDefaultBrand(process.env.NEXT_PUBLIC_BRAND);

const AppRoot = dynamic(() => import("../../meridian/src/AppRoot"), { ssr: false });

export default function Page() {
  return <AppRoot />;
}
