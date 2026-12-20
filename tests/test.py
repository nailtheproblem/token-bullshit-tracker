"""End-to-end tests with synthetic Codex session files only."""
import csv
import io
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile
import unittest


CLI = Path(__file__).resolve().parents[1] / "build" / "tusd"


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
        self.env = dict(os.environ, CODEX_HOME=tmp.name, TUSD_CACHE=str(self.root / "cache"))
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
