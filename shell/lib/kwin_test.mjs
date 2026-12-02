// Tests for kwin.mjs. The busctl output is what a headless KWin 6.7.5
// (kwin_wayland --virtual) gave with two foot windows open.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
    DESKTOPS_COMMAND, WINDOWS_COMMAND, ATTENTION_COMMAND, infoCommand, activateCommand, goCommand, createCommand, renameCommand, desktopNamed, moveScript, moveCommand, moveShown, jsonLines, parseDesktops, parseWindows,
    parseInfo, parseAttention, launcherWindows, launcherWorkspaces,
} from "./kwin.mjs";

const D1 = "12ff2cac-c6ec-42cb-870c-68a2adeded1d";
const D2 = "273bc6e9-9299-4472-b72c-32c21d557888";
const SHELL = "{23a4241e-349c-4fbc-8e69-4f6eee306b85}";
const FIREFOX = "{787c1260-89a6-49e7-9dab-7918b3938dbd}";

const DESKTOPS = `{"type":"a(uss)","data":[[1,"${D2}","re"],[0,"${D1}","in"]]}
{"type":"s","data":"${D1}"}
`;

const MATCH = `{"type":"a(sssida{sv})","data":[[["0_${SHELL}","shell","wayland",100,8.000000000000000444089e-01,{"subtext":{"type":"s","data":"Activate running window on in"}}],["0_${FIREFOX}","Some page — Firefox","wayland",100,8.000000000000000444089e-01,{"subtext":{"type":"s","data":"Activate running window on re"}}],["0_${SHELL}","shell","wayland",30,5.000000000000000000000e-01,{"subtext":{"type":"s","data":"Activate running window on in"}}],["8_${D2}","re","user-desktop",30,5.000000000000000000000e-01,{}]]]}
`;

function info(app, desktops, extra = "") {
    return `{"type":"a{sv}","data":[{"uuid":{"type":"s","data":"x"},"caption":{"type":"s","data":"x"},"desktopFile":{"type":"s","data":"${app}"},"desktops":{"type":"as","data":${JSON.stringify(desktops)}},"resourceClass":{"type":"s","data":"${app}-class"}${extra}}]}`;
}

test("the commands are KWin's own D-Bus, through busctl", () => {
    assert.deepEqual([...DESKTOPS_COMMAND], ["busctl", "--user", "--json=short", "get-property", "org.kde.KWin", "/VirtualDesktopManager",
        "org.kde.KWin.VirtualDesktopManager", "desktops", "current"]);
    assert.equal(WINDOWS_COMMAND[WINDOWS_COMMAND.length - 3], "Match");
    assert.deepEqual(infoCommand([SHELL]).slice(-2), ["sh", SHELL]);
    assert.deepEqual(activateCommand(`0_${SHELL}`).slice(-4), ["Run", "ss", `0_${SHELL}`, ""]);
    assert.deepEqual(goCommand(D2).slice(-3), ["current", "s", D2]);
});

test("a new desktop goes after the last, whatever its name starts with", () => {
    assert.deepEqual(createCommand(2, "-x"), ["busctl", "--user", "--", "call", "org.kde.KWin", "/VirtualDesktopManager",
        "org.kde.KWin.VirtualDesktopManager", "createDesktop", "us", "2", "-x"]);
    assert.deepEqual(renameCommand(D2, "-x"), ["busctl", "--user", "--", "call", "org.kde.KWin", "/VirtualDesktopManager",
        "org.kde.KWin.VirtualDesktopManager", "setDesktopName", "ss", D2, "-x"]);
});

// A KWin workspace with desktops in, re and the window `active`, enough
// for moveScript, which runs against it.
function kwinWith(active) {
    const printed = [];
    const ws = {
        desktops: [{ name: "in" }, { name: "re" }],
        currentDesktop: null,
        activeWindow: active,
        createDesktop(position, name) {
            this.desktops.splice(position, 0, { name });
        },
    };
    new Function("workspace", "print", moveScript("oc \"x\""))(ws, (m) => printed.push(m));
    return { ws, printed };
}

test("moving takes the window you're in to a new desktop, made after the last, and follows it", () => {
    const w = { normalWindow: true, specialWindow: false, desktops: [] };
    const { ws, printed } = kwinWith(w);
    assert.deepEqual(ws.desktops.map((d) => d.name), ["in", "re", "oc \"x\""]);
    assert.deepEqual(w.desktops, [ws.desktops[2]]);
    assert.equal(ws.currentDesktop, ws.desktops[2]);
    assert.equal(ws.activeWindow, w);
    assert.deepEqual(printed, []);
});

