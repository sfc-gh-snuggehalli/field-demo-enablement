// brand.config.ts — the single place that controls branding. Re-brand by adding an entry
// here plus assets in public/brand/<brandId>/, then set VITE_BRAND / NEXT_PUBLIC_BRAND.
// Shared code: no import.meta.env and no asset imports (assets are URLs under /brand).

export interface Palette {
  primary: string;
  secondary: string;
  accent: string;
  accentLight: string;
  accentLight2: string;
  accentTint: string;
  accentTint2: string;
  background: string;
  surface: string;
  card: string;
  border: string;
  text: string;
  textMuted: string;
  textMuted2: string;
  success: string;
  warning: string;
  danger: string;
  power: string;
}

export interface BrandMark {
  viewBox: string;
  /** Static body of the mark (filled with primary/text). */
  basePath: string;
  /** The detachable accent stroke (the Meridian arc) that animates. */
  accentPath: string;
  accentWidth: number;
  /** Center the accent orbits around while thinking. */
  orbit: { cx: number; cy: number; r: number };
}

export interface BrandConfig {
  id: string;
  productName: string;
  productPrefix: string; // "Meridian"
  productSuffix: string; // "Assist" (rendered in accent)
  companyName: string;
  logo: { light: string; dark: string; mark: string };
  favicon: string;
  font: string;
  theme: Palette;
  darkTheme: Palette;
  mark: BrandMark;
  animation: { name: string; orbitMs: number; trail: [string, string] };
  emptyPrompt: string;
  powerModeAllowed: boolean;
}

const meridianMark: BrandMark = {
  viewBox: "0 0 64 64",
  basePath: "M8 56 V8 H19 L32 29 L45 8 H56 V56 H45 V27 L32 47 L19 27 V56 Z",
  accentPath: "M5 38 C20 29 44 29 59 38",
  accentWidth: 6,
  orbit: { cx: 32, cy: 32, r: 24 },
};

const FONT = "Inter, system-ui, -apple-system, 'Segoe UI', sans-serif";

export const BRANDS: Record<string, BrandConfig> = {
  meridian: {
    id: "meridian",
    productName: "Meridian Assist",
    productPrefix: "Meridian",
    productSuffix: "Assist",
    companyName: "Meridian Payments",
    logo: { light: "/brand/meridian/logo.svg", dark: "/brand/meridian/logo-dark.svg", mark: "/brand/meridian/mark.svg" },
    favicon: "/brand/meridian/mark.svg",
    font: FONT,
    theme: {
      primary: "#1B1F3B", secondary: "#565B78", accent: "#6D4AFF", accentLight: "#9A82FF", accentLight2: "#C3B6FF",
      accentTint: "#F1EDFF", accentTint2: "#E2DAFF", background: "#FFFFFF", surface: "#F6F6FA", card: "#FFFFFF",
      border: "#E4E4EE", text: "#1B1F3B", textMuted: "#565B78", textMuted2: "#A0A3B8", success: "#16A34A",
      warning: "#D97706", danger: "#DC2626", power: "#0E7490",
    },
    darkTheme: {
      primary: "#F2F2F8", secondary: "#A0A3B8", accent: "#8B6DFF", accentLight: "#9A82FF", accentLight2: "#C3B6FF",
      accentTint: "#2A2550", accentTint2: "#352D66", background: "#11132A", surface: "#181B38", card: "#1F2346",
      border: "#2E3260", text: "#F2F2F8", textMuted: "#A0A3B8", textMuted2: "#6B6F8C", success: "#4ADE80",
      warning: "#FBBF24", danger: "#F87171", power: "#67E8F9",
    },
    mark: meridianMark,
    animation: { name: "spark-and-settle", orbitMs: 1700, trail: ["#9A82FF", "#C3B6FF"] },
    emptyPrompt: "Ask about merchants, products, partners or pipeline",
    powerModeAllowed: false,
  },
};

let defaultBrand = "meridian";

/** Vite: setDefaultBrand(import.meta.env.VITE_BRAND); Next.js: setDefaultBrand(process.env.NEXT_PUBLIC_BRAND). */
export function setDefaultBrand(id: string | undefined): void {
  if (id && BRANDS[id]) defaultBrand = id;
}

export function getBrand(id?: string): BrandConfig {
  return BRANDS[id ?? defaultBrand] ?? BRANDS.meridian;
}
