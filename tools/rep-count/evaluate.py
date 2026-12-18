#!/usr/bin/env python3
"""Score the rep counter on recordings from the Watch's "Record reps".

    python3 tools/rep-count/evaluate.py path/to/recordings/

Each workout is three files sharing a stem: <stem>-watch.csv (50 Hz device
motion), <stem>-airpods.csv (optional) and <stem>-events.jsonl (one line per
logged set, plus fixes and undos). A set's motion is the window from the
previous logged set (or the end of its rest) to its own log time. The
answer key is the set's reps after any later fix.
"""
from __future__ import annotations

import csv
import json
import pathlib
import sys
from collections import defaultdict

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from repcount import count  # noqa: E402


def load_motion(path: pathlib.Path) -> list[tuple[float, float, float, float]]:
    with path.open() as f:
        return [
            (float(r["t"]), float(r["ax"]) + float(r["gx"]), float(r["ay"]) + float(r["gy"]), float(r["az"]) + float(r["gz"]))
            for r in csv.DictReader(f)
        ]


def load_sets(path: pathlib.Path) -> list[dict]:
    sets: dict[str, dict] = {}
    start = None
    for line in path.read_text().splitlines():
        event = json.loads(line)
        kind = event["type"]
        if kind == "start":
            start = event["t"]
        elif kind == "set":
            sets[event["setId"]] = event
        elif kind == "setEdited" and event["setId"] in sets:
            sets[event["setId"]]["reps"] = event["reps"]
        elif kind == "unset":
            sets.pop(event["setId"], None)
    ordered = sorted(sets.values(), key=lambda e: e["t"])
    previous, rest_end = start, None
    for event in ordered:
        begin = previous if previous is not None else event["t"] - 120
        # The rest that followed the previous set, if it ended before this
        # one was logged: the set can't have started earlier.
        if rest_end is not None and begin < rest_end < event["t"]:
            begin = rest_end
        event["windowStart"] = max(begin, event["t"] - 120)
        previous, rest_end = event["t"], event.get("restEndsAt")
    return ordered


def main(folder: str) -> None:
    by_exercise: dict[str, list[tuple[int, int | None]]] = defaultdict(list)
    for events in sorted(pathlib.Path(folder).glob("*-events.jsonl")):
        stem = events.name[: -len("-events.jsonl")]
        motion_path = events.with_name(f"{stem}-watch.csv")
        if not motion_path.exists():
            continue
        motion = load_motion(motion_path)
        for s in load_sets(events):
            if not s.get("logsReps", True) or s.get("warmup"):
                continue
            window = [m for m in motion if s["windowStart"] <= m[0] <= s["t"]]
            name = s.get("exerciseId") or s.get("exercise", "?")
            by_exercise[name].append((s["reps"], count(window)))

    print(f"{'exercise':40} sets exact  ±1  nil")
    for name, rows in sorted(by_exercise.items()):
        n = len(rows)
        exact = sum(1 for truth, got in rows if got == truth)
        near = sum(1 for truth, got in rows if got is not None and abs(got - truth) <= 1)
        none = sum(1 for _, got in rows if got is None)
        print(f"{name:40} {n:4} {exact / n:5.0%} {near / n:4.0%} {none:4}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".")
