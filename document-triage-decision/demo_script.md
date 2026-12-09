# Demo Script: Document Triage with Snowflake Decision

About 25 minutes for data and AI engineers, document-processing and lending-operations architects, plus Q&A. The [Cuts](#cuts) bring it to 17. It interleaves the deck (`presentations/document-triage-decision.html`) with the lab notebook (`./demo.sh notebook`), showing the outputs the build saved into it, with one live call in Section 5. Slide-by-slide detail lives in `presentations/document-triage-decision-speaker-notes.md`. This file is the run of show.

The audience should leave with three points:

1. **Read free, decide cheap.** The text layer is free, OCR runs only on the 259 scanned pages, and one `snowflake-decision` call per page types all 681 pages for 0.0278 AI credits.
2. **Parse only what matters, without losing fields.** SQL selection found 81 of 81 field pages in every build with LAYOUT on 17.5% of pages. Field accuracy was 97.7% to 100% across five builds against 97.0% to 100% for LAYOUT on every page, and values that skip review must be 98% or better or the build fails.
3. **Measured, then projected.** 0.68 vs 3.09 AI credits on this corpus, estimates within 1.00x to 1.05x of billing, and a directional 5M-page projection of about $4.9K vs about $45.3K (about $90.5K for AGENTIC on every page).

How to read the beats: **Say** is spoken (paraphrase freely), **Do** is a click or keystroke, **Show** is where to point and the value the room should see, **If** is the fallback.

## Pre-flight

### The day before

- `./demo.sh build --yes` has run on the demo account and every CHECK line passed (README, Quick start).
- Rehearse once end to end, and screenshot each expected result: the Section 3, 4 and 5 CHECK lines, the Section 6 calibration table, the Section 7 recall (81 of 81), the Section 9 review queue and escalation, the Section 11 bake-off, the Section 12 scorecard, the Section 13 projection table and the `./demo.sh reconcile` output. They are your fallback if the network or a live call fails.
- The build takes about 13 minutes and prints 14 CHECK lines. **Fill while it runs** (about 13 min): rehearse slides 1 to 6 out loud, then check the screenshot list above against the CHECK lines as they print.
- A few hours after the build, run `./demo.sh reconcile` (`ACCOUNT_USAGE` lags) and keep its output: 0.68 AI credits for the Decision route, 3.09 for LAYOUT plus `AI_CLASSIFY` on every page.
- Confirm `CORTEX_ENABLED_CROSS_REGION` is still 'AWS_US', 'AWS_GLOBAL' or 'ANY_REGION'. `snowflake-decision` needs it.

### 30 minutes before

- `./demo.sh notebook` opens the lab in JupyterLab with every output the build saved. Finish the browser sign-in if the connection opens one.
- Run Section 1 (Connect) and Section 2 (Corpus and answer key) only. Neither makes an AI call, and Section 2's query wakes the warehouse. Section 2 shows 12 packets, 681 pages, 38% scanned.
- Do not re-run any other section before the talk. Section 5 is the one live call.
- Tab 1: the deck at slide 1. Tab 2: the notebook in JupyterLab, scrolled to Section 2. Tab 3: your screenshots folder.

### Screen setup

- Browser at 125-150% zoom. Results must be readable from the back row.
- Hide bookmarks, notifications and the terminal.
- Deck at slide 1. Notebook kernel connected, Sections 1 and 2 run, every other section showing its saved build output.

## Run of show

| # | Segment | Where | Minutes | Ends at |
|---|---|---|---|---|
| 0 | Open and frame | Deck, slides 1-2 | 2 | 2:00 |
| 1 | Architecture | Deck, slide 3 | 1 | 3:00 |
| 2 | Read free, OCR only scanned | Deck, slides 4-5, then notebook Sections 2-4 | 3 | 6:00 |
| 3 | Decide cheap (live) | Deck, slide 6, then notebook Section 5 (live) | 3 | 9:00 |
| 4 | Route on confidence | Deck, slide 7, then notebook Section 6 | 2 | 11:00 |
| 5 | Select in SQL | Deck, slide 8, then notebook Section 7 | 2 | 13:00 |
| 6 | Parse what matters | Deck, slide 9, then notebook Sections 8, 10 and 11 | 3 | 16:00 |
| 7 | Where AGENTIC fits | Deck, slide 10, then notebook Sections 11 and 13 | 2 | 18:00 |
| 8 | Trust and review | Deck, slide 11, then notebook Section 9 | 2 | 20:00 |
| 9 | Proof: accuracy and cost | Deck, slides 12-13, then notebook Sections 12-14 | 3 | 23:00 |
| 10 | Levers, gates and next steps | Deck, slides 14-15 | 2 | 25:00 |

Every slide is used. Notebook Section 1 runs in pre-flight. Only Section 5 runs live. Every other section is shown from the output the build saved, so the talk spends about 0.03 AI credits.

## 0. Open and frame (Deck, slides 1-2, 2 min)

- **Say:** "A lender needs about a dozen fields from about 8,000 legacy mortgage and home equity loan packets. That is about 5M pages, digital and scanned, for a one-time regulatory extract."
- **Show:** slide 1, the four stats: 9.3x cheaper than LAYOUT on every page (5M-page projection), 100% field-page recall, 97.7-100% field accuracy across five builds (latest 100%), 17.5% of pages parsed with LAYOUT.
- **Do:** next slide.
- **Show:** slide 2: LAYOUT on every page about $37K before extraction, `AI_CLASSIFY` on every page a hidden about $8.4K, field pages 2% to 6% of a real packet.
- **Say:** "The 5M figures are a directional projection from what we measured. The corpus here is synthetic, with an answer key."
- **If** asked whether this is real loan data: "No. 12 synthetic packets, 681 pages, 38% scanned, with every page and every field labelled."

## 1. Architecture (Deck, slide 3, 1 min)

- **Say:** "Cheap readers on every page, expensive readers only where the fields are."
- **Show:** walk the diagram top to bottom in one pass: text layer and OCR on scanned pages, `snowflake-decision` with the `AI_CLASSIFY` fallback, SQL selection, LAYOUT and the small model, validation and the review queue, one row per loan.
- **If** asked what the baseline is: "The same selection and extraction, with LAYOUT and `AI_CLASSIFY` on every page. Slide 12 compares them."

## 2. Read free, OCR only scanned (Deck, slides 4-5, then notebook Sections 2-4, 3 min)

- **Say:** "Digital pages already carry text. Reading it is warehouse time, not AI credits."
- **Show:** slide 4, then switch to the notebook. Section 2: 12 packets, 681 pages, 38% scanned. Section 3: 681 pages read in about 5 s on an X-Small warehouse, 259 need OCR, scanned-page detection 100%.
- **Do:** back to the deck, slide 5.
- **Say:** "`FL_FILTER_PAGES` hands OCR only the scanned page ranges of the original PDF."
- **Show:** Section 4: OCR processed and billed 259 of 681 pages, 0.176 AI credits.
- **If** asked about rotated pages: "13 of the 259 scanned pages are rotated. They go through the same OCR pass as every other image page."

## 3. Decide cheap, live (Deck, slide 6, then notebook Section 5 live, 3 min)

- **Say:** "One call per page. Five typed questions: document type, starts a document, continues the previous page, has tables, text quality."
- **Show:** slide 6, the SQL and the billing callout: input tokens only, state read once per question, 223, 446 and 891 tokens for 1, 2 and 4 questions on one page.
- **Do:** switch to the notebook and run the Section 5 code cell.
- **Fill while it runs** (about 30 s): point at the `QUESTIONS` dictionary in the cell: one choice with 9 options, three true-or-false questions, one 3-level score. "The state is the start and end of the previous page plus this page."
- **Show:** the Section 5 CHECK line: doc_type accuracy about 95.7%, starts_document about 97.4%, has_tables about 90.6%, about 1,944 input tokens per page, about 0.0278 AI credits for 681 pages. Then the printed response for one page: a probability per option and a confidence per answer.
- **If** the live figures differ by a fraction of a point from slide 6: "Decision answers vary slightly run to run. The slide shows the build's values." If the call fails, show the Section 5 screenshot and continue. Nothing later in the talk depends on this run.

## 4. Route on confidence (Deck, slide 7, then notebook Section 6, 2 min)

- **Say:** "Confidence tracks accuracy, so we can route on it."
- **Show:** the calibration table (saved output, do not re-run): 0.9-1.0 about 100%, 0.75-0.9 about 98%, 0.6-0.75 about 85% to 88%, under 0.6 about 71% to 73%. Then the fallback: 52 pages (7.6%) to `AI_CLASSIFY`, doc_type 95.7% to 97.5%.
- **Show:** the head to head: `AI_CLASSIFY` on every page 99.7%, at about 8x the triage cost.
- **If** asked why not use `AI_CLASSIFY` everywhere: "At 5M pages that is about $8.4K just to type pages. Decision plus the fallback costs about one eighth of that."

## 5. Select in SQL (Deck, slide 8, then notebook Section 7, 2 min)

- **Say:** "No AI here. Form anchors first, Decision fills the gaps, and a field map says which page of which document holds each field."
- **Show:** Section 7: 119 of 681 pages selected (17.5%), field-page recall 100% (81 of 81).
- **Say:** "Recall before precision. A missed page is a missing field. An extra page costs a little more LAYOUT."
- **If** asked why 17.5% when the plan says 2% to 6%: "These packets are short, about 57 pages, so about 12% of their pages hold fields. A real packet of about 600 pages has a much smaller field-page share."

## 6. Parse what matters (Deck, slide 9, then notebook Sections 8, 10 and 11, 3 min)

- **Say:** "Now the expensive reader, but only on the pages that hold fields."
- **Show:** Section 8: LAYOUT on 119 pages for 0.436 AI credits. Extraction with `ministral-3-8b`: 67 calls, about 37.6K tokens, 0.0034 AI credits.
- **Show:** Section 10, saved output: the baseline LAYOUT on all 681 pages, 2.49 AI credits, about 1.5 to 4 minutes depending on the run.
- **Show:** Section 11, the bake-off on 23 table pages in the latest build: `AI_EXTRACT` 100%, AGENTIC plus small model 96%, LAYOUT plus small model 96%, text only plus small model 91%. Across builds LAYOUT plus small model ranged 96% to 100%, AGENTIC plus small model 96% to 100% (two builds) and text only 91% to 96%. Name the misses: $207,271.16 read as $207.271.16, and a header-less row that made the small model pick Loan Estimate instead of Final.
- **If** you have a longer slot and want the baseline live: run Section 10 at the start of this segment. It spends about 3 AI credits (the baseline used 3.09). **Fill while it runs** (LAYOUT on every page, about 4 min): do segments 7 and 8 on slides 10 and 11, then come back for the Section 10 result. Sections 12 and 13 still show the build's outputs.

## 7. Where AGENTIC fits (Deck, slide 10, then notebook Sections 11 and 13, 2 min)

- **Say:** "AGENTIC mode is LAYOUT plus a reading of each visual element. It is Preview, and it costs about 2.2x LAYOUT per page."
- **Show:** slide 10, the two cards: it returns text, layout and per-visual results (image type, summary, details), and it takes no field list or response format, so triage, selection and extraction remain.
- **Show:** Section 11, the AGENTIC row: page text identical to LAYOUT on 91% of the bake-off pages, 0 visual elements. Then Section 13, the three AGENTIC routes at mid: about $90,475 on every page, $6,687 instead of LAYOUT on the selected pages, $5,541 as escalation.
- **Say:** "On these packets AGENTIC reads what LAYOUT reads. Its value is on pages whose meaning sits in visuals, and a pilot has to show that. If it does, the escalation tier is the cheap place to use it."

## 8. Trust and review (Deck, slide 11, then notebook Section 9, 2 min)

- **Say:** "Every loan passes the rules or goes to a person."
- **Show:** the rules on slide 11, including the two new ones: the note amount must equal the final application's loan amount, and an unreadable date makes the governing version undecidable. Then Section 9: values that skip review 100% correct (110 values), and the build fails under 98%.
- **Show:** the review queue: 2 packets, both flagged by the unreadable-date rule (governing version undecidable). Then the escalation: AGENTIC re-read 24 selected pages for 0.196 AI credits, 1 packet cleared automatically and correctly, 1 left for a person, 0 cleared with a wrong value. Across builds 0 or 1 cleared, never with a wrong value.
- **Show:** the warning box: the flood-zone form page typed as appraisal in an earlier build, queued by the LTV and state rules, and the misread note amount (360,000 vs 329,900) that passed every rule in another build and led to the new rule.
- **Say:** "A re-parse cannot fix a triage error, because it reads the same pages. The lever there is a higher fallback cutoff or a required form anchor. A pilot sets it."

## 9. Proof: accuracy and cost (Deck, slides 12-13, then notebook Sections 12-14, 3 min)

- **Say:** "Same answer key, both routes."
- **Show:** slide 12, then Section 12: field accuracy 100% vs 97.0% in the latest build, 97.7% to 100% vs 97.0% to 100% across five builds, governing-version accuracy 100% for both, field-page recall 100% for both, LAYOUT pages 119 vs 681.
- **Do:** slide 13, then Section 13.
- **Show:** the projection, directional, low / mid / high: Decision route $3,121 / $4,879 / $6,636, with AGENTIC escalation $3,452 / $5,541 / $7,630, LAYOUT plus `AI_CLASSIFY` on every page about $45,275, AGENTIC plus `AI_CLASSIFY` on every page about $90,475. Mid scenario: 9.3x cheaper than LAYOUT on every page, about 18.5x cheaper than AGENTIC on every page.
- **Show:** Section 14 (or your reconcile output): 0.68 vs 3.09 AI credits, estimated vs billed 1.00x for OCR, LAYOUT, AGENTIC, Decision and extraction, 1.05x for `AI_CLASSIFY`.
- **If** Section 14 shows few or no billed rows: "`ACCOUNT_USAGE` lags a few hours." Show the reconcile output you saved the day before.

## 10. Levers, gates and next steps (Deck, slides 14-15, 2 min)

- **Say:** "Two shares drive the cost: scanned pages drive OCR, field pages drive LAYOUT. A pilot measures both."
- **Show:** slide 14, the AGENTIC card (buy it only where visuals carry meaning), then the gates: `snowflake-decision` and AGENTIC are Preview and Preview terms need compliance sign-off, `CORTEX_ENABLED_CROSS_REGION` must be 'AWS_US', 'AWS_GLOBAL' or 'ANY_REGION'. GA path: SQL anchors find candidate pages, `AI_CLASSIFY` runs on only those.
- **Do:** slide 15.
- **Show:** the pilot: 10-20 real packets with hand-checked fields, measured shares, a calibrated cutoff, `AI_EXTRACT` or LAYOUT plus a small model per document type on accuracy per dollar, and AGENTIC tested on real hard pages through the escalation tier.
- **Say:** "Read free, decide cheap, parse only what matters."

## Cuts

Cut from the top of this list first:

1. Segment 10: drop slide 14 to one sentence on the gates and the GA path (saves 1 min).
2. Segment 7: show the slide 10 table and takeaway only, skip Sections 11 and 13 (saves 1 min).
3. Segment 5: stay on slide 8, skip Section 7 (saves 1 min).
4. Segment 8: show the warning box on slide 11 only, skip Section 9 (saves 1 min).
5. Segment 6: keep the bake-off table on slide 9, skip Sections 10 and 11 (saves 1 min).
6. Segment 4: show the calibration table only, skip the head to head (saves 1 min).
7. Segment 2: stay on slides 4-5, skip Sections 2-4 (saves 1 min).
8. Segment 3: show the saved Section 5 output instead of running it (saves 1 min).

All eight cuts bring the talk to 17 minutes.

Never cut segment 9. It is the only segment that shows both halves of the claim side by side: field accuracy in the same range as the baseline, AI credits on this corpus (0.68 vs 3.09), and the directional 9.3x at 5M pages.

## Recovery tips

| Symptom | Likely cause | Recovery |
|---|---|---|
| Section 1 hangs, or a browser sign-in page opens | The connection uses OAuth sign-in and the new kernel needs it | Finish the sign-in and re-run Section 1. Without network, present from the saved outputs, which are already in the notebook. |
| Section 5 fails with a model or region error | `snowflake-decision` is Preview and needs `CORTEX_ENABLED_CROSS_REGION` set to 'AWS_US', 'AWS_GLOBAL' or 'ANY_REGION' | Do not fix it live. Show the Section 5 screenshot, and point to the GA path on slide 14. |
| OCR or LAYOUT (`AI_PARSE_DOCUMENT`) is slow or fails | A live re-run of Section 4, 8 or 10 hit a slow or failed call (the talk shows saved outputs by default) | Keep the saved outputs on screen. For the optional live baseline, if it passes about 4 minutes, move on and come back. |
| AGENTIC (`AI_PARSE_DOCUMENT` AGENTIC, Preview) fails or is slow | A live re-run of the Section 9 escalation or the Section 11 bake-off hit a failed call. AGENTIC is Preview, so it is also under the Preview gate | Do not re-run it live. Show slide 10 and the saved Section 9 output: 24 pages, 0.196 AI credits, 1 cleared correctly, 1 left for a person. Nothing else in the Decision route depends on it. |
| `AI_CLASSIFY` fails | A live re-run of Section 6 or 10 hit a failed call | Show the saved Section 6 output: 97.5% with the fallback, 99.7% on every page at about 8x the triage cost. |
| `ministral-3-8b` (`AI_COMPLETE`) extraction fails | A live re-run of Section 8, 10 or 11 hit a failed call | Show the saved Section 8 output: 67 calls, 0.0034 AI credits. |
| `AI_EXTRACT` fails | A live re-run of Section 11 hit a failed call | Show the bake-off table on slide 9: 100%, 96%, 96%, 91% in the latest build. |
| Section 14 or `./demo.sh reconcile` shows few or no billed rows | `ACCOUNT_USAGE` lags a few hours | Show the reconcile output saved the day before: 0.68 vs 3.09 AI credits, 1.00x and 1.05x. |
| Queries queue or report the warehouse as missing | `DOCUMENT_TRIAGE_DECISION_WH` is suspended, or your role lacks USAGE and OPERATE on it | Resume it (`ALTER WAREHOUSE DOCUMENT_TRIAGE_DECISION_WH RESUME`), or present from the saved outputs and screenshots. |

## Q&A prep

**Is 97.7% to 100% good enough for a regulatory extract?** The build gates on what passes without review: values that skip review must be 98% or better, and the latest build had 100% on 110 values. Across builds the rules queued the flood-zone appraisal miss. One misread note amount (360,000 vs 329,900) passed every rule in one build, so the note is now checked against the final application. In the latest build the unreadable-date rule queued 2 packets. The AGENTIC escalation cleared 1 of them correctly and left 1 for a person, and no build has cleared a wrong value.

**Why not AGENTIC on every page?** In the mid scenario it costs about $90,475 at 5M pages (the parse alone $81,800), about 18.5x the Decision route, and it still needs triage, selection and extraction because it takes no field list or response format. On these packets it read what LAYOUT read: identical page text on 91% of the bake-off pages and 0 visual elements. If a pilot shows value on visual pages, use it in the escalation tier: $5,541 mid.

**Why not use `AI_EXTRACT` on every field page?** It was the most accurate on table pages (100%), at 5.55 AI credits per 1M tokens. The pilot chooses `AI_EXTRACT` or LAYOUT plus a small model per document type, on accuracy per dollar.

**What if Preview is not approved?** The GA path: SQL anchors find candidate pages, and `AI_CLASSIFY` runs on only those.

**How firm are the 5M numbers?** Directional. They use the per-page units measured here and planning shares for the scanned share and the field-page share. On this corpus, estimates matched billing at 1.00x for OCR, LAYOUT, AGENTIC, Decision and extraction and 1.05x for `AI_CLASSIFY`.

**What does Decision charge for?** Input tokens only, 0.021 AI credits per 1M, with no output charge. It reads the state once per question, so fewer questions or a shorter state costs less.

**Can I set temperature or a response format on `snowflake-decision`?** Temperature is ignored, and `response_format`, `top_p` and streaming are not supported. The answers already come back typed, with probabilities and confidence. Up to 64 questions per call, 2-255 options per choice.

**Which price did you use?** $2.00 per AI credit (global, on demand) and $3.00 per platform credit assumed. Regional AI credits are $2.20. Use the contract rates for a real estimate.

**How do I check what was billed?** Join by query id to `SNOWFLAKE.ACCOUNT_USAGE.CORTEX_AI_FUNCTIONS_USAGE_HISTORY` and `CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY`. `./demo.sh reconcile` does it.

## After the talk

- Share the deck and the speaker notes, and offer the pilot: 10-20 real packets with hand-checked fields, through the same notebook.
- You ran Section 5 live (and maybe Section 10), so its tables now differ slightly from the outputs saved below it. Before the next talk, run `./demo.sh build --yes` again (about 13 minutes, about 5 AI credits) so every saved output comes from one run.
- A few hours later, `./demo.sh reconcile` shows the live calls in the billed totals.
- When you're done with the demo for good: `./demo.sh teardown --yes`.
