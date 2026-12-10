import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "lib/status.mjs" as Status

// The battery popover (SPEC.md §7.4): the system battery's charge and time
// left, any battery-reporting peripherals from UPower, and the power profile,
// which power-profiles-daemon sets for the whole machine.
PopupWindow {
    id: root

    required property Item icon
    readonly property var battery: UPower.displayDevice
    readonly property var laptop: Status.batteryView({
        present: root.battery?.isPresent ?? false,
        percentage: root.battery?.percentage,
        state: root.battery?.state,
    })
    readonly property var devices: PeripheralBatteryData.devices

    function toggle(opener) {
        PopoverData.toggle(root, opener);
    }

    anchor.item: icon
    anchor.edges: Theme.hangEdge | Edges.Right
    anchor.gravity: Theme.hangEdge | Edges.Left
    anchor.margins.top: Theme.hang(10).top
    anchor.margins.bottom: Theme.hang(10).bottom
    grabFocus: true
    color: "transparent"
    implicitWidth: 280
    // No taller than most of the screen; the rows scroll past that.
    implicitHeight: Math.min(list.implicitHeight + 12, (screen?.height ?? 800) * 0.8)

    component Heading: Text {
        leftPadding: 10
        topPadding: 8
        bottomPadding: 2
        color: Theme.fgDim
        font.family: Theme.font
        font.pixelSize: 11
        font.weight: Font.Bold
        font.letterSpacing: 0.5
    }

    Rectangle {
        id: card

        anchors.fill: parent
        radius: 12
        color: Theme.surface
        border.color: Theme.edge

        Flickable {
            anchors.fill: parent
            anchors.margins: 6
            contentHeight: list.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: list

                width: parent.width
                spacing: 2

                Text {
                    visible: root.laptop.visible
                    width: list.width
                    leftPadding: 10
                    topPadding: 6
                    text: root.laptop.text
                    color: Theme.fg
                    font.family: Theme.font
                    font.pixelSize: 20
                    font.weight: Font.Bold
                    font.features: ({ "tnum": 1 })
                }

                Text {
                    visible: root.laptop.visible
                    width: list.width
                    leftPadding: 10
                    bottomPadding: 8
                    text: Status.batteryStatus({
                        state: root.battery?.state,
                        timeToEmpty: root.battery?.timeToEmpty,
                        timeToFull: root.battery?.timeToFull,
                    })
                    color: Theme.fgDim
                    font.family: Theme.font
                    font.pixelSize: 13
                }

                Heading {
                    visible: root.devices.length > 0
                    topPadding: root.laptop.visible ? 4 : 6
                    text: "DEVICES"
                }

                Repeater {
                    model: root.devices

                    PeripheralBatteryRow {
                        required property var modelData

                        width: list.width
                        device: modelData
                    }
                }

                Heading {
                    visible: root.devices.length > 0
                    text: "POWER PROFILE"
                }

                Repeater {
                    model: Status.profileChoices(PowerProfiles.hasPerformanceProfile)

                    MenuRow {
                        required property var modelData

                        width: list.width
                        icon: modelData.icon
                        label: modelData.label
                        selected: PowerProfiles.profile === modelData.profile
                        onClicked: PowerProfiles.profile = modelData.profile
                    }
                }

                Text {
                    readonly property string why: Status.degradedText(PowerProfiles.degradationReason)

                    visible: why !== ""
                    width: list.width
                    leftPadding: 10
                    rightPadding: 10
                    topPadding: 4
                    bottomPadding: 4
                    wrapMode: Text.WordWrap
                    text: why
                    color: Theme.warn
                    font.family: Theme.font
                    font.pixelSize: 12
                }

                SettingsRow {
                    width: list.width
                    item: "battery"
                    popover: root
                }
            }
        }
    }

    PopoverGrab {
        popover: root
    }
}
