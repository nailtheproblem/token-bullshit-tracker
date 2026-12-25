"""Reconstruct the Bullshit Index from hourly evidence with exact rational arithmetic."""
import argparse
import csv
import datetime as dt
from collections import defaultdict
from fractions import Fraction as F
from pathlib import Path


def require(ok, message):
    if not ok:
        raise ValueError(message)


def match(row, key, expected):
    actual = row[key]
    if expected is None:
        ok = not actual
    elif isinstance(expected, str):
        ok = expected == actual
    else:
        # Large token counts divided by fractional quota changes can lose
        # a few low bits in the native double-precision calculation.
        tolerance = F(1, 10**7)
        if key == "tokens_per_1pct":
            tolerance = max(tolerance, abs(expected) * F(1, 10**12))
        ok = actual and abs(F(actual) - expected) <= tolerance
    require(ok, f"{row['day_kst']} {key} is {actual!r}, expected {expected}")


def metadata(row):
    return tuple(row[k] for k in ("provider", "window", "model_filter", "closed_before_hour_utc", "source_error"))


def read_hours(records, meta):
    days = defaultdict(list)
    previous = -1
    for r in records:
        require(metadata(r) == meta, "Source, selection or hour cutoff differs between files")
        hour = int(r["hour_utc"])
        require(previous < hour < int(meta[3]), "Duplicate, unordered or open hour")
        previous = hour
        day = (hour + 9) // 24
        expect = dt.date(1970, 1, 1) + dt.timedelta(days=day)
        require(r["day_kst"] == expect.isoformat(), "KST day mismatch")
        first, last = F(r["first_pp"]), F(r["last_pp"])
        mask = int(r["flags_mask"])
        valid = 0 <= first < 100 and first <= last <= 100 and not (mask & ~(1 | 8 | 64))
        raw, unpaired = int(r["raw_tokens"]), int(r["unpaired"])
        tokens = max(0, raw - unpaired) if valid else 0
        match(r, "matched_tokens", tokens)
        cache, output = int(r["matched_cached"]), int(r["matched_output"])
        require(raw > 0 and 0 <= cache <= tokens and 0 <= output <= tokens - cache,
                "Inconsistent counters")
        peak = F(r.get("prior_peak_pp", "0"))
        require(0 <= peak <= 100, "Invalid previous quota peak")
        r.update(t=tokens, c=cache, o=output, p=last - first, day=day, dip=bool(mask & 8),
                 measured_change=max(F(), last - max(first, peak)),
                 usable=tokens and r["model"] not in ("", "Unknown") and
                 0 < int(r["start_ms"]) < int(r["end_ms"]))
        days[day].append(r)
    return days


def pool(records):
    t = sum(h["t"] for h in records)
    c = sum(h["c"] for h in records)
    o = sum(h["o"] for h in records)
    p = sum((h["p"] for h in records), F())
    runs = sum(not i or records[i - 1]["end_ms"] != r["start_ms"] for i, r in enumerate(records))
    return t, c, o, p, runs


def peers(work, candidates):
    t, c, o, _, _ = pool(work)
    def near(x, y, limit):
        return max(x, y) <= 2 * min(x, y) and abs(x - y) <= limit
    return [h for h in candidates if
            near(1 - F(c, t), 1 - F(h["c"], h["t"]), F(5, 100)) and
            near(F(o, t), F(h["o"], h["t"]), F(1, 100))]


GATE_EPSILON = F(1, 10**9)


def score(actual, expected):
    value = 100 * (1 - expected / actual) if actual > expected else F(0)
    edge = 20 * round(value / 20)
    return F(edge) if abs(value - edge) < F(1, 10**10) else value


