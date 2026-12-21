"""Recompute quota bands and contrasts from two local CSV exports using exact fractions."""
import argparse
import csv
import json
import time
from datetime import datetime
from fractions import Fraction as F
from itertools import groupby
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check(row, key, expected, tolerance=0):
    text = row[key]
    if expected is None or expected == "unbounded":
        ok = text == (expected or "")
    else:
        ok = bool(text) and abs(F(text) - expected) <= tolerance
    require(ok, f"{row['from_kst']} {row['range_used_pct']} {key}: {text!r}, expected {expected}")


def summarize(rows, skip=0, cached=True):
    tokens = points = runs = 0
    end = None
    for r in rows:
        if r["mask"] & skip:
            continue
        runs += end != r["start_ms"]
        end = r["end_ms"]
        tokens += r["tokens"] - (0 if cached else int(r["matched_cached"]))
        points += r["b"] - r["a"]
    return tokens, points, runs


def compare(halves, **options):
    a, b = (summarize(rows, **options) for rows in halves)
    t, p, n = a
    u, q, m = b
    if not (t and p and u and q):
        return None, None, None
    def change(x, y):
        return 100 * (F(t, u) * y / x - 1)
    return (change(p, q), change(p + n, max(0, q - m)),
            change(p - n, q + m) if p > n else "unbounded")


def prepare(rows):
    previous = -1
    for r in rows:
        hour = int(r["hour_utc"])
        require(hour > previous, "Duplicate or unordered hours")
        previous = hour
        r["mask"] = int(r["flags_mask"])
        key = "weekly_" if "weekly_start" in r else "five_hour_"
        r["a"], r["b"] = (F(r[key + x] or -1) for x in ("start", "end"))
        ok = 0 <= r["a"] <= r["b"] <= 100 and r["a"] < 100 and not (r["mask"] & ~(1 | 8 | 64))
        r["tokens"] = int(r["total"]) - int(r["unpaired"]) if ok else 0
        require(r["tokens"] == int(r["matched_tokens"]) >= 0, f"Denominator mismatch at {hour}")
        if r["tokens"]:
            require(int(r["start_ms"]) < int(r["end_ms"]), f"Invalid endpoints at {hour}")
            require(int(r["matched_cached"]) + int(r["matched_output"]) <= r["tokens"], "Invalid components")
            require(F(r["change_pp"]) == r["b"] - r["a"], f"Change mismatch at {hour}")


def verify(hours, bands):
    prepare(hours)
    require(bands, "No exported cycles")
    cycles = 0
    previous_end = 0
    for key, group in groupby(bands, lambda r: (int(r["cycle_start_s"]), int(r["cycle_end_s"]))):
        start, end = key
        require(previous_end <= start < end, "Overlapping or invalid cycles")
        previous_end = end
        rows = list(group)
        require(len(rows) == 12, "Expected two halves and ten bands per cycle")
        require(not any(start < int(r["boundary_s"]) < end for r in hours), "Reset inside a cycle")
        active = [r for r in hours if start <= int(r["hour_utc"]) * 3600 <= end - 3600
                  and not r["mask"] & 4 and int(r["total"]) > 0]
        usable = [r for r in active if r["tokens"]]
        require(active, f"No activity for {start}")
        for width, offset in [(50, 0), (10, 2)]:
            parts = []
            for lo in range(0, 100, width):
                hi = lo + width
                # Written as interval membership independently of the app's floor/ceil implementation.
                parts.append([r for r in usable if lo <= r["a"] and r["b"] <= hi
                              and (r["a"] < hi or hi == 100)])
            for i, subset in enumerate(parts):
                row = rows[offset + i]
                require(row["range_used_pct"] == f"{i*width}-{(i+1)*width}", "Unexpected band order")
                t, p, runs = summarize(subset)
                check(row, "local_tokens", sum(int(r["total"]) for r in active))
                check(row, "hours", len(subset))
                check(row, "runs", runs)
                check(row, "missing_hours", len(active) - len(usable))
                check(row, "excluded_crossings", len(usable) - sum(map(len, parts)))
                check(row, "dip_hours", sum(bool(r["mask"] & 8) for r in subset))
                check(row, "total_tokens", t)
                check(row, "cached_tokens", sum(int(r["matched_cached"]) for r in subset))
                check(row, "output_tokens", sum(int(r["matched_output"]) for r in subset))
                check(row, "change_pp", p)
                check(row, "tokens_per_pp", t / p if p else None, F(1, 2))
                check(row, "pp_per_million", p * 1000000 / t if t else None, F(51, 10**8))
            if width == 50:
                fields = ["relative_drain_pct", "scenario_low_pct", "scenario_high_pct",
                          "no_dips_pct", "no_partial_pct", "without_cache_reads_pct"]
                values = (*compare(parts), compare(parts, skip=8)[0], compare(parts, skip=1)[0],
                          compare(parts, cached=False)[0])
                for name, value in zip(fields, values):
                    check(rows[1], name, value, F(1, 10**7))
        cycles += 1
    return cycles


