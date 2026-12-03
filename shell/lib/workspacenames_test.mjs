// Tests for workspacenames.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
    MAX_NAME, DEFAULT_STANDING, DEFAULT_SETTINGS, checkName, sameName, matchName, homeName,
    parseWorkspaceSettings, loadWorkspaceSettings, inAppPatterns, workspacesLua, luaString,
    checkPatterns, cleanTitle, firstWord, shortName, isHomeApp, homeAppEntry, homeAppPrograms, homeAppLaunches,
    workspaceStartApps, appWorkspace, workspaceAppRules, workspaceAppArrived, workspaceAppSweep, workspaceAppLaunches,
    NO_UNCOVERED, uncoveredOpened, uncoveredClosed, homeSweep, homeAppArrived, promptWanted, clientAt, normalizeAppId, checkMuteEntry,
    promptRows, promptChoice, NO_PROMPTS, promptQueued, promptDone, promptWindowGone,
    promptHeading, promptAnswer, promptCancel,
    NO_WINDOWS, windowOpened, windowFocused, windowClosed, windowAnswered, checkMuted, withMuted,
    workspaceSettingsOf, workspaceSetting, asksForName, askingWorkspaces, pinnedOn, pinnedMatchers, appMatchers, listedApps,
} from "./workspacenames.mjs";

test("a name is one line, trimmed, at most 32 characters", () => {
    assert.equal(MAX_NAME, 32);
    assert.deepEqual(checkName("  PR-12 login "), { name: "PR-12 login" });
    assert.deepEqual(checkName("x".repeat(32)), { name: "x".repeat(32) });
    assert.match(checkName("x".repeat(33)).error, /at most 32/);
    // Characters, not UTF-16 units.
    assert.deepEqual(checkName("🙂".repeat(32)), { name: "🙂".repeat(32) });
    assert.match(checkName("   ").error, /needs a name/);
    assert.match(checkName(undefined).error, /needs a name/);
    assert.match(checkName("a\nb").error, /one line/);
});

