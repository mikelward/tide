// The bar's layout as the Bar page chooses it (SPEC.md §7.1, §16): which of
// its items show, and where, in three zones, left, center and right, each
// in the order you give, kept as appearance.json's barLayout. The center
// zone sits on the bar's true middle, whatever the sides hold: its middle
// item centered on it, or, with an even number, its halves either side.
//
// The items are the bar's top-level groups. The status icons are one item,
// the tray among them, ordered within it as barIcons says (baricons.mjs).
// The clocks are an item of their own, so they go left, center or right as
// the workspaces and the title do. The pills (presenter mode, sharing, the
// mic) and the config errors aren't items: each shows only while it has
// something to say, at the start of the right zone, so a warning is never
// hidden or moved off the side.

export const ZONES = Object.freeze(["left", "center", "right"]);
export const ZONE_LABELS = Object.freeze({ left: "Left", center: "Center", right: "Right" });

// The items the Bar page lists, in today's bar's order: each one's id, the
// name the page gives it, and its zone and whether it shows unless you
// say. The ids are barsettings.mjs's names for the same items.
export const ITEMS = Object.freeze([
    Object.freeze({ id: "logo", label: "Logo", zone: "left", shown: true }),
    Object.freeze({ id: "workspaces", label: "Workspaces", zone: "left", shown: true }),
    Object.freeze({ id: "title", label: "Window title", zone: "center", shown: true }),
    Object.freeze({ id: "icons", label: "Status icons", zone: "right", shown: true }),
    Object.freeze({ id: "clocks", label: "Clocks", zone: "right", shown: true }),
]);

// A stored list (barLayout) as every item of ITEMS once, [{id, label, zone,
// shown}], in the stored order: an id it doesn't know or names twice is
// dropped, a zone it doesn't know is the item's default, and an item it
// leaves out (one added since) goes in after the one it follows by
// default, or first. Anything but a list is the default.
//
// The clocks were once one of the status icons. `icons`, the stored
// barIcons, keeps a choice made there: with no clocks in `stored`, clocks
// turned off among the icons stay off.
export function layoutList(stored, icons) {
    const known = new Map(ITEMS.map((e) => [e.id, e]));
    const out = [];
    for (const v of Array.isArray(stored) ? stored : []) {
        const e = v !== null && typeof v === "object" ? known.get(v.id) : undefined;
        if (e === undefined || out.some((o) => o.id === e.id)) {
            continue;
        }
        out.push({
            id: e.id,
            label: e.label,
            zone: ZONES.includes(v.zone) ? v.zone : e.zone,
            shown: typeof v.shown === "boolean" ? v.shown : e.shown,
        });
    }
    ITEMS.forEach((e, i) => {
        if (out.some((o) => o.id === e.id)) {
            return;
        }
        let at = 0;
        for (let j = i - 1; j >= 0; j--) {
            const found = out.findIndex((o) => o.id === ITEMS[j].id);
            if (found >= 0) {
                at = found + 1;
                break;
            }
        }
        let shown = e.shown;
        if (e.id === "clocks" && Array.isArray(icons)) {
            const was = icons.find((v) => v !== null && typeof v === "object" && v.id === "clocks");
            if (was && typeof was.shown === "boolean") {
                shown = was.shown;
            }
        }
        out.splice(at, 0, { id: e.id, label: e.label, zone: e.zone, shown });
    });
    return out;
}

// Whether a stored list (barLayout) names item `id`. One from before the
// clocks were an item doesn't name them, so their place still comes from
// the old barIcons (layoutList).
export function names(stored, id) {
    return Array.isArray(stored) && stored.some((v) => v !== null && typeof v === "object" && v.id === id);
}

// The list as barLayout stores it: [{id, zone, shown}].
export function stored(list) {
    return list.map((e) => ({ id: e.id, zone: e.zone, shown: e.shown }));
}

// The list as the Bar page shows it: by zone, left, center, right, and in
// the stored order within each.
export function byZone(list) {
    return ZONES.reduce((out, z) => out.concat(list.filter((e) => e.zone === z)), []);
}

