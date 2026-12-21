#!/usr/bin/env python3
"""Measure an idle macOS PTY with synthetic data. Requires psutil for sampling."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import select
import signal
import statistics
import struct
import tempfile
import termios
import time

import psutil
from benchmark import fixtures, isolated, measure


def read(master, duration):
    end = time.monotonic() + duration
    size = 0
    while time.monotonic() < end and select.select([master], [], [], max(0, end-time.monotonic()))[0]:
        data = os.read(master, 65536)
        if not data:
            raise RuntimeError('Unexpected terminal exit')
        if b'\x1b[6n' in data:
            os.write(master, b'\x1b[1;1R')
        size += len(data)
    return size


def trial(command, home, seconds):
    env = isolated(home)
    pid, master = os.forkpty()
    if not pid:
        try:
            os.chdir(home)
            fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack('HHHH', 32, 116, 0, 0))
            os.execve(command[0], command, env)
        finally:
            os._exit(127)
    try:
        process = psutil.Process(pid)
        if read(master, 2) < 300:
            raise RuntimeError('No interactive report')
        before = process.cpu_times()
        rss = [process.memory_info().rss]
        written = 0
        for _ in range(seconds):
            written += read(master, 1)
            rss.append(process.memory_info().rss)
        after = process.cpu_times()
        return [(after.user+after.system-before.user-before.system)*1000,
                statistics.median(rss)/2**20, written]
    finally:
        try:
            os.write(master, b'q')
            if not select.select([master], [], [], 0.5)[0]:
                os.kill(pid, signal.SIGTERM)
        finally:
            os.close(master)
            deadline = time.monotonic()+2
            while os.waitpid(pid, os.WNOHANG)[0] == 0:
                if time.monotonic() > deadline:
                    os.kill(pid, signal.SIGKILL)
                    os.waitpid(pid, 0)
                    break
                time.sleep(.02)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tbt', type=Path, default=Path('build/tbt'))
    parser.add_argument('--tokscale', type=Path)
    parser.add_argument('--seconds', type=int, default=20)
    parser.add_argument('--runs', type=int, default=3)
    args = parser.parse_args()
    if args.runs < 1 or args.seconds < 1:
        parser.error('Positive durations and run counts required.')
    commands = {'tbt': [args.tbt.resolve(), '--tui', '--claude']}
    if args.tokscale:
        commands['tokscale'] = [args.tokscale.resolve(), 'tui', '--offline', '-c', 'claude']
    rows = {k: [] for k in commands}
    with tempfile.TemporaryDirectory() as tmp:
        home = Path(tmp)
        fixtures(home, 'claude', 48)
        measure([args.tbt.resolve(), '--claude'], home, 'tbt', 49152000)
        if args.tokscale:
            measure([args.tokscale.resolve(), 'hourly', '-c', 'claude', '--json', '--offline'],
                    home, 'tokscale', 49152000)
        for i in range(args.runs):
            for name in list(commands)[::(-1 if i % 2 else 1)]:
                rows[name].append(trial(commands[name], home, args.seconds))
    print(json.dumps(dict(seconds=args.seconds, measures=['cpu_ms','median_rss_MiB','terminal_bytes'],
                          medians={k:[round(statistics.median(x), 3) for x in zip(*v)]
                                   for k,v in rows.items()}, trials=rows), indent=2))


if __name__ == '__main__':
    main()
