-- tide's Hyprland config (SPEC.md §6, §14 and §16), for Hyprland 0.56.2+,
-- which reads only Lua. `make install` puts it in ~/.config/hypr/tide,
-- beside the layout and session.lua, which tide-hyprland runs Hyprland
-- with: it runs this with your ~/.config/hypr/hyprland.lua's options.
-- Tiling comes from the tide layout when it's installed and from
-- Hyprland's master layout otherwise.
--
-- Your own hyprland.lua returns your preferences:
--
--   return {
--       terminal = "kitty",
--       input = { kb_variant = "dvorak" },
--       apps = function(t)
--           t.bind("browser", t.key("G"), t.app("firefox", "firefox"), t.does("Browser"))
--       end,
--   }
--
-- or, as before session.lua, runs this file with them, which works too.
--
-- The options, all optional:
--   terminal        the terminal Super+T opens (xdg-terminal-exec)
--   terminal_app    its app ID, for its focus grant (any app's)
--   files           what Super+E opens (the file manager, on your home)
--   run             a command each helper script runs under, such as one
--                   that sets PATH (none)
--   input           Hyprland input options over tide's (a US layout)
--   mouse           each mouse's left_handed and scroll_factor, under
--                   tide's Mouse settings (Hyprland's)
--   apps            function(t): binds your own apps, with t.bind, t.fixed,
--                   t.key, t.app, t.exec, t.does and t.terminal, before
--                   tide's Keyboard shortcuts apply
--   autostart       commands a plain Hyprland login (not tide's) starts too
--   launcher        what Super+Space runs when tide's shell doesn't
--   screenshot      the screenshot command, which takes --window and
--                   --region (grim and slurp, to the clipboard)
-- A wrong one fails here, by name.
-- tide's launcher (SPEC.md §8) while its shell runs; the call fails
-- otherwise (no shell), and the `launcher` option runs instead, or a
-- notification says why.
local function launcher_command(launcher)
    return "qs -c tide ipc call launcher toggle || "
        .. (launcher or "notify-send -a tide 'No launcher' 'Super+Space opens the launcher in the tide shell, which is not running.'")
end

-- Under tide's session (session.lua), a hyprland.lua of yours that runs
-- this file with its options, as configs did before it, hands them over
-- instead: the session runs this file once, after yours, with them.
if type(tide_session) == "table" and tide_session.collect then
    tide_session.opts = (...)
    return
end

-- The rescue keys: a terminal on Super+T, the launcher on Super+Space and
-- the way out on Super+Shift+E (SPEC.md §16), bound before anything below
-- can fail, so a config that stops part-way (a wrong option, a settings
-- file this Hyprland can't take, a bug) still leaves keys to fix it with.
-- apply_keys() takes them back as it binds every key, these among them.
local rescue_keys = {}
do
    local given = ...
    local function given_string(name)
        return type(given) == "table" and type(given[name]) == "string" and given[name] or nil
    end
    local rescue_terminal = given_string("terminal") or "xdg-terminal-exec"
    local rescue_launcher = launcher_command(given_string("launcher"))
    for _, r in ipairs({
        { "SUPER + T", function() return hl.dsp.exec_cmd(rescue_terminal) end, "Terminal" },
        { "SUPER + Space", function() return hl.dsp.exec_cmd(rescue_launcher) end, "Launcher" },
        { "SUPER + SHIFT + E", function() return hl.dsp.exit() end, "Quit Hyprland" },
    }) do
        local ok, err = pcall(function() hl.bind(r[1], r[2](), { description = r[3] }) end)
        if ok then
            table.insert(rescue_keys, r[1])
        else
            print("tide: couldn't bind the rescue key " .. r[1] .. ": " .. tostring(err))
        end
    end
end

-- Hyprland's own log is a file under $XDG_RUNTIME_DIR, gone at logout; on
-- stdout it's also in the journal (uwsm's wayland-wm@ unit), which keeps
-- it. Set as the rescue keys are, before anything below can fail: a config
-- that stops part-way is the login whose log matters most.
do
    local ok, err = pcall(hl.config, { debug = { enable_stdout_logs = true, colored_stdout_logs = false } })
    if not ok then
        print("tide: couldn't send Hyprland's log to the journal: " .. tostring(err))
    end
end

local opts = ...
if opts == nil then
    opts = {}
end
do
    local OPTION_TYPES = {
        terminal = "string", terminal_app = "string", files = "string", run = "string",
        input = "table", mouse = "table", apps = "function", autostart = "table",
        launcher = "string", screenshot = "string",
    }
    if type(opts) ~= "table" then
        error("tide's hyprland.lua takes a table of options, not " .. type(opts), 0)
    end
    for k, v in pairs(opts) do
        if not OPTION_TYPES[k] then
            error("tide's hyprland.lua has no option " .. tostring(k), 0)
        elseif type(v) ~= OPTION_TYPES[k] then
            error("tide's hyprland.lua option " .. k .. " should be a " .. OPTION_TYPES[k] .. ", not " .. type(v), 0)
        end
    end
    for k, v in pairs(opts.mouse or {}) do
        local want = ({ left_handed = "boolean", scroll_factor = "number" })[k]
        if not want then
            error("tide's hyprland.lua option mouse has no " .. tostring(k), 0)
        elseif type(v) ~= want then
            error("tide's hyprland.lua option mouse." .. k .. " should be a " .. want .. ", not " .. type(v), 0)
        end
    end
end

local home = os.getenv("HOME")
-- Where tide's shell writes the settings files read below (tide-*.lua),
-- and where hyprland.local.lua is: Hyprland's own config directory.
local config_home = os.getenv("XDG_CONFIG_HOME")
if config_home == nil or config_home == "" then
    config_home = home .. "/.config"
end

local terminal = opts.terminal or "xdg-terminal-exec"
local terminal_app = opts.terminal_app or (opts.terminal == nil and "*" or terminal)
-- What each helper script runs under, with a space, or nothing.
local run = opts.run and (opts.run .. " ") or ""
-- tide's input scripts, installed beside this file.
local scripts = home .. "/.config/hypr/tide"
local mod = "SUPER"

-- The tide session (uwsm sets XDG_CURRENT_DESKTOP=tide:Hyprland).
-- Its units start the shell, wallpaper and idle daemon, and apps go through
-- `tide launch`; a plain Hyprland login keeps doing both itself.
local tide_session = (":" .. (os.getenv("XDG_CURRENT_DESKTOP") or "") .. ":"):find(":tide:", 1, true) ~= nil

-- Hyprland sends what it runs to /dev/null, so in the tide session what
-- it runs goes through systemd-cat (uwsm's session always has it): the
-- journal gets, under `name`, a line as it starts, its output, and how it
-- ended (tide SPEC.md §5.4). Outside it, the command runs as it is.
local LOGGED_RUNNER = 'echo "running: $1"; sh -c "$1"; s=$?; '
    .. 'if test "$s" -eq 0; then echo "done: $1"; else echo "exited $s: $1"; fi; exit "$s"'

local function sh_quote(s)
    return "'" .. (s:gsub("'", "'\\''")) .. "'"
end

local function logged(cmd, name)
    if not tide_session then
        return cmd
    end
    return "systemd-cat --identifier=" .. name .. " -- sh -c " .. sh_quote(LOGGED_RUNNER) .. " " .. name .. " " .. sh_quote(cmd)
end


-- The tide session locks with tide-lock (tide SPEC.md §10). `tide lock`
-- goes through logind: `loginctl lock-session` raises its Lock signal, and
-- hypridle's lock_cmd starts tide-lock.service. Without hypridle to answer,
-- it starts the lock itself. A tide from before `tide lock` fails it, so
-- logind still gets the lock. A plain Hyprland login keeps hyprlock.
local lock = tide_session and "tide lock || loginctl lock-session" or "hyprlock"

-- Hyprland shows its own overlay; used for problems found while loading.
local function notify_error(text)
    hl.notification.create({ text = text, duration = 15000, icon = "error" })
end

-- Runs a Hyprland query from a key binding. A query that fails, say while a
-- monitor is going away, is reported and returns nil, so it's never mistaken
-- for the normal "nothing there" answer without a word.
local function query(what, fn)
    local ok, result = pcall(fn)
    if not ok then
        notify_error(what .. ": " .. tostring(result))
        return nil
    end
    return result
end

-- Reads one of the optional files below (the layout, the lid state, the local
-- override) whole, up to max bytes. Returns its text, or nil when it doesn't
-- exist, which is normal for all of them. Any other failure is reported and
-- also returns nil, so an unreadable file is never mistaken for an absent one.
local function read_optional(path, what, max)
    local f, err, code = io.open(path, "r")
    if not f then
        if code ~= 2 then -- ENOENT
            notify_error(what .. ": couldn't open " .. path .. ": " .. tostring(err))
        end
        return nil
    end
    local text, read_err = f:read(max + 1)
    local closed, close_err = f:close()
    if text == nil and read_err then
        notify_error(what .. ": couldn't read " .. path .. ": " .. tostring(read_err))
        return nil
    end
    if not closed then
        notify_error(what .. ": couldn't close " .. path .. ": " .. tostring(close_err))
        return nil
    end
    text = text or "" -- an empty file reads as nil with no error
    if #text > max then
        notify_error(what .. ": " .. path .. " is larger than " .. max .. " bytes; ignoring it")
        return nil
    end
    return text
end

--------------------------------------------------------------------------------
-- MONITORS
--------------------------------------------------------------------------------
-- Every output at its preferred mode, placed left to right, so no monitor
-- names are needed. Pin a specific arrangement in hyprland.local.lua.
local default_monitor = { output = "", mode = "preferred", position = "auto", scale = "auto" }

local function copy_rule(r, output)
    local out = {}
    for k, v in pairs(r) do
        out[k] = v
    end
    out.output = output or r.output
    return out
end
hl.monitor(copy_rule(default_monitor))

-- tide's Displays settings (tide SPEC.md §16), which tide writes to
-- tide-outputs.lua beside this file as { ["desc:<description>"] = { scale
-- = 1.5, position = "auto-left" } }. Each is a rule for that monitor over
-- the one above, by its description, so it follows the monitor from port
-- to port. It's read as data, with nothing in scope, and an entry or a
-- setting that's wrong is reported and left out.
local TIDE_POSITIONS = { auto = true, ["auto-right"] = true, ["auto-left"] = true, ["auto-up"] = true, ["auto-down"] = true }

local function read_tide_outputs()
    local path = config_home .. "/hypr/tide-outputs.lua"
    local text = read_optional(path, "tide-outputs.lua", 64 * 1024)
    if not text then
        return {}
    end
    local chunk, err = load(text, "@" .. path, "t", {})
    if not chunk then
        notify_error("tide-outputs.lua (none of it applied): " .. tostring(err))
        return {}
    end
    local ok, value = pcall(chunk)
    if not ok then
        notify_error("tide-outputs.lua (none of it applied): " .. tostring(value))
        return {}
    end
    if type(value) ~= "table" then
        notify_error("tide-outputs.lua (none of it applied): expected a table, not " .. type(value))
        return {}
    end
    local outputs = {}
    for output, given in pairs(value) do
        if type(output) ~= "string" or not output:match("^desc:.") then
            notify_error("tide-outputs.lua: " .. tostring(output) .. " should be desc: and a monitor's description")
        elseif type(given) ~= "table" then
            notify_error("tide-outputs.lua: " .. output .. " should be a table, not " .. type(given))
        else
            table.insert(outputs, output)
        end
    end
    -- Sorted, so the rules go in the same order each time.
    table.sort(outputs)
    local entries = {}
    for _, output in ipairs(outputs) do
        local set = {}
        for k, v in pairs(value[output]) do
            if k == "scale" then
                if type(v) == "number" and v >= 0.25 and v <= 10 then
                    -- hl.monitor takes a scale as a string.
                    set.scale = tostring(v)
                else
                    notify_error("tide-outputs.lua: " .. output .. ".scale should be a number from 0.25 to 10")
                end
            elseif k == "position" then
                if TIDE_POSITIONS[v] then
                    set.position = v
                else
                    notify_error("tide-outputs.lua: " .. output .. ".position should be auto, auto-right, auto-left, auto-up or auto-down")
                end
            else
                notify_error("tide-outputs.lua: unknown setting " .. output .. "." .. tostring(k))
            end
        end
        table.insert(entries, { output = output, set = set })
    end
    return entries
end

-- Entry `e`'s rule, `name` its output if given, else its desc:. What the
-- entry leaves out is the catch-all's, as it is when the rule is added:
-- naming a monitor means the catch-all no longer applies to it.
local function tide_rule(e, name)
    local rule = copy_rule(default_monitor, name or e.output)
    for k, v in pairs(e.set) do
        rule[k] = v
    end
    return rule
end

local tide_monitors = read_tide_outputs()
for _, e in ipairs(tide_monitors) do
    hl.monitor(tide_rule(e))
end

-- The monitor rules hyprland.local.lua makes, in order, and whether one
-- is its own catch-all (see PER-MACHINE OVERRIDES).
local local_monitors = {}
local local_catchall = false

-- Whether rule `selector` names monitor `m`, as Hyprland 0.56's
-- CMonitor::matchesStaticSelector does: by its name, or desc: and the start
-- of its description.
local function names_monitor(selector, m)
    local desc = selector:match("^desc:%s*(.-)%s*$")
    if desc then
        return type(m.description) == "string" and m.description:sub(1, #desc) == desc
    end
    return selector == m.name
end

-- Whether the local file's rule `selector` names monitor `m`. Hyprland
-- also matches desc: against a monitor's full description, which
-- hl.get_monitors doesn't give (its description is the short one, as
-- hyprctl monitors shows), so where Hyprland can resolve the selector it's
-- asked.
local function local_names(selector, m)
    if names_monitor(selector, m) then
        return true
    end
    if selector == "" or type(hl.get_monitor) ~= "function" then
        return false
    end
    -- It gives an HL.Monitor userdata, or nil for one it can't resolve (a
    -- monitor not connected, or off), which is left to the match above, as
    -- is a selector it refuses.
    local ok, name = pcall(function()
        local found = hl.get_monitor(selector)
        return found ~= nil and found.name or nil
    end)
    return ok and name ~= nil and name == m.name
end

-- Hyprland 0.56.2 takes a desc: rule added at runtime but doesn't apply it
-- to a monitor already connected (hyprwm/Hyprland#15961), though a rule by
-- name it does. So when tide applies a change, each connected monitor that
-- tide sets, and the local file doesn't, gets its rule by name too. A name
-- can come to mean another monitor, so one given a rule here goes back to
-- the catch-all's settings once tide no longer sets the monitor it names,
-- as does one whose monitor tide stops setting (`reset`, its selectors).
local tide_named = {}

local function tide_name_rules(reset)
    local rules, named, seen = {}, {}, {}
    -- The monitors on: Hyprland 0.56.2's hl.get_monitors lists no others,
    -- whatever it's passed, so a closed lid's panel gets its rule when it
    -- comes back (monitor.added, below).
    for _, m in ipairs(hl.get_monitors()) do
        if type(m.name) == "string" and m.name ~= "" then
            seen[m.name] = true
            local mine = false
            for _, r in ipairs(local_monitors) do
                mine = mine or local_names(r.output, m)
            end
            local entry, was = nil, tide_named[m.name]
            for _, e in ipairs(tide_monitors) do
                if names_monitor(e.output, m) then
                    entry = e -- the last, as Hyprland takes it
                end
            end
            for _, selector in ipairs(reset or {}) do
                was = was or names_monitor(selector, m)
            end
            -- Where the local file has a rule, it wins, as it did when the
            -- config loaded.
            if entry and not mine then
                named[m.name] = true
                table.insert(rules, tide_rule(entry, m.name))
            elseif was and not mine then
                table.insert(rules, copy_rule(default_monitor, m.name))
            end
        end
    end
    -- A name not connected now keeps its mark, so whatever connects as it
    -- next is put right (monitor.added, below).
    for name in pairs(tide_named) do
        if not seen[name] then
            named[name] = true
        end
    end
    tide_named = named
    return rules
end

-- Hyprland uses the last rule added that names a monitor, and adding one
-- for an output that has a rule moves it last. So something that adds a
-- rule puts tide's back on top of it, then the local file's on top of
-- those, as the config loaded them, then turns a closed lid's panel
-- (`lid_panel`) off again. Rules that haven't changed change nothing
-- (Hyprland 0.56's CMonitorRuleManager::ensureMonitorStatus).
local function restack_monitors(reset, lid_panel)
    for _, e in ipairs(tide_monitors) do
        hl.monitor(tide_rule(e))
    end
    for _, r in ipairs(tide_name_rules(reset)) do
        hl.monitor(r)
    end
    for _, r in ipairs(local_monitors) do
        hl.monitor(copy_rule(r))
    end
    if lid_panel then
        hl.monitor({ output = lid_panel, disabled = true })
    end
end

--------------------------------------------------------------------------------
-- AUTOSTART
--------------------------------------------------------------------------------
-- In the tide session this starts nothing but the splash and `uwsm
-- finalize` (tide SPEC.md §5.4): tide.service runs the bar, notifications, wallpaper,
-- polkit agent and input setup, and hypridle.service the idle daemon, each
-- once and only in that session. The list below is for a plain Hyprland login.
-- The pointer starts in the middle of the focused monitor, where the eye
-- is, not at Hyprland's top left corner. `mode` is the monitor's size in
-- the layout's units, scaled and turned; a monitor that can't be read
-- leaves the pointer where it is, and says so.
local function center_pointer()
    local ok, err = pcall(function()
        local mon = hl.get_active_monitor()
        if mon == nil then
            error("no monitor yet")
        end
        local size = mon.mode
        hl.dispatch(hl.dsp.cursor.move({
            x = mon.x + math.floor(size.width / 2),
            y = mon.y + math.floor(size.height / 2),
        }))
    end)
    if not ok then
        print("tide: couldn't center the pointer: " .. tostring(err))
    end
end

hl.on("hyprland.start", function()
    center_pointer()
    if tide_session then
        -- The splash (shell/splash.qml) covers Hyprland's empty background
        -- until the shell is ready; it goes by itself.
        local splash = home .. "/.config/quickshell/tide/splash.qml"
        hl.exec_cmd(logged("test -f " .. sh_quote(splash) .. " && QS_DISABLE_FILE_WATCHER=1 exec qs -p "
            .. sh_quote(splash), "tide-splash"))
        hl.exec_cmd(logged("uwsm finalize", "tide-hyprland"))
        return
    end
    hl.exec_cmd("hypridle")
    -- Each device's settings; `run` can bring in HYPR_MOUSE_SCROLL_FACTOR.
    hl.exec_cmd(run .. scripts .. "/apply-input.sh")
    -- And again for a device plugged in later, such as through a KVM switch.
    hl.exec_cmd(run .. scripts .. "/watch-input.sh")
    for _, cmd in ipairs(opts.autostart or {}) do
        hl.exec_cmd(cmd)
    end
end)

-- A config reload, say after pulling conf, resets every device to the
-- defaults, which would leave mice right-handed with the slow wheel, so the
-- per-device settings go back on after each one, in either session.
hl.on("config.reloaded", function()
    hl.exec_cmd(logged(run .. scripts .. "/apply-input.sh", "tide-input"))
end)

--------------------------------------------------------------------------------
-- ENVIRONMENT
--------------------------------------------------------------------------------
-- For a plain `Hyprland` session. Under uwsm the same variables come from
-- config/uwsm/{env,env-hyprland}, so systemd user services see them too;
-- keep the two in sync. PATH is deliberately not set: binds that need the
-- user's PATH go through the `run` option.
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("NIXOS_OZONE_WL", "1")

--------------------------------------------------------------------------------
-- LAYOUT
--------------------------------------------------------------------------------
-- The tide layout (tile, three-column, two columns + stack, monocle, per
-- workspace) is installed by `make install` in the tide repo. Without
-- it this falls back to Hyprland's master layout, the same shape as tile.
local qs
do
    local path = home .. "/.config/hypr/tide/layout.lua"
    -- Missing is fine: the layout just isn't installed here.
    local text = read_optional(path, "tide layout", 1024 * 1024)
    if text then
        local ok, result = pcall(function()
            -- "@" names the chunk by its path, as dofile does, so the layout
            -- can still find geometry.lua beside it.
            local m = assert(load(text, "@" .. path))()
            -- Check every helper the binds below use, so an older or
            -- partial layout falls back here rather than failing a bind.
            if type(m) ~= "table" then
                error("layout.lua returned " .. type(m) .. ", not a module")
            end
            for _, name in ipairs({ "setup", "cycle_next", "cycle_prev", "toggle_monocle",
                                    "grow", "shrink", "add_master", "remove_master",
                                    "swap_with_master", "focus", "move" }) do
                if type(m[name]) ~= "function" then
                    error("layout.lua has no " .. name .. "()")
                end
            end
            m.setup({})
            return m
        end)
        if ok then
            qs = result
        else
            notify_error("tide layout failed to load, using master: " .. tostring(result))
        end
    end
end

-- The tide focus guard (SPEC.md §14): nothing steals the keyboard.
-- It's installed beside the layout, and loads in the tide session alone:
-- it opens every window unfocused until a grant says otherwise, and only
-- that session grants (`tide launch`, tide-grant), so in a plain login
-- even an app you just launched would open unfocused. Without it,
-- Hyprland's own focus rules apply (misc:focus_on_activate is off below
-- either way).
if tide_session then
    local path = home .. "/.config/hypr/tide/focus.lua"
    local text = read_optional(path, "tide focus guard", 1024 * 1024)
    if text then
        local ok, err = pcall(function()
            local m = assert(load(text, "@" .. path))()
            if type(m) ~= "table" or type(m.setup) ~= "function" then
                error("focus.lua has no setup()")
            end
            m.setup({})
        end)
        if not ok then
            notify_error("tide focus guard failed to load: " .. tostring(err))
        end
    end
end

-- tide's model of a workspace spanning every monitor (tide SPEC.md §6.5,
-- Monitors), installed beside the layout: each monitor's part of a
-- workspace is a Hyprland workspace of its own, NAME on the main monitor
-- and NAME@OUT on each other. Without it, or with one monitor, the
-- workspace keys switch the focused monitor alone, as Hyprland does.
local span
do
    local path = home .. "/.config/hypr/tide/span.lua"
    local text = read_optional(path, "tide span model", 1024 * 1024)
    if text then
        local ok, result = pcall(function()
            local m = assert(load(text, "@" .. path))()
            if type(m) ~= "table" then
                error("span.lua returned " .. type(m) .. ", not a module")
            end
            for _, name in ipairs({ "part", "split", "rules", "switch" }) do
                if type(m[name]) ~= "function" then
                    error("span.lua has no " .. name .. "()")
                end
            end
            return m
        end)
        if ok then
            span = result
        else
            notify_error("tide span model failed to load, switching one monitor at a time: " .. tostring(result))
        end
    end
end

-- tide's pinned apps (tide SPEC.md §6.5), installed beside the layout: a
-- window whose app a workspace pins stays open on it. Super+Backspace and an
-- app's own close and quit keys (Ctrl+W, Ctrl+Shift+W, Ctrl+Q, Alt+F4)
-- leave it open, and say why; every other window closes, or gets the key,
-- as before. The list comes from tide-workspaces.lua, below. Without the
-- module, Super+Backspace is Hyprland's own close and the app's keys stay
-- unbound.
local pinned
do
    local path = home .. "/.config/hypr/tide/pinned.lua"
    local text = read_optional(path, "tide pinned apps", 1024 * 1024)
    if text then
        local ok, result = pcall(function()
            local m = assert(load(text, "@" .. path))()
            if type(m) ~= "table" then
                error("pinned.lua returned " .. type(m) .. ", not a module")
            end
            for _, name in ipairs({ "set", "close", "shortcut" }) do
                if type(m[name]) ~= "function" then
                    error("pinned.lua has no " .. name .. "()")
                end
            end
            if type(m.shortcuts) ~= "table" then
                error("pinned.lua has no shortcuts list")
            end
            for i, keys in ipairs(m.shortcuts) do
                if type(keys) ~= "string" or keys == "" then
                    error("pinned.lua's shortcuts should list keys; " .. i .. " is " .. tostring(keys))
                end
            end
            return m
        end)
        if ok then
            pinned = result
        else
            notify_error("tide pinned apps failed to load, so any window closes: " .. tostring(result))
        end
    end
end

-- Each layout action as a bind target, from tide or from master.
local act
if qs then
    act = {
        next_layout = qs.cycle_next,
        prev_layout = qs.cycle_prev,
        -- An older layout without it has no layout used last.
        last_layout = qs.last_mode,
        monocle = qs.toggle_monocle,
        grow = qs.grow,
        shrink = qs.shrink,
        add_master = qs.add_master,
        remove_master = qs.remove_master,
        swap_master = qs.swap_with_master,
        focus_next = function() qs.focus(1) end,
        focus_prev = function() qs.focus(-1) end,
        move_next = function() qs.move(1) end,
        move_prev = function() qs.move(-1) end,
    }
else
    act = {
        -- Master's centered orientation is the three-column shape.
        next_layout = hl.dsp.layout("orientationnext"),
        prev_layout = hl.dsp.layout("orientationprev"),
        monocle = hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" }),
        grow = hl.dsp.layout("mfact +0.025"),
        shrink = hl.dsp.layout("mfact -0.025"),
        add_master = hl.dsp.layout("addmaster"),
        remove_master = hl.dsp.layout("removemaster"),
        swap_master = hl.dsp.layout("swapwithmaster master"),
        focus_next = hl.dsp.layout("cyclenext"),
        focus_prev = hl.dsp.layout("cycleprev"),
        move_next = hl.dsp.layout("swapnext"),
        move_prev = hl.dsp.layout("swapprev"),
    }
end

-- Super and an arrow, and Super+Shift and an arrow (tide SPEC.md §6.6):
-- focus or move the window that way, going on to the next monitor at the
-- edge. The tide layout's helpers share one rule and do nothing past the
-- last monitor. Without them (master, or an older tide layout), Hyprland's
-- movefocus and movewindow, which cross monitors too; under an older tide
-- layout movewindow swaps in Hyprland's order and stays on the monitor.
-- Hyprland 0.56's movewindow only pushes a floating window to its own
-- monitor's edge (CDefaultFloatingAlgorithm::moveTargetInDirection), so a
-- float goes to the monitor that way instead, as movewindow mon:l / mon:r
-- would, still floating; past the last monitor, nothing.
local function move_side(dir)
    local tiled = hl.dsp.window.move({ direction = dir })
    -- Hyprland's monitor directions are l, r, u and d.
    local mon = dir:sub(1, 1)
    return function()
        local ok, w = pcall(hl.get_active_window)
        if not ok then
            notify_error("couldn't see whether the window floats: " .. tostring(w))
            return
        end
        if not (w and w.floating) then
            hl.dispatch(tiled)
            return
        end
        local ok_mon, that_way = pcall(hl.get_monitor, mon)
        if not ok_mon then
            notify_error("couldn't find the monitor " .. dir .. " of this one: " .. tostring(that_way))
        elseif that_way then
            hl.dispatch(hl.dsp.window.move({ monitor = mon, follow = true }))
        end
    end
end
local side = {}
if qs and type(qs.focus_side) == "function" and type(qs.move_side) == "function" then
    side.focus_left = function() qs.focus_side(-1) end
    side.focus_right = function() qs.focus_side(1) end
    side.move_left = function() qs.move_side(-1) end
    side.move_right = function() qs.move_side(1) end
else
    side.focus_left = hl.dsp.focus({ direction = "left" })
    side.focus_right = hl.dsp.focus({ direction = "right" })
    side.move_left = move_side("left")
    side.move_right = move_side("right")
end
-- Up and down, checked apart: a tide layout older than them has left and
-- right alone.
if qs and type(qs.focus_vertical) == "function" and type(qs.move_vertical) == "function" then
    side.focus_above = function() qs.focus_vertical(-1) end
    side.focus_below = function() qs.focus_vertical(1) end
    side.move_above = function() qs.move_vertical(-1) end
    side.move_below = function() qs.move_vertical(1) end
else
    side.focus_above = hl.dsp.focus({ direction = "up" })
    side.focus_below = hl.dsp.focus({ direction = "down" })
    side.move_above = move_side("up")
    side.move_below = move_side("down")
end

-- How wide a window's border is: none, unless tide's Borders page sets a
-- width (apply_tide_appearance below).
local BORDER_SIZE = 0
-- A border's color, the same on the focused window and the rest, as dimming shows
-- which is focused: tide's palette's surface-3 (theme/palette.json), dark's
-- until tide's shell writes the one for light or dark.
local BORDER_COLOR = "rgba(46464dff)"

-- How far outside a floating window a drag resizes it when it has no
-- shadow: smaller than Hyprland's 15, so less of what's below is taken.
local GRAB_AREA = 8

hl.config({
    general = {
        layout = qs and "lua:tide" or "master",
        -- Past the last monitor, movefocus does nothing rather than wrap to
        -- the far side of this one, as the tide layout's Super+Left and
        -- Right do.
        no_focus_fallback = true,
        -- No gaps and no borders: dimming is the focus cue. A border the
        -- Borders page turns on is one color on every window.
        gaps_in = 0,
        gaps_out = 0,
        border_size = BORDER_SIZE,
        col = {
            active_border = BORDER_COLOR,
            inactive_border = BORDER_COLOR,
        },
        -- Drag a floating window's edge or corner to resize it, with a
        -- resize cursor there: its shadow, or with none the 8 px just
        -- outside it, and its border if it has one (apply_tide_appearance;
        -- tide SPEC.md §6.4). The tide layout drags the tiled edges itself
        -- (below).
        resize_on_border = true,
        extend_border_grab_area = GRAB_AREA,
        hover_icon_on_border = true,
        allow_tearing = false,
    },
    -- Master is the fallback layout. New windows join the end of the stack.
    master = {
        new_status = "slave",
        new_on_top = false,
        mfact = 0.55,
        orientation = "left",
        allow_small_split = false,
    },
})

--------------------------------------------------------------------------------
-- LOOK
--------------------------------------------------------------------------------
-- The inactive dim's strength, unless tide's Appearance page sets one
-- (apply_tide_appearance below).
local DIM_STRENGTH = 0.12
-- How far windows' corners are rounded, unless the Appearance page turns
-- rounded corners off.
local ROUNDING = 6
-- How far a shadow reaches, unless the Borders page sets a size.
local SHADOW_RANGE = 16
-- Its color at its darkest, until tide says: light's, black. By night tide
-- makes it a soft light glow, as black hardly shows on a dark desktop
-- (shell/lib/appearance.mjs's SHADOW_COLORS).
local SHADOW_COLOR = "rgba(00000044)"
-- Which windows cast one, unless the Borders page says: none, floating
-- ones, the focused one, tiled or floating, or all of them.
local SHADOWS = "focused"
local SHADOW_MODES = { none = true, floating = true, focused = true, all = true }

hl.config({
    decoration = {
        rounding = ROUNDING,
        blur = {
            enabled = true,
            size = 4,
            passes = 2,
            new_optimizations = true,
            ignore_opacity = true,
            xray = false,
        },
        shadow = {
            enabled = true,
            range = SHADOW_RANGE,
            render_power = 2,
            color = SHADOW_COLOR,
        },
        active_opacity = 1.0,
        inactive_opacity = 1.0,
        -- Hyprland's dim looks stronger than KDE's dim-inactive effect at
        -- the same number, so 0.12, below KDE's 0.15: 0.07 was too faint to
        -- tell which window had the focus. Change it on tide's Appearance
        -- page.
        dim_inactive = true,
        dim_strength = DIM_STRENGTH,
        dim_special = 0.2,
    },
    animations = { enabled = true },
})

hl.curve("ease", { type = "bezier", points = { { 0.25, 0.1 }, { 0.25, 1.0 } } })
hl.animation({ leaf = "windows", enabled = true, speed = 3, bezier = "ease" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 3, bezier = "ease", style = "popin 80%" })
hl.animation({ leaf = "border", enabled = true, speed = 6, bezier = "ease" })
hl.animation({ leaf = "fade", enabled = true, speed = 3, bezier = "ease" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 3, bezier = "ease" })

hl.config({
    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        -- Nothing steals focus: an app asking for it is marked urgent
        -- instead (Super+A goes there).
        focus_on_activate = false,
        -- uwsm sets XDG_CURRENT_DESKTOP to tide:Hyprland on purpose.
        disable_xdg_env_checks = true,
        -- hyprland-guiutils (Hyprland's own dialogs) isn't in the source
        -- build, so don't warn about it at every login. See TODO.md.
        disable_hyprland_guiutils_check = true,
        -- A lock client that dies leaves the session locked; this lets a new
        -- one take the lock back, so systemd's restart of tide-lock.service
        -- (or a hyprlock run from a TTY) brings back a password prompt
        -- rather than Hyprland's dead-lock screen (tide SPEC.md §10).
        allow_session_lock_restore = true,
    },
    -- Focus never drags the pointer along with it.
    cursor = { no_warps = true },
    -- In the tide session, the shell's bar shows the config's errors (tide
    -- SPEC.md §7.4), so Hyprland's own banner is hidden. Its log goes to
    -- the journal from the top of this file.
    debug = { suppress_errors = tide_session },
})

--------------------------------------------------------------------------------
-- INPUT
--------------------------------------------------------------------------------
-- Kept as a table, since it's also what a setting tide stops making goes
-- back to (apply_tide_input).
local INPUT = {
    kb_layout = "us",
    kb_variant = "",
    kb_options = "",

    -- Focus follows the mouse, but only when it crosses into a window,
    -- and closing a window focuses the one under the pointer.
    follow_mouse = 1,
    mouse_refocus = false,
    focus_on_close = 1,

    -- libinput's adaptive acceleration at full speed, the KDE setup this
    -- replaces; flat, and custom curves, felt wrong on a real session.
    sensitivity = 1.0,
    accel_profile = "adaptive",
    -- Right-handed by default, which trackpads and the TrackPoint's
    -- buttons want; the `mouse` option can flip mice alone.
    left_handed = false,
    natural_scroll = false,
    -- Hyprland's own, spelled out so tide's settings have a value to
    -- go back to.
    repeat_delay = 600,
    repeat_rate = 25,

    touchpad = {
        natural_scroll = true,
        tap_to_click = true,
        disable_while_typing = true,
        scroll_factor = 1.0,
    },
}
-- A copy, so nothing that keeps the table it's given can change INPUT.
local function copy(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = type(v) == "table" and copy(v) or v
    end
    return out
end
-- The `input` option's, over tide's, a level deep (touchpad's own).
for k, v in pairs(opts.input or {}) do
    if type(v) == "table" and type(INPUT[k]) == "table" then
        for k2, v2 in pairs(v) do
            INPUT[k][k2] = v2
        end
    else
        INPUT[k] = v
    end
end
-- Each mouse's, before tide's Mouse settings (conf_input.mouse).
local MOUSE = { left_handed = false, scroll_factor = 1.0 }
for k, v in pairs(opts.mouse or {}) do
    MOUSE[k] = v
end
hl.config({ input = copy(INPUT) })

-- tide's Mouse, Touchpad and Keyboard settings (tide SPEC.md §16), which
-- tide writes to tide-input.lua beside this file as a table in Hyprland's
-- own option names: { mouse = {...}, touchpad = {...}, keyboard = {...},
-- devices = { ["name"] = {...} } }. The keyboard's options, and the
-- touchpad's own section, apply over the ones above; mice and touchpads get
-- their speed and handedness one device at a time, through conf_input
-- below, as apply-input.sh meets each, and a device named in devices gets
-- its own settings over its kind's, a keyboard's included. With no file, the settings above
-- stand. It's read as data, with nothing in scope, and a value of the wrong
-- type, or an unknown section or setting, is reported and left out.
local TIDE_INPUT_TYPES = {
    -- A mouse's accel_profile is tide's acceleration as a custom curve.
    mouse = {
        sensitivity = "number", accel_profile = "string", scroll_factor = "number", natural_scroll = "boolean",
        left_handed = "boolean",
    },
    touchpad = {
        sensitivity = "number", scroll_factor = "number", natural_scroll = "boolean", left_handed = "boolean",
        tap_to_click = "boolean", disable_while_typing = "boolean",
    },
    keyboard = { kb_layout = "string", kb_variant = "string", repeat_delay = "number", repeat_rate = "number" },
}
-- A named device takes any mouse, touchpad or keyboard option, keyed by the
-- name hyprctl devices gives it: one name can be a mouse and a keyboard both,
-- as a wireless receiver is.
local TIDE_DEVICE_TYPES = {}
for _, kind in ipairs({ "mouse", "touchpad", "keyboard" }) do
    for k, t in pairs(TIDE_INPUT_TYPES[kind]) do
        TIDE_DEVICE_TYPES[k] = t
    end
end
-- The touchpad options that live in input.touchpad, for every touchpad;
-- the rest go to each one through conf_input.touchpad.
local TOUCHPAD_SECTION = { natural_scroll = true, tap_to_click = true, disable_while_typing = true, scroll_factor = true }
-- No settings: each kind's table is there, empty.
local function no_tide_input()
    return { mouse = {}, touchpad = {}, keyboard = {}, devices = {} }
end
local tide_input = no_tide_input()
-- The input options hyprland.local.lua set through hl.config, keyed
-- "kb_layout" or "touchpad.scroll_factor": a reload of tide's settings
-- leaves them alone, so the local file still wins, and a setting tide
-- stops making goes back to the local file's value before INPUT's.
local local_input = {}

-- What an input option is when tide doesn't set it.
local function input_default(key)
    if local_input[key] ~= nil then
        return local_input[key]
    end
    local section, option = key:match("^(%w+)%.(.+)$")
    if section then
        return INPUT[section][option]
    end
    return INPUT[key]
end

local function read_tide_input()
    local path = config_home .. "/hypr/tide-input.lua"
    local text = read_optional(path, "tide-input.lua", 64 * 1024)
    if not text then
        return no_tide_input()
    end
    local chunk, err = load(text, "@" .. path, "t", {})
    if not chunk then
        notify_error("tide-input.lua (none of it applied): " .. tostring(err))
        return no_tide_input()
    end
    local ok, value = pcall(chunk)
    if not ok then
        notify_error("tide-input.lua (none of it applied): " .. tostring(value))
        return no_tide_input()
    end
    if type(value) ~= "table" then
        notify_error("tide-input.lua (none of it applied): expected a table, not " .. type(value))
        return no_tide_input()
    end
    local out = no_tide_input()
    for kind in pairs(value) do
        if TIDE_INPUT_TYPES[kind] == nil and kind ~= "devices" then
            notify_error("tide-input.lua: unknown section " .. tostring(kind))
        end
    end
    for kind, types in pairs(TIDE_INPUT_TYPES) do
        local given = value[kind]
        if given ~= nil and type(given) ~= "table" then
            notify_error("tide-input.lua: " .. kind .. " should be a table, not " .. type(given))
            given = nil
        end
        for k, v in pairs(given or {}) do
            if types[k] == nil then
                notify_error("tide-input.lua: unknown setting " .. kind .. "." .. tostring(k))
            elseif type(v) ~= types[k] then
                notify_error("tide-input.lua: " .. kind .. "." .. k .. " should be a " .. types[k] .. ", not " .. type(v))
            else
                out[kind][k] = v
            end
        end
    end
    local devices = value.devices
    if devices ~= nil and type(devices) ~= "table" then
        notify_error("tide-input.lua: devices should be a table, not " .. type(devices))
        devices = nil
    end
    for name, given in pairs(devices or {}) do
        if type(name) ~= "string" or type(given) ~= "table" then
            notify_error("tide-input.lua: devices." .. tostring(name) .. " should be a table of settings, keyed by the device's name")
        else
            out.devices[name] = {}
            for k, v in pairs(given) do
                if TIDE_DEVICE_TYPES[k] == nil then
                    notify_error("tide-input.lua: unknown setting devices." .. name .. "." .. tostring(k))
                elseif type(v) ~= TIDE_DEVICE_TYPES[k] then
                    notify_error("tide-input.lua: devices." .. name .. "." .. k .. " should be a " .. TIDE_DEVICE_TYPES[k] .. ", not " .. type(v))
                else
                    out.devices[name][k] = v
                end
            end
        end
    end
    return out
end

-- Every option tide can set is applied each time, its value or the
-- default: hl.config merges, so one tide stops setting would otherwise
-- stay at its last value until a full reload.
local function apply_tide_input()
    tide_input = read_tide_input()
    local input, touchpad = {}, {}
    for k in pairs(TIDE_INPUT_TYPES.keyboard) do
        if local_input[k] == nil then
            local v = tide_input.keyboard[k]
            if v == nil then
                v = input_default(k)
            end
            input[k] = v
        end
    end
    for k in pairs(TOUCHPAD_SECTION) do
        if local_input["touchpad." .. k] == nil then
            local v = tide_input.touchpad[k]
            if v == nil then
                v = input_default("touchpad." .. k)
            end
            touchpad[k] = v
        end
    end
    if next(touchpad) then
        input.touchpad = touchpad
    end
    if next(input) then
        hl.config({ input = input })
    end
end
apply_tide_input()

-- tide's Appearance and Borders settings that reach Hyprland (tide SPEC.md
-- §16): the inactive dim's strength, whether windows' corners are rounded,
-- how wide their borders are and in what color, which of them cast a
-- shadow and how far it reaches, which tide writes to tide-appearance.lua
-- beside this file as { dim_strength = 0.1, rounded_corners = false,
-- border_width = 2, border_color = "rgba(dcdce2ff)", shadows = "all",
-- shadow_size = 12 }. With no file, or no setting, DIM_STRENGTH, ROUNDING,
-- BORDER_SIZE, BORDER_COLOR, SHADOWS and SHADOW_RANGE stand. It's read as
-- data, as tide-input.lua is, and hyprland.local.lua's own dim_strength,
-- rounding, border_size, border colors and shadow range and enabled still
-- win (the local_ values below). conf_appearance.reload() is how tide
-- applies a change.
local local_dim = nil
local local_rounding = nil
local local_border = nil
local local_border_active = nil
local local_border_inactive = nil
local local_shadow_range = nil
local local_shadow_color = nil
local local_shadow_enabled = nil
local local_grab_area = nil

-- A floating window's shadow is where a drag resizes it: Hyprland's grab
-- zone reaches as far as the shadow does, and with no shadow it's
-- GRAB_AREA. The tide layout reads conf_appearance.shadows for its tiles'
-- edges. From apply_tide_appearance, and again once hyprland.local.lua
-- has had its say.
local tide_shadows, tide_shadow_range = "none", 0
local grab_area = GRAB_AREA
local function grab_shadows()
    -- On as apply_tide_appearance turns them on: not with the page's size 0.
    local enabled = tide_shadows ~= "none" and tide_shadow_range > 0
    if local_shadow_enabled ~= nil then
        enabled = local_shadow_enabled == true or (type(local_shadow_enabled) == "number" and local_shadow_enabled ~= 0)
    end
    local shown = enabled and tonumber(local_shadow_range or tide_shadow_range) or 0
    local area = shown > 0 and shown or GRAB_AREA
    if local_grab_area == nil and area ~= grab_area then
        grab_area = area
        hl.config({ general = { extend_border_grab_area = area } })
    end
    -- hyprland.local.lua's shadows over the Borders page's none are on
    -- every window: neither no-shadow rule is on then.
    _G.conf_appearance.shadows = shown <= 0 and "none" or tide_shadows == "none" and "all" or tide_shadows
end

-- The most the Borders page and appearance.json allow (the shell's
-- appearance.mjs).
local BORDER_WIDTH_MAX = 16
local SHADOW_SIZE_MAX = 32

local function whole(v, max)
    return type(v) == "number" and v == v and v % 1 == 0 and v >= 0 and v <= max
end

local function read_tide_appearance()
    local path = config_home .. "/hypr/tide-appearance.lua"
    local text = read_optional(path, "tide-appearance.lua", 64 * 1024)
    if not text then
        return {}
    end
    local chunk, err = load(text, "@" .. path, "t", {})
    if not chunk then
        notify_error("tide-appearance.lua (none of it applied): " .. tostring(err))
        return {}
    end
    local ok, value = pcall(chunk)
    if not ok then
        notify_error("tide-appearance.lua (none of it applied): " .. tostring(value))
        return {}
    end
    if type(value) ~= "table" then
        notify_error("tide-appearance.lua (none of it applied): expected a table, not " .. type(value))
        return {}
    end
    local out = {}
    for k, v in pairs(value) do
        if k == "rounded_corners" then
            if type(v) ~= "boolean" then
                notify_error("tide-appearance.lua: rounded_corners should be true or false, not " .. tostring(v))
            else
                out.rounded_corners = v
            end
        elseif k == "border_width" then
            if not whole(v, BORDER_WIDTH_MAX) then
                notify_error("tide-appearance.lua: border_width should be a whole number from 0 to " .. BORDER_WIDTH_MAX .. ", not " .. tostring(v))
            else
                out.border_width = math.tointeger(v)
            end
        elseif k == "shadow_size" then
            if not whole(v, SHADOW_SIZE_MAX) then
                notify_error("tide-appearance.lua: shadow_size should be a whole number from 0 to " .. SHADOW_SIZE_MAX .. ", not " .. tostring(v))
            else
                out.shadow_size = math.tointeger(v)
            end
        elseif k == "shadows" then
            if type(v) ~= "string" or not SHADOW_MODES[v] then
                notify_error("tide-appearance.lua: shadows should be none, floating, focused or all, not " .. tostring(v))
            else
                out.shadows = v
            end
        elseif k == "shadow_color" then
            if type(v) ~= "string" or not v:match("^rgba%(%x%x%x%x%x%x%x%x%)$") then
                notify_error("tide-appearance.lua: shadow_color should be a color like rgba(00000044), not " .. tostring(v))
            else
                out.shadow_color = v
            end
        elseif k == "border_color" then
            if type(v) ~= "string" or not v:match("^rgba%(%x%x%x%x%x%x%x%x%)$") then
                notify_error("tide-appearance.lua: border_color should be a color like rgba(46464dff), not " .. tostring(v))
            else
                out.border_color = v
            end
        elseif k ~= "dim_strength" then
            notify_error("tide-appearance.lua: unknown setting " .. tostring(k))
        elseif type(v) ~= "number" or v ~= v or v < 0 or v > 1 then
            notify_error("tide-appearance.lua: dim_strength should be a number from 0 to 1, not " .. tostring(v))
        else
            out.dim_strength = v
        end
    end
    return out
end

-- Each is applied each time, tide's or the default, so a setting tide
-- stops making goes back to DIM_STRENGTH, ROUNDING, BORDER_SIZE,
-- BORDER_COLOR, SHADOWS, SHADOW_RANGE or SHADOW_COLOR rather than staying put.
--
-- Which windows cast a shadow is two window rules, each on in one mode:
-- no-shadow-tiled takes it off tiled windows, for floating ones only, and
-- no-shadow-unfocused off every window but the focused one. Hyprland
-- 0.57.1 matches `focus` against the focused window (CWindowRule::matches,
-- RULE_PROP_FOCUS) and applies its rules again to the window that loses
-- focus and the one that gains it (CFocusState, propertiesChanged), so the
-- shadow follows focus with nothing here to move it. With neither rule,
-- every window casts one; none is decoration.shadow.enabled off, as is a
-- shadow of no size.
local function apply_tide_appearance()
    local tide = read_tide_appearance()
    if local_dim == nil then
        hl.config({ decoration = { dim_strength = tide.dim_strength or DIM_STRENGTH } })
    end
    if local_rounding == nil then
        hl.config({ decoration = { rounding = tide.rounded_corners == false and 0 or ROUNDING } })
    end
    if local_border == nil then
        hl.config({ general = { border_size = tide.border_width or BORDER_SIZE } })
    end
    local col = {}
    if local_border_active == nil then
        col.active_border = tide.border_color or BORDER_COLOR
    end
    if local_border_inactive == nil then
        col.inactive_border = tide.border_color or BORDER_COLOR
    end
    if next(col) then
        hl.config({ general = { col = col } })
    end
    local mode = tide.shadows or SHADOWS
    local range = tide.shadow_size or SHADOW_RANGE
    if local_shadow_range == nil then
        hl.config({ decoration = { shadow = { range = range } } })
    end
    if local_shadow_color == nil then
        hl.config({ decoration = { shadow = { color = tide.shadow_color or SHADOW_COLOR } } })
    end
    if local_shadow_enabled == nil then
        hl.config({ decoration = { shadow = { enabled = mode ~= "none" and range > 0 } } })
    end
    tide_shadows, tide_shadow_range = mode, range
    grab_shadows()
    hl.window_rule({ name = "no-shadow-tiled", enabled = mode == "floating", match = { float = false }, no_shadow = true })
    hl.window_rule({ name = "no-shadow-unfocused", enabled = mode == "focused", match = { focus = false }, no_shadow = true })
end
_G.conf_appearance = { reload = apply_tide_appearance }
apply_tide_appearance()

-- A 3-finger horizontal swipe changes workspace.
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

--------------------------------------------------------------------------------
-- KEYS (tide SPEC.md §6.6)
--------------------------------------------------------------------------------
local function key(k)
    return mod .. " + " .. k
end

local function exec(cmd)
    return hl.dsp.exec_cmd(logged(cmd, "tide-keys"))
end

-- Starts an app. In the tide session it goes through `tide
-- launch`, which waits for the shell, grants the app's first window focus
-- (the focus guard opens every other window unfocused) and runs it in
-- app-graphical.slice. id names the app for that grant; the default, "*",
-- is the first window of any app, for wrapper scripts whose window class
-- isn't known here.
local function app(cmd, id)
    if not tide_session then
        return exec(cmd)
    end
    return exec("tide launch --app " .. sh_quote(id or "*") .. " -- " .. cmd)
end

-- A binding's options with what it does, for tide's Keys page (tide SPEC.md
-- §16), which lists `hyprctl binds -j`: a Lua binding's dispatcher there is
-- only "__lua", so its description is all that says. A copy, since some
-- options tables are shared.
local function does(description, opts)
    local o = { description = description }
    for k, v in pairs(opts or {}) do
        o[k] = v
    end
    return o
end

-- Most bindings have a name, so tide's Keyboard shortcuts (tide SPEC.md
-- §16) can give them other keys: bind(name, keys, ...) takes one key or a
-- list, its defaults, and apply_keys() binds them all at once below, after
-- tide-keys.lua's changes. The rest, fixed(...), keep their keys: the mouse,
-- the media keys, the app keys a pinned window keeps, Super+0…9 and the
-- Super tap. A named binding can't take a fixed one's keys.
local named_binds = {}
local named_by = {}
local fixed_keys = {}
local local_keys

-- A binding's keys as one string to compare, its modifiers in a set order
-- and its key in lower case, so "SHIFT + SUPER + g" is "SUPER + SHIFT + G".
local MOD_ORDER = { SUPER = 1, CTRL = 2, ALT = 3, SHIFT = 4 }
local MOD_ALIAS = { CONTROL = "CTRL", MOD4 = "SUPER", WIN = "SUPER", LOGO = "SUPER", META = "SUPER", MOD1 = "ALT" }
local function key_id(keys)
    local mods, last = {}, nil
    -- Lua 5.5, Hyprland's, makes a for loop's variable constant, so the
    -- trimmed part is a local of its own.
    for raw in tostring(keys):gmatch("[^+]+") do
        local part = raw:match("^%s*(.-)%s*$")
        if part ~= "" then
            if last then
                local m = last:upper()
                table.insert(mods, MOD_ALIAS[m] or m)
            end
            last = part
        end
    end
    table.sort(mods, function(a, b)
        return (MOD_ORDER[a] or 9) < (MOD_ORDER[b] or 9) or ((MOD_ORDER[a] or 9) == (MOD_ORDER[b] or 9) and a < b)
    end)
    table.insert(mods, (last or ""):lower())
    return table.concat(mods, " + ")
end

local function fixed(keys, target, opts)
    fixed_keys[key_id(keys)] = true
    -- A fixed binding on a rescue key takes it over now, so apply_keys()
    -- doesn't unbind it with the rescue one.
    for i = #rescue_keys, 1, -1 do
        if key_id(rescue_keys[i]) == key_id(keys) then
            hl.unbind(rescue_keys[i])
            table.remove(rescue_keys, i)
        end
    end
    hl.bind(keys, target, opts)
end

local function bind(name, keys, target, opts)
    if named_by[name] then
        error("bind(" .. name .. "): named twice", 2)
    end
    local b = { name = name, defaults = type(keys) == "table" and keys or { keys }, target = target, opts = opts, bound = {} }
    table.insert(named_binds, b)
    named_by[name] = b
end

-- Applications: tide's, then the `apps` option's. Super+D is left for
-- hyprland.local.lua.
bind("terminal", key("T"), app(terminal, terminal_app), does("Terminal"))
bind("files", key("E"), app(opts.files or ("xdg-open " .. sh_quote(home))), does("Files"))
if opts.apps then
    opts.apps({ bind = bind, fixed = fixed, key = key, app = app, exec = exec, does = does, terminal = terminal })
end
bind("launcher", key("Space"), exec(launcher_command(opts.launcher)), does("Launcher"))
-- A bare Super tap opens tide's launcher too, through the shell's
-- tide:launcher global shortcut (tide SPEC.md §8.2), which is quicker than a
-- qs call per tap. Only from Hyprland 0.57: before it, a release bind on
-- SUPER_L fires after every Super chord, Super+T and Super+drag included
-- (the fix is hyprwm/Hyprland#15568 and #15904, in 0.57.0).
local function at_least(version, major, minor)
    local ma, mi = tostring(version or ""):match("^v?(%d+)%.(%d+)")
    ma, mi = tonumber(ma), tonumber(mi)
    if not ma then
        return false
    end
    return ma > major or (ma == major and mi >= minor)
end
if type(hl.version) == "function" and at_least(hl.version(), 0, 57) then
    fixed("SUPER + SUPER_L", hl.dsp.global("tide:launcher"), does("Launcher", { release = true }))
end
-- The next keyboard layout, once there are two (kb_layout "us,de", say, from
-- tide's Keyboard page), on every keyboard so they stay in step
-- (next-layout.sh). Locked too, so a password can be typed in the other
-- layout. Super+Space would be GNOME's, but it's the launcher.
bind("next_keyboard_layout", key("ALT + Space"), exec(run .. scripts .. "/next-layout.sh"), does("Next keyboard layout", { locked = true }))
-- tide's notification center (SPEC.md §9) while its shell is the
-- notification server; the call fails otherwise (no shell, or the server not
-- opted in), and swaync's panel opens instead.
bind("notifications", key("SHIFT + N"), exec("qs -c tide ipc call notifications toggle || swaync-client -t -sw"), does("Notification center"))
-- Super+V: tide's clipboard and characters picker (tide SPEC.md §8.4), V
-- as in paste: Enter pastes the selection where you were. Terminal on the
-- VM, which it was, has no key now; the launcher finds it. Without the
-- shell there's no picker, so a notification says why.
bind("clipboard", key("V"), exec("qs -c tide ipc call picker toggle clipboard || notify-send -a tide 'No picker' "
    .. "'Super+V opens the clipboard and characters picker in the tide shell, which is not running.'"), does("Clipboard and characters"))
-- Super+Shift+V: the picker's Fill tab (tide SPEC.md §8.4), your snippets
-- and Bitwarden's logins, one row per field; Enter types it where you were.
bind("fill", key("SHIFT + V"), exec("qs -c tide ipc call picker toggle fill || notify-send -a tide 'No picker' "
    .. "'Super+Shift+V opens the snippets and passwords picker in the tide shell, which is not running.'"), does("Snippets and passwords"))
-- Super+;: the picker's Characters tab (tide SPEC.md §8.4), emoji and
-- symbols by name; Enter pastes it where you were. Super+. is the next
-- layout, so not Windows's key.
bind("characters", key("semicolon"), exec("qs -c tide ipc call picker toggle characters || notify-send -a tide 'No picker' "
    .. "'Super+; opens the emoji and characters picker in the tide shell, which is not running.'"), does("Emoji and characters"))

-- Session.
-- Unless tide pins the window where it is (tide SPEC.md §6.5); then a
-- notification says so. tide's pinned.lua also takes an app's own close and
-- quit keys from a pinned window, passing them on to any other: a bind
-- can't be conditional on the window, so it's bound for all, and returns
-- { pass_event = true } for one that isn't pinned.
if pinned then
    bind("close", key("BackSpace"), pinned.close, does("Close the window, unless it's pinned"))
    for _, keys in ipairs(pinned.shortcuts) do
        fixed(keys, pinned.shortcut, does("The app's own, unless its window is pinned"))
    end
else
    bind("close", key("BackSpace"), hl.dsp.window.close(), does("Close the window"))
end
-- Super+Z: minimize (tide SPEC.md §6.7). tide's shell moves the window to
-- a special workspace named for its own and shows it in a corner tray, a
-- click there bringing it back. Without the shell nothing could bring it
-- back, so the window stays and a notification says why.
bind("minimize", key("Z"), exec("qs -c tide ipc call windows minimize || notify-send -a tide 'No minimize' "
    .. "'Super+Z minimizes a window in the tide shell, which is not running.'"), does("Minimize the window"))
bind("lock", key("L"), exec(lock), does("Lock"))
-- Super+Shift+R: reload the config (tide SPEC.md §6.6). In the tide session
-- `tide reload` also starts tide's shell if it isn't running, never
-- restarting one that is, and says what failed.
bind("reload", key("SHIFT + R"), exec(tide_session and "tide reload" or "hyprctl reload"), does("Reload the config"))
-- Super+Shift+B: report a bug (tide SPEC.md §5.4): `tide report-bug` copies a
-- report of the last 30 seconds and opens a new issue to paste it in.
bind("report_bug", key("SHIFT + B"), exec("tide report-bug"), does("Report a bug"))
-- Super+S: keep awake, Super+P: presenter mode, Do not disturb and keep
-- awake together (tide SPEC.md §10). tide's shell holds both and shows
-- the OSD; without it nothing could, so a notification says why.
bind("keep_awake", key("S"), exec("qs -c tide ipc call keepawake toggle || notify-send -a tide 'No keep awake' "
    .. "'Super+S keeps the screen awake in the tide shell, which is not running.'"), does("Keep awake"))
bind("presenter", key("P"), exec("qs -c tide ipc call presenter toggle || notify-send -a tide 'No presenter mode' "
    .. "'Super+P turns on presenter mode in the tide shell, which is not running.'"), does("Presenter mode"))
bind("quit", key("SHIFT + E"), hl.dsp.exit(), does("Quit Hyprland"))

-- Layouts.
bind("next_layout", key("period"), act.next_layout, does("Next layout"))
bind("previous_layout", key("comma"), act.prev_layout, does("Previous layout"))
-- No key of its own; dwm's preset gives it Super+Space, as dwm does, and
-- tide's Keyboard shortcuts can give it any. Master has no layout used last.
if act.last_layout then
    bind("last_layout", {}, act.last_layout, does("The layout used last"))
end
-- O as in "one window"; it also leaves Super+` free for tide for Chrome,
-- where Chrome can't bind a backtick.
bind("monocle", { key("grave"), key("O") }, act.monocle, does("Monocle"))
bind("grow_master", key("backslash"), act.grow, does("Grow the master", { repeating = true }))
bind("shrink_master", key("slash"), act.shrink, does("Shrink the master", { repeating = true }))
bind("add_master", key("equal"), act.add_master, does("Add a master"))
bind("remove_master", key("minus"), act.remove_master, does("Remove a master"))
-- dwm's zoom on Alt+Tab (tide SPEC.md §6.6); on the master, the tide
-- layout swaps back with the master before it. Hyprland takes a bound key
-- from every app, so Alt+Tab no longer reaches one.
--
-- Held, it chooses the window first: with the tide layout, from Hyprland
-- 0.56 (hl.is_key_down and the input.keyboard.key event), each further
-- press while the key's modifiers are held moves focus round the layout's
-- order (qs.cycle), Shift going back, and a modifier coming up makes the
-- focused window the master (qs.cycle_end); Escape puts focus back
-- (qs.cycle_cancel). Escape and the Shift keys are bound only while it's
-- under way, so they reach apps otherwise, and a timer binds and unbinds
-- them, as a binding's own call can't change the bindings being matched.
-- Elsewhere, and pressed with no modifier held, it's the swap alone.
local MOD_KEYCODES = { ALT = { 64, 108 }, SUPER = { 133, 134 }, CTRL = { 37, 105 } }
local swap_master = act.swap_master
if qs and type(qs.cycle) == "function" and type(hl.is_key_down) == "function"
        and type(hl.timer) == "function" then
    -- From its keys, as bound: up, the key codes of their modifiers but
    -- Shift, whose coming up ends it; back, each with Shift; escape, each
    -- one's modifiers with Escape.
    local function cycle_keys_now()
        local up, back, escape = {}, {}, {}
        local seen_back, seen_escape = {}, {}
        local b = named_by.swap_master
        for _, k in ipairs(b and b.bound or {}) do
            local parts = {}
            for raw in tostring(k):gmatch("[^+]+") do
                local part = raw:match("^%s*(.-)%s*$")
                if part ~= "" then
                    table.insert(parts, part)
                end
            end
            local last = table.remove(parts)
            local shift, held = false, false
            for _, m in ipairs(parts) do
                local name = MOD_ALIAS[m:upper()] or m:upper()
                if name == "SHIFT" then
                    shift = true
                elseif MOD_KEYCODES[name] then
                    held = true
                    for _, code in ipairs(MOD_KEYCODES[name]) do
                        up[code] = true
                    end
                end
            end
            if held and last then
                local mods = table.concat(parts, " + ")
                if not shift then
                    local bk = mods .. " + SHIFT + " .. last
                    local bid = key_id(bk)
                    if not seen_back[bid] then
                        seen_back[bid] = true
                        table.insert(back, bk)
                    end
                end
                local ek = mods .. " + escape"
                local eid = key_id(ek)
                if not seen_escape[eid] then
                    seen_escape[eid] = true
                    table.insert(escape, ek)
                end
            end
        end
        return { up = up, back = back, escape = escape }
    end
    -- Whether another binding has k, which it then leaves be
    local function taken(k)
        local id = key_id(k)
        if fixed_keys[id] or (local_keys and local_keys[id]) then
            return true
        end
        for _, nb in ipairs(named_binds) do
            for _, bk in ipairs(nb.bound) do
                if key_id(bk) == id then
                    return true
                end
            end
        end
        return false
    end
    local keys -- cycle_keys_now() as it began
    local extra = {} -- the keys bound while it's under way
    local gen = 0 -- which one it is, so a late timer binds nothing
    local function later(fn)
        hl.timer(fn, { timeout = 1, type = "oneshot" })
    end
    local function unbind_extra()
        gen = gen + 1
        local list = extra
        extra = {}
        if #list > 0 then
            later(function()
                for _, k in ipairs(list) do
                    hl.unbind(k)
                end
            end)
        end
    end
    local function held()
        for code in pairs(keys and keys.up or {}) do
            local ok, down = pcall(hl.is_key_down, code)
            if ok and down then
                return true
            end
        end
        return false
    end
    local press
    press = function(dir)
        if qs.cycling() and not held() then
            -- Its modifiers came up unheard: that ends it first.
            qs.cycle_end()
            unbind_extra()
        end
        if qs.cycling() then
            qs.cycle(dir)
            return
        end
        keys = cycle_keys_now()
        if not held() then
            qs.swap_with_master()
            return
        end
        qs.cycle(dir)
        local mine = gen
        later(function()
            if mine ~= gen or not qs.cycling() then
                return
            end
            for _, k in ipairs(keys.back) do
                if not taken(k) then
                    hl.bind(k, function() press(-1) end, does("Back a window, choosing the master"))
                    table.insert(extra, k)
                end
            end
            for _, k in ipairs(keys.escape) do
                if not taken(k) then
                    hl.bind(k, function()
                        qs.cycle_cancel()
                        unbind_extra()
                    end, does("Stop choosing the master"))
                    table.insert(extra, k)
                end
            end
        end)
    end
    -- From 0.56 with hl.is_key_down; a failure leaves the swap alone.
    local heard, err = pcall(hl.on, "input.keyboard.key", function(code, _, state)
        if state == 0 and qs.cycling() and keys and keys.up[code] then
            qs.cycle_end()
            unbind_extra()
        end
    end)
    if heard then
        swap_master = function()
            press(1)
        end
    else
        notify_error("Alt+Tab can't wait for Alt to come up, so it swaps at once: " .. tostring(err))
    end
end
bind("swap_master", "ALT + Tab", swap_master, does("Swap with the master"))
bind("focus_down", key("J"), act.focus_next, does("Focus down the stack"))
bind("focus_up", key("K"), act.focus_prev, does("Focus up the stack"))
bind("move_down", key("SHIFT + J"), act.move_next, does("Move down the stack"))
bind("move_up", key("SHIFT + K"), act.move_prev, does("Move up the stack"))

-- One window big: maximize keeps the bar, fullscreen covers it, and each
-- key toggles its own. Restore undoes either, with no key by default.
-- Unset is a no-op for a mode that isn't on.
bind("maximize", key("X"), hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" }), does("Maximize"))
bind("fullscreen", key("SHIFT + X"), hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" }), does("Fullscreen"))
bind("restore", {}, function()
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "unset" }))
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "unset" }))
end, does("Restore"))

-- Floating.
-- Super+Shift+F and Super+Insert toggle floating. When the toggle leaves
-- the window floating, they tell tide's shell
-- (custom>>tide-floated>>ADDRESS), which asks whether to always float its
-- app (tide SPEC.md §6.4). Hyprland's own changefloatingmode can't say
-- that: a Super+drag floats a tiled window for the drag alone, and tide's
-- shell floats windows a new rule covers.
local function toggle_float()
    hl.dispatch(hl.dsp.window.float({ action = "toggle" }))
    local w = query("couldn't see whether the window floats now", hl.get_active_window)
    if w and w.floating and w.address then
        hl.dispatch(hl.dsp.event("tide-floated>>" .. w.address))
    end
end
bind("float", { key("SHIFT + F"), key("Insert") }, toggle_float, does("Float or tile"))
-- Super+Alt+F: a floating rule for this window (tide SPEC.md §6.4): tide's
-- shell opens its Floating settings with a rule filled in for the focused
-- window, to trim and add; without the shell, a notification says why
-- nothing opened.
bind("floating_rule", key("ALT + F"), exec("qs -c tide ipc call floating remember || notify-send -a tide 'No floating rules' "
    .. "'Super+Alt+F opens the floating rules in the tide shell, which is not running.'"), does("Floating rule for this window"))
fixed(key("mouse:272"), hl.dsp.window.drag(), does("Move the window", { mouse = true }))
fixed(key("mouse:273"), hl.dsp.window.resize(), does("Resize the window", { mouse = true }))
-- Drag the master/stack edge with no key held (tide SPEC.md §6.6). The
-- press is the layout's only on an edge; anywhere else it goes on to the
-- window. The release ignores modifiers and the lock, so a drag always
-- ends. An older layout without these just doesn't get them.
if qs and type(qs.drag_press) == "function" and type(qs.drag_release) == "function" then
    fixed("mouse:272", qs.drag_press, does("Drag the master's edge"))
    fixed("mouse:272", qs.drag_release, does("End an edge drag", {
        release = true, non_consuming = true, ignore_mods = true, locked = true,
    }))
end
-- There are no title bars to double-click, so Super+middle-click toggles
-- maximize, and a second click puts the window back in its tile. It acts on
-- the focused window, which focus-follows-mouse makes the one under the
-- pointer.
fixed(key("mouse:274"), hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" }), does("Maximize"))

-- tide's Keyboard shortcuts record a binding's new keys in this submap,
-- where no other binding takes them (tide SPEC.md §16). Esc leaves it,
-- which tide takes as a cancel; it's also the way out should tide go away
-- mid-recording. Hyprland enters only a submap with a binding in it.
hl.define_submap("tide-keys", function()
    hl.bind("escape", hl.dsp.submap("reset"), does("Stop recording a shortcut"))
end)

-- The workspace a Hyprland workspace's name is a part of: NAME@OUT is
-- NAME's part on OUT (tide SPEC.md §6.5, Monitors).
local function plain(name)
    if span and type(name) == "string" then
        return span.split(name) or name
    end
    return name
end

-- The monitors on, by name, in Hyprland's order.
local function outputs()
    local out = {}
    for _, m in ipairs(query("couldn't list the monitors", hl.get_monitors) or {}) do
        if m.name then
            table.insert(out, m.name)
        end
    end
    return out
end

-- The main monitor: the one showing the parts with plain names, which is
-- where home is. Hyprland moves home to another monitor when its own goes.
local function main_output()
    for _, ws in ipairs(query("couldn't list the workspaces", hl.get_workspaces) or {}) do
        if ws.name == conf_workspaces.home() and ws.monitor and ws.monitor.name then
            return ws.monitor.name
        end
    end
    return conf_workspaces.monitor()
end

local function focused_output()
    local m = query("couldn't read the focused monitor", hl.get_active_monitor)
    return m and m.name
end

-- Hyprland selector for a regular workspace part currently displaying
-- `part_name`: Hyprland 0.57 keeps a renamed workspace's original
-- addressable_name while `name:...` matches addressable_name alone, so look
-- up an existing workspace by display name first (preferring one with
-- windows if duplicated) before falling back to `name:<part_name>`.
local function workspace_selector(part_name)
    local listed = query("couldn't list the workspaces", hl.get_workspaces) or {}
    local found
    for _, ws in ipairs(listed) do
        if ws.name == part_name and ws.special ~= true then
            local wins = type(ws.windows) == "number" and ws.windows or 0
            local found_wins = found and (type(found.windows) == "number" and found.windows or 0) or 0
            if not found or (wins > 0 and found_wins == 0) then
                found = ws
            end
        end
    end
    if found and type(found.addressable_name) == "string" and found.addressable_name ~= "" and found.addressable_name ~= part_name then
        if type(found.id) == "number" and found.id > 0 then
            return tostring(found.id)
        end
        return "name:" .. found.addressable_name
    end
    return "name:" .. part_name
end

-- When a workspace spans more than one monitor now: { outputs, main,
-- focused }, with each part bound to its monitor by a workspace rule, so
-- Hyprland makes it there whatever has focus. A rule is added again when
-- its monitor changes, as the plain parts' does with a new main. Else nil.
local ruled = {}
local function spanning(name)
    if not span then
        return nil
    end
    local outs = outputs()
    if #outs < 2 then
        return nil
    end
    local main, focused = main_output(), focused_output()
    if not main or not focused then
        return nil
    end
    for _, rule in ipairs(span.rules(name, outs, main)) do
        local part = rule.workspace:gsub("^name:", "")
        local selector = workspace_selector(part)
        if ruled[selector] ~= rule.monitor then
            hl.workspace_rule({ workspace = selector, monitor = rule.monitor })
            ruled[selector] = rule.monitor
        end
    end
    return { outputs = outs, main = main, focused = focused }
end

-- Where a Hyprland workspace comes in the order they were made, as tide's
-- bar has it (shell/lib/workspaces.mjs's madeOrder): a numbered one's ID,
-- or a named one's before Hyprland 0.57, which gives each new named one a
-- lower ID. From 0.57 a named workspace has no ID, so it's minus its place
-- in Hyprland's list, which keeps them in the order they were made. `i` is
-- that place, from 1.
local function made_order(ws, i)
    if type(ws.id) == "number" then
        return ws.id
    end
    return -i
end

-- Workspaces by name (tide SPEC.md §6.5, §6.6). The bar's order is the
-- standing workspaces, home first, then the rest in the order they were
-- made (made_order), then numbered ones, as tide's bar has it
-- (shell/lib/workspaces.mjs's workspaceOrder). A standing one is in the
-- order whether it's made yet or not, and going there makes it.
local function bar_order()
    local listed = query("couldn't list the workspaces", hl.get_workspaces) or {}
    -- Each monitor's part of a workspace is listed once, as the workspace,
    -- at the place of its part made first (the highest order).
    local real, seen = {}, {}
    for i, ws in ipairs(listed) do
        local name = plain(ws.name or "")
        local order = made_order(ws, i)
        if name ~= "" and not name:find("^special:") then
            local w = seen[name]
            if not w then
                w = { order = order, name = name }
                seen[name] = w
                table.insert(real, w)
            elseif order > w.order then
                w.order = order
            end
        end
    end
    local taken, out = {}, {}
    for _, name in ipairs(conf_workspaces.standing()) do
        local found
        for _, exact in ipairs({ true, false }) do
            for _, w in ipairs(real) do
                if not found and not taken[w] and (exact and w.name == name or not exact and w.name:lower() == name:lower()) then
                    found = w
                end
            end
        end
        if found then
            taken[found] = true
        end
        table.insert(out, found and found.name or name)
    end
    local named, numbered = {}, {}
    for _, w in ipairs(real) do
        if not taken[w] then
            table.insert(w.order < 0 and named or numbered, w)
        end
    end
    table.sort(named, function(a, b) return a.order > b.order end)
    table.sort(numbered, function(a, b) return a.order < b.order end)
    for _, list in ipairs({ named, numbered }) do
        for _, w in ipairs(list) do
            table.insert(out, w.name)
        end
    end
    return out
end

-- Whether a workspace named `name` is there to go back to: made now, or
-- standing, which is always on the bar and made by going there.
local function still_there(name)
    for _, s in ipairs(conf_workspaces.standing()) do
        if s:lower() == name:lower() then
            return true
        end
    end
    for _, ws in ipairs(query("couldn't list the workspaces", hl.get_workspaces) or {}) do
        if plain(ws.name) == name then
            return true
        end
    end
    return false
end

local function active_name()
    local ws = query("couldn't read the active workspace", hl.get_active_workspace)
    local name = ws and ws.name
    if type(name) ~= "string" or name == "" or name:find("^special:") then
        return nil
    end
    return plain(name)
end

-- Why tide changed workspace or moved a window to one (tide SPEC.md §5.4,
-- Reporting a bug): one line each in Hyprland's log, which is the
-- journal's, starting `tide why:`, for `tide report-bug`. The focus guard
-- writes its own (focus.lua).
local function why(what, cause)
    print("tide why: " .. what .. ": " .. cause)
end

-- Goes to workspace `name`: on every monitor at once when it spans more
-- than one, the focused monitor's part last so focus stays on it. `cause`
-- says why, in the log; nil for a step of a move that said so already.
local function go(name, cause)
    if cause then
        why("go to workspace " .. name, cause)
    end
    local s = spanning(name)
    if not s then
        hl.dispatch(hl.dsp.focus({ workspace = workspace_selector(name) }))
        return
    end
    for _, step in ipairs(span.switch(name, s.outputs, s.main, s.focused)) do
        local part = step.workspace:gsub("^name:", "")
        hl.dispatch(hl.dsp.focus({ workspace = workspace_selector(part) }))
    end
end

-- Moves the window at `address` (0x… hex) to workspace `name`, into its
-- part on the window's own monitor; with follow, goes there too, on every
-- monitor, and focuses the window. Without span.lua or with one monitor,
-- it's Hyprland's own move.
local function move_window(address, name, follow, cause)
    if cause then
        why("move " .. address .. " to workspace " .. name .. (follow and ", following it" or ""), cause)
    end
    local selector = "address:" .. address
    local s = spanning(name)
    if not s then
        hl.dispatch(hl.dsp.window.move({ workspace = workspace_selector(name), follow = follow, window = selector }))
        return
    end
    local w = query("couldn't read the window to move", function() return hl.get_window(selector) end)
    local output = (w and w.monitor and w.monitor.name) or s.focused
    hl.dispatch(hl.dsp.window.move({ workspace = workspace_selector(span.part(name, output, s.main)), follow = false, window = selector }))
    if follow then
        go(name)
        hl.dispatch(hl.dsp.focus({ window = selector }))
    end
end

-- Moves the focused window to workspace `name`, as move_window does; with
-- one monitor, Hyprland's own move of the focused window.
local function send(name, follow, cause)
    why("move the focused window to workspace " .. name .. (follow and ", following it" or ""), cause)
    if not spanning(name) then
        hl.dispatch(hl.dsp.window.move({ workspace = workspace_selector(name), follow = follow }))
        return
    end
    local w = query("couldn't read the focused window", hl.get_active_window)
    if w and w.address then
        move_window(w.address, name, follow)
    end
end

-- Each window's monitor, by address, for the session (tide SPEC.md §6.5,
-- Monitors): where it goes back to when that monitor comes back after
-- going away. A window's monitor is the one its part is meant for, noted
-- as it opens and each time it moves to a workspace, the moves the handoff
-- makes itself apart. Hyprland moving whole workspaces to another monitor
-- moves no window, so it changes nothing here.
local homes = {}
local handing_off = false

-- A config reload starts a fresh Lua state, so the windows' monitors are
-- also kept in a file in this Hyprland instance's runtime directory, as the
-- lid's state is: a reload while a monitor is away still knows where its
-- windows go back to. One "ADDRESS OUTPUT" per line.
local homes_file
do
    local dir = os.getenv("XDG_RUNTIME_DIR")
    local sig = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
    if dir and dir ~= "" and sig and sig ~= "" then
        homes_file = dir .. "/hypr/" .. sig .. "/tide-homes"
    end
end

if homes_file then
    local f = io.open(homes_file)
    if f then
        for line in f:lines() do
            local address, output = line:match("^(0x%x+) (%S+)$")
            if address then
                homes[address] = output
            end
        end
        f:close()
    end
end

-- Written beside the file and renamed over it, so a reload only reads a
-- whole one. Not fatal: only a reload while a monitor is away loses it.
local function save_homes()
    if not homes_file then
        return
    end
    local lines = {}
    for address, output in pairs(homes) do
        table.insert(lines, address .. " " .. output)
    end
    table.sort(lines)
    local tmp = homes_file .. ".tmp"
    local f, err = io.open(tmp, "w")
    local ok = f ~= nil
    if f then
        ok, err = f:write(table.concat(lines, "\n"), "\n")
        local closed, close_err = f:close()
        if ok and not closed then
            ok, err = false, close_err
        end
    end
    if ok then
        ok, err = os.rename(tmp, homes_file)
    end
    if not ok then
        os.remove(tmp)
        notify_error("monitor handoff: couldn't save the windows' monitors: " .. tostring(err))
    end
end

local function note_window(w, ws)
    -- An older span.lua, from before the handoff, has no output_of.
    if not (span and type(span.output_of) == "function") or handing_off or not (w and w.address) then
        return
    end
    local name = (ws and ws.name) or (w.workspace and w.workspace.name)
    local main = main_output()
    local output = main and type(name) == "string" and span.output_of(name, main)
    if not output then
        return
    end
    for _, o in ipairs(outputs()) do
        if o == output then
            if homes[w.address] ~= output then
                homes[w.address] = output
                save_homes()
            end
            return
        end
    end
end
hl.on("window.open", function(w) note_window(w) end)
hl.on("window.move_to_workspace", function(w, ws) note_window(w, ws) end)
hl.on("window.close", function(w)
    if w and w.address and homes[w.address] then
        homes[w.address] = nil
        save_homes()
    end
end)

-- After a monitor goes away (`gone`, its name) or comes back: each window
-- to its workspace's part on its own monitor, or on the main monitor while
-- its own isn't there (span.handoff). Hyprland has moved the workspaces by
-- the time either event fires (CMonitor::onDisconnect, onConnect), and the
-- lid's handler, added before this one, has moved the panel's back.
local function handoff(gone)
    if not (span and type(span.handoff) == "function" and type(span.output_of) == "function") then
        return
    end
    local outs = {}
    for _, o in ipairs(outputs()) do
        if o ~= gone then
            table.insert(outs, o)
        end
    end
    local main = main_output()
    if #outs == 0 or not main then
        return
    end
    local windows = {}
    for _, w in ipairs(query("couldn't list the windows for the monitor handoff", hl.get_windows) or {}) do
        if w.address and w.workspace and type(w.workspace.name) == "string" then
            table.insert(windows, { address = w.address, workspace = w.workspace.name })
        end
    end
    local moves = span.handoff(homes, windows, outs, main)
    save_homes() -- the handoff notes windows it hadn't seen
    handing_off = true
    local ok, err = pcall(function()
        for _, m in ipairs(moves) do
            local target = m.workspace:gsub("^name:", "")
            local name = span.split(target)
            if name then
                spanning(name) -- binds the part to its monitor before it's made
            end
            why("move " .. m.address .. " to workspace " .. target, "a monitor went or came back")
            hl.dispatch(hl.dsp.window.move({ workspace = workspace_selector(target), follow = false, window = "address:" .. m.address }))
        end
    end)
    handing_off = false
    if not ok then
        notify_error("monitor handoff: couldn't move the windows to their monitors: " .. tostring(err))
    end
end

-- The workspaces with a window on them, by name: a monitor's part counts
-- for its workspace, and a special one, such as a minimized window's
-- (tide SPEC.md §6.7), for none.
local function with_windows()
    local out = {}
    for _, w in ipairs(query("couldn't list the windows", hl.get_windows) or {}) do
        local name = w.workspace and w.workspace.name
        if type(name) == "string" and name ~= "" and not name:find("^special:") then
            out[plain(name)] = true
        end
    end
    return out
end

-- Super+PgUp/PgDn: the previous or next workspace in the bar's order that
-- has a window, wrapping from the last to home and back, so an empty one is
-- never a stop; with none, it stays. With move_window (Super+Shift), the
-- focused window moves to the very next, empty or not, and focus follows.
local function step_workspace(delta, move_window, binding)
    local cause = "the " .. binding .. " key"
    return function()
        local name = active_name()
        if not name then
            return -- a special workspace, or none, has no neighbors
        end
        local order = bar_order()
        local at
        for i, n in ipairs(order) do
            if n == name then
                at = i
            end
        end
        if not at then
            return
        end
        local has = not move_window and with_windows() or nil
        local target
        for k = 1, #order - 1 do
            local n = order[(at - 1 + delta * k) % #order + 1]
            if not has or has[n] then
                target = n
                break
            end
        end
        if not target or target == name then
            return
        end
        if move_window then
            send(target, true, cause)
        else
            go(target, cause)
        end
    end
end
bind("previous_workspace", key("Page_Up"), step_workspace(-1, false, "previous_workspace"), does("Previous workspace"))
bind("next_workspace", key("Page_Down"), step_workspace(1, false, "next_workspace"), does("Next workspace"))
bind("move_to_previous_workspace", key("SHIFT + Page_Up"), step_workspace(-1, true, "move_to_previous_workspace"), does("Move the window to the previous workspace"))
bind("move_to_next_workspace", key("SHIFT + Page_Down"), step_workspace(1, true, "move_to_next_workspace"), does("Move the window to the next workspace"))
-- The arrows are windows, across monitors, as in tide for macOS (above).
bind("focus_left", key("Left"), side.focus_left, does("Focus the window to the left"))
bind("focus_right", key("Right"), side.focus_right, does("Focus the window to the right"))
bind("focus_above", key("Up"), side.focus_above, does("Focus the window above"))
bind("focus_below", key("Down"), side.focus_below, does("Focus the window below"))
bind("move_left", key("SHIFT + Left"), side.move_left, does("Move the window left"))
bind("move_right", key("SHIFT + Right"), side.move_right, does("Move the window right"))
bind("move_above", key("SHIFT + Up"), side.move_above, does("Move the window up"))
bind("move_below", key("SHIFT + Down"), side.move_below, does("Move the window down"))

-- Super+1…9: the Nth workspace in the bar's order, so Super+1 is home, as
-- Super+Home is. Super+Shift+1…9 sends the focused window there and stays,
-- as KDE does. Past the last workspace, nothing. Super+0 (n = 0) is the
-- last workspace on the bar, and Super+Shift+0 sends the window there.
local function nth_workspace(n, send_window)
    local cause = "the Super+" .. (send_window and "Shift+" or "") .. n .. " key"
    return function()
        local order = bar_order()
        local target = order[n == 0 and #order or n]
        if not target then
            return
        end
        if send_window then
            send(target, false, cause)
        else
            go(target, cause)
        end
    end
end
for n = 1, 9 do
    fixed(key(tostring(n)), nth_workspace(n, false), does("Workspace " .. n .. " on the bar"))
    fixed(key("SHIFT + " .. n), nth_workspace(n, true), does("Send the window to workspace " .. n .. " on the bar"))
end
fixed(key("0"), nth_workspace(0, false), does("The last workspace on the bar"))
fixed(key("SHIFT + 0"), nth_workspace(0, true), does("Send the window to the last workspace on the bar"))

-- The workspaces other than home, the one used last first, for Super+Tab
-- and Super+End. Kept from Hyprland's workspace.active, so a config reload
-- starts it afresh.
local workspace_history = {}
hl.on("workspace.active", function(ws)
    local name = plain(ws and ws.name)
    if type(name) ~= "string" or name == "" or name:find("^special:") or name == conf_workspaces.home() then
        return
    end
    for i = #workspace_history, 1, -1 do
        if workspace_history[i] == name then
            table.remove(workspace_history, i)
        end
    end
    table.insert(workspace_history, 1, name)
    while #workspace_history > 50 do
        table.remove(workspace_history)
    end
end)

-- The workspace used last other than home and `except`, still there.
-- Home is left out here as well as when recording: a reload of the
-- workspace settings can name a workspace already in the history home.
local function last_used(except)
    local home_name = conf_workspaces.home()
    for _, name in ipairs(workspace_history) do
        if name ~= except and name ~= home_name and still_there(name) then
            return name
        end
    end
    return nil
end

-- Super+Tab: from any other workspace to home, and from home back to the
-- last other one, so presses toggle. From home with none, nothing.
bind("home_or_back", key("Tab"), function()
    local here, home_name = active_name(), conf_workspaces.home()
    if here ~= home_name then
        go(home_name, "the home_or_back key, away from home")
        return
    end
    local back = last_used(nil)
    if back then
        go(back, "the home_or_back key, from home to the last workspace used")
    end
end, does("Home, or back to the last workspace"))
bind("home", key("Home"), function()
    go(conf_workspaces.home(), "the home key")
end, does("Home workspace"))
-- Super+End: the last workspace other than home and this one; from home,
-- where Super+Tab goes. So presses toggle between two, never home.
bind("last_other_workspace", key("End"), function()
    local here = active_name()
    local back = last_used(here)
    if back then
        go(back, "the last_other_workspace key")
    end
end, does("The last workspace other than home"))

-- Super+Return: tide's name prompt (tide SPEC.md §6.5), to go to the
-- workspace named, moving no window, so it works with none focused.
-- Super+Shift+Return: the same prompt for the focused window, which moves
-- it there. Both need tide's shell; a notification says so when there's
-- none.
bind("go_to_workspace", key("Return"), exec("qs -c tide ipc call prompt go || notify-send -a tide 'No name prompt' "
    .. "'Super+Return goes to a workspace through the name prompt in the tide shell, which is not running.'"),
    does("Go to a workspace"))
bind("move_to_workspace", key("SHIFT + Return"), exec("qs -c tide ipc call prompt move || notify-send -a tide 'No name prompt' "
    .. "'Super+Shift+Return moves a window through the name prompt in the tide shell, which is not running.'"),
    does("Move the window to a workspace"))

-- The windows wanting attention (§14): tide's switcher on its Attention
-- tab, every marked window, the latest first (tide SPEC.md §8.1, §14.3).
-- Without tide's shell there's no list, so a notification says so, and the
-- urgent window, or the last one, comes up instead.
--
-- Not `urgent_or_last`: in 0.56 its "last" reads the focus history from the
-- oldest end, so pressing it again walked through every window. `last`
-- reads it from the newest.
local function attention_without_shell()
    local urgent = query("Super+A: couldn't look for an urgent window", function()
        local w = hl.get_urgent_window()
        return w and w.address
    end)
    if urgent then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. urgent }))
    else
        hl.dispatch(hl.dsp.focus({ last = true }))
    end
end
bind("attention", key("A"), exec("qs -c tide ipc call switcher toggle attention || { "
    .. "notify-send -a tide 'No Attention tab' 'Super+A lists the windows that want attention in the tide shell, which is not running.'; "
    .. "hyprctl eval 'conf_attention.without_shell()'; }"),
    does("The windows that want attention"))

-- The next window wanting attention (tide SPEC.md §14.3), with no key by
-- default: tide's Keyboard shortcuts or tide-keys.lua give it one. A press
-- goes to the Attention tab's top row, as Enter there does, clearing its
-- mark, so the next press goes to the next one; with none, nothing. The
-- shell does it from its list; without the shell, the focus guard from the
-- same list (tide_focus.set_order), or in a plain login, where there's no
-- guard, the urgent window.
local function next_attention_without_shell()
    local guard = rawget(_G, "tide_focus")
    if type(guard) == "table" and type(guard.next_attention) == "function" then
        guard.next_attention()
        return
    end
    local urgent = query("next_attention: couldn't look for an urgent window", function()
        local w = hl.get_urgent_window()
        return w and w.address
    end)
    if urgent then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. urgent }))
    end
end
_G.conf_attention = { without_shell = attention_without_shell, next_without_shell = next_attention_without_shell }
bind("next_attention", {}, exec("qs -c tide ipc call attention next || hyprctl eval 'conf_attention.next_without_shell()'"),
    does("Go to the next window wanting attention"))

-- Screenshots to the clipboard as PNG: the screen, the focused window
-- (Alt), or a region (Shift or Super). The `screenshot` option's command
-- takes --window and --region; without one, grim and slurp take them, and a
-- notification says if one fails. Esc on a region cancels quietly.
if opts.screenshot then
    local screenshot = opts.screenshot
    bind("screenshot", "Print", exec(screenshot), does("Screenshot"))
    bind("screenshot_window", "ALT + Print", exec(screenshot .. " --window"), does("Screenshot of the window"))
    bind("screenshot_region", { "SHIFT + Print", key("Print") }, exec(screenshot .. " --region"), does("Screenshot of a region"))
else
    local failed = " || notify-send -a tide 'No screenshot' 'grim or wl-copy failed.'"
    bind("screenshot", "Print", exec("grim - | wl-copy -t image/png" .. failed), does("Screenshot"))
    bind("screenshot_window", "ALT + Print", exec("grim -g \"$(hyprctl activewindow -j | jq -r '\"\\(.at[0]),\\(.at[1]) \\(.size[0])x\\(.size[1])\"')\" - | wl-copy -t image/png" .. failed),
        does("Screenshot of the window"))
    bind("screenshot_region", { "SHIFT + Print", key("Print") }, exec("g=$(slurp) || exit 0; grim -g \"$g\" - | wl-copy -t image/png" .. failed),
        does("Screenshot of a region"))
end

-- Volume, microphone, brightness and playback keys. These work on the lock
-- screen too; the calculator doesn't, since it opens a window.
local locked = { locked = true }
local locked_repeating = { locked = true, repeating = true }
fixed("XF86AudioRaiseVolume", exec("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), does("Volume up", locked_repeating))
fixed("XF86AudioLowerVolume", exec("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), does("Volume down", locked_repeating))
fixed("XF86AudioMute", exec("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), does("Mute", locked))
fixed("XF86AudioMicMute", exec("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), does("Mute the microphone", locked))
bind("mute_microphone", key("SHIFT + M"), exec("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), does("Mute the microphone", locked))
-- tide's command shows the new level on the shell's OSD. Only a
-- tide from before it (a usage error, 2) or none (127) falls back to
-- brightnessctl alone: any other failure may have changed the level already,
-- so it's passed on as the binding's status instead.
local function brightness(step)
    return exec("tide brightness " .. step .. "; s=$?; "
        .. "if test $s -eq 2 || test $s -eq 127; then brightnessctl set " .. step .. "; else exit $s; fi")
end
fixed("XF86MonBrightnessUp", brightness("5%+"), does("Brightness up", locked_repeating))
fixed("XF86MonBrightnessDown", brightness("5%-"), does("Brightness down", locked_repeating))
fixed("XF86AudioPlay", exec("playerctl play-pause"), does("Play or pause", locked))
fixed("XF86AudioPause", exec("playerctl play-pause"), does("Play or pause", locked))
fixed("XF86AudioNext", exec("playerctl next"), does("Next track", locked))
fixed("XF86AudioPrev", exec("playerctl previous"), does("Previous track", locked))
fixed("XF86Calculator", app("gnome-calculator", "org.gnome.Calculator"), does("Calculator"))

-- Your own keys for the named bindings (tide SPEC.md §16): tide's Keyboard
-- shortcuts write them to tide-keys.lua beside this file as { keys = {
-- terminal = { "SUPER + Return" }, lock = {} } }, a binding's keys in place
-- of its defaults, and none turns it off. It's read as data, as
-- tide-floating.lua is. A file that's wrong is reported and none of it
-- applied; a name this file doesn't have, from a newer tide, is reported and
-- skipped. conf_keys.reload() is how tide applies a change.
local MAX_KEYS_PER_BIND = 8

local function read_tide_keys()
    local path = config_home .. "/hypr/tide-keys.lua"
    local text = read_optional(path, "tide-keys.lua", 64 * 1024)
    if not text then
        return {}, {}
    end
    local function wrong(what)
        notify_error("tide-keys.lua (none of it applied, so every key is its default): " .. what)
        return {}, {}
    end
    local chunk, err = load(text, "@" .. path, "t", {})
    if not chunk then
        return wrong(tostring(err))
    end
    local ok, value = pcall(chunk)
    if not ok then
        return wrong(tostring(value))
    end
    if type(value) ~= "table" then
        return wrong("expected a table, not " .. type(value))
    end
    for k in pairs(value) do
        if k ~= "keys" then
            return wrong("unknown setting " .. tostring(k))
        end
    end
    local given = value.keys or {}
    if type(given) ~= "table" then
        return wrong("keys should be a table of names, not " .. type(given))
    end
    local out, unknown = {}, {}
    for name, list in pairs(given) do
        if type(name) ~= "string" then
            return wrong("keys should be a table of names; " .. tostring(name) .. " isn't one")
        end
        if type(list) ~= "table" then
            return wrong(name .. " should list its keys, not " .. tostring(list))
        end
        local count = 0
        for _ in pairs(list) do
            count = count + 1
        end
        if count > MAX_KEYS_PER_BIND then
            return wrong(name .. " lists " .. count .. " keys, more than " .. MAX_KEYS_PER_BIND)
        end
        for i = 1, count do
            if type(list[i]) ~= "string" or not list[i]:match("%S") then
                return wrong(name .. " should list its keys with no gaps; " .. i .. " is " .. tostring(list[i]))
            end
        end
        if named_by[name] then
            out[name] = list
        else
            table.insert(unknown, name)
        end
    end
    table.sort(unknown)
    return out, unknown
end

-- The keys hyprland.local.lua binds or unbinds, which the named bindings
-- leave to it: a reload of tide's keys never takes them back. "unbound" if
-- it unbound them first, as README.md says to, else "bound". Declared
-- with fixed_keys, for Alt+Tab's keys.
local_keys = {}

-- What tide's Keyboard shortcuts list, beside `hyprctl binds -j`: each named
-- binding's name, what it does, its defaults and its keys now, in this
-- file's order, as JSON in this Hyprland instance's runtime directory.
local keys_file
do
    local dir = os.getenv("XDG_RUNTIME_DIR")
    local sig = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
    if dir and dir ~= "" and sig and sig ~= "" then
        keys_file = dir .. "/hypr/" .. sig .. "/tide-keys.json"
    end
end

local function json_string(v)
    return '"' .. tostring(v):gsub('[%c"\\]', function(c)
        if c == '"' then
            return '\\"'
        elseif c == "\\" then
            return "\\\\"
        end
        return string.format("\\u%04x", c:byte())
    end) .. '"'
end

local function json_list(list)
    local out = {}
    for _, v in ipairs(list) do
        table.insert(out, json_string(v))
    end
    return "[" .. table.concat(out, ",") .. "]"
end

local function save_keys()
    if not keys_file then
        return
    end
    local rows = {}
    for _, b in ipairs(named_binds) do
        table.insert(rows, "{" .. table.concat({
            '"name":' .. json_string(b.name),
            '"does":' .. json_string((b.opts or {}).description or ""),
            '"defaults":' .. json_list(b.defaults),
            '"keys":' .. json_list(b.bound),
        }, ",") .. "}")
    end
    -- Written beside the file and renamed over it, so tide only reads a
    -- whole one.
    local tmp = keys_file .. ".tmp"
    local f, err = io.open(tmp, "w")
    local ok = f ~= nil
    if f then
        ok, err = f:write('{"keys":[', table.concat(rows, ","), "]}\n")
        local closed, close_err = f:close()
        if ok and not closed then
            ok, err = false, close_err
        end
    end
    if ok then
        ok, err = os.rename(tmp, keys_file)
    end
    if not ok then
        os.remove(tmp)
        notify_error("keys: couldn't save the list for tide's Keyboard shortcuts: " .. tostring(err))
    end
end

-- Binds every named binding, to tide-keys.lua's keys or its defaults. A
-- binding given keys there takes them first, so a default that wants the
-- same keys gives them up: the swap tide's page asks about. Two given the
-- same keys, or keys a fixed binding or hyprland.local.lua has, are
-- reported, and the binding goes without them.
local function apply_keys()
    local given, unknown = read_tide_keys()
    local problems = {}
    -- The config got this far, so the rescue keys give way to the real ones.
    for _, k in ipairs(rescue_keys) do
        hl.unbind(k)
    end
    rescue_keys = {}
    for _, b in ipairs(named_binds) do
        for _, k in ipairs(b.bound) do
            hl.unbind(k)
        end
        b.bound = {}
    end
    if #unknown > 0 then
        table.insert(problems, "no binding is called " .. table.concat(unknown, ", "))
    end
    local taken = {}
    local function claim(b, list, mine)
        for _, k in ipairs(list) do
            local id = key_id(k)
            if fixed_keys[id] or local_keys[id] then
                if mine then
                    table.insert(problems, b.name .. " can't have " .. k .. ", which is kept for something else")
                end
            elseif taken[id] then
                if mine then
                    table.insert(problems, b.name .. " can't have " .. k .. ", which " .. taken[id] .. " has")
                end
            else
                local ok, err = pcall(hl.bind, k, b.target, b.opts)
                if ok then
                    taken[id] = b.name
                    table.insert(b.bound, k)
                else
                    table.insert(problems, b.name .. ": couldn't bind " .. k .. ": " .. tostring(err))
                end
            end
        end
    end
    -- Quit, the terminal and the launcher always keep a key, so a session
    -- can always be fixed from and left: turned off, each keeps its
    -- defaults, and that's said.
    for _, name in ipairs({ "quit", "terminal", "launcher" }) do
        if given[name] and #given[name] == 0 then
            given[name] = nil
            table.insert(problems, name .. " can't be turned off, so it keeps its keys")
        end
    end
    for _, b in ipairs(named_binds) do
        if given[b.name] then
            claim(b, given[b.name], true)
        end
    end
    for _, b in ipairs(named_binds) do
        if not given[b.name] then
            claim(b, b.defaults, false)
        end
    end
    if #problems > 0 then
        notify_error("tide-keys.lua: " .. table.concat(problems, "; "))
    end
    save_keys()
end
apply_keys()
_G.conf_keys = { reload = apply_keys }

-- After hyprland.local.lua: a named binding gives up the keys it took, so a
-- reload of tide's keys leaves them to it. One it bound without an unbind
-- first fires both, which is reported, as unbinding it now would take the
-- local file's too.
local function release_local_keys()
    local problems = {}
    for _, b in ipairs(named_binds) do
        local kept = {}
        for _, k in ipairs(b.bound) do
            local how = local_keys[key_id(k)]
            if not how then
                table.insert(kept, k)
            elseif how == "bound" then
                table.insert(problems, k .. " does both " .. b.name .. " and what hyprland.local.lua binds it to; unbind it there first")
            end
        end
        b.bound = kept
    end
    if #problems > 0 then
        notify_error("hyprland.local.lua: " .. table.concat(problems, "; "))
    end
    save_keys()
end

--------------------------------------------------------------------------------
-- LAPTOP LID
--------------------------------------------------------------------------------
-- logind owns suspend (HandleLidSwitch=suspend, HandleLidSwitchDocked=ignore),
-- so this only handles the docked case: closing the lid with an external
-- display turns the panel off, and Hyprland moves its workspaces over.
-- Opening it turns the panel back on and returns those workspaces.
-- closed: whether the lid is shut, as the last switch event said. libinput
-- says so as the session starts with the lid already shut
-- (fallback_interface_sync_initial_state), often before any external
-- monitor has connected, so the panel goes off once one does (below).
local lid = { panel = nil, workspaces = {}, closed = false }

-- A config reload starts a fresh Lua state and clears every monitor rule, so
-- a closed lid is also kept in a file in this Hyprland instance's runtime
-- directory: a reload finds it, a new session doesn't.
local lid_file
do
    local dir = os.getenv("XDG_RUNTIME_DIR")
    local sig = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
    if dir and dir ~= "" and sig and sig ~= "" then
        lid_file = dir .. "/hypr/" .. sig .. "/tide-lid"
    end
end

-- That the lid is shut, docked or not, kept beside it: a reload would
-- otherwise take the lid as open until it next moves, and leave the panel on
-- when a monitor connects. An empty file; there only while the lid is shut.
local lid_closed_file = lid_file and lid_file .. "-closed"

local function mark_lid(closed)
    lid.closed = closed
    if not lid_closed_file then
        return
    end
    if closed then
        local f, err = io.open(lid_closed_file, "w")
        local ok = f ~= nil
        if f then
            ok, err = f:close()
        end
        if not ok then
            -- Not fatal: only a reload before the lid opens loses it.
            notify_error("lid: couldn't note that the lid is shut: " .. tostring(err))
        end
        return
    end
    local ok, err, code = os.remove(lid_closed_file)
    -- ENOENT: the lid was shut before this config, or the note failed.
    if not ok and code ~= 2 then
        notify_error("lid: couldn't clear the note that the lid is shut, so a reload will take it as shut; delete "
            .. lid_closed_file .. ": " .. tostring(err))
    end
end

if lid_closed_file then
    local f = io.open(lid_closed_file)
    if f then
        f:close()
        lid.closed = true
    end
end

local function save_lid()
    if not lid_file then
        return
    end
    local lines = { lid.panel }
    for _, id in ipairs(lid.workspaces) do
        table.insert(lines, tostring(id))
    end
    -- Written beside the real file and renamed over it, so a reload only ever
    -- reads a complete state: a failed write leaves the temporary file, which
    -- nothing reads, never a truncated tide-lid.
    local tmp = lid_file .. ".tmp"
    local f, err = io.open(tmp, "w")
    local ok = f ~= nil
    if f then
        ok, err = f:write(table.concat(lines, "\n"), "\n")
        -- close() flushes, so a full disk often shows up only here.
        local closed, close_err = f:close()
        if ok and not closed then
            ok, err = false, close_err
        end
    end
    if ok then
        ok, err = os.rename(tmp, lid_file)
    end
    if not ok then
        -- Best effort: the temporary file is never read, so leaving it
        -- behind costs nothing but the space.
        os.remove(tmp)
        -- Not fatal: only a reload before the lid opens loses the state.
        notify_error("lid: couldn't save the closed-lid state: " .. tostring(err))
    end
end

local function forget_lid()
    lid.panel = nil
    lid.workspaces = {}
    if lid_file then
        local ok, err, code = os.remove(lid_file)
        -- ENOENT is the usual case: the lid wasn't closed while docked.
        if not ok and code ~= 2 then
            -- A stale file would turn the panel off again on the next reload.
            notify_error("lid: couldn't clear the closed-lid state, so a config reload will turn the panel off; delete "
                .. lid_file .. ": " .. tostring(err))
        end
    end
end

-- The internal panel: $HYPR_INTERNAL_OUTPUT, or the first eDP/LVDS/DSI output.
local function internal_panel(monitors)
    local override = os.getenv("HYPR_INTERNAL_OUTPUT")
    if override and override ~= "" then
        return override
    end
    for _, m in ipairs(monitors) do
        local name = m.name or ""
        if name:match("^eDP") or name:match("^LVDS") or name:match("^DSI") then
            return name
        end
    end
    return nil
end

-- What closing the lid does with no other monitor, as tide's Power page
-- (tide SPEC.md §16) writes it to tide-power.lua beside this file:
-- { lid_close = "suspend" | "lock" | "nothing" }. Suspend, the default, is
-- logind's; for the other two tide holds logind's lid switch, and Lock is
-- done here. Read as data at each close, as tide-appearance.lua is; a bad
-- file is reported and taken as suspend, which logind does anyway.
local LID_ACTIONS = { suspend = true, lock = true, nothing = true }

local function tide_lid_close()
    local path = config_home .. "/hypr/tide-power.lua"
    local text = read_optional(path, "tide-power.lua", 64 * 1024)
    if not text then
        return "suspend"
    end
    local chunk, err = load(text, "@" .. path, "t", {})
    if not chunk then
        notify_error("tide-power.lua (none of it applied): " .. tostring(err))
        return "suspend"
    end
    local ok, value = pcall(chunk)
    if not ok or type(value) ~= "table" then
        notify_error("tide-power.lua (none of it applied): expected a table, not " .. (ok and type(value) or tostring(value)))
        return "suspend"
    end
    for k, v in pairs(value) do
        if k ~= "lid_close" then
            notify_error("tide-power.lua: unknown setting " .. tostring(k))
        elseif not LID_ACTIONS[v] then
            notify_error("tide-power.lua: lid_close should be suspend, lock or nothing, not " .. tostring(v))
            return "suspend"
        end
    end
    return value.lid_close or "suspend"
end

-- Turns the internal panel off, with its workspaces noted for when it's
-- back, when another monitor is on. Returns whether there's another.
local function panel_off()
    local monitors = hl.get_monitors()
    local panel = internal_panel(monitors)
    if not panel then
        return true
    end
    local external = false
    for _, m in ipairs(monitors) do
        if m.name ~= panel then
            external = true
        end
    end
    if not external then
        return false
    end
    lid.panel = panel
    lid.workspaces = {}
    for _, ws in ipairs(hl.get_workspaces()) do
        local m = ws.monitor
        if m and m.name == panel and type(ws.id) == "number" and ws.id > 0 then
            table.insert(lid.workspaces, ws.id)
        end
    end
    save_lid()
    hl.monitor({ output = panel, disabled = true })
    return true
end

local function lid_close()
    mark_lid(true)
    -- Undocked: leave the panel alone. logind suspends and hypridle locks,
    -- unless tide's Power page says Lock, which locks here, or Do nothing.
    if not panel_off() and tide_lid_close() == "lock" then
        hl.dispatch(exec(lock))
    end
end

-- A monitor that connects while the lid is shut, as one does at a login
-- with the lid already closed, or docking a closed laptop: the panel goes
-- off, as if the lid had closed then. Nothing locks. The panel itself
-- connecting counts too: at a login the external monitor may come first.
hl.on("monitor.added", function()
    if lid.closed and not lid.panel then
        panel_off()
    end
end)

local function lid_open()
    mark_lid(false)
    local panel = lid.panel
    if not panel then
        -- No record of a close (it predates this config, or the state file
        -- couldn't be written): turn on an internal panel that is off.
        local all = hl.get_monitors({ all = true })
        local candidate = internal_panel(all)
        local listed = false
        for _, m in ipairs(all) do
            if m.name == candidate then
                listed = true
                if m.enabled == false then
                    panel = candidate
                end
            end
        end
        -- Hyprland 0.56.2 lists only the monitors that are on, whatever it's
        -- passed, so a panel off is never listed. Named by
        -- $HYPR_INTERNAL_OUTPUT, it needs no listing: missing means off.
        local override = os.getenv("HYPR_INTERNAL_OUTPUT")
        if not listed and override and override ~= "" then
            panel = candidate
        end
        lid.panel = panel
        if not panel then
            return
        end
    end
    -- The rule applies on Hyprland's next refresh; the workspaces go back
    -- once the panel shows up as a monitor again (monitor.added below). A
    -- rule for an output that has one starts from that one's fields
    -- (Hyprland 0.56's hlMonitor), so it has to undo lid_close's disabled.
    -- It takes the catch-all's settings, the local file's if it has one,
    -- since naming the panel means the catch-all no longer applies to it.
    local rule = copy_rule(default_monitor, panel)
    rule.disabled = false
    hl.monitor(rule)
    -- And it would win over tide's and the local file's rules for the panel.
    restack_monitors(nil, nil)
end

-- After a reload with the lid still closed, keep the panel off. The file is
-- one output name, then one workspace id per line; anything else is dropped.
if lid_file then
    local text = read_optional(lid_file, "lid", 4096)
    if text then
        local lines = {}
        for line in text:gmatch("[^\n]+") do
            table.insert(lines, line)
        end
        local panel = lines[1]
        local valid = panel ~= nil and panel:match("^[%w%-_.]+$") ~= nil
        local workspaces = {}
        for i = 2, #lines do
            local id = lines[i]:match("^%d+$") and tonumber(lines[i])
            if not id then
                valid = false
            end
            table.insert(workspaces, id)
        end
        if valid then
            lid.panel = panel
            lid.workspaces = workspaces
            hl.monitor({ output = panel, disabled = true })
        else
            notify_error("lid: ignoring a malformed closed-lid state in " .. lid_file)
            forget_lid()
        end
    end
end

hl.on("monitor.added", function(m)
    -- With the lid shut, the panel connecting is its first arrival, which
    -- the handler above has just turned off: keep the state for the open.
    if lid.closed or not lid.panel or m.name ~= lid.panel then
        return
    end
    for _, id in ipairs(lid.workspaces) do
        hl.dispatch(hl.dsp.workspace.move({ workspace = id, monitor = lid.panel }))
    end
    forget_lid()
end)

-- The windows' handoff between monitors (tide SPEC.md §6.5), after the
-- lid's handler above has moved the panel's workspaces back, since
-- handlers run in the order they were added.
hl.on("monitor.removed", function(m) handoff(m and m.name) end)
hl.on("monitor.added", function() handoff(nil) end)

hl.bind("switch:on:Lid Switch", lid_close, does("Lid closed", locked))
hl.bind("switch:off:Lid Switch", lid_open, does("Lid opened", locked))

--------------------------------------------------------------------------------
-- WINDOW RULES (tide SPEC.md §6.2 and §6.4)
--------------------------------------------------------------------------------
-- Dialogs float, centered. Hyprland floats most on its own (parented, fixed
-- size); these catch the rest.
local dialogs = {
    { name = "float-modal", match = { modal = true } },
    { name = "float-pavucontrol", match = { class = "^(org\\.pulseaudio\\.)?pavucontrol$" } },
    { name = "float-nm-connection-editor", match = { class = "^nm-connection-editor$" } },
    { name = "float-blueman-manager", match = { class = "^blueman-manager$" } },
    { name = "float-portal-file-chooser", match = { class = "^xdg-desktop-portal-(gtk|gnome|kde)$" } },
    { name = "float-file-dialog-title", match = { title = "^(Open File|Open Files|Save File|Save As)(…|\\.\\.\\.)?$" } },
    -- No app ID and no title when it opens: not an app's main window.
    -- Chrome's own notification popups open this way, as parentless
    -- toplevels, when it found no notification server as it started.
    { name = "float-unnamed", match = { class = "^$", title = "^$" } },
}
for _, rule in ipairs(dialogs) do
    rule.float = true
    rule.center = true
    hl.window_rule(rule)
end

-- Your own rules float more (tide SPEC.md §6.4, §16), adding to the dialogs
-- above: tide's Floating page writes them to tide-floating.lua beside this
-- file as { rules = { { class = "(?i)org\\.gnome\\.Calculator", title =
-- ".*" }, ... } }, each a whole-text pattern Hyprland matches. It's read
-- as data, as tide-workspaces.lua is, and a file that's wrong is reported
-- and none of it applied. conf_floating.reload() is how tide applies a
-- change.
-- The most rules there can be, as tide's MAX_RULES, so a reload can turn
-- off the ones a shorter list no longer needs (Hyprland can't drop a rule).
local MAX_FLOAT_RULES = 64

local function read_tide_floating()
    local path = config_home .. "/hypr/tide-floating.lua"
    local text = read_optional(path, "tide-floating.lua", 64 * 1024)
    if not text then
        return {}
    end
    local function wrong(what)
        notify_error("tide-floating.lua (none of it applied, so only dialogs float): " .. what)
        return {}
    end
    local chunk, err = load(text, "@" .. path, "t", {})
    if not chunk then
        return wrong(tostring(err))
    end
    local ok, value = pcall(chunk)
    if not ok then
        return wrong(tostring(value))
    end
    if type(value) ~= "table" then
        return wrong("expected a table, not " .. type(value))
    end
    for k in pairs(value) do
        if k ~= "rules" then
            return wrong("unknown setting " .. tostring(k))
        end
    end
    local rules = value.rules or {}
    if type(rules) ~= "table" then
        return wrong("rules should be a list, not " .. type(rules))
    end
    local count = 0
    for _ in pairs(rules) do
        count = count + 1
    end
    if count > MAX_FLOAT_RULES then
        return wrong("rules lists " .. count .. ", more than " .. MAX_FLOAT_RULES)
    end
    for i = 1, count do
        local r = rules[i]
        if type(r) ~= "table" then
            return wrong("rules should list { class, title } with no gaps; " .. i .. " is " .. tostring(r))
        end
        for k, v in pairs(r) do
            if k ~= "class" and k ~= "title" then
                return wrong("rule " .. i .. " has an unknown field " .. tostring(k))
            end
            if type(v) ~= "string" or v == "" then
                return wrong("rule " .. i .. "'s " .. k .. " should be a pattern, not " .. tostring(v))
            end
        end
        if not r.class or not r.title then
            return wrong("rule " .. i .. " needs both a class and a title pattern")
        end
    end
    return rules
end

-- count: how many tide-float-N rules are on; made: the names Hyprland has.
-- Hyprland 0.56.2 merges a rule given a name it has into that one
-- (hlWindowRule): each match given replaces the old, one not given stays,
-- and each effect is added again. So both matches are given every time,
-- and float only once per name.
local tide_floating = { count = 0, made = {} }

local function apply_tide_floating()
    local rules = read_tide_floating()
    for i, r in ipairs(rules) do
        local name = "tide-float-" .. i
        local rule = { name = name, enabled = true, match = { class = r.class, title = r.title } }
        if not tide_floating.made[name] then
            rule.float = true
            tide_floating.made[name] = true
        end
        hl.window_rule(rule)
    end
    for i = #rules + 1, tide_floating.count do
        hl.window_rule({ name = "tide-float-" .. i, enabled = false })
    end
    tide_floating.count = #rules
end
apply_tide_floating()
_G.conf_floating = { reload = apply_tide_floating }

-- Picture-in-picture floats, pinned on every workspace, bottom right.
hl.window_rule({
    name = "pip",
    match = { title = "^Picture[- ]in[- ][Pp]icture$" },
    float = true,
    pin = true,
    size = "monitor_w*0.25 monitor_h*0.25",
    move = "monitor_w-window_w-16 monitor_h-window_h-16",
    no_dim = true,
})

-- No dim where there's nothing to tell apart (a lone window), or where a
-- dimmed window would look broken (video, a call on the other monitor).
hl.window_rule({ name = "no-dim-lone-window", match = { workspace = "w[tv1]" }, no_dim = true })
hl.window_rule({ name = "no-dim-video", match = { content = "video" }, no_dim = true })

-- Ignore maximize requests from apps (SPEC.md §6.3): Hyprland sends
-- XDG_TOPLEVEL_STATE_MAXIMIZED to every XDG toplevel on map to hide CSD
-- (src/protocols/XDGShell.cpp), so apps that remember or echo that state
-- (such as kitty with remember_window_size) would otherwise reopen maximized.
-- Super+X, Super+middle-click, and client fullscreen requests still work.
hl.window_rule({
    name = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})

-- Which windows cast a shadow is apply_tide_appearance's rules, above.

-- tide's notification popups (SPEC.md §9) show black in a screen
-- share, so one that appears while sharing doesn't show its text.
hl.layer_rule({
    name = "no-share-notifications",
    match = { namespace = "^tide-notifications$" },
    no_screen_share = true,
})

-- tide's share picker (SPEC.md §12) is black in a share too, so a request
-- that comes during one, as Chrome's repeat requests do, doesn't show the
-- far end every window's thumbnail.
hl.layer_rule({
    name = "no-share-share-picker",
    match = { namespace = "^tide-share-picker$" },
    no_screen_share = true,
})

-- And the launcher (SPEC.md §12), whose query and results are yours
-- even mid-share.
hl.layer_rule({
    name = "no-share-launcher",
    match = { namespace = "^tide-launcher$" },
    no_screen_share = true,
})

-- And the picker (SPEC.md §8.4), whose clipboard history and passwords
-- are as much yours as the launcher's results.
hl.layer_rule({
    name = "no-share-picker",
    match = { namespace = "^tide-picker$" },
    no_screen_share = true,
})

--------------------------------------------------------------------------------
-- PER-MACHINE OVERRIDES
--------------------------------------------------------------------------------
-- ~/.config/hypr/hyprland.local.lua, the same name plus .local like
-- .shrc.local, is loaded last so its settings win. It is machine-local and
-- never committed; hyprland.local.lua.template shows what belongs there.
-- Binds add rather than replace, so rebinding a key needs hl.unbind first.
--
-- apply-input.sh runs after this, at login and after every reload, and sets
-- each mouse through conf_input.mouse(), each touchpad through
-- conf_input.touchpad() and each keyboard through conf_input.keyboard(). A
-- mouse is left-handed with the script's wheel speed, unless tide's mouse
-- settings say otherwise; a touchpad takes tide's touchpad speed and
-- handedness; a keyboard takes the keyboard options, or its own. The fields the local file gave a device in
-- hl.device() are recorded, and these leave those alone, so a machine can
-- make one mouse right-handed or slow its wheel here. hl.device() merges
-- field by field, so the rest still applies. conf_input.reload() is how tide
-- applies a change to its settings: it reads tide-input.lua again and runs
-- apply-input.sh.
local local_devices = {}

-- What input.touchpad's option is, as apply_tide_input set it: the local
-- file's, else tide's, else the config's.
local function touchpad_option(k)
    local v = local_input["touchpad." .. k]
    if v == nil then
        v = tide_input.touchpad[k]
    end
    if v == nil then
        v = INPUT.touchpad[k]
    end
    return v
end

local function device(name, want)
    local set = local_devices[(name:gsub(" ", "-"))] or {}
    local t = { name = name }
    for k, v in pairs(want) do
        if set[k] == nil then
            t[k] = v
        end
    end
    hl.device(t)
end

-- Each device gets every field tide can set, its value or the default,
-- for the same reason as apply_tide_input: hl.device merges too. A device
-- tide's settings name gets its own over its kind's.

-- What a keyboard option is, as apply_tide_input set it: the local file's,
-- else tide's, else the config's.
local function keyboard_option(k)
    local v = local_input[k]
    if v == nil then
        v = tide_input.keyboard[k]
    end
    if v == nil then
        v = INPUT[k]
    end
    return v
end

_G.conf_input = {
    mouse = function(name, scroll_factor)
        local want = {
            left_handed = MOUSE.left_handed,
            scroll_factor = scroll_factor or MOUSE.scroll_factor,
            sensitivity = input_default("sensitivity"),
            accel_profile = input_default("accel_profile"),
            natural_scroll = input_default("natural_scroll"),
        }
        for k, v in pairs(tide_input.mouse) do
            want[k] = v
        end
        for k, v in pairs(tide_input.devices[name] or {}) do
            -- A touchpad's tap_to_click means nothing to a mouse, and once
            -- set it would stay set, since nothing here resets it.
            if TIDE_INPUT_TYPES.mouse[k] ~= nil then
                want[k] = v
            end
        end
        device(name, want)
    end,
    touchpad = function(name)
        local want = {
            sensitivity = input_default("sensitivity"),
            left_handed = input_default("left_handed"),
        }
        for k, v in pairs(tide_input.touchpad) do
            if not TOUCHPAD_SECTION[k] then
                want[k] = v
            end
        end
        -- Its own settings may include the touchpad section's, which
        -- hl.device takes for one touchpad (Hyprland 0.56's DEVICE_FIELDS).
        -- So each touchpad gets those too, as input.touchpad has them, so
        -- that one its own settings stop making goes back.
        for k in pairs(TOUCHPAD_SECTION) do
            want[k] = touchpad_option(k)
        end
        for k, v in pairs(tide_input.devices[name] or {}) do
            if TIDE_INPUT_TYPES.touchpad[k] ~= nil then
                want[k] = v
            end
        end
        device(name, want)
    end,
    -- Every keyboard gets every option tide sets, its own or every
    -- keyboard's, so one whose own setting goes takes every keyboard's
    -- again: hl.device's is kept until something replaces it. Hyprland
    -- (0.56's applyConfigToKeyboard) leaves a keyboard whose options haven't
    -- changed alone, so this doesn't put it back on its first layout.
    keyboard = function(name)
        local want = {}
        for k in pairs(TIDE_INPUT_TYPES.keyboard) do
            want[k] = keyboard_option(k)
        end
        for k, v in pairs(tide_input.devices[name] or {}) do
            if TIDE_INPUT_TYPES.keyboard[k] ~= nil then
                want[k] = v
            end
        end
        device(name, want)
    end,
    reload = function()
        apply_tide_input()
        hl.exec_cmd(logged(run .. scripts .. "/apply-input.sh", "tide-input"))
    end,
}
-- conf_outputs.reload() is how tide applies a change to its display
-- settings: it reads tide-outputs.lua again and restacks the rules, so the
-- local file's still win, then turns a closed lid's panel off again. A
-- monitor tide no longer sets goes back to the catch-all's settings, since
-- Hyprland can't drop a rule.
_G.conf_outputs = {
    reload = function()
        local gone = {}
        for _, e in ipairs(tide_monitors) do
            gone[e.output] = true
        end
        tide_monitors = read_tide_outputs()
        for _, e in ipairs(tide_monitors) do
            gone[e.output] = nil
        end
        local outputs = {}
        for output in pairs(gone) do
            table.insert(outputs, output)
        end
        table.sort(outputs)
        for _, output in ipairs(outputs) do
            hl.monitor(copy_rule(default_monitor, output))
        end
        restack_monitors(outputs, lid.closed and lid.panel or nil)
    end,
}

-- A monitor that connects, or comes back on, takes tide's rule by name,
-- which a desc: rule added since the config loaded wouldn't give it; and
-- one that connects as a name this gave a rule to may not be the monitor
-- the rule was for.
hl.on("monitor.added", function()
    if next(tide_named) ~= nil or #tide_monitors > 0 then
        restack_monitors(nil, lid.closed and lid.panel or nil)
    end
end)
--------------------------------------------------------------------------------
-- THE HOME WORKSPACE (tide SPEC.md §6.5)
--------------------------------------------------------------------------------
-- tide's first standing workspace, `in` by default, is made at login, kept
-- when it's empty, and its apps' windows open there. Its name and the
-- classes sent there come from tide-workspaces.lua, which tide's shell
-- writes from workspaces.json as { home = "in", standing = { "in", ... },
-- in_apps = { "RE2", ... }, ask_for_name = { "in", ... }, pinned = { {
-- workspace = "in", classes = { ... }, sites = { ... } }, ... } }, the
-- standing workspaces being the bar's first, in order, for the workspace
-- keys; ask_for_name is `tide launch`'s, and pinned is handed to tide's
-- pinned.lua (above):
-- read as data, as tide-appearance.lua is. With no file yet (a first
-- login, before the shell has written one), home is `in` and has no apps.
-- conf_workspaces.reload() is how the shell applies a change.
local DEFAULT_HOME = "in"
-- The most in_apps window rules there can be, so a reload can turn off the
-- ones a shorter list no longer needs (Hyprland can't drop a rule).
local MAX_HOME_APPS = 64

local function read_tide_workspaces()
    local none = { home = DEFAULT_HOME, standing = { DEFAULT_HOME }, in_apps = {}, workspace_apps = {}, pinned = {} }
    local path = config_home .. "/hypr/tide-workspaces.lua"
    local text = read_optional(path, "tide-workspaces.lua", 64 * 1024)
    if not text then
        return none
    end
    local function wrong(what)
        notify_error("tide-workspaces.lua (none of it applied, so home is " .. DEFAULT_HOME .. " with no apps): " .. what)
        return none
    end
    local chunk, err = load(text, "@" .. path, "t", {})
    if not chunk then
        return wrong(tostring(err))
    end
    local ok, value = pcall(chunk)
    if not ok then
        return wrong(tostring(value))
    end
    if type(value) ~= "table" then
        return wrong("expected a table, not " .. type(value))
    end
    for k in pairs(value) do
        if k ~= "home" and k ~= "standing" and k ~= "in_apps" and k ~= "workspace_apps" and k ~= "ask_for_name" and k ~= "pinned" then
            return wrong("unknown setting " .. tostring(k))
        end
    end
    local name = value.home
    if type(name) ~= "string" or not name:find("%S") or name:find("[\r\n]") then
        return wrong("home should be a workspace's name, not " .. tostring(name))
    end
    local apps = value.in_apps or {}
    if type(apps) ~= "table" then
        return wrong("in_apps should be a list of patterns, not " .. type(apps))
    end
    local count = 0
    for _ in pairs(apps) do
        count = count + 1
    end
    if count > MAX_HOME_APPS then
        return wrong("in_apps lists " .. count .. " patterns, more than " .. MAX_HOME_APPS)
    end
    for i = 1, count do
        if type(apps[i]) ~= "string" or apps[i] == "" then
            return wrong("in_apps should list patterns, with no gaps; " .. i .. " is " .. tostring(apps[i]))
        end
    end
    -- Per-workspace app rules: { { workspace = "mu", patterns = { "RE2", ... } }, ... }.
    -- A file from before workspace_apps uses in_apps for home.
    local ws_apps = {}
    if value.workspace_apps ~= nil then
        if type(value.workspace_apps) ~= "table" then
            return wrong("workspace_apps should be a list of workspaces' app rules, not " .. type(value.workspace_apps))
        end
        local total = 0
        local groups = 0
        for _ in pairs(value.workspace_apps) do
            groups = groups + 1
        end
        for i = 1, groups do
            local entry = value.workspace_apps[i]
            if type(entry) ~= "table" then
                return wrong("workspace_apps entry " .. i .. " should be a table, not " .. type(entry))
            end
            if type(entry.workspace) ~= "string" or not entry.workspace:find("%S") or entry.workspace:find("[\r\n]") then
                return wrong("workspace_apps entry " .. i .. " needs a workspace name, not " .. tostring(entry.workspace))
            end
            local pats = entry.patterns
            if type(pats) ~= "table" then
                return wrong("workspace_apps entry " .. i .. "'s patterns should be a list, not " .. type(pats))
            end
            local pcount = 0
            for _ in pairs(pats) do
                pcount = pcount + 1
            end
            for j = 1, pcount do
                if type(pats[j]) ~= "string" or pats[j] == "" then
                    return wrong("workspace_apps entry " .. i .. "'s patterns should have no gaps; " .. j .. " is " .. tostring(pats[j]))
                end
                total = total + 1
                if total > MAX_HOME_APPS then
                    return wrong("workspace_apps lists more than " .. MAX_HOME_APPS .. " patterns")
                end
                ws_apps[#ws_apps + 1] = { workspace = entry.workspace, pattern = pats[j] }
            end
        end
    else
        for i = 1, count do
            ws_apps[#ws_apps + 1] = { workspace = name, pattern = apps[i] }
        end
    end
    -- A file from before the shell wrote standing workspaces names home
    -- alone.
    local standing = value.standing or { name }
    if type(standing) ~= "table" or #standing == 0 then
        return wrong("standing should list workspaces' names, home first")
    end
    for i, n in ipairs(standing) do
        if type(n) ~= "string" or not n:find("%S") or n:find("[\r\n]") then
            return wrong("standing should list workspaces' names; " .. i .. " is " .. tostring(n))
        end
    end
    if standing[1] ~= name then
        return wrong("standing should start with home, " .. name .. ", not " .. tostring(standing[1]))
    end
    -- Its entries are pinned.lua's to check, as it takes them.
    if value.pinned ~= nil and type(value.pinned) ~= "table" then
        return wrong("pinned should be a list of workspaces' pinned apps, not " .. type(value.pinned))
    end
    return { home = name, standing = standing, in_apps = apps, workspace_apps = ws_apps, pinned = value.pinned or {} }
end

-- home: its name; rule: the handle hl.workspace_rule gave for it, to turn
-- it off when home is renamed (adding a rule for the same workspace merges
-- into it, and the merge keeps the old rule on); monitor: the one home is
-- the default of; apps: how many app rules there are.
local tide_workspaces = { home = DEFAULT_HOME, standing = { DEFAULT_HOME }, rule = nil, monitor = nil, apps = 0 }

-- The first monitor, by Hyprland's ID, or nil before any has connected. A
-- `default` rule is matched to a monitor by name (getDefaultWorkspaceFor),
-- so naming none would make home nobody's default.
local function first_monitor()
    local monitors = query("couldn't list the monitors for the home workspace", hl.get_monitors) or {}
    local first
    for _, m in ipairs(monitors) do
        if m.name and (not first or (m.id or 0) < (first.id or 0)) then
            first = m
        end
    end
    return first and first.name
end

local function apply_tide_workspaces()
    local ws = read_tide_workspaces()
    local before = tide_workspaces
    if before.rule and before.home ~= ws.home then
        -- The old home keeps no rule of its own: it goes once it's empty.
        before.rule:set_enabled(false)
    end
    -- The parts' rules are added afresh at the next switch: home's, turned
    -- off above or merged into below, may be one of them.
    for k in pairs(ruled) do
        ruled[k] = nil
    end
    -- Only the first monitor has home as its default: another that
    -- connects gets a numbered workspace, which show_parts (below) swaps
    -- for its part of the main monitor's (tide SPEC.md §6.5, Monitors).
    local monitor = before.monitor or first_monitor()
    local rule = hl.workspace_rule({ workspace = "name:" .. ws.home, persistent = true, default = true, monitor = monitor })
    local made = before.made or {}
    local pairs_list = ws.workspace_apps or {}
    for i, item in ipairs(pairs_list) do
        local name = "tide-home-app-" .. i
        local target = "name:" .. item.workspace .. " silent"
        local rule_def = {
            name = name,
            match = { class = item.pattern },
        }
        if made[name] ~= target then
            rule_def.workspace = target
            made[name] = target
        end
        hl.window_rule(rule_def)
    end
    for i = #pairs_list + 1, before.apps do
        hl.window_rule({ name = "tide-home-app-" .. i, enabled = false, match = { class = "^$" } })
    end
    tide_workspaces = { home = ws.home, standing = ws.standing, rule = rule, monitor = monitor, apps = #pairs_list, made = made }
    if pinned then
        local ok, err = pcall(pinned.set, ws.pinned)
        if not ok then
            notify_error("tide-workspaces.lua (its pinned apps not applied, so the last ones stay): " .. tostring(err))
        end
    end
end

-- At login the config may load before any monitor connects, so the first
-- to connect takes home as its default then, and shows it.
hl.on("monitor.added", function(m)
    if tide_workspaces.monitor or not (m and m.name) then
        return
    end
    tide_workspaces.monitor = m.name
    tide_workspaces.rule = hl.workspace_rule({
        workspace = "name:" .. tide_workspaces.home, persistent = true, default = true, monitor = m.name,
    })
    why("go to workspace " .. tide_workspaces.home, "the first monitor connected")
    hl.dispatch(hl.dsp.focus({ workspace = "name:" .. tide_workspaces.home }))
end)
apply_tide_workspaces()

-- Renames every monitor part of workspace `from` to `to` (tide SPEC.md §6.5).
-- On Hyprland 0.57+, `hl.dsp.workspace.rename` only changes displayName while
-- keeping the old addressable_name, so `name:<to>` misses it, standing rules
-- miss it, and reusing `<from>` later jumps to `<to>`. Migrating each part's
-- windows to `"name:" .. next_part` (carrying layout state, active monitor,
-- focus and workspace history) lets Hyprland destroy the old workspace so the
-- renamed workspace's addressable_name matches its new name. Before 0.57 (no
-- addressable_name) or when addressable_name already matches, renames in place.
local function renamed_part_name(ws_name, from, to)
    if type(ws_name) ~= "string" or ws_name == "" or ws_name:find("^special:") then
        return nil
    end
    local base, output
    if span and type(span.split) == "function" then
        base, output = span.split(ws_name)
    else
        base = ws_name
    end
    if not base or base:lower() ~= from:lower() then
        return nil
    end
    return output and (to .. "@" .. output) or to
end

local function ws_identity(ws)
    if type(ws) ~= "table" and type(ws) ~= "userdata" then
        return nil
    end
    if type(ws.addressable_name) == "string" and ws.addressable_name ~= "" then
        return ws.addressable_name
    end
    return ws.id
end

local function rename_workspace(from, to, cause)
    if from == to then
        return
    end
    if cause then
        why("rename workspace " .. from .. " to " .. to, cause)
    end
    -- When renaming home, reload tide-workspaces.lua first so the old home's
    -- persistent rule is disabled before migrating out of it.
    if from:lower() == tide_workspaces.home:lower() or to:lower() == tide_workspaces.home:lower() then
        apply_tide_workspaces()
    end
    local listed = query("couldn't list the workspaces to rename", hl.get_workspaces) or {}
    local parts = {}
    for _, entry in ipairs(listed) do
        if entry.special ~= true then
            local next_part = renamed_part_name(entry.name, from, to)
            if next_part and next_part ~= entry.name then
                table.insert(parts, {
                    ws = entry,
                    old_key = ws_identity(entry),
                    old_name = entry.name,
                    next_part = next_part,
                    has_address = type(entry.addressable_name) == "string" and entry.addressable_name ~= "",
                    active = entry.active == true,
                    monitor = entry.monitor and entry.monitor.name or nil,
                })
            end
        end
    end
    local migrate = {}
    for _, p in ipairs(parts) do
        if not p.has_address or p.old_key == p.next_part then
            local sel = p.has_address and ("name:" .. p.old_key) or p.ws.id
            if sel ~= nil then
                hl.dispatch(hl.dsp.workspace.rename({ workspace = sel, name = p.next_part }))
            end
        else
            table.insert(migrate, p)
        end
    end
    if #migrate > 0 then
        local migrate_keys = {}
        for _, p in ipairs(migrate) do
            migrate_keys[p.old_key] = p
        end
        -- Refuse to migrate into an addressable_name still owned by another
        -- workspace (e.g. one externally renamed to a different display name),
        -- which would merge windows into it and overwrite its layout state.
        for _, p in ipairs(migrate) do
            for _, other in ipairs(listed) do
                if other.special ~= true then
                    local other_key = ws_identity(other)
                    if other_key == p.next_part and not migrate_keys[other_key] then
                        notify_error("rename workspace: couldn't rename " .. from .. " to " .. to
                            .. ": workspace " .. tostring(other.name or other_key) .. " still uses address " .. p.next_part)
                        return
                    end
                end
            end
        end
        local focused_mon = focused_output()
        local active_win = query("couldn't read the focused window", hl.get_active_window)
        local all_windows = query("couldn't list the windows to rename workspace", hl.get_windows) or {}
        local restore_active = active_win and active_win.address
            and active_win.workspace and migrate_keys[ws_identity(active_win.workspace)] ~= nil
        -- Snapshot each part's layout state before moving windows so
        -- intermediate relayouts during migration cannot drop tiled positions.
        local has_snapshot = type(qs) == "table" and type(qs.snapshot_workspace) == "function"
        for _, p in ipairs(migrate) do
            if has_snapshot then
                p.saved_layout = qs.snapshot_workspace(p.old_key)
            end
        end
        -- Bind each target part to its monitor before creating it.
        spanning(to)
        for _, p in ipairs(migrate) do
            if p.monitor then
                local sel = "name:" .. p.next_part
                if ruled[sel] ~= p.monitor then
                    hl.workspace_rule({ workspace = sel, monitor = p.monitor })
                    ruled[sel] = p.monitor
                end
            end
        end
        handing_off = true
        local has_rename = type(qs) == "table" and type(qs.rename_workspace) == "function"
        local ok, err = pcall(function()
            for _, p in ipairs(migrate) do
                for _, w in ipairs(all_windows) do
                    if w.address and w.workspace and ws_identity(w.workspace) == p.old_key then
                        hl.dispatch(hl.dsp.window.move({
                            workspace = "name:" .. p.next_part,
                            follow = false,
                            window = "address:" .. w.address,
                        }))
                    end
                end
            end
            if has_rename then
                for _, p in ipairs(migrate) do
                    qs.rename_workspace(p.old_key, p.next_part, p.saved_layout)
                end
            end
            -- Switch any active parts to their new workspaces, focused monitor last.
            local focused_part
            local switched_other = false
            for _, p in ipairs(migrate) do
                if p.active then
                    if p.monitor and p.monitor == focused_mon then
                        focused_part = p
                    else
                        switched_other = true
                        hl.dispatch(hl.dsp.focus({ workspace = "name:" .. p.next_part }))
                        if has_rename then
                            hl.dispatch(hl.dsp.layout("refresh"))
                        end
                    end
                end
            end
            if focused_part then
                hl.dispatch(hl.dsp.focus({ workspace = "name:" .. focused_part.next_part }))
                if has_rename then
                    hl.dispatch(hl.dsp.layout("refresh"))
                end
            elseif switched_other and not (active_win and active_win.address) and focused_mon then
                hl.dispatch(hl.dsp.focus({ monitor = focused_mon }))
            end
            if (restore_active or (switched_other and not focused_part)) and active_win and active_win.address then
                hl.dispatch(hl.dsp.focus({ window = "address:" .. active_win.address }))
            end
        end)
        handing_off = false
        if not ok then
            notify_error("rename workspace: couldn't migrate " .. from .. " to " .. to .. ": " .. tostring(err))
        end
    end
    -- Keep workspace_history in sync so Super+Tab and Super+End follow the new name.
    local seen_to = false
    local idx = 1
    while idx <= #workspace_history do
        if workspace_history[idx]:lower() == from:lower() then
            workspace_history[idx] = to
        end
        if workspace_history[idx] == to then
            if seen_to then
                table.remove(workspace_history, idx)
            else
                seen_to = true
                idx = idx + 1
            end
        else
            idx = idx + 1
        end
    end
end

-- What asked conf_workspaces to move, for the log: the caller's words, or
-- a hyprctl call's, which is how the shell and scripts reach it; nil, so
-- nothing more is said, when the caller (the focus guard) said already.
local function hyprctl_cause(cause)
    if cause == false then
        return nil
    end
    if type(cause) == "string" and cause ~= "" then
        return cause
    end
    return "asked over hyprctl, by the shell or a script"
end
_G.conf_workspaces = {
    reload = apply_tide_workspaces,
    -- The home workspace's name, and the standing workspaces' in order,
    -- home first, for the workspace keys.
    home = function()
        return tide_workspaces.home
    end,
    standing = function()
        return tide_workspaces.standing
    end,
    -- The monitor home is the default of.
    monitor = function()
        return tide_workspaces.monitor
    end,
    -- Hyprland selector for a workspace part by display name.
    selector = function(name)
        if type(name) ~= "string" or name == "" then
            error("conf_workspaces.selector takes a workspace's name, got " .. tostring(name), 2)
        end
        return workspace_selector(name)
    end,
    -- Goes to the workspace named, on every monitor when it spans them, as
    -- the workspace keys do: how tide's bar and switcher switch. `cause`,
    -- for the log, says what asked; false when the caller said already.
    go = function(name, cause)
        if type(name) ~= "string" or name == "" then
            error("conf_workspaces.go takes a workspace's name, got " .. tostring(name), 2)
        end
        go(name, hyprctl_cause(cause))
    end,
    -- Moves the window at `address` to the workspace named, into its part
    -- on the window's own monitor, and with `follow` goes there: how tide's
    -- name prompt and launches on a named workspace move a window. `cause`
    -- as go's.
    move = function(address, name, follow, cause)
        if type(address) ~= "string" or not address:match("^0x%x+$") then
            error("conf_workspaces.move takes a window's address, 0x and hex, got " .. tostring(address), 2)
        end
        if type(name) ~= "string" or name == "" then
            error("conf_workspaces.move takes a workspace's name, got " .. tostring(name), 2)
        end
        move_window(address, name, follow == true, hyprctl_cause(cause))
    end,
    -- Renames every monitor part of workspace `from` to `to`, migrating on
    -- Hyprland 0.57+ so addressable_name matches the new name.
    rename = function(from, to, cause)
        if type(from) ~= "string" or from == "" then
            error("conf_workspaces.rename takes the workspace's current name, got " .. tostring(from), 2)
        end
        if type(to) ~= "string" or to == "" then
            error("conf_workspaces.rename takes the workspace's new name, got " .. tostring(to), 2)
        end
        rename_workspace(from, to, hyprctl_cause(cause))
    end,
}

-- Every other monitor shows its part of the workspace the main monitor
-- shows (tide SPEC.md §6.5, Monitors). One that connects after the first,
-- as a laptop's panel can at login, shows a numbered workspace of
-- Hyprland's instead, which is no tide workspace, yet the bar and the
-- switcher list it, and going there does nothing. So that monitor is given
-- its part of the main monitor's workspace, and the numbered one, empty and
-- hidden then, goes, as Hyprland's empty workspaces do. Again after a
-- reload, for a session that has one already.
local function show_parts()
    if not span then
        return
    end
    local main = main_output()
    if not main then
        return
    end
    local shown, stray
    for _, m in ipairs(query("couldn't list the monitors", hl.get_monitors) or {}) do
        local ws = m.active_workspace
        local name = ws and ws.name
        if type(name) == "string" then
            if m.name == main then
                shown = plain(name)
            elseif type(ws.id) == "number" and ws.id > 0 and name == tostring(ws.id) then
                stray = true
            end
        end
    end
    if stray and shown and shown ~= "" and not shown:find("^special:") then
        go(shown, "a monitor came on showing another workspace")
    end
end
hl.on("monitor.added", show_parts)
hl.on("config.reloaded", show_parts)

do
    local path = config_home .. "/hypr/hyprland.local.lua"
    local text = read_optional(path, "hyprland.local.lua", 1024 * 1024)
    if text then
        -- Like Hyprland's own config, it applies as it runs: a syntax error
        -- applies none of it, and a runtime error stops it after the calls
        -- before it have applied. The notification says which.
        local chunk, err = load(text, "@" .. path)
        if not chunk then
            notify_error("hyprland.local.lua (none of it applied): " .. tostring(err))
        else
            -- Hyprland names a device with its spaces as dashes.
            local real_device, real_config, real_monitor = hl.device, hl.config, hl.monitor
            local real_bind, real_unbind, real_define_submap = hl.bind, hl.unbind, hl.define_submap
            -- A binding in one of its own submaps takes no named binding's
            -- keys, which are all outside one.
            local in_submap = 0
            hl.define_submap = function(name, fn, ...)
                return real_define_submap(name, function(...)
                    in_submap = in_submap + 1
                    local ok, err = pcall(fn, ...)
                    in_submap = in_submap - 1
                    if not ok then
                        error(err, 0)
                    end
                end, ...)
            end
            hl.bind = function(keys, ...)
                if in_submap == 0 then
                    local id = key_id(keys)
                    local_keys[id] = local_keys[id] or "bound"
                end
                return real_bind(keys, ...)
            end
            hl.unbind = function(keys, ...)
                if in_submap == 0 then
                    local_keys[key_id(keys)] = "unbound"
                end
                return real_unbind(keys, ...)
            end
            hl.monitor = function(t)
                if type(t) == "table" and type(t.output) == "string" then
                    table.insert(local_monitors, copy_rule(t))
                    -- What tide's rules leave out, and a monitor tide stops
                    -- setting goes back to.
                    if t.output == "" then
                        for k, v in pairs(t) do
                            default_monitor[k] = v
                        end
                        local_catchall = true
                    end
                end
                return real_monitor(t)
            end
            hl.device = function(t)
                if type(t) == "table" and type(t.name) == "string" then
                    local key = t.name:gsub(" ", "-")
                    local set = local_devices[key] or {}
                    for k, v in pairs(t) do
                        set[k] = v
                    end
                    local_devices[key] = set
                end
                return real_device(t)
            end
            hl.config = function(t)
                local decoration = type(t) == "table" and t.decoration
                if type(decoration) == "table" and decoration.dim_strength ~= nil then
                    local_dim = decoration.dim_strength
                end
                if type(decoration) == "table" and decoration.rounding ~= nil then
                    local_rounding = decoration.rounding
                end
                local shadow = type(decoration) == "table" and decoration.shadow
                if type(shadow) == "table" and shadow.range ~= nil then
                    local_shadow_range = shadow.range
                end
                if type(shadow) == "table" and shadow.enabled ~= nil then
                    local_shadow_enabled = shadow.enabled
                end
                if type(shadow) == "table" and shadow.color ~= nil then
                    local_shadow_color = shadow.color
                end
                local general = type(t) == "table" and t.general
                if type(general) == "table" and general.border_size ~= nil then
                    local_border = general.border_size
                end
                if type(general) == "table" and general.extend_border_grab_area ~= nil then
                    local_grab_area = general.extend_border_grab_area
                end
                local col = type(general) == "table" and general.col
                if type(col) == "table" and col.active_border ~= nil then
                    local_border_active = col.active_border
                end
                if type(col) == "table" and col.inactive_border ~= nil then
                    local_border_inactive = col.inactive_border
                end
                local input = type(t) == "table" and t.input
                if type(input) == "table" then
                    for k, v in pairs(input) do
                        if k == "touchpad" and type(v) == "table" then
                            for tk, tv in pairs(v) do
                                local_input["touchpad." .. tk] = tv
                            end
                        else
                            local_input[k] = v
                        end
                    end
                end
                return real_config(t)
            end
            local ok, run_err = pcall(chunk)
            hl.device, hl.config, hl.monitor = real_device, real_config, real_monitor
            hl.bind, hl.unbind, hl.define_submap = real_bind, real_unbind, real_define_submap
            if not ok then
                notify_error("hyprland.local.lua stopped (the calls before this applied): " .. tostring(run_err))
            end
            -- Its shadow, or its own grab zone, in place of tide's.
            grab_shadows()
            -- tide's rules were added before the local catch-all was known,
            -- so they're added again with it, under the local file's and a
            -- closed lid's, as a reload of tide's settings would add them.
            if local_catchall then
                restack_monitors(nil, lid.closed and lid.panel or nil)
            end
            -- The named bindings give up the keys it took, and the list
            -- for tide's Keyboard shortcuts drops them.
            if next(local_keys) then
                release_local_keys()
            end
        end
    end
end
