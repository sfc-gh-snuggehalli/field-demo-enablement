# Speaker Notes: Document Triage with Snowflake Decision

## Account Context Summary

A lender needs about a dozen fields from about 8,000 legacy mortgage and home equity loan packets: about 5M pages, mixed digital and scanned, for a one-time regulatory extract. Running `AI_PARSE_DOCUMENT` in LAYOUT mode on every page costs about $37K before a single field is extracted. This deck walks the alternative, read free, decide cheap, parse only what matters, measured end to end on 12 synthetic packets (681 pages, 38% scanned) with an answer key of 681 pages and 132 field values. Every figure comes from the latest `./demo.sh build --yes` and `./demo.sh reconcile`, and accuracy is shown as the range over five builds where builds differed. Every 5M-page figure is a directional projection: measured per-page units times planning shares. `snowflake-decision` and `AI_PARSE_DOCUMENT` AGENTIC mode are in Preview.

---

## Slide 1: Hero

**Talking Points:**
- A lender needs about a dozen fields from about 8,000 legacy loan packets, about 5M pages. This talk shows how to pay for expensive parsing only on the pages that hold those fields.
- Four numbers: 9.3x cheaper than LAYOUT on every page in the 5M-page projection, 100% of field pages found, 97.7% to 100% field accuracy across five builds (100% in the latest), and LAYOUT on only 17.5% of pages.
- All of it was measured on a synthetic copy of the corpus with a known answer key, then projected to 5M pages.

**Presenter Notes:**
- The 9.3x is a projection for the mid scenario (35% scanned, 4% field pages). Say "directional" whenever you quote a 5M figure.
- `snowflake-decision` is in Preview, and so is AGENTIC mode (slide 10). Say so early, so the gates on slide 14 are no surprise.
- The baseline ranged 97.0% to 100% over the same five builds (97.0% in the latest), so the two routes overlap. Do not claim the Decision route beats the baseline.
- The corpus is synthetic: 12 packets, 681 pages, 259 scanned (13 of them rotated). No real borrower data is used.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision
- https://docs.snowflake.com/en/sql-reference/functions/ai_parse_document

---

## Slide 2: The Problem

**Talking Points:**
- LAYOUT reads tables correctly, but on every one of 5M pages it costs about $37K before any field is extracted.
- OCR mode is cheaper, but it flattens tables. Cash to close sits in the Final column of a closing disclosure table, and the appraised value sits in the appraisal's reconciliation table.
- Classifying every page with `AI_CLASSIFY` is a hidden line of about $8.4K, spent only to learn what each page is.
- Only a few pages hold fields. For a real packet, plan on 2% to 6% of pages.

**Presenter Notes:**
- The about $37K is 5M pages at 3.66 AI credits per 1,000 pages (LAYOUT, Table 6(g) of the Service Consumption Table effective December 7, 2026) at $2.00 per AI credit, about $36.6K.
- The about $8.4K is `AI_CLASSIFY` at 1.62 AI credits per 1M tokens on every page, projected from the tokens per page measured in the build.
- Expect the question "what about OCR everywhere and a big model?" The answer is on slide 9: on table pages, text only reached 91% to 96% in the bake-off across builds.

**References:**
- https://docs.snowflake.com/en/sql-reference/functions/ai_parse_document
- https://docs.snowflake.com/en/sql-reference/functions/ai_classify
- https://www.snowflake.com/legal-files/CreditConsumptionTable.pdf

---

## Slide 3: Architecture

**Talking Points:**
- Read the diagram top to bottom. Packets sit on a stage, and a page log tracks every page.
- Every page gets text for free from its text layer, and only scanned pages go to OCR.
- One `snowflake-decision` call per page answers typed questions. Pages under 0.6 confidence get a second opinion from `AI_CLASSIFY`.
- SQL picks the pages that hold fields. Only those go to LAYOUT and a small model. Validation rules and a review queue produce one row per loan.

**Presenter Notes:**
- Objects to name if asked: stage `RAW.PACKETS_STAGE`, UDTF `RAW.PAGE_TEXT`, `PIPELINE.PAGE_LOG`, and `EVAL.FIELD_MAP`, which maps (doc_type, page_in_doc) to fields.
- Every step runs under its own query id, which is how slide 13 joins estimates to what Snowflake billed.
- The baseline on slide 12 uses the same selection and extraction steps, with LAYOUT and `AI_CLASSIFY` on every page, so the comparison isolates the triage choice.

