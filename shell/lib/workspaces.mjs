// The bar's workspaces (SPEC.md §6.5, §7.2, §14.4), as pure functions the
// QML binds to. The QML turns Quickshell.Hyprland's monitors and toplevels
// into the plain objects these take, and maps app IDs to icons.

import { promptWanted, sameApp as sameAppId, sameName } from "./workspacenames.mjs";
import { isMinimizedFromWorkspace, minimizedFrom } from "./minimized.mjs";
import { noteMuted, windowMuted } from "./mute.mjs";
import { workspaceOf } from "./span.mjs";

export function sameApp(a, b) {
    return sameAppId(a, b);
}

// Icons shown per workspace before the rest collapse into "+n".
export const MAX_ICONS = 5;
// The most of a name the bar shows before an ellipsis (§7.2).
export const BAR_NAME = 16;

// Attention marks (§14.4). A snapshot can't say which came first or what
// was on screen when a notification arrived, so the QML feeds Hyprland's
// and the notification daemon's events through updateMarks. It records
// only what can't be worked out later, each fact stamped by one clock
// (`clock`, larger is later); which marks stand is worked out from those
// facts, the windows open now and the muted list, whenever any of them
// changes (standingMarks). No event has to find and clear marks another
// one made. The state is
//
//   {clock,
//    guard: {address: at},          windows the focus guard kept from focus
//    notes: {id: {app, sender, marks: {address: {at, direct, sender}},
//                 attended, activated}},
//    focused: {address: at},        when each window was last focused
//    mutedAt: {entry: at},          when each muted entry was last added
//    muted: [entry]}                the muted list as last heard
//
// A note's marks are the windows a notification marked: `direct` when it
// named the window, else app-wide, which only the app's own activation
// tells apart. Each keeps the sender it was made under, which is what
// muting is judged by, so an update from another sender can't revive a
// mark muting the first one cleared. Its `attended` is when a window it marked was last focused
// while its mark stood, which attends to the whole notification as it
// stood then, and `activated` when its app last activated itself. Both are
// kept on the note, so neither a window closing nor a later mark on it
// can bring an attended mark back. Hyprland's own urgent flag lives on the
// window.
export const NO_MARKS = Object.freeze({
    clock: 0,
    guard: Object.freeze({}),
    notes: Object.freeze({}),
    focused: Object.freeze({}),
    mutedAt: Object.freeze({}),
    muted: Object.freeze([]),
});

function isPlainObject(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}

// Restores mark state persisted as JSON across a Quickshell config reload
// (MarkData.qml's PersistentProperties). Empty text is normal at cold start;
// malformed or unexpected JSON logs which state failed (without raw contents)
// and falls back to NO_MARKS so startup never throws.
export function parseMarks(text, warn = (msg) => console.warn(msg)) {
    if (typeof text !== "string" || text.trim() === "") {
        return NO_MARKS;
    }
    let v;
    try {
        v = JSON.parse(text);
    } catch (e) {
        // Log only the error name, never e.message, which can quote raw input.
        warn(`tide: couldn't parse persisted attention marks (${e?.name || "invalid JSON"}); starting with none`);
        return NO_MARKS;
    }
    if (!isPlainObject(v)
        || typeof v.clock !== "number" || !Number.isFinite(v.clock) || v.clock < 0
        || !isPlainObject(v.guard)
        || !isPlainObject(v.notes)
        || !isPlainObject(v.focused)
        || !isPlainObject(v.mutedAt)
        || !Array.isArray(v.muted) || !v.muted.every((e) => typeof e === "string")) {
        warn("tide: persisted attention marks had an unexpected shape; starting with none");
        return NO_MARKS;
    }
    for (const note of Object.values(v.notes)) {
        if (!isPlainObject(note) || !isPlainObject(note.marks)) {
            warn("tide: persisted attention marks had an unexpected note entry; starting with none");
            return NO_MARKS;
        }
    }
    return {
        clock: v.clock,
        guard: v.guard,
        notes: v.notes,
        focused: v.focused,
        mutedAt: v.mutedAt,
        muted: v.muted,
    };
}

// Restores the focus-order address list persisted as JSON across a reload,
// logging a warning (without raw contents) before falling back to [] on error.
export function parseFocusOrder(text, warn = (msg) => console.warn(msg)) {
    if (typeof text !== "string" || text.trim() === "") {
        return [];
    }
    let v;
    try {
        v = JSON.parse(text);
    } catch (e) {
        // Log only the error name, never e.message, which can quote raw input.
        warn(`tide: couldn't parse persisted focus order (${e?.name || "invalid JSON"}); starting empty`);
        return [];
    }
    if (!Array.isArray(v)) {
        warn("tide: persisted focus order had an unexpected shape; starting empty");
        return [];
    }
    return v.filter((a) => typeof a === "string").slice(0, 100);
}

