"""Exercise the cron entry point with scratch files and a fake GitLab."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest

BASELINE = 'e2c2664669a0c510f88ae2832ee92c7238550845'  # origin/main at the reviewed head
GUARD = Path(os.environ.get('HOST_GUARD_SCRIPT') or Path(__file__).resolve().with_name('host-guard.sh'))
CUT_LIMITS = {1: 3, 4: 3, 6: 10, 7: 4, 8: 4, 11: 1, 12: 2, 15: 4, 19: 1}

FAKE_GLAB = r"""#!/usr/bin/env python3
import json
import os
import sys
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

assert sys.argv[1] == 'api'
url = urlsplit(sys.argv[2])
path = url.path
query = parse_qs(url.query)
data = json.loads(Path(os.environ['FIXTURE']).read_text())
if data.get('token') and os.environ.get('GITLAB_TOKEN') != data['token']:
    sys.exit(1)
with open(os.environ['REQUESTS'], 'a') as requests:
    requests.write(sys.argv[2] + '\n')
if path.endswith('/merge_requests') and 'expected_at_discovery' in data:
    config = Path(os.environ['HOST_GUARD_CONFIG']).read_text()
    for lane, limit in data['expected_at_discovery'].items():
        assert f'id = {lane}\n  limit = {limit}\n' in config
if path == data.get('fail'):
    print('private response', file=sys.stderr)
    sys.exit(1)
if path.startswith('runners/'):
    projects, tags, untagged = data['routes'][path.split('/')[-1]]
    result = dict(projects=[dict(id=p) for p in projects], tag_list=tags, run_untagged=untagged)
elif path.endswith('/merge_requests'):
    assert query['state'] == ['opened'] and query['labels'] == ['main-fix']
    result = data.get('mrs', {}).get(path, [])
elif path.endswith('/merge_requests/1177'):
    result = dict(head_pipeline=dict(id=27748, project_id=151))
elif path == 'projects/151/pipelines/27748/bridges':
    result = [dict(downstream_pipeline=dict(id=27754, project_id=151))]
elif path == 'projects/151/pipelines/27754/jobs':
    result = data['jobs']
elif path.endswith('/jobs') and 'scope[]' in query:
    result = data.get('legacy_jobs', {}).get(path, [])
elif path.endswith(('/jobs', '/bridges')):
    result = []
else:
    sys.exit(1)
if isinstance(result, list):
    page = int(query.get('page', ['1'])[0])
    result = result[(page - 1) * 100:page * 100]
