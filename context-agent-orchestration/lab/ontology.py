#!/usr/bin/env python3
"""Meridian Metrics: the governed definitions behind the contested questions, in the Business Ontology.

    python lab/ontology.py          # create or reuse the domain, terms, bindings and relationships
    python lab/ontology.py --drop   # delete the terms (teardown)

Partner sourcing (Q3) and the employee-ranking policy (Q4) are left out on purpose: they are the
long tail and the behavior gap that Cortex Sense (V3) and one instruction (V4) exist to fix.
Ontology search can take up to ~6 hours to index new terms, so the agents (V2_ONTOLOGY, V3, V4) also
read terms directly with SYSTEM$GET_ONTOLOGY_TERM. The ontology is the only place the definitions
live: the semantic view keeps both teams' metrics and no copy of the answer.
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sf import DB, Sf  # noqa: E402

DOMAIN = "Meridian Metrics"
SV = f"{DB}.SEMANTIC.SV_MERCHANT_INTELLIGENCE"
NODES = [
    dict(name="Active Merchant", itemKind="METRIC", bind=("METRIC", "MERCHANT_MONTHLY", "TRANSACTING_MERCHANTS"),
         synonyms=["active merchants", "active accounts", "monthly active merchants"],
         formula="COUNT(DISTINCT ACCOUNT_ID) WHERE TXN_COUNT > 0 AND NOT IS_TEST_ACCOUNT", source="CORE.FCT_MERCHANT_MONTHLY",
         description="A merchant is active in a period when it has at least one settled transaction in that period. "
                     "Dashboard logins and feature usage do not make a merchant active. Internal test accounts are excluded. "
                     "This is the company definition; the Product team's logged-in count is a different measure."),
    dict(name="Product Active Merchant", itemKind="METRIC", bind=("METRIC", "MERCHANT_MONTHLY", "LOGGED_IN_MERCHANTS"),
         synonyms=["logged-in merchants", "engaged merchants"],
         formula="COUNT(DISTINCT ACCOUNT_ID) WHERE DASHBOARD_LOGINS > 0 AND NOT IS_TEST_ACCOUNT", source="CORE.FCT_MERCHANT_MONTHLY",
         description="The Product team's engagement view: merchants who logged in to the dashboard. It is not Active Merchant; "
                     "report it only when logins or engagement are asked for by name."),
    dict(name="Net GMV", itemKind="METRIC", bind=("METRIC", "MERCHANT_MONTHLY", "NET_GMV"),
         synonyms=["GMV", "net merchandise value", "net sales volume"],
         formula="SUM(GROSS_GMV_USD - REFUNDS_USD - CHARGEBACKS_USD) WHERE NOT IS_TEST_ACCOUNT", source="CORE.FCT_MERCHANT_MONTHLY",
         description="Certified GMV: gross merchandise value minus refunds minus chargebacks, test accounts excluded. "
                     "GMV always means Net GMV. Gross GMV and the GMV snapshot draft table are not certified."),
    dict(name="Logo Churn", itemKind="METRIC", bind=("METRIC", "ACCOUNTS", "LOGO_CHURNED_MERCHANTS"),
         synonyms=["churn", "churned merchants", "lost merchants"],
         formula="COUNT(DISTINCT ACCOUNT_ID) WHERE CHURN_MONTH IN period AND NOT IS_TEST_ACCOUNT", source="CORE.DIM_ACCOUNT",
         description="Churned merchants are accounts that left the platform: their CHURN_MONTH (first month with no activity "
                     "after leaving) falls in the period. Revenue decline is not churn."),
    dict(name="Revenue Decline", itemKind="METRIC", bind=("METRIC", "MERCHANT_MONTHLY", "REVENUE_DECLINING_MERCHANTS"),
         synonyms=["revenue churn", "declining merchants"],
         formula="COUNT(DISTINCT ACCOUNT_ID) WHERE GMV_DECLINE_FLAG", source="CORE.FCT_MERCHANT_MONTHLY",
         description="Finance's revenue view: merchants whose net GMV fell below half of three months earlier. It is not churn; "
                     "report it only when revenue decline is asked for by name."),
    dict(name="Segment", itemKind="DIMENSION", bind=("DIMENSION", "ACCOUNTS", "SEGMENT"), synonyms=["merchant segment", "tier"],
         description="Enterprise, Mid-Market or SMB, assigned at signup from expected annual GMV."),
    dict(name="Test Account Exclusion", itemKind="POLICY", synonyms=["exclude test accounts", "sandbox accounts"],
         description="Accounts flagged IS_TEST_ACCOUNT (named 'TEST - Sandbox ...') are internal sandboxes. Exclude them from "
                     "every merchant metric: Active Merchant, Net GMV and Logo Churn."),
]
EDGES = [
    ("Active Merchant", "Product Active Merchant", "CUSTOM", "is not the same as"),
    ("Logo Churn", "Revenue Decline", "CUSTOM", "is not the same as"),
    ("Test Account Exclusion", "Active Merchant", "APPLIES_TO", None),
    ("Test Account Exclusion", "Net GMV", "APPLIES_TO", None),
    ("Test Account Exclusion", "Logo Churn", "APPLIES_TO", None),
    ("Segment", "Net GMV", "CLASSIFIES", None),
]


def term(c, name):
    t = c.scalar(f"SELECT SYSTEM$GET_ONTOLOGY_TERM('{DOMAIN}.{name}')", check=False)
    if isinstance(t, dict) or not t:
        return None
    try:
        t = json.loads(t)
    except ValueError:
        return None
    return t if t.get("status") == "ACTIVE" else None


def create(c):
    summary = c.scalar("SELECT SYSTEM$GET_ONTOLOGY_SUMMARY()", check=False)
    if isinstance(summary, dict):
        sys.exit("Business Ontology is not available in this account; V2_ONTOLOGY stays skipped.")
    domains = {d["name"]: d["domainId"] for d in json.loads(summary).get("domains", [])}
    if DOMAIN not in domains:
        r = json.loads(c.scalar(f"SELECT SYSTEM$CREATE_ONTOLOGY_DOMAIN('{DOMAIN}', 'Governed Meridian merchant metrics')"))
        domains[DOMAIN] = r["domainId"]
    print(f"• domain {DOMAIN} ({domains[DOMAIN]})")
    for n in NODES:
        existing = term(c, n["name"])
        if existing:
            term_id = existing.get("termId") or existing.get("id")
            print(f"    {n['name']}: exists; reusing it")
        else:
            t = {"name": n["name"], "domainId": str(domains[DOMAIN]), "itemKind": n["itemKind"], "sourceType": "MANUAL",
                 "description": n["description"], "synonyms": n["synonyms"]}
            if n["itemKind"] == "METRIC":
                t.update(formula=n["formula"], formulaSource=f"{DB}.{n['source']}")
            draft = json.loads(c.scalar(f"SELECT SYSTEM$DRAFT_ONTOLOGY_TERM($${json.dumps(t)}$$)"))
            term_id = draft.get("termId") or draft.get("id")
            c.scalar(f"SELECT SYSTEM$APPROVE_ONTOLOGY_TERM('{term_id}')")
            print(f"    {n['name']}: created ({n['itemKind']})")
        if n.get("bind") and term_id:
            # Re-runs add a binding a term is missing; an existing binding is reported and left as is.
            kind, entity, member = n["bind"]
            ref = {"refType": "SEMANTIC_VIEW", "fqn": SV, "subObjectType": kind, "entityQualifier": entity, "subObjectName": member}
            r = c.scalar(f"SELECT SYSTEM$CREATE_ONTOLOGY_ASSOCIATION('{term_id}', $${json.dumps(ref)}$$, 'RELATED_SEMANTIC_VIEW')", check=False)
            ok = not isinstance(r, dict) and '"error":true' not in str(r).replace(" ", "")
            print(f"      bound to {entity}.{member}: {'yes' if ok else 'already bound or failed: ' + str(r)[:100]}")
    for src, tgt, kind, label in EDGES:
        # A NULL label is rejected, so non-CUSTOM edges use the 3-argument form.
        extra = f", '{label}', 'MANUAL'" if label else ""
        r = c.scalar(f"SELECT SYSTEM$CREATE_ONTOLOGY_RELATIONSHIP('{DOMAIN}.{src}', '{DOMAIN}.{tgt}', '{kind}'{extra})", check=False)
        ok = not isinstance(r, dict) and '"error":true' not in str(r).replace(" ", "")
        print(f"    {src} -{kind}-> {tgt}: {'created' if ok else 'exists or failed: ' + str(r)[:120]}")


def drop(c):
    for n in NODES:
        r = c.scalar(f"SELECT SYSTEM$DELETE_ONTOLOGY_TERM('{DOMAIN}.{n['name']}')", check=False)
        print(f"    {n['name']}: {'deleted' if not isinstance(r, dict) else 'not found'}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--drop", action="store_true")
    p.add_argument("-c", "--connection", default=None)
    a = p.parse_args()
    c = Sf(a.connection)
    drop(c) if a.drop else create(c)


if __name__ == "__main__":
    main()