**References:**
- https://docs.snowflake.com/en/developer-guide/udf/python/udf-python-tabular-functions
- https://docs.snowflake.com/en/sql-reference/functions/fl_filter_pages
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision

---

## Slide 4: Read Free

**Talking Points:**
- Digital pages already carry a text layer. A Python UDTF with `pypdf` reads it, one row per page.
- 681 pages took about 5 seconds on an X-Small warehouse, with no AI credits.
- A page with under 40 characters of text is an image. That rule found the scanned pages with 100% accuracy: 259 pages, 38% of the corpus, including 13 rotated pages.

**Presenter Notes:**
- The 40-character cutoff is a setting in the notebook. A pilot should confirm it on real packets.
- Detection was checked against the answer key `EVAL.GT_PAGES`, which labels every page as digital or scanned.
- This step is warehouse compute only. In the mid projection it is a small line of the about $4.9K.

**References:**
- https://docs.snowflake.com/en/developer-guide/udf/python/udf-python-tabular-functions

---

## Slide 5: OCR Only Scanned

**Talking Points:**
- `FL_FILTER_PAGES` passes page ranges of the original PDF to `AI_PARSE_DOCUMENT`. There is no physical split.
- Only the 259 scanned pages were processed and billed. `metadata.processedPageCount` shows exactly 259.
- That cost 0.176 AI credits, at 0.68 AI credits per 1,000 pages.
- OCR loses table structure, but this pass only needs the words, to tell what each page is.

**Presenter Notes:**
- The options object is `{'mode': 'OCR', 'page_split': TRUE}`, one call per packet with only its scanned page ranges.
- OCR is the largest line of the mid projection ($2,380), so the scanned share is the first thing a pilot should measure.

**References:**
- https://docs.snowflake.com/en/sql-reference/functions/ai_parse_document
- https://docs.snowflake.com/en/sql-reference/functions/fl_filter_pages

---

## Slide 6: Decide Cheap

**Talking Points:**
- One `AI_COMPLETE` call per page with `model => 'snowflake-decision'`. The prompt is a JSON object with a state and typed questions.
- The state is the start and end of the previous page plus this page. Five questions: doc_type (a choice of 9 options), starts_document, continues_previous and has_tables (true or false), and text_quality (a 3-level score).
- Each answer comes back with probabilities and a confidence. In the latest build doc_type was 95.7% correct on its own, starts_document 97.4%, has_tables 90.6%.
- It bills input tokens only, at 0.021 AI credits per 1M, and it reads the state once per question. On one page: 223, 446 and 891 tokens for 1, 2 and 4 questions. Here: 1,944 tokens per page, 0.0278 AI credits for all 681 pages.

**Presenter Notes:**
- The cost levers are the number of questions and the length of the state. Dropping a question you do not use cuts tokens directly.
- `show_details => TRUE` returns the token count per call, which is what the notebook records.
- Limits: 64 questions per call, 2-255 options per choice. Temperature is ignored. `response_format`, `top_p` and streaming are not supported.
- Preview, and it needs `CORTEX_ENABLED_CROSS_REGION` set to 'AWS_US', 'AWS_GLOBAL' or 'ANY_REGION'.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision
- https://docs.snowflake.com/en/sql-reference/functions/ai_complete
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cross-region-inference

---

## Slide 7: Confidence Routing

**Talking Points:**
- Confidence tracks accuracy. Pages at 0.9-1.0 were about 100% correct, 0.75-0.9 about 98%, 0.6-0.75 about 85% to 88%, under 0.6 about 71% to 73%.
- In the latest build the 52 pages under 0.6, 7.6% of the corpus, went to `AI_CLASSIFY`. doc_type accuracy rose from 95.7% to 97.5%.
- `AI_CLASSIFY` on every page was 99.7% accurate, at about 8x the triage cost.

**Presenter Notes:**
- The cutoff of 0.6 is a notebook setting. The table is how a pilot chooses it: each band shows what accuracy the cutoff buys.
- The 0.6-0.75 band (about 85% to 88%) is where the flood-zone miss of an earlier build came from (slide 11). Raising the cutoff is one of the two levers.
- At 5M pages, triage with the fallback costs about one eighth of the about $8.4K for `AI_CLASSIFY` on every page.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision
- https://docs.snowflake.com/en/sql-reference/functions/ai_classify

