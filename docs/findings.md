# Investigation log | Olist

Status: to be completed after running the Olist source. Do not substitute demo results.

- Source URL, license, version, download date, input hashes, row counts and purchase-date range:
- Commit used for this run, scope definition and reason counts:
- What changed compared with the synthetic example?

## Finding 1 | Which joins inflate the payment figure?

Compare the same basket. Report recorded payments, naive payments, rate and affected order count. Which item count contributes the most BRL? Explain one order with a hand calculation and show the relevant SQL.

## Finding 2 | Does the net gap hide differences?

Tabulate orders above and below expected amounts, net and absolute differences. Document unavailable evidence. If no gaps appear, report zero and use the labeled demo to explain the risk.

## Finding 3 | What is outside the denominator?

Report missing items, missing payments, missing both and non-delivered statuses separately. Identify what additional provider or settlement data would be needed to close a case.

## Controls and recommendations

For each finding, state the observation, supporting metric, query or screenshot, remaining uncertainty, proposed owner, action and next validation step. Avoid unverified claims about savings.

## Verification

- [ ] Reproduce from a clean checkout and compare the two runs.
- [ ] Reconcile the full period and one selected month to SQL.
- [ ] Confirm one order manually with raw item and payment rows.
- [ ] Add public-safe screenshots, replace this draft status and link the finished findings from README.
