// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import SodiumUI

// The "being controlled" notification: a small own window above the taskbar's corner, Acrylic,
// that never takes the focus, with Disconnect and Dismiss. A Windows toast can't carry a button that works while the
// app is not in the foreground without a registered AppUserModelID, so this is our own window.
Window {
    id: win

    property string who: ""
    property real since: 0
    readonly property string brand: "Sodium Remote"

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    width: 360
    height: body.implicitHeight + 26
    visible: false
    objectName: "controlled-notice"

    function announce(name, startedAt) {
        who = name
        since = startedAt
        const scr = Qt.application.screens[0]
        x = scr.virtualX + scr.width - width - 16
        y = scr.virtualY + (scr.desktopAvailableHeight > 0 ? scr.desktopAvailableHeight : scr.height) - height - 16
        show()
        hideTimer.restart()
    }

    Timer { id: hideTimer; interval: 10000; onTriggered: win.hide() }
    Connections {
        target: Host
        function onControlChanged() { if (!Host.controlled) win.hide() }
    }

    WindowChrome {
        id: chrome
        window: win
        dark: Theme.dark
        backdrop: Theme.reduceTransparency ? "none" : "acrylic"
        resizable: false
    }

    // RemoteXpPresence XP2: 360 wide, radius 8 (DWM's own corner), padding 12 14 14, the Acrylic backdrop under the fill.
    Rectangle {
        anchors.fill: parent
        radius: 8
        color: chrome.backdropActive ? Theme.menu : Theme.surfaceSolid
        border.width: 1
        border.color: Theme.hairline
    }

    ColumnLayout {
        id: body
        x: 14
        y: 12
        width: parent.width - 28
        spacing: 0
        // the source line: the 16 px app tile, "Sodium Remote" 12 px text 2, and the 24 px close
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Rectangle {
                implicitWidth: 16
                implicitHeight: 16
                radius: 5
                gradient: Gradient {
                    GradientStop { position: 0; color: "#8E9BFF" }
                    GradientStop { position: 1; color: "#4E5CD8" }
                }
                Icon { anchors.centerIn: parent; name: "sodiumshell-remote-symbolic"; size: 10; color: "#ffffff" }
            }
            Text {
                Layout.fillWidth: true
                text: win.brand
                font: Theme.font("caption", { weight: 400 })
                color: Theme.text2
                elide: Text.ElideRight
            }
            IconButton {
                objectName: "notice-close"
                implicitWidth: 24
                implicitHeight: 24
                icon.name: "window-close-symbolic"
                icon.width: 12
                icon.height: 12
                tooltip: qsTr("Dismiss")
                onClicked: win.hide()
            }
        }
        WrappedLabel {
            Layout.fillWidth: true
            Layout.topMargin: 8
            text: qsTr("%1 is controlling this computer").arg(win.who)
            textItem.textFormat: Text.PlainText
            font: Theme.font("heading", { size: 14 })
            color: Theme.text
        }
        Text {
            // The board says "Connected at 10:42 over a direct path.": the route needs the host controller to send it (announce() gets
            // the name and the time only), so the time alone for now.
            Layout.fillWidth: true
            Layout.topMargin: 3
            text: win.since > 0 ? qsTr("Connected at %1. You can still use the keyboard and mouse.").arg(Format.timeOfDay(new Date(win.since * 1000))) : qsTr("You can still use the keyboard and mouse.")
            font: Theme.font("small")
            lineHeight: 17
            lineHeightMode: Text.FixedHeight
            color: Theme.text2
            wrapMode: Text.Wrap
        }
        // two equal-width 32 px buttons, 8 px apart
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 12
            spacing: 8
            uniformCellSizes: true
            Button {
                objectName: "notice-disconnect"
                Layout.fillWidth: true
                variant: "destructive"
                compact: true
                implicitHeight: 32
                text: qsTr("Disconnect")
                onClicked: { Host.disconnectClient(); win.hide() }
            }
            Button {
                objectName: "notice-dismiss"
                Layout.fillWidth: true
                compact: true
                implicitHeight: 32
                text: qsTr("Dismiss")
                onClicked: win.hide()
            }
        }
    }
}
