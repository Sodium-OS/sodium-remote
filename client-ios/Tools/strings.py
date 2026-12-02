#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
"""The iOS app's strings, for build-ios.sh: <language>.lproj/Localizable.strings from the Mac app's catalog (so the
wording and the ten translations are the Mac's) plus App/iOS.xcstrings (the few strings only the iOS app has), and
<language>.lproj/InfoPlist.strings from App/InfoPlist.xcstrings (the Local Network prompt).

  python3 -I Tools/strings.py <out dir>          writes the .lproj folders
  python3 -I Tools/strings.py --merged <file>    writes the merged catalog (for lint-swift-strings.py)

The Mac's converter does the conversion (client-mac/Tools/xcstrings-to-lproj.py): the same rules, the same errors.
A key in iOS.xcstrings that the Mac's catalog already has is an error, so the two never disagree.
"""
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAC = os.path.join(os.path.dirname(HERE), "client-mac")


def converter():
    spec = importlib.util.spec_from_file_location("xcstrings_to_lproj", os.path.join(MAC, "Tools", "xcstrings-to-lproj.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def merged():
    mac = load(os.path.join(MAC, "App", "Localizable.xcstrings"))
    ios = load(os.path.join(HERE, "App", "iOS.xcstrings"))
    both = sorted(set(mac["strings"]) & set(ios["strings"]))
    if both:
        sys.exit(f"strings.py: iOS.xcstrings repeats keys of the Mac's catalog: {both}")
    mac["strings"].update(ios["strings"])
    return mac


def main() -> int:
    conv = converter()
    if len(sys.argv) == 3 and sys.argv[1] == "--merged":
        with open(sys.argv[2], "w", encoding="utf-8") as f:
            json.dump(merged(), f, ensure_ascii=False, indent=2)
        return 0
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    out = sys.argv[1]
    cat = merged()
    plist = load(os.path.join(HERE, "App", "InfoPlist.xcstrings"))
    bad = conv.problems(cat) + conv.problems(plist)
    if bad:
        for line in bad:
            print(f"strings.py: {line}", file=sys.stderr)
        return 1
    n = conv.convert(cat, out)
    # InfoPlist.strings: the same conversion, under the name iOS reads Info.plist's strings from.
    for lang in sorted(os.listdir(out)):
        code = lang.removesuffix(".lproj")
        lines = []
        for key, entry in sorted(plist["strings"].items()):
            loc = entry.get("localizations", {}).get(code)
            if loc is not None:
                lines.append(f"{conv.quote(key)} = {conv.quote(loc['stringUnit']['value'])};")
        if lines:
            with open(os.path.join(out, lang, "InfoPlist.strings"), "w", encoding="utf-8") as f:
                f.write("\n".join(lines) + "\n")
    print(f"{len(cat['strings'])} strings, {n} languages")
    return 0


if __name__ == "__main__":
    sys.exit(main())
