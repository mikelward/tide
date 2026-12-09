// Named workspaces (SPEC.md §6.5): what a name may be, how one typed
// matches the ones there are, and the Workspaces settings
// (workspaces.json and workspaces.local.json, §16), as pure functions the
// QML binds to.

import { jsonError } from "./clocks.mjs";
import { isAlnum, match } from "./fuzzy.mjs";
import { workspaceOf } from "./span.mjs";

// The longest a name may be, in characters.
export const MAX_NAME = 32;

// The standing workspaces when no file names any: the first is the home
// workspace (§6.5).
export const DEFAULT_STANDING = Object.freeze(["in", "re", "oc", "me"]);

// What each setting is when no file sets it. A null workspaceSettings is
// one no file sets: then no workspace asks for a name and nothing is
// pinned (workspaceSettingsOf).
export const DEFAULT_SETTINGS = Object.freeze({
    standing: DEFAULT_STANDING,
    inApps: Object.freeze([]),
    namePatterns: Object.freeze([]),
    muted: Object.freeze([]),
    workspaceSettings: null,
});

// What a workspace's entry in workspaceSettings may set (SPEC.md §6.5):
// whether a new window there asks for a workspace's name, the apps that
// start and open there, and the apps tide's close keys leave open there.
export const WORKSPACE_FIELDS = Object.freeze(["askForName", "startApps", "pinnedApps"]);