test("a name can't hold quotes, backslashes, @ or control characters", () => {
    for (const bad of ['team "x"', "it's", "a`b", "a\\b", "a\tb", "a\u007fb", "re@DP-2"]) {
        assert.match(checkName(bad).error, /can't have quotes, backslashes, @ or control characters/, bad);
    }
    assert.deepEqual(checkName("PR-12, login (2) — draft"), { name: "PR-12, login (2) — draft" });
    // A configured one is an error at load naming it.
    const { errors } = loadWorkspaceSettings('{"standing": ["in", "team \\"x\\""]}', null);
    assert.match(errors[0], /standing: "team \\"x\\"": a workspace's name can't have quotes/);
    // A short name drops them, so the prompt never starts with one.
    assert.equal(cleanTitle('Say "hi" to `it` \\ now - Google Chrome', "Google Chrome"), "Say hi to it now");
    assert.equal(cleanTitle("mail@example.com - Google Chrome", "Google Chrome"), "mailexample.com");
    assert.equal(shortName('Re: "PR-12"', "", checkPatterns(['"(PR-[0-9]+)"']).patterns), "PR-12");
});

test("a typed name matches an existing one without case, keeping its case", () => {
    assert.equal(sameName("PR-12", "pr-12"), true);
    assert.equal(sameName("PR-12", "PR 12"), false);
    assert.equal(matchName(["in", "Docs"], "docs"), "Docs");
    assert.equal(matchName(["in", "Docs"], "doc"), null);
});

test("with no files, the standing workspaces are in, re, oc and me, and in is home", () => {
    assert.deepEqual(DEFAULT_STANDING, ["in", "re", "oc", "me"]);
    const { settings, errors } = loadWorkspaceSettings(null, null);
    assert.deepEqual(errors, []);
    assert.deepEqual(settings, DEFAULT_SETTINGS);
    assert.equal(homeName(settings), "in");
});

test("home is the first standing workspace, whatever it's called", () => {
    const { settings } = loadWorkspaceSettings('{"standing": ["home", "in"]}', null);
    assert.equal(homeName(settings), "home");
    assert.deepEqual(settings.standing, ["home", "in"]);
});

test("each setting is a list, so the local file's replaces the shared one's whole", () => {
    const { settings, errors } = loadWorkspaceSettings(
        '{"standing": ["in", "re"], "inApps": ["thunderbird", "chat.google.com"]}',
        '{"inApps": ["spotify"]}');
    assert.deepEqual(errors, []);
    assert.deepEqual(settings.standing, ["in", "re"]);
    assert.deepEqual(settings.inApps, ["spotify"]);
    assert.deepEqual(settings.namePatterns, []);
});

test("a bad setting is an error at load naming it, and the last good settings stay", () => {
    const good = { standing: ["a"], inApps: [], namePatterns: [] };
    const cases = [
        ['{"standing": []}', /workspaces.json: standing must name at least one/],
        ['{"standing": "in"}', /standing must be a list/],
        ['{"standing": ["in", 3]}', /standing must list text, not 3 at 2/],
        ['{"standing": ["in", "IN"]}', /standing names "IN" twice/],
        ['{"standing": [" in"]}', /standing: " in" has space around it/],
        [`{"standing": ["${"x".repeat(33)}"]}`, /standing: "x+": a workspace's name is at most 32/],
        ['{"inApps": [""]}', /inApps must list text/],
        ['{"inapps": []}', /inapps isn't a setting/],
        ['[]', /expected an object/],
        ['{"standing": ["in"', /line 1/],
    ];
    for (const [text, want] of cases) {
        const { settings, errors } = loadWorkspaceSettings(text, null, good);
        assert.equal(errors.length, 1, text);
        assert.match(errors[0], want, text);
        assert.equal(settings, good);
    }
    const local = loadWorkspaceSettings(null, '{"standing": []}', good);
    assert.match(local.errors[0], /^workspaces.local.json: standing/);
    assert.match(parseWorkspaceSettings('{"standing": []}').error, /standing/);
});

test("with no workspaceSettings, no workspace asks for a name and nothing is pinned", () => {
    const { settings } = loadWorkspaceSettings('{"standing": ["home", "in"]}', null);
    assert.equal(settings.workspaceSettings, null);
    assert.deepEqual(workspaceSettingsOf(settings), {});
    assert.deepEqual(workspaceSetting(settings, "home"), { askForName: false, startApps: [], pinnedApps: [] }, "not even home");
    assert.equal(asksForName(settings, "home"), false);
    assert.equal(asksForName(settings, "home@DP-2"), false);
    assert.equal(asksForName(settings, "in"), false);
    assert.deepEqual(askingWorkspaces(DEFAULT_SETTINGS), []);
});

test("home asks once its askForName is on, matched ignoring case and on any monitor", () => {
    const { settings, errors } = loadWorkspaceSettings('{"standing": ["home", "in"], "workspaceSettings": {"home": {"askForName": true}}}', null);
    assert.deepEqual(errors, []);
    assert.deepEqual(workspaceSetting(settings, "home"), { askForName: true, startApps: [], pinnedApps: [] });
    assert.equal(asksForName(settings, "HOME"), true, "a name matches ignoring case");
    assert.equal(asksForName(settings, "home@DP-2"), true, "a monitor's part is its workspace");
    assert.equal(asksForName(settings, "in"), false);
    assert.deepEqual(askingWorkspaces(settings), ["home"]);
});

test("workspaceSettings sets each workspace's askForName, startApps and pinnedApps, and what it leaves out is off", () => {
    const { settings, errors } = loadWorkspaceSettings(JSON.stringify({
        standing: ["in", "re", "oc"],
        workspaceSettings: { in: { pinnedApps: ["gmail"] }, RE: { askForName: true, startApps: ["youtube-music"] } },
    }), null);
    assert.deepEqual(errors, []);
    assert.deepEqual(workspaceSetting(settings, "in"), { askForName: false, startApps: [], pinnedApps: ["gmail"] }, "home doesn't ask once the setting is there");
    assert.deepEqual(workspaceSetting(settings, "re"), { askForName: true, startApps: ["youtube-music"], pinnedApps: [] });
    assert.deepEqual(workspaceSetting(settings, "oc"), { askForName: false, startApps: [], pinnedApps: [] }, "a workspace it doesn't list");
    assert.deepEqual(askingWorkspaces(settings), ["RE"]);
    assert.deepEqual(listedApps(Object.assign({}, settings, { inApps: ["slack"] })), ["slack", "youtube-music", "gmail"]);
});

test("home falls back to legacy inApps unless its startApps is set, excluding apps claimed by other workspaces", () => {
    const { settings, errors } = loadWorkspaceSettings(JSON.stringify({
        standing: ["in", "mu"],
        inApps: ["gmail", "youtube-music", "firefox"],
        workspaceSettings: { mu: { startApps: ["youtube-music", "firefox.desktop"] } },
    }), null);
    assert.deepEqual(errors, []);
    assert.deepEqual(workspaceSetting(settings, "in").startApps, ["gmail"]);
    assert.deepEqual(workspaceSetting(settings, "mu").startApps, ["youtube-music", "firefox.desktop"]);
    assert.deepEqual(workspaceStartApps(settings), [
        { workspace: "in", apps: ["gmail"] },
        { workspace: "mu", apps: ["youtube-music", "firefox.desktop"] },
    ]);
    assert.equal(appWorkspace("firefox", { workspaceApps: workspaceStartApps(settings), resolved: {} }), "mu");
    // Explicit empty startApps on home overrides legacy inApps.
    const override = loadWorkspaceSettings(JSON.stringify({
        standing: ["in", "mu"],
        inApps: ["gmail"],
        workspaceSettings: { in: { startApps: [] }, mu: { startApps: ["youtube-music"] } },
    }), null);
    assert.deepEqual(override.errors, []);
    assert.deepEqual(workspaceSetting(override.settings, "in").startApps, []);
    assert.deepEqual(workspaceStartApps(override.settings), [{ workspace: "mu", apps: ["youtube-music"] }]);
});

test("a local file's workspaceSettings replaces the shared one whole", () => {
    const { settings } = loadWorkspaceSettings(
        '{"workspaceSettings": {"in": {"askForName": true, "pinnedApps": ["gmail"]}}}',
        '{"workspaceSettings": {"re": {"askForName": true}}}');
    assert.deepEqual(workspaceSettingsOf(settings), { re: { askForName: true } });
});

test("a bad workspaceSettings is an error at load naming it, and the last good settings stay", () => {
    const good = { standing: ["a"], inApps: [], namePatterns: [], workspaceSettings: null };
    const cases = [
        ['{"workspaceSettings": []}', /workspaceSettings must be an object/],
        ['{"workspaceSettings": null}', /workspaceSettings must be an object/],
        ['{"workspaceSettings": {"in": true}}', /workspaceSettings: "in" must be an object/],
        ['{"workspaceSettings": {"in": {"askForName": "yes"}}}', /workspaceSettings: "in": askForName must be true or false, not "yes"/],
        ['{"workspaceSettings": {"in": {"pinned": []}}}', /workspaceSettings: "in": pinned isn't a setting/],
        ['{"workspaceSettings": {"in": {"startApps": "gmail"}}}', /workspaceSettings: "in": startApps must be a list/],
        ['{"workspaceSettings": {"in": {"startApps": [""]}}}', /workspaceSettings: "in": startApps must list text/],
        ['{"workspaceSettings": {"in": {"startApps": ["gmail"]}, "mu": {"startApps": ["Gmail"]}}}', /workspaceSettings: "mu": startApps lists "Gmail", which is already on "in"/],
        ['{"workspaceSettings": {"in": {"startApps": ["firefox"]}, "mu": {"startApps": ["firefox.desktop"]}}}', /workspaceSettings: "mu": startApps lists "firefox.desktop", which is already on "in"/],
        ['{"workspaceSettings": {"in": {"startApps": ["https://mail.google.com/u/0"]}, "mu": {"startApps": ["mail.google.com"]}}}', /workspaceSettings: "mu": startApps lists "mail.google.com", which is already on "in"/],
        ['{"workspaceSettings": {"in": {"pinnedApps": "gmail"}}}', /workspaceSettings: "in": pinnedApps must be a list/],
        ['{"workspaceSettings": {"in": {"pinnedApps": [""]}}}', /workspaceSettings: "in": pinnedApps must list text/],
        ['{"workspaceSettings": {"in": {}, "IN": {}}}', /workspaceSettings names "IN" twice/],
        ['{"workspaceSettings": {"a@b": {}}}', /workspaceSettings: "a@b": a workspace's name can't have/],
        ['{"workspaceSettings": {" in": {}}}', /workspaceSettings: " in" has space around it/],
    ];
    for (const [text, want] of cases) {
        const { settings, errors } = loadWorkspaceSettings(text, null, good);
        assert.equal(errors.length, 1, text);
        assert.match(errors[0], want, text);
        assert.equal(settings, good);
    }
});

test("a window is pinned on the workspace it's on when its app is pinned there", () => {
    const settings = {
        standing: ["in", "re"],
        workspaceSettings: { In: { pinnedApps: ["google-calendar", "https://mail.google.com", "Thunderbird"] } },
    };
    const resolved = { "google-calendar": ["google-calendar", "chrome-calendar.google.com__-Default"] };
    assert.equal(pinnedOn("chrome-calendar.google.com__-Profile_1", "in", settings, resolved), "in", "a launcher's --app window, in any profile");
    assert.equal(pinnedOn("chrome-mail.google.com__-Default", "in@DP-2", settings), "in", "a web address's, on another monitor's part");
    assert.equal(pinnedOn("org.mozilla.Thunderbird", "in", settings), "in", "a bare name matches a qualified class");
    assert.equal(pinnedOn("chrome-mail.google.com__-Default", "re", settings), null, "pinned on in, not on re");
    assert.equal(pinnedOn("kitty", "in", settings), null, "an app that isn't pinned");
    assert.equal(pinnedOn("chrome-mail.google.com__-Default", "special:minimized:in", settings), "in", "minimized from it");
    assert.equal(pinnedOn("chrome-mail.google.com__-Default", "special:minimized:in@DP-2", settings), "in", "minimized from another monitor's part");
    assert.equal(pinnedOn("chrome-mail.google.com__-Default", "special:scratch", settings), null, "another special workspace");
    assert.equal(pinnedOn("chrome-calendar.google.com__-Default", "in", settings), null, "not before the launcher is looked up");
});

test("what pinned apps and in apps match, in order, once each", () => {
    const resolved = { gcal: ["gcal", "chrome-calendar.google.com__-Default", "org.example.Cal.desktop"] };
    assert.deepEqual(appMatchers(["gcal", "https://Mail.google.com/u/0", "google.com", "org.example.Cal", "gcal"], resolved), [
        { class: "gcal" }, { site: "calendar.google.com" }, { class: "org.example.cal" },
        { site: "mail.google.com" }, { class: "google.com" }, { site: "google.com" },
        // A dotted name is tried as a site too, as inApps' is.
        { site: "org.example.cal" },
    ]);
    assert.deepEqual(pinnedMatchers({ standing: ["in", "re"], workspaceSettings: { in: { askForName: true, pinnedApps: ["gcal", "https://mail.google.com"] }, re: { askForName: true } } }, resolved), [
        { workspace: "in", classes: ["gcal", "org.example.cal"], sites: ["calendar.google.com", "mail.google.com"] },
    ]);
});

test("tide-workspaces.lua lists the workspaces that ask for a name and each one's pinned apps", () => {
    const lua = workspacesLua({ standing: ["in", "re"], inApps: [], workspaceSettings: { in: { pinnedApps: ["gmail", "https://chat.google.com"] }, re: { askForName: true } } });
    assert.ok(lua.includes('    ask_for_name = {\n        "re",\n    },\n'), lua);
    assert.ok(lua.includes('    pinned = {\n        {\n            workspace = "in",\n            classes = {\n                "gmail",\n            },\n'
        + '            sites = {\n                "chat.google.com",\n            },\n        },\n    },\n'), lua);
    const none = workspacesLua(DEFAULT_SETTINGS);
    assert.ok(none.includes("    ask_for_name = {},\n"), none);
    assert.ok(none.includes("    pinned = {},\n"), none);
    assert.ok(workspacesLua({ standing: ["in"], workspaceSettings: {} }).includes("    ask_for_name = {},\n"));
});

test("a window on any workspace whose askForName is on asks, and none on one whose is off", () => {
    const client = (ws) => ({ address: "0x1", class: "kitty", title: "~", floating: false, workspace: { name: ws } });
    const settings = { standing: ["in", "re"], inApps: ["gmail"], workspaceSettings: { re: { askForName: true }, in: { askForName: false } } };
    assert.equal(promptWanted(client("re"), settings), true, "re asks");
    assert.equal(promptWanted(client("in"), settings), false, "home doesn't, once its askForName is off");
    assert.equal(promptWanted(client("docs"), settings), false);
    assert.equal(promptWanted(Object.assign(client("re"), { class: "gmail" }), settings), false, "a home app never asks");
});

test("an in app matches its class without case, and a bare name a qualified class", () => {
    const [bare, qualified] = inAppPatterns(["Thunderbird", "org.gnome.Calendar.desktop"]);
    const re = (p) => new RegExp(`^(?:${p.replace("(?i)", "")})$`, "i");
    assert.ok(re(bare).test("org.mozilla.Thunderbird"));
    assert.ok(re(bare).test("thunderbird"));
    assert.ok(!re(bare).test("thunderbird-beta"));
    assert.ok(re(qualified).test("org.gnome.Calendar"));
    assert.ok(!re(qualified).test("org-gnome-calendar"));
    assert.ok(bare.startsWith("(?i)"));
});

test("an in app that looks like a site takes that site's --app windows, subdomains included", () => {
    const patterns = inAppPatterns(["google.com"]);
    assert.equal(patterns.length, 2);
    const site = new RegExp(`^(?:${patterns[1].replace("(?i)", "")})$`, "i");
    assert.ok(site.test("chrome-mail.google.com__-Default"));
    assert.ok(site.test("chrome-google.com__mail_-Profile_1"));
    assert.ok(site.test("chromium-calendar.google.com__-Default"));
    assert.ok(!site.test("chrome-notgoogle.com__-Default"));
    assert.ok(!site.test("chrome-google.com.evil.example__-Default"));
    assert.ok(!site.test("firefox"));
});

test("tide-workspaces.lua names home and the classes sent there", () => {
    const lua = workspacesLua({ standing: ["in", "re"], inApps: ["spotify"], namePatterns: [] });
    assert.match(lua, /home = "in",/);
    assert.match(lua, /standing = \{\n {8}"in",\n {8}"re",\n {4}\},/);
    assert.ok(lua.includes('in_apps = {\n        "(?i)(.*\\\\.)?spotify(\\\\.desktop)?",\n    },'), lua);
    assert.match(workspacesLua(DEFAULT_SETTINGS), /in_apps = \{\},/);
    assert.equal(luaString('a"b\\c\n'), '"a\\"b\\\\c\\010"');
});

const compiled = (list) => checkPatterns(list).patterns;

test("the first title pattern that matches gives its first group as the name", () => {
    const patterns = compiled(["\\b([A-Z]+-[0-9]+)\\b", "^Review: (.*)$"]);
    assert.equal(shortName("ABC-123: Fix login - Tracker - Google Chrome", "Google Chrome", patterns), "ABC-123");
    assert.equal(shortName("Review: the login page", "Google Chrome", patterns), "the login page");
});

test("a pattern whose group matched empty is passed over", () => {
    const patterns = compiled(["^x(y*)", "(login)"]);
    assert.equal(shortName("x then login", "", patterns), "login");
});

test("with no match the name is the cleaned title's first word", () => {
    assert.equal(shortName("ABC-123: Fix login - Tracker - Google Chrome", "Google Chrome", []), "ABC-123");
    assert.equal(shortName("Inbox  (3) - Mozilla Firefox", "Mozilla Firefox", []), "Inbox");
    assert.equal(shortName("notes, draft | Docs", "", []), "notes");
    // A word left with no letter or digit is passed over.
    assert.equal(shortName("— | Docs", "", []), "Docs");
    assert.equal(firstWord("Café: menu"), "Café");
    assert.equal(firstWord("v1.2."), "v1.2");
    // Punctuation inside a word stays.
    assert.equal(firstWord("PR-12/login"), "PR-12/login");
    // Nothing to name it from gives an empty name, so the prompt starts empty.
    assert.equal(shortName("", "kitty", []), "");
    assert.equal(shortName("  -  ", "", []), "");
    assert.equal(shortName(undefined, "", []), "");
    // The name is still at most 32 characters.
    assert.equal(shortName("x".repeat(40) + " y", "", []), "x".repeat(32));
    assert.equal(cleanTitle("Docs — Google Chrome", "Google Chrome"), "Docs");
    // Only the app's own name goes, and only at the end.
    assert.equal(cleanTitle("Google Chrome - notes", "Google Chrome"), "Google Chrome - notes");
    assert.equal(cleanTitle("Fix the login page for everyone who uses it", ""), "Fix the login page for everyone");
    assert.equal(cleanTitle("x".repeat(40), ""), "x".repeat(32));
    assert.equal(cleanTitle("", "kitty"), "");
});

test("a pattern that can't be used is an error at load naming it", () => {
    const cases = [
        ["(unclosed", /namePatterns: "\(unclosed" doesn't compile/],
        ["[A-Z]+-[0-9]+", /namePatterns: "\[A-Z\]\+-\[0-9\]\+" has no capture group/],
        ["(?<=x)(y)", /uses a lookbehind/],
        ["(?<id>x)", /uses a named group/],
        ["(\\p{L}+)", /uses a Unicode property escape/],
        // Compiles only with the `|` the group count appends.
        ["(.*)|\\", /namePatterns: "\(\.\*\)\|\\\\" doesn't compile/],
    ];
    for (const [p, want] of cases) {
        assert.match(checkPatterns([p]).error, want, p);
        const { errors } = loadWorkspaceSettings(JSON.stringify({ namePatterns: [p] }), null);
        assert.match(errors[0], /^workspaces.json: namePatterns: /, p);
    }
    assert.equal(checkPatterns(["(?:a)(b)"]).patterns.length, 1);
});

test("home's apps are told apart by class, as conf's rules send them", () => {
    const apps = ["thunderbird", "chat.google.com"];
    assert.equal(isHomeApp("org.mozilla.Thunderbird", apps), true);
    assert.equal(isHomeApp("chrome-chat.google.com__-Default", apps), true);
    assert.equal(isHomeApp("kitty", apps), false);
    assert.equal(isHomeApp("", apps), false);
});

// Regression: a web address in inApps was taken for a window class, so
// its --app window went nowhere near home (SPEC.md §6.5).
test("a web address in inApps takes its site's --app windows home", () => {
    const apps = ["https://mail.google.com/mail/u/0/", "http://calendar.google.com"];
    assert.equal(isHomeApp("chrome-mail.google.com__mail_u_0_-Default", apps), true);
    assert.equal(isHomeApp("chrome-calendar.google.com__-Profile 1", apps), true);
    assert.equal(isHomeApp("chromium-calendar.google.com__-Default", apps), true);
    assert.equal(isHomeApp("chrome-chat.google.com__-Default", apps), false);
    assert.equal(isHomeApp("https://mail.google.com/mail/u/0/", apps), false, "not a class of its own");
    assert.deepEqual(inAppPatterns(["https://mail.google.com"]), ["(?i)(chrome|chromium)-([^_]*\\.)?mail\\.google\\.com_.*-[^-]+"]);
});

// Regression: a launcher script in inApps matched only a window of its
// own name, never the Chrome --app window it opens.
test("a launcher script in inApps takes the windows its grant finds home", () => {
    const apps = ["google-calendar", "gmail"];
    const resolved = { "google-calendar": ["google-calendar", "chrome-calendar.google.com__-Default"], gmail: ["org.example.Mail"] };
    assert.equal(isHomeApp("chrome-calendar.google.com__-Default", apps, resolved), true);
    assert.equal(isHomeApp("chrome-calendar.google.com__-Profile 2", apps, resolved), true, "in any profile");
    assert.equal(isHomeApp("org.example.Mail", apps, resolved), true, "a desktop entry's class");
    assert.equal(isHomeApp("google-calendar", apps, resolved), true, "its own name, as a key's launch names it");
    assert.equal(isHomeApp("chrome-calendar.google.com__-Default", apps), false, "not before it's looked up");
    assert.equal(isHomeApp("chrome-chat.google.com__-Default", apps, resolved), false);
    assert.equal(promptWanted({ class: "chrome-calendar.google.com__-Default", title: "Calendar", workspace: { name: "in" } }, { standing: ["in"], inApps: apps }, resolved), false);
    assert.match(workspacesLua({ standing: ["in"], inApps: apps }, resolved), /calendar\\\\.google\\\\.com_/);
});

test("an inApps entry is a web address, a program, a class or a site", () => {
    assert.deepEqual(homeAppEntry(" https://Mail.google.com/x "), { kind: "url", url: "https://Mail.google.com/x", host: "mail.google.com" });
    assert.deepEqual(homeAppEntry("google-calendar"), { kind: "program", app: "google-calendar", word: "google-calendar" });
    assert.deepEqual(homeAppEntry(" Thunderbird "), { kind: "program", app: "thunderbird", word: "Thunderbird" });
    assert.deepEqual(homeAppEntry("calendar.google.com"), { kind: "site", app: "calendar.google.com", host: "calendar.google.com" });
    assert.deepEqual(homeAppEntry("Steam Big Picture"), { kind: "class", app: "steam big picture" });
    assert.equal(homeAppEntry("https://").kind, "class", "no host, so no site");
    assert.equal(homeAppEntry("  "), null);
    assert.deepEqual(homeAppPrograms(["gmail", "https://x.example", "Gmail", "a.b"]), [{ app: "gmail", word: "gmail" }]);
    // Regression: the lookup was given the lowercased name, which on a
    // case-sensitive filesystem is another file, or none.
    assert.deepEqual(homeAppPrograms(["MyCalendar"]), [{ app: "mycalendar", word: "MyCalendar" }]);
});

test("home starts its web addresses and programs at login, and nothing for a class or site", () => {
    assert.deepEqual(homeAppLaunches(["gmail", "https://music.youtube.com", "calendar.google.com", "org.gnome.Calendar", "gmail"]), [
        { name: "gmail", argv: ["tide", "launch", "--background", "--unless-running", "--", "gmail"], program: "gmail" },
        { name: "https://music.youtube.com", argv: ["tide", "launch", "--background", "--", "tide", "web-app", "https://music.youtube.com"], program: null },
    ]);
    assert.deepEqual(homeAppLaunches([]), []);
});

// Regression: home's apps start at login without waiting for their
// classes, so a launcher's window can open before a rule covers it, and
// stay on the wrong workspace. It's noted, and sent home by the first
// apply whose rules cover it, whatever order the lookup and apply ran in.
test("a home app's window that opened before its rule is sent home once, by the apply that covers it", () => {
    const apps = ["google-calendar", "https://mail.google.com"];
    const before = { inApps: apps, resolved: {} };
    const looked = { inApps: apps, resolved: { "google-calendar": ["chrome-calendar.google.com__-Default"] } };
    const cal = "chrome-calendar.google.com__-Default";
    let list = NO_UNCOVERED;
    // Calendar opens on re while only the web address's rule is in; Gmail
    // opens under its rule, and a terminal under none.
    list = uncoveredOpened(list, "a1", cal, before);
    list = uncoveredOpened(list, "a2", "chrome-mail.google.com__-Default", before);
    list = uncoveredOpened(list, "a3", "kitty", before);
    assert.deepEqual(list, ["a3", "a1"], "a window under a rule isn't noted");
    let windows = [
        { address: "a1", app: cal, workspace: "re" },
        { address: "a2", app: "chrome-mail.google.com__-Default", workspace: "docs" },
        { address: "a3", app: "kitty", workspace: "re" },
    ];
    // Codex's gap: the lookup is in, but an apply of the old rules
    // finishes first. It covers nothing new, so nothing moves or is lost.
    let r = homeSweep(list, windows, "in", before);
    assert.deepEqual(r, { list: ["a3", "a1"], move: [] });
    // The apply with the new classes sends Calendar home, once.
    r = homeSweep(r.list, windows, "in", looked);
    assert.deepEqual(r, { list: ["a3"], move: ["a1"] });
    // Moved out of home later, it isn't pulled back by another apply, and
    // Gmail, which its rule placed and you moved, never is.
    windows = windows.map((w) => w.address === "a1" ? Object.assign({}, w, { workspace: "work" }) : w);
    assert.deepEqual(homeSweep(r.list, windows, "in", looked).move, []);
});

test("on tidewm, a home app's new window is sent home as it opens, as Hyprland's rule sends it", () => {
    const rules = { inApps: ["https://mail.google.com"], resolved: {} };
    const mail = "chrome-mail.google.com__-Default";
    let r = homeAppArrived(NO_UNCOVERED, { address: "7", app: mail, workspace: "re" }, "in", rules);
    assert.deepEqual(r, { list: [], move: true }, "Gmail opened on re goes home, and isn't noted");
    r = homeAppArrived(NO_UNCOVERED, { address: "8", app: mail, workspace: "in" }, "in", rules);
    assert.deepEqual(r, { list: [], move: false }, "already home, nothing to do");
    r = homeAppArrived(NO_UNCOVERED, { address: "9", app: mail, workspace: "" }, "in", rules);
    assert.equal(r.move, true, "a workspace the event doesn't name is sent home all the same");
    r = homeAppArrived(NO_UNCOVERED, { address: "10", app: "kitty", workspace: "re" }, "in", rules);
    assert.deepEqual(r, { list: ["10"], move: false }, "another app's window is noted, as on Hyprland, for a later rule");
});

test("a noted window that closed, is minimized, or is already home moves nowhere", () => {
    const rules = { inApps: ["https://mail.google.com"], resolved: {} };
    const mail = "chrome-mail.google.com__-Default";
    const none = { inApps: [], resolved: {} };
    let list = ["b1", "b2", "b3"].reduce((l, a) => uncoveredOpened(l, a, mail, none), NO_UNCOVERED);
    list = uncoveredClosed(list, "b3");
    const windows = [
        { address: "b1", app: mail, workspace: "special:minimized:re" },
        { address: "b2", app: mail, workspace: "in" },
        { address: "b3", app: mail, workspace: "re" },
    ];
    assert.deepEqual(homeSweep(list, windows, "in", rules), { list: [], move: [] });
    assert.deepEqual(homeSweep(["gone"], [], "in", rules), { list: [], move: [] });
});

test("the window judged is the one at its address, wherever focus is now", () => {
    const clients = [{ address: "0x55aa01", class: "kitty" }, { address: "0x55aa03", class: "firefox" }];
    assert.equal(clientAt(clients, "55aa03").class, "firefox");
    assert.equal(clientAt(clients, "55aa09"), null);
    assert.equal(clientAt(null, "55aa03"), null);
});

test("a window first focused on a workspace that asks asks for a name, unless it shouldn't", () => {
    const client = (extra) => Object.assign({ address: "0x1", class: "kitty", title: "~", floating: false, workspace: { id: -1338, name: "in" } }, extra);
    assert.equal(promptWanted(client({}), { standing: ["in", "re"], inApps: [] }), false, "home doesn't ask with no workspaceSettings");
    const settings = { standing: ["in", "re"], inApps: [], workspaceSettings: { in: { askForName: true } } };
    assert.equal(promptWanted(client({}), settings), true);
    assert.equal(promptWanted(client({ workspace: { id: -1339, name: "docs" } }), settings), false, "elsewhere");
    assert.equal(promptWanted(client({ workspace: { id: -1340, name: "in@DP-2" } }), settings), true, "home's part on another monitor");
    assert.equal(promptWanted(client({ floating: true }), settings), false, "a dialog");
    assert.equal(promptWanted(client({ class: "", title: "" }), settings), false, "a status popup");
    assert.equal(promptWanted(client({ class: "chrome-chat.google.com__-Default" }), Object.assign({}, settings, { inApps: ["chat.google.com"] })), false, "a home app");
    assert.equal(promptWanted(null, settings), false);
});

const names = ["in", "re", "oc", "me", "PR-12", "docs"];

test("the prompt offers the typed name first, then the matching workspaces", () => {
    const rows = promptRows({ names, typed: "do" });
    assert.deepEqual(rows.map((r) => [r.name, r.isNew]), [["do", true], ["docs", false]]);
    // An empty prompt lists every workspace, home included.
    assert.deepEqual(promptRows({ names, typed: "" }).map((r) => r.name), ["in", "re", "oc", "me", "PR-12", "docs"]);
});

test("until you type, the window's short name comes first and every workspace follows", () => {
    // A new name: it, then the workspaces in the bar's order.
    assert.deepEqual(promptRows({ names, typed: "ABC-123", suggested: true }).map((r) => [r.name, r.isNew]),
        [["ABC-123", true], ["in", false], ["re", false], ["oc", false], ["me", false], ["PR-12", false], ["docs", false]]);
    // A workspace's name: that workspace first, then the rest, once each.
    assert.deepEqual(promptRows({ names, typed: "docs", suggested: true }).map((r) => r.name),
        ["docs", "in", "re", "oc", "me", "PR-12"]);
    // Typed, it filters as before.
    assert.deepEqual(promptRows({ names, typed: "ABC-123" }).map((r) => r.name), ["ABC-123"]);
    // No suggestion: every workspace, as an empty prompt always lists.
    assert.deepEqual(promptRows({ names, typed: "", suggested: true }).map((r) => r.name), ["in", "re", "oc", "me", "PR-12", "docs"]);
});

test("a typed name that's a workspace's, in any case, offers that one first", () => {
    const rows = promptRows({ names, typed: "RE" });
    assert.equal(rows[0].name, "re");
    assert.equal(rows[0].isNew, false);
    assert.ok(!rows.some((r) => r.isNew));
    assert.deepEqual(promptChoice({ rows, selected: 0, typed: "RE" }), { name: "re" });
});

test("home is offered for any window or launch, and Enter on it goes home", () => {
    const rows = promptRows({ names, typed: "IN" });
    assert.deepEqual(rows[0], { name: "in", isNew: false, positions: [0, 1] });
    assert.ok(!rows.some((r) => r.isNew), "home isn't made anew");
    const home = promptChoice({ rows, selected: 0, typed: "IN" }).name;
    assert.equal(home, "in");
    // A new window on home stays there; a moved one goes there.
    assert.deepEqual(promptAnswer({ kind: "window", address: "0x5", id: 1 }, home), { move: "0x5", name: "in" });
    assert.deepEqual(promptAnswer({ kind: "move", address: "0x6", id: 2 }, home), { move: "0x6", name: "in" });
    // A launch opens there.
    assert.deepEqual(promptAnswer({ kind: "launch", answer: "/run/f", apps: ["kitty"], id: 3 }, home), { reply: "workspace in", answer: "/run/f" });
    assert.deepEqual(promptAnswer({ kind: "launch", argv: ["kitty"], cwd: "/", apps: ["kitty"], id: 4 }, home), { launch: ["kitty"], cwd: "/", name: "in" });
});

test("Enter takes the selected row, and says why when there's none", () => {
    const rows = promptRows({ names, typed: "docs" });
    assert.deepEqual(promptChoice({ rows, selected: 0, typed: "docs" }), { name: "docs" });
    assert.match(promptChoice({ rows: [], selected: -1, typed: "  " }).error, /needs a name/);
    assert.match(promptChoice({ rows: [], selected: -1, typed: "x".repeat(33) }).error, /at most 32/);
});

test("prompts wait their turn, and one coming doesn't answer the one shown", () => {
    let s = promptQueued(NO_PROMPTS, { kind: "window", address: "a" });
    s = promptQueued(s, { kind: "launch", argv: ["kitty"] });
    s = promptQueued(s, { kind: "window", address: "a" });
    assert.deepEqual(s.queue.map((r) => [r.kind, r.id]), [["window", 1], ["launch", 2]]);
    s = promptDone(s, 1);
    assert.deepEqual(s.queue.map((r) => r.kind), ["launch"]);
    s = promptQueued(s, { kind: "window", address: "b" });
    s = promptWindowGone(s, "b");
    assert.deepEqual(s.queue.map((r) => r.id), [2]);
    // Answering one already gone changes nothing.
    assert.deepEqual(promptDone(s, 9), s);
});

test("Super+Return asks with no window at all, and Enter goes there, moving nothing", () => {
    // No address: nothing about it depends on a focused window.
    const s = promptQueued(NO_PROMPTS, { kind: "go" });
    const go = s.queue[0];
    assert.equal(go.address, undefined);
    assert.equal(promptHeading(go.kind), "Go to the workspace named");
    // An existing name, and a new one, which Hyprland makes on going there.
    const rows = promptRows({ names, typed: "notes" });
    assert.deepEqual(rows[0], { name: "notes", isNew: true, positions: [] });
    assert.deepEqual(promptAnswer(go, promptChoice({ rows, selected: 0, typed: "notes" }).name), { go: "notes" });
    assert.deepEqual(promptAnswer(go, "docs"), { go: "docs" });
    // Home is a place to go too.
    assert.deepEqual(promptAnswer(go, promptRows({ names, typed: "in" })[0].name), { go: "in" });
    // Esc stays where you are.
    assert.deepEqual(promptCancel(go), {});
    // A second press while it's up is the same question.
    assert.deepEqual(promptQueued(s, { kind: "go" }), s);
    // A window closing doesn't take it away.
    assert.deepEqual(promptWindowGone(s, "0x1"), s);
});

test("Super+Shift+Return moves its window, and Esc leaves it be", () => {
    const move = { kind: "move", address: "0x5", id: 1 };
    assert.equal(promptHeading("move"), "Move this window to the workspace named");
    assert.deepEqual(promptAnswer(move, "docs"), { move: "0x5", name: "docs" });
    assert.deepEqual(promptCancel(move), {});
    // A move waiting doesn't stop a go, nor a go a move.
    let s = promptQueued(NO_PROMPTS, move);
    s = promptQueued(s, { kind: "go" });
    s = promptQueued(s, { kind: "move", address: "0x6" });
    assert.deepEqual(s.queue.map((r) => r.kind), ["move", "go", "move"]);
});

test("a new window's and a launch's Enter and Esc", () => {
    const win = { kind: "window", address: "0x7" };
    assert.equal(promptHeading("window"), "This window goes to the workspace named");
    assert.deepEqual(promptAnswer(win, "docs"), { move: "0x7", name: "docs" });
    assert.deepEqual(promptCancel(win), { close: "0x7" });
    const waiting = { kind: "launch", answer: "/run/fifo" };
    assert.equal(promptHeading("launch"), "Open on the workspace named");
    assert.deepEqual(promptAnswer(waiting, "docs"), { reply: "workspace docs", answer: "/run/fifo" });
    assert.deepEqual(promptCancel(waiting), { reply: "cancel", answer: "/run/fifo" });
    const ctrlEnter = { kind: "launch", argv: ["--", "kitty"], cwd: "/home/user" };
    assert.deepEqual(promptAnswer(ctrlEnter, "docs"), { launch: ["--", "kitty"], cwd: "/home/user", name: "docs" });
    assert.deepEqual(promptCancel(ctrlEnter), {});
});

test("a window's first focus asks about it once", () => {
    let s = windowOpened(NO_WINDOWS, "a");
    const first = windowFocused(s, "a");
    assert.equal(first.lookup, true);
    s = first.state;
    assert.equal(windowFocused(s, "a").lookup, false, "not on a second focus");
    assert.equal(windowFocused(NO_WINDOWS, "b").lookup, false, "nor for a window from before the shell");
    const answered = windowAnswered(s, "a");
    assert.equal(answered.live, true);
    assert.deepEqual(answered.state, NO_WINDOWS);
});

test("a lookup that answers after its window closed asks nothing", () => {
    // Hyprland's client list was taken while the window was open, and the
    // answer comes after closewindow.
    let s = windowFocused(windowOpened(NO_WINDOWS, "a"), "a").state;
    let prompts = NO_PROMPTS;
    s = windowClosed(s, "a");
    prompts = promptWindowGone(prompts, "a");
    const answered = windowAnswered(s, "a");
    assert.equal(answered.live, false, "the window is gone");
    const snapshot = [{ address: "0xa", class: "kitty", title: "~", floating: false, workspace: { name: "in" } }];
    const client = answered.live ? clientAt(snapshot, "a") : null;
    assert.equal(promptWanted(client, { standing: ["in"], inApps: [] }), false);
    assert.deepEqual(prompts.queue, [], "no prompt for a window that's gone");
});

test("a window closed before it was focused is forgotten", () => {
    const s = windowClosed(windowOpened(NO_WINDOWS, "a"), "a");
    assert.equal(windowFocused(s, "a").lookup, false);
});

test("muted is empty by default", () => {
    assert.deepEqual(loadWorkspaceSettings(null, null).settings.muted, []);
});

test("a bad muted entry is an error naming it, and the rest still apply", () => {
    const { settings, errors, warnings } = loadWorkspaceSettings(
        JSON.stringify({ standing: ["in", "re"], muted: ["slack", "", "site:", 7, "site:chat.google.com", "bad\u0007bell"] }), null);
    assert.deepEqual(errors, [], "the file isn't refused");
    assert.deepEqual(settings.standing, ["in", "re"]);
    assert.deepEqual(settings.muted, ["slack", "site:chat.google.com"]);
    assert.deepEqual(warnings, [
        'workspaces.json: muted: "" at 2 isn\'t an app or a site',
        'workspaces.json: muted: "site:" at 3 names no host',
        "workspaces.json: muted: 7 at 4 isn't an app or a site",
        'workspaces.json: muted: "bad\\u0007bell" at 6 isn\'t an app ID',
    ]);
    assert.deepEqual(checkMuted([" slack "]).entries, ["slack"], "space around an entry is trimmed");
});

test("muted that isn't a list is the file's error", () => {
    const { errors } = loadWorkspaceSettings('{"muted": "slack"}', null);
    assert.match(errors[0], /workspaces.json: muted must be a list/);
});

test("the local file's muted replaces the shared one's whole", () => {
    const { settings } = loadWorkspaceSettings('{"muted": ["slack"]}', '{"muted": ["site:chat.google.com"]}');
    assert.deepEqual(settings.muted, ["site:chat.google.com"]);
});

test("muting writes workspaces.local.json, keeping its other settings", () => {
    const r = withMuted('{"standing": ["in"]}', ["slack"]);
    assert.deepEqual(JSON.parse(r.text), { standing: ["in"], muted: ["slack"] });
    assert.deepEqual(JSON.parse(withMuted(null, ["slack"]).text), { muted: ["slack"] }, "a file made where there was none");
    assert.match(withMuted("{oops", ["slack"]).error, /workspaces.local.json/, "a broken hand edit isn't overwritten");
    assert.match(withMuted("[]", ["slack"]).error, /expected an object/);
});

test("one normalization for app IDs: trimmed, lowercase, no .desktop", () => {
    assert.equal(normalizeAppId(" Org.Telegram.desktop "), "org.telegram");
    assert.equal(normalizeAppId("Example App"), "example app");
    assert.equal(normalizeAppId(undefined), "");
});

test("a home app whose own ID ends in .desktop matches its class, in the shell and in Hyprland's rule", () => {
    assert.equal(isHomeApp("org.telegram.desktop", ["org.telegram.desktop"]), true);
    assert.equal(isHomeApp("org.telegram.desktop", ["org.telegram"]), true);
    assert.equal(isHomeApp("org.telegram", ["org.telegram.desktop"]), true);
    const [rule] = inAppPatterns(["org.telegram.desktop"]);
    const re = new RegExp(`^(?:${rule.replace("(?i)", "")})$`, "i");
    assert.ok(re.test("org.telegram.desktop"), "the raw class, which a rule can't normalize");
    assert.ok(re.test("org.telegram"));
});

test("a muted entry that's only .desktop is refused, since it would match nothing", () => {
    assert.match(checkMuteEntry(".desktop").error, /isn't an app ID/);
    assert.deepEqual(checkMuteEntry(" org.telegram.desktop "), { entry: "org.telegram.desktop" });
});

test("homeAppArrived and homeSweep treat spanned and case-variant home workspaces as home", () => {
    const rules = { inApps: ["slack"], resolved: {} };
    assert.equal(homeAppArrived(NO_UNCOVERED, { address: "0x1", app: "slack", workspace: "in@DP-2" }, "in", rules).move, false);
    assert.equal(homeAppArrived(NO_UNCOVERED, { address: "0x2", app: "slack", workspace: "In" }, "in", rules).move, false);
    const swept = homeSweep(["0x1", "0x2", "0x3"], [
        { address: "0x1", app: "slack", workspace: "in@DP-2" },
        { address: "0x2", app: "slack", workspace: "In" },
        { address: "0x3", app: "slack", workspace: "work@DP-2" },
    ], "in", rules);
    assert.deepEqual(swept.move, ["0x3"]);
});

test("a rename prompt validates new names, allows case-only renames, refuses collisions, and deduplicates", () => {
    const names = ["in", "re", "docs"];
    assert.deepEqual(promptRows({ names, typed: "docs", kind: "rename" }), []);
    assert.equal(promptHeading("rename", "docs"), "Rename docs to");
    assert.equal(promptHeading("rename"), "Rename this workspace to");
    assert.deepEqual(promptChoice({ rows: [], selected: 0, typed: " notes ", kind: "rename", from: "docs", names }), { name: "notes" });
    assert.deepEqual(promptChoice({ rows: [], selected: 0, typed: "Docs", kind: "rename", from: "docs", names }), { name: "Docs" });
    assert.deepEqual(promptChoice({ rows: [], selected: 0, typed: "docs", kind: "rename", from: "docs", names }), { name: "docs", unchanged: true });
    assert.match(promptChoice({ rows: [], selected: 0, typed: "RE", kind: "rename", from: "docs", names }).error, /re already exists/);
    assert.match(promptChoice({ rows: [], selected: 0, typed: "bad@ws", kind: "rename", from: "docs", names }).error, /can't have/);
    assert.deepEqual(promptAnswer({ kind: "rename", from: "docs" }, "notes"), { rename: { from: "docs", to: "notes" } });
    assert.deepEqual(promptCancel({ kind: "rename", from: "docs" }), {});
    const q = promptQueued(NO_PROMPTS, { kind: "rename", from: "docs" });
    assert.equal(promptQueued(q, { kind: "rename", from: "re" }).queue.length, 1);
});

test("startApps routes, launches, sweeps, and exempts apps for any workspace", () => {
    const settings = {
        standing: ["in", "mu"],
        inApps: ["gmail"],
        workspaceSettings: {
            in: { askForName: true },
            mu: { startApps: ["youtube-music", "https://soundcloud.com"] },
            docs: { startApps: ["obsidian"] },
        },
    };
    const resolved = { "youtube-music": ["chrome-music.youtube.com__-Default"] };
    const rules = { workspaceApps: workspaceStartApps(settings), resolved };
    assert.equal(appWorkspace("gmail", rules), "in");
    assert.equal(appWorkspace("chrome-music.youtube.com__-Default", rules), "mu");
    assert.equal(appWorkspace("obsidian", rules), "docs");
    assert.equal(appWorkspace("kitty", rules), null);

    // Non-home startApps never prompt even when opened on a workspace that asks.
    const client = { address: "0x1", class: "chrome-music.youtube.com__-Default", title: "YouTube Music", floating: false, workspace: { name: "in" } };
    assert.equal(promptWanted(client, settings, resolved), false);

    // Launches run in standing order followed by extra workspaceSettings entries.
    assert.deepEqual(workspaceAppLaunches(settings).map((l) => l.name), [
        "gmail",
        "youtube-music",
        "https://soundcloud.com",
        "obsidian",
    ]);

    // tide-workspaces.lua includes workspace_apps for every workspace and keeps in_apps for home.
    const lua = workspacesLua(settings, resolved);
    assert.ok(lua.includes('    workspace_apps = {\n'), lua);
    assert.ok(lua.includes('            workspace = "in",\n'), lua);
    assert.ok(lua.includes('            workspace = "mu",\n'), lua);
    assert.ok(lua.includes('            workspace = "docs",\n'), lua);
    assert.ok(lua.includes('    in_apps = {\n        "(?i)(.*\\\\.)?gmail(\\\\.desktop)?",\n    },\n'), lua);
    assert.deepEqual(workspaceAppRules(settings, resolved).map((r) => r.workspace), ["in", "mu", "docs"]);

    // workspaceAppArrived and workspaceAppSweep target each app's configured workspace.
    const arrived = workspaceAppArrived(NO_UNCOVERED, { address: "7", app: "chrome-music.youtube.com__-Default", workspace: "in" }, rules);
    assert.deepEqual(arrived, { list: [], moveTo: "mu" });
    const alreadyThere = workspaceAppArrived(NO_UNCOVERED, { address: "8", app: "chrome-music.youtube.com__-Default", workspace: "mu@DP-2" }, rules);
    assert.deepEqual(alreadyThere, { list: [], moveTo: null });

    const before = { workspaceApps: workspaceStartApps(settings), resolved: {} };
    const list = uncoveredOpened(NO_UNCOVERED, "a1", "chrome-music.youtube.com__-Default", before);
    assert.deepEqual(list, ["a1"]);
    const swept = workspaceAppSweep(list, [{ address: "a1", app: "chrome-music.youtube.com__-Default", workspace: "in" }], rules);
    assert.deepEqual(swept, { list: [], move: [{ address: "a1", workspace: "mu" }] });
});
