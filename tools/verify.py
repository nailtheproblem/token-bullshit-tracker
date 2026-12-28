"""Recompute quota bands and contrasts from two local CSV exports using exact fractions."""
import argparse
import csv
import json
import math
import time
from datetime import datetime
from fractions import Fraction as F
from itertools import groupby
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def binary64(value):
    """Exact rational value of a native double, including rounding after an operation."""
    return F.from_float(float(value))


def exported(value):
    """The numeric value of the CSV's 17-significant-digit representation."""
    return F(format(float(value), ".17g"))


def displayed(value, digits):
    """Native fixed-width outputs round once, at the displayed decimal place."""
    return F(format(value, f".{digits}f")) if math.isfinite(value) else None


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
        points += r["points"]
        if "prior_peak_pp" in r:
            points = binary64(points)
    return tokens, points, runs


def compare(halves, **options):
    a, b = (summarize(rows, **options) for rows in halves)
    t, p, n = a
    u, q, m = b
    if not (t and p and u and q):
        return None, None, None
    if "prior_peak_pp" in halves[0][0]:
        # The two published drain rates are divided after separate
        # binary64 operations. Algebraic cancellation loses significant
        # digits near zero, especially for the upper rounding scenario.
        x, y = float(p), float(q)
        before, after = x * 1e6 / t, y * 1e6 / u
        relative = displayed(100 * (after / before - 1), 8) if before and after else None
        # The native scenario treats an almost zero lower denominator as zero.
        if abs(x - n) < 1e-9:
            x = n
        if abs(y - m) < 1e-9:
            y = m
        ratio = float(t) / u
        low = displayed(100 * (ratio * max(0, y - m) / (x + n) - 1), 8)
        high = displayed(100 * (ratio * (y + m) / (x - n) - 1), 8) if x > n else "unbounded"
        return relative, low, high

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
        # New exports round-trip each input. Subtracting the printed decimal
        # fractions directly can differ from the difference of the stored
        # doubles. Keep the exact decimal rule for legacy files.
        precise = "prior_peak_pp" in r
        read = binary64 if precise else F
        r["a"], r["b"] = (read(r[key + x] or -1) for x in ("start", "end"))
        peak = read(r.get("prior_peak_pp", "0"))
        require(0 <= peak <= 100, f"Invalid previous quota peak at {hour}")
        r["points"] = read(max(F(), r["b"] - max(r["a"], peak)))
        ok = 0 <= r["a"] <= r["b"] <= 100 and r["a"] < 100 and not (r["mask"] & ~(1 | 8 | 64))
        r["tokens"] = int(r["total"]) - int(r["unpaired"]) if ok else 0
        require(r["tokens"] == int(r["matched_tokens"]) >= 0, f"Denominator mismatch at {hour}")
        if r["tokens"]:
            require(int(r["start_ms"]) < int(r["end_ms"]), f"Invalid endpoints at {hour}")
            require(int(r["matched_cached"]) + int(r["matched_output"]) <= r["tokens"], "Invalid components")
        if ok:
            expected = exported(r["points"]) if precise else r["points"]
            require(r["change_pp"] and F(r["change_pp"]) == expected, f"Change mismatch at {hour}")


def verify(hours, bands):
    prepare(hours)
    require(bands, "No exported cycles")
    precise = "prior_peak_pp" in hours[0]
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
                check(row, "change_pp", exported(p) if precise else p)
                if precise:
                    check(row, "tokens_per_pp", displayed(float(t) / float(p), 0) if p else None)
                    check(row, "pp_per_million", displayed(float(p) * 1e6 / t, 6) if t else None)
                else:
                    check(row, "tokens_per_pp", t / p if p else None, F(1, 2))
                    check(row, "pp_per_million", p * 1000000 / t if t else None, F(51, 10**8))
            if width == 50:
                fields = ["relative_drain_pct", "scenario_low_pct", "scenario_high_pct",
                          "no_dips_pct", "no_partial_pct", "without_cache_reads_pct"]
                values = (*compare(parts), compare(parts, skip=8)[0], compare(parts, skip=1)[0],
                          compare(parts, cached=False)[0])
                for name, value in zip(fields, values):
                    check(rows[1], name, value, 0 if precise else F(1, 10**7))
        cycles += 1
    return cycles


def check_codex_logs(hours, root):
    """Optional slower pass over the original JSONL, independent of the native binary cache."""
    groups = {}
    readings = set()
    read = binary64 if "prior_peak_pp" in hours[0] else lambda p: F(str(p))
    window = 10080 if "weekly_start" in hours[0] else 300
    for folder in ("sessions", "archived_sessions"):
        for path in (root / folder).rglob("*.jsonl"):
            if path.is_symlink() or not path.is_file():
                continue
            previous = 0
            model = "Unknown"
            with path.open("rb") as f:
                for line in f:
                    if not line.endswith(b"\n") or (b'"token_count"' not in line and b'"turn_context"' not in line):
                        continue
                    event = json.loads(line)
                    body = event.get("payload") or {}
                    if event.get("type") == "turn_context":
                        model = body.get("model") or "Unknown"
                        continue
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
                    if limits.get("limit_id") in (None, "codex"):
                        for slot in ("primary", "secondary"):
                            limit = limits.get(slot) or {}
                            if limit.get("window_minutes") == window:
                                percent = limit.get("used_percent")
                                if percent is not None:
                                    readings.add((ms, read(percent)))
                    # All copies can supply endpoints. Only one contributes
                    # tokens for the same time, model and nonzero counter.
                    group = groups.setdefault(ms // 3600000, {})
                    key = (ms, body.get("model") or model, cumulative) if cumulative else len(group)
                    total = usage.get("total_tokens", 0)
                    if key not in group or group[key][1] < total:
                        group[key] = (ms, total, usage.get("cached_input_tokens", 0),
                                      usage.get("output_tokens", 0))
    complete = checked = 0
    for row in hours:
        hour = int(row["hour_utc"])
        if hour >= int(time.time()) // 3600:
            continue
        events = groups.get(hour, {}).values()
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
