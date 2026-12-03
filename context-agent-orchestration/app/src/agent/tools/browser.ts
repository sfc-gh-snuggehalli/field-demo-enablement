// Single registry for the client-side browser tools. It feeds both the agent request
// (tool_spec, sent as `generic` tools with no tool_resources => client_side_execute)
// and the UI (activity labels). Shared with the server: keep it free of DOM/Vite APIs.

export interface BrowserToolDef {
  name: string;
  description: string;
  input_schema: { type: "object"; properties: Record<string, unknown>; required?: string[] };
  /** Activity label shown in chat. */
  label: (input: Record<string, any>) => string;
  /** Write-style action subject to data-agent-confirm. */
  write?: boolean;
}

const none = { type: "object" as const, properties: {} };
const testid = { testid: { type: "string", description: "data-testid of the target element" } };

export const BROWSER_TOOLS: BrowserToolDef[] = [
  { name: "browser_open_app", description: "Open a registered Meridian app in the user's browser sidebar. appId is one of the registered app ids (e.g. 'console').", input_schema: { type: "object", properties: { appId: { type: "string" } }, required: ["appId"] }, label: (i) => `Opening ${i.appId}…` },
  { name: "browser_navigate", description: "Navigate the sidebar to a URL. Must be within a registered app (e.g. /apps/console, /apps/console/accounts/MER-00042, /apps/console/evals).", input_schema: { type: "object", properties: { url: { type: "string" } }, required: ["url"] }, label: (i) => `Navigating to ${i.url}` },
  { name: "browser_back", description: "Go back in the sidebar history.", input_schema: none, label: () => "Going back" },
  { name: "browser_forward", description: "Go forward in the sidebar history.", input_schema: none, label: () => "Going forward" },
  { name: "browser_refresh", description: "Reload the sidebar page.", input_schema: none, label: () => "Refreshing page" },
  { name: "browser_get_page", description: "Return url, title and a simplified accessibility tree (role, label, testid, text, value) of the sidebar page. Call this before click/fill/select.", input_schema: none, label: () => "Reading page" },
  { name: "browser_get_text", description: "Return the visible text of the page or of an element (testid or CSS selector).", input_schema: { type: "object", properties: { selector: { type: "string" } } }, label: (i) => `Reading text${i.selector ? ` of ${i.selector}` : ""}` },
  { name: "browser_click", description: "Click an element by data-testid.", input_schema: { type: "object", properties: testid, required: ["testid"] }, label: (i) => `Clicking ${i.testid}`, write: true },
  { name: "browser_fill", description: "Type a value into an input by data-testid.", input_schema: { type: "object", properties: { ...testid, value: { type: "string" } }, required: ["testid", "value"] }, label: (i) => `Filling ${i.testid} = ${i.value}`, write: true },
  { name: "browser_select", description: "Choose an option in a select by data-testid (value is the option value, e.g. FAILED).", input_schema: { type: "object", properties: { ...testid, value: { type: "string" } }, required: ["testid", "value"] }, label: (i) => `Filtering ${String(i.testid).replace(/^.*-filter-/, "")} = ${i.value}`, write: true },
  { name: "browser_get_table", description: "Return the rows of a table (by data-testid) as JSON objects keyed by column header.", input_schema: { type: "object", properties: testid, required: ["testid"] }, label: (i) => `Reading table ${i.testid}` },
  { name: "browser_highlight", description: "Visually outline an element (by data-testid) so the user sees it.", input_schema: { type: "object", properties: testid, required: ["testid"] }, label: (i) => `Highlighting ${i.testid}` },
  { name: "browser_screenshot", description: "Optional: return a PNG data URL of the sidebar app view.", input_schema: none, label: () => "Capturing screenshot" },
];

export const BROWSER_TOOL_NAMES = new Set(BROWSER_TOOLS.map((t) => t.name));

/** Agent API tool specs: `generic` tools with no tool_resources run client-side. */
export function browserToolSpecs() {
  return BROWSER_TOOLS.map((t) => ({ tool_spec: { type: "generic", name: t.name, description: t.description, input_schema: t.input_schema } }));
}

export function browserToolLabel(name: string, input: Record<string, any>): string {
  const t = BROWSER_TOOLS.find((x) => x.name === name);
  return t ? t.label(input ?? {}) : name;
}

/** Guidance appended to the orchestration instructions whenever the browser tools are sent. */
export function browserToolGuidance(businessDate: string): string {
  return `

## Browser sidebar (client-side tools)
The user has a Meridian Console sidebar you can drive with the browser_* tools. Data is current as of ${businessDate}.
When the user says show, open, display or find, do it in the console as well as answering:
- Accounts /apps/console: input account-search, button account-search-go, table accounts-table, rows account-row-<account id>
- Account 360 /apps/console/accounts/<account id>: tiles kpi-gmv, kpi-pipeline, kpi-features, kpi-apps, kpi-health; table account-trend
- Eval scorecard /apps/console/evals: select scorecard-metric; tables scorecard-<suite>
- Compare paths /apps/console/compare: input compare-question, button compare-run (takes up to a minute); panels compare-agent_api, compare-profile_mcp, compare-domain_mcp
Account ids look like MER-00042. Call browser_get_page before clicking, filling or selecting; read results with browser_get_table and summarize them.`;
}
