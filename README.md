<h1 align="center">
  <img src="media/cover-en.webp" width="100%" alt="Token usage shitting detector — A token and quota monitor for macOS">
</h1>

<p align="center">
  <a href="README.ko.md">한국어</a> &nbsp;·&nbsp;
  <a href="#get-started"><strong>Setup</strong></a> &nbsp;·&nbsp;
  <a href="#reading-the-chart">Charts</a> &nbsp;·&nbsp;
  <a href="docs/guide.md">Guide</a> &nbsp;·&nbsp;
  <a href="docs/measurement.md">Math</a>
</p>

Some days it feels like I can refactor half a repo on 1% of my quota. Other days that same 1% buys me **“You’re absolutely right. Let me fix that.”**

Lately I’ve heard a lot of developers say their token usage seems to spike one day and plummet the next, even on similar tasks. I’m a heavy user too, and I keep catching myself wondering how many tokens I actually got for that last 1%.

I built **Token usage shitting detector** to find out. It’s a native macOS app that matches local token counts from Codex, Claude Code and Gemini with the quota changes each provider reports.

*The name came from a hunch. The charts come from the logs.*

![Hourly tokens per percentage point with a seven-day reference line and a purple reset marker](docs/dashboard.png)

<p align="center"><sub>ChatGPT · Weekly quota · 24 measured hours of synthetic Codex activity · Times in KST</sub></p>

## Get started

Build on **macOS 12 or later** with the Xcode Command Line Tools.

```sh
git clone https://github.com/nailtheproblem/token-usage-shitting-detector.git
cd token-usage-shitting-detector
make install
open "$HOME/Applications/Token usage shitting detector.app"
```

Choose a provider in the sidebar, then open **Tokens / 1 pp**. Select **Weekly** or **5 hours** where available. If you see an empty chart, turn off **Rates only** and check the [Sample column](docs/guide.md#interpret-the-readings).

<details>
<summary><strong>Use the terminal instead</strong></summary>

The app and CLI share a local cache. Either can run on its own. These commands show Claude’s five-hour report, export Codex hours and start the live Codex watcher. Stop it with <kbd>Control</kbd> + <kbd>C</kbd>.

```sh
~/.local/bin/tusd --claude --5h
~/.local/bin/tusd --csv > hours.csv
~/.local/bin/tusd --watch
```

[All commands](docs/guide.md#terminal) · [Build without installing](docs/guide.md#install) · [Uninstall](docs/guide.md#uninstall)

</details>

## Reading the chart

When quota usage rises from 38% to 39%, you’ve used **one percentage point (pp)**. Taller bars mean more tokens per point. The app counts only tokens between comparable readings for this calculation. Here are two hours from the January 10 example above.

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
| Claude | Tokens from the last 168 hours of Claude Code messages. Quota readings require limit events recorded by T3 Code. |
| Gemini | Token counts from T3 Code’s Antigravity cache and quota readings from the signed-in Antigravity CLI. |
| Gemini CLI | Token counts only from standalone Gemini CLI sessions. |

[Data sources and configuration](docs/guide.md#local-data) · [Troubleshooting](docs/guide.md#troubleshooting)

## Privacy

The app watches local files with FSEvents and resumes from saved offsets. The cache excludes prompts and replies. There’s no telemetry, server or login item.

For reset evidence, the app and watcher can read the Codex reset balance and fetch public announcements from [Codex Resets](https://codex-resets.com/). They never spend a reset credit or send usage logs to the feed. Gemini quota checks use `agy usage --json`. [Network settings](docs/guide.md#network-settings)

## Development

Run the native checks and synthetic log tests with `make test` (requires Python 3). Run `make preview` to render the sample screenshots.

## License

[MIT](LICENSE). The [OpenAI Blossom](https://openai.com/brand/) belongs to OpenAI and identifies the ChatGPT provider. This independent project is unaffiliated with OpenAI.
