#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# The Android app's strings.xml in the ten languages, from the Mac app's catalog (so wording and
# translations match the Mac's), plus the few Android-only strings below. Run from anywhere:
#   python3 -I client-android/tools/strings.py
import json, os, sys, html
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
cat = json.load(open(f"{root}/client-mac/App/Localizable.xcstrings"))["strings"]
# android name -> Mac source key
REUSE = [
    ("computers", "Computers"),
    ("no_computers", "No computers yet"),
    ("pair_computer", "Pair a computer"),
    ("pair_computer_menu", "Pair a computer…"),
    ("pair_how", "Choose **Pair a device**. It shows a 6-digit code for 5 minutes."),
    ("no_pairing_open", "No pairing code is open"),
    ("checking", "Checking with the computer…"),
    ("pairing_code", "Pairing code"),
    ("type_code", "Type the 6-digit code that the computer shows."),
    ("code_mismatch", "That code didn’t match. Check the computer and try again."),
    ("pairing_closed", "The computer closed its pairing window. Make a new code there."),
    ("too_many_codes", "Too many wrong codes, so the computer withdrew it. Make a new code there."),
    ("server_busy", "The server is busy. Try again in a minute."),
    ("is_paired", "%@ is paired"),
    ("add", "Add"),
    ("cancel", "Cancel"),
    ("try_again", "Try again"),
    ("connect", "Connect"),
    ("connecting_to", "Connecting to %@…"),
    ("couldnt_connect", "Couldn’t connect to %@"),
    ("reconnecting", "Reconnecting…"),
    ("disconnect", "Disconnect"),
    ("disconnected", "Disconnected"),
    ("ended_at_computer", "Ended at the computer"),
    ("online", "Online"),
    ("offline", "Offline"),
    ("asleep", "Asleep"),
    ("isnt_online", "%@ isn’t online"),
    ("in_use_by_take_over", "In use by %@. Take over?"),
    ("take_over", "Take over"),
    ("forget_q", "Forget %@?"),
    ("forget", "Forget"),
    ("keyboard", "Keyboard"),
    ("settings", "Settings"),
    ("server_settings", "Server settings…"),
    ("server_link", "Server link"),
    ("paste_link", "Paste the link from the person who runs the server."),
    ("not_a_link", "That isn’t a Sodium Remote server link."),
    ("only_trusted_server", "Only add a server you trust. It can see which computers connect, and when."),
    ("trust_certificate", "Sodium Remote will trust this certificate for this server only."),
    ("add_server", "Add a server"),
    ("server_next_time", "The new server is used when this session ends."),
    ("no_server", "No server"),
    ("token_expired", "That enrollment token has expired. Ask the person who runs the server for a new one."),
    ("token_invalid", "That enrollment token isn’t valid. Check it with the person who runs the server."),
]
# New strings, not in the Mac app yet: translations to be reviewed by native speakers.
NEW = {
    "touch_trackpad": {"en": "Trackpad", "en-GB": "Trackpad", "en-AU": "Trackpad", "de": "Trackpad", "fr": "Trackpad", "es": "Trackpad",
                       "ja": "トラックパッド", "ko": "트랙패드", "zh-Hans": "触控板", "zh-Hant": "觸控板"},
    "touch_direct": {"en": "Touch", "en-GB": "Touch", "en-AU": "Touch", "de": "Touch", "fr": "Tactile", "es": "Táctil",
                     "ja": "タッチ", "ko": "터치", "zh-Hans": "触摸", "zh-Hant": "觸控"},
}
LANGS = {"en": "values", "en-GB": "values-en-rGB", "en-AU": "values-en-rAU", "zh-Hans": "values-zh-rCN", "zh-Hant": "values-zh-rTW",
         "ja": "values-ja", "ko": "values-ko", "es": "values-es", "fr": "values-fr", "de": "values-de"}

def esc(t):
    t = t.replace("**", "")
    t = t.replace("%@", "%1$s").replace("%lld", "%1$d")
    t = html.escape(t, quote=False)
    return t.replace("\\", "\\\\").replace("'", "\\'").replace('"', '\\"')

def value(key, lang):
    loc = cat[key].get("localizations", {})
    if lang in loc:
        return loc[lang]["stringUnit"]["value"]
    if lang == "en":
        return key
    raise SystemExit(f"{key!r} has no {lang}")

out = f"{root}/client-android/app/src/main/res"
for lang, d in LANGS.items():
    lines = ['<?xml version="1.0" encoding="utf-8"?>',
             "<!-- SPDX-License-Identifier: AGPL-3.0-only -->",
             "<!-- SPDX-FileCopyrightText: 2026 Ning Bao -->"]
    if lang == "en":
        lines.append("<!-- US English, the source. Most strings are the Mac app's, with its translations. -->")
    lines.append("<resources>")
    if lang == "en":
        lines.append('    <string name="app_name" translatable="false">Sodium Remote</string>')
    for name, key in REUSE:
        lines.append(f'    <string name="{name}">{esc(value(key, lang))}</string>')
    for name, t in NEW.items():
        lines.append(f'    <string name="{name}">{esc(t[lang])}</string>')
    lines.append("</resources>")
    os.makedirs(f"{out}/{d}", exist_ok=True)
    open(f"{out}/{d}/strings.xml", "w").write("\n".join(lines) + "\n")
print("ok")
