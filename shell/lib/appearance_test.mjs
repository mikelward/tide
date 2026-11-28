// Tests for appearance.mjs. Local times are New York's, so daylight saving
// changes are real ones (2026: March 8 and November 1).
process.env.TZ = "America/New_York";

import { test } from "node:test";
import assert from "node:assert/strict";
import {
    DEFAULTS, LOCAL, parseTime, parseAppearance, loadAppearance, sunDown,
    scheduled, themeAt, flip, settingsKey, clockTime, schemeCommands, schemeIsDark,
    hookCommand, TELL_IDLE, tellNext, MODE_CHOICES, steppedModeAt, placed, locationRow, resetLocation, withLocation, steppedTime, steppedTimePast, parseCoordinate, withSetting,
    DIM_STRENGTH, SHADOW_COLORS, shadowColor, dimStrength, steppedDim, formatDim, appearanceLua, roundedCorners,
    expandHome, pickCommand, galleryFolders, galleryCommand, galleryThumbnailCommand, galleryThumbnail, gallerySource, newLines, galleryImages, fitsScreens, galleryRows, galleryCollection, galleryCollections, distroName, galleryModeFor, galleryFiltered, GALLERY_MODES, UNSPLASH, moreWallpapers, openCommand, pickedWallpaper, wallpaperCandidates, fileUrl, findCommand, drawableCandidates, wallpaperRecord, recordedWallpaper,
    wallpaperColor, lockColor, WALLPAPER_COLORS, barColor, barColors, barColorReads, barColorChoices, contrast, BAR_CONTRAST,
    wallpaperFrame, framingCaption, previewScreens, previewLayout, previewCandidates,
    POSITIONS, POSITION_CHOICES, BAR_POSITIONS, BAR_CHOICES, barAtBottom, wallpaperPosition, wallpaperPlacement, positionAt, steppedPositionAt, appearanceConf, tideswayConf, joinedConfs, splitConfs, confBorder, newBorder, ROUNDING,
    BORDER_WIDTH, BORDER_WIDTH_MAX, borderWidth, steppedBorder, SHADOW_SIZE, SHADOW_SIZE_MAX, shadowSize, steppedShadow, formatPixels, borderColor,
    SHADOWS, SHADOWS_DEFAULT, shadows, SHADOW_CHOICES, shadowsAt, steppedShadowsAt,
    LOOK_ROOT, lookDir, lookCommand, lookWriteCommand, lookCopied, lookJson, parseLook, lookAt, PLACE_WAIT_MS, placeAwaited } from "./appearance.mjs";
import { execFileSync, spawnSync } from "node:child_process";
import { chmodSync, statSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const at = (y, m, d, h, min = 0) => LOCAL.time(y, m, d, h, min);
const MIN = 60 * 1000;

test("the time zone took", () => {
    assert.equal(new Date(Date.UTC(2026, 6, 1, 12)).getHours(), 8);
});

test("times are 24-hour HH:MM", () => {
    assert.deepEqual(parseTime("07:00"), { h: 7, min: 0 });
    assert.deepEqual(parseTime("7:30"), { h: 7, min: 30 });
    assert.deepEqual(parseTime("23:59"), { h: 23, min: 59 });
    for (const bad of ["24:00", "7", "07:60", "7pm", "", 700, null]) {
        assert.equal(parseTime(bad), null, String(bad));
    }
});

test("a file's settings are checked one by one", () => {
    assert.deepEqual(parseAppearance('{"mode": "sun", "latitude": 51.5, "longitude": -0.1}'),
        { settings: { mode: "sun", latitude: 51.5, longitude: -0.1 } });
    assert.deepEqual(parseAppearance("{}"), { settings: {} });
    assert.match(parseAppearance('{"mode": "auto"}').error, /^mode must be one of "schedule"/);
    assert.match(parseAppearance('{"light": "7am"}').error, /^light must be a time/);
    assert.match(parseAppearance('{"latitude": 91}').error, /^latitude/);
    assert.match(parseAppearance('{"longitude": "0"}').error, /^longitude/);
    assert.equal(parseAppearance('{"moed": "dark"}').error, 'unknown setting "moed"');
    assert.equal(parseAppearance("[]").error, "expected an object of settings");
    assert.match(parseAppearance('{\n"mode": "dark",\n}').error, /^line 3: /);
});

test("no files is the defaults", () => {
    assert.deepEqual(loadAppearance(null, null), { settings: DEFAULTS, errors: [] });
});

test("the local file replaces settings one by one", () => {
    const r = loadAppearance('{"light": "06:30", "dark": "20:00"}', '{"dark": "21:00"}');
    assert.deepEqual(r, { settings: { mode: "schedule", light: "06:30", dark: "21:00" }, errors: [] });
});

test("a bad file keeps the last good settings and names every problem", () => {
    const good = { mode: "dark" };
    const r = loadAppearance('{"mode": 1}', '{"light": "x"}', good);
    assert.equal(r.settings, good);
    assert.deepEqual(r.errors, [
        'appearance.json: mode must be one of "schedule", "sun", "light", "dark"',
        'appearance.local.json: light must be a time like "07:00"',
    ]);
});

test("settings that don't work together are an error at load", () => {
    assert.deepEqual(loadAppearance('{"mode": "sun"}', null).errors,
        ['appearance.json: mode "sun" needs latitude and longitude']);
    assert.deepEqual(loadAppearance('{"mode": "sun"}', '{"latitude": 1}').errors,
        ['appearance.local.json: mode "sun" needs latitude and longitude']);
    assert.deepEqual(loadAppearance('{"light": "08:00", "dark": "08:00"}', null).errors,
        ["appearance.json: light and dark must be different times"]);
    assert.deepEqual(loadAppearance('{"mode": "sun"}', '{"latitude": 51.5, "longitude": -0.1}').errors, []);
});

// Checked against NOAA's solar calculator, to the minute it gives.
function near(actual, expected, what) {
    assert.ok(Math.abs(actual - expected) <= 2 * MIN,
        `${what}: ${new Date(actual).toISOString()}, expected ${new Date(expected).toISOString()}`);
}

const sunAt = (latitude, longitude) => ({ mode: "sun", latitude, longitude });

test("sunrise and sunset in London at midsummer", () => {
    const s = sunAt(51.5074, -0.1278);
    near(scheduled(s, Date.UTC(2026, 5, 21, 1)).next, Date.UTC(2026, 5, 21, 3, 43), "rise");
    near(scheduled(s, Date.UTC(2026, 5, 21, 12)).next, Date.UTC(2026, 5, 21, 20, 21), "set");
});

test("sunrise and sunset in San Francisco at midwinter, setting after midnight UTC", () => {
    const s = sunAt(37.7749, -122.4194);
    near(scheduled(s, Date.UTC(2026, 11, 21, 12)).next, Date.UTC(2026, 11, 21, 15, 21), "rise");
    near(scheduled(s, Date.UTC(2026, 11, 21, 20)).next, Date.UTC(2026, 11, 22, 0, 54), "set");
});

test("sunrise and sunset south of the equator", () => {
    const s = sunAt(-33.8688, 151.2093);
    near(scheduled(s, Date.UTC(2026, 11, 20, 12)).next, Date.UTC(2026, 11, 20, 18, 41), "rise");
    near(scheduled(s, Date.UTC(2026, 11, 21, 0)).next, Date.UTC(2026, 11, 21, 9, 6), "set");
});

test("the sun at the poles", () => {
    assert.equal(sunDown(Date.UTC(2026, 5, 21, 0), 78.2, 15.6), false);
    assert.equal(sunDown(Date.UTC(2026, 11, 21, 12), 78.2, 15.6), true);
});

test("the default schedule is light from 07:00 to 19:00", () => {
    assert.deepEqual(scheduled(DEFAULTS, at(2026, 10, 5, 12)), { dark: false, next: at(2026, 10, 5, 19) });
    assert.deepEqual(scheduled(DEFAULTS, at(2026, 10, 5, 19)), { dark: true, next: at(2026, 10, 6, 7) });
    assert.deepEqual(scheduled(DEFAULTS, at(2026, 10, 6, 6, 59)), { dark: true, next: at(2026, 10, 6, 7) });
    assert.deepEqual(scheduled(DEFAULTS, at(2026, 10, 6, 0, 30)), { dark: true, next: at(2026, 10, 6, 7) });
});

test("a schedule that's dark through the middle of the day still works", () => {
    const s = { mode: "schedule", light: "20:00", dark: "06:00" };
    assert.deepEqual(scheduled(s, at(2026, 10, 5, 12)), { dark: true, next: at(2026, 10, 5, 20) });
    assert.deepEqual(scheduled(s, at(2026, 10, 5, 23)), { dark: false, next: at(2026, 10, 6, 6) });
});

test("the schedule keeps wall time over daylight saving changes", () => {
    // The night clocks go forward, and the night they go back.
    assert.equal(scheduled(DEFAULTS, at(2026, 3, 7, 20)).next, at(2026, 3, 8, 7));
    assert.equal(at(2026, 3, 8, 7) - at(2026, 3, 7, 19), 11 * 60 * MIN);
    assert.equal(scheduled(DEFAULTS, at(2026, 10, 31, 20)).next, at(2026, 11, 1, 7));
    assert.equal(at(2026, 11, 1, 7) - at(2026, 10, 31, 19), 13 * 60 * MIN);
    assert.equal(new Date(at(2026, 11, 1, 7)).getHours(), 7);
});

test("fixed modes never change", () => {
    assert.deepEqual(scheduled({ mode: "dark" }, at(2026, 10, 5, 12)), { dark: true, next: null });
    assert.deepEqual(scheduled({ mode: "light" }, at(2026, 10, 5, 23)), { dark: false, next: null });
});

test("sun mode follows sunrise and sunset", () => {
    const s = sunAt(40.7128, -74.006);
    const noon = scheduled(s, at(2026, 6, 21, 12));
    assert.equal(noon.dark, false);
    near(noon.next, Date.UTC(2026, 5, 22, 0, 31), "sunset");
    const night = scheduled(s, at(2026, 6, 21, 23));
    assert.equal(night.dark, true);
    near(night.next, Date.UTC(2026, 5, 22, 9, 25), "sunrise");
    assert.equal(scheduled(s, at(2026, 6, 22, 3)).dark, true);
});

test("sun mode through polar day and night finds the change months away", () => {
    const s = { mode: "sun", latitude: 78.2, longitude: 15.6 };
    const summer = scheduled(s, at(2026, 6, 21, 12));
    assert.equal(summer.dark, false);
    // The midnight sun there ends late in August.
    assert.ok(summer.next > at(2026, 8, 15, 0) && summer.next < at(2026, 9, 1, 0), new Date(summer.next).toISOString());
    const winter = scheduled(s, at(2026, 12, 21, 12));
    assert.equal(winter.dark, true);
    // And the polar night in the middle of February.
    assert.ok(winter.next > at(2027, 2, 1, 0) && winter.next < at(2027, 3, 1, 0), new Date(winter.next).toISOString());
});

test("the first days of a polar day stay light after the last sunset", () => {
    // At 78.2°N the sun last sets just after midnight on April 19, 2026,
    // local time (UTC+2), and then stays up for months.
    const s = sunAt(78.2, 15.6);
    for (let h = 4; h < 24 * 7; h++) {
        const t = Date.UTC(2026, 3, 19, h);
        assert.equal(scheduled(s, t).dark, false, new Date(t).toISOString());
    }
    assert.ok(scheduled(s, Date.UTC(2026, 3, 19, 4)).next > Date.UTC(2026, 7, 1));
});

test("a flip in a polar day ends when the sun first sets", () => {
    const s = { mode: "sun", latitude: 78.2, longitude: 15.6 };
    const o = flip(s, at(2026, 6, 21, 12), null);
    assert.equal(o.dark, true);
    assert.equal(o.until, scheduled(s, at(2026, 6, 21, 12)).next);
    assert.equal(themeAt(s, o.until + MIN, o).override, null);
});

test("a flip lasts until the schedule's next change", () => {
    const noon = at(2026, 10, 5, 12);
    const o = flip(DEFAULTS, noon, null);
    assert.deepEqual(o, { dark: true, until: at(2026, 10, 5, 19), settings: settingsKey(DEFAULTS) });
    assert.deepEqual(themeAt(DEFAULTS, noon, o), { dark: true, next: at(2026, 10, 5, 19), override: o });
    assert.deepEqual(themeAt(DEFAULTS, at(2026, 10, 5, 18, 59), o).dark, true);
    // At the change, the schedule (dark) takes over, and the flip goes.
    assert.deepEqual(themeAt(DEFAULTS, at(2026, 10, 5, 19), o), { dark: true, next: at(2026, 10, 6, 7), override: null });
    assert.equal(themeAt(DEFAULTS, at(2026, 10, 6, 8), o).dark, false);
});

test("flipping back to the schedule drops the flip", () => {
    const noon = at(2026, 10, 5, 12);
    const o = flip(DEFAULTS, noon, null);
    assert.equal(flip(DEFAULTS, noon + MIN, o), null);
    assert.equal(themeAt(DEFAULTS, noon + MIN, null).dark, false);
});

test("a flip in a fixed mode holds until the settings change", () => {
    const s = { mode: "light" };
    const o = flip(s, at(2026, 10, 5, 12), null);
    assert.deepEqual(o, { dark: true, until: null, settings: settingsKey(s) });
    assert.equal(themeAt(s, at(2027, 1, 1, 12), o).dark, true);
    assert.equal(themeAt({ mode: "light", light: "08:00" }, at(2026, 10, 5, 13), o).dark, false);
});

test("a flip made under other settings is dropped", () => {
    const o = flip(DEFAULTS, at(2026, 10, 5, 12), null);
    const later = { mode: "schedule", light: "07:00", dark: "20:00" };
    assert.deepEqual(themeAt(later, at(2026, 10, 5, 13), o).override, null);
    assert.equal(themeAt(later, at(2026, 10, 5, 13), o).dark, false);
});

test("a flip outlives a change to the dim", () => {
    const noon = at(2026, 10, 5, 12);
    const o = flip(DEFAULTS, noon, null);
    const dimmer = Object.assign({}, DEFAULTS, { dimStrength: 0.12 });
    assert.deepEqual(themeAt(dimmer, noon + MIN, o), { dark: true, next: at(2026, 10, 5, 19), override: o });
});

test("the settings key ignores order", () => {
    assert.equal(settingsKey({ dark: "19:00", mode: "schedule", light: "07:00" }), settingsKey(DEFAULTS));
});

test("clock times are local HH:MM", () => {
    assert.equal(clockTime(at(2026, 10, 5, 7, 5)), "07:05");
    assert.equal(clockTime(at(2026, 10, 5, 19)), "19:00");
});

test("gsettings output names the scheme", () => {
    assert.equal(schemeIsDark("color-scheme: 'prefer-dark'"), true);
    assert.equal(schemeIsDark("color-scheme: 'prefer-light'"), false);
    assert.equal(schemeIsDark("'prefer-dark'\n"), true);
    assert.equal(schemeIsDark("'default'"), false);
    assert.equal(schemeIsDark("gtk-theme: 'Adwaita-dark'"), null);
    assert.equal(schemeIsDark(""), null);
    assert.equal(schemeIsDark(undefined), null);
});

test("the color scheme and GTK theme tell apps", () => {
    assert.deepEqual(schemeCommands(true), [
        ["timeout", "--verbose", "--kill-after=5", "10", "gsettings", "set", "org.gnome.desktop.interface", "color-scheme", "prefer-dark"],
        ["timeout", "--verbose", "--kill-after=5", "10", "gsettings", "set", "org.gnome.desktop.interface", "gtk-theme", "Adwaita-dark"],
    ]);
    assert.deepEqual(schemeCommands(false).map(c => c[c.length - 1]), ["prefer-light", "Adwaita"]);
});

// A gsettings that never returns (dconf not answering) mustn't hold up the
// switches queued behind it.
test("a scheme command that hangs is stopped", () => {
    const dir = mkdtempSync(join(tmpdir(), "scheme-"));
    writeFileSync(join(dir, "gsettings"), "#!/bin/sh\nexec sleep 60\n", { mode: 0o755 });
    const [cmd, ...args] = schemeCommands(true, 1)[0];
    const started = Date.now();
    const r = spawnSync(cmd, args, { env: { ...process.env, LC_ALL: "C", PATH: `${dir}:${process.env.PATH}` } });
    assert.equal(r.status, 124);
    assert.match(r.stderr.toString(), /timeout: sending signal TERM to command .gsettings./);
    assert.ok(Date.now() - started < 10000);
    rmSync(dir, { recursive: true });
});

// Runs hookCommand's command for real, as Launcher would. In the C locale,
// so the messages matched below are timeout's untranslated ones.
function runHook(dir, seconds) {
    const [cmd, ...args] = hookCommand(dir, seconds);
    return spawnSync(cmd, args, { encoding: "utf8", env: { ...process.env, LC_ALL: "C" } });
}

test("no appearance hook is nothing to run", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-hook-"));
    try {
        const r = runHook(dir);
        assert.equal(r.status, 0);
        assert.equal(r.stderr, "");
    } finally {
        rmSync(dir, { recursive: true });
    }
});

