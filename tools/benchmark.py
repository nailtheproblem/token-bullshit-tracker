#!/usr/bin/env python3
"""Offline macOS comparison. Native programs, synthetic data, identical counts."""
import argparse
import csv
import datetime as dt
import io
import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile
import time


def event(start, i, provider):
    stamp = (start + dt.timedelta(seconds=i * 6)).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
    if provider == 'codex':
        usage = {'total_tokens': 2000, 'input_tokens': 1940, 'cached_input_tokens': 1800, 'output_tokens': 60}
        return dict(type='event_msg', timestamp=stamp, payload=dict(
            type='token_count', model='gpt-5', info=dict(
                last_token_usage=usage,
                total_token_usage={k: v * (i % 512 + 1) for k, v in usage.items()}),
            rate_limits=dict(limit_id='codex', primary=dict(window_minutes=10080, used_percent=i // 300,
                                                           resets_at=int(start.timestamp()) + 604800))))
    return dict(type='assistant', timestamp=stamp, sessionId=f'batch-{i // 512}', requestId=f'req_{i}',
                uuid=f'fake-{i}', message=dict(
                    id=f'msg_{i}', role='assistant', model='claude-sonnet-4-20250514',
                    content=[dict(type='text', text='artificial text ' * 32)],
                    usage=dict(input_tokens=100, cache_read_input_tokens=1800,
                               cache_creation_input_tokens=40, output_tokens=60)), costUSD=0.001)


def fixtures(root, provider, files):
    start = dt.datetime.now(dt.timezone.utc).replace(minute=0, second=0, microsecond=0) - dt.timedelta(hours=48)
    folder = root / ('.claude/projects/-synthetic' if provider == 'claude' else '.codex/sessions/2026/01/01')
    folder.mkdir(parents=True)
    for f in range(files):
        path = folder / f'rollout-{f:03}.jsonl'
        with path.open('w') as out:
            for i in range(512 * f, 512 * (f + 1)):
                print(json.dumps(event(start, i, provider), separators=(',', ':')), file=out)
    return sum(x.stat().st_size for x in folder.iterdir())


def isolated(home):
    # Do not inherit provider CLI paths, credentials or users' cache settings.
    return dict(PATH=os.environ['PATH'], HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'),
                XDG_CACHE_HOME=str(home / '.cache'), XDG_DATA_HOME=str(home / '.local/share'),
                TBT_CACHE=str(home / 'tbt'), CODEX_HOME=str(home / '.codex'),
                CLAUDE_CONFIG_DIR=str(home / '.claude'), TBT_PROVIDER_LOGS=str(home / 'provider'),
                TBT_GEMINI_HOME=str(home / '.gemini'), TBT_GEMINI_CACHE=str(home / 'gemini.json'),
                TBT_T3_SUMMARY=str(home / 't3.json'), TBT_CODEX='off', TBT_RESET_FEED='off',
                TBT_AGY='off', TZ='Asia/Seoul', NO_COLOR='1', TERM='xterm-256color')


def total(name, raw):
    if name == 'ccusage':
        return json.loads(raw)['totals']['totalTokens']
    if name == 'tokscale':
        return sum(sum(x[k] for k in ('input', 'output', 'cacheRead', 'cacheWrite'))
                   for x in json.loads(raw)['entries'])
    return sum(int(x['total']) for x in csv.DictReader(io.StringIO(raw.decode())))


def measure(cmd, home, name, expected):
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        begin = time.perf_counter_ns()
        p = subprocess.Popen(cmd, cwd=home, stdout=out, stderr=err, env=isolated(home))
        _, status, usage = os.wait4(p.pid, 0)
        elapsed = (time.perf_counter_ns() - begin) / 1e6
        p.returncode = os.waitstatus_to_exitcode(status)
        err.seek(0)
        diagnostics = err.read().decode()
        if p.returncode:
            raise RuntimeError(f'{name} exited {p.returncode}: {diagnostics[:320]}')
        out.seek(0)
        result = total(name, out.read())
        if result != expected:
            raise ValueError(f'{name} produced {result}, expected {expected}')
        return [elapsed, (usage.ru_utime + usage.ru_stime) * 1000, usage.ru_maxrss / 2**20]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tbt', type=Path, default=Path('build/tbt'))
    for key in ['baseline', 'ccusage', 'tokscale']:
        parser.add_argument('--' + key, type=Path)
    parser.add_argument('--runs', type=int, default=7)
    parser.add_argument('--provider', choices=['codex', 'claude'], default='claude')
    args = parser.parse_args()
    tools = {'tbt': [args.tbt.resolve(), '--' + args.provider]}
    if args.baseline:
        tools['baseline'] = [args.baseline.resolve(), '--' + args.provider]
    if args.tokscale:
        tools['tokscale'] = [args.tokscale.resolve(), 'hourly', '-c', args.provider, '--offline', '--json']
    if args.ccusage and args.provider == 'claude':
        tools['ccusage'] = [args.ccusage.resolve(), 'claude', 'daily', '--offline', '--mode', 'display', '--json']
    if not 1 <= args.runs <= 50:
        parser.error('Choose between 1 and 50 runs.')
    results = {}
    files = 48
    expected = files * 512 * 2000
    # Prime executable loading outside the trial. Each tool gets a new home
    # for each pair, so only the second invocation sees its own application cache.
    for cmd in tools.values():
        subprocess.run([cmd[0], '--help'], stdout=subprocess.DEVNULL, check=True)
    with tempfile.TemporaryDirectory() as tmp:
        data = Path(tmp) / 'fixtures'
        size = fixtures(data, args.provider, files)
        for iteration in range(args.runs):
            order = list(tools)
            shift = iteration % len(order)
            for name in order[shift:] + order[:shift]:
                with tempfile.TemporaryDirectory(dir=tmp) as directory:
                    home = Path(directory)
                    for file in data.rglob('*.jsonl'):
                        dest = home / file.relative_to(data)
                        dest.parent.mkdir(parents=True, exist_ok=True)
                        os.link(file, dest)
                    cmd = tools[name] + (['--home', str(home)] if name == 'tokscale' else [])
                    for phase in ['first', 'repeat']:
                        row = measure(cmd, home, name, expected)
                        results.setdefault(name + '/' + phase, []).append(row)
    print(json.dumps(dict(provider=args.provider, files=files, bytes=size, tokens=expected, runs=args.runs,
                          measures=['wall_ms', 'cpu_ms', 'peak_rss_MiB'],
                          medians={k: [round(statistics.median(x), 3) for x in zip(*v)]
                                   for k, v in results.items()}, trials=results), indent=2))


if __name__ == '__main__':
    main()
