pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "lib/compositor.mjs" as Comp
import "lib/launch.mjs" as Run
import "lib/mute.mjs" as Mute
import "lib/report.mjs" as Report
import "lib/tidewm.mjs" as Tw
import "lib/workspacenames.mjs" as Names
import "lib/workspacepage.mjs" as Page
import "lib/workspaces.mjs" as Ws
import "lib/writes.mjs" as Writes

// The Workspaces settings (SPEC.md §6.5, §16), from workspaces.json and
// workspaces.local.json (§16.1): the standing workspaces, the first of them
// home, the apps that live on home, and each workspace's own settings.
// What conf's Hyprland config needs of them, home's name, the classes its
// window rules send there, the workspaces that ask for a name and each
// one's pinned apps, is
// written to ~/.config/hypr/tide-workspaces.lua, which hyprland.lua reads
// as it loads, and `hyprctl eval conf_workspaces.reload()` has it read
// again, as the shell starts too. On tidewm, which reads no such file,
// applying it is keeping home, with `persist workspace`; the file is
// still written, for Hyprland's session and tide-tidewm, which starts
// tidewm on home, and the shell is home's apps' rule there, sending their
// windows home as they open (Names.homeAppArrived). A bad file is a notification naming it, once, and the
// last good settings stay; one that can't be written or applied is tried
// again until it is (shell/lib/writes.mjs).
//
// It also keeps home's name: a rename from elsewhere (`hyprctl`, or
// `swaymsg` on tidewm) is undone as it's heard.
Singleton {
    id: root

    // The settings in effect, defaults until the files are read.
    property var settings: Names.DEFAULT_SETTINGS
    readonly property var standing: root.settings.standing
    readonly property string home: Names.homeName(root.settings)
    // Home's workspace ID while it exists, else null (Ws.homeIdAfter).
    // It's kept from the list Hyprland gives too, since a shell started
    // after home was made never hears it made; a rename leaves it, so the
    // rename can be undone.
    property var homeId: null
    readonly property var listedHome: Compositor.workspaces.find(w => w.name === root.home)?.id ?? null

    onListedHomeChanged: {
        if (root.listedHome !== null) {
            root.homeId = root.listedHome;
        }
    }

    // The home tidewm was last told to keep (Comp.tidewmKeepHome), so a
    // new home lets the old one go: at first the one tide-tidewm kept as
    // tidewm started, from the file as the shell finds it, which may be
    // stale (Comp.startedHome); "" on Hyprland.
    property string keptHome: ""
    property bool keptHomeRead: false
    // Old homes to let go on tidewm, which happens once tidewm has listed
    // its workspaces, which may be after the first apply (Comp.tidewmRelease).
    property var oldHomes: []
    readonly property var release: Compositor.tidewm
        ? Comp.tidewmRelease(root.oldHomes, root.home, Compositor.workspaces.map(w => w.name))
        : null

    onReleaseChanged: root.releaseOldHomes()

    function releaseOldHomes() {
        const r = root.release;
        if (r === null || (r.command === null && r.pending.length === root.oldHomes.length)) {
            return;
        }
        root.oldHomes = r.pending;
        if (r.command !== null) {
            const command = ["tide-msg", r.command];
            Launcher.run(command, ok => {
                if (!ok) {
                    console.warn(`tide: ${command.join(" ")} failed, so an old home stays kept until tidewm restarts`);
                }
            });
        }
    }
    property var reports: Report.NOTHING
    property var fileErrors: []
    // Bad entries in `muted`, each dropped alone (Names.checkMuted), and
    // why the last mute couldn't be saved, or "".
    property var warnings: []
    property string saveFailure: ""
    readonly property var muted: root.settings.muted ?? []
    property var target: Writes.TARGET
    // The classes each program in inApps may have, as `tide app-classes`
    // finds them, its launch's grant's: google-calendar's are its Chrome
    // `--app` window's (Names.inAppPatterns). Looked up once a shell.
    property var resolved: ({})
    // The programs being looked up now.
    property var resolving: []
    // The rules last asked for, as text, and what they were made from,
    // and what the rules Hyprland last took were made from: which windows
    // they cover (Names.uncoveredOpened).
    property var wantedRules: ({ text: null, rules: { workspaceApps: [], resolved: {} } })
    property var appliedRules: ({ workspaceApps: [], resolved: {} })
    // The windows that opened while the applied rules didn't cover them,
    // to send to their workspace once rules that do are applied
    // (Names.workspaceAppSweep).
    property var uncovered: Names.NO_UNCOVERED

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || `${Quickshell.env("HOME")}/.config`
    readonly property string dir: `${root.configHome}/tide`

    function stepped(r) {
        root.target = r.state;
        if (r.action?.write !== undefined) {
            const error = written.writeNow(r.action.write);
            root.stepped(Writes.targetWritten(root.target, error === "" ? "" : `${error}; home and its apps' rules stay as they were`));
            return;
        }
        if (r.action?.apply) {
            if (!Compositor.tidewm) {
                applier.createObject(root).running = true;
            } else {
                // tidewm reads no tide-workspaces.lua, so the shell keeps
                // home itself, and is each workspace's apps' rule (rulesApplied).
                const keep = Comp.tidewmKeepHome(root.home);
                if (keep === null) {
                    root.stepped(Writes.targetApplied(root.target, `home's name, ${root.home}, has a " in it, which tidewm's quotes can't hold, so home isn't kept`));
                    return;
                }
                applier.createObject(root, { command: ["tide-msg", keep], tidewm: true, home: root.home }).running = true;
            }
        }
        root.report();
    }

    function report() {
        const failures = [root.target.failure].filter(f => f !== "");
        const errors = root.fileErrors.concat(root.warnings, root.saveFailure !== "" ? [root.saveFailure] : [], failures);
        const v = Report.verdict(root.reports, errors);
        root.reports = v.state;
        root.send(v.send);
        if (failures.length > 0 && !retry.running) {
            retry.start();
        }
    }

    function send(errors) {
        for (const error of errors) {
            Launcher.run(Report.notifyCommand("Workspace settings not applied", error), ok => {
                root.reports = Report.sent(root.reports, error, ok);
                if (!ok) {
                    resend.restart();
                }
            });
        }
    }

    // Reads both settings files and the file hyprland.lua reads, writes
    // and applies the settings when they've changed, and looks up home's
    // programs' classes.
    function load() {
        root.read();
        // However read() ends, home's programs are looked up.
        root.resolve();
    }

    // Asks for the rules the settings and lookups make now.
    function wantRules() {
        const text = Names.workspacesLua(root.settings, root.resolved);
        root.wantedRules = { text: text, rules: { workspaceApps: Names.workspaceStartApps(root.settings), resolved: root.resolved } };
        root.stepped(Writes.wantTarget(root.target, text));
        // On tidewm the shell is the rule, so it's in at once.
        if (Compositor.tidewm) {
            root.rulesApplied(text);
        }
    }

    // Sends the window at `address` to `workspace`, without following it.
    function sendToWorkspace(address, workspace, why) {
        console.log(`tide: sending window ${address}, ${why}, to ${workspace}`);
        Compositor.sendWindowTo(address, workspace, `workspace's apps go there: ${why}`);
    }

    // Hyprland took `text`, or on tidewm the shell did: if it's the rules
    // last asked for, they say which windows are covered now, and the
    // noted windows they cover go to their workspace (Names.workspaceAppSweep).
    function rulesApplied(text) {
        if (text !== root.wantedRules.text) {
            return;
        }
        root.appliedRules = root.wantedRules.rules;
        const windows = Compositor.tidewm
            ? Compositor.windows.map(w => ({ address: w.address, app: w.app, workspace: w.workspaceName }))
            : Hyprland.toplevels.values.map(t => ({
                address: Ws.normalizeAddress(t.address),
                app: t.lastIpcObject?.class || t.wayland?.appId || "",
                workspace: t.workspace?.name ?? ""
            }));
        const r = Names.workspaceAppSweep(root.uncovered, windows, root.appliedRules);
        root.uncovered = r.list;
        for (const m of r.move) {
            root.sendToWorkspace(m.address, m.workspace, "an app that opened before its rule");
        }
    }

    function read() {
        const sharedText = shared.readNow();
        const localText = local.readNow();
        const broken = [shared.broken, local.broken].filter(b => b !== "");
        const result = Names.loadWorkspaceSettings(sharedText, localText, root.settings);
        for (const error of result.errors.concat(result.warnings)) {
            console.warn(`tide: ${error}`);
        }
        root.fileErrors = broken.concat(result.errors);
        root.warnings = result.warnings;
        if (root.fileErrors.length > 0) {
            root.report();
            return;
        }
        if (Names.homeName(result.settings) !== root.home) {
            // Another home: the old one's ID no longer says where it is.
            root.homeId = null;
        }
        root.settings = result.settings;
        if (root.listedHome !== null) {
            root.homeId = root.listedHome;
        }
        const writtenText = written.readNow();
        if (written.broken !== "") {
            root.stepped(Writes.targetUnreadable(root.target, `${written.broken}; home and its apps' rules stay as they were`));
            return;
        }
        if (Compositor.tidewm && !root.keptHomeRead) {
            root.keptHome = Comp.startedHome(writtenText);
            root.keptHomeRead = true;
        }
        // Hyprland outlives the shell, and a shell that died with an apply
        // still to retry left it with the old home and rules, so the first
        // read applies what's wanted, as InputData does: reloading the same
        // rules again changes nothing.
        root.target = Writes.readTarget(root.target, writtenText, null).state;
        root.wantRules();
    }

    // Looks up the classes of each program in inApps or a workspace's
    // pinnedApps not looked up yet; each answer rewrites the rules
    // (Names.workspacesLua).
    function resolve() {
        for (const p of Names.homeAppPrograms(Names.listedApps(root.settings))) {
            if (root.resolved[p.app] !== undefined || root.resolving.includes(p.app)) {
                continue;
            }
            root.resolving = root.resolving.concat([p.app]);
            resolver.createObject(root, { app: p.app, word: p.word }).running = true;
        }
    }

    // `app`'s lookup ended with `classes` (one per line on stdout). A
    // failed one is logged, and the program matches by its name alone.
    function resolvedApp(app, ok, classes, errors) {
        root.resolving = root.resolving.filter(a => a !== app);
        // The tracker has logged why; this says what it costs.
        if (!ok) {
            console.warn(`tide: couldn't find the window classes of ${app}, listed in the Workspaces settings, so only a window named ${app} is taken for it`);
        }
        const next = Object.assign({}, root.resolved);
        next[app] = ok ? classes.split("\n").map(c => c.trim()).filter(c => c !== "") : [];
        root.resolved = next;
        root.wantRules();
    }

    // Mutes or unmutes one app or site (SPEC.md §9, Muted apps): if
    // `isMuted(list)` already, every entry that mutes it goes, else `entry`
    // is added (Mute.toggledMuted). It reads both files first, so it builds
    // on a hand edit made a moment ago, and writes workspaces.local.json
    // atomically (SettingsFile): the shell writes only the .local files
    // (§16.1). Returns why it didn't, or "".
    function toggleMuted(isMuted, entry) {
        root.load();
        if (root.fileErrors.length > 0) {
            return `${root.fileErrors[0]}; not changing muted`;
        }
        const localText = local.readNow();
        const next = Mute.toggledMuted(root.muted, isMuted, entry);
        const result = Names.withMuted(localText, next.list);
        if (result.error) {
            root.saveFailure = `${result.error}; not changing muted`;
        } else {
            const error = local.writeNow(result.text);
            root.saveFailure = error === "" ? "" : `${error}; muted not saved`;
        }
        root.load();
        root.report();
        return root.saveFailure;
    }

    // The Notifications page's muted list (SPEC.md §16): adds an entry as
    // typed, or takes one out, by its place and text (Mute.withMuteAdded,
    // Mute.withMuteRemoved). Each returns why it didn't, or "".
    function addMuted(entry) {
        return root.editMuted(list => Mute.withMuteAdded(list, entry));
    }

    function removeMuted(index, entry) {
        return root.editMuted(list => Mute.withMuteRemoved(list, index, entry));
    }

    // The Workspaces page (SPEC.md §16): adds, moves or takes out an entry
    // of list `key` (standing, inApps or namePatterns), in
    // workspaces.local.json, as Page.editedList makes it. Each returns why
    // it didn't, or "".
    function addItem(key, item) {
        return root.editList(key, list => Page.withItem(list, item));
    }

    function moveItem(key, index, item, step) {
        return root.editList(key, list => Page.movedItem(list, index, item, step));
    }

    function removeItem(key, index, item) {
        return root.editList(key, list => Page.withoutItem(list, index, item));
    }

    // Renames standing workspace `oldName` (at `index` if given) to `newName`,
    // carrying over its workspaceSettings entry and renaming any live workspace
    // (including home and multi-monitor parts). Returns why not, or "".
    function renameStanding(index, oldName, newName) {
        const sharedText = shared.readNow();
        const localText = local.readNow();
        const broken = [shared.broken, local.broken].filter(b => b !== "");
        if (broken.length > 0) {
            return `${broken[0]}; not renaming ${oldName}`;
        }
        const result = Page.renamedStanding(sharedText, localText, index, oldName, newName);
        if (result.error) {
            return `${result.error}; not renaming ${oldName}`;
        }
        if (result.unchanged) {
            return "";
        }
        const liveNames = Ws.workspaceOrder(Compositor.workspaces, root.standing).map(w => w.name);
        const clash = liveNames.find(n => !Names.sameName(n, result.oldName) && Names.sameName(n, result.newName));
        if (clash !== undefined) {
            return `${clash} already exists; not renaming ${oldName}`;
        }
        const heldBy = !Compositor.tidewm ? Ws.addressClash(Compositor.workspaces, result.oldName, result.newName) : null;
        if (heldBy !== null) {
            return `${result.newName} is still held by ${heldBy}; not renaming ${oldName}`;
        }
        const error = local.writeNow(result.text);
        root.saveFailure = error === "" ? "" : `${error}; standing not saved`;
        root.load();
        if (root.saveFailure === "") {
            Compositor.renameNamedWorkspace(result.oldName, result.newName);
        }
        root.report();
        return root.saveFailure;
    }

    // Renames any workspace `from` to `to`: if `from` is a standing workspace,
    // updates its standing entry and workspaceSettings too; otherwise renames
    // the live workspace directly. Returns why not, or "".
    function renameLive(from, to) {
        const at = root.standing.findIndex(n => Names.sameName(n, from));
        if (at >= 0) {
            return root.renameStanding(at, root.standing[at], to);
        }
        const names = Ws.workspaceOrder(Compositor.workspaces, root.standing).map(w => w.name);
        const choice = Names.renameChoice({ names: names, from: from, typed: to });
        if (choice.error) {
            return choice.error;
        }
        if (choice.unchanged) {
            return "";
        }
        const heldBy = !Compositor.tidewm ? Ws.addressClash(Compositor.workspaces, from, choice.name) : null;
        if (heldBy !== null) {
            return `${choice.name} is still held by ${heldBy}`;
        }
        Compositor.renameNamedWorkspace(from, choice.name);
        return "";
    }

    // The Workspaces page's settings for one workspace (SPEC.md §16):
    // its askForName switch, its auto-started apps, and adding or taking
    // out a pinned app, in workspaces.local.json, as Page.editedWorkspace
    // makes it. Each returns why it didn't, or "".
    function setAskForName(name, on) {
        return root.editWorkspace(name, "askForName", w => Page.withAskForName(w, on));
    }

    function addStartApp(name, item) {
        return root.editWorkspace(name, "startApps", w => Page.withStartApp(w, item));
    }

    function removeStartApp(name, index, item) {
        return root.editWorkspace(name, "startApps", w => Page.withoutStartApp(w, index, item));
    }

    function addPinned(name, item) {
        return root.editWorkspace(name, "pinnedApps", w => Page.withPinned(w, item));
    }

    function removePinned(name, index, item) {
        return root.editWorkspace(name, "pinnedApps", w => Page.withoutPinned(w, index, item));
    }

    function editWorkspace(name, field, change) {
        const what = `${name}'s ${field}`;
        const sharedText = shared.readNow();
        const localText = local.readNow();
        const broken = [shared.broken, local.broken].filter(b => b !== "");
        if (broken.length > 0) {
            return `${broken[0]}; not changing ${what}`;
        }
        const result = Page.editedWorkspace(sharedText, localText, name, change);
        if (result.error) {
            return `${result.error}; not changing ${what}`;
        }
        const error = local.writeNow(result.text);
        root.saveFailure = error === "" ? "" : `${error}; ${what} not saved`;
        root.load();
        root.report();
        return root.saveFailure;
    }

    function editList(key, change) {
        const sharedText = shared.readNow();
        const localText = local.readNow();
        const broken = [shared.broken, local.broken].filter(b => b !== "");
        if (broken.length > 0) {
            return `${broken[0]}; not changing ${key}`;
        }
        const result = Page.editedList(sharedText, localText, key, change);
        if (result.error) {
            return `${result.error}; not changing ${key}`;
        }
        const error = local.writeNow(result.text);
        root.saveFailure = error === "" ? "" : `${error}; ${key} not saved`;
        root.load();
        root.report();
        return root.saveFailure;
    }

    // Writes the muted list `change` makes of the one in effect to
    // workspaces.local.json, as toggleMuted does.
    function editMuted(change) {
        root.load();
        if (root.fileErrors.length > 0) {
            return `${root.fileErrors[0]}; not changing muted`;
        }
        const next = change(root.muted);
        if (next.error) {
            return `${next.error}; not changing muted`;
        }
        const result = Names.withMuted(local.readNow(), next.list);
        if (result.error) {
            root.saveFailure = `${result.error}; not changing muted`;
        } else {
            const error = local.writeNow(result.text);
            root.saveFailure = error === "" ? "" : `${error}; muted not saved`;
        }
        root.load();
        root.report();
        return root.saveFailure;
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            // openwindow is ADDRESS,WORKSPACE,CLASS,TITLE; a title may
            // hold commas, a class none.
            if (event.name === "openwindow" || event.name === "closewindow") {
                const fields = String(event.data).split(",");
                const address = Ws.normalizeAddress(fields[0]);
                if (address !== null) {
                    root.uncovered = event.name === "openwindow"
                        ? Names.uncoveredOpened(root.uncovered, address, fields[2] ?? "", root.appliedRules)
                        : Names.uncoveredClosed(root.uncovered, address);
                }
            }
        }
    }

    // tidewm's windows opening and closing (TidewmData.qml): with no window
    // rules there, each configured app's window is sent to its workspace as
    // it opens.
    Connections {
        target: Compositor.tidewm ? TidewmData : null

        function onWindowHeard(data) {
            const e = Tw.homeEvent(data);
            if (e === null) {
                return;
            }
            if (e.change === "close") {
                root.uncovered = Names.uncoveredClosed(root.uncovered, e.address);
                return;
            }
            const r = Names.workspaceAppArrived(root.uncovered, e, root.appliedRules);
            root.uncovered = r.list;
            if (r.moveTo !== null) {
                root.sendToWorkspace(e.address, r.moveTo, "one of its apps");
            }
        }
    }

    // Home made, gone or renamed, on either compositor (Compositor.qml).
    Connections {
        target: Compositor

        function onWorkspaceEvent(event) {
            if (Ws.homeRenamed(root.homeId, event, root.home)) {
                console.log(`tide: workspace ${root.home} was renamed ${event.name}; naming it ${root.home} again`);
                Compositor.renameWorkspace(event.id, event.name, root.home);
            }
            root.homeId = Ws.homeIdAfter(root.homeId, event, root.home);
        }
    }

    SettingsFile {
        id: shared

        path: `${root.dir}/workspaces.json`
        watchChanges: true
        onFileChanged: root.load()
    }

    SettingsFile {
        id: local

        path: `${root.dir}/workspaces.local.json`
        watchChanges: true
        onFileChanged: root.load()
    }

    // What hyprland.lua reads. Written only when it would say something
    // else.
    SettingsFile {
        id: written

        path: `${root.configHome}/hypr/tide-workspaces.lua`
    }

    // `tide app-classes -- APP`, for one of home's programs, tracked as
    // every command the shell runs is (shell/lib/launch.mjs), waiting for
    // its stdout too.
    Component {
        id: resolver

        Process {
            id: look

            // The key the classes are kept under, and the program as
            // written, which is what's looked up.
            property string app
            property string word
            property var tracker: null

            function handle(event) {
                if (tracker.on(event)) {
                    destroy();
                }
            }

            Component.onCompleted: tracker = Run.track(command, (ok, errors, output) => root.resolvedApp(look.app, ok, output, errors), {
                warn: m => console.warn(m),
                log: m => console.log(m)
            }, true)
            command: ["tide", "app-classes", "--", look.word]
            stdout: StdioCollector {
                onStreamFinished: look.handle({ type: "stdout", text: text })
            }
            stderr: StdioCollector {
                onStreamFinished: look.handle({ type: "stderr", text: text })
            }
            onStarted: handle({ type: "started" })
            onRunningChanged: {
                if (!running) {
                    handle({ type: "stopped" });
                }
            }
            onExited: (exitCode, status) => handle({ type: "exited", code: exitCode })
        }
    }

    // Has hyprland.lua take what was written: `hyprctl eval` answers "ok",
    // or why not, on stdout. On tidewm it's `tide-msg` keeping home, which
    // exits 0, or says why not on stderr.
    Component {
        id: applier

        Process {
            id: run

            property bool tidewm: false
            // The home it keeps, on tidewm.
            property string home: ""
            property var state: Run.initial()
            property string reply: ""
            property bool replyRead: false
            property string errors: ""
            property bool errorsRead: false

            function streamed() {
                if (replyRead && errorsRead) {
                    handle({ type: "stderr", text: errors });
                }
            }

            function handle(event) {
                if (state.done) {
                    return;
                }
                state = Run.step(state, event, command);
                if (!state.done) {
                    return;
                }
                let error = "";
                if (!state.started) {
                    console.warn(state.report.message);
                    error = state.report.message.replace(/^tide: /, "");
                } else if (run.tidewm && state.code !== 0) {
                    error = `couldn't keep home, ${run.home}, on tidewm: ${(reply + state.errors).trim()}`;
                    console.warn(`tide: ${error}`);
                } else if (!run.tidewm && (state.code !== 0 || reply.trim() !== "ok")) {
                    // A conf from before named workspaces has no
                    // conf_workspaces.
                    error = `couldn't apply the workspace settings: ${(reply + state.errors).trim()}`;
                    console.warn(`tide: ${error}`);
                } else if (state.report?.level === "log") {
                    console.log(state.report.message);
                }
                if (run.tidewm && error === "") {
                    if (root.keptHome !== "" && root.keptHome !== run.home) {
                        root.oldHomes = root.oldHomes.concat([root.keptHome]);
                    }
                    root.keptHome = run.home;
                }
                const text = root.target.onDisk;
                root.stepped(Writes.targetApplied(root.target, error));
                if (error === "" && !run.tidewm) {
                    root.rulesApplied(text);
                }
                destroy();
            }

            command: ["hyprctl", "eval", "conf_workspaces.reload()"]
            stdout: StdioCollector {
                onStreamFinished: {
                    run.reply = text;
                    run.replyRead = true;
                    run.streamed();
                }
            }
            stderr: StdioCollector {
                onStreamFinished: {
                    run.errors = text;
                    run.errorsRead = true;
                    run.streamed();
                }
            }
            onStarted: handle({ type: "started" })
            onRunningChanged: {
                if (!running) {
                    handle({ type: "stopped" });
                }
            }
            onExited: (code, status) => handle({ type: "exited", code: code })
        }
    }

    Timer {
        id: retry

        interval: 30 * 1000
        onTriggered: root.load()
    }

    Timer {
        id: resend

        interval: 30 * 1000
        onTriggered: {
            const r = Report.retry(root.reports);
            root.reports = r.state;
            root.send(r.send);
        }
    }
}
