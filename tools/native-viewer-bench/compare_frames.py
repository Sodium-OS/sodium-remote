#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
"""Compare two groups of Sodium Remote frame CSVs, without pooling frames."""

import argparse
import csv
from pathlib import Path
from statistics import median

HEADER = ("frame_id,keyframe,bytes,host_rendered_us,host_captured_us,host_converted_us,"
          "host_encoded_us,send_us,first_pkt_us,last_pkt_us,decode_start_us,decoded_us,"
          "ready_us,transfer_ms,commit_us,present_us,skipped").split(",")
STAGES = {
    "last packet -> decode start": ("last_pkt_us", "decode_start_us"),
    "decode start -> decoded": ("decode_start_us", "decoded_us"),
    "decoded -> ready": ("decoded_us", "ready_us"),
    "last packet -> ready": ("last_pkt_us", "ready_us"),
    "ready -> commit": ("ready_us", "commit_us"),
    "commit -> present stamp*": ("commit_us", "present_us"),
    "last packet -> present stamp*": ("last_pkt_us", "present_us"),
}
PERCENT = (50, 95, 99)


def quantiles(samples):
    if not samples:
        return (None,) * len(PERCENT)
    samples = sorted(samples)
    # stats.rs: round((length - 1) * p), with positive half-ties upward.
    return tuple(samples[((len(samples) - 1) * p + 50) // 100] for p in PERCENT)


def summarize(lines):
    reader = csv.reader(line for line in lines if not line.startswith("#"))
    if next(reader, None) != HEADER:
        raise ValueError("expected the Sodium Remote per-frame CSV header")
    counts = dict(rows=0, skipped=0, stamped=0, unstamped_unflagged=0)
    values = {name: [] for name in STAGES}
    backwards = dict.fromkeys(STAGES, 0)
    for fields in reader:
        if len(fields) != len(HEADER):
            raise ValueError(f"data row {counts['rows'] + 1}: wrong number of fields")
        row = dict(zip(HEADER, fields))
        counts["rows"] += 1
        skipped = row["skipped"]
        if skipped not in ("0", "1") or (skipped == "1" and row["present_us"]):
            raise ValueError(f"data row {counts['rows']}: inconsistent skipped/present flags")
        key = "skipped" if skipped == "1" else "stamped" if row["present_us"] else "unstamped_unflagged"
        counts[key] += 1
        for name, (a, b) in STAGES.items():
            if not row[a] or not row[b]:
                continue
            try:
                us = int(row[b]) - int(row[a])
            except ValueError as exc:
                raise ValueError(f"data row {counts['rows']}: non-integer {a} or {b}") from exc
            if us < 0:
                backwards[name] += 1
            else:
                values[name].append(us / 1000)
    if not counts["rows"]:
        raise ValueError("no captured frame rows")
    return counts, {k: (len(v), backwards[k], quantiles(v)) for k, v in values.items()}


def fmt(values):
    return " ".join(f"{v:8.3f}" if v is not None else "       -" for v in values)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for label in ("baseline", "candidate"):
        parser.add_argument("--" + label, nargs="+", type=Path, required=True, metavar="CSV")
    args = parser.parse_args()
    groups = []
    used = set()
    for label, files in vars(args).items():
        runs = []
        for path in files:
            if path.resolve() in used:
                parser.error(f"duplicate input: {path}")
            used.add(path.resolve())
            try:
                with path.open(encoding="utf-8", newline="") as f:
                    counts, result = summarize(f)
            except (ValueError, OSError, csv.Error) as exc:
                parser.error(f"{path}: {exc}")
            runs.append(result)
            print(f"\n{label}: {path}  " + " ".join(f"{k}={v}" for k, v in counts.items()))
            print(f"{'stage (ms)':32} {'n':>7} {'negative':>8}      p50      p95      p99")
            for name, (n, bad, q) in result.items():
                print(f"{name:32} {n:7} {bad:8} {fmt(q)}")
        groups.append(runs)
    print("\nCandidate minus baseline (ms): difference of medians of run-level percentiles")
    print(f"{'stage':32} {'runs A/B':>9}      p50      p95      p99")
    for name in STAGES:
        qa, qb = ([r[name][2] for r in group if r[name][0]] for group in groups)
        delta = [median(b) - median(a) for a, b in zip(zip(*qa), zip(*qb))] if qa and qb else [None]*3
        print(f"{name:32} {len(qa):4}/{len(qb):<4} {fmt(delta)}")
    print("* Windows present stamps can be estimated; provenance is not in the CSV. Not photon latency.")


if __name__ == "__main__":
    main()
