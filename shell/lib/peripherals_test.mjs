// Tests for peripherals.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
    LOW_THRESHOLD, CRITICAL_THRESHOLD, REARM_THRESHOLD, NO_ALERTS,
    peripheralDevices, barBatteryView, barBatteryTip,
    parseTold, serializeTold, restore, evaluate, sent, pending, notifyCommand,
} from "./peripherals.mjs";
import { batteryView, batteryTip } from "./status.mjs";

const keyboard = (overrides) => Object.assign({
    nativePath: "hidpp_battery_0",
    model: "MX Keys",
    type: 6,
    powerSupply: false,
    percentage: 0.8,
    state: 2,
    ready: true,
}, overrides);

const mouse = (overrides) => Object.assign({
    nativePath: "hidpp_battery_1",
    model: "MX Master 3",
    type: 5,
    powerSupply: false,
    percentage: 0.45,
    state: 2,
    ready: true,
}, overrides);

test("peripheralDevices keeps battery-reporting peripherals and skips system power supplies", () => {
    const list = peripheralDevices([
        { nativePath: "AC", model: "", type: 1, powerSupply: true, percentage: 0, state: 0, ready: true },
        { nativePath: "BAT0", model: "Internal", type: 2, powerSupply: true, percentage: 0.82, state: 2, ready: true },
        { nativePath: "line_fake", model: "Mains", type: 1, powerSupply: false, percentage: 1, state: 4, ready: true },
        { nativePath: "unready", model: "Not Ready", type: 6, powerSupply: false, percentage: 0.5, state: 2, ready: false },
        { nativePath: "nan", model: "No Pct", type: 6, powerSupply: false, percentage: NaN, state: 2, ready: true },
        // Asleep HID++ keyboard reporting Unknown state and 0%.
        { nativePath: "asleep", model: "Sleeping Keys", type: 6, powerSupply: false, percentage: 0, state: 0, ready: true },
        // BLE peripheral using Battery Service (Unknown state, positive percentage).
        { nativePath: "/org/bluez/hci0/dev_11_22", model: "WH-1000XM5", type: 19, powerSupply: false, percentage: 0.7, state: 0, ready: true },
        // Discharged Empty device at 0% is kept.
        { nativePath: "empty_kb", model: "Dead Keys", type: 6, powerSupply: false, percentage: 0, state: 3, ready: true },
        mouse(),
        keyboard(),
    ]);
    assert.deepEqual(list.map((d) => [d.name, d.icon, d.text]), [
        ["Dead Keys", "input-keyboard-symbolic", "0%"],
        ["MX Keys", "input-keyboard-symbolic", "80%"],
        ["MX Master 3", "input-mouse-symbolic", "45%"],
        ["WH-1000XM5", "audio-headphones-symbolic", "70%"],
    ]);
    assert.equal(list[0].critical, true);
    assert.equal(list[0].low, true);
    assert.equal(list[3].low, false);
});

test("peripheralDevices falls back to device type name and battery level icon for generic types", () => {
    const list = peripheralDevices([
        { nativePath: "p1", model: "  ", type: 12, powerSupply: false, percentage: 0.62, state: 2, ready: true },
        { nativePath: "p2", model: "Mystery Dongle", type: 28, powerSupply: false, percentage: 0.5, state: 1, ready: true },
        { nativePath: "", model: "", type: 5, powerSupply: false, percentage: 1, state: 4, ready: true },
    ]);
    assert.deepEqual(list.map((d) => [d.name, d.icon, d.status]), [
        ["Controller", "input-gaming-symbolic", "62%"],
        ["Mouse", "input-mouse-symbolic", "100% · Charged"],
        ["Mystery Dongle", "battery-level-50-charging-symbolic", "50% · Charging"],
    ]);
    assert.equal(list[2].low, false, "charging device isn't low");
});

test("low and critical thresholds apply only when not charging or full", () => {
    const [lowKb, okKb, critKb, chargingCrit, fullDev] = peripheralDevices([
        keyboard({ nativePath: "a", model: "A", percentage: LOW_THRESHOLD, state: 2 }),
        keyboard({ nativePath: "b", model: "B", percentage: LOW_THRESHOLD + 0.01, state: 2 }),
        keyboard({ nativePath: "c", model: "C", percentage: CRITICAL_THRESHOLD, state: 2 }),
        keyboard({ nativePath: "d", model: "D", percentage: 0.05, state: 1 }),
        keyboard({ nativePath: "e", model: "E", percentage: 0.1, state: 4 }),
    ]);
    assert.equal(lowKb.low, true);
    assert.equal(lowKb.critical, false);
    assert.equal(okKb.low, false);
    assert.equal(critKb.low, true);
    assert.equal(critKb.critical, true);
    assert.equal(chargingCrit.low, false);
    assert.equal(chargingCrit.critical, false);
    assert.equal(fullDev.low, false);
    assert.equal(fullDev.critical, false);
});

