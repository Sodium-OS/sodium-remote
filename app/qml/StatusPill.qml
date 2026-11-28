// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import SodiumUI

// A computer's state on its picture: Online, In use, Asleep, Offline, Connecting…. The 20 px tinted StatusChip in a glass
// wrap so it reads over any picture (RemoteXpClient XC1: rgba(26,28,38,.84) behind the chip).
Rectangle {
    id: pill

    /// "online", "busy", "asleep", "offline" or "connecting".
    property string state: "offline"

    implicitWidth: chip.implicitWidth
    implicitHeight: chip.implicitHeight
    radius: height / 2
    color: Qt.rgba(26 / 255, 28 / 255, 38 / 255, 0.84)

    StatusChip {
        id: chip
        anchors.fill: parent
        tone: pill.state === "online" ? "success" : pill.state === "busy" ? "warning" : "neutral"
        iconName: pill.state === "asleep" ? "system-suspend-symbolic" : ""
        text: Fmt.statusName(pill.state)
    }
}
