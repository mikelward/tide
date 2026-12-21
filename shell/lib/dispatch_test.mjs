// Tests for dispatch.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { focusWorkspace, focusWorkspaceName, renameWorkspace, renameNamedWorkspace, focusWindow, toggleMaximize, moveWindowToWorkspace, moveWindowToNamed, closeWindow, minimizeWindow, moveMinimizedWindow, sendWindowTo, floatWindow, sendShortcut, recordingKeys, tidewmRecordingKeys } from "./dispatch.mjs";

test("a Lua config gets hl.dsp calls", () => {
    assert.equal(focusWorkspace(3, true), "hl.dsp.focus({ workspace = 3 })");
    assert.equal(focusWindow("55d3a1b2c0", true), 'hl.dsp.focus({ window = "address:0x55d3a1b2c0" })');
});

test("hyprlang gets the text form", () => {
    assert.equal(focusWorkspace(3, false), "workspace 3");
    assert.equal(focusWindow("0x55D3A1B2C0", false), "focuswindow address:0x55d3a1b2c0");
});

test("nothing but a workspace number or a hex address goes into a dispatch", () => {
    assert.throws(() => focusWorkspace("3) os.exit(", true), /not a workspace ID/);
    assert.throws(() => focusWorkspace(null, true), /not a workspace ID/);
    assert.throws(() => focusWindow('abc" })', true), /not a window address/);
    assert.throws(() => focusWindow("", false), /not a window address/);
});

test("maximize toggles Hyprland's fullscreen state 1", () => {
    assert.equal(toggleMaximize(true), 'hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" })');
    assert.equal(toggleMaximize(false), "fullscreen 1");
});

test("a workspace is reached by name, quoted for Lua", () => {
    // Under Lua, through conf's go(), which switches every monitor, or
    // Hyprland's own switch without it.
    const viaConf = (lit, sel) => 'function() if type(conf_workspaces) == "table" and type(conf_workspaces.go) == "function" then '
        + `conf_workspaces.go(${lit}) else hl.dispatch(hl.dsp.focus({ workspace = ${sel} })) end end`;
    assert.equal(focusWorkspaceName("in", true), viaConf('"in"', '"name:in"'));
    assert.equal(focusWorkspaceName('PR-12 "x", y\\z', true), viaConf('"PR-12 \\"x\\", y\\\\z"', '"name:PR-12 \\"x\\", y\\\\z"'));
    assert.equal(focusWorkspaceName("PR-12 login", false), "workspace name:PR-12 login");
    assert.equal(focusWorkspaceName("2", true), viaConf('"2"', '"name:2"'));
});

test("home is renamed back by its ID", () => {
    assert.equal(renameWorkspace(-1338, "in", true), 'hl.dsp.workspace.rename({ workspace = -1338, name = "in" })');
    assert.equal(renameWorkspace(-1338, "in", false), "renameworkspace -1338 in");
    assert.equal(renameWorkspace("-1338", "in", true), 'hl.dsp.workspace.rename({ workspace = -1338, name = "in" })', "a key from Quickshell");
});

test("on Hyprland 0.57 home is renamed back by its address", () => {
    assert.equal(renameWorkspace("in", "in", true), 'hl.dsp.workspace.rename({ workspace = "name:in", name = "in" })');
    assert.equal(renameWorkspace('a "b"', "in", true), 'hl.dsp.workspace.rename({ workspace = "name:a \\"b\\"", name = "in" })');
});

test("a name that isn't one line, or isn't text, goes into no dispatch", () => {
    assert.throws(() => focusWorkspaceName("a\nb", true), /not a workspace name/);
    assert.throws(() => focusWorkspaceName("  ", false), /not a workspace name/);
    assert.throws(() => focusWorkspaceName(3, true), /not a workspace name/);
    assert.throws(() => renameWorkspace("x", "in", false), /not a workspace ID/, "only Lua takes an address");
    assert.throws(() => renameWorkspace("a\nb", "in", true), /not a workspace ID/);
    assert.throws(() => renameWorkspace(null, "in", true), /not a workspace ID/);
});