// The marks after one event, without changing `marks`. Events:
//
//   {type: "notified", id, app, windows, visible}  an app-wide mark: the
//       app's windows on workspaces not on screen right now (`visible` is a
//       Set of workspace IDs), and only those, until it clears, or just
//       those of them already `urgent`, if any is (noteTargets). A
//       replacement (the same ID again) keeps what it marked before.
//   {type: "notified", id, app, address, windows, visible}  a notification
//       naming its window: marked only if that window's workspace isn't on
//       screen, like an app-wide mark.
//   {type: "notified", id, app, addresses, windows, visible}  a notification
//       narrowed to candidate windows (a browser tab notification matched
//       through `tide-tabs`): marks only those of them not on screen; a
//       single candidate is direct, while multiple give way to activation.
//   Either may carry `sender`, what the notification is muted by
//       (mute.mjs's noteOf), which the note keeps.
//   Either may carry `muted`, the muted list: a muted app's window is never
//       a target, so no mark on it is ever recorded (SPEC.md §9, Muted apps).
//   Either may name `replaces`, the ID of a notification it took the place
//       of under another ID (Chrome's per-conversation sync key): it takes
//       over that one's marks, as a replacement under the same ID would.
//   {type: "guarded", address, app, muted}   the focus guard kept a new
//       window from focus; a muted app's (`app` its class) isn't marked.
//   {type: "activated", app}     urgent>>ADDRESS: the app's own activation
//       replaces its app-wide marks (activatedEvent).
//
// A notification's `app` is the desktop entry or app name it gave
// (notifications.mjs's targetApps): one or a list, matched to window
// classes by sameApp.
//   {type: "focused", address, app}   the window was attended to: the
//       guard's mark on it clears, and so does every notification's whose
//       mark on it stood. `app`, its class, says whether muting had
//       cleared that mark, in which case the notification isn't attended.
//   {type: "muted", muted, windows}   the muted list changed: marks made
//       before an entry was added never stand again, even once it's
//       removed, whether on a muted app's window or from a muted sender.
//   {type: "dismissed", id}      the notification was dismissed.
//   {type: "closed", address}    the window is gone: its facts go.
//   {type: "guardReset"}         the focus guard's state was rebuilt (a
//       Hyprland config reload runs focus.lua afresh): its marks go, and
//       the shell asks it to announce what still waits.
// Object.fromEntries, which Qt's JavaScript engine doesn't have.
function fromEntries(pairs) {
    const out = {};
    for (const [key, value] of pairs) {
        out[key] = value;
    }
    return out;
}

function withoutKey(obj, key) {
    const out = Object.assign({}, obj);
    delete out[key];
    return out;
}

export function updateMarks(marks, event) {
    const now = (marks.clock ?? 0) + 1;
    const next = Object.assign({}, NO_MARKS, marks, { clock: now });
    switch (event.type) {
    case "notified": {
        const old = marks.notes[event.id] ?? marks.notes[event.replaces];
        const notes = withoutKey(withoutKey(marks.notes, event.id), event.replaces);
        next.notes = notes;
        // A muted sender marks nothing, and an update that makes one muted
        // (its site changed to a muted one) drops what it marked before.
        if (event.sender !== undefined && noteMuted(event.sender, event.muted)) {
            break;
        }
        // A muted app's window is never a target, so it never holds a
        // mark to come back when it's unmuted (SPEC.md §9, Muted apps).
        const windows = event.windows.filter((w) => !windowMuted(w.app, event.muted));
        const hidden = noteTargets(event, windows).filter((w) => !event.visible.has(w.workspace));
        const kept = Object.assign({}, old?.marks ?? {});
        // It keeps what it marked before, under the app it names now, and
        // what was attended to.
        const sender = event.sender !== undefined ? event.sender : old?.sender;
        const direct = event.address !== undefined
            || (Array.isArray(event.addresses) && event.addresses.length === 1);
        for (const w of hidden) {
            // A window once named stays named, so the app's activation
            // keeps its mark.
            kept[w.address] = Object.assign({ at: now, direct: direct || kept[w.address]?.direct === true },
                sender !== undefined ? { sender } : {});
        }
        notes[event.id] = Object.assign({ app: event.app, marks: kept, attended: old?.attended ?? 0, activated: old?.activated ?? 0 },
            sender !== undefined ? { sender } : {});
        break;
    }
    case "guarded":
        if (!windowMuted(event.app, event.muted)) {
            // Announced again, it's the newest.
            next.guard = Object.assign({}, marks.guard, { [event.address]: now });
        }
        break;
    case "activated":
        next.notes = fromEntries(Object.entries(marks.notes).map(([id, note]) =>
            [id, anyApp(note.app, event.app) ? Object.assign({}, note, { activated: now }) : note]));
        break;
    case "muted": {
        const added = event.muted.filter((e) => !marks.muted.includes(e));
        next.mutedAt = Object.assign({}, marks.mutedAt, fromEntries(added.map((e) => [e, now])));
        next.muted = [...event.muted];
        break;
    }
    case "focused":
        next.focused = Object.assign({}, marks.focused, { [event.address]: now });
        // Each notification whose mark on it stands is attended to; one
        // muting cleared doesn't, so focusing that window leaves the
        // notification's other marks (`app` is the window's class).
        next.notes = fromEntries(Object.entries(marks.notes).map(([id, note]) => {
            const m = note.marks[event.address];
            const stands = noteMarkStands(note, m) && !muteCleared(marks, m, event.app);
            return [id, stands ? Object.assign({}, note, { attended: now }) : note];
        }));
        break;
    case "dismissed":
        next.notes = withoutKey(marks.notes, event.id);
        break;
    case "guardReset":
        next.guard = {};
        break;
    case "closed":
        next.guard = withoutKey(marks.guard, event.address);
        next.focused = withoutKey(marks.focused, event.address);
        next.notes = fromEntries(Object.entries(marks.notes).map(([id, note]) =>
            [id, Object.assign({}, note, { marks: withoutKey(note.marks, event.address) })]));
        break;
    default:
        throw new Error(`unknown mark event ${event.type}`);
    }
    // A note none of whose marks can stand again has nothing left to say:
    // forgotten, so the marks don't grow with every notification seen.
    next.notes = fromEntries(Object.entries(next.notes)
        .filter(([, note]) => Object.values(note.marks).some((m) => noteMarkStands(note, m))));
    return next;
}