test("barBatteryView keeps the laptop battery primary and flags a low peripheral", () => {
    const laptop = batteryView({ present: true, percentage: 0.82, state: 2 });
    const healthy = peripheralDevices([keyboard({ percentage: 0.8 })]);
    const low = peripheralDevices([keyboard({ percentage: 0.15 })]);

    assert.deepEqual(barBatteryView(laptop, []), Object.assign({}, laptop, { peripheralLow: false }));
    assert.deepEqual(barBatteryView(laptop, healthy), Object.assign({}, laptop, { peripheralLow: false }));
    assert.deepEqual(barBatteryView(laptop, low), Object.assign({}, laptop, { peripheralLow: true }));
});

test("barBatteryView shows the lowest discharging peripheral on a desktop and hides when none exist", () => {
    const noLaptop = batteryView({ present: false, percentage: NaN, state: 0 });
    assert.equal(barBatteryView(noLaptop, []).visible, false);

    const devs = peripheralDevices([
        keyboard({ percentage: 0.1, state: 1 }), // charging, should not beat discharging mouse
        mouse({ percentage: 0.45, state: 2 }),
        { nativePath: "h", model: "Headset", type: 17, powerSupply: false, percentage: 0.7, state: 2, ready: true },
    ]);
    assert.deepEqual(barBatteryView(noLaptop, devs), {
        visible: true,
        text: "45%",
        icon: "input-mouse-symbolic",
        low: false,
        peripheralLow: false,
    });

    const lowDevs = peripheralDevices([keyboard({ percentage: 0.15, state: 2 }), mouse({ percentage: 0.45, state: 2 })]);
    assert.deepEqual(barBatteryView(noLaptop, lowDevs), {
        visible: true,
        text: "15%",
        icon: "input-keyboard-symbolic",
        low: true,
        peripheralLow: false,
    });

    // If every peripheral is charging, still show the lowest one.
    const allCharging = peripheralDevices([keyboard({ percentage: 0.3, state: 1 }), mouse({ percentage: 0.8, state: 1 })]);
    assert.equal(barBatteryView(noLaptop, allCharging).text, "30%");
    assert.equal(barBatteryView(noLaptop, allCharging).low, false);
});

test("barBatteryTip keeps laptop tooltips unchanged without peripherals and summarizes peripherals cleanly", () => {
    const laptopTip = batteryTip({ present: true, percentage: 0.82, state: 2 });
    assert.equal(barBatteryTip(laptopTip, []), "Battery 82%");

    const one = peripheralDevices([keyboard({ percentage: 0.8 })]);
    assert.equal(barBatteryTip(laptopTip, one), "Battery 82% · MX Keys 80%");
    assert.equal(barBatteryTip("", one), "MX Keys 80%");

    const charging = peripheralDevices([keyboard({ percentage: 0.4, state: 1 })]);
    assert.equal(barBatteryTip("", charging), "MX Keys 40%, charging");

    const three = peripheralDevices([
        keyboard({ percentage: 0.8 }),
        mouse({ percentage: 0.45 }),
        { nativePath: "h", model: "Headset", type: 17, powerSupply: false, percentage: 0.9, state: 2, ready: true },
    ]);
    assert.equal(barBatteryTip("", three), "MX Master 3 45%, MX Keys 80% and 1 more");

    // Low devices are always named first.
    const threeWithLow = peripheralDevices([
        keyboard({ percentage: 0.15 }),
        mouse({ percentage: 0.08 }),
        { nativePath: "h", model: "Headset", type: 17, powerSupply: false, percentage: 0.18, state: 2, ready: true },
        { nativePath: "g", model: "Gamepad", type: 12, powerSupply: false, percentage: 0.9, state: 2, ready: true },
    ]);
    assert.equal(barBatteryTip("", threeWithLow), "MX Master 3 8%, MX Keys 15%, Headset 18% and 1 more");
});

