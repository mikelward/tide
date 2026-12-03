// Tests for workspacepage.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
    editedList, editedWorkspace, itemNote, movedItem, openAdHoc, renamedStanding, withAskForName, withItem, withoutItem,
    withoutPinned, withoutStartApp, withPinned, withStartApp, workspaceHeading, workspaceSections,
} from "./workspacepage.mjs";
import { loadWorkspaceSettings, workspaceSetting } from "./workspacenames.mjs";

const SHARED = '{"standing": ["in", "re", "oc", "me"], "inApps": ["mail.google.com"]}';

test("the first change to a list copies the shared one into the local file, keeping its other settings", () => {
    const r = editedList(SHARED, '{"muted": ["slack"]}', "standing", l => withItem(l, " docs "));
    assert.deepEqual(r.list, ["in", "re", "oc", "me", "docs"]);
    assert.deepEqual(JSON.parse(r.text), { muted: ["slack"], standing: ["in", "re", "oc", "me", "docs"] });
});

test("moving a workspace first makes it home", () => {
    const r = editedList(SHARED, null, "standing", l => movedItem(l, 2, "oc", -2));
    assert.deepEqual(r.list, ["oc", "in", "re", "me"]);
    assert.equal(itemNote("standing", 0), "home");
    assert.equal(itemNote("namePatterns", 0), "");
});