test("the name prompt moves its window by address, following it", () => {
    assert.equal(moveWindowToWorkspace("55AA01", "PR-12, login", true),
        'hl.dsp.window.move({ workspace = "name:PR-12, login", follow = true, window = "address:0x55aa01" })');
    assert.equal(moveWindowToWorkspace("0x55aa01", "docs", false), "movetoworkspace name:docs,address:0x55aa01");
    assert.throws(() => moveWindowToWorkspace("x) os.exit(", "docs", true), /not a window address/);
    assert.throws(() => moveWindowToWorkspace("55aa01", "a\nb", true), /not a workspace name/);
});

test("its Esc closes a window politely, by address", () => {
    assert.equal(closeWindow("55aa01", true), 'hl.dsp.window.close({ window = "address:0x55aa01" })');
    assert.equal(closeWindow("55aa01", false), "closewindow address:0x55aa01");
});

test("minimizing moves a window silently to its workspace's minimize workspace", () => {
    // Through the focus guard, which then focuses the window under the
    // pointer (SPEC.md §6.7), or Hyprland's own move without it.
    assert.equal(minimizeWindow("55AA01", "re", true),
        'function() if type(tide_focus) == "table" and type(tide_focus.minimize) == "function" then '
        + 'tide_focus.minimize("0x55aa01", "re") '
        + 'else hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized:re", follow = false, window = "address:0x55aa01" })) end end');
    assert.equal(minimizeWindow("0x55aa01", "PR-12, login", false), "movetoworkspacesilent special:minimized:PR-12, login,address:0x55aa01");
    assert.throws(() => minimizeWindow("x) os.exit(", "re", true), /not a window address/);
    assert.throws(() => minimizeWindow("55aa01", "a\nb", true), /not a workspace name/);
    assert.throws(() => minimizeWindow("55aa01", "", true), /not a workspace name/);
});

test("a home app's stray window goes home without following it", () => {
    assert.equal(sendWindowTo("55AA01", "in", true),
        'hl.dsp.window.move({ workspace = "name:in", follow = false, window = "address:0x55aa01" })');
    assert.equal(sendWindowTo("0x55aa01", "in", false), "movetoworkspacesilent name:in,address:0x55aa01");
    assert.throws(() => sendWindowTo("x) os.exit(", "in", true), /not a window address/);
});

test("floating a window a new rule covers enables floating, by its address, in either config", () => {
    assert.equal(floatWindow("55AA01", true), 'hl.dsp.window.float({ action = "enable", window = "address:0x55aa01" })');
    assert.equal(floatWindow("0x55aa01", false), "setfloating address:0x55aa01");
    assert.throws(() => floatWindow("not-hex", true), /not a window address/);
});

test("the name prompt's move goes through conf's move, which keeps the window's monitor", () => {
    assert.equal(moveWindowToNamed("55AA01", "docs", true),
        'function() if type(conf_workspaces) == "table" and type(conf_workspaces.move) == "function" then '
        + 'conf_workspaces.move("0x55aa01", "docs", true) '
        + 'else hl.dispatch(hl.dsp.window.move({ workspace = "name:docs", follow = true, window = "address:0x55aa01" })) end end');
    assert.equal(moveWindowToNamed("0x55aa01", "docs", false), "movetoworkspace name:docs,address:0x55aa01");
    assert.throws(() => moveWindowToNamed("x) os.exit(", "docs", true), /not a window address/);
    assert.throws(() => moveWindowToNamed("55aa01", "a\nb", true), /not a workspace name/);
});