test("the appearance hook runs with no arguments", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-hook-"));
    try {
        writeFileSync(join(dir, "appearance-hook"), `#!/bin/sh\necho "ran $#" > "${dir}/out"\n`);
        chmodSync(join(dir, "appearance-hook"), 0o755);
        assert.equal(runHook(dir).status, 0);
        assert.equal(readFileSync(join(dir, "out"), "utf8"), "ran 0\n");
    } finally {
        rmSync(dir, { recursive: true });
    }
});

test("an appearance hook that can't run says so", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-hook-"));
    try {
        writeFileSync(join(dir, "appearance-hook"), "#!/bin/sh\n");
        chmodSync(join(dir, "appearance-hook"), 0o644);
        const r = runHook(dir);
        assert.equal(r.status, 1);
        assert.match(r.stderr, /appearance-hook is not executable/);
    } finally {
        rmSync(dir, { recursive: true });
    }
});

test("telling apps runs one run at a time, and the last tells the latest", () => {
    let r = tellNext(TELL_IDLE, "change");
    assert.equal(r.start, true);
    // Two changes during a run make one more run, after it.
    r = tellNext(r.state, "change");
    assert.equal(r.start, false);
    r = tellNext(r.state, "change");
    assert.equal(r.start, false);
    r = tellNext(r.state, "done");
    assert.equal(r.start, true);
    r = tellNext(r.state, "done");
    assert.equal(r.start, false);
    assert.deepEqual(r.state, TELL_IDLE);
    assert.throws(() => tellNext(TELL_IDLE, "bogus"), /unknown tell event/);
});

test("an appearance hook that hangs is stopped, and says so", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-hook-"));
    try {
        writeFileSync(join(dir, "appearance-hook"), "#!/bin/sh\nexec sleep 30\n");
        chmodSync(join(dir, "appearance-hook"), 0o755);
        const started = Date.now();
        const r = runHook(dir, 1);
        assert.ok(Date.now() - started < 10000);
        assert.equal(r.status, 124);
        assert.match(r.stderr, /timeout: sending signal TERM to command .*appearance-hook/);
    } finally {
        rmSync(dir, { recursive: true });
    }
});

test("an appearance hook that links to nothing says so", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-hook-"));
    try {
        symlinkSync(join(dir, "gone"), join(dir, "appearance-hook"));
        const r = runHook(dir, 1);
        assert.equal(r.status, 1);
        assert.match(r.stderr, /appearance-hook is a link to nothing/);
    } finally {
        rmSync(dir, { recursive: true });
    }
});

test("an appearance hook that exits 124 itself isn't reported as stopped", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-hook-"));
    try {
        writeFileSync(join(dir, "appearance-hook"), "#!/bin/sh\nexit 124\n");
        chmodSync(join(dir, "appearance-hook"), 0o755);
        const r = runHook(dir, 1);
        assert.equal(r.status, 124);
        assert.doesNotMatch(r.stderr, /sending signal/);
    } finally {
        rmSync(dir, { recursive: true });
    }
});

test("an appearance hook that ignores TERM is killed", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-hook-"));
    try {
        writeFileSync(join(dir, "appearance-hook"), "#!/bin/sh\ntrap '' TERM\nwhile :; do sleep 1; done\n");
        chmodSync(join(dir, "appearance-hook"), 0o755);
        const started = Date.now();
        const r = runHook(dir, 1);
        assert.ok(Date.now() - started < 15000);
        assert.equal(r.status, 137);
        assert.match(r.stderr, /timeout: sending signal KILL to command .*appearance-hook/);
    } finally {
        rmSync(dir, { recursive: true });
    }
});

const LA = { latitude: 34.0522, longitude: -118.2428, city: "Los Angeles" };

test("the time zone's place stands in for a location that isn't set", () => {
    assert.deepEqual(placed({ mode: "sun" }, LA), { mode: "sun", latitude: 34.0522, longitude: -118.2428 });
    assert.deepEqual(placed({ mode: "sun", latitude: 51.5 }, LA), { mode: "sun", latitude: 51.5, longitude: -118.2428 },
        "half a location takes the rest from the zone");
    const set = { mode: "sun", latitude: 51.5, longitude: -0.1 };
    assert.equal(placed(set, LA), set, "a location set wins");
    assert.deepEqual(placed({ mode: "sun" }, null), { mode: "sun" });
});

test("sunrise and sunset work from the time zone alone", () => {
    const shared = JSON.stringify({ mode: "sun" });
    const r = loadAppearance(shared, null, DEFAULTS, LA);
    assert.deepEqual(r.errors, []);
    assert.equal(r.settings.mode, "sun");
    assert.equal(r.settings.latitude, undefined, "the zone's place isn't taken for a setting");
    const without = loadAppearance(shared, null);
    assert.equal(without.needsPlace, true, "with no place yet, it may come");
    assert.equal(loadAppearance("{", null).needsPlace, undefined);
    assert.equal(withSetting(null, "mode", "sun", null, LA).error, undefined);
    assert.equal(withSetting(null, "mode", "sun").error, 'mode "sun" needs latitude and longitude');
    // At noon in Los Angeles in summer it's light; at midnight, dark.
    assert.equal(scheduled(placed({ mode: "sun" }, LA), Date.parse("2026-07-01T19:00:00Z")).dark, false);
    assert.equal(scheduled(placed({ mode: "sun" }, LA), Date.parse("2026-07-01T07:00:00Z")).dark, true);
});

test("sunrise and sunset from a time zone that loses its city fall back to the defaults", () => {
    const shared = JSON.stringify({ mode: "sun" });
    const good = loadAppearance(shared, null, DEFAULTS, LA).settings;
    const r = loadAppearance(shared, null, good, null);
    assert.equal(r.needsPlace, true);
    assert.deepEqual(r.settings, DEFAULTS, "not sun with no location, which would stay light");
    const typed = { mode: "sun", latitude: 51.5, longitude: -0.1 };
    assert.deepEqual(loadAppearance("{", null, typed, null).settings, typed, "a location typed still works");
});

test("sunrise and sunset with no location yet keep the bar and the rest", () => {
    // A login before tide-tz answers: only light or dark falls back, so
    // the bar stays where it was put, and the wallpapers and borders too.
    const local = JSON.stringify({
        mode: "sun", barPosition: "bottom", borderWidth: 2,
        barLayout: [{ id: "workspaces", zone: "center", shown: true }],
    });
    const r = loadAppearance(null, local);
    assert.equal(r.needsPlace, true);
    assert.equal(r.settings.mode, DEFAULTS.mode, "light or dark falls back");
    assert.equal(r.settings.barPosition, "bottom");
    assert.equal(r.settings.borderWidth, 2);
    assert.deepEqual(r.settings.barLayout, [{ id: "workspaces", zone: "center", shown: true }]);
    // As with light and dark the same time.
    const same = loadAppearance(JSON.stringify({ light: "08:00", dark: "08:00", barPosition: "bottom" }), null);
    assert.equal(same.errors.length, 1);
    assert.equal(same.settings.light, DEFAULTS.light);
    assert.equal(same.settings.barPosition, "bottom");
});

test("the Location row names the city chosen, or the time zone's", () => {
    assert.deepEqual(locationRow({ mode: "sun" }, LA), { shown: true, label: "Location", value: "Los Angeles, from your time zone" });
    assert.equal(locationRow({ mode: "schedule" }, LA).shown, false, "only under sunrise and sunset");
    assert.deepEqual(locationRow({ mode: "schedule" }, null), { shown: true, label: "Location for sunrise and sunset", value: "None" },
        "with no time zone city, it's how to reach sunrise and sunset");
    const chosen = { mode: "sun", latitude: 55.04, longitude: 82.93, city: "Novosibirsk, Russia" };
    assert.equal(locationRow(chosen, LA).value, "Novosibirsk, Russia");
    assert.equal(locationRow({ mode: "sun", latitude: 1, longitude: 2 }, LA).value, "1, 2", "coordinates set by hand");
    assert.equal(locationRow({ mode: "sun", city: "Atlantis" }, LA).value, "Los Angeles, from your time zone", "a city with no coordinates is no location");
    assert.equal(resetLocation(chosen, {}, LA), "Your time zone's city, Los Angeles");
    assert.equal(resetLocation({ mode: "sun" }, {}, LA), null, "already the time zone's");
    assert.equal(resetLocation(chosen, {}, null), null, "no city to go back to");
});

test("going back names the shared file's location when it sets one", () => {
    const shared = { latitude: 51.51, longitude: -0.13, city: "London, England, United Kingdom" };
    const chosen = { mode: "sun", latitude: 55.04, longitude: 82.93, city: "Novosibirsk, Russia" };
    assert.equal(resetLocation(chosen, shared, LA), "Back to London, England, United Kingdom, from appearance.json");
    assert.equal(resetLocation(Object.assign({ mode: "sun" }, shared), shared, LA), null, "the shared one is in effect already");
    assert.equal(resetLocation(chosen, { latitude: 51.51, longitude: -0.13 }, LA), "Back to 51.51, -0.13, from appearance.json");
    assert.equal(resetLocation(chosen, { latitude: 51.51 }, LA), null, "half a shared location: going back would mix it with the zone's");
    // What it names is where the merged settings end up.
    const local = withLocation(JSON.stringify(chosen), null, JSON.stringify(shared), LA);
    const merged = loadAppearance(JSON.stringify(shared), local.text, DEFAULTS, LA).settings;
    assert.equal(merged.city, "London, England, United Kingdom");
});

test("choosing a city sets its name and coordinates, and clearing it takes them out", () => {
    const local = JSON.stringify({ mode: "sun", dimStrength: 0.2 });
    const city = { label: "Novosibirsk, Russia", latitude: 55.04, longitude: 82.93 };
    const set = withLocation(local, city);
    assert.deepEqual(JSON.parse(set.text), { mode: "sun", latitude: 55.04, longitude: 82.93, city: "Novosibirsk, Russia", dimStrength: 0.2 });
    assert.deepEqual(JSON.parse(withLocation(set.text, null, null, LA).text), { mode: "sun", dimStrength: 0.2 });
    assert.equal(withLocation(set.text, null).error, 'mode "sun" needs latitude and longitude', "not with no time zone city to fall back on");
    assert.match(withLocation(null, { label: "", latitude: 1, longitude: 2 }).error, /^city must be a name/);
    assert.match(parseAppearance(JSON.stringify({ city: "a\nb" })).error, /^city must be a name/);
});

test("a latitude or longitude set by hand drops the name of the city they were", () => {
    const city = { label: "Novosibirsk, Russia", latitude: 55.04, longitude: 82.93 };
    const picked = withLocation(JSON.stringify({ mode: "sun" }), city).text;
    // `setAppearance latitude 37.77` over IPC, after the picker chose a city.
    const typed = withSetting(picked, "latitude", 37.77);
    assert.deepEqual(JSON.parse(typed.text), { mode: "sun", latitude: 37.77, longitude: 82.93 });
    assert.equal(locationRow(loadAppearance(null, typed.text, DEFAULTS, LA).settings, LA).value, "37.77, 82.93",
        "coordinates set by hand show as numbers, not as the city they no longer are");
    assert.equal(JSON.parse(withSetting(typed.text, "longitude", -122.42).text).city, undefined);
    assert.equal(JSON.parse(withSetting(picked, "dimStrength", 0.2).text).city, "Novosibirsk, Russia", "any other setting leaves it");
    assert.equal(JSON.parse(withLocation(typed.text, city).text).city, "Novosibirsk, Russia", "choosing a city names it again");
});

test("a file's latitude or longitude takes the place of the shared file's city", () => {
    const shared = JSON.stringify({ mode: "sun", latitude: 51.51, longitude: -0.13, city: "London, England, United Kingdom" });
    const here = loadAppearance(shared, JSON.stringify({ latitude: 37.77, longitude: -122.42 }), DEFAULTS, LA).settings;
    assert.equal(here.city, undefined);
    assert.equal(locationRow(here, LA).value, "37.77, -122.42", "not London, whose sunrise it no longer follows");
    assert.equal(resetLocation(here, JSON.parse(shared), LA), "Back to London, England, United Kingdom, from appearance.json");
    const half = loadAppearance(shared, JSON.stringify({ latitude: 37.77 }), DEFAULTS, LA).settings;
    assert.equal(locationRow(half, LA).value, "37.77, -0.13", "one of the two is enough to be somewhere else");
    const named = loadAppearance(shared, JSON.stringify({ latitude: 37.77, longitude: -122.42, city: "Home" }), DEFAULTS, LA).settings;
    assert.equal(locationRow(named, LA).value, "Home", "a file that names its own keeps it");
    assert.equal(loadAppearance(shared, JSON.stringify({ dimStrength: 0.2 }), DEFAULTS, LA).settings.city, "London, England, United Kingdom",
        "a file that sets neither leaves the shared city");
});

test("the mode reaches sunrise and sunset with the time zone's place", () => {
    const at = mode => MODE_CHOICES.findIndex(c => c.mode === mode);
    assert.equal(steppedModeAt({}, at("schedule"), 1, LA), at("sun"));
    assert.equal(steppedModeAt({}, at("light"), -1, LA), at("sun"));
});

test("the Appearance page offers every mode, in order", () => {
    assert.deepEqual(MODE_CHOICES.map(c => c.mode), ["schedule", "sun", "light", "dark"]);
    for (const c of MODE_CHOICES) {
        assert.deepEqual(parseAppearance(JSON.stringify({ mode: c.mode })).error, undefined, c.mode);
    }
});

