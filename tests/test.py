"""End-to-end tests using synthetic local logs and mock provider CLIs."""
import csv
import io
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile
import unittest


CLI = Path(os.environ.get("TBT_BIN", Path(__file__).resolve().parents[1] / "build" / "tbt"))


def sample(hm, used, cumulative, tokens=100, reset=1800000000, window="primary"):
    usage = {
        "total_tokens": tokens,
        "input_tokens": tokens - 10,
        "cached_input_tokens": 60,
        "output_tokens": 10,
    }
    limits = {
        "limit_id": "codex",
        window: {
            "used_percent": used,
            "window_minutes": 10080,
            "resets_at": reset,
        },
    }
    return {
        "timestamp": f"2026-01-01T{hm}:00.123Z",
        "type": "event_msg",
        "payload": {
            "type": "token_count",
            "info": {
                "total_token_usage": {"total_tokens": cumulative},
                "last_token_usage": usage,
            },
            "rate_limits": limits,
        },
    }


class ScanTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.env = dict(os.environ, CODEX_HOME=tmp.name, CLAUDE_CONFIG_DIR=tmp.name,
                        TBT_T3_SUMMARY=str(self.root / "summary.json"), TBT_CACHE=str(self.root / "cache"))
        self.env.update(TBT_RESET_FEED="off", TBT_CODEX=str(self.root / "mock-codex"), TBT_PROVIDER_LOGS=str(self.root / "provider"), TBT_GEMINI_HOME=tmp.name,
                        TBT_GEMINI_CACHE=str(self.root / "agy.json"), TBT_AGY=str(self.root / "mock-agy"))
        self.log = self.root / "sessions" / "test.jsonl"
        self.log.parent.mkdir()
        self.archive = self.root / "archived_sessions"
        self.archive.mkdir()

    def append(self, *events, path=None):
        with (path or self.log).open("a") as f:
            for event in events:
                print(json.dumps(event), file=f)

    def scan(self):
        p = subprocess.run([CLI], capture_output=True, text=True, env=self.env, check=True)
        self.stats = p.stderr
        return list(csv.DictReader(io.StringIO(p.stdout)))

    def test_denominator_uses_only_tokens_inside_readings(self):
        tail = sample("02:19", 8, 3800, tokens=1700)
        tail["payload"]["rate_limits"] = None
        self.append(sample("02:05", 10, 1800, tokens=1800),
                    sample("02:09", 11, 2100, tokens=300), tail,
                    sample("03:02", 12, 4200, tokens=400),
                    sample("03:04", 13, 4700, tokens=500))
        a, b = self.scan()
        self.assertEqual((a["total"], a["unpaired"], a["matched_tokens"]), ("3800", "3500", "300"))
        self.assertEqual((a["tokens_per_pp"], a["matched_cached"], a["matched_output"]), ("300", "60", "10"))
        self.assertEqual((b["tokens_per_pp"], b["matched_tokens"]), ("500", "500"))
        self.assertEqual(self.rows("--curve")[0]["total_tokens"], "800")

    def test_conflict_at_one_timestamp_and_flat_gap(self):
        self.append(sample("01:00", 2, 100), sample("01:00", 3, 200), sample("01:01", 5, 300),
                    sample("02:01", 6, 400), sample("02:32", 6, 500), sample("02:38", 7, 600))
        a, b = self.scan()
        self.assertIn("conflict", a["flags"])
        self.assertIn("gap", b["flags"])
        self.assertEqual([a["matched_tokens"], b["matched_tokens"]], ["0", "0"])

    def test_shared_endpoints_and_weighted_rate(self):
        self.append(sample("01:36", 44, 100), sample("01:59", 46, 1100, tokens=1000),
                    sample("02:01", 46, 1200), sample("02:21", 50, 1500, tokens=300),
                    sample("03:01", 50, 1600), sample("03:03", 54, 1900, tokens=300))
        lo, hi = self.rows("--curve")[:2]
        self.assertEqual((lo["runs"], lo["change_pp"], lo["total_tokens"]), ("1", "6", "1400"))
        self.assertEqual(lo["tokens_per_pp"], "233")
        self.assertEqual(hi["runs"], "1")
        self.assertAlmostEqual(float(hi["relative_drain_pct"]), 100 * (4/300 / (6/1400) - 1))
        self.assertAlmostEqual(float(hi["scenario_low_pct"]), 100 * (3/300 / (7/1400) - 1))
        self.assertAlmostEqual(float(hi["scenario_high_pct"]), 100 * (5/300 / (5/1400) - 1))

    def test_missing_deadlines_and_bad_components(self):
        invalid = sample("02:01", 7, 300)
        invalid["payload"]["info"]["last_token_usage"]["cached_input_tokens"] = 400
        self.append(sample("01:00", 1, 100, reset=0), sample("01:01", 2, 200, reset=0),
                    invalid, sample("02:04", 8, 400))
        a, b = self.scan()
        self.assertIn("deadline", a["flags"])
        self.assertIn("invalid", b["flags"])
        self.assertFalse(a["tokens_per_pp"] or b["tokens_per_pp"])

    def test_exact_checker_accepts_export_and_detects_changed_denominator(self):
        self.append(sample("01:01", 40, 100), sample("01:21", 46, 300, tokens=200),
                    sample("02:04", 50, 400), sample("02:14", 53, 500))
        hourly = self.root / "hourly.csv"
        bands = self.root / "bands.csv"
        tool = Path(__file__).resolve().parents[1] / "tools" / "verify.py"
        hourly.write_bytes(subprocess.check_output([CLI], env=self.env, stderr=subprocess.PIPE))
        bands.write_bytes(subprocess.check_output([CLI, "--curve"], env=self.env))
        subprocess.run(["python3", tool, hourly, bands, "--codex-home", self.root], check=True, stdout=subprocess.PIPE)
        rows = list(csv.DictReader(io.StringIO(hourly.read_text())))
        rows[0]["matched_tokens"] = "201"
        with hourly.open("w") as f:
            writer = csv.DictWriter(f, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
        result = subprocess.run(["python3", tool, hourly, bands], capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"Denominator mismatch", result.stderr)

    def test_independent_chunks_and_repeated_samples(self):
        self.append(sample("01:00", 40, 100), sample("01:15", 41, 200),
                    sample("02:00", 41, 300), sample("02:05", 41, 300),
                    sample("02:20", 42, 400), sample("03:00", 55, 500), sample("03:05", 56, 600))
        lo, hi = self.rows("--curve")[:2]
        self.assertEqual((lo["total_tokens"], lo["runs"], lo["change_pp"]), ("200", "2", "2"))
        self.assertEqual(hi["scenario_high_pct"], "unbounded")
        self.assertEqual(hi["scenario_low_pct"], "-100.00000000")
        self.assertEqual(hi["no_partial_pct"], "")

    def test_simultaneous_token_records_and_dip_sensitivity(self):
        self.append(sample("01:01", 45, 100), sample("01:02", 47, 200),
                    sample("01:03", 46, 300), sample("01:04", 48, 400),
                    sample("02:04", 52, 500), sample("02:15", 54, 600))
        self.append(sample("01:01", 45, 800, tokens=800), sample("01:04", 48, 1200, tokens=400),
                    path=self.archive / "other.jsonl")
        a, b = self.rows("--curve")[:2]
        self.assertEqual((a["total_tokens"], a["change_pp"], a["dip_hours"]), ("700", "3", "1"))
        self.assertEqual(b["no_dips_pct"], "")
        self.assertTrue(b["relative_drain_pct"])

    def test_saturated_readings_do_not_add_exposure(self):
        self.append(sample("01:30", 99, 100), sample("01:52", 100, 200),
                    sample("02:02", 100, 300), sample("02:22", 100, 400))
        self.assertEqual(self.rows("--curve")[1]["total_tokens"], "100")
        self.assertEqual(self.scan()[1]["matched_tokens"], "0")

    def test_no_logs(self):
        self.archive.rmdir()
        self.assertEqual(self.scan(), [])

    def test_origin_and_cross_hour(self):
        self.append({"type": "session_meta", "payload": {"originator": "T3 Code"}},
                    sample("14:55", 72, 50100), sample("15:01", 73, 50200))
        a, b = self.scan()
        self.assertEqual(a["total"], "100")
        self.assertEqual(b["T3"], "100")
        self.assertEqual(b["KST"], "2026-01-02 00:00")
        self.assertEqual(b["change_pp"], "1")
        self.assertEqual(b["uncached_input"], "30")
        self.assertEqual(b["output"], "10")
        self.assertEqual(float(b["pp_per_million"]), 10000)

    def test_repeated_samples_and_concurrent_sessions(self):
        self.append(sample("01:01", 43, 100), sample("01:03", 43, 100))
        self.append(sample("01:02", 44, 200), sample("01:04", 44, 300),
                    path=self.archive / "other.jsonl")
        row, = self.scan()
        self.assertEqual(row["total"], "300")
        self.assertEqual(row["change_pp"], "1")
        self.assertIn("reversal", row["flags"])

    def test_incremental_and_partial(self):
        self.append(sample("01:01", 1, 100))
        line = json.dumps(sample("01:03", 2, 200))
        with self.log.open("a") as f:
            f.write(line[:20])
        a = self.scan()
        self.assertEqual(a[0]["total"], "100")
        self.assertEqual(self.scan(), a)
        self.assertIn(", 0 log bytes read", self.stats)
        with self.log.open("a") as f:
            f.write(line[20:] + "\n")
        self.assertEqual(self.scan()[0]["total"], "200")
        self.assertIn(f", {len(line)+1} log bytes read", self.stats)

    def test_reset_and_gap(self):
        self.append(sample("01:01", 76, 100), sample("01:44", 79, 200),
                    sample("02:03", 0, 300, reset=1800604800))
        a, b = self.scan()
        self.assertIn("gap", a["flags"])
        self.assertIn("reset", b["flags"])
        self.assertEqual(a["change_pp"], "")
        self.assertEqual(b["pp_per_million"], "")

    def test_secondary_and_foreign_limit(self):
        foreign = sample("01:02", 96, 200)
        foreign["payload"]["rate_limits"]["limit_id"] = "other"
        self.append(sample("01:01", 40, 100, window="secondary"), foreign)
        row, = self.scan()
        self.assertEqual(row["weekly_end"], "40")
        self.assertEqual(row["total"], "200")

    def test_no_weekly_quota(self):
        event = sample("01:02", 8, 100)
        event["payload"]["rate_limits"]["primary"]["window_minutes"] = 300
        self.append(event)
        row, = self.scan()
        self.assertEqual(row["change_pp"], "")
        self.assertEqual(row["total"], "100")

    def test_archive_and_truncate(self):
        self.append(sample("01:01", 1, 100), sample("01:03", 2, 200))
        expected = self.scan()
        self.log.rename(self.archive / self.log.name)
        self.assertEqual(self.scan(), expected)
        (self.archive / self.log.name).write_text(json.dumps(sample("02:03", 2, 100)) + "\n")
        row, = self.scan()
        self.assertEqual(row["total"], "100")

    def test_huge_unrelated_line_and_nulls(self):
        self.log.write_text("x" * 1_200_000 + "\n")
        event = sample("01:04", 1, 100)
        event["payload"]["info"] = None
        self.append(event, sample("01:05", 2, 100))
        row, = self.scan()
        self.assertEqual(row["total"], "100")
        self.assertEqual(row["change_pp"], "1")

    def rows(self, *args):
        text = subprocess.check_output([CLI, *args], env=self.env, text=True, stderr=subprocess.PIPE)
        return list(csv.DictReader(io.StringIO(text)))

    def test_index_end_to_end_and_independent_checker(self):
        from datetime import datetime, timedelta, timezone
        import sys
        first = datetime(2026, 1, 1, 0, tzinfo=timezone.utc)
        self.append({"type": "turn_context", "payload": {"model": "alpha", "service_tier": "default"}})
        cumulative = percent = 0
        for day in range(4):
            for hour in range(4):
                for minute in [1, 10, 18]:
                    percent += (1 + (day == 3)) if minute == 18 else 0
                    cumulative += 100
                    event = sample("00:00", percent, cumulative)
                    when = first + timedelta(days=day, hours=hour, minutes=minute)
                    event["timestamp"] = when.strftime("%Y-%m-%dT%H:%M:%SZ")
                    self.append(event)
        result = self.rows("--index")
        self.assertEqual(len(result), 4)
        today = result[0]
        self.assertEqual((today["level"], today["status"], today["scored_hours"]), ("3", "Measured", "4"))
        self.assertEqual([float(today[k]) for k in ("score", "expected_pp", "observed_pp")], [50, 4, 8])
        self.assertEqual(today["rounding_status"], "Inconclusive")
        self.assertEqual([float(today[k]) for k in ("tokens_per_1pct", "measured_pp",
                                                    "measured_tokens", "measured_hours")], [150, 8, 800, 4])
        self.assertTrue(all(r["score"] == r["rounding_status"] == "" for r in result[1:]))
        self.assertEqual(self.rows("--index", "--model", "alpha")[0]["score"], today["score"])
        hours = self.rows("--index-evidence")
        self.assertEqual(len(hours), 16)
        self.assertEqual(sum(int(r["matched_tokens"]) for r in hours), 3200)
        verify = Path(__file__).resolve().parents[1] / "tools" / "verify_index.py"
        index, evidence = self.root / "daily.csv", self.root / "index-hours.csv"
        for path, rows in ((index, result), (evidence, hours)):
            with path.open("w", newline="") as file:
                writer = csv.DictWriter(file, fieldnames=list(rows[0]))
                writer.writeheader()
                writer.writerows(rows)
        command = [sys.executable, verify, index, evidence]
        subprocess.run(command, capture_output=True, check=True)
        reference = index.read_text()
        index.write_text(reference.replace(",150.0000000000,8.", ",151.0000000000,8.", 1))
        self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)
        index.write_text(reference.replace("Inconclusive", "Level holds", 1))
        self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)
        index.write_text(reference.replace(",50.0000000000,3,", ",51.0000000000,3,", 1))
        self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)

        hourly = self.rows("--index", "--hourly")
        self.assertEqual(len(hourly), 16)
        self.assertEqual([h["hour_kst"] for h in hourly[:4]], ["12:00", "11:00", "10:00", "09:00"])
        self.assertTrue(all(h["day_kst"] == "2026-01-04" and float(h["score"]) == 50
                            and h["reference_hours"] == "12" and h["to_date"] == "0" for h in hourly[:4]))
        self.assertTrue(all(h["status"] == "Limited reference history" and h["score"] == ""
                            for h in hourly[4:]))
        self.assertEqual(self.rows("--hourly", "--index", "--model", "alpha")[0]["score"], today["score"])
        self.assertEqual(self.rows("--index", "--daily"), result)
        with index.open("w", newline="") as file:
            writer = csv.DictWriter(file, fieldnames=list(hourly[0]))
            writer.writeheader()
            writer.writerows(hourly)
        checked = subprocess.run(command, capture_output=True, check=True)
        self.assertIn(b"16 active hours, 4 scored", checked.stdout)
        valid = index.read_text()
        for invalid in (valid.replace(",12:00,", ",13:00,", 1),
                        valid.replace(",50.0000000000,3,", ",51.0000000000,3,", 1)):
            index.write_text(invalid)
            self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)

    def test_index_late_mid_hour_reset(self):
        # The 09:30 KST deadline becomes a confirmed reset at 10:05.
        self.append({"type": "turn_context", "payload": {"model": "alpha", "service_tier": "default"}},
                    sample("00:01", 5, 100, reset=1767227400),
                    sample("00:15", 6, 200, reset=1767227400))
        self.assertEqual(self.rows("--index-evidence")[0]["matched_tokens"], "100")
        self.append(sample("01:05", 1, 300), sample("01:10", 2, 400))
        for args in ((), ("--model", "alpha")):
            previous, current = self.rows("--index-evidence", *args)
            self.assertTrue(int(previous["flags_mask"]) & 4)  # Reset
            self.assertEqual(previous["matched_tokens"], "0")
            self.assertEqual(current["matched_tokens"], "100")
            after, before = self.rows("--index", "--hourly", *args)
            self.assertEqual((before["hour_kst"], before["resets"], before["status"]),
                             ("09:00", "1", "No aligned single-model hours"))
            self.assertEqual((after["hour_kst"], after["resets"], after["status"]),
                             ("10:00", "0", "Limited reference history"))

    def test_index_two_resets_confirmed_in_one_hour(self):
        # A late 09:30 reset and the next 14:30 reset both surface at 14:xx.
        def event(hm, used, total, deadline):
            e = sample(hm, used, total, reset=deadline)
            e["payload"]["rate_limits"]["primary"]["window_minutes"] = 300
            return e
        early = 1767227400  # 09:30 KST
        later = early + 5 * 3600
        self.append({"type": "turn_context", "payload": {"model": "alpha"}},
                    event("00:01", 8, 100, early), event("00:15", 9, 200, early),
                    event("05:05", 2, 300, later))
        self.assertEqual(self.rows("--5h", "--index-evidence")[0]["matched_tokens"], "0")
        self.append(event("05:35", 1, 400, later + 5 * 3600))
        for args in ((), ("--model", "alpha")):
            evidence = self.rows("--5h", "--index-evidence", *args)
            self.assertEqual(len(evidence), 2)
            self.assertTrue(all(int(r["flags_mask"]) & 4 and r["matched_tokens"] == "0"
                                for r in evidence))
            hours = self.rows("--5h", "--index", "--hourly", *args)
            self.assertEqual([(r["hour_kst"], r["resets"]) for r in hours],
                             [("14:00", "1"), ("09:00", "1")])
            self.assertTrue(all(r["status"] == "No aligned single-model hours" for r in hours))
            self.assertEqual(self.rows("--5h", "--index", *args)[0]["resets"], "2")
        resets = self.rows("--5h", "--resets")
        self.assertEqual({r["reset_kst"] for r in resets},
                         {"2026-01-01 09:30:00", "2026-01-01 14:30:00"})
        self.assertLessEqual(max(int(r["hours"]) for r in resets), 4)

    def test_index_rejects_conflicting_modes_and_mixed_hours(self):
        self.append({"type": "turn_context", "payload": {"model": "A"}},
                    sample("01:01", 1, 100), sample("01:02", 2, 200),
                    {"type": "turn_context", "payload": {"model": "B"}}, sample("01:04", 3, 300))
        row, = self.rows("--index")
        self.assertEqual((row["status"], row["score"]), ("No aligned single-model hours", ""))
        self.assertEqual((float(row["tokens_per_1pct"]), row["measured_tokens"]), (150, "200"))
        self.assertEqual(self.rows("--index", "--model", "A")[0]["tokens_per_1pct"], "")
        self.assertEqual(self.rows("--index-evidence")[0]["model"], "")
        self.assertEqual(self.rows("--index", "--hourly")[0]["status"], "No aligned single-model hours")
        for opts in (("--hourly", "--daily"), ("--hourly", "--period", "2026-01-01"),
                     ("--hourly", "--metric", "total"), ("--hourly", "--gemini-cli"),
                     ("--hourly", "--tui"), ("--hourly", "--watch")):
            self.assertEqual(subprocess.run([CLI, "--index", *opts], env=self.env, capture_output=True).returncode, 2)
        self.assertEqual(subprocess.run([CLI, "--index-evidence", "--hourly"], env=self.env,
                                        capture_output=True).returncode, 2)
        for arg in ("--index-evidence", "--watch", "--gemini-cli", "--week", "--curve", "--models"):
            self.assertEqual(subprocess.run([CLI, "--index", arg], env=self.env,
                                             capture_output=True).returncode, 2)

    def test_legacy_environment_opt_out_and_new_precedence(self):
        new = self.root / "cache"
        old = self.root / "old"
        middle = self.root / "middle"
        self.env["TBD_CACHE"] = str(middle)
        self.env["TUSD_CACHE"] = str(old)
        self.append(sample("01:00", 1, 200))
        self.assertEqual(self.scan()[0]["total"], "100")
        self.assertTrue(new.exists())
        self.assertFalse(old.exists())
        self.assertFalse(middle.exists())
        del self.env["TBT_CACHE"]
        self.assertEqual(self.scan()[0]["total"], "100")
        self.assertTrue(middle.exists())
        self.assertFalse(old.exists())
        del self.env["TBD_CACHE"]
        self.assertEqual(self.scan()[0]["total"], "100")
        self.assertTrue(old.exists())

    def test_tracker_help(self):
        help_text = subprocess.check_output([CLI, "--help"], text=True, env=self.env)
        self.assertTrue(help_text.startswith("Token BS Tracker\nUsage: tbt "))
        self.assertNotIn("tbd ", help_text)

    def trends(self, *extra):
        return self.rows("--month", "--period", "2026-01-05", *extra)

    def test_trends_match_closed_periods_and_kst_days(self):
        prior = sample("00:00", 2, 100, tokens=200)
        prior["timestamp"] = "2025-12-01T06:00:00.000Z"
        midnight = sample("00:00", 2, 300, tokens=300)
        midnight["timestamp"] = "2025-12-31T15:00:00Z"
        self.append({"type": "turn_context", "payload": {"model": "A"}}, prior,
                    midnight, sample("00:00", 2, 300, tokens=300),
                    {"type": "turn_context", "payload": {"model": "B"}},
                    sample("00:01", 2, 400), sample("00:02", 0, 500))
        rows = self.trends()
        total = rows[0]
        self.assertEqual((total["start_kst"], total["end_exclusive_kst"]),
                         ("2026-01-01 00:00", "2026-02-01 00:00"))
        self.assertEqual([total[k] for k in ["total", "prior_total", "events", "delta"]],
                         ["500", "200", "3", "300"])
        self.assertEqual(float(total["change_percent"]), 150)
        self.assertAlmostEqual(float(total["per_24h"]), 500 / 31, places=5)
        self.assertEqual([r["scope"] for r in rows], ["selection", "provider", "model", "model"])
        self.assertEqual([r["model"] for r in rows[2:]], ["A", "B"])
        self.assertEqual([r["delta"] for r in rows[2:]], ["100", ""])
        model = self.trends("--codex", "--model", "A", "--metric", "uncached")[0]
        self.assertEqual((model["value"], model["delta"], model["total"]), ("240", "100", "300"))
        days = self.trends("--daily")
        hours = self.trends("--hourly")
        self.assertEqual((len(days), len(hours)), (31, 744))
        self.assertEqual((days[0]["value"], hours[0]["value"], hours[9]["value"]), ("500", "300", "200"))
        self.assertEqual((days[1]["value"], days[1]["delta"]), ("", ""))
        week = self.rows("--week", "--period", "2026-01-01")[0]
        self.assertEqual((week["start_kst"], week["value"]), ("2025-12-29 00:00", "500"))
        weekly = self.rows("--week")
        self.assertEqual(sum(r["scope"] == "selection" for r in weekly), 12)

    def test_trends_waits_for_another_indexer(self):
        import fcntl
        self.append(sample("01:00", 0, 100))
        self.trends("--codex")
        lock, = (self.root / "cache").glob("history-*.sqlite3.lock")
        args = [CLI, "--month", "--period", "2026-01-05", "--codex"]
        with lock.open("r+") as stream:
            fcntl.flock(stream, fcntl.LOCK_EX)
            with subprocess.Popen(args, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True) as proc:
                try:
                    with self.assertRaises(subprocess.TimeoutExpired):
                        proc.wait(timeout=0.2)
                    self.append(sample("01:15", 0, 200))
                finally:
                    fcntl.flock(stream, fcntl.LOCK_UN)
                out, err = proc.communicate(timeout=10)
                self.assertEqual(proc.returncode, 0, err)
                self.assertEqual(next(csv.DictReader(io.StringIO(out)))["value"], "200")

    def test_trends_index_append_move_rewrite_and_deletion(self):
        self.append(sample("01:00", 0, 100))
        self.assertEqual(self.trends("--codex")[0]["value"], "100")
        args = [CLI, "--month", "--period", "2026-01-05", "--codex"]
        run = subprocess.run(args, check=True, text=True, env=self.env, capture_output=True)
        self.assertIn("1 files, 0 log bytes read", run.stderr)
        line = json.dumps(sample("01:10", 0, 200))
        with self.log.open("a") as f:
            f.write(line[:-8])
        self.assertEqual(self.trends()[0]["total"], "100")
        with self.log.open("a") as f:
            print(line[-8:], file=f)
        self.assertEqual(self.trends()[0]["total"], "200")
        moved = self.archive / self.log.name
        self.log.rename(moved)
        self.log.write_bytes(moved.read_bytes())
        self.assertEqual(self.trends()[0]["total"], "200")
        moved.unlink()
        self.assertEqual(self.trends()[0]["total"], "200")
        self.log.write_text(json.dumps(sample("04:00", 2, 999, tokens=500)) + "\n" + " "*2048 + "\n")
        self.assertEqual(self.trends()[0]["total"], "500")
        self.log.write_text(json.dumps(sample("05:00", 5, 100)) + "\n")
        self.assertEqual(self.trends()[0]["total"], "100")
        self.log.unlink()
        result = self.trends()
        self.assertEqual((len(result), result[0]["value"], result[0]["change_percent"]), (1, "", ""))

    def test_trends_dedup_old_claude_logs_and_reselect_winner(self):
        path = self.root / "projects" / "a.jsonl"
        path.parent.mkdir()
        copy = path.with_name("b.jsonl")
        event = {"timestamp": "2026-01-01T01:32:00Z", "type": "assistant", "requestId": "rq-1",
                 "message": {"id": "msg-1", "model": "A", "usage": {"input_tokens": 2,
                             "cache_creation_input_tokens": 4, "cache_read_input_tokens": 40,
                             "output_tokens": 14}}}
        early = dict(event, timestamp="2026-01-01T00:02:00Z")
        self.append(event, early, early, path=path)
        self.append(dict(event, timestamp="2026-01-01T02:00:00Z"), path=copy)
        for log in [path, copy]:
            os.utime(log, (1672527600, 1672527600))
        self.assertEqual(self.rows("--claude"), [])
        total = self.trends("--claude")[0]
        self.assertEqual((total["total"], total["input_and_writes"], total["events"]), ("60", "6", "1"))
        self.assertEqual(self.trends("--hourly")[9]["value"], "60")
        path.unlink()
        hourly = self.trends("--hourly")
        self.assertEqual((hourly[9]["value"], hourly[11]["value"]), ("", "60"))
        self.append(early, path=copy)
        hourly = self.trends("--hourly")
        self.assertEqual((hourly[9]["value"], hourly[11]["value"]), ("60", ""))

    def test_trends_source_isolation_and_no_provider_calls(self):
        self.append(sample("05:00", 1, 100))
        script = self.root / "mock-agy"
        marker = self.root / "invoked"
        script.write_text(f'#!/bin/sh\ntouch "{marker}"\n')
        script.chmod(0o700)
        self.env["TBT_CODEX"] = str(script)
        row = [1767243600000, 0, 1, 20, 50, 5, 30, 12, "one"]
        (self.root / "agy.json").write_text(json.dumps({"version": 1, "strings": ["gemini-test"],
                                               "databases": {"db": {"c": [row, row]}}}))
        folder = self.root / "tmp" / "repo" / "chats"
        folder.mkdir(parents=True)
        message = {"type": "gemini", "timestamp": "2026-01-02T05:10:00Z", "model": "gemini-test",
                   "tokens": {"input": 22, "cached": 12, "output": 5, "thoughts": 10, "total": 37}}
        (folder / "session-one.json").write_text(json.dumps({"messages": [message]}))
        summary = {"readAt": "2026-01-02T00:00:00Z", "buckets": [
            {"day": "2026-01-01", "provider": "codex", "model": "A", "totals": {"outputTokens": 9999}}]}
        (self.root / "summary.json").write_text(json.dumps({"entries": [{"summary": summary}]}))
        totals = self.trends()
        self.assertEqual(totals[0]["total"], "242")
        self.assertEqual([r["total"] for r in totals if r["scope"] == "provider"], ["100", "105", "37"])
        self.assertEqual(self.trends("--gemini-cli", "--model", "gemini-test")[0]["total"], "37")
        self.assertFalse(marker.exists())

    def test_trends_unknown_gaps_invalid_counters_and_csv_safety(self):
        invalid = sample("01:00", 1, 400)
        invalid["payload"]["info"]["last_token_usage"]["cached_input_tokens"] = 1000
        self.append({"type": "turn_context", "payload": {"model": '=model,"x"'}},
                    sample("01:05", 1, 100), invalid, {"type": "user", "text": "EXCLUDE_MY_PROMPT"})
        row = self.trends()[-1]
        self.assertEqual((row["model"], row["total"], row["prior_total"], row["change_percent"]),
                         ("\'=model,\"x\"", "100", "", ""))
        for file in (self.root / "cache").glob("history*"):
            self.assertNotIn(b"EXCLUDE_MY_PROMPT", file.read_bytes())
            self.assertNotIn(bytes(str(self.root), "utf8"), file.read_bytes())
        self.assertEqual(self.rows("--month", "--period", "2026-02-02")[0]["change_percent"], "")

    def test_trends_invalid_requests(self):
        for args in [("--week", "--month"), ("--week", "--curve"), ("--month", "--t3"),
                     ("--month", "--hourly", "--daily"), ("--week", "--watch"),
                     ("--period", "2026-01-01"), ("--month", "--period", "2026-02-30"),
                     ("--month", "--period", "2035-01-01"), ("--month", "--metric", "cost"),
                     ("--month", "--claude", "--codex"), ("--week", "--model", "missing")]:
            result = subprocess.run([CLI, *args], capture_output=True, env=self.env)
            self.assertEqual(result.returncode, 2, args)

    def test_model_switch_mixed_hours_and_cached_context(self):
        self.append({"type": "turn_context", "payload": {"model": "model-A"}},
                    sample("01:01", 11, 100), sample("01:15", 12, 200))
        self.assertEqual(self.rows("--model", "model-A")[0]["tokens_per_pp"], "100")
        self.append(sample("01:17", 12, 300),
                    {"type": "turn_context", "payload": {"model": "model-B"}},
                    sample("01:45", 13, 400), sample("02:03", 14, 500))
        a, = self.rows("--model", "model-A")
        self.assertEqual(a["total"], "300")
        self.assertIn("mixed", a["flags"])
        self.assertEqual(a["tokens_per_pp"], "")
        self.assertEqual(a["weekly_end"], "")
        b, c = self.rows("--model", "model-B")
        self.assertEqual(b["total"], "100")
        self.assertEqual(c["tokens_per_pp"], "100")
        self.assertEqual(self.scan()[0]["tokens_per_pp"], "150")
        self.assertEqual(subprocess.check_output([CLI, "--models"], env=self.env, text=True).splitlines(),
                         ["model-A", "model-B"])

    def test_flat_hour_and_three_hour_pool(self):
        self.append(sample("01:25", 3, 100), sample("01:50", 4, 200),
                    sample("02:05", 4, 300), sample("02:34", 4, 400),
                    sample("03:02", 6, 500), sample("05:01", 6, 600))
        a, b, c, d = self.scan()
        self.assertEqual(a["tokens_per_pp"], "100")
        self.assertEqual(b["tokens_per_pp"], "")
        self.assertEqual(c["tokens_per_pp"], "50")
        self.assertEqual(c["tokens_per_pp_3h"], "133")
        self.assertEqual(d["tokens_per_pp_3h"], "")

    def test_no_ratio_for_reset_or_gap(self):
        self.append(sample("01:50", 68, 100), sample("02:10", 69, 200),
                    sample("03:00", 70, 300), sample("04:00", 0, 400, reset=1800604800))
        _, _, gap, reset = self.scan()
        for row in (gap, reset):
            self.assertEqual(row["tokens_per_pp"], "")
            self.assertEqual(row["tokens_per_pp_3h"], "")

    def test_claude_dedup_and_cache_writes(self):
        from datetime import datetime, timezone
        path = self.root / "projects" / "claude.jsonl"
        path.parent.mkdir()
        event = {
            "timestamp": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
            "type": "assistant", "entrypoint": "t3-code", "requestId": "r1",
            "message": {"id": "m1", "model": "example-sonnet",
                        "usage": {"input_tokens": 3, "cache_read_input_tokens": 100,
                                  "cache_creation_input_tokens": 5, "output_tokens": 12}},
        }
        self.append(event, event, path=path)
        self.append(sample("00:00", 5, 100))
        row, = self.rows("--claude", "--model", "example-sonnet")
        self.assertEqual(row["total"], "120")
        self.assertEqual(row["T3"], "120")
        self.assertEqual(row["uncached_input"], "8")
        self.assertEqual(row["tokens_per_pp"], "")
        self.assertEqual(self.scan()[0]["total"], "100")

    def test_t3_snapshot_is_separate(self):
        path = self.root / "summary.json"
        self.env["TBT_T3_SUMMARY"] = str(path)
        summary = {"readAt": "2026-01-02T00:00:00Z", "buckets": [
            {"day": "2026-01-01", "provider": "antigravity", "model": "example-gemini",
             "sourcePath": "/private/example", "totals": {"uncachedInputTokens": 5,
             "cachedInputTokens": 20, "cacheCreationTokens": 3, "outputTokens": 30,
             "reasoningTokens": 12}}]}
        old = {"readAt": "2026-01-01T00:00:00Z", "buckets": []}
        path.write_text(json.dumps({"entries": [{"summary": summary}, {"summary": old}]}))
        row, = self.rows("--t3")
        self.assertEqual(row["total"], "58")
        self.assertEqual(row["model"], "example-gemini")
        self.assertNotIn("sourcePath", row)
        self.assertEqual(self.scan(), [])

    def test_dual_codex_windows(self):
        events = [sample("02:10", 10, 100), sample("02:20", 11, 200)]
        for i, event in enumerate(events):
            event["payload"]["rate_limits"]["secondary"] = {
                "window_minutes": 300, "used_percent": 13 + i * 4,
                "resets_at": 1800000000,
            }
        self.append(*events)
        self.assertEqual(self.rows()[0]["change_pp"], "1")
        self.assertEqual(self.rows("--5h")[0]["change_pp"], "4")
        self.assertEqual(self.rows("--5h")[0]["five_hour_end"], "17")
        weekly, = self.rows("--index", "--steps")
        short, = self.rows("--index", "--steps", "--5h")
        self.assertEqual((weekly["change_pp"], float(weekly["tokens_per_1pct"])), ("1", 100))
        self.assertEqual((short["change_pp"], short["averaged"], float(short["tokens_per_1pct"])),
                         ("4", "1", 25))
        self.assertEqual(float(self.rows("--index", "--hourly")[0]["tokens_per_1pct"]), 200)
        self.assertEqual(float(self.rows("--index", "--hourly", "--5h")[0]["tokens_per_1pct"]), 50)

    def test_claude_t3_windows_and_attribution(self):
        from datetime import datetime, timezone, timedelta
        now = datetime.now(timezone.utc).replace(minute=20, second=0, microsecond=0) - timedelta(hours=2)
        directory = self.root / "provider"
        directory.mkdir()
        projects = self.root / "projects"
        projects.mkdir()
        def limit(m, used, short, provider="claudeAgent"):
            when = (now + timedelta(minutes=m)).isoformat()
            info = {"unifiedWindows": {
                "five_hour": {"utilization": short, "resetsAt": 2000000000},
                "seven_day": {"utilization": used, "resetsAt": 2000300000},
            }}
            payload = {"type": "rate_limit_event", "written_at": when, "rate_limit_info": info}
            event = {"provider": provider, "event": {"direction": "incoming", "payload": payload}}
            return f"[{when}] NTIVE: " + json.dumps(event) + "\n"
        path = directory / "events.local.log"
        path.write_text(limit(0, .10, .30) + limit(2, .12, .35) + limit(3, .90, .95, "codex"))
        self.append({"type": "assistant", "timestamp": now.isoformat(),
                     "message": {"id": "A", "model": "test", "usage": {"input_tokens": 600}}},
                    path=projects / "test.jsonl")
        row, = self.rows("--claude", "--model", "test")
        self.assertEqual(row["change_pp"], "2")
        self.assertEqual(row["tokens_per_pp"], "")
        self.assertEqual(row["matched_tokens"], "0")
        # The assistant message at the opening timestamp is outside (start, end].
        self.append({"type": "assistant", "timestamp": (now + timedelta(minutes=1)).isoformat(),
                     "message": {"id": "B", "model": "test", "usage": {"input_tokens": 600}}},
                    path=projects / "test.jsonl")
        row, = self.rows("--claude", "--model", "test")
        self.assertEqual(row["matched_tokens"], "600")
        self.assertEqual(row["tokens_per_pp"], "300")
        self.assertEqual(self.rows("--claude", "--5h")[0]["change_pp"], "5")
        self.assertEqual(self.scan(), [])
        with path.open("a") as f:
            f.write(limit(4, .13, .39))
        self.assertEqual(self.rows("--claude")[0]["change_pp"], "3")

    def test_gemini_quota_and_cli_isolation(self):
        import time
        script = self.root / "mock-agy"
        sample_data = {"command": {"data": {"groups": [{"buckets": [
            {"id": "gemini-weekly", "remaining_fraction": .83, "reset_time": "2030-01-01T08:00:00Z"},
            {"id": "gemini-5h", "remaining_fraction": .55},
            {"id": "3p-weekly", "remaining_fraction": .05},
        ]}]}}}
        script.write_text("#!/bin/sh\nprintf '%s' '" + json.dumps(sample_data) + "'\n")
        script.chmod(0o700)
        cache = self.root / "agy.json"
        record = [int(time.time()*1000), 0, 1, 20, 50, 0, 30, 12, "id"]
        cache.write_text(json.dumps({"version": 1, "strings": ["gemini-test"],
                                    "databases": {"db": {"c": [record, record]}}}))
        self.env.update(TBT_AGY=str(script), TBT_GEMINI_CACHE=str(cache))
        result = self.rows("--gemini")
        self.assertEqual(sum(int(row["total"]) for row in result), 100)
        self.assertEqual(result[-1]["weekly_end"], "17")
        script.unlink()
        self.assertEqual(self.rows("--gemini", "--5h")[-1]["five_hour_end"], "45")
        folder = self.root / "tmp" / "repo" / "chats"
        folder.mkdir(parents=True)
        message = {"type": "gemini", "timestamp": "2026-01-01T05:10:00Z", "model": "gemini-test",
                   "tokens": {"input": 22, "cached": 12, "output": 5, "thoughts": 10, "total": 37}}
        (folder / "session-one.json").write_text(json.dumps({"messages": [message]}))
        row, = self.rows("--gemini-cli")
        self.assertEqual(row["total"], "37")
        self.assertEqual(row["weekly_end"], "")
        self.assertEqual(row["uncached_input"], "10")

    def test_matched_hours_skip_partial_reset(self):
        from datetime import datetime, timezone
        boundary = int(datetime(2026, 1, 1, 3, 30, tzinfo=timezone.utc).timestamp())
        self.append(sample("02:10", 60, 100, reset=boundary),
                    sample("02:20", 62, 200, reset=boundary),
                    sample("03:40", 0, 10000, tokens=9800, reset=boundary+604800),
                    sample("04:05", 0, 10100, reset=boundary+604800),
                    sample("04:15", 1, 10200, reset=boundary+604800))
        before, after = self.rows("--resets")[:2]
        self.assertEqual(before["timing"], "scheduled")
        self.assertEqual(before["reset_source"], "scheduled")
        self.assertEqual(before["reset_kst"], "2026-01-01 12:30:00")
        self.assertEqual(before["total_tokens"], "200")
        self.assertEqual(after["total_tokens"], "200")
        self.assertEqual(before["tokens_per_pp"], "50")
        self.assertEqual(after["tokens_per_pp"], "200")

    def test_schedule_shift_without_drop_is_not_a_reset(self):
        self.append(sample("02:10", 60, 100), sample("02:15", 61, 200, reset=1800200000))
        self.assertEqual(self.rows("--resets"), [])
        self.append(sample("02:20", 0, 300, reset=1800300000))
        self.assertEqual(self.rows("--resets")[0]["timing"], "observed")

    def test_curve_and_single_threshold_crossing(self):
        self.append(sample("01:10", 48, 100), sample("01:15", 49, 200),
                    sample("02:05", 49, 300), sample("02:15", 51, 400),
                    sample("03:05", 51, 500), sample("03:15", 53, 600))
        rows = self.rows("--curve")
        self.assertEqual(len(rows), 12)
        self.assertEqual([r["tokens_per_pp"] for r in rows[:2]], ["100", "50"])
        self.assertEqual([r["pp_per_million"] for r in rows[:2]], ["10000.000000", "20000.000000"])
        self.assertEqual(rows[0]["excluded_crossings"], "1")
        self.assertEqual(rows[2]["pp_per_million"], "")

    def test_index_intervals_and_period_average(self):
        self.append(sample("01:01", 38, 2000000, 2000000), sample("01:12", 39, 5000000, 3000000),
                    sample("01:20", 39, 7000000, 2000000), sample("01:29", 40, 12000000, 5000000))
        day, = self.rows("--index")
        hour, = self.rows("--index", "--hourly")
        for result in (day, hour):
            self.assertEqual(int(result["raw_tokens"]), 12000000)
            self.assertEqual(int(result["measured_tokens"]), 10000000)
            self.assertEqual(float(result["measured_pp"]), 2)
            self.assertEqual(float(result["tokens_per_1pct"]), 6000000)
            self.assertEqual(result["score"], "")
        first, second = self.rows("--index", "--steps")
        self.assertEqual((first["initial"], first["total_tokens"], first["from_used_pct"],
                          first["to_used_pct"], first["averaged"]), ("1", "3000000", "38", "39", "0"))
        self.assertEqual((second["initial"], second["total_tokens"], second["from_used_pct"],
                          second["to_used_pct"], second["averaged"]), ("0", "7000000", "39", "40", "0"))
        self.assertEqual([float(r["tokens_per_1pct"]) for r in (first, second)], [3000000, 7000000])
        self.assertEqual(len(self.rows("--steps")), 1)
        for opts in (("--index-evidence",), ("--index", "--daily"), ("--index", "--hourly"),
                     ("--index", "--model", "Unknown")):
            self.assertEqual(subprocess.run([CLI, "--steps", *opts], env=self.env,
                                            capture_output=True).returncode, 2)

    def test_index_intervals_crossing_midnight_gap_reset_and_fractional_readings(self):
        self.append(sample("14:50", 38, 100), sample("14:59", 39, 200),
                    sample("15:00", 41, 900, 700), sample("15:07", 41.5, 1100, 200),
                    sample("15:08", 42, 1500, 400), sample("15:39", 46, 1600),
                    sample("15:43", 47, 1700), sample("15:44", 0, 1800, reset=1800604800),
                    sample("15:52", 1, 1900, reset=1800604800))
        rows = self.rows("--index", "--steps")
        self.assertEqual([r["change_pp"] for r in rows], ["1", "2", "1", "4", "1", "1"])
        self.assertEqual([r["initial"] for r in rows], ["1", "0", "0", "0", "1", "1"])
        self.assertEqual([r["gap_over_30m"] for r in rows], ["0", "0", "0", "1", "0", "0"])
        self.assertEqual([r["total_tokens"] for r in rows], ["100", "700", "600", "100", "100", "100"])
        jump = rows[1]
        self.assertEqual((jump["day_kst"], jump["hour_kst"], jump["averaged"],
                          float(jump["tokens_per_1pct"])), ("2026-01-02", "00:00", "1", 350))
        self.assertEqual(jump["from_kst"], "2026-01-01 23:59:00")
        self.assertFalse(any(int(r["to_used_pct"]) in (40, 43, 44, 45) for r in rows))

    def test_gaps_keep_original_threshold_and_exclude_unobserved_points(self):
        self.append(sample("00:55", 43, 100), sample("01:00", 44, 200),
                    sample("01:30", 44, 300), sample("02:01", 43, 400),
                    sample("02:02", 44, 500, reset=1800000013),
                    sample("02:03", 46, 700, 200), sample("02:33", 47, 800))
        first, jump, last = self.rows("--index", "--steps")
        self.assertEqual((jump["from_used_pct"], jump["to_used_pct"], jump["total_tokens"],
                          jump["gap_over_30m"], jump["averaged"]), ("44", "46", "500", "1", "1"))
        self.assertEqual(float(jump["tokens_per_1pct"]), 250)
        self.assertEqual(first["until_ms"], jump["from_ms"])
        self.assertEqual(jump["until_ms"], last["from_ms"])
        self.assertEqual(int(jump["until_ms"]) - int(jump["from_ms"]), 63 * 60000)
        self.assertEqual(last["gap_over_30m"], "0")
        self.assertEqual([r["from_used_pct"] for r in self.rows("--steps")], ["46"])

    def test_step_boundaries_within_a_second_and_expired_reset_jitter(self):
        a = sample("01:00", 5, 100, reset=1767229260)
        b = sample("01:00", 6, 200, reset=1767229260)
        b["timestamp"] = "2026-01-01T01:00:00.124Z"
        self.append(a, b, sample("01:01", 7, 300, reset=1767229273),
                    sample("01:02", 8, 400, reset=1800000000))
        only, = self.rows("--index", "--steps")
        self.assertEqual(int(only["until_ms"]) - int(only["from_ms"]), 1)
        self.assertEqual(only["to_used_pct"], "6")
        self.assertEqual(self.rows("--index")[0]["tokens_per_1pct"], "")

    def test_recovery_after_a_stale_hour_is_not_charged_twice(self):
        self.append({"type": "turn_context", "payload": {"model": "alpha"}},
                    sample("13:40", 39, 100), sample("13:58", 40, 200),
                    sample("14:19", 39, 300), sample("14:46", 39, 400),
                    {"type": "turn_context", "payload": {"model": "beta"}},
                    sample("15:01", 40, 500), sample("15:16", 41, 600, reset=1800000013))
        for args in ((), ("--model", "beta")):
            h = self.rows("--index", "--hourly", *args)[0]
            self.assertEqual((h["hour_kst"], float(h["measured_pp"]), float(h["tokens_per_1pct"])),
                             ("00:00", 1, 200))
            ev = self.rows("--index-evidence", *args)[-1]
            self.assertEqual((ev["first_pp"], ev["last_pp"], ev["prior_peak_pp"]), ("39", "41", "40"))
        self.assertEqual(sum(float(day["measured_pp"]) for day in self.rows("--index")), 2)
        self.append(sample("16:01", 0, 700, reset=1800604800), sample("16:20", 1, 800, reset=1800604800),
                    sample("17:01", 1, 900, reset=1800604800), sample("17:20", 2, 1000, reset=1800604800))
        self.assertEqual(float(self.rows("--index", "--hourly")[0]["measured_pp"]), 1)

    def test_index_intervals_skip_conflicts_and_expired_deadlines(self):
        self.append(sample("01:00", 1, 100), sample("01:01", 2, 200),
                    sample("01:01", 3, 300), sample("01:02", 4, 400),
                    sample("01:03", 5, 500, reset=0), sample("01:04", 6, 600))
        self.assertEqual(self.rows("--index", "--steps"), [])
        self.assertEqual(self.rows("--index")[0]["tokens_per_1pct"], "")

    def test_observed_steps_ignore_dips_jumps_and_discontinuities(self):
        series = [("01:00", 0), ("01:01", 1), ("01:02", 0), ("01:03", 1),
                  ("01:04", 2), ("01:05", 4), ("01:06", 5), ("01:50", 6),
                  ("01:55", 7), ("02:00", 8)]
        self.append(*(sample(hm, used, 100 * (i+1)) for i, (hm, used) in enumerate(series)))
        self.append(sample("02:01", 0, 1100, reset=1800300000),
                    sample("02:02", 1, 1200, reset=1800300000),
                    sample("02:04", 2, 1300, reset=1800300000))
        result = self.rows("--steps")
        self.assertEqual([r["from_used_pct"] for r in result], ["1", "4", "7", "1"])
        self.assertEqual([r["total_tokens"] for r in result], ["300", "100", "100", "100"])
        self.assertEqual(result[0]["until_kst"], "2026-01-01 10:04:00")
        self.assertTrue(all(int(r["to_used_pct"]) - int(r["from_used_pct"]) == 1 for r in result))
        for arg in ["--curve", "--resets", "--model", "--gemini-cli", "--watch"]:
            args = [arg] if arg != "--model" else ["--model", "X"]
            self.assertEqual(subprocess.run([CLI, "--steps", *args], env=self.env, timeout=3).returncode, 2)

    def test_reset_source_evidence(self):
        from datetime import datetime, timezone
        t = int(datetime(2026, 1, 1, 3, 20, tzinfo=timezone.utc).timestamp())
        self.append(sample("03:01", 60, 100), sample("03:20", 0, 200, reset=1800300000))
        cache = Path(self.env["TBT_CACHE"])
        cache.mkdir(exist_ok=True)
        a = dict(time=t-60, weekly=1800000001, account="A", count=1, available={"x": t+10000})
        b = dict(time=t+60, weekly=1800300000, account="A", count=0, available={})

        def reset(left, right):
            (cache / "codex-reset-credits.json").write_text(json.dumps([left, right]))
            return self.rows("--resets")[0]

        self.assertEqual(reset(a, b)["reset_source"], "likely_banked")
        same = dict(b, count=1, available=a["available"])
        self.assertEqual(reset(a, same)["reset_source"], "possible_openai")
        for left, right in [(dict(a, available={"x": t+100}), b),
                            (a, dict(b, account="B")), (a, dict(b, weekly=1800100000)),
                            (a, dict(b, time=t+1801)), (dict(a, count=2), b),
                            (a, dict(same, available={"y": 0})), (a, dict(b, available=None))]:
            self.assertEqual(reset(left, right)["reset_source"], "unknown")
        posts = cache / "codex-reset-posts.json"
        posts.write_text(json.dumps([{"time": t+3601, "id": 123}]))
        self.assertEqual(reset(a, same)["reset_source"], "possible_openai")
        posts.write_text(json.dumps([{"time": t+1200, "id": 456}]))
        labels = cache / "codex-reset-labels.json"
        labels.write_text(json.dumps({f"weekly-{t}": 7}))
        row = reset(a, same)
        self.assertEqual(row["reset_source"], "likely_openai")
        self.assertEqual(row["no_manual_use"], "yes")
        self.assertTrue(row["source_url"].endswith("/456"))
        self.assertEqual(reset(a, b)["reset_source"], "likely_banked")
        labels.write_text(json.dumps({f"weekly-{t}": 4}))
        self.assertEqual(reset(a, same)["reset_source"], "banked_manual")

    def test_read_only_credit_snapshot(self):
        reply = {"id": 1, "result": {
            "accountId": "account-private",
            "rateLimits": {"primary": {"windowDurationMins": 10080, "resetsAt": 1800000000}},
            "rateLimitResetCredits": {"availableCount": 1, "credits": [
                {"id": "credit-private", "resetType": "codexRateLimits",
                 "expiresAt": None, "status": "available"}]}}}
        script = Path(self.env["TBT_CODEX"])
        script.write_text("""#!/usr/bin/env python3
import json, sys
assert sys.argv[1:] == ["app-server", "--listen", "stdio://"]
calls = [json.loads(sys.stdin.readline())["method"] for _ in range(3)]
assert calls == ["initialize", "initialized", "account/rateLimits/read"]
print({!r}, flush=True)
""".format(json.dumps(reply)))
        script.chmod(0o700)
        subprocess.run([CLI, "--sync-resets"], check=True, env=self.env, timeout=15)
        raw = (Path(self.env["TBT_CACHE"]) / "codex-reset-credits.json").read_text()
        self.assertNotIn("private", raw)
        entry, = json.loads(raw)
        self.assertEqual(entry["count"], 1)
        self.assertEqual(entry["weekly"], 1800000000)
        self.assertEqual(list(entry["available"].values()), [0])

    def test_chunk_boundaries_invalid_dates_and_json_escapes(self):
        chunk = 131072
        name = 'model-"quoted"-α'
        context = json.dumps({'type':'turn_context','payload':{'model':name}}).encode()
        self.log.write_bytes(b'X' * (chunk-18) + b'\n' + context + b'\n')
        a = sample('02:30', 10.1, 100)
        bad = sample('03:45', 12, 200)
        bad['timestamp'] = '2026-02-29T03:45:00Z'
        self.append(a, bad)
        self.assertEqual(self.rows('--model', name)[0]['total'], '100')
        self.assertEqual(len(self.scan()), 1)
        # A newline at the last byte of a reader chunk still has parser padding.
        payload = json.dumps(sample('03:01', 11.2, 300)).encode()
        size = self.log.stat().st_size
        padding = (-size - len(payload)-2) % chunk
        with self.log.open('ab') as f:
            f.write(b'X'*padding + b'\n' + payload + b'\n')
            self.assertEqual(f.tell()%chunk,0)
        self.append(sample('04:01',12,400))
        self.assertEqual([row['total'] for row in self.scan()],['100']*3)

    def test_no_content_in_live_cache_and_corrupt_cache_recovery(self):
        item = sample('03:01', 7, 100)
        item['payload']['irrelevant'] = 'PRIVATE_SYNTHETIC_CONTENT'
        self.append(item)
        self.assertEqual(self.scan()[0]['total'], '100')
        cache, = (self.root/'cache'/'Codex').glob('*.bin')
        self.assertNotIn(b'PRIVATE_SYNTHETIC_CONTENT', cache.read_bytes())
        cache.write_bytes(b'truncated')
        self.assertEqual(self.scan()[0]['total'], '100')
        self.assertIn('0 errors', self.stats)

    def test_interleaved_files_and_parallel_readers(self):
        import concurrent.futures
        for i in range(16):
            # Both shuffled runs and copies of other files must merge deterministically.
            entries = [sample(f"01:{n:02d}", n//3, 100*(i+1)+n) for n in range(15)]
            self.append(*reversed(entries), path=self.log.parent/f'part-{i}.jsonl')
            self.append(*entries, path=self.log.parent/f'copy-{i}.jsonl')
        def render(_):
            return self.rows('--codex')
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
            reports = list(pool.map(render, range(6)))
        self.assertTrue(all(r == reports[0] for r in reports))
        self.assertEqual(reports[0][0]['total'], str(16*15*100))

    def test_legacy_live_cache_and_larger_rewrite(self):
        self.append(sample('01:00',1,100))
        original=self.scan()
        cache,=(self.root/'cache'/'Codex').glob('*.bin')
        data=cache.read_bytes()
        # The old stream lacks speed metadata. Rebuild once, then use the cache.
        self.assertEqual(len(data), 184 + 176)
        old_event = data[184:184+164] + bytes(4)
        v19 = (0x5442544c4f470001).to_bytes(8, "little") + data[176:184]
        for header in (data[:136], data[:136]+v19):
            cache.write_bytes(header+old_event)
            self.assertEqual(original, self.scan())
            self.assertIn(f"{self.log.stat().st_size} log bytes read", self.stats)
            self.assertEqual(original, self.scan())
            self.assertIn(", 0 log bytes read", self.stats)
        self.append(sample('01:01',2,200))
        self.assertEqual(self.scan()[0]['total'],'200')
        self.log.write_text(json.dumps(sample('02:01',8,400,tokens=400))+'\n'+' '*2000+'\n')
        rows=self.scan()
        self.assertEqual([r['total'] for r in rows],['400'])

    def test_live_update(self):
        self.append(sample("01:01", 21, 100))
        with subprocess.Popen([CLI, "--watch"], env=self.env, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL) as p:
            try:
                with self.log.open("a") as writer:
                    for step in range(3):
                        self.assertTrue(select.select([p.stdout], [], [], 12)[0], "watch timed out")
                        self.assertIn(f"{21 + step}%".encode(), os.read(p.stdout.fileno(), 4096))
                        print(json.dumps(sample(f"01:0{step+2}", 22+step, 200+100*step)), file=writer)
                        writer.flush()
            finally:
                p.terminate()


if __name__ == "__main__":
    unittest.main(verbosity=2)
