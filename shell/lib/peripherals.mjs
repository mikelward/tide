// Peripheral battery tracking and low-battery alerts (SPEC.md §7.4, §16),
// as pure functions over Quickshell.Services.UPower's devices (`UPower.devices`).
// Linux's hid-logitech-hidpp driver exposes Unifying/Bolt/Lightspeed devices
// under /sys/class/power_supply/hidpp_battery_*, and BlueZ exposes Bluetooth
// Battery Service devices; upowerd collects them with powerSupply == false.

// Charge thresholds for peripheral alerts and bar warnings.
export const LOW_THRESHOLD = 0.2;
export const CRITICAL_THRESHOLD = 0.1;
// A peripheral has to charge past this before a low or critical alert fires
// again, so a reading hovering around 20% or a sleeping keyboard waking up
// doesn't repeat the same notification.
export const REARM_THRESHOLD = 0.25;

// Quickshell's UPowerDeviceState::Enum (src/services/upower/device.hpp).
const STATE_UNKNOWN = 0;
const STATE_CHARGING = 1;
const STATE_DISCHARGING = 2;
const STATE_EMPTY = 3;
const STATE_FULLY_CHARGED = 4;
const STATE_PENDING_CHARGE = 5;

// Quickshell's UPowerDeviceType::Enum (src/services/upower/device.hpp).
const TYPE_LINE_POWER = 1;
const TYPE_MONITOR = 4;
const TYPE_MOUSE = 5;
const TYPE_KEYBOARD = 6;
const TYPE_PDA = 7;
const TYPE_PHONE = 8;
const TYPE_TABLET = 10;
const TYPE_COMPUTER = 11;
const TYPE_GAMING_INPUT = 12;
const TYPE_PEN = 13;
const TYPE_TOUCHPAD = 14;
const TYPE_HEADSET = 17;
const TYPE_SPEAKERS = 18;
const TYPE_HEADPHONES = 19;
const TYPE_OTHER_AUDIO = 21;
const TYPE_CAMERA = 25;

// Adwaita symbolic icons by UPowerDeviceType; types without a specific device
// icon fall back to a battery-level icon.
const TYPE_ICONS = Object.freeze({
    [TYPE_MONITOR]: "video-display-symbolic",
    [TYPE_MOUSE]: "input-mouse-symbolic",
    [TYPE_KEYBOARD]: "input-keyboard-symbolic",
    [TYPE_PDA]: "phone-symbolic",
    [TYPE_PHONE]: "phone-symbolic",
    [TYPE_TABLET]: "input-tablet-symbolic",
    [TYPE_COMPUTER]: "computer-symbolic",
    [TYPE_GAMING_INPUT]: "input-gaming-symbolic",
    [TYPE_PEN]: "input-tablet-symbolic",
    [TYPE_TOUCHPAD]: "input-touchpad-symbolic",
    [TYPE_HEADSET]: "audio-headset-symbolic",
    [TYPE_SPEAKERS]: "audio-speakers-symbolic",
    [TYPE_HEADPHONES]: "audio-headphones-symbolic",
    [TYPE_OTHER_AUDIO]: "audio-speakers-symbolic",
    [TYPE_CAMERA]: "camera-photo-symbolic",
});

const TYPE_NAMES = Object.freeze({
    [TYPE_MONITOR]: "Monitor",
    [TYPE_MOUSE]: "Mouse",
    [TYPE_KEYBOARD]: "Keyboard",
    [TYPE_PDA]: "Device",
    [TYPE_PHONE]: "Phone",
    [TYPE_TABLET]: "Tablet",
    [TYPE_COMPUTER]: "Computer",
    [TYPE_GAMING_INPUT]: "Controller",
    [TYPE_PEN]: "Pen",
    [TYPE_TOUCHPAD]: "Touchpad",
    [TYPE_HEADSET]: "Headset",
    [TYPE_SPEAKERS]: "Speakers",
    [TYPE_HEADPHONES]: "Headphones",
    [TYPE_OTHER_AUDIO]: "Audio device",
    [TYPE_CAMERA]: "Camera",
});

// Empty alert state: `told` maps each device id to "low" or "critical" once
// notify-send has delivered it; `sending` holds notifications in flight.
export const NO_ALERTS = Object.freeze({
    told: Object.freeze({}),
    sending: Object.freeze({}),
});

function batteryLevelIcon(pct, charging, full) {
    const level = Math.round(pct / 10) * 10;
    if (full || (charging && level === 100)) {
        return "battery-level-100-charged-symbolic";
    }
    return `battery-level-${level}${charging ? "-charging" : ""}-symbolic`;
}

function deviceName(device) {
    const model = typeof device.model === "string" ? device.model.trim() : "";
    if (model !== "") {
        return model;
    }
    return TYPE_NAMES[device.type] ?? "Device";
}

function deviceId(device, name) {
    const path = typeof device.nativePath === "string" ? device.nativePath.trim() : "";
    return path !== "" ? path : `${device.type ?? 0}:${name}`;
}

