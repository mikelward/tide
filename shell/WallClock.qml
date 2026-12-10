import QtQuick
import "lib/wallclock.mjs" as Wall

// The wall clock at minute precision, catching up at once when the wall
// clock jumps: on a resume, or when the time is set (SPEC.md §7.3).
// Driven from Date.now() rather than Quickshell's SystemClock: SystemClock
// stops while the machine sleeps, snaps up to 500 ms early (leaving a
// caller that reads Date.now() a minute behind for the whole minute), and
// resolves ambiguous times during a DST fall-back to the earlier hour.
// A wake comes from logind (Sleep.qml); the check each second catches the
// rest, and a wake if logind can't be heard.
QtObject {
    id: root

    // The current minute, as a Date at its start.
    readonly property var date: new Date(watch.shown)

    // After a jump, once `date` is the new time.
    signal jumped

    function step(woke) {
        const r = Wall.tick(watch.state, Date.now(), woke);
        watch.state = r.state;
        watch.restart();
        if (r.jumped) {
            root.jumped();
        }
    }

    property Timer watch: Timer {
        id: watch

        property var state: Wall.initial(Date.now())
        // Kept as a numeric property so `date` only changes (and emits
        // `dateChanged`) when the minute actually moves.
        readonly property real shown: state.minute

        interval: state.delay
        repeat: false
        running: true
        onTriggered: root.step(false)
    }

    property Connections wake: Connections {
        target: Sleep

        function onWoke() {
            root.step(true);
        }
    }
}
