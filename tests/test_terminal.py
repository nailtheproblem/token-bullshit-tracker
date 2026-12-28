"""Real terminal sessions with synthetic logs only. No terminal emulator package required."""
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import signal
import sqlite3
import struct
import subprocess
import tempfile
import termios
import time
import unittest
from test import CLI, sample


class DashboardTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.env = dict(os.environ, HOME=tmp.name, CODEX_HOME=tmp.name, CLAUDE_CONFIG_DIR=tmp.name,
                        TBT_CACHE=tmp.name+'/cache', TBT_PROVIDER_LOGS=tmp.name+'/provider',
                        TBT_GEMINI_CACHE=tmp.name+'/gem.json', TBT_GEMINI_HOME=tmp.name,
                        TBT_T3_SUMMARY=tmp.name+'/summary.json', TBT_RESET_FEED='off',
                        TERM='xterm-256color', NO_COLOR='1')
        mock = self.root / 'provider-command'
        mock.write_text('#!/bin/sh\ntouch "' + tmp.name + '/provider-called"\nexit 1\n')
        mock.chmod(0o700)
        self.env.update(TBT_CODEX=str(mock), TBT_AGY=str(mock))
        self.log = self.root / 'sessions' / 'test.jsonl'
        self.log.parent.mkdir()
        self.master, self.slave = pty.openpty()
        self.addCleanup(os.close, self.master)
        self.addCleanup(os.close, self.slave)
        self.original = termios.tcgetattr(self.slave)
        self.resize(100, 22)

    def resize(self, width, height):
        fcntl.ioctl(self.slave, termios.TIOCSWINSZ, struct.pack('HHHH', height, width, 0, 0))
        if hasattr(self, 'child'):
            self.child.send_signal(signal.SIGWINCH)

    def append(self, *rows):
        with self.log.open('a') as out:
            for row in rows:
                print(json.dumps(row), file=out)

    def start(self, *args):
        self.child = subprocess.Popen([CLI, *args], env=self.env, stdin=self.slave,
                                      stdout=self.slave, stderr=self.slave)
        self.addCleanup(self.finish)
        raw = self.read_until(b'\x1b[?1049h', timeout=6)
        self.assertNotIn(b'\x1b[1;36m', raw)
        self.assertFalse(termios.tcgetattr(self.slave)[3] & (termios.ECHO | termios.ICANON))
        return raw

    def finish(self):
        if self.child.poll() is None:
            self.child.kill()
            self.child.wait()

    def read_until(self, text, initial=b'', timeout=8):
        data = initial
        end = time.monotonic() + timeout
        while text not in data:
            if not select.select([self.master], [], [], max(0, end-time.monotonic()))[0]:
                self.fail(f'No {text!r} in {data[-1200:]!r}, status={self.child.poll()}')
            data += os.read(self.master, 65536)
        return data

    def key(self, data, expect):
        os.write(self.master, data)
        return self.read_until(expect)

    def quit(self, code=0, key=b'q'):
        if key:
            os.write(self.master, key)
        self.assertEqual(self.child.wait(timeout=4), code)
        self.read_until(b'\x1b[?1049l', timeout=2)
        self.assertEqual(termios.tcgetattr(self.slave), self.original)

    def test_pipe_and_conflicts_leave_csv_untouched(self):
        for extra in [[], ['--csv'], ['--watch'], ['--index'], ['--t3'], ['--week'],
                      ['--period','2026-02-01'], ['--claude','--codex'], ['--5h','--gemini-cli']]:
            p = subprocess.run([CLI,'--tui',*extra],capture_output=True,env=self.env)
            self.assertEqual((p.returncode,p.stdout),(2,b''))
            self.assertNotIn(b'\x1b',p.stderr)
        plain = subprocess.check_output([CLI], env=self.env, stderr=subprocess.DEVNULL)
        self.assertTrue(plain.startswith(b'KST,total,cached'))
        self.assertNotIn(b'\x1b',plain)

    def test_keys_lazy_history_and_diff_only_render(self):
        self.append({'type':'turn_context','payload':{'model':'test-model'}},
                    sample('01:01',10,100),sample('01:12',11,300,200),sample('02:01',12,400))
        raw = self.start('tui')
        self.read_until(b'1/2',raw)
        self.assertFalse(list((self.root/'cache').glob('*.sqlite3')))
        os.write(self.master,b'\x1b[')
        raw=self.key(b'B',b'2/2')
        self.assertNotIn(b'\x1b[2J',raw)
        self.assertNotIn(b'Token BS Tracker',raw)
        self.key(b'g',b'1/2')
        self.key(b'2',b'test-model')
        self.key(b'j',b'Enter to apply')
        self.key(b'\r',b'test-model  |')
        self.key(b'w',b'5-hour')
        self.key(b'3',b'Bullshit Index')
        self.key(b'4',b'Reset history')
        self.key(b'5',b'Week of')
        self.assertTrue(list((self.root/'cache').glob('history-v2-Codex.sqlite3')))
        self.key(b'd',b'Month of')
        self.key(b't',b'Excluding cache reads')
        self.key(b'6',b'No local T3 summary')
        self.key(b'?',b'Shift-Tab')
        self.key(b'?',b'T3 Code')
        self.quit()

    def test_index_day_hour_navigation(self):
        # 14:xx UTC falls at 23:xx KST. Only the last 15:xx bucket is on the next day.
        self.append({'type':'turn_context', 'payload':{'model':'test-model'}},
                    sample('12:10', 4, 100), sample('14:10', 5, 200), sample('15:10', 6, 300))
        self.read_until(b'1/3', self.start('--tui'))
        self.key(b'3', b'd Hourly')
        self.key(b'j', b'> 2026-01-01')
        raw = self.key(b'd', b'd Daily')
        self.assertIn(b'2026-01-01 KST', raw)
        self.assertIn(b'> 23:00', raw)
        self.assertIn(b'21:00', raw)
        self.assertNotIn(b'22:00', raw)
        self.key(b'j', b'> 21:00')
        self.key(b'l', b'2026-01-02 KST')
        self.key(b'h', b'2026-01-01 KST')
        self.key(b'd', b'> 2026-01-01')
        self.key(b'gd', b'2026-01-02 KST')
        self.resize(40, 10)
        self.read_until(b'd Daily')
        self.key(b'd', b'KST day')
        self.quit()

    def test_interval_drill_down_and_back(self):
        self.append({"type": "turn_context", "payload": {"model": "A"}},
                    sample("01:00", 38, 2000000, 2000000), sample("01:12", 39, 5000000, 3000000),
                    sample("01:28", 40, 12000000, 7000000), sample("01:45", 42, 20000000, 8000000))
        self.read_until(b"1/1", self.start("--tui"))
        raw = self.key(b"3", b"d Hourly")
        self.assertIn(b"Tokens per 1%", raw)
        self.assertIn(b"5.00M", raw)
        self.assertIn(b"90.0%", raw)
        self.key(b"d", b"> 10:00")
        raw = self.key(b"s", b"s back")
        self.assertIn(b"38>39", raw)
        self.assertIn(b"39>40", raw)
        self.assertIn(b"7000000", raw)
        self.assertIn(b"40>42", raw)
        self.assertIn(b"4000000  avg", raw)
        self.assertIn(b"first", raw)
        self.resize(40, 10)
        self.assertIn(b"40>42", self.read_until(b"s back"))
        self.key(b"G", b"38>39")
        self.key(b"g", b"40>42")
        self.key(b"s", b"> 10:00")
        self.key(b"b", b"Unrated")
        self.key(b"b", b"Tokens/1%")
        self.key(b"ms", b"Select All models")
        self.quit()

    def test_speed_source_and_unknown_hour(self):
        logs = [sample("01:00", 10, 100), sample("01:12", 12, 200)]
        for log in logs:
            log["payload"]["rate_limits"]["plan_type"] = "pro"
        self.append({"type": "turn_context", "payload": {"model": "gpt-6.3-astra",
                                                          "service_tier": "priority"}}, *logs,
                    {"type": "turn_context", "payload": {"model": "gpt-6.3-astra"}},
                    sample("02:00", 12, 300), sample("02:03", 13, 400))
        self.read_until(b"1/2", self.start("--tui"))
        self.key(b"3", b"Fast 50.0% / Unknown 50.0%")
        self.key(b"d", b"Unknown 100.0%")
        self.key(b"b", b"Unknown speed or mixed plans")
        self.key(b"b", b"Unknown 100.0%")
        self.key(b"j", b"Requested  Fast 100.0%")
        self.resize(40, 10)
        self.read_until(b"Tokens/1%")
        self.quit()

    def test_refresh_resolves_late_speed_without_new_tokens(self):
        thread = "aaaaaaaa-0000-1111-2222-333333333333"
        turn = "bbbbbbbb-0000-1111-2222-333333333333"
        rows = [sample("01:00", 10, 100), sample("01:12", 12, 200)]
        for row in rows:
            row["payload"]["rate_limits"]["plan_type"] = "pro"
        self.append({"type": "session_meta", "payload": {"id": thread}},
                    {"type": "turn_context", "payload": {"model": "gpt-6.3-astra", "turn_id": turn}},
                    *rows)
        self.read_until(b"1/1", self.start("--tui"))
        self.key(b"3", b"Unknown 100.0%")
        with sqlite3.connect(self.root / "logs_2.sqlite") as conn:
            conn.execute("create table logs (thread_id, target, feedback_log_body)")
            body = f"turn_id={turn} tags_json=" + json.dumps({"service_tier": "priority"})
            conn.execute("insert into logs values (?,?,?)", (thread, "feedback_tags", body))
        conn.close()
        self.key(b"r", b"Requested  Fast 100.0%")
        self.quit()

    def test_interval_gap_and_jump_markers(self):
        self.append(sample("01:00", 44, 100), sample("01:32", 44, 200),
                    sample("01:33", 46, 300))
        self.read_until(b"1/1", self.start("--tui"))
        self.key(b"3", b"d Hourly")
        raw = self.key(b"s", b"s back")
        self.assertIn(b"44>46", raw)
        self.assertIn(b"first gap avg", raw)
        self.resize(40, 10)
        self.assertIn(b"*!avg", self.read_until(b"s back"))
        self.quit()

    def test_index_hour_selection_survives_refresh(self):
        self.append({"type": "turn_context", "payload": {"model": "test-model"}},
                    sample("01:01", 1, 100), sample("02:01", 2, 200))
        self.read_until(b'1/2', self.start('--tui'))
        self.key(b'3d', b'd Daily')
        self.key(b'j', b'> 10:00')
        self.append(sample("03:01", 3, 300))
        self.key(b'r', b'> 10:00')
        self.append(sample("16:01", 4, 400))
        self.key(b'r', b'Sample 01/02 01:01')
        self.resize(95, 20)
        raw = self.read_until(b'd Daily')
        self.assertIn(b'2026-01-01 KST', raw)
        self.assertIn(b'> 10:00', raw)
        self.key(b'g', b'2026-01-02 KST')
        self.append(sample("17:01", 5, 500))
        self.key(b'r', b'> 02:00')
        self.quit()

    def test_reset_comparison_matches_window(self):
        # Two samples either side of 02:00 UTC. Both quota windows roll over.
        rows = [sample('01:59', 95, 100, reset=1767232800),
                sample('02:01', 2, 200, reset=1767837600)]
        for i, row in enumerate(rows):
            limits = row['payload']['rate_limits']
            limits['secondary'] = dict(limits['primary'], window_minutes=300,
                                       resets_at=1767232800 + i * 18000)
        self.append(*rows)
        self.read_until(b'1/2', self.start('--tui'))
        self.assertIn(b'24h each side', self.key(b'4', b'h each side'))
        self.assertIn(b'5h each side', self.key(b'w', b'h each side'))
        self.quit()

    def test_providers_offline_and_sanitized_labels(self):
        summary={'readAt':'2026-01-02T00:00:00Z','buckets':[{
            'day':'2026-01-01','provider':'test','model':'fake\x1b]52;c;abcd\x07name',
            'totals':{'outputTokens':55}}]}
        (self.root/'summary.json').write_text(json.dumps({'entries':[{'summary':summary}]}))
        self.append({'type':'turn_context','payload':{'model':'x\x1b[2Jbreak\rnext'}},
                    sample('01:01',8,100))
        self.read_until(b'100 tokens',self.start('--tui'))
        raw=self.key(b'm',b'break?next')
        self.assertNotIn(b'\x1b[2J',raw)
        self.key(b'\t',b'Claude')
        self.key(b'\t',b'Gemini  /')
        self.read_until(b'No quota readings',self.key(b'?',b'Help') + self.key(b'?', b'Gemini'))
        self.key(b'\t',b'Gemini CLI')
        self.key(b'3',b'records tokens only')
        self.key(b'\x1b[Z',b'Gemini  /')
        raw=self.key(b'6',b'abcd?name')
        self.assertNotIn(b'\x1b]52',raw)
        self.assertFalse((self.root/'provider-called').exists())
        self.quit()

    def test_resize_paste_and_interrupt_restore(self):
        self.read_until(b'No local hours',self.start('--tui','--claude'))
        self.resize(25,5)
        self.read_until(b'Resize to 40')
        self.resize(40,10)
        self.read_until(b'Tab source')
        raw=self.key(b'\x1b[200~q\t123\x1b[201~?', b'Help')
        self.assertNotIn(b'Bullshit Index',raw)
        self.quit(130,b'\x03')

    def test_suspend_resume_and_external_termination(self):
        self.read_until(b'No local hours',self.start('--tui'))
        os.write(self.master,b'\x1a')
        self.read_until(b'\x1b[?1049l')
        deadline=time.monotonic()+3
        while time.monotonic()<deadline:
            result=os.waitpid(self.child.pid,os.WNOHANG|os.WUNTRACED)
            if result[0] and os.WIFSTOPPED(result[1]):
                break
            time.sleep(0.01)
        else:
            self.fail('TUI did not suspend')
        self.assertEqual(termios.tcgetattr(self.slave),self.original)
        self.child.send_signal(signal.SIGCONT)
        self.read_until(b'\x1b[?1049h')
        self.child.terminate()
        self.quit(128+signal.SIGTERM,None)

    def test_append_late_record_and_rewrite(self):
        self.append(sample('01:01',7,100))
        self.read_until(b'100 tokens', self.start('--tui'))
        self.append(sample('01:11',9,300,200))
        self.read_until(b'300 tokens')
        self.append(sample('01:05',8,700,400))
        self.key(b'r',b'700 tokens')
        self.log.write_text(json.dumps(sample('01:15',12,500,500))+'\n')
        self.key(b'r',b'500 tokens')
        self.log.unlink()
        self.key(b'r',b'No local hours')
        self.quit()

    def test_startup_filters_and_late_model(self):
        self.read_until(b'No hours for this model',self.start('--codex','--5h','--model','later','--tui'))
        self.append({'type':'turn_context','payload':{'model':'later'}},sample('01:02',2,500,500))
        self.read_until(b'500 tokens')
        self.quit()


if __name__ == '__main__':
    unittest.main(verbosity=2)
