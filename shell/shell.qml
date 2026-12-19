// Qt picks an icon theme only for a desktop it knows, and tide's
// (XDG_CURRENT_DESKTOP=tide:Hyprland) isn't one: without this, no theme
// icon loads, so symbolic icons are blank and app icons placeholders.
// Quickshell reads pragmas only above the first import (SPEC.md §15).
//@ pragma IconTheme Adwaita
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// tide's shell (SPEC.md §3.2): for now, the wallpaper, the bar, the OSD and
// the notification popups (opt-in; see NotificationData.qml) on every monitor,
// the launcher, the settings panel, the polkit prompt (opt-in; see
// PolkitData.qml) and the network prompt (see AgentData.qml).
ShellRoot {
    Variants {
        model: Quickshell.screens

        Wallpaper {}
    }

    Variants {
        model: Quickshell.screens

        Bar {}
    }

    Variants {
        model: Quickshell.screens

        Osd {}
    }

    Variants {
        model: Quickshell.screens

        NotificationPopups {}
    }

    // The minimized windows' corner tray (§6.7), and Super+Z's IPC.
    Variants {
        model: Quickshell.screens

        MinimizedTray {}
    }

    Minimize {}

    // Super+1…9, Super+Home, Super+Tab and Super+End's IPC, for tidewm.
    WorkspaceKeys {}

    // The workspaces and focus it sees change, in the journal, for a bug
    // report (§5.4).
    WhyLog {}

    // One launcher, which moves to the focused monitor as it opens.
    LauncherWindow {}

    // The overview of every workspace (§8.7), which does the same.
    Overview {}

    // One settings panel, which does the same.
    SettingsWindow {}

    // The name prompt (§6.5), which does the same.
    NamePrompt {}

    // The polkit prompt (opt-in; see PolkitData.qml), which does the same.
    PolkitPrompt {}

    // The network prompt (see AgentData.qml), which does the same.
    AgentPrompt {}

    // The SSH askpass prompt (§5.7), which does the same.
    SshPrompt {}

    // The clipboard and characters picker on Super+V, which does the same.
    PickerWindow {}

    // The screen-share picker, for tide-share-picker, which does the same.
    SharePicker {}

    // Suspends on unplugging after the idle suspend step skipped it on AC.
    UnplugSuspend {}

    // Switches the power profile as the power source changes (Power page).
    PowerFollow {}

    // `qs ipc -p DIR call install hold`, then `install reload`, from
    // shell/install.sh (SPEC.md §5.4): stops reloading at each file's
    // change while `make install` puts in files that change together, then
    // reloads them all at once. Watching resumes before that reload, so a
    // reload that fails still hears the fix.
    IpcHandler {
        target: "install"

        function hold(): void {
            Quickshell.watchFiles = false;
        }

        function reload(): void {
            Quickshell.watchFiles = true;
            // After this call has answered, since the reload replaces it.
            Qt.callLater(() => Quickshell.reload(false));
        }
    }

    // hypridle's timings and the mice's and touchpads' settings are
    // written from the start (IdleData, InputData), not when the settings
    // panel first shows them.
    // The mice and touchpads are listed then too, and again as a Mouse or
    // Touchpad page shows; so are the key bindings, for the Keyboard page's shortcuts.
    // The layout hears that no popover is open (PopupsData).
    Component.onCompleted: {
        IdleData.load();
        InputData.load();
        InputData.listDevices();
        KeysData.list();
        // Your shortcuts, applied from the start.
        KeysData.load();
        LayoutsData.load();
        WorkspacesData.load();
        // The floating rules, applied from the start.
        FloatingData.load();
        OutputsData.load();
        OutputsData.listMonitors();
        // Start at login's commands, once a session.
        StartupData.load();
        // Do not disturb's schedule, checked from the start.
        NotificationSettingsData.load();
        // The clipboard history's settings, for tide clipboard store.
        ClipboardSettingsData.load();
        // The lid's action, put right from the start.
        PowerData.load();
        PowerData.lidDocked();
        // Peripheral batteries, watched for low-battery alerts from the start.
        PeripheralBatteryData.load();
        PopupsData.resync();
        // Pinned windows kept open by tidewm, in its session.
        PinnedData.load();
        // Reopened windows sent back to their workspaces.
        ReopenedData.load();
        // tidewm's config errors, for the bar's warning, in its session.
        ConfigErrorsData.load();
    }

    // A toplevel's class and fullscreen state come from Hyprland's client
    // list, which Quickshell reads on request; ask again when they change.
    // tidewm's session asks Hyprland nothing.
    Connections {
        target: Compositor.tidewm ? null : Hyprland

        // Windows that were open before the shell started need it too.
        Component.onCompleted: {
            if (Compositor.tidewm) {
                return;
            }
            Hyprland.refreshToplevels();
            Hyprland.refreshWorkspaces();
            Hyprland.refreshMonitors();
        }

        function onRawEvent(event) {
            if (["openwindow", "closewindow", "movewindowv2", "fullscreen", "changefloatingmode"].includes(event.name)) {
                Hyprland.refreshToplevels();
            }
            // Which special workspace each monitor shows, for the marks.
            if (["activespecial", "activespecialv2"].includes(event.name)) {
                Hyprland.refreshMonitors();
            }
        }
    }
}
