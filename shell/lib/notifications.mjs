// Notification popups (SPEC.md §9), as pure functions the QML binds to.
//
// The QML passes Quickshell's NotificationUrgency values in, so this file
// names no Quickshell type.

import { siteAddresses } from "./tabs.mjs";
import { sameApp } from "./workspacenames.mjs";

// How long a popup stays, in ms, by urgency; a critical one stays until
// it's dismissed (0).
export function timeoutFor(urgency, URGENCY) {
    if (urgency === URGENCY.Critical) {
        return 0;
    }
    return urgency === URGENCY.Low ? 4000 : 6000;
}

// At most three popups show; the rest wait their turn, oldest first.
export const MAX_SHOWN = 3;

// How tall the stack of popups may be: all of it when it fits on the
// output below the bar and its margins, else that room, and the rest
// scrolls, so every popup's buttons stay reachable.
export function stackHeight(content, screenHeight, above, below) {
    return Math.max(0, Math.min(content, screenHeight - above - below));
}

// Reply drafts by notification id, as a new map with `id`'s set to `text`,
// or dropped when it's empty. They live outside the popups, which are
// rebuilt on whichever monitor takes focus.
export function withDraft(drafts, id, text) {
    const next = Object.assign({}, drafts);
    if (text) {
        next[id] = text;
    } else {
        delete next[id];
    }
    return next;
}

// The draft notification `id` keeps: its own, or none once an update has
// taken its reply field away, since nothing could send or empty it then.
export function replyDraft(drafts, id, hasInlineReply) {
    return hasInlineReply ? drafts[id] ?? "" : "";
}

// The popups on screen from the queue, oldest first, drawn newest on top.
export function shown(queue) {
    return queue.slice(0, MAX_SHOWN).reverse();
}

// A notification's x-canonical-private-synchronous key, if it has one:
// volume and brightness tools send one so each change replaces the last.
export function syncKey(hints) {
    const key = hints?.["x-canonical-private-synchronous"];
    return typeof key === "string" && key !== "" ? key : null;
}

// The queue after `notification` arrives. One from the same app with the
// same synchronous key takes the place of the one it replaces, whose
// popup goes; anything else joins the end. (A `replaces_id` update needs
// nothing here: Quickshell updates that notification in place.)
export function arrive(queue, notification) {
    const key = syncKey(notification.hints);
    const index = key === null ? -1 : queue.findIndex(n =>
        n !== notification && n.appName === notification.appName && syncKey(n.hints) === key);
    if (queue.includes(notification)) {
        return { queue, replaced: null };
    }
    if (index < 0) {
        return { queue: [...queue, notification], replaced: null };
    }
    const next = [...queue];
    const replaced = next[index];
    next[index] = notification;
    return { queue: next, replaced };
}

// The queue without a notification that's gone (dismissed, expired,
// closed by its app, or replaced).
export function leave(queue, notification) {
    return queue.filter(n => n !== notification);
}

// The app a click grants focus to (§9, §14.3): the desktop entry the
// notification names, else its app name. The focus guard matches either
// against window classes, case-insensitively and by the last part of a
// qualified ID. Null when there's neither.
export function grantId(notification) {
    for (const id of [notification.desktopEntry, notification.appName]) {
        const trimmed = (id ?? "").trim();
        if (trimmed !== "") {
            return trimmed;
        }
    }
    return null;
}

// The hint Chrome names a web notification's site in (§14.4), for a server
// that advertises it: `chat.google.com`, or past 28 characters the
// registered domain alone (`google.com`). Advertising it also keeps Chrome
// from putting the site at the top of the body instead.
export const ORIGIN_HINT = "x-kde-origin-name";

// What the origin hint says, for showing, or "" when it says nothing. It
// isn't always a site: Chrome sends a notification's own context message
// there when it has one.
export function originText(notification) {
    return String(notification.hints?.[ORIGIN_HINT] ?? "").trim();
}

// The site a notification came from, as a lowercase host without a port,
// or null when the origin hint isn't a host (absent, or a context message).
export function siteOf(notification) {
    return siteFrom(originText(notification));
}