test("alerts fire once at low and escalate once at critical, with hysteresis and no spam across sleep/wake", () => {
    const ok = peripheralDevices([keyboard({ percentage: 0.5 })]);
    let r = evaluate(NO_ALERTS, ok);
    assert.deepEqual(r.alerts, []);

    // Drop to 20%: triggers one "low" alert.
    const low = peripheralDevices([keyboard({ percentage: 0.2 })]);
    r = evaluate(r.state, low);
    assert.equal(r.alerts.length, 1);
    assert.equal(r.alerts[0].level, "low");
    assert.equal(r.alerts[0].id, "hidpp_battery_0");
    // While in flight, evaluating again does not duplicate.
    assert.deepEqual(evaluate(r.state, low).alerts, []);
    // Delivery succeeds.
    let state = sent(r.state, "hidpp_battery_0", "low", true);
    assert.equal(pending(state, low), false);

    // Device sleeps (disappears) and wakes back up at 19%: no repeat alert.
    r = evaluate(state, []);
    assert.deepEqual(r.alerts, []);
    r = evaluate(r.state, peripheralDevices([keyboard({ percentage: 0.19 })]));
    assert.deepEqual(r.alerts, []);

    // Bounces to 22% (below REARM_THRESHOLD 25%) and back to 19%: still no repeat.
    r = evaluate(r.state, peripheralDevices([keyboard({ percentage: 0.22 })]));
    assert.deepEqual(r.alerts, []);
    r = evaluate(r.state, peripheralDevices([keyboard({ percentage: 0.19 })]));
    assert.deepEqual(r.alerts, []);

    // Drops to 10%: escalates to "critical".
    const crit = peripheralDevices([keyboard({ percentage: 0.1 })]);
    r = evaluate(r.state, crit);
    assert.equal(r.alerts.length, 1);
    assert.equal(r.alerts[0].level, "critical");
    state = sent(r.state, "hidpp_battery_0", "critical", true);

    // Bounces back to 15% after critical: does not re-send "low".
    r = evaluate(state, peripheralDevices([keyboard({ percentage: 0.15 })]));
    assert.deepEqual(r.alerts, []);

    // Plugged in at 15%: no alert; still armed? No, only re-arms above REARM_THRESHOLD or full.
    r = evaluate(r.state, peripheralDevices([keyboard({ percentage: 0.15, state: 1 })]));
    assert.deepEqual(r.alerts, []);
    // Unplugged at 18% (didn't charge past 25%): still no spam.
    r = evaluate(r.state, peripheralDevices([keyboard({ percentage: 0.18, state: 2 })]));
    assert.deepEqual(r.alerts, []);

    // Charged past REARM_THRESHOLD (26%): clears told, so next drop to 20% alerts again.
    r = evaluate(r.state, peripheralDevices([keyboard({ percentage: REARM_THRESHOLD + 0.01, state: 1 })]));
    assert.deepEqual(r.alerts, []);
    r = evaluate(r.state, low);
    assert.equal(r.alerts.length, 1);
    assert.equal(r.alerts[0].level, "low");
});

test("failed notify-send delivery stays pending so the retry timer resends it", () => {
    const low = peripheralDevices([keyboard({ percentage: 0.15 })]);
    let r = evaluate(NO_ALERTS, low);
    assert.equal(r.alerts.length, 1);
    let state = sent(r.state, "hidpp_battery_0", "low", false);
    assert.equal(pending(state, low), true);

    r = evaluate(state, low);
    assert.equal(r.alerts.length, 1);
    state = sent(r.state, "hidpp_battery_0", "low", true);
    assert.equal(pending(state, low), false);
});

test("persisted alert state survives shell reload and reports malformed JSON", () => {
    const warnings = [];
    assert.deepEqual(parseTold("", (m) => warnings.push(m)), {});
    assert.deepEqual(warnings, []);
    assert.deepEqual(parseTold("{bad", (m) => warnings.push(m)), {});
    assert.equal(warnings.length, 1);
    assert.match(warnings[0], /couldn't read persisted peripheral battery alerts/);
    assert.deepEqual(parseTold("[]"), {});
    assert.deepEqual(parseTold('{"a":"low","b":"bogus","c":"critical"}'), { a: "low", c: "critical" });

    const serialized = serializeTold({ hidpp_battery_0: "low" });
    const restored = restore(NO_ALERTS, serialized);
    const low = peripheralDevices([keyboard({ percentage: 0.18 })]);
    assert.deepEqual(evaluate(restored, low).alerts, []);
    // Escalation to critical still fires after reload.
    const crit = peripheralDevices([keyboard({ percentage: 0.08 })]);
    assert.equal(evaluate(restored, crit).alerts.length, 1);
    assert.equal(evaluate(restored, crit).alerts[0].level, "critical");
});

test("re-arming while notify-send is in flight does not suppress the next low-battery cycle", () => {
    const low = peripheralDevices([keyboard({ percentage: 0.15 })]);
    let r = evaluate(NO_ALERTS, low);
    assert.equal(r.alerts.length, 1);

    // Charged past REARM_THRESHOLD before notify-send finishes.
    const charged = peripheralDevices([keyboard({ percentage: 0.8, state: 1 })]);
    r = evaluate(r.state, charged);
    // Late completion of the earlier notify-send must not re-mark told.
    const afterLateSent = sent(r.state, "hidpp_battery_0", "low", true);
    const nextLow = evaluate(afterLateSent, low);
    assert.equal(nextLow.alerts.length, 1);
    assert.equal(nextLow.alerts[0].level, "low");
});

test("notifyCommand uses tide app-name, urgency by level, -- separator, and device icon", () => {
    const [lowKb, critMouse] = peripheralDevices([
        keyboard({ percentage: 0.15 }),
        mouse({ percentage: 0.05 }),
    ]);
    assert.deepEqual(notifyCommand({ id: lowKb.id, level: "low", device: lowKb }), [
        "notify-send",
        "--app-name=tide",
        "--urgency=normal",
        "--icon=input-keyboard-symbolic",
        "--",
        "MX Keys battery low",
        "15% left",
    ]);
    assert.deepEqual(notifyCommand({ id: critMouse.id, level: "critical", device: critMouse }), [
        "notify-send",
        "--app-name=tide",
        "--urgency=critical",
        "--icon=input-mouse-symbolic",
        "--",
        "MX Master 3 battery critically low",
        "5% left",
    ]);
});