// The windows a notification is about: the one it names (`address`), else
// its candidate windows (`addresses`, as browser tab matching gives), else
// its app's. An app that has itself asked for one of its windows (its
// urgent flag is up: it activated, or rang a bell, which conf's kitty does
// for each notification it sends) has said which it means, so only those,
// whether that came before the notification or after (an "activated"
// event).
function noteTargets(event, windows) {
    if (event.address !== undefined) {
        return windows.filter((w) => w.address === event.address);
    }
    const pool = Array.isArray(event.addresses) && event.addresses.length > 0
        ? windows.filter((w) => event.addresses.includes(w.address))
        : windows.filter((w) => anyApp(event.app, w.app));
    const asked = pool.filter((w) => w.urgent === true);
    return asked.length > 0 ? asked : pool;
}

// When an entry `covers` (given a one-entry list) was last added to the
// muted list, or 0.
function mutedSince(marks, covers) {
    return Math.max(0, ...Object.entries(marks.mutedAt ?? {}).filter(([e]) => covers([e])).map(([, at]) => at));
}

// Whether muting cleared note mark `m`, on a window of class `app` (unknown
// when undefined): the window's app or the sender the mark was made under
// muted now (in `muted`, else the list as last heard), or muted since the
// mark was made.
function muteCleared(marks, m, app, muted = marks.muted ?? []) {
    if (app !== undefined && (windowMuted(app, muted) || m.at <= mutedSince(marks, (list) => windowMuted(app, list)))) {
        return true;
    }
    return m.sender !== undefined
        && (noteMuted(m.sender, muted) || m.at <= mutedSince(marks, (list) => noteMuted(m.sender, list)));
}

// Whether a note's mark `m` still stands for its own sake: made after the
// note was attended to and, if app-wide, after its app's last activation.
function noteMarkStands(note, m) {
    return m !== undefined && m.at > (note.attended ?? 0) && (m.direct || m.at > (note.activated ?? 0));
}

// Every mark standing now, by window: {address: at}, the latest standing
// mark's time. A window's mark stands while the window is open (`windows`)
// and its app isn't muted, and only if it was made after:
//   - for the guard's, the window was last focused, and for a
//     notification's, the notification was attended to;
//   - for an app-wide mark, the app's own last activation;
//   - each muted entry covering the window's app, or the notification's
//     sender, was last added, so unmuting brings no mark back.
export function standingMarks(marks, windows, muted = []) {
    const app = {};
    for (const w of windows) {
        app[w.address] = w.app;
    }
    const standing = {};
    const keep = (address, at) => {
        standing[address] = Math.max(standing[address] ?? 0, at);
    };
    const open = (address) => address in app && !windowMuted(app[address], muted);
    const windowMutedSince = (address) => mutedSince(marks, (list) => windowMuted(app[address], list));
    for (const [address, at] of Object.entries(marks.guard)) {
        if (open(address) && (marks.focused[address] ?? 0) < at && windowMutedSince(address) < at) {
            keep(address, at);
        }
    }
    for (const note of Object.values(marks.notes)) {
        for (const [address, m] of Object.entries(note.marks)) {
            if (open(address) && noteMarkStands(note, m) && !muteCleared(marks, m, app[address], muted)) {
                keep(address, m.at);
            }
        }
    }
    return standing;
}