---

## Slide 8: Select in SQL

**Talking Points:**
- No AI call here. Form anchors such as "Page 1 of 5" mark documents first.
- Where there is no anchor, Decision fills the gap: starts_document, or a change of type.
- Each document instance takes its most common page type. `EVAL.FIELD_MAP` maps (doc_type, page_in_doc) to the fields on that page.
- 119 of 681 pages were selected, 17.5%, and recall was 100%: 81 of 81 field pages.

**Presenter Notes:**
- Recall before precision: a missed page is a missing field, an extra page costs a little more LAYOUT. Selection keeps every instance of a target document, and the governing rules choose after extraction.
- The synthetic packets are short (about 57 pages), so their field-page share (about 12%) is higher than a real packet's of about 600 pages. Plan on 2% to 6%.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision
- https://docs.snowflake.com/en/sql-reference/functions/fl_filter_pages

---

## Slide 9: Parse What Matters

**Talking Points:**
- LAYOUT reads only the selected pages, through `FL_FILTER_PAGES`, one call per packet: 119 pages for 0.436 AI credits. Tables stay as Markdown.
- `ministral-3-8b` fills a typed JSON structure per document type, set through `response_format`: 67 calls, about 37.6K tokens, 0.0034 AI credits.
- Governing version: among instances with values, the earliest loan application, the latest closing disclosure, and the last instance otherwise. Requested amount comes from the initial application, cash to close from the Final column of the final closing disclosure.
- Bake-off on 23 table pages in the latest build: `AI_EXTRACT` on the page 100%, AGENTIC plus the small model 96%, LAYOUT plus the small model 96%, text only plus the small model 91%.

**Presenter Notes:**
- Quote the bake-off as ranges across builds: `AI_EXTRACT` 100%, LAYOUT plus the small model 96% to 100%, AGENTIC plus the small model 96% to 100% (two builds), text only 91% to 96%. Slide 10 covers what AGENTIC adds.
- The whole bake-off cost 0.19 AI credits in the latest build.
- The two misses worth showing: OCR read $207,271.16 as $207.271.16, and a header-less row made the small model pick the Loan Estimate column instead of Final.
- `AI_EXTRACT` was the most accurate on table pages, at 5.55 AI credits per 1M tokens. The pilot chooses `AI_EXTRACT` or LAYOUT plus a small model per document type, on accuracy per dollar.
- The baseline LAYOUT on all 681 pages took about 1.5 to 4 minutes (it varied by build) and 2.49 AI credits.

**References:**
- https://docs.snowflake.com/en/sql-reference/functions/ai_parse_document
- https://docs.snowflake.com/en/sql-reference/functions/fl_filter_pages
- https://docs.snowflake.com/en/sql-reference/functions/ai_complete
- https://docs.snowflake.com/en/sql-reference/functions/ai_extract

---

## Slide 10: Where AGENTIC Fits

**Talking Points:**
- `AI_PARSE_DOCUMENT` AGENTIC mode is in Preview. It returns text, layout and a result for each visual element: image type, summary and details.
- It does not take a field list or a response format, so triage, selection and extraction all remain.
- It costs 8.18 AI credits per 1,000 pages (Table 6(g)), about 2.2x LAYOUT at 3.66.
- Three ways to use it, with the mid scenario at 5M pages: on every page with `AI_CLASSIFY`, about $90,475 (the parse alone $81,800). Instead of LAYOUT on the selected pages, $6,687. As escalation of the review queue, $5,541, against $4,879 for the Decision route without it.
- On these packets (forms, tables, scanned text) AGENTIC reads what LAYOUT reads. Its value is on pages whose meaning sits in visuals: stamps, charts, diagrams, photos. A pilot on real packets has to show that. If it does, the escalation tier is the cheap place to use it.

**Presenter Notes:**
- Measured here: on the 23 bake-off table pages it scored 96% in the latest build, the same as LAYOUT (96% to 100% over the two builds it ran in). Its page text was identical to LAYOUT on 91% of those pages, and it found 0 visual elements. A single-page probe of a scanned table returned the same Markdown as LAYOUT with an empty images array.
- AGENTIC on every page was not run. Its row comes from the rate card times the page count.
- In the mid scenario, AGENTIC on every page costs about 18.5x the Decision route and still needs triage and extraction. That is the answer to "why not just simplify with AGENTIC everywhere?"
- Estimated vs billed for AGENTIC was 1.00x. The escalation result is on slide 11.

