// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// Why a connection failed or ended. Only reasons the host reports get a card of their own (a version mismatch, taken
// over, in use...); "couldn't reach it" stays generic and carries the firewall hint.
//
// The stream card of RemoteXpClient2 XS6, XS7, XS10: a 392 px card, a 40 px tile tinted by the reason (amber for the
// ones to fix on that computer, neutral for the rest), the title and the sentence beside it, then Close and the
// action, compact, at the bottom right.
StreamCard {
    id: card

    property var failure: ({})
    property string hostName: ""
    /// The computer's system ("linux", "mac", "windows" or ""), for naming the place to act in copy about it.
    property string hostOs: ""
    readonly property string kind: failure.kind ?? "failed"
    readonly property bool pairAgain: kind === "not_paired" || kind === "revoked"
    /// When this failure arrived: "taken over" says when the other device connected (the card appears as it does).
    property date arrived: new Date()
    onFailureChanged: arrived = new Date()

    signal retry()
    signal takeover()
    signal pairNow()
    signal dismissed()
    /// "Server settings…": the generic card, with no server added.
    signal serverSettingsRequested()
    /// Nothing answered and no server is configured: a computer on another network can't be reached without one.
    readonly property bool suggestServer: info.act === "retry" && info.generic === true && !Remote.serverConfigured

    // tone: warning (fix it on that computer), neutral (information); icon: the tile's glyph.
    readonly property var info: {
        const h = hostName
        switch (kind) {
        case "busy":
            return { icon: "dialog-information-symbolic", tone: "neutral", title: qsTr("%1 is in use").arg(h),
                     body: qsTr("%1 is connected to it. Take over to disconnect them.").arg(failure.by ?? ""), action: qsTr("Take over"), act: "takeover" }
        case "taken_over":
            return { icon: "computer-laptop-symbolic", tone: "neutral", title: qsTr("Taken over by %1").arg(failure.by ?? ""),
                     //: %1 is the other device, %2 the time it connected ("10:31")
                     body: qsTr("%1 connected at %2, so this computer was disconnected. Only one device streams at a time.")
                               .arg(failure.by ?? "").arg(Format.timeOfDay(arrived)),
                     action: qsTr("Take it back"), act: "takeover" }
        case "offline":
            return { icon: "stream-offline-symbolic", tone: "neutral", title: qsTr("%1 isn’t online").arg(h),
                     body: qsTr("It may be turned off or without internet."), action: qsTr("Try again"), act: "retry" }
        case "not_paired": case "revoked":
            return { icon: "dialog-warning-symbolic", tone: "warning", title: qsTr("%1 doesn’t trust this computer").arg(h),
                     body: qsTr("It was removed there. Pair again to connect."), action: qsTr("Pair again"), act: "pair" }
        case "version_mismatch":
            // The engine says which side is older ("update": "host" or "client").
            if (failure.update === "client")
                return { icon: "dialog-information-symbolic", tone: "neutral", title: qsTr("Sodium Remote needs an update"),
                         body: qsTr("%1 runs a newer version that this one can’t talk to. Update Sodium Remote on this computer, then try again.").arg(h), action: qsTr("Try again"), act: "retry" }
            return { icon: "dialog-information-symbolic", tone: "neutral", title: qsTr("%1 needs an update").arg(h),
                     body: qsTr("It runs an older version of %1 that can’t talk to this one. Update it, then try again.").arg(Fmt.otherHostAppName),
                     action: qsTr("Try again"), act: "retry" }
        case "control_off":
            // Named as it is labelled where the person must act (This computer › Allow remote control of this computer).
            return { icon: "dialog-warning-symbolic", tone: "warning", title: qsTr("%1 doesn’t allow remote control").arg(h),
                     body: hostOs === "sodiumos" ? qsTr("Open Settings › Remote on that computer and allow control, then try again.")
                         : hostOs === "mac" ? qsTr("Open %1 on that computer and allow control, then try again.").arg(Fmt.otherHostAppName)
                         : qsTr("On that computer, turn on Allow remote control of this computer, then try again."),
                     action: qsTr("Try again"), act: "retry" }
        case "permission_missing": {
            // A Mac without a permission: the action is on the Mac, and the card says
            // which permission is missing (Screen Recording, Accessibility or both).
            const sr = failure.screen_recording ?? true
            const ax = failure.accessibility ?? false
            if (sr && ax)
                return { icon: "dialog-warning-symbolic", tone: "warning", title: qsTr("%1 can’t share or be controlled yet").arg(h),
                         body: qsTr("On that Mac, open System Settings › Privacy & Security, allow %1 under Screen Recording and under Accessibility, then reopen it.").arg(Fmt.otherHostAppName),
                         action: qsTr("Try again"), act: "retry" }
            if (ax)
                return { icon: "dialog-warning-symbolic", tone: "warning", title: qsTr("%1 can’t be controlled yet").arg(h),
                         body: qsTr("On that Mac, open System Settings › Privacy & Security › Accessibility, allow %1, then reopen it.").arg(Fmt.otherHostAppName),
                         action: qsTr("Try again"), act: "retry" }
            return { icon: "dialog-warning-symbolic", tone: "warning", title: qsTr("%1 can’t share its screen yet").arg(h),
                     body: qsTr("On that Mac, allow Screen Recording for %1 in System Settings, then try again.").arg(Fmt.otherHostAppName),
                     action: qsTr("Try again"), act: "retry" }
        }
        case "host_shutdown":
            return { icon: "dialog-information-symbolic", tone: "neutral", title: qsTr("%1 shut down").arg(h), body: qsTr("It stopped sharing its screen."), action: qsTr("Reconnect"), act: "retry" }
        case "host_sleeping":
            return { icon: "system-suspend-symbolic", tone: "neutral", title: qsTr("%1 went to sleep").arg(h), body: qsTr("Wake it, then reconnect."), action: qsTr("Reconnect"), act: "retry" }
        case "ended_at_computer":
            return { icon: "dialog-information-symbolic", tone: "neutral", title: qsTr("Ended at %1").arg(h), body: qsTr("Someone ended the session at that computer."), action: qsTr("Reconnect"), act: "retry" }
        case "host_locked":
            return { icon: "system-lock-screen-symbolic", tone: "neutral", title: qsTr("%1 is locked").arg(h), body: qsTr("Unlock it at that computer, then reconnect."), action: qsTr("Reconnect"), act: "retry" }
        case "hold_expired":
            return { icon: "dialog-warning-symbolic", tone: "warning", title: qsTr("Connection to %1 lost").arg(h), body: qsTr("It didn’t come back in time."), action: qsTr("Reconnect"), act: "retry" }
        case "error":
            return { icon: "dialog-warning-symbolic", tone: "warning", title: qsTr("Disconnected from %1").arg(h), body: qsTr("The connection ended unexpectedly."), action: qsTr("Reconnect"), act: "retry" }
        default:
            // Nothing answered, or the reason isn't one the host reports: the generic card with the hint line.
            // With no server added, the likeliest cause is a computer on another network: say where to look (never relay words here).
            return { icon: "stream-offline-symbolic", tone: "neutral", title: qsTr("Couldn’t reach %1").arg(h), generic: true,
                     body: Remote.serverConfigured ? qsTr("Nothing answered. Check the address and that the computer is on. A firewall on that computer can look the same.")
                                                   : qsTr("Nothing answered. Check the address and that the computer is on. If it’s on another network, add a server in Settings › Server."),
                     action: qsTr("Try again"), act: "retry" }
        }
    }

    implicitWidth: 392
    tone: info.tone
    iconName: info.icon
    title: info.title
    text: info.body
    Accessible.role: Accessible.AlertMessage
    Accessible.name: info.title
    Accessible.description: info.body

    actions: [
        Button { objectName: "failure-close"; compact: true; text: qsTr("Close"); onClicked: card.dismissed() },
        Button { objectName: "failure-server"; compact: true; visible: card.suggestServer; text: qsTr("Server settings…"); onClicked: card.serverSettingsRequested() },
        Button {
            objectName: "failure-action"
            compact: true
            text: card.info.action
            variant: "primary"
            onClicked: card.info.act === "takeover" ? card.takeover() : card.info.act === "pair" ? card.pairNow() : card.retry()
        }
    ]
}
