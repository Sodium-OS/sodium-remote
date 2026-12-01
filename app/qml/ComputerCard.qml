// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// One paired computer: the last picture the client saw of it (a placeholder until there is
// one) with its state pill and its system pill on it, the name and its menu, when it was last connected, and the path
// it took with the round trip. Double-click or Return connects; the Connect button on the picture (under the pointer)
// too; the menu button and a right click open the card's menu.
Rectangle {
    id: card

    /// The model row.
    property var computer: ({})
    readonly property bool dimmed: computer.state === "asleep" || computer.state === "offline"
    readonly property bool busy: computer.state === "connecting"
    readonly property string quality: computer.state === "offline" ? "none" : Fmt.routeQuality(computer.route ?? "", computer.rttMs ?? 0)

    signal connectRequested(string hostId, bool fullscreen)
    signal menuRequested(var item, string hostId)

    implicitWidth: 212
    implicitHeight: col.implicitHeight + 20
    radius: 14
    // RemoteXpClient XC1: white 5 % with a 6 % border at rest; pointed at, 6 % and a 12 % ring around it; focused, 2 px accent.
    color: hover.hovered || activeFocus ? Theme.rowHover : Theme.card
    border.width: activeFocus ? 2 : 1
    border.color: activeFocus ? Theme.accent : Theme.cardBorder
    activeFocusOnTab: true
    objectName: "card-" + computer.hostId
    Accessible.role: Accessible.Button
    Accessible.name: computer.name ?? ""
    Accessible.description: Fmt.stateText(computer)

    Behavior on color { ColorAnimation { duration: 120 } }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -1
        radius: parent.radius + 1
        visible: hover.hovered && !card.activeFocus
        color: "transparent"
        border.width: 1
        border.color: Theme.cardRing
    }

    HoverHandler { id: hover }
    TapHandler {
        acceptedButtons: Qt.LeftButton
        onDoubleTapped: card.connectRequested(card.computer.hostId, false)
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: card.menuRequested(card, card.computer.hostId)
    }
    Keys.onReturnPressed: connectRequested(computer.hostId, false)
    Keys.onEnterPressed: connectRequested(computer.hostId, false)

    ColumnLayout {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 8
        spacing: 10

        Rectangle {
            id: picture
            Layout.fillWidth: true
            Layout.preferredHeight: Math.round(width * 10 / 16)
            radius: 10
            clip: true
            // Until there is a picture: the OS's own wallpaper colours when the system is known (Windows teal, macOS indigo,
            // SodiumOS dusk, as the boards draw those desktops), else a dark accent.
            readonly property var wallpaper: ({
                windows: ["#0F2036", "#1B4660", "#3E7C8C"],
                mac: ["#161A27", "#222842", "#36344F"],
                sodiumos: ["#121733", "#2B2557", "#6E4A78"],
                linux: ["#121733", "#2B2557", "#6E4A78"]
            })[card.computer.os ?? ""] ?? [Qt.darker(Theme.accent, 3.2), Qt.darker(Theme.accent, 4.5), Qt.darker(Theme.accent, 6)]
            gradient: Gradient {
                GradientStop { position: 0; color: picture.wallpaper[0] }
                GradientStop { position: 0.5; color: picture.wallpaper[1] }
                GradientStop { position: 1; color: picture.wallpaper[2] }
            }

            // Until there is a picture of it: the generic screen.
            Icon {
                anchors.centerIn: parent
                visible: shot.status !== Image.Ready
                name: "video-display-symbolic"
                size: 40
                color: Qt.rgba(1, 1, 1, 0.55)
            }
            Image {
                id: shot
                anchors.fill: parent
                source: card.computer.thumb ?? ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: false
                smooth: true
                opacity: card.dimmed ? 0.45 : 1
                Behavior on opacity { NumberAnimation { duration: 120 } }
            }

            StatusPill {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.margins: 8
                state: card.computer.state ?? "offline"
            }
            OsPill {
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.margins: 8
                os: card.computer.os ?? ""
            }

            // Pointing at the picture: Connect, on it.
            Rectangle {
                anchors.fill: parent
                visible: card.busy || (hover.hovered && !card.dimmed) || connectButton.activeFocus
                color: Qt.rgba(8 / 255, 9 / 255, 16 / 255, 0.28)
                Spinner { anchors.centerIn: parent; visible: card.busy }
                Button {
                    id: connectButton
                    objectName: "card-connect-" + card.computer.hostId
                    anchors.centerIn: parent
                    visible: !card.busy
                    variant: "primary"
                    icon.name: "video-display-symbolic"
                    icon.width: 14
                    icon.height: 14
                    text: qsTr("Connect")
                    onClicked: card.connectRequested(card.computer.hostId, false)
                }
            }
        }

        // The text block: padding 10 4 0 6 (the 10 is the column's spacing); name 14 / 600, the state 12 / 16 1 px under it,
        // the path 4 px under that.
        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 6
            Layout.rightMargin: 4
            Layout.bottomMargin: 4
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    text: card.computer.name ?? ""
                    textFormat: Text.PlainText
                    font: Theme.font("row", { weight: 600 })
                    color: Theme.text
                    elide: Text.ElideRight // a computer's own name is user content
                }
                IconButton {
                    objectName: "card-menu-" + card.computer.hostId
                    icon.name: "view-more-horizontal-symbolic"
                    tooltip: qsTr("More for %1").arg(card.computer.name ?? "")
                    onClicked: card.menuRequested(card, card.computer.hostId)
                }
            }
            Text {
                Layout.fillWidth: true
                Layout.topMargin: 1
                text: Fmt.stateText(card.computer)
                font: Theme.font("caption", { weight: 400 })
                lineHeight: 16
                lineHeightMode: Text.FixedHeight
                color: Theme.text2
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 4
                visible: routeText.text !== ""
                spacing: 7
                // Path quality: three rising bars, like Wi-Fi strength; the lit ones follow the path.
                Row {
                    spacing: 2
                    Layout.alignment: Qt.AlignVCenter
                    Repeater {
                        model: 3
                        Rectangle {
                            required property int index
                            width: 3
                            height: 5 + index * 3
                            anchors.bottom: parent.bottom
                            radius: 1.5
                            // Lit bars in the quality's colour (good #E4E7EE, else amber), the rest in it at 28 %.
                            readonly property color ink: card.quality === "good" || card.quality === "none" ? Theme.barText : Theme.warning
                            color: index < Fmt.qualityBars(card.quality) ? ink : Qt.rgba(ink.r, ink.g, ink.b, 0.28)
                        }
                    }
                }
                Text {
                    id: routeText
                    Layout.fillWidth: true
                    text: Fmt.routeChip(card.computer.route ?? "", card.computer.rttMs ?? 0)
                    font: Theme.font("caption", { weight: 400 })
                    color: Theme.text2
                    wrapMode: Text.Wrap
                }
            }
        }
    }
}
