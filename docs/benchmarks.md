# Performance on macOS

Measured with Token BS Tracker 1.7.0 build 9 on an Apple M2 Pro running macOS 15.6.1. Each data set consists of 48 synthetic log files, 24,576 usage events and 49,152,000 tokens. The comparison programs were the native arm64 executables from ccusage 20.1.4 and Tokscale 4.26.1. The previous Tracker binary was 1.7.0 build 8.

## Terminal at rest

The [terminal benchmark](../tools/benchmark_terminal.py) opened each default Claude view offline in a 116 × 32 pseudo-terminal. It allowed two seconds for initial rendering, then measured 20 seconds without input or new logs. The table shows the medians of three trials with alternating order. CPU time is the sum of user and system time over the interval. Resident memory (RSS) was sampled once a second. Bytes count writes to the terminal after initial rendering.

| Terminal | CPU in 20 s | Median RSS | Bytes written |
| --- | ---: | ---: | ---: |
| Tracker · Hours | 0.91 ms | 5.83 MiB | 0 |
| Tokscale · Overview | 137.68 ms | 63.27 MiB | 4,035 |

The dashboards present different information. This measures the cost of leaving their default screens open. It excludes startup, interaction, live appends and battery use. The harness checks the totals through each CLI before opening the terminals.

## Command-line reports

The [CLI benchmark](../tools/benchmark.py) rotates the tool order over seven runs. Each pair starts with a fresh application cache and then repeats the same command in a new process. Executable loading is primed and the operating system’s file cache stays warm. Times include process startup and output. The harness checks the token sum after timing and rejects any mismatch. Every cell is a median. RSS is the peak reported by macOS `wait4`.

| Logs | Tool | First run | Repeat | CPU first / repeat | Peak MiB first / repeat |
| --- | --- | ---: | ---: | ---: | ---: |
| Claude | Tracker build 9 | 16.76 ms | 7.25 ms | 41.63 / 6.82 ms | 10.86 / 9.55 |
| Claude | Tracker build 8 | 274.82 ms | 24.17 ms | 271.35 / 22.16 ms | 12.30 / 10.73 |
| Claude | ccusage | 10.49 ms | 10.08 ms | 35.98 / 34.28 ms | 23.58 / 23.38 |
| Claude | Tokscale | 518.58 ms | 61.62 ms | 394.92 / 235.00 ms | 72.45 / 58.86 |
| Codex | Tracker build 9 | 14.97 ms | 6.48 ms | 36.67 / 6.05 ms | 9.81 / 8.58 |
| Codex | Tracker build 8 | 260.44 ms | 11.11 ms | 257.00 / 9.07 ms | 10.42 / 9.25 |
| Codex | Tokscale | 481.02 ms | 49.12 ms | 288.97 / 220.52 ms | 71.80 / 57.41 |

Tracker outputs hourly CSV with quota fields. Tokscale outputs hourly JSON. The ccusage command groups Claude usage by day and uses costs supplied by the fixture. It was fastest on the first Claude run. The tools perform different calculations and the synthetic sessions contain no competing writers. Real log sizes, duplicates, disk conditions and background activity can change the ranking.

## Reproduce

Run from the repository root on macOS with Xcode Command Line Tools and Python 3. The scripts use temporary home and cache paths. They do not install the peer tools. Pass paths to native executables to include peers or an older Tracker, omitting any unavailable flags. Replace `build/tbt` with the bundled binary to measure the distribution build.

```sh
make build/tbt
python3 tools/benchmark.py --provider claude --runs 7 --tbt build/tbt \
  --ccusage /path/to/ccusage --tokscale /path/to/tokscale --baseline /path/to/older/tbt
python3 tools/benchmark.py --provider codex --runs 7 --tbt build/tbt \
  --tokscale /path/to/tokscale --baseline /path/to/older/tbt

# Only the idle sampler needs psutil.
python3 -m venv build/bench-env
build/bench-env/bin/pip install psutil
build/bench-env/bin/python tools/benchmark_terminal.py --tbt build/tbt \
  --tokscale /path/to/tokscale --runs 3 --seconds 20
```

The app and CLI need no Python packages. Run `make test` separately to exercise appends, incomplete writes, late arrivals, duplicate records, cache recovery and terminal restoration.
