// Qt picks an icon theme only for a desktop it knows, and the greeter runs
// in none: without this, no theme icon loads, so symbolic icons are blank.
// Quickshell reads pragmas only above the first import (SPEC.md §15).
//@ pragma IconTheme Adwaita
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "lib/compositor.mjs" as Comp
import "lib/greeter.mjs" as Greeter
import "lib/lock.mjs" as Lock

// The tide greeter (SPEC.md §11): the lock's face (LockFace.qml) in its
// login mode, on every monitor, logging in through greetd. greetd runs
// `tide-greeter`, which runs Hyprland with greeter/hyprland.lua, which runs
// this as `qs -p .../greeter.qml`. Once greetd has the session to start,
// Quickshell exits, Hyprland exits after it, and greetd starts the session.
//
// The password goes through the lock's state machine (shell/lib/lock.mjs),
// with greetd in PAM's place: Enter opens a greetd session for the chosen
// user, greetd's prompts take the field, and its verdict ends the attempt.
ShellRoot {
    id: root

    property var face: Lock.INITIAL
    // Which compositor runs the greeter: tidewm where tide-greeter found it,
    // else Hyprland.
    readonly property bool tidewm: Comp.isTidewm(Quickshell.env("XDG_CURRENT_DESKTOP"))
    // On tidewm, the tide-msg setup checked, beside tide-greeter, which
    // names it here, not whichever is first on PATH.
    readonly property string msg: Quickshell.env("TIDE_GREETER_MSG") || "tide-msg"

    // The choices: the people who can log in (getent passwd, within
    // login.defs' range), the sessions (LISTING_SCRIPT) and what was
    // chosen last time. Each is picked once all four are read, unless
    // someone picked first.
    property string passwd: ""
    property string loginDefs: ""
    readonly property var users: Greeter.parseUsers(root.passwd, Greeter.uidRange(root.loginDefs))
    property var sessions: []
    property var remembered: ({ user: "", session: "" })
    property int pending: 4
    property bool userChosen: false
    property bool sessionChosen: false
    property string user: ""
    property string session: ""
    readonly property var chosen: root.sessions.find(s => s.id === root.session) ?? null
    readonly property string userLabel: root.users.find(u => u.name === root.user)?.label ?? root.user

    property string hostnameText: ""
    readonly property string hostname: Lock.shortHostname(root.hostnameText, root.user)

    // Where the last login is remembered: the greeter user's state
    // directory, which greetd's greeter session has as its home.
    readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`) + "/tide-greeter"

    // An Enter pressed before they're all read waits for them.
    property bool startWhenRead: false

    function read() {
        root.pending -= 1;
        // Picked once: a file read again later changes nothing.
        if (root.pending !== 0) {
            return;
        }
        if (!root.userChosen) {
            root.user = Greeter.pickUser(root.users, root.remembered.user);
        }
        if (!root.sessionChosen) {
            root.session = Greeter.pickSession(root.sessions, root.remembered.session);
        }
        if (root.startWhenRead) {
            root.startWhenRead = false;
            root.start();
        }
    }

    // Every key and greetd event goes through here, so the field changes on
    // the frame the key is pressed and nothing waits on greetd to draw.
    function dispatch(event) {
        if (!Greeter.takes(root.face, event)) {
            return;
        }
        if (event.type === "done" && event.result !== "success") {
            keymap.refresh();
        }
        const r = Lock.next(root.face, event);
        root.face = r.state;
        for (const action of r.actions) {
            if (action.type === "start") {
                // Later, not now: start can report a failure through
                // dispatch, which mustn't run inside this one.
                Qt.callLater(root.start);
            } else if (action.type === "respond") {
                greetd.respond(action.text);
            }
        }
    }

    function start() {
        if (root.pending > 0) {
            root.startWhenRead = true;
        } else if (!greetd.available) {
            root.dispatch({ type: "failed", detail: "greetd isn't running" });
        } else if (root.user === "") {
            root.dispatch({ type: "failed", detail: "no user to log in as" });
        } else {
            greetd.createSession(root.user);
        }
    }

    // The password was taken: remember the choice, then hand greetd the
    // session. The write blocks, since Quickshell exits once greetd has it.
    function launch() {
        const session = root.chosen;
        if (session === null) {
            greetd.cancelSession();
            root.face = Greeter.greetdError(root.face, "no session to start", "");
            return;
        }
        remember.setText(Greeter.serializeRemembered(root.user, session.id));
        greetd.launch([session.command], session.env);
    }

    // Another user: whatever greetd was doing for the last one stops, and
    // the field starts over. Not once the session is starting
    // (Greeter.canPickUser), which the face shows by disabling the picker.
    function pickUser(name) {
        if (!Greeter.canPickUser(root.face)) {
            return;
        }
        root.userChosen = true;
        if (name === root.user) {
            return;
        }
        greetd.cancelSession();
        root.user = name;
        root.face = Lock.INITIAL;
    }

    function pickSession(id) {
        root.sessionChosen = true;
        root.session = id;
    }

    // greetd, through tide-greetd (GreetdClient.qml).
    GreetdClient {
        id: greetd
    }

    Connections {
        target: greetd

        function onAuthMessage(message, error, responseRequired, echoResponse) {
            if (Greeter.inConversation(root.face)) {
                root.dispatch({
                    type: "pam",
                    text: message,
                    isError: error,
                    responseRequired: responseRequired,
                    echo: responseRequired && echoResponse,
                });
            }
        }
        function onAuthFailure(message) {
            if (Greeter.inConversation(root.face)) {
                root.dispatch(Greeter.authFailureEvent(message));
            }
        }
        function onReadyToLaunch() {
            if (!Greeter.inConversation(root.face)) {
                // A login for a user since replaced: drop it.
                greetd.cancelSession();
                return;
            }
            root.dispatch({ type: "done", result: "success" });
            root.launch();
        }
        function onError(error) {
            console.warn(`tide-greeter: greetd: ${error}`);
            root.face = Greeter.greetdError(root.face, error, root.chosen?.name ?? "");
        }
    }

    // Restart and Shut down (LockPower.qml).
    LockPower {
        id: powerActions
    }

    // The keyboard's layout, named under the field (LockKeymap.qml).
    LockKeymap {
        id: keymap
        name: "tide-greeter"
        msg: root.msg
    }

    // Whether Caps Lock is on, for "Caps Lock is on" under the field
    // (LockCapsLock.qml).
    LockCapsLock {
        id: capsLockLight
        name: "tide-greeter"
    }

    // Whether there's a keyboard to type with, for the field's focus
    // (LockKeyboards.qml); the layout and Caps Lock are read again as one
    // comes or goes.
    LockKeyboards {
        id: keyboards
        name: "tide-greeter"

        onCountChanged: {
            keymap.refresh();
            capsLockLight.refresh();
        }
    }

    // A read's output counts once its stream ends, which a started command
    // always reaches. Quickshell reports a command that can't start only by
    // stopping without `started` (shell/lib/launch.mjs), and that read is
    // over too, with nothing.
    Process {
        property bool started: false

        command: ["getent", "passwd"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                root.passwd = text;
                root.read();
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (text.trim() !== "") {
                    console.warn(`tide-greeter: getent passwd: ${text.trim()}`);
                }
            }
        }
        onStarted: started = true
        onExited: (code, status) => {
            started = true;
            if (code !== 0) {
                console.warn(`tide-greeter: getent passwd exited ${code}`);
            }
        }
        onRunningChanged: {
            if (!running && !started) {
                console.warn("tide-greeter: couldn't start getent; no users to pick");
                root.read();
            }
        }
    }

    // UID_MIN and UID_MAX; without the file, login.defs' own defaults.
    FileView {
        path: "/etc/login.defs"
        printErrors: false
        onLoaded: {
            root.loginDefs = text();
            root.read();
        }
        onLoadFailed: error => {
            if (error !== FileViewError.FileNotFound) {
                console.warn(`tide-greeter: ${path}: ${FileViewError.toString(error)}; the users are UIDs 1000 to 60000`);
            }
            root.read();
        }
    }

    Process {
        property bool started: false

        command: ["sh", "-c", Greeter.LISTING_SCRIPT]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                root.sessions = Greeter.sessionList(Greeter.parseListing(text));
                root.read();
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (text.trim() !== "") {
                    console.warn(`tide-greeter: reading the sessions: ${text.trim()}`);
                }
            }
        }
        onStarted: started = true
        onExited: (code, status) => {
            started = true;
            if (code !== 0) {
                console.warn(`tide-greeter: reading the sessions exited ${code}`);
            }
        }
        onRunningChanged: {
            if (!running && !started) {
                console.warn("tide-greeter: couldn't start sh to read the sessions; only the shell is offered");
                root.sessions = Greeter.sessionList([]);
                root.read();
            }
        }
    }

    // The look of the user picked (SPEC.md §11), from the folder their
    // shell keeps it in (LookData.qml).
    LookData {
        id: lookData
        user: root.user
        name: "tide-greeter"
    }
    readonly property var shown: lookData.shown

    FileView {
        id: remember

        path: `${root.stateDir}/last.json`
        printErrors: false
        atomicWrites: true
        blockWrites: true
        onLoaded: {
            root.remembered = Greeter.parseRemembered(text());
            root.read();
        }
        onLoadFailed: error => {
            if (error !== FileViewError.FileNotFound) {
                console.warn(`tide-greeter: ${path}: ${FileViewError.toString(error)}; nothing is preselected`);
            }
            root.read();
        }
        onSaveFailed: error => console.warn(`tide-greeter: ${path}: ${FileViewError.toString(error)}; this login won't be preselected next time`)
    }

    // No one at the greeter (SPEC.md §11): the screensaver face, then the
    // displays off, as an idle lock goes. Hyprland turns the displays back
    // on at a key or a move (greeter/hyprland.lua); this does at any other
    // input too, and the face wakes from the screensaver as the lock's does.
    IdleMonitor {
        timeout: Greeter.SAVER_AFTER
        onIsIdleChanged: {
            if (isIdle) {
                root.dispatch({ type: "screensaver" });
            }
        }
    }
    IdleMonitor {
        timeout: Greeter.DISPLAYS_OFF_AFTER
        onIsIdleChanged: displays.next({ type: "idle", idle: isIdle })
    }

    Process {
        id: displays

        property var power: Greeter.DISPLAYS_INITIAL
        // The call to make once none is running: true or false to turn the
        // displays on or off, or null for none.
        property var pending: null
        // Quickshell reports a command that can't start only by stopping
        // without `started` (shell/lib/launch.mjs).
        property bool started: false
        property bool ok: false

        function next(event) {
            const r = Greeter.displaysNext(displays.power, event);
            displays.power = r.state;
            if (r.send !== null) {
                displays.pending = r.send;
                displays.launch();
            }
        }

        // Starts the pending call, unless the last one still counts as
        // running: then it starts once that one stops (onRunningChanged),
        // since starting it again before then would do nothing.
        function launch() {
            if (displays.running || displays.pending === null) {
                return;
            }
            displays.command = Greeter.displaysCommand(displays.pending, root.tidewm, root.msg);
            displays.pending = null;
            displays.started = false;
            displays.ok = false;
            displays.running = true;
        }

        onStarted: started = true
        onExited: (code, status) => {
            started = true;
            if (code !== 0) {
                console.warn(`tide-greeter: ${displays.command[0]}, turning the displays on or off, exited ${code}`);
            }
            ok = code === 0;
        }
        // Each call ends here, whether or not it started.
        onRunningChanged: {
            if (running) {
                return;
            }
            if (!started) {
                console.warn(`tide-greeter: couldn't start ${displays.command[0]} to turn the displays on or off`);
            }
            displays.next({ type: "done", ok: started && ok });
        }
    }

    // The kernel's hostname, read once; the face shows the short form.
    FileView {
        path: "/proc/sys/kernel/hostname"
        onLoaded: root.hostnameText = text()
    }

    // The greeter is on screen: a file in greetd's user's runtime directory,
    // which setup --splash watches to end the boot splash (SPEC.md §5.3).
    // Without it, the splash ends at its timeout instead.
    Process {
        id: shownMark

        command: ["sh", "-c", ': >"${XDG_RUNTIME_DIR:?}/tide-greeter-shown"']
        onExited: (code, status) => {
            if (code !== 0) {
                console.warn(`tide-greeter: couldn't note that the greeter is on screen (exit ${code}); the boot splash ends at its timeout`);
            }
        }
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            required property var modelData

            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "tide-greeter"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
            color: "#000000"
            onBackingWindowVisibleChanged: if (backingWindowVisible) shownMark.running = true

            LockFace {
                anchors.fill: parent
                mode: "login"
                lockState: root.face
                hostname: root.hostname
                user: root.userLabel
                dark: root.shown?.dark ?? true
                wallpaper: root.shown?.path ?? ""
                wallpaperColor: root.shown?.color ?? ""
                wallpaperPosition: root.shown?.position ?? "fill"
                status: Greeter.statusText(root.face, root.chosen?.name ?? "", Lock.statusLine(root.face, keyboards.present).text)
                powerMessage: powerActions.message
                powerBusy: powerActions.busy
                layout: keymap.layoutName
                keyboard: keyboards.present
                capsLock: capsLockLight.on
                onCapsLockPressed: capsLockLight.refresh()
                onKeyPressed: keyboards.keyPressed()
                users: root.users
                userName: root.user
                userPickable: Greeter.canPickUser(root.face)
                sessions: root.sessions
                sessionId: root.session
                onEvent: event => root.dispatch(event)
                onPower: id => powerActions.press(id)
                onPickUser: name => root.pickUser(name)
                onPickSession: id => root.pickSession(id)
            }
        }
    }
}
