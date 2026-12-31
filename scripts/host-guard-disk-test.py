"""Drive the installed entry point with simulated disk, pressure and GitLab."""
import datetime
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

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
    (directory / runner).write_text(json.dumps(paused))
    with (directory / 'puts').open('a') as f:
        f.write(f'{runner} {paused}\\n')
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

    def sample(self, minute, root=155, kingston=99, load1=25, load5=285, cpu=10, io=5):
        when = datetime.datetime(2026, 12, 31, minute // 60, minute % 60, tzinfo=BAHRAIN)
        for name, value in [('cpu', cpu), ('io', io)]:
            path = self.root / 'proc-pressure' / name
            if value is None:
                path.unlink(missing_ok=True)
            else:
                path.write_text(f'some avg10={value} avg60=99.99 avg300=99.99 total=123\n'
                                'full avg10=0.00 avg60=0.00 avg300=6.00 total=123\n')
        subprocess.run([GUARD], check=True, env=self.env | {
            'HOST_GUARD_NOW': str(int(when.timestamp())),
            'HOST_GUARD_LOAD': str(load5),
            'HOST_GUARD_LOAD1': str(load1),
            'HOST_GUARD_DISK_FREE_GB': str(root),
            'HOST_GUARD_KINGSTON_FREE_GB': str(kingston),
        })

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
        self.sample(2, load1=151)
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


if __name__ == '__main__':
    unittest.main(verbosity=2)