// Whether `app` matches any of `apps`, an app or a list of them (sameApp):
// a notification from a Chrome site open as an `--app` window in two
// profiles names both classes.
export function anyApp(apps, app) {
    return (Array.isArray(apps) ? apps : [apps]).some((a) => sameApp(a, app));
}

// The workspaces on screen: each monitor's open special workspace, which
// covers its regular one, or else its active one. `monitors` is
// [{workspace, special}], special being 0 or absent when none is open.
export function visibleWorkspaces(monitors) {
    return new Set(monitors.map((m) => (m.special ? m.special : m.workspace)).filter((id) => id != null));
}

// The "activated" event an urgent>>ADDRESS means: the app whose window
// asked for focus, from `windows` ([{address, app}]). Null for a window
// the list doesn't have or one with no class.
export function activatedEvent(address, windows) {
    const app = windows.find((w) => w.address === address)?.app;
    return app ? { type: "activated", app } : null;
}

// A window address as Quickshell spells it (lowercase hex, no 0x, no
// leading zeros), from whatever form an event or the focus guard used.
export function normalizeAddress(address) {
    const hex = String(address ?? "").trim().toLowerCase().replace(/^0x/, "").replace(/^0+(?=.)/, "");
    return /^[0-9a-f]+$/.test(hex) ? hex : null;
}

// The windows focused since the shell started, newest first, as addresses
// (normalizeAddress), after `address` takes focus. Hyprland's own order
// (a client's focusHistoryID) is only as fresh as the shell's last client
// list, which focus changes don't refresh, so the shell keeps this from
// activewindowv2 itself (§14.4). It keeps the most recent 100.
export function withFocus(order, address) {
    if (address === null || address === undefined) {
        return order;
    }
    return [address, ...order.filter((a) => a !== address)].slice(0, 100);
}

// The order without a window that closed.
export function withoutWindow(order, address) {
    return order.filter((a) => a !== address);
}

// A window's place in focus order, lower being more recent: its place in
// `order` if it was focused since the shell started, else after all of
// those, by the focusHistoryID Hyprland gave when the shell last listed
// clients (0 was last focused, -1 never). Infinity when neither says.
export function focusRank(order, address, historyId) {
    const i = order.indexOf(address);
    if (i >= 0) {
        return i;
    }
    return Number.isInteger(historyId) && historyId >= 0 ? order.length + historyId : Infinity;
}

// The mark event a Hyprland socket event means, or null: the focus guard
// keeping a window from focus (custom>>tide-attention>>ADDRESS,
// SPEC.md §14.3), a window being focused, one closing, a window asking for
// focus (`urgent`, which the QML turns into activatedEvent once it knows
// the window's app), or a config reload rebuilding the guard.
// Notifications' events come from the notification server instead.
export function markEvent(name, data) {
    if (name === "configreloaded") {
        return { type: "guardReset" };
    }
    let type;
    let raw;
    if (name === "custom" && String(data).startsWith("tide-attention>>")) {
        type = "guarded";
        raw = String(data).slice("tide-attention>>".length);
    } else if (name === "activewindowv2") {
        type = "focused";
        raw = data;
    } else if (name === "closewindow") {
        type = "closed";
        raw = data;
    } else if (name === "urgent") {
        type = "urgent";
        raw = data;
    } else {
        return null;
    }
    const address = normalizeAddress(raw);
    return address === null ? null : { type, address };
}

// Every window marked for attention, oldest mark first, for the focus
// guard (tide_focus.set_order) and the Attention tab: the guard's own and
// notifications', each placed by its latest mark still standing. So
// dismissing a newer notification puts a window back where an older mark
// had it, and a guard hearing the whole list at once, after a reload,
// orders it as it was marked. `windows` are the windows open now and
// `muted` the muted list (standingMarks).
export function attentionOrder(marks, windows, muted = []) {
    const standing = standingMarks(marks, windows, muted);
    return Object.keys(standing).sort((a, b) => standing[a] - standing[b]);
}

// Which windows are marked: Hyprland's urgent flag, plus `marks`' standing
// ones, but never a muted app's (`muted`, SPEC.md §9, Muted apps).
export function markedWindows({ windows, marks = NO_MARKS, muted = [] }) {
    const marked = new Set(Object.keys(standingMarks(marks, windows, muted)));
    for (const w of windows) {
        if (w.urgent === true && !windowMuted(w.app, muted)) {
            marked.add(w.address);
        }
    }
    return marked;
}

// The icons one workspace shows (§7.2): only its windows wanting
// attention, those markedWindows gives, in window order, at most MAX_ICONS
// and then "+n". An ordinary window has no icon on the bar. A minimized
// one's `restoreTo` names the workspace a click puts it back on (§6.7);
// any other's is null.
function icons(windows, marked) {
    const wanting = windows.filter((w) => marked.has(w.address));
    const shown = wanting.slice(0, MAX_ICONS)
        .map((w) => ({ address: w.address, app: w.app, marked: true, restoreTo: minimizedFrom(w.workspaceName) }));
    return { icons: shown, more: wanting.length - shown.length };
}

