"""Codex speed and quota regressions. Every source is a temporary, synthetic fixture."""
import csv
from datetime import datetime, timedelta, timezone
import io
import json
import os
from pathlib import Path
import random
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from test import CLI, sample

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from verify_index import verify

FIRST = datetime(2026, 1, 1, tzinfo=timezone.utc)
MODEL = "gpt-6.3-astra"
THREAD, TURN, OTHER = (f"00000000-1111-2222-3333-{i:012x}" for i in range(10, 13))


def context(tier=None, model=MODEL, turn=None):
    data = dict(model=model)
    if tier is not None:
        data["service_tier"] = tier
    if turn is not None:
        data["turn_id"] = turn
    return dict(type="turn_context", payload=data)


def point(hm, used, cumulative, plan="pro", **kwargs):
    record = sample(hm, used, cumulative)
    if plan is not None:
        record["payload"]["rate_limits"]["plan_type"] = plan
    record["payload"].update(kwargs)
    return record


def dump(rows):
    return "".join(json.dumps(r) + "\n" for r in rows)


class SpeedTest(unittest.TestCase):
    def setUp(self):
        private = tempfile.TemporaryDirectory()
        self.addCleanup(private.cleanup)
        self.root = Path(private.name)
        self.log = self.root / "sessions" / "usage.jsonl"
        self.log.parent.mkdir()
        (self.root / "archived_sessions").mkdir()
        self.t3 = self.root / "runs.sqlite"
        self.diagnostic = self.root / "logs_2.sqlite"
        self.env = dict(HOME=private.name, PATH="/usr/bin:/bin", CODEX_HOME=private.name,
                        TBT_CACHE=str(self.root / "cache"), TBT_CODEX="off", TBT_AGY="off",
                        TBT_RESET_FEED="off", TBT_T3_DB=str(self.t3))
        for key in ("ASAN_OPTIONS", "UBSAN_OPTIONS", "TBT_INTEL"):
            if key in os.environ:
                self.env[key] = os.environ[key]

    def rows(self, *args):
        output = subprocess.run([CLI, "--codex", *args], env=self.env, check=True,
                                text=True, capture_output=True, timeout=15).stdout
        self.assertNotIn(THREAD, output)
        self.assertNotIn(TURN, output)
        return list(csv.DictReader(io.StringIO(output)))

    def compare(self, before="default", after="priority", window=10080, model=MODEL, observed=None,
                plan="pro", past_plan=None, stale=False, split=False):
        total = percent = 0
        rows = []
        for day in range(4):
            if window == 300:
                percent = 0
            t = FIRST + timedelta(days=day)
            deadline = t + timedelta(hours=5) if window == 300 else FIRST + timedelta(days=7)
            for hour in range(4):
                speed = after if day == 3 else before
                if speed == "mixed":
                    speed = "priority" if hour % 2 else "default"
                rows.append(context(speed, model))
                step = (observed if day == 3 and observed is not None
                        else 2 if speed == "priority" else 1)
                events = [(1, 0, False), (10, 0, True), (18, step, True)]
                if stale and day == 3:
                    events = {0: [(1, 0, False), (10, 0, True), (28, 1, True), (55, 0, False)],
                              1: [(15, -1, True), (42, 0, True)],
                              2: [(1, 1, True), (16, 1, True)]}.get(hour, events)
                for minute, delta, work in events:
                    percent += delta
                    turn_plan = plan if day == 3 or past_plan is None else past_plan
                    record = point("00:00", percent, total, turn_plan)
                    record["timestamp"] = (t + timedelta(hours=hour, minutes=minute)).isoformat()
                    payload = record["payload"]
                    payload["rate_limits"]["primary"].update(resets_at=int(deadline.timestamp()),
                                                              window_minutes=window)
                    payload["info"] = None
                    if work:
                        total += 1_000_000
                        cache = 900_000
                        if split:
                            # On the last day only the cache-heavy half runs Fast.
                            cache = 990_000 if minute == 10 else 810_000
                            if minute == 18:
                                payload["serviceTier"] = "default"
                        tokens = dict(input_tokens=990_000, cached_input_tokens=cache,
                                      output_tokens=10_000, total_tokens=1_000_000)
                        payload["info"] = dict(last_token_usage=tokens,
                                               total_token_usage=dict(total_tokens=total))
                    rows.append(record)
        self.log.write_text(dump(rows))
        args = ["--5h"] if window == 300 else []
        evidence = self.rows("--index-evidence", *args)
        days = self.rows("--index", *args)
        hours = self.rows("--index", "--hourly", *args)
        verify(days, evidence)
        verify(hours, evidence)
        return days[0], hours[:4], evidence

    def test_switches_and_reverse_overuse(self):
        for window in (300, 10080):
            for before, after, change, predicted, score in (
                    ("default", "default", 4, 4, 0), ("default", "priority", 8, 8, 0),
                    ("priority", "priority", 8, 8, 0), ("priority", "default", 4, 4, 0),
                    ("default", "mixed", 6, 6, 0), ("mixed", "priority", 8, 8, 0),
                    ("priority", "default", 8, 4, 50)):
                with self.subTest(window=window, history=before, target=after, observed=change):
                    day, hours, _ = self.compare(before, after, window, observed=2 if score else None)
                    self.assertEqual(int(day["raw_tokens"]), 8_000_000)
                    self.assertEqual(float(day["measured_pp"]), change)
                    self.assertEqual(float(day["observed_pp"]), change)
                    self.assertAlmostEqual(float(day["tokens_per_1pct"]), 8_000_000 / change)
                    self.assertEqual(float(day["expected_pp"]), predicted)
                    for row in [day] + hours:
                        for key in ("score", "omit_day_low", "omit_day_high", "no_dips_score", "no_cache_score"):
                            self.assertEqual(float(row[key]), score)
            # A jump of 2 pp stays one averaged interval, even for known Fast.
            self.compare(window=window)
            args = ["--5h"] if window == 300 else []
            steps = self.rows("--index", "--steps", *args)
            self.assertTrue(all(r["change_pp"] == "2" and r["averaged"] == "1" for r in steps[-4:]))
            self.compare(window=window, after="default", observed=2)
            self.assertEqual(steps, self.rows("--index", "--steps", *args))

    def test_prior_peak_recovery(self):
        for window in (300, 10080):
            day, hours, _ = self.compare(after="default", window=window, stale=True)
            for row, change in ((day, 3), (hours[1], 1)):
                self.assertEqual([float(row[k]) for k in ("measured_pp", "observed_pp", "expected_pp", "score")],
                                 [change, change, change, 0])

    def test_allowance_rates_and_plans(self):
        for model, speed, multiplier in (
                ("gpt-6.3-astra", "fast", 2), ("gpt-6.2-astra", "priority", 2),
                ("gpt-6.2-sol", "priority", 2), ("gpt-6.1-sol", "priority", 2.5),
                ("gpt-6.1-terra", "fast", 2.5), ("gpt-6-astra", "fast", 2.5),
                ("gpt-6-sol", "priority", 2.5), ("gpt-6-luna", "priority", 2.5),
                ("gpt-6.2-astra", "ultrafast", 6), ("gpt-6.2-sol", "ultrafast", 6),
                ("gpt-6-astra", "ultrafast", 8), ("gpt-6.1-sol", "ultrafast", 8)):
            with self.subTest(model=model, speed=speed):
                day, _, _ = self.compare(model=model, after=speed, observed=multiplier)
                self.assertEqual(float(day["expected_pp"]), 4 * multiplier)
                self.assertEqual(float(day["score"]), 0)
        day, _, _ = self.compare(plan="business", observed=1)
        self.assertEqual(float(day["expected_pp"]), 4)
        day, _, _ = self.compare(past_plan="plus", plan="pro")
        self.assertEqual(day["status"], "Limited reference history")
        self.assertFalse(day["expected_pp"])

    def test_weighted_components_and_sensitivities(self):
        for model, weight in ((MODEL, 20), ("gpt-6-astra", 10)):
            day, _, evidence = self.compare(model=model, observed=3, split=True)
            fast = 990_000 + 50_000 * weight
            total = 1_800_000 + 280_000 * weight
            premium = 1 if weight == 20 else 1.5
            expected = 4 * (1 + premium * fast / total)
            self.assertEqual(int(day["fast_tokens"]), 4_000_000)
            self.assertEqual(int(evidence[-1]["fast_cached"]), 990_000)
            self.assertAlmostEqual(float(day["expected_pp"]), expected)
            no_cache = 4 * (1 + premium * 50_000 / 280_000)
            self.assertAlmostEqual(float(day["no_cache_score"]), 100 * (1 - no_cache / 12))
            self.assertEqual(day["tokens_per_1pct"], "666666.6666666666")

    def test_unknown_and_unsupported_keep_the_raw_reading(self):
        for speed, model, plan in ((None, MODEL, "pro"), ("auto", MODEL, "pro"),
                                   ("priority", "gpt-6.3-astra-test", "pro"),
                                   ("ultrafast", MODEL, "pro"), ("priority", MODEL, "custom"),
                                   ("priority", MODEL, None)):
            day, hours, _ = self.compare(after=speed, model=model, plan=plan, observed=2)
            for row in [day] + hours:
                self.assertEqual(row["status"], "Unknown speed or mixed plans")
                self.assertEqual(row["score"], "")
                self.assertEqual(float(row["tokens_per_1pct"]), 1_000_000)
                self.assertEqual(row["unknown_speed_tokens"], row["measured_tokens"])
            self.assertEqual(day["speed_excluded_hours"], "4")
        day, _, _ = self.compare(before=None)
        self.assertEqual(day["status"], "Limited reference history")

    def test_checker_detects_tampering(self):
        _, _, evidence = self.compare()
        days = self.rows("--index")
        for key in ("fast_tokens", "requested_speed_tokens", "accelerated_scored_tokens",
                    "accelerated_reference_tokens", "speed_excluded_hours", "requested_reference_tokens"):
            bad = [dict(r) for r in days]
            bad[0][key] = "17"
            with self.assertRaises(ValueError):
                verify(bad, evidence)
        for key, value in (("fast_cached", "10000000"), ("fast_output", "0"),
                           ("quota_plan", "business"), ("requested_speed_tokens", "-1")):
            bad = [dict(r) for r in evidence]
            bad[-1][key] = value
            with self.assertRaises(ValueError):
                verify(days, bad)

    def test_only_matched_interval_counts(self):
        tail = point("01:15", 15, 400, service_tier="priority")
        tail["payload"].pop("rate_limits")
        self.log.write_text(dump([context("priority"), point("01:00", 10, 100),
                                  point("01:02", 11, 200, service_tier="default"),
                                  point("01:04", 12, 300, response={"service_tier": "default"}), tail]))
        evidence = self.rows("--index-evidence")[0]
        self.assertEqual([int(evidence[k]) for k in ("raw_tokens", "matched_tokens", "fast_tokens",
                                                     "unknown_speed_tokens", "requested_speed_tokens")],
                         [400, 200, 0, 0, 100])
        self.assertEqual(float(self.rows("--index")[0]["tokens_per_1pct"]), 200)
        for plans in (("pro", "plus"), ("pro", None), (None, "pro")):
            self.log.write_text(dump([context("default"), point("01:00", 8, 100),
                                      point("01:01", 9, 200, plans[0]), point("01:02", 10, 300, plans[1])]))
            self.assertEqual(self.rows("--index-evidence")[0]["quota_plan"], "mixed")
            self.assertEqual(self.rows("--index")[0]["speed_excluded_hours"], "1")

    def test_request_precedence_and_turn_boundaries(self):
        self.log.write_text(dump([context("priority", turn=TURN), point("01:00", 10, 100),
                                  point("01:01", 11, 200, turn_id=TURN),
                                  point("01:02", 12, 300, turn_id=OTHER),
                                  point("01:03", 13, 400, response={"service_tier": "default"}),
                                  point("01:04", 14, 500, service_tier="default", served_service_tier="priority"),
                                  point("01:05", 15, 600, service_tier="priority\u0000extra"),
                                  dict(type="response_item", payload={"service_tier": "default"}),
                                  point("01:06", 16, 700),
                                  dict(type="event_msg", payload={"type": "task_complete"}),
                                  point("01:07", 17, 800)]))
        row = self.rows("--index-evidence")[0]
        self.assertEqual([int(row[k]) for k in ("matched_tokens", "fast_tokens", "requested_speed_tokens",
                                                "unknown_speed_tokens")], [700, 300, 200, 300])
        for break_row in (dict(type="event_msg", payload={"type": "turn_aborted"}),
                          dict(type="event_msg", payload={"type": "task_started", "turn_id": OTHER}),
                          dict(type="turn_context", payload={"model": MODEL, "extra": "x" * 42000}),
                          dict(type="session_meta", payload={"id": OTHER})):
            self.log.write_text(dump([context("priority"), point("01:00", 10, 100), break_row,
                                      point("01:03", 11, 200)]))
            self.assertEqual(self.rows("--index-evidence")[0]["unknown_speed_tokens"], "100")
        for fields in (dict(service_tier="priority", serviceTier="default"),
                       dict(response=dict(service_tier="default"), served_service_tier="priority"),
                       dict(served_service_tier=23), dict(service_tier=False)):
            self.log.write_text(dump([context("priority"), point("01:00", 10, 100),
                                      point("01:03", 11, 200, **fields)]))
            self.assertEqual(self.rows("--index-evidence")[0]["unknown_speed_tokens"], "100")

    def test_conflicting_duplicates_and_response_override(self):
        copy = self.root / "archived_sessions" / "copy.jsonl"
        for speed, other in [("default", "priority"), ("priority", "default")]:
            self.log.write_text(dump([context(speed), point("01:00", 4, 100), point("01:01", 6, 200)]))
            copy.write_text(dump([context(other), point("01:01", 6, 200)]))
            r = self.rows("--index-evidence")[0]
            self.assertEqual((r["raw_tokens"], r["unknown_speed_tokens"]), ("200", "100"))
            copy.write_text(dump([context(other), point("01:01", 6, 200, served_service_tier="priority")]))
            r = self.rows("--index-evidence")[0]
            self.assertEqual((r["fast_tokens"], r["requested_speed_tokens"]), ("100", "0"))

    def write_session(self):
        self.log.write_text(dump([dict(type="session_meta", payload={"id": THREAD, "session_id": OTHER,
                                                                     "originator": "T3 Code"}),
                                  dict(type="event_msg", payload={"type": "task_started", "turn_id": TURN}),
                                  context(turn=TURN), point("01:00", 10, 100),
                                  point("01:01", 12, 200)]))

    def add_t3(self, speed="priority", model=MODEL, strength="strong", thread=THREAD, turn=TURN):
        with sqlite3.connect(self.t3) as conn:
            for table, fields, values in (
                    ("provider_threads", "thread_id,provider_thread_id,payload_json",
                     ("t", "p", dict(nativeThreadRef=dict(nativeId=thread, driver="codex", strength="strong")))),
                    ("provider_turns", "thread_id,provider_thread_id,run_attempt_id,payload_json",
                     ("t", "p", "a", dict(model=model, nativeTurnRef=dict(nativeId=turn, driver="codex",
                                                                           strength=strength)))),
                    ("run_attempts", "thread_id,provider_thread_id,attempt_id,run_id", ("t", "p", "a", "r")),
                    ("runs", "thread_id,run_id,payload_json",
                     ("t", "r", dict(modelSelection=dict(model=model, options=[dict(id="serviceTier", value=speed)]),
                                     message="private-text-marker")))):
                table = "orchestration_v2_projection_" + table
                conn.execute(f"create table {table} ({fields})")
                bind = [json.dumps(x) if isinstance(x, dict) else x for x in values]
                conn.execute(f"insert into {table} values ({','.join('?' * len(bind))})", bind)
        conn.close()

    def add_diag(self, speed="priority", thread=THREAD, turn=TURN, second=None, target="feedback_tags"):
        body = f"turn_id={turn} other=private-text-marker turn_id={second or turn} tags_json="
        body += json.dumps(dict(service_tier=speed, fast_mode=True))
        with sqlite3.connect(self.diagnostic) as conn:
            conn.execute("create table if not exists logs (thread_id,target,feedback_log_body)")
            conn.execute("insert into logs values (?,?,?)", (thread, target, body))
        conn.close()

    def test_metadata_privacy_and_disagreements(self):
        self.write_session()
        def summary():
            row = self.rows("--index-evidence")[0]
            return [int(row[k]) for k in ("fast_tokens", "unknown_speed_tokens", "requested_speed_tokens")]
        missing, fast, standard = [0, 100, 0], [100, 0, 100], [0, 0, 100]
        self.assertEqual(summary(), missing)
        for kwargs in [dict(model="other-model"), dict(strength="weak"), dict(thread=OTHER), dict(turn=OTHER)]:
            self.add_t3(**kwargs)
            self.assertEqual(summary(), missing)
            self.t3.unlink()
        self.add_t3(turn=TURN.upper())
        db_before = self.t3.read_bytes()
        self.assertEqual(summary(), fast)
        self.env["TBT_SPEED_METADATA"] = "off"
        self.assertEqual(summary(), missing)
        del self.env["TBT_SPEED_METADATA"]
        self.add_diag(speed="default")
        self.assertEqual(summary(), missing)
        self.assertEqual(self.t3.read_bytes(), db_before)
        self.t3.unlink()
        self.assertEqual(summary(), standard)  # fast_mode=True is not the selected speed.
        self.add_diag()
        self.assertEqual(summary(), missing)
        self.diagnostic.unlink()
        for kwargs in [dict(thread=OTHER), dict(turn=OTHER), dict(second=OTHER), dict(target="other")]:
            self.add_diag(**kwargs)
        self.assertEqual(summary(), missing)
        self.add_diag()
        db_before = self.diagnostic.read_bytes()
        self.assertEqual(summary(), fast)
        self.assertEqual(self.diagnostic.read_bytes(), db_before)
        for f in (self.root / "cache").rglob("*"):
            if f.is_file():
                raw = f.read_bytes()
                for value in (THREAD, TURN, "private-text-marker", "serviceTier"):
                    self.assertNotIn(value.encode(), raw)

    def test_damaged_or_busy_sources_are_optional(self):
        self.write_session()
        self.t3.write_bytes(b"invalid")
        self.add_diag()
        with sqlite3.connect(self.diagnostic) as writer:
            writer.execute("begin exclusive")
            row = self.rows("--index")[0]
            self.assertEqual((row["source_error"], row["unknown_speed_tokens"]), ("0", "100"))
            self.assertEqual(float(row["tokens_per_1pct"]), 100)
        writer.close()
        self.assertEqual(self.rows("--index")[0]["fast_tokens"], "100")
        self.diagnostic.unlink()
        self.t3.unlink()
        self.add_t3()
        self.t3.rename(self.root / "source")
        self.t3.symlink_to(self.root / "source")
        self.assertEqual(self.rows("--index")[0]["unknown_speed_tokens"], "100")

    def test_identified_event_without_context(self):
        self.add_t3()
        for turn, expected in ((TURN, "100"), (OTHER, "0")):
            self.log.write_text(dump([dict(type="session_meta", payload={"id": THREAD}),
                                      point("01:00", 10, 100, model=MODEL, turn_id=turn),
                                      point("01:01", 12, 200, model=MODEL, turn_id=turn)]))
            self.assertEqual(self.rows("--index")[0]["fast_tokens"], expected)

    def test_long_mixed_history(self):
        # Cross the 28-day horizon with independent 5-hour and weekly windows,
        # model and speed switches, recovered dips and fractional snapshots.
        rng = random.Random(141421)
        logs = []
        total = 0
        for day in range(35):
            if day % 7 == 0:
                weekly = 0
            for hour in range(8):
                if hour % 4 == 0:
                    short = 0
                model = MODEL if hour % 2 == 0 else "gpt-6.2-sol"
                modes = ["priority", "default", "default", "default"]
                if hour % 2:
                    modes.append("ultrafast")
                logs.append(context(model=model))
                for minute in [1, 11, 21, 31]:
                    speed = rng.choice(modes) if rng.random() > .02 else "auto"
                    n = rng.randint(70, 110) * 1000
                    cache = n * rng.randint(85, 89) // 100
                    output = n * rng.randint(10, 14) // 1000
                    total += n
                    step = rng.choice([.25, .5, .75, 1, 2]) if minute == 31 else 0
                    weekly += step
                    short += step * 3
                    dip = 0.25 if minute == 21 and day % 3 == 2 and weekly >= .25 and short >= .25 else 0
                    r = point("00:00", weekly - dip, total, service_tier=speed)
                    when = FIRST + timedelta(days=day, hours=hour, minutes=minute)
                    r["timestamp"] = when.isoformat()
                    p = r["payload"]
                    p["info"]["last_token_usage"].update(total_tokens=n, input_tokens=n-output,
                                                         cached_input_tokens=cache, output_tokens=output)
                    end = FIRST + timedelta(days=(day//7 + 1) * 7)
                    sub_end = FIRST + timedelta(days=day, hours=hour//4 * 4 + 4)
                    p["rate_limits"]["primary"]["resets_at"] = int(end.timestamp())
                    p["rate_limits"]["secondary"] = dict(window_minutes=300, resets_at=int(sub_end.timestamp()),
                                                          used_percent=short - dip)
                    logs.append(r)
        self.log.write_text(dump(logs))
        for args in ([], ["--5h"]):
            evidence = self.rows("--index-evidence", *args)
            self.assertEqual(len(evidence), 280)
            self.assertEqual(sum(int(r["raw_tokens"]) for r in evidence), total)
            days = self.rows("--index", *args)
            hours = self.rows("--index", "--hourly", *args)
            self.assertGreater(verify(days, evidence), 20)
            self.assertGreater(verify(hours, evidence), 45)
            self.assertEqual(int(days[0]["reference_days"]), 28)


if __name__ == "__main__":
    unittest.main(verbosity=2)
