// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// The 20 px tinted chip of the Remote boards (RemoteXpClient XC1, XC5; RemoteXpHost XT1–XT4): Online, In use, Asleep,
// Offline, Paired, On, Off, Allowed. Radius 10, padding 0 8, 11.5 / 600 text in the tone's colour over that colour at 14 %
// (neutral: white 7 % with text 2). An optional 12 px glyph before the text.
//
//     StatusChip { tone: "success"; text: qsTr("Paired") }
//     StatusChip { tone: "neutral"; text: qsTr("Off") }
Rectangle {
    id: chip

    property string text: ""
    /// success | warning | danger | accent | neutral
    property string tone: "neutral"
    property string iconName: ""

    readonly property color ink: tone === "success" ? Theme.success
                               : tone === "warning" ? Theme.warning
                               : tone === "danger" ? Theme.dangerText
                               : tone === "accent" ? Theme.accentInk : Theme.text2

    implicitWidth: row.implicitWidth + 16
    implicitHeight: 20
    radius: 10
    color: tone === "neutral" ? Theme.fill : Qt.rgba(ink.r, ink.g, ink.b, 0.14)

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 4
        Icon { visible: chip.iconName !== ""; name: chip.iconName; size: 12; color: chip.ink }
        Text {
            text: chip.text
            font: Theme.font("caption", { size: 11.5, weight: 600 })
            color: chip.ink
        }
    }
}