test("the mode steps past sunrise and sunset until there's a location", () => {
    const at = mode => MODE_CHOICES.findIndex(c => c.mode === mode);
    const nowhere = {};
    assert.equal(steppedModeAt(nowhere, at("schedule"), 1), at("light"), "› skips sun");
    assert.equal(steppedModeAt(nowhere, at("light"), -1), at("schedule"), "‹ skips sun");
    assert.equal(steppedModeAt(nowhere, at("schedule"), -1), at("schedule"), "stops at the start");
    assert.equal(steppedModeAt(nowhere, at("dark"), 1), at("dark"), "stops at the end");
    const located = { latitude: 51.5, longitude: -0.1 };
    assert.equal(steppedModeAt(located, at("schedule"), 1), at("sun"));
    assert.equal(steppedModeAt(located, at("light"), -1), at("sun"));
    assert.equal(steppedModeAt({ latitude: 51.5 }, at("schedule"), 1), at("light"), "half a location is none");
    // What it steps to is a setting withSetting takes.
    for (const mode of ["schedule", "sun", "light", "dark"]) {
        const next = MODE_CHOICES[steppedModeAt(nowhere, at(mode), 1)].mode;
        assert.equal(withSetting(null, "mode", next).error, undefined, `${mode} → ${next}`);
    }
});

test("a time moves a quarter hour a step, stopping at either end of the day", () => {
    assert.equal(steppedTime("07:00", 1), "07:15");
    assert.equal(steppedTime("07:00", -1), "06:45");
    assert.equal(steppedTime("07:00", 4), "08:00");
    // Off a quarter hour, the first step lands on one.
    assert.equal(steppedTime("07:10", 1), "07:15");
    assert.equal(steppedTime("07:10", -1), "07:00");
    assert.equal(steppedTime("07:10", 2), "07:30");
    assert.equal(steppedTime("23:45", 1), "23:45");
    // Past the last quarter hour, + stays and − comes back to it.
    assert.equal(steppedTime("23:50", 1), "23:50");
    assert.equal(steppedTime("23:59", 2), "23:59");
    assert.equal(steppedTime("23:50", -1), "23:45");
    assert.equal(steppedTime("00:00", -1), "00:00");
    assert.equal(steppedTime("07:00", 0), "07:00");
    // What steppedTime is given always parses back.
    assert.notEqual(parseTime(steppedTime("19:00", -1)), null);
});

test("a typed latitude or longitude is a number in range", () => {
    assert.deepEqual(parseCoordinate("latitude", " 37.77 "), { value: 37.77 });
    assert.deepEqual(parseCoordinate("longitude", "-122.42"), { value: -122.42 });
    assert.deepEqual(parseCoordinate("longitude", "+151"), { value: 151 });
    assert.match(parseCoordinate("latitude", "91").error, /latitude must be a number from -90 to 90/);
    assert.match(parseCoordinate("longitude", "200").error, /longitude must be a number from -180 to 180/);
    for (const text of ["", "north", "37,77", "1e2", "0x10", "37.", ".5"]) {
        assert.match(parseCoordinate("latitude", text).error, /latitude must be a number in decimal degrees/, JSON.stringify(text));
    }
});

test("a setting goes into appearance.local.json, keeping the rest", () => {
    assert.equal(withSetting(null, "mode", "dark").text, '{\n  "mode": "dark"\n}\n');
    const local = '{\n  "light": "06:30"\n}\n';
    assert.deepEqual(JSON.parse(withSetting(local, "dark", "20:00").text), { light: "06:30", dark: "20:00" });
    // In KEYS order, whatever order they're set in.
    assert.deepEqual(Object.keys(JSON.parse(withSetting('{"longitude": 1}', "latitude", 2).text)), ["latitude", "longitude"]);
});

test("a setting that wouldn't work with the rest is refused, the shared file's included", () => {
    assert.deepEqual(withSetting(null, "mode", "sun"), { error: 'mode "sun" needs latitude and longitude' });
    // With a location in either file, it's taken.
    assert.equal(JSON.parse(withSetting(null, "mode", "sun", '{"latitude": 51.5, "longitude": -0.1}').text).mode, "sun");
    assert.equal(JSON.parse(withSetting('{"latitude": 51.5, "longitude": -0.1}', "mode", "sun").text).mode, "sun");
    assert.deepEqual(withSetting(null, "light", "19:00"), { error: "light and dark must be different times" });
});

test("a bad value or a file that doesn't parse is refused, never overwritten", () => {
    assert.match(withSetting(null, "mode", "auto").error, /^mode must be one of/);
    assert.match(withSetting(null, "light", "7am").error, /^light must be a time like/);
    assert.match(withSetting(null, "wallpaper", "x").error, /^unknown setting "wallpaper"/);
    assert.match(withSetting("{", "mode", "dark").error, /^appearance\.local\.json: line 1: /);
    assert.match(withSetting(null, "mode", "dark", "[]").error, /^appearance\.json: expected an object/);
});

test("a time steps past the other one, so light and dark can cross", () => {
    // From 07:00 and 19:00, light can go later than dark.
    assert.equal(steppedTimePast("18:45", 1, "19:00"), "19:15");
    assert.equal(steppedTimePast("19:15", -1, "19:00"), "18:45");
    assert.equal(steppedTimePast("07:00", 1, "19:00"), "07:15", "anywhere else, one step");
    // With nowhere past it, it stays.
    assert.equal(steppedTimePast("23:30", 1, "23:45"), "23:30");
    assert.equal(steppedTimePast("00:15", -1, "00:00"), "00:15");
    // What it gives is never the other time, so withSetting takes it.
    assert.equal(withSetting('{"light": "18:45"}', "light", steppedTimePast("18:45", 1, "19:00")).error, undefined);
});

test("the dim strength is a number from 0 to 1, conf's 0.12 until it's set", () => {
    assert.deepEqual(parseAppearance('{"dimStrength": 0.12}'), { settings: { dimStrength: 0.12 } });
    assert.equal(parseAppearance('{"dimStrength": 1.5}').error, "dimStrength must be a number from 0 to 1");
    assert.equal(parseAppearance('{"dimStrength": "strong"}').error, "dimStrength must be a number from 0 to 1");
    assert.equal(DIM_STRENGTH, 0.12);
    assert.equal(dimStrength(DEFAULTS), 0.12);
    assert.equal(dimStrength(loadAppearance(null, '{"dimStrength": 0}').settings), 0, "none at all is a strength");
    assert.equal(dimStrength(loadAppearance('{"dimStrength": 0.2}', '{"dimStrength": 0.1}').settings), 0.1, "the local file's wins");
});

test("the dim strength goes into appearance.local.json, keeping the rest", () => {
    assert.deepEqual(JSON.parse(withSetting('{"dark": "20:00"}', "dimStrength", 0.12).text), { dark: "20:00", dimStrength: 0.12 });
    assert.match(withSetting(null, "dimStrength", 2).error, /^dimStrength must be/);
});

test("− and + step the dim a point at a time, from none to half", () => {
    assert.equal(steppedDim(0.07, 1), 0.08);
    assert.equal(steppedDim(0.07, -1), 0.06);
    assert.equal(steppedDim(0, -1), 0, "none is the bottom");
    assert.equal(steppedDim(0.5, 1), 0.5, "half is the top");
    assert.equal(steppedDim(0.075, 1), 0.08, "off a point, onto the next");
    assert.equal(steppedDim(0.8, -1), 0.5, "set past the top by hand, − comes back into range");
    assert.equal(steppedDim(0.8, 1), 0.8, "and + stays");
    assert.equal(formatDim(0.07), "7%");
    assert.equal(formatDim(0.125), "13%");
});

// A generated file's lines, less its comments.
const confLines = text => text.split("\n").filter(line => line !== "" && !line.startsWith("#"));
// The same, less the shadow's color, which is there whatever's set.
const settingLines = text => confLines(text).filter(line => !line.startsWith("shadow_color "));

test("rounded corners are on until a setting turns them off, and only one that's set reaches Hyprland", () => {
    assert.equal(roundedCorners(DEFAULTS), true);
    assert.equal(roundedCorners(loadAppearance(null, '{"roundedCorners": false}').settings), false);
    assert.equal(roundedCorners(loadAppearance('{"roundedCorners": false}', '{"roundedCorners": true}').settings), true, "the local file's wins");
    assert.deepEqual(parseAppearance('{"roundedCorners": false}'), { settings: { roundedCorners: false } });
    assert.equal(parseAppearance('{"roundedCorners": "no"}').error, "roundedCorners must be true or false");
    assert.equal(parseAppearance('{"roundedCorners": 0}').error, "roundedCorners must be true or false");
    assert.deepEqual(JSON.parse(withSetting('{"dark": "20:00"}', "roundedCorners", false).text), { dark: "20:00", roundedCorners: false });
    assert.match(withSetting(null, "roundedCorners", "false").error, /^roundedCorners must be/);
    const body = lua => lua.split("\n").slice(3).join("\n");
    assert.equal(body(appearanceLua({ roundedCorners: false })), "return {\n    rounded_corners = false,\n}\n");
    assert.equal(body(appearanceLua({ dimStrength: 0.1, roundedCorners: true })),
        "return {\n    dim_strength = 0.1,\n    rounded_corners = true,\n}\n");
    // tidewm's windows are square: its file has no line for it
    assert.deepEqual(settingLines(appearanceConf({ roundedCorners: false })), []);
});

test("tidesway's file rounds the corners as Hyprland does, or squares them", () => {
    assert.deepEqual(confLines(tideswayConf({})), [`corner_radius ${ROUNDING}`], "rounded unless turned off");
    assert.deepEqual(confLines(tideswayConf({ roundedCorners: true })), [`corner_radius ${ROUNDING}`]);
    assert.deepEqual(confLines(tideswayConf({ roundedCorners: false })), ["corner_radius 0"]);
    // tidewm fails on a line it doesn't know, so its own file never has it
    assert.deepEqual(settingLines(appearanceConf({ roundedCorners: true })), []);
    // The radius is Hyprland's
    const lua = readFileSync(new URL("../../hypr/hyprland.lua", import.meta.url), "utf8");
    assert.match(lua, new RegExp(`^local ROUNDING = ${ROUNDING}$`, "m"));
});

test("there's no border, and a shadow is 16 pixels, until a setting says, each a whole number in range", () => {
    assert.equal(BORDER_WIDTH, 0);
    assert.equal(borderWidth(DEFAULTS), 0);
    assert.equal(shadowSize(DEFAULTS), 16);
    assert.equal(borderWidth(loadAppearance('{"borderWidth": 2}', '{"borderWidth": 4}').settings), 4, "the local file's wins");
    assert.equal(shadowSize(loadAppearance(null, '{"shadowSize": 0}').settings), 0);
    assert.deepEqual(parseAppearance(`{"borderWidth": ${BORDER_WIDTH_MAX}, "shadowSize": ${SHADOW_SIZE_MAX}}`),
        { settings: { borderWidth: 16, shadowSize: 32 } });
    for (const bad of [-1, 17, 2.5, "4", true, null]) {
        assert.equal(parseAppearance(JSON.stringify({ borderWidth: bad })).error, "borderWidth must be a whole number from 0 to 16", JSON.stringify(bad));
    }
    for (const bad of [-1, 33, 0.5, "8", false, null]) {
        assert.equal(parseAppearance(JSON.stringify({ shadowSize: bad })).error, "shadowSize must be a whole number from 0 to 32", JSON.stringify(bad));
    }
    // A bad one names its file and setting, and keeps the last good settings
    const loaded = loadAppearance(null, '{"borderWidth": 40}');
    assert.deepEqual(loaded.errors, ["appearance.local.json: borderWidth must be a whole number from 0 to 16"]);
    assert.equal(borderWidth(loaded.settings), 0);
    assert.deepEqual(JSON.parse(withSetting('{"roundedCorners": false}', "borderWidth", 6).text), { roundedCorners: false, borderWidth: 6 });
    assert.deepEqual(JSON.parse(withSetting('{"borderWidth": 6}', "shadowSize", 0).text), { borderWidth: 6, shadowSize: 0 });
    assert.match(withSetting(null, "borderWidth", 99).error, /^borderWidth must be/);
    assert.match(withSetting(null, "shadowSize", "8").error, /^shadowSize must be/);
});

test("the focused window casts a shadow until a setting says which do: none, floating, focused or all", () => {
    assert.equal(SHADOWS_DEFAULT, "focused");
    assert.equal(shadows(DEFAULTS), "focused");
    assert.deepEqual(SHADOWS, ["none", "floating", "focused", "all"]);
    for (const which of SHADOWS) {
        assert.equal(shadows(loadAppearance(null, JSON.stringify({ shadows: which })).settings), which);
    }
    assert.equal(shadows(loadAppearance('{"shadows": "all"}', '{"shadows": "none"}').settings), "none", "the local file's wins");
    for (const bad of ["active", "enable", "", true, 1, null]) {
        assert.equal(parseAppearance(JSON.stringify({ shadows: bad })).error,
            'shadows must be one of "none", "floating", "focused", "all"', JSON.stringify(bad));
    }
    assert.deepEqual(loadAppearance(null, '{"shadows": "tiled"}').errors,
        ['appearance.local.json: shadows must be one of "none", "floating", "focused", "all"']);
    assert.deepEqual(JSON.parse(withSetting('{"shadowSize": 4}', "shadows", "all").text), { shadows: "all", shadowSize: 4 });
    assert.match(withSetting(null, "shadows", "some").error, /^shadows must be/);
});

test("the Borders page steps through the shadow choices in order, stopping at either end", () => {
    assert.deepEqual(SHADOW_CHOICES.map(c => c.shadows), SHADOWS);
    assert.deepEqual(SHADOW_CHOICES.map(c => c.label), ["None", "Floating windows", "Focused window", "All windows"]);
    assert.equal(shadowsAt({}), 2, "Focused window, with nothing set");
    assert.equal(shadowsAt({ shadows: "none" }), 0);
    assert.equal(shadowsAt({ shadows: "all" }), 3);
    assert.equal(steppedShadowsAt(2, 1), 3);
    assert.equal(steppedShadowsAt(2, -1), 1);
    assert.equal(steppedShadowsAt(0, -1), 0);
    assert.equal(steppedShadowsAt(3, 1), 3);
});

test("− and + move a border or a shadow a pixel, between none and the most", () => {
    assert.equal(steppedBorder(4, 1), 5);
    assert.equal(steppedBorder(4, -1), 3);
    assert.equal(steppedBorder(0, -1), 0);
    assert.equal(steppedBorder(BORDER_WIDTH_MAX, 1), BORDER_WIDTH_MAX);
    assert.equal(steppedShadow(8, -1), 7);
    assert.equal(steppedShadow(0, -1), 0);
    assert.equal(steppedShadow(SHADOW_SIZE_MAX, 1), SHADOW_SIZE_MAX);
    assert.equal(formatPixels(4), "4 px");
    assert.equal(formatPixels(0), "0 px");
});

test("a border is the palette's surface-3, light or dark", () => {
    const palette = JSON.parse(readFileSync(new URL("../../theme/palette.json", import.meta.url), "utf8"));
    assert.equal(`#${borderColor(true)}`, `${palette.dark["surface-3"]}ff`);
    assert.equal(`#${borderColor(false)}`, `${palette.light["surface-3"]}ff`);
    assert.notEqual(borderColor(true), borderColor(false));
});