// A Hyprland workspace's key, as a string, or null: its address, which
// Hyprland 0.57 gives every workspace (a named one's is its name, and a
// rename keeps it), and Quickshell 0.3.2 copies; before 0.57 its ID. `w` is
// Quickshell's workspace or one from `hyprctl -j`, {address, id}. An ID of
// 0 is none, as a monitor's specialWorkspace says when none is open.
export function workspaceKey(w) {
    if (typeof w?.address === "string" && w.address !== "") {
        return w.address;
    }
    return Number.isInteger(w?.id) && w.id !== 0 ? String(w.id) : null;
}

// The keys (workspaceKey) of `hyprctl workspaces -j`'s workspaces, in the
// order it lists them, which is the order they were made: Hyprland adds
// each one it makes to the end of its list.
export function madeOrder(listed) {
    return (Array.isArray(listed) ? listed : []).map(workspaceKey).filter((k) => k !== null);
}

// Hyprland's workspaces as workspaceOrder takes them, [{id, order, name}],
// from Quickshell's, [{address, id, name}], and `made`, their keys in the
// order they were made (madeOrder). `id` is the workspace's key
// (workspaceKey). `order` places it as Hyprland's IDs did before 0.57: a
// numbered workspace's number, or a named one's ID, which fell with each
// one made. From 0.57 a named workspace has no ID, so its order is minus
// its place in `made`; one `made` doesn't have yet, just made, comes after
// those it has. Which has an ID is what Hyprland says, never guessed from
// the address, as hyprland.lua's made_order does.
export function hyprlandWorkspaces(listed, made) {
    const place = new Map(made.map((k, i) => [k, i]));
    let later = made.length;
    const out = [];
    for (const w of listed) {
        const key = workspaceKey(w);
        if (key === null) {
            continue;
        }
        // Quickshell 0.3.2 gives -1 for a workspace with no ID; Hyprland
        // gives no workspace that ID.
        let order;
        if (Number.isInteger(w.id) && w.id !== -1) {
            order = w.id;
        } else {
            order = -1 - (place.has(key) ? place.get(key) : later++);
        }
        out.push({ id: key, order, name: String(w.name ?? "") });
    }
    return out;
}

// The bar's workspaces in its order (§6.5, §7.1): the standing ones as
// `standing` lists them, the first being home, whether Hyprland has them
// yet or not; then the rest, named ones in the order they were made, which
// is their falling order, and any numbered one (a second monitor's, before
// anything names it) after them by number. `workspaces` is Hyprland's,
// [{id, order, name}] (hyprlandWorkspaces), or tidewm's, [{id, order,
// name}] (compositor.mjs's tidewmWorkspaces); one with no `order` is
// ordered by its ID. An ID is any key that tells workspaces apart: a
// number, or Hyprland's address. Special workspaces aren't on the bar. Each is
// {id, ids, name, standing, home}, id being null for a standing one that
// isn't made yet. A standing name matches a workspace's without case, as
// one typed at the prompt does, so `In` made by hand is still home's place.
//
// A workspace spanning several monitors has a Hyprland workspace for each
// monitor's part, NAME@OUT on all but the main one (span.mjs, SPEC.md
// §6.5, Monitors). The bar lists it once: `ids` are all its parts' IDs,
// and `id` is the main part's, or the part made first (the highest order)
// while it has none. It takes its place in the order from its oldest part
// (the highest order), so a main part made again when you go back, with a
// newer one, doesn't move it.
export function workspaceOrder(workspaces, standing) {
    const byName = new Map();
    // Workspaces Hyprland destroyed once all their windows were minimized
    // (SPEC.md §6.7): their windows wait on special:minimized:NAME.
    const waiting = [];
    for (const w of workspaces) {
        const raw = String(w.name ?? "");
        const from = minimizedFrom(raw);
        if (from !== null) {
            waiting.push({ name: workspaceOf(from) });
            continue;
        }
        const order = Number.isInteger(w.order) ? w.order : w.id;
        if (w.id === null || w.id === undefined || !Number.isInteger(order) || raw.startsWith("special:")) {
            continue;
        }
        const name = workspaceOf(raw);
        const main = raw === name;
        const ws = byName.get(name);
        if (!ws) {
            byName.set(name, { id: w.id, ids: [w.id], name, main, order, idOrder: order });
            continue;
        }
        ws.ids.push(w.id);
        ws.order = Math.max(ws.order, order);
        if ((main && !ws.main) || (main === ws.main && order > ws.idOrder)) {
            ws.id = w.id;
            ws.idOrder = order;
            ws.main = main;
        }
    }
    const real = [...byName.values()];
    const taken = new Set();
    const out = [];
    standing.forEach((name, i) => {
        const exact = real.find((w) => w.name === name && !taken.has(w.id));
        const found = exact ?? real.find((w) => sameName(w.name, name) && !taken.has(w.id));
        if (found) {
            taken.add(found.id);
        }
        out.push({
            id: found ? found.id : null,
            ids: found ? found.ids : [],
            name: found ? found.name : name,
            standing: true,
            home: i === 0,
        });
    });
    const rest = real.filter((w) => !taken.has(w.id));
    const named = rest.filter((w) => w.order < 0).sort((a, b) => b.order - a.order);
    const numbered = rest.filter((w) => w.order > 0).sort((a, b) => a.order - b.order);
    for (const w of named.concat(numbered)) {
        out.push({ id: w.id, ids: w.ids, name: String(w.name || w.id), standing: false, home: false });
    }
    // One whose windows are all minimized stays on the bar, as on tidewm,
    // where the workspace itself waits: not made, as a standing one not
    // made yet is, so going there by name makes it again and shows its
    // tray. Each comes once, after the rest, by name, as the overview
    // lists them: Hyprland keeps no order for one it destroyed.
    waiting.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
    for (const w of waiting) {
        if (!out.some((o) => sameName(o.name, w.name))) {
            out.push({ id: null, ids: [], name: w.name, standing: false, home: false, minimized: true });
        }
    }
    return out;
}

