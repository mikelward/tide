// Hyprland dispatches from the bar, spelled for whichever config Hyprland
// runs. Under a Lua config (Hyprland.usingLua) a dispatch is a Lua call,
// hl.dsp.*, as the config's own bindings and conf's hyprctl uses write
// them; the old text form is ignored there. Under hyprlang it's the text
// form.

import { minimizedWorkspace } from "./minimized.mjs";

// Go to workspace `id`.
export function focusWorkspace(id, lua) {
    if (!Number.isInteger(id)) {
        throw new Error(`not a workspace ID: ${id}`);
    }
    return lua ? `hl.dsp.focus({ workspace = ${id} })` : `workspace ${id}`;
}

// A workspace's name, checked to be one a dispatch can carry: one line
// (workspacenames.mjs's checkName says what else a name must be).
function workspaceName(name) {
    if (typeof name !== "string" || name.trim() === "" || /[\n\r]/.test(name)) {
        throw new Error(`not a workspace name: ${JSON.stringify(name)}`);
    }
    return name;
}

// A Lua string literal holding `s`.
function luaString(s) {
    let out = '"';
    for (const ch of s) {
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

// Go to the workspace named `name`, which Hyprland makes if no workspace
// has that name (SPEC.md §6.5): how the bar reaches every workspace, a
// numbered one included, since a negative ID would read as a step.
//
// Under the Lua config it goes through conf's conf_workspaces.go, which
// shows the workspace on every monitor at once (§6.5, Monitors), as the
// workspace keys do. A Lua function is a dispatcher too
// (Internal::pushDispatcherFunction), so a config without go() gets
// Hyprland's own switch, on the focused monitor.
export function focusWorkspaceName(name, lua) {
    const n = workspaceName(name);
    if (!lua) {
        return `workspace name:${n}`;
    }
    return "function() if type(conf_workspaces) == \"table\" and type(conf_workspaces.go) == \"function\" then "
        + `conf_workspaces.go(${luaString(n)}) `
        + `else hl.dispatch(hl.dsp.focus({ workspace = ${luaString("name:" + n)} })) end end`;
}

// A Lua workspace value for `hl.dsp.*`: a positive/negative numeric ID as a
// Lua number, or a named workspace address/name as `"name:..."`.
function luaWorkspaceTarget(name, id) {
    if (Number.isInteger(id) || (typeof id === "string" && /^-?\d+$/.test(id))) {
        return String(Number(id));
    }
    if (typeof id === "string" && id.trim() !== "" && !/[\n\r]/.test(id)) {
        return luaString("name:" + id);
    }
    return luaString("name:" + name);
}

// Name workspace `id` `name`: the shell undoing a rename of home (§6.5).
// `id` is the workspace's key (workspaces.mjs's workspaceKey): an ID, as a
// number or a string, or from Hyprland 0.57 a named workspace's address,
// which `name:ADDRESS` selects, a rename keeping the address. Only the Lua
// config can take an address; Hyprland 0.57 reads no other.
export function renameWorkspace(id, name, lua) {
    const n = workspaceName(name);
    if (Number.isInteger(id) || (typeof id === "string" && /^-?\d+$/.test(id))) {
        const number = Number(id);
        return lua ? `hl.dsp.workspace.rename({ workspace = ${number}, name = ${luaString(n)} })` : `renameworkspace ${number} ${n}`;
    }
    if (!lua || typeof id !== "string" || id.trim() === "" || /[\n\r]/.test(id)) {
        throw new Error(`not a workspace ID: ${id}`);
    }
    return `hl.dsp.workspace.rename({ workspace = ${luaString("name:" + id)}, name = ${luaString(n)} })`;
}

// Rename every part of workspace `from` to `to` under the Lua config: goes
// through conf_workspaces.rename, which on Hyprland 0.57 migrates each part
// to a workspace whose addressable_name matches its new name (SPEC.md §6.5).
// On an older config without rename(), falls back to renaming each entry in
// `parts` (`[{id, to}]`) via hl.dsp.workspace.rename.
export function renameNamedWorkspace(from, to, parts, lua) {
    if (!lua) {
        throw new Error("renameNamedWorkspace is only Lua");
    }
    const f = workspaceName(from);
    const t = workspaceName(to);
    const fallbacks = (Array.isArray(parts) ? parts : [])
        .map((p) => `hl.dispatch(${renameWorkspace(p.id, p.to, true)})`);
    const otherwise = fallbacks.length > 0 ? ` else ${fallbacks.join("; ")}` : "";
    return 'function() if type(conf_workspaces) == "table" and type(conf_workspaces.rename) == "function" then '
        + `conf_workspaces.rename(${luaString(f)}, ${luaString(t)})${otherwise} end end`;
}

// Focus the window at `address` (hex, with or without 0x).
export function focusWindow(address, lua) {
    const hex = String(address ?? "").toLowerCase().replace(/^0x/, "");
    if (!/^[0-9a-f]+$/.test(hex)) {
        throw new Error(`not a window address: ${address}`);
    }
    return lua ? `hl.dsp.focus({ window = "address:0x${hex}" })` : `focuswindow address:0x${hex}`;
}

// Toggle maximize on the focused window (SPEC.md §6.3: Hyprland's
// fullscreen state 1), as conf's Super+X and Super+middle-click do.
export function toggleMaximize(lua) {
    return lua ? 'hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" })' : "fullscreen 1";
}

// A window address as a dispatch names it, checked to be hex.
function windowAddress(address) {
    const hex = String(address ?? "").toLowerCase().replace(/^0x/, "");
    if (!/^[0-9a-f]+$/.test(hex)) {
        throw new Error(`not a window address: ${address}`);
    }
    return `address:0x${hex}`;
}

// Move the window at `address` to the workspace named `name`, made if it's
// new, and follow it there: the name prompt's Enter (SPEC.md §6.5). When
// `id` is given (an existing workspace's key on Hyprland 0.57, whose
// addressable_name may differ from its display name after a rename), it
// selects that workspace directly.
export function moveWindowToWorkspace(address, name, lua, id) {
    const w = windowAddress(address);
    const n = workspaceName(name);
    return lua
        ? `hl.dsp.window.move({ workspace = ${luaWorkspaceTarget(n, id)}, follow = true, window = ${luaString(w)} })`
        : `movetoworkspace name:${n},${w}`;
}

// Move the window at `address` to tide's workspace named `name`, made if
// it's new, and follow it there, focused: the name prompt's Enter (SPEC.md
// §6.5). Under the Lua config it goes through conf's
// conf_workspaces.move, which puts it in the workspace's part on the
// window's own monitor and switches every monitor there (§6.5, Monitors);
// a config without move() gets moveWindowToWorkspace's plain move. A
// minimized window's restore names a part exactly, so it uses
// moveWindowToWorkspace.
export function moveWindowToNamed(address, name, lua) {
    const w = windowAddress(address);
    const n = workspaceName(name);
    if (!lua) {
        return moveWindowToWorkspace(address, name, lua);
    }
    return "function() if type(conf_workspaces) == \"table\" and type(conf_workspaces.move) == \"function\" then "
        + `conf_workspaces.move(${luaString(w.slice("address:".length))}, ${luaString(n)}, true) `
        + `else hl.dispatch(${moveWindowToWorkspace(address, name, lua)}) end end`;
}

// Move the window at `address` to the workspace named `name` without
// following it or focusing it: a home app's window that opened before the
// rule sending it home was in (SPEC.md §6.5). `id` as moveWindowToWorkspace.
export function sendWindowTo(address, name, lua, id) {
    const w = windowAddress(address);
    const n = workspaceName(name);
    return lua
        ? `hl.dsp.window.move({ workspace = ${luaWorkspaceTarget(n, id)}, follow = false, window = ${luaString(w)} })`
        : `movetoworkspacesilent name:${n},${w}`;
}

// Ask the window at `address` to close, as Super+Backspace does: the name
// prompt's Esc for a new window on home.
export function closeWindow(address, lua) {
    const w = windowAddress(address);
    return lua ? `hl.dsp.window.close({ window = ${luaString(w)} })` : `closewindow ${w}`;
}

// Minimize the window at `address` from the workspace named `name`: a
// silent move to that workspace's minimize workspace, which nothing shows
// (SPEC.md §6.7). Focus goes to the window under the pointer, or the one
// you were in before (tide_focus.minimize). Restoring it
// is moveWindowToWorkspace back to `name`.
export function minimizeWindow(address, name, lua) {
    const w = windowAddress(address);
    const n = workspaceName(name);
    const target = minimizedWorkspace(n);
    if (!lua) {
        return `movetoworkspacesilent ${target},${w}`;
    }
    // The focus guard moves it and then focuses the window under the
    // pointer (SPEC.md §6.7), where Hyprland's silent move would focus the
    // one at its old middle.
    const move = `hl.dsp.window.move({ workspace = ${luaString(target)}, follow = false, window = ${luaString(w)} })`;
    return "function() if type(tide_focus) == \"table\" and type(tide_focus.minimize) == \"function\" then "
        + `tide_focus.minimize(${luaString(w.slice("address:".length))}, ${luaString(n)}) `
        + `else hl.dispatch(${move}) end end`;
}

// Move an already-minimized window at `address` to workspace `name`'s
// minimize workspace without changing focus: used when a workspace is
// renamed (SPEC.md §6.5).
export function moveMinimizedWindow(address, name, lua) {
    const w = windowAddress(address);
    const target = minimizedWorkspace(workspaceName(name));
    return lua
        ? `hl.dsp.window.move({ workspace = ${luaString(target)}, follow = false, window = ${luaString(w)} })`
        : `movetoworkspacesilent ${target},${w}`;
}

// Float the window at `address`, leaving one floating already as it is: a
// window a new floating rule covers that opened before it (SPEC.md §6.4).
export function floatWindow(address, lua) {
    const w = windowAddress(address);
    return lua ? `hl.dsp.window.float({ action = "enable", window = ${luaString(w)} })` : `setfloating ${w}`;
}

// Send the window at `address` the shortcut `mods` + `key` (Hyprland's
// send_shortcut, 0.56.2's LuaBindingsDispatchers.cpp), whatever has the
// keyboard: the picker's paste (SPEC.md §8.4). `mods` is Hyprland's
// spelling, "CTRL" or "CTRL SHIFT"; `key` a key name, "V".
export function sendShortcut(mods, key, address, lua) {
    const w = windowAddress(address);
    if (!/^[A-Z]+( [A-Z]+)*$/.test(String(mods ?? ""))) {
        throw new Error(`not modifiers: ${mods}`);
    }
    if (!/^[A-Za-z0-9]+$/.test(String(key ?? ""))) {
        throw new Error(`not a key: ${key}`);
    }
    return lua
        ? `hl.dsp.send_shortcut({ mods = ${luaString(mods)}, key = ${luaString(key)}, window = ${luaString(w)} })`
        : `sendshortcut ${mods}, ${key}, ${w}`;
}

// Start or stop recording a shortcut's keys (SPEC.md §16): conf's
// tide-keys submap, where no binding but Esc takes a key, so the page sees
// the keys pressed; and back to Hyprland's own bindings.
export function recordingKeys(on, lua) {
    const submap = on ? "tide-keys" : "reset";
    return lua ? `hl.dsp.submap("${submap}")` : `submap ${submap}`;
}

// The same on tidewm (SPEC.md §5.3): conf's tide-keys mode, and back to
// the top level.
export function tidewmRecordingKeys(on) {
    return on ? "mode tide-keys" : "mode default";
}