test("only a border or shadow setting that's set reaches Hyprland, and a border's color for the theme", () => {
    const body = lua => lua.split("\n").slice(3).join("\n");
    const glow = `    shadow_color = "rgba(${shadowColor(true)})",\n`;
    const shade = `    shadow_color = "rgba(${shadowColor(false)})",\n`;
    assert.equal(body(appearanceLua({ borderWidth: 0 }, true)), `return {\n    border_width = 0,\n${glow}}\n`, "no border, no border color");
    assert.equal(body(appearanceLua({ shadowSize: 12, shadows: "all", roundedCorners: true })),
        'return {\n    rounded_corners = true,\n    shadows = "all",\n    shadow_size = 12,\n}\n');
    for (const which of SHADOWS) {
        assert.equal(body(appearanceLua({ shadows: which })), `return {\n    shadows = "${which}",\n}\n`);
    }
    assert.equal(body(appearanceLua({})), "return {\n}\n", "nothing set and no theme yet: nothing");
    assert.equal(body(appearanceLua({}, true)), `return {\n${glow}}\n`, "the shadow's color, whatever's set");
    assert.equal(body(appearanceLua({ borderWidth: 1 }, false)),
        `return {\n    border_width = 1,\n    border_color = "rgba(${borderColor(false)})",\n${shade}}\n`);
    assert.equal(body(appearanceLua({ borderWidth: 1 }, true)),
        `return {\n    border_width = 1,\n    border_color = "rgba(${borderColor(true)})",\n${glow}}\n`);
    // The defaults are Hyprland's own config's
    const lua = readFileSync(new URL("../../hypr/hyprland.lua", import.meta.url), "utf8");
    assert.match(lua, new RegExp(`^local BORDER_SIZE = ${BORDER_WIDTH}$`, "m"));
    assert.match(lua, new RegExp(`^local SHADOW_RANGE = ${SHADOW_SIZE}$`, "m"));
    assert.match(lua, new RegExp(`^local SHADOWS = "${SHADOWS_DEFAULT}"$`, "m"));
    assert.match(lua, new RegExp(`^local BORDER_COLOR = "rgba\\(${borderColor(true)}\\)"$`, "m"), "dark's, before the shell says");
});

test("tidewm's file has what's set of the border's width, which windows cast a shadow and how far", () => {
    assert.deepEqual(settingLines(appearanceConf({ borderWidth: 6 })).slice(0, 1), ["default_border pixel 6"]);
    assert.deepEqual(settingLines(appearanceConf({ borderWidth: 0 })), ["default_border pixel 0"]);
    assert.deepEqual(settingLines(appearanceConf({ shadows: "none" })), ["shadows disable"]);
    assert.deepEqual(settingLines(appearanceConf({ shadows: "floating" })), ["shadows floating"]);
    assert.deepEqual(settingLines(appearanceConf({ shadows: "focused" })), ["shadows active"]);
    assert.deepEqual(settingLines(appearanceConf({ shadows: "all" })), ["shadows all"]);
    assert.deepEqual(settingLines(appearanceConf({ shadowSize: 20 })), ["shadow_blur_radius 20"]);
    assert.deepEqual(settingLines(appearanceConf({ dimStrength: 0.1, borderWidth: 0, shadows: "all", shadowSize: 0 }, false)),
        ["dim_inactive 0.1", "default_border pixel 0", "shadows all", "shadow_blur_radius 0"]);
    // The defaults are tide.conf's
    const conf = readFileSync(new URL("../../tidewm/tide.conf", import.meta.url), "utf8");
    assert.match(conf, /^default_border none$/m);
    assert.match(conf, /^shadows active$/m);
    assert.match(conf, new RegExp(`^shadow_blur_radius ${SHADOW_SIZE}$`, "m"), "the page's default, as on Hyprland");
    assert.match(conf, new RegExp(`^dim_inactive ${DIM_STRENGTH}$`, "m"), "the page's default, as on Hyprland");
});

