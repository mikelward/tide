-- tide focus guard for Hyprland 0.56.2+ (SPEC.md §14).
--
-- Nothing steals the keyboard. A catch-all `no_initial_focus` rule opens
-- every window unfocused, and the guard then focuses the ones you asked for:
--
--   * a new window from the app you're in (a dialog, a second window);
--   * the first window of an app you just launched, or that app activating
--     a window it already had, while its one-shot launch grant holds.
--
-- Anything else stays where it opened, dimmed, and is announced on the event
-- socket as `custom>>tide-attention>>ADDRESS` for the shell to mark, except
-- a window with no class and no title (Chrome's own notification popup),
-- which opens unfocused and unmarked, as it asks.
-- Lua can't set Hyprland's urgent flag, so the guard also keeps these
-- windows itself. Until a shell has marked them (it calls `set_order`, as
-- tide's Quickshell bar does at startup; waybar never does), each
-- also shows a Hyprland notification (`notify`).
--
-- The shell lists every marked window on its switcher's Attention tab
-- (Super+A, SPEC.md §8.1, §14.3): the ones the guard kept waiting,
-- activations without a grant, and the windows notifications mark. It
-- tells the guard their order (`set_order`), so the two agree.
-- `tide_focus.next_attention()` goes to the latest of them, for the
-- next_attention key when the shell isn't running.
-- If the guard itself fails, windows still open unfocused: the failure mode
-- is "never steals", not "always steals".
--
-- Usage, from hyprland.lua:
--
--   local focus = dofile(os.getenv("HOME") .. "/.config/hypr/tide/focus.lua")
--   focus.setup({})
--
-- setup() also publishes the module as the global `tide_focus`, so
-- `tide launch` can record a grant with
-- `hyprctl eval 'tide_focus.grant("APP")'` (or a list of the classes the
-- app's window may have, `tide_focus.grant({ "APP", "OTHER" })`; options
-- after the pid and key, `{ workspace = "NAME" }` for a launch on the
-- workspace of that name), and a
-- notification click `tide_focus.grant_or_recent("APP")`.
--
-- Known gaps, from SPEC.md §14.3: Lua sees key presses but not pointer
-- buttons, so a click inside the window you're already in doesn't cancel a
-- grant; a grant names an app by window class, which the launcher reads
-- from its desktop entry, but a program name from a key binding or the
-- terminal isn't yet resolved through desktop entries; and a window that asked for fullscreen as it opened comes up
-- tiled, since Hyprland skips that request for a window it doesn't focus
-- and Lua can't see the request to re-apply it (TODO.md).

local M = {}

M.defaults = {
    -- How long a launch grant holds, in seconds.
    grant_seconds = 10,
    -- Show a Hyprland notification for each window left waiting, until a
    -- shell that marks them has called set_order.
    notify = true,
    -- Window classes of polkit agents. Their password prompt takes focus
    -- when you pressed a key in the last prompt_seconds, since that's you
    -- running `pkexec` or pressing a button that asks (SPEC.md §14.1);
    -- otherwise it waits like any other window. The shell's own agent
    -- (TIDE_POLKIT=1) draws no window, and asks prompt_may_focus instead.
    prompt_classes = {
        "hyprpolkitagent",
        "polkit-gnome-authentication-agent-1",
        "org.kde.polkit-kde-authentication-agent-1",
    },
    prompt_seconds = 2,
    -- Window classes of xdg-desktop-portal backends. Their dialogs (the file
    -- chooser) are for the app you're in (SPEC.md §14.1), but they run in the
    -- backend's process, and Lua can't see the dialog's parent window. So one
    -- takes focus whenever a window is focused.
    portal_classes = {
        "xdg-desktop-portal-gtk",
        "xdg-desktop-portal-kde",
        "xdg-desktop-portal-gnome",
    },
}

-- Hyprland's focus reason for a window focused as it opens
-- (eFocusReason in desktop/state/FocusState.hpp: a plain enum, not flags).
local REASON_NEW_WINDOW = 16

-- The same reasons in words, for the lines below that say why focus moved.
local REASON_NAMES = {
    [1] = "the pointer",
    [2] = "a key binding",
    [3] = "a dispatch",
    [5] = "a click",
    [11] = "a workspace change",
    [13] = "a window closing",
    [14] = "a window closing",
    [16] = "a new window",
}

local state = {
    opts = nil,
    -- { app = normalized id, at = seconds, pid = requester or nil, live },
    -- where live drops to false when the grant is used or canceled.
    grants = {},
    active = nil, -- { address, pid, app } of the focused window
    waiting = {}, -- addresses of windows left unfocused, oldest first
    shell_order = nil, -- every marked window, oldest first, from the shell
    since_order = {}, -- addresses left waiting since the shell's last order, oldest first
    cancel_gen = 0, -- incremented by cancel_grants so late timers dropped by expire() also cancel
}

-- The clock is a field so the tests can drive it.
M.clock = os.time
-- Where process parents are read from; a field so the tests can fake it.
M.proc = "/proc"

-- An app id as a grant or a window class might spell it, normalized:
-- lowercase and without a `.desktop` suffix.
local function normalize(id)
    if type(id) ~= "string" or id == "" then
        return nil
    end
    id = id:lower():gsub("%.desktop$", "")
    return id ~= "" and id or nil
end
M.normalize = normalize

-- Whether two normalized ids name the same app. Qualified ids must match in
-- full, so `org.example.chat` and `com.example.chat` stay apart; a bare name
-- matches the last part of a qualified one, so `nautilus` (a command's
-- basename) matches `org.gnome.nautilus`.
local function same_id(a, b)
    if a == nil or b == nil then
        return false
    end
    if a == b then
        return true
    end
    local a_bare, b_bare = not a:find(".", 1, true), not b:find(".", 1, true)
    if a_bare == b_bare then
        return false
    end
    local bare, qualified = a, b
    if b_bare then
        bare, qualified = b, a
    end
    return qualified:match("([^.]+)$") == bare
end
M.same_id = same_id

-- Field reads on Hyprland objects can fail for windows that are going away;
-- a failed read is treated as absent, as in layout.lua.
local function field(obj, key)
    local ok, v = pcall(function()
        return obj[key]
    end)
    return ok and v or nil
end

local function app_of(w)
    return normalize(field(w, "class")) or normalize(field(w, "initial_class"))
end

local function active_record(w)
    return { address = field(w, "address"), pid = field(w, "pid"), app = app_of(w) }
end

-- Why focus moved, or didn't (SPEC.md §5.4, Reporting a bug): one line
-- each in Hyprland's log, which is the journal's, starting `tide why:`,
-- for `tide report-bug`. A field so the tests can read it.
M.log = print

local function why(what, cause)
    M.log("tide why: " .. what .. ": " .. cause)
end

-- A window as those lines name it: its app and its address.
local function named(w)
    return (app_of(w) or "a window") .. " (" .. tostring(field(w, "address") or "?") .. ")"
end

local function expire()
    local now = M.clock()
    local keep = {}
    for _, g in ipairs(state.grants) do
        if now - g.at <= state.opts.grant_seconds then
            table.insert(keep, g)
        end
    end
    state.grants = keep
end

-- Whether grant g names w's app, under any of the classes it lists.
local function names(g, app)
    for _, id in ipairs(g.apps or {}) do
        if same_id(id, app) then
            return true
        end
    end
    return false
end

-- Uses up the grant for w's app, if one holds, and returns it.
-- A grant for "*" is used by whichever app shows a window first; one that
-- names w's app is used before it.
local function take_grant(w)
    expire()
    local app = app_of(w)
    for _, wildcard in ipairs({ false, true }) do
        for i, g in ipairs(state.grants) do
            if (g.app == "*") == wildcard and (wildcard or names(g, app)) then
                g.live = false
                table.remove(state.grants, i)
                return g
            end
        end
    end
    return nil
end

-- A process's parent, from /proc/PID/stat, or nil if it can't be read (the
-- process is gone, or /proc isn't there). The command name in the second
-- field may hold spaces and parentheses, so the parent pid is read after
-- the last ')'.
local function parent_of(pid)
    local f = io.open(M.proc .. "/" .. pid .. "/stat", "r")
    if not f then
        return nil -- a process that has exited has no parent to walk
    end
    local stat = f:read("l")
    f:close()
    local ppid = stat and stat:match("^.*%)%s+%S+%s+(%d+)")
    return ppid and tonumber(ppid)
end

-- Whether pid is ancestor or descends from it, walking at most 64 parents.
-- A command the shell ran with `exec` replaced the shell, so its window
-- carries the shell's own pid.
local function descends(pid, ancestor)
    if pid == ancestor then
        return true
    end
    for _ = 1, 64 do
        pid = parent_of(pid)
        if not pid or pid <= 1 then
            return false
        end
        if pid == ancestor then
            return true
        end
    end
    return false
end

-- The process-ancestry fallback (SPEC.md §14.3), for a command whose name
-- matches no window class, like a script that opens a window. Only a grant
-- that names the process that asked for it (the shell a terminal command
-- ran in) qualifies, and only for a window whose process descends from
-- that one; a launch grant names no process, so it can't be used this way.
local function take_grant_by_ancestry(w)
    expire()
    local pid = field(w, "pid")
    if not pid then
        return nil
    end
    for i, g in ipairs(state.grants) do
        if g.pid and descends(pid, g.pid) then
            g.live = false
            table.remove(state.grants, i)
            return g
        end
    end
    return nil
end

-- Anything you do after launching cancels every grant: a slow app mustn't
-- take focus from whatever you moved on to. `cause` says what that was.
local function cancel_grants(cause)
    state.cancel_gen = state.cancel_gen + 1
    local apps = {}
    for _, g in ipairs(state.grants) do
        if g.live then
            table.insert(apps, (g.apps and #g.apps > 0) and table.concat(g.apps, " ") or g.app or ("pid " .. tostring(g.pid)))
        end
        g.live = false
    end
    state.grants = {}
    if #apps > 0 then
        why("drop the launch grant for " .. table.concat(apps, ", "), cause)
    end
end

local function same_app_as_active(w)
    local active = state.active
    if not active then
        return false
    end
    local pid = field(w, "pid")
    if pid and active.pid and pid == active.pid then
        return true
    end
    local app = app_of(w)
    return same_id(app, active.app)
end

local focusing = false
local minimizing = false

local function focus_address(address)
    -- The flag must drop even if building or sending the dispatch throws, or
    -- every later focus change would look like the guard's own.
    focusing = true
    local ok, err = pcall(function()
        hl.dispatch(hl.dsp.focus({ window = "address:" .. address }))
    end)
    focusing = false
    if not ok then
        error(err, 0)
    end
end


-- Focuses a new window and takes it to another workspace, following it
-- there: a launch asked for on a named workspace (the name prompt, which
-- the launcher's Ctrl+Enter and a launch from home open). It happens as the window opens, not before the app
-- starts, so nothing you do in between is overridden: a key press or focus
-- change cancels the grant, and the window then opens where you are,
-- unfocused, like any other. Both dispatches are the guard's own focusing.
-- `workspace` is Hyprland's selector for where it goes, "name:NAME" for
-- the workspace named NAME, which Hyprland makes if none has that name
-- (`tide launch --workspace`, from the name prompt, SPEC.md §6.5).
local function focus_on_workspace(w, workspace)
    local address = field(w, "address")
    if not address then
        return
    end
    focusing = true
    local ok, err = pcall(function()
        hl.dispatch(hl.dsp.focus({ window = "address:" .. address }))
        hl.dispatch(hl.dsp.window.move({ workspace = workspace, follow = true }))
    end)
    focusing = false
    if not ok then
        error(err, 0)
    end
end

-- Hyprland selector for a regular workspace currently displaying `name`:
-- Hyprland 0.57 keeps a renamed workspace's original addressable_name while
-- `name:...` matches addressable_name alone, so look up an existing workspace
-- by display name first (preferring one with windows if duplicated).
local function workspace_selector(name)
    if type(hl.get_workspaces) == "function" then
        local ok, listed = pcall(hl.get_workspaces)
        if not ok then
            M.log("tide focus: couldn't list workspaces to resolve a workspace selector (" .. tostring(listed) .. "); falling back to its display name")
        elseif type(listed) == "table" then
            local found
            for _, ws in ipairs(listed) do
                if field(ws, "name") == name and field(ws, "special") ~= true then
                    local wins = field(ws, "windows")
                    if not found or (type(wins) == "number" and wins > 0 and (type(field(found, "windows")) ~= "number" or field(found, "windows") == 0)) then
                        found = ws
                    end
                end
            end
            if found then
                local addr = field(found, "addressable_name")
                if type(addr) == "string" and addr ~= "" and addr ~= name then
                    local id = field(found, "id")
                    if type(id) == "number" and id > 0 then
                        return tostring(id)
                    end
                    return "name:" .. addr
                end
            end
        end
    end
    return "name:" .. name
end

-- Takes w to tide's workspace named `name`, as focus_on_workspace does,
-- through conf's conf_workspaces.move when there is one: it puts the window
-- in that workspace's part on its own monitor and switches every monitor
-- there, focusing it (SPEC.md §6.5, Monitors). Without it, Hyprland's own
-- `name:` move.
local function focus_on_named(w, name, cause)
    local conf = rawget(_G, "conf_workspaces")
    local address = field(w, "address")
    why("focus " .. named(w) .. ", moving it to workspace " .. name, cause)
    if not (address and type(conf) == "table" and type(conf.move) == "function") then
        focus_on_workspace(w, workspace_selector(name))
        return
    end
    focusing = true
    -- The guard said why just now, so conf's move doesn't again.
    local ok, err = pcall(conf.move, address, name, true, false)
    focusing = false
    if not ok then
        error(err, 0)
    end
end

-- The workspace a minimized window came from (SPEC.md §6.7): the shell
-- minimizes a window to `special:minimized:NAME`, so NAME, or nil for a
-- window that isn't minimized.
local MINIMIZED = "special:minimized:"

local function minimized_from(w)
    local name = field(field(w, "workspace"), "name")
    if type(name) ~= "string" or name:sub(1, #MINIMIZED) ~= MINIMIZED or #name == #MINIMIZED then
        return nil
    end
    return name:sub(#MINIMIZED + 1)
end

-- Focuses w. A minimized window is restored first, back to the workspace it
-- came from, as the tray and the switcher restore one: focusing it where
-- it is would show the minimize workspace and leave it minimized. So a
-- notification's click, its grant running out, and an app's activation
-- with a grant all bring it back.
local function focus(w, cause)
    local address = field(w, "address")
    if not address then
        return -- a window that is going away has no address, and needs no focus
    end
    local from = minimized_from(w)
    if from then
        why("focus " .. named(w) .. ", restoring it to workspace " .. from, cause)
        focus_on_workspace(w, workspace_selector(from))
        return
    end
    why("focus " .. named(w), cause)
    focus_address(address)
end

-- An address as a table key: Hyprland writes 0x and lowercase hex, and the
-- shell may write it without the 0x.
local function key(address)
    local hex = tostring(address):lower():gsub("^0x", ""):gsub("^0+(.)", "%1")
    return hex
end

local function forget(address)
    for _, list in ipairs({ state.waiting, state.since_order }) do
        for i = #list, 1, -1 do
            if key(list[i]) == key(address) then
                table.remove(list, i)
            end
        end
    end
end

local function wait(w)
    local address = field(w, "address")
    if not address then
        return nil -- a window that is going away has nothing to mark
    end
    forget(address)
    table.insert(state.waiting, address)
    table.insert(state.since_order, address)
    return address
end

local function announce(w)
    local address = wait(w)
    if not address then
        return
    end
    hl.dispatch(hl.dsp.event("tide-attention>>" .. address))
    -- A shell that marks waiting windows has said so by giving its order;
    -- one that stops after that leaves the guard quiet until a reload.
    if state.opts.notify and not state.shell_order then
        hl.notification.create({
            text = (field(w, "class") or "A window") .. " is waiting: Super+A to go there",
            duration = 5000,
            icon = "info",
        })
    end
end


local function unlist(address)
    local order = state.shell_order
    if order then
        for i = #order, 1, -1 do
            if key(order[i]) == key(address) then
                table.remove(order, i)
            end
        end
    end
end


local function class_in(w, classes)
    local app = app_of(w)
    for _, class in ipairs(classes) do
        if same_id(normalize(class), app) then
            return true
        end
    end
    return false
end

-- Whether a polkit prompt opening now follows a key press (§14.1). Lua
-- sees key presses but not clicks; with requester_pid given, it also checks
-- that the key went to the currently focused window and requester_pid
-- descends from that window's process. The shell's own agent asks it too,
-- through `tide prompt-focus`, before its prompt takes the keyboard.
function M.prompt_may_focus(requester_pid)
    if requester_pid ~= nil and (math.type(requester_pid) ~= "integer" or requester_pid <= 1) then
        error("tide_focus.prompt_may_focus: expected a process id, got " .. tostring(requester_pid), 2)
    end
    if state.last_key == nil or M.clock() - state.last_key > state.opts.prompt_seconds then
        return false
    end
    if requester_pid == nil then
        return true
    end
    if not state.active or not state.active.address or state.last_key_address ~= state.active.address then
        return false
    end
    local active_pid = state.active.pid
    if math.type(active_pid) ~= "integer" or active_pid <= 1 then
        return false
    end
    return descends(requester_pid, active_pid)
end

-- An agent's prompt window: one right after a key press takes focus;
-- otherwise it waits, marked, for the Attention tab.
local function prompt_you_asked_for(w)
    return M.prompt_may_focus() and class_in(w, state.opts.prompt_classes)
end

-- A portal's file chooser opens for the app you're using. Lua can't see a
-- dialog's parent, so any portal dialog counts as the active app's.
local function portal_dialog_for_active(w)
    return state.active ~= nil and class_in(w, state.opts.portal_classes)
end

-- A window with neither a class nor a title is a status popup, not one you
-- asked for: Chrome's own notification opens so, and asks to be shown
-- inactive (SPEC.md §6.4).
local function unnamed(w)
    return (field(w, "class") or "") == "" and (field(w, "title") or "") == ""
end

-- A new window: focus it if it's yours, else leave it and mark it.
function M.on_open(w)
    -- A status popup opens on screen, so it's left as it is: unfocused even
    -- from the app you're in, unmarked, and taking no grant.
    if unnamed(w) then
        return
    end
    -- Grants first, so one is used up even when the window is from the app
    -- you are in (a second terminal from a terminal, or a script's window).
    local g = take_grant(w) or take_grant_by_ancestry(w)
    if g and g.workspace then
        focus_on_named(w, g.workspace, "its launch asked for that workspace")
    elseif g then
        focus(w, g.pid and not names(g, app_of(w)) and "a command you ran just now opened it"
            or "you launched its app just now")
    elseif same_app_as_active(w) or portal_dialog_for_active(w) or prompt_you_asked_for(w) then
        local cause = same_app_as_active(w) and "a new window of the app you're in"
            or portal_dialog_for_active(w) and "a file dialog of the app you're in"
            or "a password prompt just after a key press"
        -- Focus moving to a window no grant asked for is moving on, even
        -- though the guard dispatches it: a dialog that follows a click
        -- Lua can't see is the click's only trace.
        cancel_grants(cause .. " took focus")
        focus(w, cause)
    else
        why("leave " .. named(w) .. " unfocused, marked for attention", "nothing asked for it")
        announce(w)
    end
end

-- Whether w hasn't mapped yet. `field` can't say, since it reads false as
-- absent; a failed read counts as mapped, as every window did before this.
local function unmapped(w)
    local ok, mapped = pcall(function()
        return w.mapped
    end)
    return ok and mapped == false
end

-- An existing window asked to be activated. Hyprland has already marked it
-- urgent (misc:focus_on_activate is off); a launch grant lets it through,
-- and otherwise it waits with the rest, on the Attention tab.
function M.on_urgent(w)
    -- Chrome activates a new window before mapping it, and Hyprland reports
    -- that as urgent. The window can't take focus yet, and using the grant
    -- here would leave its window.open with none, so the open decides.
    if unmapped(w) then
        return
    end
    -- A grant asked for on a new workspace focuses an existing window where
    -- it is: moving a window you already had would be a surprise.
    if take_grant(w) then
        focus(w, "it asked for focus while its launch grant held")
        return
    end
    why("leave " .. named(w) .. " unfocused, marked for attention", "it asked for focus with no launch grant")
    -- Announced like a window the guard kept, without the notification, so
    -- the bar keeps its mark after Hyprland's own urgent flag goes.
    local address = wait(w)
    if address then
        hl.dispatch(hl.dsp.event("tide-attention>>" .. address))
    end
end

function M.on_close(w)
    local address = field(w, "address")
    if not address then
        return
    end
    forget(address)
    unlist(address)
end

-- Every marked window, most recently marked first: in the shell's order
-- once it has given one, as its Attention tab lists them. A window left
-- waiting since the shell last spoke is newest, even one it listed, as
-- the shell makes a repeated mark newest. One its list left out before (a
-- muted app's) stays out.
local function targets()
    local seen, out = {}, {}
    local function add(address)
        if not seen[key(address)] then
            seen[key(address)] = true
            table.insert(out, address)
        end
    end
    local fresh = state.shell_order and state.since_order or state.waiting
    for i = #fresh, 1, -1 do
        add(fresh[i])
    end
    local order = state.shell_order or {}
    for i = #order, 1, -1 do
        add(order[i])
    end
    return out
end

-- The window at `address`, or nil if Hyprland has none there now.
local function window_at(address)
    local ok, windows = pcall(hl.get_windows)
    if not ok then
        error("tide focus: couldn't list windows to find " .. address .. ": " .. tostring(windows), 0)
    end
    for _, w in ipairs(type(windows) == "table" and windows or {}) do
        local a = field(w, "address")
        if a and key(a) == key(address) then
            return w
        end
    end
    return nil
end

-- The next_attention key without tide's shell (SPEC.md §14.3; with it,
-- the shell's `attention next` does this from its own list): goes to the
-- most recently marked window, on any workspace, restoring a minimized
-- one, and returns true. Going there clears its mark, so the next call
-- goes to the next one. With none marked it does nothing and returns
-- false: no fallback to the last window.
function M.next_attention()
    local list = targets()
    if #list == 0 then
        return false
    end
    local address = list[1]
    local cause = "the next window wanting attention"
    cancel_grants("you went to " .. cause) -- you chose another window
    forget(address)
    unlist(address)
    local w = window_at(address)
    if w then
        focus(w, cause)
    else
        -- Gone since it was marked, or Hyprland can't say: the focus
        -- dispatch finds it if it's there, and does nothing if not.
        why("focus " .. address, cause)
        focus_address(address)
    end
    return true
end

-- Whether w is on a workspace a monitor shows, and not minimized.
local function shown(w)
    local ws = field(w, "workspace")
    return field(ws, "visible") == true and not minimized_from(w)
end

-- Whether the point x, y is inside w, by where Hyprland is laying it out.
local function contains(w, x, y)
    local at, size = field(w, "at"), field(w, "size")
    local wx, wy, ww, wh = field(at, "x"), field(at, "y"), field(size, "x"), field(size, "y")
    if type(wx) ~= "number" or type(wy) ~= "number" or type(ww) ~= "number" or type(wh) ~= "number" then
        return false
    end
    return x >= wx and x < wx + ww and y >= wy and y < wy + wh
end

-- How recently w was focused, lower being later; never is last.
local function recency(w)
    local id = field(w, "focus_history_id")
    return (math.type(id) == "integer" and id >= 0) and id or math.huge
end

-- Whether w may take focus once `gone` is minimized from `monitor`: not
-- gone, not one the guard keeps waiting, which you haven't chosen, and not
-- one on another monitor, where the pointer is only when you moved focus
-- here without it. A nil monitor, when Hyprland doesn't say, is any.
local function may_follow(w, gone, monitor)
    local address = field(w, "address")
    if not address or key(address) == key(gone) or not shown(w) then
        return false
    end
    for _, waiting in ipairs(state.waiting) do
        if key(waiting) == key(address) then
            return false
        end
    end
    return monitor == nil or field(field(w, "monitor"), "id") == monitor
end

-- The window you were in before `gone` on its monitor, or nil. Read
-- before the move: moving it focuses Hyprland's own pick, which would then
-- head the focus history, and a window's fields are read live.
local function used_before(gone, windows, monitor)
    local best, best_id = nil, math.huge
    for _, w in ipairs(windows) do
        local id = recency(w)
        if id < best_id and may_follow(w, gone, monitor) then
            best, best_id = w, id
        end
    end
    return best and field(best, "address")
end

-- The window under the pointer once `gone` has left (SPEC.md §6.7), as
-- closing the window you're in finds one (§14.2): a floating one before
-- a tile, where the layout has put the windows that re-tiled. nil if
-- there's none, or it may not take focus. Topmost among floating windows
-- is taken to be the one used last.
local function under_pointer(gone, windows, cursor, monitor)
    local function floating(w)
        return field(w, "floating") == true
    end
    local under = nil
    for _, w in ipairs(windows) do
        local address = field(w, "address")
        if cursor and address and key(address) ~= key(gone) and shown(w) and contains(w, cursor.x, cursor.y)
                and (monitor == nil or field(field(w, "monitor"), "id") == monitor) then
            if not under
                    or floating(w) ~= floating(under) and floating(w)
                    or floating(w) == floating(under) and recency(w) < recency(under) then
                under = w
            end
        end
    end
    return under and may_follow(under, gone, monitor) and field(under, "address") or nil
end

-- Minimizes the window at `address` to the minimize workspace of the
-- workspace named `name` (SPEC.md §6.7), for the shell's Super+Z. If it
-- was the window you were in, focus goes where after_minimize says, not
-- where Hyprland's silent move puts it: the window at its old middle, or
-- else its workspace's first. The pointer stays where it is.
function M.minimize(address, name)
    if type(address) ~= "string" or not address:match("^0?x?%x+$") then
        error("tide_focus.minimize: expected a window address, got " .. tostring(address), 2)
    end
    if type(name) ~= "string" or name == "" then
        error("tide_focus.minimize: expected a workspace name, got " .. tostring(name), 2)
    end
    address = "0x" .. key(address)
    why("minimize " .. address .. " from workspace " .. name, "the minimize key or the shell asked")
    local active = hl.get_active_window()
    local was_active = active ~= nil and key(field(active, "address") or "") == key(address)
    local monitor = was_active and field(field(active, "monitor"), "id") or nil
    local before = nil
    if was_active then
        local listed, windows = pcall(hl.get_windows)
        if not listed or type(windows) ~= "table" then
            error("tide focus: couldn't list windows before minimizing " .. address .. ": " .. tostring(windows), 0)
        end
        before = used_before(address, windows, monitor)
    end
    focusing = true -- Hyprland focuses a window as it moves this one
    minimizing = true
    local ok, err = pcall(function()
        hl.dispatch(hl.dsp.window.move({ workspace = MINIMIZED .. name, follow = false, window = "address:" .. address }))
    end)
    minimizing = false
    focusing = false
    if not ok then
        error(err, 0)
    end
    if not was_active then
        return
    end
    local listed, windows = pcall(hl.get_windows)
    if not listed or type(windows) ~= "table" then
        error("tide focus: couldn't list windows to focus after minimizing " .. address .. ": " .. tostring(windows), 0)
    end
    local cursor_ok, cursor = pcall(hl.get_cursor_pos)
    if not cursor_ok then
        -- With no pointer position, the window you were in before still is.
        print("tide focus: couldn't read the pointer's position: " .. tostring(cursor))
        cursor = nil
    end
    -- A floating window can overhang another monitor: with the pointer
    -- there, it's on another monitor whatever window it's over.
    if monitor ~= nil and type(cursor) == "table" then
        local at_ok, at = pcall(hl.get_monitor_at_cursor)
        if not at_ok then
            print("tide focus: couldn't find the monitor under the pointer: " .. tostring(at))
        elseif field(at, "id") ~= nil and field(at, "id") ~= monitor then
            cursor = nil
        end
    end
    local under = under_pointer(address, windows, type(cursor) == "table" and cursor or nil, monitor)
    local target = under or before
    if target then
        why("focus " .. target, under and "it's under the pointer, after a minimize"
            or "it had focus before the window minimized")
        focus_address(target)
    end
end

-- Every marked window, oldest mark first, as the shell orders them: the
-- guard's announcements and the shell's notification marks (SPEC.md
-- §14.4), which only the shell sees together, replacing the last list.
function M.set_order(addresses)
    if type(addresses) ~= "table" then
        error("tide_focus.set_order: expected a list of addresses, got " .. tostring(addresses), 2)
    end
    local order = {}
    for _, address in ipairs(addresses) do
        if type(address) ~= "string" or key(address) == "" then
            error("tide_focus.set_order: expected window addresses, got " .. tostring(address), 2)
        end
        table.insert(order, "0x" .. key(address))
    end
    state.shell_order = order
    state.since_order = {}
end

-- Announces every waiting window again, oldest first, without the
-- notification: the shell calls it when it starts, since a shell that
-- restarted missed the first announcements.
function M.announce_waiting()
    for _, address in ipairs(state.waiting) do
        hl.dispatch(hl.dsp.event("tide-attention>>" .. address))
    end
end

-- The workspace showing on the focused monitor, or nil if Hyprland can't
-- say: its address from Hyprland 0.57, which every workspace has, a named
-- one's being its name; before 0.57, its ID. From 0.57 a named workspace
-- has no ID.
local function active_workspace_id()
    local ok, ws = pcall(hl.get_active_workspace)
    if not ok then
        return nil
    end
    return field(ws, "addressable_name") or field(ws, "id")
end

function M.on_active(w, reason)
    reason = reason or 0
    -- Focus on nothing (an empty workspace, the last window closed) means no
    -- app is "the one you're in" until something is focused again.
    local before = state.active
    local before_workspace = state.workspace
    state.active = w and active_record(w) or nil
    state.workspace = active_workspace_id()
    local address = state.active and state.active.address
    if address and not minimizing then
        -- However you got there, it isn't waiting now, and the shell clears
        -- its marks too, so it's off the shell's list until it says again.
        forget(address)
        unlist(address)
    end
    -- Focus coming back to the window you were already in (the launcher
    -- closing) isn't moving on, nor is it staying on nothing on the same
    -- workspace (the launcher closing on an empty one), and the guard's own
    -- focusing is flagged while it dispatches. Anything else is: the
    -- pointer, a key binding, a click, a workspace switch (to an empty one
    -- too, by a click or the wheel on the bar), and focus passing on after a
    -- window closes.
    local returned = (address ~= nil and before ~= nil and before.address == address)
        or (address == nil and before == nil and state.workspace ~= nil and state.workspace == before_workspace)
    if focusing or returned or reason == REASON_NEW_WINDOW then
        return
    end
    -- Not the guard's doing, so Hyprland's reason is the one there is.
    local cause = REASON_NAMES[reason] or ("Hyprland's focus reason " .. tostring(reason))
    why((w and named(w) or "no window") .. " has focus on workspace " .. tostring(state.workspace), cause)
    cancel_grants("focus moved, by " .. cause)
end

function M.on_key(_, _, key_state)
    -- 1 is a press; releases (including the one after the launch key) don't
    -- count as moving on.
    if key_state == 1 then
        cancel_grants("a key press")
        state.last_key = M.clock()
        state.last_key_address = state.active and state.active.address or nil
    end
end

-- Records a one-shot grant for app, from `tide launch`, a
-- notification click, or tide-grant before each shell command.
-- pid, if given, is the process that asked (tide-grant passes its
-- shell's), which lets a window from it or one of its descendants use the
-- grant. With a pid, app may be nil: a command whose app the shell can't
-- name still gets its windows focused, through ancestry alone.
--
-- app may also be a list of ids, for an app whose window class isn't known
-- for sure (the launcher's desktop ID and program name, SPEC.md §14.3): a
-- window of any of them uses the one grant. "*" stands alone, since a
-- wildcard beside names would make the names meaningless.
--
-- opts, if given, is { workspace = "NAME" } for a launch on a named
-- workspace: the window that uses the grant goes to the workspace named
-- NAME, made if it's new, and focus follows it (`tide launch --workspace`).
function M.grant(app, pid, key, opts)
    if pid ~= nil and (math.type(pid) ~= "integer" or pid <= 1) then
        error("tide_focus.grant: expected a process id, got " .. tostring(pid), 2)
    end
    if key ~= nil and (math.type(key) ~= "integer" or key <= 0) then
        error("tide_focus.grant: expected a positive integer key, got " .. tostring(key), 2)
    end
    local workspace = nil
    if opts ~= nil then
        if type(opts) ~= "table" then
            error("tide_focus.grant: expected an options table, got " .. tostring(opts), 2)
        end
        for k, v in pairs(opts) do
            if k == "workspace" then
                -- One line with something on it: a name Hyprland's selector
                -- can carry.
                if type(v) ~= "string" or not v:find("%S") or v:find("[\r\n]") then
                    error("tide_focus.grant: workspace takes a workspace's name, got " .. tostring(v), 2)
                end
            else
                error("tide_focus.grant: " .. tostring(k) .. " is not an option (workspace is)", 2)
            end
        end
        workspace = opts.workspace
    end
    local apps = {}
    if type(app) == "table" then
        local count = 0
        for _ in pairs(app) do
            count = count + 1
        end
        for i = 1, count do
            local id = normalize(app[i])
            if not id or (id == "*" and count > 1) then
                error("tide_focus.grant: expected a list of app ids, got " .. tostring(app[i]) .. " at " .. i, 2)
            end
            table.insert(apps, id)
        end
        if count == 0 then
            error("tide_focus.grant: expected at least one app id", 2)
        end
    else
        local id = normalize(app)
        if not id and not (app == nil and pid) then
            error("tide_focus.grant: expected an app id, got " .. tostring(app), 2)
        end
        apps[1] = id
    end
    expire()
    table.insert(state.grants, {
        app = apps[1],
        apps = apps,
        at = M.clock(),
        pid = pid,
        key = key,
        workspace = workspace,
        live = true,
    })
end

-- Adds ids to the grant just recorded for app, while it still holds: one
-- from `tide launch` (no pid), or from tide-grant for the shell pid. The
-- grant goes in under the program's name first, so a key press or focus
-- change from then on cancels it; the other classes the app's window may
-- have, read from desktop entries, come here after. A grant canceled, used
-- or expired in between stays gone: extend() never makes one. key is the
-- one the grant went in with, the granting process's pid, so a slow lookup
-- for a launch that was canceled can't widen a later grant for the same
-- program.
function M.extend(app, ids, pid, key)
    if pid ~= nil and (math.type(pid) ~= "integer" or pid <= 1) then
        error("tide_focus.extend: expected a process id, got " .. tostring(pid), 2)
    end
    if math.type(key) ~= "integer" or key <= 0 then
        error("tide_focus.extend: expected the grant's key, got " .. tostring(key), 2)
    end
    local id = normalize(app)
    if not id or id == "*" then
        error("tide_focus.extend: expected an app id, got " .. tostring(app), 2)
    end
    if type(ids) ~= "table" then
        error("tide_focus.extend: expected a list of app ids, got " .. tostring(ids), 2)
    end
    local add = {}
    for i, v in ipairs(ids) do
        local n = normalize(v)
        if not n or n == "*" then
            error("tide_focus.extend: expected an app id at " .. i .. ", got " .. tostring(v), 2)
        end
        table.insert(add, n)
    end
    expire()
    for i = #state.grants, 1, -1 do
        local g = state.grants[i]
        if g.live and g.pid == pid and g.app == id and g.key == key then
            for _, n in ipairs(add) do
                local seen = false
                for _, have in ipairs(g.apps) do
                    seen = seen or have == n
                end
                if not seen then
                    table.insert(g.apps, n)
                end
            end
            return
        end
    end
end

-- The window of app focused most recently, or one never focused if none
-- has been; nil when app has no window. focus_history_id is 0 for the
-- window focused last and -1 for one never focused.
-- The most recently focused window of any of `apps` (a list of normalized
-- ids): a Chrome site open as an `--app` window in two profiles is two
-- classes, and a click on its notification brings up whichever was used last.
local function most_recent(apps)
    local names = table.concat(apps, ", ")
    -- A failed query is an error, which Hyprland logs as the timer's: the
    -- click then brings up nothing, and the log says why.
    local ok, windows = pcall(hl.get_windows)
    if not ok then
        error("tide focus: couldn't list windows to bring up " .. names .. ": " .. tostring(windows), 0)
    end
    if type(windows) ~= "table" then
        error("tide focus: hl.get_windows returned " .. type(windows) .. ", not a list", 0)
    end
    local best, best_id = nil, nil
    for _, w in ipairs(windows) do
        local mine = false
        for _, app in ipairs(apps) do
            mine = mine or same_id(app, app_of(w))
        end
        if mine and field(w, "address") then
            local id = field(w, "focus_history_id")
            id = (math.type(id) == "integer" and id >= 0) and id or math.huge
            if not best or id < best_id then
                best, best_id = w, id
            end
        end
    end
    return best
end

-- A notification's grant ran out unused (SPEC.md §9): the app sent no
-- activation and opened no window, and you did nothing else meanwhile.
-- Its most recent window comes up instead, on whatever workspace it is.
-- That is the grant expiring, so a grant expire() has already dropped from
-- the list (the timer ran late) still falls back here; only one used or
-- canceled doesn't.
local function lapse(g)
    if not g.live or g.gen ~= state.cancel_gen then
        return -- used, or canceled by you moving on
    end
    g.live = false
    for i, other in ipairs(state.grants) do
        if other == g then
            table.remove(state.grants, i)
            break
        end
    end
    local w = most_recent(g.apps)
    if w then
        focus(w, "a clicked notification's app opened no window, so its last one comes up")
    end
end

-- One app id or a list of them, as a list of normalized ids; an error,
-- named for `fn`, when one isn't an id.
local function app_ids(app, fn)
    local list = type(app) == "table" and app or { app }
    local ids = {}
    for i = 1, #list do
        local id = normalize(list[i])
        if not id or id == "*" then
            error("tide_focus." .. fn .. ": expected an app id, got " .. tostring(list[i]), 3)
        end
        table.insert(ids, id)
    end
    if #ids == 0 then
        error("tide_focus." .. fn .. ": expected an app id", 3)
    end
    return ids
end

-- A click on a notification center entry whose notification is gone (SPEC.md
-- §9, from `tide focus`): the app's most recently focused window (of any of
-- the apps, for a list) comes up
-- at once, on whatever workspace it is. An app with no window gets nothing,
-- which the log says.
function M.focus_recent(app)
    local ids = app_ids(app, "focus_recent")
    local w = most_recent(ids)
    if w then
        cancel_grants("you clicked a notification") -- you chose this window
        focus(w, "a click on its notification")
    else
        print("tide focus: no window of " .. table.concat(ids, ", ") .. " to bring up")
    end
end

-- A clicked notification's grant (SPEC.md §9, from `tide grant`): a
-- grant like any other, which, if nothing uses or cancels it before it
-- runs out, focuses the app's most recently focused window. `app` can be a
-- list, any of whose windows the grant covers.
function M.grant_or_recent(app)
    local ids = app_ids(app, "grant_or_recent")
    expire()
    local g = { app = ids[1], apps = ids, at = M.clock(), live = true, gen = state.cancel_gen }
    table.insert(state.grants, g)
    hl.timer(function()
        lapse(g)
    end, { timeout = state.opts.grant_seconds * 1000, type = "oneshot" })
end

-- For the tests and `tide doctor`.
function M.grants()
    expire()
    local out = {}
    for _, g in ipairs(state.grants) do
        table.insert(out, (g.apps and #g.apps > 0) and table.concat(g.apps, " ") or g.app or ("pid " .. g.pid))
    end
    return out
end

function M.setup(opts)
    opts = opts or {}
    local merged = {}
    for k, v in pairs(M.defaults) do
        merged[k] = v
    end
    for k, v in pairs(opts) do
        if M.defaults[k] == nil then
            error("tide focus.setup: " .. tostring(k) .. " is not an option", 2)
        end
        -- NaN fails `v > 0`, and infinity would never expire.
        if type(v) ~= type(M.defaults[k]) or (type(v) == "number" and not (v > 0 and v < math.huge)) then
            local want = type(M.defaults[k]) == "number" and "a positive number" or "a " .. type(M.defaults[k])
            error("tide focus.setup: " .. tostring(k) .. " must be " .. want, 2)
        end
        if type(v) == "table" then
            -- n keys, each of 1..n present, means exactly 1..n; `#` alone
            -- can't say that, since a table with gaps has no defined length.
            local count = 0
            for _ in pairs(v) do
                count = count + 1
            end
            for i = 1, count do
                if v[i] == nil then
                    error("tide focus.setup: " .. tostring(k) .. " must be a list, with no keys or gaps", 2)
                end
            end
            for i = 1, count do
                local item = v[i]
                if type(item) ~= "string" or item == "" then
                    error("tide focus.setup: " .. tostring(k) .. " must list window classes", 2)
                end
            end
        end
        merged[k] = v
    end
    state.opts = merged
    state.last_key = nil
    state.last_key_address = nil
    state.grants = {}
    state.active = nil
    state.workspace = active_workspace_id()
    state.waiting = {}
    state.shell_order = nil
    state.since_order = {}
    local w = hl.get_active_window()
    if w then
        state.active = active_record(w)
    end

    hl.window_rule({ name = "tide-focus-guard", match = { class = ".*" }, no_initial_focus = true })
    hl.on("window.open", M.on_open)
    hl.on("window.urgent", M.on_urgent)
    hl.on("window.active", M.on_active)
    hl.on("window.close", M.on_close)
    hl.on("input.keyboard.key", M.on_key)
    _G.tide_focus = M
    return M
end

return M
