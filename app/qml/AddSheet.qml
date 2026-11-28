// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// Add a computer: choose one on this network or type its address, then pair with the 6-digit code it shows.
// RemoteXpClient XC5–XC9: 440 wide, 20 / 22 padding, a 16 / 600 title over a 13 / 1.55 line, the body 16 px under it
// with 12 px between its parts, the buttons right-aligned in a 20 / 22 footer. Like Settings it sits 8 px under the bar
// with four round corners and appears where it is (no drop from the bar).
Sheet {
    id: sheet

    /// choose | pair | done
    property string step: "choose"
    property string targetId: ""
    property string targetName: ""
    /// "IP:PORT" when the computer was found by its address.
    property string targetAddr: ""

    signal connectNow(string hostId)

    topGap: 8
    dropDistance: 0
    width: Math.min(440, parent ? parent.width - 32 : 440)   // inside the window at its 480 px minimum
    // As tall as the step needs, kept inside the window.
    height: Math.min(body.implicitHeight, _availableHeight)

    function begin() {
        step = "choose"
        Remote.resetPairing()
        Remote.resetAddress()
        addressField.text = ""
        Remote.refresh()
        open()
    }
    /// The empty state's "Connect by address": the sheet with the address field focused.
    function beginWithAddress() {
        begin()
        addressField.forceActiveFocus()
    }
    function startPairing(id, name, addr) {
        targetId = id
        targetName = name !== "" ? name : id !== "" ? id.slice(0, 8) : (addr ?? "")
        targetAddr = addr ?? ""
        Remote.resetPairing()
        code.clear()
        step = "pair"
        code.focusInput()
    }
    /// Done and Connect now: keep the name typed under "Name here" when it differs from the computer's own.
    function _saveName() {
        const n = nameField.text.trim()
        if (targetId !== "" && n !== "" && n !== targetName)
            Remote.rename(targetId, n)
    }

    readonly property var pairing: Remote.pairing
    readonly property var address: Remote.address
    readonly property string pairState: pairing.state ?? ""
    onPairingChanged: {
        if (step === "pair" && pairing.state === "ok") {
            targetName = pairing.name !== "" ? pairing.name : targetName
            // Paired by address alone: the pairing says which computer it was.
            if (pairing.id)
                targetId = pairing.id
            nameField.text = targetName
            step = "done"
        } else if (step === "pair" && pairing.state === "wrong") {
            // The digits stay (ringed in danger); the next digit typed starts a new code.
            code.focusInput()
            code.selectAll()
        } else if (step === "pair" && (pairing.state === "withdrawn" || pairing.state === "closed" || pairing.state === "failed" || pairing.state === "busy")) {
            code.clear()
            code.focusInput()
        }
    }
    onAddressChanged: {
        if (step === "choose" && address.state === "found")
            startPairing(address.host, address.name ?? "", address.ip ? address.ip + ":" + address.port : "")
    }

    // A row of the "On this network" card: the 32 px OS tile, the name, a line under it, and its trailing control.
    component NetworkRow: Item {
        id: nr
        property alias iconName: crow.iconName
        property alias text: crow.text
        property alias description: crow.description
        default property alias control: crow.control
        Layout.fillWidth: true
        implicitHeight: crow.implicitHeight
        ControlRow {
            id: crow
            width: parent.width
            iconColor: Theme.barText
        }
        // The hairline between rows, inset 16.
        Rectangle {
            visible: nr.y > 0
            x: 16
            width: parent.width - 32
            height: 1
            color: Theme.cardBorder
        }
    }

    // One step's header: the 16 / 600 title and its 13 / 1.55 line.
    component StepHeader: ColumnLayout {
        id: header
        property string title: ""
        property string subtitle: ""
        Layout.fillWidth: true
        Layout.leftMargin: 22
        Layout.rightMargin: 22
        Layout.topMargin: 20
        spacing: 4
        WrappedLabel { Layout.fillWidth: true; text: header.title; style: "dialogTitle"; color: Theme.text }
        StyledText {
            Layout.fillWidth: true
            visible: text !== ""
            text: header.subtitle
            style: "message"
            color: Theme.text2
            wrapMode: Text.Wrap
        }
    }

    // A message line under a field or the code: a 14 px glyph (or spinner) beside 12.5 / 17 text.
    component Notice: RowLayout {
        id: notice
        property string text: ""
        property string iconName: ""
        property bool busy: false
        property color color: Theme.text2
        spacing: 6
        Item {
            visible: notice.busy || notice.iconName !== ""
            Layout.alignment: Qt.AlignTop
            Layout.topMargin: 1.5
            implicitWidth: 14
            implicitHeight: 14
            Spinner { anchors.centerIn: parent; visible: notice.busy; size: 14 }
            Icon { anchors.centerIn: parent; visible: !notice.busy; name: notice.iconName; size: 14; color: notice.color }
        }
        StyledText {
            Layout.fillWidth: true
            text: notice.text
            style: "small"
            lineHeight: 17
            lineHeightMode: Text.FixedHeight
            color: notice.color
            wrapMode: Text.Wrap
        }
    }

    ColumnLayout {
        id: body
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: 0

        // ---- choose (XC5, XC6)
        ColumnLayout {
            visible: sheet.step === "choose"
            Layout.fillWidth: true
            spacing: 0

            StepHeader {
                title: qsTr("Add a computer")
                subtitle: qsTr("Choose a computer on this network, or type its address.")
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 22
                Layout.rightMargin: 22
                Layout.topMargin: 16
                spacing: 12

                SettingsRowGroup {
                    title: qsTr("On this network")
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Repeater {
                            model: Remote.nearby
                            NetworkRow {
                                id: nrow
                                required property var model
                                iconName: (model.os ?? "") === "mac" ? "computer-laptop-symbolic" : "video-display-symbolic"
                                text: model.name
                                // The OS comes first once the engine sends it with the mDNS record (it doesn't yet).
                                description: (model.os ?? "") !== ""
                                             ? qsTr("%1 · Found nearby · not paired yet").arg(Fmt.osName(model.os))
                                             : qsTr("Found nearby · not paired yet")
                                Button {
                                    objectName: "sheet-pair-" + nrow.model.hostId
                                    compact: true
                                    text: qsTr("Pair…")
                                    onClicked: sheet.startPairing(nrow.model.hostId, nrow.model.name, "")
                                }
                            }
                        }
                        // Computers already paired that are on this network: marked, not offered again.
                        Repeater {
                            model: Remote.computers
                            NetworkRow {
                                id: prow
                                required property var model
                                visible: model.onLan === true
                                iconName: (model.os ?? "") === "mac" ? "computer-laptop-symbolic" : "video-display-symbolic"
                                text: model.name
                                description: Fmt.osName(model.os ?? "")
                                StatusChip {
                                    objectName: "sheet-paired-" + prow.model.hostId
                                    tone: "success"
                                    iconName: "object-select-symbolic"
                                    text: qsTr("Paired")
                                }
                            }
                        }
                        // Still looking: a row of the card, not a bare spinner.
                        Item {
                            visible: Remote.nearby.count === 0
                            Layout.fillWidth: true
                            implicitHeight: 52
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16
                                anchors.rightMargin: 16
                                spacing: 12
                                Rectangle {
                                    implicitWidth: 32
                                    implicitHeight: 32
                                    radius: 8
                                    color: Theme.fill
                                    Spinner { anchors.centerIn: parent; size: 16 }
                                }
                                StyledText { Layout.fillWidth: true; text: qsTr("Looking for computers…"); style: "body"; color: Theme.text; wrapMode: Text.Wrap }
                            }
                            Rectangle {
                                visible: parent.y > 0
                                x: 16
                                width: parent.width - 32
                                height: 1
                                color: Theme.cardBorder
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    StyledText {
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        Layout.rightMargin: 4
                        Layout.bottomMargin: 8
                        text: qsTr("Connect by address")
                        style: "label"
                        color: Theme.text3
                        wrapMode: Text.Wrap
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        TextField {
                            id: addressField
                            objectName: "address-field"
                            Layout.fillWidth: true
                            // An address is typed in mono (12.5); the hint stays in the body face.
                            font: text.length > 0 ? Theme.font("mono", { size: 12.5 }) : Theme.font("body", { size: 13.5 })
                            placeholderText: qsTr("Name or IP address")
                            Accessible.name: qsTr("Connect by address")
                            error: sheet.address.state === "unreachable"
                            onAccepted: if (text.trim() !== "") Remote.resolveAddress(text)
                        }
                        Button {
                            objectName: "address-go"
                            Layout.preferredHeight: 36
                            text: qsTr("Continue")
                            variant: "primary"
                            enabled: addressField.text.trim() !== "" && sheet.address.state !== "checking"
                            onClicked: Remote.resolveAddress(addressField.text)
                        }
                    }
                    StyledText {
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        Layout.rightMargin: 4
                        Layout.topMargin: 8
                        visible: sheet.address.state !== "unreachable"
                        text: qsTr("For a computer on another network, use the address shown on its This computer page.")
                        style: "caption"
                        font: Theme.font("caption", { weight: 400 })
                        lineHeight: 17
                        lineHeightMode: Text.FixedHeight
                        color: Theme.text2
                        wrapMode: Text.Wrap
                    }
                    Notice {
                        objectName: "address-error"
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        Layout.rightMargin: 4
                        Layout.topMargin: 8
                        visible: sheet.address.state === "unreachable"
                        iconName: "dialog-error-symbolic"
                        color: Theme.danger
                        text: qsTr("Couldn’t reach %1. Check the address, and that Allow remote control is on there.").arg(sheet.address.addr ?? "")
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: 20
                Layout.leftMargin: 22
                Layout.rightMargin: 22
                spacing: 8
                Item { Layout.fillWidth: true }
                Button { objectName: "add-cancel"; text: qsTr("Cancel"); onClicked: sheet.close() }
            }
        }

        // ---- pair (XC7, XC8)
        ColumnLayout {
            visible: sheet.step === "pair"
            Layout.fillWidth: true
            spacing: 0

            StepHeader {
                title: qsTr("Pair with %1").arg(sheet.targetName)
                subtitle: qsTr("Type the 6-digit code that %1 shows.").arg(sheet.targetName)
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 22
                Layout.rightMargin: 22
                Layout.topMargin: 16 + 4
                Layout.bottomMargin: 2
                spacing: 12

                CodeField {
                    id: code
                    Layout.alignment: Qt.AlignHCenter
                    error: sheet.pairState === "wrong" || sheet.pairState === "withdrawn"
                    busy: sheet.pairState === "checking"
                    onSubmitted: c => Remote.pair(sheet.targetId, c, sheet.targetAddr)
                }
                // The message: 380 at most, centred under the code as a block (it also lets this column fill the sheet).
                Item {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.fillWidth: true
                    Layout.maximumWidth: 380
                    implicitHeight: Math.max(34, message.implicitHeight)
                    Notice {
                        id: message
                        objectName: "pair-message"
                        readonly property bool problem: ["wrong", "withdrawn", "failed", "busy"].indexOf(sheet.pairState) >= 0
                        // Centred under the code as a block, its text left-aligned.
                        x: Math.max(0, (parent.width - width) / 2)
                        width: Math.min(parent.width, implicitWidth)
                        busy: sheet.pairState === "checking"
                        iconName: problem ? "dialog-error-symbolic" : sheet.pairState === "closed" ? "dialog-warning-symbolic" : ""
                        color: problem ? Theme.danger : sheet.pairState === "closed" ? Theme.warning : Theme.text2
                        text: {
                            switch (sheet.pairState) {
                            case "checking": return qsTr("Checking with the computer…")
                            case "wrong": return qsTr("That code didn’t match. Check the computer and try again: %n attempt(s) left.", "", sheet.pairing.left ?? 0)
                            case "withdrawn": return qsTr("Too many wrong codes, so the computer withdrew it. Make a new code there.")
                            case "closed": return qsTr("This code expired. On the computer, choose New code.")
                            case "busy": return qsTr("The server is busy. Try again in a minute.")
                            case "failed": return qsTr("Couldn’t pair with %1. Check that it is on and on this network.").arg(sheet.targetName)
                            default:
                                return code.text.length > 0 ? qsTr("Paste works too. It checks by itself at the sixth digit.")
                                                            : qsTr("The code is on that computer, under This computer › Pair a device.")
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.margins: 20
                Layout.leftMargin: 22
                Layout.rightMargin: 22
                spacing: 8
                readonly property bool newCode: sheet.pairState === "withdrawn" || sheet.pairState === "closed"
                Item { Layout.fillWidth: true }
                Button {
                    objectName: "pair-cancel"
                    text: parent.newCode ? qsTr("Close") : qsTr("Cancel")
                    onClicked: { Remote.resetPairing(); sheet.close() }
                }
                Button {
                    objectName: "pair-new-code"
                    visible: parent.newCode
                    variant: "primary"
                    text: qsTr("Try a new code")
                    onClicked: { Remote.resetPairing(); code.clear(); code.focusInput() }
                }
            }
        }

        // ---- done (XC9)
        ColumnLayout {
            visible: sheet.step === "done"
            Layout.fillWidth: true
            spacing: 0

            StepHeader { title: qsTr("Pair with %1").arg(sheet.targetName) }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 22
                Layout.rightMargin: 22
                Layout.topMargin: 16
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    Layout.bottomMargin: 4
                    spacing: 12
                    Rectangle {
                        implicitWidth: 40
                        implicitHeight: 40
                        radius: 20
                        color: Qt.rgba(Theme.success.r, Theme.success.g, Theme.success.b, 0.14)
                        Icon { anchors.centerIn: parent; name: "object-select-symbolic"; size: 20; color: Theme.success }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        StyledText {
                            Layout.fillWidth: true
                            text: qsTr("%1 is paired").arg(sheet.targetName)
                            style: "body"
                            font: Theme.font("body", { size: 14, weight: 600 })
                            color: Theme.text
                            wrapMode: Text.Wrap
                        }
                        // The board adds the computer's key id here ("…: 7QK4-XM2P"); the controller doesn't give it yet.
                        StyledText {
                            Layout.fillWidth: true
                            text: qsTr("Its key is saved on this computer.")
                            style: "small"
                            lineHeight: 17
                            lineHeightMode: Text.FixedHeight
                            color: Theme.text2
                            wrapMode: Text.Wrap
                        }
                    }
                }
                // The name this computer shows for it (Rename… later does the same).
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    StyledText {
                        Layout.preferredWidth: 96
                        Layout.alignment: Qt.AlignVCenter
                        text: qsTr("Name here")
                        style: "body"
                        color: Theme.text2
                        wrapMode: Text.Wrap
                    }
                    TextField {
                        id: nameField
                        objectName: "paired-name"
                        Layout.fillWidth: true
                        Accessible.name: qsTr("Name here")
                        onAccepted: { sheet._saveName(); sheet.close() }
                    }
                }
            }

            ButtonRow {
                Layout.fillWidth: true
                Layout.margins: 20
                Layout.leftMargin: 22
                Layout.rightMargin: 22
                Button { objectName: "paired-done"; text: qsTr("Done"); onClicked: { sheet._saveName(); sheet.close() } }
                Button {
                    objectName: "paired-connect"
                    text: qsTr("Connect now")
                    variant: "primary"
                    onClicked: { const id = sheet.targetId; sheet._saveName(); sheet.close(); sheet.connectNow(id) }
                }
            }
        }
    }
}
