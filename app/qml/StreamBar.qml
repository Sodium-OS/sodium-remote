// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import SodiumUI

// The stream window's title bar: the computer's name and system, the path chip (amber for
// "Secure screen"; with Stats on it shows the numbers), the display picker (only for a computer showing real displays,
// when it has more than one), keyboard, Stats, Settings, full screen and Disconnect. Solid: the video never sits under
// translucency (the Windows stream window is opaque too, Windows glass).
//
// Windows (RemoteXpHud XH2, RemoteXpClient2 XS4): Windows 11's 40 px bar: the 20 px app tile, the name and system, the
// path chip, the display picker, Stats, Settings, Full screen, then the three 46 x 40 caption buttons flush right. No
// keyboard button and no Disconnect: closing the window disconnects, and the keyboard map is in the full-screen menu.
//
// Full screen (RemoteXpHud XH4, XH5), every system: the bar becomes a pill centred at the top (46 px, radius 23, under a
// 44 x 5 grabber): the app tile, name and system, the path chip | Stats, keyboard, the display picker, Settings |
// "Exit full screen" and a red-text "Disconnect". The window gives it its own width (implicitWidth) and centres it.
Rectangle {
    id: bar

    property var window
    property bool fullscreen: false
    /// Stats on: the chip shows round trip, frames per second and the path.
    property bool statsOn: false
    /// The popups this bar opens: the window keeps the pointer from the host while one is open.
    readonly property bool menuOpen: kbMenu.opened || kbMenuMac.opened || displayMenu.opened
    /// The menu that is open, and its rectangle with room for its shadow, in the stream window (Windows: with the
    /// bar, the HUD's region while the menu is open, so the picture stays visible around it).
    readonly property var openMenu: kbMenu.opened ? kbMenu : kbMenuMac.opened ? kbMenuMac : displayMenu.opened ? displayMenu : null
    readonly property rect openMenuRect: {
        const m = openMenu
        if (!m)
            return Qt.rect(0, 0, 0, 0)
        const p = (m.parent ?? bar).mapToItem(null, m.x, m.y)
        const pad = 32
        return Qt.rect(p.x - pad, p.y - pad, m.width + 2 * pad, m.height + 2 * pad)
    }
    /// A wide window has room for the system's name and the picker's label; a narrow one drops them first. (The
    /// window's width, not the bar's: the pill's width follows its content.)
    readonly property bool roomy: (window ? window.width : width) >= 860
    readonly property string quality: Remote.secureScreen ? "fair" : Fmt.routeQuality(Remote.route, Remote.rttMs)
    /// Windows 11's chrome: the app tile, the caption buttons, no keyboard button or Disconnect in the bar.
    readonly property bool winChrome: Qt.platform.os === "windows"
    /// Full screen: the floating pill instead of the bar.
    readonly property bool pill: fullscreen
    /// The pill's distance from the top of the screen (the grabber sits above it).
    readonly property int pillTop: 14
    /// The board's look for the chip and the tools (Windows bar and the pill); Linux and macOS keep their bar.
    readonly property bool boardLook: winChrome || pill

    readonly property bool manyDisplays: Remote.physicalDisplays && Remote.displays.count > 1
    readonly property var currentDisplay: {
        for (let i = 0; i < Remote.displays.count; i++) {
            const d = Remote.displays.at(i)
            if (d.current) return d
        }
        return Remote.displays.at(0)
    }

    /// Screenshots and tests (--script): open a menu. (The Windows bar has no keyboard button: its menu opens under
    /// the bar's left edge there.)
    function openDisplays() {
        const b = bar.boardLook ? displayButton : displayButtonPlain
        displayMenu.popup(b, 0, b.height + 4)
    }
    function openKeyboard() {
        const b = bar.pill ? kbPill : !bar.winChrome ? kbButton : bar
        const m = Remote.hostOs === "sodiumos" ? kbMenu : kbMenuMac
        m.popup(b, b === bar ? 12 : 0, b.height + 4)
    }
    function closeMenus() { displayMenu.close(); kbMenu.close(); kbMenuMac.close() }

    signal fullscreenToggled()
    signal disconnectRequested()
    signal settingsRequested()

    implicitWidth: pill ? row.implicitWidth + 14 : 640
    implicitHeight: pill ? pillTop + 46 : winChrome ? 40 : 44
    color: pill ? "transparent" : winChrome ? Theme.over(Theme.surfaceSolid, Theme.windowTitleActive) : Theme.surfaceSolid
    objectName: "stream-bar"

    Rectangle {
        visible: !bar.pill
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom; height: 1; color: Theme.divider
    }

    // Dragging the bar moves the window; a double click toggles full screen. The bar's own controls sit above these
    // handlers and keep their clicks (as TitleBar's).
    DragHandler {
        target: null
        grabPermissions: PointerHandler.CanTakeOverFromItems | PointerHandler.CanTakeOverFromHandlersOfDifferentType
        onActiveChanged: if (active && bar.window && !bar.fullscreen) bar.window.startSystemMove()
    }
    TapHandler { onDoubleTapped: bar.fullscreenToggled() }

    // The numbers come from the engine once a second while they are shown.
    Timer {
        interval: 1000
        repeat: true
        running: bar.statsOn && bar.visible
        triggeredOnStart: true
        onTriggered: Remote.pollStats()
    }

    // Full screen: the grabber over the pill.
    Rectangle {
        visible: bar.pill
        anchors.horizontalCenter: parent.horizontalCenter
        y: 5
        width: 44; height: 5; radius: 2.5
        color: Qt.rgba(1, 1, 1, 0.45)
    }
    // Full screen: the pill's glass.
    Rectangle {
        id: frame
        visible: bar.pill
        x: 0
        y: bar.pillTop
        width: parent.width
        height: 46
        radius: 23
        color: Qt.rgba(26 / 255, 28 / 255, 38 / 255, 0.92)
        border.width: 1
        border.color: Theme.glassBorder
    }

    // The 20 px (bar) or 22 px (pill) tile: the app's own icon on Windows, the remote glyph on the accent gradient elsewhere.
    component AppTile: Item {
        id: tile
        property real size: 20
        implicitWidth: size
        implicitHeight: size
        Image {
            visible: Qt.platform.os === "windows"
            anchors.fill: parent
            source: Qt.platform.os === "windows" ? "../windows/icon.svg" : ""
            sourceSize: Qt.size(tile.size, tile.size)
        }
        Rectangle {
            visible: Qt.platform.os !== "windows"
            anchors.fill: parent
            radius: 6
            gradient: Gradient {
                GradientStop { position: 0; color: "#8E9BFF" }
                GradientStop { position: 1; color: "#4E5CD8" }
            }
            Icon { anchors.centerIn: parent; name: "sodiumshell-remote-symbolic"; size: tile.size * 0.6; color: "#FFFFFF" }
        }
    }

    // A labelled tool of the board (RemoteXpHud XH4, XH5): 32 px in the pill (radius 10), 28 px in the Windows bar
    // (radius 8); padding 0 10 0 9, 7 px between a 16 px glyph, the 12.5 / 500 label and a chevron; white 16 % while
    // its menu is open.
    component HudButton: T.Button {
        id: hb
        property bool chevron: false
        property bool open: false
        property color ink: Theme.text
        property color glyphInk: bar.boardLook ? Theme.text : Theme.control
        implicitHeight: bar.pill ? 32 : 28
        implicitWidth: Math.max(text === "" && !chevron ? (bar.pill ? 34 : 30) : 0, implicitContentWidth + leftPadding + rightPadding)
        leftPadding: text === "" && !chevron ? 0 : 9
        rightPadding: text === "" && !chevron ? 0 : 10
        hoverEnabled: true
        focusPolicy: Qt.TabFocus
        Accessible.name: I18n.stripBreakMarks(text)
        background: Rectangle {
            radius: bar.pill ? 10 : 8
            color: hb.down ? Theme.pressed : hb.open ? Theme.selected : hb.hovered ? Theme.hover : "transparent"
            Behavior on color { ColorAnimation { duration: hb.down ? 0 : Theme.fadeMs } }
            FocusRing {
                shown: hb.visualFocus || (Theme.focusRingAlways && hb.activeFocus)
                controlRadius: parent.radius
                gap: -lineWidth
            }
        }
        contentItem: Item {
            implicitWidth: hbRow.implicitWidth
            implicitHeight: hbRow.implicitHeight
            RowLayout {
                id: hbRow
                anchors.centerIn: parent
                spacing: bar.pill ? 7 : 6
                Icon {
                    visible: hb.icon.name !== ""
                    name: hb.icon.name
                    size: 16
                    color: hb.hovered || hb.open ? hb.ink : hb.glyphInk
                }
                Text {
                    visible: hb.text !== ""
                    text: hb.text
                    font: Theme.font("body", { size: 12.5, weight: 500 })
                    color: hb.ink
                }
                Icon { visible: hb.chevron; name: "pan-down-symbolic"; size: 12; color: Theme.text3 }
            }
        }
    }

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.topMargin: bar.pill ? bar.pillTop : 0
        anchors.leftMargin: bar.pill ? 7 : bar.winChrome ? 12 : 14
        anchors.rightMargin: bar.pill ? 7 : bar.winChrome ? 0 : 8
        spacing: bar.pill ? 2 : 8

        AppTile {
            visible: bar.winChrome || bar.pill
            size: bar.pill ? 22 : 20
            // The pill: padding 0 6 0 4 round the tile, name and system, 8 apart. The bar: tile, a 2 px spacer, the name.
            Layout.leftMargin: bar.pill ? 4 : 0
        }
        Text {
            text: Remote.hostName
            textFormat: Text.PlainText
            font: Theme.font("windowTitle")
            color: Theme.text
            elide: Text.ElideRight // a computer's own name is user content
            Layout.maximumWidth: 220
            Layout.leftMargin: bar.pill ? 6 : bar.winChrome ? 12 : 0
        }
        Text {
            objectName: "host-os"
            visible: bar.roomy && text !== ""
            text: Fmt.osName(Remote.hostOs)
            font: Theme.font("caption", bar.boardLook ? { weight: 400 } : {})
            color: Theme.text3
            Layout.leftMargin: bar.pill ? 6 : 0
        }

        // A Mac that hasn't allowed Accessibility: the picture comes, the keyboard and mouse don't.
        Rectangle {
            objectName: "view-only-chip"
            visible: Remote.viewOnly
            implicitWidth: viewOnlyText.implicitWidth + 18
            implicitHeight: bar.pill ? 28 : 24
            radius: implicitHeight / 2
            color: Qt.rgba(Theme.warning.r, Theme.warning.g, Theme.warning.b, 0.18)
            Layout.leftMargin: bar.pill ? 6 : bar.winChrome ? 10 : 0
            Text {
                id: viewOnlyText
                anchors.centerIn: parent
                text: qsTr("View only")
                font: Theme.font("caption", { weight: 600 })
                color: Theme.warning
            }
        }

        // The path chip, the numbers (Stats), or the secure-screen chip. Board: 24 px (pill 28), padding 0 10 0 8,
        // a 6 px dot, 8 px apart (6 in the pill), 12 px text in the text colour.
        Rectangle {
            id: routeChip
            objectName: "route-chip"
            readonly property string tone: Remote.secureScreen ? "amber" : Fmt.routeTone(Remote.route)
            readonly property bool numbers: bar.statsOn && !Remote.secureScreen && Remote.stats.fps !== undefined
            readonly property color ink: tone === "amber" ? Theme.warning : tone === "red" ? Theme.dangerText
                                       : bar.boardLook ? Theme.text : Theme.text2
            visible: chipText.text !== "" || numbers
            implicitWidth: chipRow.implicitWidth + (bar.boardLook ? 18 : 18)
            implicitHeight: bar.pill ? 28 : 24
            radius: implicitHeight / 2
            color: tone === "amber" ? Qt.rgba(Theme.warning.r, Theme.warning.g, Theme.warning.b, 0.18)
                 : tone === "red" ? Theme.dangerSoft : Theme.fill
            Layout.leftMargin: bar.pill ? 6 : bar.winChrome && !Remote.viewOnly ? 10 : 0
            HoverHandler { id: chipHover }
            Tooltip {
                objectName: "quality-tooltip"
                text: Fmt.qualityText(Remote.route, Remote.rttMs)
                visible: !Remote.secureScreen && chipHover.hovered
            }
            Accessible.name: Remote.secureScreen ? "" : Fmt.qualityText(Remote.route, Remote.rttMs)
            RowLayout {
                id: chipRow
                anchors.verticalCenter: parent.verticalCenter
                x: bar.boardLook ? 8 : 9
                spacing: bar.pill ? 6 : bar.boardLook ? 8 : 7
                Rectangle {
                    // Path quality: green is good, amber fair or poor, grey unknown.
                    visible: !Remote.secureScreen
                    Layout.preferredWidth: 6; Layout.preferredHeight: 6; radius: 3
                    color: Remote.route === "lost" ? Theme.danger : bar.quality === "good" ? Theme.success : bar.quality === "none" ? Theme.text3 : Theme.warning
                }
                Icon { visible: Remote.secureScreen; name: "system-lock-screen-symbolic"; size: 13; color: Theme.warning }
                Text {
                    visible: routeChip.numbers
                    text: qsTr("%1 ms").arg(Format.number(Math.round((Remote.stats.rtt_ms ?? 0) > 0 ? Remote.stats.rtt_ms : Remote.rttMs)))
                    font: Theme.font("caption", { weight: 600, numeric: true })
                    color: Theme.text
                }
                Rectangle { visible: routeChip.numbers; Layout.preferredWidth: 1; Layout.preferredHeight: 12; color: bar.boardLook ? Theme.hover : Theme.divider }
                Text {
                    visible: routeChip.numbers
                    text: qsTr("%1 fps").arg(Format.number(Remote.stats.presented ?? 0))
                    font: Theme.font("caption", { numeric: true, weight: bar.boardLook ? 400 : 500 })
                    color: bar.boardLook ? Theme.text : Theme.text2
                }
                Rectangle { visible: routeChip.numbers; Layout.preferredWidth: 1; Layout.preferredHeight: 12; color: bar.boardLook ? Theme.hover : Theme.divider }
                Text {
                    id: chipText
                    text: Remote.secureScreen ? qsTr("Secure screen")
                        : routeChip.numbers ? Fmt.routeName(Remote.route) : Fmt.routeChip(Remote.route, Remote.rttMs)
                    font: Theme.font("caption", { weight: Remote.secureScreen ? 600 : bar.boardLook && !bar.pill ? 400 : 500 })
                    color: routeChip.ink
                }
            }
        }

        // The pill: a 1 x 20 divider, 4 px each side.
        Rectangle {
            visible: bar.pill
            Layout.preferredWidth: 1; Layout.preferredHeight: 20
            Layout.leftMargin: 4; Layout.rightMargin: 4
            color: Theme.hover
        }

        Item { visible: !bar.pill; Layout.fillWidth: true }

        // Stats first in the pill (the board's order), last of the tools in the bar.
        IconButton {
            id: statsPill
            objectName: "stats-button"
            visible: bar.pill
            implicitWidth: 34
            implicitHeight: 32
            icon.name: "utilities-system-monitor-symbolic"
            iconColor: bar.boardLook ? Theme.text : Theme.control
            checked: bar.statsOn
            tooltip: qsTr("Stats")
            onClicked: bar.statsOn = !bar.statsOn
        }
        // The keyboard map in the pill: the glyph and a chevron.
        HudButton {
            id: kbPill
            objectName: "keyboard-button"
            visible: bar.pill
            icon.name: "input-keyboard-symbolic"
            chevron: true
            open: kbMenu.opened || kbMenuMac.opened
            Accessible.name: qsTr("Keyboard. Press %1 to give the keyboard back to this computer.").arg(Fmt.leaveChord)
            Tooltip {
                text: qsTr("Keyboard. Press %1 to give the keyboard back to this computer.").arg(Fmt.leaveChord)
                visible: kbPill.hovered && !kbPill.open
            }
            onClicked: bar.openKeyboard()
        }

        // The display picker: a computer with real displays and more than one of them. The board's 28 px tool in the
        // Windows bar (32 px with a chevron in the pill); Linux and macOS's bar keep the compact button.
        HudButton {
            id: displayButton
            objectName: "display-picker"
            visible: bar.boardLook && bar.manyDisplays
            icon.name: "video-display-symbolic"
            chevron: bar.pill
            open: displayMenu.opened
            text: bar.roomy && bar.currentDisplay ? Fmt.displayName(bar.currentDisplay) : ""
            rightPadding: text === "" && !chevron ? 0 : bar.pill ? 10 : 8
            Accessible.name: qsTr("Displays")
            onClicked: bar.openDisplays()
        }
        Button {
            id: displayButtonPlain
            objectName: "display-picker"
            visible: !bar.boardLook && bar.manyDisplays
            compact: true
            icon.name: "video-display-symbolic"
            text: bar.roomy && bar.currentDisplay ? Fmt.displayName(bar.currentDisplay) : ""
            Accessible.name: qsTr("Displays")
            onClicked: bar.openDisplays()
        }
        // Linux and macOS's bar: the keyboard button (Windows' bar has none: the keyboard map is in full screen).
        IconButton {
            id: kbButton
            objectName: "keyboard-button"
            visible: !bar.pill && !bar.winChrome
            icon.name: "input-keyboard-symbolic"
            tooltip: qsTr("Keyboard. Press %1 to give the keyboard back to this computer.").arg(Fmt.leaveChord)
            onClicked: bar.openKeyboard()
        }

        // The bar's tools, 2 px apart on the board (8 on Linux and macOS, as before).
        RowLayout {
            spacing: bar.boardLook ? 2 : 8
            IconButton {
                objectName: "stats-button"
                visible: !bar.pill
                icon.name: "utilities-system-monitor-symbolic"
                iconColor: bar.boardLook ? Theme.text : Theme.control
                checked: bar.statsOn
                tooltip: qsTr("Stats")
                onClicked: bar.statsOn = !bar.statsOn
            }
            IconButton {
                objectName: "stream-settings-button"
                implicitWidth: bar.pill ? 34 : 30
                implicitHeight: bar.pill ? 32 : 28
                icon.name: "preferences-system-symbolic"
                iconColor: bar.boardLook ? Theme.text : Theme.control
                tooltip: qsTr("Settings")
                onClicked: bar.settingsRequested()
            }
            IconButton {
                objectName: "fullscreen-button"
                visible: !bar.pill
                icon.name: "view-fullscreen-symbolic"
                iconColor: bar.boardLook ? Theme.text : Theme.control
                tooltip: qsTr("Full screen")
                onClicked: bar.fullscreenToggled()
            }
        }

        // The pill: | Exit full screen, Disconnect.
        Rectangle {
            visible: bar.pill
            Layout.preferredWidth: 1; Layout.preferredHeight: 20
            Layout.leftMargin: 4; Layout.rightMargin: 4
            color: Theme.hover
        }
        HudButton {
            objectName: "fullscreen-button"
            visible: bar.pill
            icon.name: "view-restore-symbolic"
            text: qsTr("Exit full screen")
            onClicked: bar.fullscreenToggled()
        }
        HudButton {
            objectName: "disconnect-button"
            visible: bar.pill
            icon.name: "window-close-symbolic"
            text: qsTr("Disconnect")
            ink: Theme.dangerText
            glyphInk: Theme.dangerText
            onClicked: bar.disconnectRequested()
        }

        // Linux and macOS: Disconnect in the bar (their frameless window has no close button).
        Button {
            objectName: "disconnect-button"
            visible: !bar.pill && !bar.winChrome
            compact: true
            variant: "destructive"
            text: qsTr("Disconnect")
            onClicked: bar.disconnectRequested()
        }

        // Windows: the caption buttons, 46 x 40, flush right. Close closes the window, which disconnects
        // (StreamWindow's onClosing).
        WindowControls {
            visible: bar.winChrome && !bar.pill
            windowsStyle: true
            window: bar.window
            Layout.fillHeight: true
        }
    }

    // The host's displays, as the host names them ("Display 1" when it sends no name); the current one is marked.
    Menu {
        id: displayMenu
        MenuSection { text: qsTr("Displays") }
        Repeater {
            model: Remote.displays
            MenuItem {
                required property var model
                text: model.primary ? qsTr("%1 · Main").arg(Fmt.displayName(model)) : Fmt.displayName(model)
                shortcut: Fmt.displaySize(model)
                radio: true
                checked: model.current
                onTriggered: Remote.selectDisplay(model.displayId)
            }
        }
    }
    // The keyboard menu. Ctrl+Alt+Del is offered for SodiumOS computers only (as the Mac app does), so every other host gets
    // its own menu without the item (a hidden item would leave a gap).
    Menu {
        id: kbMenu
        // Game mode, kept for this computer: the host sends fresh frames only, with no sharpening of a still picture.
        MenuItem { objectName: "game-mode"; text: qsTr("Game mode"); checkable: true; checked: Remote.gameMode; onTriggered: { Remote.gameMode = checked; checked = Qt.binding(() => Remote.gameMode) } }
        MenuSeparator { }
        MenuSection { text: qsTr("Key mapping") }
        MenuItem { text: qsTr("Automatic"); radio: true; checked: Remote.keyMapping === "auto"; onTriggered: Remote.keyMapping = "auto" }
        MenuItem { text: qsTr("Pass through"); radio: true; checked: Remote.keyMapping === "pass"; onTriggered: Remote.keyMapping = "pass" }
        // Only SodiumOS computers: an injected Ctrl+Alt+Del does not raise Windows security screen (that needs SendSAS from
        // a service, for the installer milestone), a Mac has no such chord, and generic Linux has no handler for it.
        MenuSeparator { visible: Remote.hostOs === "sodiumos" }
        MenuItem { objectName: "send-cad"; visible: Remote.hostOs === "sodiumos"; text: qsTr("Send Ctrl+Alt+Del"); onTriggered: Remote.sendCtrlAltDel() }
        MenuSeparator { }
        // Game mouse: locked to the picture with relative motion, for games that the host's own hiding of the cursor
        // doesn't switch on by itself.
        MenuItem { objectName: "game-mouse"; text: qsTr("Game mouse"); checkable: true; checked: Remote.gameMouse; shortcut: Fmt.gameMouseChord; onTriggered: { Remote.gameMouse = checked; checked = Qt.binding(() => Remote.gameMouse) } }
        MenuSeparator { }
        MenuSection { text: qsTr("Give the keyboard back with %1").arg(Fmt.leaveChord) }
    }
    Menu {
        id: kbMenuMac
        // Game mode, kept for this computer: the host sends fresh frames only, with no sharpening of a still picture.
        MenuItem { objectName: "game-mode"; text: qsTr("Game mode"); checkable: true; checked: Remote.gameMode; onTriggered: { Remote.gameMode = checked; checked = Qt.binding(() => Remote.gameMode) } }
        MenuSeparator { }
        MenuSection { text: qsTr("Key mapping") }
        MenuItem { text: qsTr("Automatic"); radio: true; checked: Remote.keyMapping === "auto"; onTriggered: Remote.keyMapping = "auto" }
        MenuItem { text: qsTr("Pass through"); radio: true; checked: Remote.keyMapping === "pass"; onTriggered: Remote.keyMapping = "pass" }
        MenuSeparator { }
        // Game mouse: locked to the picture with relative motion, for games that the host's own hiding of the cursor
        // doesn't switch on by itself.
        MenuItem { objectName: "game-mouse"; text: qsTr("Game mouse"); checkable: true; checked: Remote.gameMouse; shortcut: Fmt.gameMouseChord; onTriggered: { Remote.gameMouse = checked; checked = Qt.binding(() => Remote.gameMouse) } }
        MenuSeparator { }
        MenuSection { text: qsTr("Give the keyboard back with %1").arg(Fmt.leaveChord) }
    }
}