**References:**
- https://docs.snowflake.com/en/sql-reference/functions/ai_parse_document
- https://www.snowflake.com/legal-files/CreditConsumptionTable.pdf

---

## Slide 11: Trust and Review

**Talking Points:**
- Every loan runs through rules: note rate 2-10, term 180, 240 or 360, LTV 50-100%, first payment after closing, note amount within 10% of requested, note amount equal to the final application's loan amount, a two-letter state, a loan number present, and no low-confidence or low-quality source page.
- Dates returned in other formats, such as "December 1, 2019" or "2020-05-01 (May 1, 2020)", are normalised to ISO before the governing rule runs. If a date still cannot be read, the governing version is undecidable and the loan goes to review.
- Straight-through accuracy is a build gate: values that skip review were 100% correct (110 values) in the latest build, and the build fails under 98%.
- Latest build: 2 packets queued, both by the unreadable-date rule (governing version undecidable). They go to review rather than pass a value through unchecked.
- Escalation: AGENTIC re-read the 24 selected pages of the 2 queued packets for 0.196 AI credits. A packet clears only if both readings agree and every rule passes. In the latest build 1 packet cleared automatically, correctly, 1 stayed with a person, and 0 cleared with a wrong value. Across builds 0 or 1 cleared, and a wrong value was never cleared.

**Presenter Notes:**
- Misses in earlier builds: a flood-zone form page (confidence 0.65, no anchor) was typed as appraisal and produced wrong appraisal values. The LTV and state rules queued it. In another build a misread note amount (360,000 vs 329,900) passed every rule, which is why the note-vs-final-application rule exists. One build picked the final application as governing because a date did not parse, which is why dates are now normalised.
- A re-parse cannot fix a triage error, because it reads the same pages. The flood-zone miss needs the fallback cutoff or a form anchor, not AGENTIC.
- The lever: raise the fallback cutoff (the 0.6-0.75 band is about 85% to 88% accurate) or require a form anchor for target documents. A pilot sets it.
- Be straight about the note-amount miss: one wrong value did pass the rules in one build. The new rule and the 98% gate are the response.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision
- https://docs.snowflake.com/en/sql-reference/functions/ai_complete

---

## Slide 12: Measured Accuracy

**Talking Points:**
- Both routes against the same answer key of 132 values (11 fields x 12 packets).
- LAYOUT on 119 pages (17.5%) vs 681. Field-page recall 100% (81 of 81) in every build.
- Field accuracy across five builds: 97.7% to 100% for the Decision route, 97.0% to 100% for the baseline. In the latest build the Decision route was 100% and the baseline 97.0%. The ranges overlap, so do not claim the Decision route beats the baseline. Governing-version accuracy 100% for both.
- AI credits for this corpus: 0.68 vs 3.09.

**Presenter Notes:**
- Page typing in the latest build: 97.5% for Decision plus fallback, 99.7% for `AI_CLASSIFY` on every page.
- Model answers vary run to run, which is why the slide shows ranges.
- Values that skip review must be 98% or better, or the build fails. The latest build had 100% on 110 values.

**References:**
- https://docs.snowflake.com/en/sql-reference/functions/ai_classify
- https://docs.snowflake.com/en/sql-reference/functions/ai_parse_document

---

## Slide 13: Cost at 5M Pages

**Talking Points:**
- A directional projection: per-page units measured in the build, times planning shares for the scanned share and the field-page share.
- Six routes, low / mid / high. Decision route: $3,121, $4,879, $6,636. Decision plus AGENTIC escalation of the review queue: $3,452, $5,541, $7,630. Decision triage with AGENTIC instead of LAYOUT on the selected pages: $4,025, $6,687, $9,348. Text layer plus OCR plus `AI_CLASSIFY` on every page: $10,521, $12,278, $14,036. LAYOUT plus `AI_CLASSIFY` on every page: about $45,270 to $45,280 ($45,275 mid). AGENTIC plus `AI_CLASSIFY` on every page: about $90,470 to $90,480 ($90,475 mid).
- Mid breakdown of the Decision route: OCR $2,380 and LAYOUT on selected pages $1,464 are the largest lines, then the `AI_CLASSIFY` fallback $585, triage $408 and extraction $11. The text layer is negligible.
- Mid scenario: 9.3x cheaper than LAYOUT on every page, about 18.5x cheaper than AGENTIC on every page, and triage about 8x cheaper than `AI_CLASSIFY` on every page.

