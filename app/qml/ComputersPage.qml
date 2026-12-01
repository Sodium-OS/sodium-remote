// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// The Computers page: a grid of cards, or, with none paired, the empty state with the computers nearby.
// RemoteXpClient XC1 (the list: 16 / 20 padding, the 12 px label and its hint 12 px over the grid) and XC2 (the empty state).
Item {
    id: page

    signal connectRequested(string hostId, bool fullscreen)
    signal addRequested()
    /// The empty state's "Connect by address": the Add sheet with its address field focused.
    signal addressRequested()
    signal pairRequested(string hostId)
    signal renameRequested(string hostId)
    signal forgetRequested(string hostId)

    readonly property int cardWidth: 212
    readonly property int gap: 14
    readonly property int padX: 20
    readonly property int columns: Math.max(1, Math.floor((width - 2 * padX + gap) / (cardWidth + gap)))

    /// For screenshots and tests: the card menu of a computer.
    function closeMenus() { cardMenu.close() }
    function menuAtHost(id) { cardMenu.hostId = id; cardMenu.popup(page, 40, 150) }

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: Math.max(height, content.implicitHeight + 36)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { }

        ColumnLayout {
            id: content
            x: page.padX
            // With no computers, the empty state (and the nearby list under it) is centred in the window, as the
            // first run and the sign-in are; when it's taller than the window it starts at the top and scrolls.
            y: Remote.computers.count === 0 ? Math.max(16, Math.round((flick.height - implicitHeight) / 2)) : 16
            width: flick.width - 2 * page.padX
            spacing: 18


            // With computers: the heading and the grid, 12 px apart.
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 2
                Layout.rightMargin: 2
                Layout.bottomMargin: -6
                visible: Remote.computers.count > 0
                spacing: 12
                StyledText {
                    text: qsTr("Computers")
                    style: "label"
                    color: Theme.text3
                }
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignRight
                    wrapMode: Text.Wrap
                    text: qsTr("Double-click or Return connects")
                    font: Theme.font("caption", { weight: 400 })
                    color: Theme.text3
                }
            }
            Flow {
                Layout.fillWidth: true
                visible: Remote.computers.count > 0
                spacing: page.gap
                Repeater {
                    model: Remote.computers
                    ComputerCard {
                        required property var model
                        width: page.cardWidth
                        computer: model
                        onConnectRequested: (id, fs) => page.connectRequested(id, fs)
                        onMenuRequested: (item, id) => cardMenu.openFor(item, id)
                    }
                }
            }

            // Without: the empty state (XC2): the 52 px app tile, 17 / 600 title, the 13 / 18 line, and two buttons.
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: 12
                Layout.bottomMargin: 4
                visible: Remote.computers.count === 0
                spacing: 10
                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 52
                    implicitHeight: 52
                    radius: 15
                    gradient: Gradient {
                        orientation: Gradient.Vertical
                        GradientStop { position: 0; color: "#8E9BFF" }
                        GradientStop { position: 1; color: "#4E5CD8" }
                    }
                    // The tile's inner highlight above and shade below.
                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.14)
                    }
                    Icon { anchors.centerIn: parent; name: "sodiumshell-remote-symbolic"; size: 26; color: "#FFFFFF" }
                }
                WrappedLabel {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: qsTr("No computers yet")
                    font: Theme.font("title", { size: 17 })
                    color: Theme.text
                }
                Text {
                    Layout.fillWidth: true
                    Layout.maximumWidth: 380
                    Layout.alignment: Qt.AlignHCenter
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: qsTr("Add a computer on this network, or type its address.")
                    font: Theme.font("body")
                    lineHeight: 18
                    lineHeightMode: Text.FixedHeight
                    color: Theme.text2
                }
                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 6
                    spacing: 8
                    Button {
                        objectName: "empty-add"
                        variant: "primary"
                        icon.name: "list-add-symbolic"
                        text: qsTr("Add a computer")
                        onClicked: page.addRequested()
                    }
                    Button {
                        objectName: "empty-address"
                        text: qsTr("Connect by address")
                        onClicked: page.addressRequested()
                    }
                }
            }

            // Computers nearby that aren't paired yet: one grouped card, 520 at most, centred under the empty state and
            // at the left under the computers' grid.
            SettingsRowGroup {
                Layout.fillWidth: true
                Layout.maximumWidth: 520
                Layout.alignment: Remote.computers.count === 0 ? Qt.AlignHCenter : Qt.AlignLeft
                visible: Remote.nearby.count > 0
                title: qsTr("On this network")
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Repeater {
                        model: Remote.nearby
                        Item {
                            id: nrow
                            required property var model
                            Layout.fillWidth: true
                            implicitHeight: nearbyRow.implicitHeight
                            ControlRow {
                                id: nearbyRow
                                width: parent.width
                                iconName: (nrow.model.os ?? "") === "mac" ? "computer-laptop-symbolic" : "video-display-symbolic"
                                iconColor: Theme.barText
                                text: nrow.model.name
                                // The OS comes first once the engine sends it with the mDNS record (it doesn't yet).
                                description: (nrow.model.os ?? "") !== ""
                                             //: A computer found on this network. %1 is its system, for example "Windows"
                                             ? qsTr("%1 · Found nearby · not paired yet").arg(Fmt.osName(nrow.model.os))
                                             : qsTr("Found nearby · not paired yet")
                                Button {
                                    objectName: "nearby-pair-" + nrow.model.hostId
                                    compact: true
                                    text: qsTr("Pair…")
                                    onClicked: page.pairRequested(nrow.model.hostId)
                                }
                            }
                            // The hairline between rows, inset 16.
                            Rectangle {
                                visible: nrow.y > 0
                                x: 16
                                width: parent.width - 32
                                height: 1
                                color: Theme.cardBorder
                            }
                        }
                    }
                }
            }
        }
    }

    // The card's menu (XC4): 252 wide, a 16 px glyph on every item, Return beside Connect.
    Menu {
        id: cardMenu
        property string hostId: ""
        minimumWidth: 252
        function openFor(item, id) {
            hostId = id
            popup(item, 8, item.height - 8)
        }
        MenuItem { text: qsTr("Connect"); icon.name: "sodiumshell-remote-symbolic"; shortcut: qsTr("Return", "the Return key, shown beside Connect"); onTriggered: page.connectRequested(cardMenu.hostId, false) }
        MenuItem { text: qsTr("Connect in full screen"); icon.name: "view-fullscreen-symbolic"; onTriggered: page.connectRequested(cardMenu.hostId, true) }
        MenuSeparator { }
        MenuItem { text: qsTr("Rename…"); icon.name: "edit-rename-symbolic"; onTriggered: page.renameRequested(cardMenu.hostId) }
        MenuItem {
            text: qsTr("Copy ID")
            icon.name: "edit-copy-symbolic"
            onTriggered: {
                idCopy.text = Remote.computers.get(cardMenu.hostId).code ?? ""
                idCopy.selectAll()
                idCopy.copy()
            }
        }
        MenuSeparator { }
        MenuItem { text: qsTr("Forget this computer…"); icon.name: "user-trash-symbolic"; destructive: true; onTriggered: page.forgetRequested(cardMenu.hostId) }
    }
    TextInput { id: idCopy; visible: false }
}
