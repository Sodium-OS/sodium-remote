// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// The card the stream window shows over its picture (RemoteXpClient2 XS4, XS6, XS7, XS10; RemoteXpHud XH6, XH9): connecting,
// a failure, the secure screen. 392 wide (connecting 420), radius 18, padding 22 24, the HUD's glass with a 10 % border and the
// dialog shadow. A header row: a 40 px tile (radius 12) tinted by `tone` with a 20 px glyph, 14 px, then the title (16 / 600)
// over the text (13, line 1.55, text 2). Then the content (default slot), then the actions, right-aligned, 18 px below.
//
//     StreamCard {
//         tone: "warning"; iconName: "system-lock-screen-symbolic"
//         title: qsTr("Studio PC is showing a secure screen")
//         text: qsTr("…")
//         actions: [ Button { compact: true; text: qsTr("Disconnect") } ]
//     }
Rectangle {
    id: card

    property string title: ""
    property string text: ""
    property string iconName: ""
    /// warning | danger | neutral (info) | accent
    property string tone: "neutral"
    /// Replaces the tinted glyph tile (the connecting card's 36 px app tile).
    property Component tile: null
    default property alias content: extra.data
    property alias actions: actionRow.data

    readonly property color ink: tone === "warning" ? Theme.warning
                               : tone === "danger" ? Theme.danger
                               : tone === "accent" ? Theme.accentInk : Theme.text
    readonly property color tint: tone === "neutral" ? Theme.fill : Qt.rgba(ink.r, ink.g, ink.b, 0.14)

    implicitWidth: 392
    implicitHeight: column.implicitHeight + 44
    radius: 18
    color: Qt.rgba(26 / 255, 28 / 255, 38 / 255, 0.92)
    border.width: 1
    border.color: Theme.glassBorder

    Rectangle {   // the glass's top highlight
        x: card.radius; width: parent.width - 2 * card.radius; height: 1; y: 1
        color: Theme.hairline
    }

    ColumnLayout {
        id: column
        anchors.fill: parent
        anchors.leftMargin: 24
        anchors.rightMargin: 24
        anchors.topMargin: 22
        anchors.bottomMargin: 22
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            spacing: 14
            Loader {
                Layout.alignment: Qt.AlignTop
                active: card.tile !== null || card.iconName !== ""
                visible: active
                sourceComponent: card.tile !== null ? card.tile : glyphTile
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 4
                WrappedLabel {
                    Layout.fillWidth: true
                    visible: card.title !== ""
                    text: card.title
                    textItem.textFormat: Text.PlainText
                    style: "dialogTitle"
                    color: Theme.text
                }
                StyledText {
                    Layout.fillWidth: true
                    visible: card.text !== ""
                    text: card.text
                    textFormat: Text.PlainText
                    style: "message"
                    color: Theme.text2
                    wrapMode: Text.Wrap
                }
            }
        }
        ColumnLayout {
            id: extra
            Layout.fillWidth: true
            visible: children.length > 0
            spacing: 8
        }
        RowLayout {
            id: actionRow
            Layout.alignment: Qt.AlignRight
            Layout.topMargin: 18
            visible: children.length > 0
            spacing: 8
        }
    }

    Component {
        id: glyphTile
        Rectangle {
            implicitWidth: 40
            implicitHeight: 40
            radius: 12
            color: card.tint
            Icon { anchors.centerIn: parent; name: card.iconName; size: 20; color: card.ink }
        }
    }
}