// A name as the bar shows it: cut with an ellipsis past BAR_NAME
// characters, never inside one.
export function barName(name) {
    const chars = [...String(name ?? "")];
    return chars.length > BAR_NAME ? chars.slice(0, BAR_NAME - 1).join("") + "…" : chars.join("");
}

// What one monitor's bar shows: every workspace in workspaceOrder's order,
// each as
//
//   {id, ids, name, label, standing, home, waiting, state, urgent, big,
//    count, app, icons: [{address, app, marked, restoreTo}], more}
//
// where ids are its parts' IDs (workspaceOrder); waiting is one Hyprland
// destroyed whose windows are all minimized (workspaceOrder); label is the name as the
// bar shows it (barName); state is "current" (this monitor's workspace, or
// its part of one spanning monitors), "elsewhere" (shown on another monitor
// only, as when workspaces don't span them), "occupied" or "empty", which a standing workspace not made yet
// always is; urgent is any marked window on it; big is a maximized or
// fullscreen window on it (§6.3); count is how many windows it has, and
// app the first one's app, for the switcher's Workspaces tab; and icons
// are its marked windows' alone, which is all the bar shows (icons).
//
// `monitors` is [{name, workspace}], each monitor's active workspace ID.
// `workspaces` is Hyprland's, [{id, name}], and `standing` the standing
// names. `windows` is [{address, workspace, workspaceName, app, urgent,
// fullscreen}] in the order their icons should appear, workspace being its
// ID and workspaceName its name, which says whether it's minimized and from
// where (minimized.mjs), fullscreen
// being the client's `fullscreen` state from `hyprctl clients` (0 none, 1
// maximized, 2 fullscreen, 3 both), not the 0/1 argument the `fullscreen`
// dispatcher takes (SPEC.md §6.3). `marks` comes from updateMarks, and
// `muted` is the muted list, whose apps' windows are never marked.
export function barWorkspaces({ monitor, monitors, workspaces, windows, marks = NO_MARKS, standing = [], muted = [] }) {
    const current = monitors.find((m) => m.name === monitor)?.workspace;
    const elsewhere = new Set(monitors.filter((m) => m.name !== monitor).map((m) => m.workspace));
    const marked = markedWindows({ windows, marks, muted });
    return workspaceOrder(workspaces, standing).map((ws) => {
        const here = windows.filter((w) => ws.ids.includes(w.workspace));
        // Its minimized windows are on a special workspace, but one wanting
        // attention still shows here (§6.7), made or not.
        const minimized = windows.filter((w) => isMinimizedFromWorkspace(w.workspaceName, ws.name));
        let state = here.length > 0 ? "occupied" : "empty";
        if (ws.ids.includes(current)) {
            state = "current";
        } else if (ws.ids.some((id) => elsewhere.has(id))) {
            state = "elsewhere";
        }
        return Object.assign({
            id: ws.id,
            ids: ws.ids,
            name: ws.name,
            label: barName(ws.name),
            standing: ws.standing,
            home: ws.home,
            waiting: ws.minimized === true,
            state,
            urgent: here.concat(minimized).some((w) => marked.has(w.address)),
            big: here.some((w) => w.fullscreen > 0),
            count: here.length,
            app: here.length > 0 ? here[0].app : "",
        }, icons(here.concat(minimized), marked));
    });
}

