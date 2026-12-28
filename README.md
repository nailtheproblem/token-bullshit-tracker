<h1 align="center">
  <img src="media/cover-en.webp" width="100%" alt="Token Bullshit Tracker — A token and quota monitor for macOS">
</h1>

<p align="center">
  <a href="README.ko.md">한국어</a> ·
  <a href="https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip"><strong>Download</strong></a> ·
  <a href="#get-started">Setup</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="docs/measurement.md">Math</a>
</p>

Ask a coding agent to rename one config key and your quota drops with the quiet confidence of a full rewrite. The next day, a large refactor barely dents it.

Lately, quite a few developers have wondered whether the meter has moods. I’m a heavy user myself, so I built **Token Bullshit Tracker** for macOS to see if the logs agreed.

It compares local token counts from Codex, Claude Code and Gemini with the quota changes each service reports. You can see how many tokens one percentage point bought you, hour by hour and on either side of a reset. The **Bullshit Index** shows how unusual the drain was for a day or an individual hour on a five-level dial. **Usage trends** shows which models accounted for the change.

*It can’t prove foul play. It merely puts a number on how oddly expensive Tuesday felt.*

![Hourly tokens per percentage point with a seven-day reference line and a purple reset marker](docs/dashboard.png)

<p align="center"><sub>ChatGPT · Weekly quota · 24 measured hours of synthetic Codex activity · Times in KST</sub></p>

## Get started