// The origin hint's text as shown beside a notification's app name or age
// (§9): the site, now that it's not in the body, so you can see who sent
// it. A context message can run long, so past Chrome's own 28 characters
// it's cut short.
export function originLabel(text) {
    const t = String(text ?? "").trim();
    return t.length > 28 ? t.slice(0, 27) + "…" : t;
}

// `parts` that aren't empty, joined by a middle dot.
export function joinLabel(...parts) {
    return parts.map(p => String(p ?? "").trim()).filter(p => p !== "").join(" · ");
}

// The site in an origin hint's text (siteOf), which the history keeps.
export function siteFrom(text) {
    const m = /^([a-z0-9-]+(?:\.[a-z0-9-]+)*)(?::\d+)?$/.exec(String(text ?? "").trim().toLowerCase());
    return m ? m[1] : null;
}

// The window classes of the browser's `--app` windows for `site` (§14.4),
// the most recently focused first, or [] when none is open. Chrome names
// one `chrome-HOST_PATH-PROFILE` (Chromium `chromium-…`), its URL's path's
// slashes made underscores (`chrome-chat.google.com__-Default`), so the
// host runs to the first underscore; hosts have none. An installed web
// app's class (`chrome-<app id>-Default`) has no underscore and names no
// site, so it never matches. A shortened site (`google.com`) matches its
// subdomains. Every match counts: a site open in two profiles is two
// classes, and Chrome doesn't say which profile sent a notification.
// `browser` is "chrome" or "chromium" (browserOf), so one browser's
// notification doesn't land on the other's window. `windows` is [{app,
// focus}], `focus` being Hyprland's focusHistoryID: 0 for the window
// focused last, -1 for one never focused.
export function siteWindowClasses(site, windows, browser = "chrome") {
    if (!site) {
        return [];
    }
    const best = new Map();
    for (const w of windows) {
        const m = /^(chrome|chromium)-([^_]+)_.*-[^-]+$/i.exec(String(w.app ?? ""));
        if (!m || m[1].toLowerCase() !== browser) {
            continue;
        }
        const host = m[2].toLowerCase();
        if (host !== site && !host.endsWith("." + site)) {
            continue;
        }
        const focus = Number.isInteger(w.focus) && w.focus >= 0 ? w.focus : Infinity;
        if (!best.has(w.app) || focus < best.get(w.app)) {
            best.set(w.app, focus);
        }
    }
    return [...best.keys()].sort((x, y) => best.get(x) - best.get(y));
}

// Which browser's `--app` classes a Chrome or Chromium desktop entry's
// notifications go to.
export function browserOf(id) {
    return /chromium/i.test(String(id ?? "")) ? "chromium" : "chrome";
}

// Whether an app ID (grantId's) is Chrome's or Chromium's own desktop
// entry. Any app can send the origin hint, so a site routes to an `--app`
// window only when Chrome sent it; another app naming a host stays its own.
export function isChrome(id) {
    return /^(?:google-chrome(?:-beta|-unstable|-canary)?|chromium(?:-browser)?|org\.chromium\.chromium|com\.google\.chrome(?:\.[a-z]+)?)$/i.test(String(id ?? "").trim());
}

// The apps a notification marks and a click on it grants (§9, §14.4), as a
// list: for Chrome's notification from a site with `--app` windows open,
// their classes, so Chat's notification goes to the Chat window and not
// every Chrome window; else its grantId alone. null when it names no app.
export function targetApps(notification, windows) {
    const id = grantId(notification);
    const sites = isChrome(id) ? siteWindowClasses(siteOf(notification), windows, browserOf(id)) : [];
    return sites.length > 0 ? sites : id === null ? null : [id];
}

// Which browser family a notification's desktop entry or app name belongs
// to for matching open tabs from `tide-tabs` (tabs.mjs's siteAddresses),
// or null for any other app.
export function tabBrowser(id) {
    const s = String(id ?? "").trim().toLowerCase();
    if (isChrome(s)) {
        return browserOf(s);
    }
    if (/^(?:brave-browser(?:-beta|-nightly)?|com\.brave\.browser)$/.test(s)) {
        return "brave";
    }
    if (/^(?:microsoft-edge(?:-beta|-dev)?|com\.microsoft\.edge)$/.test(s)) {
        return "edge";
    }
    if (/^(?:vivaldi(?:-stable|-snapshot)?|com\.vivaldi\.vivaldi)$/.test(s)) {
        return "vivaldi";
    }
    if (/^(?:opera(?:-beta|-developer)?|com\.opera\.opera)$/.test(s)) {
        return "opera";
    }
    return null;
}