// What a workspace's name can't hold: quotes, backslashes, `@` and control
// characters. A name goes into Hyprland's `name:` selectors, Lua strings,
// JSON over IPC, a FIFO and the shell's command lines; with none of these
// in it, no quoting can go wrong anywhere it goes. `@` marks a monitor's
// part of a workspace (span.mjs, SPEC.md §6.5, Monitors).
export const UNSAFE = /["'`\\@\u0000-\u001f\u007f]/;

// A name as typed, made one: trimmed, and refused if it's empty, runs over
// more than one line, holds an UNSAFE character or is longer than
// MAX_NAME. {name} or {error}.
export function checkName(text) {
    const name = String(text ?? "").trim();
    if (name === "") {
        return { error: "a workspace needs a name" };
    }
    if (/[\n\r]/.test(name)) {
        return { error: "a workspace's name is one line" };
    }
    if (UNSAFE.test(name)) {
        return { error: "a workspace's name can't have quotes, backslashes, @ or control characters" };
    }
    if ([...name].length > MAX_NAME) {
        return { error: `a workspace's name is at most ${MAX_NAME} characters` };
    }
    return { name };
}

// An app ID as every comparison of one sees it: trimmed, lowercase, and
// without a `.desktop` suffix, so a desktop ID, a window class and an app
// name meet on equal terms (`org.telegram.desktop` is `org.telegram`). The
// one normalization for writing, checking and matching app IDs: home's
// apps (inAppPatterns, isHomeApp), muted entries (checkMuteEntry, and
// mute.mjs through isHomeApp) and the focus guard's matching (workspaces.mjs's
// sameApp), so no two of them can disagree about an ID.
export function normalizeAppId(id) {
    return String(id ?? "").trim().toLowerCase().replace(/\.desktop$/, "");
}

// Whether a window class and a notification's app name the same app, as
// the focus guard matches them (hypr/tide/focus.lua's same_id):
// case-insensitively, without a `.desktop` suffix, and with a bare name
// matching the last part of a qualified one, so `nautilus` matches
// `org.gnome.Nautilus`, while `org.example.chat` and `com.example.chat`
// stay apart.
export function sameApp(a, b) {
    const x = normalizeAppId(a);
    const y = normalizeAppId(b);
    if (x === "" || y === "") {
        return false;
    }
    if (x === y) {
        return true;
    }
    const xBare = !x.includes(".");
    if (xBare === !y.includes(".")) {
        return false;
    }
    const [bare, qualified] = xBare ? [x, y] : [y, x];
    return qualified.split(".").pop() === bare;
}

// Whether two names are the same workspace's: case doesn't count.
export function sameName(a, b) {
    return String(a ?? "").toLowerCase() === String(b ?? "").toLowerCase();
}

// The name in `names` that `typed` matches, ignoring case, or null: a name
// typed at the prompt uses the workspace already there, in the case it was
// made with.
export function matchName(names, typed) {
    return names.find((n) => sameName(n, typed)) ?? null;
}

// The home workspace's name: the first standing one.
export function homeName(settings) {
    return (settings.standing ?? DEFAULT_STANDING)[0];
}

function isObject(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}

function listError(key, value) {
    if (!Array.isArray(value)) {
        return `${key} must be a list`;
    }
    const bad = value.findIndex((v) => typeof v !== "string" || v.trim() === "");
    return bad >= 0 ? `${key} must list text, not ${JSON.stringify(value[bad])} at ${bad + 1}` : null;
}

// Why one file's settings can't be taken, or null.
function settingsError(value) {
    if (!isObject(value)) {
        return "expected an object of settings";
    }
    for (const key of Object.keys(value)) {
        if (!Object.prototype.hasOwnProperty.call(DEFAULT_SETTINGS, key)) {
            return `${key} isn't a setting (standing, inApps, namePatterns, muted or workspaceSettings)`;
        }
        if (key === "workspaceSettings") {
            const err = workspaceSettingsError(value[key]);
            if (err) {
                return err;
            }
            continue;
        }
        // A bad muted entry is dropped alone (checkMuted), not the file.
        if (key === "muted") {
            if (!Array.isArray(value[key])) {
                return "muted must be a list";
            }
            continue;
        }
        const err = listError(key, value[key]);
        if (err) {
            return err;
        }
    }
    if (value.namePatterns !== undefined) {
        const checked = checkPatterns(value.namePatterns);
        if (checked.error) {
            return checked.error;
        }
    }
    if (value.standing !== undefined) {
        if (value.standing.length === 0) {
            return "standing must name at least one workspace, the first being home";
        }
        const seen = [];
        for (const raw of value.standing) {
            const checked = checkName(raw);
            if (checked.error) {
                return `standing: ${JSON.stringify(raw)}: ${checked.error}`;
            }
            if (checked.name !== raw) {
                return `standing: ${JSON.stringify(raw)} has space around it`;
            }
            if (matchName(seen, raw) !== null) {
                return `standing names ${JSON.stringify(raw)} twice`;
            }
            seen.push(raw);
        }
    }
    return null;
}

// Why `value`, a file's workspaceSettings, can't be taken, or null: an
// object whose keys are workspaces' names, each named once, ignoring case,
// and whose values set only WORKSPACE_FIELDS: askForName true or false,
// startApps and pinnedApps lists of apps as inApps lists them.
function workspaceSettingsError(value) {
    if (!isObject(value)) {
        return "workspaceSettings must be an object, each key a workspace's name";
    }
    const seen = [];
    const seenStart = Object.create(null);
    for (const name of Object.keys(value)) {
        const named = `workspaceSettings: ${JSON.stringify(name)}`;
        const checked = checkName(name);
        if (checked.error) {
            return `${named}: ${checked.error}`;
        }
        if (checked.name !== name) {
            return `${named} has space around it`;
        }
        if (matchName(seen, name) !== null) {
            return `workspaceSettings names ${JSON.stringify(name)} twice`;
        }
        seen.push(name);
        const v = value[name];
        if (!isObject(v)) {
            return `${named} must be an object, with askForName, startApps or pinnedApps`;
        }
        for (const field of Object.keys(v)) {
            if (!WORKSPACE_FIELDS.includes(field)) {
                return `${named}: ${field} isn't a setting (askForName, startApps or pinnedApps)`;
            }
        }
        if (v.askForName !== undefined && typeof v.askForName !== "boolean") {
            return `${named}: askForName must be true or false, not ${JSON.stringify(v.askForName)}`;
        }
        if (v.startApps !== undefined) {
            const err = listError(`${named}: startApps`, v.startApps);
            if (err) {
                return err;
            }
            for (const app of v.startApps) {
                const key = startAppKey(app);
                if (seenStart[key] !== undefined && !sameName(seenStart[key], name)) {
                    return `${named}: startApps lists ${JSON.stringify(app)}, which is already on ${JSON.stringify(seenStart[key])}`;
                }
                seenStart[key] = name;
            }
        }
        if (v.pinnedApps !== undefined) {
            const err = listError(`${named}: pinnedApps`, v.pinnedApps);
            if (err) {
                return err;
            }
        }
    }
    return null;
}

// Each workspace's settings in effect (SPEC.md §6.5): workspaceSettings
// as the files have it, or, when neither sets it, none, so no workspace
// asks for a name and nothing is pinned.
export function workspaceSettingsOf(settings) {
    const ws = settings?.workspaceSettings;
    if (ws === null || ws === undefined) {
        return {};
    }
    return ws;
}

// One workspace's settings, {askForName, startApps, pinnedApps}: its
// entry's, the name matched ignoring case and a monitor's part read as its
// workspace (span.mjs). For the home workspace, an unset startApps falls
// back to top-level inApps so older workspaces.json files keep working.
// A workspace with no entry, or a field the entry doesn't set, doesn't
// ask, starts nothing and pins nothing.
export function workspaceSetting(settings, name) {
    const all = workspaceSettingsOf(settings);
    const ws = workspaceOf(name);
    const key = Object.keys(all).find((k) => sameName(k, ws));
    const v = key === undefined ? {} : all[key];
    const home = homeName(settings ?? DEFAULT_SETTINGS);
    let startApps;
    if (Array.isArray(v.startApps)) {
        startApps = v.startApps;
    } else if (home !== undefined && sameName(ws, home) && Array.isArray(settings?.inApps)) {
        const claimed = new Set();
        for (const other of Object.keys(all)) {
            if (!sameName(other, home) && Array.isArray(all[other].startApps)) {
                for (const a of all[other].startApps) {
                    claimed.add(startAppKey(a));
                }
            }
        }
        startApps = settings.inApps.filter((a) => !claimed.has(startAppKey(a)));
    } else {
        startApps = [];
    }
    return {
        askForName: v.askForName === true,
        startApps,
        pinnedApps: Array.isArray(v.pinnedApps) ? v.pinnedApps : [],
    };
}

// Every workspace that has apps configured to start and open there, in
// standing order followed by any extra workspaceSettings entries:
// [{workspace, apps}]. Home inherits top-level inApps when its own
// startApps isn't set.
export function workspaceStartApps(settings) {
    const out = [];
    const seen = [];
    const add = (ws) => {
        if (!ws || matchName(seen, ws) !== null) {
            return;
        }
        seen.push(ws);
        const apps = workspaceSetting(settings, ws).startApps;
        if (apps.length > 0) {
            out.push({ workspace: ws, apps });
        }
    };
    for (const ws of settings?.standing ?? DEFAULT_STANDING) {
        add(ws);
    }
    const all = workspaceSettingsOf(settings);
    for (const ws of Object.keys(all)) {
        add(ws);
    }
    return out;
}

// Whether a new window on the workspace named `name`, or a launch from it,
// asks for a workspace (askForName).
export function asksForName(settings, name) {
    return workspaceSetting(settings, name).askForName;
}

// The workspaces whose askForName is on, as workspaceSettings names them.
export function askingWorkspaces(settings) {
    const all = workspaceSettingsOf(settings);
    return Object.keys(all).filter((k) => all[k].askForName === true);
}

// Every app a setting lists, home's inApps and each workspace's startApps
// and pinnedApps, for the lookups of their programs' classes (homeAppPrograms).
export function listedApps(settings) {
    const all = workspaceSettingsOf(settings);
    return (settings?.inApps ?? []).concat(
        ...Object.keys(all).map((k) => all[k].startApps ?? []),
        ...Object.keys(all).map((k) => all[k].pinnedApps ?? []),
    );
}

// A minimized window's workspace, special:minimized:NAME (minimized.mjs,
// which imports this, so it's spelled out here): it's pinned on NAME still.
const MINIMIZED = /^special:minimized:(?=.)/;

// The workspace a window of class `cls` on the Hyprland workspace named
// `workspace` is pinned on, or null: it is when its app is one of that
// workspace's pinnedApps, matched as home's apps are (isHomeApp, with
// `resolved` as there). tide's close actions leave such a window open.
export function pinnedOn(cls, workspace, settings, resolved = {}) {
    const ws = workspaceOf(String(workspace ?? "").replace(MINIMIZED, ""));
    if (ws === "" || ws.startsWith("special:")) {
        return null;
    }
    return isHomeApp(cls, workspaceSetting(settings, ws).pinnedApps, resolved) ? ws : null;
}

// The notification a close refused for a window pinned on `workspace`
// says (SPEC.md §6.5), as hypr/tide/pinned.lua's says it.
export function pinnedNotice(workspace) {
    return { summary: "Pinned window", body: `It's pinned on ${workspace}, so it stays open.` };
}

// One file's settings: {settings} or {error}.
export function parseWorkspaceSettings(text) {
    let value;
    try {
        value = JSON.parse(text);
    } catch (e) {
        return { error: jsonError(text) };
    }
    const err = settingsError(value);
    return err ? { error: err } : { settings: value };
}

// A site entry in `muted`: `site:` and a host.
const MUTED_SITE = /^site:([a-z0-9-]+(\.[a-z0-9-]+)*)$/i;

// One `muted` entry as written (SPEC.md §9, Muted apps): {entry}, trimmed,
// or {error} saying what's wrong with it. An entry is an app ID, any text
// without control characters (a notification's app name, the fallback when
// it gives no desktop entry, may have spaces: `Example App`), or
// `site:HOST`. The one check for both sides: loading the list, and the
// mute actions before they write an entry (mute.mjs's toggledMuted), so
// nothing they write is refused when it's read back.
export function checkMuteEntry(raw) {
    if (typeof raw !== "string" || raw.trim() === "") {
        return { error: "isn't an app or a site" };
    }
    const entry = raw.trim();
    if (/^site:/i.test(entry)) {
        return MUTED_SITE.test(entry) ? { entry } : { error: "names no host" };
    }
    if (/[\u0000-\u001f\u007f]/.test(entry)) {
        return { error: "isn't an app ID" };
    }
    // Valid only if something's left once normalized, as it's compared
    // (`.desktop` alone would match nothing).
    return normalizeAppId(entry) === "" ? { error: "isn't an app ID" } : { entry };
}

// The `muted` list with its bad entries dropped: {entries, errors}, each
// error naming the setting and the entry (checkMuteEntry).
export function checkMuted(list) {
    const entries = [];
    const errors = [];
    (Array.isArray(list) ? list : []).forEach((raw, i) => {
        const checked = checkMuteEntry(raw);
        if (checked.error) {
            errors.push(`muted: ${JSON.stringify(raw)} at ${i + 1} ${checked.error}`);
        } else {
            entries.push(checked.entry);
        }
    });
    return { entries, errors };
}

// The settings in effect from workspaces.json and workspaces.local.json,
// each the file's text or null when it doesn't exist. Every setting is a
// list, so the local file's replaces the shared one's whole (§16.1). A
// file that's wrong keeps `lastGood`, and `errors` names each file that is.
// A bad entry in `muted` only drops that entry, and `warnings` names it:
// {settings, errors, warnings}.
export function loadWorkspaceSettings(sharedText, localText, lastGood = DEFAULT_SETTINGS) {
    const errors = [];
    const warnings = [];
    const settings = Object.assign({}, DEFAULT_SETTINGS);
    for (const [name, text] of [["workspaces.json", sharedText], ["workspaces.local.json", localText]]) {
        if (text === null || text === undefined) {
            continue;
        }
        const parsed = parseWorkspaceSettings(text);
        if (parsed.error) {
            errors.push(`${name}: ${parsed.error}`);
            continue;
        }
        const found = Object.assign({}, parsed.settings);
        if (found.muted !== undefined) {
            const checked = checkMuted(found.muted);
            found.muted = checked.entries;
            warnings.push(...checked.errors.map((e) => `${name}: ${e}`));
        }
        Object.assign(settings, found);
    }
    return errors.length > 0 ? { settings: lastGood, errors, warnings } : { settings, errors, warnings };
}

// workspaces.local.json's text with `muted` set to `list`, keeping the
// rest of it: {text}, or {error} when the file isn't a settings object, so
// a hand edit gone wrong isn't overwritten. `localText` is null when the
// file doesn't exist.
export function withMuted(localText, list) {
    let value = {};
    if (localText !== null && localText !== undefined && localText.trim() !== "") {
        try {
            value = JSON.parse(localText);
        } catch (e) {
            return { error: `workspaces.local.json: ${jsonError(localText)}` };
        }
        if (!isObject(value)) {
            return { error: "workspaces.local.json: expected an object of settings" };
        }
    }
    return { text: JSON.stringify(Object.assign({}, value, { muted: list }), null, 2) + "\n" };
}

// `s` as a regular expression that matches only it.
function quoted(s) {
    return s.replace(/[\\^$.*+?()[\]{}|]/g, "\\$&");
}

// What an `inApps` entry is (SPEC.md §6.5), or null for a blank one:
// - {kind: "url", url, host}: a web address, which home starts as a Chrome
//   `--app` window (`tide web-app`), and whose site's `--app` windows go
//   home;
// - {kind: "program", app, word}: a bare word, `word` as written (a
//   program's name has case, where a class's doesn't), such as scripts' google-calendar
//   or thunderbird, which home starts as a command, and which is a window
//   class too, as are the classes its launch's grant finds (tide
//   app-classes), so google-calendar takes its chrome-calendar.google.com
//   window;
// - {kind: "site", app, host}: a name shaped like a host, which is a
//   class (org.gnome.Calendar) or a site (calendar.google.com), tried as
//   both, and starts nothing, since which it is can't be told;
// - {kind: "class", app}: any other window class, which starts nothing.
export function homeAppEntry(raw) {
    const text = String(raw ?? "").trim();
    const web = /^https?:\/\/([^/?#\s:@]+)(:[0-9]+)?([/?#]\S*)?$/i.exec(text);
    if (web) {
        return { kind: "url", url: text, host: web[1].toLowerCase() };
    }
    const app = normalizeAppId(text);
    if (app === "") {
        return null;
    }
    if (/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(app)) {
        return { kind: "site", app, host: app };
    }
    if (/^[a-z0-9][a-z0-9_+-]*$/.test(app)) {
        return { kind: "program", app, word: text };
    }
    return { kind: "class", app };
}

// Normalized ownership key for a startApps / inApps entry, matching how
// homeAppEntry normalizes app IDs (trimming, lowercasing, stripping `.desktop`)
// and web addresses (by host), so `firefox` and `firefox.desktop` or
// `https://mail.google.com/` and `mail.google.com` compare equal.
export function startAppKey(raw) {
    const e = homeAppEntry(raw);
    if (e === null) {
        return String(raw ?? "").trim().toLowerCase();
    }
    return e.kind === "url" ? e.host : e.app;
}

// A class as a Hyprland rule matches it: without case, and a bare name as
// the last part of a qualified one. A class may itself end in .desktop
// (org.telegram.desktop); a rule can't normalize the class, so the
// pattern allows the suffix, matching as normalizeAppId does.
function classPattern(app) {
    return app.includes(".") ? `(?i)${quoted(app)}(\\.desktop)?` : `(?i)(.*\\.)?${quoted(app)}(\\.desktop)?`;
}

// A site's Chrome and Chromium `--app` windows and its subdomains', as a
// notification's site matches them (notifications.mjs's
// siteWindowClasses): `chrome-mail.google.com__-Default`.
function sitePattern(host) {
    return `(?i)(chrome|chromium)-([^_]*\\.)?${quoted(host)}_.*-[^-]+`;
}

// The site a Chrome `--app` window's class is of, or null.
function classSite(cls) {
    const m = /^(chrome|chromium)-([^_]+)_.*-[^-]+$/i.exec(String(cls ?? ""));
    return m ? m[2].toLowerCase() : null;
}

// What an "in" app's entries match, in order, once each: {class} for a
// window class, matched as the focus guard matches one (focus.lua's
// same_id), and {site} for a site's Chrome `--app` windows, in any
// profile. `resolved` maps a program entry's app to the classes `tide
// app-classes` found for it; a Chrome `--app` class among them stands for
// its site. inAppPatterns makes Hyprland's patterns of them, and conf's
// close keys match pinned apps by them (hypr/tide/pinned.lua).
export function appMatchers(list, resolved = {}) {
    const out = [];
    const add = (m) => {
        if (!out.some((o) => o.class === m.class && o.site === m.site)) {
            out.push(m);
        }
    };
    for (const raw of list) {
        const e = homeAppEntry(raw);
        if (e === null) {
            continue;
        }
        if (e.kind === "url") {
            add({ site: e.host });
            continue;
        }
        add({ class: e.app });
        if (e.kind === "site") {
            add({ site: e.host });
        }
        if (e.kind === "program") {
            for (const cls of resolved[e.app] ?? []) {
                const site = classSite(cls);
                const app = normalizeAppId(cls);
                if (site !== null) {
                    add({ site });
                } else if (app !== "") {
                    add({ class: app });
                }
            }
        }
    }
    return out;
}

// The window classes an "in" app's entry matches, as RE2 patterns for a
// Hyprland window rule (which matches the whole class, ignoring nothing):
// appMatchers' classes and sites.
export function inAppPatterns(inApps, resolved = {}) {
    const out = [];
    for (const m of appMatchers(inApps, resolved)) {
        const p = m.site !== undefined ? sitePattern(m.site) : classPattern(m.class);
        if (!out.includes(p)) {
            out.push(p);
        }
    }
    return out;
}

// The program entries whose classes are looked up (tide app-classes),
// once each: {app, word}, `app` the key `resolved` keeps them under and
// `word` the program to look up, as written, since a file's name has case.
export function homeAppPrograms(inApps) {
    const out = [];
    for (const raw of inApps) {
        const e = homeAppEntry(raw);
        if (e !== null && e.kind === "program" && !out.some((p) => p.app === e.app)) {
            out.push({ app: e.app, word: e.word });
        }
    }
    return out;
}

// The workspace a window of class `cls` belongs on according to `rules`
// (`{workspaceApps: [{workspace, apps}], resolved}`, or legacy
// `{inApps, home, resolved}`), or null.
export function appWorkspace(cls, rules) {
    if (!rules || typeof rules !== "object") {
        return null;
    }
    const resolved = rules.resolved ?? {};
    if (Array.isArray(rules.workspaceApps)) {
        for (const entry of rules.workspaceApps) {
            if (entry && entry.workspace && isHomeApp(cls, entry.apps ?? [], resolved)) {
                return entry.workspace;
            }
        }
        return null;
    }
    if (Array.isArray(rules.inApps) && isHomeApp(cls, rules.inApps, resolved)) {
        return rules.home ?? "";
    }
    return null;
}

// Per-workspace RE2 window-rule patterns for Hyprland: [{workspace, patterns}]
// for each workspace whose startApps (or home's legacy inApps) resolve to at
// least one pattern.
export function workspaceAppRules(settings, resolved = {}) {
    const out = [];
    for (const entry of workspaceStartApps(settings)) {
        const patterns = inAppPatterns(entry.apps, resolved);
        if (patterns.length > 0) {
            out.push({ workspace: entry.workspace, patterns });
        }
    }
    return out;
}

// Apps' windows that open before a rule covers them (SPEC.md §6.5): at login
// a launcher script's class is known only once its lookup ends, and starting
// apps don't wait for that. The shell notes each window that opens while the
// rules Hyprland has don't cover its class, and after every apply that
// succeeds sends each covered window to its workspace, without following.
// A window is sent at most once, and one that opened under a rule is never
// sent, so a window you move out stays out. `rules` is `{workspaceApps,
// resolved}` (or legacy `{inApps, resolved}`), what the applied rules were
// made from. The list is the noted addresses, newest first, at most 200.
export const NO_UNCOVERED = Object.freeze([]);

// A window opened: noted if the applied rules don't cover its class.
export function uncoveredOpened(list, address, app, rules) {
    if (!address || appWorkspace(app, rules) !== null) {
        return list;
    }
    return [address].concat(list.filter((a) => a !== address)).slice(0, 200);
}

// A window closed: nothing to send.
export function uncoveredClosed(list, address) {
    return list.filter((a) => a !== address);
}

// On tidewm, which has no window rules, the shell is each workspace's apps'
// rule (SPEC.md §5.3, §6.5): a window that opened, {address, app, workspace},
// goes to its configured workspace if the rules cover its app and it isn't
// there already, without being followed, as Hyprland's "silent" rule sends it;
// any other window is noted, as uncoveredOpened notes it, for rules that cover
// it later. {list, moveTo}, `moveTo` the target workspace name or null.
export function workspaceAppArrived(list, w, rules) {
    const target = appWorkspace(w.app, rules);
    if (target === null) {
        return { list: uncoveredOpened(list, w.address, w.app, rules), moveTo: null };
    }
    return { list, moveTo: sameName(workspaceOf(w.workspace), target) ? null : target };
}

// Legacy home-only wrapper kept for callers passing `{inApps, resolved}`.
export function homeAppArrived(list, w, home, rules) {
    const r = workspaceAppArrived(list, w, rules?.workspaceApps ? rules : { inApps: rules?.inApps ?? [], home, resolved: rules?.resolved ?? {} });
    return { list: r.list, move: r.moveTo !== null };
}

// After an apply of `rules`: {list, move}, `move` being [{address, workspace}]
// to send silently. `windows` is [{address, app, workspace}], as Hyprland's
// toplevels give them. A noted window the rules now cover leaves the list, sent
// to its workspace if it's on another non-special workspace; one that's gone
// leaves too; the rest stay noted.
export function workspaceAppSweep(list, windows, rules) {
    const move = [];
    const kept = [];
    for (const address of list) {
        const w = windows.find((x) => x && x.address === address);
        if (!w) {
            continue;
        }
        const target = appWorkspace(w.app, rules);
        if (target === null) {
            kept.push(address);
            continue;
        }
        if (w.workspace && !sameName(workspaceOf(w.workspace), target) && !String(w.workspace).startsWith("special:")) {
            move.push({ address, workspace: target });
        }
    }
    return { list: kept, move };
}

// Legacy home-only wrapper kept for callers passing `{inApps, resolved}`.
export function homeSweep(list, windows, home, rules) {
    const r = workspaceAppSweep(list, windows, rules?.workspaceApps ? rules : { inApps: rules?.inApps ?? [], home, resolved: rules?.resolved ?? {} });
    return { list: r.list, move: r.move.map((m) => m.address) };
}

// What a workspace starts at login, beside Start at login's own list (SPEC.md
// §6.5, §16): {name, argv, program} for each URL and program entry, in
// order. A program starts as Start at login starts a command, unless it's
// running already; a URL as a Chrome `--app` window, which Chrome running
// already doesn't stop, so it's started whatever runs. `program` is the
// command it is, for Start at login to skip the same one in its own list.
export function homeAppLaunches(inApps) {
    const out = [];
    for (const raw of inApps) {
        const e = homeAppEntry(raw);
        if (e === null || out.some((l) => l.name === (e.kind === "url" ? e.url : e.app))) {
            continue;
        }
        if (e.kind === "url") {
            out.push({ name: e.url, argv: ["tide", "launch", "--background", "--", "tide", "web-app", e.url], program: null });
        } else if (e.kind === "program") {
            const word = String(raw).trim();
            out.push({ name: e.app, argv: ["tide", "launch", "--background", "--unless-running", "--", word], program: word });
        }
    }
    return out;
}

// Every workspace's startApps launches at login (in workspaceStartApps order),
// deduplicated across workspaces.
export function workspaceAppLaunches(settings) {
    const all = [];
    for (const entry of workspaceStartApps(settings)) {
        for (const raw of entry.apps) {
            all.push(raw);
        }
    }
    return homeAppLaunches(all);
}

// A Lua string literal holding `s`.
export function luaString(s) {
    let out = '"';
    for (const ch of String(s)) {
        const code = ch.charCodeAt(0);
        if (ch === '"' || ch === "\\") {
            out += "\\" + ch;
        } else if (code < 0x20 || code === 0x7f) {
            out += "\\" + String(code).padStart(3, "0");
        } else {
            out += ch;
        }
    }
    return out + '"';
}

// The pinned apps (SPEC.md §6.5) as conf's close keys match them
// (hypr/tide/pinned.lua): for each workspace that pins any, in
// workspaceSettings' order, {workspace, classes, sites}, appMatchers'
// classes (normalized app IDs) and sites.
export function pinnedMatchers(settings, resolved = {}) {
    const all = workspaceSettingsOf(settings);
    const out = [];
    for (const name of Object.keys(all)) {
        const matchers = appMatchers(all[name].pinnedApps ?? [], resolved);
        if (matchers.length > 0) {
            out.push({
                workspace: name,
                classes: matchers.filter((m) => m.class !== undefined).map((m) => m.class),
                sites: matchers.filter((m) => m.site !== undefined).map((m) => m.site),
            });
        }
    }
    return out;
}

// ~/.config/hypr/tide-workspaces.lua, which conf's hyprland.lua reads as
// data: the home workspace it makes at login and keeps, the standing
// workspaces in order, which its workspace keys step through as the bar
// does, each workspace's auto-routed app patterns (and home's as `in_apps`
// for older configs), the workspaces whose new windows ask for a name,
// which `tide launch` reads, and each workspace's pinned apps, which conf's
// close keys leave open.
export function workspacesLua(settings, resolved = {}) {
    const list = (items, pad = "    ") => items.length === 0 ? "{}" : `{\n${items.map((i) => `${pad}    ${luaString(i)},\n`).join("")}${pad}}`;
    const home = homeName(settings);
    const appRules = workspaceAppRules(settings, resolved);
    const homePatterns = appRules.find((r) => sameName(r.workspace, home))?.patterns ?? [];
    const workspaceApps = appRules.map((r) => "        {\n"
        + `            workspace = ${luaString(r.workspace)},\n`
        + `            patterns = ${list(r.patterns, "            ")},\n`
        + "        },\n");
    const pinned = pinnedMatchers(settings, resolved).map((p) => "        {\n"
        + `            workspace = ${luaString(p.workspace)},\n`
        + `            classes = ${list(p.classes, "            ")},\n`
        + `            sites = ${list(p.sites, "            ")},\n`
        + "        },\n");
    return "-- Written by tide's shell from workspaces.json and workspaces.local.json\n"
        + "-- (tide SPEC.md §6.5, §16); edit those, not this.\n"
        + "return {\n"
        + `    home = ${luaString(home)},\n`
        + `    standing = ${list(settings.standing ?? DEFAULT_STANDING)},\n`
        + `    in_apps = ${list(homePatterns)},\n`
        + `    workspace_apps = ${workspaceApps.length === 0 ? "{}" : `{\n${workspaceApps.join("")}    }`},\n`
        + `    ask_for_name = ${list(askingWorkspaces(settings))},\n`
        + `    pinned = ${pinned.length === 0 ? "{}" : `{\n${pinned.join("")}    }`},\n`
        + "}\n";
}

// Why `pattern` can't name a workspace, or null. It's JavaScript's syntax,
// as the shell runs it in Qt's engine, which has no lookbehind, named
// groups or Unicode property escapes: there those match nothing rather
// than fail, so they're refused here, by name, instead (SPEC.md §6.5,
// §20). It needs a capture group, whose text is the name.
function patternError(pattern) {
    const named = `namePatterns: ${JSON.stringify(pattern)}`;
    if (/\(\?<[=!]/.test(pattern)) {
        return `${named} uses a lookbehind, which the shell's JavaScript doesn't have`;
    }
    if (/\(\?</.test(pattern)) {
        return `${named} uses a named group, which the shell's JavaScript doesn't have`;
    }
    if (/\\[pP]\{/.test(pattern)) {
        return `${named} uses a Unicode property escape, which the shell's JavaScript doesn't have`;
    }
    let groups;
    try {
        // The pattern itself first: one that compiles only with the `|`
        // after it (one ending in a lone backslash) doesn't compile.
        new RegExp(pattern);
        groups = new RegExp(`${pattern}|`).exec("").length - 1;
    } catch (e) {
        return `${named} doesn't compile: ${e.message}`;
    }
    return groups === 0 ? `${named} has no capture group, whose text would be the name` : null;
}

// The title patterns compiled, in order: {patterns} or {error}, naming the
// first that can't be used.
export function checkPatterns(list) {
    const patterns = [];
    for (const p of list) {
        const err = patternError(p);
        if (err) {
            return { error: err };
        }
        patterns.push(new RegExp(p));
    }
    return { patterns };
}

// `text` as a name can be: without UNSAFE characters, runs of space made
// one, and cut to MAX_NAME characters at a word break, where there's one.
function cutName(text) {
    const safe = String(text).split("").filter((c) => !UNSAFE.test(c)).join("").replace(/\s+/g, " ").trim();
    const chars = [...safe];
    if (chars.length <= MAX_NAME) {
        return safe;
    }
    const head = chars.slice(0, MAX_NAME).join("");
    const space = head.lastIndexOf(" ");
    return (chars[MAX_NAME] !== " " && space > 0 ? head.slice(0, space) : head).trim();
}

// A window's title as a name: a trailing " - APP" or " — APP" dropped,
// where APP is its app's name, runs of space made one, and cut to
// MAX_NAME characters at a word break.
export function cleanTitle(title, appName) {
    let t = String(title ?? "").replace(/\s+/g, " ").trim();
    const app = String(appName ?? "").replace(/\s+/g, " ").trim();
    if (app !== "") {
        for (const sep of [" - ", " — "]) {
            if (t.endsWith(sep + app)) {
                t = t.slice(0, t.length - sep.length - app.length).trim();
                break;
            }
        }
    }
    return cutName(t);
}

// Punctuation that clings to a word's end, as in `ABC-123:` or `Docs,`.
const TRAILING_PUNCT = /[.,:;!?|\u2026\-\u2013\u2014]+$/;

// The first word of `text` with its trailing punctuation dropped, passing
// over words left with no letter or digit (a lone `—` or `|`), or "".
export function firstWord(text) {
    for (const word of String(text ?? "").split(/\s+/)) {
        const w = word.replace(TRAILING_PUNCT, "");
        if ([...w].some(isAlnum)) {
            return w;
        }
    }
    return "";
}

// The short name for a window titled `title` from app `appName` (SPEC.md
// §6.5): the first capture group of the first of `patterns` (compiled,
// from checkPatterns) that matches with a group that isn't empty, else
// the cleaned title's first word.
export function shortName(title, appName, patterns) {
    const text = String(title ?? "");
    for (const re of patterns) {
        const m = re.exec(text);
        const group = m && m[1] !== undefined ? m[1].replace(/\s+/g, " ").trim() : "";
        if (group !== "") {
            return cutName(group);
        }
    }
    return firstWord(cleanTitle(text, appName));
}

// Whether a window of class `cls` is one of home's apps (`inApps`), as
// conf's window rules match it (inAppPatterns, with `resolved` as there).
export function isHomeApp(cls, inApps, resolved = {}) {
    const c = normalizeAppId(cls);
    if (c === "") {
        return false;
    }
    return inAppPatterns(inApps, resolved).some((p) => new RegExp(`^(?:${p.replace(/^\(\?i\)/, "")})$`, "i").test(c));
}

// The client at `address` in `hyprctl clients -j`'s list, or null.
export function clientAt(clients, address) {
    return (Array.isArray(clients) ? clients : []).find((c) => c && normalizeAddress(c.address) === address) ?? null;
}

// A window address as Quickshell spells it (workspaces.mjs's
// normalizeAddress), without importing that module, which imports this.
function normalizeAddress(address) {
    const hex = String(address ?? "").trim().toLowerCase().replace(/^0x/, "").replace(/^0+(?=.)/, "");
    return /^[0-9a-f]+$/.test(hex) ? hex : null;
}

// Whether a window Hyprland describes as `client` (an object from
// `hyprctl clients -j`) takes the name prompt as it's first focused: it's
// on a workspace whose askForName is on (any monitor's part of it), tiled,
// has a class or a title (a status popup has neither), and isn't configured
// to start on any workspace (SPEC.md §6.5). `settings` are the Workspaces
// settings.
export function promptWanted(client, settings, resolved = {}) {
    if (!client || typeof client !== "object") {
        return false;
    }
    const cls = String(client.class ?? "");
    const title = String(client.title ?? "");
    const ws = String(client.workspace?.name ?? "");
    const rules = { workspaceApps: workspaceStartApps(settings), resolved };
    return ws !== "" && !ws.startsWith("special:") && asksForName(settings, ws) && client.floating !== true
        && !(cls === "" && title === "") && appWorkspace(cls, rules) === null;
}

// The name prompt's rows for what's typed: first the typed name itself,
// when no workspace has it yet ({name, isNew: true}), then the workspaces
// in `names` (the bar's order) that match it, best first, each {name,
// isNew: false, positions}. Home is one of them, for any window or launch.
// `suggested` says the text is still the one the prompt started with, the
// window's short name: that comes first, as a new name or the workspace
// that has it, and every other workspace follows in the bar's order, since
// you haven't typed anything to filter them by.
// What Enter on a rename prompt does: {name} (with `unchanged: true` if
// identical to `from`), or {error} when the typed name is invalid or already
// used by another workspace (case-insensitively; case-only renames are allowed).
export function renameChoice({ names = [], from = "", typed }) {
    const checked = checkName(typed);
    if (checked.error) {
        return checked;
    }
    if (checked.name === from) {
        return { name: checked.name, unchanged: true };
    }
    const clash = names.find((n) => !sameName(n, from) && sameName(n, checked.name));
    if (clash !== undefined) {
        return { error: `${clash} already exists` };
    }
    return { name: checked.name };
}

export function promptRows({ names, typed, suggested = false, kind = "" }) {
    if (kind === "rename") {
        return [];
    }
    const t = String(typed ?? "").trim();
    const rows = [];
    const existing = matchName(names, t);
    if (t !== "" && existing === null && !checkName(t).error) {
        rows.push({ name: t, isNew: true, positions: [] });
    }
    if (suggested && t !== "") {
        if (existing !== null) {
            rows.push({ name: existing, isNew: false, positions: match(t, existing)?.positions ?? [] });
        }
        for (const n of names) {
            if (n !== existing) {
                rows.push({ name: n, isNew: false, positions: [] });
            }
        }
        return rows;
    }
    const scored = [];
    names.forEach((n, i) => {
        const m = match(t, n);
        if (m) {
            scored.push({ name: n, isNew: false, positions: m.positions, score: m.score, exact: sameName(n, t), i });
        }
    });
    scored.sort((a, b) => (b.exact - a.exact) || (b.score - a.score) || (a.i - b.i));
    for (const r of scored) {
        rows.push({ name: r.name, isNew: false, positions: r.positions });
    }
    return rows;
}

// What Enter on row `selected` does: {name} to go to, or {error} saying
// why nothing can. With no row, it's why the typed name won't do.
export function promptChoice({ rows, selected, typed, kind = "", from = "", names = [] }) {
    if (kind === "rename") {
        return renameChoice({ names, from, typed });
    }
    const row = rows[selected];
    if (row) {
        return { name: row.name };
    }
    const checked = checkName(typed);
    if (checked.error) {
        return checked;
    }
    return { error: "nothing matches" };
}

// The line above the prompt's text, saying what Enter will do.
export function promptHeading(kind, from = "") {
    switch (kind) {
    case "launch": return "Open on the workspace named";
    case "go": return "Go to the workspace named";
    case "move": return "Move this window to the workspace named";
    case "rename": return from ? `Rename ${from} to` : "Rename this workspace to";
    default: return "This window goes to the workspace named";
    }
}

// What Enter on `name` does for `request` (SPEC.md §6.5), one of:
//   {reply: "workspace NAME", answer}  tell a waiting tide launch
//   {launch: argv, cwd, name}           launch it there (Ctrl+Enter)
//   {go: name}                          go there, moving no window
//   {move: address, name}               move the window there, following it
//   {rename: {from, to}}                rename workspace `from` to `to`
// A new name makes the workspace either way: Hyprland makes one on going
// to a name no workspace has.
export function promptAnswer(request, name) {
    if (request.kind === "launch" && request.answer !== undefined) {
        return { reply: `workspace ${name}`, answer: request.answer };
    }
    if (request.kind === "launch") {
        return { launch: request.argv, cwd: request.cwd, name };
    }
    if (request.kind === "go") {
        return { go: name };
    }
    if (request.kind === "rename") {
        return { rename: { from: request.from, to: name } };
    }
    return { move: request.address, name };
}

// What Esc does for `request`: {close: address} for a new window on home,
// {reply: "cancel", answer} for a waiting tide launch, and {} otherwise:
// a launch from Ctrl+Enter doesn't happen, Super+Return stays where you
// are, and Super+Shift+Return leaves the window where it is.
export function promptCancel(request) {
    if (request.kind === "window") {
        return { close: request.address };
    }
    if (request.kind === "launch" && request.answer !== undefined) {
        return { reply: "cancel", answer: request.answer };
    }
    return {};
}

// The prompts waiting their turn (SPEC.md §6.5, §8.1), the first being the
// one shown. A request is {kind, id, ...}:
//   {kind: "window", address}  a new window on home, first focused
//   {kind: "go"}               Super+Return: a workspace to go to, with
//                              or without a window focused
//   {kind: "move", address}    Super+Shift+Return on the focused window
//   {kind: "rename", from}     Rename workspace action on the current workspace
//   {kind: "launch", argv, cwd, apps}  a launch from home or Ctrl+Enter
// One prompt following another isn't the first one's Esc: each waits for
// its own Enter or Esc, or for its window to close. A second go or rename
// while one waits is the same question, so it isn't asked twice.
export const NO_PROMPTS = Object.freeze({ queue: Object.freeze([]), next: 1 });

export function promptQueued(state, request) {
    if (request.address !== undefined && state.queue.some((r) => r.address === request.address)) {
        return state;
    }
    if ((request.kind === "go" || request.kind === "rename") && state.queue.some((r) => r.kind === request.kind)) {
        return state;
    }
    return { queue: state.queue.concat([Object.assign({}, request, { id: state.next })]), next: state.next + 1 };
}

// The prompt with ID `id` answered: it goes, and the next is shown.
export function promptDone(state, id) {
    return { queue: state.queue.filter((r) => r.id !== id), next: state.next };
}

// The window at `address` closed: its prompts go, unanswered.
export function promptWindowGone(state, address) {
    return { queue: state.queue.filter((r) => r.address !== address), next: state.next };
}

// The windows the prompt is waiting to judge (SPEC.md §6.5), so a lookup
// that answers after its window closed is dropped, not queued: `pending`
// opened and not focused yet, `looking` focused, their lookup out. Every
// async answer about a window goes through windowAnswered, which says
// whether the window is still there to act on. At most 100 of each.
export const NO_WINDOWS = Object.freeze({ pending: Object.freeze([]), looking: Object.freeze([]) });

export function windowOpened(state, address) {
    return { pending: [address].concat(state.pending.filter((a) => a !== address)).slice(0, 100), looking: state.looking };
}

// The window was focused: {state, lookup}, lookup saying whether to ask
// Hyprland about it now, which only its first focus does.
export function windowFocused(state, address) {
    if (!state.pending.includes(address)) {
        return { state, lookup: false };
    }
    return {
        state: { pending: state.pending.filter((a) => a !== address), looking: [address].concat(state.looking.filter((a) => a !== address)).slice(0, 100) },
        lookup: true,
    };
}

export function windowClosed(state, address) {
    return { pending: state.pending.filter((a) => a !== address), looking: state.looking.filter((a) => a !== address) };
}

// A lookup about the window at `address` answered: {state, live}, live
// saying whether it's still open, and so may still ask.
export function windowAnswered(state, address) {
    return {
        state: { pending: state.pending, looking: state.looking.filter((a) => a !== address) },
        live: state.looking.includes(address),
    };
}
