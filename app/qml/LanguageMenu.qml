// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import SodiumUI

// Settings › Language: "System language (…)" first, then the ten UI languages by their own names ("简体中文",
// "Deutsch"). A choice switches the app at once (LanguageChoice).
DropDownButton {
    id: menu

    readonly property LanguageChoice choice: LanguageChoice { }

    model: {
        void I18n.revision
        //: Settings › Language: follow this computer's own language. %1 is that language's own name, for example “简体中文”
        const out = [{ value: "system", label: qsTr("System language (%1)").arg(I18n.languageEndonym(I18n.systemLanguage)) }]
        for (const c of choice.codes)
            out.push({ value: c, label: I18n.languageEndonym(c) })
        return out
    }
    // A Binding, not `value:`: a pick from the menu assigns `value`, and the choice must keep following I18n after it.
    Binding on value { value: menu.choice.chosen }
    onActivated: index => choice.choose(model[index].value)
}
