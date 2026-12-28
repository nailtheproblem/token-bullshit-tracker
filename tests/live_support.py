"""Offline harness for tests and the incremental scan benchmark."""
import json
import os
from pathlib import Path
import select
import subprocess


PROBE = Path(__file__).resolve().parents[1] / "build" / "live-probe"


def isolated(root):
    for name in ("sessions", "archived_sessions"):
        (root / name).mkdir(exist_ok=True)
    env = dict(PATH="/usr/bin:/bin", HOME=str(root), CFFIXED_USER_HOME=str(root),
               TBT_TEST_ROOT=str(root), CODEX_HOME=str(root), TBT_CACHE=str(root / "cache"),
               TBT_SPEED_METADATA="off", TBT_T3_DB="off", TBT_T3_SUMMARY=str(root / "missing"),
               TBT_CODEX="off", TBT_AGY="off", TBT_RESET_FEED="off")
    for key in ("ASAN_OPTIONS", "UBSAN_OPTIONS", "TBT_INTEL"):
        if key in os.environ:
            env[key] = os.environ[key]
    return env


class Probe:
    def __init__(self, env, binary=PROBE):
        self.process = subprocess.Popen([binary], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def scan(self, mode):
        self.process.stdin.write(mode.encode("ascii") + b"\n")
        self.process.stdin.flush()
        if not select.select([self.process.stdout], [], [], 30)[0]:
            raise TimeoutError("No scan response")
        result = json.loads(self.process.stdout.readline())
        if result["errors"]:
            raise RuntimeError("Synthetic log scan failed")
        return result

    def close(self):
        self.process.stdin.close()
        try:
            status = self.process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
            raise
        finally:
            self.process.stdout.close()
        if status:
            raise RuntimeError(f"Probe exited with {status}")
