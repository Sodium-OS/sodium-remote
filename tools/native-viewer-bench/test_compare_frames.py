# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from compare_frames import summarize, quantiles

HEADER = ("# epoch_mono_ns=123 (add us*1000 for CLOCK_MONOTONIC)\n"
          "frame_id,keyframe,bytes,host_rendered_us,host_captured_us,host_converted_us,host_encoded_us,"
          "send_us,first_pkt_us,last_pkt_us,decode_start_us,decoded_us,ready_us,transfer_ms,commit_us,present_us,skipped\n")


def row(i=1, decode=1000, end="4000,5000,0"):
    return f"{i},0,77,,,,,,0,100,200,{200+decode},{300+decode},0.100,{end}\n"


class FrameTests(unittest.TestCase):
    def test_counts_and_timebases(self):
        counts, stages = summarize(io.StringIO(HEADER + row() + row(2, end=",,1") + row(3, end=",,0")))
        self.assertEqual(counts, dict(rows=3, skipped=1, stamped=1, unstamped_unflagged=1))
        self.assertEqual(stages["decode start -> decoded"], (3, 0, (1.,)*3))
        self.assertEqual(stages["last packet -> present stamp*"], (1, 0, (4.9,)*3))

    def test_negative_and_true_zero(self):
        _, stages = summarize(io.StringIO(HEADER + row(end="4000,3999,0") + row(2, end="4000,4000,0")))
        self.assertEqual(stages["commit -> present stamp*"], (1, 1, (0.,)*3))
        self.assertEqual(quantiles([1,2,3,4]), (3,4,4))

    def test_bad_input(self):
        for content in ("frame_id,time\n", HEADER, HEADER + row(end="4000,5000,1"), HEADER + "1,0,77\n"):
            with self.subTest(content=content), self.assertRaises(ValueError):
                summarize(io.StringIO(content))

    def test_run_weighting_and_cli(self):
        with tempfile.TemporaryDirectory() as tmp:
            paths = [Path(tmp)/f"{i}.csv" for i in range(3)]
            for file, decode, n in zip(paths, [1000,5000,5000], [50,1,1]):
                file.write_text(HEADER + "".join(row(i, decode, end=",,0") for i in range(n)))
            cmd = [sys.executable, str(Path(__file__).with_name("compare_frames.py")),
                   "--baseline", *map(str, paths[:2]), "--candidate", str(paths[2])]
            output = subprocess.check_output(cmd, text=True).split("Candidate minus baseline")[1]
            metric = next(s for s in output.splitlines() if s.startswith("decode start -> decoded"))
            self.assertEqual(metric.split()[-3:], ["2.000"]*3)


if __name__ == "__main__":
    unittest.main()
