# Upsell & Expansion FDE Module

Load this module whenever an external meeting (or its internal strategy prep) involves upselling
new capabilities, expanding scope, or replacing an incumbent vendor. Do not own commercial
closing alone — supply the quantitative proof, real unit economics, and technical-commercial
paths that turn price friction into joint problem-solving.

## 1. Real-log business impact & ROI breakeven (shareable)

When production logs are accessible (after checking existing recent analyses and passing the
dry-run confirmation gate), build the business case from the client's own data:

1. **Revenue / traffic share**: Share of total sessions and GMV touching the target surface —
   report both session-level and strict pre-conversion funnel attribution where possible.
2. **Efficiency gap**: Conversion rate and average order value for users of the target surface
   vs non-users, contrasted against low adoption or entry friction.
3. **Default-state leverage**: Share of users who never change the default sort/filter/state
   (high default ratio proves ranking/automation directly moves revenue).
4. **Segment polarization & bottlenecks**: Separate high-converting gems (immediate upside) from
   high-volume leaks (zero-hit, synonym mismatch, broad-term drop-off, high-friction entry).
5. **ROI breakeven table**: Translate measured baseline to monthly/annual volume across modest
   lift bands (e.g. `+1% / +3% / +5% / +10%`) against the proposed fee, and compute the exact
   breakeven lift (%) on both top-line and estimated gross-margin basis.
   - **Be transparent about bias**: Explicitly note seasonality or short windows and frame them
     as alignment points ("confirm annual baseline and agree on PoC pass criteria together").
6. **Bidirectional synergy with deployed foundation**: Show how existing data feeds and live
   surfaces multiply the new feature in both directions (new -> existing surface, and existing
   surface -> new entry point). Offer 1–2 domain-grounded micro-mocks when words are not enough.

## 2. Marginal infra cost & pricing floor (internal only — never share)

Estimate real unit economics from actual client scale and production architecture before the
call, and isolate every number inside `Internal only`:

- **Scale inputs**: Active item/record count, index/storage footprint, monthly request volume,
  average RPS, and peak/campaign RPS.
- **Component marginal cost**: Compare **shared multi-tenant marginal cost** vs **dedicated HA
  cost** across serving/search cluster, API compute, batch indexing/ML jobs, and LB/monitoring.
- **Commercial takeaway**: Distinguish infra cost from human/engineering/DS ops cost. When
  marginal infra is small, anchor external value on continuous learning and engineering support
  rather than "heavy infrastructure," and arm the account lead with realistic gross-margin
  floors, bundle headroom, and lightweight PoC feasibility. Never flash discounts early.

## 3. Five zero-base paths ("negotiation -> consultation")

When facing an incumbent buyout tool, tight budgets, or sticker shock, prepare 3–5 tailored
structural paths instead of arguing price head-on:

1. **TCO consolidation**: Offset net spend by retiring or consolidating overlapping monthly SaaS
   tools around the same surface, fixing multi-vendor UX fragmentation at the same time.
2. **Wallet shift (IT cost -> revenue investment)**: Reframe from system replacement (IT cost
   minimization) to revenue/CVR growth and merchandising workload reduction using log ROI math.
3. **Time-axis decoupling (PoC now -> next FY budget)**: Respect the client's fiscal year and
   budget cutoff; propose a low-touch, time-boxed A/B test or PoC in the current period to build
   internal approval evidence for next year's budget.
4. **Platform bundle / foundation extension**: Leverage already-connected data pipelines and
   engineering support to reduce setup cost and present a unified platform extension.
5. **Phased rollout & transparent ongoing value**: Preserve pricing discipline (e.g. fixed fee)
   while staging capability unlocks and explaining ongoing operational value transparently.

## 4. Role split, tactical jump-in & non-leading discovery

- **Baton pass**: When the account lead surfaces pricing and tension rises, step in from the
  technical side: (1) validate their reaction ("compared to a buyout, monthly naturally looks
  higher"), (2) lay out 2–3 paths neutrally and ask which fits their internal reality, (3) ground
  the discussion back in data impact and existing integration leverage.
- **Non-leading discovery questions**: Uncover (a) overlapping monthly tools/renewals, (b) next
  fiscal budget cutoff and required proof threshold, (c) internal champions/owners of the pain,
  and (d) hidden technical/ops friction — without revealing private internal reconnaissance.
- **Win condition & bridge**: Set 2–3 realistic takeaways for today (do not force premature price
  sign-off) and note how today's seeds connect to the next technical/demo touchpoint.

## 5. Optional shareable impact deck structure (6 slides)

Only after user approval, and strictly purged of `Internal only` figures:

1. **Real-log business impact** (3 KPI cards + traffic-vs-GMV share comparison + 1-line takeaway)
2. **Current gaps & bottlenecks** (top segment polarization + 3 structural leaks)
3. **ROI & breakeven sensitivity** (lift table + breakeven % + seasonality/alignment notes)
4. **Synergy mock 1** (new capability feeding existing surfaces)
5. **Synergy mock 2** (existing surfaces lifting adoption/conversion of the new capability)
6. **Co-design options** (2–3 rollout/budget paths + 3 items to align today)