test("the picker's paste sends the window it opened over a shortcut, in either config", () => {
    assert.equal(sendShortcut("CTRL", "V", "55AA01", true), 'hl.dsp.send_shortcut({ mods = "CTRL", key = "V", window = "address:0x55aa01" })');
    assert.equal(sendShortcut("CTRL SHIFT", "V", "0x55aa01", false), "sendshortcut CTRL SHIFT, V, address:0x55aa01");
    assert.throws(() => sendShortcut("CTRL", "V", "not-hex", true), /not a window address/);
    assert.throws(() => sendShortcut('CTRL" })', "V", "55aa01", true), /not modifiers/);
    assert.throws(() => sendShortcut("CTRL", "V, x", "55aa01", false), /not a key/);
});

test("recording a shortcut goes to conf's tide-keys submap and back", () => {
    assert.equal(recordingKeys(true, true), 'hl.dsp.submap("tide-keys")');
    assert.equal(recordingKeys(false, true), 'hl.dsp.submap("reset")');
    assert.equal(recordingKeys(true, false), "submap tide-keys");
    assert.equal(recordingKeys(false, false), "submap reset");
});

test("on tidewm, recording a shortcut goes to conf's tide-keys mode and back", () => {
    assert.equal(tidewmRecordingKeys(true), "mode tide-keys");
    assert.equal(tidewmRecordingKeys(false), "mode default");
});

test("moving a minimized window keeps its special:minimized: workspace selector without changing focus", () => {
    assert.equal(
        moveMinimizedWindow("55AA01", "read@DP-1", true),
        'hl.dsp.window.move({ workspace = "special:minimized:read@DP-1", follow = false, window = "address:0x55aa01" })',
    );
    assert.equal(
        moveMinimizedWindow("0x55aa01", "read@DP-1", false),
        "movetoworkspacesilent special:minimized:read@DP-1,address:0x55aa01",
    );
    assert.throws(() => moveMinimizedWindow("not-hex", "read", true), /not a window address/);
    assert.throws(() => moveMinimizedWindow("55aa01", "a\nb", true), /not a workspace name/);
});

test("renaming a workspace goes through conf_workspaces.rename on Lua, with fallback to hl.dsp.workspace.rename", () => {
    assert.equal(
        renameNamedWorkspace("i", "ci", [{ id: "i", to: "ci" }, { id: "i@DP-2", to: "ci@DP-2" }], true),
        'function() if type(conf_workspaces) == "table" and type(conf_workspaces.rename) == "function" then '
        + 'conf_workspaces.rename("i", "ci") '
        + 'else hl.dispatch(hl.dsp.workspace.rename({ workspace = "name:i", name = "ci" })); '
        + 'hl.dispatch(hl.dsp.workspace.rename({ workspace = "name:i@DP-2", name = "ci@DP-2" })) end end',
    );
    assert.equal(
        renameNamedWorkspace("i", "ci", [], true),
        'function() if type(conf_workspaces) == "table" and type(conf_workspaces.rename) == "function" then '
        + 'conf_workspaces.rename("i", "ci") end end',
    );
    assert.throws(() => renameNamedWorkspace("i", "a\nb", [], true), /not a workspace name/);
    assert.throws(() => renameNamedWorkspace("i", "ci", [], false), /only Lua/);
});

test("moveWindowToWorkspace and sendWindowTo accept a resolved workspace selector for renamed Hyprland 0.57 workspaces", () => {
    assert.equal(
        moveWindowToWorkspace("55AA01", "ci", true, "i"),
        'hl.dsp.window.move({ workspace = "name:i", follow = true, window = "address:0x55aa01" })',
    );
    assert.equal(
        moveWindowToWorkspace("55AA01", "ci", true, "2"),
        'hl.dsp.window.move({ workspace = 2, follow = true, window = "address:0x55aa01" })',
    );
    assert.equal(
        sendWindowTo("55AA01", "ci", true, "i"),
        'hl.dsp.window.move({ workspace = "name:i", follow = false, window = "address:0x55aa01" })',
    );
    assert.equal(
        sendWindowTo("55AA01", "ci", true, "2"),
        'hl.dsp.window.move({ workspace = 2, follow = false, window = "address:0x55aa01" })',
    );
});