function deviceStatus(pct, charging, full) {
    if (charging) {
        return `${pct}% · Charging`;
    }
    if (full) {
        return `${pct}% · Charged`;
    }
    return `${pct}%`;
}

// Normalizes `UPower.devices.values` to battery-reporting peripherals:
// non-power-supply, non-line-power, ready devices with a usable charge reading.
// A device with Unknown state and 0% is skipped, as an asleep HID++ peripheral
// reports before waking up; BlueZ GATT Battery Service devices report Unknown
// with a positive percentage and are kept, as is an Empty device at 0%.
export function peripheralDevices(rawDevices) {
    if (!Array.isArray(rawDevices)) {
        return [];
    }
    const out = [];
    for (const d of rawDevices) {
        if (!d || typeof d !== "object") {
            continue;
        }
        if (d.ready === false || d.powerSupply !== false || d.type === TYPE_LINE_POWER) {
            continue;
        }
        if (!Number.isFinite(d.percentage)) {
            continue;
        }
        const state = typeof d.state === "number" ? d.state : STATE_UNKNOWN;
        if (state === STATE_UNKNOWN && d.percentage <= 0) {
            continue;
        }
        const percentage = Math.min(1, Math.max(0, d.percentage));
        const percent = Math.round(percentage * 100);
        const charging = state === STATE_CHARGING || state === STATE_PENDING_CHARGE;
        const full = state === STATE_FULLY_CHARGED;
        const name = deviceName(d);
        const icon = TYPE_ICONS[d.type] ?? batteryLevelIcon(percent, charging, full);
        out.push({
            id: deviceId(d, name),
            name,
            type: typeof d.type === "number" ? d.type : 0,
            icon,
            percentage,
            percent,
            text: `${percent}%`,
            state,
            charging,
            full,
            low: !charging && !full && percentage <= LOW_THRESHOLD,
            critical: !charging && !full && (percentage <= CRITICAL_THRESHOLD || state === STATE_EMPTY),
            status: deviceStatus(percent, charging, full),
        });
    }
    return out.sort((a, b) => a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
}

// Which peripheral represents the bar on a desktop with no laptop battery:
// the lowest-charge discharging/unknown one, else the lowest overall.
function primaryPeripheral(peripherals) {
    if (!Array.isArray(peripherals) || peripherals.length === 0) {
        return null;
    }
    const discharging = peripherals.filter((d) => !d.charging && !d.full);
    const pool = discharging.length > 0 ? discharging : peripherals;
    let best = pool[0];
    for (let i = 1; i < pool.length; i++) {
        const d = pool[i];
        if (d.percentage < best.percentage || (d.percentage === best.percentage && d.name.localeCompare(best.name) < 0)) {
            best = d;
        }
    }
    return best;
}

// What the bar's battery slot shows, combining the system battery view
// (`status.mjs`'s `batteryView`) with connected peripherals. On a laptop, the
// system battery stays primary and `peripheralLow` marks a low peripheral with
// a dot; on a desktop, the lowest peripheral shows its device icon and %.
export function barBatteryView(laptopView, peripherals = []) {
    const list = Array.isArray(peripherals) ? peripherals : [];
    const anyLow = list.some((d) => d.low);
    if (laptopView && laptopView.visible) {
        return Object.assign({}, laptopView, { peripheralLow: anyLow });
    }
    const primary = primaryPeripheral(list);
    if (primary === null) {
        return { visible: false, text: "", icon: "", low: false, peripheralLow: false };
    }
    return {
        visible: true,
        text: primary.text,
        icon: primary.icon,
        low: primary.low,
        peripheralLow: false,
    };
}

function tipEntry(d) {
    if (d.charging) {
        return `${d.name} ${d.text}, charging`;
    }
    return `${d.name} ${d.text}`;
}

// Summarizes peripherals for the bar tooltip in one short line: low devices
// first, then lowest charge, naming up to two (or all low ones) and counting
// the rest.
function peripheralsSummary(peripherals) {
    if (!Array.isArray(peripherals) || peripherals.length === 0) {
        return "";
    }
    const ordered = peripherals.slice().sort((a, b) => {
        if (a.low !== b.low) {
            return a.low ? -1 : 1;
        }
        if (a.percentage !== b.percentage) {
            return a.percentage - b.percentage;
        }
        return a.name.localeCompare(b.name);
    });
    const lowCount = ordered.filter((d) => d.low).length;
    const shownCount = Math.min(ordered.length, Math.max(2, lowCount));
    const shown = ordered.slice(0, shownCount).map(tipEntry);
    const rest = ordered.length - shownCount;
    if (rest > 0) {
        return `${shown.join(", ")} and ${rest} more`;
    }
    return shown.join(", ");
}

// The bar battery icon's hover text: the laptop's tooltip (status.mjs), then
// any peripheral batteries; or the peripherals alone on a desktop.
export function barBatteryTip(laptopTip, peripherals = []) {
    const extra = peripheralsSummary(peripherals);
    if (laptopTip && extra) {
        return `${laptopTip} · ${extra}`;
    }
    return laptopTip || extra;
}

// Parses the JSON string persisted across a Quickshell reload into a safe
// `{ [id]: "low" | "critical" }` map.
export function parseTold(text, warn = null) {
    if (typeof text !== "string" || text.trim() === "") {
        return {};
    }
    let parsed;
    try {
        parsed = JSON.parse(text);
    } catch (e) {
        if (typeof warn === "function") {
            warn(`tide: couldn't read persisted peripheral battery alerts (${e.message}); starting fresh`);
        }
        return {};
    }
    if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
        return {};
    }
    const out = {};
    for (const key of Object.keys(parsed)) {
        const val = parsed[key];
        if (val === "low" || val === "critical") {
            out[key] = val;
        }
    }
    return out;
}