// The page's list (byZone) with the item at `i` moved `step` places, as
// barLayout stores it, or null when that would move it off either end. A
// step past the first or last item of its zone moves it into the next
// zone, at that zone's near end, so the arrows reach every place.
export function moved(list, i, step) {
    const shown = byZone(list);
    const item = shown[i];
    if (item === undefined) {
        return null;
    }
    const zone = ZONES.indexOf(item.zone);
    const inZone = shown.filter((e) => e.zone === item.zone);
    const at = inZone.indexOf(item);
    const next = shown.slice();
    if ((step < 0 && at > 0) || (step > 0 && at < inZone.length - 1)) {
        next.splice(i, 1);
        next.splice(i + step, 0, item);
        return stored(next);
    }
    const to = zone + Math.sign(step);
    if (to < 0 || to >= ZONES.length) {
        return null;
    }
    // Into the next zone: the end of the one before, or the start of the
    // one after.
    next.splice(i, 1);
    const moved = Object.assign({}, item, { zone: ZONES[to] });
    const others = next.filter((e) => e.zone === ZONES[to]);
    let where;
    if (step < 0) {
        where = others.length > 0 ? next.indexOf(others[others.length - 1]) + 1 : next.findIndex((e) => ZONES.indexOf(e.zone) > to);
    } else {
        where = others.length > 0 ? next.indexOf(others[0]) : next.findIndex((e) => ZONES.indexOf(e.zone) > to);
    }
    next.splice(where < 0 ? next.length : where, 0, moved);
    return stored(byZone(next));
}

// The list with the item at `i` of the page's list (byZone) shown or not,
// as barLayout stores it.
export function switched(list, i, shown) {
    const item = byZone(list)[i];
    return stored(list.map((e) => (e === item ? Object.assign({}, e, { shown }) : e)));
}

// The list with the item at `i` of the page's list (byZone) in `zone`, at
// that zone's end, as barLayout stores it.
export function zoned(list, i, zone) {
    const item = byZone(list)[i];
    if (item === undefined || !ZONES.includes(zone)) {
        return null;
    }
    const rest = list.filter((e) => e !== item);
    return stored(byZone(rest.concat([Object.assign({}, item, { zone })])));
}

// The gap between two items in a zone, in px: the logo's from the
// workspaces, as the bar has always had it.
export const GAP = 8;
// The pills' gap from the item after them.
export const PILLS_GAP = 10;
// The window title keeps this far from whatever is beside it, so it never
// reads as part of a workspace or an icon.
export const TITLE_GAP = 32;
// Room an item keeps inside its own edges, which counts toward the gaps
// beside it: the clocks' 5 px either side of their text, and the status
// icons' 5 px after the last one (baricons.mjs's END). So the last icon
// sits 10 px from the first clock's text, as icons sit from each other,
// and the clocks' text ends 11 px from the bar's edge, as an icon does.
export const INSETS = Object.freeze({
    clocks: Object.freeze({ left: 5, right: 5 }),
    icons: Object.freeze({ left: 0, right: 5 }),
});

