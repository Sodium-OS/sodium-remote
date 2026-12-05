# Comparing Windows viewer runs

Python 3.8+; standard library only. Compare one completed frame CSV per viewer session:

```sh
python3 compare_frames.py --baseline qt-1-frames.csv qt-2-frames.csv --candidate native-1-frames.csv native-2-frames.csv
python3 -m unittest -v test_compare_frames.py
```

Feed both variants the same workload on the same Windows machine, matching decoder, codec, resolution, refresh rate, driver and power settings. Alternate A/B order and repeat; change the UI and decoder in separate experiments. Include comparable warm-up in both captures or use separate warmed measurement sessions. The script includes all rows, not a hand-picked window.

* Each stage is the difference between the two named client-side timestamps in microseconds, converted to milliseconds. Blank endpoints are excluded; a negative interval is counted separately and not clamped to zero. `n` is the number of usable intervals. The decoder-call interval is not a GPU hardware timer. `last packet -> ready` includes queueing/pipeline work, not network transit.
* Windows `present_us` can come from DXGI frame statistics **or** an estimate (commit vicinity + a refresh period if statistics are still unavailable after 100 ms). There is no per-row source flag, so “stamped” does not prove physical display. Do not use these columns alone to claim lower input-to-photon latency.
* `skipped` counts only CSV rows explicitly marked as skipped (including pending frames at shutdown). Unflagged rows lacking a present stamp, such as headless runs, are counted separately. Lost packets, undecodable frames, and decoder errors cannot be reconstructed from frame IDs or the CSV. Inspect the session summary for those counters.
* Per-run p50/p95/p99 follow the existing viewer convention: sort and round the index `(n-1) * p` to nearest integer (half up). The final delta is candidate minus baseline for each percentile's median across runs. Each nonempty run has one vote per stage; applicable run counts are printed. Two uneven-sized captures are not two equally precise measurements, and a single pair is not evidence of significance.

Schema and behavior: [frame CSV writer](https://github.com/Sodium-OS/sodium-remote/blob/6bb777d6bf580bd9b4ca8df4bb858c5b877e37a9/client-engine/src/stats.rs#L356-L387) and [Windows presentation stamps](https://github.com/Sodium-OS/sodium-remote/blob/6bb777d6bf580bd9b4ca8df4bb858c5b877e37a9/client-windows/src/win.rs#L959-L987). This compares whole runs offline; it does not collect data or enable a new decoder.
