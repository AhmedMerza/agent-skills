"""Drive the installed entry point with simulated disk, pressure and GitLab."""
import datetime
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from textwrap import indent

GUARD = Path(sys.argv.pop(1)).resolve()
BAHRAIN = datetime.timezone(datetime.timedelta(hours=3))
ORDER = [17, 19, 15, 11, 12, 1, 3, 4, 5, 13, 14, 6, 7, 8]
FAKE_GLAB = """#!/usr/bin/env python3
import json, os, pathlib, sys

directory = pathlib.Path(os.environ['FAKE_RUNNERS'])
args = sys.argv[1:]
assert args.pop(0) == 'api'
if args[0] == '-X':
    method, endpoint, field_flag, field = args[1:]
    assert method == 'PUT' and field_flag == '-F'
    assert field in ('paused=true', 'paused=false')
    runner = endpoint.split('/')[-1]
    paused = field == 'paused=true'
    if (directory / f'fail-put-{runner}').exists():
        sys.exit(1)
    (directory / runner).write_text(json.dumps(paused))
    with (directory / 'puts').open('a') as f:
        f.write(f'{runner} {paused}\\n')
    if paused and (directory / f'lose-reply-{runner}').exists():
        state_path = pathlib.Path(os.environ['HOST_GUARD_STATE_DIR']) / 'state.json'
        owners = json.loads(state_path.read_text())['runner_pauses']
        (directory / f'journaled-{runner}').write_text(json.dumps(runner in owners))
        sys.exit(1)
    print('{}')
else:
    endpoint, = args
    assert endpoint.startswith('runners/')
    runner = endpoint.split('/')[-1]
    assert runner.isdecimal()
    if (directory / f'fail-{runner}').exists():
        sys.exit(1)
    path = directory / runner
    print(json.dumps({'paused': json.loads(path.read_text()) if path.exists() else False}))
"""


class DiskGuardTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix='host-guard-', dir='/tmp')
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        for name in ['home', 'runners', 'proc-pressure', 'bin', 'heavy']:
            (self.root / name).mkdir()
        fake_glab = self.root / 'glab'
        fake_glab.write_text(FAKE_GLAB)
        fake_glab.chmod(0o755)
        fake_ps = self.root / 'bin/ps'
        fake_ps.write_text('#!/bin/sh\n')
        fake_ps.chmod(0o755)
        self.env = {
            'PATH': f'{self.root}/bin:{os.environ["PATH"]}',
            'HOME': str(self.root / 'home'),
            'TZ': 'Asia/Bahrain',
            'GITLAB_HOST': 'invalid.localhost',
            'FAKE_RUNNERS': str(self.root / 'runners'),
            'HEAVY_DIR': str(self.root / 'heavy'),
            'HOST_GUARD_GLAB': str(fake_glab),
            'HOST_GUARD_STATE_DIR': str(self.root / 'state'),
            'HOST_GUARD_CONFIG': str(self.root / 'config.toml'),
            'HOST_GUARD_ALERT_FILE': str(self.root / 'alert'),
            'HOST_GUARD_PRESSURE_DIR': str(self.root / 'proc-pressure'),
            'HOST_GUARD_NOTIFY': '0',
        }
        (self.root / 'config.toml').write_text('# No load limits needed for these scenarios\n')

    def sample(self, minute, root=155, kingston=99, load1=25, load5=285, cpu=10, io=5,
               idle=50, mem=120, cpu60=10, io60=5, io_full=0, check=True, second=0):
        when = datetime.datetime(2026, 12, 31, minute // 60, minute % 60, second, tzinfo=BAHRAIN)
        for name, value in [('cpu', cpu), ('io', io)]:
            path = self.root / 'proc-pressure' / name
            if value is None:
                path.unlink(missing_ok=True)
            else:
                some60 = cpu60 if name == 'cpu' else io60
                full10 = io_full if name == 'io' else 0.0
                path.write_text(f'some avg10={value} avg60={some60} avg300=99.99 total=123\n'
                                f'full avg10={full10} avg60={min(full10, some60)} avg300=6.00 total=123\n')
        sample_env = self.env | {
            'HOST_GUARD_CPU_IDLE': str(idle),
            'HOST_GUARD_MEM_AVAILABLE_GB': str(mem),
            'HOST_GUARD_NOW': str(int(when.timestamp())),
            'HOST_GUARD_LOAD': str(load5),
            'HOST_GUARD_LOAD1': str(load1),
        }
        if root is not None:
            sample_env['HOST_GUARD_DISK_FREE_GB'] = str(root)
        if kingston is not None:
            sample_env['HOST_GUARD_KINGSTON_FREE_GB'] = str(kingston)
        return subprocess.run([GUARD], check=check, capture_output=not check, text=True, env=sample_env)

    def shim_guard_python(self, patch):
        shim = self.root / 'bin/python3'
        shim.write_text(
            "#!/usr/bin/python3\n"
            "import errno, os, sys, tempfile\n"
            "if sys.argv[1:3] == ['-I', '-']:\n"
            + indent(patch, '    ') + "\n"
            "    exec(compile(sys.stdin.read(), '<host-guard>', 'exec'))\n"
            "else:\n"
            "    os.execv('/usr/bin/python3', ['/usr/bin/python3', *sys.argv[1:]])\n"
        )
        shim.chmod(0o755)

    def runner_state(self, runner, paused):
        (self.root / f'runners/{runner}').write_text(json.dumps(paused))

    def writes(self):
        path = self.root / 'runners/puts'
        return [(int(runner), paused == 'True')
                for runner, paused in (line.split() for line in path.read_text().splitlines())] if path.exists() else []

    def state(self):
        return json.loads((self.root / 'state/state.json').read_text())

    def test_incident_simulation(self):
        # Bahrain time. Between measured points, hold the previous value.
        disk_points = {517: 52, 528: 40, 533: 29, 538: 17, 540: 13,
                       541: 11, 542: 11, 544: 9, 545: 18, 546: 37, 550: 99}
        # No load1 at 09:02 or avg10 history. PSI avg10 inputs are synthetic.
        loads = {454: (130, 97), 542: (130, 1069), 548: (51, 414), 550: (25, 285),
                 553: (21, 164), 558: (27, 81), 559: (28, 70)}
        self.runner_state(5, True)  # person-paused before the guard trip
        first_pause = protected_pause = None
        resumes = []
        for minute in range(517, 562):
            kingston = disk_points[max(m for m in disk_points if m <= minute)]
            load1, load5 = loads[max(m for m in loads if m <= minute)]
            if minute == 535:
                self.runner_state(14, False)  # person overrides the rule
            before = len(self.writes())
            self.sample(minute, kingston=kingston, load1=load1, load5=load5, io=50 if 533 <= minute < 548 else 5)
            for runner, paused in self.writes()[before:]:
                if paused and runner in [6, 7, 8]:
                    protected_pause = protected_pause or minute
                    self.assertEqual(minute, 544)
                elif paused:
                    first_pause = first_pause or minute
                    self.assertEqual(minute, 533)
                else:
                    resumes.append((minute, runner))
            if minute == 533:
                self.assertEqual(self.state()['runner_pauses']['14'],
                                 {'owner': 'host-guard', 'reasons': ['disk space on /kingston']})
            if minute == 535:
                self.assertNotIn('14', self.state()['runner_pauses'])
        warnings = [line for line in (self.root / 'alert').read_text().splitlines() if '(< 60 GB)' in line]
        self.assertEqual(warnings, ['2026-12-31 08:37:00 HOST-LOAD disk free 52.0 GB on /kingston (< 60 GB)'])
        self.assertEqual(first_pause, 533)
        self.assertEqual(protected_pause, 544)
        self.assertEqual(resumes, list(zip(range(550, 562), [r for r in ORDER if r not in [5, 14]])))
        self.assertEqual(sum(runner == 14 for runner, _ in self.writes()), 1)
        self.assertTrue(all(runner != 5 for runner, _ in self.writes()))
        self.assertEqual(self.state()['runner_pauses'], {})
        readings = [json.loads(line) for line in (self.root / 'state/pressure.jsonl').read_text().splitlines()]
        self.assertEqual(len(readings), 45)
        self.assertEqual(readings[533 - 517], {'ts': '2026-12-31T08:53:00+03:00',
                                               'fs': {'/': 155, '/kingston': 29},
                                               'load1': 130, 'psi_cpu10': 10, 'psi_io10': 50})
        print('SIMULATED 08:37 warning, 08:53 hold, 09:04 protected hold, 09:10 first resume, '
              '09:21 last resume. Resume order: ' + ', '.join(str(r) for _, r in resumes))

    def test_independent_disk_rules_and_boundaries(self):
        self.sample(1, root=30, kingston=30)
        self.assertEqual(self.writes(), [])
        self.sample(2, root=29)
        self.assertEqual({r for r, paused in self.writes() if paused}, set(ORDER[:-3]))
        self.sample(3, root=40, kingston=29)
        self.assertFalse(self.state()['disk_rules']['/']['low'])
        self.assertTrue(self.state()['disk_rules']['/kingston']['low'])
        self.assertTrue(all(paused for _, paused in self.writes()))
        self.sample(4, kingston=39)
        self.assertTrue(all(paused for _, paused in self.writes()))
        self.sample(5, kingston=40)
        self.assertEqual(self.writes()[-1], (17, False))
        self.sample(5, kingston=40)
        self.assertEqual([r for r, paused in self.writes() if not paused], [17])
        self.sample(6, root=10, kingston=40)
        self.assertEqual({r for r, paused in self.writes() if paused}, set(ORDER))
        self.assertEqual(self.writes().count((17, True)), 2)

    def test_current_pressure_gates_resume(self):
        self.sample(1, kingston=29)
        self.sample(2, load1=151, idle=5)
        self.sample(3, cpu=41)
        self.sample(4, io=41)
        self.sample(5, io=None)
        self.assertTrue(all(paused for _, paused in self.writes()))
        self.sample(6, load5=1069, cpu=40, io=40)
        self.assertEqual(self.writes()[-1], (17, False))
        self.sample(7, load5=1069)
        self.assertEqual(self.writes()[-1], (19, False))

    def test_retry_failed_status_and_preserve_existing_pauses(self):
        (self.root / 'heavy/PAUSE').touch()
        failed = self.root / 'runners/fail-17'
        failed.touch()
        self.sample(1, kingston=29)
        self.assertNotIn('17', self.state()['runner_pauses'])
        self.assertNotIn((17, True), self.writes())
        failed.unlink()
        self.sample(2, kingston=35)
        self.assertIn((17, True), self.writes())
        self.sample(3)
        self.assertEqual(self.writes()[-1], (17, False))
        self.assertTrue((self.root / 'heavy/PAUSE').exists())

    def test_legacy_heavy_state_does_not_remove_thermal_marker(self):
        (self.root / 'state').mkdir()
        (self.root / 'state/state.json').write_text('{"heavy_paused": true, "hlo": 2}')
        marker = self.root / 'heavy/PAUSE'
        marker.write_text('thermal pause\n')
        self.sample(1)
        self.assertTrue(marker.exists(), 'the thermal marker was removed')
        self.assertEqual(marker.read_text(), 'thermal pause\n')
        self.assertFalse(self.state()['heavy_paused'])

    def test_legacy_root_disk_hold_stays_through_hysteresis(self):
        (self.root / 'state').mkdir()
        (self.root / 'state/state.json').write_text('{"disk_low": true}')
        self.sample(1, root=35)
        self.assertTrue(self.state()['disk_rules']['/']['low'])
        self.assertEqual({runner for runner, paused in self.writes() if paused}, set(ORDER[:-3]))
        self.sample(2, root=40)
        self.assertEqual(self.writes()[-1], (17, False))

    def test_legacy_ownership(self):
        (self.root / 'state').mkdir()
        (self.root / 'state/state.json').write_text('{"paused": [4, 5]}')
        self.runner_state(4, True)
        self.runner_state(5, False)
        self.sample(1)
        self.assertEqual(self.writes(), [(4, False)])
        self.assertEqual(self.state()['runner_pauses'], {})


    def test_lost_pause_reply_keeps_ownership(self):
        (self.root / 'runners/lose-reply-17').touch()
        self.sample(1, root=29)
        self.assertEqual((self.root / 'runners/journaled-17').read_text(), 'true')
        self.assertIn('17', self.state()['runner_pauses'])
        self.sample(2)
        self.assertEqual(self.writes()[-1], (17, False))

    def test_stuck_runner_skipped_and_limit_restored(self):
        state = self.root / 'state'
        state.mkdir()
        (state / 'state.json').write_text(json.dumps({
            'paused': [17, 19, 15], 'limits': {'13': 6},
        }))
        cfg = self.root / 'config.toml'
        cfg.write_text('[[runners]]\n  id = 13\n  limit = 2\n')
        for runner in [17, 19, 15]:
            self.runner_state(runner, True)
        (self.root / 'runners/fail-17').touch()
        (self.root / 'runners/fail-put-19').touch()
        for minute in range(1, 5):
            self.sample(minute)
        self.assertEqual(self.writes(), [(15, False)])
        self.assertIn('limit = 6', cfg.read_text())
        alert = (self.root / 'alert').read_text()
        for runner in [17, 19]:
            self.assertEqual(alert.count(f'runner {runner}: resume stuck'), 1)

    def test_pressure_ramp_and_step_back_with_elevated_load(self):
        state = self.root / 'state'
        state.mkdir()
        (state / 'state.json').write_text(json.dumps({'paused': [17], 'limits': {'13': 6}}))
        self.runner_state(17, True)
        cfg = self.root / 'config.toml'
        cfg.write_text('[[runners]]\n  id = 13\n  limit = 2\n')
        self.sample(1, idle=19, load1=85, load5=98)
        self.sample(2, cpu60=30, load1=85, load5=98)
        self.sample(3, io60=41, load1=85, load5=98)
        self.assertEqual(self.writes(), [])
        self.sample(4, idle=20, load1=85, load5=98)
        self.assertEqual(self.writes(), [(17, False)])
        for minute in [5, 6]:
            self.sample(minute, load1=95, load5=98)
            self.assertIn('limit = 2', cfg.read_text())
        self.sample(7, load1=95, load5=98)
        self.assertIn('limit = 6', cfg.read_text())
        self.sample(8, load1=95, load5=98, mem=79)
        self.assertIn('limit = 2', cfg.read_text())
        for minute in range(9, 13):
            self.sample(minute, load1=95, load5=98)
        self.assertIn('limit = 6', cfg.read_text())
        self.sample(13, load1=95, load5=98, idle=14)
        self.assertIn('limit = 2', cfg.read_text())

    def replay_load_burst(self, *, pause, **pressure):
        cfg = self.root / 'config.toml'
        cfg.write_text('[[runners]]\n  id = 13\n  limit = 6\n')
        marker = self.root / 'heavy/PAUSE'
        for elapsed in range(11):
            self.sample(651 + elapsed, load1=587, load5=300, mem=554,
                        **({'idle': 48 + 4 * (elapsed % 2), 'cpu': 4.6, 'cpu60': 10,
                            'io': 13, 'io60': 13, 'io_full': 4.5} | pressure))
            with self.subTest(elapsed=elapsed, check='heavy pause'):
                self.assertEqual(marker.exists(), pause and elapsed >= 5)
            with self.subTest(elapsed=elapsed, check='runner limit'):
                limit = 2 if pause and elapsed >= 10 else 6
                self.assertIn(f'limit = {limit}', cfg.read_text())

    def test_load_587_with_spare_capacity_does_not_pause_or_cut(self):
        # Dec 31, 10:51 Bahrain. PSI avg60 and I/O some are synthetic.
        # Extend the measured sample across the stage thresholds to test both controls.
        self.replay_load_burst(pause=False)

    def test_load_587_with_cpu_pressure_pauses_and_cuts(self):
        self.replay_load_burst(pause=True, idle=10, cpu60=35)

    def test_load_587_with_io_pressure_pauses_and_cuts(self):
        self.replay_load_burst(pause=True, io=50, io60=45, io_full=41)

    def assert_healthy_burst_with_isolated_idle_dips(self, cadence, minutes, load, dip_every):
        cfg = self.root / 'config.toml'
        original = '[[runners]]\n  id = 13\n  limit = 6\n'
        cfg.write_text(original)
        self.env.update(HOST_GUARD_HIGH='85', HOST_GUARD_LOW='70')
        for elapsed in range(0, minutes, cadence):
            self.sample(600 + elapsed, load1=load, load5=load,
                        idle=18 if elapsed % dip_every == 0 else 50,
                        cpu=4, io=10, io60=10, mem=500)
            with self.subTest(elapsed=elapsed, action='heavy pause'):
                self.assertFalse((self.root / 'heavy/PAUSE').exists())
            with self.subTest(elapsed=elapsed, action='runner limit'):
                self.assertEqual(cfg.read_text(), original)

    def test_healthy_burst_with_isolated_idle_dips_each_minute(self):
        self.assert_healthy_burst_with_isolated_idle_dips(1, 37, 300, 6)

    def test_healthy_burst_with_three_isolated_idle_dips_on_five_minute_cron(self):
        self.assert_healthy_burst_with_isolated_idle_dips(5, 41, 150, 20)

    def test_healthy_capacity_clears_accrued_high_time(self):
        self.sample(600, load1=150, load5=150, idle=18)
        self.sample(605, load1=150, load5=150, idle=18)
        self.assertEqual(self.state()['high_seconds'], 300)
        self.sample(610, load1=150, load5=150, idle=50)
        self.assertEqual(self.state()['high_seconds'], 0)

    def test_first_high_after_in_band_sample_credits_no_elapsed_time(self):
        self.env.update(HOST_GUARD_HIGH='85', HOST_GUARD_LOW='70')
        self.sample(600, load1=150, load5=150, idle=18)
        self.sample(605, load1=75, load5=75, idle=18)
        self.sample(610, load1=150, load5=150, idle=18)
        self.assertEqual(self.state()['high_seconds'], 0)
        self.assertFalse((self.root / 'heavy/PAUSE').exists())

    def shim_live_cpu(self):
        self.shim_guard_python("""import builtins, io, time
os.environ.pop('HOST_GUARD_LOAD')
time.time = lambda: int(os.environ['HOST_GUARD_NOW'])
original_open = builtins.open
fake_cpu_ticks = iter([os.environ['FAKE_CPU_STAT'], 'cpu 410 0 0 210 0 0 0 0'])
def proc_open(path, *args, **kwargs):
    if path == '/proc/stat':
        return io.StringIO(next(fake_cpu_ticks))
    if path == '/proc/loadavg':
        return io.StringIO('150 150')
    if path == '/proc/meminfo':
        return io.StringIO('MemAvailable: 524288000 kB')
    return original_open(path, *args, **kwargs)
builtins.open = proc_open
time.sleep = lambda seconds: None""")

    def test_cpu_idle_uses_ticks_between_runs(self):
        self.shim_live_cpu()
        self.env['FAKE_CPU_STAT'] = 'cpu 100 0 0 100 0 0 0 0'
        self.sample(600)
        self.env['FAKE_CPU_STAT'] = 'cpu 300 0 0 200 100 0 0 0 100 0'
        self.sample(605)
        log = (self.root / 'state/guard.log').read_text()
        self.assertIn('idle_pct=None', log)
        self.assertIn('idle_pct=25.0', log)
        self.assertFalse((self.root / 'heavy/PAUSE').exists())

        # A missing baseline followed by one pressured interval is one high sample.
        (self.root / 'state/state.json').unlink()
        self.env['FAKE_CPU_STAT'] = 'cpu 500 0 0 250 0 0 0 0'
        self.sample(610)
        self.env['FAKE_CPU_STAT'] = 'cpu 880 0 0 270 0 0 0 0'
        self.sample(615)
        self.assertEqual(self.state()['high_seconds'], 0)
        self.assertFalse((self.root / 'heavy/PAUSE').exists())

    def test_cpu_idle_rebaselines_after_missed_samples(self):
        self.shim_live_cpu()
        self.env['FAKE_CPU_STAT'] = 'cpu 100 0 0 100 0 0 0 0'
        self.sample(600, root=20)
        self.assertIn((17, True), self.writes())

        self.env['FAKE_CPU_STAT'] = 'cpu 1000 0 0 1000 0 0 0 0'
        self.sample(640)
        self.assertNotIn((17, False), self.writes(), 'stale CPU ticks must not allow recovery')
        self.assertEqual(self.state()['cpu_ticks'], [2000, 1000])

        self.env['FAKE_CPU_STAT'] = 'cpu 1100 0 0 1100 0 0 0 0'
        self.sample(645, second=1)
        self.assertIn((17, False), self.writes(), 'a fresh healthy interval allows recovery')

    def test_heavy_resumes_after_disk_clears_at_healthy_elevated_load(self):
        marker = self.root / 'heavy/PAUSE'
        self.sample(600, root=20)
        self.assertTrue(marker.exists())
        for minute in range(601, 607):
            self.sample(minute, load1=90, load5=95, cpu=4, io=10, io60=10, mem=500)
            self.assertEqual(marker.exists(), minute < 606)
        self.assertIn((17, False), self.writes())

    def test_ramp_steps_back_at_next_five_minute_sample(self):
        cfg = self.root / 'config.toml'
        cfg.write_text('[[runners]]\n  id = 13\n  limit = 2\n')
        state = self.root / 'state'
        state.mkdir()
        (state / 'state.json').write_text(json.dumps({'limits': {'13': 6}}))
        self.sample(600)
        self.sample(605)
        self.assertIn('limit = 6', cfg.read_text())

        self.sample(610, idle=10)
        self.assertIn('limit = 2', cfg.read_text())
        self.assertEqual(self.state()['limits'], {'13': 6})

    def test_old_or_settled_ramp_does_not_step_back(self):
        cfg = self.root / 'config.toml'
        state = self.root / 'state'
        state.mkdir()
        for next_idle in (50, 18, None):
            with self.subTest(next_idle=next_idle):
                cfg.write_text('[[runners]]\n  id = 13\n  limit = 2\n[[runners]]\n  id = 4\n  limit = 3\n')
                (state / 'state.json').write_text(json.dumps({'limits': {'13': 6, '4': 6}}))
                for minute in range(600, 604):
                    self.sample(minute)
                self.assertIn('last_ramp', self.state())
                restored = cfg.read_text()
                if next_idle is not None:
                    self.sample(604, idle=next_idle)
                self.sample(605 if next_idle is not None else 609, load1=150, idle=14)
                self.assertEqual(cfg.read_text(), restored)
                self.assertNotIn('last_ramp', self.state())

    def test_resume_tolerates_one_second_of_cron_jitter(self):
        self.sample(600, root=20, second=2)
        self.sample(601, second=2)
        self.sample(602, second=1)
        self.assertEqual([r for r, paused in self.writes() if not paused], ORDER[:2])
        self.sample(602, second=59)
        self.assertEqual([r for r, paused in self.writes() if not paused], ORDER[:2])

    def test_invalid_measurement_state_preserves_pause_ownership_and_limits(self):
        state = self.root / 'state'
        state.mkdir()
        path = state / 'state.json'
        for key, value in (('cpu_ticks', [200, 300]), ('last_ramp', {}), ('last_ramp', []),
                           ('last_high_at', [])):
            with self.subTest(key=key, value=value):
                alert = self.root / 'alert'
                alert.unlink(missing_ok=True)
                self.runner_state(17, True)
                path.write_text(json.dumps({
                    'runner_pauses': {'17': {'owner': 'host-guard', 'reasons': ['disk space on /']}},
                    'limits': {'13': 6},
                    key: value,
                }))
                before = len(self.writes())
                self.sample(600)
                self.assertEqual(self.writes()[before:], [(17, False)])
                self.assertEqual(self.state()['limits'], {'13': 6})
                self.assertNotIn(key, self.state())
                self.assertEqual(list(state.glob('state.json.bad-*')), [])
                self.assertIn(f'invalid {key}', alert.read_text())

    def test_invalid_limits_are_quarantined(self):
        state = self.root / 'state'
        state.mkdir()
        path = state / 'state.json'
        for invalid in ({'limits': {'13': '6'}}, {'limits': {'x': 6}}):
            with self.subTest(invalid=invalid):
                path.write_text(json.dumps(invalid))
                result = self.sample(600, idle=14, check=False)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(json.dumps(invalid), [p.read_text() for p in state.glob('state.json.bad-*')])
                self.assertIn('invalid state', (self.root / 'alert').read_text())

    def test_failed_telemetry_and_state_write_do_not_prevent_local_pause(self):
        state = self.root / 'state'
        state.mkdir()
        (state / 'pressure.jsonl').symlink_to('/dev/full')
        (state / 'guard.log').symlink_to('/dev/full')
        # Inject ENOSPC at the state's atomic write without filling a real filesystem.
        self.shim_guard_python("""def no_space(*args, **kwargs):
    raise OSError(errno.ENOSPC, 'injected state ENOSPC')
tempfile.mkstemp = no_space""")
        result = self.sample(1, root=29, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / 'heavy/PAUSE').read_text(), 'host-guard\n')
        self.assertIn('cannot save state', (self.root / 'alert').read_text())
        self.assertEqual(self.writes(), [], 'an unjournaled runner must never be paused')

    def test_full_telemetry_does_not_prevent_owned_disk_pause(self):
        state = self.root / 'state'
        state.mkdir()
        (state / 'pressure.jsonl').symlink_to('/dev/full')
        result = self.sample(1, root=29, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn((17, True), self.writes())
        self.assertIn('17', self.state()['runner_pauses'])

    def test_corrupt_state_is_quarantined_without_claiming_pause(self):
        state = self.root / 'state'
        state.mkdir()
        (state / 'state.json').write_text('{"runner_pauses":')
        self.runner_state(17, True)
        result = self.sample(1, root=29, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([p.read_text() for p in state.glob('state.json.bad-*')], ['{"runner_pauses":'])
        self.assertNotIn('17', self.state()['runner_pauses'])
        self.assertIn('invalid state', (self.root / 'alert').read_text())

    def test_unreadable_mount_does_not_block_other_recovery(self):
        self.shim_guard_python("""original_ismount = os.path.ismount
os.path.ismount = lambda path: path != '/kingston' and original_ismount(path)""")
        self.sample(1, root=29, load5=10)
        for minute in range(2, 8):
            self.sample(minute, kingston=None, load5=10)
        self.assertEqual(self.writes()[-6:], [(r, False) for r in ORDER[:6]])
        self.assertFalse((self.root / 'heavy/PAUSE').exists())
        self.assertIn('disk reading unavailable: /kingston', (self.root / 'alert').read_text())
        self.sample(8, kingston=29, load5=10)
        self.sample(9, kingston=None, load5=10)
        self.assertTrue(self.state()['disk_rules']['/kingston']['low'])
        self.assertTrue((self.root / 'heavy/PAUSE').exists())

    def test_heavy_release_cadence_and_high_reset(self):
        self.sample(1, load1=150, load5=150, idle=5)
        self.sample(6, load1=150, load5=150, idle=5)
        marker = self.root / 'heavy/PAUSE'
        self.assertTrue(marker.exists())
        for minute in range(7, 12):
            self.sample(minute, load5=10)
        self.assertTrue(marker.exists(), 'five samples spanned only four minutes')
        self.sample(12, load5=10)
        self.assertFalse(marker.exists())
        for minute in range(13, 18):
            self.sample(minute, load1=150, load5=150, idle=5)
        self.assertFalse(marker.exists(), 'a new trip must accumulate five minutes of high readings')
        self.sample(18, load1=150, load5=150, idle=5)
        self.assertTrue(marker.exists())

    def test_heavy_marker_is_readopted(self):
        marker = self.root / 'heavy/PAUSE'
        marker.write_text('host-guard\n')
        self.sample(1, load5=10)
        self.assertTrue(self.state()['heavy_paused'])
        self.sample(6, load5=10)
        self.assertFalse(marker.exists())

    def test_protected_pending_dropped_above_critical_threshold(self):
        self.env['HOST_GUARD_KEEP'] = '19,7'
        failed = self.root / 'runners/fail-6'
        failed.touch()
        self.sample(1, root=10)
        failed.unlink()
        self.sample(2, root=25)
        self.assertNotIn((6, True), self.writes())
        self.sample(3, root=10)
        self.assertIn((6, True), self.writes())
        self.assertTrue(all(runner not in (19, 7) for runner, _ in self.writes()))

    def test_disk_warn_hysteresis(self):
        for minute, free in enumerate([59.9, 60.1, 59.9, 64.9, 59.9, 65, 59.9], 1):
            self.sample(minute, root=free)
        self.assertEqual((self.root / 'alert').read_text().count('(< 60 GB)'), 2)


if __name__ == '__main__':
    unittest.main(verbosity=2)
