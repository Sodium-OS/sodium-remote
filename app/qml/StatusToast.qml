// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// A short status over the window (RemoteXpHud XH7 "Back on desktop", RemoteXpClient2 XS7 "Reconnecting…"): 40 px (36 as a
// pill), radius 12 (18 as a pill), the HUD's glass with a 10 % border, a 16 px glyph or a spinner, 13 px text, and an optional
// 28 px dismiss. Uses Theme.metrics.controls.statusToast.
//
//     StatusToast { iconName: "object-select-symbolic"; iconColor: Theme.success; text: qsTr("Back on desktop"); dismissable: true }
//     StatusToast { pill: true; busy: true; text: qsTr("Reconnecting…") }
Rectangle {
    id: toast

    property string text: ""
    property string iconName: ""
    property color iconColor: Theme.text2
    /// A spinner in place of the glyph.
    property bool busy: false
    /// The round 36 px pill (reconnecting, connection lost) instead of the 40 px toast.
    property bool pill: false
    property bool dismissable: false
    signal dismissed()

    readonly property var metrics: Theme.metrics.controls.statusToast ?? ({ height: 40, paddingLeft: 14, paddingRight: 6, gap: 10, icon: 16, button: 28 })

    implicitWidth: row.implicitWidth + (pill ? 12 + 14 : metrics.paddingLeft + (dismissable ? metrics.paddingRight : 14))
    implicitHeight: pill ? 36 : metrics.height
    radius: pill ? 18 : 12
    color: Qt.rgba(26 / 255, 28 / 255, 38 / 255, 0.92)
    border.width: 1
    border.color: Theme.glassBorder

    RowLayout {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        x: toast.pill ? 12 : toast.metrics.paddingLeft
        spacing: toast.pill ? 8 : toast.metrics.gap
        Spinner { visible: toast.busy; size: 16 }
        Icon { visible: !toast.busy && toast.iconName !== ""; name: toast.iconName; size: toast.metrics.icon; color: toast.iconColor }
        Text {
            text: toast.text
            textFormat: Text.PlainText
            font: Theme.font("body", { weight: toast.pill ? 500 : 400 })
            color: Theme.text
        }
        IconButton {
            visible: toast.dismissable
            implicitWidth: toast.metrics.button
            implicitHeight: toast.metrics.button
            icon.name: "window-close-symbolic"
            icon.width: 12
            icon.height: 12
            tooltip: qsTr("Dismiss")
            onClicked: toast.dismissed()
        }
    }
}