[**Download the macOS app**](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip) · [Release notes](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest) · [SHA-256](https://github.com/nailtheproblem/token-bullshit-tracker/releases/latest/download/Token-Bullshit-Tracker-macOS-universal.zip.sha256)

The universal ZIP supports **Apple silicon and Intel Macs running macOS 12 or later**. Unzip it, drag **Token BS Tracker** into **Applications** and open the app from there. No developer tools are required.

Upgrading from the previous name? Quit the old app and any `tbd` or `tusd` watcher first. The [upgrade guide](docs/guide.md#upgrading) covers automatic cache migration and existing reset labels.

The app has an ad hoc signature and no Apple notarization. If macOS can’t verify the developer, check the source and [checksum](docs/guide.md#verify-the-download). For a download you trust, [Apple’s guide](https://support.apple.com/en-us/102445) explains how to use **System Settings → Privacy & Security → Open Anyway**.

Choose a provider, then open **Bullshit Index → Tokens per 1%**. Select a day or switch to **Hourly**. For the current hour and tokens covered by paired readings only, open **Tokens / 1 pp** and check the [Sample column](docs/guide.md#interpret-the-readings).

<details>
<summary><strong>Build from source</strong></summary>

Install the Xcode Command Line Tools, then run these commands in Terminal.

```sh
git clone https://github.com/nailtheproblem/token-bullshit-tracker.git
cd token-bullshit-tracker
make install
open "$HOME/Applications/Token BS Tracker.app"
```

The source build installs the app in `~/Applications` and the CLI at `~/.local/bin/tbt`.

</details>

## Terminal dashboard

Run **`tbt --tui`** after a source install. For the downloaded app, use the bundled command directly.

```sh
"/Applications/Token BS Tracker.app/Contents/MacOS/tbt" --tui
```

Press **1–6** for hourly usage, models, the Bullshit Index, resets, trends and the T3 snapshot. **Tab** switches providers, **?** shows the keys and **q** quits. The dashboard works offline. It reads saved quota samples and refreshes only the rows that change.

Use `tbt --watch` for a plain-text report or `tbt` for CSV. Run `tbt --version` to check the installed build. Speed-aware Codex comparisons are available in **1.10.0**. If you installed a separate copy of `tbt`, update it along with the app.

[All commands](docs/guide.md#terminal) · [Benchmarks](docs/benchmarks.md) · [Build without installing](docs/guide.md#build-from-source) · [Uninstall](docs/guide.md#uninstall)

## The Bullshit Index

**Tokens per 1%** divides all local tokens in the selected day or hour by the measured quota change. The example below shows 12 million tokens for 3 percentage points. The average is 4 million, but the three individual readings were **3 million, 5 million and 4 million**.

![Synthetic hourly example with the three intervals from 8% to 11%](docs/percent-hourly.png)

Choose **All models** to see local tokens between reported readings. **First** marks a possibly incomplete start. **Gap** means more than 30 minutes passed between readings. A jump from 38% to 40% shows a combined total and an average. Partial coverage can inflate the period average. The logs cannot establish the exact moment a provider applied a charge.

In `tbt --tui`, press **3** for the index, **d** for hours, **s** for intervals and **b** for the comparison. Export with `tbt --index`, `tbt --index --hourly` or `tbt --index --steps`.

### BS score

Suppose the logs suggest a job usually costs **6 percentage points**. Today it costs **12**. The extra 6 make up half of today’s drain, so the needle lands on **50 out of 100**. A score of 50 means twice the expected drain. It would be a stretch to call it a 50% chance of skulduggery.

The app looks back up to 28 days for the same provider, quota window and model, then matches the cache and output mix. It shows the actual and expected changes alongside the score. Sparse records earn **Unrated**. A score of **0** means the sample qualified and the observed drain stayed at or below its reference.

For Codex, the estimate accounts for the speed used in **both** periods. If the same work normally costs 4 pp on Standard and the model’s [included Fast rate](https://learn.chatgpt.com/docs/pricing#speed-multipliers) is 2×, the estimate becomes 8 pp. **Tokens per 1%** stays based on actual readings. A requested speed can differ from the speed served. Hours with unknown speeds stay out of the score.

[How to read the dial](docs/guide.md#bullshit-index) · [Formula and sample requirements](docs/measurement.md#bullshit-index) · [Independent checker](tools/verify_index.py)

![Five-level dial and daily history, with the rounding range and reference for each model](docs/index.png)

<p align="center"><sub>Synthetic example · 23.00 pp observed against 10.90 pp expected</sub></p>

## Usage trends

Compare weeks or months across providers, then select a model and a day to see the hourly breakdown. Switch off cache reads to tell whether a surge came from reusing context. An open period compares only completed hours. Finished months show both the total and the rate per 24 hours.

[See the charts and exports](docs/guide.md#usage-trends) · [Period boundaries and missing data](docs/measurement.md#calendar-totals)

## Reading the chart

When quota usage rises from 38% to 39%, you’ve used **one percentage point (pp)**. Taller bars mean more tokens per point. The **Tokens / 1 pp** chart counts only tokens between comparable readings. Here are two hours from the January 10 example above.

| Hour (KST) | Matched tokens ÷ pp | Tokens / 1 pp |
| --- | ---: | ---: |
| 09:00 | 46,390,991 ÷ 3 | 15.46M |
| 10:00 | 30,394,082 ÷ 1 | 30.39M |
| **Pooled** | **76,785,073 ÷ 4** | **19.20M** |

At 10:00, one point covered almost twice as many tokens as it did at 09:00. Across both hours, the app adds the tokens and the quota changes before dividing. That gives **19.20M tokens per point**. An hour with a flat quota reading has no rate of its own. If the readings are valid, its tokens still count toward the pooled rate.

Amber bars fall below the previous seven days’ rate. Purple markers show resets, even during idle gaps. Select one to compare equal stretches of time on either side.

| What to check | Where to look |
| --- | --- |
| Did the second half of the quota last longer? | [Quota analysis](docs/guide.md#quota-analysis) compares both halves, 10% bands and individual one-point intervals. |
| Did usage change after a reset? | [Reset history](docs/guide.md#compare-resets) separates total activity from quota used per million tokens. Early Codex resets include [source evidence](docs/guide.md#codex-reset-sources) when available. |
| Which model did the work? | [T3 models](docs/guide.md#model-summary) shows T3 Code’s saved totals separately so the same tokens don’t count twice. |

Quota applies to the account. The token count comes from this Mac and includes cached input. Model mix, other devices, delayed readings and rounding can all move the ratio. A short bar alone can’t prove an overcharge. [Check the formulas, exclusions and rounding assumptions](docs/measurement.md) or [verify the CSV exports](docs/measurement.md#verification).

## Providers

| In the app | What gets measured |
| --- | --- |
| ChatGPT | Token counts and weekly or five-hour quota readings from local Codex sessions, including T3 Code. Regular ChatGPT conversations are outside this view. |
| Claude | The quota views use the latest 168 hourly buckets and require limit events recorded by T3 Code. Usage trends reads older Claude Code logs too. |
| Gemini | Token counts from T3 Code’s Antigravity cache and quota readings from the signed-in Antigravity CLI. |
| Gemini CLI | Token counts only from standalone Gemini CLI sessions. |

[Data sources and configuration](docs/guide.md#local-data) · [Troubleshooting](docs/guide.md#troubleshooting)

## Privacy

The app watches local files with FSEvents and resumes from saved offsets. The cache excludes prompts, replies and raw Codex turn identifiers. To resolve missing speeds, Tracker can read local T3 run settings and Codex diagnostic tags. Set `TBT_SPEED_METADATA=off` to skip both [optional sources](docs/guide.md#local-data). The historical index runs on demand and reuses its work on the next visit. There’s no telemetry, server or login item.

For reset evidence, the app and `--watch` can read the Codex reset balance and fetch public announcements from [Codex Resets](https://codex-resets.com/). They never spend a reset credit or send usage logs to the feed. Gemini quota checks use `agy usage --json`. [Network settings](docs/guide.md#network-settings)

## Development

Run the native checks, synthetic log tests and interactive terminal tests with `make test` (requires Python 3). Run `make preview` to render the sample screenshots or `make package` to create the universal ZIP and checksum in `build/release/`.

## License

[MIT](LICENSE). The bundled [yyjson reader](vendor/yyjson/) has its own [MIT licence](vendor/yyjson/LICENSE). The [OpenAI Blossom](https://openai.com/brand/) belongs to OpenAI and identifies the ChatGPT provider. This independent project is unaffiliated with OpenAI.