test("moving to a desktop there makes none", () => {
    const w = { normalWindow: true, specialWindow: false, desktops: [] };
    const ws = { desktops: [{ name: "in" }, { name: "re" }], activeWindow: w, createDesktop() { throw new Error("made one"); } };
    new Function("workspace", "print", moveScript("re"))(ws, () => {});
    assert.deepEqual(w.desktops, [ws.desktops[1]]);
    assert.equal(ws.currentDesktop, ws.desktops[1]);
});

test("with no app window focused, nothing moves, and the journal says so", () => {
    const { ws, printed } = kwinWith({ normalWindow: false, specialWindow: false, desktops: [] });
    assert.equal(ws.desktops.length, 2);
    assert.equal(ws.currentDesktop, null);
    assert.match(printed[0], /no window to move/);
    assert.match(kwinWith(null).printed[0], /no window to move/);
});

test("the move runs through KWin's scripting, with the script as an argument", () => {
    const cmd = moveCommand("re");
    assert.deepEqual(cmd.slice(0, 2), ["sh", "-c"]);
    assert.match(cmd[2], /loadScript ss "\$f" tide-move/);
    assert.match(cmd[2], /org\.kde\.kwin\.Script run/);
    assert.equal(cmd[4], moveScript("re"));
});

test("the log names a move by its desktop, not its script, which the launch tracker joins", async () => {
    const { track } = await import("./launch.mjs");
    const logged = [];
    const t = track(moveShown("re"), null, { warn: (m) => logged.push(m), log: (m) => logged.push(m) });
    t.on({ type: "stopped" });
    assert.deepEqual(logged, ["tide: couldn't start KWin's script moving the window to \"re\""]);
});

test("a desktop is found by its exact name", () => {
    const { desktops } = parseDesktops(DESKTOPS);
    assert.equal(desktopNamed(desktops, "re"), D2);
    assert.equal(desktopNamed(desktops, "Re"), null);
    assert.equal(desktopNamed(desktops, "oc"), null);
});

test("desktops come in KWin's order, with the current one", () => {
    assert.deepEqual(parseDesktops(DESKTOPS), { desktops: [{ id: D1, name: "in" }, { id: D2, name: "re" }], current: D1 });
});

test("each window is listed once, though the runner matches it twice, and desktops aren't windows", () => {
    assert.deepEqual(parseWindows(MATCH), [
        { match: `0_${SHELL}`, uuid: SHELL, title: "shell" },
        { match: `0_${FIREFOX}`, uuid: FIREFOX, title: "Some page — Firefox" },
    ]);
    assert.deepEqual(parseWindows(`{"type":"a(sssida{sv})","data":[[]]}`), []);
});

test("a window's app is its desktop file, else its class, and a gone one is left out", () => {
    const text = [info("kitty", [D1]), '{"type":"a{sv}","data":[{}]}', info("", [D2])].join("\n");
    const out = parseInfo(text, [SHELL, "{gone}", FIREFOX]);
    assert.deepEqual(out[SHELL], { app: "kitty", desktops: [D1], skip: false });
    assert.equal(out["{gone}"], undefined);
    assert.equal(out[FIREFOX].app, "-class");
});