// What a notification marks (§14.4): `{apps, addresses}`, or null when it
// names no app. `apps` is targetApps's list. When a Chromium-family web
// notification has no matching `--app` window open, `addresses` names the
// browser window(s) holding a tab on that site (from `browsers`,
// TabsData's) so only their workspaces turn urgent instead of every
// workspace with a browser window.
export function targetWindows(notification, windows, browsers = {}) {
    const id = grantId(notification);
    if (id === null) {
        return null;
    }
    const site = siteOf(notification);
    const sites = isChrome(id) ? siteWindowClasses(site, windows, browserOf(id)) : [];
    if (sites.length > 0) {
        return { apps: sites, addresses: [] };
    }
    const family = tabBrowser(id);
    const addresses = family !== null
        ? siteAddresses(site, browsers, windows, family, (app) => sameApp(id, app))
        : [];
    return { apps: [id], addresses };
}

// Whether a notification's closing clears the bar marks it made (§14.4):
// a dismissal, which an invoked action is too, or its app closing it does;
// running out of time on screen doesn't, since nobody has looked at its
// window yet. `reasons` is Quickshell's NotificationCloseReason.
export function clearsMarks(reason, reasons) {
    return reason !== reasons.Expired;
}

// The default action, invoked by clicking the popup itself: the one an app
// names "default", which the spec reserves for that.
export function defaultAction(actions) {
    return actions.find(a => a.identifier === "default") ?? null;
}

// The actions shown as buttons: every one but the default.
export function buttons(actions) {
    return actions.filter(a => a.identifier !== "default" && a.text !== "");
}

const ALLOWED = new Set(["b", "i", "u"]);

// A body as Qt's StyledText, from the freedesktop body markup an app may
// send (b, i, u, a and img). Bold, italic and underline stay; links keep
// their text and lose their target, and images go, so a notification can't
// make the shell fetch anything. Everything else is escaped, and line
// breaks are kept.
export function bodyStyled(body) {
    body = String(body);
    const out = [];
    const tag = /<\s*(\/?)\s*([a-zA-Z]+)[^>]*>/g;
    let last = 0;
    // An exec loop: Qt's JavaScript engine has no matchAll.
    for (let m = tag.exec(body); m !== null; m = tag.exec(body)) {
        out.push(escape(String(body).slice(last, m.index)));
        last = m.index + m[0].length;
        const name = m[2].toLowerCase();
        if (ALLOWED.has(name)) {
            out.push(`<${m[1]}${name}>`);
        } else if (name === "br") {
            out.push("<br>");
        } else if (name !== "a" && name !== "img") {
            out.push(escape(m[0]));
        }
    }
    out.push(escape(String(body).slice(last)));
    return out.join("").replace(/\r?\n/g, "<br>");
}

// Entities the app already escaped stay escaped once, not twice.
function escape(text) {
    return text
        .replace(/&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);)/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;");
}

// An app_icon is a themed icon name, or a path or file:// URL to an image
// (the spec allows both). Returns the URL for a path, else null for a name.
export function iconFile(appIcon) {
    if (appIcon.startsWith("file://")) {
        return appIcon;
    }
    return appIcon.startsWith("/") ? `file://${appIcon}` : null;
}

// The theme icon a notification's image names, or null for any other image.
// Quickshell gives an image-path hint that isn't a file as
// "image://icon/NAME", which draws its placeholder when the theme has no
// NAME; the popup drops such an image, and shows the app's icon instead.
export function themedImageName(image) {
    const prefix = "image://icon/";
    if (typeof image !== "string" || !image.startsWith(prefix)) {
        return null;
    }
    const name = image.slice(prefix.length);
    const query = name.indexOf("?");
    return query < 0 ? name : name.slice(0, query);
}

