#!/usr/bin/env python3
"""Report GitHub release asset downloads. Runs separately from Bobnevis."""

import json
from pathlib import Path
import ssl
import sys
from urllib.request import Request, urlopen


ASSETS = {
    "Windows": "Bobnevis-Windows-x64.zip",
    "macOS": "Bobnevis-macOS-arm64.dmg",
    "Linux": "Bobnevis-x86_64.AppImage",
}


def releases():
    context = ssl.create_default_context()
    if sys.platform == "darwin" and not context.get_ca_certs() and Path("/etc/ssl/cert.pem").is_file():
        context.load_verify_locations("/etc/ssl/cert.pem")
    page = 1
    while True:
        url = f"https://api.github.com/repos/barbodak/bobnevis/releases?per_page=100&page={page}"
        with urlopen(Request(url, headers={"Accept": "application/vnd.github+json"}), timeout=30, context=context) as response:
            batch = json.load(response)
        yield from batch
        if len(batch) < 100:
            return
        page += 1


def report(batch):
    rows = []
    totals = [0] * len(ASSETS)
    for release in batch:
        if release["draft"]:
            continue
        counts = {
            asset["name"]: asset["download_count"]
            for asset in release["assets"] if asset["state"] == "uploaded"
        }
        values = [counts.get(name) for name in ASSETS.values()]
        if all(value is None for value in values):
            continue
        total = sum(value or 0 for value in values)
        rows.append([release["tag_name"], *("-" if v is None else v for v in values), total])
        for i, value in enumerate(values):
            totals[i] += value or 0
    if not rows:
        sys.exit("No published Bobnevis installers found.")
    for row in [["Release", *ASSETS, "Total"], *rows, ["Total", *totals, sum(totals)]]:
        print(f"{row[0]:<24}" + "".join(f"{n:>10}" for n in row[1:]))
    print("GitHub downloads only. A dash means no asset for that platform.")


if __name__ == "__main__":
    try:
        report(releases())
    except (OSError, ValueError, KeyError) as error:
        sys.exit(f"Could not read release counts from GitHub ({error}).")
