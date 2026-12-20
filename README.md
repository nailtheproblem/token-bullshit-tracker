# Token usage shitting detector

A native macOS monitor for Codex and Claude Code. Compare hourly token counts with changes in weekly Codex quota, filter by model and review provider totals from T3 Code. The terminal watcher runs independently of the app.

![Dashboard with synthetic Codex usage over 24 hourly buckets](docs/dashboard.png)

## Install

Requires macOS 12 or later and the Xcode Command Line Tools. The app uses Objective-C, AppKit, Foundation and FSEvents. There are no third-party runtime dependencies.

```sh
git clone https://github.com/nailtheproblem/token-usage-shitting-detector.git
cd token-usage-shitting-detector
make install
open "$HOME/Applications/Token usage shitting detector.app"
```

The build signs the app locally. Installation writes the app to `~/Applications` and the CLI to `~/.local/bin/tusd`. To build without installing, run `make` and open the app in `build/`. Both executables read the same local cache. Running either one is sufficient.

## Compare hourly usage

**Tokens / 1 pp** opens by default. A move from 38% to 39% is one percentage point (pp). An hour with 50 million local tokens and a 2 pp increase gives 25 million tokens per point. Amber bars mark hours below the prior reference. A lower value means fewer local tokens were observed for each point consumed.

| Metric | Calculation |
| --- | --- |
| Tokens / 1 pp | Local tokens divided by the increase in weekly quota usage. A flat reading has no hourly estimate. |
| 3h pooled | The sum of tokens divided by the sum of changes across three consecutive eligible hours ending with that row. Includes hours with a flat reading. |
| Prior 7 days | The same ratio across eligible hours in the seven days immediately before the displayed block. |
| vs. prior 7d | The percentage difference between the hourly estimate and that reference. The top panel compares the entire displayed block with the reference. |

The totals include cached input. An eligible hour has local tokens and comparable quota samples. A zero denominator, gap with a change, reset, negative net change or missing quota produces a dash. Each three-hour calculation requires all three hours to be eligible. The current hour is incomplete.

**Usage** shows token volume, cached input, output and T3 Code activity. Select a provider and model from the menu at the right. The arrows move by 24 hours and **Latest** returns to the current hour. Hover over the chart for details. **Export CSV** saves the selected report across all available hours.

- Codex reads local logs and tracks model changes within sessions. The weekly reading covers the entire account. In a single-model view, an hour shared with other models keeps its token counts and omits quota attribution. All-model totals still include that hour.
- Claude Code reads the latest 168 hourly buckets on demand. Input includes cache writes. Its logs supply token counts without a weekly quota percentage. Selecting **Tokens / 1 pp** switches back to Codex.

**T3 models** ranks provider and model totals from the latest local T3 Code summary, including Gemini through Antigravity when present. The snapshot has its own date range and refresh time. **Export CSV** saves the daily breakdown. This snapshot stays separate from the live totals to avoid double counting. T3 Code controls when the underlying cache is refreshed.

![Model breakdown with synthetic data](docs/models.png)

## Terminal

```sh
tusd --models                       # List recorded Codex models
tusd --model MODEL_NAME --watch     # Follow one model until Control-C
tusd --claude --models              # List recent Claude Code models
tusd --claude --watch               # Follow Claude Code
tusd --csv > usage.csv              # Hourly Codex counts and ratios
tusd --t3 > models.csv              # T3 Code daily totals by provider and model
```

Use `~/.local/bin/tusd` if the install directory is outside the shell search path. The watcher shows the latest 12 active hours. Scan statistics go to standard error. Live hourly timestamps use Korea Standard Time (UTC+9). The snapshot uses the calendar days recorded by T3 Code. Closing the app stops its watcher.

## Interpret the readings

Each hour uses the net difference between comparable samples across concurrent sessions. The previous hour's last reading is carried forward if it is at most 30 minutes old. The table marks unusual samples.

| Sample | Meaning |
| --- | --- |
| Partial | The first reading in the hour supplies the starting value. |
| Dip | A reading fell temporarily. A negative net change is omitted. |
| Gap | Usage changed across more than 30 minutes without a reading. The change is omitted. |
| Reset | The recorded weekly reset time shifted by more than 90 seconds. The change is omitted. |
| Mixed | More than one model contributed to the hour. No individual model receives that quota change. |
| No quota | A token count exists without a weekly limit reading. |

The ratio is an observation. Rounding, delayed updates, different models, cached input, output mix and other devices can affect it. A single spike cannot establish a billing error. Use a single Codex account per log directory because the app combines all sessions there. Quota samples can be stale until the next Codex event.

## Local data

The scanner reads newline-terminated JSONL records in `$CODEX_HOME/sessions` and `$CODEX_HOME/archived_sessions`. The default root is `~/.codex`. It uses `last_token_usage` and ignores repeated cumulative counters within a file. The weekly window is identified by its 10,080-minute duration in either rate-limit slot. T3 Code attribution requires a session header with originator `T3 Code`.

Claude Code uses `$CLAUDE_CONFIG_DIR/projects`, defaulting to `~/.claude/projects`. The scanner deduplicates assistant records by message and request ID and recognizes the `t3-code` entrypoint. Live data is independent of the T3 snapshot.

The optional T3 view reads the latest summary in `~/.t3/userdata/usage-summary-cache-v1.json` or the file named by `TUSD_T3_SUMMARY`. Cache format changes can affect compatibility. The app ignores source paths and pricing data.

The first scan reads the logs in bounded chunks. Later scans resume from a saved byte offset, merge cached usage events and process appended lines. FSEvents batches changes over a few seconds. A metadata check every five seconds catches writes that do not trigger a fresh notification, including appends to open files. The scanner expects append-only logs and skips oversized event lines of roughly 32 KiB for Codex or 1 MiB for Claude Code. For an in-place log rewrite, clear the cache before reopening.

The local cache lives under `~/Library/Caches/io.github.token-usage-shitting-detector/v2`. Set `TUSD_CACHE` to override its directory. The cache contains offsets, timestamps, token counts, model names, numeric deduplication keys, quota readings and T3 attribution. Prompts and responses are never written to it. The app has no server, network requests, telemetry or login item. Treat exported usage histories as private.

## Development

```sh
make test     # Python 3, temporary synthetic logs and a real file-change test
make preview  # Render the screenshot using deterministic example data
make clean    # Remove local build artifacts
```

To uninstall, quit the app and any terminal watcher, then remove the installed app, CLI and cache paths above. The original Codex logs are independent.

[MIT license](LICENSE)
