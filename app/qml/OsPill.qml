// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import SodiumUI

// The pill that names a computer's system ("SodiumOS", "Windows", "macOS") with our own glyph for the kind of
// machine: product names, never translated, never a vendor's logo ("How does the client
// show a computer's OS"). Sits on a computer's picture: a neutral StatusChip in the same glass wrap as StatusPill.
Rectangle {
    id: pill

    property string os: ""

    /// Our glyph for the kind of machine an OS runs on, as the boards draw it: a laptop for macOS, else a monitor
    /// (the Add sheet's rows use it for their tile too).
    function glyph(os) {
        return os === "mac" ? "computer-laptop-symbolic" : "video-display-symbolic"
    }

    visible: os !== ""
    implicitWidth: chip.implicitWidth
    implicitHeight: chip.implicitHeight
    radius: height / 2
    color: Qt.rgba(26 / 255, 28 / 255, 38 / 255, 0.84)

    StatusChip {
        id: chip
        anchors.fill: parent
        tone: "neutral"
        iconName: pill.glyph(pill.os)
        text: Fmt.osName(pill.os)
    }
}
