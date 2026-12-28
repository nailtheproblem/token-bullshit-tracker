# Reproducing the estimates

The measured quantity is the change in **reported account quota per million locally logged tokens**. Each estimate describes one provider, quota window and observation period. A percentage point (pp) is a difference between two percentages. The source of truth for token volume is the local usage record. The source of truth for quota is the provider reading.

These sources have different scopes. [OpenAI lists factors that can affect Codex usage](https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan), including model, reasoning, speed, tools, context and other products sharing an allowance. Local counts cannot identify a provider's internal weights, charges in another client or a policy change. A difference between halves is descriptive. It cannot establish a discontinuity at 50%, an overcharge or intent.

## Observation rules

1. Sort events by timestamp after selecting the provider and window. Count each logged usage increment once under the [source-specific deduplication rules](guide.md#local-data). Merge observations within a millisecond before assigning the endpoint. A quota record with an unchanged cumulative token count still supplies a reading. An initial cumulative balance never becomes a new usage increment.
   - For Codex, combine weekly and five-hour evidence independently across copies. A disagreement in a percentage or a spread of more than 90 seconds between concurrent deadlines breaks continuity only for the affected window. An unambiguous plan on one copy can fill a missing plan on the same increment.
   - Ignore a reading from an expired or superseded window while retaining its local token increment and any valid reading for the other window. The 90-second tolerance also covers late copies of the previous deadline. An early drop with a changed deadline retires the old deadline even if it is still in the future.
2. Use KST clock hours. Let `s` and `e` be the opening and closing reading times. Carry the preceding reading forward if it is at most 30 minutes old and no deadline break, conflicting baseline or earlier unmatched tail prevents it. Otherwise start at the first reading in this hour. A second timestamp is necessary. The 30-minute limit and 90-second deadline tolerance are analysis choices.
3. Count local tokens in this hour whose timestamps satisfy **s < time ≤ e**. This convention treats the reading as a snapshot after events with that timestamp. It keeps adjacent intervals disjoint. Simultaneous activity at the baseline is excluded. Activity after the final reading is excluded. In an eligible hour, `matched_tokens = total - unpaired`. Of the unpaired tokens, `prefix` came at or before the opening reading. Latency between a task and its reported effect remains unknown.
4. Omit single observations, missing or expired deadlines, conflicting same-time readings, invalid token components, intervals beginning at the 100% cap, negative net changes, hours with an internal gap over 30 minutes, and reset crossings. Require positive matched volume. Keep zero changes in the pool. The hourly view can show provisional results. Cycle and reset comparisons require closed hours. A scheduled reset can be discovered later than its deadline. A mid-hour reset excludes that hour.
5. A dip that recovers remains flagged. Count only the increase above both the opening reading and the highest previously counted endpoint in the same window. A sequence of 40, 42, 41 and 42 contributes 2 pp even if the recovery falls in a later hour. A second estimate excludes every hour with a dip. Concurrent sessions may report stale values. The size or direction of the resulting selection bias is unknown.
6. In the cycle analysis, assign by observed endpoints separately for 50 pp halves and 10 pp bands. An increase ending on a boundary belongs to the lower interval. A flat reading at the boundary belongs to the upper interval. Skip a crossing that would require splitting an hour, even if the endpoints differ by just 2 pp. This can preferentially omit high-volume hours. A partial cycle can reach only a few bands. Blank columns carry no estimate.

## Rates and comparison

For a set of eligible hours, let **T** be the sum of matched tokens and **P** the sum of those increases in pp.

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

## Bullshit Index

### Tokens per 1%

For each completed KST hour with local activity, take the change between eligible readings under the observation rules above. Across a day, sum the changes before dividing. Use the all-model row once for account-wide results. A filtered model can supply a change only for hours in which it accounts for all local tokens. Historical peers are unnecessary.

| CSV field | Meaning |
| --- | --- |
| `raw_tokens` | All selected local tokens in the period, including cache reads, flat hours and unpaired tokens |
| `measured_pp` | Sum of eligible increases in percentage points, excluding recoveries already counted in the same quota window. Blank if there are no paired readings |
| `measured_hours`, `measured_tokens` | Number of eligible hours and token volume between their endpoints |
| `tokens_per_1pct` | `raw_tokens / measured_pp`. Blank for a failed scan, missing readings or no net increase |

Token coverage here is `measured_tokens / raw_tokens`. The historical score has a separate coverage field, `coverage_percent`, which counts only matched work with sufficient reference history. For 12 million local tokens, 10 million covered and 2 pp measured, the period estimate is 6 million per point at 83.3% coverage. The matched-only **Tokens / 1 pp** chart gives 5 million. Incomplete observations can inflate the period estimate.

Each eligible hour contributes `max(0, last_pp − max(first_pp, prior_peak_pp))` to the overview, rolling rates, quota bands, reset comparisons, direct rate and BS score. The hourly CSV and index evidence both include `prior_peak_pp`, the highest closing reading of earlier eligible increases in the same account window. The observed endpoints remain available. For example, a rise from 39 to 40, a stale 39 in a later hour and a recovery to 41 contribute 2 pp in total. This guard applies across KST midnight and model filters. A new window clears the peak. The score restricts this same calculation to supported target and reference hours.

Hourly endpoints, prior peaks and percentage-point changes in the hourly, band, reset and index exports use up to 17 significant digits to preserve the recorded double-precision values. The extra digits describe the stored number. The provider determines the precision of the original reading. The independent CSV checker reconstructs those values before subtracting and accumulating changes. It checks the resulting percentage points exactly at export precision. Older hourly files without `prior_peak_pp` keep their decimal checks.

**Individual intervals** use timestamps from the same event stream. Track the first arrival at each rising whole percentage, counting local tokens in (start, end]. A valid change from 38 to 39 followed by 39 to 40 gives two separate counts. Repeated or lower readings do not open a second interval. An expired deadline, a change beyond the 90-second tolerance or a conflicting sample breaks continuity. Fractional readings contribute to period changes and cannot establish a missing whole threshold. Timestamps describe local observations. The exact debit time and any rounding applied by the provider remain unknown.

`tbt --index --steps` assigns each interval to its closing KST hour once, even across midnight. `from_ms` and `until_ms` are Unix milliseconds. `initial=1` indicates a possibly incomplete first interval. `averaged=1` means multiple points were crossed in one observation and only the aggregate token count was available. Its per-point value is `total_tokens / change_pp`. No intermediate boundary is inferred.

`gap_over_30m=1` preserves the recorded endpoints when more than 30 minutes separate any two quota samples in the same window. A gap can span repeated readings. These intervals do not override the hourly eligibility rules. The separate `tbt --steps` and **Quota analysis** retain only consecutive single-point intervals beyond the initial baseline with no such gap.

### BS score

The score describes the positive excess in **observed** quota drain relative to a personal, historical reference. The estimate is conditional on this Mac’s logs. Neither the score nor its colour is a calibrated risk or a statistical test. All thresholds below are fixed product choices. They do not come from provider pricing.

### Matching

1. Select one provider, one account quota window and optionally a model. The app cannot detect every account switch. A day starts at midnight KST. Score only closed hours from that day. The latest day can be incomplete. Reject hours without positive matched tokens, a valid pair of time-ordered endpoints and one known model responsible for all of that hour’s local activity. Apply the [observation rules](#observation-rules), retaining valid flat intervals and flagged recoveries. A mid-hour reset disqualifies that hour as both a target and a reference, even if a later reading or a different model first reveals the reset. The evidence CSV marks the affected hour. If the next reset occurs in the same hour that confirmed an earlier deadline, both reset times are retained. A reset exactly on the hour does not split it.
2. For each model and Codex plan group, pool the selected day’s target hours in Daily mode. In Hourly mode use only the selected hour. Use only the tokens inside the comparable measurement intervals. Let **T** be their total, **C** the cache reads and **Y** the output. Compute two shares **u = (T − C) / T** and **v = Y / T**. The first includes output and cache writes. Compare each earlier hour from that same group to these pooled shares. No observations from the target day or the future enter the reference.
3. The candidate must fall in the preceding 28 KST calendar days. Its **u** must be within 0.05 of the target and its **v** within 0.01. Each larger share must be at most twice its smaller counterpart. Thus a zero share matches only zero. The native implementation compares cross-products using 128-bit integers. These limits reduce large changes in cache and output mix, including at very high cache shares. Reasoning intensity, task type and other provider-specific weights remain uncontrolled.
4. Retain a model if the candidate set contains **at least 12 hours across at least 3 distinct days with at least 5 pp in total**. This is a support rule on pooled exposure. A zero-change hour can qualify. The rule can select faster-draining references, especially with short histories. Models without support are excluded from both sides of the comparison. Model labels come from the logs and can change across versions.

### Codex speed adjustment

This estimate uses the [included-usage multipliers](https://learn.chatgpt.com/docs/pricing#speed-multipliers) and the relative input, cache and output weights from the [token rate table](https://learn.chatgpt.com/docs/pricing#token-rates), checked on 28 December 2026. These are fixed, versioned assumptions. The factors apply to ChatGPT allowance consumption. API billing, purchased credits, actual throughput and elapsed time use different units.

| Exact Codex model | Fast | Ultrafast | Input / cache / output |
| --- | ---: | ---: | ---: |
| GPT-6.3 Astra | 2× | — | 20 / 1 / 100 |
| GPT-6.2 Astra, GPT-6.2 Sol | 2× | 6× | 20 / 1 / 100 |
| GPT-6.1 Sol | 2.5× | 8× | 20 / 1 / 100 |
| GPT-6.1 Terra | 2.5× | — | 20 / 1 / 100 |
| GPT-6 Astra | 2.5× | 8× | 10 / 1 / 50 |
| GPT-6 Sol, GPT-6 Luna | 2.5× | — | 10 / 1 / 50 |

Standard has factor 1. The Business Fast promotion uses 1× through 31 December 2026. The implementation uses the event hour and assumes midnight UTC at the end of that day. [Ultrafast availability](https://learn.chatgpt.com/docs/agent-configuration/speed) depends on the workspace and Pro sub-tier. The local plan label alone cannot confirm access. The app accepts an explicit Ultrafast signal for Pro, Enterprise or Edu on a listed model.

For each matched interval, prefer the served tier when recorded, then the requested tier from the event or matching turn. Missing tiers may be resolved from [optional local metadata](guide.md#local-data). A request remains an estimate. Conflicting lookup hints, a missing or unsupported speed, a plan change within the interval or a missing rate for accelerated work remove the entire hour from both comparison pools. A Standard reading without a plan label can only match other unlabelled Standard readings. The raw rate and individual intervals survive these exclusions.

Let **W** be the sum of weighted token counts within a model and plan, using the weights in the table. For each tier count uncached input as total minus cache reads minus output. Let **S** be the same sum with each tier's allowance factor applied. The comparison volume is **V = T × S / W**. Compute it separately for the target and its history. The weights model only the speed premium within the pool. The absolute quota rate comes from observed history. When both pools have the same speed factor it cancels. A pool with no premium uses its original volume, including for other providers.

For identical token mixes, 2 million Standard tokens and 2 million Fast tokens at 2× give **6 million** comparison tokens. If 4 million Standard tokens previously used 2 pp, this mix predicts 3 pp. The direct rate with 3 pp measured is still **4 million / 3**. The model row shows the target's effective factor divided by the reference factor.

### Calculation

For each retained model and plan group *m*, divide its prior change **Pₘ** by its prior comparison volume **Vᵣₘ**. Multiply by the target volume **Vₜₘ**, then sum. Use the same selected hours to sum observed changes. Coverage always uses unadjusted counts.

| Output | Definition |
| --- | --- |
| Expected pp | E = Σₘ Vₜₘ × Pₘ / Vᵣₘ |
| Observed pp | O = Σₘ Σₕ max(0, lastₘₕ − max(firstₘₕ, prior peakₕ)) |
| Relative drain | 100 × (O / E − 1) |
| Bullshit Index | 100 × max(0, 1 − E / O) if O > 0, otherwise 0 |
| Coverage | 100 × Σₘ Tₘ / all local tokens in the selected closed hours |

The coverage denominator includes unmatched tokens, mixed hours and unsupported models within the selection. Both modes require **at least 50% coverage**. Daily scoring requires **at least 3 matched hours** and **E ≥ 3 pp**. Hourly scoring requires **one completed active hour** and **E ≥ 1 pp**. A single hour has two endpoints, so the one-point floor corresponds to the full swing under the ±0.5 pp rounding scenario. It does not eliminate uncertainty. The preceding 28 calendar days always end at the start of the target date in KST. A target hour can match any hour on those prior days. Other hours of its own day cannot enter the estimate. A failed source scan prevents a score. These gates depend on available work and expected exposure, so a quiet quota reading alone never disqualifies a period. An unscored period carries a reason and empty score fields.

For E = 6 and O = 12 the relative drain is +100%, and the index is 50. For E = 6 and O = 4 the relative drain is −33.33%, and the index is zero. Multiplying every token count by the same positive factor leaves rates times volume, shares and the score unchanged. Above the reference, the index increases monotonically with **O / E**. At scores 20, 40, 60 and 80 the drain multiples are 1.25, 5/3, 2.5 and 5. The score approaches 100 as the ratio grows. The display rounds after calculation. To make comparisons stable at floating-point boundaries, the native code and verifier allow 10⁻⁹ pp at the 5 pp, 3 pp and 1 pp eligibility cutoffs. An index within 10⁻¹⁰ of a multiple of 20 snaps to that boundary. The hourly evidence export preserves the original double-precision quota readings with 17 significant digits.

### Sensitivity checks

The following checks hold the model set and candidate assignment fixed. The sample gates apply to the original estimate. The checks do not establish causation, forecast future usage or provide confidence intervals.

- **Rounding.** Apply the [endpoint scenario](#rounding-sensitivity) separately to each model’s target and reference pool. If the sum is *p* across *k* disjoint runs, use [max(0, p − k), p + k]. Sum target endpoints to get Oₗ and Oₕ. Weight the reference endpoints by Vₜₘ / Vᵣₘ and sum to get Eₗ and Eₕ. Evaluate the index at (Oₗ, Eₕ) and (Oₕ, Eₗ). The conditional envelope can be loose if separate pools share endpoints. It ignores latency, missing usage, selection changes and other rounding rules.
- **Omit one day.** Remove each represented prior date in turn from all models, recompute the pooled reference rates and display the smallest and largest resulting scores. This shows sensitivity to individual reference days. It leaves target work fixed.
- **Recovered dips.** Remove every flagged reversal from both target and reference pools. Recalculate exposure and observed drain. Omit this check if any retained model loses its target, its reference volume or positive reference consumption.
- **Cache reads.** Remove cache reads from both token totals and both weighted sums, then recalculate both speed factors for each model. Recompute E and keep O fixed. Omit the result if a denominator or target volume vanishes.

Each index CSV separates the point estimate (`score` and `level`) from the rounding check (`rounding_status`). A zero score has **No excess** at the observed values. For a positive score, a lower bound of zero yields **Inconclusive**. A positive lower bound in a lower band yields **Lower level possible**. Otherwise **Level holds** means at least the point estimate’s level survives this check. An unrated period leaves all three fields empty.

For instance, with E = 3 pp, O = 4 pp and one continuous target run, the score is 25. The target alone could be as low as 3 pp under the rounding scenario. The index could therefore be zero, and the display marks the result **Inconclusive**.

The reference can adapt to a prolonged change over time. Quota samples and endpoint rounding can be correlated. Some providers retain far less than 28 days of evidence. The Claude quota path has 168 hourly buckets even if the separate usage index contains older token counts.

### Speed fields in CSV exports

- `fast_tokens`, `ultrafast_tokens`, `unknown_speed_tokens` and `requested_speed_tokens` count matched tokens. The requested count overlaps the known tiers and includes requested Standard. It distinguishes request evidence from served tiers.
- Hourly evidence adds `quota_plan` and the cached and output counts by accelerated tier. These come from the same interval as `matched_tokens`. No session or turn identifiers are exported.
- Daily and hourly summaries add `speed_excluded_hours` for otherwise aligned hours skipped for speed or plan, `accelerated_scored_tokens` for Fast and Ultrafast tokens in the supported target, and `accelerated_reference_tokens` and `requested_reference_tokens` for its historical pool.
- The checker also accepts a pair of legacy exports. It reproduces the original unadjusted score in that case. Avoid combining exports from different versions or scan snapshots.

## Calendar totals

**Usage trends** uses raw local token increments within half-open KST calendar periods [start, end). Weeks start Monday at 00:00. The open hour is excluded. At 10:37 Wednesday the week contains 58 completed clock hours, matched with the first 58 hours of the preceding week. For an open month, the prior boundary is capped at the end of the prior month. If the elapsed hours exceed that month’s length, the app suppresses the aggregate delta and percentage. Completed months compare full calendar totals even if their day counts differ.

**Change** uses A − B and 100 × (A − B) / B, where A is current volume and B the previous volume. A comparison needs observations on both sides. A zero prior value leaves the percentage blank. A component can be zero in a recorded event. Missing activity has no value. **Tokens / 24 h** is 24 × volume / elapsed hours. This includes idle time and is not a projection of the final total. Missing or rotated logs can bias both totals and pace. A source beginning partway through a period can appear as an increase in cross-provider totals.

All tokens equal uncached input and cache writes plus cache reads plus output. Gemini CLI uses the residual of its reported total after input, so this column can include thought and tool tokens. The history reader rejects inconsistent components. The counts include tokens without a quota sample, including during resets and shared hours. T3 snapshot totals stay separate. The [local data rules](guide.md#local-data) describe retention, duplicate handling and file limits. Providers can tokenise the same text differently. The combined total is useful as a local activity measure and has no common billing unit.

## Verification

In **Bullshit Index**, export **Daily index** or **Hourly index** together with **Hourly evidence** using identical settings. Hourly scores include the KST date and start time (`hour_kst`) and the integer UTC hour since the Unix epoch (`hour_utc`). Each hourly row is complete, so `to_date` is always zero. The two files must cover the same completed hours. The independent Python checker reconstructs each model’s eligible peer set, gates, expected drain, score, band and sensitivity checks with exact rational arithmetic. It starts from the recorded hourly inputs and cannot verify missing logs, provider metering, reset markers or original model attribution.

```sh
tbt --index > index.csv
tbt --index-evidence > index-hours.csv
python3 tools/verify_index.py index.csv index-hours.csv
tbt --index --hourly > hourly-scores.csv
python3 tools/verify_index.py hourly-scores.csv index-hours.csv
```

In **Quota analysis**, export **Hourly evidence** and **Usage bands** for the same provider, window and snapshot. The command-line equivalents for the default weekly Codex window are below. Keep the files private.

```sh
tbt --csv > hours.csv
tbt --curve > bands.csv
python3 tools/verify.py hours.csv bands.csv
python3 tools/verify.py hours.csv bands.csv --codex-home "${CODEX_HOME:-$HOME/.codex}"
```

The optional final command streams the original Codex logs and checks completed hours, reading endpoints and token components without using the app cache. It can take time on large archives. Differences from copied sessions, log rotation, in-place rewrites or changes between exports require investigation. The checker reports a discrepancy instead of fitting the logs to the export.

The Python checker uses rational arithmetic, the exported time boundaries and the hourly flags. It checks totals, rates, run counts, crossings, sensitivity contrasts and the rounding bounds. The allowed differences reflect the displayed precision. It cannot establish that the original logs include all activity or validate the provider's accounting. Run `make test` for synthetic tests of the native pipeline and a negative test that changes the exported denominator.
