"""Run each model over every clip and long recording, and keep what it said in cache/scores.

    python score.py                      # everything that has not been scored yet
    python score.py --models yamnet      # one model
    python score.py --speed              # only time the models on one core

Clips are scored in five versions (see `versions`), long recordings as they are. The app would hear a stream, so a
model is given one window after another and its answer for each window is saved. `evaluate.py` turns those into alarms.
"""

import argparse
import csv
import hashlib
import json
import subprocess
import sys
import time
import zipfile
from concurrent.futures import ProcessPoolExecutor, as_completed
from pathlib import Path

import numpy as np
from scipy.signal import fftconvolve

from fetch import HERE, path_for

RATE = 16000
SCORES = HERE / "cache" / "scores"
CLIP_SECONDS = 30
PAD_SECONDS = 2
VERSIONS = ("as recorded", "20 dB quieter", "room noise, 10 dB below", "room noise, equal", "across the room")
# Background for the noisy versions: never the same recording for tuning and for testing.
ROOM_NOISE = {
    "tune": ["demand-DLIVING", "fan-sound-for-sleep-1"],
    "test": ["demand-DKITCHEN", "demand-DWASHING", "fan-sound-for-sleep-2", "old-air-conditioner-sound"],
}


def rows(name: str) -> list[dict]:
    with (HERE / name).open(newline="") as f:
        return list(csv.DictReader(f))


def load(row: dict) -> np.ndarray:
    """One recording as 16 kHz mono floats, whatever format it came in."""
    source, stdin = str(path_for(row["url"])), None
    if row["member"]:
        with zipfile.ZipFile(source) as z:
            source, stdin = "pipe:0", z.read(row["member"])
    seconds = row["dur"] or CLIP_SECONDS
    command = ["ffmpeg", "-v", "error", "-i", source, "-t", str(seconds), "-vn", "-ac", "1", "-ar", str(RATE)]
    out = subprocess.run([*command, "-f", "s16le", "pipe:1"], input=stdin, capture_output=True, check=True).stdout
    audio = np.frombuffer(out, "<i2").astype(np.float32) / 32768
    if len(audio) < RATE // 20:
        raise ValueError(f"{row['id']}: decoded to {len(audio)} samples")
    return audio


def loudness(audio: np.ndarray) -> float:
    """RMS of the parts that hold the sound: 100 ms frames within 20 dB of the loudest one."""
    n = RATE // 10
    frames = np.pad(audio, (0, -len(audio) % n)).reshape(-1, n)
    power = (frames**2).mean(axis=1)
    return float(np.sqrt(power[power >= power.max() / 100].mean())) + 1e-9


