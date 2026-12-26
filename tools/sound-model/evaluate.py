"""Turn saved scores into alarms: choose a rule on the tuning part, then measure it on the held-out part.

python evaluate.py                 # choose, measure, write results/results.json and results/tables.md
python evaluate.py --tuning-only   # show the trade-offs on the tuning part, without touching the held-out part
"""

import argparse
import itertools
import json
import sys
from collections import defaultdict

import numpy as np

from rule import alarms, sustained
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
        "voices+dog+cat": [
            "Bark",
            "Yip",
            "Howl",
            "Bow-wow",
            "Whimper (dog)",
            "Growling",
            "Meow",
            "Caterwaul",
            "Dog",
            "Cat",
        ],
    },
}
# (hold, within) in seconds. Many clips are 5 to 7 s long, so a rule asking for much more could not be judged on them.
RULES = [(0, 0), (1, 3), (1, 5), (2, 5), (3, 6), (2, 8), (4, 8), (3, 10), (5, 10)]
THRESHOLDS = np.round(np.concatenate([np.arange(0.02, 0.1, 0.01), np.arange(0.1, 0.96, 0.05)]), 2)
# A setting is allowed only if, on the tuning part, it stays within all three. Fixed before the held-out part was used.
MAX_ALARMS_PER_HOUR = 0.1  # on the long recordings: about one a night
MAX_EVERYDAY = 0.02  # share of everyday clips that alarm, over all five versions
MAX_HAPPY_BABY = 0.10  # the same for happy babies alone, the closest thing to a cry
# Also measured on the held-out part: thresholds proposed after the tuned one was seen to alarm too often there. Such a
# threshold has not been tested on fresh data.
RAISED = {("pet", "ced-tiny"): 0.40}
# A family dog is not a baby, and a baby is not a pet: counted, but shown apart from everyday sounds.
OTHER_SUBJECT = {"baby": CATCH["pet"], "pet": CATCH["baby"]}


def labels(model: str) -> list[str]:
    return json.loads((SCORES / model / "labels.json").read_text())


def load_scores(model: str, items: list[dict]) -> dict:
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

    def shares(self, clips: list[dict], version: str) -> np.ndarray:
        """Share of the clips that alarm, at each threshold."""
        return (self.peaks(clips, version)[:, None] >= THRESHOLDS).mean(axis=0)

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
    return np.mean([setup.shares(g, v) for g in groups for v in VERSIONS], axis=0)


def alarm_rate(setup: Setup, long: list[dict]) -> np.ndarray:
    hours = sum(setup.data["scores"][r["id"]]["seconds"] for r in long) / 3600
    curves = [setup.curve(r["id"]) for r in long]
    return np.array([sum(len(alarms(c, t, setup.hop)) for c in curves) for t in THRESHOLDS]) / hours


def everyday(profile: str, clips: list[dict]) -> list[dict]:
    return [r for r in clips if r["label"] not in CATCH["baby"] + CATCH["pet"]]


def false_share(setup: Setup, clips: list[dict]) -> np.ndarray:
    return np.mean([setup.shares(clips, v) for v in VERSIONS], axis=0)


def tune(model, data, profile, clips, long) -> list[dict]:
    """Every setup at its lowest allowed threshold on the tuning part, best catch first."""
    calm = everyday(profile, clips)
    options = []
    for group, rule in itertools.product(CLASSES[profile], RULES):
        setup = Setup(model, data, profile, group, rule)
        rate, false = alarm_rate(setup, long), false_share(setup, calm)
        happy = false_share(setup, [r for r in calm if r["label"] == "baby_happy"])
        ok = (rate <= MAX_ALARMS_PER_HOUR) & (false <= MAX_EVERYDAY) & (happy <= MAX_HAPPY_BABY)
        # The rate is not strictly falling with the threshold (alarms merge), so every higher one must be allowed too.
        allowed = np.flatnonzero(np.logical_and.accumulate(ok[::-1])[::-1])
        if not len(allowed):
            continue
        i = allowed[0]
        caught = catch_score(setup, clips)
        numbers = {"caught": caught[i], "alarms_per_hour": rate[i], "everyday": false[i], "happy_baby": happy[i]}
        options.append(
            {"group": group, "hold_s": rule[0], "within_s": rule[1], "threshold": float(THRESHOLDS[i])}
            | {k: round(float(v), 3) for k, v in numbers.items()}
        )
    return sorted(options, key=lambda o: -o["caught"])


def clip_table(setup: Setup, clips: list[dict], threshold: float) -> dict:
    """Share of clips that alarm, by sound and version, with an interval for the first version."""
    out = {}
    for label, group in by_label(clips).items():
        hits = {v: setup.peaks(group, v) >= threshold for v in VERSIONS}
        low, high = share_interval(group, hits[VERSIONS[0]])
        out[label] = {
            "clips": len(group),
            "sources": len({r["group"] for r in group}),
            "interval": [round(low, 3), round(high, 3)],
            **{v: round(float(h.mean()), 3) for v, h in hits.items()},
        }
    return out


