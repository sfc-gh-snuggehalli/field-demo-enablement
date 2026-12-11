/* One Agent, Every Department: report app. Reads window.RECORDING (report/data.js,
   written by lab/record.py). When served by lab/live_server.py it can also run a
   scenario live and stream its steps into the same diagram. No external code. */
(function () {
  'use strict';
  const R = window.RECORDING || { scenarios: [], groups: [], role_model: { nodes: [], edges: [], grants: {} } };
  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  // Minimal markdown for agent answers: escape first, then bold and line breaks.
  const md = (s) => esc(s).replace(/\*\*(.+?)\*\*/g, '<b>$1</b>').replace(/`([^`]+)`/g, '<code>$1</code>').replace(/\n/g, '<br>');
  // Step descriptions are authored by lab/replay_steps.py and may contain <b>; nothing else is allowed.
  const safeD = (s) => esc(s).replace(/&lt;(\/?)b&gt;/g, '<$1b>');

  // ── Architecture model ────────────────────────────────────────────────
  const TIERS = [
    { label: 'USERS & IDENTITY', x: 14, w: 214 },
    { label: 'ACCESS SURFACES', x: 242, w: 210 },
    { label: 'SNOWFLAKE CONTROL PLANE', x: 466, w: 590 },
    { label: 'OBSERVABILITY', x: 1068, w: 198 },
  ];
  const N = {
    users:    { x: 28,  y: 56,  w: 186, t: 'Basinview people', s: 'Fiona · Omar · Sofia · Dana · Casey', c: '#29B5E8' },
    idp:      { x: 28,  y: 156, w: 186, t: 'Identity provider', s: 'Entra ID · key pair in the lab', c: '#29B5E8' },
    extapp:   { x: 28,  y: 256, w: 186, t: 'External assistant app', s: 'passes the user token through', c: '#29B5E8' },
    svcacct:  { x: 28,  y: 376, w: 186, t: 'Shared service account', s: 'pattern to avoid', c: '#F59E0B' },
    cowork:   { x: 256, y: 56,  w: 182, t: 'Snowsight / CoWork', s: 'role selected in the UI', c: '#7C3AED' },
    rest:     { x: 256, y: 156, w: 182, t: 'Agents REST API', s: 'agents/…:run · streamed', c: '#7C3AED' },
    mcp:      { x: 256, y: 256, w: 182, t: 'Managed MCP server', s: 'FIELD_OPS_MCP · agent only', c: '#7C3AED' },
    session:  { x: 480, y: 56,  w: 170, t: 'Session and roles', s: 'default + secondary roles', c: '#10B981' },
    agent:    { x: 480, y: 156, w: 170, t: 'Cortex Agent', s: 'shared agent or profile', c: '#10B981' },
    precheck: { x: 480, y: 256, w: 170, t: 'Tool access check', s: 'tool_not_accessible: accept', c: '#10B981' },
    sv_fin:   { x: 672, y: 56,  w: 180, t: 'SV_FINANCE', s: 'Finance tool', c: '#29B5E8' },
    sv_ops:   { x: 672, y: 136, w: 180, t: 'SV_OPERATIONS', s: 'Operations tool', c: '#29B5E8' },
    sv_ref:   { x: 672, y: 216, w: 180, t: 'SV_ASSET_REFERENCE', s: 'Reference tool', c: '#29B5E8' },
    sv_core:  { x: 672, y: 296, w: 180, t: 'SV_CORE_DIRECT', s: 'on core tables', c: '#F59E0B' },
    dp_fin:   { x: 868, y: 56,  w: 180, t: 'Finance views', s: 'BASINVIEW_DP_FINANCE', c: '#29B5E8' },
    dp_ops:   { x: 868, y: 136, w: 180, t: 'Operations views', s: 'BASINVIEW_DP_OPERATIONS', c: '#29B5E8' },
    certified:{ x: 868, y: 216, w: 180, t: 'Certified views', s: 'BASINVIEW_CERTIFIED', c: '#29B5E8' },
    core:     { x: 868, y: 296, w: 180, t: 'Governed core', s: 'BASINVIEW_CORE', c: '#10B981' },
    policies: { x: 868, y: 376, w: 180, t: 'Row access + masking', s: 'entitlements · tags', c: '#EF4444' },
    usage:    { x: 1082, y: 56,  w: 170, t: 'Agent usage', s: 'per user · traces', c: '#F59E0B' },
    ah:       { x: 1082, y: 296, w: 170, t: 'ACCESS_HISTORY', s: 'base objects', c: '#F59E0B' },
    qh:       { x: 1082, y: 376, w: 170, t: 'QUERY_HISTORY', s: 'user · role · agent', c: '#F59E0B' },
  };
  const NH = 58;
  // [from, to, route]: route 'r' bends out along the right side (same-column edges that skip nodes).
  const EDGES = [
    ['users', 'idp'], ['idp', 'extapp'], ['users', 'cowork'], ['extapp', 'rest'], ['extapp', 'mcp'],
    ['extapp', 'svcacct'], ['svcacct', 'rest'], ['rest', 'session'], ['mcp', 'session'], ['cowork', 'session'],
    ['session', 'agent'], ['agent', 'precheck'], ['precheck', 'sv_fin'], ['precheck', 'sv_ops'], ['precheck', 'sv_ref'],
    ['precheck', 'sv_core'], ['sv_fin', 'dp_fin'], ['sv_ops', 'dp_ops'], ['sv_ref', 'certified'], ['sv_core', 'core'],
    ['dp_fin', 'core', 'r'], ['dp_ops', 'core', 'r'], ['certified', 'core'], ['core', 'policies'], ['policies', 'qh'], ['qh', 'ah'],
  ];

  const DETAIL = {
    users: { h: 'Basinview people', objs: ['BASINVIEW_FIONA', 'BASINVIEW_OMAR', 'BASINVIEW_SOFIA', 'BASINVIEW_DANA', 'BASINVIEW_CASEY'],
      dl: [['Type', 'TYPE = PERSON users with an IdP-style LOGIN_NAME (fiona.finance@basinview.example) and no password.'],
           ['Roles', 'One functional role each, set as DEFAULT_ROLE. Dana also holds BASINVIEW_CORE_ANALYST.'],
           ['Secondary roles', 'DEFAULT_SECONDARY_ROLES = () so an agent runs with the default role only.']] },
    idp: { h: 'Identity provider', objs: ['BASINVIEW_ENTRA_OAUTH (template)'],
      dl: [['Production', 'External OAuth (Entra ID). Snowflake validates the token and maps the upn claim to LOGIN_NAME. EXTERNAL_OAUTH_ANY_ROLE_MODE = DISABLE: the role comes from the token scope.'],
           ['In this lab', 'Key-pair JWTs signed per persona: the same request shape with token type KEYPAIR_JWT.'],
           ['Template', 'lab/external_oauth.sql (placeholder-guarded, not run by default).']] },
    extapp: { h: 'External assistant app', objs: ['lab/external_app.py'],
      dl: [['Pattern', 'Token passthrough: forward the signed-in user\'s own token unchanged. The app holds no Snowflake secret.'],
           ['Headers', 'Authorization: Bearer <user token> · X-Snowflake-Authorization-Token-Type: OAUTH'],
           ['Two ways in', 'REST agents/FIELD_OPS_ASSISTANT:run, or MCP tools/call field_ops_assistant. Same agent, same governance.']] },
    svcacct: { h: 'Shared service account (avoid)', objs: ['BASINVIEW_APP_SVC', 'BASINVIEW_APP_SERVICE'],
      dl: [['What happens', 'Every user\'s question runs with the service account\'s role, which ends up holding every department it serves.'],
           ['Result', 'Omar gets Finance data, and history records the service account, not Omar.'],
           ['Instead', 'Pass each user\'s token through.']] },
    cowork: { h: 'Snowsight / CoWork', objs: ['AI & ML → Agents'],
      dl: [['Role', 'The role selected in the UI authorizes the run; if none, the user\'s default role.'],
           ['Warnings', 'Inaccessible tools are shown with the answer.']] },
    rest: { h: 'Agents REST API', objs: ['POST /api/v2/databases/BASINVIEW_AI/schemas/AGENTS/agents/FIELD_OPS_ASSISTANT:run'],
      dl: [['Role', 'X-Snowflake-Role header, else the user\'s default role.'],
           ['Stream', 'response.warning (399569) arrives before the first model call; tool_use / tool_result carry the SQL and rows.']] },
    mcp: { h: 'Managed MCP server', objs: ['BASINVIEW_AI.AGENTS.FIELD_OPS_MCP'],
      dl: [['Spec', 'Two CORTEX_AGENT_RUN tools: basinview_assist (the profile) and field_ops_assistant, readOnlyHint true. No SYSTEM_EXECUTE_SQL on this server. Snowflake adds three async helper tools for long runs.'],
           ['Grants', 'USAGE on the MCP server does not grant the tools; the caller also needs USAGE on the agent. CREATE OR REPLACE drops grants.'],
           ['Data leaves Snowflake', 'Tool results go to the MCP client and its model provider. Decide what the agent may return.']] },
    session: { h: 'Session and roles', objs: ['DEFAULT_ROLE', 'DEFAULT_SECONDARY_ROLES'],
      dl: [['Primary role', 'Comes from the token scope (OAuth) or the user\'s default role (key pair).'],
           ['Secondary roles', 'With (\'ALL\') every granted role is active for the agent\'s queries and for IS_ROLE_IN_SESSION.'],
           ['Check', 'QUERY_HISTORY ROLE_NAME shows the primary role; ACCOUNT_USAGE SECONDARY_ROLE_STATS shows the rest.']] },
    agent: { h: 'Cortex Agent: two ways to build the front door', objs: ['BASINVIEW_AI.AGENTS.FIELD_OPS_ASSISTANT', 'BASINVIEW_AI.AGENTS.BASINVIEW_ASSIST (profile)', 'BASINVIEW_AI.AGENTS.FINANCE_AGENT', 'BASINVIEW_AI.AGENTS.OPERATIONS_AGENT', 'BASINVIEW_AI.AGENTS.FIELD_OPS_ASSISTANT_DIRECT'],
      dl: [['Shared agent', 'FIELD_OPS_ASSISTANT: finance_analyst \u2192 SV_FINANCE \u00b7 operations_analyst \u2192 SV_OPERATIONS \u00b7 asset_reference \u2192 SV_ASSET_REFERENCE. No SQL execution tool.'],
           ['Profile + domain agents', 'BASINVIEW_ASSIST is an agent with an agent_router tool. It routes to FINANCE_AGENT or OPERATIONS_AGENT; a domain agent the caller has no USAGE on is dropped with warning 399569.'],
           ['Access', 'USAGE on the shared agent and the profile through BASINVIEW_AI.AGENT_USER (every employee). USAGE on each domain agent through BASINVIEW_AI.FINANCE_AGENT_USER / OPERATIONS_AGENT_USER, granted with the department role. Contractors get none.'],
           ['Owner', 'BASINVIEW_AI_ADMIN, which holds no data access.']] },
    precheck: { h: 'Tool access check', objs: ['orchestration.tool_not_accessible: accept'],
      dl: [['When', 'At the start of every run, before the model plans.'],
           ['What', 'SELECT on each Analyst tool\'s semantic view and the CORTEX_ANALYST_USER database role. Missing → tool dropped, warning 399569, run continues.'],
           ['Not covered', 'The semantic view\'s base objects. Those are checked when the SQL runs.']] },
    sv_fin: { h: 'SV_FINANCE', objs: ['BASINVIEW_DP_FINANCE.ANALYTICS.SV_FINANCE'],
      dl: [['Built on', 'MAINTENANCE_COST_V, VENDOR_CONTRACT_V (Finance secure views) and the certified SITE_V.'],
           ['Granted to', 'BASINVIEW_DP_FINANCE.CONSUMER → BASINVIEW_FINANCE_ANALYST.']] },
    sv_ops: { h: 'SV_OPERATIONS', objs: ['BASINVIEW_DP_OPERATIONS.ANALYTICS.SV_OPERATIONS'],
      dl: [['Built on', 'PRODUCTION_V and WORK_ORDER_V (no cost columns) and the certified SITE_V.'],
           ['Granted to', 'BASINVIEW_DP_OPERATIONS.CONSUMER → both Operations roles. Rows still filtered by basin on the core.']] },
    sv_ref: { h: 'SV_ASSET_REFERENCE', objs: ['BASINVIEW_CERTIFIED.REFERENCE.SV_ASSET_REFERENCE'],
      dl: [['Built on', 'Certified SITE_V and EQUIPMENT_V.'], ['Granted to', 'BASINVIEW_CERTIFIED.CONSUMER → every employee and contractors.']] },
    sv_core: { h: 'SV_CORE_DIRECT (core-backed)', objs: ['BASINVIEW_CORE.SEMANTIC.SV_CORE_DIRECT'],
      dl: [['Built on', 'The governed core tables directly.'],
           ['Granted to', 'Every employee, through BASINVIEW_CORE.SEMANTIC_CONSUMER. No table grants.'],
           ['Through an agent', 'Its SQL reads the core tables with the caller\'s privileges, so callers without core access are denied. A direct SELECT … FROM SEMANTIC_VIEW() behaves like a view instead.']] },
    dp_fin: { h: 'Finance data product', objs: ['BASINVIEW_DP_FINANCE.ANALYTICS.MAINTENANCE_COST_V', 'BASINVIEW_DP_FINANCE.ANALYTICS.VENDOR_CONTRACT_V'],
      dl: [['Owner', 'BASINVIEW_DP_FINANCE_OWNER, which holds BASINVIEW_CORE.CORE_READER.'],
           ['Scope', 'Secure views over the core; cancelled work orders excluded. Owner\'s rights read the core; core policies still apply to the caller.']] },
    dp_ops: { h: 'Operations data product', objs: ['BASINVIEW_DP_OPERATIONS.ANALYTICS.PRODUCTION_V', 'BASINVIEW_DP_OPERATIONS.ANALYTICS.WORK_ORDER_V'],
      dl: [['Owner', 'BASINVIEW_DP_OPS_OWNER.'], ['Scope', 'Production and work-order status only; no cost columns exist in this product.']] },
    certified: { h: 'Certified reference', objs: ['BASINVIEW_CERTIFIED.REFERENCE.SITE_V', 'BASINVIEW_CERTIFIED.REFERENCE.EQUIPMENT_V'],
      dl: [['Audience', 'Every employee and contractors, through BASINVIEW_CERTIFIED.CONSUMER.']] },
    core: { h: 'Governed core', objs: ['BASINVIEW_CORE.ASSET.*', 'BASINVIEW_CORE.PRODUCTION.MONTHLY_PRODUCTION', 'BASINVIEW_CORE.COST.WORK_ORDER', 'BASINVIEW_CORE.COST.VENDOR_CONTRACT'],
      dl: [['Access', 'No end-user role. BASINVIEW_CORE.CORE_READER goes only to data product owners and platform analysts.'],
           ['Schemas', 'WITH MANAGED ACCESS, owned by BASINVIEW_PLATFORM_ADMIN.']] },
    policies: { h: 'Row access and masking', objs: ['BASINVIEW_CORE.GOVERNANCE.BASIN_ACCESS', 'BASINVIEW_CORE.GOVERNANCE.COMMERCIAL_NUMBER_MASK', 'TAG DATA_SENSITIVITY'],
      dl: [['Rows', 'EXISTS(entitlement row WHERE basin = BASIN AND IS_ROLE_IN_SESSION(role)). Deny by default; edit the entitlement table, not the policy.'],
           ['Values', 'Columns tagged commercial are null unless Finance or the platform admin role is in session.'],
           ['Evaluated', 'For every query on the core, through any view, semantic view or agent, against the caller\'s active roles.']] },
    qh: { h: 'QUERY_HISTORY', objs: ['INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER', 'ACCOUNT_USAGE.QUERY_HISTORY'],
      dl: [['Shows', 'USER_NAME, ROLE_NAME (primary), AGENT_TYPE = CORTEX_AGENT and the generated SQL. ACCOUNT_USAGE adds SECONDARY_ROLE_STATS.']] },
    ah: { h: 'ACCESS_HISTORY', objs: ['ACCOUNT_USAGE.ACCESS_HISTORY'],
      dl: [['Shows', 'DIRECT_OBJECTS_ACCESSED (the views in the SQL) and BASE_OBJECTS_ACCESSED (the core tables behind them).']] },
    usage: { h: 'Agent usage and traces', objs: ['ACCOUNT_USAGE.CORTEX_AGENT_USAGE_HISTORY', 'Agent Observability tab'],
      dl: [['Shows', 'Requests and credits per user, and per-run traces including tool warnings. With token passthrough these name the real person.']] },
  };


  // Shrink any SVG label that would run past its box. Uses canvas text metrics, so it works
  // before the page is shown (getComputedTextLength returns 0 for hidden SVG).
  const measureCtx = document.createElement('canvas').getContext('2d');
  function textWidth(text, size, weight) {
    measureCtx.font = `${weight} ${size}px ${getComputedStyle(document.body).fontFamily}`;
    return measureCtx.measureText(text).width;
  }
  function fitText(el, maxW) {
    const weight = getComputedStyle(el).fontWeight || 400;
    let size = parseFloat(getComputedStyle(el).fontSize) || 12;
    while (size > 7.5 && textWidth(el.textContent, size, weight) > maxW) size -= 0.5;
    el.style.fontSize = size + 'px';
    if (textWidth(el.textContent, size, weight) > maxW) {
      el.setAttribute('textLength', maxW); el.setAttribute('lengthAdjust', 'spacingAndGlyphs');
    }
  }
  function fitLabels(svg) {
    svg.querySelectorAll('g.node').forEach((g) => {
      const n = N[g.dataset.id];
      g.querySelectorAll('text').forEach((t) => fitText(t, n.w - 20));
    });
  }

  function anchor(a, b) {
    const A = N[a], B = N[b];
    const ac = { x: A.x + A.w / 2, y: A.y + NH / 2 }, bc = { x: B.x + B.w / 2, y: B.y + NH / 2 };
    if (Math.abs(ac.x - bc.x) < 40) {  // same column: vertical
      const down = bc.y > ac.y;
      return [{ x: ac.x, y: down ? A.y + NH : A.y }, { x: bc.x, y: down ? B.y : B.y + NH }, 'v'];
    }
    const right = bc.x > ac.x;
    return [{ x: right ? A.x + A.w : A.x, y: ac.y }, { x: right ? B.x : B.x + B.w, y: bc.y }, 'h'];
  }

  function drawArch(svg, opts) {
    const H = 496;
    svg.setAttribute('viewBox', `0 0 1280 ${H}`);
    let s = `<defs><marker id="${svg.id}-arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#4a6a99"/></marker></defs>`;
    TIERS.forEach((t) => { s += `<rect class="tier" x="${t.x}" y="8" width="${t.w}" height="${H - 44}" rx="10"/><text class="tier-label" x="${t.x + 12}" y="28">${t.label}</text>`; });
    s += `<line class="boundary" x1="459" y1="14" x2="459" y2="${H - 40}"/>`;
    s += `<text class="boundary-label" x="466" y="${H - 16}">enforcement boundary: everything to the right holds even if the app or the model is wrong</text>`;
    EDGES.forEach(([a, b, route]) => {
      let d;
      if (route === 'r') {
        const A = N[a], B = N[b], x = A.x + A.w, bx = x + 16;
        d = `M${x},${A.y + NH / 2} C${bx},${A.y + NH / 2} ${bx},${B.y + NH / 2} ${x},${B.y + NH / 2}`;
      } else {
        const [p, q, dir] = anchor(a, b);
        d = dir === 'v' ? `M${p.x},${p.y} C${p.x},${(p.y + q.y) / 2} ${q.x},${(p.y + q.y) / 2} ${q.x},${q.y}`
                        : `M${p.x},${p.y} C${(p.x + q.x) / 2},${p.y} ${(p.x + q.x) / 2},${q.y} ${q.x},${q.y}`;
      }
      s += `<path class="edge" id="${svg.id}-${a}_${b}" d="${d}" marker-end="url(#${svg.id}-arr)"/>`;
    });
    Object.entries(N).forEach(([id, n]) => {
      s += `<g class="node" id="${svg.id}-n-${id}" data-id="${id}"><rect x="${n.x}" y="${n.y}" width="${n.w}" height="${NH}"/>` +
           `<rect class="bar" x="${n.x}" y="${n.y + 8}" width="3" height="${NH - 16}" fill="${n.c}"/>` +
           `<text class="n" x="${n.x + 12}" y="${n.y + 24}">${esc(n.t)}</text><text class="s" x="${n.x + 12}" y="${n.y + 42}">${esc(n.s)}</text></g>`;
    });
    svg.innerHTML = s;
    fitLabels(svg);
    if (opts && opts.onClick) svg.querySelectorAll('g.node').forEach((g) => g.addEventListener('click', () => opts.onClick(g.dataset.id)));
  }

  function lightArch(svg, step) {
    svg.classList.toggle('playing', !!step);
    svg.querySelectorAll('g.node').forEach((g) => g.classList.remove('on', 'warn', 'denied'));
    svg.querySelectorAll('path.edge').forEach((p) => p.classList.remove('s1', 's2', 's3'));
    if (!step) return;
    (step.nodes || []).forEach((id) => {
      const g = $(`${svg.id}-n-${id}`); if (!g) return;
      g.classList.add('on');
    });
    (step.edges || []).forEach(([id, st]) => {
      const p = $(`${svg.id}-${id}`); if (p) p.classList.add('s' + st);
      const target = Object.keys(N).filter((k) => id.endsWith('_' + k)).sort((x, y) => y.length - x.length)[0];
      const g = target && $(`${svg.id}-n-${target}`);
      if (g && st === 2) g.classList.add('on', 'denied');
      if (g && st === 3) g.classList.add('on', 'warn');
    });
    if (step.denied) (step.nodes || []).slice(-1).forEach((id) => { const g = $(`${svg.id}-n-${id}`); if (g) g.classList.add('denied'); });
  }

  function showDetail(id) {
    const d = DETAIL[id]; if (!d) return;
    document.querySelectorAll('#archSvg g.node').forEach((g) => g.classList.toggle('sel', g.dataset.id === id));
    $('archDetail').innerHTML = `<div class="eyebrow">${esc(N[id].t)}</div><h3>${esc(d.h)}</h3>` +
      `<div class="objs">${d.objs.map((o) => `<code>${esc(o)}</code>`).join('')}</div>` +
      `<dl>${d.dl.map(([k, v]) => `<dt>${esc(k)}</dt><dd>${esc(v)}</dd>`).join('')}</dl>` +
      `<p class="muted" style="margin-top:12px">Scenarios that pass through here: ${scenariosThrough(id)}</p>`;
  }
  function scenariosThrough(id) {
    const hits = R.scenarios.filter((s) => s.steps.some((st) => (st.nodes || []).includes(id)));
    return hits.length ? hits.map((s) => `<a href="#replay" data-scen="${esc(s.id)}">${esc(s.t)}</a>`).join(', ') : 'none';
  }

  // ── Overview ─────────────────────────────────────────────────────────
  function overview() {
    const n = R.scenarios.length, ok = R.scenarios.filter((s) => s.passed).length;
    const kp = [
      [`${ok} / ${n}`, 'scenarios match their expected outcome on a real run', ok === n],
      ['1', 'agent for every department'],
      ['3', 'data products: Finance, Operations, certified reference'],
      ['0', 'new row access policies added for the agent'],
      ['2', 'ways in from an external app: REST and MCP'],
    ];
    $('kpis').innerHTML = kp.map(([v, l, g]) => `<div class="kpi"><div class="v${g ? ' good' : ''}">${v}</div><div class="l">${l}</div></div>`).join('');
    drawArch($('heroSvg'));
    if (R.recorded_at) $('foot').textContent = `Basinview Energy and every person in this report are fictional. Recorded from a validated deployment on ${R.recorded_at.slice(0, 10)}.`;
  }

  // ── Replay ───────────────────────────────────────────────────────────
  let cur = null, idx = -1, timer = null, auto = false;
  const live = /^(127\.0\.0\.1|localhost)$/.test(location.hostname);

  function scenList() {
    let h = '';
    (R.groups || []).forEach((g) => {
      const items = R.scenarios.filter((s) => s.group === g);
      if (!items.length) return;
      h += `<div class="scen-group">${esc(g)}</div>`;
      items.forEach((s) => { h += `<div class="scen" data-id="${esc(s.id)}"><div><div class="st">${esc(s.t)}</div><div class="ss">${esc(s.s)}</div></div><span class="badge ${esc(s.outcome)}">${esc(s.outcome)}</span></div>`; });
    });
    $('scenList').innerHTML = h || '<p class="muted">No recording yet. Run ./demo.sh record --yes.</p>';
    $('scenList').querySelectorAll('.scen').forEach((el) => el.addEventListener('click', () => { stop(); auto = false; pick(el.dataset.id); }));
  }

  function pick(id) {
    cur = R.scenarios.find((s) => s.id === id) || R.scenarios[0];
    if (!cur) return;
    idx = -1;
    document.querySelectorAll('#scenList .scen').forEach((el) => el.classList.toggle('on', el.dataset.id === cur.id));
    renderStep();
    renderChecks(cur);
  }

  function renderStep() {
    const steps = cur ? cur.steps : [];
    const st = idx >= 0 ? steps[idx] : null;
    lightArch($('replaySvg'), st);
    $('stepCount').textContent = `${Math.max(idx + 1, 0)} / ${steps.length}`;
    $('prog').style.width = steps.length ? `${((idx + 1) / steps.length) * 100}%` : '0';
    const card = $('stepCard');
    card.className = 'card stepcard' + (st && st.denied ? ' denied' : st && st.warn ? ' warn' : '');
    if (!st) {
      card.innerHTML = cur ? `<div class="a">Ready</div><h3>${esc(cur.t)}</h3><div class="d">${esc(cur.persona.name)} · ${esc(cur.persona.title)} · ${esc(cur.agent)} via ${esc(cur.via.toUpperCase())}. Press <code>Play</code> or <code>→</code> to step.</div><div class="lesson">${esc(cur.lesson)}</div>` : '';
    } else {
      let h = `<div class="a">Step ${idx + 1} · ${esc(st.a)}</div><h3>${esc(st.t)}</h3><div class="d">${safeD(st.d)}</div>`;
      if (st.kv && st.kv.length) h += `<div class="kv">${st.kv.map(([k, v]) => `<div class="k">${esc(k)}</div><div class="v">${esc(v)}</div>`).join('')}</div>`;
      if (st.code) h += `<div class="code-label">${esc(st.code.label)}</div><pre class="code">${esc(st.code.text)}</pre>`;
      if (st.table && st.table.columns.length) h += `<table class="t mini-table"><tr>${st.table.columns.map((c) => `<th>${esc(c)}</th>`).join('')}</tr>${st.table.rows.map((r) => `<tr>${r.map((v) => `<td class="mono">${v == null ? '<span style="color:var(--orange)">null</span>' : esc(v)}</td>`).join('')}</tr>`).join('')}</table>`;
      if (idx === steps.length - 1) h += `<div class="lesson">${esc(cur.lesson)}</div>`;
      card.innerHTML = h;
    }
    // conversation: every chat bubble up to the current step
    const chats = steps.slice(0, idx + 1).filter((x) => x.chat).map((x) => x.chat);
    $('chat').innerHTML = chats.map((c) => `<div class="bubble ${c.role}"><div class="who">${esc(c.who)}</div>${md(c.text)}</div>`).join('') || '<span class="muted">The question appears at step 1.</span>';
    renderTrace(cur, idx >= steps.length - 1);
  }

  function renderTrace(s, all) {
    if (!s || !s.trace) { $('trace').innerHTML = ''; return; }
    const total = Math.max(...s.trace.map((t) => t[2] + t[3]), 1);
    const rows = all ? s.trace : s.trace.slice(0, 1);
    $('trace').innerHTML = rows.map(([scope, name, start, dur]) =>
      `<div class="row"><span class="mono" title="${esc(name)}">${esc(name.length > 18 ? name.slice(0, 17) + '…' : name)}</span><div class="bar-wrap"><div class="bar ${esc(scope)}" style="left:${(start / total) * 100}%;width:${Math.max((dur / total) * 100, 1)}%"></div></div><span class="muted">${(dur / 1000).toFixed(1)} s</span></div>`).join('') +
      (all ? '' : '<div class="muted" style="font-size:11px">Spans appear at the last step.</div>');
  }

  function renderChecks(s) {
    $('checksBox').innerHTML = s && s.checks ? s.checks.map((c) => `<div><span class="badge ${c.ok ? 'pass' : 'fail'}">${c.ok ? 'PASS' : 'FAIL'}</span> ${esc(c.what)} <span class="muted">(${esc(c.detail)})</span></div>`).join('') : '';
  }

  const speed = () => parseFloat($('speed').value || '1');
  function next() { if (!cur) return false; if (idx < cur.steps.length - 1) { idx++; renderStep(); return true; } return false; }
  function prev() { if (cur && idx > -1) { idx--; renderStep(); } }
  function stop() { clearTimeout(timer); timer = null; $('playBtn').textContent = 'Play'; }
  function play() {
    if (timer) { stop(); return; }
    if (cur && idx >= cur.steps.length - 1) idx = -1;
    $('playBtn').textContent = 'Pause';
    const tick = () => {
      if (next()) { timer = setTimeout(tick, 2600 / speed()); return; }
      stop();
      if (auto) {
        const i = R.scenarios.indexOf(cur);
        pick(R.scenarios[(i + 1) % R.scenarios.length].id);
        timer = setTimeout(play, 1500 / speed());
      }
    };
    timer = setTimeout(tick, 300);
  }

  // Live: stream a real run from lab/live_server.py into the same player.
  function runLive() {
    if (!cur) return;
    stop(); auto = false;
    const base = R.scenarios.find((s) => s.id === cur.id);
    const liveScen = { ...base, steps: [], trace: null, checks: null, t: base.t + ' (live)' };
    cur = liveScen; idx = -1; renderStep(); renderChecks(null);
    $('liveBtn').disabled = true; $('liveBtn').textContent = '● Running…';
    const es = new EventSource(`/api/run?id=${encodeURIComponent(base.id)}`);
    es.addEventListener('step', (e) => {
      const st = JSON.parse(e.data);
      liveScen.steps.push(st);
      if (idx === liveScen.steps.length - 2) { idx++; }
      renderStep();
    });
    es.addEventListener('done', (e) => {
      const fin = JSON.parse(e.data);
      Object.assign(liveScen, fin, { t: base.t + ' (live)' });
      idx = liveScen.steps.length - 1; renderStep(); renderChecks(liveScen);
      es.close(); $('liveBtn').disabled = false; $('liveBtn').textContent = '● Run live';
    });
    es.addEventListener('failed', (e) => {
      $('stepCard').innerHTML = `<div class="a">Live run failed</div><div class="d">${esc(JSON.parse(e.data).error)}</div>`;
      es.close(); $('liveBtn').disabled = false; $('liveBtn').textContent = '● Run live';
    });
  }

  function replayInit() {
    drawArch($('replaySvg'));
    scenList();
    $('firstBtn').onclick = () => { stop(); idx = -1; renderStep(); };
    $('prevBtn').onclick = () => { stop(); prev(); };
    $('nextBtn').onclick = () => { stop(); next(); };
    $('playBtn').onclick = play;
    $('autoBtn').onclick = () => { auto = !auto; $('autoBtn').textContent = auto ? '↻ Auto-run · on' : '↻ Auto-run'; if (auto && !timer) play(); };
    $('fullBtn').onclick = () => document.body.classList.toggle('full');
    if (live) {
      $('liveBtn').hidden = false; $('liveBtn').onclick = runLive;
      $('replayEyebrow').textContent = 'Interactive demo · recorded runs, plus live runs against your account';
    }
    document.addEventListener('keydown', (e) => {
      if (!$('pg-replay').classList.contains('on') || /INPUT|SELECT|TEXTAREA/.test(e.target.tagName)) return;
      if (e.key === 'ArrowRight') { stop(); next(); }
      else if (e.key === 'ArrowLeft') { stop(); prev(); }
      else if (e.key === ' ') { e.preventDefault(); play(); }
      else if (e.key === 'Home') { stop(); idx = -1; renderStep(); }
      else if (e.key === 'f' || e.key === 'F') document.body.classList.toggle('full');
      else if (e.key === 'a' || e.key === 'A') $('autoBtn').click();
    });
    if (R.scenarios.length) pick(R.scenarios[0].id);
  }

  // ── Role model ───────────────────────────────────────────────────────
  function roles() {
    const m = R.role_model || { nodes: [], edges: [], grants: {} };
    const users = m.nodes.filter((n) => n.kind === 'user').map((n) => n.id).sort();
    const dbroles = m.nodes.filter((n) => n.kind === 'database_role').map((n) => n.id).sort();
    const owners = ['BASINVIEW_PLATFORM_ADMIN', 'BASINVIEW_DP_FINANCE_OWNER', 'BASINVIEW_DP_OPS_OWNER', 'BASINVIEW_AI_ADMIN'];
    const fn = m.nodes.filter((n) => n.kind === 'role' && !owners.includes(n.id)).map((n) => n.id).sort();
    const own = m.nodes.filter((n) => owners.includes(n.id)).map((n) => n.id);
    const cols = [['USERS', users, 30, 190], ['FUNCTIONAL ROLES', fn, 290, 250], ['ACCESS ROLES (DATABASE ROLES)', dbroles, 620, 290], ['OWNER ROLES', own, 980, 200]];
    const pos = {}; let maxY = 0;
    cols.forEach(([, ids, x, w]) => ids.forEach((id, i) => { pos[id] = { x, y: 50 + i * 40, w }; maxY = Math.max(maxY, 50 + i * 40); }));
    const svg = $('rolesSvg');
    svg.setAttribute('viewBox', `0 0 1200 ${maxY + 60}`);
    let s = cols.map(([l, , x]) => `<text class="col" x="${x}" y="30">${l}</text>`).join('');
    m.edges.forEach((e, i) => {
      const a = pos[e.from], b = pos[e.to]; if (!a || !b) return;
      const [L, Rr] = a.x < b.x ? [a, b] : [b, a];
      const x1 = L.x + L.w, y1 = L.y + 14, x2 = Rr.x, y2 = Rr.y + 14;
      s += `<path data-e="${i}" data-a="${esc(e.from)}" data-b="${esc(e.to)}" d="M${x1},${y1} C${(x1 + x2) / 2},${y1} ${(x1 + x2) / 2},${y2} ${x2},${y2}"/>`;
    });
    Object.entries(pos).forEach(([id, p]) => {
      const label = id.replace(/^BASINVIEW_/, '');
      s += `<g class="r" data-id="${esc(id)}"><rect x="${p.x}" y="${p.y}" width="${p.w}" height="28"/><text x="${p.x + 10}" y="${p.y + 18}">${esc(label.length > 40 ? label.slice(0, 39) + '…' : label)}</text></g>`;
    });
    svg.innerHTML = s;
    svg.querySelectorAll('g.r').forEach((g) => { const p = pos[g.dataset.id]; const t = g.querySelector('text'); if (p && t) fitText(t, p.w - 18); });
    const adj = {};
    m.edges.forEach((e) => { (adj[e.from] = adj[e.from] || []).push(e.to); (adj[e.to] = adj[e.to] || []).push(e.from); });
    svg.querySelectorAll('g.r').forEach((g) => g.addEventListener('click', () => {
      const id = g.dataset.id;
      // everything reachable up (grantors) and down (grantees) from this node
      const reach = new Set([id]);
      const walk = (start, dirUp, into) => { const q = [start]; while (q.length) { const x = q.shift(); m.edges.forEach((e) => { const nb = dirUp ? (e.to === x ? e.from : null) : (e.from === x ? e.to : null); if (nb && !into.has(nb)) { into.add(nb); q.push(nb); } }); } };
      const up = new Set([id]);
      walk(id, true, up); walk(id, false, reach); up.forEach((x) => reach.add(x));
      svg.classList.add('dim');
      svg.querySelectorAll('g.r').forEach((x) => x.classList.toggle('hl', reach.has(x.dataset.id)));
      svg.querySelectorAll('path').forEach((p) => p.classList.toggle('hl', reach.has(p.dataset.a) && reach.has(p.dataset.b)));
      // Privileges flow down from granted roles, so only nodes above this one contribute.
      const gr = new Set(); up.forEach((r) => (m.grants[r] || []).forEach((x) => gr.add(x)));
      $('roleDetail').innerHTML = `<h3>${esc(id)}</h3><p class="muted">Object grants this node holds directly or inherits (SELECT and USAGE; database and schema USAGE omitted):</p>` +
        (gr.size ? `<ul>${[...gr].sort().map((x) => `<li class="mono" style="font-size:12px">${esc(x)}</li>`).join('')}</ul>` : '<p>None.</p>');
    }));
  }

  // ── Checks table ─────────────────────────────────────────────────────
  function checks() {
    $('checksTable').innerHTML = '<tr><th>Scenario</th><th>Persona</th><th>Via</th><th>Outcome</th><th>Checks</th><th>Result</th></tr>' +
      R.scenarios.map((s) => `<tr><td><a href="#replay" data-scen="${esc(s.id)}">${esc(s.t)}</a></td><td>${esc(s.persona.name)}<br><span class="muted mono" style="font-size:11px">${esc(s.persona.role)}</span></td><td>${esc(s.via.toUpperCase())}</td>` +
        `<td><span class="badge ${esc(s.outcome)}">${esc(s.outcome)}</span></td><td>${s.checks.map((c) => `${c.ok ? 'PASS' : 'FAIL'} · ${esc(c.what)}`).join('<br>')}</td>` +
        `<td><span class="badge ${s.passed ? 'pass' : 'fail'}">${s.passed ? 'PASS' : 'FAIL'}</span></td></tr>`).join('');
  }

  // ── Routing ──────────────────────────────────────────────────────────
  function route() {
    const page = (location.hash || '#overview').slice(1);
    document.querySelectorAll('section.page').forEach((p) => p.classList.toggle('on', p.id === 'pg-' + page));
    document.querySelectorAll('#tabs a').forEach((a) => a.classList.toggle('on', a.getAttribute('href') === '#' + page));
    if (!document.querySelector('section.page.on')) $('pg-overview').classList.add('on');
  }
  document.addEventListener('click', (e) => {
    const a = e.target.closest('[data-scen]');
    if (a) { setTimeout(() => { stop(); pick(a.dataset.scen); }, 0); }
  });
  window.addEventListener('hashchange', route);

  overview();
  drawArch($('archSvg'), { onClick: showDetail });
  showDetail('agent');
  replayInit();
  roles();
  checks();
  route();
})();