def check_codex_logs(hours, root):
    """Optional slower pass over the original JSONL, independent of the native binary cache."""
    groups = {}
    window = 10080 if "weekly_start" in hours[0] else 300
    for folder in ("sessions", "archived_sessions"):
        for path in (root / folder).rglob("*.jsonl"):
            if path.is_symlink() or not path.is_file():
                continue
            previous = 0
            with path.open("rb") as f:
                for line in f:
                    if b'"token_count"' not in line or not line.endswith(b"\n"):
                        continue
                    event = json.loads(line)
                    body = event.get("payload") or {}
                    if event.get("type") != "event_msg" or body.get("type") != "token_count":
                        continue
                    when = datetime.fromisoformat(event["timestamp"].replace("Z", "+00:00"))
                    ms = int(when.timestamp()) * 1000 + when.microsecond // 1000
                    info = body.get("info") or {}
                    cumulative = (info.get("total_token_usage") or {}).get("total_tokens", 0)
                    usage = info.get("last_token_usage") or {}
                    if cumulative and previous == cumulative:
                        usage = {}
                    previous = cumulative or previous
                    limits = body.get("rate_limits") or {}
                    percent = None
                    if limits.get("limit_id") in (None, "codex"):
                        for slot in ("primary", "secondary"):
                            limit = limits.get(slot) or {}
                            if limit.get("window_minutes") == window:
                                percent = limit.get("used_percent")
                    groups.setdefault(ms // 3600000, []).append(
                        (ms, usage.get("total_tokens", 0), usage.get("cached_input_tokens", 0),
                         usage.get("output_tokens", 0), percent))
    complete = checked = 0
    readings = {(ms, F(str(p))) for data in groups.values() for ms, _, _, _, p in data if p is not None}
    for row in hours:
        hour = int(row["hour_utc"])
        if hour >= int(time.time()) // 3600:
            continue
        events = groups.get(hour, [])
        require(sum(x[1] for x in events) == int(row["total"]), f"Raw token mismatch at {hour}")
        complete += 1
        if row["tokens"]:
            a, b = int(row["start_ms"]), int(row["end_ms"])
            require((a, row["a"]) in readings and (b, row["b"]) in readings, f"Unknown endpoint at {hour}")
            for index, key in enumerate(("matched_tokens", "matched_cached", "matched_output"), start=1):
                raw = sum(x[index] for x in events if a < x[0] <= b)
                require(raw == int(row[key]), f"Raw {key} mismatch at {hour}")
            checked += 1
    print(f"Verified {complete} completed hours and {checked} matched intervals against Codex logs.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hourly", type=Path)
    parser.add_argument("bands", type=Path)
    parser.add_argument("--codex-home", type=Path, help="Cross-check complete hours against Codex logs")
    args = parser.parse_args()
    with args.hourly.open(newline="") as hourly, args.bands.open(newline="") as bands:
        records = list(csv.DictReader(hourly))
        count = verify(records, list(csv.DictReader(bands)))
    if args.codex_home:
        check_codex_logs(records, args.codex_home)
    print(f"Verified {count} cycles and {count * 12} rows against hourly evidence.")
