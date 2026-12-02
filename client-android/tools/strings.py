#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# The Android app's strings.xml in the ten languages, from the Mac app's catalog (so wording and
# translations match the Mac's), plus the few Android-only strings below. Run from anywhere:
#   python3 -I client-android/tools/strings.py
import html, json, os, re, sys
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
NNB = "\u202f"  # French: the narrow no-break space inside « »
cat = json.load(open(f"{root}/client-mac/App/Localizable.xcstrings"))["strings"]
# android name -> Mac source key
REUSE = [
    # The computers
    ("computers", "Computers"),
    ("no_computers", "No computers yet"),
    ("step_open_settings", "On the computer, open **Settings › Remote**."),
    ("pair_how", "Choose **Pair a device**. It shows a 6-digit code for 5 minutes."),
    ("step_type_here", "Type the code here."),
    ("enter_code", "Enter a code…"),
    ("pair_computer_menu", "Pair a computer…"),
    ("settings", "Settings"),
    ("connect", "Connect"),
    ("copy_id", "Copy ID"),
    ("forget_computer", "Forget this computer…"),
    ("forget_q", "Forget %@?"),
    ("forget", "Forget"),
    ("more_for", "More for %@"),
    ("online", "Online"),
    ("locked", "Locked"),
    ("in_use", "In use"),
    ("offline", "Offline"),
    ("asleep", "Asleep"),
    ("connecting", "Connecting…"),
    ("line_last_connected", "Last connected %@"),
    ("line_not_connected", "Not connected yet"),
    ("line_locked", "Locked: unlock in the stream"),
    ("line_in_use", "In use by %@"),
    ("line_asleep_since", "Asleep since %@"),
    ("line_last_seen", "Last seen %@"),
    ("line_finding_path", "Finding the best path…"),
    ("today_at", "today, %@"),
    ("yesterday_at", "yesterday, %@"),
    # Pairing
    ("pair_computer", "Pair a computer"),
    ("type_code", "Type the 6-digit code that the computer shows."),
    ("pairing_code", "Pairing code"),
    ("code_where", "The code is on the computer, under Settings › Remote › Pair a device."),
    ("code_paste", "Paste works too. It checks by itself at the sixth digit."),
    ("checking", "Checking with the computer…"),
    ("code_mismatch", "That code didn’t match. Check the computer and try again."),
    ("too_many_codes", "Too many wrong codes, so the computer withdrew it. Make a new code there."),
    ("code_expired", "This code expired. On the computer, choose New code."),
    ("no_computer_open", "No computer has a pairing window open. On the computer, choose Pair a device."),
    ("pairing_closed", "The computer closed its pairing window. Make a new code there."),
    ("server_busy", "The server is busy. Try again in a minute."),
    ("is_paired", "%@ is paired"),
    ("done", "Done"),
    ("connect_now", "Connect now"),
    ("close", "Close"),
    ("try_new_code", "Try a new code"),
    ("cancel", "Cancel"),
    # The server
    ("server", "Server"),
    ("address", "Address"),
    ("certificate", "Certificate"),
    ("public_cert", "Public"),
    ("pinned", "Pinned"),
    ("change", "Change…"),
    ("remove", "Remove"),
    ("no_server_foot", "Sodium Remote doesn’t contact any server until you add one. A server helps computers on different networks find each other, and relays the picture when they can’t connect directly."),
    ("no_server", "No server"),
    ("no_server_sub", "Computers on this network and by address still work."),
    ("add_server_menu", "Add a server…"),
    ("add_server", "Add a server"),
    ("paste_link", "Paste the link from the person who runs the server."),
    ("server_link", "Server link"),
    ("paste", "Paste"),
    ("not_a_link", "That isn’t a Sodium Remote server link."),
    ("continue_", "Continue"),
    ("add_q", "Add %@?"),
    ("server_in_link", "Server in the link"),
    ("pinned_by_link", "Pinned by the link"),
    ("enrollment_token", "Enrollment token"),
    ("included_in_link", "Included in the link"),
    ("carries_certificate", "This link carries its own certificate. Sodium Remote will trust it for this server only, so continue only if you trust whoever sent the link."),
    ("only_trusted_server", "Only add a server you trust. It can see which computers connect, and when."),
    ("add", "Add"),
    ("remove_q", "Remove %@?"),
    ("server_next_time", "The new server is used when this session ends."),
    # The stream's cards
    ("in_use_by_take_over", "In use by %@. Take over?"),
    ("streaming_now", "%@ is streaming %@ right now. Taking over ends that stream; nothing on the computer closes."),
    ("take_over", "Take over"),
    ("taken_over_by", "Taken over by %@"),
    ("take_it_back", "Take it back"),
    ("isnt_online", "%@ isn’t online"),
    ("try_now", "Try now"),
    ("connecting_to_card", "Connecting to %@"),
    ("usually_under", "Usually under 2 s"),
    ("couldnt_connect", "Couldn’t connect to %@"),
    ("try_again", "Try again"),
    ("reconnect", "Reconnect"),
    ("disconnected", "Disconnected"),
    ("hold_ended", "%@’s 2-minute hold ended, so it put the desk back. Reconnect starts a new session."),
    ("remote_stopped", "Remote stopped on %@. Reconnect when it’s back."),
    ("went_to_sleep", "%@ went to sleep"),
    ("ended_at_computer", "Ended at the computer"),
    ("typed_password", "Someone typed the password at %@, which ends the remote session."),
    ("is_locked", "%@ is locked"),
    ("unlock_then", "Unlock it at that computer, then reconnect."),
    ("not_allowing_control", "%@ isn’t allowing control"),
    ("allow_control", "Allow control on that computer, then try again."),
    ("cant_show_stream", "Remote can’t show the stream"),
    ("keyboard", "Keyboard"),
    ("disconnect", "Disconnect"),
    ("reconnecting", "Reconnecting…"),
    ("off", "Off"),
    # Game mode: the stream menu (each computer) and Settings (computers with no choice of their own)
    ("game_mode", "Game mode"),
    ("game_mode_sub", "The computer sends only new frames, without sharpening a still picture. Changing it while streaming sets it for that computer."),
    # The on-screen controller with a computer that can't take it
    ("pads_need_update", "Game controllers need a newer Sodium Remote on %@. Update it there to use them."),
    ("pads_not_here", "%@ can’t take game controllers."),
]
# New strings, not in the Mac app (the Mac's say "this Mac"); the same as the iOS app's (client-ios App/iOS.xcstrings).
# Translations to be reviewed by native speakers.
NEW = {
    "touch_trackpad": {"en": "Trackpad", "en-GB": "Trackpad", "en-AU": "Trackpad", "de": "Trackpad", "fr": "Trackpad", "es": "Trackpad",
                       "ja": "トラックパッド", "ko": "트랙패드", "zh-Hans": "触控板", "zh-Hant": "觸控板"},
    "touch_direct": {"en": "Touch", "en-GB": "Touch", "en-AU": "Touch", "de": "Touch", "fr": "Tactile", "es": "Táctil",
                     "ja": "タッチ", "ko": "터치", "zh-Hans": "触摸", "zh-Hant": "觸控"},
    # The joystick for games (stream menu › Joystick).
    "joystick": {"en": "Joystick", "en-GB": "Joystick", "en-AU": "Joystick", "de": "Joystick", "fr": "Joystick", "es": "Joystick",
                 "ja": "ジョイスティック", "ko": "조이스틱", "zh-Hans": "摇杆", "zh-Hant": "搖桿"},
    "joystick_wasd": {"en": "WASD", "en-GB": "WASD", "en-AU": "WASD", "de": "WASD", "fr": "WASD", "es": "WASD",
                      "ja": "WASD", "ko": "WASD", "zh-Hans": "WASD", "zh-Hant": "WASD"},
    "joystick_arrows": {"en": "Arrow keys", "en-GB": "Arrow keys", "en-AU": "Arrow keys", "de": "Pfeiltasten", "fr": "Touches fléchées",
                        "es": "Teclas de flecha", "ja": "矢印キー", "ko": "화살표 키", "zh-Hans": "方向键", "zh-Hant": "方向鍵"},
    "joystick_controller": {"en": "Controller", "en-GB": "Controller", "en-AU": "Controller", "de": "Controller", "fr": "Manette",
                            "es": "Mando", "ja": "コントローラ", "ko": "컨트롤러", "zh-Hans": "手柄", "zh-Hant": "手把"},
    "pair_this_device": {
        "en": "Pair this device with a SodiumOS computer to stream it here.",
        "en-GB": "Pair this device with a SodiumOS computer to stream it here.",
        "en-AU": "Pair this device with a SodiumOS computer to stream it here.",
        "de": "Kopple dieses Gerät mit einem SodiumOS-Computer, um ihn hier zu streamen.",
        "fr": "Associez cet appareil à un ordinateur SodiumOS pour le diffuser ici.",
        "es": "Empareja este dispositivo con un ordenador SodiumOS para transmitirlo aquí.",
        "ja": "このデバイスを SodiumOS コンピュータとペアリングすると、ここにストリーミングできます。",
        "ko": "이 기기를 SodiumOS 컴퓨터와 페어링하면 여기에서 스트리밍할 수 있습니다.",
        "zh-Hans": "将此设备与 SodiumOS 电脑配对，即可在这里串流它。",
        "zh-Hant": "將此裝置與 SodiumOS 電腦配對，即可在這裡串流它。"},
    "forget_body": {
        "en": "This device stops trusting its key and can’t connect until you pair again. %@ still lists this device until you remove it there.",
        "en-GB": "This device stops trusting its key and can’t connect until you pair again. %@ still lists this device until you remove it there.",
        "en-AU": "This device stops trusting its key and can’t connect until you pair again. %@ still lists this device until you remove it there.",
        "de": "Dieses Gerät vertraut dem Schlüssel nicht mehr und kann sich erst nach erneutem Koppeln verbinden. %@ führt dieses Gerät weiter, bis du es dort entfernst.",
        "fr": "Cet appareil ne fait plus confiance à sa clé et ne peut plus se connecter avant un nouvel appairage. %@ affiche toujours cet appareil tant que vous ne l’y retirez pas.",
        "es": "Este dispositivo deja de confiar en su clave y no puede conectarse hasta que vuelvas a emparejarlo. %@ sigue mostrando este dispositivo hasta que lo quites allí.",
        "ja": "このデバイスはそのキーを信頼しなくなり、再度ペアリングするまで接続できません。%@ 側で削除するまで、そちらにはこのデバイスが表示されたままです。",
        "ko": "이 기기는 해당 키를 더 이상 신뢰하지 않으며 다시 페어링할 때까지 연결할 수 없습니다. %@에서 제거하기 전까지는 그 컴퓨터에 이 기기가 계속 표시됩니다.",
        "zh-Hans": "此设备将不再信任它的密钥，重新配对前无法连接。在 %@ 上移除之前，它仍会列出此设备。",
        "zh-Hant": "此裝置將不再信任它的金鑰，重新配對前無法連線。在 %@ 上移除之前，它仍會列出此裝置。"},
    "offline_body": {
        "en": "It may be turned off or without internet.", "en-GB": "It may be turned off or without internet.",
        "en-AU": "It may be turned off or without internet.", "de": "Er ist vielleicht ausgeschaltet oder ohne Internet.",
        "fr": "Il est peut-être éteint ou sans connexion Internet.", "es": "Puede que esté apagado o sin conexión a internet.",
        "ja": "電源が切れているか、インターネットに接続されていない可能性があります。", "ko": "꺼져 있거나 인터넷에 연결되어 있지 않을 수 있습니다.",
        "zh-Hans": "它可能已关机或未连接互联网。", "zh-Hant": "它可能已關機或未連上網際網路。"},
    "key_saved": {
        "en": "Its key is saved on this device: %@", "en-GB": "Its key is saved on this device: %@", "en-AU": "Its key is saved on this device: %@",
        "de": "Sein Schlüssel ist auf diesem Gerät gespeichert: %@", "fr": "Sa clé est enregistrée sur cet appareil : %@",
        "es": "Su clave está guardada en este dispositivo: %@", "ja": "キーはこのデバイスに保存されています：%@",
        "ko": "키가 이 기기에 저장되었습니다: %@", "zh-Hans": "它的密钥已保存在此设备上：%@", "zh-Hant": "它的金鑰已儲存在此裝置上：%@"},
    "remove_server_body": {
        "en": "This device stops using the server. Paired computers stay paired, and computers on this network and by address still work.",
        "en-GB": "This device stops using the server. Paired computers stay paired, and computers on this network and by address still work.",
        "en-AU": "This device stops using the server. Paired computers stay paired, and computers on this network and by address still work.",
        "de": "Dieses Gerät nutzt den Server nicht mehr. Gekoppelte Computer bleiben gekoppelt, und Computer in diesem Netzwerk und per Adresse funktionieren weiter.",
        "fr": "Cet appareil n’utilise plus le serveur. Les ordinateurs associés le restent, et ceux de ce réseau ou joints par adresse fonctionnent toujours.",
        "es": "Este dispositivo deja de usar el servidor. Los ordenadores emparejados siguen emparejados, y los de esta red o por dirección siguen funcionando.",
        "ja": "このデバイスはサーバを使用しなくなります。ペアリング済みのコンピュータはそのままで、このネットワーク上やアドレス指定のコンピュータも引き続き使えます。",
        "ko": "이 기기는 더 이상 서버를 사용하지 않습니다. 페어링된 컴퓨터는 그대로 유지되며, 이 네트워크의 컴퓨터와 주소로 연결하는 컴퓨터는 계속 작동합니다.",
        "zh-Hans": "此设备将不再使用该服务器。已配对的电脑保持配对，此网络上的电脑和通过地址连接的电脑仍可使用。",
        "zh-Hant": "此裝置將不再使用該伺服器。已配對的電腦保持配對，此網路上的電腦和透過位址連線的電腦仍可使用。"},
    # The app's language: Settings › Language and the first launch, the Qt and Mac apps' strings with this device
    # for this computer. Android switches at once, so there is nothing to reopen.
    "language": {"en": "Language", "en-GB": "Language", "en-AU": "Language", "de": "Sprache", "fr": "Langue", "es": "Idioma",
                 "ja": "言語", "ko": "언어", "zh-Hans": "语言", "zh-Hant": "語言"},
    "app_language": {"en": "App language", "en-GB": "App language", "en-AU": "App language", "de": "App-Sprache",
                     "fr": "Langue de l’application", "es": "Idioma de la aplicación", "ja": "アプリの言語", "ko": "앱 언어",
                     "zh-Hans": "应用语言", "zh-Hant": "應用程式語言"},
    # %@ is the device's own language, in its own words: "简体中文".
    "system_language": {"en": "System language (%@)", "en-GB": "System language (%@)", "en-AU": "System language (%@)",
                        "de": "Systemsprache (%@)", "fr": "Langue du système (%@)", "es": "Idioma del sistema (%@)",
                        "ja": "システムの言語（%@）", "ko": "시스템 언어(%@)", "zh-Hans": "系统语言（%@）", "zh-Hant": "系統語言（%@）"},
    "language_foot": {
        "en": "Sodium Remote switches at once. System language follows this device’s language.",
        "en-GB": "Sodium Remote switches at once. System language follows this device’s language.",
        "en-AU": "Sodium Remote switches at once. System language follows this device’s language.",
        "de": "Die Änderung gilt sofort. Mit „Systemsprache“ folgt Sodium Remote der Sprache dieses Geräts.",
        "fr": f"Le changement est immédiat. Avec «{NNB}Langue du système{NNB}», Sodium Remote suit la langue de cet appareil.",
        "es": "El cambio es inmediato. Con «Idioma del sistema», Sodium Remote usa el idioma de este dispositivo.",
        "ja": "すぐに切り替わります。「システムの言語」を選ぶと、このデバイスの言語に合わせます。",
        "ko": "바로 바뀝니다. ‘시스템 언어’를 선택하면 이 기기의 언어를 따릅니다.",
        "zh-Hans": "更改后立即生效。选择“系统语言”时，Sodium Remote 跟随此设备的语言。",
        "zh-Hant": "變更後立即生效。選擇「系統語言」時，Sodium Remote 會跟隨此裝置的語言。"},
    "choose_language": {"en": "Choose a language", "en-GB": "Choose a language", "en-AU": "Choose a language",
                        "de": "Sprache wählen", "fr": "Choisissez une langue", "es": "Elige un idioma",
                        "ja": "言語を選択", "ko": "언어 선택", "zh-Hans": "选择语言", "zh-Hant": "選擇語言"},
    "change_later": {
        "en": "You can change it later in Settings › Language.", "en-GB": "You can change it later in Settings › Language.",
        "en-AU": "You can change it later in Settings › Language.", "de": "Das lässt sich später unter „Einstellungen › Sprache“ ändern.",
        "fr": f"Vous pourrez la modifier plus tard dans «{NNB}Réglages › Langue{NNB}».",
        "es": "Puedes cambiarlo más tarde en «Ajustes › Idioma».", "ja": "あとから「設定 › 言語」で変更できます。",
        "ko": "나중에 ‘설정 › 언어’에서 바꿀 수 있습니다.", "zh-Hans": "之后也可以在“设置 › 语言”中更改。",
        "zh-Hant": "之後也可以在「設定 › 語言」中變更。"},
    # Android 12 and earlier show nothing when something is copied (13 and later show their own note).
    "copied": {"en": "Copied", "en-GB": "Copied", "en-AU": "Copied", "de": "Kopiert", "fr": "Copié", "es": "Copiado",
               "ja": "コピーしました", "ko": "복사됨", "zh-Hans": "已复制", "zh-Hant": "已拷貝"},
}
LANGS = {"en": "values", "en-GB": "values-en-rGB", "en-AU": "values-en-rAU", "zh-Hans": "values-zh-rCN", "zh-Hant": "values-zh-rTW",
         "ja": "values-ja", "ko": "values-ko", "es": "values-es", "fr": "values-fr", "de": "values-de"}