// Where each shown item goes on a bar `width` wide: `sizes` gives each id's
// width (the title's is the width it would like, its text's; one of 0 has
// nothing to show and takes no place), and `pills`
// the width of the pills group, 0 with none showing. `margin` is the room
// at the bar's left and right edges. The left zone runs from the left
// edge, the right zone ends at the right edge with the pills first, and
// the center zone sits on the bar's middle (its pivot, below), moved over
// only as far as it must to clear the sides. The title takes the room its zone leaves, no
// more than it would like. Returns {x, title, pills}: each shown id's x,
// the title's width, and the pills' x.
export function placed(list, sizes, { width, pills = 0, margin = { left: 12, right: 6 } }) {
    // An item with nothing to show, 0 px wide (an empty title, say), takes
    // no place, so it leaves no gap — except a shown title in the center,
    // which keeps its half when other items share the center (and it isn't
    // the middle of an odd center) so they stay put as the title comes and
    // goes.
    const zones = {};
    for (const z of ZONES) {
        zones[z] = list
            .filter((e) => e.zone === z && e.shown && ((sizes[e.id] ?? 0) > 0 || (z === "center" && e.id === "title")))
            .map((e) => e.id);
    }
    const w = (id, title) => (id === "title" ? title : Math.max(0, sizes[id] ?? 0));
    // The gap after `a` and before `b`: wider beside the title, less the
    // room each keeps inside (INSETS).
    const gap = (a, b) => Math.max(0, (a === "title" || b === "title" ? TITLE_GAP : GAP)
        - (INSETS[a]?.right ?? 0) - (INSETS[b]?.left ?? 0));
    const span = (ids, title) => ids.reduce((sum, id, k) => sum + w(id, title) + (k > 0 ? gap(ids[k - 1], id) : 0), 0);
    // The right zone's items, then the pills before them.
    const rightSpan = (title) => span(zones.right, title)
        + (pills > 0 ? pills + (zones.right.length > 0 ? Math.max(0, PILLS_GAP - (INSETS[zones.right[0]]?.left ?? 0)) : 0) : 0);
    const leftEnd = (title) => margin.left + span(zones.left, title);
    const rightStart = (title) => width - margin.right - rightSpan(title);
    const has = (ids) => ids.length > 0;
    const last = (ids) => ids[ids.length - 1];
    // What the right side starts with: the pills, or the right zone's first.
    const rightFirst = pills > 0 ? "pills" : zones.right[0];
    const hasRight = rightFirst !== undefined;
    // Where the right side starts, and where the left ends.
    const rightBound = (title) => (hasRight ? rightStart(title) : width - margin.right);
    // Lay out `ids` relative to the bar's middle (0 is width/2): with an odd
    // number of items, the middle one sits on it; with an even number, the
    // first half ends half a gap before it and the second starts half a gap
    // after. When `title === 0` and `dropTitle` is false, a non-middle title
    // keeps its half so the other items stay put, while drawing nothing and
    // adding no empty edge.
    const centerPlace = (title, dropTitle = false) => {
        const ids = zones.center;
        const midTitle = ids.length % 2 === 1 && ids[Math.floor(ids.length / 2)] === "title";
        const active = title === 0 && (dropTitle || midTitle) ? ids.filter((id) => id !== "title") : ids;
        if (active.length === 0) {
            return { items: [], start: 0, end: 0 };
        }
        const items = [];
        const pushRight = (sub, from) => {
            let at = from;
            sub.forEach((id, i) => {
                if (i > 0) {
                    at += gap(sub[i - 1], id);
                }
                items.push({ id, at });
                at += w(id, title);
            });
        };
        const pushLeft = (sub, endAt) => pushRight(sub, endAt - span(sub, title));
        const vis = (sub) => (title === 0 ? sub.filter((id) => id !== "title") : sub);
        const k = Math.floor(active.length / 2);
        if (active.length % 2 === 1) {
            const mid = active[k];
            const mw = w(mid, title);
            const left = vis(active.slice(0, k));
            const right = vis(active.slice(k + 1));
            if (left.length > 0) {
                pushLeft(left, -mw / 2 - gap(last(left), mid));
            }
            items.push({ id: mid, at: -mw / 2 });
            if (right.length > 0) {
                pushRight(right, mw / 2 + gap(mid, right[0]));
            }
        } else {
            const halfGap = gap(active[k - 1], active[k]) / 2;
            const left = vis(active.slice(0, k));
            const right = vis(active.slice(k));
            if (left.length > 0) {
                pushLeft(left, -halfGap);
            }
            if (right.length > 0) {
                pushRight(right, halfGap);
            }
        }
        const start = items[0].at;
        const tail = items[items.length - 1];
        return { items, start, end: tail.at + w(tail.id, title) };
    };
    // The center's edges: how far left its first visible item may start, and
    // how far right its last may end, clear of the sides by the gap its
    // neighbors call for.
    const loEdge = (title, firstId) => (has(zones.left) ? leftEnd(title) + gap(last(zones.left), firstId) : margin.left);
    const hiEdge = (title, lastId) => rightBound(title) - (hasRight ? gap(lastId, rightFirst) : 0);
    // Where the bar's middle (0 in centerPlace) lands once the center zone
    // is moved over only as far as it must to clear the sides; too crowded
    // to clear both, it keeps clear of the left.
    const centerOrigin = (cp, title) => {
        const lo = loEdge(title, cp.items[0].id);
        const hi = hiEdge(title, last(cp.items).id);
        return Math.max(lo - cp.start, Math.min(width / 2, hi - cp.end));
    };
    // The point in the center zone that sits on the bar's middle while sizing
    // a positive-width centered title, as its distance from the zone's start.
    const pivot = (title) => {
        const ids = zones.center;
        const k = Math.floor(ids.length / 2);
        if (ids.length % 2 === 1) {
            return span(ids.slice(0, k), title) + (k > 0 ? gap(ids[k - 1], ids[k]) : 0) + w(ids[k], title) / 2;
        }
        return ids.length > 0 ? span(ids.slice(0, k), title) + gap(ids[k - 1], ids[k]) / 2 : 0;
    };

    // The title's width: the most its zone leaves once the others are
    // where they'll really be, at most what it would like.
    let title = 0;
    const want = Math.max(0, sizes.title ?? 0);
    const zone = ZONES.find((z) => zones[z].includes("title"));
    if (zone === "center" && want > 0) {
        // The pivot stays on the middle, so the title may grow only until
        // the zone reaches a side. Of each px the title grows, `a` falls
        // before the pivot: all of it in the first half, half of it as the
        // middle item, none in the second half.
        const p0 = pivot(0);
        const c0 = span(zones.center, 0);
        const a = pivot(1) - p0;
        const lo = loEdge(0, zones.center[0]);
        const hi = hiEdge(0, last(zones.center));
        const room = [];
        if (width / 2 - p0 < lo || width / 2 - p0 + c0 > hi) {
            // The zone is moved over even with no title, so the pivot
            // can't stay put: the title takes what's left between the sides.
            room.push(hi - lo - c0);
        } else {
            if (a > 0) {
                room.push((width / 2 - p0 - lo) / a);
            }
            if (a < 1) {
                room.push((hi - width / 2 + p0 - c0) / (1 - a));
            }
        }
        title = Math.min(...room);
    } else if (zone === "left") {
        // Up to where the center really starts, or the right side.
        const cp = centerPlace(0);
        const next = has(cp.items) ? cp.items[0].id : rightFirst;
        const bound = has(cp.items) ? centerOrigin(cp, 0) + cp.start : rightBound(0);
        title = bound - (next !== undefined ? gap(last(zones.left), next) : 0) - leftEnd(0);
    } else if (zone === "right") {
        // From where the center really ends, or the left side.
        const cp = centerPlace(0);
        const before = has(cp.items) ? last(cp.items).id : last(zones.left);
        const bound = has(cp.items) ? centerOrigin(cp, 0) + cp.end : (has(zones.left) ? leftEnd(0) : margin.left);
        title = rightBound(0) - (before !== undefined ? gap(before, rightFirst) : 0) - bound;
    }
    title = Math.max(0, Math.floor(Math.min(want, title)));
    // A title in left or right squeezed to nothing takes no place, so its
    // gaps can't push the others off the bar.
    if (zone !== undefined && zone !== "center" && title === 0) {
        zones[zone] = zones[zone].filter((id) => id !== "title");
    }

    const x = {};
    const lay = (ids, from) => {
        let at = from;
        ids.forEach((id, k) => {
            if (k > 0) {
                at += gap(ids[k - 1], id);
            }
            x[id] = at;
            at += w(id, title);
        });
    };
    lay(zones.left, margin.left);
    lay(zones.right, width - margin.right - span(zones.right, title));
    let cp = centerPlace(title);
    if (title === 0 && has(cp.items) && cp.end - cp.start > hiEdge(0, last(cp.items).id) - loEdge(0, cp.items[0].id)) {
        // Even with no title the center can't clear both sides, so drop the
        // empty title's split gap too rather than push items off the bar.
        cp = centerPlace(0, true);
    }
    if (has(cp.items)) {
        const start = Math.round(centerOrigin(cp, title) + cp.start);
        cp.items.forEach((item) => {
            x[item.id] = start + (item.at - cp.start);
        });
    }
    return { x, title, pills: rightStart(title) };
}
