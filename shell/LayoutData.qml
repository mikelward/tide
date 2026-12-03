pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "lib/workspaces.mjs" as Ws
import "lib/layouts.mjs" as Layouts
import "lib/tidewm.mjs" as Tw

// Each workspace's layout mode as hypr/tide/layout.lua announces it
// (SPEC.md §6.1). A workspace not heard from yet isn't in `modes`; the bar
// shows the layout's default for it. On tidewm, each monitor's layout as
// its layout event says it (Tw.heardLayout), in `tidewmHeard`. Quickshell
// 0.3.2's I3 module doesn't know tidewm's layout event (0x8000001e) and
// drops it with "Received unknown event", so tide-msg listens for it
// instead.
Singleton {
    id: root

    // Workspace ID to mode.
    property var modes: Ws.NO_MODES

    // Output name to {workspace, layout}, on tidewm.
    property var tidewmHeard: ({})

    Process {
        id: tidewmLayouts

        // Quickshell reports a command that can't start only by stopping
        // without `started` (shell/lib/launch.mjs).
        property bool started: false

        command: ["tide-msg", "--subscribe", "layout"]
        running: Compositor.tidewm
        stdout: SplitParser {
            onRead: data => {
                root.tidewmHeard = Tw.heardLayout(root.tidewmHeard, data);
            }
        }
        stderr: SplitParser {
            onRead: data => console.warn(`tide: tide-msg --subscribe layout: ${data}`)
        }
        onStarted: {
            tidewmLayouts.started = true;
            console.log("tide: listening for tidewm layout events");
        }
        onExited: (code, status) => {
            tidewmLayouts.started = true;
            if (code !== 0) {
                console.warn(`tide: tide-msg --subscribe layout exited ${code}; trying again in 5 s`);
            } else if (Compositor.tidewm) {
                console.warn("tide: tide-msg --subscribe layout stopped; trying again in 5 s");
            }
        }
        onRunningChanged: {
            if (running || !Compositor.tidewm) {
                return;
            }
            if (!tidewmLayouts.started) {
                console.warn("tide: couldn't start tide-msg --subscribe layout; trying again in 5 s");
            }
            restart.start();
        }
    }

    Timer {
        id: restart

        interval: 5 * 1000
        onTriggered: {
            if (Compositor.tidewm) {
                tidewmLayouts.started = false;
                tidewmLayouts.running = true;
            }
        }
    }

    Connections {
        target: Compositor.tidewm ? null : Hyprland

        function onRawEvent(event) {
            if (event.name === "configreloaded") {
                // Assumes a reload runs layout.lua afresh, starting every
                // workspace again in its default mode; TODO.md has the
                // live check.
                root.modes = Ws.NO_MODES;
                return;
            }
            if (event.name !== "custom") {
                return;
            }
            const heard = Layouts.parseAnnouncement(event.data);
            if (heard) {
                root.modes = Ws.withMode(root.modes, heard.workspace, heard.mode);
            }
        }
    }
}
