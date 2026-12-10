import QtQuick

// One read-only peripheral battery row (BatteryPopover.qml and the Power
// settings page): device icon, name and charge, tinted red while low.
Item {
    id: root

    required property var device
    readonly property color ink: device.low ? Theme.danger : Theme.fg
    readonly property color statusInk: device.low ? Theme.danger : Theme.fgDim

    implicitHeight: 30

    SymbolicIcon {
        id: deviceIcon

        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        name: root.device.icon
        color: root.ink
    }

    Text {
        anchors.left: deviceIcon.right
        anchors.leftMargin: 10
        anchors.right: deviceStatus.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        elide: Text.ElideRight
        // Device names come from UPower/hardware: never markup.
        textFormat: Text.PlainText
        text: root.device.name
        color: root.ink
        font.family: Theme.font
        font.pixelSize: 13
    }

    Text {
        id: deviceStatus

        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.device.status
        color: root.statusInk
        font.family: Theme.font
        font.pixelSize: 13
        font.features: ({ "tnum": 1 })
    }
}
