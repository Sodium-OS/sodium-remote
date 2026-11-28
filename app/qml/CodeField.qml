// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// The 6-digit pairing code: six boxes over one hidden field (so paste works), checked by itself at the sixth digit.
// RemoteXpClient XC7–XC9: boxes 36 × 44, radius 10, white 7 %, 22 / 600 tabular digits, 8 px apart in two groups of three
// (a 12 px spacer between them); the box the next digit goes into has a 1.5 px accent ring, and a wrong code rings them
// all in danger while the digits stay.
FocusScope {
    id: field

    property bool error: false
    property bool busy: false
    readonly property alias text: input.text
    signal submitted(string code)

    implicitWidth: row.implicitWidth
    implicitHeight: 44
    activeFocusOnTab: true

    function clear() { input.text = "" }
    function focusInput() { input.forceActiveFocus() }
    /// Keeps the digits but selects them, so the next digit typed starts a new code (a wrong code's digits stay).
    function selectAll() { input.selectAll() }

    TextInput {
        id: input
        objectName: "code-input"
        focus: true
        width: 1; height: 1; opacity: 0
        maximumLength: 6
        inputMethodHints: Qt.ImhDigitsOnly
        validator: RegularExpressionValidator { regularExpression: /[0-9]{0,6}/ }
        enabled: !field.busy
        Accessible.name: qsTr("Pairing code")
        onTextChanged: if (text.length === 6) field.submitted(text)
    }

    MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }

    Row {
        id: row
        spacing: 8
        Repeater {
            model: 6
            // The fourth box carries the 12 px spacer between the groups on its leading side.
            Item {
                id: slot
                required property int index
                readonly property bool next: input.activeFocus && input.text.length === index
                width: 36 + (index === 3 ? 12 + 8 : 0)
                height: 44
                Rectangle {
                    anchors.right: parent.right
                    width: 36; height: 44
                    radius: 10
                    color: Theme.fill
                    border.width: field.error || slot.next ? 1.5 : 0
                    border.color: field.error ? Theme.danger : Theme.accent
                    Text {
                        anchors.centerIn: parent
                        text: slot.index < input.text.length ? input.text.charAt(slot.index) : ""
                        font: Theme.font("title", { size: 22, numeric: true })
                        color: Theme.text
                    }
                }
            }
        }
    }
}
