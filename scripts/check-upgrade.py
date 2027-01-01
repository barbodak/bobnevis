#!/usr/bin/env python3
"""Reopen a disposable library using two unpacked Bobnevis CLI builds."""

import argparse
from contextlib import closing
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile


FIXTURE = Path(__file__).resolve().parents[1] / "Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav"


def check(previous, candidate, root):
    database = root / "library.sqlite"
    env = dict(os.environ, BOBNEVIS_DATA=str(root), BOBNEVIS_HISTORY=str(database))
    env.pop("BOBNEVIS_MODELS", None)
    captures = root / "captures"
    captures.mkdir()
    recording = captures / "Recording-1.wav"
    pending = captures / "Recording-2.wav"
    for path in (recording, pending):
        shutil.copyfile(FIXTURE, path)
    subprocess.run([previous, recording], check=True, env=env)
    tables = ["clips", "words", "recordings", "preferences", "dictations", "pending", "capture_jobs"]
    with closing(sqlite3.connect(database)) as db:
        db.execute("INSERT INTO recordings(clip,bytes) SELECT id,? FROM clips", (recording.stat().st_size,))
        db.execute("INSERT INTO preferences(key,value) VALUES ('trigger','toggle')")
        db.execute("INSERT INTO dictations(body) VALUES ('Previous dictation')")
        db.execute("INSERT INTO pending(path) VALUES (?)", (str(pending),))
        db.execute("INSERT INTO capture_jobs(path,title,failed) VALUES (?, 'Retry me', 1)", (str(pending),))
        db.commit()
        before = {table: set(db.execute(f"SELECT * FROM {table}")) for table in tables}
        if not all(before.values()):
            raise RuntimeError("The previous build did not create the expected test library")

    subprocess.run([candidate, FIXTURE], check=True, env=env)
    with closing(sqlite3.connect(database)) as db:
        for table, rows in before.items():
            if not rows.issubset(db.execute(f"SELECT * FROM {table}")):
                raise RuntimeError(f"Upgrade changed existing rows in {table}")
        if db.execute("SELECT COUNT(*) FROM clips").fetchone()[0] != len(before["clips"]) + 1:
            raise RuntimeError("New clip missing from upgraded library")
        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)] or list(db.execute("PRAGMA foreign_key_check")):
            raise RuntimeError("Library integrity check failed")
    for path in (recording, pending):
        if path.read_bytes() != FIXTURE.read_bytes():
            raise RuntimeError(f"Recording changed during upgrade ({path.name})")
    print("Existing and unfinished recordings, words, preferences and dictation history preserved.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("previous", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="bobnevis-upgrade-") as directory:
        check(args.previous.resolve(strict=True), args.candidate.resolve(strict=True), Path(directory).resolve())
