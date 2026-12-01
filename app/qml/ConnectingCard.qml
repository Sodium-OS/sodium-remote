// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import QtQuick
import QtQuick.Layouts
import SodiumUI

// The connecting state (RemoteXpClient2 XS4, XS5, XS9; RemoteRelPaths RP3): a 420 px stream card with the app tile,
// "Connecting to …" and a line about the network, then four steps; the engine tells us when the handshake is done and
// when the first picture is up. Each step has an 18 px mark (done: a check on a green disc; the current one: a
// spinner; still to come: a ring), its label and a value at the right; under "Pick the fastest path" the path
// candidates as chips. Cancel at the bottom right.
StreamCard {
    id: card

    property string hostName: ""
    /// 0: finding it, 1: connected and waiting for the picture.
    property int phase: 0
    /// The network this computer is on ("Office Wi-Fi"): the line under the title. Empty: no line (the controller
    /// doesn't say yet).
    property string network: ""
    /// The values at the right of the four steps ("120 ms", "LAN · 2 ms", "the one you paired", "1920 × 1080 · 60 Hz");
    /// empty strings show nothing.
    property var values: ["", "", "", ""]
    /// The path candidates under "Pick the fastest path": [{ text: "LAN · 2 ms", current: true }, …]. Empty: no chips
    /// (the engine doesn't report the candidates yet).
    property var paths: []
    /// The first step not done yet: it has the spinner.
    readonly property int activeStep: phase >= 1 ? 3 : 0

    signal cancelled()

    implicitWidth: 420

    // The app tile, the title and the network line, 14 px above the steps.
    RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 6     // + the content's 8 px spacing: the board's 14
        spacing: 12
        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: 36
            implicitHeight: 36
            radius: 10
            gradient: Gradient {
                GradientStop { position: 0; color: "#8E9BFF" }
                GradientStop { position: 1; color: "#4E5CD8" }
            }
            Rectangle {   // the tile's top highlight
                x: parent.radius; width: parent.width - 2 * parent.radius; y: 0; height: 1
                color: Qt.rgba(1, 1, 1, 0.28)
            }
            Icon { anchors.centerIn: parent; name: "sodiumshell-remote-symbolic"; size: 20; color: "#FFFFFF" }
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 1
            WrappedLabel {
                objectName: "connecting-title"
                Layout.fillWidth: true
                text: qsTr("Connecting to %1").arg(card.hostName)
                textItem.textFormat: Text.PlainText
                font: Theme.font("heading")
                color: Theme.text
            }
            Text {
                objectName: "connecting-network"
                Layout.fillWidth: true
                visible: card.network !== ""
                //: Under "Connecting to …": the network this computer is on, for example "From Office Wi-Fi · usually under 2 s"
                text: qsTr("From %1 · usually under 2 s").arg(card.network)
                textFormat: Text.PlainText
                font: Theme.font("caption", { weight: 400 })
                lineHeight: 16
                lineHeightMode: Text.FixedHeight
                color: Theme.text2
                elide: Text.ElideRight
            }
        }
    }

    // The steps, 8 px apart.
    Repeater {
        model: [
            qsTr("Find %1").arg(card.hostName),
            qsTr("Pick the fastest path"),
            qsTr("Check its key"),
            qsTr("Start the stream")
        ]
        ColumnLayout {
            id: step
            required property string modelData
            required property int index
            readonly property bool done: index < card.activeStep
            readonly property bool active: index === card.activeStep
            readonly property string value: card.values[index] ?? ""
            Layout.fillWidth: true
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 24
                spacing: 10

                Item {
                    Layout.preferredWidth: 18
                    Layout.preferredHeight: 18
                    // Done: a check on a green disc.
                    Rectangle {
                        visible: step.done
                        anchors.fill: parent
                        radius: 9
                        color: Qt.rgba(Theme.success.r, Theme.success.g, Theme.success.b, 0.14)
                        Icon { anchors.centerIn: parent; name: "object-select-symbolic"; size: 12; color: Theme.success }
                    }
                    // Now: a spinner.
                    Spinner {
                        visible: step.active
                        running: visible
                        anchors.centerIn: parent
                        size: 14
                    }
                    // Still to come: a 10 px ring.
                    Rectangle {
                        visible: !step.done && !step.active
                        anchors.centerIn: parent
                        width: 10; height: 10; radius: 5
                        color: "transparent"
                        border.width: 1.5
                        border.color: Theme.text3
                    }
                }
                Text {
                    Layout.fillWidth: true
                    text: step.modelData
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font: Theme.font("body", { weight: step.active ? 600 : 400 })
                    color: step.done || step.active ? Theme.text : Theme.text3
                }
                Text {
                    visible: step.value !== ""
                    text: step.value
                    font: Theme.font("caption", { weight: 400, numeric: true })
                    color: Theme.text2
                }
            }
            // The path candidates (the current one ringed in the accent, the others green).
            Flow {
                visible: step.index === 1 && card.paths.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: 28
                Layout.topMargin: 6
                Layout.bottomMargin: 2
                spacing: 5
                Repeater {
                    model: step.index === 1 ? card.paths : []
                    Rectangle {
                        required property var modelData
                        implicitWidth: pathText.implicitWidth + 16
                        implicitHeight: 22
                        radius: 11
                        color: modelData.current ? Theme.accentSoft : Qt.rgba(Theme.success.r, Theme.success.g, Theme.success.b, 0.14)
                        border.width: modelData.current ? 1.5 : 0
                        border.color: Theme.accentInk
                        Text {
                            id: pathText
                            anchors.centerIn: parent
                            text: parent.modelData.text ?? ""
                            font: Theme.font("caption", { size: 11.5, weight: 600, numeric: true })
                            color: parent.modelData.current ? Theme.text : Theme.success
                        }
                    }
                }
            }
        }
    }

    actions: [
        Button { objectName: "connecting-cancel"; compact: true; text: qsTr("Cancel"); onClicked: card.cancelled() }
    ]
}