def level(value):
    return min(5, 1 + value // 20)


def expected(pairs, skip=None, clean=False, exclude_cache=False):
    total = actual = F(0)
    for work, past in pairs:
        t, c, _, p, _ = pool([h for h in work if not clean or not h["dip"]])
        u, k, _, q, _ = pool([h for h in past if h["day"] != skip and (not clean or not h["dip"])])
        if exclude_cache:
            t -= c
            u -= k
        if not t or not u or (clean and not q):
            return None, None
        total += F(t, u) * q
        actual += p
    return actual, total


def verify(scores, records):
    require(scores, "No exported days")
    meta = metadata(scores[0])
    days = read_hours(records, meta)
    hourly = "hour_kst" in scores[0]
    require(hourly == ("hour_utc" in scores[0]), "Incomplete hourly columns")
    periods = [(day, [r]) for day in sorted(days, reverse=True) for r in reversed(days[day])] if hourly else [
        (day, days[day]) for day in sorted(days, reverse=True)]
    require(len(scores) == len(periods), "Missing score or evidence")
    count = 0
    for (day, work), row in zip(periods, scores):
        require(metadata(row) == meta and row["day_kst"] == work[0]["day_kst"], "Wrong source or day")
        if hourly:
            hour = int(work[0]["hour_utc"])
            match(row, "hour_utc", str(hour))
            match(row, "hour_kst", f"{(hour + 9) % 24:02d}:00")
        match(row, "to_date", int(not hourly and day == (int(meta[3]) + 9) // 24))
        models = {r["model"] for r in work if r["usable"]}
        pairs = []
        for model in models:
            target = [r for r in work if r["model"] == model and r["usable"]]
            prior = [r for i in range(day - 28, day) for r in days.get(i, ())
                     if r["usable"] and r["model"] == model]
            ref = peers(target, prior)
            if len(ref) >= 12 and len({h["day"] for h in ref}) >= 3 and pool(ref)[3] + GATE_EPSILON >= 5:
                pairs.append((target, ref))
        actual, estimate = expected(pairs)
        chosen = [h for w, _ in pairs for h in w]
        prior = [h for _, p in pairs for h in p]
        dates = {h["day"] for h in prior}
        tokens = sum(h["t"] for h in chosen)
        raw = sum(int(h["raw_tokens"]) for h in work)
        # The direct rate can use an account reading without a known model or history.
        if "tokens_per_1pct" in row:
            measured = [h for h in work if h["t"] and 0 < int(h["start_ms"]) < int(h["end_ms"])]
            covered = sum(h["t"] for h in measured)
            points = sum((h["measured_change"] for h in measured), F())
            match(row, "measured_tokens", covered)
            match(row, "measured_hours", len(measured))
            match(row, "measured_pp", points if measured else None)
            rate = raw / points if points and not int(meta[4]) else None
            match(row, "tokens_per_1pct", rate)
        share = F(100 * tokens, raw)
        status = ("Incomplete source data" if int(meta[4]) else
                  "No aligned single-model hours" if not models else
                  "Limited reference history" if not pairs else
                  "Fewer than 3 matched hours" if not hourly and len(chosen) < 3 else
                  "Less than 50% token coverage" if share < 50 else
                  "Expected usage below 1 pp" if hourly and estimate + GATE_EPSILON < 1 else
                  "Expected usage below 3 pp" if not hourly and estimate + GATE_EPSILON < 3 else "Measured")
        for key, value in dict(status=status, raw_tokens=raw, scored_tokens=tokens,
                               coverage_percent=share, active_hours=len(work), scored_hours=len(chosen),
                               models=len(pairs), reference_hours=len(prior), reference_days=len(dates),
                               dip_hours=sum(h["dip"] for h in chosen), observed_pp=actual if pairs else None,
                               expected_pp=estimate if pairs else None).items():
            match(row, key, value)
        if status != "Measured":
            for key in ("score", "level", "relative_drain_percent", "rounding_low", "rounding_high",
                        "omit_day_low", "omit_day_high", "no_cache_score", "no_dips_score", "rounding_status"):
                match(row, key, None)
            continue
        count += 1
        result = score(actual, estimate)
        match(row, "score", result)
        match(row, "level", level(result))
        match(row, "relative_drain_percent", 100 * (actual / estimate - 1))
        for sign, key in [(-1, "rounding_low"), (1, "rounding_high")]:
            a = b = F(0)
            for target, ref in pairs:
                t, _, _, p, r = pool(target)
                u, _, _, q, s = pool(ref)
                a += max(0, p + sign * r)
                b += F(t, u) * max(0, q - sign * s)
            bound = score(a, b)
            match(row, key, bound)
            if sign < 0:
                status = ("No excess" if not result else
                          "Inconclusive" if not bound else
                          "Lower level possible" if level(bound) < level(result) else "Level holds")
                match(row, "rounding_status", status)
        omitted = [score(*expected(pairs, skip=i)) for i in dates]
        match(row, "omit_day_low", min(omitted))
        match(row, "omit_day_high", max(omitted))
        for key, opts in [("no_cache_score", {"exclude_cache": True}), ("no_dips_score", {"clean": True})]:
            a, b = expected(pairs, **opts)
            match(row, key, score(a, b) if a is not None else None)
    return count


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("index", type=Path)
    parser.add_argument("evidence", type=Path)
    args = parser.parse_args()
    with args.index.open(newline="") as a, args.evidence.open(newline="") as b:
        rows = list(csv.DictReader(a))
        scored = verify(rows, csv.DictReader(b))
        unit = "hours" if "hour_kst" in rows[0] else "days"
        print(f"Verified {len(rows)} active {unit}, {scored} scored, {len(rows)-scored} unrated")
