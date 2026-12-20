# Reproducing the estimates

The measured quantity is the change in **reported account quota per million locally logged tokens**. Each estimate describes one provider, quota window and observation period. A percentage point (pp) is a difference between two percentages. The source of truth for token volume is the local usage record. The source of truth for quota is the provider reading.

These sources have different scopes. [OpenAI lists factors that can affect Codex usage](https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan), including model, reasoning, speed, tools, context and other products sharing an allowance. Local counts cannot identify a provider's internal weights, charges in another client or a policy change. A difference between halves is descriptive. It cannot establish a discontinuity at 50%, an overcharge or intent.

## Observation rules

1. Sort events by timestamp after selecting the provider and window. Count each logged usage increment once under the [source-specific deduplication rules](../README.md#local-data). Merge observations within a millisecond before assigning the endpoint. A quota record with an unchanged cumulative token count still supplies a reading. An initial cumulative balance never becomes a new usage increment.
2. Use KST clock hours. Let `s` and `e` be the opening and closing reading times. Carry the preceding reading forward if it is at most 30 minutes old and no deadline break, conflicting baseline or earlier unmatched tail prevents it. Otherwise start at the first reading in this hour. A second timestamp is necessary. The 30-minute limit and 90-second deadline tolerance are analysis choices.
3. Count local tokens in this hour whose timestamps satisfy **s < time ≤ e**. This convention treats the reading as a snapshot after events with that timestamp. It keeps adjacent intervals disjoint. Simultaneous activity at the baseline is excluded. Activity after the final reading is excluded. In an eligible hour, `matched_tokens = total - unpaired`. Of the unpaired tokens, `prefix` came at or before the opening reading. Latency between a task and its reported effect remains unknown.
4. Omit single observations, missing or expired deadlines, conflicting same-time readings, invalid token components, intervals beginning at the 100% cap, negative net changes, hours with an internal gap over 30 minutes, and reset crossings. Require positive matched volume. Keep zero changes in the pool. The hourly view can show provisional results. Cycle and reset comparisons require closed hours. A scheduled reset can be discovered later than its deadline. A mid-hour reset excludes that hour.
5. A dip that recovers remains flagged. Compute net change from the endpoints, so a sequence of 40, 42, 41 and 42 contributes 2 pp. A second estimate excludes every hour with a dip. Concurrent sessions may report stale values. The size or direction of the resulting selection bias is unknown.
6. In the cycle analysis, assign by observed endpoints separately for 50 pp halves and 10 pp bands. An increase ending on a boundary belongs to the lower interval. A flat reading at the boundary belongs to the upper interval. Skip a crossing that would require splitting an hour, even if the endpoints differ by just 2 pp. This can preferentially omit high-volume hours. A partial cycle can reach only a few bands. Blank columns carry no estimate.

## Rates and comparison

For a set of eligible hours, let **T** be the sum of matched tokens and **P** the sum of the endpoint changes in pp.

| Quantity | Formula | Conditions |
| --- | --- | --- |
| Tokens per point | T / P | T > 0 and P > 0 |
| Quota per million tokens | 1,000,000 × P / T | T > 0 |
| Relative drain, B versus A | 100 × (Pᵦ Tₐ / (Pₐ Tᵦ) − 1) | Both rates positive |

A is the lower half or the interval before a reset. B is the upper half or the interval after it. The product of the first two metrics is one million where both exist. They express the same evidence. A 10% decrease in quota per million is equivalent to an 11.11% increase in tokens per point.

For example, consider 10 million tokens at 1 pp, 90 million at 3 pp and 20 million at 0 pp. The pooled estimate is 120 million / 4 = 30 million tokens per point. Averaging only the two defined hourly ratios would yield 20 million and discard the flat interval. Each comparison is calculated before display rounding.

The step chart is a separate diagnostic. It follows new high readings and records a step only when two consecutive observed advances end at adjacent whole percentages. The first increase establishes a starting time. The next increase closes the interval. Jumps, gaps, stale dips and missing steps limit coverage. Both charts use the same underlying logs and cannot serve as independent replication.

## Rounding sensitivity

Consider the explicit scenario that every reported endpoint differs from its latent value by at most 0.5 pp. Hold the sample selection, band assignment and token counts fixed. This is an assumption for stress testing. Providers can round, truncate, delay or batch readings differently.

Successive intervals sharing the same timestamp cancel the intermediate error in their sum. For example, (b − a) + (c − b) = c − a. Count the disjoint runs of linked endpoints as **k**. In a run, the two remaining errors can change the result by at most 1 pp in total. By the triangle inequality, the true pooled consumption under this scenario lies within the conservative bounds **L = max(0, P − k)** and **U = P + k**, assuming nonnegative total consumption.

The rate ratio increases with the second change and decreases with the first. The displayed outer bounds on relative drain are therefore

- Lower bound = 100 × (Lᵦ Tₐ / (Uₐ Tᵦ) − 1)
- Upper bound = 100 × (Uᵦ Tₐ / (Lₐ Tᵦ) − 1), unbounded if Lₐ = 0

The bounds may include unattainable combinations. They provide no probability or confidence level. They omit selection error, uncertain timestamps, actual band reassignment, model mix, shared use and missing logs. An interval containing zero leaves the direction unresolved under this check.

**Measurement checks** also repeats the contrast after separately excluding partial baselines, excluding hours with dips, and removing cached reads from the token denominator. Removing cache reads is a sensitivity analysis and assigns no provider-specific price. The app displays **Inconclusive** if the rounding range includes zero or a secondary contrast is missing, zero or of opposite sign. Even a stable sign only describes the selected observations.

The default cycle is the most recent one with positive measured change in both halves. The count of comparable cycles makes this selection visible. Hours within a cycle share endpoints, workload and account state. A valid prospective test would fix the threshold, workload, model, reasoning, speed, cache policy and observation rules in advance, isolate account activity and replicate across separate cycles. Treating every hour or percentage point as an independent trial would overstate the evidence.

## Verification

In **Quota analysis**, export **Hourly evidence** and **Usage bands** for the same provider, window and snapshot. The command-line equivalents for the default weekly Codex window are below. Keep the files private.

```sh
tusd --csv > hours.csv
tusd --curve > bands.csv
python3 tools/verify.py hours.csv bands.csv
python3 tools/verify.py hours.csv bands.csv --codex-home "${CODEX_HOME:-$HOME/.codex}"
```

The optional final command streams the original Codex logs and checks completed hours, reading endpoints and token components without using the app cache. It can take time on large archives. Differences from copied sessions, log rotation, in-place rewrites or changes between exports require investigation. The checker reports a discrepancy instead of fitting the logs to the export.

The Python checker uses rational arithmetic, the exported time boundaries and the hourly flags. It checks totals, rates, run counts, crossings, sensitivity contrasts and the rounding bounds. The allowed differences reflect the displayed precision. It cannot establish that the original logs include all activity or validate the provider's accounting. Run `make test` for synthetic tests of the native pipeline and a negative test that changes the exported denominator.