print(json.dumps(result))
"""


class MainFixTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.config = self.root / 'config.toml'
        self.state = self.root / 'state'
        self.state.mkdir()
        self.fixture = self.root / 'fixture.json'
        glab = self.root / 'glab'
        glab.write_text(FAKE_GLAB)
        glab.chmod(0o700)
        self.env = dict(os.environ, HOST_GUARD_GLAB=str(glab), HOST_GUARD_CONFIG=str(self.config),
                        HOST_GUARD_STATE_DIR=str(self.state), HOST_GUARD_NOTIFY='0',
                        HOST_GUARD_DISK_FREE_GB='180', HOST_GUARD_DISK_MIN_GB='30',
                        HOST_GUARD_ALERT_FILE=str(self.root / 'alerts'),
                        HOST_GUARD_LIMITS='4:3,15:2,11:1,19:1', HOST_GUARD_LIMITS_HIGH='',
                        HOST_GUARD_HIGH='85', HOST_GUARD_LOW='70', HOST_GUARD_KEEP='',
                        HEAVY_DIR=str(self.root / 'heavy'), FIXTURE=str(self.fixture),
                        REQUESTS=str(self.root / 'requests'))
        for name in ('GITLAB_TOKEN', 'GITLAB_ACCESS_TOKEN', 'OAUTH_TOKEN', 'HOST_GUARD_TOKEN_FILE'):
            self.env.pop(name, None)
        self.data = dict(
            routes={'1': [[151, 200], [], True], '4': [[151], ['browser'], False],
                    '11': [[151], ['browser'], False], '12': [[134], [], True],
                    '15': [[154], [], True], '19': [[151], ['browser'], False]},
            mrs={'projects/151/merge_requests': [{'iid': 1177, 'labels': ['main-fix']}]},
            jobs=[],
        )
        self.seed()

    def seed(self, orig=None, **limits):
        self.base = CUT_LIMITS | {int(i): n for i, n in limits.items()}
        self.config.write_text(self.config_for(self.base))
        (self.state / 'state.json').write_text(json.dumps({'limits': {'4': 8} if orig is None else orig}))

    def config_for(self, limits):
        return 'concurrent = 50\n' + ''.join(
            f'[[runners]]\n  id = {i}\n  limit = {n}\n  token = "fake-{i}"\n'
            for i, n in limits.items()
        )

    def run_guard(self, load=78, script=GUARD, returncode=0, timeout=30):
        self.fixture.write_text(json.dumps(self.data))
        result = subprocess.run([str(script)], env=dict(self.env, HOST_GUARD_LOAD=str(load)), timeout=timeout)
        self.assertEqual(result.returncode, returncode)
        return json.loads((self.state / 'state.json').read_text())

    def pending(self, count):
        self.data['jobs'] = [
            dict(id=128340 + i, status='pending', tag_list=['\u202dbrowser\u202c'], runner=None)
            for i in range(count)
        ]

    def assert_limits(self, **limits):
        expected = self.base | {int(i): n for i, n in limits.items()}
        self.assertEqual(self.config.read_text(), self.config_for(expected))

    def test_fixed_floor_decrease_and_end(self):
        # #12 has one spare slot, so the second comes from restored runner #15.
        self.pending(2)
        for load in (78, 78, 86):
            state = self.run_guard(load)
            self.assert_limits(**{'4': 5, '12': 1, '15': 3})
            self.assertEqual(state['limits'], {'4': 8})
            self.assertEqual(state['mainfix_boost'], {'4': 2, '12': -1, '15': -1})
        self.pending(1)
        self.run_guard()
        self.assert_limits(**{'4': 4, '12': 1})
        self.pending(0)
        state = self.run_guard()
        self.assert_limits()
        self.assertNotIn('mainfix_boost', state)
        self.assertIn('main-fix 151 !1177: runner #15 adjustment -1 -> +0',
                      (self.state / 'guard.log').read_text())

    def test_hot_no_new_boost(self):
        self.pending(2)
        self.assertNotIn('mainfix_boost', self.run_guard(85.01))
        self.assert_limits()
        self.run_guard(85)
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})

    def test_api_error_keeps_overlay_without_leaking_stderr(self):
        self.pending(2)
        self.run_guard()
        self.data['fail'] = 'projects/151/pipelines/27754/bridges'
        self.pending(0)
        self.run_guard()
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})
        log = (self.state / 'guard.log').read_text()
        self.assertIn('main-fix lookup failed', log)
        self.assertNotIn('private response', log)

    def test_token_file_and_missing_auth(self):
        self.pending(1)
        self.data['token'] = 'fake-api-secret'
        self.run_guard()
        self.assert_limits()
        token = self.root / 'secret'
        token.write_text('fake-api-secret\n')
        self.env['HOST_GUARD_TOKEN_FILE'] = str(token)
        self.run_guard()
        self.assert_limits(**{'4': 4, '12': 1})
        self.assertNotIn('fake-api-secret', (self.state / 'guard.log').read_text())

    def test_no_label_keeps_toml_and_guard_state(self):
        self.data['mrs']['projects/151/merge_requests'][0]['labels'] = ['ordinary']
        self.pending(2)
        state = self.run_guard()
        self.assert_limits()
        self.assertEqual(state, {'limits': {'4': 8}, 'hi': 0, 'lo': 0, 'hlo': 0,
                                 'paused': [], 'heavy_paused': False, 'disk_low': False})

    def test_bounds_protected_and_shared_mr_lane(self):
        self.env['HOST_GUARD_LIMITS'] += ',6:1,7:1,8:1'
        self.seed(orig={'4': 4}, **{'11': 5, '12': 1, '15': 2, '19': 5})
        self.data['routes']['1'] = [[151], ['browser'], False]
        self.pending(2)
        self.run_guard()
        self.assert_limits(**{'4': 4, '15': 1})
        self.seed(**{'11': 5, '12': 1, '15': 2, '19': 5})
        self.run_guard()
        self.assert_limits(**{'4': 4, '15': 1})

    def test_normal_restore_uses_base_and_clears_transfer(self):
        self.pending(2)
        self.run_guard()
        self.run_guard(60)
        state = self.run_guard(60)
        self.assert_limits(**{'4': 8})
        self.assertEqual(state['limits'], {})
        self.assertNotIn('cfg_sha', state)
        self.assertNotIn('mainfix_boost', state)

    def test_hash_recovery_preserves_operator_edit_and_releases_donors(self):
        self.pending(2)
        state = self.run_guard()
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})
        self.config.write_text(self.config_for(self.base | {4: 1, 12: 1, 15: 3}))
        self.data['mrs'].clear()
        self.run_guard()  # The mismatch is reported and the config stays untouched.
        self.assert_limits(**{'4': 1, '12': 1, '15': 3})
        path = self.state / 'state.json'
        state = json.loads(path.read_text())
        del state['cfg_sha']
        path.write_text(json.dumps(state))
        state = self.run_guard()
        self.assert_limits(**{'4': 1})
        self.assertNotIn('mainfix_boost', state)

    def test_interrupted_write_recovers_expected_limits(self):
        crashing = self.root / 'interrupted.sh'
        source = GUARD.read_text()
        line = '        os.replace(tmp, CFG)\n'
        self.assertIn(line, source)
        crashing.write_text(source.replace(line, line + '        os._exit(97)\n'))
        crashing.chmod(0o700)
        self.pending(2)
        self.run_guard(script=crashing, returncode=97)
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})
        state = self.run_guard()
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})
        self.assertEqual(state['mainfix_expected'], {'4': 5, '12': 1, '15': 3})
        self.pending(0)
        self.run_guard()
        self.assert_limits()

    def test_outage_expires_after_three_runs(self):
        self.pending(2)
        self.run_guard()
        self.data['fail'] = 'projects/151/merge_requests'
        for _ in range(2):
            self.run_guard()
            self.assert_limits(**{'4': 5, '12': 1, '15': 3})
        state = self.run_guard()
        self.assert_limits()
        self.assertNotIn('mainfix_boost', state)

    def test_hot_cut_wins_during_outage(self):
        self.pending(2)
        self.run_guard()
        self.data['fail'] = 'projects/151/merge_requests'
        self.run_guard(100)
        self.run_guard(100)
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})
        self.run_guard(100)
        self.assert_limits(**{'19': 1, '15': 2})

    def test_low_restore_wins_during_outage(self):
        self.pending(2)
        self.run_guard()
        self.data['fail'] = 'projects/151/merge_requests'
        self.run_guard(60)
        self.run_guard(60)
        self.assert_limits(**{'4': 8})

    def test_donor_order_ignores_cut_list_membership(self):
        self.env['HOST_GUARD_LIMITS'] = '4:3,19:1'
        self.seed(**{'11': 3, '12': 1, '15': 2, '19': 3})
        self.data['routes']['11'] = [[134], [], True]
        self.pending(2)
        self.run_guard()
        self.assert_limits(**{'4': 5, '15': 1, '11': 2})

    def test_no_label_restore_matches_origin_main(self):
        baseline = self.root / 'baseline.sh'
        baseline.write_bytes(subprocess.check_output(
            ['git', '-C', str(Path(__file__).resolve().parent), 'show', f'{BASELINE}:scripts/host-guard.sh']))
        baseline.chmod(0o700)
        self.data['mrs'].clear()
        self.data['legacy_jobs'] = {'projects/151/jobs': [{'tag_list': ['\u202dbrowser\u202c']}]}
        self.data['routes']['19'] = [[151], ['deploy'], False]

        def decisions(script):
            self.seed(orig={'4': 8, '15': 5, '19': 3})
            self.run_guard(60, script=script)
            self.run_guard(60, script=script)
            return self.config.read_bytes(), (self.state / 'state.json').read_bytes()

        expected = decisions(baseline)
        self.assertEqual(json.loads(expected[1])['limits'], {'4': 8, '15': 5})
        self.assertEqual(decisions(GUARD), expected)

    def test_discovery_skips_unavailable_runners(self):
        self.data['fail'] = 'runners/1'
        self.data['routes']['11'] = [[], [], True]
        self.pending(2)
        self.run_guard()
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})
        log = (self.state / 'guard.log').read_text()
        for i in (1, 11):
            self.assertIn(f'skipped runner #{i}', log)

    def test_healthy_discovery_follows_disk_cut(self):
        self.seed(orig={}, **{'4': 8})
        self.env['HOST_GUARD_LIMITS'] = '4:3'
        self.env['HOST_GUARD_DISK_FREE_GB'] = '20'
        self.data['expected_at_discovery'] = {'4': 3}
        self.pending(2)
        self.run_guard()
        self.assert_limits(**{'4': 5, '12': 1, '15': 3})

    def test_hot_without_transfer_skips_discovery(self):
        self.pending(2)
        self.run_guard(86)
        self.assertFalse((self.root / 'requests').exists(), 'hot run queried GitLab without a transfer')

    def test_overall_timeout_covers_token_read(self):
        token = self.root / 'stalled-token'
        os.mkfifo(token)
        self.env['HOST_GUARD_TOKEN_FILE'] = str(token)
        started = time.monotonic()
        try:
            self.run_guard(timeout=27)
        except subprocess.TimeoutExpired:
            self.fail('lookup outlived its 20-second overall deadline')
        self.assertLess(time.monotonic() - started, 27)
        self.assertIn('overall timeout', (self.state / 'guard.log').read_text())

    def test_protected_lanes_are_never_last_resort_donors(self):
        self.env['HOST_GUARD_LIMITS'] = '4:3,6:1,7:1,8:1,19:1'
        for i in (6, 7, 8):
            self.data['routes'][str(i)] = [[134], [], True]
        self.pending(2)
        for protected in (6, 7, 8):
            with self.subTest(protected=protected):
                limits = dict.fromkeys(CUT_LIMITS, 1) | {4: 3, protected: 4}
                self.seed(**{str(i): n for i, n in limits.items()})
                state = self.run_guard()
                self.assert_limits()
                self.assertNotIn('mainfix_boost', state)
                # Positive control: the same fixture grants one slot with an eligible donor.
                self.seed(**{str(i): n for i, n in (limits | {15: 2}).items()})
                self.run_guard()
                self.assert_limits(**{'4': 4, '15': 1})

    def test_job_on_second_page_is_counted(self):
        self.pending(1)
        self.data['jobs'][:0] = [dict(status='success')] * 100
        self.run_guard()
        self.assert_limits(**{'4': 4, '12': 1})


if __name__ == '__main__':
    unittest.main()
