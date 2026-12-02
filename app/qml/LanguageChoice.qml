// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import SodiumUI

// The app's own language, for Settings › Language (LanguageMenu) and the first-launch picker (LanguageDialog).
// It is this app's entry in Sodium UI's `appLanguages` setting, which I18n reads and switches on at once (SodiumOS's
// Settings shows and sets the same entry). "system" removes the entry: the app follows the computer's language.
QtObject {
    /// The ten UI languages, in the order they are listed (docs/translating.md).
    readonly property var codes: ["en_US", "en_GB", "en_AU", "zh_CN", "zh_TW", "ja_JP", "ko_KR", "es_ES", "fr_FR", "de_DE"]
    /// What is in effect: "system", or the language picked for this app.
    readonly property string chosen: I18n.languageSource === "app" ? I18n.language : "system"

    /// Switches the app to `code`: "system" or one of `codes`.
    function choose(code) {
        if (I18n.appId === "")
            return
        Remote.setAppLanguage(Theme.store, I18n.appId, code)
        I18n.reload()
    }
}
