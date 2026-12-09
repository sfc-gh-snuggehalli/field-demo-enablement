-- =============================================================================
-- Document Triage with Snowflake Decision Lab: Setup Script
-- =============================================================================
-- Scenario: a lender must pull about a dozen fields from about 8,000 legacy mortgage
-- and home equity loan packets (about 5M pages, mixed digital and scanned) for a
-- one-time regulatory extract. Running AI_PARSE_DOCUMENT LAYOUT on every page is
-- accurate but expensive. This lab builds a small, realistic copy of that corpus
-- with a known answer key, so the cheaper route ("read free, decide cheap, parse
-- only what matters") can be measured against LAYOUT on every page.
--
-- This script creates the objects and the synthetic corpus. It makes NO AI calls
-- (no AI credits); the notebook runs the pipeline.
--
-- Prerequisites:
--   - A role that can create a database and a warehouse (for example SYSADMIN).
--   - Anaconda packages enabled for the account (reportlab, pypdfium2, pillow, pypdf).
--   - For the notebook: USE AI FUNCTIONS for your role, and CORTEX_ENABLED_CROSS_REGION
--     set to 'AWS_US', 'AWS_GLOBAL' or 'ANY_REGION' (required by snowflake-decision).
-- =============================================================================

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. DATABASE, SCHEMAS, WAREHOUSE
-- ─────────────────────────────────────────────────────────────────────────────

CREATE DATABASE IF NOT EXISTS DOCUMENT_TRIAGE_DECISION_DEMO;
USE DATABASE DOCUMENT_TRIAGE_DECISION_DEMO;
CREATE SCHEMA IF NOT EXISTS RAW;        -- packets on a stage, page text
CREATE SCHEMA IF NOT EXISTS PIPELINE;   -- triage, selection, extraction, step metrics
CREATE SCHEMA IF NOT EXISTS EVAL;       -- answer key, rate card, scorecards, cost

-- AI Functions run on Snowflake-managed compute, so an X-Small warehouse is enough.
CREATE WAREHOUSE IF NOT EXISTS DOCUMENT_TRIAGE_DECISION_WH
  WAREHOUSE_SIZE = 'XSMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE;
USE WAREHOUSE DOCUMENT_TRIAGE_DECISION_WH;

-- Server-side encryption is required for AI_PARSE_DOCUMENT and AI_EXTRACT on staged files.
CREATE STAGE IF NOT EXISTS RAW.PACKETS_STAGE
  DIRECTORY = (ENABLE = TRUE)
  ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE')
  COMMENT = 'Synthetic legacy loan packets (one PDF per packet)';

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. REFERENCE TABLES: field map (where each field lives), rate card, scenarios
-- ─────────────────────────────────────────────────────────────────────────────

-- Which page of which document type holds each field, and which instance governs
-- when a packet holds more than one (for example an initial and a final application).
CREATE OR REPLACE TABLE EVAL.FIELD_MAP (
  doc_type STRING, page_in_doc INT, field STRING, governing_rule STRING, is_helper BOOLEAN
) AS SELECT * FROM VALUES
  ('loan_application',   1, 'loan_number',           'earliest application_date', FALSE),
  ('loan_application',   1, 'borrower_name',         'earliest application_date', FALSE),
  ('loan_application',   1, 'application_date',      'all instances',             TRUE),
  ('loan_application',   1, 'requested_loan_amount', 'earliest application_date', FALSE),
  ('loan_application',   4, 'requested_loan_amount', 'earliest application_date', FALSE),
  ('promissory_note',    1, 'note_amount',           'latest',                    FALSE),
  ('promissory_note',    1, 'note_rate',             'latest',                    FALSE),
  ('promissory_note',    1, 'term_months',           'latest',                    FALSE),
  ('promissory_note',    1, 'first_payment_date',    'latest',                    FALSE),
  ('closing_disclosure', 1, 'date_issued',           'all instances',             TRUE),
  ('closing_disclosure', 1, 'closing_date',          'latest date_issued',        FALSE),
  ('closing_disclosure', 3, 'cash_to_close',         'latest date_issued',        FALSE),
  ('appraisal',          1, 'property_state',        'latest',                    FALSE),
  ('appraisal',          2, 'appraised_value',       'latest',                    FALSE);

-- Snowflake Service Consumption Table, effective December 7, 2026.
CREATE OR REPLACE TABLE EVAL.RATE_CARD (item STRING, unit STRING, rate FLOAT, source STRING) AS
SELECT * FROM VALUES
  ('ocr',                 'AI credits per 1,000 pages',      0.68,  'Table 6(g) AI_PARSE_DOCUMENT OCR'),
  ('layout',              'AI credits per 1,000 pages',      3.66,  'Table 6(g) AI_PARSE_DOCUMENT Layout'),
  ('agentic',             'AI credits per 1,000 pages',      8.18,  'Table 6(g) AI_PARSE_DOCUMENT AGENTIC (Preview)'),
  ('decision_in',         'AI credits per 1M input tokens',  0.021, 'Table 6(a) AI_COMPLETE snowflake-decision (Preview), no output charge'),
  ('classify_in',         'AI credits per 1M tokens',        1.62,  'Table 6(a) AI_CLASSIFY'),
  ('extract_in',          'AI credits per 1M tokens',        5.55,  'Table 6(a) AI_EXTRACT'),
  ('small_llm_in',        'AI credits per 1M input tokens',  0.09,  'Table 6(a) AI_COMPLETE ministral-3-8b'),
  ('small_llm_out',       'AI credits per 1M output tokens', 0.09,  'Table 6(a) AI_COMPLETE ministral-3-8b'),
  ('usd_per_ai_credit',   'USD per AI credit',               2.00,  'Table 2(b) on demand, global'),
  ('usd_per_ai_credit_regional', 'USD per AI credit',        2.20,  'Table 2(b) on demand, regional (for example AWS_US)'),
  ('usd_per_platform_credit',    'USD per platform credit',  3.00,  'Assumption: Enterprise on demand, US; use your contract rate'),
  ('xs_credits_per_hour', 'Platform credits per hour',       1.00,  'X-Small warehouse');

-- Planning ranges for the full job. The lab measures per-page units; the two shares
-- below are properties of the real packets that a pilot measures.
CREATE OR REPLACE TABLE EVAL.PLANNING_SCENARIOS (
  scenario STRING, total_pages NUMBER, scanned_share FLOAT, selected_share FLOAT
) AS SELECT * FROM VALUES
  ('low',  5000000, 0.20, 0.02),
  ('mid',  5000000, 0.35, 0.04),
  ('high', 5000000, 0.50, 0.06);

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. SYNTHETIC CORPUS: loan packets as PDFs, plus the answer key
-- ─────────────────────────────────────────────────────────────────────────────
-- Each packet holds about 60 pages: two loan applications (initial and final,
-- older and newer form layouts), a promissory note, one or two closing disclosures
-- (initial and corrected), an appraisal, and the filler a real packet carries
-- (deed of trust, bank statements, income documents, credit report, letters and
-- notices). About 40% of documents are "scanned": rasterized, skewed, noisy, a few
-- pages rotated, and stored as images with no text layer.
--
-- Answer key:
--   EVAL.GT_PAGES   one row per page: document type, boundaries, scanned, tables,
--                   and whether the page holds a governing field value
--   EVAL.GT_FIELDS  one row per packet and field: the governing value and its page

CREATE OR REPLACE PROCEDURE RAW.GENERATE_PACKETS(N_PACKETS INT, SEED INT)
RETURNS STRING
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python', 'reportlab', 'pypdfium2', 'pillow')
HANDLER = 'run'
AS
$$
import datetime as dt
import io
import random
import textwrap

import pypdfium2 as pdfium
from PIL import Image, ImageFilter
from reportlab.lib.pagesizes import letter
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas

W, H = letter
STAGE = "@DOCUMENT_TRIAGE_DECISION_DEMO.RAW.PACKETS_STAGE"

FIRST = ["Maria", "James", "Linh", "Robert", "Aisha", "Daniel", "Priya", "Michael", "Sofia",
         "David", "Grace", "Carlos", "Emily", "Hiroshi", "Fatima", "Thomas", "Olivia", "Samuel"]
LAST = ["Alvarez", "Bennett", "Chen", "Delgado", "Edwards", "Fischer", "Gupta", "Harper",
        "Ibrahim", "Jensen", "Kowalski", "Larsen", "Moreno", "Nakamura", "Okafor", "Patel"]
PLACES = [("CA", "Sacramento", "95814"), ("TX", "Austin", "78701"), ("OR", "Portland", "97205"),
          ("AZ", "Tempe", "85281"), ("CO", "Denver", "80203"), ("WA", "Tacoma", "98402"),
          ("NV", "Reno", "89501"), ("UT", "Provo", "84601"), ("NM", "Santa Fe", "87501"),
          ("ID", "Boise", "83702")]
STREETS = ["Oak Ridge Dr", "Cedar Ln", "Maple Ave", "Willow Ct", "Granite Way", "Juniper St",
           "Harbor View Rd", "Sierra Vista Blvd", "Aspen Trail", "Mission Rd"]
LENDERS = ["Bayline Community Lending", "Summit Ridge Mortgage", "Pacific Hearth Home Loans"]
BANKS = ["First Harbor Bank", "Valley Federal Savings", "Coastline Savings"]
EMPLOYERS = ["Northgate Logistics", "Riverbend Medical Group", "Solaris Engineering",
             "Cascade School District", "Brightline Retail"]
BOILER = [
    "If any provision of this document is determined to be unenforceable, the remaining provisions remain in full force and effect.",
    "The undersigned acknowledges receipt of a copy of this document and agrees to its terms as of the date set forth above.",
    "Information provided in this document is maintained in accordance with applicable federal and state privacy requirements.",
    "This page intentionally continues the terms and conditions set out in the preceding sections of this document.",
    "Please retain this notice for your records. Contact your loan officer with any questions regarding the terms described here.",
    "All amounts are stated in U.S. dollars. Figures are estimates where indicated and may change prior to consummation.",
]


def d_long(d):
    return f"{d:%B} {d.day}, {d.year}"


def d_short(d):
    return d.strftime("%m/%d/%Y")


def money(x):
    return f"${x:,.2f}"


def money0(x):
    return f"${x:,.0f}"


# ---------- page drawing ----------------------------------------------------
# A page is {"ops": [...], "footer": str or None}. Ops:
#   ("title", s) ("sub", s) ("h", s) ("p", s) ("kv", [(k, v), ...])
#   ("table", header, rows, widths or None) ("sig", name)

def draw_page(c, page):
    y = H - 54
    for op in page["ops"]:
        kind = op[0]
        if kind == "title":
            c.setFont("Helvetica-Bold", 15); c.drawString(54, y, op[1]); y -= 21
        elif kind == "sub":
            c.setFont("Helvetica", 8.5); c.drawString(54, y, op[1]); y -= 14
        elif kind == "h":
            y -= 5; c.setFont("Helvetica-Bold", 10.5); c.drawString(54, y, op[1]); y -= 15
        elif kind == "p":
            c.setFont("Helvetica", 9.2)
            for line in textwrap.wrap(op[1], 104):
                c.drawString(54, y, line); y -= 12
            y -= 5
        elif kind == "kv":
            c.setFont("Helvetica", 9.2)
            for k, v in op[1]:
                c.drawString(54, y, f"{k}:"); c.drawString(220, y, str(v)); y -= 13
            y -= 5
        elif kind == "table":
            header, rows = op[1], op[2]
            n = len(header)
            widths = op[3] if len(op) > 3 and op[3] else [(W - 108) / n] * n
            xs = [54]
            for w_ in widths:
                xs.append(xs[-1] + w_)
            rh = 15
            top = y + 10
            c.setLineWidth(0.6)
            for r_i, row in enumerate([header] + rows):
                c.setFont("Helvetica-Bold" if r_i == 0 else "Helvetica", 8.6)
                for j, cell in enumerate(row):
                    c.drawString(xs[j] + 3, y - 1, str(cell)[:40])
                y -= rh
            bottom = y + 10
            for k in range(len(rows) + 2):
                yy = top - k * rh
                c.line(xs[0], yy, xs[-1], yy)
            for x in xs:
                c.line(x, top, x, bottom)
            y -= 8
        elif kind == "sig":
            y -= 10; c.line(54, y, 280, y); c.setFont("Helvetica", 8.5)
            c.drawString(54, y - 11, f"{op[1]}  (Borrower)"); y -= 30
    if page.get("footer"):
        c.setFont("Helvetica", 7.8); c.drawString(54, 30, page["footer"])


def scanned_image(page, rng):
    """Render one page, then make it look like a scan: skew, blur, noise, maybe rotate."""
    buf = io.BytesIO()
    tmp = canvas.Canvas(buf, pagesize=letter)
    draw_page(tmp, page); tmp.showPage(); tmp.save()
    pdf = pdfium.PdfDocument(buf.getvalue())
    img = pdf[0].render(scale=100 / 72).to_pil().convert("L")
    pdf.close()
    img = img.rotate(rng.uniform(-1.6, 1.6), resample=Image.BICUBIC, fillcolor=255)
    img = img.filter(ImageFilter.GaussianBlur(0.45))
    img = Image.blend(img, Image.effect_noise(img.size, 22), 0.07)
    rotation = 0
    if rng.random() < 0.05:
        rotation = rng.choice([90, 180])
        img = img.rotate(-rotation, expand=True, fillcolor=255)
    out = io.BytesIO()
    img.save(out, format="JPEG", quality=55)
    out.seek(0)
    return out, img.size, rotation


# ---------- documents -------------------------------------------------------
# Each builder returns (doc_type, label, pages, fields) where fields maps
# field name -> (value, page_in_doc 1-based) for the values this instance holds.

def boiler(rng, n=2):
    return [("p", rng.choice(BOILER)) for _ in range(n)]


def loan_application(ctx, rng, version):
    old = ctx["old_form"]
    amount = ctx["initial_amount"] if version == "initial" else ctx["final_amount"]
    app_date = ctx["app_date"] if version == "initial" else ctx["final_app_date"]
    b = ctx["borrower"]
    if old:
        form = "Freddie Mac Form 65 7/05 (rev.6/09)   Fannie Mae Form 1003 7/05 (rev.6/09)"
        foot = lambda i: f"Uniform Residential Loan Application   Fannie Mae Form 1003 7/05 (rev.6/09)   Page {i} of 5"
        p1 = [("title", "UNIFORM RESIDENTIAL LOAN APPLICATION"), ("sub", form),
              ("kv", [("Lender Case Number", ctx["loan_number"]), ("Date", d_short(app_date))]),
              ("h", "I. TYPE OF MORTGAGE AND TERMS OF LOAN"),
              ("table", ["Mortgage Applied for", "Amount", "Interest Rate", "No. of Months", "Amortization"],
               [["Conventional", money0(amount), f"{ctx['rate']:.3f}%", str(ctx["term"]), "Fixed Rate"]], None),
              ("h", "III. BORROWER INFORMATION"),
              ("kv", [("Borrower's Name", b), ("Social Security Number", f"XXX-XX-{ctx['ssn4']}"),
                      ("Home Phone", ctx["phone"]), ("Present Address", ctx["prior_address"]),
                      ("Marital Status", rng.choice(["Married", "Unmarried", "Separated"]))])] + boiler(rng, 1)
        p2 = [("h", "IV. EMPLOYMENT INFORMATION"),
              ("table", ["Name of Employer", "Position", "Yrs on Job", "Monthly Income"],
               [[ctx["employer"], "Manager", str(rng.randint(2, 14)), money(ctx["monthly_income"])]], None)] + boiler(rng)
        p3 = [("h", "VI. ASSETS AND LIABILITIES"),
              ("table", ["Description", "Institution", "Acct. No.", "Market Value"],
               [["Checking", ctx["bank"], f"****{rng.randint(1000, 9999)}", money(rng.uniform(3000, 40000))],
                ["Savings", ctx["bank"], f"****{rng.randint(1000, 9999)}", money(rng.uniform(5000, 90000))]], None),
              ("table", ["Liabilities", "Monthly Payment", "Unpaid Balance"],
               [["Auto loan", money(rng.uniform(250, 650)), money(rng.uniform(4000, 22000))],
                ["Credit card", money(rng.uniform(40, 200)), money(rng.uniform(500, 6000))]], None)]
        p4 = [("h", "VII. DETAILS OF TRANSACTION"),
              ("table", ["Item", "Amount"],
               [["a. Purchase price", money(ctx["price"])], ["e. Estimated closing costs", money(ctx["costs"])],
                ["j. Subordinate financing", money(0)],
                ["m. Loan amount (exclude PMI, MIP, Funding Fee financed)", money(amount)],
                ["p. Cash from/to Borrower", money(ctx["price"] + ctx["costs"] - amount)]], [330, 174])] + boiler(rng)
        amount_page = 1
    else:
        form = "Uniform Residential Loan Application   Freddie Mac Form 65   Fannie Mae Form 1003   Effective 1/2021"
        foot = lambda i: f"Uniform Residential Loan Application   Freddie Mac Form 65 / Fannie Mae Form 1003   Page {i} of 5"
        p1 = [("title", "Uniform Residential Loan Application"), ("sub", form),
              ("kv", [("Loan Number", ctx["loan_number"]), ("Application Date", d_long(app_date))]),
              ("h", "Section 1: Borrower Information"),
              ("kv", [("Name (First, Middle, Last)", b), ("Social Security Number", f"XXX-XX-{ctx['ssn4']}"),
                      ("Citizenship", "U.S. Citizen"), ("Current Address", ctx["prior_address"]),
                      ("Phone", ctx["phone"])])] + boiler(rng, 1)
        p2 = [("h", "Section 2: Financial Information - Assets and Liabilities"),
              ("table", ["Account Type", "Financial Institution", "Account Number", "Cash or Market Value"],
               [["Checking", ctx["bank"], f"****{rng.randint(1000, 9999)}", money(rng.uniform(3000, 40000))],
                ["Savings", ctx["bank"], f"****{rng.randint(1000, 9999)}", money(rng.uniform(5000, 90000))],
                ["Retirement", "Fidelity", f"****{rng.randint(1000, 9999)}", money(rng.uniform(20000, 200000))]], None)]
        p3 = [("h", "Section 1b: Current Employment and Income"),
              ("table", ["Employer", "Position", "Start Date", "Gross Monthly Income"],
               [[ctx["employer"], "Manager", d_short(app_date - dt.timedelta(days=rng.randint(900, 4000))),
                 money(ctx["monthly_income"])]], None)] + boiler(rng)
        p4 = [("h", "Section 4: Loan and Property Information"),
              ("kv", [("Loan Amount", money0(amount)), ("Loan Purpose", "Purchase"),
                      ("Property Address", ctx["street"]), ("City", ctx["city"]), ("State", ctx["state"]),
                      ("ZIP", ctx["zip"]), ("Occupancy", "Primary Residence")]),
              ("h", "4b. Other New Mortgage Loans on the Property"),
              ("table", ["Creditor Name", "Lien Type", "Monthly Payment", "Credit Limit"],
               [[ctx["bank"], "Subordinate HELOC", money(rng.uniform(80, 300)), money0(rng.choice([25000, 40000, 50000]))]], None)]
        amount_page = 4
    p5 = [("h", "Declarations" if not old else "VIII. DECLARATIONS"),
          ("p", "Will you occupy the property as your primary residence? Yes. Are there any outstanding judgments against you? No."),
          ("h", "Acknowledgments and Agreements" if not old else "IX. ACKNOWLEDGEMENT AND AGREEMENT")] + boiler(rng) + [("sig", b)]
    pages = [{"ops": ops, "footer": foot(i + 1)} for i, ops in enumerate([p1, p2, p3, p4, p5])]
    fields = {"loan_number": (ctx["loan_number"], 1), "borrower_name": (b, 1),
              "application_date": (app_date.isoformat(), 1), "requested_loan_amount": (f"{amount:.2f}", amount_page)}
    return "loan_application", version, pages, fields


def promissory_note(ctx, rng):
    foot = lambda i: f"MULTISTATE FIXED RATE NOTE - Single Family - UNIFORM INSTRUMENT   Form 3200 1/01   (page {i} of 3)"
    p1 = [("title", "NOTE"),
          ("kv", [("Loan Number", ctx["loan_number"]), ("Date", d_long(ctx["closing_date"])),
                  ("City, State", f"{ctx['city']}, {ctx['state']}"),
                  ("Property Address", f"{ctx['street']}, {ctx['city']}, {ctx['state']} {ctx['zip']}")]),
          ("h", "1. BORROWER'S PROMISE TO PAY"),
          ("p", f"In return for a loan that I have received, I promise to pay U.S. {money(ctx['final_amount'])} "
                f"(this amount is called \"Principal\"), plus interest, to the order of the Lender. "
                f"The Lender is {ctx['lender']}. I will make all payments under this Note in the form of cash, check or money order."),
          ("h", "2. INTEREST"),
          ("p", f"Interest will be charged on unpaid principal until the full amount of Principal has been paid. "
                f"I will pay interest at a yearly rate of {ctx['rate']:.3f}%."),
          ("h", "3. PAYMENTS"),
          ("p", f"I will make my monthly payment on the first day of each month beginning on {d_long(ctx['first_payment'])}. "
                f"I will make these payments every month for {ctx['term']} months until I have paid all of the principal "
                f"and interest. My monthly payment will be in the amount of U.S. {money(ctx['pmt'])}.")]
    p2 = [("h", "4. BORROWER'S RIGHT TO PREPAY"), ("p", BOILER[0]), ("h", "5. LOAN CHARGES"), ("p", BOILER[5]),
          ("h", "6. BORROWER'S FAILURE TO PAY AS REQUIRED"),
          ("p", "If the Note Holder has not received the full amount of any monthly payment by the end of 15 calendar days "
                "after the date it is due, I will pay a late charge to the Note Holder of 5.000% of my overdue payment.")]
    p3 = [("h", "7. GIVING OF NOTICES"), ("p", BOILER[4]), ("h", "8. OBLIGATIONS OF PERSONS UNDER THIS NOTE"), ("p", BOILER[1]),
          ("p", "WITNESS THE HAND(S) AND SEAL(S) OF THE UNDERSIGNED."), ("sig", ctx["borrower"])]
    pages = [{"ops": ops, "footer": foot(i + 1)} for i, ops in enumerate([p1, p2, p3])]
    fields = {"note_amount": (f"{ctx['final_amount']:.2f}", 1), "note_rate": (f"{ctx['rate']:.3f}", 1),
              "term_months": (str(ctx["term"]), 1), "first_payment_date": (ctx["first_payment"].isoformat(), 1)}
    return "promissory_note", "only", pages, fields


def closing_disclosure(ctx, rng, version):
    issued = ctx["closing_date"] - dt.timedelta(days=4) if version == "initial" else ctx["closing_date"]
    cash = ctx["cash_initial_cd"] if version == "initial" else ctx["cash_to_close"]
    le_cash = ctx["cash_le"]
    foot = lambda i: f"CLOSING DISCLOSURE   PAGE {i} OF 5   LOAN ID # {ctx['loan_number']}"
    p1 = [("title", "Closing Disclosure"),
          ("sub", "This form is a statement of final loan terms and closing costs. Compare this document with your Loan Estimate."),
          ("table", ["Closing Information", ""],
           [["Date Issued", d_short(issued)], ["Closing Date", d_short(ctx["closing_date"])],
            ["Disbursement Date", d_short(ctx["closing_date"] + dt.timedelta(days=1))],
            ["Settlement Agent", "Westgate Title & Escrow"],
            ["Property", f"{ctx['street']}, {ctx['city']}, {ctx['state']}"]], [160, 344]),
          ("table", ["Loan Terms", "", "Can this amount increase after closing?"],
           [["Loan Amount", money0(ctx["final_amount"]), "NO"], ["Interest Rate", f"{ctx['rate']:.3f} %", "NO"],
            ["Monthly Principal & Interest", money(ctx["pmt"]), "NO"]], [160, 140, 204])]
    p2 = [("h", "Closing Cost Details"),
          ("table", ["Loan Costs", "Borrower-Paid At Closing", "Before Closing", "Seller-Paid"],
           [["A. Origination Charges", money(rng.uniform(900, 2500)), money(0), money(0)],
            ["B. Services Borrower Did Not Shop For", money(rng.uniform(400, 1200)), money(rng.uniform(0, 600)), money(0)],
            ["C. Services Borrower Did Shop For", money(rng.uniform(800, 2200)), money(0), money(0)],
            ["E. Taxes and Other Government Fees", money(rng.uniform(100, 900)), money(0), money(rng.uniform(0, 800))],
            ["F. Prepaids", money(rng.uniform(600, 2400)), money(0), money(0)],
            ["J. TOTAL CLOSING COSTS", money(ctx["costs"]), money(rng.uniform(0, 600)), money(rng.uniform(0, 900))]], None)]
    p3 = [("h", "Calculating Cash to Close"),
          ("sub", "Use this table to see what has changed from your Loan Estimate."),
          ("table", ["", "Loan Estimate", "Final", "Did this change?"],
           [["Total Closing Costs (J)", money(ctx["costs"] * 0.97), money(ctx["costs"]), "YES"],
            ["Closing Costs Paid Before Closing", money(0), money(-rng.uniform(300, 700)), "YES"],
            ["Closing Costs Financed", money(0), money(0), "NO"],
            ["Down Payment/Funds from Borrower", money(ctx["price"] - ctx["final_amount"]),
             money(ctx["price"] - ctx["final_amount"]), "NO"],
            ["Deposit", money(-ctx["deposit"]), money(-ctx["deposit"]), "NO"],
            ["Seller Credits", money(0), money(-rng.uniform(0, 1500)), "YES"],
            ["Adjustments and Other Credits", money(0), money(rng.uniform(-400, 400)), "YES"],
            ["Cash to Close", money(le_cash), money(cash), "YES"]], [180, 108, 108, 108])] + boiler(rng, 1)
    p4 = [("h", "Additional Information About This Loan"), ("h", "Loan Disclosures")] + boiler(rng, 3)
    p5 = [("h", "Loan Calculations"),
          ("table", ["Item", "Amount"],
           [["Total of Payments", money(ctx["pmt"] * ctx["term"])], ["Finance Charge", money(ctx["pmt"] * ctx["term"] - ctx["final_amount"])],
            ["Amount Financed", money(ctx["final_amount"] - ctx["costs"] * 0.3)]], [300, 204]),
          ("h", "Contact Information"),
          ("table", ["", "Lender", "Settlement Agent"], [["Name", ctx["lender"], "Westgate Title & Escrow"]], None)]
    pages = [{"ops": ops, "footer": foot(i + 1)} for i, ops in enumerate([p1, p2, p3, p4, p5])]
    fields = {"date_issued": (issued.isoformat(), 1), "closing_date": (ctx["closing_date"].isoformat(), 1),
              "cash_to_close": (f"{cash:.2f}", 3)}
    return "closing_disclosure", version, pages, fields


def appraisal(ctx, rng):
    foot = lambda i: f"Uniform Residential Appraisal Report   Freddie Mac Form 70 March 2005   Fannie Mae Form 1004   Page {i} of 6"
    av = ctx["appraised_value"]
    comps = [av * rng.uniform(0.93, 1.08) for _ in range(3)]
    p1 = [("title", "Uniform Residential Appraisal Report"), ("sub", f"File # {rng.randint(100000, 999999)}"),
          ("table", ["Subject", ""],
           [["Property Address", ctx["street"]], ["City", ctx["city"]], ["State", ctx["state"]],
            ["Zip Code", ctx["zip"]], ["Borrower", ctx["borrower"]], ["Lender/Client", ctx["lender"]]], [160, 344]),
          ("h", "Neighborhood"),
          ("p", "Neighborhood boundaries are defined by major arterials. Present land use is predominantly one-unit residential, "
                "with stable values and a balanced supply. Marketing time is typically under three months.")]
    p2 = [("h", "Sales Comparison Approach"),
          ("table", ["Feature", "Subject", "Comparable 1", "Comparable 2", "Comparable 3"],
           [["Sale Price", money0(ctx["price"]), money0(comps[0]), money0(comps[1]), money0(comps[2])],
            ["Gross Living Area", f"{rng.randint(1300, 3200)} sf", f"{rng.randint(1300, 3200)} sf",
             f"{rng.randint(1300, 3200)} sf", f"{rng.randint(1300, 3200)} sf"],
            ["Net Adjustment", "", money0(av - comps[0]), money0(av - comps[1]), money0(av - comps[2])],
            ["Adjusted Sale Price", "", money0(av * 1.004), money0(av * 0.998), money0(av * 1.001)]], None),
          ("h", "Reconciliation"),
          ("table", ["Approach", "Indicated Value"],
           [["Sales Comparison Approach", money0(av)], ["Cost Approach (if developed)", money0(av * rng.uniform(1.02, 1.09))],
            ["Income Approach (if developed)", "N/A"]], [300, 204]),
          ("p", f"Based on a complete visual inspection of the interior and exterior areas of the subject property, my (our) "
                f"opinion of the market value, as defined, of the real property that is the subject of this report is "
                f"{money0(av)}, as of {d_short(ctx['final_app_date'])}.")]
    p3 = [("h", "Cost Approach to Value"),
          ("table", ["Item", "Amount"], [["Opinion of Site Value", money0(av * 0.28)], ["Dwelling", money0(av * 0.75)],
                                         ["Less Physical Depreciation", money0(-av * 0.05)]], [300, 204])] + boiler(rng)
    p4 = [("h", "Appraiser's Certification")] + boiler(rng, 3)
    p5 = [("h", "Subject Photo Page"), ("p", "[Photo: Front of Subject]   [Photo: Rear of Subject]   [Photo: Street Scene]")]
    p6 = [("h", "Building Sketch"), ("p", "[Sketch: floor plan with gross living area calculations]")] + boiler(rng, 1)
    pages = [{"ops": ops, "footer": foot(i + 1)} for i, ops in enumerate([p1, p2, p3, p4, p5, p6])]
    fields = {"property_state": (ctx["state"], 1), "appraised_value": (f"{av:.2f}", 2)}
    return "appraisal", "only", pages, fields


def deed_of_trust(ctx, rng):
    n = 6
    foot = lambda i: f"MULTISTATE - Single Family - Fannie Mae/Freddie Mac UNIFORM INSTRUMENT   Form 3005 1/01   Page {i} of {n}"
    pages = []
    for i in range(n):
        ops = []
        if i == 0:
            ops += [("title", "DEED OF TRUST"), ("h", "DEFINITIONS"),
                    ("p", f"(E) \"Note\" means the promissory note signed by Borrower. The Note states that Borrower owes Lender "
                          f"U.S. {money(ctx['final_amount'])} plus interest."),
                    ("p", f"(C) \"Trustee\" is Westgate Title & Escrow. (D) \"Lender\" is {ctx['lender']}.")]
        else:
            ops += [("h", f"UNIFORM COVENANTS. {i + 1}.")]
        ops += boiler(rng, 3)
        if i == n - 1:
            ops += [("sig", ctx["borrower"])]
        pages.append({"ops": ops, "footer": foot(i + 1)})
    return "deed_of_trust", "only", pages, {}


def bank_statement(ctx, rng, month):
    pages = []
    bal = rng.uniform(4000, 30000)
    for i in range(3):
        rows = []
        for _ in range(9):
            amt = rng.uniform(-900, 1400)
            bal += amt
            rows.append([d_short(month + dt.timedelta(days=rng.randint(0, 27))),
                         rng.choice(["ACH DEPOSIT PAYROLL", "POS PURCHASE", "ONLINE TRANSFER", "UTILITY PAYMENT", "ATM WITHDRAWAL"]),
                         money(amt), money(bal)])
        ops = ([("title", ctx["bank"]), ("sub", f"Statement Period {month:%B %Y}   Account ****{ctx['acct4']}")] if i == 0 else
               [("h", f"Account Activity (continued)   {month:%B %Y}")])
        ops += [("table", ["Date", "Description", "Amount", "Balance"], rows, [80, 230, 97, 97])]
        pages.append({"ops": ops, "footer": f"{ctx['bank']}   Page {i + 1} of 3"})
    return "bank_statement", "only", pages, {}


def income_document(ctx, rng, kind):
    if kind == "paystub":
        ops = [("title", ctx["employer"]), ("sub", "Earnings Statement"),
               ("table", ["Earnings", "Rate", "Hours", "Current", "YTD"],
                [["Regular", money(ctx["monthly_income"] / 173), "86.67", money(ctx["monthly_income"] / 2), money(ctx["monthly_income"] * 5)],
                 ["Federal Tax", "", "", money(-ctx["monthly_income"] * 0.06), money(-ctx["monthly_income"] * 0.6)]], None)]
        return "income_document", "paystub", [{"ops": ops, "footer": None}], {}
    if kind == "w2":
        ops = [("title", "Form W-2 Wage and Tax Statement"),
               ("kv", [("Employer", ctx["employer"]), ("Employee", ctx["borrower"]),
                       ("1 Wages, tips, other compensation", money(ctx["monthly_income"] * 12)),
                       ("2 Federal income tax withheld", money(ctx["monthly_income"] * 1.3))])]
        return "income_document", "w2", [{"ops": ops, "footer": "Form W-2   Copy B   To Be Filed With Employee's FEDERAL Tax Return"}], {}
    p1 = [("title", "Form 1040 U.S. Individual Income Tax Return"),
          ("kv", [("Your first name and middle initial / Last name", ctx["borrower"]),
                  ("1a Total amount from Form(s) W-2", money(ctx["monthly_income"] * 12)),
                  ("11 Adjusted gross income", money(ctx["monthly_income"] * 11.6))])] + boiler(rng, 1)
    p2 = [("h", "Form 1040 (continued)"), ("kv", [("24 Total tax", money(ctx["monthly_income"] * 1.2))])] + boiler(rng, 1)
    return "income_document", "1040", [{"ops": p1, "footer": "Form 1040   Page 1"}, {"ops": p2, "footer": "Form 1040   Page 2"}], {}


def credit_report(ctx, rng):
    pages = []
    for i in range(3):
        rows = [[rng.choice(["AUTO FINANCE", "BANKCARD", "STUDENT LOAN", "RETAIL CARD"]), f"****{rng.randint(1000, 9999)}",
                 money(rng.uniform(500, 25000)), money(rng.uniform(20, 600)), rng.choice(["Current", "Current", "30 days late"])]
                for _ in range(7)]
        ops = ([("title", "Tri-Merge Credit Report"), ("kv", [("Applicant", ctx["borrower"]), ("Scores", f"{rng.randint(640, 800)} / {rng.randint(640, 800)} / {rng.randint(640, 800)}")])]
               if i == 0 else [("h", "Tradelines (continued)")])
        ops += [("table", ["Creditor", "Account", "Balance", "Payment", "Status"], rows, None)]
        pages.append({"ops": ops, "footer": f"Credit Report   Page {i + 1} of 3"})
    return "credit_report", "only", pages, {}


def other_doc(ctx, rng):
    kind = rng.choice(["letter", "letter", "privacy", "cancel", "title", "flood", "servicing"])
    if kind == "letter":
        ops = [("p", d_long(ctx["app_date"] + dt.timedelta(days=rng.randint(1, 40)))),
               ("p", f"Dear {ctx['borrower']},"),
               ("p", rng.choice(["Thank you for choosing us for your home financing. We have received your documents and your file is in underwriting.",
                                 "Please provide the most recent two months of bank statements and a signed letter explaining the deposit noted below.",
                                 "Your homeowners insurance declaration page has been received. No further action is needed at this time."])),
               ("p", "Sincerely,"), ("p", f"Loan Processing Team, {ctx['lender']}")]
        return "other", "letter", [{"ops": ops, "footer": None}], {}
    if kind == "privacy":
        pages = [{"ops": [("title", "FACTS: What does this lender do with your personal information?")] + boiler(rng, 4), "footer": "Privacy Notice   Page 1 of 2"},
                 {"ops": [("h", "Questions?")] + boiler(rng, 3), "footer": "Privacy Notice   Page 2 of 2"}]
        return "other", "privacy", pages, {}
    if kind == "cancel":
        return "other", "cancel", [{"ops": [("title", "NOTICE OF RIGHT TO CANCEL")] + boiler(rng, 4), "footer": None}], {}
    if kind == "title":
        pages = [{"ops": [("title", "Commitment for Title Insurance"), ("h", f"Schedule {s}")] + boiler(rng, 3),
                  "footer": f"Title Commitment   Page {i + 1} of 3"} for i, s in enumerate(["A", "B-I", "B-II"])]
        return "other", "title", pages, {}
    if kind == "flood":
        ops = [("title", "Standard Flood Hazard Determination Form"),
               ("kv", [("Flood Zone", rng.choice(["X", "AE", "X500"])), ("Community", ctx["city"])])] + boiler(rng, 1)
        return "other", "flood", [{"ops": ops, "footer": "FEMA Form 086-0-32"}], {}
    ops = [("title", "Notice of Servicing Transfer")] + boiler(rng, 3)
    return "other", "servicing", [{"ops": ops, "footer": None}], {}


def make_context(pid, rng):
    state, city, zipc = rng.choice(PLACES)
    app_date = dt.date(2013, 1, 1) + dt.timedelta(days=rng.randint(0, 365 * 9))
    final_app_date = app_date + dt.timedelta(days=rng.randint(25, 45))
    closing = final_app_date + dt.timedelta(days=rng.randint(2, 12))
    m = closing.month + 2  # first payment: the first day of the second month after closing
    first_pay = dt.date(closing.year + (m - 1) // 12, (m - 1) % 12 + 1, 1)
    price = round(rng.uniform(260000, 880000), -3)
    av = round(price * rng.uniform(0.99, 1.06), -3)
    initial = round(price * rng.uniform(0.72, 0.9), -2)
    final = round(initial * rng.uniform(0.94, 1.05), -2)
    rate = rng.choice([3.25, 3.5, 3.625, 3.875, 4.125, 4.5, 4.75, 5.25, 5.875, 6.125, 6.5])
    term = rng.choice([360, 360, 360, 240, 180])
    r = rate / 1200
    pmt = final * r / (1 - (1 + r) ** -term)
    costs = rng.uniform(6000, 16000)
    deposit = round(rng.uniform(5000, 20000), -2)
    cash = price - final + costs - deposit - rng.uniform(0, 1500)
    return {
        "pid": pid, "borrower": f"{rng.choice(FIRST)} {rng.choice(LAST)}",
        "loan_number": f"{rng.randint(10, 99)}-{rng.randint(1000000, 9999999)}",
        "state": state, "city": city, "zip": zipc, "street": f"{rng.randint(100, 9999)} {rng.choice(STREETS)}",
        "prior_address": f"{rng.randint(100, 9999)} {rng.choice(STREETS)}, {city}, {state}",
        "phone": f"({rng.randint(200, 989)}) 555-{rng.randint(1000, 9999)}", "ssn4": rng.randint(1000, 9999),
        "acct4": rng.randint(1000, 9999), "lender": rng.choice(LENDERS), "bank": rng.choice(BANKS),
        "employer": rng.choice(EMPLOYERS), "monthly_income": round(rng.uniform(6000, 19000), -1),
        "app_date": app_date, "final_app_date": final_app_date, "closing_date": closing, "first_payment": first_pay,
        "price": price, "appraised_value": av, "initial_amount": initial, "final_amount": final,
        "rate": rate, "term": term, "pmt": pmt, "costs": costs, "deposit": deposit,
        "cash_to_close": round(cash, 2), "cash_initial_cd": round(cash + rng.uniform(300, 2500), 2),
        "cash_le": round(cash + rng.uniform(-3000, 3000), 2), "old_form": app_date.year < 2018,
        "two_cds": rng.random() < 0.5,
    }


def build_packet(pid, rng):
    ctx = make_context(pid, rng)
    docs = [credit_report(ctx, rng),
            income_document(ctx, rng, "paystub"), income_document(ctx, rng, "paystub"),
            income_document(ctx, rng, "w2"), income_document(ctx, rng, "1040"),
            bank_statement(ctx, rng, dt.date(ctx["app_date"].year, ctx["app_date"].month, 1)),
            bank_statement(ctx, rng, dt.date(ctx["app_date"].year, ctx["app_date"].month, 1) - dt.timedelta(days=28)),
            appraisal(ctx, rng)]
    docs += [other_doc(ctx, rng) for _ in range(rng.randint(4, 8))]
    rng.shuffle(docs)
    closing = [loan_application(ctx, rng, "final")]
    if ctx["two_cds"]:
        closing.append(closing_disclosure(ctx, rng, "initial"))
    closing += [promissory_note(ctx, rng), deed_of_trust(ctx, rng), closing_disclosure(ctx, rng, "final")]
    closing += [other_doc(ctx, rng) for _ in range(rng.randint(1, 3))]
    # The initial application opens the packet; the closing package comes last, as in a real file.
    docs = [loan_application(ctx, rng, "initial")] + docs + closing

    # Governing instance per document type
    governing = {"loan_application": "initial", "closing_disclosure": "final"}

    buf = io.BytesIO()
    c = canvas.Canvas(buf, pagesize=letter)
    gt_pages, gt_fields = [], []
    page_idx = 0
    for doc_id, (doc_type, label, pages, fields) in enumerate(docs):
        scanned = rng.random() < 0.4
        is_gov = governing.get(doc_type, label) == label
        field_pages = {}
        for field, (value, p_in_doc) in fields.items():
            field_pages.setdefault(p_in_doc, []).append(field)
            if is_gov and field not in ("application_date", "date_issued"):
                gt_fields.append((pid, field, value, doc_type, page_idx + p_in_doc - 1))
        for i, page in enumerate(pages):
            rotation = 0
            if scanned:
                img, (iw, ih), rotation = scanned_image(page, rng)
                c.setPageSize((W, H) if iw < ih else (H, W))
                pw, ph = (W, H) if iw < ih else (H, W)
                c.drawImage(ImageReader(img), 0, 0, pw, ph)
                c.showPage(); c.setPageSize(letter)
            else:
                draw_page(c, page); c.showPage()
            has_tables = any(op[0] == "table" for op in page["ops"])
            holds = [f for f in field_pages.get(i + 1, []) if f not in ("application_date", "date_issued")]
            gt_pages.append((pid, page_idx, doc_id, doc_type, label, i + 1, len(pages), i == 0, scanned, rotation,
                             has_tables, bool(holds) and is_gov, bool(field_pages.get(i + 1)), ",".join(holds) if is_gov else ""))
            page_idx += 1
    c.save()
    return buf.getvalue(), gt_pages, gt_fields


def run(session, n_packets, seed):
    all_pages, all_fields = [], []
    for pid in range(1, n_packets + 1):
        rng = random.Random(seed * 1000 + pid)
        data, gt_pages, gt_fields = build_packet(pid, rng)
        session.file.put_stream(io.BytesIO(data), f"{STAGE}/packet_{pid:03d}.pdf", auto_compress=False, overwrite=True)
        all_pages += gt_pages
        all_fields += gt_fields
    session.create_dataframe(all_pages, schema=[
        "PACKET_ID", "PAGE_IDX", "DOC_ID", "DOC_TYPE", "DOC_LABEL", "PAGE_IN_DOC", "DOC_PAGES", "STARTS_DOCUMENT",
        "IS_SCANNED", "ROTATION", "HAS_TABLES", "HOLDS_GOVERNING_FIELD", "IS_FIELD_PAGE_ANY_INSTANCE", "FIELDS_ON_PAGE",
    ]).write.mode("overwrite").save_as_table("DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.GT_PAGES")
    session.create_dataframe(all_fields, schema=["PACKET_ID", "FIELD", "VALUE", "DOC_TYPE", "PAGE_IDX"]) \
        .write.mode("overwrite").save_as_table("DOCUMENT_TRIAGE_DECISION_DEMO.EVAL.GT_FIELDS")
    return f"{n_packets} packets, {len(all_pages)} pages, {len(all_fields)} answer-key fields"
$$;

CALL RAW.GENERATE_PACKETS(12, 7);
ALTER STAGE RAW.PACKETS_STAGE REFRESH;

-- One row per packet file.
CREATE OR REPLACE TABLE RAW.PACKETS AS
SELECT TO_NUMBER(REGEXP_SUBSTR(relative_path, '\\d+')) AS packet_id, relative_path, size, last_modified
FROM DIRECTORY(@RAW.PACKETS_STAGE)
WHERE relative_path ILIKE 'packet_%.pdf';

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. FEATURE OBJECTS
-- ─────────────────────────────────────────────────────────────────────────────

-- Read the embedded text layer of every page with pypdf (warehouse compute only, no
-- AI credits). Scanned pages come back empty, which is how the notebook finds them.
CREATE OR REPLACE FUNCTION RAW.PAGE_TEXT(FILE_URL STRING)
RETURNS TABLE (PAGE_IDX INT, PAGE_COUNT INT, TEXT STRING, CHARS INT)
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python', 'pypdf')
HANDLER = 'PageText'
AS
$$
import io

from pypdf import PdfReader
from snowflake.snowpark.files import SnowflakeFile


class PageText:
    def process(self, file_url):
        with SnowflakeFile.open(file_url, "rb") as f:
            reader = PdfReader(io.BytesIO(f.read()))
        n = len(reader.pages)
        for i, page in enumerate(reader.pages):
            text = (page.extract_text() or "").strip()
            yield (i, n, text, len(text))
$$;

-- Page log: one row per packet and page with a status per pass. The notebook MERGEs
-- into it, so a re-run only redoes the rows that are not done.
CREATE OR REPLACE TABLE PIPELINE.PAGE_LOG (
  packet_id INT, page_idx INT, text_source STRING, status STRING, updated_at TIMESTAMP_NTZ
);

-- Step metrics: what each step processed and what it should bill at the rate card
-- (pages, tokens, warehouse time, estimated credits). The query id joins to the
-- ACCOUNT_USAGE Cortex usage views for the billed figure once those land.
CREATE OR REPLACE TABLE PIPELINE.STEP_METRICS (
  route STRING, step STRING, query_id STRING, pages_in INT, units_billed FLOAT, unit STRING,
  input_tokens FLOAT, output_tokens FLOAT, wh_seconds FLOAT,
  est_ai_credits FLOAT, est_platform_credits FLOAT, recorded_at TIMESTAMP_NTZ
);

-- Quick confirmation
SELECT (SELECT COUNT(*) FROM RAW.PACKETS) AS packets,
       (SELECT COUNT(*) FROM EVAL.GT_PAGES) AS pages,
       (SELECT ROUND(AVG(IFF(is_scanned, 1, 0)), 2) FROM EVAL.GT_PAGES) AS scanned_share,
       (SELECT COUNT(*) FROM EVAL.GT_FIELDS) AS answer_key_fields;

-- ─────────────────────────────────────────────────────────────────────────────
-- Setup complete. Open lab/document-triage-decision-lab.ipynb (or ./demo.sh build).
-- ─────────────────────────────────────────────────────────────────────────────