test("a list the files wouldn't take is refused, saying why", () => {
    assert.match(editedList(SHARED, null, "standing", l => withItem(l, "RE")).error, /RE is already in the list/);
    assert.match(editedList(SHARED, null, "standing", l => withItem(l, 'say "hi"')).error, /^standing: /);
    assert.match(editedList('{"standing": ["in"]}', null, "standing", l => withoutItem(l, 0, "in")).error, /standing must name at least one workspace/);
    assert.match(editedList(SHARED, null, "namePatterns", l => withItem(l, "[A-Z]+")).error, /has no capture group/);
    assert.match(editedList(SHARED, null, "namePatterns", l => withItem(l, "(")).error, /doesn't compile/);
    assert.match(editedList(SHARED, null, "standing", l => withItem(l, "  ")).error, /type something/);
});

test("a pattern with a capture group is added", () => {
    assert.deepEqual(editedList(SHARED, null, "namePatterns", l => withItem(l, "\\b([A-Z]+-[0-9]+)\\b")).list, ["\\b([A-Z]+-[0-9]+)\\b"]);
});

test("a change names its entry by place and text, so a hand edit since is refused", () => {
    assert.match(editedList(SHARED, null, "standing", l => withoutItem(l, 0, "re")).error, /entry 1 isn't re/);
    assert.match(editedList(SHARED, null, "standing", l => withoutItem(l, undefined, "x")).error, /x isn't listed/);
});

test("a file that doesn't load, or a list that isn't the page's, changes nothing", () => {
    assert.match(editedList(SHARED, "{", "standing", l => ({ list: l })).error, /^workspaces\.local\.json: /);
    assert.match(editedList(SHARED, null, "muted", l => ({ list: l })).error, /muted isn't one of the page's lists/);
    assert.match(editedList(SHARED, null, "inApps", l => ({ list: l })).error, /inApps isn't one of the page's lists/);
});

test("a workspace's switch, start apps and pinned apps go to the local file, the settings in effect copied first", () => {
    const r = editedWorkspace(SHARED, '{"muted": ["slack"]}', "re", w => withAskForName(w, true));
    assert.deepEqual(JSON.parse(r.text), {
        muted: ["slack"],
        workspaceSettings: { re: { askForName: true, pinnedApps: [] } },
    }, "home doesn't start asking, as it didn't with no workspaceSettings");
    const settings = loadWorkspaceSettings(SHARED, r.text).settings;
    assert.equal(workspaceSetting(settings, "re").askForName, true);
    const off = editedWorkspace(SHARED, r.text, "RE", w => withAskForName(w, false));
    assert.deepEqual(JSON.parse(off.text).workspaceSettings, { re: { askForName: false, pinnedApps: [] } }, "matched ignoring case, keeping its own");
    const on = editedWorkspace(SHARED, null, "in", w => withAskForName(w, true));
    assert.equal(workspaceSetting(loadWorkspaceSettings(SHARED, on.text).settings, "in").askForName, true, "home asks once its switch is on");
    const pinned = editedWorkspace(SHARED, off.text, "in", w => withPinned(w, " gmail "));
    assert.deepEqual(pinned.setting, { askForName: false, pinnedApps: ["gmail"] });
    assert.match(editedWorkspace(SHARED, pinned.text, "in", w => withPinned(w, "Gmail")).error, /Gmail is already in the list/);
    assert.deepEqual(editedWorkspace(SHARED, pinned.text, "in", w => withoutPinned(w, 0, "gmail")).setting.pinnedApps, []);
    assert.match(editedWorkspace(SHARED, pinned.text, "in", w => withoutPinned(w, 0, "x")).error, /entry 1 isn't x/);
    // Adding a startApp on home carries over legacy inApps; removing the last writes startApps: [] to override inApps.
    const startedHome = editedWorkspace(SHARED, off.text, "in", w => withStartApp(w, " calendar.google.com "));
    assert.deepEqual(startedHome.setting.startApps, ["mail.google.com", "calendar.google.com"]);
    const clearedHome1 = editedWorkspace(SHARED, startedHome.text, "in", w => withoutStartApp(w, 0, "mail.google.com"));
    const clearedHome2 = editedWorkspace(SHARED, clearedHome1.text, "in", w => withoutStartApp(w, 0, "calendar.google.com"));
    assert.deepEqual(clearedHome2.setting.startApps, []);
    assert.deepEqual(workspaceSetting(loadWorkspaceSettings(SHARED, clearedHome2.text).settings, "in").startApps, []);
    // Adding a startApp on any other workspace (e.g. mu) persists startApps there and refuses cross-workspace duplicates.
    const mu = editedWorkspace(SHARED, startedHome.text, "mu", w => withStartApp(w, "youtube-music"));
    assert.deepEqual(mu.setting.startApps, ["youtube-music"]);
    assert.match(editedWorkspace(SHARED, mu.text, "re", w => withStartApp(w, "Youtube-Music")).error, /Youtube-Music is already on mu/);
    assert.match(editedWorkspace(SHARED, mu.text, "re", w => withStartApp(w, "youtube-music.desktop")).error, /youtube-music\.desktop is already on mu/);
    assert.deepEqual(workspaceSections(loadWorkspaceSettings(SHARED, mu.text).settings), ["in", "re", "oc", "me", "mu"]);
    assert.match(editedWorkspace(SHARED, "{", "in", w => withAskForName(w, true)).error, /workspaces.local.json/);
    assert.match(editedWorkspace(SHARED, null, "a@b", w => withAskForName(w, true)).error, /workspaceSettings: "a@b"/);
    assert.equal(workspaceHeading("in", 0), "in · home");
    assert.equal(workspaceHeading("re", 1), "re");
});

test("renaming a standing workspace updates standing, carries over workspaceSettings, and refuses collisions", () => {
    const withSettings = JSON.stringify({
        standing: ["in", "re", "oc", "me"],
        workspaceSettings: { re: { askForName: true, pinnedApps: ["gmail"] }, in: { askForName: false, pinnedApps: [] } },
    });
    const r = renamedStanding(withSettings, '{"muted": ["slack"]}', 1, "re", " read ");
    assert.equal(r.oldName, "re");
    assert.equal(r.newName, "read");
    assert.deepEqual(r.list, ["in", "read", "oc", "me"]);
    const saved = JSON.parse(r.text);
    assert.deepEqual(saved.muted, ["slack"]);
    assert.deepEqual(saved.workspaceSettings, {
        read: { askForName: true, pinnedApps: ["gmail"] },
        in: { askForName: false, pinnedApps: [] },
    });
    // Case-only rename is allowed and moves its settings key.
    const cased = renamedStanding(withSettings, r.text, 1, "read", "Read");
    assert.deepEqual(cased.list, ["in", "Read", "oc", "me"]);
    assert.deepEqual(JSON.parse(cased.text).workspaceSettings.Read, { askForName: true, pinnedApps: ["gmail"] });
    assert.equal(JSON.parse(cased.text).workspaceSettings.read, undefined);
    // Renaming to __proto__ keeps its workspaceSettings entry in JSON instead of mutating Object.prototype.
    const proto = renamedStanding(withSettings, null, 1, "re", "__proto__");
    assert.equal(proto.error, undefined);
    assert.match(proto.text, /"__proto__":\s*\{/);
    // Unchanged name writes nothing.
    const same = renamedStanding(SHARED, null, 0, "in", " in ");
    assert.equal(same.unchanged, true);
    assert.equal(same.text, null);
    // Collisions (ignoring case), invalid names, and stale indices are refused.
    assert.match(renamedStanding(SHARED, null, 1, "re", "OC").error, /oc is already in the list/);
    assert.match(renamedStanding(SHARED, null, 1, "re", "bad@name").error, /can't have/);
    assert.match(renamedStanding(SHARED, null, 1, "re", "   ").error, /needs a name/);
    assert.match(renamedStanding(SHARED, null, 0, "re", "read").error, /entry 1 isn't re/);
});

test("openAdHoc returns non-standing live workspaces in order, ignoring case and deduplicating", () => {
    const ordered = [
        { name: "in" }, { name: "RE" }, { name: "fa" }, { name: "notes" }, { name: "FA" }, { name: "2" }, { name: "" }, null,
    ];
    assert.deepEqual(openAdHoc(ordered, ["in", "re", "oc"]), ["fa", "notes", "2"]);
    assert.deepEqual(openAdHoc(["in", "fa", "notes"], ["IN"]), ["fa", "notes"]);
    assert.deepEqual(openAdHoc([], ["in"]), []);
    assert.deepEqual(openAdHoc(null, null), []);
});
