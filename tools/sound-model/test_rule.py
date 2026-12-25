"""python -m unittest"""

import unittest

import numpy as np

from rule import alarms, sustained, windows_needed


class RuleTest(unittest.TestCase):
    def test_windows_needed(self):
        self.assertEqual(windows_needed(2, 5, 0.5), (4, 10))
        self.assertEqual(windows_needed(0, 0, 1), (1, 1))
        self.assertEqual(windows_needed(9, 5, 1), (5, 5))

    def test_matches_counting_by_hand(self):
        scores = np.random.default_rng(1).random(200).astype(np.float32)
        s = sustained(scores, 3, 5, 1)
        for i in range(len(scores)):
            for threshold in (0.2, 0.5, 0.8):
                counted = (scores[max(0, i - 4) : i + 1] >= threshold).sum() >= 3
                self.assertEqual(bool(s[i] >= threshold), bool(counted))

    def test_one_short_sound_does_not_alarm(self):
        scores = np.array([0, 0, 1, 0, 0, 0], np.float32)
        self.assertEqual(alarms(sustained(scores, 2, 5, 1), 0.5, 1), [])

    def test_gaps_are_forgiven(self):
        scores = np.array([0, 1, 0, 1, 0, 0], np.float32)
        self.assertEqual(alarms(sustained(scores, 2, 5, 1), 0.5, 1), [3])

    def test_one_alarm_a_minute(self):
        self.assertEqual(alarms(np.ones(150, np.float32), 0.5, 1), [0, 60, 120])


if __name__ == "__main__":
    unittest.main()
