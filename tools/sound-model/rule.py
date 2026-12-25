"""The alarm rule, small enough to rebuild in the app.

A model gives each class a score from 0 to 1 for every window of sound. A profile cares about a few classes; its
score for a window is the highest of them. The alarm sounds when at least `hold` seconds' worth of windows within the
last `within` seconds score at or above `threshold`. After an alarm, further ones within a minute count as the same.
"""

import math

import numpy as np

COOLDOWN_SECONDS = 60


def windows_needed(hold: float, within: float, hop: float) -> tuple[int, int]:
    """How many windows must score high (k), out of how many (n)."""
    n = max(1, round(within / hop))
    return min(n, max(1, math.ceil(hold / hop - 1e-9))), n


def sustained(scores: np.ndarray, hold: float, within: float, hop: float) -> np.ndarray:
    """For each window, the highest threshold at which the rule would sound there: the k-th highest of the last n."""
    k, n = windows_needed(hold, within, hop)
    padded = np.concatenate([np.zeros(n - 1, scores.dtype), scores])
    last_n = np.lib.stride_tricks.sliding_window_view(padded, n)
    return np.partition(last_n, n - k, axis=1)[:, n - k]


def alarms(sustained_scores: np.ndarray, threshold: float, hop: float) -> list[int]:
    """Windows at which an alarm starts."""
    out, quiet_until = [], -1.0
    for i in np.flatnonzero(sustained_scores >= threshold):
        if i * hop >= quiet_until:
            out.append(int(i))
            quiet_until = i * hop + COOLDOWN_SECONDS
    return out
