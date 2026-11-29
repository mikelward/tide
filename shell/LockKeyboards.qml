import QtQuick
import Quickshell
import Quickshell.Io
import "lib/lock.mjs" as Lock

// Whether there's a keyboard to type with, for the password field's focus
// on the login and lock faces (Lock.keyboardsNext): `tide keyboards` at
// start, and again on each input device udev adds or removes, which
// `udevadm monitor` reports. A monitor's KVM switching its USB keyboard
// to this machine or away is one. So is a battery changing: a wireless
// keyboard's says when it falls asleep or wakes. It's counted again when
// the laptop's lid opens or closes too, as logind says (Sleep.qml): behind
// a closed lid the built-in keyboard isn't one. While it can't be told, there counts
// as one, so the field shows its focus as it did before. A key pressed on
// the face (keyPressed) proves one whatever the count says, until a device
// goes and a count after it finds none (Lock.keyboardsNext).
Scope {
    id: root

    // Names the process in its warnings.
    property string name: "tide-lock"
    readonly property bool present: Lock.hasKeyboard(current)
    // How many, null while unknown: the lock and the greeter read the
    // layout again when it changes, so a keyboard that went takes its
    // layout's name with it.
    readonly property var count: current.count

    property var current: Lock.KEYBOARDS_INITIAL

    function refresh() {
        root.keyboardsEvent({ type: "refresh", cue: "" });
    }

    // A key reached the face, so there's a keyboard to type with, even
    // one keyd retypes or whose battery hasn't said it's connected yet.
    function keyPressed() {
        root.keyboardsEvent({ type: "key" });
    }

    function keyboardsEvent(event) {
        const r = Lock.keyboardsNext(root.current, event);
        const line = Lock.keyboardsKeyLog(root.current, r.state);
        if (line !== null) {
            console.log(`${root.name}: ${line}`);
        }
        root.current = r.state;
        if (r.query) {
            names.lookUp();
        }
    }

    Connections {
        target: Sleep

        function onLidMoved() {
            root.keyboardsEvent({ type: "lid" });
        }
    }

    Process {
        id: names

        // Quickshell reports a command that can't start (no tide on PATH)
        // only by stopping without `started` (shell/lib/launch.mjs).
        property bool started: false
        property bool streamDone: false
        property bool answered: false
        property string pendingOut: ""
        property int lastCode: -1
        // The last list logged, so only a change is.
        property var lastNames: null

        function lookUp() {
            started = false;
            streamDone = false;
            answered = false;
            pendingOut = "";
            lastCode = -1;
            running = true;
        }

        function finish() {
            if (running || answered || (started && !streamDone)) {
                return;
            }
            answered = true;
            const answer = started && lastCode === 0 ? pendingOut : null;
            // Each change in the journal, by name, so a wake or a KVM
            // switch can be followed: what came, and when.
            const line = Lock.keyboardsLog(names.lastNames, answer);
            if (line !== null) {
                console.log(`${root.name}: ${line}`);
                names.lastNames = answer;
            }
            root.keyboardsEvent({ type: "answer", names: answer });
        }

        command: ["tide", "keyboards"]
        Component.onCompleted: root.refresh()

        stdout: StdioCollector {
            id: namesOut
            onStreamFinished: {
                names.pendingOut = text;
                names.streamDone = true;
                names.finish();
            }
        }
        stderr: StdioCollector {
            id: namesErr
            onStreamFinished: {
                if (names.lastCode > 0 && text.trim() !== "") {
                    console.warn(`${root.name}: keyboards: tide keyboards: ${text.trim()}`);
                }
            }
        }
        onStarted: started = true
        onExited: (code, status) => {
            started = true;
            names.lastCode = code;
            if (code !== 0) {
                console.warn(`${root.name}: keyboards: tide keyboards exited ${code}: ${namesErr.text.trim()}; the password field shows its focus whether or not there's a keyboard`);
            }
        }
        onRunningChanged: {
            if (running) {
                return;
            }
            if (!started) {
                console.warn(`${root.name}: keyboards: couldn't start tide keyboards; the password field shows its focus whether or not there's a keyboard`);
            }
            finish();
        }
    }

    // Each line is a cue to count again: an event, or, once it's
    // listening, its header, which line buffering lets through at once, so
    // a change between the first count and then isn't missed. A device
    // removed or a battery changing may be a keyboard going, which ends a
    // key's proof (Lock.keyboardsCue).
    Process {
        id: watch

        property bool started: false

        command: ["stdbuf", "-oL", "udevadm", "monitor", "--udev", "--subsystem-match=input", "--subsystem-match=power_supply"]
        running: true

        stdout: SplitParser {
            onRead: data => root.keyboardsEvent({ type: "refresh", cue: Lock.keyboardsCue(data) })
        }
        onStarted: started = true
        onExited: (code, status) => {
            started = true;
            console.warn(`${root.name}: keyboards: udevadm monitor exited ${code}; the password field shows its focus whether or not there's a keyboard`);
        }
        onRunningChanged: {
            if (running) {
                return;
            }
            if (!started) {
                console.warn(`${root.name}: keyboards: couldn't start udevadm monitor; the password field shows its focus whether or not there's a keyboard`);
            }
            root.keyboardsEvent({ type: "lost" });
        }
    }
}
