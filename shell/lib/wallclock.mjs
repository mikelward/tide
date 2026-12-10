// The wall clock's minute ticks and jumps (SPEC.md §7.3).
//
// WallClock.qml drives minute ticks from Date.now() rather than Quickshell's
// SystemClock: in Quickshell 0.3.2 (src/core/clock.cpp), SystemClock's timer
// stops while the machine sleeps, snaps ticks up to 500 ms early (leaving a
// caller that reads Date.now() a minute behind for the whole minute), and
// resolves ambiguous times during a DST fall-back to the earlier hour.
// Checking at most CHECK_MS apart catches wakes and time changes within a
// second; near a minute boundary the next wait lands just past the turn.

export const MINUTE_MS = 60 * 1000;
export const CHECK_MS = 1000;

// How far a check may run late before it counts as a jump: a busy shell
// can stall a check, and a redraw it didn't need costs nothing.
export const SLACK_MS = 2000;

// Padding past the minute boundary when waiting for the minute to turn,
// so Qt's coarse timer (±5%) lands in the new minute on the first try
// instead of waking a few milliseconds early and retrying.
export const TURN_PAD_MS = 25;

// The start of `ms`'s minute, in milliseconds since the epoch.
export function minuteStart(ms) {
    return Math.floor(ms / MINUTE_MS) * MINUTE_MS;
}

// How long to wait from `now` until the next check, in milliseconds:
// at most CHECK_MS so a wake or time change is caught within a second,
// and just past the next minute's turn when it is closer than that so
// the clock ticks promptly without waking early into the old minute.
export function nextDelay(now) {
    const remaining = minuteStart(now) + MINUTE_MS - now;
    return Math.min(CHECK_MS, remaining + TURN_PAD_MS);
}

// Whether the wall clock jumped between a check at `last` and one at `now`,
// both in milliseconds since the epoch, `interval` apart on the timer.
export function jumped(last, now, interval = CHECK_MS) {
    return Math.abs(now - last - interval) > SLACK_MS;
}

// WallClock's starting state at wall-clock time `now`.
export function initial(now) {
    return {
        minute: minuteStart(now),
        last: now,
        delay: nextDelay(now),
    };
}

// Advances WallClock's state at wall-clock time `now`, with `woke` true
// when logind just reported a resume. `changed` is true only when the
// minute moved; `jumped` is true on a wake or wall-clock jump.
export function tick(state, now, woke = false) {
    const minute = minuteStart(now);
    return {
        state: {
            minute,
            last: now,
            delay: nextDelay(now),
        },
        changed: minute !== state.minute,
        jumped: woke || jumped(state.last, now, state.delay),
    };
}

// logind says when the machine wakes (PrepareForSleep false, after the
// sleep, with the wall clock already moved on), so the clocks and the
// light/dark schedule catch up then rather than at the next check. Read
// from gdbus, which comes with gsettings, so it needs nothing new.
export const SLEEP_MONITOR = ["gdbus", "monitor", "--system",
    "--dest", "org.freedesktop.login1", "--object-path", "/org/freedesktop/login1"];

// Whether a line of SLEEP_MONITOR's output says the machine just woke:
// `/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false,)`.
// The signal before sleep (true) and every other line aren't.
export function woke(line) {
    return /\.Manager\.PrepareForSleep \(false,?\)/.test(line);
}

// Whether a line of SLEEP_MONITOR's output says the laptop's lid opened or
// closed: logind's LidClosed changing, as
// `/org/freedesktop/login1: org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.login1.Manager', {'LidClosed': <true>}, @as [])`.
// The lock and the greeter count the keyboards again then (SPEC.md §10).
export function lidMoved(line) {
    return /\.Properties\.PropertiesChanged \('org\.freedesktop\.login1\.Manager',.*'LidClosed'/.test(line);
}