// Visual and layout metrics for one bar workspace chip (Workspaces.qml,
// SPEC.md §7.2): urgent windows show a 2 px amber ring around each full
// 16x16 app icon (20x20 outer), leaving the chip in its normal fill and text
// (and lifting an empty urgent workspace to the occupied surface so its name
// stays readable). When the 5x5 maximized/fullscreen corner mark (`big`,
// 3..8 px from the right edge) sits beside ringed icons, extra right padding
// keeps it clear of the ring.
export function chipStyle(ws) {
    const urgent = ws.urgent === true;
    const hasIcons = Array.isArray(ws.icons) && ws.icons.length > 0;
    const empty = ws.state === "empty" && !urgent;
    const current = ws.state === "current";
    const elsewhere = ws.state === "elsewhere";
    const leftPad = empty ? 4 : 7;
    const rightPad = empty ? 4
        : hasIcons ? (ws.big ? 11 : (ws.more > 0 ? 7 : 5))
        : 7;
    return {
        empty,
        hasIcons,
        fill: current ? "accentBg" : empty ? "transparent" : "surface",
        ink: current ? "accentFg" : empty ? "fgFaint" : "fg",
        borderWidth: elsewhere ? 1.5 : 0,
        borderColor: "accent",
        minWidth: empty ? 24 : 28,
        padWidth: leftPad + rightPad,
        leftPad,
        rightPad,
        contentOffset: (leftPad - rightPad) / 2,
        moreInk: current ? "accentFg" : "urgent",
        fallbackDot: urgent && !hasIcons,
    };
}

// Outer box, corner radius, ring width and inner margin for one app icon on a
// workspace chip: a marked window keeps its icon at full 16x16 inside its
// 2 px amber ring (20x20 outer, radius 6).
export function iconStyle(icon) {
    const marked = icon.marked === true;
    return {
        size: marked ? 20 : 16,
        radius: marked ? 6 : 4,
        borderWidth: marked ? 2 : 0,
        margin: marked ? 2 : 0,
    };
}

// The name of the workspace `notches` of scrolling over the bar go to from
// the one with ID `current`, in the bar's order (`list`, from
// barWorkspaces or workspaceOrder): one step per notch, toward the next
// for a positive count and the previous for a negative one, stopping at
// either end, where Super+PgUp/PgDn wrap round. null means stay: no whole notch,
// already at the end, or on a workspace the bar doesn't list (a special
// one), which has no neighbors.
export function scrollTarget(list, current, notches) {
    const steps = Math.trunc(notches);
    const i = list.findIndex((w) => (w.ids ?? (w.id === null ? [] : [w.id])).includes(current));
    if (i < 0 || !steps) {
        return null;
    }
    const target = Math.min(list.length - 1, Math.max(0, i + steps));
    return target === i ? null : list[target].name;
}

// Each workspace's layout mode, as the layout announces it (LayoutData),
// kept by workspace key (workspaceKey). From Hyprland 0.57 a key is a
// workspace's name, which may be any name, `__proto__` or `toString`
// included, so each is stored under a prefix no object property has.
export const NO_MODES = Object.freeze({});

export function withMode(modes, key, mode) {
    return Object.assign({}, modes, { [`ws:${key}`]: mode });
}

// The mode heard for workspace `key`, or undefined.
export function modeOf(modes, key) {
    const k = `ws:${key}`;
    return Object.prototype.hasOwnProperty.call(modes, k) ? modes[k] : undefined;
}

// What a workspace event on Hyprland's socket says, or null for any other
// event: {type: "created" | "destroyed" | "renamed", id, name}, `id` being
// the workspace's key (workspaceKey). The data is KEY,NAME, KEY an ID
// before Hyprland 0.57 and an address from 0.57, which for a named
// workspace is its name. Either may hold a comma (§6.5), so the split is
// the one whose key is in `keys`, the keys the shell knows; else the one
// whose halves match, as a new named workspace's do; else the first comma.
// Where more than one known key fits, as `in` and `in,docs` both do
// `in,docs,archive`, the event is {type, ambiguous: true, data, ids} with
// the keys that fit, for resolvedEvent to settle against Hyprland's list.
export function workspaceEvent(name, data, keys = []) {
    const types = { createworkspacev2: "created", destroyworkspacev2: "destroyed", renameworkspace: "renamed" };
    const type = types[name];
    if (type === undefined) {
        return null;
    }
    const text = String(data ?? "");
    const commas = [];
    for (let i = text.indexOf(","); i >= 0; i = text.indexOf(",", i + 1)) {
        commas.push(i);
    }
    const known = commas.filter((i) => i > 0 && keys.includes(text.slice(0, i)));
    if (known.length > 1) {
        return { type, ambiguous: true, data: text, ids: known.map((i) => text.slice(0, i)) };
    }
    const at = known[0]
        ?? commas.find((i) => text.slice(0, i) === text.slice(i + 1))
        ?? commas[0];
    if (at === undefined || at === 0) {
        return null;
    }
    return { type, id: text.slice(0, at), name: text.slice(at + 1) };
}