// A popup's countdown, kept in the one NotificationData rather than in each
// monitor's popup, so there's one per notification however many monitors
// draw it. Running, it has a deadline; held, it keeps the time it had left,
// so letting go resumes it rather than starting it over. Each hold has a
// source ("popup" while hovered or replied to, "click" while a click's
// focus grant is recorded, "unseen" while no monitor can show it), and it
// runs again only once every source has let go. A critical popup's (0 ms) never runs out.
export function countdown(ms, now) {
    return Object.freeze({ ms, deadline: ms > 0 ? now + ms : Infinity, left: ms, holders: Object.freeze([]) });
}

export function held(c) {
    return c.holders.length > 0;
}

export function hold(c, source, now) {
    if (c.holders.includes(source)) {
        return c;
    }
    const left = held(c) ? c.left : Math.max(0, c.deadline - now);
    return Object.freeze(Object.assign({}, c, { left, holders: Object.freeze([...c.holders, source]) }));
}

export function release(c, source, now) {
    if (!c.holders.includes(source)) {
        return c;
    }
    const holders = Object.freeze(c.holders.filter(h => h !== source));
    if (holders.length > 0) {
        return Object.freeze(Object.assign({}, c, { holders }));
    }
    return Object.freeze(Object.assign({}, c, { holders, deadline: c.ms > 0 ? now + c.left : Infinity }));
}

// A fresh countdown, as for an update in place, keeping whoever holds it.
export function restarted(c, ms, now) {
    let fresh = countdown(ms, now);
    for (const source of c.holders) {
        fresh = hold(fresh, source, now);
    }
    return fresh;
}

// Whether a running countdown has run out.
export function due(c, now) {
    return !held(c) && now >= c.deadline;
}

// When the next of `countdowns` runs out, or null when none will.
export function nextDeadline(countdowns) {
    const running = countdowns.filter(c => !held(c) && Number.isFinite(c.deadline));
    return running.length === 0 ? null : Math.min(...running.map(c => c.deadline));
}

// Whether a notification shows while Do not disturb is on (§9): only a
// critical one from a system sender gets through. The system senders are
// the shell and the tide tools, which send as "tide" (the
// battery warning among them), and polkit agents. Chrome marks every
// requireInteraction web notification critical, so a critical one from
// anyone else is held like the rest. With `breakThrough` false (the
// Notifications page's "Critical alerts break through", §16), none does.
export function passesDnd(notification, URGENCY, breakThrough = true) {
    return breakThrough && notification.urgency === URGENCY.Critical && isSystemSender(notification);
}

// Whether a notification comes from a system sender: the shell or a tide
// tool ("tide"), or a polkit agent. Do not disturb lets their criticals
// through, and muting never touches them (§9).
export function isSystemSender(notification) {
    return [notification.appName, notification.desktopEntry].some(name => {
        const id = (name ?? "").trim().toLowerCase();
        return id === "tide" || id.includes("polkit");
    });
}

// The notifications in the popup queue that Do not disturb holds: none
// while it's off, else every one that doesn't pass (passesDnd, with
// `breakThrough` as there). The shell
// takes these down whenever anything could change the answer (an arrival,
// an update, turning it on), so one rule covers them all.
export function heldByDnd(queue, dnd, URGENCY, breakThrough = true) {
    return dnd ? queue.filter(n => !passesDnd(n, URGENCY, breakThrough)) : [];
}

// Persistence (§9). A popup that runs out of time, or that Do not disturb
// or a share holds, leaves the queue for `resting`: the notification stays
// live on the server, out of sight, so a click on its center entry can
// still run its actions. It's released when the center lets its entry go
// (unkept), and woken back into the queue by an update in place, which is
// news as a new notification would be.

// {queue, resting, replaced} after `notification` arrives (arrive). A
// synchronous key also matches a resting notification, which is still
// live: the new one takes its place in the history and marks, and it's
// released, rather than lingering beside it.
export function arriveResting(queue, resting, notification) {
    const result = arrive(queue, notification);
    const key = syncKey(notification.hints);
    if (result.replaced || key === null || queue.includes(notification)) {
        return { queue: result.queue, resting, replaced: result.replaced };
    }
    const replaced = resting.find(n =>
        n !== notification && n.appName === notification.appName && syncKey(n.hints) === key) ?? null;
    return { queue: result.queue, resting: replaced ? leave(resting, replaced) : resting, replaced };
}