def reverb(audio: np.ndarray, rng: np.random.Generator) -> np.ndarray:
    """A plain room model: direct sound plus a decaying tail (0.5 s to fall 60 dB) carrying twice its energy."""
    t = np.arange(RATE // 2) / RATE
    tail = rng.normal(size=len(t)) * 10 ** (-3 * t / 0.5)
    tail *= np.sqrt(2 / (tail**2).sum())
    tail[0] += 1
    wet = fftconvolve(audio, tail)[: len(audio)].astype(np.float32)
    return wet * loudness(audio) / loudness(wet)


def versions(audio: np.ndarray, noise: np.ndarray, rng: np.random.Generator) -> dict[str, np.ndarray]:
    """The clip as it is, and as a phone further away would hear it. Each has 2 s of near silence at both ends."""
    pad = PAD_SECONDS * RATE
    level = loudness(audio)
    start = rng.integers(0, len(noise) - len(audio) - 2 * pad)
    room = noise[start : start + len(audio) + 2 * pad]
    room = room / loudness(room)
    hiss = rng.normal(0, 10 ** (-75 / 20), len(room)).astype(np.float32)
    padded = np.pad(audio, pad)
    far = np.pad(reverb(audio, rng), pad)
    out = {
        "as recorded": padded + hiss,
        "20 dB quieter": padded * 0.1 + hiss,
        "room noise, 10 dB below": padded + room * level * 10 ** (-10 / 20),
        "room noise, equal": padded + room * level,
        "across the room": far * 0.1 + room * level * 0.1 * 10 ** (-5 / 20) + hiss,
    }
    # A phone delivers 16-bit samples, so very quiet sound loses detail and very loud sound clips.
    return {k: (np.clip(np.round(v * 32768), -32768, 32767) / 32768).astype(np.float32) for k, v in out.items()}


class Yamnet:
    window, hop = 15600, 7800

    def __init__(self, files):
        from ai_edge_litert.interpreter import Interpreter

        self.net = Interpreter(str(files["model"]), num_threads=1)
        self.net.allocate_tensors()
        self.input = self.net.get_input_details()[0]["index"]
        self.output = self.net.get_output_details()[0]["index"]
        with zipfile.ZipFile(files["model"]) as z:
            self.labels = z.read("yamnet_label_list.txt").decode().splitlines()

    def __call__(self, window):
        self.net.set_tensor(self.input, window)
        self.net.invoke()
        return self.net.get_tensor(self.output)[0]


class Ced:
    window, hop = 3 * RATE, RATE

    def __init__(self, files):
        import sherpa_onnx

        with files["labels"].open(newline="") as f:
            self.labels = [r["display_name"] for r in csv.DictReader(f)]
        model = sherpa_onnx.AudioTaggingModelConfig(ced=str(files["model"]), num_threads=1)
        config = sherpa_onnx.AudioTaggingConfig(model=model, labels=str(files["labels"]), top_k=len(self.labels))
        self.net = sherpa_onnx.AudioTagging(config)

    def __call__(self, window):
        stream = self.net.create_stream()
        stream.accept_waveform(RATE, window)
        out = np.zeros(len(self.labels), np.float32)
        for event in self.net.compute(stream):
            out[event.index] = event.prob
        return out


def model_files(name: str) -> dict[str, Path]:
    return {r["file"]: path_for(r["url"]) for r in rows("models.csv") if r["id"] == name}


def make(name: str):
    return (Yamnet if name == "yamnet" else Ced)(model_files(name))


def run(model, audio: np.ndarray) -> np.ndarray:
    if len(audio) < model.window:
        audio = np.pad(audio, (0, model.window - len(audio)))
    starts = range(0, len(audio) - model.window + 1, model.hop)
    return np.stack([model(audio[s : s + model.window]) for s in starts]).astype(np.float16)


def seed(text: str) -> int:
    return int(hashlib.sha256(text.encode()).hexdigest()[:8], 16)


_noise, _models = {}, {}


def job(batch: list[dict], names: list[str]) -> str:
    by_id = {r["id"]: r for r in rows("manifest.csv")}
    for row in batch:
        todo = [n for n in names if not (SCORES / n / f"{row['id']}.npz").exists()]
        if not todo:
            continue
        audio = load(row)
        if row["set"] == "clip":
            rng = np.random.default_rng(seed(row["id"]))
            room = ROOM_NOISE[row["split"]][rng.integers(len(ROOM_NOISE[row["split"]]))]
            if room not in _noise:
                _noise[room] = load({**by_id[room], "dur": "300"})
            sounds = versions(audio, _noise[room], rng)
        else:
            sounds = {"as recorded": audio}
        for n in todo:
            model = _models.setdefault(n, None) or make(n)
            _models[n] = model
            target = SCORES / n / f"{row['id']}.npz"
            part = target.with_suffix(".part.npz")
            np.savez_compressed(part, seconds=len(audio) / RATE, **{k: run(model, v) for k, v in sounds.items()})
            part.rename(target)
    return batch[-1]["id"]


def speed(names: list[str]) -> None:
    """Time each model on one core, on a real recording: seconds of work per second of sound."""
    row = next(r for r in rows("manifest.csv") if r["id"] == "demand-DLIVING")
    audio = load({**row, "dur": "120"})
    lines = Path("/proc/cpuinfo").read_text().splitlines()
    cpu = next((x.split(":")[1].strip() for x in lines if x.startswith("model name")), "unknown")
    result = {"machine": cpu, "threads": 1, "models": {}}
    for n in names:
        model = make(n)
        run(model, audio[: 10 * RATE])
        times = []
        for _ in range(5):
            begin = time.perf_counter()
            run(model, audio)
            times.append((time.perf_counter() - begin) / (len(audio) / RATE))
        result["models"][n] = {
            "bytes": model_files(n)["model"].stat().st_size,
            "window_s": model.window / RATE,
            "hop_s": model.hop / RATE,
            "ms_per_second_of_sound": round(1000 * float(np.median(times)), 2),
        }
    (HERE / "results").mkdir(exist_ok=True)
    (HERE / "results" / "speed.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))


def main() -> int:
    known = list(dict.fromkeys(r["id"] for r in rows("models.csv")))
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--models", nargs="+", default=known, choices=known)
    parser.add_argument("--sets", nargs="+", default=["clip", "long"], choices=["clip", "long"])
    parser.add_argument("--speed", action="store_true")
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()
    if args.speed:
        speed(args.models)
        return 0
    for n in args.models:
        (SCORES / n).mkdir(parents=True, exist_ok=True)
        (SCORES / n / "labels.json").write_text(json.dumps(make(n).labels))
    every = [r for r in rows("manifest.csv") if r["set"] in args.sets]
    clips = [r for r in every if r["set"] == "clip"]
    long = sorted((r for r in every if r["set"] == "long"), key=lambda r: -float(r["dur"]))
    batches = [[r] for r in long] + [clips[i : i + 20] for i in range(0, len(clips), 20)]
    failed = 0
    with ProcessPoolExecutor(args.workers) as pool:
        futures = [pool.submit(job, b, args.models) for b in batches]
        for i, f in enumerate(as_completed(futures), 1):
            if f.exception():
                failed += 1
                print("PROBLEM", f.exception(), flush=True)
            if i % 20 == 0:
                print(f"{i}/{len(batches)} batches", flush=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