// An ambiguous event (workspaceEvent) settled against `listed`, Hyprland's
// workspaces as `hyprctl workspaces -j` lists them after it: a workspace
// made or renamed is the one whose KEY,NAME is the event's data; one
// destroyed is the one of its keys no longer listed. Null when the list
// doesn't settle it, as when another event changed it first.
export function resolvedEvent(event, listed) {
    const list = Array.isArray(listed) ? listed : [];
    const fits = (id) => event.data.length > id.length && event.data[id.length] === ",";
    if (event.type === "destroyed") {
        const keys = new Set(list.map(workspaceKey));
        const gone = event.ids.filter((id) => fits(id) && !keys.has(id));
        return gone.length === 1 ? { type: event.type, id: gone[0], name: event.data.slice(gone[0].length + 1) } : null;
    }
    const matches = list.filter((w) => {
        const key = workspaceKey(w);
        return key !== null && event.ids.includes(key) && `${key},${w.name}` === event.data;
    });
    if (matches.length !== 1) {
        return null;
    }
    const id = workspaceKey(matches[0]);
    return { type: event.type, id, name: event.data.slice(id.length + 1) };
}

// The home workspace's ID after `event` (workspaceEvent), from `id`, the
// one before (null while it isn't made): a workspace made under home's
// name is home, and home destroyed is gone. A rename doesn't move it: the
// shell renames it back (homeRenamed).
export function homeIdAfter(id, event, home) {
    if (event === null) {
        return id;
    }
    if (event.type === "created" && event.name === home) {
        return event.id;
    }
    if (event.type === "destroyed" && event.id === id) {
        return null;
    }
    return id;
}

// Whether `event` renamed the home workspace (ID `id`) away from `home`,
// which the shell undoes: home can't be renamed (§6.5).
export function homeRenamed(id, event, home) {
    return event !== null && event.type === "renamed" && id !== null && event.id === id && event.name !== home;
}

// Whether renaming workspace `from` to `to` would collide with another live
// Hyprland 0.57 workspace whose `addressable_name` (`w.id`, or its base name
// before `@OUT`) is still `to` after an external rename. Returns that
// workspace's display name, or null when no other workspace holds address `to`.
export function addressClash(workspaces, from, to) {
    if (!Array.isArray(workspaces) || typeof to !== "string" || to === "") {
        return null;
    }
    for (const w of workspaces) {
        const raw = String(w?.name ?? "");
        if (raw === "" || raw.startsWith("special:")) {
            continue;
        }
        const display = workspaceOf(raw);
        if (sameName(display, from)) {
            continue;
        }
        if (typeof w?.id === "string" && w.id !== "" && !/^-?\d+$/.test(w.id)) {
            if (workspaceOf(w.id) === to) {
                return display;
            }
        }
    }
    return null;
}

// Launches the name prompt sent to a workspace whose askForName is on
// (SPEC.md §6.5), so the window each opens there, through its grant,
// doesn't ask again: newest first, each {apps, at}, `apps` the classes
// its window may have (`*` for any, as the focus guard's grant reads it)
// and `at` the answer's time in seconds. One
// is good for HOME_LAUNCH_SECONDS: the guard's grant holds 10 s from
// `tide launch` making it, after the answer, and a window that opens
// later opens where you are, like any other.
export const HOME_LAUNCH_SECONDS = 15;
export const NO_HOME_LAUNCHES = Object.freeze([]);

function liveLaunches(launches, now) {
    return launches.filter((l) => now - l.at >= 0 && now - l.at <= HOME_LAUNCH_SECONDS);
}

// A launch answered home at `now`.
export function homeLaunched(launches, apps, now) {
    const list = Array.isArray(apps) && apps.length > 0 ? apps.slice() : ["*"];
    return [{ apps: list, at: now }].concat(liveLaunches(launches, now)).slice(0, 20);
}

// A window of class `cls` that would ask where it opened, at `now`:
// {launches, launched}, launched saying it's the window of a launch sent
// there, which that launch is then done with, so it stays without asking.
export function homeLaunchWindow(launches, cls, now) {
    const live = liveLaunches(launches, now);
    // The oldest first, as a grant goes to the first window it matches.
    for (let i = live.length - 1; i >= 0; i--) {
        if (live[i].apps.some((a) => a === "*" || sameApp(a, cls))) {
            return { launches: live.filter((_, j) => j !== i), launched: true };
        }
    }
    return { launches: live, launched: false };
}

// Whether the window Hyprland describes as `client`, just first focused,
// asks for a workspace (SPEC.md §6.5): {ask, launches}. It asks when
// promptWanted says so for the Workspaces `settings`, unless it's the
// window of a launch answered with a workspace that asks
// (homeLaunchWindow), which keeps it without asking, since Esc there
// would close it.
export function windowPrompt(client, { settings, resolved = {}, launches, now }) {
    if (!promptWanted(client, settings, resolved)) {
        return { ask: false, launches };
    }
    const w = homeLaunchWindow(launches, client.class, now);
    return { ask: !w.launched, launches: w.launches };
}
