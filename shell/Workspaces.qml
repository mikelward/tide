import QtQuick
import Quickshell
import Quickshell.Widgets
import "lib/barclick.mjs" as Click
import "lib/workspaces.mjs" as Ws
import "lib/barsettings.mjs" as BarSettings

// Every workspace on one monitor's bar, by name (SPEC.md §6.5, §7.2): the
// standing ones first, home first, then the rest in the order they were
// made, each with an app icon only for a window wanting attention.
// shell/lib/workspaces.mjs decides what each shows; this only draws
// it and sends clicks to the compositor (Compositor.qml), which makes a
// standing workspace that isn't made yet as it's clicked.
Row {
    id: root

    // This bar's monitor, as the compositor names it.
    required property string monitorName
    // How far the click targets at the ends reach past them (Bar.qml).
    property var reach: ({ left: Click.PAD, right: Click.PAD })

    spacing: 3

    readonly property var monitors: Compositor.monitors
    readonly property var workspaces: Compositor.workspaces
    readonly property var windows: Compositor.barWindows
    // The compositor's own urgent flag, and the focus guard's and notifications'
    // marks (MarkData).
    readonly property var list: Ws.barWorkspaces({
        monitor: root.monitorName,
        monitors: root.monitors,
        workspaces: root.workspaces,
        windows: root.windows,
        marks: MarkData.marks,
        standing: WorkspacesData.standing,
        // A muted app's windows are never marked (SPEC.md §9, Muted apps).
        muted: WorkspacesData.muted,
    })
    readonly property var current: root.monitors.find(m => m.name === root.monitorName)?.workspace ?? null

    Repeater {
        model: root.list

        Rectangle {
            id: chip

            required property var modelData
            readonly property var look: Ws.chipStyle(modelData)
            readonly property color ink: look.ink === "accentFg" ? Theme.accentFg
                : look.ink === "fgFaint" ? Theme.fgFaint : Theme.fg

            height: Theme.chipHeight
            width: Math.max(look.minWidth, content.implicitWidth + look.padWidth)
            radius: Theme.chipRadius
            color: look.fill === "accentBg" ? Theme.accentBg
                : look.fill === "transparent" ? "transparent" : Theme.surface
            border.width: look.borderWidth
            border.color: Theme.accent

            // First, so its hover goes over the chip's fill and under its
            // name and icons, whose own targets are over it.
            BarHit {
                settings: BarSettings.page("workspaces")
                reach: Click.groupReach({
                    x: chip.x,
                    width: chip.width,
                    groupWidth: root.width,
                    spacing: root.spacing,
                    left: root.reach.left,
                    right: root.reach.right
                })
                behind: false

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    onClicked: Compositor.goToWorkspace(chip.modelData.name, "a click on the bar")
                }
            }

            Row {
                id: content

                anchors.centerIn: parent
                anchors.horizontalCenterOffset: chip.look.contentOffset
                spacing: 5

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    // A name is whatever was typed: plain text, never markup.
                    textFormat: Text.PlainText
                    text: chip.modelData.label
                    color: chip.ink
                    font.family: Theme.font
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }

                Repeater {
                    model: chip.modelData.icons

                    Rectangle {
                        id: icon

                        required property var modelData
                        readonly property var box: Ws.iconStyle(modelData)

                        anchors.verticalCenter: parent.verticalCenter
                        width: box.size
                        height: box.size
                        radius: box.radius
                        color: "transparent"
                        border.width: box.borderWidth
                        border.color: Theme.urgentRing

                        IconImage {
                            anchors.fill: parent
                            anchors.margins: icon.box.margin
                            source: Quickshell.iconPath(
                                DesktopEntries.heuristicLookup(icon.modelData.app)?.icon ?? icon.modelData.app,
                                "application-x-executable")
                        }

                        // A click focuses that window (SPEC.md §7.2), which
                        // clears its mark, or restores a minimized one
                        // (§6.7); the chip's own click, under it, doesn't
                        // fire as well.
                        BarHit {
                            settings: BarSettings.page("workspaces")
                            reach: ({ left: 2, right: 2 })
                            targetHeight: icon.height + 4

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton
                                onClicked: icon.modelData.restoreTo !== null
                                    ? Compositor.moveWindowTo(icon.modelData.address, icon.modelData.restoreTo, "a click on the bar")
                                    : Compositor.focusWindow(icon.modelData.address, "a click on the bar")
                            }
                        }
                    }
                }

                Text {
                    visible: chip.modelData.more > 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: `+${chip.modelData.more}`
                    color: chip.look.moreInk === "accentFg" ? Theme.accentFg : Theme.urgent
                    font.family: Theme.font
                    font.pixelSize: 11
                }

                // Inline dot fallback if a workspace is urgent without icons.
                Rectangle {
                    visible: chip.look.fallbackDot
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6
                    height: 6
                    radius: 3
                    color: Theme.urgentRing
                }
            }

            // The corner glyph for a maximized or fullscreen window (SPEC.md §6.3).
            Rectangle {
                visible: chip.modelData.big
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.margins: 3
                width: 5
                height: 5
                radius: 1
                color: chip.ink
            }
        }
    }

    // Scrolling steps through the workspaces in the bar's order, one per
    // notch, stopping at either end (SPEC.md §7.2); touchpads' small deltas add up to a notch,
    // and what's left over counts toward the next.
    property real wheel: 0

    WheelHandler {
        onWheel: event => {
            root.wheel -= event.angleDelta.y;
            const notches = Math.trunc(root.wheel / 120);
            if (notches === 0) {
                return;
            }
            root.wheel -= notches * 120;
            const target = Ws.scrollTarget(root.list, root.current, notches);
            if (target !== null) {
                Compositor.goToWorkspace(target, "scrolling on the bar");
            }
        }
    }
}
