"""Download every clip, long recording and model in the manifests, and verify each by SHA-256.

    python fetch.py            # download what is missing, fail on any checksum mismatch
    python fetch.py --pin      # maintainers only: write checksums for rows that have none
"""

import csv
import hashlib
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
FILES = HERE / "cache" / "files"
MANIFESTS = [HERE / "models.csv", HERE / "manifest.csv"]
# Some hosts refuse a client that opens many connections at once.
_per_host = defaultdict(lambda: threading.Semaphore(4), {"groups.inf.ed.ac.uk": threading.Semaphore(1)})


def path_for(url: str) -> Path:
    """Where the file behind a URL is kept. The name is a hash, so odd file names cannot matter."""
    return FILES / hashlib.sha256(url.encode()).hexdigest()[:32]


def digest(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def download(url: str) -> Path:
    with _per_host[urllib.parse.urlsplit(url).hostname]:
        return _download(url)


def _download(url: str) -> Path:
    target = path_for(url)
    if target.exists():
        return target
    part = target.with_suffix(".part")
    for attempt in range(6):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "sound-model-fetch/1"})
            with urllib.request.urlopen(request, timeout=120) as r, part.open("wb") as f:
                while block := r.read(1 << 20):
                    f.write(block)
                expected = r.headers.get("Content-Length")
            if expected and part.stat().st_size != int(expected):
                raise OSError(f"got {part.stat().st_size} of {expected} bytes")
            part.rename(target)
            return target
        except (OSError, urllib.error.URLError) as error:
            if attempt == 5:
                raise RuntimeError(f"{url}: {error}") from error
            time.sleep(5 * 2**attempt)
    raise AssertionError


def main() -> int:
    pin = "--pin" in sys.argv
    FILES.mkdir(parents=True, exist_ok=True)
    problems = []
    for manifest in MANIFESTS:
        with manifest.open(newline="") as f:
            rows = list(csv.DictReader(f))
        wanted = {r["url"]: r["sha256"] for r in rows}

        def one(item):
            url, expected = item
            try:
                return url, expected, digest(download(url))
            except RuntimeError as error:
                return url, expected, error

        actual = {}
        with ThreadPoolExecutor(12) as pool:
            for i, (url, expected, got) in enumerate(pool.map(one, wanted.items()), 1):
                if isinstance(got, Exception):
                    problems.append(str(got))
                elif expected and got != expected:
                    problems.append(f"{url}: checksum is {got}, expected {expected}")
                elif not expected and not pin:
                    problems.append(f"{url}: no checksum in {manifest.name}")
                else:
                    actual[url] = got
                if i % 100 == 0:
                    print(f"{manifest.name}: {i}/{len(wanted)}", flush=True)
        if pin:
            for r in rows:
                r["sha256"] = r["sha256"] or actual.get(r["url"], "")
            with manifest.open("w", newline="") as f:
                w = csv.DictWriter(f, rows[0].keys(), lineterminator="\n")
                w.writeheader()
                w.writerows(rows)
        print(f"{manifest.name}: {len(actual)} of {len(wanted)} files verified")
    for p in problems:
        print("PROBLEM", p)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