test("output that isn't JSON is an error saying so", () => {
    assert.throws(() => jsonLines("Failed to connect to bus"), /isn't JSON: Failed to connect to bus/);
});

test("the Windows tab lists each window with its app and desktop", () => {
    const { desktops } = parseDesktops(DESKTOPS);
    const windows = parseWindows(MATCH);
    const infos = parseInfo([info("kitty", [D1]), info("firefox", [D2])].join("\n"), [SHELL, FIREFOX]);
    assert.deepEqual(launcherWindows(windows, infos, desktops), [
        { address: `0_${SHELL}`, title: "shell", app: "kitty", workspace: "in", urgent: false, focus: 0 },
        { address: `0_${FIREFOX}`, title: "Some page — Firefox", app: "firefox", workspace: "re", urgent: false, focus: 1 },
    ]);
});

test("a window on every desktop names none, and one kept from switchers isn't listed", () => {
    const windows = parseWindows(MATCH);
    const infos = parseInfo([info("kitty", []), info("firefox", [D2], ',"skipSwitcher":{"type":"b","data":true}')].join("\n"),
        [SHELL, FIREFOX]);
    assert.deepEqual(launcherWindows(windows, infos, []).map((w) => [w.title, w.workspace]), [["shell", ""]]);
});

test("the Workspaces tab lists every desktop, current first by state", () => {
    const { desktops, current } = parseDesktops(DESKTOPS);
    const windows = parseWindows(MATCH);
    const infos = parseInfo([info("kitty", [D1]), info("firefox", [D2])].join("\n"), [SHELL, FIREFOX]);
    const list = launcherWorkspaces(desktops.concat([{ id: "d3", name: "oc" }]), current, windows, infos);
    assert.deepEqual(list.map((w) => [w.name, w.state, w.count, w.app, w.desktop]), [
        ["in", "current", 1, "kitty", D1],
        ["re", "occupied", 1, "firefox", D2],
        ["oc", "empty", 0, "", "d3"],
    ]);
});

test("a window on every desktop counts on each", () => {
    const { desktops, current } = parseDesktops(DESKTOPS);
    const windows = parseWindows(MATCH);
    const infos = parseInfo([info("kitty", []), info("firefox", [D2])].join("\n"), [SHELL, FIREFOX]);
    assert.deepEqual(launcherWorkspaces(desktops, current, windows, infos).map((w) => w.count), [1, 2]);
});

// What plasmashell's evaluateScript gave, through busctl, for what tide on
// KDE wrote.
function saved(text) {
    return `{"type":"s","data":[${JSON.stringify(text)}]}`;
}

test("the windows wanting attention are what tide on KDE keeps in plasmashell", () => {
    assert.deepEqual(ATTENTION_COMMAND.slice(3, 9), ["call", "org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell", "evaluateScript", "s"]);
    assert.match(ATTENTION_COMMAND[ATTENTION_COMMAND.length - 1], /currentConfigGroup = \["tide"\].*readConfig\("attention"/);
    assert.deepEqual(parseAttention(saved(`${JSON.stringify([FIREFOX])}\n`)), [FIREFOX]);
    assert.deepEqual(parseAttention(saved("[]")), []);
    assert.deepEqual(parseAttention(saved("")), [], "no tide on KDE, none");
    assert.throws(() => parseAttention(saved("{oops")), /aren't a list: \{oops/);
    assert.throws(() => parseAttention(saved('{"a":1}')), /aren't a list/);
});

test("a window wanting attention is urgent, and so is its desktop", () => {
    const { desktops, current } = parseDesktops(DESKTOPS);
    const windows = parseWindows(MATCH);
    const infos = parseInfo([info("kitty", [D1]), info("firefox", [D2])].join("\n"), [SHELL, FIREFOX]);
    // One from a session before, which no window has now, is nothing
    const attention = [FIREFOX, "{gone}"];
    assert.deepEqual(launcherWindows(windows, infos, desktops, attention).map((w) => [w.title, w.urgent]),
        [["shell", false], ["Some page — Firefox", true]]);
    assert.deepEqual(launcherWorkspaces(desktops, current, windows, infos, attention).map((w) => [w.name, w.urgent]),
        [["in", false], ["re", true]]);
});

test("a window on every desktop wanting attention marks none of them", () => {
    const { desktops, current } = parseDesktops(DESKTOPS);
    const windows = parseWindows(MATCH);
    const infos = parseInfo([info("kitty", []), info("firefox", [D2])].join("\n"), [SHELL, FIREFOX]);
    assert.deepEqual(launcherWorkspaces(desktops, current, windows, infos, [SHELL]).map((w) => w.urgent), [false, false]);
});

test("a skipSwitcher window is not counted on workspaces", () => {
    const { desktops, current } = parseDesktops(DESKTOPS);
    const windows = parseWindows(MATCH);
    const infos = parseInfo([info("kitty", [D1]), info("plasmashell", [D2], ',"skipSwitcher":{"type":"b","data":true}')].join("\n"), [SHELL, FIREFOX]);
    const ws = launcherWorkspaces(desktops, current, windows, infos, [FIREFOX]);
    assert.deepEqual(ws.map((w) => [w.name, w.state, w.count, w.app, w.urgent]), [
        ["in", "current", 1, "kitty", false],
        ["re", "empty", 0, "", false],
    ]);
});

