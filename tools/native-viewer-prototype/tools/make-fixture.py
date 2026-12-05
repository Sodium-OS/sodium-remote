# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
"""Use --check to verify the committed clip; --regenerate requires the development encoder."""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src" / "fixture.rs"
SIZE = 64 * 64
YS = [16, 64, 128, 192, 224, 80]
US = [72, 96, 112, 128, 144, 176]
VS = [192, 176, 160, 144, 112, 80]
COLORS = list(zip(YS, US, VS))

def proc(argv, data):
    return subprocess.run(argv, input=data, check=True, stdout=subprocess.PIPE).stdout

def reference(nv12):
    return b"".join(bytes([y]) * SIZE + (bytes([u, v]) * (SIZE // 4) if nv12 else
        bytes([u]) * (SIZE // 4) + bytes([v]) * (SIZE // 4)) for y, u, v in COLORS)

def encode():
    return proc(["ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "rawvideo",
        "-pix_fmt", "yuv420p", "-s", "64x64", "-r", "30", "-i", "pipe:0", "-an",
        "-c:v", "libx264", "-profile:v", "baseline", "-preset", "ultrafast", "-tune",
        "zerolatency", "-qp", "12", "-x264-params",
        "threads=1:aud=1:keyint=60:min-keyint=60:scenecut=0:repeat-headers=1:bframes=0",
        "-bsf:v", "filter_units=remove_types=6", "-f", "h264", "pipe:1"], reference(False))

def source(data):
    header = ("// SPDX-License-Identifier: AGPL-3.0-only\n"
        "// SPDX-FileCopyrightText: 2026 Ning Bao\n"
        "// Original 64x64 colored planes; see tools/make-fixture.py.\n"
        "#[rustfmt::skip]\npub const CLIP: &[u8] = &[\n")
    lines = ["    " + ", ".join(f"0x{b:02x}" for b in data[i:i+16]) + ",\n"
        for i in range(0, len(data), 16)]
    return header + "".join(lines) + "];\n"

def main():
    args = argparse.ArgumentParser(description=__doc__)
    mode = args.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--regenerate", action="store_true")
    flags = args.parse_args()
    data = encode() if flags.regenerate else bytes(int(x, 16) for x in
        re.findall(r"0x([0-9a-fA-F]{2})", SRC.read_text(encoding="utf-8")))
    types = proc(["ffprobe", "-v", "error", "-f", "h264", "-i", "pipe:0",
        "-show_entries", "frame=pict_type", "-of", "csv=p=0"], data).decode().split()
    if types != ["I", "P", "P", "P", "P", "P"]:
        raise RuntimeError(f"unexpected picture types: {types}")
    print(f"Annex B: {len(data)} bytes, {','.join(types)}, SHA256 {hashlib.sha256(data).hexdigest()}")
    for fmt in ("yuv420p", "nv12"):
        decoded = proc(["ffmpeg", "-v", "error", "-threads", "1", "-f", "h264", "-i", "pipe:0",
            "-threads", "1", "-f", "rawvideo", "-pix_fmt", fmt, "pipe:1"], data)
        if decoded != reference(fmt == "nv12"):
            raise RuntimeError(f"independent {fmt} golden frame mismatch")
        print(f"{fmt}: {len(decoded)} reference bytes match, SHA256 {hashlib.sha256(decoded).hexdigest()}")
    if flags.regenerate:
        SRC.write_text(source(data), encoding="utf-8")

if __name__ == "__main__":
    main()
