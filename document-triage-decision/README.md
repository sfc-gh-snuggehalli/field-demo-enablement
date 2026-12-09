# Document Triage with Snowflake Decision

[View Presentation](https://sfc-gh-snuggehalli.github.io/field-demo-enablement/document-triage-decision/presentations/document-triage-decision.html)

A lender needs about a dozen fields from about 8,000 legacy mortgage and home equity loan packets: about 5M
pages, mixed digital and scanned, for a one-time regulatory extract. `AI_PARSE_DOCUMENT` in LAYOUT mode
reads the tables correctly but costs about $37K on every page before a single field is extracted. OCR mode
is cheaper but loses table structure. This module builds the alternative, **read free, decide cheap, parse
only what matters**, and measures it end to end against LAYOUT on every page, on a synthetic copy of the
corpus with a known answer key.

## Audience

Data and AI engineers, document-processing and lending-operations architects, and anyone sizing an
AI Functions document pipeline before a large one-time or recurring run.

## Topics Covered

- Reading the free text layer of digital pages with `pypdf` in a Python UDTF (no AI credits)
- `AI_PARSE_DOCUMENT` OCR on scanned pages only, and LAYOUT on selected pages only, through `FL_FILTER_PAGES`
- `snowflake-decision` through `AI_COMPLETE`: typed questions (choice, true or false, score), probabilities,
  confidence, and routing low-confidence pages to an `AI_CLASSIFY` fallback
- Page selection in SQL: form anchors, document boundaries, a field map and governing-version rules
- Small-model extraction with a JSON response format per document type, validation rules and a review queue
- A bake-off on table pages: text only vs LAYOUT vs AGENTIC vs `AI_EXTRACT`
- An AGENTIC second opinion on the review queue, and what AGENTIC costs on every page vs where it fits
- Measuring cost per step, projecting it to 5M pages, and reconciling with `ACCOUNT_USAGE`

## Contents

| File | Description |
|------|-------------|
| `presentations/document-triage-decision.html` | Slide deck (15 slides) |
| `presentations/document-triage-decision-speaker-notes.md` | Per-slide speaker notes with talking points, presenter notes, and references |
| `demo_script.md` | Timed run of show for the live talk: pre-flight, segments, cuts, recovery, Q&A |
| `demo.sh` | One script for setup, build, notebook, reconcile and teardown |
| `pyproject.toml`, `uv.lock` | Local Python environment (notebook, Snowflake CLI), managed by uv |
| `lab/setup.sql` | Database, warehouse, stage, the synthetic packet generator and answer key, the text-layer UDTF, rate card and field map |
| `lab/document-triage-decision-lab.ipynb` | Hands-on lab notebook (14 sections, about 13 minutes headless) |
| `lab/reconcile.sql` | Estimated vs billed credits per step, from `ACCOUNT_USAGE` |
| `lab/cleanup.sql` | Tear everything down to start fresh |

## Measured results (full builds on the synthetic corpus)

<!-- RESULTS_START -->
681 pages in 12 packets, 38% scanned. Every figure below is printed by `./demo.sh build` (CHECK lines) or by
`./demo.sh reconcile`. Model answers vary run to run, so accuracy is shown as the range over five builds.

| Measure | Decision route | LAYOUT + AI_CLASSIFY on every page |
|---|---|---|
| Pages parsed with LAYOUT | about 119 (17.5%) | 681 (100%) |
| Field-page recall (pages holding a field that were selected) | 100% (81 of 81) in every build | 100% |
| Field accuracy vs answer key (132 values) | 97.7% to 100%, values that skip review 98% or better | 97.0% to 100% |
| Governing-version accuracy (initial application, final closing disclosure) | 100% | 100% |
| AI credits for this corpus | 0.68 | 3.09 |
| Projected USD for 5M pages (35% scanned, 4% field pages) | about $4.9K (range $3.1K to $6.6K) | about $45.3K (LAYOUT alone about $37K) |

- Decision triage: about 95% of pages typed correctly on its own, about 97% after the `AI_CLASSIFY` fallback on the
  7% to 8% of pages under 0.6 confidence, at about one eighth of the cost of `AI_CLASSIFY` on every page.
- Decision bills about 1,950 input tokens per page here because it reads the state once per question (five questions).
- Table pages: `AI_EXTRACT` 100%, LAYOUT + small model 96% to 100%, AGENTIC + small model 96% to 100% (two builds),
  text only 91% to 96% (OCR misreads such as `$207.271.16`, and column confusion).
- Review queue: 1 to 2 packets per build. The rules caught every wrong value except a misread note amount in one
  build, which is why the note is now checked against the final application. The build fails if the values that skip
  review fall under 98% accurate.
- Estimated vs billed (`ACCOUNT_USAGE`): 1.00x for OCR, LAYOUT, AGENTIC, Decision and extraction, 1.05x for `AI_CLASSIFY`.

### Where AGENTIC mode fits

`AI_PARSE_DOCUMENT` AGENTIC mode (Preview) is LAYOUT plus interpretation of visual elements (charts, tables, diagrams,
forms), at 8.18 AI credits per 1,000 pages against 3.66 for LAYOUT. It does not take a field list, so it does not
remove triage, selection or extraction. The lab measures it three ways:

| Use of AGENTIC | Measured here | 5M pages, mid |
|---|---|---|
| Every page, instead of the whole cheap route | not run (rate card) | about $90.5K (parse alone $81.8K) |
| Instead of LAYOUT on the selected pages | same accuracy as LAYOUT on 23 table pages (96% in the latest build), page text identical to LAYOUT on 91% of them, 0 visual elements | about $6.7K |
| Second opinion on the review queue | 24 pages, 0.20 AI credits, cleared 1 of 2 packets correctly in the latest build (0 or 1 per build, never a wrong value) | about $5.5K |

On these packets (forms, tables and scanned text) AGENTIC reads what LAYOUT reads. Its value is on pages whose
meaning sits in visuals (stamps, charts, diagrams, photos), which a pilot on real packets has to show. If it does,
the escalation tier is the cheap place to use it.
<!-- RESULTS_END -->

## Hands-On Lab

`lab/setup.sql` generates 12 loan packets (681 pages) inside Snowflake: two loan applications per packet
(initial and final, older and newer form layouts), a note, one or two closing disclosures, an appraisal and the
usual filler, with about 40% of documents scanned as images (some skewed, some rotated). It writes an answer key
for every page and every field. The notebook then runs the cheap route, runs the LAYOUT-on-every-page baseline
on the same packets, scores both, and projects the cost of 5M pages from the per-page units it measured.

### Prerequisites

- A role that can create a database and a warehouse (for example SYSADMIN)
- `USE AI FUNCTIONS` for that role (AI_COMPLETE, AI_CLASSIFY, AI_PARSE_DOCUMENT, AI_EXTRACT)
- `CORTEX_ENABLED_CROSS_REGION` set to `'AWS_US'`, `'AWS_GLOBAL'` or `'ANY_REGION'` (required by
  `snowflake-decision`, a Preview model). `./demo.sh setup` checks it
- Anaconda packages enabled for the account (`reportlab`, `pypdfium2`, `pillow`, `pypdf`)
- Optional: read access to `SNOWFLAKE.ACCOUNT_USAGE` for the billing reconcile
- [uv](https://docs.astral.sh/uv/) (`brew install uv`) and a Snowflake CLI connection (`snow connection add`, or any entry in `~/.snowflake/config.toml`) for the local quick start

A full build makes about 5 AI credits of AI Function calls. About two thirds of that is the LAYOUT-on-every-page
baseline. `setup` makes none.

### Quick start

```bash
./demo.sh setup -c <connection>   # objects, synthetic packets and answer key (about 2 minutes, no AI credits)
./demo.sh build --yes             # run the whole lab headless (about 13 minutes, about 5 AI credits); prints CHECK lines
./demo.sh notebook                # walk the lab interactively, with the .venv kernel and the saved connection
./demo.sh reconcile               # later: estimated vs billed credits per step (ACCOUNT_USAGE lags a few hours)
./demo.sh teardown --yes          # drop everything
```

`setup` is safe to re-run (the corpus is deterministic). Without `-c` it prompts for a connection at a terminal.

### Set up with Cortex Code

Open this repository in Cortex Code and paste:

```text
Set up the Document Triage with Snowflake Decision lab in the document-triage-decision folder on my Snowflake account.
1. If uv is not installed, ask me before installing it (brew install uv).
2. Run ./demo.sh --help, then ./demo.sh setup. Add </dev/null to every demo.sh command
   so it never waits for typed input. When it stops and names a flag (such as
   -c <connection>), show me the options it printed (point out the connection marked
   is_default), ask me which to use, and re-run with that flag. If I have no Snowflake
   CLI connection, help me create one with snow connection add.
3. Judge progress by the lines starting with ==>, CHECK or ERROR: (SQL output goes to .logs/).
   If it seems stuck on sign-in, tell me to finish the browser sign-in, then re-run the
   same command. If setup reports that CORTEX_ENABLED_CROSS_REGION is not set, tell me
   an ACCOUNTADMIN must set it before the build.
4. When setup prints Done, ask me before running ./demo.sh build --yes: it runs the whole
   notebook headless in about 13 minutes and spends about 5 AI credits. When it finishes,
   show me every CHECK line it printed, then the cost CHECK line's figures as a short table.
5. Tell me that ./demo.sh reconcile compares the estimates with what Snowflake billed, once
   ACCOUNT_USAGE catches up (a few hours), and that ./demo.sh notebook opens the lab.
Do not run teardown unless I ask.
```

### Manual setup

Run `lab/setup.sql` in your Snowflake account (Snowsight worksheet or `snow sql -f lab/setup.sql`). This creates:

- Database `DOCUMENT_TRIAGE_DECISION_DEMO` holding `RAW`, `PIPELINE` and `EVAL`, and warehouse `DOCUMENT_TRIAGE_DECISION_WH` (X-Small)
- Stage `RAW.PACKETS_STAGE` (server-side encrypted, directory table) holding 12 generated packet PDFs
- Procedure `RAW.GENERATE_PACKETS` (reportlab, pypdfium2, pillow) and table `RAW.PACKETS`
- Answer key `EVAL.GT_PAGES` (681 pages) and `EVAL.GT_FIELDS` (132 governing field values)
- UDTF `RAW.PAGE_TEXT` (pypdf text layer per page)
- `EVAL.FIELD_MAP` (which page of which document holds each field, and its governing rule), `EVAL.RATE_CARD`
  (Service Consumption Table effective December 7, 2026), `EVAL.PLANNING_SCENARIOS`
- `PIPELINE.PAGE_LOG` and `PIPELINE.STEP_METRICS`

Then open `lab/document-triage-decision-lab.ipynb` and run it top to bottom.

### Lab Sections

1. **Connect**: session, account guard, step-metrics helpers
2. **The corpus and its answer key**: what the packets hold
3. **Read the free text layer**: `pypdf` UDTF, scanned-page detection, page log
4. **OCR only the scanned pages**: `AI_PARSE_DOCUMENT` OCR through `FL_FILTER_PAGES`, billed per processed page
5. **Decide cheap**: one `snowflake-decision` call per page, five typed questions, tokens per page
6. **Route on confidence**: calibration by confidence band, `AI_CLASSIFY` fallback, head to head with `AI_CLASSIFY` on every page
7. **Select the pages in SQL**: anchors, boundaries, field map, field-page recall
8. **LAYOUT and extraction on the selected pages**: LAYOUT through `FL_FILTER_PAGES`, `ministral-3-8b` with JSON response formats, governing version
9. **Validate and queue for review**: range and cross-field rules, review queue, straight-through accuracy, then an
   AGENTIC second opinion on the queued packets (auto-clear only when both readers agree and every rule passes)
10. **Baseline**: LAYOUT and `AI_CLASSIFY` on every page, same selection and extraction
11. **Bake-off on the table pages**: text only vs LAYOUT vs AGENTIC vs `AI_EXTRACT`
12. **Accuracy scorecard**: field by field, both routes
13. **Cost, measured and projected to 5M pages**: per-step credits, six routes (including AGENTIC on every page,
    on the selected pages, and as escalation), sensitivity grid
14. **Reconcile with what Snowflake billed**: `ACCOUNT_USAGE` by query id

### Run in Snowflake (Workspaces / Git), recommended for demos

Run everything inside Snowsight so `get_active_session()` handles auth (no local OAuth / connection
setup needed):

1. Snowsight → **Projects → Workspaces → Create Workspace from Git repository**, pointing at
   `https://github.com/sfc-gh-snuggehalli/field-demo-enablement`.
2. Open `document-triage-decision/lab/setup.sql` and run it.
3. Open `lab/document-triage-decision-lab.ipynb`, set `DEMO_ACCOUNT` in the first code cell to your account
   name, and run the sections in order.

Running locally instead? Use `./demo.sh` (above), or `snow sql -f lab/setup.sql` with a connection whose **role
can create the objects** and use a warehouse. If `DOCUMENT_TRIAGE_DECISION_WH` already exists under a different
owner, grant your role `USAGE, OPERATE` on it.

## Key Concepts

- **Read free**: digital pages already carry a text layer, and only image pages need OCR. Detecting them is a
  character count, not an AI call.
- **`FL_FILTER_PAGES`**: passes page ranges of the original file to `AI_PARSE_DOCUMENT` or `AI_EXTRACT`. Only the
  selected pages are processed and billed (`metadata.processedPageCount`), page indexes stay those of the
  original document, and there is no physical page split.
- **Snowflake Decision** (`AI_COMPLETE`, `model => 'snowflake-decision'`, Preview): evaluates a state against up to
  64 typed questions and returns a choice with probabilities and confidence, a rubric score, or the probability a
  statement is true. It bills input tokens only, and it reads the state once per question, so the number of
  questions and the length of the state are the cost levers.
- **Confidence-based routing**: confidence is 1 minus normalised entropy, so it reflects the whole distribution.
  Calibrate the cutoff on labelled pages, then send what falls under it to a fallback or to review.
- **Recall before precision**: in page selection a missed page is a missing field, an extra page costs a little
  more. Selection keeps every instance of a target document, and governing-version rules choose after extraction.
- **LAYOUT where tables matter**: OCR text flattens a table and a small model can then pick the wrong column, while LAYOUT
  Markdown keeps the headers. Spend it only on the pages that hold the fields.
- **Measure, then project**: tokens per page, pages processed and warehouse seconds come from the run, and the scanned
  share and the field-page share come from a pilot on real packets.

## References

- [Cortex AI Functions: Snowflake Decision](https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision)
- [AI_COMPLETE](https://docs.snowflake.com/en/sql-reference/functions/ai_complete)
- [AI_PARSE_DOCUMENT](https://docs.snowflake.com/en/sql-reference/functions/ai_parse_document)
- [FL_FILTER_PAGES](https://docs.snowflake.com/en/sql-reference/functions/fl_filter_pages)
- [AI_CLASSIFY](https://docs.snowflake.com/en/sql-reference/functions/ai_classify)
- [AI_EXTRACT](https://docs.snowflake.com/en/sql-reference/functions/ai_extract)
- [AI_COUNT_TOKENS](https://docs.snowflake.com/en/sql-reference/functions/ai_count_tokens)
- [Cross-region inference](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cross-region-inference)
- [Python UDTFs](https://docs.snowflake.com/en/developer-guide/udf/python/udf-python-tabular-functions)
- [Snowflake Service Consumption Table](https://www.snowflake.com/legal-files/CreditConsumptionTable.pdf)