**Presenter Notes:**
- Prices: $2.00 per AI credit (global, on demand, Table 2(b)), $3.00 per platform credit assumed. Regional AI credits are $2.20, so use the customer's contract rates.
- Estimated vs billed on this corpus: 1.00x for OCR, LAYOUT, AGENTIC, Decision and extraction, 1.05x for `AI_CLASSIFY`. The join is by query id to `SNOWFLAKE.ACCOUNT_USAGE.CORTEX_AI_FUNCTIONS_USAGE_HISTORY` and `CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY`, run with `./demo.sh reconcile`.
- `ACCOUNT_USAGE` lags, so run reconcile a few hours after a build.
- LAYOUT alone is $36,600 of the LAYOUT route (`AI_CLASSIFY` on LAYOUT text adds $8,663), and the AGENTIC parse alone is $81,800 of the AGENTIC route.
- The notebook's sensitivity grid for the Decision route (scanned 10% to 50% x field pages 1% to 6%) spans about $2.1K to $6.6K. The scanned share (OCR) and the field-page share (LAYOUT) drive it.

**References:**
- https://www.snowflake.com/legal-files/CreditConsumptionTable.pdf
- https://docs.snowflake.com/en/sql-reference/functions/ai_count_tokens

---

## Slide 14: Cost Levers and Gates

**Talking Points:**
- Two shares drive the cost: the scanned share drives OCR, and the field-page share drives LAYOUT. A pilot measures both.
- Decision reads the state once per question, so the question count and the state length are its levers.
- A higher fallback cutoff buys accuracy with more `AI_CLASSIFY` calls.
- AGENTIC is an option to buy only where visuals carry meaning. At about 2.2x LAYOUT per page, the escalation tier keeps it small: $5,541 mid vs $4,879 without it.
- Gates: `snowflake-decision` and AGENTIC mode are Preview, Preview terms need compliance sign-off, and `CORTEX_ENABLED_CROSS_REGION` must be 'AWS_US', 'AWS_GLOBAL' or 'ANY_REGION' for `snowflake-decision`.

**Presenter Notes:**
- GA path if either gate is not approved: SQL anchors find candidate pages, and `AI_CLASSIFY` runs on only those.
- Limits to quote if asked: 64 questions per call, 2-255 options. Temperature is ignored. `response_format`, `top_p` and streaming are not supported.
- If the room asks about cost under the GA path, the text layer plus OCR plus `AI_CLASSIFY` on every page is the upper bound: $12,278 in the mid scenario.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/cross-region-inference
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision
- https://docs.snowflake.com/en/sql-reference/functions/ai_classify

---

## Slide 15: Next Steps

**Talking Points:**
- Pilot on 10-20 real packets with hand-checked fields, through the same notebook.
- Replace the planning shares with the measured scanned and field-page shares.
- Calibrate the fallback cutoff on labelled pages, or require a form anchor for target documents.
- Choose `AI_EXTRACT` or LAYOUT plus a small model per document type, on accuracy per dollar.
- Test AGENTIC on real hard pages through the escalation tier: queued packets with stamps, charts, diagrams or photos. Keep it only if it clears packets correctly that LAYOUT cannot.

**Presenter Notes:**
- To run it: `./demo.sh setup -c <connection>` (about 2 minutes, no AI credits), `./demo.sh build --yes` (about 13 minutes, about 5 AI credits, 14 CHECK lines), `./demo.sh notebook`, `./demo.sh reconcile`, and `./demo.sh teardown --yes`.
- The build runs both routes, so most of its AI credits go to the LAYOUT-on-every-page baseline (3.09 AI credits vs 0.68 for the Decision route).
- Close on the line in the highlight box: read free, decide cheap, parse only what matters.

**References:**
- https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-decision
- https://docs.snowflake.com/en/sql-reference/functions/ai_extract
- https://www.snowflake.com/legal-files/CreditConsumptionTable.pdf

---
