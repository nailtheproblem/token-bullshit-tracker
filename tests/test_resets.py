"""Offline, end-to-end checks against known token counts and reset instants."""
import csv
from datetime import datetime, timedelta, timezone
import io
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from live_support import Probe, isolated, PROBE

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from verify import check_codex_logs, prepare, verify as verify_bands
from verify_index import verify as verify_index
from benchmark_live import event


CLI = Path(os.environ.get("TBT_BIN", PROBE.with_name("tbt")))
SCANNER = Path(os.environ.get("TBT_PROBE", PROBE))
BASE = datetime(2026, 2, 1, tzinfo=timezone.utc)
EXPORTS = {"overview": (), "resets": ("--resets",), "curve": ("--curve",),
           "steps": ("--index", "--steps"), "hourly": ("--index", "--hourly"),
           "daily": ("--index",), "evidence": ("--index-evidence",), "observed": ("--steps",)}
FAST, NORMAL, UNKNOWN = "priority", "default", None


def seconds(minute):
    return int(BASE.timestamp()) + minute * 60


def sample(minute, weekly, short, amount=100, tier=NORMAL, w=600, s=240, seq=None, swap=False):
    limits = {"plan_type": "pro", "limit_id": "codex"}
    if weekly is not None:
        limits["secondary" if swap else "primary"] = dict(window_minutes=10080, used_percent=weekly,
                                                        resets_at=seconds(w))
    if short is not None:
        limits["primary" if swap else "secondary"] = dict(window_minutes=300, used_percent=short,
                                                        resets_at=seconds(s))
    p = dict(type="token_count", model="gpt-6.3-astra", rate_limits=limits)
    if amount:
        usage = dict(total_tokens=amount, input_tokens=amount - 10,
                     cached_input_tokens=amount // 2, output_tokens=10)
        p["info"] = dict(last_token_usage=usage, total_token_usage=dict(
            total_tokens=(seq or minute) * 1000))
    if tier:
        p["service_tier"] = tier
    return dict(timestamp=(BASE + timedelta(minutes=minute)).isoformat(), type="event_msg", payload=p)


def rows(data, key):
    return list(csv.DictReader(io.StringIO(data[key])))


def steps(data):
    return [(int(r["from_used_pct"]), int(r["to_used_pct"]), int(r["total_tokens"]))
            for r in rows(data, "steps")]


def boundaries(data):
    return {(r["timing"], r["reset_kst"][11:]) for r in rows(data, "resets")}


def summary(data):
    return [(int(r["raw_tokens"]), int(r["measured_tokens"]), float(r["measured_pp"] or 0),
             int(r["fast_tokens"]), int(r["unknown_speed_tokens"]))
            for r in reversed(rows(data, "hourly"))]


class Resets(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.env = isolated(self.root)
        self.probe = Probe(self.env, SCANNER)
        self.addCleanup(self.probe.close)

    def append(self, name, *items):
        path = self.root / "sessions" / (name + ".jsonl")
        with path.open("ab") as file:
            return file.write(b"".join(json.dumps(x).encode() + b"\n" for x in items))

    def cli(self, mode, key, **env):
        args = ["--5h"] if mode == "s" else []
        return subprocess.run([CLI, "--codex", *args, *EXPORTS[key]], env={**self.env, **env},
                              check=True, capture_output=True, text=True, timeout=15).stdout

    def check_exports(self, mode, live):
        def compare(state, count):
            self.assertEqual(state["bytes"], count)
            for key in (*EXPORTS, "weekly", "short", "credits"):
                self.assertEqual(state[key], live[key], (mode, key))

        compare(self.probe.scan(mode.upper()), 0)
        with Probe(self.env, SCANNER) as restarted:
            compare(restarted.scan(mode), 0)
        # Independent process and empty cache. Copy synthetic inputs only.
        with tempfile.TemporaryDirectory() as directory:
            cold = Path(directory)
            for name in ("sessions", "archived_sessions"):
                shutil.copytree(self.root / name, cold / name)
            count = sum(p.stat().st_size for p in cold.rglob("*.jsonl"))
            with Probe(isolated(cold), SCANNER) as fresh:
                compare(fresh.scan(mode), count)
        for key in EXPORTS:
            self.assertEqual(self.cli(mode, key), live[key], (mode, key))
        for key in ("hourly", "daily"):
            verify_index(rows(live, key), rows(live, "evidence"))
        if rows(live, "curve"):
            verify_bands(rows(live, "overview"), rows(live, "curve"))

    def test_reset_matrix(self):
        # Opening samples have no denominator. For each known epoch the
        # remaining samples each close exactly one point. No inference from
        # the tracker's flags, speed weighting, cache or timestamps.
        minutes = (40, 55, 61, 65, 80, 95, 115, 121, 130)
        amounts = (100, 200, 300, 400, 500, 600, 700, 800, 900)
        for turn, (w, s) in enumerate(((60, 120), (120, 60), (60, 60), (63, 63), (58, 118), (63, 120))):
            order = (NORMAL, FAST, UNKNOWN) if turn < 3 else (NORMAL, UNKNOWN, FAST)
            tiers = [order[(turn + i) % 3] for i in range(len(minutes))]
            def readings(cut, initial):
                before = sum(m < cut for m in minutes)
                return [initial+i if m < cut else i-before for i, m in enumerate(minutes)]
            weekly, short = readings(w, 80), readings(s, 50)
            for mode, cut, levels in (("w", w, weekly), ("s", s, short)):
                with self.subTest(w=w, s=s, mode=mode):
                    for file in (self.root / "sessions").glob("*.jsonl"):
                        file.unlink()
                    previous = None
                    for i, minute in enumerate(minutes):
                        record = sample(minute, weekly[i], short[i], amounts[i], tiers[i],
                                        w if minute < w else w+10080, s if minute < s else s+300,
                                        swap=i % 2 == 0)
                        size = self.append(str(i % 2), record)
                        live = self.probe.scan(mode)
                        if previous:
                            self.assertEqual(live["bytes"], size)
                            self.assertEqual(live["old_overview"], previous["overview"])
                            self.assertEqual(live["old_steps"], previous["steps"])
                        self.assertEqual(live["weekly"], [seconds(minute), seconds(w if minute < w else w+10080),
                                                          weekly[i]])
                        self.assertEqual(live["short"], [seconds(minute), seconds(s if minute < s else s+300),
                                                         short[i]])
                        previous = live
                    eligible = [i for i, m in enumerate(minutes) if i and not minutes[i-1] < cut <= m]
                    self.assertEqual(steps(live), [(levels[i-1], levels[i], amounts[i]) for i in eligible])
                    self.assertEqual(boundaries(live), {("scheduled", f"{9+cut//60:02}:{cut%60:02}:00")})
                    expected = []
                    for h in range(3):
                        group = [i for i, m in enumerate(minutes) if m//60 == h]
                        paired = [i for i in group if i in eligible and not h*60 < cut < h*60+60]
                        expected.append((sum(amounts[i] for i in group), sum(amounts[i] for i in paired),
                                         len(paired), sum(amounts[i] for i in paired if tiers[i] == FAST),
                                         sum(amounts[i] for i in paired if tiers[i] == UNKNOWN)))
                    self.assertEqual(summary(live), expected)
                    day, = rows(live, "daily")
                    # The index uses all local tokens; coverage is separate.
                    self.assertEqual(int(day["measured_tokens"]), sum(r[1] for r in expected))
                    self.assertAlmostEqual(float(day["tokens_per_1pct"]),
                                           sum(amounts) / sum(r[2] for r in expected))
                    self.check_exports(mode, live)

    def around_reset(self, deadline=60):
        return [sample(40, 86, 30, w=deadline), sample(55, 87, 31, 200, FAST, w=deadline),
                sample(61, 0, 32, 300, NORMAL, w=10140), sample(65, 1, 33, 500, FAST, w=10140),
                sample(69, 2, 34, 600, UNKNOWN, w=10140)]

    def test_late_expired_readings(self):
        self.append("a", *self.around_reset())
        original = self.probe.scan("w")
        for minute in (60, 61, 64, 71):
            # A quota-only notification delivered at expiry, concurrent with
            # the fresh baseline, or after it cannot move the boundary.
            self.append("late", sample(minute, 87, None, 0, w=60))
            current = self.probe.scan("w")
            for key in (*EXPORTS, "weekly", "short"):
                self.assertEqual(current[key], original[key], (minute, key))
        self.check_exports("w", current)

    def test_late_token_preserves_other_window(self):
        self.append("a", *self.around_reset())
        self.probe.scan("w")
        self.append("b", sample(64, 87, 32, 400, FAST, w=60))
        weekly = self.probe.scan("w")
        self.assertEqual(boundaries(weekly), {("scheduled", "10:00:00")})
        self.assertEqual(steps(weekly), [(86, 87, 200), (0, 1, 900), (1, 2, 600)])
        self.assertEqual(summary(weekly)[-1], (1800, 1500, 2, 900, 600))
        self.check_exports("w", weekly)
        short = self.probe.scan("s")
        self.assertEqual(boundaries(short), set())
        self.assertEqual(summary(short)[-1], (1800, 1800, 3, 900, 600))
        self.assertEqual(steps(short), [(30, 31, 200), (31, 32, 300), (32, 33, 900), (33, 34, 600)])
        self.check_exports("s", short)

    def test_retired_deadline_after_early_reset(self):
        self.append("a", *self.around_reset(240))
        self.append("b", sample(64, 87, 32, 400, FAST, w=240))
        self.append("c", sample(71, 88, None, 0, w=241))
        weekly = self.probe.scan("w")
        self.assertEqual(weekly["weekly"], [seconds(69), seconds(10140), 2])
        self.assertEqual(boundaries(weekly), {("observed", "10:01:00")})
        self.assertEqual(steps(weekly), [(86, 87, 200), (0, 1, 900), (1, 2, 600)])
        self.assertEqual(summary(weekly)[-1], (1800, 0, 0, 0, 0))
        self.check_exports("w", weekly)

    def test_split_copies(self):
        # Identical token identity. One copy supplies only weekly evidence,
        # another only short, and an older fragment arrives last.
        self.append("a", sample(1, 4, None), sample(5, 5, None, 200, FAST))
        self.probe.scan("s")
        self.append("b", sample(5, None, 15, 200, FAST))
        self.probe.scan("s")
        self.append("c", sample(1, None, 13))
        self.append("d", sample(1, 4, None), sample(5, 5, None, 200, FAST))
        for mode, first, last in (("s", 13, 15), ("w", 4, 5)):
            with self.subTest(mode=mode):
                live = self.probe.scan(mode)
                self.assertEqual(live["weekly"], [seconds(5), seconds(600), 5])
                self.assertEqual(live["short"], [seconds(5), seconds(240), 15])
                self.assertEqual(steps(live), [(first, last, 200)])
                self.assertEqual(summary(live), [(300, 200, last-first, 200, 0)])
                self.check_exports(mode, live)

    def test_conflict_on_only_one_window(self):
        self.append("a", sample(1, 4, 13), sample(5, 5, 15, 200, FAST))
        self.probe.scan("w")
        self.append("b", sample(5, 9, 15, 200, FAST))
        live = self.probe.scan("w")
        self.assertEqual(summary(live), [(300, 0, 0, 0, 0)])
        self.assertEqual(steps(live), [])
        self.assertIn("conflict", rows(live, "overview")[0]["flags"])
        self.assertEqual(live["weekly"], [seconds(1), seconds(600), 4])
        self.check_exports("w", live)
        short = self.probe.scan("s")
        self.assertEqual(summary(short), [(300, 200, 2, 200, 0)])
        self.assertEqual(steps(short), [(13, 15, 200)])
        self.check_exports("s", short)

    def test_recovery_in_all_exports(self):
        self.append("a", *(sample(m, v, 50+i) for i, (m, v) in
                           enumerate([(40, 39), (55, 40), (79, 39), (105, 39), (121, 40), (135, 41)])))
        weekly = self.probe.scan("w")
        self.assertEqual(steps(weekly), [(39, 40, 100), (40, 41, 400)])
        self.assertEqual(summary(weekly)[-1], (200, 200, 1, 0, 0))
        self.assertEqual(rows(weekly, "overview")[-1]["change_pp"], "1")
        self.assertEqual(rows(weekly, "overview")[-1]["tokens_per_pp"], "200")
        self.assertEqual(float(rows(weekly, "curve")[0]["change_pp"]), 2)
        self.check_exports("w", weekly)
        short = self.probe.scan("s")
        self.assertEqual(summary(short)[-1], (200, 200, 2, 0, 0))
        self.check_exports("s", short)

    def test_complementary_speed_and_plan(self):
        partial = sample(5, 5, None, 200, UNKNOWN)
        del partial["payload"]["rate_limits"]["plan_type"]
        served = sample(5, None, 15, 200, NORMAL)
        served["payload"]["served_service_tier"] = FAST
        self.append("a", sample(1, 4, 13), partial)
        self.append("b", served)
        for mode in ("w", "s"):
            live = self.probe.scan(mode)
            row, = rows(live, "evidence")
            self.assertEqual((row["quota_plan"], row["fast_tokens"], row["unknown_speed_tokens"],
                              row["requested_speed_tokens"]), ("pro", "200", "0", "0"))
            self.check_exports(mode, live)
        # A genuine plan disagreement still excludes the comparison.
        other = sample(5, 5, 15, 200, FAST)
        other["payload"]["rate_limits"]["plan_type"] = "plus"
        self.append("c", other)
        self.assertEqual(rows(self.probe.scan("s"), "evidence")[0]["quota_plan"], "mixed")

    def test_three_copies_at_tolerance(self):
        self.append("a", sample(1, 4, 13))
        for name, shift in (("b", 90), ("c", 45), ("d", 0)):
            record = sample(5, 5, 14, 200, FAST)
            for slot in ("primary", "secondary"):
                record["payload"]["rate_limits"][slot]["resets_at"] += shift
            self.append(name, record)
        self.assertEqual(steps(self.probe.scan("w")), [(4, 5, 200)])
        other = sample(5, 5, 14, 200, FAST)
        other["payload"]["rate_limits"]["primary"]["resets_at"] += 91
        self.append("e", other)
        weekly = self.probe.scan("w")
        self.assertEqual(steps(weekly), [])
        self.assertEqual(weekly["weekly"], [seconds(1), seconds(600), 4])
        self.assertEqual(weekly["short"], [seconds(5), seconds(240)+90, 14])
        self.assertEqual(steps(self.probe.scan("s")), [(13, 14, 200)])

    def test_exact_boundary_duplicates(self):
        self.append("a", sample(47, 86, 80, w=60, s=60), sample(59, 87, 81, 200, FAST, w=60, s=60),
                    sample(60, 0, 0, 300, UNKNOWN, w=10140, s=360),
                    sample(61, 1, 1, 400, NORMAL, w=10140, s=360))
        self.probe.scan("s")
        self.append("b", sample(60, 87, 81, 300, UNKNOWN, w=60, s=60),
                    sample(61, 87, 81, 0, w=60, s=60))
        for mode in ("s", "w"):
            live = self.probe.scan(mode)
            self.assertEqual(boundaries(live), {("scheduled", "10:00:00")})
            self.assertEqual(summary(live), [(300, 200, 1, 200, 0), (700, 400, 1, 0, 0)])
            self.assertEqual(steps(live)[-1], (0, 1, 400))
            self.check_exports(mode, live)

    def test_expired_deadline_tolerance_on_either_side_of_new_baseline(self):
        self.append("a", sample(40, 86, 30, w=60, s=60), sample(55, 87, 31, 200, FAST, w=60, s=60),
                    sample(60, 0, 0, 300, UNKNOWN, w=10140, s=360),
                    sample(62, 1, 1, 500, FAST, w=10140, s=360),
                    sample(69, 2, 2, 600, NORMAL, w=10140, s=360))
        self.probe.scan("w")
        for minute in (60, 61):
            old = sample(minute, 87, 31, 0, w=60, s=60)
            for key in ("primary", "secondary"):
                old["payload"]["rate_limits"][key]["resets_at"] += 90
            self.append("late", old)
            for mode in ("w", "s"):
                live = self.probe.scan(mode)
                self.assertEqual(boundaries(live), {("scheduled", "10:00:00")})
                self.assertEqual(steps(live)[-2:], [(0, 1, 500), (1, 2, 600)])
                self.assertEqual(summary(live)[-1], (1400, 1100, 2, 500, 0))
                self.check_exports(mode, live)

    def test_origin_cache_invalidation(self):
        cache = Path(self.env["TBT_CACHE"])
        cache.mkdir(exist_ok=True)
        credit = cache / "codex-reset-credits.json"
        labels = cache / "codex-reset-labels.json"
        posts = cache / "codex-reset-supplement.json"
        a = dict(time=seconds(60), account="test", count=1, weekly=seconds(240), available={"x": 0})
        b = dict(time=seconds(62), account="test", count=0, weekly=seconds(10140), available={})
        credit.write_text(json.dumps([a, b]))
        first, second, *rest = self.around_reset(240)
        self.append("a", first, second)
        self.probe.scan("w")
        self.append("a", *rest)

        def source(expected, reused=False):
            live = self.probe.scan("w")
            self.assertEqual(live["reused"], reused)
            self.assertEqual(rows(live, "resets")[0]["reset_source"], expected)
            self.assertEqual(live["resets"], self.cli("w", "resets"))
            return live

        source("likely_banked")
        cached = source("likely_banked", True)
        self.assertEqual(cached["credits"], [seconds(62), 0, seconds(10140), 0])
        labels.write_text(json.dumps({f"weekly-{seconds(61)}": 4}))
        source("banked_manual")
        labels.unlink()
        credit.write_text(json.dumps([a, dict(b, count=1, available={"x": 0})]))
        source("possible_openai")
        posts.write_text(json.dumps([dict(time=seconds(61), id=123)]))
        source("likely_openai")
        replacement = cache / "new.json"
        replacement.write_text(json.dumps([dict(time=seconds(61), id=456)]))
        replacement.replace(posts)
        self.assertTrue(rows(source("likely_openai"), "resets")[0]["source_url"].endswith("/456"))
        posts.unlink()
        credit.unlink()
        self.assertEqual(source("unknown")["credits"], [0, 0, 0, 0])
        source("unknown", True)

    def test_reference_and_target_on_different_cycles(self):
        # Three reference days with identical token mixes, 2,000 Standard
        # tokens for 2 pp per hour. On day four weekly resets first, then
        # short at 11:00 KST. Old-window copies arrive after each reset.
        target = 3 * 1440
        weekly = 0
        for day in range(4):
            short = 0
            for hour in range(4):
                t = day * 1440 + hour * 60
                if day == 3 and hour == 2:
                    short = 0
                w = target if day < 3 else target + 10080
                s = day*1440 + 300 if day < 3 else target + (120 if hour < 2 else 420)
                tiers = ((NORMAL, NORMAL) if day < 3 else
                         [(FAST, NORMAL), (NORMAL, FAST), (FAST, FAST), (UNKNOWN, NORMAL)][hour])
                self.append("a", sample(t+1, weekly, short, 0, w=w, s=s))
                for offset, tier in zip((8, 17), tiers):
                    weekly += 2 if tier == FAST else 1
                    short += 2 if tier == FAST else 1
                    self.append("a", sample(t+offset, weekly, short, 1000, tier, w=w, s=s))
            if day == 2:
                weekly = 0
                self.probe.scan("w")
        self.probe.scan("w")
        self.append("late", sample(target+9, 24, 2, 0, w=target, s=target+120),
                    sample(target+129, 8, 6, 0, w=target+10080, s=target+120))
        for mode in ("w", "s"):
            live = self.probe.scan(mode)
            day = rows(live, "daily")[0]
            self.assertEqual([int(day[k]) for k in ("raw_tokens", "measured_tokens", "fast_tokens",
                                                     "unknown_speed_tokens", "speed_excluded_hours")],
                             [8000, 8000, 4000, 1000, 1])
            # Count all 12 pp directly. Only the known-speed subset can
            # be compared: 4,000 Fast + 2,000 Standard predicts 10 pp.
            self.assertEqual([float(day[k]) for k in ("measured_pp", "observed_pp", "expected_pp", "score")],
                             [12, 10, 10, 0])
            self.assertAlmostEqual(float(day["tokens_per_1pct"]), 8000 / 12)
            self.check_exports(mode, live)

    def test_fractional_endpoints_round_trip_and_detect_edits(self):
        for a, b in [(48.888888881, 48.999999996), (39.9, 40.000000001), (99.999999999, 100),
                     (40, math.nextafter(40, 41)), (49.9999999999, 50.0000000001), (0.1, 0.3)]:
            for file in (self.root / "sessions").glob("*.jsonl"):
                file.unlink()
            self.append("a", sample(1, a, a), sample(2, b, b))
            for mode, prefix in (("w", "weekly"), ("s", "five_hour")):
                with self.subTest(a=a, b=b, mode=mode):
                    live = self.probe.scan(mode.upper())
                    self.check_exports(mode, live)
                    hours = rows(live, "overview")
                    h, = hours
                    self.assertEqual([float(h[prefix+"_start"]), float(h[prefix+"_end"]),
                                      float(h["change_pp"])], [a, b, b-a])
                    for key in ("daily", "hourly"):
                        self.assertEqual(float(rows(live, key)[0]["measured_pp"]), b-a)
                    prepare(hours)
                    check_codex_logs(hours, self.root)
                    changed = format(math.nextafter(b-a, math.inf), ".17g")
                    with self.assertRaisesRegex(ValueError, "Change mismatch"):
                        prepare([dict(h, change_pp=changed)])
                    bands = rows(live, "curve")
                    if float(bands[0]["change_pp"]):
                        bands[0]["change_pp"] = changed
                        with self.assertRaisesRegex(ValueError, "change_pp"):
                            verify_bands(rows(live, "overview"), bands)

    def test_fractional_peak_and_original_log_check(self):
        peak, last = 40.000000001, 40.000000002
        records = [sample(m, v, v) for m, v in
                   [(40, 39), (55, peak), (79, 39.9), (105, 39.9), (121, 40), (135, last)]]
        self.append("a", *records)
        self.append("duplicate", records[1], records[-1])
        for mode in ("w", "s"):
            live = self.probe.scan(mode)
            self.check_exports(mode, live)
            hours = rows(live, "overview")
            prepare(hours)
            check_codex_logs(hours, self.root)
            h = hours[-1]
            self.assertEqual(float(h["prior_peak_pp"]), peak)
            self.assertEqual(float(h["change_pp"]), last-peak)
            with self.assertRaisesRegex(ValueError, "Change mismatch"):
                prepare([dict(h, prior_peak_pp="40")])

    def test_near_integer_readings_do_not_invent_a_whole_step(self):
        self.append("a", sample(1, 39, 38), sample(2, 40.000000001, 38.999999999, 200, FAST),
                    sample(3, 41, 40, 300, NORMAL))
        for mode, start in (("w", 39), ("s", 38)):
            live = self.probe.scan(mode)
            self.assertEqual(steps(live), [(start, start+2, 500)])
            self.assertEqual(rows(live, "steps")[0]["averaged"], "1")
            self.assertEqual(rows(live, "observed"), [])
            self.check_exports(mode, live)

    def test_legacy_hourly_csv_without_peak(self):
        # Earlier exports used decimal endpoints and no prior_peak_pp column.
        self.append("a", sample(1, 39.9, 10), sample(2, 40, 11))
        hour, = rows(self.probe.scan("w"), "overview")
        del hour["prior_peak_pp"]
        hour.update(weekly_start="39.9", weekly_end="40", change_pp="0.1")
        prepare([hour])
        with self.assertRaisesRegex(ValueError, "Change mismatch"):
            prepare([dict(hour, change_pp="0.1000000001")])

    def test_fractional_band_contrasts_and_large_rates(self):
        for a, b in ((40, math.nextafter(40, 41)), (22.5, 23.5000000001),
                     (26.5, 27.5000001), (45.31919768967035, 45.31919769067034)):
            with self.subTest(a=a, b=b):
                for file in (self.root / "sessions").glob("*.jsonl"):
                    file.unlink()
                self.append("a", *(sample(m, v, v, 1_000_000) for m, v in
                                   [(1, a), (11, b), (61, 57.350165861778436), (71, 91.90203142443497)]))
                live = self.probe.scan("W")
                self.assertLessEqual(abs(int(rows(live, "overview")[0]["tokens_per_pp"]) -
                                         1_000_000 / (b-a)), 0.5)
                self.check_exports("w", live)

    def test_large_cache_partial_tail_and_external_publish(self):
        log = self.root / "sessions" / "large.jsonl"
        log.write_bytes(b"".join(event(i) for i in range(4096)))
        first = self.probe.scan("w")
        cache, = (self.root / "cache").rglob("*.bin")
        self.assertGreater(cache.stat().st_size, 512 * 1024)
        with cache.open("rb") as reader:
            original = reader.read()
            line = event(4096)
            with log.open("ab") as f:
                f.write(line[:67])
            partial = self.probe.scan("w")
            self.assertEqual(partial["bytes"], 67)
            self.assertEqual(partial["overview"], first["overview"])
            with log.open("ab") as f:
                f.write(line[67:])
            appended = self.probe.scan("w")
            self.assertEqual((appended["last_total"], appended["bytes"]), (409700, len(line)))
            reader.seek(0)
            self.assertEqual(reader.read(), original)
        # A second process has already published the next complete prefix.
        with log.open("ab") as f:
            f.write(event(4097))
        external = self.cli("w", "overview")
        caught_up = self.probe.scan("w")
        self.assertEqual(caught_up["overview"], external)
        self.assertEqual((caught_up["last_total"], caught_up["bytes"]), (409800, 0))
        self.assertFalse(list(cache.parent.glob("*.tmp")))
        self.check_exports("w", caught_up)
        # A disposable truncated cache must cause a fresh parse.
        cache.write_bytes(b"truncated")
        fresh = self.probe.scan("W")
        self.assertEqual(fresh["bytes"], log.stat().st_size)
        self.assertEqual(fresh["overview"], external)


if __name__ == "__main__":
    unittest.main()
