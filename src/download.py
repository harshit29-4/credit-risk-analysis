"""Download the LendingClub file (Kaggle) and economic series (FRED).

Usage: python src/download.py [--only fred|kaggle]
Kaggle needs a one-time `kaggle auth login` first.
"""
import argparse
import csv
import hashlib
import subprocess
import sys
import zipfile
from pathlib import Path

import requests

import config


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def fetch_fred(series):
    """Return the FRED series as {month: [values]}, in the order asked for."""
    table = {}
    for start in range(0, len(series), config.FRED_MAX_SERIES):
        batch = series[start:start + config.FRED_MAX_SERIES]
        response = requests.get(config.FRED_URL, params={"id": ",".join(batch)}, timeout=60)
        response.raise_for_status()
        rows = list(csv.reader(response.text.splitlines()))
        if rows[0] != ["observation_date", *batch]:
            raise RuntimeError(f"FRED did not return the series asked for: {rows[0][:15]}")
        for month, *values in rows[1:]:
            table.setdefault(month, [""] * len(series))[start:start + len(batch)] = values
    return dict(sorted(table.items()))


def download_fred():
    config.DATA_EXTERNAL.mkdir(parents=True, exist_ok=True)
    for path, series in [(config.FRED_PATH, config.FRED_SERIES),
                         (config.FRED_STATE_PATH, [f"{state}UR" for state in config.STATES])]:
        table = fetch_fred(series)
        with open(path, "w", encoding="utf-8", newline="") as f:
            writer = csv.writer(f, lineterminator="\n")
            writer.writerow(["observation_date", *series])
            writer.writerows([month, *values] for month, values in table.items())
        print(f"FRED: {path.name}, {len(series)} series, {len(table)} months, SHA-256 {sha256(path)}")


def download_kaggle():
    target = config.LOANS_PATH
    if target.exists():
        print(f"Kaggle: {target.name} already present, not downloading again")
    else:
        config.DATA_RAW.mkdir(parents=True, exist_ok=True)
        cli = Path(sys.executable).with_name("kaggle.exe" if sys.platform == "win32" else "kaggle")
        subprocess.run(
            [str(cli), "datasets", "download", config.KAGGLE_DATASET,
             "-f", config.LOANS_FILE, "-p", str(config.DATA_RAW)],
            check=True,
        )
        # Some CLI versions wrap the file in a zip
        wrapper = target.with_name(target.name + ".zip")
        if not target.exists() and wrapper.exists():
            with zipfile.ZipFile(wrapper) as z:
                z.extract(config.LOANS_FILE, config.DATA_RAW)
            wrapper.unlink()
        if not target.exists():
            raise FileNotFoundError(f"Download finished but {target} is missing")
    print(f"Size:    {target.stat().st_size:,} bytes")
    print(f"SHA-256: {sha256(target)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", choices=["fred", "kaggle"])
    only = parser.parse_args().only
    if only != "kaggle":
        download_fred()
    if only != "fred":
        download_kaggle()
