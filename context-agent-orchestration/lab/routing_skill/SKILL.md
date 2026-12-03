---
name: meridian-routing
description: Routes Meridian Payments data questions to the right Snowflake specialist tool on the Meridian domain MCP server. Use for any question about merchants, GMV, pipeline, product adoption, partners or merchant health.
---

# Meridian routing skill (client side)

This is the "front door in the client" pattern: the Meridian domain MCP server exposes five
specialist tools, and this skill tells the client's model which one to call. It is what a Claude
deployment uses before the Snowflake profile takes over routing. Every rule here has to be kept
in step with the specialists by hand, in every client that hosts it.

## Tools
- `ask_merchant_intelligence`: merchants, net GMV, transactions, platform revenue, products run,
  certified active merchants, logo churn.
- `ask_gtm`: opportunities, open pipeline, bookings, win rate, campaigns.
- `ask_product_360`: feature usage and adoption.
- `ask_partner_360`: partners, referrals, partner-sourced deals (Accepted referral), partner apps.
- `ask_account_journey`: health score, journey stage, at-risk merchants with pipeline,
  multi-product merchants (only for questions that span domains for the same merchants).

## Rules
1. Call exactly one tool per independent part of the question.
2. Partner sourcing always goes to `ask_partner_360`, never `ask_gtm`.
3. "Active merchants" and "churn" go to `ask_merchant_intelligence` (certified definitions).
4. Rewrite follow-ups into a self-contained question with the time window carried over; the
   tools do not see the conversation.
5. Never join row-level results from two tools yourself. Use `ask_account_journey` or give each
   part separately.
6. If no tool covers the question, say so and do not call a tool.
