"""Sequential offline append benchmark. Build with make build/live-probe first."""
import argparse
import json
from pathlib import Path
from statistics import median
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tests"))
from live_support import Probe, PROBE, isolated


def event(i):
    # Each new reading is one millisecond later and has a unique cumulative total.
    stamp = f"2026-01-01T00:{i//60000:02}:{i//1000%60:02}.{i%1000:03}Z"
    return ('{"timestamp":"' + stamp + '","type":"event_msg","payload":{"type":"token_count",'
            '"model":"gpt-6.3-astra","service_tier":"priority","info":{"total_token_usage":'
            '{"total_tokens":' + str((i + 1) * 100) + '},"last_token_usage":{"total_tokens":100,'
            '"input_tokens":90,"cached_input_tokens":60,"output_tokens":10}},"rate_limits":'
            '{"plan_type":"pro","primary":{"window_minutes":10080,"used_percent":'
            + str(i // 36000) + ',"resets_at":1767830400}}}}\n').encode()


def run(binary, size, iterations):
    assert 0 < size < 3_600_000 - iterations - 1 and iterations >= 3
    with tempfile.TemporaryDirectory() as path:
        root = Path(path)
        env = isolated(root)
        src = root / "sessions" / "input.jsonl"
        with src.open("wb") as file:
            for i in range(size):
                file.write(event(i))
        probe = Probe(env, binary)
        results = {}
        count = size
        try:
            assert probe.scan("b")["last_total"] == size * 100
            with src.open("ab", buffering=0) as file:
                for mode in ("idle", "unrelated", "token"):
                    costs = []
                    for _ in range(iterations):
                        line = event(count) if mode == "token" else b'{"type":"other"}\n' if mode == "unrelated" else b""
                        file.write(line)
                        count += int(mode == "token")
                        row = probe.scan("b")
                        assert row["bytes"] == len(line) and row["last_total"] == count * 100
                        costs.append(row["ns"] / 1e6)
                    results[mode] = round(median(costs), 4)
            results["peak_rss_mib"] = round(row["rss"] / 2**20, 2)
        finally:
            probe.close()
        replay = Probe(env, binary)
        try:
            cached = replay.scan("b")
            assert not cached["bytes"] and cached["last_total"] == count * 100
        finally:
            replay.close()
        return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=Path, action="append")
    parser.add_argument("--sizes", type=int, nargs="+", default=[1000, 10000, 50000])
    parser.add_argument("--iterations", type=int, default=11)
    parser.add_argument("--trials", type=int, default=1)
    opts = parser.parse_args()
    probes = opts.probe or [PROBE]
    for trial in range(opts.trials):
        for size in opts.sizes:
            for binary in probes[::1 if trial % 2 == 0 else -1]:
                result = run(binary, size, opts.iterations)
                print(json.dumps(dict(trial=trial + 1, binary=str(binary), size=size, **result)), flush=True)
