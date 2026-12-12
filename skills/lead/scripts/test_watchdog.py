"""python3 test_watchdog.py"""
import unittest
from watchdog import decide, find_lead

NOW, Q = 1_000_000, 45 * 60


def lead(quiet_min=0, **kw):
    t = (NOW - quiet_min * 60) * 1000
    return {'id': 'a', 'repoName': 'lead', 'agent': 'claude', 'parent': None, 'startedAt': 1, 'state': 'done', 'card': None,
            'busy': None, 'log': [{'t': t}], 'context': {'used': 1000, 'limit': 1_000_000}, **kw}


def run(s, mem=None, **kw):
    acts, m = decide(s, NOW, mem or {}, Q, 300_000, **kw)
    return [k for k, _ in acts], m


class T(unittest.TestCase):
    def test_active_lead_is_left_alone(self):
        self.assertEqual(run(lead(10))[0], [])

    def test_quiet_lead_is_woken_in_every_state_it_can_stall_in(self):
        for kw in ({}, {'state': 'waiting', 'card': {'kind': 'asking'}}, {'state': 'working'},
                   {'state': 'working', 'busy': {'kind': 'background', 'nextAt': (NOW - 60) * 1000}}):
            self.assertEqual(run(lead(50, **kw))[0], ['type'], kw)

    def test_a_coming_wake_up_is_trusted(self):
        self.assertEqual(run(lead(50, state='working', busy={'kind': 'background', 'nextAt': (NOW + 60) * 1000}))[0], [])

    def test_alert_only_when_a_wake_up_went_unanswered(self):
        self.assertEqual(run(lead(50), {'poked': NOW - 60})[0], [])
        self.assertEqual(run(lead(100), {'poked': NOW - 46 * 60})[0], ['type', 'alert'])
        self.assertEqual(run(lead(50), {'poked': NOW - 90 * 60})[0], ['type'])

    def test_never_types_into_a_dialog(self):
        for card in (None, {'kind': 'permission'}, {'kind': 'question'}):
            acts, mem = run(lead(300, state='waiting', card=card), restart_at=NOW, state_at=NOW)
            self.assertEqual(acts, ['alert'])
            self.assertEqual(run(lead(300, state='waiting', card=card), mem)[0], [])

    def test_full_context_is_told_once_an_hour(self):
        acts, mem = run(lead(1, context={'used': 310_000, 'limit': 1_000_000}))
        self.assertEqual(acts, ['type'])
        self.assertEqual(run(lead(1, context={'used': 310_000, 'limit': 1_000_000}), mem)[0], [])
        self.assertEqual(run(lead(1, context={'used': 110_000, 'limit': 200_000}))[0], ['type'])

    def test_restart_needs_a_fresh_state_file_and_a_finished_turn(self):
        self.assertEqual(run(lead(1), restart_at=NOW, state_at=NOW - 60)[0], ['restart'])
        self.assertEqual(run(lead(1), restart_at=NOW, state_at=NOW - 7200)[0], ['type'])
        self.assertEqual(run(lead(1), restart_at=NOW)[0], ['type'])
        self.assertEqual(run(lead(1, state='working'), restart_at=NOW, state_at=NOW)[0], [])

    def test_missing_lead_alerts_once(self):
        acts, mem = run(None)
        self.assertEqual(acts, ['alert'])
        self.assertEqual(run(None, mem)[0], [])

    def test_finds_the_lead_not_its_workers(self):
        a, w = lead(), lead(id='w', parent='a', startedAt=9)
        self.assertEqual(find_lead([a, w, lead(id='x', agent='codex', startedAt=9)], 'lead')['id'], 'a')


if __name__ == '__main__':
    unittest.main()