test("tidewm's file has a border's color, light or dark, while there's a border", () => {
    const dark = `#${borderColor(true)}`;
    const light = `#${borderColor(false)}`;
    assert.deepEqual(settingLines(appearanceConf({ dimStrength: 0.1, borderWidth: 2, shadows: "all" }, true)), [
        "dim_inactive 0.1",
        "default_border pixel 2",
        `client.focused ${dark} ${dark} #ededf1 ${dark} ${dark}`,
        `client.focused_inactive ${dark} ${dark} #ededf1 ${dark} ${dark}`,
        `client.unfocused ${dark} ${dark} #ededf1 ${dark} ${dark}`,
        "shadows all",
    ]);
    assert.deepEqual(settingLines(appearanceConf({ borderWidth: 6 }, false)), [
        "default_border pixel 6",
        `client.focused ${light} ${light} #1f1f24 ${light} ${light}`,
        `client.focused_inactive ${light} ${light} #1f1f24 ${light} ${light}`,
        `client.unfocused ${light} ${light} #1f1f24 ${light} ${light}`,
    ]);
    // Each is a line tidewm takes: three to five colors, #RRGGBB or #RRGGBBAA
    for (const line of settingLines(appearanceConf({ borderWidth: 6 }, true)).slice(1)) {
        assert.match(line, /^client\.(focused|focused_inactive|unfocused)( #[0-9a-f]{6}([0-9a-f]{2})?){5}$/);
    }
    // No border, no color
    for (const settings of [{}, { borderWidth: 0 }, { shadows: "focused", dimStrength: 0.2 }]) {
        assert.doesNotMatch(appearanceConf(settings, true), /client\./);
    }
    assert.notEqual(appearanceConf({ borderWidth: 1 }, true), appearanceConf({ borderWidth: 1 }, false),
        "with a border, the theme changes the file, so a flip writes it again");
});

test("the shadow is black by day and a light glow by night, on every compositor", () => {
    assert.deepEqual(SHADOW_COLORS, { light: "00000044", dark: "ededf155" });
    assert.equal(shadowColor(false), "00000044", "black, as before");
    assert.equal(shadowColor(true), "ededf155", "the dark palette's text color, a glow");
    assert.equal(`#${shadowColor(true).slice(0, 6)}`, "#ededf1");
    // tidewm and tidesway: a line each takes, whatever else is set
    for (const settings of [{}, { shadows: "none" }, { borderWidth: 2, dimStrength: 0.1 }]) {
        assert.deepEqual(confLines(appearanceConf(settings, true)).filter(l => l.startsWith("shadow_color")), ["shadow_color #ededf155"]);
        assert.deepEqual(confLines(appearanceConf(settings, false)).filter(l => l.startsWith("shadow_color")), ["shadow_color #00000044"]);
    }
    // So a flip writes the file again, and the compositor takes it
    assert.notEqual(appearanceConf({}, true), appearanceConf({}, false));
    assert.notEqual(appearanceLua({}, true), appearanceLua({}, false));
    // Hyprland's own default is light's, as it's always been
    const lua = readFileSync(new URL("../../hypr/hyprland.lua", import.meta.url), "utf8");
    assert.match(lua, new RegExp(`^local SHADOW_COLOR = "rgba\\(${shadowColor(false)}\\)"$`, "m"));
});

test("tidesway's own file has only what tidewm lacks: a floating window's border and the corners", () => {
    assert.deepEqual(confLines(tideswayConf({ shadows: "focused", shadowSize: 12, dimStrength: 0.1 })),
        [`corner_radius ${ROUNDING}`], "tidewm's file, which tidesway reads too, has the rest");
    assert.deepEqual(confLines(tideswayConf({ borderWidth: 0 })),
        ["default_floating_border pixel 0", `corner_radius ${ROUNDING}`]);
    assert.deepEqual(confLines(tideswayConf({ borderWidth: 4, shadows: "none", roundedCorners: false })),
        ["default_floating_border pixel 4", "corner_radius 0"]);
    assert.doesNotMatch(tideswayConf({ borderWidth: 4 }), /client\.|^default_border/m,
        "a tiled window's border and the color are tidewm's file's");
});

test("on tidesway both files are one, so a setting unset there leaves no line of tidewm's", () => {
    // Set on tidewm, then unset on tidesway: what the shell writes there
    // has tidewm's file without it, where it used to keep tidewm's own
    const set = joinedConfs(appearanceConf({ dimStrength: 0.2, borderWidth: 3 }, true), tideswayConf({ dimStrength: 0.2, borderWidth: 3 }));
    const unset = joinedConfs(appearanceConf({}, true), tideswayConf({}));
    const [tidewmSet] = splitConfs(set);
    const [tidewmUnset, own] = splitConfs(unset);
    assert.match(tidewmSet, /^dim_inactive 0\.2$/m);
    assert.match(tidewmSet, /^default_border pixel 3$/m);
    assert.deepEqual(settingLines(tidewmUnset), [], "tidewm's file says nothing, so the config's own stands");
    assert.deepEqual(confLines(own), [`corner_radius ${ROUNDING}`]);
    assert.notEqual(set, unset, "so unsetting writes and reloads");
    // Exactly what a tidewm session writes, so the two never fight over it
    assert.equal(tidewmUnset, appearanceConf({}, true));
});

test("both files joined split back as they were, and anything else is tidewm's alone", () => {
    assert.equal(joinedConfs(null, null), null, "neither there");
    assert.deepEqual(splitConfs(joinedConfs("a\n", "b\n")), ["a\n", "b\n"]);
    assert.deepEqual(splitConfs(joinedConfs(null, "b\n")), [null, "b\n"]);
    assert.deepEqual(splitConfs(joinedConfs("# a\n", null)), ["# a\n", null]);
    assert.deepEqual(splitConfs(null), [null, null]);
    // A record of tidewm's file alone, kept before
    assert.deepEqual(splitConfs("# tidewm\ndim_inactive 0.1\n"), ["# tidewm\ndim_inactive 0.1\n", null]);
    assert.deepEqual(splitConfs("[not json"), ["[not json", null]);
    assert.deepEqual(splitConfs("[1, 2]"), ["[1, 2]", null]);
});

test("a file's border is its last default_border line's width", () => {
    assert.equal(confBorder(appearanceConf({ borderWidth: 4 })), 4);
    assert.equal(confBorder(appearanceConf({ borderWidth: 0 })), 0);
    assert.equal(confBorder(appearanceConf({})), null, "none set");
    assert.equal(confBorder("default_border none\n"), 0);
    assert.equal(confBorder("default_border pixel 2\ndefault_border pixel 5\n"), 5);
    assert.equal(confBorder(null), null);
    assert.equal(confBorder(joinedConfs(appearanceConf({ borderWidth: 7 }), tideswayConf({ borderWidth: 7 }))), 7);
    assert.equal(confBorder(joinedConfs(null, tideswayConf({ borderWidth: 7 }))), null,
        "a floating window's default isn't a tiled one's");
});

test("open windows get a new width once tidesway reads one, and only then", () => {
    const conf = w => joinedConfs(appearanceConf(w === undefined ? {} : { borderWidth: w }), tideswayConf({}));
    assert.equal(newBorder(conf(0), conf(4)), 4);
    assert.equal(newBorder(conf(4), conf(0)), 0, "back to none");
    assert.equal(newBorder(conf(undefined), conf(2)), 2);
    assert.equal(newBorder(null, conf(2)), 2, "what tidesway had unknown");
    assert.equal(newBorder(conf(4), conf(4)), null, "the same width: a dim change, say");
    assert.equal(newBorder(conf(4), conf(undefined)), null, "unset: the config's own, which the shell can't know");
});

test("only a dim that's set reaches Hyprland", () => {
    const body = lua => lua.split("\n").slice(3).join("\n");
    assert.equal(body(appearanceLua(DEFAULTS)), "return {\n}\n");
    assert.equal(body(appearanceLua({ mode: "dark", dimStrength: 0.12 })), "return {\n    dim_strength = 0.12,\n}\n");
    // It's Lua that loads as data, as conf's hyprland.lua loads it.
    const script = `
        local t = assert(load(io.read("a"), "tide-appearance.lua", "t", {}))()
        print(t.dim_strength)
    `;
    for (const lua of [process.env.LUA, "lua5.5", "lua5.4", "lua"].filter(Boolean)) {
        const r = spawnSync(lua, ["-e", script], { input: appearanceLua({ dimStrength: 0.12 }), encoding: "utf8" });
        if (r.error && r.error.code === "ENOENT") {
            continue;
        }
        assert.equal(r.status, 0, `${lua}: ${r.stderr}`);
        assert.equal(r.stdout.trim(), "0.12");
        return;
    }
    assert.fail("no lua5.5, lua5.4 or lua on PATH");
});

test("a wallpaper is a file's path, absolute or from ~/, or empty for the default", () => {
    assert.deepEqual(parseAppearance('{"lightWallpaper": "~/Pictures/day.jpg", "darkWallpaper": "/srv/night.png"}').settings,
        { lightWallpaper: "~/Pictures/day.jpg", darkWallpaper: "/srv/night.png" });
    assert.deepEqual(parseAppearance('{"darkWallpaper": ""}').settings, { darkWallpaper: "" });
    for (const bad of ["day.jpg", "~user/day.jpg", "/a\nb.jpg", 5, null]) {
        assert.match(parseAppearance(JSON.stringify({ lightWallpaper: bad })).error, /^lightWallpaper must be a file's path/, JSON.stringify(bad));
    }
    assert.deepEqual(JSON.parse(withSetting('{"dark": "20:00"}', "darkWallpaper", "~/night.jpg").text), { dark: "20:00", darkWallpaper: "~/night.jpg" });
});

test("the wallpaper is the mode's own, then $TIDE_WALLPAPER, then ~/.config/hypr's", () => {
    const home = "/home/user";
    assert.deepEqual(wallpaperCandidates({ lightWallpaper: "~/day.jpg", darkWallpaper: "/srv/night.png" }, true, home), [
        "/srv/night.png",
        "/home/user/.config/hypr/wallpaper-dark.jpg",
        "/home/user/.config/hypr/wallpaper.jpg",
    ]);
    assert.deepEqual(wallpaperCandidates({ lightWallpaper: "~/day.jpg" }, false, home, "/srv/both.jpg"), [
        "/home/user/day.jpg",
        "/srv/both.jpg",
        "/home/user/.config/hypr/wallpaper-light.jpg",
        "/home/user/.config/hypr/wallpaper.jpg",
    ]);
    assert.deepEqual(wallpaperCandidates({ darkWallpaper: "" }, true, home), [
        "/home/user/.config/hypr/wallpaper-dark.jpg",
        "/home/user/.config/hypr/wallpaper.jpg",
    ], "empty is the default");
    assert.deepEqual(wallpaperCandidates({ lightWallpaper: "~/.config/hypr/wallpaper.jpg" }, false, home), [
        "/home/user/.config/hypr/wallpaper.jpg",
        "/home/user/.config/hypr/wallpaper-light.jpg",
    ], "each once");
    assert.equal(expandHome("~/a", home), "/home/user/a");
    assert.equal(expandHome("/a/~/b", home), "/a/~/b");
});

test("a wallpaper's path is escaped in its URL", () => {
    assert.equal(fileUrl("/home/user/My Pictures/#1?.jpg"), "file:///home/user/My%20Pictures/%231%3F.jpg");
});

test("a flip outlives a change to a wallpaper", () => {
    const noon = at(2026, 10, 5, 12);
    const o = flip(DEFAULTS, noon, null);
    const pictured = Object.assign({}, DEFAULTS, { darkWallpaper: "~/night.jpg" });
    assert.equal(themeAt(pictured, noon + MIN, o).override, o);
});

test("the wallpaper is the first candidate that's a file it can read, not a directory", () => {
    const dir = mkdtempSync(join(tmpdir(), "tide-wallpaper-"));
    try {
        mkdirSync(join(dir, "folder.jpg"));
        writeFileSync(join(dir, "day.jpg"), "");
        const run = paths => {
            const [cmd, ...args] = findCommand(paths);
            return execFileSync(cmd, args, { encoding: "utf8" });
        };
        assert.equal(run([join(dir, "missing.jpg"), join(dir, "folder.jpg"), join(dir, "day.jpg")]), join(dir, "day.jpg"));
        assert.throws(() => run([join(dir, "folder.jpg")]), e => e.status === 1, "a directory alone is none");
    } finally {
        rmSync(dir, { recursive: true });
    }
});

test("a wallpaper the shell couldn't draw is passed over for the next", () => {
    assert.deepEqual(drawableCandidates(["/a.jpg", "/b.jpg", "/c.jpg"], ["/a.jpg"]), ["/b.jpg", "/c.jpg"]);
    assert.deepEqual(drawableCandidates(["/a.jpg"], []), ["/a.jpg"]);
});

test("the shell records the wallpaper it draws for the lock, which reads it back", () => {
    assert.equal(wallpaperRecord("/home/user/Pictures/day 1.jpg"), "/home/user/Pictures/day 1.jpg\nfill\n");
    assert.equal(wallpaperRecord(""), "\nfill\n", "none, as an empty line, which a missing file's FileView can still write");
    assert.deepEqual(recordedWallpaper(wallpaperRecord("")), { path: "", color: "", position: "fill" });
    assert.deepEqual(recordedWallpaper(wallpaperRecord("/home/user/Pictures/day 1.jpg")), { path: "/home/user/Pictures/day 1.jpg", color: "", position: "fill" });
    assert.deepEqual(recordedWallpaper(""), { path: "", color: "", position: "fill" });
    assert.deepEqual(recordedWallpaper("/srv/night.png"), { path: "/srv/night.png", color: "", position: "fill" }, "with no newline");
    assert.match(recordedWallpaper("Pictures/day.jpg\n").error, /absolute path/);
    assert.equal(recordedWallpaper("Pictures/day.jpg\n").path, "");
    assert.match(recordedWallpaper("/a.jpg\nfill\n/b.jpg\n").error, /on a line of its own/);
});

test("the record carries the position, so the lock frames a picture as the shell does", () => {
    for (const position of ["fill", "fill-top", "fill-bottom", "fit"]) {
        assert.equal(wallpaperRecord("/srv/day.jpg", position), `/srv/day.jpg\n${position}\n`);
        assert.deepEqual(recordedWallpaper(wallpaperRecord("/srv/day.jpg", position)), { path: "/srv/day.jpg", color: "", position });
    }
    assert.deepEqual(recordedWallpaper(wallpaperRecord("#1a1d2e", "fit")), { path: "", color: "#1a1d2e", position: "fit" });
    // Written before positions: the wallpaper's line alone, drawn as fill.
    assert.deepEqual(recordedWallpaper("/home/user/day.jpg\n"), { path: "/home/user/day.jpg", color: "", position: "fill" });
    for (const bad of ["/srv/day.jpg\ncenter\n", "#1a1d2e\n/a.jpg\n", "/srv/day.jpg\n\n"]) {
        const r = recordedWallpaper(bad);
        assert.match(r.error, /expected a position, one of fill, fill-top, fill-bottom, fit/, JSON.stringify(bad));
        assert.deepEqual([r.path, r.color, r.position], ["", "", "fill"], "none, as a bad wallpaper is");
    }
});

test("a color wallpaper is recorded for the lock as its color, and old records still read", () => {
    assert.equal(wallpaperRecord("#1a1d2e"), "#1a1d2e\nfill\n");
    assert.deepEqual(recordedWallpaper(wallpaperRecord("#1a1d2e")), { path: "", color: "#1a1d2e", position: "fill" });
    assert.deepEqual(recordedWallpaper("#ABC\n"), { path: "", color: "#aabbcc", position: "fill" });
    // Written before colors: a path, or none, reads as it did.
    assert.deepEqual(recordedWallpaper("/home/user/day.jpg\n"), { path: "/home/user/day.jpg", color: "", position: "fill" });
    assert.deepEqual(recordedWallpaper("\n"), { path: "", color: "", position: "fill" });
    for (const bad of ["#12345\n", "red\n"]) {
        const r = recordedWallpaper(bad);
        assert.match(r.error, /absolute path or a color/, JSON.stringify(bad));
        assert.equal(r.path, "");
        assert.equal(r.color, "");
    }
});

test("a wallpaper can be a color, #rrggbb or #rgb", () => {
    assert.deepEqual(parseAppearance('{"lightWallpaper": "#ECECF0", "darkWallpaper": "#123"}').settings,
        { lightWallpaper: "#ECECF0", darkWallpaper: "#123" });
    for (const bad of ["#", "#12", "#1234", "#12345", "#1234567", "#1a1d2eff", "#ggg", "# 1a1d2e", "#1a1d2e\n"]) {
        assert.match(parseAppearance(JSON.stringify({ darkWallpaper: bad })).error, /^darkWallpaper must be a color as #rrggbb or #rgb/, JSON.stringify(bad));
    }
    // Not a color, nor a path.
    assert.match(parseAppearance('{"darkWallpaper": "red"}').error, /^darkWallpaper must be a file's path, such as "~\/Pictures\/day.jpg", a color/);
    assert.equal(withSetting("{}", "darkWallpaper", "#1a1d2e").error, undefined, "as the page's swatch sets it");
    assert.equal(wallpaperColor("#ECECF0"), "#ececf0");
    assert.equal(wallpaperColor("#1aF"), "#11aaff");
    assert.equal(wallpaperColor("~/day.jpg"), "");
    assert.equal(wallpaperColor(""), "");
    assert.equal(wallpaperColor(undefined), "");
    assert.equal(wallpaperColor(5), "");
});

test("a color set for the mode wins, and the fallbacks are only for none", () => {
    const home = "/home/user";
    assert.deepEqual(wallpaperCandidates({ darkWallpaper: "#1A1D2E" }, true, home, "/srv/both.jpg"), ["#1a1d2e"]);
    assert.deepEqual(wallpaperCandidates({ lightWallpaper: "#fff", darkWallpaper: "~/night.jpg" }, false, home), ["#ffffff"]);
    // The other mode's color is no matter.
    assert.deepEqual(wallpaperCandidates({ lightWallpaper: "#fff", darkWallpaper: "~/night.jpg" }, true, home), [
        "/home/user/night.jpg",
        "/home/user/.config/hypr/wallpaper-dark.jpg",
        "/home/user/.config/hypr/wallpaper.jpg",
    ]);
    assert.deepEqual(wallpaperCandidates({ lightWallpaper: "#fff" }, true, home, "/srv/both.jpg"), [
        "/srv/both.jpg",
        "/home/user/.config/hypr/wallpaper-dark.jpg",
        "/home/user/.config/hypr/wallpaper.jpg",
    ]);
});

test("the lock darkens a color wallpaper as it does a picture", () => {
    assert.equal(lockColor("#ececf0"), "#acacb0");
    assert.equal(lockColor("#1a1d2e"), "#000000", "not below black");
    assert.equal(lockColor("#FFF"), "#bfbfbf");
    assert.equal(lockColor(""), "");
    assert.equal(lockColor("/a.jpg"), "");
});

test("the page offers a handful of distinct colors, each a wallpaper", () => {
    assert.ok(WALLPAPER_COLORS.length >= 6 && WALLPAPER_COLORS.length <= 8);
    for (const c of WALLPAPER_COLORS) {
        assert.equal(wallpaperColor(c.color), c.color, c.label);
        assert.equal(withSetting("{}", "lightWallpaper", c.color).error, undefined, c.label);
        assert.notEqual(c.label, "");
    }
    assert.equal(new Set(WALLPAPER_COLORS.map(c => c.color)).size, WALLPAPER_COLORS.length);
});

// The shell keeps a flip across a config reload as JSON text
// (AppearanceData.qml), so a flip must read back as it was.
test("a flip reads back from JSON as it was", () => {
    const kept = o => JSON.parse(JSON.stringify(o));
    const noon = at(2026, 10, 5, 12);
    for (const s of [DEFAULTS, { mode: "light" }, { mode: "sun", latitude: 78.2, longitude: 15.6 }]) {
        const o = flip(s, noon, null);
        for (const t of [noon, noon + MIN, at(2026, 10, 5, 19), at(2026, 10, 6, 8), at(2027, 1, 1, 12)]) {
            assert.deepEqual(themeAt(s, t, kept(o)), themeAt(s, t, o));
        }
        assert.deepEqual(flip(s, noon + MIN, kept(o)), flip(s, noon + MIN, o));
    }
    assert.equal(kept(null), null);
});

test("a wallpaper's chooser offers images, opening where its file is", () => {
    const home = "/home/u";
    assert.deepEqual(pickCommand("Light wallpaper", "~/Pictures/day.jpg", home),
        ["tide-pick", "--images", "--title", "Light wallpaper", "--folder", "/home/u/Pictures"]);
    assert.deepEqual(pickCommand("Dark wallpaper", "/srv/night.png", home),
        ["tide-pick", "--images", "--title", "Dark wallpaper", "--folder", "/srv"]);
    // The default, or none set, opens where the chooser likes.
    assert.deepEqual(pickCommand("Dark wallpaper", "", home), ["tide-pick", "--images", "--title", "Dark wallpaper"]);
    assert.deepEqual(pickCommand("Dark wallpaper", undefined, home), ["tide-pick", "--images", "--title", "Dark wallpaper"]);
    // Nor does a color, which has no folder.
    assert.deepEqual(pickCommand("Dark wallpaper", "#1a1d2e", home), ["tide-pick", "--images", "--title", "Dark wallpaper"]);
});

test("the wallpaper grid shows the distro's collections, then yours", () => {
    assert.deepEqual(galleryFolders("/home/u"),
        ["/usr/share/backgrounds", "/usr/share/wallpapers", "/home/u/Pictures/wallpapers"]);
});

test("the wallpaper grid lists its pictures with their sizes", () => {
    // tide-pick --list itself is tested in cmd/tide-pick.
    assert.deepEqual(galleryCommand(["/usr/share/backgrounds", "/home/u/Pictures/wallpapers"]),
        ["tide-pick", "--list", "/usr/share/backgrounds", "/home/u/Pictures/wallpapers"]);
});

test("the grid finds more wallpapers on Unsplash and Wallhaven", () => {
    const [unsplash, wallhaven] = moreWallpapers([{ name: "DP-1", width: 3440, height: 1440 }, { name: "eDP-1", width: 2880, height: 1800 }]);
    assert.equal(unsplash.site, "Unsplash");
    assert.equal(unsplash.url, UNSPLASH);
    const u = new URL(UNSPLASH);
    assert.equal(u.hostname, "unsplash.com");
    assert.equal(u.searchParams.get("license"), "free");
    assert.equal(u.searchParams.get("orientation"), "landscape");

    assert.equal(wallhaven.site, "Wallhaven");
    const w = new URL(wallhaven.url);
    assert.equal(w.hostname, "wallhaven.cc");
    // General and safe for work only.
    assert.equal(w.searchParams.get("categories"), "100");
    assert.equal(w.searchParams.get("purity"), "100");
    // The widest monitor's size and shape, though the laptop has more
    // pixels: 3440×1440 is 21:9.
    assert.equal(w.searchParams.get("atleast"), "3440x1440");
    assert.equal(w.searchParams.get("ratios"), "21x9");
    const ratios = screen => new URL(moreWallpapers([screen])[1].url).searchParams.get("ratios");
    assert.equal(ratios({ width: 1920, height: 1080 }), "16x9");
    assert.equal(ratios({ width: 2560, height: 1600 }), "16x10");
    assert.equal(ratios({ width: 1440, height: 2560 }), "9x16");
    // A shape it doesn't name is landscape or portrait.
    assert.equal(ratios({ width: 2560, height: 1700 }), "3x2");
    assert.equal(ratios({ width: 3000, height: 1200 }), "landscape");
    // No monitor, no size.
    const none = new URL(moreWallpapers([])[1].url);
    assert.equal(none.searchParams.get("atleast"), null);
    assert.equal(none.searchParams.get("ratios"), null);
    assert.deepEqual(openCommand(UNSPLASH), ["xdg-open", UNSPLASH]);
});

test("the wallpaper grid shows each Plasma wallpaper once, at its largest, by name", () => {
    const text = [
        "1920\t1080\t/usr/share/wallpapers/Mountain/contents/images/1920x1080.png",
        "5120\t2880\t/usr/share/wallpapers/Mountain/contents/images/5120x2880.png",
        "3840\t2160\t/usr/share/wallpapers/Mountain/contents/images/3840x2160.png",
        "400\t250\t/usr/share/wallpapers/Mountain/contents/screenshot.png",
        "4096\t4096\t/usr/share/backgrounds/gnome/blobs-l.jxl",
        "0\t0\t/usr/share/backgrounds/gnome/adwaita.xml",
        "1920\t1080\t/usr/share/backgrounds/gnome/pills-l.svg",
        "0\t0\t/home/u/Pictures/wallpapers/Aurora.JPG",
        "1\t1\trelative.jpg",
        "/usr/share/backgrounds/no-size.jpg",
        "",
    ].join("\n");
    assert.deepEqual(galleryImages(text, "/home/u", "Ubuntu"), [
        { path: "/home/u/Pictures/wallpapers/Aurora.JPG", name: "Aurora", width: 0, height: 0, mode: "", collection: "Yours" },
        { path: "/usr/share/backgrounds/gnome/blobs-l.jxl", name: "blobs-l", width: 4096, height: 4096, mode: "", collection: "GNOME" },
        { path: "/usr/share/wallpapers/Mountain/contents/images/5120x2880.png", name: "Mountain", width: 5120, height: 2880, mode: "", collection: "Plasma" },
        { path: "/usr/share/backgrounds/gnome/pills-l.svg", name: "pills-l", width: 1920, height: 1080, mode: "", collection: "GNOME" },
    ]);
    assert.deepEqual(galleryImages(""), []);
    assert.deepEqual(galleryImages(undefined), []);
});

test("the wallpaper grid knows the light and the dark one of a pair", () => {
    const text = [
        "/usr/share/wallpapers/Mountain/contents/images/1920x1080.png",
        "/usr/share/wallpapers/Mountain/contents/images_dark/1920x1080.png",
        "/usr/share/wallpapers/Mountain/contents/images_dark/3840x2160.png",
        "/usr/share/backgrounds/gnome/blobs-l.svg",
        "/usr/share/backgrounds/gnome/blobs-d.svg",
        // No partner, so -l is just its name.
        "/usr/share/backgrounds/gnome/lonely-l.png",
        "/usr/share/backgrounds/Fuwafuwa_by_amaral-dark.png",
        "/usr/share/backgrounds/Fuwafuwa_by_amaral-light.png",
        "/usr/share/backgrounds/Numbat_wallpaper_dimmed_3480x2160.png",
        "/usr/share/backgrounds/Numbat_wallpaper_light_3480x2160.png",
        "/usr/share/backgrounds/f40/default/f40-01-day.jxl",
        "/usr/share/backgrounds/f40/default/f40-01-night.jxl",
        "/usr/share/backgrounds/Clouds.jpg",
        // Alone, a name that says dark, light, night or day is just its
        // name, so it shows for either.
        "/home/u/Pictures/wallpapers/city-night.jpg",
        "/home/u/Pictures/wallpapers/sea_light.png",
        "/home/u/Pictures/wallpapers/hills-day.jpg",
    ].map(p => `1\t1\t${p}`).join("\n");
    const modes = {};
    for (const i of galleryImages(text, "/home/u")) {
        modes[i.path] = i.mode;
    }
    assert.deepEqual(modes, {
        "/usr/share/wallpapers/Mountain/contents/images/1920x1080.png": "light",
        "/usr/share/wallpapers/Mountain/contents/images_dark/3840x2160.png": "dark",
        "/usr/share/backgrounds/gnome/blobs-l.svg": "light",
        "/usr/share/backgrounds/gnome/blobs-d.svg": "dark",
        "/usr/share/backgrounds/gnome/lonely-l.png": "",
        "/usr/share/backgrounds/Fuwafuwa_by_amaral-dark.png": "dark",
        "/usr/share/backgrounds/Fuwafuwa_by_amaral-light.png": "light",
        "/usr/share/backgrounds/Numbat_wallpaper_dimmed_3480x2160.png": "dark",
        "/usr/share/backgrounds/Numbat_wallpaper_light_3480x2160.png": "light",
        "/usr/share/backgrounds/f40/default/f40-01-day.jxl": "light",
        "/usr/share/backgrounds/f40/default/f40-01-night.jxl": "dark",
        "/usr/share/backgrounds/Clouds.jpg": "",
        "/home/u/Pictures/wallpapers/city-night.jpg": "",
        "/home/u/Pictures/wallpapers/sea_light.png": "",
        "/home/u/Pictures/wallpapers/hills-day.jpg": "",
    });
});

test("each wallpaper is in a collection, for the grid's chips", () => {
    assert.equal(galleryCollection("/home/u/Pictures/wallpapers/a/b.jpg", "/home/u", "Ubuntu"), "Yours");
    assert.equal(galleryCollection("/usr/share/wallpapers/Next/contents/images/1x1.png", "/home/u", "Ubuntu"), "Plasma");
    assert.equal(galleryCollection("/usr/share/backgrounds/gnome/blobs-l.svg", "/home/u", "Ubuntu"), "GNOME");
    assert.equal(galleryCollection("/usr/share/backgrounds/f40/default/f40-01-day.jxl", "/home/u"), "Fedora 40");
    assert.equal(galleryCollection("/usr/share/backgrounds/fedora-workstation/x.png", "/home/u"), "Fedora Workstation");
    // Ubuntu puts its own loose in backgrounds.
    assert.equal(galleryCollection("/usr/share/backgrounds/Clouds.jpg", "/home/u", "Ubuntu"), "Ubuntu");
    assert.equal(galleryCollection("/usr/share/backgrounds/Clouds.jpg", "/home/u", ""), "Other");
    assert.equal(galleryCollection("/srv/x.jpg", "/home/u", "Ubuntu"), "Other");
    // Not /home/uv, which only starts like home.
    assert.equal(galleryCollection("/home/uv/Pictures/wallpapers/x.jpg", "/home/u", "Ubuntu"), "Other");

    assert.equal(distroName('ID=ubuntu\nNAME="Ubuntu"\n'), "Ubuntu");
    assert.equal(distroName('NAME="Fedora Linux"\n'), "Fedora");
    assert.equal(distroName("NAME='Debian GNU/Linux'\n"), "Debian");
    assert.equal(distroName("NAME=Arch Linux\n"), "Arch");
    assert.equal(distroName("ID=x\n"), "");
    assert.equal(distroName(undefined), "");

    const pic = collection => ({ collection });
    assert.deepEqual(galleryCollections([pic("Yours"), pic("Ubuntu"), pic("GNOME"), pic("Ubuntu")]), ["GNOME", "Ubuntu", "Yours"]);
    // One collection needs no chips.
    assert.deepEqual(galleryCollections([pic("GNOME"), pic("GNOME")]), []);
    assert.deepEqual(galleryCollections([]), []);
});

test("the wallpaper grid filters by light or dark, opening on the setting's", () => {
    assert.deepEqual(GALLERY_MODES, ["light", "dark", "any"]);
    assert.equal(galleryModeFor("lightWallpaper"), "light");
    assert.equal(galleryModeFor("darkWallpaper"), "dark");
    assert.equal(galleryModeFor(""), "any");
    const pic = (name, mode, collection) => ({ name, mode, collection });
    const images = [pic("a", "light", "GNOME"), pic("b", "dark", "GNOME"), pic("c", "", "GNOME"), pic("d", "dark", "Yours")];
    const names = list => list.map(i => i.name);
    // One that isn't one of a pair shows for either.
    assert.deepEqual(names(galleryFiltered(images, "light", "")), ["a", "c"]);
    assert.deepEqual(names(galleryFiltered(images, "dark", "")), ["b", "c", "d"]);
    assert.deepEqual(names(galleryFiltered(images, "any", "")), ["a", "b", "c", "d"]);
    assert.deepEqual(names(galleryFiltered(images, "dark", "Yours")), ["d"]);
    assert.deepEqual(names(galleryFiltered(images, "any", "Plasma")), []);
});

test("a picture fits a monitor of its shape, near enough", () => {
    const wide = [{ name: "DP-1", width: 3440, height: 1440 }];
    assert.equal(fitsScreens({ width: 3440, height: 1440 }, wide), true);
    assert.equal(fitsScreens({ width: 6880, height: 2880 }, wide), true);
    // 2560×1080 trims under 1% of it.
    assert.equal(fitsScreens({ width: 2560, height: 1080 }, wide), true);
    assert.equal(fitsScreens({ width: 3840, height: 2160 }, wide), false);
    assert.equal(fitsScreens({ width: 1440, height: 3440 }, wide), false);
    // 16:10 on 16:9 trims 10%.
    assert.equal(fitsScreens({ width: 2560, height: 1600 }, [{ width: 1920, height: 1080 }]), false);
    assert.equal(fitsScreens({ width: 1366, height: 768 }, [{ width: 1920, height: 1080 }]), true);
    // Any one monitor will do.
    assert.equal(fitsScreens({ width: 3840, height: 2160 }, [...wide, { width: 1920, height: 1080 }]), true);
    // A size unknown fits none, as nothing fits no monitors.
    assert.equal(fitsScreens({ width: 0, height: 0 }, wide), false);
    assert.equal(fitsScreens({ width: 3440, height: 1440 }, []), false);
});

test("the wallpaper grid puts your monitors' shape first, in rows", () => {
    const screens = [{ name: "DP-1", width: 3440, height: 1440 }];
    const pic = (name, width, height) => ({ path: `/p/${name}.jpg`, name, width, height });
    const images = [pic("a", 3840, 2160), pic("b", 3440, 1440), pic("c", 0, 0), pic("d", 5120, 2160), pic("e", 1920, 1080), pic("f", 2560, 1080)];
    const rows = galleryRows(images, screens, 2);
    assert.deepEqual(rows.map(r => [r.section, r.heading, r.images.map(i => i.name)]), [
        ["fits", "Fits your screen", ["b", "d"]],
        ["fits", "", ["f"]],
        ["others", "Other shapes", ["a", "c"]],
        ["others", "", ["e"]],
    ]);
    const two = [...screens, { name: "eDP-1", width: 1920, height: 1080 }];
    assert.deepEqual(galleryRows(images, two, 4).map(r => [r.heading, r.images.map(i => i.name)]), [
        ["Fits one of your screens", ["a", "b", "d", "e"]],
        ["", ["f"]],
        ["Other shapes", ["c"]],
    ]);
    // With none that fit, it says so, as the grid would look unsorted.
    assert.deepEqual(galleryRows([pic("a", 3840, 2160), pic("c", 0, 0)], screens, 1).map(r => r.heading),
        ["None of these fit your 3440×1440 screen", ""]);
    assert.deepEqual(galleryRows([pic("a", 3840, 2160)], two, 4).map(r => r.heading), [""]);
    assert.equal(galleryRows([pic("e", 3000, 3000)], two, 4)[0].heading, "None of these fit your screens");
    // With no monitor known, or every picture fitting, there's no heading.
    assert.deepEqual(galleryRows([pic("a", 3840, 2160)], [], 4),
        [{ section: "others", heading: "", images: [pic("a", 3840, 2160)] }]);
    assert.deepEqual(galleryRows([pic("b", 3440, 1440)], screens, 4),
        [{ section: "fits", heading: "", images: [pic("b", 3440, 1440)] }]);
    assert.deepEqual(galleryRows([], screens, 4), []);
});

test("the chosen file is the setting, from ~/ when it's home's", () => {
    const home = "/home/u";
    assert.equal(pickedWallpaper("/home/u/Pictures/Day one.jpg\n", home), "~/Pictures/Day one.jpg");
    assert.equal(pickedWallpaper("/srv/night.png\n", home), "/srv/night.png");
    // Not /home/uv, which only starts like home.
    assert.equal(pickedWallpaper("/home/uv/a.png\n", home), "/home/uv/a.png");
    // Cancelled, the chooser printed nothing; anything else isn't a path.
    assert.equal(pickedWallpaper("", home), "");
    assert.equal(pickedWallpaper("a.png\n", home), "");
    assert.equal(pickedWallpaper("/a\n/b\n", home), "");
    // As the page's field would set it.
    for (const v of ["~/Pictures/Day one.jpg", "/srv/night.png"]) {
        assert.equal(withSetting("{}", "lightWallpaper", v).error, undefined, v);
    }
});

// The user's case: a 16:10 picture on a 21:9 monitor.
const PICTURE = { width: 3840, height: 2400 };
const ULTRAWIDE = { width: 3440, height: 1440 };
const close = (actual, expected, what) => assert.ok(Math.abs(actual - expected) < 1e-6, `${what}: ${actual}, expected ${expected}`);

test("a picture fills the monitor, centered, trimming what's left over", () => {
    const f = wallpaperFrame(PICTURE, ULTRAWIDE);
    close(f.scale, 3440 / 3840, "scale");
    assert.equal(Math.round(f.shown.width), 3440);
    assert.equal(Math.round(f.shown.height), 2150);
    close(f.frame.x, 0, "frame x");
    close(f.frame.width, 3840, "frame width");
    close(f.frame.height, 1440 * 3840 / 3440, "frame height");
    close(f.frame.y, (2400 - f.frame.height) / 2, "frame y");
    for (const k of ["x", "y", "width", "height"]) {
        close(f.visible[k], f.frame[k], `all of the frame is on the picture: ${k}`);
    }
    close(f.trimmed.top, f.trimmed.bottom, "the same off the top and the bottom");
    close(f.trimmed.top + f.trimmed.bottom, 1 - 1440 / 2150, "a third of the height");
    assert.equal(f.trimmed.left, 0);
    assert.equal(f.trimmed.right, 0);
});

test("a picture wider than the monitor is trimmed at the sides", () => {
    const f = wallpaperFrame({ width: 5120, height: 1440 }, { width: 2560, height: 1440 });
    close(f.scale, 1, "scale");
    close(f.trimmed.left, 0.25, "left");
    close(f.trimmed.right, 0.25, "right");
    assert.equal(f.trimmed.top, 0);
    assert.deepEqual(f.visible, { x: 1280, y: 0, width: 2560, height: 1440 });
});

test("a picture the monitor's shape is shown whole, scaled", () => {
    const f = wallpaperFrame({ width: 1920, height: 1200 }, { width: 2560, height: 1600 });
    close(f.scale, 4 / 3, "scale up");
    assert.deepEqual(f.trimmed, { top: 0, bottom: 0, left: 0, right: 0 });
});

test("there's no frame until both sizes are known", () => {
    assert.equal(wallpaperFrame({ width: 0, height: 0 }, ULTRAWIDE), null, "an image still loading");
    assert.equal(wallpaperFrame(PICTURE, { width: 0, height: 1440 }), null);
    assert.equal(wallpaperFrame(null, ULTRAWIDE), null);
});

test("the caption gives the numbers in the monitor's pixels", () => {
    assert.equal(framingCaption("DP-1", PICTURE, ULTRAWIDE), "DP-1, 3440×1440: scaled to 3440×2150, trims 33% of its height (355 px top, 355 px bottom)");
    assert.equal(framingCaption("HDMI-A-1", { width: 5120, height: 1440 }, { width: 2560, height: 1440 }), "HDMI-A-1, 2560×1440: scaled to 5120×1440, trims 50% of its width (1280 px left, 1280 px right)");
    assert.equal(framingCaption("eDP-1", { width: 1920, height: 1200 }, { width: 2560, height: 1600 }), "eDP-1, 2560×1600: shows all of it, scaled to 2560×1600");
    assert.equal(framingCaption("DP-1", { width: 0, height: 0 }, ULTRAWIDE), "", "none while it loads");
});

test("monitors alike share a preview, sized in pixels", () => {
    assert.deepEqual(previewScreens([
        { name: "DP-1", width: 3440, height: 1440, devicePixelRatio: 1 },
        { name: "eDP-1", width: 1280, height: 800, devicePixelRatio: 2 },
        { name: "DP-2", width: 3440, height: 1440, devicePixelRatio: 1 },
        { name: "gone", width: 0, height: 0, devicePixelRatio: 1 },
    ]), [
        { name: "DP-1, DP-2", width: 3440, height: 1440 },
        { name: "eDP-1", width: 2560, height: 1600 },
    ]);
});

test("the preview fits the picture in its box and dims what the monitor trims", () => {
    const l = previewLayout(PICTURE, ULTRAWIDE, "fill", 240, 160);
    assert.equal(l.width, 240);
    assert.equal(l.height, 150);
    assert.deepEqual(l.image, { x: 0, y: 0, width: 240, height: 150 });
    close(l.frame.height, 240 * 1440 / 3440, "the frame is the monitor's shape");
    close(l.frame.y, (150 - l.frame.height) / 2, "centered");
    assert.equal(l.dims.length, 2, "a band above the frame and one below");
    close(l.dims[0].height, l.frame.y, "above");
    close(l.dims[1].y, l.frame.y + l.frame.height, "below");
    const tall = previewLayout({ width: 1200, height: 1600 }, ULTRAWIDE, "fill", 240, 160);
    assert.equal(tall.height, 160, "a portrait picture is held to the box's height");
    assert.equal(tall.width, 120);
    assert.equal(previewLayout({ width: 0, height: 0 }, ULTRAWIDE, "fill", 240, 160), null);
});

test("the page previews what the shell draws now, or the other mode's candidates", () => {
    const s = { lightWallpaper: "~/day.jpg", darkWallpaper: "#1a1d2e" };
    assert.deepEqual(previewCandidates(s, false, false, "/home/user/day.jpg", "/home/user"), ["/home/user/day.jpg"]);
    assert.deepEqual(previewCandidates(s, false, false, "", "/home/user"), [], "none drawn, none shown");
    assert.deepEqual(previewCandidates(s, true, false, "/home/user/day.jpg", "/home/user"), [], "a color isn't previewed");
    assert.deepEqual(previewCandidates({}, true, false, "/home/user/day.jpg", "/home/user", "/srv/w.png"),
        ["/srv/w.png", "/home/user/.config/hypr/wallpaper-dark.jpg", "/home/user/.config/hypr/wallpaper.jpg"]);
    assert.deepEqual(previewCandidates(s, false, true, "", "/home/user"),
        ["/home/user/day.jpg", "/home/user/.config/hypr/wallpaper-light.jpg", "/home/user/.config/hypr/wallpaper.jpg"]);
});

const ONE = '"fill", "fill-top", "fill-bottom", "fit", "stretch"';

test("each mode's position is one of the positions, and wallpaperPosition is both modes'", () => {
    for (const key of ["lightWallpaperPosition", "darkWallpaperPosition", "wallpaperPosition"]) {
        for (const p of POSITIONS) {
            assert.deepEqual(parseAppearance(JSON.stringify({ [key]: p })), { settings: { [key]: p } });
        }
        for (const bad of ["center", "", "FILL", 1, null]) {
            assert.equal(parseAppearance(JSON.stringify({ [key]: bad })).error,
                `${key} must be one of ${ONE}`, `${key} ${JSON.stringify(bad)}`);
        }
    }
    const loaded = loadAppearance('{"darkWallpaperPosition": "middle"}', null);
    assert.deepEqual(loaded.errors, [`appearance.json: darkWallpaperPosition must be one of ${ONE}`], "fails at load, naming it");
    assert.equal(wallpaperPosition(DEFAULTS, false), "fill", "fill when unset, as before");
    assert.equal(wallpaperPosition(DEFAULTS, true), "fill");
    const own = loadAppearance('{"lightWallpaperPosition": "fit"}', '{"darkWallpaperPosition": "stretch"}').settings;
    assert.equal(wallpaperPosition(own, false), "fit", "light's own");
    assert.equal(wallpaperPosition(own, true), "stretch", "dark's own, from the local file");
    const both = loadAppearance('{"wallpaperPosition": "fill-top", "darkWallpaperPosition": "fit"}', null).settings;
    assert.equal(wallpaperPosition(both, false), "fill-top", "wallpaperPosition where a mode sets none");
    assert.equal(wallpaperPosition(both, true), "fit", "a mode's own wins over wallpaperPosition");
    assert.equal(wallpaperPosition(loadAppearance('{"lightWallpaperPosition": "fit"}', '{"lightWallpaperPosition": "fill-top"}').settings, false), "fill-top", "the local file's wins");
    assert.deepEqual(JSON.parse(withSetting(null, "darkWallpaperPosition", "fill-bottom").text), { darkWallpaperPosition: "fill-bottom" });
    assert.match(withSetting(null, "lightWallpaperPosition", "left").error, /lightWallpaperPosition must be one of/);
});

test("a new wallpaper goes back to fill, centered; the same one keeps its position", () => {
    const set = (local, key, value, shared = null) => JSON.parse(withSetting(local, key, value, shared).text);
    const tall = '{"lightWallpaper": "~/day.jpg", "lightWallpaperPosition": "fill-top", "darkWallpaperPosition": "fit"}';
    assert.deepEqual(set(tall, "lightWallpaper", "~/beach.jpg"), { lightWallpaper: "~/beach.jpg", darkWallpaperPosition: "fit" },
        "light's position goes, dark's stays");
    assert.equal(wallpaperPosition(set(tall, "lightWallpaper", "~/beach.jpg"), false), "fill");
    assert.deepEqual(set(tall, "lightWallpaper", "~/day.jpg"), JSON.parse(tall), "the same picture again");
    assert.deepEqual(set(tall, "darkWallpaper", "#1a1d2e"), { lightWallpaper: "~/day.jpg", lightWallpaperPosition: "fill-top", darkWallpaper: "#1a1d2e" },
        "dark's, for a color too");
    assert.equal(set(tall, "dimStrength", 0.2).lightWallpaperPosition, "fill-top", "any other setting leaves it");
    assert.equal(set('{"lightWallpaperPosition": "fit"}', "lightWallpaper", "").lightWallpaperPosition, "fit", "the default again is no change");
    assert.equal(set('{"lightWallpaperPosition": "fit"}', "lightWallpaper", "~/day.jpg").lightWallpaperPosition, undefined, "the first one set");
    // The shared file's position can't be taken out from here, so the
    // local one says fill over it.
    for (const shared of ['{"lightWallpaperPosition": "fit"}', '{"wallpaperPosition": "stretch"}']) {
        const next = set(null, "lightWallpaper", "~/beach.jpg", shared);
        assert.deepEqual(next, { lightWallpaper: "~/beach.jpg", lightWallpaperPosition: "fill" }, shared);
        assert.equal(wallpaperPosition(loadAppearance(shared, JSON.stringify(next)).settings, false), "fill", shared);
    }
    assert.deepEqual(set('{"wallpaperPosition": "fit"}', "darkWallpaper", "~/night.jpg"),
        { darkWallpaper: "~/night.jpg", darkWallpaperPosition: "fill", wallpaperPosition: "fit" }, "both modes' stays, for light");
    assert.deepEqual(set(null, "lightWallpaper", "~/day.jpg", '{"lightWallpaper": "~/day.jpg", "lightWallpaperPosition": "fit"}'),
        { lightWallpaper: "~/day.jpg" }, "the shared file's picture, set here too, keeps its position");
});

test("stretch fills the monitor with the whole picture, out of its shape", () => {
    const f = wallpaperFrame(PICTURE, ULTRAWIDE, "stretch");
    assert.deepEqual(f.frame, { x: 0, y: 0, width: 3840, height: 2400 }, "the monitor shows all of it");
    assert.deepEqual(f.visible, { x: 0, y: 0, width: 3840, height: 2400 });
    assert.deepEqual(f.trimmed, { top: 0, bottom: 0, left: 0, right: 0 });
    assert.deepEqual(f.bars, { x: 0, y: 0 }, "no bars");
    assert.deepEqual(f.shown, { width: 3440, height: 1440 }, "the monitor's size");
    close(f.scale, 3440 / 3840, "across");
    close(f.scaleY, 1440 / 2400, "and down, not the same");
    assert.equal(framingCaption("DP-1", PICTURE, ULTRAWIDE, "stretch"), "DP-1, 3440×1440: stretches all of it to 3440×1440, 49% wider");
    assert.equal(framingCaption("eDP-1", PICTURE, { width: 1440, height: 2560 }, "stretch"), "eDP-1, 1440×2560: stretches all of it to 1440×2560, 184% taller");
    assert.equal(framingCaption("eDP-1", { width: 1920, height: 1200 }, { width: 2560, height: 1600 }, "stretch"), "eDP-1, 2560×1600: shows all of it, scaled to 2560×1600", "the monitor's shape: just scaled");
    for (const p of ["fill", "fill-top", "fill-bottom", "fit"]) {
        const g = wallpaperFrame(PICTURE, ULTRAWIDE, p);
        assert.equal(g.scaleY, g.scale, `${p} keeps the picture's shape`);
    }
});

test("the preview of a stretch draws the whole picture in the monitor's shape", () => {
    const l = previewLayout(PICTURE, ULTRAWIDE, "stretch", 240, 160);
    close(l.width, 240, "the monitor is the wider");
    close(l.height, 240 * 1440 / 3440, "the monitor's shape, not the picture's");
    assert.deepEqual(l.image, { x: 0, y: 0, width: l.width, height: l.height }, "the picture fills it");
    assert.deepEqual(l.frame, l.image);
    assert.deepEqual(l.dims, [], "nothing trimmed, so nothing dimmed");
});

test("fill-top keeps the top of a tall picture and trims the bottom", () => {
    const f = wallpaperFrame(PICTURE, ULTRAWIDE, "fill-top");
    assert.equal(f.frame.y, 0);
    assert.equal(f.trimmed.top, 0);
    close(f.trimmed.bottom, 1 - 1440 / 2150, "a third off the bottom");
    assert.equal(framingCaption("DP-1", PICTURE, ULTRAWIDE, "fill-top"), "DP-1, 3440×1440: scaled to 3440×2150, trims 33% of its height (710 px bottom)");
});

test("fill-bottom keeps the bottom and trims the top", () => {
    const f = wallpaperFrame(PICTURE, ULTRAWIDE, "fill-bottom");
    close(f.frame.y + f.frame.height, 2400, "down to the bottom edge");
    assert.equal(f.trimmed.bottom, 0);
    close(f.trimmed.top, 1 - 1440 / 2150, "a third off the top");
    assert.equal(framingCaption("DP-1", PICTURE, ULTRAWIDE, "fill-bottom"), "DP-1, 3440×1440: scaled to 3440×2150, trims 33% of its height (710 px top)");
});

test("a picture wider than the monitor stays centered whichever edge a fill keeps", () => {
    const wide = { width: 5120, height: 1440 };
    const screen = { width: 2560, height: 1440 };
    for (const p of ["fill", "fill-top", "fill-bottom"]) {
        const f = wallpaperFrame(wide, screen, p);
        assert.deepEqual(f.visible, { x: 1280, y: 0, width: 2560, height: 1440 }, p);
        assert.deepEqual(f.trimmed, { top: 0, bottom: 0, left: 0.25, right: 0.25 }, p);
    }
});

test("fit shows the whole picture, with bars where it doesn't reach", () => {
    const f = wallpaperFrame(PICTURE, ULTRAWIDE, "fit");
    close(f.scale, 0.6, "scaled to the height");
    assert.deepEqual(f.visible, { x: 0, y: 0, width: 3840, height: 2400 });
    assert.deepEqual(f.trimmed, { top: 0, bottom: 0, left: 0, right: 0 });
    close(f.bars.x, (3440 - 2304) / 2, "bars at the sides");
    assert.equal(f.bars.y, 0);
    assert.equal(framingCaption("DP-1", PICTURE, ULTRAWIDE, "fit"), "DP-1, 3440×1440: shows all of it at 2304×1440, with 568 px bars left and right");
    const wide = wallpaperFrame({ width: 5120, height: 1440 }, { width: 2560, height: 1440 }, "fit");
    close(wide.bars.y, 360, "a wide picture's bars are above and below");
    assert.equal(framingCaption("DP-1", { width: 5120, height: 1440 }, { width: 2560, height: 1440 }, "fit"), "DP-1, 2560×1440: shows all of it at 2560×720, with 360 px bars top and bottom");
    assert.equal(wallpaperFrame({ width: 1920, height: 1200 }, { width: 2560, height: 1600 }, "fit").bars.x, 0, "none for a picture the monitor's shape");
    assert.equal(wallpaperFrame(PICTURE, ULTRAWIDE, "fill").bars.x, 0, "none in a fill");
    assert.throws(() => wallpaperFrame(PICTURE, ULTRAWIDE, "middle"), /unknown wallpaper position: middle/);
});

test("the preview of a fit draws the monitor whole, the picture inside it", () => {
    const l = previewLayout(PICTURE, ULTRAWIDE, "fit", 240, 160);
    assert.deepEqual(l.frame, { x: 0, y: 0, width: l.width, height: l.height });
    close(l.width, 240, "the monitor is the wider");
    close(l.height, 240 * 1440 / 3440, "the monitor's shape");
    close(l.image.height, l.height, "the picture's full height");
    close(l.image.x, (240 - l.image.width) / 2, "centered");
    assert.deepEqual(l.dims, [], "nothing trimmed, so nothing dimmed");
    const top = previewLayout(PICTURE, ULTRAWIDE, "fill-top", 240, 160);
    assert.equal(top.frame.y, 0);
    assert.equal(top.dims.length, 1, "only below");
});

test("the shell and the lock place a picture as wallpaperFrame says", () => {
    assert.deepEqual(wallpaperPlacement("fill"), { fit: false, stretch: false, vertical: "center" });
    assert.deepEqual(wallpaperPlacement("fill-top"), { fit: false, stretch: false, vertical: "top" });
    assert.deepEqual(wallpaperPlacement("fill-bottom"), { fit: false, stretch: false, vertical: "bottom" });
    assert.deepEqual(wallpaperPlacement("fit"), { fit: true, stretch: false, vertical: "center" });
    assert.deepEqual(wallpaperPlacement("stretch"), { fit: false, stretch: true, vertical: "center" });
});

test("the page's ‹ and › step through each mode's positions, stopping at either end", () => {
    assert.deepEqual(POSITION_CHOICES.map(c => c.position), POSITIONS);
    assert.equal(POSITION_CHOICES[POSITION_CHOICES.length - 1].label, "Stretch to fill");
    assert.equal(positionAt({}, false), 0);
    assert.equal(positionAt({ lightWallpaperPosition: "fit" }, false), 3);
    assert.equal(positionAt({ lightWallpaperPosition: "fit" }, true), 0, "dark's is its own");
    assert.equal(positionAt({ wallpaperPosition: "stretch" }, true), 4, "wallpaperPosition where a mode sets none");
    assert.equal(steppedPositionAt(0, -1), 0);
    assert.equal(steppedPositionAt(0, 1), 1);
    assert.equal(steppedPositionAt(4, 1), 4);
});

test("tidewm's file has the dim strength as its dim_inactive, and only what's set", () => {
    const text = appearanceConf({ dimStrength: 0.12, mode: "dark" });
    assert.ok(text.startsWith("# Written by tide from appearance.json"), text);
    assert.match(text, /\ndim_inactive 0\.12\n/);
    assert.deepEqual(settingLines(appearanceConf({ mode: "dark" })), []);
    assert.ok(appearanceConf({ dimStrength: 0 }).includes("\ndim_inactive 0\n"), "none at all");
});

// The greeter's copy of the look (SPEC.md §11).
test("the look's folder is the user's under the root, and none for a name that couldn't be one", () => {
    assert.equal(lookDir("", "mikel"), `${LOOK_ROOT}/mikel`);
    assert.equal(LOOK_ROOT, "/var/lib/tide/look");
    assert.equal(lookDir("/tmp/look", "mikel"), "/tmp/look/mikel");
    for (const bad of ["", ".", "..", "a/b", undefined]) {
        assert.equal(lookDir("", bad), "");
    }
});

function runLook(dir, light, dark) {
    const [cmd, ...args] = lookCommand(dir, light, dark);
    return spawnSync(cmd, args, { encoding: "utf8" });
}

test("the look's copies are each mode's first readable picture, and none goes when there's none", () => {
    const tmp = mkdtempSync(join(tmpdir(), "tide-look-"));
    try {
        const dir = join(tmp, "look");
        mkdirSync(dir);
        writeFileSync(join(tmp, "day.jpg"), "day");
        writeFileSync(join(tmp, "night.png"), "night");
        mkdirSync(join(tmp, "folder.jpg"));
        let r = runLook(dir, [join(tmp, "missing.jpg"), join(tmp, "folder.jpg"), join(tmp, "day.jpg")], [join(tmp, "night.png")]);
        assert.equal(r.status, 0, r.stderr);
        assert.deepEqual(lookCopied(r.stdout), { light: true, dark: true });
        assert.equal(readFileSync(join(dir, "light"), "utf8"), "day");
        assert.equal(readFileSync(join(dir, "dark"), "utf8"), "night");
        // Readable by the greeter's user.
        assert.equal(statSync(join(dir, "dark")).mode & 0o777, 0o644);
        // A color for dark, now: nothing to copy, and the old copy goes.
        r = runLook(dir, [join(tmp, "day.jpg")], ["#102030"]);
        assert.equal(r.status, 0, r.stderr);
        assert.deepEqual(lookCopied(r.stdout), { light: true, dark: false });
        assert.equal(spawnSync("test", ["-e", join(dir, "dark")]).status, 1);
        assert.deepEqual(lookCommand(dir, ["#abcdef"], []).slice(4), [dir, "--"]);
    } finally {
        rmSync(tmp, { recursive: true });
    }
});

test("with no look folder, setup hasn't made one, which the script says by its status", () => {
    const tmp = mkdtempSync(join(tmpdir(), "tide-look-"));
    try {
        const r = runLook(join(tmp, "none"), [], []);
        assert.equal(r.status, 2);
        assert.equal(r.stdout, "");
    } finally {
        rmSync(tmp, { recursive: true });
    }
});

test("the look file has the schedule's settings and each mode's wallpaper, and reads back", () => {
    const settings = Object.assign({}, DEFAULTS, {
        mode: "sun", latitude: 40.7, longitude: -74, dimStrength: 0.2,
        darkWallpaper: "#102030", lightWallpaper: "~/day.jpg", lightWallpaperPosition: "fit",
    });
    const text = lookJson(settings, ["/home/u/day.jpg"], ["#102030"], { light: true, dark: false });
    const json = JSON.parse(text);
    // Only what the greeter needs: no dim, no paths into the home.
    assert.deepEqual(Object.keys(json).sort(), ["dark", "darkWallpaper", "latitude", "light", "lightWallpaper", "longitude", "mode"]);
    assert.deepEqual(json.lightWallpaper, { color: "", image: true, position: "fit" });
    assert.deepEqual(json.darkWallpaper, { color: "#102030", image: false, position: "fill" });
    const read = parseLook(text);
    assert.equal(read.error, undefined);
    assert.equal(read.look.settings.mode, "sun");
    assert.deepEqual(read.look.darkWallpaper, { color: "#102030", image: false, position: "fill" });
    // No picture found for light: the greeter draws its own background.
    assert.equal(JSON.parse(lookJson(settings, ["/home/u/day.jpg"], ["#102030"], { light: false, dark: false })).lightWallpaper.image, false);
});

test("a look file that's wrong is an error, not a look", () => {
    assert.match(parseLook("{").error, /./);
    assert.match(parseLook("[]").error, /object/);
    assert.match(parseLook('{"mode": "sun"}').error, /latitude/);
    assert.match(parseLook('{"lightWallpaper": {"color": "red"}}').error, /lightWallpaper.color/);
    assert.match(parseLook('{"darkWallpaper": {"position": "tile"}}').error, /darkWallpaper.position/);
    // An empty one is the default schedule and no wallpaper.
    assert.deepEqual(parseLook("{}").look.lightWallpaper, { color: "", image: false, position: "fill" });
});

test("the greeter shows the mode the user's schedule gives now, with that mode's wallpaper", () => {
    const look = parseLook(lookJson(DEFAULTS, ["/h/day.jpg"], ["#102030"], { light: true, dark: false })).look;
    const noon = lookAt(look, at(2026, 6, 1, 12), "/var/lib/tide/look/u");
    assert.equal(noon.dark, false);
    assert.equal(noon.path, "/var/lib/tide/look/u/light");
    assert.equal(noon.next, at(2026, 6, 1, 19));
    const night = lookAt(look, at(2026, 6, 1, 22), "/var/lib/tide/look/u");
    assert.equal(night.dark, true);
    assert.equal(night.path, "");
    assert.equal(night.color, "#102030");
});

test("the lock's record says light or dark, which the lock's face follows", () => {
    assert.equal(wallpaperRecord("/srv/day.jpg", "fit", false), "/srv/day.jpg\nfit\nlight\n");
    assert.deepEqual(recordedWallpaper(wallpaperRecord("/srv/day.jpg", "fit", false)), { path: "/srv/day.jpg", color: "", position: "fit", dark: false });
    assert.deepEqual(recordedWallpaper(wallpaperRecord("", "fill", true)), { path: "", color: "", position: "fill", dark: true });
    // An older record says neither, and the lock stays dark.
    assert.equal("dark" in recordedWallpaper("/srv/day.jpg\nfill\n"), false);
    assert.match(recordedWallpaper("/srv/day.jpg\nfill\ndusk\n").error, /dark or light/);
});

test("a color wallpaper is lightened behind the light face, as it's darkened behind the dark one", () => {
    assert.equal(lockColor("#808080", true), "#404040");
    assert.equal(lockColor("#808080", false), "#c0c0c0");
    assert.equal(lockColor("#f0f0f0", false), "#ffffff", "held at white");
});

test("look.json is written readable by all, whatever the umask, and replaced whole", () => {
    const tmp = mkdtempSync(join(tmpdir(), "tide-look-"));
    try {
        const [cmd, ...args] = lookWriteCommand(tmp, '{"mode": "schedule"}\n');
        const r = spawnSync("sh", ["-c", 'umask 077; exec "$@"', "sh", cmd, ...args], { encoding: "utf8" });
        assert.equal(r.status, 0, r.stderr);
        assert.equal(readFileSync(join(tmp, "look.json"), "utf8"), '{"mode": "schedule"}\n');
        assert.equal(statSync(join(tmp, "look.json")).mode & 0o777, 0o644);
        assert.equal(spawnSync("test", ["-e", join(tmp, ".look.json.tmp")]).status, 1);
        // A folder it can't write is a failure.
        const [c2, ...a2] = lookWriteCommand(join(tmp, "none"), "{}");
        assert.notEqual(spawnSync(c2, a2).status, 0);
    } finally {
        rmSync(tmp, { recursive: true });
    }
});

test("the bar is at the top unless barPosition puts it at the bottom", () => {
    assert.equal(barAtBottom(DEFAULTS), false, "top when unset, as before");
    assert.equal(barAtBottom(loadAppearance('{"barPosition": "bottom"}', null).settings), true);
    assert.equal(barAtBottom(loadAppearance('{"barPosition": "bottom"}', '{"barPosition": "top"}').settings), false, "the local file's wins");
    const bad = loadAppearance('{"barPosition": "left"}', null);
    assert.deepEqual(bad.errors, ['appearance.json: barPosition must be one of "top", "bottom"']);
    assert.equal(barAtBottom(bad.settings), false, "a bad one keeps the last good");
    assert.deepEqual(BAR_CHOICES.map(c => c.position), BAR_POSITIONS);
});

test("barIcons is a list of icons, each shown or not, and anything else fails naming it", () => {
    const icons = [{ id: "clocks", shown: true }, { id: "network", shown: false }];
    assert.deepEqual(loadAppearance(JSON.stringify({ barIcons: icons }), null).settings.barIcons, icons);
    assert.deepEqual(loadAppearance(null, JSON.stringify({ barIcons: icons })).settings.barIcons, icons, "a machine's own");
    assert.deepEqual(parseAppearance('{"barIcons": [{"id": "gone", "shown": true}]}').settings.barIcons,
        [{ id: "gone", shown: true }], "an id the bar doesn't know is its to drop, so a newer tide's list loads");
    for (const bad of ['"network"', '[{"id": "network"}]', '[{"id": "network", "shown": "yes"}]',
        '[{"id": "network", "shown": true, "at": 2}]', '[{"id": "", "shown": true}]', '[null]', '[["network", true]]']) {
        const loaded = loadAppearance(`{"barIcons": ${bad}}`, null);
        assert.equal(loaded.errors.length, 1, bad);
        assert.match(loaded.errors[0], /^appearance\.json: barIcons must be a list/, bad);
        assert.equal(loaded.settings.barIcons, undefined, `${bad} keeps the last good`);
    }
});

test("barLayout is a list of the bar's items, each in a zone and shown or not, and anything else fails naming it", () => {
    const layout = [{ id: "workspaces", zone: "center", shown: true }, { id: "title", zone: "center", shown: false }];
    assert.deepEqual(loadAppearance(JSON.stringify({ barLayout: layout }), null).settings.barLayout, layout);
    assert.deepEqual(parseAppearance('{"barLayout": [{"id": "gone", "zone": "left", "shown": true}]}').settings.barLayout,
        [{ id: "gone", zone: "left", shown: true }], "an id the bar doesn't know is its to drop, so a newer tide's list loads");
    for (const bad of ['"center"', '[{"id": "title", "shown": true}]', '[{"id": "title", "zone": "middle", "shown": true}]',
        '[{"id": "title", "zone": "center", "shown": "no"}]', '[{"id": "title", "zone": "center", "shown": true, "at": 1}]', '[null]']) {
        const loaded = loadAppearance(`{"barLayout": ${bad}}`, null);
        assert.equal(loaded.errors.length, 1, bad);
        assert.match(loaded.errors[0], /^appearance\.json: barLayout must be a list/, bad);
        assert.equal(loaded.settings.barLayout, undefined, `${bad} keeps the last good`);
    }
});

test("the Bar page's icon list is written to the local file, beside the rest", () => {
    const icons = [{ id: "network", shown: false }];
    const r = withSetting('{"barPosition": "bottom"}', "barIcons", icons);
    assert.deepEqual(JSON.parse(r.text), { barPosition: "bottom", barIcons: icons });
    assert.match(withSetting(null, "barIcons", [{ id: "network" }]).error, /^barIcons must be/);
});

test("the grid asks for thumbnails in its own order, so the first page comes first", () => {
    const rows = [
        { section: "fits", heading: "Fits your screen", images: [{ path: "/w/b.jpg" }, { path: "/w/a b.png" }] },
        { section: "others", heading: "Other shapes", images: [{ path: "/w/c.jxl" }] },
    ];
    assert.deepEqual(galleryThumbnailCommand(rows), ["tide-pick", "--thumbnails", "/w/b.jpg", "/w/a b.png", "/w/c.jxl"]);
    assert.deepEqual(galleryThumbnailCommand([]), ["tide-pick", "--thumbnails"]);
});

test("a thumbnail line is a picture and its thumbnail, or none", () => {
    assert.deepEqual(galleryThumbnail("/w/a b.png\t/c/thumbnails/x-large/0a.png"), { path: "/w/a b.png", thumb: "/c/thumbnails/x-large/0a.png" });
    assert.deepEqual(galleryThumbnail("/w/c.jxl\t"), { path: "/w/c.jxl", thumb: "" });
    for (const line of ["", "tide-pick: oops", "\t/c/x.png", "relative.png\t/c/x.png", undefined]) {
        assert.equal(galleryThumbnail(line), null, String(line));
    }
});

test("a cell draws its thumbnail, else the picture, and nothing while it waits", () => {
    const thumbs = { "/w/a b.png": "/c/thumbnails/x-large/0a.png", "/w/c.jxl": "" };
    assert.equal(gallerySource("/w/a b.png", thumbs, false), "file:///c/thumbnails/x-large/0a.png");
    assert.equal(gallerySource("/w/c.jxl", thumbs, false), "file:///w/c.jxl", "none made: the grid draws the picture");
    assert.equal(gallerySource("/w/d.jpg", thumbs, false), "", "still being made: nothing decoded whole meanwhile");
    assert.equal(gallerySource("/w/d.jpg", thumbs, true), "file:///w/d.jpg", "tide-pick done without it, or gone");
    assert.equal(gallerySource("/w/d.jpg", undefined, true), "file:///w/d.jpg");
});

test("stdout's lines are taken whole, as they come", () => {
    assert.deepEqual(newLines("", 0), { lines: [], taken: 0 });
    assert.deepEqual(newLines("/a\t/t/a", 0), { lines: [], taken: 0 }, "a line cut short waits");
    assert.deepEqual(newLines("/a\t/t/a\n/b\t", 0), { lines: ["/a\t/t/a"], taken: 8 });
    assert.deepEqual(newLines("/a\t/t/a\n/b\t\n/c\t/t/c\n", 8), { lines: ["/b\t", "/c\t/t/c"], taken: 20 });
    assert.deepEqual(newLines("/a\t/t/a\n", 8), { lines: [], taken: 8 }, "nothing new");
});

test("the bar's color is lightBarColor or darkBarColor, or the palette's", () => {
    const s = parseAppearance('{"lightBarColor": "#DFE3EE", "darkBarColor": "#13303a"}').settings;
    assert.equal(barColor(s, false), "#dfe3ee");
    assert.equal(barColor(s, true), "#13303a");
    assert.equal(barColor({}, true), "", "none set: the palette's");
    assert.equal(withSetting('{"darkBarColor": "#13303a"}', "darkBarColor", null).text.includes("darkBarColor"), false, "Default takes it out");
});

test("a bar color the mode's text can't be read on fails at load, naming it", () => {
    for (const [json, want] of [
        ['{"darkBarColor": "#ffffff"}', /^appearance\.json: darkBarColor is too light/],
        ['{"lightBarColor": "#000"}', /^appearance\.json: lightBarColor is too dark/],
        ['{"lightBarColor": "blue"}', /^appearance\.json: lightBarColor must be a color/],
        ['{"darkBarColor": ""}', /^appearance\.json: darkBarColor must be a color/],
    ]) {
        const loaded = loadAppearance(json, null);
        assert.match(loaded.errors[0], want, json);
    }
});

test("the Bar page offers the wallpaper colors each mode's text reads on", () => {
    assert.equal(contrast("#000000", "#ffffff"), 21);
    for (const dark of [false, true]) {
        const offered = barColors(dark);
        assert.ok(offered.length >= 3, `some for ${dark ? "dark" : "light"}`);
        for (const c of offered) {
            assert.ok(barColorReads(c.color, dark), c.label);
            assert.ok(contrast(c.color, dark ? "#ededf1" : "#1f1f24") >= BAR_CONTRAST, c.label);
            assert.equal(withSetting("{}", dark ? "darkBarColor" : "lightBarColor", c.color).error, undefined, c.label);
        }
    }
    assert.ok(!barColors(true).some(c => barColors(false).includes(c)), "no color offered for both");
});

test("the Bar page's choices start with Default, the palette's own, which takes the setting out", () => {
    for (const dark of [false, true]) {
        const [first, ...rest] = barColorChoices(dark);
        assert.deepEqual(first, { label: "Default", color: dark ? "#16161a" : "#fafafb", value: null });
        assert.deepEqual(rest.map(c => c.value), barColors(dark).map(c => c.color));
    }
});

test("sunrise and sunset wait for the time zone's city past tide-tz's retry", () => {
    // A login where tide-tz is slow, or fails and is tried a minute later
    assert.equal(placeAwaited(false, 5 * 1000), true);
    assert.equal(placeAwaited(false, 61 * 1000), true);
    assert.equal(placeAwaited(false, PLACE_WAIT_MS), false);
    // tide-tz answered, with a city or without one: no more waiting
    assert.equal(placeAwaited(true, 0), false);
});

test("schedule checks and stepping compare parsed times, ignoring leading zeroes", () => {
    const r = loadAppearance('{"mode": "schedule", "light": "07:00", "dark": "7:00"}', null);
    assert.deepEqual(r.errors, ["appearance.json: light and dark must be different times"]);
    assert.equal(steppedTimePast("07:15", 1, "7:30"), "07:45");
});

test("framingCaption omits empty trim parentheses when each side rounds to 0 px", () => {
    const caption = framingCaption("DP-1", { width: 2560, height: 1441 }, { width: 1920, height: 1080 }, "fill");
    assert.ok(!caption.includes("()"), `unexpected empty trim details: ${caption}`);
});