// The notifications in the popup queue that `isMuted` says are muted
// (SPEC.md §9, Muted apps), shown or still waiting. The shell rests each
// as a popup that times out rests (rest), on arrival, when the muted list
// changes, and when an update makes one muted: one path, so each is
// released alike when the center doesn't keep it.
export function mutedInQueue(queue, isMuted) {
    return queue.filter((n) => isMuted(n));
}

// Rests every muted notification in the popup queue (mutedInQueue) by
// `d.rest`, the timed-out popup's path, which releases what the center
// doesn't keep. On arrival, on an update, and when the muted list changes.
export function restMuted(d) {
    for (const n of mutedInQueue(d.queue(), d.isMuted)) {
        d.rest(n);
    }
}

// A notification arriving (`update` false) or updated in place (`update`
// true), both through one path in one fixed order, so the two can't drift
// apart (SPEC.md §9). `d` is what it acts through:
//   queue(), resting(), setQueue(q), setResting(r)   the popup queue and
//       the resting notifications;
//   isMuted(n)          its app or site is muted (SPEC.md §9, Muted apps);
//   wasResting(n)       it was resting before a config reload;
//   wasCarried(n)       it was carried over a config reload (already marked
//                       when it first arrived; its standing marks persist
//                       in MarkData);
//   restart(n)          an update gets its full time again;
//   record(n, replaced) the center's history records it; `replaced` is the
//       one it replaced on arrival, or null, and undefined for an update;
//   mark(n, replaced)   its attention marks, by its current sender;
//   rest(n)             rest it as a timed-out popup does, releasing it if
//       the center doesn't keep it;
//   holdForDnd()        Do not disturb takes down what it holds.
// The order:
//   1. It arrives, or the update applies: a resting one shows again, as
//      news, unless it's muted.
//   2. The history records it, so it has its entry before anything can
//      release it.
//   3. Its marks (skipped for a notification carried over a config reload,
//      so already-attended notifications don't re-mark every window of
//      their app).
//   4. A muted one rests (restMuted).
//   5. Whatever it replaced goes (expire), and Do not disturb holds.
export function ingest(notification, update, d) {
    let replaced = null;
    if (update) {
        if (d.resting().includes(notification) && !d.isMuted(notification)) {
            const woken = wake(d.queue(), d.resting(), notification);
            d.setQueue(woken.queue);
            d.setResting(woken.resting);
            replaced = woken.replaced;
        }
        d.restart(notification);
    } else {
        const result = d.wasResting(notification)
            ? { queue: d.queue(), resting: [...d.resting(), notification], replaced: null }
            : arriveResting(d.queue(), d.resting(), notification);
        d.setQueue(result.queue);
        d.setResting(result.resting);
        replaced = result.replaced;
    }
    const replacing = replaced !== null ? replaced : (update ? undefined : null);
    d.record(notification, replacing);
    const carried = !update && (d.wasCarried ? d.wasCarried(notification) : notification.lastGeneration === true);
    if (!carried) {
        d.mark(notification, replacing);
    }
    restMuted(d);
    if (replaced) {
        replaced.expire();
    }
    d.holdForDnd();
}

// Whether `notification` is still live on the server: shown or waiting
// in the queue, or resting. A click's grant can outlast the popup, so its
// action runs if it's either.
export function isLive(queue, resting, notification) {
    return queue.includes(notification) || resting.includes(notification);
}

// {queue, resting} after `notification`'s popup goes but the notification
// stays.
export function rest(queue, resting, notification) {
    return {
        queue: leave(queue, notification),
        resting: resting.includes(notification) ? resting : [...resting, notification],
    };
}

// {queue, resting, replaced} after a resting notification is updated in
// place, so its popup shows again (arrive, which may replace another).
export function wake(queue, resting, notification) {
    const result = arrive(queue, notification);
    return { queue: result.queue, resting: leave(resting, notification), replaced: result.replaced };
}

// The resting notifications whose center entry has gone (cleared, past
// the history's cap, or never there for a transient one), to release.
// `keys` holds the entries' keys; `keyOf` turns an id into one.
export function unkept(resting, keys, keyOf) {
    const kept = new Set(keys);
    return resting.filter(n => !kept.has(keyOf(n.id)));
}
