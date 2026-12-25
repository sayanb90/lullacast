"""Turn saved scores into alarms: choose a rule on the tuning part, then measure it on the held-out part.

    python evaluate.py                 # choose, measure, write results/results.json and results/tables.md
    python evaluate.py --tuning-only   # show the trade-offs on the tuning part, without touching the held-out part
"""

import argparse
import itertools
import json
import math
import sys
from collections import defaultdict

import numpy as np

from rule import alarms, sustained, windows_needed
from score import HERE, SCORES, VERSIONS, Ced, Yamnet, rows

# Which sounds each profile must catch, and which model classes count towards it.
CATCH = {"baby": ["baby_cry"], "pet": ["dog_whine", "dog_howl", "dog_bark", "cat_meow"]}
CLASSES = {
    "baby": {
        "cry": ["Baby cry, infant cry"],
        "cry+sob": ["Baby cry, infant cry", "Crying, sobbing"],
        "cry+sob+wail": ["Baby cry, infant cry", "Crying, sobbing", "Whimper", "Wail, moan"],
    },
    "pet": {
        "voices": ["Bark", "Yip", "Howl", "Bow-wow", "Whimper (dog)", "Growling", "Meow", "Caterwaul"],
        "voices+dog+cat": ["Bark", "Yip", "Howl", "Bow-wow", "Whimper (dog)", "Growling", "Meow", "Caterwaul", "Dog", "Cat"],
    },
}
# (hold, within) in seconds. Many clips are 5 to 7 s long, so a rule asking for much more could not be judged on them.
RULES = [(0, 0), (1, 3), (2, 5), (3, 6), (4, 8), (5, 10)]
THRESHOLDS = np.round(np.concatenate([np.arange(0.02, 0.1, 0.01), np.arange(0.1, 0.96, 0.05)]), 2)
MAX_ALARMS_PER_HOUR = 0.1
# A family dog is not a baby, and a baby is not a pet: counted, but shown apart from everyday sounds.
OTHER_SUBJECT = {"baby": CATCH["pet"], "pet": CATCH["baby"]}


def labels(model: str) -> list[str]:
    return json.loads((SCORES / model / "labels.json").read_text())


def load_scores(model: str, items: list[dict]) -> dict[str, dict]:
    names = labels(model)
    wanted = sorted({c for groups in CLASSES.values() for g in groups.values() for c in g})
    missing = [c for c in wanted if c not in names]
    if missing:
        raise SystemExit(f"{model} has no class {missing}")
    index = [names.index(c) for c in wanted]
    out = {}
    for r in items:
        with np.load(SCORES / model / f"{r['id']}.npz") as z:
            out[r["id"]] = {k: (float(z[k]) if k == "seconds" else z[k][:, index].astype(np.float32)) for k in z.files}
    return {"classes": wanted, "scores": out}


class Setup:
    """One model, one set of classes, one duration rule: everything except the threshold."""

    def __init__(self, model, data, profile, group, rule):
        self.model, self.profile, self.group, self.rule = model, profile, group, rule
        self.hop = {"yamnet": Yamnet}.get(model, Ced).hop / 16000
        self.data = data
        self.columns = [data["classes"].index(c) for c in CLASSES[profile][group]]

    def curve(self, item_id: str, version: str = VERSIONS[0]) -> np.ndarray:
        scores = self.data["scores"][item_id][version][:, self.columns].max(axis=1)
        return sustained(scores, *self.rule, self.hop)

    def peaks(self, clips: list[dict], version: str) -> np.ndarray:
        """The highest threshold at which each clip would still raise an alarm."""
        return np.array([self.curve(r["id"], version).max() for r in clips])


def by_label(items: list[dict]) -> dict[str, list[dict]]:
    out = defaultdict(list)
    for r in items:
        out[r["label"]].append(r)
    return dict(sorted(out.items()))


def rate_interval(events: int, hours: float) -> tuple[float, float]:
    """Exact 95% Poisson interval for a rate per hour."""
    from scipy.stats import chi2

    low = chi2.ppf(0.025, 2 * events) / 2 if events else 0.0
    return low / hours, chi2.ppf(0.975, 2 * events + 2) / 2 / hours


def share_interval(clips: list[dict], hit: np.ndarray) -> tuple[float, float]:
    """95% interval for a share, by resampling whole sources: ten clips of one dog are not ten dogs."""
    groups = defaultdict(list)
    for r, h in zip(clips, hit):
        groups[r["group"]].append(h)
    sums = np.array([(sum(g), len(g)) for g in groups.values()], float)
    pick = np.random.default_rng(0).integers(0, len(sums), (4000, len(sums)))
    totals = sums[pick].sum(axis=1)
    low, high = np.percentile(totals[:, 0] / totals[:, 1], [2.5, 97.5])
    return float(low), float(high)


def catch_score(setup: Setup, clips: list[dict]) -> np.ndarray:
    """Share caught at each threshold: every sound to catch and every version of it weighs the same."""
    groups = [v for k, v in by_label(clips).items() if k in CATCH[setup.profile]]
    return np.mean(
        [[(setup.peaks(g, v) >= t).mean() for t in THRESHOLDS] for g in groups for v in VERSIONS], axis=0
    )


def alarm_rate(setup: Setup, long: list[dict]) -> np.ndarray:
    hours = sum(setup.data["scores"][r["id"]]["seconds"] for r in long) / 3600
    curves = [setup.curve(r["id"]) for r in long]
    return np.array([sum(len(alarms(c, t, setup.hop)) for c in curves) for t in THRESHOLDS]) / hours


def everyday(profile: str, clips: list[dict]) -> list[dict]:
    return [r for r in clips if r["label"] not in CATCH["baby"] + CATCH["pet"]]


def tune(model, data, profile, clips, long):
    """Every setup at its best allowed threshold on the tuning part."""
    options = []
    for group, rule in itertools.product(CLASSES[profile], RULES):
        setup = Setup(model, data, profile, group, rule)
        caught, rate = catch_score(setup, clips), alarm_rate(setup, long)
        calm = everyday(profile, clips)
        false = np.mean([[(setup.peaks(calm, v) >= t).mean() for t in THRESHOLDS] for v in VERSIONS], axis=0)
        # Rates only fall as the threshold rises, so the first allowed threshold catches the most.
        allowed = np.flatnonzero(rate <= MAX_ALARMS_PER_HOUR)
        if len(allowed):
            i = allowed[0]
            options.append((float(caught[i]), setup, float(THRESHOLDS[i]), float(rate[i]), float(false[i])))
    return sorted(options, key=lambda o: -o[0])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tuning-only", action="store_true")
    args = parser.parse_args()
    every = rows("manifest.csv")
    models = list(dict.fromkeys(r["id"] for r in rows("models.csv")))
    part = lambda s, p: [r for r in every if r["set"] == s and r["split"] == p]
    for model in models:
        data = load_scores(model, part("clip", "tune") + part("long", "tune"))
        for profile in CATCH:
            print(f"\n{model} / {profile}: caught, false clips, false alarms/h, threshold")
            for caught, s, t, rate, false in tune(model, data, profile, part("clip", "tune"), part("long", "tune"))[:9]:
                print(f"  {caught:.3f}  {false:.3f}  {rate:.3f}  {t:.2f}  {s.group:15} hold {s.rule[0]} s within {s.rule[1]} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
