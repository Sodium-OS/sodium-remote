// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// The stream window. The engine puts the picture in a subsurface *below* this window's surface, so
// this window draws only what goes over it: the bar, menus, cards and toasts. Everything else is transparent, a hole
// the picture shows through. Until the first picture arrives (and for the cards) a solid backdrop covers it.
//
// The backdrop is a plain opaque rectangle and the bar is solid on purpose: the Windows port draws the stream window
// opaque too and puts the picture on a child window, so nothing here relies on translucency.
Window {
    id: win

    /// The bar's real height: the video starts right below it (and at 0 in full screen).
    readonly property real barHeight: Math.round(bar.height)
    property string pendingHost: ""
    property bool pendingTakeover: false
    /// "Try again" or "Take over" on a failure card: the cleared session goes idle before the new one starts, and the
    /// window stays up for it (hiding it there left the new session running with no window).
    property bool retrying: false
    /// The main window: the stream window opens on its screen, fitted to it.
    property var anchor: null
    readonly property bool fullscreen: visibility === Window.FullScreen
    /// Stats on in the bar (screenshots and tests drive it from the script).
    property alias statsOn: bar.statsOn
    /// Screenshots and tests (--script): the bar's Settings button.
    function pressSettings() { bar.settingsRequested() }
    function openMenu(which) { which === "keyboard" ? bar.openKeyboard() : which === "displays" ? bar.openDisplays() : bar.closeMenus() }
    readonly property string state: Remote.sessionState
    readonly property bool showsPicture: state === "streaming" || state === "reconnecting"
    /// Connecting: the card shows after 600 ms (RemoteXpClient2 XS4), so a quick connection never flashes it.
    readonly property bool connecting: state === "connecting" || state === "connected"
    property bool connectingCardDue: false
    onConnectingChanged: {
        connectingCardDue = false
        if (connecting)
            connectingDelay.restart()
        else
            connectingDelay.stop()
    }
    /// The path, as the bar's chip says it ("LAN · 2 ms"): the connecting card's value for "Pick the fastest path".
    readonly property string routeText: Fmt.routeChip(Remote.route, Remote.rttMs)
    /// In full screen the bar hides until the pointer reaches the top edge, or the keyboard was given back.
    property bool reveal: false
    readonly property bool barShown: !fullscreen || reveal || !Remote.capture || bar.menuOpen
    readonly property real videoY: fullscreen ? 0 : barHeight

    flags: Qt.Window | Qt.FramelessWindowHint
    color: "transparent"
    width: 1100
    height: 760
    minimumWidth: 640
    minimumHeight: 420
    title: Remote.hostName !== "" ? Remote.hostName : qsTr("Remote")
    objectName: "stream-window"

    /// Opens the window and starts the session once its surface exists.
    function begin(hostId, takeover, fullscreenOn) {
        pendingHost = hostId
        pendingTakeover = takeover
        // 1100x760, or less when the screen's available area is smaller (at most 90% of it), centred there.
        visibility = Window.Windowed
        const r = Remote.fittedWindowRect(anchor, 1100, 760)
        minimumWidth = Math.min(640, r.width)
        minimumHeight = Math.min(420, r.height)
        Remote.placeStreamWindow(win, r.x, r.y, r.width, r.height)
        if (fullscreenOn)
            visibility = Window.FullScreen
        show()
        startTimer.restart()
    }
    function pushView() {
        Remote.updateView(0, videoY, width, Math.max(1, height - videoY), devicePixelRatio, fullscreen)
        const rects = []
        if (barShown)
            rects.push(bar.pill ? { x: Math.floor(bar.x), y: 0, w: Math.ceil(bar.width) + 1, h: barHeight }
                                : { x: 0, y: 0, w: width, h: barHeight })
        // A menu, the secure-screen card or a card over the picture: the pointer belongs to the app, not the computer.
        // On Windows an open menu takes only its own rectangle (and shadow), so the picture stays visible around it; a
        // press in the picture then closes the menu (the engine reports it) and goes no further.
        if (Qt.platform.os === "windows" && bar.menuOpen && showsPicture && !Remote.secureScreen && menuRegion) {
            const r = bar.openMenuRect
            rects.push({ x: Math.max(0, r.x), y: Math.max(0, r.y), w: r.width, h: r.height })
        } else if (bar.menuOpen || Remote.secureScreen || !showsPicture)
            rects.push({ x: 0, y: 0, w: width, h: height })
        // Windows: this window's region is these rectangles, so the toasts and the pill need theirs too.
        if (Qt.platform.os === "windows" && (backToast.visible || hint.visible || featureToast.visible || state === "reconnecting"))
            rects.push({ x: 0, y: videoY, w: width, h: 110 })
        Remote.setHudRects(rects)
    }

    onWidthChanged: pushView()
    onHeightChanged: pushView()
    onVisibilityChanged: pushView()
    onFullscreenChanged: { pushView(); if (fullscreen) hint.show() }
    onBarShownChanged: pushView()
    onShowsPictureChanged: pushView()
    // A menu opening: no input reaches the computer while it is open, and held keys go up when it opens; the keyboard
    // is the app's until it closes (Escape or a click outside closes it), then goes back to the computer if it was there.
    property bool captureBeforeMenu: false
    /// Windows: the HUD's region is the bar and the menu only (false: the whole window, the black-backdrop fallback).
    readonly property bool menuRegion: true
    Connections {
        target: bar
        function onMenuOpenChanged() {
            if (bar.menuOpen) {
                win.captureBeforeMenu = Remote.capture
                Remote.setCapture(false)
                Remote.setMenuBlock(true)
            } else {
                Remote.setMenuBlock(false)
                if (win.captureBeforeMenu && win.showsPicture)
                    Remote.setCapture(true)
                win.captureBeforeMenu = false
            }
            win.pushView()
        }
        function onOpenMenuRectChanged() { if (bar.menuOpen) win.pushView() }
    }
    Connections {
        target: Remote
        function onMenuCloseRequested() { bar.closeMenus() }
    }
    onBarHeightChanged: pushView()
    onClosing: Remote.clearSession()

    Timer {
        id: connectingDelay
        interval: 600
        onTriggered: win.connectingCardDue = true
    }
    Timer {
        id: startTimer
        interval: 150
        onTriggered: {
            if (!Remote.connectTo(win.pendingHost, win, win.pendingTakeover, win.fullscreen, win.videoY) && Remote.sessionState === "idle")
                win.hide()
        }
    }
    Timer {
        // A fresh start right after a failure: the old session needs a moment to finish.
        id: retryTimer
        interval: 400
        onTriggered: {
            win.retrying = false
            if (!Remote.connectTo(win.pendingHost, win, win.pendingTakeover, win.fullscreen, win.videoY) && Remote.sessionState === "idle")
                win.hide()
        }
    }

    Connections {
        target: Remote
        function onSessionChanged() {
            if (Remote.sessionState === "idle" && win.visible && !win.retrying)
                win.hide()
            // The reconnecting pill takes the toast's place.
            if (Remote.sessionState === "reconnecting")
                backToast.visible = false
            win.pushView()
        }
        function onSecureChanged() {
            win.pushView()
            if (!Remote.secureScreen && win.showsPicture)
                backToast.show()
        }
        function onUnsupported(what, older) {
            if (what === "pads")
                featureToast.show(older ? qsTr("Game controllers need a newer Sodium Remote on %1. Update it there to use them.").arg(Remote.hostName)
                                        : qsTr("%1 can’t take game controllers.").arg(Remote.hostName))
            else if (what === "game_mode")
                featureToast.show(older ? qsTr("Game mode needs a newer Sodium Remote on %1. Update it there to use it.").arg(Remote.hostName)
                                        : qsTr("%1 doesn’t have game mode.").arg(Remote.hostName))
        }
        function onLeaveChord() {
            // Leave full screen with the bar shown; a click in the video takes the keyboard back.
            if (win.fullscreen)
                win.visibility = Window.Windowed
        }
    }

    Item {
        anchors.fill: parent

        // Solid until there is a picture to show through (the boards' #07080C behind the cards).
        Rectangle {
            anchors.fill: parent
            color: "#07080C"
            visible: !win.showsPicture
        }

        // Cards: connecting, failed, ended.
        Item {
            anchors.fill: parent
            anchors.topMargin: win.videoY
            visible: !win.showsPicture

            ConnectingCard {
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - 48)
                visible: win.connecting && win.connectingCardDue
                hostName: Remote.hostName
                phase: win.state === "connected" ? 1 : 0
                // What the controller knows: the path once connected. The other values, the network line and the
                // path candidates wait for engine events.
                values: ["", win.state === "connected" ? win.routeText : "", "", ""]
                onCancelled: Remote.disconnectSession()
            }
            FailureCard {
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - 48)
                visible: win.state === "failed" || win.state === "ended"
                failure: Remote.failure
                hostName: Remote.hostName
                hostOs: Remote.hostOs
                onRetry: { win.retrying = true; Remote.clearSession(); win.pendingTakeover = false; retryTimer.restart() }
                onTakeover: { win.retrying = true; Remote.clearSession(); win.pendingTakeover = true; retryTimer.restart() }
                onPairNow: { win.hide(); Remote.clearSession(); win.pairRequested(win.pendingHost) }
                onDismissed: win.hide()
                onServerSettingsRequested: { win.hide(); Remote.clearSession(); win.serverSettingsRequested() }
            }
        }

        // The "reconnecting" pill over the picture (RemoteXpClient2 XS7): 36 px, a spinner, 13 / 500.
        StatusToast {
            objectName: "reconnecting-pill"
            visible: win.state === "reconnecting"
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.videoY + 14
            pill: true
            busy: true
            text: Remote.route === "lost" ? qsTr("Connection lost · retrying") : qsTr("Reconnecting…")
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
        }

        // The secure screen (a lock, sign-in or UAC screen on the computer): nothing to show or drive.
        // RemoteXpHud XH6, XH9: a 380 px stream card with the amber lock tile, and "Waiting for the desktop…" with a
        // spinner under the sentence. (The picture is a native surface: no blur behind the card, a dimming scrim.)
        Rectangle {
            objectName: "secure-screen"
            anchors.fill: parent
            anchors.topMargin: win.videoY
            visible: Remote.secureScreen && win.showsPicture
            color: Qt.rgba(0, 0, 0, 0.72)
            StreamCard {
                anchors.centerIn: parent
                implicitWidth: 380
                width: Math.min(implicitWidth, parent.width - 48)
                tone: "warning"
                iconName: "system-lock-screen-symbolic"
                title: qsTr("%1 is showing a secure screen").arg(Remote.hostName)
                text: Remote.hostOs === "mac"
                    ? qsTr("Its lock screen can’t be shown or controlled from here. The session resumes when the desktop is back.")
                    : qsTr("Its lock, sign-in or UAC screen can’t be shown or controlled from here. The session resumes when the desktop is back.")
                RowLayout {
                    // Under the sentence: right of the tile (40) and the gap (14), 12 px below.
                    Layout.leftMargin: 54
                    Layout.topMargin: 12
                    spacing: 8
                    Spinner { size: 14; running: parent.visible }
                    Text {
                        text: qsTr("Waiting for the desktop…")
                        font: Theme.font("caption", { weight: 400 })
                        color: Theme.text2
                    }
                }
                actions: [
                    Button { compact: true; text: qsTr("Disconnect"); onClicked: Remote.disconnectSession() }
                ]
            }
        }

        // Toasts: "Back on the desktop", and the full-screen hint.
        // RemoteXpHud XH7: the 40 px toast with a green check and a dismiss button.
        StatusToast {
            id: backToast
            objectName: "back-toast"
            onVisibleChanged: win.pushView()
            function show() { visible = true; backTimer.restart() }
            visible: false
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.videoY + 14
            iconName: "object-select-symbolic"
            iconColor: Theme.success
            text: qsTr("Back on %1’s desktop").arg(Remote.hostName)
            dismissable: true
            onDismissed: visible = false
            Timer { id: backTimer; interval: 3000; onTriggered: backToast.visible = false }
        }
        // The computer can't do something in use here (an older Sodium Remote there, or no way to make pads).
        StatusToast {
            id: featureToast
            objectName: "feature-toast"
            onVisibleChanged: win.pushView()
            function show(t) { backToast.visible = false; text = t; visible = true; featureTimer.restart() }
            visible: false
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.videoY + 14
            iconName: "dialog-warning-symbolic"
            iconColor: Theme.warning
            dismissable: true
            onDismissed: visible = false
            Timer { id: featureTimer; interval: 8000; onTriggered: featureToast.visible = false }
        }
        StatusToast {
            id: hint
            onVisibleChanged: win.pushView()
            objectName: "fullscreen-hint"
            function show() { visible = true; hintTimer.restart() }
            visible: false
            anchors.horizontalCenter: parent.horizontalCenter
            y: win.videoY + 64
            iconName: "input-keyboard-symbolic"
            text: qsTr("Press %1 to leave the stream.").arg(Fmt.leaveChord)
            Timer { id: hintTimer; interval: 4000; onTriggered: hint.visible = false }
        }

        // The bar, or in full screen the pill centred at the top (its own width).
        StreamBar {
            id: bar
            width: pill ? implicitWidth : parent.width
            x: pill ? Math.round((parent.width - width) / 2) : 0
            onXChanged: if (pill) win.pushView()
            onWidthChanged: if (pill) win.pushView()
            y: win.barShown ? 0 : -height
            window: win
            fullscreen: win.fullscreen
            visible: y > -height
            Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            onFullscreenToggled: win.visibility = win.fullscreen ? Window.Windowed : Window.FullScreen
            onDisconnectRequested: Remote.disconnectSession()
            onSettingsRequested: {
                // First what the leave chord does: give the keyboard back (the engine sends key-ups for what is held)
                // and leave full screen, then open Settings.
                Remote.setCapture(false)
                if (win.fullscreen)
                    win.visibility = Window.Windowed
                win.settingsRequested()
            }
            HoverHandler {
                id: barHover
                onHoveredChanged: if (hovered) hideTimer.stop(); else hideTimer.restart()
            }
        }
        // The top edge in full screen: pointing at it reveals the bar.
        Item {
            visible: win.fullscreen
            width: parent.width
            height: 4
            HoverHandler { onHoveredChanged: if (hovered) { win.reveal = true; hideTimer.stop() } }
        }
        Timer { id: hideTimer; interval: 900; onTriggered: win.reveal = false }

        ResizeEdges {
            anchors.fill: parent
            z: 1000
            visible: win.visibility === Window.Windowed
        }
    }

    signal pairRequested(string hostId)
    /// The bar's Settings button: the computers window opens its settings.
    signal settingsRequested()
    /// "Server settings…" on the Couldn't reach it card.
    signal serverSettingsRequested()
}
