// Tests for wallclock.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
    CHECK_MS,
    MINUTE_MS,
    TURN_PAD_MS,
    initial,
    jumped,
    lidMoved,
    minuteStart,
    nextDelay,
    tick,
    woke,
} from "./wallclock.mjs";

const t = Date.UTC(2026, 10, 7, 9, 30, 0);

test("minuteStart floors an instant to its minute boundary", () => {
    assert.equal(minuteStart(t), t);
    assert.equal(minuteStart(t + 1), t);
    assert.equal(minuteStart(t + MINUTE_MS - 1), t);
    assert.equal(minuteStart(t + MINUTE_MS), t + MINUTE_MS);
});

test("nextDelay caps at CHECK_MS and lands just past the minute boundary", () => {
    assert.equal(nextDelay(t), CHECK_MS, "at the start of a minute");
    assert.equal(nextDelay(t + 30_000), CHECK_MS, "mid-minute");
    assert.equal(nextDelay(t + MINUTE_MS - 200), 200 + TURN_PAD_MS, "200 ms before the turn");
    assert.equal(nextDelay(t + MINUTE_MS - 1), 1 + TURN_PAD_MS, "1 ms before the turn");
    assert.ok(nextDelay(t + MINUTE_MS - 1) > 1, "overshoots past the turn");
});

test("an early timer fire before the minute turn doesn't skip the new minute", () => {
    let s = initial(t + 59_200);
    assert.equal(s.minute, t);
    assert.equal(s.delay, 800 + TURN_PAD_MS);

    // Qt's coarse timer fires 200 ms early, still in the old minute.
    const early = tick(s, t + 59_800);
    assert.equal(early.changed, false);
    assert.equal(early.jumped, false);
    assert.equal(early.state.minute, t);
    assert.equal(early.state.delay, 200 + TURN_PAD_MS);

    // The retry lands just past the minute boundary and advances on time.
    const turn = tick(early.state, t + MINUTE_MS + TURN_PAD_MS);
    assert.equal(turn.changed, true);
    assert.equal(turn.jumped, false);
    assert.equal(turn.state.minute, t + MINUTE_MS);
    assert.equal(turn.state.delay, CHECK_MS);
});

test("ticks within the same minute don't trigger a change or jump", () => {
    const s = initial(t + 15_000);
    const r = tick(s, t + 15_000 + CHECK_MS);
    assert.equal(r.changed, false);
    assert.equal(r.jumped, false);
    assert.equal(r.state.minute, t);
    assert.equal(r.state.delay, CHECK_MS);
});

test("waking from sleep advances the minute and resets the next check", () => {
    const s = initial(t + 20_000);
    const after = t + 3 * 60 * MINUTE_MS + 5_000;
    const r = tick(s, after, true);
    assert.equal(r.changed, true);
    assert.equal(r.jumped, true);
    assert.equal(r.state.minute, t + 3 * 60 * MINUTE_MS);

    // The next normal check doesn't report a second jump.
    const next = tick(r.state, after + r.state.delay);
    assert.equal(next.changed, false);
    assert.equal(next.jumped, false);
});

test("a short wake in the same minute reports a jump without changing the minute", () => {
    const s = initial(t + 10_000);
    const r = tick(s, t + 12_000, true);
    assert.equal(r.changed, false);
    assert.equal(r.jumped, true);
    assert.equal(r.state.minute, t);
});

test("a wake missed by logind is caught on the next check", () => {
    const s = initial(t + 10_000);
    const r = tick(s, t + 5 * MINUTE_MS + 10_000);
    assert.equal(r.changed, true);
    assert.equal(r.jumped, true);
    assert.equal(r.state.minute, t + 5 * MINUTE_MS);
});

test("the wall clock stepping backward updates the minute and reports a jump", () => {
    const s = initial(t + 10_000);
    const r = tick(s, t - 2 * MINUTE_MS + 10_000);
    assert.equal(r.changed, true);
    assert.equal(r.jumped, true);
    assert.equal(r.state.minute, t - 2 * MINUTE_MS);
});

test("a check on time, or a little late, isn't a jump", () => {
    assert.equal(jumped(t, t + CHECK_MS), false);
    assert.equal(jumped(t, t + CHECK_MS + 1500), false, "a busy shell");
    assert.equal(jumped(t, t + CHECK_MS - 50), false, "a timer that fires early");
});

test("waking from sleep is a jump", () => {
    assert.equal(jumped(t, t + 8 * 60 * 60 * 1000), true);
    assert.equal(jumped(t, t + CHECK_MS + 5000), true, "even a short sleep");
});

test("the time being set back is a jump", () => {
    assert.equal(jumped(t, t - 60 * 60 * 1000), true);
});

test("logind's signal after a sleep is a wake", () => {
    assert.equal(woke("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false,)"), true);
});

test("logind's signal before a sleep, and its other lines, aren't", () => {
    assert.equal(woke("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (true,)"), false);
    assert.equal(woke("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForShutdown (false,)"), false);
    assert.equal(woke("The name org.freedesktop.login1 is owned by :1.3"), false);
    assert.equal(woke(""), false);
});

test("logind's LidClosed changing says the lid opened or closed", () => {
    const changed = (props) => `/org/freedesktop/login1: org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.login1.Manager', ${props}, @as [])`;
    assert.equal(lidMoved(changed("{'LidClosed': <true>}")), true, "closed");
    assert.equal(lidMoved(changed("{'LidClosed': <false>}")), true, "opened");
    assert.equal(lidMoved(changed("{'Docked': <true>, 'LidClosed': <true>}")), true, "among others");
    assert.equal(lidMoved(changed("{'Docked': <true>}")), false, "another property");
    assert.equal(lidMoved("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false,)"), false);
    assert.equal(lidMoved("The name org.freedesktop.login1 is owned by :1.3"), false);
    assert.equal(woke(changed("{'LidClosed': <false>}")), false, "and isn't a wake");
});