def long_table(setup: Setup, long: list[dict], threshold: float) -> tuple[dict, list]:
    out, events = {}, []
    for label, group in [*by_label(long).items(), ("all", long)]:
        hours = sum(setup.data["scores"][r["id"]]["seconds"] for r in group) / 3600
        count = 0
        for r in group:
            curve = setup.curve(r["id"])
            found = alarms(curve, threshold, setup.hop)
            count += len(found)
            if label != "all":
                events += [
                    {
                        "id": r["id"],
                        "label": label,
                        "at_s": round(i * setup.hop),
                        "score": round(float(curve[i : i + 10].max()), 2),
                    }
                    for i in found
                ]
        low, high = rate_interval(count, hours)
        out[label] = {
            "recordings": len(group),
            "hours": round(hours, 2),
            "alarms": count,
            "per_hour": round(count / hours, 3),
            "interval": [round(low, 3), round(high, 3)],
        }
    return out, events


def measure(model, data, profile, choice, clips, long) -> dict:
    setup = Setup(model, data, profile, choice["group"], (choice["hold_s"], choice["within_s"]))
    t = choice["threshold"]
    table, events = long_table(setup, long, t)
    others = [r for r in clips if r["label"] in OTHER_SUBJECT[profile]]
    result = {
        "catch": clip_table(setup, [r for r in clips if r["label"] in CATCH[profile]], t),
        "everyday": clip_table(setup, everyday(profile, clips), t),
        "other_subject": clip_table(setup, others, t),
        "long": table,
        "events": events,
        # What a different threshold would have done. For reading, not for choosing: the choice is made on the tuning part.
        "other_thresholds": [],
    }
    if profile == "baby":
        cries = [
            {**r, "label": "phones (donateacry)" if r["source"] == "donateacry" else "other recordings"}
            for r in clips
            if r["label"] == "baby_cry"
        ]
        result["cries_by_source"] = clip_table(setup, cries, t)
    caught, rate, false = (
        catch_score(setup, clips),
        alarm_rate(setup, long),
        false_share(setup, everyday(profile, clips)),
    )
    for i, other in enumerate(THRESHOLDS):
        result["other_thresholds"].append(
            {
                "threshold": float(other),
                "caught": round(float(caught[i]), 3),
                "alarms_per_hour": round(float(rate[i]), 3),
                "everyday": round(float(false[i]), 3),
            }
        )
    return result


def percent(x: float) -> str:
    return f"{100 * x:.0f}%"


def markdown(results: dict) -> str:
    out = ["Written by `evaluate.py`. Every number is from the held-out part unless it says tuning."]
    for profile in CATCH:
        for model, r in results[profile].items():
            c, m = r["choice"], r["held_out"]
            out += [
                f"\n## {profile}, {model}\n",
                f"Classes `{c['group']}`, threshold {c['threshold']:.2f}, {c['hold_s']} s of the last {c['within_s']} s (0 of 0: a single window).",
            ]
            head = " | ".join(["Sound", "Clips (sources)", *VERSIONS, "95% interval, as recorded"])
            for title, key in [
                ("Should alarm", "catch"),
                ("Cries by where they came from", "cries_by_source"),
                ("Everyday sounds, should not alarm", "everyday"),
                ("The other kind of subject", "other_subject"),
            ]:
                if key in m:
                    out += [f"\n{title}\n", f"| {head} |", "|---" * (len(VERSIONS) + 3) + "|"]
                    for label, x in m[key].items():
                        cells = [
                            label,
                            f"{x['clips']} ({x['sources']})",
                            *(percent(x[v]) for v in VERSIONS),
                            "-".join(map(percent, x["interval"])),
                        ]
                        out.append("| " + " | ".join(cells) + " |")
            out += [
                "\nLong recordings\n",
                "| Kind | Recordings | Hours | Alarms | Per hour | 95% interval |",
                "|---|---|---|---|---|---|",
            ]
            for label, x in m["long"].items():
                out.append(
                    f"| {label} | {x['recordings']} | {x['hours']:.1f} | {x['alarms']} | {x['per_hour']:.2f} | {x['interval'][0]:.2f}-{x['interval'][1]:.2f} |"
                )
    return "\n".join(out) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tuning-only", action="store_true")
    args = parser.parse_args()
    every = rows("manifest.csv")
    models = list(dict.fromkeys(r["id"] for r in rows("models.csv")))

    def part(kind, split):
        return [r for r in every if r["set"] == kind and r["split"] == split]

    results = {p: {} for p in CATCH}
    for model in models:
        data = load_scores(model, part("clip", "tune") + part("long", "tune"))
        held_out = None if args.tuning_only else load_scores(model, part("clip", "test") + part("long", "test"))
        for profile in CATCH:
            options = tune(model, data, profile, part("clip", "tune"), part("long", "tune"))
            print(f"\n{model} / {profile}, tuning part")
            for o in options[:8]:
                print("  ", " ".join(f"{k}={v}" for k, v in o.items()))
            if options and held_out:
                found = measure(model, held_out, profile, options[0], part("clip", "test"), part("long", "test"))
                results[profile][model] = {"choice": options[0], "runners_up": options[1:4], "held_out": found}
                if (profile, model) in RAISED:
                    choice = {k: options[0][k] for k in ("group", "hold_s", "within_s")}
                    choice["threshold"] = RAISED[profile, model]
                    found = measure(model, held_out, profile, choice, part("clip", "test"), part("long", "test"))
                    results[profile][f"{model}, raised threshold"] = {"choice": choice, "held_out": found}
    if not args.tuning_only:
        (HERE / "results").mkdir(exist_ok=True)
        (HERE / "results" / "results.json").write_text(json.dumps(results, indent=1) + "\n")
        (HERE / "results" / "tables.md").write_text(markdown(results))
    return 0


if __name__ == "__main__":
    sys.exit(main())
