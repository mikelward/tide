pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "lib/appearance.mjs" as Appearance
import "lib/launch.mjs" as Run
import "lib/report.mjs" as Report
import "lib/tidewm.mjs" as Tw
import "lib/writes.mjs" as Writes

// Light or dark (SPEC.md §15). The shell owns the schedule: it reads
// appearance.json and appearance.local.json (§16.1), works out which it is
// each minute, and when that changes tells apps through gsettings and the
// shell's own palette (Theme) in place. The launcher's flip
// (`flip`) lasts until the schedule's next change. The settings panel's
// Appearance and Borders pages (§16) change the settings through `set`, in
// appearance.local.json, read and written synchronously
// (SettingsFile.qml). The inactive dim's strength, the corners, the
// border's width and color, which windows cast a shadow and its size reach
// Hyprland as
// LayoutsData's settings do: written to ~/.config/hypr/tide-appearance.lua,
// which conf's hyprland.lua reads, and applied with `hyprctl eval
// conf_appearance.reload()`, tried again until it is (shell/lib/writes.mjs).
// On tidewm (§5.3) it's ~/.config/tidewm/tide-appearance.conf, its
// dim_inactive, default_border, the border's color (client.focused and the
// rest), shadows and shadow_blur_radius, which conf's tidewm config
// includes, and
// `tide-msg reload` has tidewm read it, as InputData's. On tidesway it's
// that file too, which tidesway reads through the same config, so a
// setting unset there leaves none of tidewm's behind, and
// ~/.config/tidewm/tidesway.d/tide-appearance.conf, which tidesway reads
// after the config and tidewm never does, with its corner_radius and its
// floating windows' border: the two as one (Appearance.joinedConfs). There
// a new border width also goes to the windows already open, as tidesway's
// default_border reaches only those opened later. A border's color is
// light's or dark's, so while there's one the file is written again as
// that changes.
Singleton {
    id: root

    // The settings in effect: the last good ones.
    property var settings: Appearance.DEFAULTS
    // appearance.json's own settings, as the last load read them, which the
    // city picker's way back names (Appearance.resetLocation).
    property var sharedSettings: ({})
    property bool loaded: false
    // Where tzdata puts the local zone's main city, from tide-tz (ClockData),
    // or null: sunrise and sunset fall back to it with no location set
    // (§15). Kept as text, so a refresh that finds the same place changes
    // nothing.
    readonly property string placeJson: ClockData.table ? JSON.stringify(ClockData.table.localPlace) : "null"
    readonly property var place: JSON.parse(root.placeJson)
    // The settings with the place filled in, which decide light or dark.
    readonly property var located: Appearance.placed(root.settings, root.place)
    // Whether a load that needs the place still waits for tide-tz, rather
    // than calling sunrise and sunset with no location an error: until
    // tide-tz first answers, or Appearance.PLACE_WAIT_MS without an
    // answer (Appearance.placeAwaited).
    property bool placeAwaited: true
    readonly property var now: Appearance.themeAt(root.located, clock.minute, root.flipOverride)
    readonly property bool dark: root.now.dark
    // When the next change is due as "HH:MM", or "" when the mode is fixed.
    readonly property string until: root.now.next === null ? "" : Appearance.clockTime(root.now.next)
    // The last scheme apps were told, or null before the first time.
    property var told: null
    property var reports: Report.NOTHING
    // Why the panel's last change couldn't be saved, or "".
    property string saveFailure: ""
    // The settings files' errors, as the last load found them.
    property var fileErrors: []
    // The inactive dim's strength in effect, for the page.
    readonly property real dimStrength: Appearance.dimStrength(root.settings)
    // Whether windows' corners are rounded (§6.2), on Hyprland and tidesway.
    readonly property bool roundedCorners: Appearance.roundedCorners(root.settings)
    // How wide a window's border is, in pixels (§6.2); 0 is none.
    readonly property int borderWidth: Appearance.borderWidth(root.settings)
    // Which windows cast a shadow (Appearance.SHADOWS), and how far it
    // reaches, in pixels.
    readonly property string shadows: Appearance.shadows(root.settings)
    readonly property int shadowSize: Appearance.shadowSize(root.settings)
    // Whether the bar runs along the bottom edge (SPEC.md §7.1), which the
    // Bar page's Position row changes live.
    readonly property bool barAtBottom: Appearance.barAtBottom(root.settings)
    // The file hyprland.lua reads, written and applied (shell/lib/writes.mjs).
    property var target: Writes.TARGET

    // A config reload keeps a flip, so reloading the shell doesn't undo it.
    // Kept as JSON text: PersistentProperties copies each
    // property from the old engine's object to the new one's, and a JS
    // object can't cross engines (Qt: "JSValue can't be reassigned to
    // another engine"), so it read undefined after a reload.
    PersistentProperties {
        id: flipped

        reloadableId: "tide-appearance"

        property string overrideJson: "null"
    }

    // The flip in effect (Appearance.flip), or null.
    readonly property var flipOverride: JSON.parse(flipped.overrideJson)

    function flip() {
        flipped.overrideJson = JSON.stringify(Appearance.flip(root.located, Date.now(), root.flipOverride));
    }

    // A flip that has run out is dropped, so it can't come back if the
    // settings return to what it was made under.
    onNowChanged: {
        if (root.flipOverride !== null && root.now.override === null) {
            flipped.overrideJson = "null";
        }
    }

    // Logged, so the journal shows how soon after a wake it came.
    onDarkChanged: {
        console.log(`tide: switching to ${root.dark ? "dark" : "light"}`);
        root.tell();
        // A border's color follows. Only settings every file agrees on
        // reach the compositor, as in load.
        if (root.loaded && root.fileErrors.length === 0) {
            root.writeDim();
        }
    }
    onLoadedChanged: root.tell()

    // Tells apps (Appearance.schemeCommands), once the settings are read so
    // a login doesn't flash the defaults' scheme first, then runs the
    // user's hook (Appearance.hookCommand). The commands run one after
    // another, so the hook reads the scheme as set, and one run at a time
    // (Appearance.tellNext), so an older run can't finish last. A failure
    // is logged by Launcher, the rest still run, and it's tried again at
    // the next change.
    property var telling: Appearance.TELL_IDLE

    function tell() {
        if (!root.loaded || root.told === root.dark) {
            return;
        }
        root.told = root.dark;
        root.tellStep("change");
    }

    function tellStep(event) {
        const r = Appearance.tellNext(root.telling, event);
        root.telling = r.state;
        if (r.start) {
            root.runInOrder(Appearance.schemeCommands(root.dark).concat([Appearance.hookCommand(root.dir)]));
        }
    }

    function runInOrder(commands) {
        if (commands.length === 0) {
            root.tellStep("done");
            return;
        }
        Launcher.run(commands[0], () => root.runInOrder(commands.slice(1)));
    }

    // Anything else that sets the color scheme is put back at once, so apps
    // can't disagree with the shell until its next change. The shell's own writes come back
    // here too, and match.
    function heard(line) {
        const dark = Appearance.schemeIsDark(line);
        if (dark !== null && root.told !== null && dark !== root.dark) {
            console.log(`tide: color-scheme was set to ${dark ? "dark" : "light"} elsewhere; setting it back`);
            root.told = null;
            root.tell();
        }
    }

    Process {
        command: ["gsettings", "monitor", "org.gnome.desktop.interface", "color-scheme"]
        running: true
        stdout: SplitParser {
            onRead: data => root.heard(data)
        }
        onExited: (code, status) => {
            console.warn(`tide: gsettings monitor exited ${code}; a color scheme set elsewhere stays until the shell's next change`);
        }
    }

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || `${Quickshell.env("HOME")}/.config`
    readonly property string dir: `${root.configHome}/tide`

    function textOf(file) {
        // A missing file is the defaults' cue, not an error.
        return file.loaded && file.broken === "" ? file.text() : null;
    }

    function load() {
        // Both files' first loads are in before anything is decided, so the
        // shared settings can't show before the local ones replace them.
        if (!shared.settled || !local.settled) {
            return;
        }
        const broken = [shared.broken, local.broken].filter(b => b !== "");
        const result = Appearance.loadAppearance(shared.broken ? null : textOf(shared), local.broken ? null : textOf(local), root.settings, root.place);
        if (result.needsPlace && root.place === null && root.placeAwaited) {
            // The rest of the settings, the bar's among them, apply now;
            // only light or dark waits. onPlaceChanged, or placeWait,
            // loads again.
            if (broken.length === 0) {
                root.settings = result.settings;
            }
            return;
        }
        const errors = broken.concat(result.errors);
        for (const error of errors) {
            console.warn(`tide: ${error}`);
        }
        // A file that can't be read keeps the last good settings, rather
        // than being taken for missing.
        if (broken.length === 0) {
            root.settings = result.settings;
            const sharedText = textOf(shared);
            root.sharedSettings = sharedText === null ? {} : (Appearance.parseAppearance(sharedText).settings ?? {});
        }
        root.loaded = true;
        root.fileErrors = errors;
        // Only settings every file agrees on reach Hyprland.
        if (errors.length === 0) {
            root.writeDim();
        }
        root.report();
    }

    // Writes what Hyprland is to have and applies it, when it's changed.
    function writeDim() {
        const tidewmText = written.readNow();
        const ownText = Compositor.tidesway ? tideswayWritten.readNow() : null;
        const broken = [written.broken, Compositor.tidesway ? tideswayWritten.broken : ""].filter(b => b !== "");
        if (broken.length > 0) {
            // Unreadable, it isn't written over either; it's read again on
            // the retry.
            root.stepped(Writes.targetUnreadable(root.target, `${broken[0]}; the dim keeps its strength`));
            return;
        }
        const writtenText = Compositor.tidesway ? Appearance.joinedConfs(tidewmText, ownText) : tidewmText;
        // Applied as the shell starts even unchanged on Hyprland: a shell
        // that died with an apply still to retry would otherwise leave it
        // unapplied, and setting the same strength again changes nothing.
        // tidewm's reload starts every output and device over, so a shell
        // start leaves tidewm with what this session's record says it read
        // (AppliedRecord), as InputData's.
        root.target = Compositor.tidewm
            ? Writes.readTarget(root.target, writtenText, root.target.known ? writtenText : applied.firstApplied(writtenText, root.target.failure)).state
            : Writes.readTarget(root.target, writtenText, null).state;
        root.stepped(Writes.wantTarget(root.target, root.wanted()));
    }

    // What the file should say: on tidesway, tidewm's and its own as one.
    function wanted() {
        if (Compositor.tidesway) {
            return Appearance.joinedConfs(Appearance.appearanceConf(root.settings, root.dark), Appearance.tideswayConf(root.settings));
        }
        return Compositor.tidewm ? Appearance.appearanceConf(root.settings, root.dark) : Appearance.appearanceLua(root.settings, root.dark);
    }

    // Writes `text`, what wanted() says, returning why it couldn't, or "":
    // on tidesway, tidewm's file, then tidesway's own. One that fails
    // leaves the target as it was, so both are written again on the retry.
    function writeText(text) {
        if (!Compositor.tidesway) {
            return written.writeNow(text);
        }
        const texts = Appearance.splitConfs(text);
        const error = written.writeNow(texts[0]);
        return error !== "" ? error : tideswayWritten.writeNow(texts[1]);
    }

    // tidesway read `after` in place of `before`: windows already open
    // get the border width new ones now would (Appearance.newBorder), all
    // but one drawing its own decorations (Tw.borderCommand). One that
    // can't be told keeps its border until it's closed.
    function borderOpenWindows(before, after) {
        const width = Appearance.newBorder(before, after);
        if (width === null) {
            return;
        }
        const command = Tw.borderCommand(TidewmData.state.list, width);
        if (command === "") {
            return;
        }
        console.log(`tide: giving the open windows a ${width} px border`);
        Launcher.run(["tide-msg", command], ok => {
            if (!ok) {
                console.warn(`tide: couldn't give the open windows a ${width} px border; they keep theirs until they're closed`);
            }
        });
    }

    function stepped(r) {
        root.target = r.state;
        if (r.action?.write !== undefined) {
            const error = root.writeText(r.action.write);
            root.stepped(Writes.targetWritten(root.target, error === "" ? "" : `${error}; the dim keeps its strength`));
            return;
        }
        if (r.action?.apply) {
            applier.createObject(root).running = true;
        }
        root.report();
    }

    // Every error there is now: the files', a change that couldn't be
    // saved, and a dim that hasn't reached Hyprland. Each is a
    // notification once; the dim is tried again until it does.
    function report() {
        const failures = [root.target.failure].filter(f => f !== "");
        const errors = root.fileErrors.concat(root.saveFailure !== "" ? [root.saveFailure] : [], failures);
        const v = Report.verdict(root.reports, errors);
        root.reports = v.state;
        root.send(v.send);
        if (failures.length > 0 && !retry.running) {
            retry.start();
        }
    }

    // Sets one setting, in appearance.local.json: the settings panel writes
    // only the .local files (§16.1). The files as they are now, not as they
    // last loaded, so a hand edit made a moment ago is built on, and one
    // that doesn't parse is left as it is. Returns why it didn't, or "".
    function set(key, value) {
        return root.change(key, (localText, sharedText) => Appearance.withSetting(localText, key, value, sharedText, root.place));
    }

    // Sets the city picker's choice, {label, latitude, longitude}, or with
    // null goes back to the time zone's city (§16). Returns why not, or "".
    function setLocation(city) {
        return root.change("the location", (localText, sharedText) => Appearance.withLocation(localText, city, sharedText, root.place));
    }

    // Writes what `edit` makes of the files' texts, as `set` does.
    function change(what, edit) {
        const sharedText = sharedNow.readNow();
        const localText = localNow.readNow();
        const broken = [sharedNow.broken, localNow.broken].filter(b => b !== "");
        if (broken.length > 0) {
            return `${broken[0]}; not changing ${what}`;
        }
        const result = edit(localText, sharedText);
        if (result.error) {
            return `${result.error}; not changing ${what}`;
        }
        const error = localNow.writeNow(result.text);
        root.saveFailure = error === "" ? "" : `${error}; appearance setting not saved`;
        if (error !== "") {
            console.warn(`tide: ${root.saveFailure}`);
        }
        // The shell's reader, now rather than when its watch fires: its load
        // reports a save failure, or that it's gone.
        local.reload();
        return root.saveFailure;
    }

    // A bad file is a notification naming it and the line (SPEC.md §16.1),
    // once; one that fails to send (at login, before the notification
    // server is up) is sent again by `resend`.
    function send(errors) {
        for (const error of errors) {
            Launcher.run(Report.notifyCommand("Theme not updated", error), ok => {
                root.reports = Report.sent(root.reports, error, ok);
                if (!ok) {
                    resend.restart();
                }
            });
        }
    }

    FileView {
        id: shared

        // Why it can't be read, or "" when it can (or doesn't exist).
        property string broken: ""
        // Whether its first load has finished, either way.
        property bool settled: false

        path: `${root.dir}/appearance.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            broken = "";
            settled = true;
            root.load();
        }
        onLoadFailed: error => {
            settled = true;
            broken = error === FileViewError.FileNotFound ? "" : `${path}: ${FileViewError.toString(error)}`;
            root.load();
        }
    }

    FileView {
        id: local

        // Why it can't be read, or "" when it can (or doesn't exist).
        property string broken: ""
        // Whether its first load has finished, either way.
        property bool settled: false

        path: `${root.dir}/appearance.local.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            broken = "";
            settled = true;
            root.load();
        }
        onLoadFailed: error => {
            settled = true;
            broken = error === FileViewError.FileNotFound ? "" : `${path}: ${FileViewError.toString(error)}`;
            root.load();
        }
    }

    // The files again, for the Appearance page's changes: read and written as
    // they're needed, synchronously (SettingsFile.qml), so a change builds on
    // the file as it is.
    SettingsFile {
        id: sharedNow

        path: shared.path
    }

    SettingsFile {
        id: localNow

        path: local.path
    }

    // What hyprland.lua reads, or on tidewm and tidesway what its config
    // includes. Written only when it would say something else.
    SettingsFile {
        id: written

        path: Compositor.tidewm ? `${root.configHome}/tidewm/tide-appearance.conf` : `${root.configHome}/hypr/tide-appearance.lua`
    }

    // On tidesway, what it alone reads, after the config, as it holds lines
    // tidewm would fail on.
    SettingsFile {
        id: tideswayWritten

        path: `${root.configHome}/tidewm/tidesway.d/tide-appearance.conf`
    }

    // This session's record of what tidewm last read.
    AppliedRecord {
        id: applied

        name: "tide-appearance-tidewm-applied"
        unsure: "reloading tidewm to be sure it has the dim strength"
        again: "tidewm may be reloaded again to be sure it has the dim strength"
    }

    // Has hyprland.lua take what was written, as LayoutsData's applier:
    // `hyprctl eval` answers "ok", or why not, on stdout. On tidewm,
    // `tide-msg reload` exits 0, or says why not on stderr.
    Component {
        id: applier

        Process {
            id: run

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
                let deferred = false;
                if (!state.started) {
                    console.warn(state.report.message);
                    error = state.report.message.replace(/^tide: /, "");
                } else if (Writes.applyDeferred(Compositor.tidewm, state.code)) {
                    // tide-msg left an older tidewm as it is (--if-current):
                    // the file is for the tidewm the next login runs.
                    deferred = true;
                    console.log(`tide: the dim strength waits for the next login: ${state.errors.trim()}`);
                } else if (state.code !== 0 || (!Compositor.tidewm && reply.trim() !== "ok")) {
                    // A hyprland.lua from before conf_appearance, say.
                    error = `couldn't apply the dim strength: ${(reply + state.errors).trim()}`;
                    console.warn(`tide: ${error}`);
                } else if (state.report?.level === "log") {
                    console.log(state.report.message);
                }
                // tidewm read its config again, or is older than the one installed:
                // its errors, or the bar's warning, may have changed.
                ConfigErrorsData.reloaded();
                const before = root.target.applied;
                const done = Writes.targetApplied(root.target, error);
                if (Compositor.tidewm && error === "" && !deferred) {
                    applied.record(Writes.recordOf(done.state.applied));
                    if (Compositor.tidesway) {
                        root.borderOpenWindows(before, done.state.applied);
                    }
                }
                root.stepped(done);
                destroy();
            }

            command: Compositor.tidewm ? ["tide-msg", "--if-current", "reload"] : ["hyprctl", "eval", "conf_appearance.reload()"]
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

    onPlaceJsonChanged: {
        root.placeAwaited = false;
        root.load();
    }

    // tide-tz's first answer ends the wait, with the place or without one.
    Connections {
        target: ClockData

        function onTableChanged() {
            if (root.placeAwaited && !Appearance.placeAwaited(ClockData.table !== null, 0)) {
                root.placeAwaited = false;
                root.load();
            }
        }
    }

    // tide-tz answers in moments, but at a login it can take longer, and a
    // run that fails is tried again a minute later (ClockData.retry). One
    // that never answers (not installed, say) leaves sunrise and sunset
    // needing a location typed.
    Timer {
        id: placeWait

        interval: Appearance.PLACE_WAIT_MS
        running: true
        onTriggered: {
            if (root.placeAwaited) {
                root.placeAwaited = false;
                root.load();
            }
        }
    }

    // A dim that couldn't be written or applied, tried again: load reads
    // the settings afresh and carries on from there.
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

    // Each minute, and at once after a suspend: the schedule is read
    // against the wall clock, so a change missed while asleep shows on
    // waking.
    WallClock {
        id: clock

        onJumped: console.log(`tide: the clock caught up; it is ${root.dark ? "dark" : "light"}`)

        // Fall back to Date.now() if read before date initializes during a
        // reload: undefined would warn, and 0 would theme for 1970.
        readonly property real minute: date ? date.getTime() : Date.now()
    }
}
