# User guide

[English README](../README.md) · [한국어 README](../README.ko.md) · [How the estimates work](measurement.md)

Use the macOS app or the terminal watcher to compare local token counts with changes in a provider's reported quota. The screenshots use synthetic examples. The charts report observations and cannot determine why a provider's quota changed.

| Task | Where to start |
| --- | --- |
| Set up the app or CLI | [Install](#install) · [Upgrading](#upgrading) · [Uninstall](#uninstall) |
| See the tokens behind each 1% change | [Tokens per 1%](#bullshit-index) |
| Compare a day or an hour with similar work | [Bullshit Index](#bullshit-index) · [Scoring rules](measurement.md#bullshit-index) |
| Inspect weekly, monthly or model changes | [Usage trends](#usage-trends) |
| Check an unusual hour | [Compare hourly usage](#compare-hourly-usage) · [Interpret the readings](#interpret-the-readings) |
| Check consumption across a cycle | [Quota analysis](#quota-analysis) · [Verify the CSV exports](measurement.md#verification) |
| Inspect a reset | [Compare resets](#compare-resets) · [Codex reset sources](#codex-reset-sources) |
| Find models and providers | [Model summary](#model-summary) · [Local data](#local-data) |
| Use the CLI | [Terminal](#terminal) · [Network settings](#network-settings) |

## Install

[Download the universal ZIP](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip) for macOS 12 or later. The same app runs on Apple silicon and Intel Macs. It uses AppKit, Foundation and FSEvents. Live Gemini quota requires a signed-in Antigravity CLI.

1. Unzip the download. Quit any older copy of the app before replacing it.
2. Drag **Token BS Tracker** into **Applications** and open it from there. The ZIP includes the terminal watcher inside the app.
3. Select a provider. Existing local logs appear after the first scan. [Check the data sources](#local-data) if any readings are missing.

The release has an ad hoc signature and no Apple notarization. If macOS cannot verify the developer, review [Apple’s advice](https://support.apple.com/en-us/102445). Only for a verified download you trust, the app-specific **Open Anyway** option may be available under **System Settings → Privacy & Security** after the first launch attempt. If macOS reports damage or malware, stop and discard the download.

### Upgrading

Quit the old app and stop any `tbd --watch` or `tusd --watch` process before starting **Token BS Tracker**. Update shell scripts to call `tbt`. The new app has a separate bundle identifier, so the old and new apps can otherwise run at the same time.

On first use, Tracker looks for the following caches under `~/Library/Caches/`, in order.

1. `io.github.token-bullshit-tracker/v3` (current)
2. `io.github.token-bullshit-detector/v3` (v1.6.0)
3. `io.github.token-usage-shitting-detector/v3` (earlier builds)

The app and CLI move the first available legacy cache to the new location, preserving reset labels, quota snapshots and trend indexes. If the move fails, they continue using the old cache when possible. Existing histories stay separate. Check your reset labels before removing any old app or standalone CLI.

On first use, version 1.10.0 rebuilds older per-file log caches to include speed metadata. History databases, annotations and reset snapshots retain their formats. An explicit cache path skips migration. Settings use the `TBT_` prefix, with `TBD_` and then `TUSD_` as fallbacks for existing configurations, including network opt-outs. Use `TBT_CACHE` to select a specific v3 directory.

### Verify the download

Save the ZIP and its [SHA-256 checksum](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip.sha256) from the [same release](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest) in Downloads. Keep the filenames unchanged and run this in Terminal.

```sh
cd "$HOME/Downloads"
shasum -a 256 -c Token-Bullshit-Tracker-macOS-universal.zip.sha256
```

Look for `OK` beside the archive name. A match checks that the ZIP agrees with the published checksum. It does not verify the publisher’s identity.

### Build from source

Install the Xcode Command Line Tools to build locally.

```sh
git clone https://github.com/nailtheproblem/token-bullshit-tracker.git
cd token-bullshit-tracker
make install
open "$HOME/Applications/Token BS Tracker.app"
```

Quit a running copy before installing an update. The build signs the app locally. Installation writes the app to `~/Applications` and the CLI to `~/.local/bin/tbt`. To build without installing, run `make` and open the app in `build/`. Both executables read the same local cache. Running either one is sufficient.

## Compare hourly usage

**Overview** opens on **ChatGPT**. This provider shows Codex sessions and quota readings. Regular ChatGPT conversations are outside its scope. Switch providers in the sidebar. Use the sidebar button or <kbd>⌘</kbd> + <kbd>&#92;</kbd> for an icon-only layout. The sidebar respects the macOS Reduce Transparency setting. The quota control switches between the weekly and five-hour windows when records exist. The model menu filters tokens within the selected source.

| Source | Token records | Quota readings |
| --- | --- | --- |
| ChatGPT | Local Codex sessions and archives | Weekly and five-hour windows when present in the logs |
| Claude | Recent Claude Code assistant messages, including cache writes | Claude Agent SDK limit events saved by T3 Code |
| Gemini | Gemini generations in the T3 Antigravity cache | The installed Antigravity CLI's Gemini group |
| Gemini CLI | Local session files under the Gemini menu | Token counts only, isolated from Antigravity |

![Hourly chart of local tokens per percentage point with a reset on January 9](dashboard.png)

**Tokens / 1 pp** compares quota efficiency. A move from 38% to 39% is one percentage point (pp). An hour with 50 million local tokens and a 2 pp increase gives 25 million tokens per point. Amber bars mark hours below the prior reference. A lower value means fewer local tokens were observed for each point consumed.

| Metric | Calculation |
| --- | --- |
| Tokens / 1 pp | Matched tokens divided by the increase in the selected quota window. A flat reading has no hourly estimate. |
| 3h pooled | The sum of tokens divided by the sum of changes across three consecutive eligible hours ending with that row. Includes hours with a flat reading. |
| Prior 7 days | The same ratio across eligible hours in the seven days immediately before the displayed block. |
| vs. prior 7d | The percentage difference between the hourly estimate and that reference. The top panel compares the entire displayed block with the reference. |

The totals include cached input. An eligible hour has local tokens between two comparable readings. Rates exclude tokens at or before the opening timestamp and after the closing timestamp. An internal gap over 30 minutes, reset, negative net change or missing quota prevents a rate estimate. Each three-hour calculation requires all three hours to be eligible. The current hour is incomplete.

The arrows move by 24 clock hours in **Overview**. In **Tokens / 1 pp**, each page contains up to 24 active hours, ordered from oldest to newest. Idle periods and quota-only readings do not occupy columns. **Latest** returns to the newest page.

- **Rates only** keeps hours with a measurable positive quota change. With this filter off, a dash marks active hours with a flat reading or insufficient samples. A dash does not mean zero tokens per point.
- Pooled cards use every eligible hour between the first and last displayed hours, including flat readings. The three-hour column always uses consecutive clock hours.
- Purple lines mark account resets, including resets that occur between displayed hours. A tilde marks an approximate time. Hover for details or click a marker to open **Reset history**. When several resets fall in one gap, the marker opens the most recent one. Use the arrows to inspect earlier resets.

**Export CSV** saves the selected report across all available hours. Each quota reading belongs to its account. Single-model reports omit changes during hours shared by multiple models.

## Bullshit Index

Open **Bullshit Index → Tokens per 1%**. Select a day, then choose **Hourly** to inspect its clock hours in KST. The arrows move between active days. **Latest** returns to the most recent completed activity. Both views stop at the start of the current hour.

![Daily tokens per 1% with individual intervals below the chart](tokens-per-percent.png)

The headline divides **total local tokens** by **measured quota used**. When readings cover only some tokens, the estimate can be high. The coverage label shows the proportion that fell between valid readings. A dash means there is no usable increase. For the rate using only those covered tokens, see [Tokens / 1 pp](#compare-hourly-usage).

With **All models** selected, the list below the chart shows each recorded interval, newest first. The closing time determines its hour and day. An interval can start in an earlier hour. The period average uses tokens logged within the period, so the rows need not add up to the headline.

![Three separate readings behind a 4 million token average](percent-hourly.png)

- **First** marks the first interval after a new baseline. Its start may be missing.
- **Gap** marks a pause of more than 30 minutes between quota readings in the same window. The count includes local work on both sides of the pause. Other devices and delayed quota updates can affect it.
- **avg** marks a jump. A 2 pp jump with 10 million tokens gives 5 million per point on average. The two individual counts are unknown.
- **Export CSV → 1% intervals** includes all such records for the selected account window across completed hours. Individual intervals belong to the account. A model filter hides them and disables this export.

### BS score

Select **BS score** to compare the same day or hour with similar work from up to 28 earlier calendar days. Switching metrics keeps the date, hour and filters.

![The five-colour gauge with daily scores, checks and per-model references](index.png)

Choose **Hourly** to inspect the selected day. Each column is one clock hour in Korea Standard Time, from 00 to 23. Select a bar or dash to update the dial, the comparison, the sensitivity checks and the model reference. A blank column has no completed local activity. A dash marks an active hour that did not qualify. A short green bar at zero is a measured result. Violet markers show resets, including those during gaps. The arrows still change the day. **Latest** follows the newest completed active hour. **Daily** returns to the same date.

![Hourly index with the 12:00 to 13:00 KST interval selected](index-hourly.png)

For Codex, **Fast** and **Ultrafast** percentages refer to tokens covered by paired readings. **Unknown** includes unsupported rates. **Requested speeds** means at least some speeds came from a request setting. A provider can serve a different tier. These labels leave token totals and measured quota unchanged.

**Speed adj.** in a model row compares the effective speed of the selected work with its reference. A factor of 2× doubles the expected usage for that model. A factor of 0.5× halves it. Matching Fast work on both sides gives 1×. **Expected pp / 1M** includes this adjustment. A missing speed or a plan change within a matched interval removes that hour from scoring on both sides. If history has insufficient coverage the app still reports the direct rate where possible.

The **Quota drain** panel compares the provider’s reported change in percentage points (pp) with a model-adjusted estimate for the matched work. The signed percentage in that panel measures the change relative to the expected amount. The dial measures the excess as a share of the observed amount. For example, 10 pp expected and 15 pp observed gives +50% drain and an index of 33.3.

| Level | Score | Observed drain relative to expected |
| --- | --- | --- |
| 1 · Low | 0 to under 20 | Under 1.25×, including all decreases |
| 2 · Elevated | 20 to under 40 | 1.25× to under 5/3× |
| 3 · High | 40 to under 60 | 5/3× to under 2.5× |
| 4 · Very high | 60 to under 80 | 2.5× to under 5× |
| 5 · Extreme | 80 to 100 | 5× or more |

The colours mark display ranges, with the lower boundary included. **Unrated** means the comparison could not meet the sample rules. Its dial has no needle and the bar shows a dash. A green zero means observed drain was at or below the reference.

The needle shows the point estimate. **Inconclusive** means a positive estimate could fall to zero if each quota reading was rounded by up to 0.5 pp. **Lower level possible** means the excess remains positive under that assumption, but the level could fall. Both use muted colours. Each index CSV keeps the estimated level and reports the rounding result separately in `rounding_status`.

- **Daily index** shows up to 14 active days. Hover for the value or the reason a score is missing. Select a day to inspect it. A violet arrow identifies a day containing a reset. Read **Reset history** for the boundary and its evidence.
- **Sample coverage** counts the matched tokens used for scoring as a share of all logged tokens in the selection. Each model needs at least 12 similar prior hours on three days with 5 pp consumed across those hours. Both views require at least 50% matched token coverage. Daily scores need three matched hours and 3 expected pp. Hourly scores need one completed hour and 1 expected pp. Each hour is matched separately against prior days, so averaging hourly scores will generally give a different result from the daily score.
- **Sensitivity checks** shows how far the score could move under a rounding assumption, when omitting each prior day in turn, after excluding recovered dips and after removing cache reads. A dash means that calculation lacks comparable data. A range that includes zero is compatible with no excess under that check.
- **Model references** shows which models had enough comparable earlier work. Select a row to narrow the view to that model, then select it again to return to all models. **Export CSV** offers **Daily index**, **Hourly index** and **Hourly evidence** for all available dates with the selected provider, window and model. Evidence contains the inputs used to verify either report.

No score is a probability of overcharging. A large value can result from unobserved usage on another device, delayed updates or a different workload. Read the [matching rules and equations](measurement.md#bullshit-index) and [verify the exports](measurement.md#verification).

## Usage trends

**Usage trends** compares logged token volume. The initial view covers all providers and the current calendar month. **Weekly** starts on Monday in KST. **Monthly** follows the calendar. Select a provider or a model in the header. These filters leave the live quota selection intact.

![Monthly totals, daily comparisons, token mix, model changes and a weekday activity grid](trends.png)

- The first two cards show recorded totals for the selected period and the preceding period. **Change** uses the prior period as its denominator. **Tokens / 24 h** divides by elapsed clock time, including idle hours. A blank change can mean missing records, zero prior volume, a source error or unequal elapsed periods.
- **Daily comparison** pairs the same day number or weekday. Select a day to compare its 24 clock hours. **All days** returns to the period. The 12-period strip shows each period’s actual total, including the incomplete current period. Hover for exact values or select a period to change the report.
- **Token mix** always shows all tokens in the current provider and model selection. Select a row to filter the report by that component, or use the metric menu. **Excluding cache reads** still includes cache writes.
- **Usage by model** lists each provider and model separately. **Current only** and **Prior only** indicate one-sided activity. The percentage bar is the model’s share of the current selection. **Activity by hour** sums the selected metric for each weekday and hour, with Monday at the top. The peak is the largest individual clock hour.
- **Export CSV** offers a breakdown by provider and model, by day or by hour. The selection, provider and model rows describe the same volume at different levels. Sum only one level. The component counts stay visible even when the selected metric changes.

The first visit indexes available Codex and Claude logs in the background. During a large scan, the app saves a checkpoint at a file boundary after at least 128 MiB of new reads. Leaving the tab cancels the scan. Work since the last checkpoint is repeated on the next visit. Once a scan finishes, later visits read just the changes. If the app and CLI index the same provider at once, the second waits for the first. You can still switch views or stop the CLI with <kbd>Control</kbd> + <kbd>C</kbd>. Refresh reloads the history. The active view also updates after a clock hour closes. The historical reader makes no provider requests. Live monitoring can continue independently.

The T3 summary stays in **T3 models**. A provider may appear in both views with different retention periods. The trend chart never adds the T3 summary to session totals. See the [calendar and coverage rules](measurement.md#calendar-totals).

## Quota analysis

See [measurement rules and independent verification](measurement.md) for formulas, underlying assumptions, worked examples and the CSV checker.

**Quota analysis** opens the newest cycle with a measurable change on both sides of 50% used, or the newest available cycle if none qualifies. Use the arrows to move between resets and **Latest** for the newest cycle. Each provider and quota window has its own history. Quota comparisons include all models.

- **Remaining quota** plots the remaining percentage against cumulative local tokens. Each segment connects the opening and closing readings for an eligible hour. The horizontal axis includes active hours with incomplete readings, leaving a gap in the line. Hover over a reading for the timestamp, remaining quota and cumulative tokens.
- **Tokens per percentage point** divides the matched tokens in each 10% usage band by its measured change. **Quota used per million tokens** shows the inverse rate. Higher bars on the right mean faster consumption. Hover over either chart for the band rate, matched tokens and measured change.
- **Tokens between 1 pp changes** appears when the provider reports consecutive whole percentage points. Each bar counts local tokens between the first observed arrivals at adjacent thresholds. Hover for times and counts. The first sample is only a baseline. The scanner skips jumps, breaks continuity after a 30-minute gap or deadline change, and ignores stale dips below the highest reading. The chart leaves missing or repeated steps blank.
- **Measurement checks** shows how coverage, dips, partial hours, cached reads and an assumed ±0.5 pp endpoint error affect the comparison. The rounding range has no statistical confidence level. **Hourly evidence** exports the timestamps, matched counts and exclusion flags for verification.
- **Usage bands** lists eligible hours, tokens, percentage points, cache share and output share. **Export CSV** includes all cycles. Choose **Observed 1 pp intervals** to export individual measurements, including any completed steps in the current hour. The charts use only cycles with completed hours.

The summary compares the total percentage points consumed per million tokens in each half. A negative **Observed drain after 50%** means less quota was consumed for the same number of local tokens in the observed second half. The comparison requires a positive change in both halves. The observed range can cover only part of a cycle.

Hourly comparisons skip the open clock hour and hours containing a reset. Flat readings count toward pooled token totals. Each comparison uses the hourly start and end readings independently. An hour moving from 49% to 51% is excluded from both halves. A move from 39% to 41% counts toward the first half but crosses a 10% band boundary. An hour ending exactly at 50% belongs to the first half if it began below 50%. Individual step measurements use the original event times and can span clock hours, so their coverage can differ from the pooled estimates.

![Quota analysis with synthetic data](curve.png)

## Compare resets

**Reset history** compares total local activity and quota consumed per million tokens across equal intervals. The arrows switch between resets for the selected provider and window. The cards also show eligible hours and tokens per percentage point, from before to after. The comparison uses all models. The chart covers up to 24 hours on either side of a weekly reset and up to five hours for a five-hour reset. The table and CSV also include shorter and longer intervals as records permit.

- A scheduled reset uses the prior deadline when it falls between two samples and a new deadline appears. A lower reading with a changed schedule before that deadline is marked **First observed**. The exact time is unknown. The app estimates the source when supporting evidence is available.
- Each side uses the same number of completed clock hours. A partial reset hour is skipped. Adjacent resets limit the available span.
- Total volume includes all local tokens. Quota intensity uses only eligible hours and equals the sum of percentage-point changes divided by eligible tokens in millions. Check coverage, cache mix and sample size before interpreting differences. A zero or missing rate on either side suppresses the relative change.

![Reset comparison with synthetic data](resets.png)

### Codex reset sources

When **ChatGPT** is selected, the app can read the available reset balance through the installed, signed-in Codex CLI. It requests only `account/rateLimits/read` after initialization. The app checks about every 15 minutes and on a changed deadline. The terminal watcher checks on refresh. No reset is redeemed.

| Label | Evidence |
| --- | --- |
| Scheduled | The previous deadline passed between readings. |
| Likely banked reset | Exactly one unexpired credit disappeared across a matching deadline change. |
| Possible OpenAI reset | The set of available credits stayed the same across that change. |
| Likely OpenAI reset | A public reset announcement matches the observed interval. Evidence of a spent credit takes priority. |
| Unknown | No qualifying evidence is available. |

Credit comparisons require complete snapshots for the same account no more than 30 minutes apart, one on either side of the first observed reset. Deadlines must agree with the local logs within 90 seconds. Expiring credits, replacements and account switches can prevent attribution. OpenAI describes the [different types of reset](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex). An announcement alone cannot confirm that a particular account was included.

The app and watcher periodically fetch the [public Codex Resets feed](https://codex-resets.com/api/v1/resets) when Codex readings exist. The request contains no local usage, account identifiers or timestamps. This third-party service can see ordinary request metadata, including the IP address. The app checks at most every 30 minutes and keeps the latest successful results. It accepts regular reset posts attributed to `thsottiaux`. A post can precede the last old reading by up to 15 minutes or follow the first new reading by up to an hour, with a 24-hour lookback limit.

In **Reset history**, use the source menu on an early reset to record **Banked reset**, **OpenAI reset** or **Other**. **No manual use** records that the user did not redeem a credit personally and preserves the inferred source. **Automatic** clears the annotation. These choices stay in the local cache. **View post** opens the matching public announcement.

Set `TBT_RESET_FEED=off` to disable public requests and `TBT_CODEX=off` to disable balance queries, or set `TBT_CODEX` to an absolute path to a trusted Codex CLI. Existing cache entries remain available. One-shot local Codex reports run offline.

## Model summary

**T3 models** ranks provider and model totals from the latest local T3 Code summary, including Gemini through Antigravity when present. The snapshot has its own date range and refresh time. **Export CSV** saves the daily breakdown. This snapshot stays separate from the live totals to avoid double counting. T3 Code controls when the underlying cache is refreshed.

![Model breakdown with synthetic data](models.png)

## Terminal

### Interactive dashboard

Run `tbt --tui` (or `tbt tui`) in a terminal. Add one provider flag, `--5h` or `--model NAME` to set the initial selection. The dashboard starts on Codex by default. It uses local logs and existing snapshots only. Switching views never starts a provider CLI or contacts the reset feed. Gemini quota is the last saved reading, if available. To collect a new sample use the app or `tbt --gemini --watch`.

| Keys | Action |
| --- | --- |
| `1` to `6` | Hours, Models, Bullshit Index, Resets, Trends, T3 snapshot |
| Tab / Shift-Tab | Next or previous provider |
| Up / Down or `k` / `j` | Move through rows |
| Left / Right or `h` / `l` | Older or newer page, or calendar period in Trends |
| Home or `g` | Return to the latest data |
| `m` / `M` | Next or previous model. Enter in Models selects a row. |
| `w` | Switch between weekly and five-hour quota windows |
| `d` in Bullshit Index | Toggle days and hours. In hourly mode, use `h` / `l` for older / newer days and `j` / `k` for hours. |
| `s` in Bullshit Index | Open or close individual intervals. Scroll with `j` / `k`, page with `h` / `l`. Narrow terminals use `*` for a first interval and `!` for a gap. |
| `b` in Bullshit Index | Switch between tokens per 1% and the BS score. |
| `d` / `t` in Trends | Switch weeks and months / cycle the token metric |
| `r` / `?` / `q` | Refresh, toggle help, quit |

The selected model filters Hours, the Index and Trends. The quota and reset history belong to the account. The Models list ranks all models in the current live report. T3 totals stay separate. Historical indexing starts only when opening Trends. Reopen that view or press `r` to include late records. An open Trends view refreshes when the hour changes. Calendar periods and the Index exclude the current hour. `NO_COLOR=1` disables colour. The dashboard needs an interactive input and output terminal. Use `--watch` for simple updates or redirect the default CSV output for scripts.

### Command reference

For the downloaded app, make the bundled command available in the current Terminal session with this line. Adjust the path if you moved the app elsewhere.

```sh
export PATH="/Applications/Token BS Tracker.app/Contents/MacOS:$PATH"
```

For a source installation, use `~/.local/bin/tbt` if the install directory is outside the shell search path. Replace `MODEL_NAME` with a name from the corresponding model list.

| Command | Purpose |
| --- | --- |
| `tbt --help` | List CLI options |
| `tbt --version` | Show the installed version and build number. Version 1.10.0 adds speed-aware Codex comparisons. |
| `tbt --tui` | Open the offline interactive dashboard (minimum 40 columns by 10 rows) |
| `tbt tui --claude --5h` | Start with the Claude five-hour window |
| `tbt --watch` | Follow Codex activity in the terminal |
| `tbt --models` | List recorded Codex models |
| `tbt --model MODEL_NAME --watch` | Follow one model until Control-C |
| `tbt --claude --models` | List recent Claude Code models |
| `tbt --claude --watch` | Follow Claude Code |
| `tbt --claude --5h` | Five-hour Claude quota and local tokens |
| `tbt --gemini --watch` | Sample Antigravity Gemini quota and cache totals |
| `tbt --gemini-cli` | Standalone Gemini CLI session totals |
| `tbt --index` | Daily tokens per 1%, measured quota, coverage inputs and score for Codex weekly quota |
| `tbt --index --hourly` | The same metrics for each completed active hour, newest first. Use `--daily` for the daily report. |
| `tbt --index --steps` | Individual account intervals by closing date and hour, including first intervals and jumps. Accepts a quota provider and `--5h`. |
| `tbt --index-evidence` | Closed hourly inputs to the index |
| `tbt --claude --5h --index` | Claude five-hour index, if enough readings exist |
| `tbt --week` | Last 12 calendar weeks including the current week, all sources and models |
| `tbt --month --codex` | Last 12 calendar months for Codex |
| `tbt --month --period 2026-01-04 --daily` | January 2026 by day |
| `tbt --week --period 2026-01-04 --hourly --metric output` | Output by hour for the week containing that date |
| `tbt --curve` | Compare halves and 10% bands across quota cycles |
| `tbt --steps` | Export observed 1 pp intervals |
| `tbt --resets` | Compare Codex resets |
| `tbt --sync-resets` | Read the current Codex balance into the local cache |
| `tbt --sync-announcements` | Fetch the public Codex reset feed |
| `tbt --claude --resets` | Compare Claude weekly resets |
| `tbt --csv > usage.csv` | Hourly Codex counts and ratios |
| `tbt --t3 > models.csv` | T3 Code daily totals by provider and model |

The watcher shows the latest 12 active hours. Scan statistics go to standard error. Live hourly timestamps use Korea Standard Time (UTC+9). The snapshot uses the calendar days recorded by T3 Code. Closing the app stops its watcher.

For trends, `--period YYYY-MM-DD` selects one KST week or month containing that date. `--daily` and `--hourly` default to the current period. Choose `--metric total`, `uncached` (excluding cache reads), `input` (including writes), `cache` or `output`. Use a provider flag and `--model NAME` to narrow the selection. The index accepts a quota provider, an optional `--5h` window and an optional model. Both index CSVs must use the same settings and hour cutoff.

## Network settings

To monitor local Codex logs without querying the Codex CLI or the announcement feed, start the watcher with both checks disabled.

```sh
TBT_CODEX=off TBT_RESET_FEED=off tbt --watch
```

For the app, quit any running copy and start the installed executable from Terminal. For a source build, replace `/Applications` with `$HOME/Applications`. The settings apply to this launch. Selecting Antigravity can still run the Gemini quota check.

```sh
TBT_CODEX=off TBT_RESET_FEED=off \
  "/Applications/Token BS Tracker.app/Contents/MacOS/Tracker"
```

## Interpret the readings

Each hour uses the net difference between comparable samples across concurrent sessions. The previous hour's last reading is carried forward if it is at most 30 minutes old. The table marks unusual samples.

| Sample | Meaning |
| --- | --- |
| One reading | Only a baseline exists. No usage change is inferred. |
| Partial | The first reading in the hour supplies the starting value. |
| Dip | A reading fell temporarily. A negative net change is omitted. |
| Gap | Two readings were more than 30 minutes apart within the hour. A gap before a new hour starts a fresh baseline. |
| Reset | The reset deadline shifted by more than 90 seconds. A window crossing is excluded from the rate. If the reset preceded the hour, a fresh baseline starts that hour. |
| Conflict | Same-time readings disagree or the hour has incompatible records. |
| Deadline | A reading lacks a valid future deadline. |
| Invalid | The token components are inconsistent. |
| At limit | A flat 100% reading cannot reveal additional consumption. |
| Mixed | More than one model contributed to the hour. No individual model receives that quota change. |
| No quota | A token count exists without a reading for the selected quota window. |

The ratio is an observation. Rounding, delayed updates, different models, cached input, output mix and other devices can affect it. A single spike cannot establish a billing error. Keep each source on one account. The app cannot identify account switches or distinguish them from a reset. Quota samples can be stale until the next provider event or refresh.

## Local data

The scanner reads newline-terminated JSONL records in `$CODEX_HOME/sessions` and `$CODEX_HOME/archived_sessions`. The default root is `~/.codex`. It uses `last_token_usage` and skips unchanged cumulative token counters within a file. Copies with the same millisecond timestamp, model and nonzero cumulative count share one token increment. Each copy can contribute [quota evidence](measurement.md#observation-rules) for either window. The weekly and five-hour windows are identified by their durations of 10,080 and 300 minutes in either rate-limit slot. T3 Code attribution requires a session header with originator `T3 Code`.

Claude Code uses `$CLAUDE_CONFIG_DIR/projects`, defaulting to `~/.claude/projects`. The scanner deduplicates assistant records by message and request ID and recognizes the `t3-code` entrypoint. Live data is independent of the T3 snapshot.

The live Claude and index views cover the most recent 168 hourly buckets. **Usage trends** reads all available Claude project logs. The quota source is decoded, incoming `rate_limit_event` records in `~/.t3/userdata/logs/provider/events.*.log*` (override with `TBT_PROVIDER_LOGS`). The reader uses `unifiedWindows` utilization and deadlines. A missing or rotated log can leave token history without quota readings.

Gemini runs `agy usage --json` on selection and samples roughly every five minutes while monitored. The installed CLI handles login and may contact Google. The app reads only the Gemini group, converts remaining fractions to percent used and saves up to 10,080 samples in its cache. No historical quota is inferred from token logs. Set `TBT_AGY` to the absolute path of a trusted CLI if it is outside the default installation paths.

Hourly Antigravity tokens come from T3 Code's optional `usage-antigravity-cache-v1.json` file in `~/.t3/userdata` (override with `TBT_GEMINI_CACHE`). Matching generation IDs are deduplicated. This local snapshot can lag the CLI quota and may include other Antigravity installations. Gemini CLI sessions use `~/.gemini/tmp/*/chats/session-*.json` or JSONL (override the Gemini home with `TBT_GEMINI_HOME`). Files above 16 MiB are skipped. Opening the Gemini CLI view jumps to its most recent local activity.

The optional T3 view reads the latest summary in `~/.t3/userdata/usage-summary-cache-v1.json` or the file named by `TBT_T3_SUMMARY`. Cache format changes can affect compatibility. The app ignores source paths and pricing data.

**Codex speed sources.** A response tier takes precedence over a token event’s requested tier and its matching turn context. If absent, the app can look up that native thread and turn in the T3 run projections at `~/.t3/userdata/statev2.sqlite` or in feedback tags in `$CODEX_HOME/logs_2.sqlite`. T3 also requires a matching model and strong references. The lookup uses read-only SQLite connections and is local to the app, TUI and index exports. It makes no provider requests. A busy or unavailable source can reduce coverage. Diagnostic tags can rotate out of local history, so save the paired CSV exports for a reproducible snapshot.

Set `TBT_SPEED_METADATA=off` to disable both SQLite lookups or `TBT_T3_DB=off` to disable just T3. A custom `CODEX_HOME` skips the default T3 database. Set `TBT_T3_DB` to an absolute path to pair it explicitly. The live cache keeps small numeric fingerprints of thread and turn identifiers and tier and plan codes from the session logs. Hints from the databases remain in memory and refresh at the next hour or on a manual refresh (⌘R in the app or `r` in the terminal). Current preferences and feature flags are never used to assign historical speeds.

The first live scan reads Codex or Claude logs in bounded chunks with up to four workers. Later scans resume at complete lines. While the process stays open, it adds new events to hourly totals. Late samples, file removal or an unexpected change to the saved prefix trigger a replay from per-file caches. The reader samples the first and last 256 bytes of that prefix when a log grows. Edits in the middle can escape detection. After manually rewriting logs, quit Tracker and clear the affected provider’s binary log cache before restarting. Keep personal annotations and quota files. Oversized lines are skipped at about 32 KiB for Codex and 1 MiB for Claude Code.

FSEvents batches writes for the selected source. As a fallback the watcher checks metadata for up to eight recent logs and relevant snapshots about every five seconds. A full metadata check runs roughly once a minute, or more often if file notifications are unavailable. The terminal has no continuous animation loop. [Performance measurements and reproducible commands](benchmarks.md)

**Usage trends** stores a separate SQLite index for each of Codex and Claude. It keeps an offset per file and updates the affected hours. Removing a log also removes its indexed usage after a successful refresh. Codex increments with a nonzero cumulative count are deduplicated by timestamp, counter and model. For repeated Claude message/request keys, the earliest event wins, followed by model name and the higher count for a same-time tie. Events without stable identifiers can still be duplicated. The index records numeric keys, file metadata, model names and token counts. Gemini sources are read from their local files on each history refresh.

The local cache lives under `~/Library/Caches/io.github.token-bullshit-tracker/v3`. Set `TBT_CACHE` to override its directory. The cache contains offsets, timestamps, token counts, model names, numeric deduplication keys, quota readings and T3 attribution. Prompts and responses are never written to it. The app has no server, telemetry or login item. Codex reset tracking also stores public post references, manual labels and up to 4,096 balance samples with hashed account and credit identifiers, expiry times and quota deadlines. Codex balance and Gemini quota checks use the respective provider CLIs. Public reset dates come from Codex Resets. Treat exported usage histories as private.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| The index shows Unrated | Check **Sample coverage** and **Model references**. Mixed hours, expired samples or missing readings can leave too little comparable history. |
| Monthly usage differs from the quota pages | Check the cutoff, provider, model and metric. The trends report includes unmatched logged volume and older local records. |
| Activity appears in Overview but the chart is empty | In **Tokens / 1 pp**, turn off **Rates only** and inspect the **Sample** column. Check the selected quota window and try **All models**. |
| Claude tokens appear without a quota | Check that T3 Code has logged recent incoming limit events for the selected window. The assistant messages supply only token counts. |
| Gemini quota appears without tokens | Antigravity obtains the current quota from `agy`. The separate T3 Code cache must contain the matching generations. Standalone Gemini CLI sessions have a separate view. |
| A new reset has no source | Review [the evidence requirements](#codex-reset-sources). A new balance snapshot alone cannot establish whether a credit was used. |
| The terminal cannot find `tbt` | Use the [Terminal setup](#terminal) for the ZIP or run `~/.local/bin/tbt --help` after a source installation. |

## Development

| Command | Purpose |
| --- | --- |
| `make test` | Native checks, live versus replay comparisons, synthetic logs, file changes and interactive pseudo-terminal tests (Python 3) |
| `make preview` | Render screenshots using deterministic example data |
| `make package` | Build both architectures, verify the extracted app and CLI, and write the ZIP and SHA-256 file to `build/release/` |
| `make clean` | Remove local build artifacts |

## Uninstall

Quit the app and stop any terminal watcher with <kbd>Control</kbd> + <kbd>C</kbd>. For a ZIP installation, move the app from Applications to the Trash. This removes the bundled CLI too. For a source installation, remove `~/Applications/Token BS Tracker.app` and `~/.local/bin/tbt`.

To erase stored history as well, remove the [local cache](#local-data). This also erases local annotations, collected quota samples and reset evidence that may be impossible to reconstruct from session logs. If you upgraded, check the [old cache path](#upgrading) and any custom cache folders as well. The providers' original session files are separate.
