import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "lib/launcher.mjs" as Search
import "lib/notifications.mjs" as Notes
import "lib/dispatch.mjs" as Dispatch
import "lib/mute.mjs" as Mute
import "lib/session.mjs" as Session
import "lib/switcher.mjs" as Switcher
import "lib/tabs.mjs" as Tabs
import "lib/workspaces.mjs" as Workspaces

// The switcher (SPEC.md §8.1), whose first tab is the launcher (§8.2):
// fuzzy search over the apps' desktop entries and their actions, then the
// workspaces, every window, and the windows wanting attention, centered
// near the top of the focused monitor over a dimmed backdrop. Each key
// opens it on its own tab, and the same key again closes it:
// `qs -c tide ipc call switcher toggle TAB` (`launcher toggle` for Apps),
// and the tap of Super, Hyprland's `tide:launcher` global shortcut, on
// Apps. Tab and Shift+Tab move between the tabs; Escape or a click
// on the backdrop closes it. Its quick actions take
// screenshots, run the session actions, open the settings panel, flip Do
// not disturb, keep awake and presenter mode, and reload the shell, and Ctrl+Enter opens an
// app on a workspace the name prompt names.
PanelWindow {
    id: root

    // On KDE Plasma (SPEC.md §8.5), where kde.qml runs it alone: Apps,
    // Workspaces, Windows, Attention and Actions, Plasma's actions, kstart,
    // KWin's desktops and windows (KWinData), and nothing that asks Hyprland or
    // starts tide's own state (Compositor, NotificationData and the rest).
    readonly property bool plasma: LauncherData.plasma
    // The tabs it has (Switcher.tabsFor).
    readonly property var tabs: Switcher.tabsFor(root.plasma)
    property string query: ""
    property int selected: -1
    // The tab shown (Switcher.TABS).
    property string tab: "apps"
    // The selected row's key (Search.rowKey: kind and id), so a change of
    // state under an open launcher keeps it selected (Search.reselect), and
    // the opening, query and confirmation the rows were last built for.
    property var selectedKey: null
    property string shownFor: ""
    // A power action being checked against logind's inhibitors, and one
    // that something blocks, which asks before going ahead (§8), with what
    // blocks it.
    property bool checking: false
    // Counts openings, so a power check that finishes after the launcher
    // closed, or was opened again, leaves the new one alone.
    property int session: 0
    property string asking: ""
    property var blocked: []
    // Read when it opens rather than bound, so an app installed while it's
    // closed shows the next time, and one installed while it's open doesn't
    // reshuffle the list under the pointer.
    property var apps: []
    // The toggles' rows say whether they're on, so they follow the state.
    readonly property var items: root.plasma ? root.apps.concat(Search.quickActions({
        plasma: true,
        workspace: KWinData.currentName
    })) : root.apps.concat(Search.quickActions({
        workspace: Compositor.currentWorkspaceName,
        notifications: NotificationData.enabled,
        dnd: NotificationData.dnd,
        dark: AppearanceData.dark,
        darkUntil: AppearanceData.until,
        keepAwake: KeepAwakeData.on,
        micHolds: MicData.live && !KeepAwakeData.asked && !PresenterData.on,
        presenting: PresenterData.on
    }))
    readonly property var appRows: root.asking !== "" ? Search.confirmRows(root.asking)
        : root.tab === "actions" ? Search.actionRows(root.items, root.query)
        : Search.search(root.items, root.query, LauncherData.frecency, root.openedAt)
    // Every window, as the Windows and Attention tabs list them.
    readonly property var allWindows: root.plasma ? KWinData.windows.map(w => Object.assign({
        appName: DesktopEntries.heuristicLookup(w.app)?.name ?? w.app
    }, w)) : Compositor.windows.map(w => ({
        address: w.address,
        title: w.title,
        app: w.app,
        appName: DesktopEntries.heuristicLookup(w.app)?.name ?? w.app,
        workspace: w.workspaceName,
        urgent: w.urgent,
        focus: Workspaces.focusRank(MarkData.focusOrder, w.address, w.focusHistoryID)
    }))
    readonly property var workspaceList: root.tab !== "workspaces" ? [] : root.plasma ? KWinData.workspaces : Workspaces.barWorkspaces({
        monitor: Compositor.focusedMonitorName,
        monitors: Compositor.monitors,
        workspaces: Compositor.workspaces,
        windows: Compositor.barWindows,
        marks: MarkData.marks,
        standing: WorkspacesData.standing,
        muted: WorkspacesData.muted
    })
    readonly property var rows: root.tab === "workspaces" ? Switcher.workspaceRows(root.workspaceList, root.query)
        : root.tab === "windows" && root.plasma ? Switcher.windowRows(root.allWindows, root.query)
        : root.tab === "windows" ? Switcher.windowRows(root.allWindows, root.query, WorkspacesData.muted, Tabs.tabRows(TabsData.browsers, root.allWindows))
        : root.tab === "attention" && root.plasma ? Switcher.attentionRows(root.allWindows, Workspaces.NO_MARKS, root.query)
        : root.tab === "attention" ? Switcher.attentionRows(root.allWindows, MarkData.marks, root.query, WorkspacesData.muted)
        : root.appRows
    // Frecency is read as of the opening, so the order doesn't shift while
    // it's open.
    property real openedAt: 0
    // A screenshot waiting for the launcher to leave the screen, and the
    // window you were in when it opened, which "Screenshot window" takes
    // (§8): the address of the focused window, Hyprland's or tidewm's
    // container ID, which the launcher's layer surface doesn't change.
    // Only the address is kept; the window is looked up when the
    // screenshot runs (Search.windowScreenshot), so a window that moved
    // meanwhile is taken where it is. "Screenshot screen" takes the
    // monitor it opened on, by its output's name.
    property string pending: ""
    property var windowAtOpen: null
    property string outputAtOpen: ""
    // Opens on `tab`, or moves to it if open on another: on `onScreen`
    // (the screen of a bar that was clicked), or else the focused monitor.
    function open(tab, onScreen) {
        root.showTab(tab ?? "apps");
        if (visible) {
            return;
        }
        // On Plasma, KWin puts it on the monitor it chooses.
        const focused = onScreen ?? (root.plasma ? null : Compositor.focusedScreen);
        if (focused) {
            screen = focused;
        }
        // A screenshot still waiting would catch the launcher it's opening.
        screenshotDelay.stop();
        pending = "";
        windowAtOpen = root.plasma ? null : FocusData.focused?.address ?? null;
        if (root.plasma) {
            KWinData.refresh();
        }
        outputAtOpen = root.plasma ? "" : Compositor.focusedMonitorName;
        session += 1;
        openedAt = Date.now();
        apps = Search.launcherItems(LauncherData.entries(), LauncherData.desktop);
        checking = false;
        asking = "";
        blocked = [];
        selectedKey = null;
        query = "";
        field.text = "";
        // The rows rebuild above (with a new opening, so on the top hit);
        // say so here too, in case none of that changed them.
        selected = Search.reselect(null, rows, true);
        selectedKey = Search.rowKey(rows[selected]);
        visible = true;
        field.forceActiveFocus();
    }

    function close() {
        visible = false;
    }

    function toggle(tab, onScreen) {
        const next = Switcher.toggled(visible, root.tab, tab ?? "apps", root.tabs);
        if (next.visible) {
            open(next.tab, onScreen);
        } else {
            close();
        }
    }

    // Shows `tab`, starting its search afresh on its top row.
    function showTab(tab) {
        if (!root.tabs.includes(tab)) {
            console.warn(`tide: the switcher has no ${tab} tab; showing Apps`);
            tab = "apps";
        }
        if (tab === root.tab) {
            return;
        }
        // A power action waiting on logind or on your confirmation is
        // canceled, and its check, which compares the session, is stale.
        const next = Switcher.tabChanged({
            tab: root.tab,
            asking: root.asking,
            checking: root.checking,
            session: root.session
        }, tab);
        root.session = next.session;
        root.checking = next.checking;
        root.asking = next.asking;
        root.blocked = [];
        root.tab = next.tab;
        root.query = "";
        field.text = "";
        root.selectedKey = null;
    }

    // Runs the row at `index`; `newWorkspace` (Ctrl+Enter) asks for a
    // Mutes the app of the window at row `index`, or unmutes it if it's
    // muted (SPEC.md §9, Muted apps): Ctrl+M, or the row's button, on the
    // Windows and Attention tabs. Muting clears the window's marks
    // (MarkData), so on the Attention tab the row goes.
    function toggleMute(index) {
        const row = rows[index];
        // Muting is tide's notifications', which Plasma doesn't run
        if (!row || row.item.kind !== "window" || root.plasma) {
            return;
        }
        const app = row.item.icon;
        const error = WorkspacesData.toggleMuted(list => Mute.windowMuted(app, list), row.item.muteEntry);
        if (error !== "") {
            console.warn(`tide: ${error}`);
        }
    }

    // Brings up a window row's window, as Enter does: on its own
    // workspace, which clears its mark, and a minimized one back on the
    // workspace it came from (§6.7).
    // `why`, for the journal, is what asked: the switcher, unless said.
    function goToWindow(item, why) {
        if (root.plasma) {
            KWinData.activate(item.address);
        } else if (item.restoreTo) {
            Compositor.moveWindowTo(item.address, item.restoreTo, why || "the switcher");
        } else {
            Compositor.focusWindow(item.address, why || "the switcher");
        }
    }

    // workspace for the app's window first, in the name prompt.
    function runRow(index, newWorkspace) {
        const row = rows[index];
        if (!row || checking) {
            return;
        }
        // A workspace, or a window, which focusing brings up on its own
        // workspace, clearing its mark (SPEC.md §8.1, §14.3). A minimized
        // window goes back to the workspace it came from (§6.7).
        if (row.item.kind === "workspace") {
            close();
            if (root.plasma) {
                KWinData.goTo(row.item.desktop);
            } else {
                Compositor.goToWorkspace(row.item.name, "the switcher's Workspaces tab");
            }
            return;
        }
        if (row.item.kind === "window") {
            close();
            goToWindow(row.item);
            return;
        }
        // A browser tab: its browser brings it up, then its window takes
        // focus, which the browser can't give itself on Wayland (§8.3).
        if (row.item.kind === "tab") {
            close();
            TabsData.activate(row.item);
            if (row.item.address) {
                if (row.item.restoreTo) {
                    Compositor.moveWindowTo(row.item.address, row.item.restoreTo, "the switcher");
                } else {
                    Compositor.focusWindow(row.item.address, "the switcher");
                }
            }
            return;
        }
        if (row.item.kind === "confirm") {
            const id = asking;
            close();
            if (row.item.id === "anyway") {
                Launcher.run(Session.actionCommand(id, true), null);
            }
            return;
        }
        // Choosing it counts as using it, a blocked power action too: the
        // next opening lists it sooner either way.
        LauncherData.record(Search.rowKey(row));
        if (row.item.kind === "quick" && root.quick(row.item.id).power) {
            checkPower(row.item.id);
            return;
        }
        close();
        if (row.item.kind === "quick") {
            runQuick(row.item.id);
        } else {
            // Ctrl+Enter names the workspace first (SPEC.md §8.2), and the
            // prompt launches with `tide launch --workspace NAME`: the focus
            // guard takes the app's first window there as it opens. From a
            // workspace that asks, Enter asks the same, as `tide launch`
            // hands it over.
            // On Plasma, kstart reads an app's working directory from its
            // entry, but a desktop action runs as a bare command, so it's
            // started from the entry's directory as under tide.
            const command = Search.launchCommand(row.item, root.plasma);
            if (newWorkspace && !root.plasma && Search.opensWindow(row.item)) {
                PromptData.askLaunch(command.slice(2), row.item.workingDirectory ?? "", Search.grantIds(row.item));
            } else {
                Launcher.start(command, root.plasma && row.item.kind === "app" ? "" : row.item.workingDirectory);
            }
        }
    }

    // A power action stays open until logind says whether something blocks
    // it, then asks, naming what's in the way, as the session menu does.
    // One that fails for another reason closes; the failure is logged.
    function checkPower(id) {
        checking = true;
        const token = session;
        Launcher.run(root.quick(id).run, (ok, errors) => {
            if (token !== session || !visible) {
                return;
            }
            checking = false;
            const found = ok ? [] : Session.blockers(errors);
            if (found.length > 0) {
                blocked = found;
                asking = id;
            } else {
                close();
            }
        });
    }

    // What running quick action `id` takes (Search.quickCommand), on
    // Plasma or not, with `context`.
    function quick(id, context) {
        return Search.quickCommand(id, Object.assign({ plasma: root.plasma, tidewm: Compositor.tidewm }, context ?? {}));
    }

    function runQuick(id) {
        const what = root.quick(id);
        if (what.shell === "settings") {
            SettingsData.open(what.page);
        } else if (what.shell === "rename-workspace") {
            if (root.plasma) {
                KWinPromptData.askRename();
            } else {
                PromptData.askRename("");
            }
        } else if (what.shell === "dnd") {
            NotificationData.setDnd(!NotificationData.dnd);
        } else if (what.shell === "dark-style") {
            AppearanceData.flip();
        } else if (what.shell === "keep-awake") {
            KeepAwakeData.toggle();
        } else if (what.shell === "presenter") {
            PresenterData.toggle();
        } else if (what.shell === "reload") {
            Quickshell.reload(false);
        } else if (what.afterClose) {
            pending = id;
            screenshotDelay.restart();
        } else {
            Launcher.run(what.run, null);
        }
    }

    // Long enough for the compositor to unmap the launcher and its backdrop,
    // so a screenshot doesn't catch them, and for focus to go back to the
    // window you were in, which "Screenshot window" takes.
    Timer {
        id: screenshotDelay

        interval: 300
        onTriggered: {
            const id = root.pending;
            root.pending = "";
            if (id === "") {
                return;
            }
            Launcher.run(root.quick(id, {
                window: root.windowAtOpen,
                output: root.outputAtOpen
            }).run, null);
        }
    }

    // A new query preselects its top hit, so a query and Enter runs it;
    // anything else that rebuilds the rows keeps the row you were on.
    onRowsChanged: {
        // Each opening counts as a new query too, so it starts on the top
        // hit whatever was selected when it last closed.
        const key = `${session}\n${tab}\n${asking}\n${query}`;
        const changed = key !== shownFor;
        shownFor = key;
        selected = Search.reselect(selectedKey, rows, changed);
        selectedKey = Search.rowKey(rows[selected]);
        if (changed) {
            list.positionViewAtBeginning();
        }
    }
    onSelectedChanged: selectedKey = Search.rowKey(rows[selected])

    visible: false
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "tide-launcher"
    WlrLayershell.layer: WlrLayer.Overlay
    // Exclusive, so the window under the pointer can't take the keyboard
    // back while it's open (§14.2).
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    // The mock's backdrop: black at 35%.
    color: Qt.rgba(0, 0, 0, 0.35)

    // The tap of Super (SPEC.md §8.2), which conf binds from Hyprland 0.57:
    // the launcher, the switcher on Apps, as Super+Space opens it.
    // Hyprland's alone: on Plasma, setup-kde binds Meta+Space (§8.5).
    LazyLoader {
        active: !root.plasma

        GlobalShortcut {
            appid: "tide"
            name: "launcher"
            description: "Open or close the launcher: the switcher on its Apps tab"
            onPressed: root.toggle("apps")
        }
    }

    // Quickshell scans the desktop entries when DesktopEntries is first
    // used, and hands over the list a pass of the event loop later. This
    // makes that the shell's start, not the first opening, which would read
    // an empty list. A list that arrives while the launcher is open fills it
    // only if it opened with none, so nothing reshuffles under the pointer.
    Connections {
        target: DesktopEntries

        function onApplicationsChanged() {
            if (root.visible && root.apps.length === 0) {
                root.apps = Search.launcherItems(LauncherData.entries(), LauncherData.desktop);
            }
        }
    }

    // The bar's wave logo (SPEC.md §7.1), on the screen it was clicked on.
    // Open on another monitor, on any tab, it moves there on Apps; open on
    // the logo's own, the backdrop takes the tap and closes it.
    Connections {
        target: LauncherData

        function onToggleRequested(onScreen) {
            const next = Switcher.logoTapped(root.visible, root.tab, !!onScreen && root.screen !== onScreen);
            if (next.move) {
                root.close();
            }
            if (next.visible) {
                root.open(next.tab, onScreen);
            } else {
                root.close();
            }
        }
    }

    IpcHandler {
        target: "launcher"

        function toggle(): void {
            root.toggle("apps");
        }
        function open(): void {
            root.open("apps");
        }
        function close(): void {
            root.close();
        }
    }

    // `qs -c tide ipc call switcher toggle attention`, and so on: conf's
    // Super+A. A tab it doesn't have is refused, and says so.
    IpcHandler {
        target: "switcher"

        function toggle(tab: string): string {
            if (!root.tabs.includes(tab)) {
                return `no ${tab} tab; the tabs are ${root.tabs.join(", ")}`;
            }
            root.toggle(tab);
            return "ok";
        }
        function open(tab: string): string {
            if (!root.tabs.includes(tab)) {
                return `no ${tab} tab; the tabs are ${root.tabs.join(", ")}`;
            }
            root.open(tab);
            return "ok";
        }
        function close(): void {
            root.close();
        }
    }

    // `qs -c tide ipc call attention next`: conf's next_attention, which
    // has no key by default (SPEC.md §14.4). It goes to the Attention
    // tab's top row as Enter would, so the next call goes to the next one.
    // With none marked it does nothing, and says so.
    IpcHandler {
        target: "attention"

        function next(): string {
            const item = Switcher.nextAttention(root.allWindows, MarkData.marks, WorkspacesData.muted);
            if (!item) {
                return "no window wants attention";
            }
            root.close();
            root.goToWindow(item, "the next_attention key");
            return "ok";
        }
    }

    // A click on the backdrop closes it; the card takes its own clicks.
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    Rectangle {
        id: card

        x: Math.round((parent.width - width) / 2)
        y: 56
        width: 560
        height: column.implicitHeight + 20
        radius: 12
        color: Theme.surface
        border.color: Theme.edge

        MouseArea {
            anchors.fill: parent
        }

        Column {
            id: column

            x: 10
            y: 10
            width: parent.width - 20

            // The tabs (SPEC.md §8.1): Tab and Shift+Tab move between them,
            // and a click picks one.
            Row {
                spacing: 4
                bottomPadding: 8

                Repeater {
                    model: root.tabs

                    Rectangle {
                        id: tabChip

                        required property string modelData
                        readonly property bool shown: modelData === root.tab

                        width: tabLabel.implicitWidth + 20
                        height: 26
                        radius: 8
                        color: shown ? Theme.accentBg : "transparent"

                        Text {
                            id: tabLabel

                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: Switcher.TAB_NAMES[tabChip.modelData]
                            color: tabChip.shown ? "#ffffff" : Theme.fgDim
                            font.family: Theme.font
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        TapHandler {
                            onTapped: {
                                root.showTab(tabChip.modelData);
                                field.forceActiveFocus();
                            }
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 46
                radius: 12
                color: Theme.surface2

                SymbolicIcon {
                    id: glass

                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: 20
                    implicitHeight: 20
                    name: "system-search-symbolic"
                    color: Theme.fgDim
                }

                TextInput {
                    id: field

                    anchors.left: glass.right
                    anchors.leftMargin: 10
                    anchors.right: count.left
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.fg
                    selectionColor: Theme.accentBg
                    font.family: Theme.font
                    font.pixelSize: 16
                    clip: true
                    // The query stays put while a power action is checked or
                    // asks; Escape cancels it.
                    readOnly: root.checking || root.asking !== ""
                    onTextChanged: root.query = text

                    Keys.onEscapePressed: root.close()
                    Keys.onReturnPressed: event => root.runRow(root.selected, (event.modifiers & Qt.ControlModifier) !== 0)
                    Keys.onEnterPressed: event => root.runRow(root.selected, (event.modifiers & Qt.ControlModifier) !== 0)
                    Keys.onUpPressed: root.selected = Search.moved(root.selected, -1, root.rows.length)
                    Keys.onDownPressed: root.selected = Search.moved(root.selected, 1, root.rows.length)
                    Keys.onPressed: event => {
                        // Tab and Shift+Tab move between the tabs, PgDn and
                        // PgUp through the Apps tab's sections (SPEC.md
                        // §8.1); the field keeps focus rather than passing
                        // it on.
                        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                            if (root.asking === "" && !root.checking) {
                                root.showTab(Switcher.movedTab(root.tab, event.key === Qt.Key_Backtab ? -1 : 1, root.tabs));
                            }
                            event.accepted = true;
                        } else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) {
                            root.selected = Search.nextSection(root.rows, root.selected, event.key === Qt.Key_PageUp ? -1 : 1);
                            event.accepted = true;
                        } else if (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_N) {
                            root.selected = Search.moved(root.selected, 1, root.rows.length);
                            event.accepted = true;
                        } else if (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_P) {
                            root.selected = Search.moved(root.selected, -1, root.rows.length);
                            event.accepted = true;
                        } else if (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_M
                            && (root.tab === "windows" || root.tab === "attention")) {
                            // Mute or unmute the row's app (SPEC.md §8.1, §9).
                            root.toggleMute(root.selected);
                            event.accepted = true;
                        }
                    }

                    Text {
                        visible: field.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: Switcher.PLACEHOLDERS[root.tab]
                        color: Theme.fgFaint
                        font: field.font
                    }
                }

                Text {
                    id: count

                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.query.trim() !== "" && root.asking === ""
                    text: root.rows.length === 1 ? "1 result" : `${root.rows.length} results`
                    color: Theme.fgDim
                    font.family: Theme.font
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }

            Item {
                width: 1
                height: 8
            }

            // What blocks a power action, above its Anyway and Cancel rows.
            Text {
                visible: root.asking !== ""
                width: parent.width
                leftPadding: 10
                rightPadding: 10
                bottomPadding: 4
                wrapMode: Text.WordWrap
                text: Search.blockedHeading(root.asking)
                color: Theme.fg
                font.family: Theme.font
                font.pixelSize: 13
                font.weight: Font.Bold
            }

            Repeater {
                model: root.asking !== "" ? root.blocked : []

                Text {
                    required property string modelData

                    width: column.width
                    leftPadding: 10
                    rightPadding: 10
                    bottomPadding: 4
                    wrapMode: Text.WordWrap
                    // Inhibitor names come from other programs: never markup.
                    textFormat: Text.PlainText
                    text: modelData
                    color: Theme.fgDim
                    font.family: Theme.font
                    font.pixelSize: 13
                }
            }

            // A tab with no rows says why (SPEC.md §8.1).
            Text {
                visible: root.rows.length === 0 && root.asking === "" && text !== ""
                width: parent.width
                leftPadding: 10
                topPadding: 6
                bottomPadding: 6
                textFormat: Text.PlainText
                text: Switcher.emptyText(root.tab, root.query)
                color: Theme.fgDim
                font.family: Theme.font
                font.pixelSize: 13
            }

            // Why no browser tabs are listed, when they aren't (§8.3).
            Text {
                visible: root.tab === "windows" && root.query === "" && text !== ""
                width: parent.width
                leftPadding: 10
                topPadding: 6
                bottomPadding: 6
                textFormat: Text.PlainText
                text: !root.plasma && TabsData.enabled ? Tabs.tabsNote(TabsData.running, TabsData.browsers) : ""
                color: Theme.fgDim
                font.family: Theme.font
                font.pixelSize: 13
            }

            ListView {
                id: list

                width: parent.width
                // About seven rows, as in the mock; more scroll.
                height: Math.min(contentHeight, 8 * 48)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.rows
                currentIndex: root.selected
                highlightMoveDuration: 0

                delegate: Item {
                    id: slot

                    required property var modelData
                    required property int index
                    // The first row of a section carries its heading.
                    readonly property bool heading: Search.startsSection(root.rows, index)

                    width: list.width
                    height: (heading ? 28 : 0) + 48

                    Text {
                        visible: slot.heading
                        height: 28
                        leftPadding: 10
                        topPadding: 12
                        textFormat: Text.PlainText
                        text: (slot.modelData.section ?? "").toUpperCase()
                        color: Theme.fgDim
                        font.family: Theme.font
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.6
                    }

                    Rectangle {
                        id: row

                        readonly property var modelData: slot.modelData
                        readonly property int index: slot.index
                        readonly property bool current: index === root.selected

                        y: slot.heading ? 28 : 0
                        width: slot.width
                        height: 48
                        radius: 10
                        color: current ? Theme.accentBg : hover.hovered ? Theme.surface2 : "transparent"

                        HoverHandler {
                            id: hover
                        }

                        TapHandler {
                            onTapped: root.runRow(row.index)
                        }

                        // Mutes or unmutes the window's app (SPEC.md §9, Muted
                        // apps), shown on the row under the pointer, as
                        // Ctrl+M does on the selected one. It takes its own
                        // click, so the row's tap doesn't run as well.
                        SymbolicIcon {
                            id: mute

                            anchors.right: hint.visible ? hint.left : parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !root.plasma && row.modelData.item.kind === "window" && (hover.hovered || row.modelData.item.muted === true)
                            width: 16
                            height: 16
                            name: row.modelData.item.muted ? "notifications-disabled-symbolic" : "preferences-system-notifications-symbolic"
                            color: row.current ? "#ffffff" : Theme.fgDim

                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -6
                                onClicked: root.toggleMute(row.index)
                            }
                        }

                        // The key that does the same, so the launcher teaches
                        // the bindings.
                        Rectangle {
                            id: hint

                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            visible: (row.modelData.item.hint ?? "") !== ""
                            width: hintText.implicitWidth + 12
                            height: 20
                            radius: 5
                            color: row.current ? Qt.rgba(1, 1, 1, 0.16) : Theme.surface2

                            Text {
                                id: hintText

                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: row.modelData.item.hint ?? ""
                                color: row.current ? Qt.rgba(1, 1, 1, 0.82) : Theme.fgDim
                                font.family: Theme.font
                                font.pixelSize: 11
                            }
                        }

                        // A quick action's (or a confirmation's) symbolic icon,
                        // colored like the bar's;
                        // an app's own icon goes in the same place.
                        SymbolicIcon {
                            anchors.centerIn: icon
                            visible: row.modelData.item.kind === "quick" || row.modelData.item.kind === "confirm"
                            implicitWidth: 22
                            implicitHeight: 22
                            name: visible ? row.modelData.item.icon : ""
                            color: row.current ? "#ffffff" : Theme.fg
                        }

                        IconImage {
                            id: icon

                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            implicitSize: 32
                            // Empty for a quick action, whose box still lays the
                            // row out.
                            // An entry may name its icon by path rather than by theme name.
                            source: row.modelData.item.kind === "quick" || row.modelData.item.kind === "confirm" ? ""
                                // A workspace's or window's icon is its app's, by class.
                                : row.modelData.item.kind === "workspace" || row.modelData.item.kind === "window" || row.modelData.item.kind === "tab"
                                    ? Quickshell.iconPath(DesktopEntries.heuristicLookup(row.modelData.item.icon)?.icon ?? row.modelData.item.icon, "application-x-executable")
                                : Notes.iconFile(row.modelData.item.icon) ?? Quickshell.iconPath(row.modelData.item.icon, "application-x-executable")
                        }

                        Column {
                            anchors.left: icon.right
                            anchors.leftMargin: 12
                            anchors.right: mute.visible ? mute.left : hint.visible ? hint.left : parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                // Built by Search.highlighted, which escapes the
                                // name: desktop entries are never markup.
                                textFormat: Text.StyledText
                                text: Search.highlighted(row.modelData.item.name, row.modelData.positions, row.current ? "#ffffff" : Theme.accent)
                                color: row.current ? "#ffffff" : Theme.fg
                                font.family: Theme.font
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }

                            Text {
                                width: parent.width
                                visible: text !== ""
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: row.modelData.item.sub
                                color: row.current ? Qt.rgba(1, 1, 1, 0.82) : Theme.fgDim
                                font.family: Theme.font
                                font.pixelSize: 12
                            }
                        }
                    }
                }
            }

            Text {
                visible: root.rows.length === 0 && root.asking === "" && Switcher.emptyText(root.tab, root.query) === ""
                width: parent.width
                topPadding: 12
                bottomPadding: 12
                horizontalAlignment: Text.AlignHCenter
                text: "No matches"
                color: Theme.fgDim
                font.family: Theme.font
                font.pixelSize: 13
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.edge
            }

            // The tab's key hints (SPEC.md §8.1), wrapping onto a second
            // line rather than past the card when they don't fit.
            Flow {
                width: parent.width
                topPadding: 10
                leftPadding: 10
                rightPadding: 10
                spacing: 16

                Repeater {
                    model: Switcher.footerKeys(root.tab, root.plasma)

                    Text {
                        required property var modelData

                        textFormat: Text.PlainText
                        text: `${modelData[0]}  ${modelData[1]}`
                        color: Theme.fgDim
                        font.family: Theme.font
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
}