export function serializeTold(told) {
    const clean = {};
    if (told && typeof told === "object") {
        for (const key of Object.keys(told).sort()) {
            const val = told[key];
            if (val === "low" || val === "critical") {
                clean[key] = val;
            }
        }
    }
    return JSON.stringify(clean);
}

// Restores previously delivered alerts after a reload without dropping any
// delivered in the current shell.
export function restore(state, persistedTold, warn = null) {
    const told = Object.assign({}, parseTold(typeof persistedTold === "string" ? persistedTold : JSON.stringify(persistedTold ?? {}), warn), state?.told ?? {});
    return { told, sending: Object.assign({}, state?.sending ?? {}) };
}

function wantedLevel(device) {
    if (device.charging || device.full) {
        return "";
    }
    if (device.critical) {
        return "critical";
    }
    if (device.low) {
        return "low";
    }
    return "";
}

function shouldRearm(device) {
    return device.full || device.percentage > REARM_THRESHOLD;
}

function needsAlert(level, alreadyTold, alreadySending) {
    if (level === "") {
        return false;
    }
    if (alreadySending === level) {
        return false;
    }
    if (level === "critical") {
        return alreadyTold !== "critical";
    }
    // "low": never re-alert if already warned at "low" or escalated to "critical".
    return alreadyTold !== "low" && alreadyTold !== "critical" && alreadySending !== "critical";
}

// Evaluates peripheral devices against the current alert state. Returns
// `{ state, alerts }`, marking each emitted alert as in flight in `sending`.
// Disconnected devices keep their `told` entry so sleeping wireless devices
// don't re-notify each time they wake; rising above REARM_THRESHOLD or reaching
// full charge clears it (and cancels any stale in-flight delivery).
export function evaluate(state, peripherals) {
    const told = Object.assign({}, state?.told ?? {});
    const sending = Object.assign({}, state?.sending ?? {});
    const alerts = [];
    for (const d of Array.isArray(peripherals) ? peripherals : []) {
        if (shouldRearm(d)) {
            delete told[d.id];
            delete sending[d.id];
            continue;
        }
        const level = wantedLevel(d);
        if (needsAlert(level, told[d.id] ?? "", sending[d.id] ?? "")) {
            sending[d.id] = level;
            alerts.push({ id: d.id, level, device: d });
        }
    }
    return { state: { told, sending }, alerts };
}

// Records the outcome of a `notify-send` delivery for `(id, level)`.
export function sent(state, id, level, ok) {
    const told = Object.assign({}, state?.told ?? {});
    const sending = Object.assign({}, state?.sending ?? {});
    const inFlight = sending[id];
    if (inFlight === undefined) {
        // Re-armed while notify-send was in flight: don't record stale state.
        return { told, sending };
    }
    if (inFlight === level) {
        delete sending[id];
    }
    if (ok && (level === "low" || level === "critical")) {
        // Don't downgrade a recorded "critical" back to "low".
        if (level === "critical" || told[id] !== "critical") {
            told[id] = level;
        }
    }
    return { told, sending };
}

// Whether any peripheral still owes a notification (for retrying after a
// failed `notify-send`, e.g. at login before the notification server is up).
export function pending(state, peripherals) {
    const told = state?.told ?? {};
    const sending = state?.sending ?? {};
    for (const d of Array.isArray(peripherals) ? peripherals : []) {
        if (shouldRearm(d)) {
            continue;
        }
        const level = wantedLevel(d);
        if (needsAlert(level, told[d.id] ?? "", sending[d.id] ?? "")) {
            return true;
        }
    }
    return false;
}

// The `notify-send` command for a peripheral battery alert. Uses `--app-name=tide`
// so critical alerts count as tide's system notifications (SPEC.md §9), and
// `--` so a device model name starting with `-` isn't parsed as an option.
export function notifyCommand(alert) {
    const d = alert.device;
    const critical = alert.level === "critical";
    const urgency = critical ? "critical" : "normal";
    const summary = critical ? `${d.name} battery critically low` : `${d.name} battery low`;
    const body = `${d.percent}% left`;
    const icon = d.icon || "battery-caution-symbolic";
    return ["notify-send", "--app-name=tide", `--urgency=${urgency}`, `--icon=${icon}`, "--", summary, body];
}