def esc(t):
    """Android's form: placeholders numbered in order (%1$s, %2$s; a catalog's own %1$@ keeps its number), the
    catalog's **bold** as <b>, which getText keeps, and XML and Android's own escapes."""
    t = html.escape(t, quote=False)
    t = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", t)
    t = re.sub(r"%(\d+)\$@", r"%\1$s", t)
    t = re.sub(r"%(\d+)\$lld", r"%\1$d", t)
    n = iter(range(1, 10))
    t = re.sub(r"%(@|lld)", lambda m: f"%{next(n)}${'s' if m.group(1) == '@' else 'd'}", t)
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
    # REUSE-IgnoreStart
    lines = ['<?xml version="1.0" encoding="utf-8"?>',
             "<!-- SPDX-License-Identifier: AGPL-3.0-only -->",
             "<!-- SPDX-FileCopyrightText: 2026 Ning Bao -->"]
    # REUSE-IgnoreEnd
    if lang == "en":
        lines.append("<!-- US English, the source. Most strings are the Mac app's, with its translations. -->")
    lines.append("<resources>")
    if lang == "en":
        lines.append('    <string name="app_name" translatable="false">Sodium Remote</string>')
        lines.append("    <!-- Which of the ten this folder is (Language.kt's codes), so the app can tell which one Android picks. -->")
    lines.append(f'    <string name="lang_code">{lang}</string>')
    for name, key in REUSE:
        lines.append(f'    <string name="{name}">{esc(value(key, lang))}</string>')
    for name, t in NEW.items():
        lines.append(f'    <string name="{name}">{esc(t[lang])}</string>')
    lines.append("</resources>")
    os.makedirs(f"{out}/{d}", exist_ok=True)
    open(f"{out}/{d}/strings.xml", "w").write("\n".join(lines) + "\n")
print("ok")
