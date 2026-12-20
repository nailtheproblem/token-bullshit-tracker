# Token usage shitting detector

A small, native macOS monitor for comparing hourly Codex token counts with changes in weekly quota. The dashboard shows how much of the local traffic came from T3 Code. A terminal watcher runs independently of the GUI.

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

## Monitor usage

- **Dashboard** — Hover over an hour for exact counts. The arrows move through 24-hour blocks. **Latest** returns to the current hour. **Export CSV** saves all recorded hours. The weekly meter always shows the most recent account sample.
- **Terminal** — Run `~/.local/bin/tusd --watch` for the 12 latest active hours. Press Control-C to stop.
- **CSV** — Run `~/.local/bin/tusd --csv > usage.csv`. Scan statistics go to standard error.

The time zone is fixed at Korea Standard Time (UTC+9). The current hour is incomplete. Closing the app window stops its watcher. The next launch reads any records added in the meantime.

## Read the figures

Mint bars show local tokens, including cached input. The orange line shows the observed change in the account's weekly usage in percentage points (pp). A change from 38% to 39% equals 1 pp. With 25 million local tokens in that hour, the **pp / 1M** column shows 0.0400.

Each hour uses the net difference between comparable samples across concurrent sessions. The previous hour's last reading is carried forward if it is at most 30 minutes old. The table marks unusual samples.

| Sample | Meaning |
| --- | --- |
| Partial | The first reading in the hour supplies the starting value. |
| Dip | A reading fell temporarily. A negative net change is omitted. |
| Gap | Usage changed across more than 30 minutes without a reading. The change is omitted. |
| Reset | The recorded weekly reset time shifted by more than 90 seconds. The change is omitted. |
| No quota | A token count exists without a weekly limit reading. |

The ratio is an observation. Rounding, delayed updates, different models, cached input, output mix and other devices can affect it. A single spike cannot establish a billing error. Use a single Codex account per log directory because the app combines all sessions there. Quota samples can be stale until the next Codex event.

## Local data

The scanner reads newline-terminated JSONL records in `$CODEX_HOME/sessions` and `$CODEX_HOME/archived_sessions`. The default root is `~/.codex`. It uses `last_token_usage` and ignores repeated cumulative counters within a file. The weekly window is identified by its 10,080-minute duration in either rate-limit slot. T3 Code attribution requires a session header with originator `T3 Code`.

The first scan reads the logs in bounded chunks. Later scans resume from a saved byte offset, merge cached usage events and process appended lines. FSEvents batches changes over a few seconds. A metadata check every five seconds catches writes that do not trigger a fresh notification, including appends to open files. The scanner expects append-only logs and skips oversized event lines of 32 KiB or more. For an in-place log rewrite, clear the cache before reopening.

The numeric cache lives under `~/Library/Caches/io.github.token-usage-shitting-detector/v1`. Set `TUSD_CACHE` to override its directory. The cache contains offsets, timestamps, token counts, quota readings and T3 attribution. Prompts and responses are never written to it. The app has no server, network requests, telemetry or login item. Treat exported usage histories as private.

## Development

```sh
make test     # Python 3, temporary synthetic logs and a real file-change test
make preview  # Render the screenshot using deterministic example data
make clean    # Remove local build artifacts
```

To uninstall, quit the app and any terminal watcher, then remove the installed app, CLI and cache paths above. The original Codex logs are independent.

[MIT license](LICENSE)
