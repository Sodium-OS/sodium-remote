// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import SodiumUI

// The tray icon's menu (RemoteXpPresence XP1): the app and its state, who is connected (a card with a soft red
// Disconnect), then Open Sodium Remote, Allow remote control, Pair a device…, Start at login, Quit, each with a leading
// glyph. Its own small window with an Acrylic backdrop (DWMSBT_TRANSIENTWINDOW), not a Win32 menu; it closes when it
// loses the focus.
Window {
    id: win

    readonly property string brand: "Sodium Remote"

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    color: "transparent"
    width: 288
    height: col.implicitHeight + 12
    visible: false
    objectName: "tray-menu"

    // (ax, ay): where the icon is (its centre, else the click), (wx, wy, ww, wh): the work area of its screen, all in
    // logical pixels. The taskbar is on the side the icon lies beyond the work area (any edge); the menu opens away
    // from it, next to the icon and inside the work area.
    function popupAt(ax, ay, wx, wy, ww, wh) {
        const m = 8
        const h = col.implicitHeight + 12   // not `height` yet: it only follows while the window is shown
        const clampX = v => Math.max(wx + m, Math.min(v, wx + ww - width - m))
        const clampY = v => Math.max(wy + m, Math.min(v, wy + wh - h - m))
        if (ay < wy) {                      // taskbar on top
            win.x = clampX(ax - width / 2); win.y = wy + m
        } else if (ax < wx) {               // on the left
            win.x = wx + m; win.y = clampY(ay - h / 2)
        } else if (ax >= wx + ww) {         // on the right
            win.x = wx + ww - width - m; win.y = clampY(ay - h / 2)
        } else {                            // at the bottom (the default), or the icon is inside the work area
            win.x = clampX(ax - width / 2); win.y = wy + wh - h - m
        }
        show()
        raise()
        requestActivate()
    }
    onActiveChanged: if (!active && visible) hide()

    WindowChrome {
        id: chrome
        window: win
        dark: Theme.dark
        backdrop: Theme.reduceTransparency ? "none" : "acrylic"
        resizable: false
    }

    // RemoteXpPresence XP1: 288 wide, padding 6, the window's own fill over the Acrylic backdrop. The board's radius is 14,
    // but DWM rounds this window at its fixed 8 px (DWMWCP_ROUND), so the fill and its hairline follow DWM's corner.
    Rectangle {
        anchors.fill: parent
        radius: 8
        color: chrome.backdropActive ? Theme.menu : Theme.surfaceSolid
        border.width: 1
        border.color: Theme.hairline
    }

    // An item: 30 px, radius 7, padding 0 10, a 16 px leading glyph (or check), 10 px, 13 px text.
    component Item2: Rectangle {
        id: item
        property string label
        /// The leading glyph; empty leaves the column blank (an unchecked check item).
        property string iconName: ""
        signal triggered()
        Layout.fillWidth: true
        implicitHeight: 30
        radius: 7
        color: enabled && mouse.containsMouse ? Theme.hover : "transparent"
        Accessible.role: Accessible.MenuItem
        Accessible.name: label
        Accessible.onPressAction: if (enabled) item.triggered()
        Icon {
            anchors.verticalCenter: parent.verticalCenter
            x: 10
            visible: item.iconName !== ""
            name: item.iconName
            size: 16
            color: item.enabled ? Theme.text : Theme.textMuted
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            x: 36
            width: parent.width - 46
            text: item.label
            font: Theme.font("menu")
            color: item.enabled ? Theme.text : Theme.textMuted
            elide: Text.ElideRight
        }
        MouseArea { id: mouse; anchors.fill: parent; hoverEnabled: true; enabled: item.enabled; onClicked: item.triggered() }
    }
    component Separator: Rectangle {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        Layout.topMargin: 5
        Layout.bottomMargin: 5
        implicitHeight: 1
        color: Theme.divider
    }

    ColumnLayout {
        id: col
        x: 6
        y: 6
        width: parent.width - 12
        spacing: 0

        // the header: the 30 px app tile, "Sodium Remote" 13 / 600 and the state line with its 6 px dot
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            Layout.topMargin: 8
            Layout.bottomMargin: 8
            spacing: 10
            Rectangle {
                implicitWidth: 30
                implicitHeight: 30
                radius: 9
                gradient: Gradient {
                    GradientStop { position: 0; color: "#8E9BFF" }
                    GradientStop { position: 1; color: "#4E5CD8" }
                }
                Icon { anchors.centerIn: parent; name: "sodiumshell-remote-symbolic"; size: 15; color: "#ffffff" }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    Layout.fillWidth: true
                    text: win.brand
                    font: Theme.font("body", { weight: 600 })
                    color: Theme.text
                    elide: Text.ElideRight
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Rectangle {
                        implicitWidth: 6; implicitHeight: 6; radius: 3
                        color: Host.controlled ? Theme.accentInk : Host.state === "on" ? Theme.success : Theme.text3
                    }
                    Text {
                        objectName: "tray-state"
                        Layout.fillWidth: true
                        text: Host.controlled ? qsTr("%1 is connected").arg(Host.controller.name ?? "")
                            : Host.state === "on" ? qsTr("Remote control is on") : qsTr("Remote control is off")
                        textFormat: Text.PlainText
                        font: Theme.font("caption", { weight: 400 })
                        lineHeight: 16
                        lineHeightMode: Text.FixedHeight
                        color: Theme.text2
                        elide: Text.ElideRight
                    }
                }
            }
        }
        // while controlled: who, since when, and the soft red Disconnect at the right
        Rectangle {
            visible: Host.controlled
            Layout.fillWidth: true
            Layout.leftMargin: 4
            Layout.rightMargin: 4
            Layout.topMargin: 2
            Layout.bottomMargin: 6
            implicitHeight: who.implicitHeight + 20
            radius: 10
            color: Theme.fill
            RowLayout {
                id: who
                anchors.fill: parent
                anchors.margins: 10
                spacing: 10
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Text {
                        Layout.fillWidth: true
                        text: Host.controller.name ?? ""
                        textFormat: Text.PlainText
                        font: Theme.font("small", { weight: 600 })
                        lineHeight: 17
                        lineHeightMode: Text.FixedHeight
                        color: Theme.text
                        elide: Text.ElideRight
                    }
                    Text {
                        visible: text !== ""
                        Layout.fillWidth: true
                        text: Host.controlled && (Host.controller.since ?? 0) > 0 ? qsTr("Since %1").arg(Format.timeOfDay(new Date(Host.controller.since * 1000))) : ""
                        font: Theme.font("caption", { weight: 400 })
                        lineHeight: 16
                        lineHeightMode: Text.FixedHeight
                        color: Theme.text2
                    }
                }
                Button {
                    objectName: "tray-disconnect"
                    Layout.alignment: Qt.AlignVCenter
                    variant: "destructive"
                    compact: true
                    text: qsTr("Disconnect")
                    onClicked: { Host.disconnectClient(); win.hide() }
                }
            }
        }
        Item2 { iconName: "sodiumshell-remote-symbolic"; label: qsTr("Open %1").arg(win.brand); onTriggered: { win.hide(); Win.openMain() } }
        Separator { }
        Item2 {
            objectName: "tray-allow"
            iconName: Host.enabled ? "object-select-symbolic" : "system-lock-screen-symbolic"
            label: qsTr("Allow remote control")
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: Host.enabled
            onTriggered: { Host.setEnabled(!Host.enabled); win.hide() }
        }
        // dimmed while hosting is off (XP1 Off): it opens a code only once remote control is on
        Item2 { objectName: "tray-pair"; enabled: Host.state === "on"; iconName: "list-add-symbolic"; label: qsTr("Pair a device…"); onTriggered: { win.hide(); Win.pairDevice() } }
        Item2 {
            objectName: "tray-login"
            iconName: Host.startAtLogin ? "object-select-symbolic" : ""
            label: qsTr("Start at login")
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: Host.startAtLogin
            onTriggered: Host.setStartAtLogin(!Host.startAtLogin)
        }
        Separator { }
        Item2 { iconName: "application-exit-symbolic"; label: qsTr("Quit %1").arg(win.brand); onTriggered: Win.quit() }
    }
}
