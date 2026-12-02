// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import SodiumUI

// The first launch: which language Sodium Remote uses, before anything else. The ten languages by their own names, in
// two columns of radio tiles, so someone who doesn't read the system's language still finds theirs; the system's
// language is chosen to begin with. A pick switches the app at once, this dialog too; picking the system's language
// means following the system. Settings › Language changes it later.
ContentDialog {
    id: dialog
    objectName: "language-dialog"

    readonly property LanguageChoice choice: LanguageChoice { }
    /// The language shown as chosen: the app's own when it has one, else the system's.
    readonly property string current: choice.chosen === "system" ? I18n.systemLanguage : choice.chosen

    title: qsTr("Choose a language")
    text: qsTr("You can change it later in Settings › Language.")
    minimumWidth: 460
    rejectText: ""
    acceptText: qsTr("Continue")

    // One language: an 18 px radio (the accent with a 7 px white dot, or a 1.5 px ring) and the language's own name.
    component LanguageTile: T.AbstractButton {
        id: tile
        property string code: ""
        Layout.fillWidth: true
        Layout.preferredWidth: 1   // the two columns share the width equally
        leftPadding: 12
        rightPadding: 12
        topPadding: 8
        bottomPadding: 8
        implicitWidth: implicitContentWidth + leftPadding + rightPadding
        implicitHeight: Math.max(38, implicitContentHeight + topPadding + bottomPadding)
        checked: dialog.current === code
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.role: Accessible.RadioButton
        Accessible.name: text
        Accessible.checked: checked
        background: Rectangle {
            radius: 9
            color: tile.checked ? Theme.accentSelected : tile.down ? Theme.pressed : tile.hovered ? Theme.hover : "transparent"
            FocusRing { shown: tile.visualFocus; controlRadius: parent.radius }
        }
        contentItem: RowLayout {
            spacing: 10
            Rectangle {
                implicitWidth: 18
                implicitHeight: 18
                radius: 9
                color: tile.checked ? Theme.accent : "transparent"
                border.width: tile.checked ? 0 : 1.5
                border.color: Theme.text3
                Rectangle { anchors.centerIn: parent; visible: tile.checked; width: 7; height: 7; radius: 3.5; color: "#ffffff" }
            }
            Text {
                Layout.fillWidth: true
                text: tile.text
                font: Theme.font("body", { weight: tile.checked ? 500 : 400 })
                color: Theme.text
                wrapMode: Text.Wrap
            }
        }
        onClicked: dialog.choice.choose(code === I18n.systemLanguage ? "system" : code)
    }

    GridLayout {
        objectName: "language-tiles"
        Layout.fillWidth: true
        columns: 2
        columnSpacing: 6
        rowSpacing: 2
        Accessible.role: Accessible.List
        Accessible.name: dialog.title
        Repeater {
            model: dialog.choice.codes
            LanguageTile {
                required property string modelData
                objectName: "language-" + modelData
                code: modelData
                text: I18n.languageEndonym(modelData)
            }
        }
    }
}
