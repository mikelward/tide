#!/bin/sh
#
# Tests for shell/integration_test.sh itself, with stand-ins for qs, sway,
# wtype, grim, notify-send and go, so they run without Quickshell: what the load
# test does with a shell that loads cleanly, one whose files report an
# error, one whose event loop never answers, one that ignores Hyprland, one
# that skips a call to tide-tz, hyprctl, gsettings, nmcli or systemctl,
# or whose
# tide-tz never ends, one whose clocks, system monitor, title, focus guard
# calls, color scheme or VPNs warn, one whose icon won't load, a
# notification server that records what it's sent or doesn't, a launcher
# that runs the app typed or doesn't, a launcher on Plasma that runs what's
# typed, runs the wrong thing, never takes the keyboard or asks Hyprland,
# a name prompt that goes to the
# workspace typed or doesn't, clocks whose right-click and dropdown's
# Settings… open their page or don't, a settings panel that opens the
# Network page's app or doesn't, and opens Keyboard for keys or doesn't, a lock that can't read its
# keyboards, or unlocks or doesn't, a greeter that logs in or doesn't, and
# a shell in tidewm's session that asks Hyprland, never asks for its
# windows or listens for them, writes none of tidewm's files, or leaves
# home renamed. The stand-in Hyprland, tidewm, hyprctl, tide-sysmon, gsettings, nmcli and greetd
# are the integration test's own, and the stand-in gsettings and nmcli answer as
# GNOME's and NetworkManager's would.

cd "$(dirname "$0")/.." || exit 1

passes=0
failures=0
pass() { passes=$((passes + 1)); }
fail() {
    failures=$((failures + 1))
    printf 'FAIL: %s\n' "$1" >&2
}
check() {
    _name=$1
    shift
    if "$@"; then pass; else fail "$_name"; fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

# The stand-in sway has to make a real Wayland socket for the test to find.
if ! command -v python3 >/dev/null 2>&1; then
    echo "SKIP: shell/integration_test_test.sh: no python3 for the stand-in sway"
    exit 0
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# The calls the stub qs makes, as the shell and as the lock or the greeter.
all_runs="tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"

# stubs DIR IPC LOAD [UNLOCK [LAUNCH [HYPRLAND [COMMANDS [TZ [LATE [LOGIN [IDLE [HANDED [LABEL [LATITUDE [KDE]]]]]]]]]]]]:
# a sway that listens on wayland-1 until it's killed; a qs whose `ipc`
# runs IPC, and otherwise talks to Hyprland as HYPRLAND says, then prints
# LOAD and waits, but started as the unlock step starts the lock
# (WAYLAND_DEBUG, -p .../lock.qml) runs UNLOCK first, as the login step
# starts the greeter (WAYLAND_DEBUG, -p .../greeter.qml) runs LOGIN first,
# which defaults to a greeter that logs in as it should, as the kde step
# starts the launcher on Plasma (WAYLAND_DEBUG, -p .../kde.qml) runs KDE
# once loaded, which defaults to one that runs what's typed, and as the launch
# step starts the
# shell (WAYLAND_DEBUG, -c) prints LOAD and then runs LAUNCH, which
# defaults to a launcher that runs the app typed; and a wtype that keeps
# what it types in DIR/typed, and in the runtime directory for qs to see.
# HYPRLAND is `full` (the default: listen for events, and ask for the
# status and the windows), `deaf` (no listening) or `windowless` (no
# asking for windows). Loaded, qs also makes the calls COMMANDS names in
# the background, all of $all_runs by default, and reaps them as they end,
# as Quickshell does: as the shell (-c) tide-tz, tide-sysmon, the title's
# hyprctl, the focus guard's replay and order, gsettings for the color
# scheme and its monitor, nmcli for the VPNs and its monitor, and
# hypridle's timings written and systemctl restarting it, and hyprctl
# for the mice and touchpads, for the key bindings and for the monitors,
# with no layout, monitor or dim settings written and applied, as the lock or
# the greeter (-p) hyprctl for the keyboards. With LATE, it runs tide-tz that
# many seconds late, as the shell does once it has read its clock files. Its
# notify-send prints an id and adds the summary to the history, as the
# shell's server would. Its go builds a tide-tz that runs TZ, by default
# one that ends at once. Its shell writes the default lock time for
# hypridle and no suspend on AC for idle-suspend, then a dim time of 120, a
# lock time of IDLE (600 by default), suspend on AC and the hand-edited
# suspend time once all three are set over IPC; and no mouse settings,
# then the hand-edited mouse speed, a touchpad without tap
# to click, the us,de keyboard layouts, a receiver's own speed and key
# repeat, and the mouse's left_handed as HANDED (false by default) once all
# are set over IPC, applying each. With tide-tz, it answers the Clocks page's
# refused zone, and writes and looks up Asia/Kolkata labeled LABEL (IST by
# default) then the hand-edited UTC once the last clock is moved over IPC,
# and keeps them with 24-hour time off once that's set over IPC; then it
# answers the refused system time zone, and sets Asia/Tokyo with
# timedatectl and looks the clocks up again, unless DIR/no-system-zone is
# there.
# Its layouts take tile's mfact, the hand-edited masters, twocol for
# ultrawides and new windows at the top of the stack once the last is set
# over IPC, applying each.
# With the color scheme, it answers the Appearance page's refused mode,
# and writes light from 06:30, the hand-edited dark from 20:00, a
# latitude of LATITUDE (51.5 by default) and a dim strength of 0.12 once
# the dim is set over IPC, applying the dim.
# Its monitors take a scale and a place for Headless, keeping the
# hand-edited Spare, once the place is set over IPC, then lose Spare once
# it's reset over IPC, applying each and listing the monitors again.
# Its shell prints LOAD again, after Quickshell's reload line, when told to
# reload over IPC (make install-shell), unless DIR/no-reload is there.
# Its lock names a clocks.local.json with a bad hour24, unless
# DIR/lock-takes-any-clocks is there, and a wallpaper record naming a
# relative path, unless DIR/lock-takes-any-wallpaper is. Its shell records
# no wallpaper for the lock, and dark, unless DIR/no-wallpaper-record is
# there, and its look for the greeter, unless DIR/no-look is, and
# says it read the desktop entries' OnlyShowIn, unless DIR/no-show-in is.
# DIR/load-CONFIG.txt, if it's there, is printed
# before LOAD by that config alone: shell (-c), lock or greeter.
stubs() {
    mkdir -p "$1" || exit 1
    # Kept in a file, so LOAD can be any text.
    printf '%s\n' "$3" >"$1/load.txt" || exit 1
    cat >"$1/sway" <<'EOF'
#!/bin/sh
exec python3 "$(dirname "$0")/sway.py"
EOF
    # Wayland for shell/virtual_pointer.py alone: wl_display's sync and
    # registry, the virtual pointer's manager its only global, and its
    # moves and buttons. A click there is the shell's: a right-click on the
    # clocks, the bar's right end, opens Settings on the Clocks page, as
    # the stand-in qs's shownPage says, unless DIR/no-right-click is there;
    # a click on them opens their dropdown, which the stand-in grim draws;
    # and a click on its last row, 32 px tall, 14 px above its bottom, opens
    # the Clocks page too and closes it, unless DIR/no-settings-row is there,
    # or DIR/dropdown-stays, which leaves it open.
    cat >"$1/sway.py" <<'EOF'
import os, socket, struct, threading
here = os.path.dirname(os.path.abspath(__file__))
run = os.environ["XDG_RUNTIME_DIR"]
MANAGER = b"zwlr_virtual_pointer_manager_v1\0"
LEFT, RIGHT = 0x110, 0x111
BAR, DROPDOWN_BOTTOM = 36, 250


def knob(name):
    return os.path.exists(os.path.join(here, name))


def click(button, x, y, width):
    page, dropdown = os.path.join(run, "settings-page"), os.path.join(run, "dropdown")
    on_clocks = y < BAR and x >= width - 120
    if button == RIGHT and on_clocks and not knob("no-right-click"):
        with open(page, "w") as f:
            f.write("clocks\n")
    elif button == LEFT and on_clocks:
        open(dropdown, "w").close()
    elif button == LEFT and os.path.exists(dropdown) and DROPDOWN_BOTTOM - 46 <= y < DROPDOWN_BOTTOM - 14 \
            and not knob("no-settings-row"):
        with open(page, "w") as f:
            f.write("clocks\n")
        if not knob("dropdown-stays"):
            os.remove(dropdown)


def serve(conn):
    buf, ids, at = b"", {}, (0, 0, 1)
    def send(obj, opcode, payload):
        conn.sendall(struct.pack("=II", obj, (8 + len(payload)) << 16 | opcode) + payload)
    while True:
        data = conn.recv(65536)
        if not data:
            return
        buf += data
        while len(buf) >= 8:
            obj, word = struct.unpack("=II", buf[:8])
            if len(buf) < word >> 16:
                break
            body, buf = buf[8:word >> 16], buf[word >> 16:]
            opcode, args = word & 0xFFFF, struct.unpack("=%dI" % (len(body) // 4), body)
            if (obj, opcode) == (1, 0):  # sync: done
                send(args[0], 0, struct.pack("=I", 0))
            elif (obj, opcode) == (1, 1):  # get_registry: the one global
                ids["registry"] = args[0]
                send(args[0], 0, struct.pack("=II", 1, len(MANAGER)) + MANAGER.ljust(-(-len(MANAGER) // 4) * 4, b"\0") + struct.pack("=I", 2))
            elif obj == ids.get("registry") and opcode == 0:  # bind
                ids["manager"] = args[-1]
            elif obj == ids.get("manager") and opcode == 0:  # create_virtual_pointer
                ids["pointer"] = args[1]
            elif obj == ids.get("pointer") and opcode == 1:  # motion_absolute
                at = (args[1], args[2], args[3])
            elif obj == ids.get("pointer") and opcode == 2 and args[2] == 1:  # a press
                click(args[1], *at)


s = socket.socket(socket.AF_UNIX)
s.bind(os.path.join(run, "wayland-1"))
s.listen()
while True:
    threading.Thread(target=serve, args=(s.accept()[0],), daemon=True).start()
EOF
    # A grim that writes what it's asked for, as CI's does, unless a lock
    # that has gone without unlocking still holds the screen, as sway keeps
    # it then. Asked for a PPM on stdout, it gives a screen 400 by 300: the
    # bar, 36 px of grey, then black, but for the clocks' dropdown, white
    # across it to 250 px down, while it's open.
    cat >"$1/grim" <<'EOF'
#!/bin/sh
if test "$*" = "-t ppm -"; then
    exec python3 -c 'import os, sys
open_ = os.path.exists(os.path.join(os.environ["XDG_RUNTIME_DIR"], "dropdown"))
rows = [b"\x80" * 3 * 400 if y < 36 else (b"\xff" if open_ and y < 250 else b"\0") * 3 * 400 for y in range(300)]
sys.stdout.buffer.write(b"P6\n400 300\n255\n" + b"".join(rows))'
fi
if test -s "$XDG_RUNTIME_DIR/locked" && ! kill -0 "$(cat "$XDG_RUNTIME_DIR/locked")" 2>/dev/null; then
    echo "the screen is still locked by a lock that's gone" >&2
    exit 1
fi
for f in "$@"; do :; done
echo png >"$f"
EOF
    cat >"$1/qs" <<EOF
#!/bin/sh
if test "\$1" = ipc; then
    case "\$*" in
        # The first opening, then the second, each marked.
        *"call launcher open"*) if test -e "\$XDG_RUNTIME_DIR/launcher-open"; then : >"\$XDG_RUNTIME_DIR/launcher-reopen"; else : >"\$XDG_RUNTIME_DIR/launcher-open"; fi ;;
        # Meta+Space on Plasma, the first time and then the second.
        *"call launcher toggle"*) if test -e "\$XDG_RUNTIME_DIR/kde-toggle"; then : >"\$XDG_RUNTIME_DIR/kde-retoggle"; else : >"\$XDG_RUNTIME_DIR/kde-toggle"; fi ;;
        # Its Windows, Workspaces and Attention tabs, each marked.
        *"call switcher toggle windows"*) : >"\$XDG_RUNTIME_DIR/switcher-windows" ;;
        *"call switcher toggle workspaces"*) : >"\$XDG_RUNTIME_DIR/switcher-workspaces" ;;
        *"call switcher toggle attention"*) : >"\$XDG_RUNTIME_DIR/switcher-attention" ;;
        # Keys' old page id, which opens Keyboard at its shortcuts, or
        # another page with DIR/keys-elsewhere.
        *"call settings openPage keys"*) if test -e "\$(dirname "\$0")/keys-elsewhere"; then echo idle; else echo keyboard; fi >"\$XDG_RUNTIME_DIR/settings-page" ;;
        *"call settings open"*) : >"\$XDG_RUNTIME_DIR/settings-open" ;;
        # The page the settings panel shows, once the launcher has opened it
        # on one, until it closes.
        *"call settings shownPage"*) if test -e "\$XDG_RUNTIME_DIR/settings-page"; then cat "\$XDG_RUNTIME_DIR/settings-page"; fi ;;
        *"call settings close"*) rm -f "\$XDG_RUNTIME_DIR/settings-page" ;;
        # Super+Return's name prompt, in its go mode, or as a move with
        # DIR/prompt-moves, until it's answered. On Plasma, once its
        # launcher has opened, Meta+Return's, the first time and then the
        # second, each marked.
        *"call prompt go"*)
            if test -e "\$(dirname "\$0")/prompt-moves"; then echo move; else echo go; fi >"\$XDG_RUNTIME_DIR/prompt-open"
            if ! test -e "\$XDG_RUNTIME_DIR/kde-toggle"; then :; elif test -e "\$XDG_RUNTIME_DIR/prompt-go"; then : >"\$XDG_RUNTIME_DIR/prompt-rego"; else : >"\$XDG_RUNTIME_DIR/prompt-go"; fi ;;
        # Super+Z in tidewm's session: the window tidewm's events focused,
        # minimized by its container on Quickshell's own connection
        # (tidewm_client.py), once that has sent it.
        # Super+Shift+R's tide reload in tidewm's session: the shell asks
        # tidewm for its config errors again, as ConfigErrorsData.qml does.
        # The shell's own tide-msg is the test's logging one, beside the
        # run directory; this IPC call's environment has neither it nor
        # tidewm's socket, so only the asking is logged.
        *"call configerrors reloaded"*) "\$XDG_RUNTIME_DIR/../helpers/tide-msg" --type get_config >/dev/null 2>&1 ;;
        *"call windows minimize"*)
            : >"\$XDG_RUNTIME_DIR/tidewm-minimize"
            while test -e "\$XDG_RUNTIME_DIR/tidewm-minimize"; do sleep 0.1; done
            echo minimized ;;
        # The workspace keys in tidewm's session (WorkspaceKeys.qml): each
        # answers as the shell does once tidewm has heard the command on
        # Quickshell's own connection (tidewm_client.py), which reads it
        # from one pipe and says it's sent on another.
        *"call workspaces go 1"* | *"call workspaces homeOrBack"*)
            echo "workspace number in" >"\$XDG_RUNTIME_DIR/tidewm-command"
            read -r _ <"\$XDG_RUNTIME_DIR/tidewm-sent"
            echo "went to in" ;;
        *"call workspaces go 0"*)
            echo "workspace number 3" >"\$XDG_RUNTIME_DIR/tidewm-command"
            read -r _ <"\$XDG_RUNTIME_DIR/tidewm-sent"
            echo "went to 3" ;;
        *"call workspaces send 1"*)
            echo "[con_id=23] move to workspace number in" >"\$XDG_RUNTIME_DIR/tidewm-command"
            read -r _ <"\$XDG_RUNTIME_DIR/tidewm-sent"
            echo "sent 23 to in" ;;
        # Meta+Shift+Return's on Plasma, marked.
        *"call prompt move"*) : >"\$XDG_RUNTIME_DIR/prompt-move" ;;
        *"call prompt shown"*) if test -e "\$XDG_RUNTIME_DIR/prompt-open"; then cat "\$XDG_RUNTIME_DIR/prompt-open"; fi ;;
        *"call picker open characters"*) : >"\$XDG_RUNTIME_DIR/picker-open" ;;
        *"call sharepicker pick \$XDG_RUNTIME_DIR/"*) printf '%s' "\$7" >"\$XDG_RUNTIME_DIR/sharepicker-open" && echo shown ;;
        *"call sharepicker pick "*) echo "refused: \$7 isn't a tide-share-picker pipe" ;;
        *"call settings setSuspendOnAC true"*) : >"\$XDG_RUNTIME_DIR/idle-set" ;;
        *"call settings setDevice logitech-usb-receiver speed 0.25"*) : >"\$XDG_RUNTIME_DIR/input-set" ;;
        *"call settings setLayout newWindow top"*) : >"\$XDG_RUNTIME_DIR/layouts-set" ;;
        *"call settings setDisplay Headless position auto-left"*) : >"\$XDG_RUNTIME_DIR/outputs-set" ;;
        *"call settings resetDisplay Spare"*) : >"\$XDG_RUNTIME_DIR/outputs-reset" ;;
        *"call settings moveClock UTC 1"*) : >"\$XDG_RUNTIME_DIR/clocks-set" ;;
        *"call settings setClockSwitch hour24 false"*) : >"\$XDG_RUNTIME_DIR/clocks-switch" ;;
        *"call settings setAppearance dimStrength 0.12"*) : >"\$XDG_RUNTIME_DIR/appearance-set" && : >"\$XDG_RUNTIME_DIR/dim-set" ;;
        *"call settings setAppearance light 20:00"*) echo 'light and dark must be different times; not changing light' ;;
        *"call settings addClock US/Pacific"*) echo "unknown time zone US/Pacific; use a zone ID from timedatectl list-timezones, such as America/Los_Angeles; not changing the clocks" ;;
        *"call settings setSystemZone US/Pacific"*) echo "unknown time zone US/Pacific; use a zone ID from timedatectl list-timezones, such as America/Los_Angeles; not changing the time zone" ;;
        *"call settings setSystemZone Asia/Tokyo"*) : >"\$XDG_RUNTIME_DIR/zone-set" ;;
        *"call settings setNotifications dndScheduled true"*) printf '{\n  "criticalsBreakThrough": false,\n  "dndScheduled": true\n}\n' >"\$HOME/.config/tide/notifications.local.json" ;;
        *"call settings setNotifications dndDays mon,funday"*) echo 'dndDays: "funday" isn'"'"'t a day; use mon, tue, wed, thu, fri, sat, sun; not changing dndDays' ;;
        *"call settings setClipboard maxItems 500"*) printf '%s\n' "# Written by tide's settings panel (SPEC.md §16); edit clipboard.local.json instead." history=off max_items=500 >"\$HOME/.config/hypr/tide-clipboard.conf" ;;
        *"call settings addWorkspaceItem standing docs"*) printf '{\n  "inApps": [],\n  "standing": [\n    "in",\n    "re",\n    "oc",\n    "me",\n    "docs"\n  ]\n}\n' >"\$HOME/.config/tide/workspaces.local.json" && printf '%s\n' '-- Written by tide' 'return {' '    home = "in",' '    standing = {' '        "in",' '        "re",' '        "oc",' '        "me",' '        "docs",' '    },' '    in_apps = {},' '}' >"\$HOME/.config/hypr/tide-workspaces.lua" ;;
        *"call settings addFloating org.gnome.Calculator"*) printf '{\n  "rules": [\n    {\n      "class": "org.example.Hand"\n    },\n    {\n      "class": "org.gnome.Calculator",\n      "title": "^Calculator\$"\n    }\n  ]\n}\n' >"\$HOME/.config/tide/floating.local.json" && printf '%s\n' '-- Written by tide' 'return {' '    rules = {' '        { class = "(?i)org\\\\.gnome\\\\.Calculator", title = "[^\\\\n]*(?:^Calculator\$)[^\\\\n]*" },' '    },' '}' >"\$HOME/.config/hypr/tide-floating.lua" ;;
        *"call settings addFloating firefox"*) echo 'title "a(?=b)" uses a lookahead or lookbehind, which Hyprland'"'"'s patterns don'"'"'t have; not changing the floating rules' ;;
        *"call settings setWorkspaceAskForName re true"*) : ;;
        *"call settings addPinnedApp in gmail"*) : ;;
        *"call settings addStartApp re youtube-music"*) printf '%s\n' '{"standing": ["in", "re", "oc", "me", "docs"], "workspaceSettings": {"in": {"askForName": false, "pinnedApps": ["gmail"]}, "re": {"askForName": true, "startApps": ["youtube-music"], "pinnedApps": []}}}' >"\$HOME/.config/tide/workspaces.local.json" && printf '%s\n' '-- Written by tide' 'return {' '    home = "in",' '    workspace_apps = {' '        {' '            workspace = "re",' '            patterns = {' '                "(?i)(.*\\\\.)?youtube-music(\\\\.desktop)?",' '            },' '        },' '    },' '    ask_for_name = {' '        "re",' '    },' '    pinned = {' '        {' '            workspace = "in",' '        },' '    },' '}' >"\$HOME/.config/hypr/tide-workspaces.lua" ;;
        *"call settings addStartApp in youtube-music"*) echo "youtube-music is already on re; not changing in's startApps" ;;
        *"call settings addPinnedApp in Gmail"*) echo "Gmail is already in the list; not changing in's pinnedApps" ;;
        *"call settings addWorkspaceItem namePatterns"*) echo 'namePatterns: "[A-Z]+" has no capture group, whose text would be the name; not changing namePatterns' ;;
        *"call settings setPower lidClose lock"*) printf '%s\n' "-- Written by tide's settings panel (SPEC.md §16); edit power.local.json instead." 'return {' '    lid_close = "lock",' '}' >"\$HOME/.config/hypr/tide-power.lua" && : >"\$XDG_RUNTIME_DIR/lid-set" ;;
        *"call settings setPower lidClose hibernate"*) echo 'lidClose must be suspend, lock, nothing, not "hibernate"; not changing lidClose' ;;
        *"call settings setClipboard maxItems 0"*) echo 'maxItems must be a whole number from 1 to 10000; not changing maxItems' ;;
        *"call settings removeMuted org.example.Noisy"*) printf '{\n  "muted": [\n    "site:chat.example.com"\n  ]\n}\n' >"\$HOME/.config/tide/workspaces.local.json" ;;
        # Presenter mode as the shell keeps it (shell/lib/presenter.mjs):
        # it holds keep awake over your own toggle, and turning Do not
        # disturb or keep awake off ends it. DIR/presenter-sticks keeps it
        # on, as a shell that doesn't end it would.
        *"call presenter toggle"*)
            if test -e "\$XDG_RUNTIME_DIR/presenting"; then rm "\$XDG_RUNTIME_DIR/presenting"; else : >"\$XDG_RUNTIME_DIR/presenting"; fi ;;
        *"call notifications setDnd false"*)
            if test -e "\$XDG_RUNTIME_DIR/presenting" && ! test -e "\$(dirname "\$0")/presenter-sticks"; then
                rm "\$XDG_RUNTIME_DIR/presenting" && : >"\$XDG_RUNTIME_DIR/awake"
            fi ;;
        *"call keepawake toggle"*)
            if test -e "\$XDG_RUNTIME_DIR/presenting"; then rm "\$XDG_RUNTIME_DIR/presenting"
            elif test -e "\$XDG_RUNTIME_DIR/awake"; then rm "\$XDG_RUNTIME_DIR/awake"
            else : >"\$XDG_RUNTIME_DIR/awake"; fi ;;
        *"call presenter status"*)
            if test -e "\$XDG_RUNTIME_DIR/presenting"; then echo on; else echo off; fi ;;
        *"call keepawake status"*)
            if test -e "\$XDG_RUNTIME_DIR/presenting" || test -e "\$XDG_RUNTIME_DIR/awake"; then echo on; else echo off; fi ;;
        *"call settings addStartup google-calendar --new"*) printf '{\n  "commands": [\n    "google-chat",\n    "google-calendar --new"\n  ]\n}\n' >"\$HOME/.config/tide/startup.local.json" ;;
        # make install-shell's reload, once every file is in, unless
        # DIR/no-reload is there; the shell prints it (below).
        *"call install reload"*) if ! test -e "\$(dirname "\$0")/no-reload"; then : >"\$XDG_RUNTIME_DIR/reload"; fi ;;
        *"call settings addStartup sh -c"*) echo 'sh -c "x" has a quote, backslash or \$, which runs as typed, with no shell; put shell syntax in a script; not changing Start at login' ;;
    esac
    $2
fi
if test -n "\$WAYLAND_DEBUG" && test "\$1" = -p; then
    case "\$2" in
        *greeter.qml) ${10:-$greeter} ;;
        # The launcher on Plasma does its part once loaded (below).
        *kde.qml) ;;
        *) ${4:-:} ;;
    esac
fi
# Talked to before it says it loaded, as Quickshell does.
if test -n "\$HYPRLAND_INSTANCE_SIGNATURE"; then
    python3 "\$(dirname "\$0")/hyprland_client.py" ${6:-full} &
    # Every face listens for a wake from sleep, for its clocks, unless
    # DIR/no-wake-watch is there.
    if ! test -e "\$(dirname "\$0")/no-wake-watch"; then
        gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 >/dev/null 2>&1 &
    fi
    until test -e "\$XDG_RUNTIME_DIR/hyprland_client.ready"; do sleep 0.1; done
    rm "\$XDG_RUNTIME_DIR/hyprland_client.ready" || exit 1
    if test "\$1" = -c; then
        case " ${7-$all_runs} " in
            *" tide-tz "*)
                { ${9:+sleep $9;} tide-tz -- America/Los_Angeles; } >/dev/null 2>&1 &
                # The clocks changed over IPC, as the Clocks page changes
                # them; gone with qs, as the idle one is.
                {
                    until test -e "\$XDG_RUNTIME_DIR/clocks-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/clocks-set"
                    printf '[\n  {\n    "zone": "Asia/Kolkata",\n    "label": "${13:-IST}"\n  },\n  {\n    "zone": "UTC",\n    "label": ""\n  }\n]\n' >"\$HOME/.config/tide/clocks.local.json"
                    tide-tz -- Asia/Kolkata UTC >/dev/null 2>&1
                    until test -e "\$XDG_RUNTIME_DIR/clocks-switch"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/clocks-switch"
                    printf '{\n  "clocks": [\n    {\n      "zone": "Asia/Kolkata",\n      "label": "${13:-IST}"\n    },\n    {\n      "zone": "UTC",\n      "label": ""\n    }\n  ],\n  "hour24": false\n}\n' >"\$HOME/.config/tide/clocks.local.json"
                    until test -e "\$XDG_RUNTIME_DIR/zone-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/zone-set"
                    if ! test -e "\$(dirname "\$0")/no-system-zone"; then
                        timedatectl set-timezone Asia/Tokyo >/dev/null 2>&1
                        tide-tz -- Asia/Kolkata UTC >/dev/null 2>&1
                    fi
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            *" tide-sysmon "*) tide-sysmon probe >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" title "*) hyprctl activewindow -j >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" replay "*) hyprctl eval 'tide_focus.announce_waiting()' >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" order "*) hyprctl eval 'tide_focus.set_order({})' >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" scheme "*)
                gsettings set org.gnome.desktop.interface color-scheme prefer-dark >/dev/null 2>&1 &
                gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark >/dev/null 2>&1 &
                # Settings made over IPC, as the Appearance page makes them;
                # gone with qs, as the idle one is.
                {
                    until test -e "\$XDG_RUNTIME_DIR/appearance-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/appearance-set"
                    printf '{\n  "light": "06:30",\n  "dark": "20:00",\n  "latitude": ${14:-51.5},\n  "dimStrength": 0.12\n}\n' >"\$HOME/.config/tide/appearance.local.json"
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            *" scheme-monitor "*) gsettings monitor org.gnome.desktop.interface color-scheme >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" vpns "*) env LC_ALL=C nmcli -t -f NAME,UUID,TYPE,ACTIVE,STATE,DEVICE connection show >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" vpn-monitor "*) nmcli monitor >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" idle "*)
                {
                    mkdir -p "\$HOME/.config/hypr" "\$HOME/.config/tide" &&
                        printf '%s\n' '\$tide_idle_lock = 300' >"\$HOME/.config/hypr/tide-idle.conf" &&
                        printf '%s\n' '\$tide_idle_suspend_on_ac = 0' >"\$HOME/.config/hypr/tide-idle-suspend.conf" &&
                        systemctl --user try-restart hypridle.service >/dev/null 2>&1
                    # A time set over IPC, as the settings panel's Idle page
                    # sets one; gone with the qs that started it, since
                    # killing qs leaves this behind.
                    until test -e "\$XDG_RUNTIME_DIR/idle-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/idle-set"
                    printf '{\n  "dim": 120,\n  "lock": ${11:-600},\n  "suspend": 900,\n  "suspendOnAC": true\n}\n' >"\$HOME/.config/tide/idle.local.json"
                    printf '%s\n' '\$tide_idle_suspend_on_ac = 1' >"\$HOME/.config/hypr/tide-idle-suspend.conf"
                    printf '%s\n' '\$tide_idle_dim = 120' '\$tide_idle_lock = ${11:-600}' '\$tide_idle_suspend = 900' >"\$HOME/.config/hypr/tide-idle.conf"
                    systemctl --user try-restart hypridle.service >/dev/null 2>&1
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            *" devices "*) hyprctl devices -j >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" binds "*) hyprctl binds -j >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" configerrors "*) hyprctl configerrors >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" popups "*) hyprctl eval 'tide_layout.set_popups_open(false)' >/dev/null 2>&1 & ;;
        esac
        case " ${7-$all_runs} " in
            *" layouts "*)
                {
                    mkdir -p "\$HOME/.config/hypr" "\$HOME/.config/tide" &&
                        printf '%s\n' 'return {' '}' >"\$HOME/.config/hypr/tide-layouts.lua" &&
                        hyprctl eval 'tide_layout.reload()' >/dev/null 2>&1
                    # Settings made over IPC, as the Layouts page makes
                    # them; gone with qs, as the idle one is.
                    until test -e "\$XDG_RUNTIME_DIR/layouts-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/layouts-set"
                    printf '{\n  "modes": {\n    "tile": {\n      "nmaster": 2,\n      "mfact": 0.6\n    }\n  },\n  "defaultMode": {\n    "ultrawide": "twocol"\n  },\n  "newWindow": "top"\n}\n' >"\$HOME/.config/tide/layouts.local.json"
                    printf '%s\n' 'return {' '    default_mode = { ultrawide = "twocol" },' '    modes = { tile = { mfact = 0.6, nmaster = 2 } },' '    new_window = "top",' '}' >"\$HOME/.config/hypr/tide-layouts.lua"
                    hyprctl eval 'tide_layout.reload()' >/dev/null 2>&1
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            *" dim "*)
                {
                    mkdir -p "\$HOME/.config/hypr" &&
                        printf '%s\n' 'return {' '    shadow_color = "rgba(00000044)",' '}' >"\$HOME/.config/hypr/tide-appearance.lua" &&
                        hyprctl eval 'conf_appearance.reload()' >/dev/null 2>&1
                    # The dim set over IPC, as the Appearance page sets it;
                    # gone with qs, as the idle one is.
                    until test -e "\$XDG_RUNTIME_DIR/dim-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/dim-set"
                    printf '%s\n' 'return {' '    dim_strength = 0.12,' '    shadow_color = "rgba(00000044)",' '}' >"\$HOME/.config/hypr/tide-appearance.lua"
                    hyprctl eval 'conf_appearance.reload()' >/dev/null 2>&1
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            *" workspaces "*)
                {
                    mkdir -p "\$HOME/.config/hypr" &&
                        printf '%s\n' '-- Written by tide' 'return {' '    home = "in",' '    standing = {' '        "in",' '        "re",' '        "oc",' '        "me",' '    },' '    in_apps = {},' '}' >"\$HOME/.config/hypr/tide-workspaces.lua" &&
                        hyprctl eval 'conf_workspaces.reload()' >/dev/null 2>&1
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            *" floating "*)
                {
                    mkdir -p "\$HOME/.config/hypr" &&
                        printf '%s\n' '-- Written by tide' 'return {' '    rules = {},' '}' >"\$HOME/.config/hypr/tide-floating.lua" &&
                        hyprctl eval 'conf_floating.reload()' >/dev/null 2>&1
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            # The lid's action put right: Suspend, with logind's switch let go.
            *" lid "*)
                {
                    systemctl --user stop tide-lid-inhibit.service >/dev/null 2>&1
                    # Lock set over IPC holds the lid switch; gone with qs,
                    # as the idle one is.
                    until test -e "\$XDG_RUNTIME_DIR/lid-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/lid-set"
                    systemctl --user start tide-lid-inhibit.service >/dev/null 2>&1
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            # The clipboard history's settings, for tide clipboard store.
            *" clipboard "*) mkdir -p "\$HOME/.config/hypr" && printf '%s\n' "# Written by tide's settings panel (SPEC.md §16); edit clipboard.local.json instead." history=on max_items=100 max_age_days=7 >"\$HOME/.config/hypr/tide-clipboard.conf" ;;
        esac
        case " ${7-$all_runs} " in
            # Start at login's empty list, run and recorded.
            *" startup "*) systemctl --user show -p InvocationID --value graphical-session.target >"\$XDG_RUNTIME_DIR/tide-startup-ran" ;;
        esac
        case " ${7-$all_runs} " in
            *" outputs "*)
                hyprctl monitors all -j >/dev/null 2>&1 &
                {
                    mkdir -p "\$HOME/.config/hypr" "\$HOME/.config/tide" &&
                        printf '%s\n' 'return {' '}' >"\$HOME/.config/hypr/tide-outputs.lua" &&
                        hyprctl eval 'conf_outputs.reload()' >/dev/null 2>&1
                    # Settings made over IPC, as the Displays page makes
                    # them; gone with qs, as the idle one is.
                    until test -e "\$XDG_RUNTIME_DIR/outputs-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/outputs-set"
                    printf '{\n  "monitors": {\n    "Spare": {\n      "scale": 2\n    },\n    "Headless": {\n      "scale": 1.5,\n      "position": "auto-left"\n    }\n  }\n}\n' >"\$HOME/.config/tide/outputs.local.json"
                    printf '%s\n' 'return {' '    ["desc:Headless"] = { scale = 1.5, position = "auto-left" },' '    ["desc:Spare"] = { scale = 2 },' '}' >"\$HOME/.config/hypr/tide-outputs.lua"
                    hyprctl eval 'conf_outputs.reload()' >/dev/null 2>&1
                    until test -e "\$XDG_RUNTIME_DIR/outputs-reset"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/outputs-reset"
                    printf '{\n  "monitors": {\n    "Headless": {\n      "scale": 1.5,\n      "position": "auto-left"\n    }\n  }\n}\n' >"\$HOME/.config/tide/outputs.local.json"
                    printf '%s\n' 'return {' '    ["desc:Headless"] = { scale = 1.5, position = "auto-left" },' '}' >"\$HOME/.config/hypr/tide-outputs.lua"
                    hyprctl eval 'conf_outputs.reload()' >/dev/null 2>&1
                    hyprctl monitors all -j >/dev/null 2>&1
                } &
                ;;
        esac
        case " ${7-$all_runs} " in
            *" input "*)
                {
                    mkdir -p "\$HOME/.config/hypr" "\$HOME/.config/tide" &&
                        printf '%s\n' '    mouse = {},' >"\$HOME/.config/hypr/tide-input.lua" &&
                        hyprctl eval 'conf_input.reload()' >/dev/null 2>&1
                    # Settings made over IPC, as the Mouse, Touchpad and Keyboard pages
                    # make them; gone with qs, as the idle one is.
                    until test -e "\$XDG_RUNTIME_DIR/input-set"; do
                        kill -0 \$\$ 2>/dev/null || exit 0
                        sleep 0.1
                    done
                    rm "\$XDG_RUNTIME_DIR/input-set"
                    printf '{\n  "mouse": {\n    "speed": 0.5,\n    "leftHanded": ${12:-false}\n  },\n  "touchpad": {\n    "tapToClick": false\n  },\n  "keyboard": {\n    "layout": "us,de"\n  },\n  "devices": {\n    "logitech-usb-receiver": {\n      "speed": 0.25,\n      "repeatRate": 40\n    }\n  }\n}\n' >"\$HOME/.config/tide/input.local.json"
                    printf '%s\n' '    mouse = { sensitivity = 0.5, left_handed = ${12:-false} },' '    touchpad = { tap_to_click = false },' '    keyboard = { kb_layout = "us,de" },' '    devices = {' '        ["logitech-usb-receiver"] = { sensitivity = 0.25, repeat_rate = 40 },' '    },' >"\$HOME/.config/hypr/tide-input.lua"
                    hyprctl eval 'conf_input.reload()' >/dev/null 2>&1
                } &
                ;;
        esac
    else
        case " ${7-$all_runs} " in
            *" keyboards "*)
                hyprctl devices -j >/dev/null 2>&1 &
                # And the keyboards for the field's focus, and the watch
                # on udev for their coming and going.
                if ! test -e "\$(dirname "\$0")/no-keyboard-watch"; then
                    tide keyboards >/dev/null 2>&1 &
                    udevadm monitor --udev --subsystem-match=input --subsystem-match=power_supply >/dev/null 2>&1 &
                fi
                # And Caps Lock, for "Caps Lock is on" under the field.
                if ! test -e "\$(dirname "\$0")/no-caps-lock"; then
                    tide caps-lock >/dev/null 2>&1 &
                fi
                ;;
        esac
    fi
# In tidewm's session, it asks tidewm for its workspaces, monitors and
# windows, and listens to it, as Quickshell's I3 module and TidewmData do,
# naming home in again (tidewm_client.py); and as the shell, asks
# tide-msg for the window tree, the mice and touchpads, the key bindings
# and the monitors, keeps home, and writes tidewm's settings files and has
# tidewm reload them. Each of DIR/tidewm-treeless, tidewm-no-files and
# tidewm-asks-hyprland makes it skip the tree, write no files, or run
# hyprctl too.
elif test -n "\$SWAYSOCK" && test "\$1" = -p; then
    # Every face listens for a wake from sleep, for its clocks, unless
    # DIR/no-wake-watch is there.
    if ! test -e "\$(dirname "\$0")/no-wake-watch"; then
        gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 >/dev/null 2>&1 &
    fi
    # The lock there listens only for tidewm's input events, and asks
    # tide-msg for the keyboard as it starts and again on each input event
    # (tidewm_client.py), unless DIR/tidewm-lock-deaf is there, when it
    # doesn't listen, or DIR/tidewm-lock-ignores, when it listens but
    # asks nothing more.
    python3 "\$(dirname "\$0")/tidewm_client.py" lock &
    until test -e "\$XDG_RUNTIME_DIR/tidewm_client.ready"; do sleep 0.1; done
    rm "\$XDG_RUNTIME_DIR/tidewm_client.ready" || exit 1
    tide-msg --type get_inputs >/dev/null 2>&1
elif test -n "\$SWAYSOCK"; then
    python3 "\$(dirname "\$0")/tidewm_client.py" &
    if test "\$1" = -c && ! test -e "\$(dirname "\$0")/tidewm-layout-deaf"; then
        tide-msg --subscribe layout >/dev/null 2>&1 &
    fi
    until test -e "\$XDG_RUNTIME_DIR/tidewm_client.ready"; do sleep 0.1; done
    rm "\$XDG_RUNTIME_DIR/tidewm_client.ready" || exit 1
    if test "\$1" = -c && ! test -e "\$(dirname "\$0")/tidewm-layout-deaf"; then
        until test -e "\$XDG_RUNTIME_DIR/tide_msg_sub.ready"; do sleep 0.1; done
        rm "\$XDG_RUNTIME_DIR/tide_msg_sub.ready" || exit 1
    fi
    if test "\$1" = -c; then
        if ! test -e "\$(dirname "\$0")/tidewm-treeless"; then
            tide-msg --type get_tree >/dev/null 2>&1 &
        fi
        tide-msg --type get_inputs >/dev/null 2>&1 &
        tide-msg --type get_bindings >/dev/null 2>&1 &
        tide-msg --type get_outputs >/dev/null 2>&1 &
        tide-msg --outdated >/dev/null 2>&1 &
        tide-msg persist workspace in >/dev/null 2>&1 &
        if test -e "\$(dirname "\$0")/tidewm-asks-hyprland"; then
            hyprctl activewindow -j >/dev/null 2>&1 &
        fi
        {
            if ! test -e "\$(dirname "\$0")/tidewm-no-files"; then
                mkdir -p "\$HOME/.config/tidewm" &&
                    for page in input appearance outputs layouts floating; do
                        printf '# Written by tide from %s.json and %s.local.json\n' "\$page" "\$page" >"\$HOME/.config/tidewm/tide-\$page.conf"
                    done
            fi
            tide-msg --if-current reload >/dev/null 2>&1
        } &
    fi
fi
case "\$1" in
    -c) config=shell ;;
    *) config=\$(basename "\$2" .qml) ;;
esac
# As the lock, it locks the screen: loaded, it records its pid, and once
# it's gone without unlocking, the screen stays locked, as sway keeps it,
# so the stand-in grim sees only that. The unlock step's lock unlocks it.
if test "\$config" = lock; then
    if test -n "\$WAYLAND_DEBUG"; then
        rm -f "\$XDG_RUNTIME_DIR/locked"
    else
        echo \$\$ >"\$XDG_RUNTIME_DIR/locked"
    fi
fi
# As the shell, with no wallpaper to draw, it records none for the lock,
# and dark.
if test "\$config" = shell && ! test -e "\$(dirname "\$0")/no-wallpaper-record"; then
    printf '\nfill\ndark\n' >"\$XDG_RUNTIME_DIR/tide-wallpaper"
fi
# And, given a folder for it, its look for the greeter, unless DIR/no-look
# is there.
if test "\$config" = shell && test -n "\$TIDE_LOOK_DIR" && ! test -e "\$(dirname "\$0")/no-look"; then
    printf '{\n  "mode": "schedule",\n  "darkWallpaper": {}\n}\n' >"\$TIDE_LOOK_DIR/\$USER/look.json"
fi
if test -f "\$(dirname "\$0")/load-\$config.txt"; then
    cat "\$(dirname "\$0")/load-\$config.txt"
fi
cat "\$(dirname "\$0")/load.txt"
# As the shell, it says it read the desktop entries' OnlyShowIn, unless
# DIR/no-show-in is there.
if { test "\$config" = shell || test "\$config" = kde; } && ! test -e "\$(dirname "\$0")/no-show-in"; then
    echo '  INFO qml: tide: launcher: read OnlyShowIn and NotShowIn for 1 desktop entries'
fi
# As the lock, it names a clocks.local.json whose hour24 isn't true or
# false, as the lock does once it has read it.
if test "\$config" = lock && test -z "\$WAYLAND_DEBUG" && ! test -e "\$(dirname "\$0")/lock-takes-any-clocks" &&
    test -f "\$HOME/.config/tide/clocks.local.json" && grep -qF '"hour24": "no"' "\$HOME/.config/tide/clocks.local.json"; then
    echo '  WARN qml: tide-lock: clocks.local.json: hour24 must be true or false; the clock keeps its last settings'
fi
# And a wallpaper record that names a relative path.
if test "\$config" = lock && test -z "\$WAYLAND_DEBUG" && ! test -e "\$(dirname "\$0")/lock-takes-any-wallpaper" &&
    test "\$(cat "\$XDG_RUNTIME_DIR/tide-wallpaper" 2>/dev/null)" = wallpaper.png; then
    echo "  WARN qml: tide-lock: \$XDG_RUNTIME_DIR/tide-wallpaper: expected a file's absolute path or a color, on a line of its own; no wallpaper"
fi
if test -n "\$WAYLAND_DEBUG" && test "\$1" = -c; then
    ${5:-$launcher}
fi
if test -n "\$WAYLAND_DEBUG" && test "\$config" = kde; then
    ${15:-$kde_launcher}
fi
# As the shell, it reloads when make install-shell asks, saying so as
# Quickshell does; gone with qs, as the idle one is.
if test "\$config" = shell && test -z "\$WAYLAND_DEBUG"; then
    {
        until test -e "\$XDG_RUNTIME_DIR/reload"; do
            kill -0 \$\$ 2>/dev/null || exit 0
            sleep 0.1
        done
        rm "\$XDG_RUNTIME_DIR/reload"
        echo '  INFO: Reloading configuration...'
        cat "\$(dirname "\$0")/load.txt"
    } &
fi
# Reaps what it started as each ends, until it's killed.
wait
exec sleep 3600
EOF
    cat >"$1/hyprland_client.py" <<'EOF'
import os, socket, sys, time
directory = os.path.join(os.environ["XDG_RUNTIME_DIR"], "hypr", os.environ["HYPRLAND_INSTANCE_SIGNATURE"])
held = []
if sys.argv[1] != "deaf":
    held.append(socket.socket(socket.AF_UNIX))
    held[-1].connect(directory + "/.socket2.sock")
for request in ["j/status"] if sys.argv[1] == "windowless" else ["j/status", "j/clients"]:
    held.append(socket.socket(socket.AF_UNIX))
    held[-1].connect(directory + "/.socket.sock")
    held[-1].sendall(request.encode())
open(os.environ["XDG_RUNTIME_DIR"] + "/hyprland_client.ready", "w").close()
# Gone with the qs that started it.
parent = os.getppid()
while os.getppid() == parent:
    time.sleep(0.2)
EOF
    # Quickshell's I3 module and TidewmData on tidewm's IPC: the module
    # subscribes to workspaces and monitors, asks for both, and names home
    # in again as the shell does once tidewm has renamed it, unless
    # DIR/tidewm-keeps-rename is there; TidewmData subscribes to windows,
    # workspaces and ticks, unless DIR/tidewm-deaf is there (LayoutData
    # runs tide-msg --subscribe layout directly). Each holds its
    # connection, as Quickshell does, until qs is gone.
    cat >"$1/tidewm_client.py" <<'EOF'
import os, socket, struct, sys, time
here = os.path.dirname(os.path.abspath(__file__))
run = os.environ["XDG_RUNTIME_DIR"]
def message(kind, payload=""):
    data = payload.encode()
    return b"i3-ipc" + struct.pack("=II", len(data), kind) + data
held = [socket.socket(socket.AF_UNIX)]
held[-1].connect(os.environ["SWAYSOCK"])
if sys.argv[1:] == ["lock"]:
    import subprocess
    if not os.path.exists(os.path.join(here, "tidewm-lock-deaf")):
        held[-1].sendall(message(2, '["input"]'))
    open(run + "/tidewm_client.ready", "w").close()
    ignores = os.path.exists(os.path.join(here, "tidewm-lock-ignores"))
    held[-1].settimeout(0.2)
    data = b""
    parent = os.getppid()
    while os.getppid() == parent:
        try:
            chunk = held[-1].recv(65536)
        except socket.timeout:
            continue
        if not chunk:
            break
        data += chunk
        # Each message: the magic, its length and type, then its body; an
        # input event asks for the keyboard again.
        while len(data) >= 14 and len(data) >= 14 + struct.unpack("=I", data[6:10])[0]:
            size, kind = struct.unpack("=II", data[6:14])
            data = data[14 + size:]
            if kind == 0x80000015 and not ignores:
                subprocess.run(["tide-msg", "--type", "get_inputs"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    sys.exit(0)
requests = message(2, '["workspace","output"]') + message(1) + message(3)
if not os.path.exists(os.path.join(here, "tidewm-keeps-rename")):
    requests += message(0, "rename workspace mail to in")
held[-1].sendall(requests)
if not os.path.exists(os.path.join(here, "tidewm-deaf")):
    held.append(socket.socket(socket.AF_UNIX))
    held[-1].connect(os.environ["SWAYSOCK"])
    held[-1].sendall(message(2, '["window","workspace","tick"]'))
# A workspace key's command, from a pipe the fake qs writes it to: sent on
# Quickshell's own connection, unless DIR/tidewm-keys-silent is there, and
# then said to be sent on a second pipe, which the fake qs waits on.
import threading
silent = os.path.exists(os.path.join(here, "tidewm-keys-silent"))
for pipe in ("tidewm-command", "tidewm-sent"):
    if not os.path.exists(run + "/" + pipe):
        os.mkfifo(run + "/" + pipe)
def relay():
    while True:
        with open(run + "/tidewm-command") as f:
            command = f.read().strip()
        if command and not silent:
            held[0].sendall(message(0, command))
        with open(run + "/tidewm-sent", "w") as f:
            f.write("sent\n")
threading.Thread(target=relay, daemon=True).start()
open(run + "/tidewm_client.ready", "w").close()
# Super+Z's minimize, of draft, which tidewm's events opened and focused
# last, or of Firefox, focused before them, with DIR/tidewm-stale-focus.
target = 11 if os.path.exists(os.path.join(here, "tidewm-stale-focus")) else 23
parent = os.getppid()
while os.getppid() == parent:
    if os.path.exists(run + "/tidewm-minimize"):
        held[0].sendall(message(0, f"[con_id={target}] minimize enable"))
        os.remove(run + "/tidewm-minimize")
    time.sleep(0.1)
EOF
    # tide-msg as the go stub builds it: as the real one, it asks tidewm at
    # SWAYSOCK one thing, prints a query's reply, follows --subscribe
    # events until tidewm closes the socket, and exits 1 for a command
    # tidewm refused, so a stand-in that doesn't answer at once hangs it.
    cat >"$1/tide_msg.py" <<'EOF'
import json, os, socket, struct, sys
queries = {"get_workspaces": 1, "get_outputs": 3, "get_tree": 4, "get_version": 7, "get_config": 9,
           "get_inputs": 100, "get_seats": 101, "get_bindings": 200,
           "get_named_bindings": 201}
args = sys.argv[1:]
# No tidewm is installed here, so the one running isn't older than it.
if args == ["--outdated"]:
    sys.exit(1)
if args[:1] == ["--if-current"]:
    args = args[1:]
if args[:1] == ["--subscribe"] and len(args) == 2:
    kind, payload = 2, json.dumps(args[1].split(","))
elif args[:1] == ["--type"] and len(args) == 2 and args[1] in queries:
    kind, payload = queries[args[1]], ""
else:
    kind, payload = 0, " ".join(args[1:] if args[:1] == ["--"] else args)
conn = socket.socket(socket.AF_UNIX)
conn.connect(os.environ["SWAYSOCK"])
data = payload.encode()
conn.sendall(b"i3-ipc" + struct.pack("=II", len(data), kind) + data)
if kind == 2 and os.environ.get("XDG_RUNTIME_DIR"):
    open(os.path.join(os.environ["XDG_RUNTIME_DIR"], "tide_msg_sub.ready"), "w").close()
def read(n):
    data = b""
    while len(data) < n:
        chunk = conn.recv(n - len(data))
        if not chunk:
            sys.exit("tide-msg: no reply")
        data += chunk
    return data
size, _ = struct.unpack("=II", read(14)[6:])
reply = read(size).decode()
if kind == 2:
    if not json.loads(reply).get("success"):
        sys.exit("tide-msg: refused")
    while True:
        try:
            hdr = read(14)
        except SystemExit:
            sys.exit(0)
        sz, _ = struct.unpack("=II", hdr[6:])
        print(read(sz).decode(), flush=True)
if kind != 0:
    print(reply)
    sys.exit(0)
failed = [r["error"] for r in json.loads(reply) if not r["success"]]
if failed:
    sys.exit(f"tide-msg: {payload}: {'; '.join(failed)}")
EOF
    # A greeter on greetd's IPC: each password wtype types is an attempt,
    # whatever wtype types next answers greetd's next prompt, and a login
    # starts a session, as $1 says: `tide`, as it should; `alpha`, the
    # wrong one; `forgetful`, tide without remembering it; `stays`,
    # nothing; `codeless`, tide without answering the prompt after the
    # password; `unshown`, tide without saying it's on screen, which the
    # rest do first.
    cat >"$1/greeter_client.py" <<'EOF'
import json, os, socket, struct, sys, time
mode = sys.argv[1]
if mode != "unshown":
    open(os.path.join(os.environ["XDG_RUNTIME_DIR"], "tide-greeter-shown"), "w").close()
header = struct.Struct("=I")
conn = socket.socket(socket.AF_UNIX)
conn.connect(os.environ["GREETD_SOCK"])
def read(n):
    data = b""
    while len(data) < n:
        chunk = conn.recv(n - len(data))
        if not chunk:
            sys.exit("greetd hung up")
        data += chunk
    return data
def ask(request):
    data = json.dumps(request).encode()
    conn.sendall(header.pack(len(data)) + data)
    return json.loads(read(header.unpack(read(header.size))[0]))
typed = os.path.join(os.environ["XDG_RUNTIME_DIR"], "typed")
def take():
    while not os.path.exists(typed) or os.path.getsize(typed) == 0:
        time.sleep(0.1)
    with open(typed) as f:
        text = f.read().rstrip("\n")
    os.remove(typed)
    return text
while True:
    password = take()
    ask({"type": "create_session", "username": "probe"})
    reply = ask({"type": "post_auth_message_response", "response": password})
    while reply["type"] == "auth_message" and mode != "codeless":
        reply = ask({"type": "post_auth_message_response", "response": take()})
    if reply["type"] == "error":
        ask({"type": "cancel_session"})
        continue
    if mode == "stays":
        time.sleep(3600)
    session = "alpha" if mode == "alpha" else "tide"
    if mode != "forgetful":
        state = os.path.join(os.environ["HOME"], ".local/state/tide-greeter")
        os.makedirs(state, exist_ok=True)
        with open(os.path.join(state, "last.json"), "w") as f:
            f.write(json.dumps({"user": "probe", "session": session}, separators=(",", ":")) + "\n")
    env = ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_DESKTOP=" + session]
    if session == "tide":
        env.append("XDG_CURRENT_DESKTOP=tide:Hyprland")
    cmd = "tide-session hyprland" if session == "tide" else "alpha-session"
    ask({"type": "start_session", "cmd": [cmd], "env": env})
    break
EOF
    cat >"$1/wtype" <<'EOF'
#!/bin/sh
if test "$1" = -s; then
    exec sleep 3600
fi
# Keys pressed by name (-k) are a line of their own.
if test "$1" = -k; then
    printf '%s\n' "$*" >>"$(dirname "$0")/typed"
    printf '%s\n' "$LANG" >>"$(dirname "$0")/typed-lang"
    printf '%s\n' "$*" >"$XDG_RUNTIME_DIR/typed"
    exit 0
fi
printf '%s' "$1" >>"$(dirname "$0")/typed"
printf '%s\n' "$LANG" >>"$(dirname "$0")/typed-lang"
printf '%s' "$1" >"$XDG_RUNTIME_DIR/typed"
EOF
    cat >"$1/notify-send" <<'EOF'
#!/bin/sh
summary=
while test $# -gt 0; do
    case $1 in
        -p) ;;
        -a | -i | -u) shift ;;
        *) test -n "$summary" || summary=$1 ;;
    esac
    shift
done
mkdir -p "$HOME/.local/state/tide" || exit 1
printf '{"summary":"%s"}\n' "$summary" >>"$HOME/.local/state/tide/notifications.json"
echo 1
EOF
    cat >"$1/go" <<EOF
#!/bin/sh
# As the integration test runs it: go build -buildvcs=false -o OUT ./cmd/tide-tz,
# then the same for ./cmd/tide-greetd, which the stand-in greeter never runs,
# and ./cmd/tide-msg, which is tide_msg.py.
case "\$1 \$2 \$3 \$5" in
"build -buildvcs=false -o ./cmd/tide-tz") printf '#!/bin/sh\n%s\n' '${8:-:}' >"\$4" ;;
"build -buildvcs=false -o ./cmd/tide-greetd") printf '#!/bin/sh\n' >"\$4" ;;
"build -buildvcs=false -o ./cmd/tide-msg") printf '#!/bin/sh\nexec python3 %s "\$@"\n' "\$(dirname "\$0")/tide_msg.py" >"\$4" ;;
*) exit 2 ;;
esac
chmod +x "\$4"
EOF
    chmod +x "$1/sway" "$1/qs" "$1/wtype" "$1/notify-send" "$1/go" "$1/grim" || exit 1
}

# run DIR [VAR=VALUE...]: the integration test with DIR's stand-ins, a 2 s limit,
# Quickshell required, so a missing stand-in fails instead of skipping, and
# any settings given. Sets $out, $code and $took (seconds).
run() {
    _dir=$1
    shift
    _start=$(date +%s)
    out=$(env PATH="$_dir:$PATH" TIDE_REQUIRE_QS=1 TIDE_STEP_WAIT=2 "$@" sh shell/integration_test.sh 2>&1)
    code=$?
    took=$(($(date +%s) - _start))
}

# What a launcher says and does once the launch step opens it: it takes the
# keyboard, then, once the query is typed, runs the app. Then the settings
# panel does the same once it's opened and its keys are typed, running the
# Network page's app, and the picker, copying the character named.
opened='until test -e "$XDG_RUNTIME_DIR/launcher-open"; do sleep 0.1; done'
focused="echo '[1.0] {Default Queue} wl_keyboard#3.enter(1, wl_surface#2, array[0])'"
typed='until test -s "$XDG_RUNTIME_DIR/typed"; do sleep 0.1; done; rm "$XDG_RUNTIME_DIR/typed"'
ran="$opened; $focused; $typed; tide launch --app tide-test-probe -- tide-test-probe --flag"
settings_opened='until test -e "$XDG_RUNTIME_DIR/settings-open"; do sleep 0.1; done'
# shown PAGE: the launcher, opened again, takes the keyboard, and once its
# query is typed, the settings panel opens on PAGE and takes the keyboard.
# As settings_opened waits for the panel's opening, this waits for the
# launcher's second, which the test asks for over IPC.
reopened='until test -e "$XDG_RUNTIME_DIR/launcher-reopen"; do sleep 0.1; done'
shown() {
    printf '%s; %s; %s; echo %s >"$XDG_RUNTIME_DIR/settings-page"; %s' "$reopened" "$focused" "$typed" "$1" "$focused"
}
mouse_shown=$(shown mouse)
picker_opened='until test -e "$XDG_RUNTIME_DIR/picker-open"; do sleep 0.1; done'
# picked CHAR: the picker opens, takes the keyboard, and copies CHAR once
# its query is typed.
picked() {
    printf '%s; %s; %s; tide clipboard put %s' "$picker_opened" "$focused" "$typed" "$1"
}
settings_ran="$ran; $mouse_shown; $settings_opened; $focused; $typed; tide launch -- nm-connection-editor; $(picked é)"
# Then the share picker opens on tide-share-picker's pipe, takes the
# keyboard, and once its keys are typed, writes ANSWER there.
share_opened='until test -s "$XDG_RUNTIME_DIR/sharepicker-open"; do sleep 0.1; done'
shared() {
    printf '%s; %s; %s; printf "%%s\\n" "%s" >"$(cat "$XDG_RUNTIME_DIR/sharepicker-open")"' \
        "$share_opened" "$focused" "$typed" "$1"
}
shared_ran="$settings_ran; $(shared '[SELECTION]r/window:7')"
# Then Super+Return's name prompt opens, takes the keyboard, and once its
# name is typed, goes to NAME, as Quickshell logs a dispatch it couldn't
# make with no Hyprland, and is gone, unless STAYS.
prompt_opened='until test -s "$XDG_RUNTIME_DIR/prompt-open"; do sleep 0.1; done'
went() {
    printf '%s; %s; %s; %s echo '"'"'  WARN quickshell.hyprland.ipc: Failed to request dispatch of "workspace name:%s"'"'"'' \
        "$prompt_opened" "$focused" "$typed" "${2:-rm \"\$XDG_RUNTIME_DIR/prompt-open\";}" "$1"
}
launcher="$shared_ran; $(went notes)"
# What the launcher on Plasma does once the kde step starts it: Meta+Space
# opens it, it takes the keyboard, and once the query is typed, runs Café
# Probe through kstart; then again for the System Settings page.
kde_toggled='until test -e "$XDG_RUNTIME_DIR/kde-toggle"; do sleep 0.1; done'
kde_retoggled='until test -e "$XDG_RUNTIME_DIR/kde-retoggle"; do sleep 0.1; done'
kde_ran() {
    printf '%s; %s; %s; kstart %s; %s; %s; %s; kstart %s' \
        "$kde_toggled" "$focused" "$typed" "$1" "$kde_retoggled" "$focused" "$typed" "$2"
}
# Then its Windows tab opens, takes the keyboard, reads KWin's windows and,
# once the query is typed, brings one up through busctl (the integration
# test's stand-in); then its Workspaces tab goes to a desktop, and its
# Attention tab brings up the window that wants attention.
kde_tab() {
    printf 'until test -e "$XDG_RUNTIME_DIR/switcher-%s"; do sleep 0.1; done; %s; echo "  INFO: tide: launcher: read 2 of KWin'"'"'s windows, 1 wanting attention, and 2 desktops"; %s; busctl --user %s' \
        "$1" "$focused" "$typed" "$2"
}
# Then Meta+Return's name prompt opens twice, each time taking the
# keyboard and reading KWin's desktops: it goes to "re", then makes "oc"
# after the last and goes to it. Then Meta+Shift+Return's opens, and moves
# the window to "re" by loading, running and unloading a KWin script.
kde_prompt() {
    printf 'until test -e "$XDG_RUNTIME_DIR/%s"; do sleep 0.1; done; %s; busctl --user --json=short get-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager desktops current >/dev/null; %s; %s' \
        "$1" "$focused" "$typed" "$2"
}
kde_vdm='org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager'
kde_scripting='org.kde.KWin /Scripting org.kde.kwin.Scripting'
kde_moved="busctl --user call $kde_scripting unloadScript s tide-move; busctl --user call $kde_scripting loadScript ss \"\$XDG_RUNTIME_DIR/tide-move.x.js\" tide-move >/dev/null; busctl --user call org.kde.KWin /Scripting/Script3 org.kde.kwin.Script run; busctl --user call $kde_scripting unloadScript s tide-move"
kde_prompts="$(kde_prompt prompt-go "busctl --user set-property $kde_vdm current s d2"); $(kde_prompt prompt-rego "busctl --user -- call $kde_vdm createDesktop us 2 oc; busctl --user set-property $kde_vdm current s d3"); $(kde_prompt prompt-move "$kde_moved")"
kde_tabs="$(kde_tab windows 'call org.kde.KWin /WindowsRunner org.kde.krunner1 Run ss "0_{w1}" ""'); $(kde_tab workspaces 'set-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager current s d2'); $(kde_tab attention 'call org.kde.KWin /WindowsRunner org.kde.krunner1 Run ss "0_{w2}" ""')"
# Before any of that, as it starts, it gives tide's decoration the Borders
# settings that differ from kwinrc's, and has KWin read them, through the
# integration test's stand-ins.
kde_wrote() {
    printf 'kwriteconfig6 --file kwinrc --group tide-decoration --key %s; ' "Shadows all" "ShadowSize 8" "BorderWidth 2"
}
kde_reconfigured='busctl --user call org.kde.KWin /KWin org.kde.KWin reconfigure'
kde_borders="$(kde_wrote)$kde_reconfigured"
kde_launcher="$kde_borders; $(kde_ran "--application tide-test-probe" "--application kcm_tidezebra"); $kde_tabs; $kde_prompts"
# What a greeter does once the login step starts it: it takes the keyboard,
# then logs in on the passwords typed, as greeter_client.py's MODE says.
login_as() {
    printf '%s; python3 "$(dirname "$0")/greeter_client.py" %s; exit 0' "$focused" "$1"
}
greeter=$(login_as tide)

loaded="  INFO: Configuration Loaded"

# Each case_N is a case of its own, run in a process of its own (below).
# Their bodies are left unindented: some hold multi-line strings and here
# documents, which indenting would change.

case_1() {
stubs "$tmp/clean" "exit 0" "  INFO: Configuration Loaded"
run "$tmp/clean"
check "a shell that loads and answers passes" test "$code" -eq 0
check "and says it wrote hypridle's timings" contains "$out" "ok: the shell writes hypridle's timings, and a new one, and restarts it each time"
check "and the mouse, touchpad and keyboard settings" contains "$out" "ok: the shell writes the mouse, touchpad and keyboard settings, and new ones, and applies them each time"
check "and the clocks" contains "$out" "ok: the shell changes the clocks as the Clocks page asks, and looks them up"
check "and the layouts" contains "$out" "ok: the shell writes the layout settings, and new ones, and applies them"
check "and the appearance settings" contains "$out" "ok: the shell sets the Appearance page's settings, applies the dim, and refuses one that wouldn't work"
check "and the displays" contains "$out" "ok: the shell writes the display settings, and new ones, and applies them"
check "and that make install-shell reloads it once" contains "$out" "ok: make install-shell over the running shell reloads it once, after every file"
check "and says the lock loaded" contains "$out" "ok: Quickshell loads the lock"
check "and named a clocks.local.json it can't take" contains "$out" "ok: the lock names a clocks.local.json it can't take, and keeps its clock's settings"
check "and a wallpaper record it can't take" contains "$out" "ok: the lock names a wallpaper record it can't take"
check "and says the greeter loaded" contains "$out" "ok: Quickshell loads the greeter"
check "and the shell in tidewm's session" contains "$out" "ok: Quickshell loads the shell in tidewm's session"
check "with tidewm's files written and home named again" contains "$out" "ok: in tidewm's session, the shell writes tidewm's settings files, and names home again"
}

case_2() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean" TIDE_KEEP_LOG="$tmp/kept.log"
check "a log asked for is kept" test "$code" -eq 0
check "with Quickshell's lines in it" grep -q 'Configuration Loaded' "$tmp/kept.log"
}

case_3() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean" TIDE_KEEP_LOG="$tmp/no-such-dir/kept.log"
check "a log that can't be kept fails a run that passed" test "$code" -ne 0
check "and says so" contains "$out" "couldn't keep the logs in $tmp/no-such-dir/kept.log"
}

case_4() {
stubs "$tmp/reports" "exit 0" "  WARN scene: @Bar.qml[31:-1]: ReferenceError: x is not defined
  INFO: Configuration Loaded"
run "$tmp/reports"
check "a shell whose file reports an error fails" test "$code" -ne 0
check "and names the report" contains "$out" "@Bar.qml[31:-1]: ReferenceError"
}

case_5() {
stubs "$tmp/stuck" "exec sleep 3600" "  INFO: Configuration Loaded"
run "$tmp/stuck"
check "a shell that loads but never answers IPC fails" test "$code" -ne 0
check "and says so" contains "$out" "didn't answer IPC within 2 s"
check "within the limit, not hanging ($took s)" test "$took" -lt 30
}

case_6() {
stubs "$tmp/broken" "exit 0" " ERROR: Failed to load configuration"
run "$tmp/broken"
check "a shell that fails to load fails" test "$code" -ne 0
check "and shows Quickshell's log" contains "$out" "Failed to load configuration"
}

case_7() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean"
check "a launcher that runs the app typed passes" contains "$out" "ok: the launcher finds an app by a query without its accent, and runs it"
check "having typed the query and Enter" test "$(head -n 1 "$tmp/clean/typed")" = cafepro
check "and the launcher's Mouse settings opens the Mouse page" contains "$out" "ok: the launcher's Mouse settings opens the settings panel on its Mouse page"
check "having typed mouse and Enter" test "$(sed -n 2p "$tmp/clean/typed")" = mouse
check "and a settings panel that opens the Network page's app passes" contains "$out" "ok: the settings panel changes page with the arrows and opens the page's app"
check "having pressed Down twice and Enter" test "$(sed -n 3p "$tmp/clean/typed")" = "-k Down -k Down -k Return"
check "and openPage keys shows Keyboard" contains "$out" "ok: the settings panel's openPage keys opens its Keyboard page"
check "and a picker that copies the character named passes" contains "$out" "ok: the picker finds a character by name and copies it"
check "having typed its name and Enter" test "$(sed -n 4p "$tmp/clean/typed")" = "e acute"
check "and a share picker that answers the window chosen passes" contains "$out" "ok: the share picker answers tide-share-picker's pipe with the window chosen"
check "having pressed Right and Enter" test "$(sed -n 5p "$tmp/clean/typed")" = "-k Right -k Return"
check "and a name prompt that goes to the workspace named passes" contains "$out" "ok: Super+Return's name prompt opens with no window focused, and Enter goes to a new workspace"
check "having typed its name and Enter" test "$(sed -n 6p "$tmp/clean/typed")" = notes
check "and a launcher on Plasma that runs what's typed passes" contains "$out" "ok: the launcher on Plasma runs an app, and a System Settings page hidden from menus, through kstart"
check "having typed an app's query, then a settings page's" test "$(sed -n 7,8p "$tmp/clean/typed")" = "cafepro
zebra"
check "then a window's on the Windows tab, and a desktop's on Workspaces" test "$(sed -n 9,10p "$tmp/clean/typed")" = "probe
re"
check "and a name prompt on Plasma that goes to a desktop by name passes" contains "$out" "ok: on Plasma, Super+Return's name prompt goes to a desktop by name, making one that's new"
check "having typed a desktop's name, then a new one's, then where to move the window" test "$(sed -n 12,14p "$tmp/clean/typed")" = "re
oc
re"
check "and a move prompt on Plasma that runs a KWin script passes" contains "$out" "ok: on Plasma, Super+Shift+Return's name prompt moves the window by a KWin script"
}

case_8() {
stubs "$tmp/picker-wrong" "exit 0" "  INFO: Configuration Loaded" ":" "$ran; $mouse_shown; $settings_opened; $focused; $typed; tide launch -- nm-connection-editor; $(picked á); $(shared '[SELECTION]r/window:7')"
run "$tmp/picker-wrong"
check "a picker that copies the wrong character fails" test "$code" -ne 0
check "and says what it copied" contains "$out" "the picker should copy é with \`tide clipboard put é\`; it ran \`tide clipboard put á\`"
}

case_9() {
stubs "$tmp/runs-nothing" "exit 0" "$loaded" ":" "$opened; $focused; $typed"
run "$tmp/runs-nothing"
check "a launcher that runs nothing fails" test "$code" -ne 0
check "and says so" contains "$out" "the launcher didn't run Café Probe in 2 s"
check "within the limit ($took s)" test "$took" -lt 30
}

case_10() {
stubs "$tmp/runs-wrong" "exit 0" "$loaded" ":" "$opened; $focused; $typed; tide launch -- other"
run "$tmp/runs-wrong"
check "a launcher that runs the wrong app fails" test "$code" -ne 0
check "and says what it ran" contains "$out" "it ran \`tide launch -- other\`"
}

case_11() {
stubs "$tmp/launcher-unfocused" "exit 0" "$loaded" ":" "$opened"
run "$tmp/launcher-unfocused"
check "a launcher that never takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the launcher didn't take the keyboard in 2 s"
}

case_80() {
stubs "$tmp/mouse-nothing" "exit 0" "$loaded" ":" "$ran; $reopened; $focused; $typed"
run "$tmp/mouse-nothing"
check "a launcher whose Mouse settings opens nothing fails" test "$code" -ne 0
check "and says so" contains "$out" "the settings panel the launcher's Mouse settings opens didn't take the keyboard in 2 s"
}

case_81() {
stubs "$tmp/mouse-wrong" "exit 0" "$loaded" ":" "$ran; $(shown idle)"
run "$tmp/mouse-wrong"
check "a launcher whose Mouse settings opens another page fails" test "$code" -ne 0
check "and says which" contains "$out" "the launcher's Mouse settings should open the settings panel on its Mouse page; it shows \"idle\""
}

case_12() {
stubs "$tmp/settings-nothing" "exit 0" "$loaded" ":" "$ran; $mouse_shown; $settings_opened; $focused; $typed"
run "$tmp/settings-nothing"
check "a settings panel that runs nothing fails" test "$code" -ne 0
check "and says so" contains "$out" "the settings panel didn't open the Network page's app in 2 s"
}

case_13() {
stubs "$tmp/settings-wrong" "exit 0" "$loaded" ":" "$ran; $mouse_shown; $settings_opened; $focused; $typed; tide launch -- other"
run "$tmp/settings-wrong"
check "a settings panel that runs the wrong app fails" test "$code" -ne 0
check "and says what it ran" contains "$out" "it ran \`tide launch -- other\`"
}

case_14() {
stubs "$tmp/settings-unfocused" "exit 0" "$loaded" ":" "$ran; $mouse_shown; $settings_opened"
run "$tmp/settings-unfocused"
check "a settings panel that never takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the settings panel didn't take the keyboard in 2 s"
}

case_105() {
stubs "$tmp/keys-elsewhere" "exit 0" "$loaded"
: >"$tmp/keys-elsewhere/keys-elsewhere" || exit 1
run "$tmp/keys-elsewhere"
check "a settings panel whose openPage keys shows another page fails" test "$code" -ne 0
check "and says which" contains "$out" "\`openPage keys\` should show the settings panel's Keyboard page; it shows \"idle\""
}

case_15() {
stubs "$tmp/share-wrong" "exit 0" "$loaded" ":" "$settings_ran; $(shared '[SELECTION]/screen:HEADLESS-1')"
run "$tmp/share-wrong"
check "a share picker that answers the wrong choice fails" test "$code" -ne 0
check "and says what it answered" contains "$out" "it answered: [SELECTION]/screen:HEADLESS-1"
}

case_16() {
stubs "$tmp/share-unfocused" "exit 0" "$loaded" ":" "$settings_ran; $share_opened"
run "$tmp/share-unfocused"
check "a share picker that never takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the share picker didn't take the keyboard in 2 s"
}

case_17() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean"
check "a server that records what it's sent passes" contains "$out" "ok: the notification server takes notifications and records them"

check "and presenter mode that holds keep awake, and ends with Do not disturb, passes" contains "$out" "ok: presenter mode holds keep awake, and Do not disturb turned off ends it"
}

case_18() {
stubs "$tmp/presenter-sticks" "exit 0" "  INFO: Configuration Loaded"
: >"$tmp/presenter-sticks/presenter-sticks"
run "$tmp/presenter-sticks"
check "presenter mode that Do not disturb doesn't end fails" test "$code" -ne 0
check "and says so" contains "$out" "presenter should be off after Do not disturb was turned off while presenting; it's on"
}

case_19() {
stubs "$tmp/forgets" "exit 0" "  INFO: Configuration Loaded"
printf '#!/bin/sh\necho 1\n' >"$tmp/forgets/notify-send"
run "$tmp/forgets"
check "a server that records nothing fails" test "$code" -ne 0
check "and says so" contains "$out" "the notification server didn't record \"Probe\" in its history"
}

case_20() {
stubs "$tmp/refuses" "exit 0" "  INFO: Configuration Loaded"
printf '#!/bin/sh\necho "no server" >&2\nexit 1\n' >"$tmp/refuses/notify-send"
run "$tmp/refuses"
check "a server that refuses a notification fails" test "$code" -ne 0
check "and says so" contains "$out" "the notification server didn't take \"Probe\": no server"
}

case_21() {
stubs "$tmp/placeholder" "exit 0" "  WARN: Could not load icon \"no-such\" at size QSize(16, 16) from request
  INFO: Configuration Loaded"
run "$tmp/placeholder"
check "a shell whose icon won't load fails" test "$code" -ne 0
check "and says so" contains "$out" "an icon wouldn't load"
}

case_100() {
stubs "$tmp/bad-regex" "exit 0" "  WARN: QRegularExpressionPrivate::doMatch(): called on an invalid QRegularExpression object (pattern is '\\A(?:[^\\u0000]*)\\z')
  INFO: Configuration Loaded"
run "$tmp/bad-regex"
check "a shell with an invalid regular expression fails" test "$code" -ne 0
check "and says so" contains "$out" "a regular expression is invalid"
}

case_22() {
stubs "$tmp/late" "exit 0" "$loaded" ":" "" full "$all_runs" ":" 0.5
run "$tmp/late"
check "a shell that runs tide-tz only after reading its files passes" test "$code" -eq 0
check "having waited for it" contains "$out" "ok: Quickshell loads the shell"
}

case_23() {
stubs "$tmp/no-clocks" "exit 0" "$loaded" ":" "" full "tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-clocks"
check "a shell that never runs tide-tz fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "tide-tz..." in 2 s'
}

case_24() {
# A tide-tz that lasts as long as the shell that started it: kill -0 fails
# once the shell is gone, which is when it ends.
stubs "$tmp/endless" "exit 0" "$loaded" ":" "" full "$all_runs" \
    'while kill -0 "$PPID" 2>/dev/null; do sleep 0.1; done'
run "$tmp/endless"
check "a tide-tz that never ends fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell wasn't done with tide-tz in 2 s"
check "within the limit ($took s)" test "$took" -lt 30
}

case_25() {
stubs "$tmp/warns" "exit 0" "  WARN qml: tide: tide-tz exited 1
$loaded"
run "$tmp/warns"
check "a shell whose clocks warn fails" test "$code" -ne 0
check "and says what they said" contains "$out" "tide: tide-tz exited 1"
}

case_26() {
stubs "$tmp/probe-fails" "exit 0" "  WARN qml: tide: tide-sysmon probe exited 2: no probe
$loaded"
run "$tmp/probe-fails"
check "a shell whose system monitor warns fails" test "$code" -ne 0
check "and says what it said" contains "$out" "tide: tide-sysmon probe exited 2"
}

case_27() {
stubs "$tmp/no-title" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-title"
check "a shell that never asks hyprctl for the focused window fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl activewindow -j..." in 2 s'
}

case_28() {
stubs "$tmp/no-replay" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-replay"
check "a shell that never has the focus guard replay its windows fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval tide_focus.announce_waiting()..." in 2 s'
}

case_29() {
stubs "$tmp/no-order" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-order"
check "a shell that never tells the focus guard its marks fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval tide_focus.set_order(..." in 2 s'
}

case_30() {
stubs "$tmp/no-keyboards" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid popups"
run "$tmp/no-keyboards"
# The greeter, which loads before the lock, asks the same of hyprctl, so
# whichever face runs first is the one named.
check "a lock and greeter that never ask hyprctl for the keyboards fail" test "$code" -ne 0
check "and say so" contains "$out" 'never ran "hyprctl devices -j..." in 2 s'
}

case_31() {
stubs "$tmp/lock-takes-any-clocks" "exit 0" "$loaded"
: >"$tmp/lock-takes-any-clocks/lock-takes-any-clocks" || exit 1
run "$tmp/lock-takes-any-clocks"
check "a lock that doesn't name a clocks.local.json it can't take fails" test "$code" -ne 0
check "and says so" contains "$out" "the lock didn't name the bad hour24 in"
}

case_32() {
stubs "$tmp/lock-takes-any-wallpaper" "exit 0" "$loaded"
: >"$tmp/lock-takes-any-wallpaper/lock-takes-any-wallpaper" || exit 1
run "$tmp/lock-takes-any-wallpaper"
check "a lock that doesn't name a wallpaper record it can't take fails" test "$code" -ne 0
check "and says so" contains "$out" "and the relative path in"
}

case_125() {
stubs "$tmp/no-look" "exit 0" "$loaded"
: >"$tmp/no-look/no-look" || exit 1
run "$tmp/no-look"
check "a shell that keeps no look for the greeter fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't keep its look for the greeter in"
}

case_33() {
stubs "$tmp/no-wallpaper-record" "exit 0" "$loaded"
: >"$tmp/no-wallpaper-record/no-wallpaper-record" || exit 1
run "$tmp/no-wallpaper-record"
check "a shell that records no wallpaper for the lock fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't record no wallpaper for the lock in"
}

case_34() {
stubs "$tmp/no-system-zone" "exit 0" "$loaded"
: >"$tmp/no-system-zone/no-system-zone" || exit 1
run "$tmp/no-system-zone"
check "a shell that never sets the system time zone fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't set the time zone to Asia/Tokyo with timedatectl and look the clocks up again"
}

case_35() {
stubs "$tmp/no-scheme" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-scheme"
check "a shell that never tells apps the color scheme fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "gsettings set org.gnome.desktop.interface color-scheme..." in 2 s'
}

case_36() {
stubs "$tmp/no-scheme-monitor" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-scheme-monitor"
check "a shell that never follows the color scheme fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "gsettings monitor org.gnome.desktop.interface color-scheme..." in 2 s'
}

case_37() {
stubs "$tmp/no-vpns" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-vpns"
check "a shell that never lists the VPNs fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "nmcli -t -f NAME,UUID,TYPE,ACTIVE,STATE,DEVICE connection show..." in 2 s'
}

case_38() {
stubs "$tmp/no-vpn-monitor" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-vpn-monitor"
check "a shell that never follows the VPNs fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "nmcli monitor..." in 2 s'
}

case_39() {
stubs "$tmp/no-idle" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-idle"
check "a shell that never restarts hypridle on its timings fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "systemctl --user try-restart hypridle.service..." in 2 s'
}

case_40() {
stubs "$tmp/idle-unset" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "" 300
run "$tmp/idle-unset"
check "a shell that loses the first of two quick changes fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't write a lock time of 600, a dim time of 120 and suspend on AC, keeping the hand-edited suspend time of 900, to"
}

case_41() {
stubs "$tmp/no-input" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-input"
check "a shell that never applies the mouse, touchpad and keyboard settings fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval conf_input.reload()..." in 2 s'
}

case_42() {
stubs "$tmp/no-devices" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-devices"
check "a shell that never lists the mice and touchpads fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl devices -j..." in 2 s'
}

case_130() {
stubs "$tmp/no-configerrors" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-configerrors"
check "a shell that never asks Hyprland for its config errors fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl configerrors..." in 2 s'
}

case_43() {
stubs "$tmp/no-binds" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-binds"
check "a shell that never lists the key bindings fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl binds -j..." in 2 s'
}

case_44() {
stubs "$tmp/no-layouts" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors outputs dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-layouts"
check "a shell that never applies the layout settings fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval tide_layout.reload()..." in 2 s'
}

case_82() {
stubs "$tmp/no-popups" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard lid keyboards"
run "$tmp/no-popups"
check "a shell that never tells the layout about its popovers fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval tide_layout.set_popups_open(false)..." in 2 s'
}

case_45() {
stubs "$tmp/no-outputs" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts dim workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-outputs"
check "a shell that never lists the monitors fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl monitors all -j..." in 2 s'
}

case_46() {
stubs "$tmp/no-dim" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs workspaces floating startup clipboard lid keyboards popups"
run "$tmp/no-dim"
check "a shell that never applies the dim strength fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval conf_appearance.reload()..." in 2 s'
}

case_47() {
stubs "$tmp/no-workspaces" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim floating startup clipboard lid keyboards popups"
run "$tmp/no-workspaces"
check "a shell that never applies home and its apps' rules fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval conf_workspaces.reload()..." in 2 s'
}

case_106() {
stubs "$tmp/no-floating" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces startup clipboard lid keyboards popups"
run "$tmp/no-floating"
check "a shell that never applies the floating rules fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "hyprctl eval conf_floating.reload()..." in 2 s'
}

case_48() {
stubs "$tmp/no-startup" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating clipboard lid keyboards popups"
run "$tmp/no-startup"
check "a shell that doesn't run Start at login fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell should record running Start at login's (empty) list for the graphical session in"
}

case_49() {
stubs "$tmp/input-unset" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "" "" true
run "$tmp/input-unset"
check "a shell that loses the first of four quick device settings fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't write a right-handed mouse, a touchpad without tap to click, the us,de keyboard layouts and a receiver's own speed and key repeat, keeping the hand-edited mouse speed of 0.5, to"
}

case_50() {
stubs "$tmp/clocks-unset" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "" "" "" Kolkata
run "$tmp/clocks-unset"
check "a shell that loses a clock's label fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't write the clocks for Asia/Kolkata, labeled IST, then the hand-edited UTC to"
}

case_51() {
stubs "$tmp/appearance-unset" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "" "" "" "" 12
run "$tmp/appearance-unset"
check "a shell that loses an appearance setting fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't write light from 06:30, a latitude of 51.5 and a dim strength of 0.12, keeping the hand-edited dark from 20:00, to"
}

case_52() {
stubs "$tmp/input-warns" "exit 0" "  WARN qml: tide: couldn't apply the mouse, touchpad and keyboard settings: no conf_input
$loaded"
run "$tmp/input-warns"
check "a shell whose settings don't apply fails" test "$code" -ne 0
check "and says what it warned" contains "$out" "tide: couldn't apply the mouse, touchpad and keyboard settings"
}

case_53() {
stubs "$tmp/idle-warns" "exit 0" "  WARN qml: tide: systemctl --user try-restart hypridle.service exited 1: Failed to connect to bus
$loaded"
run "$tmp/idle-warns"
check "a shell whose hypridle restart warns fails" test "$code" -ne 0
check "and says what it warned" contains "$out" "tide: systemctl --user try-restart hypridle.service exited 1"
}

case_54() {
stubs "$tmp/scheme-warns" "exit 0" "  WARN qml: tide: gsettings set org.gnome.desktop.interface color-scheme prefer-dark exited 1: No schemas installed
$loaded"
run "$tmp/scheme-warns"
check "a shell that can't set the color scheme fails" test "$code" -ne 0
check "and says what it said" contains "$out" "tide: gsettings set org.gnome.desktop.interface color-scheme prefer-dark exited 1"
}

case_55() {
stubs "$tmp/vpns-warn" "exit 0" "  WARN qml: tide: nmcli: can't read connection line \"Home\"
$loaded"
run "$tmp/vpns-warn"
check "a shell that can't read the VPNs fails" test "$code" -ne 0
check "and says what it said" contains "$out" "tide: nmcli: can't read connection line"
}

case_56() {
# The stand-in gsettings and nmcli answer the shell's calls as GNOME's and
# NetworkManager's would, and refuse what they wouldn't.
# stand_in NAME ARG...: what NAME's stand-in says to ARG..., in out and code.
stand_in() {
    _name=$1
    shift
    out=$(sh "shell/${_name}_stand_in.sh" "$@" 2>&1)
    code=$?
}
stand_in gsettings set org.gnome.desktop.interface color-scheme prefer-dark
check "the stand-in gsettings takes a color scheme" test "$code:$out" = 0:
stand_in gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark
check "and a GTK theme" test "$code:$out" = 0:
stand_in gsettings set org.gnome.desktop.interface color-scheme prefer-darker
check "but not a color scheme GNOME doesn't have" test "$code" -eq 1
check "and says so" contains "$out" "outside of the valid range"
stand_in gsettings set org.gnome.desktop.interface cursor-theme Adwaita
check "or a key the shell doesn't set" test "$code" -eq 2
stand_in gsettings set org.gnome.desktop.interface color-scheme prefer-dark extra
check "or a set with more arguments than gsettings takes" test "$code" -eq 1
check "and says how it's used" contains "$out" "set SCHEMA[:PATH] KEY VALUE"
stand_in gsettings set org.gnome.desktop.interface gtk-theme
check "or fewer" test "$code" -eq 1
out=$(env LC_ALL=C sh shell/nmcli_stand_in.sh -t -f NAME,UUID,TYPE,ACTIVE,STATE,DEVICE connection show 2>&1)
code=$?
check "the stand-in nmcli lists the connections" contains "$code:$out" "0:Home:"
check "with a VPN that's up" contains "$out" "Office VPN:6c0d4c3e-1a2b-4c5d-8e9f-000000000002:vpn:yes:activated:wlan0"
check "and one with an escaped colon" contains "$out" 'Lab\: WireGuard:'
out=$(env LC_ALL=en_US.UTF-8 sh shell/nmcli_stand_in.sh -t -f NAME,UUID,TYPE,ACTIVE,STATE,DEVICE connection show 2>&1)
code=$?
check "but only in the C locale" test "$code" -eq 2
stand_in nmcli connection up uuid 6c0d4c3e-1a2b-4c5d-8e9f-000000000003
check "and answers nothing else" test "$code" -eq 2
stand_in nmcli monitor extra
check "not even its own calls with more arguments" test "$code" -eq 2
out=$(env LC_ALL=C sh shell/nmcli_stand_in.sh "-t -f" NAME,UUID,TYPE,ACTIVE,STATE,DEVICE connection show 2>&1)
code=$?
check "or with two of them run together" test "$code" -eq 2
}

case_117() {
# The stand-in busctl answers the file chooser portal's version, as
# xdg-desktop-portal would, and nothing else.
out=$(sh shell/busctl_stand_in.sh --user --timeout=30 get-property org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop org.freedesktop.portal.FileChooser version 2>&1)
code=$?
check "the stand-in busctl gives the file chooser portal's version" test "$code:$out" = "0:u 4"
out=$(sh shell/busctl_stand_in.sh --user get-property org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop org.freedesktop.portal.FileChooser version 2>&1)
code=$?
check "and answers nothing else" test "$code" -eq 1
}

case_57() {
stubs "$tmp/title-warns" "exit 0" "  WARN qml: tide: focus: hyprctl activewindow gave no window; the focused window is known at the next focus change
$loaded"
run "$tmp/title-warns"
check "a shell whose focus tracking can't read hyprctl fails" test "$code" -ne 0
check "and says what it said" contains "$out" "tide: focus: hyprctl activewindow gave no window"
}

case_58() {
stubs "$tmp/guard-warns" "exit 0" "  WARN qml: tide: couldn't tell the focus guard which windows are marked: no guard
$loaded"
run "$tmp/guard-warns"
check "a shell whose focus guard calls fail fails" test "$code" -ne 0
check "and says what it said" contains "$out" "couldn't tell the focus guard"
}

case_59() {
# The stand-in hyprctl answers the focus guard's calls as Hyprland would:
# ok only for the two MarkData.qml makes, of functions focus.lua defines.
# ctl CODE [STAND_IN]: what it says to `hyprctl eval CODE`, in out and code.
ctl() {
    out=$(python3 "${2-shell/hyprland_stand_in.py}" ctl eval "$1" 2>&1)
    code=$?
}
ctl 'tide_focus.announce_waiting()'
check "the stand-in hyprctl replays the guard's waiting windows" test "$code:$out" = 0:ok
ctl 'tide_focus.set_order({})'
check "and takes no marks" test "$code:$out" = 0:ok
ctl 'tide_focus.set_order({"0x55aa04","0x55aa05"})'
check "and takes marks in order" test "$code:$out" = 0:ok
ctl 'tide_focus.set_ordr({})'
check "but not a misspelled call" test "$code" -ne 0
check "and says so" contains "$out" "doesn't evaluate 'tide_focus.set_ordr({})'"
ctl 'tide_focus.set_order({0x55aa04})'
check "or an address that isn't a string" test "$code" -ne 0
ctl 'tide_focus.set_order({"0x55aa04",,})'
check "or a list that isn't Lua" test "$code" -ne 0
mkdir -p "$tmp/renamed/shell" "$tmp/renamed/hypr/tide" || exit 1
cp shell/hyprland_stand_in.py "$tmp/renamed/shell/" || exit 1
sed 's/function M\.set_order(/function M.set_marks(/' hypr/tide/focus.lua >"$tmp/renamed/hypr/tide/focus.lua" || exit 1
ctl 'tide_focus.set_order({})' "$tmp/renamed/shell/hyprland_stand_in.py"
check "or a call focus.lua doesn't define" test "$code" -ne 0
check "and says so" contains "$out" "hypr/tide/focus.lua has no tide_focus.set_order"
}

case_60() {
stubs "$tmp/badge-warns" "exit 0" "$loaded"
echo "  WARN qml: tide-lock: hyprctl devices gave no keyboard; the layout's name stays hidden" >"$tmp/badge-warns/load-lock.txt" || exit 1
run "$tmp/badge-warns"
check "a lock that can't read its keyboards fails" test "$code" -ne 0
check "as the lock loads" contains "$out" "the lock loaded, but its commands warned"
check "and says what it said" contains "$out" "tide-lock: hyprctl devices gave no keyboard"
}

case_61() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean" GO=tide-test-no-such-go
check "without Go, a run that requires Quickshell fails" test "$code" -ne 0
check "and says so" contains "$out" "no tide-test-no-such-go (to build tide-tz, which the bar's clocks run, tide-greetd, which the greeter talks to greetd through, and tide-msg, which the shell asks tidewm through) on PATH"
}

case_62() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean" GO=tide-test-no-such-go TIDE_REQUIRE_QS=
check "without Go, any other run is skipped" test "$code" -eq 0
check "whole, as without Quickshell" contains "$out" "SKIP: shell/integration_test.sh: no tide-test-no-such-go"
check "and loads nothing" test "$(printf '%s\n' "$out" | grep -c '^ok:')" -eq 0
}

case_63() {
stubs "$tmp/deaf" "exit 0" "  INFO: Configuration Loaded" ":" "" deaf
run "$tmp/deaf"
check "a shell that never listens for Hyprland's events fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell never listened for the stand-in Hyprland's events"
}

case_64() {
stubs "$tmp/windowless" "exit 0" "  INFO: Configuration Loaded" ":" "" windowless
run "$tmp/windowless"
check "a shell that never asks Hyprland for its windows fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell never asked the stand-in Hyprland for its windows"

# What a lock started for unlocking says: that it took the keyboard, then,
# once the passwords are typed, PAM's verdicts. It takes what was typed, as
# the launcher does, so the greeter that follows never reads it.
typed='until test -s "$XDG_RUNTIME_DIR/typed"; do sleep 0.1; done; rm "$XDG_RUNTIME_DIR/typed"'
}

case_65() {
stubs "$tmp/unlocks" "exit 0" "$loaded" "$focused; $typed
echo 'Failed to authenticate.'; echo 'Authenticated successfully.'; exit 0"
run "$tmp/unlocks" TIDE_LOCK_PASSWORD=pw
check "a lock that unlocks on the right password passes" test "$code" -eq 0
check "and says so" contains "$out" "ok: the lock turns down a wrong password and unlocks on the right one"
check "having typed a wrong password, then the right one" test "$(sed -n 15,16p "$tmp/unlocks/typed")" = "not-pw
pw"
check "in a UTF-8 locale, for a password beyond ASCII" test "$(sort -u "$tmp/unlocks/typed-lang")" = C.UTF-8
}

case_66() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean"
check "without a password, the lock isn't unlocked" contains "$out" "no TIDE_LOCK_PASSWORD, so the lock isn't unlocked"
}

case_67() {
stubs "$tmp/unfocused" "exit 0" "$loaded" "exec sleep 3600"
run "$tmp/unfocused" TIDE_LOCK_PASSWORD=pw
check "a lock that never takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the lock didn't take the keyboard in 2 s"
check "within the limit ($took s)" test "$took" -lt 30
}

case_68() {
stubs "$tmp/dies" "exit 0" "$loaded" "exit 1"
run "$tmp/dies" TIDE_LOCK_PASSWORD=pw
check "a lock that exits before it takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the lock exited before it took the keyboard"
}

case_69() {
stubs "$tmp/stays" "exit 0" "$loaded" "$focused; exec sleep 3600"
run "$tmp/stays" TIDE_LOCK_PASSWORD=pw
check "a lock that never unlocks fails" test "$code" -ne 0
check "and says so" contains "$out" "the lock didn't unlock in 2 s"
check "within the limit ($took s)" test "$took" -lt 30
}

case_70() {
stubs "$tmp/stuck-typing" "exit 0" "$loaded" "$focused; exec sleep 3600"
cat >"$tmp/stuck-typing/wtype" <<'EOF'
#!/bin/sh
exec sleep 3600
EOF
run "$tmp/stuck-typing" TIDE_LOCK_PASSWORD=pw
check "a wtype that never finishes typing fails" test "$code" -ne 0
check "and says so" contains "$out" "wtype didn't finish typing into the launcher in 2 s"
check "within the limit ($took s)" test "$took" -lt 30
}

case_71() {
stubs "$tmp/lets-in" "exit 0" "$loaded" "$focused; $typed
echo 'Authenticated successfully.'; exit 0"
run "$tmp/lets-in" TIDE_LOCK_PASSWORD=pw
check "a lock that takes the wrong password fails" test "$code" -ne 0
check "and says so" contains "$out" "PAM should turn down the wrong password"
}

case_72() {
stubs "$tmp/crashes" "exit 0" "$loaded" "$focused; $typed
echo 'Failed to authenticate.'; echo 'Authenticated successfully.'; exit 3"
run "$tmp/crashes" TIDE_LOCK_PASSWORD=pw
check "a lock that exits with an error on unlocking fails" test "$code" -ne 0
check "and says so" contains "$out" "the lock exited 3 on unlocking"
}

case_73() {
stubs "$tmp/unlock-reports" "exit 0" "$loaded" "$focused; $typed
echo '  WARN scene: @lock.qml[40:-1]: TypeError: x is undefined'
echo 'Failed to authenticate.'; echo 'Authenticated successfully.'; exit 0"
run "$tmp/unlock-reports" TIDE_LOCK_PASSWORD=pw
check "a lock whose file reports an error while unlocking fails" test "$code" -ne 0
check "and names the report" contains "$out" "@lock.qml[40:-1]: TypeError"
}

case_74() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean"
check "a greeter that logs in to tide on the right password passes" \
    contains "$out" "ok: the greeter turns down a wrong password, and logs in to tide on the right one and a visible code"
check "having typed a wrong password, then the right one, then the code" \
    test "$(sed -n 15,17p "$tmp/clean/typed")" = "not-tide-greeter-test
tide-greeter-test
246810"
}

case_75() {
stubs "$tmp/greeter-alpha" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "$(login_as alpha)"
run "$tmp/greeter-alpha"
check "a greeter that starts another session fails" test "$code" -ne 0
check "and says what greetd saw" contains "$out" "start_session {\"cmd\": [\"alpha-session\"]"
}

case_76() {
stubs "$tmp/greeter-forgets" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "$(login_as forgetful)"
run "$tmp/greeter-forgets"
check "a greeter that doesn't remember the login fails" test "$code" -ne 0
check "and says so" contains "$out" "the greeter should remember probe and tide"
}

case_77() {
stubs "$tmp/greeter-codeless" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "$(login_as codeless)"
run "$tmp/greeter-codeless"
check "a greeter that doesn't answer the visible prompt fails" test "$code" -ne 0
check "and says what greetd saw" contains "$out" "start_session refused: session is not ready"
}

case_78() {
stubs "$tmp/greeter-stays" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "$(login_as stays)"
run "$tmp/greeter-stays"
check "a greeter that never logs in fails" test "$code" -ne 0
check "and says so" contains "$out" "the greeter didn't log in in 2 s"
check "within the limit ($took s)" test "$took" -lt 30
}

case_79() {
stubs "$tmp/greeter-unfocused" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "exec sleep 3600"
run "$tmp/greeter-unfocused"
check "a greeter that never takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the greeter didn't take the keyboard in 2 s"
}

case_90() {
stubs "$tmp/no-clipboard" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup lid keyboards popups"
run "$tmp/no-clipboard"
check "a shell that doesn't write the clipboard settings fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell should write the clipboard history's defaults to"
}

case_91() {
stubs "$tmp/no-lid" "exit 0" "$loaded" ":" "" full "tide-tz tide-sysmon title replay order scheme scheme-monitor vpns vpn-monitor idle input devices binds configerrors layouts outputs dim workspaces floating startup clipboard keyboards popups"
run "$tmp/no-lid"
check "a shell that doesn't put the lid's action right fails" test "$code" -ne 0
check "and says so" contains "$out" 'the shell never ran "systemctl --user stop tide-lid-inhibit.service..." in 2 s'
}

case_92() {
stubs "$tmp/prompt-unfocused" "exit 0" "$loaded" ":" "$shared_ran"
run "$tmp/prompt-unfocused"
check "a name prompt that never takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the name prompt didn't take the keyboard in 2 s"
}

case_93() {
stubs "$tmp/prompt-wrong" "exit 0" "$loaded" ":" "$shared_ran; $(went other)"
run "$tmp/prompt-wrong"
check "a name prompt that goes to the wrong workspace fails" test "$code" -ne 0
check "and says so" contains "$out" "the name prompt didn't go to the workspace named notes in 2 s"
}

case_94() {
stubs "$tmp/prompt-moves" "exit 0" "$loaded"
: >"$tmp/prompt-moves/prompt-moves"
run "$tmp/prompt-moves"
check "a Super+Return that asks to move a window fails" test "$code" -ne 0
check "and says what it shows" contains "$out" "Super+Return's name prompt should show to go to a workspace, with no window focused; it shows \"move\""
}

case_95() {
stubs "$tmp/prompt-stays" "exit 0" "$loaded" ":" "$shared_ran; $(went notes ':;')"
run "$tmp/prompt-stays"
check "a name prompt still shown after Enter fails" test "$code" -ne 0
check "and says so" contains "$out" "the name prompt should be gone once Enter went to notes; it shows \"go\""
}

case_96() {
stubs "$tmp/no-show-in" "exit 0" "$loaded"
: >"$tmp/no-show-in/no-show-in" || exit 1
run "$tmp/no-show-in"
check "a shell that never reads the desktop entries' OnlyShowIn fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't read the desktop entries' OnlyShowIn in"
}

case_97() {
stubs "$tmp/no-keyboard-watch" "exit 0" "$loaded"
: >"$tmp/no-keyboard-watch/no-keyboard-watch" || exit 1
run "$tmp/no-keyboard-watch"
check "a lock and greeter that never count the keyboards for the field's focus fail" test "$code" -ne 0
check "and say so" contains "$out" 'never ran "tide keyboards..." in 2 s'
}

case_129() {
stubs "$tmp/no-caps-lock" "exit 0" "$loaded"
: >"$tmp/no-caps-lock/no-caps-lock" || exit 1
run "$tmp/no-caps-lock"
check "a lock and greeter that never read Caps Lock fail" test "$code" -ne 0
check "and say so" contains "$out" 'never ran "tide caps-lock..." in 2 s'
}

case_128() {
stubs "$tmp/no-wake-watch" "exit 0" "$loaded"
: >"$tmp/no-wake-watch/no-wake-watch" || exit 1
run "$tmp/no-wake-watch"
check "a shell, lock and greeter that never listen for a wake from sleep fail" test "$code" -ne 0
check "and say so" contains "$out" 'never ran "gdbus monitor --system --dest org.freedesktop.login1..." in 2 s'
}

case_98() {
stubs "$tmp/keyboards-warn" "exit 0" "$loaded"
echo "  WARN qml: tide-lock: keyboards: couldn't start udevadm monitor; the password field shows its focus whether or not there's a keyboard" >"$tmp/keyboards-warn/load-lock.txt" || exit 1
run "$tmp/keyboards-warn"
check "a lock that can't watch for keyboards fails" test "$code" -ne 0
check "and says what it said" contains "$out" "tide-lock: keyboards: couldn't start udevadm monitor"
}

case_99() {
# The stand-in udevadm prints its monitor's header, then waits on its
# parent in a tail, here one that says how it was asked; and it answers
# nothing else.
mkdir -p "$tmp/udevadm-tail" || exit 1
printf '#!/bin/sh\necho "tail $*"\n' >"$tmp/udevadm-tail/tail" || exit 1
chmod +x "$tmp/udevadm-tail/tail" || exit 1
out=$(PATH="$tmp/udevadm-tail:$PATH" sh shell/udevadm_stand_in.sh monitor --udev --subsystem-match=input --subsystem-match=power_supply 2>&1)
code=$?
check "the stand-in udevadm prints the monitor's header" \
    contains "$code:$out" "0:monitor will print the received events for:
UDEV - the event which udev sends out after rule processing"
check "then waits on its parent" contains "$out" "
tail --pid="
check "for good" contains "$out" " -f /dev/null"
out=$(sh shell/udevadm_stand_in.sh info --query=property /dev/input/event0 2>&1)
code=$?
check "and answers nothing else" test "$code" -eq 2
check "naming what it got" contains "$out" "not info --query=property /dev/input/event0"
}

case_101() {
stubs "$tmp/no-reload" "exit 0" "$loaded"
: >"$tmp/no-reload/no-reload" || exit 1
run "$tmp/no-reload"
check "a shell that doesn't reload after make install-shell fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell didn't reload after make install-shell"
}

case_103() {
stubs "$tmp/shots" "exit 0" "$loaded"
run "$tmp/shots" TIDE_SCREENSHOTS="$tmp/shots/out"
check "a run asked for screenshots passes" test "$code" -eq 0
# Each face shows: none is photographed behind a lock left behind.
for _face in shell tidewm lock greeter; do
    check "and takes one of the $_face" test -s "$tmp/shots/out/$_face.png"
done
}

case_104() {
stubs "$tmp/no-shot" "exit 0" "$loaded"
printf '#!/bin/sh\necho "no screencopy" >&2\nexit 1\n' >"$tmp/no-shot/grim" || exit 1
chmod +x "$tmp/no-shot/grim" || exit 1
run "$tmp/no-shot" TIDE_SCREENSHOTS="$tmp/no-shot/out"
check "a screenshot that fails fails the run" test "$code" -ne 0
check "and says so" contains "$out" "couldn't take a screenshot of the shell: no screencopy"
}

case_107() {
stubs "$tmp/tidewm-hyprctl" "exit 0" "$loaded"
: >"$tmp/tidewm-hyprctl/tidewm-asks-hyprland" || exit 1
run "$tmp/tidewm-hyprctl"
check "a shell that runs hyprctl in tidewm's session fails" test "$code" -ne 0
check "and says what it ran" contains "$out" "the shell ran hyprctl in tidewm's session:
hyprctl activewindow -j"
}

case_108() {
stubs "$tmp/tidewm-hyprland" "exit 0" "$loaded"
# What Quickshell's Hyprland module says of a request with no Hyprland to
# ask, which the Hyprland session's shells never make.
echo "  WARN quickshell.hyprland.ipc: Error making request: QLocalSocket::ServerNotFoundError request: j/clients" >"$tmp/tidewm-hyprland/load-shell.txt" || exit 1
run "$tmp/tidewm-hyprland"
check "a shell that asks Quickshell's Hyprland module in tidewm's session fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell asked Hyprland in tidewm's session:"
check "after the Hyprland session's shell passed" contains "$out" "ok: Quickshell loads the shell"
}

case_109() {
stubs "$tmp/tidewm-treeless" "exit 0" "$loaded"
: >"$tmp/tidewm-treeless/tidewm-treeless" || exit 1
run "$tmp/tidewm-treeless"
check "a shell that never asks tidewm for its windows fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell never asked tide-msg for tidewm's windows"
}

case_110() {
stubs "$tmp/tidewm-deaf" "exit 0" "$loaded"
: >"$tmp/tidewm-deaf/tidewm-deaf" || exit 1
run "$tmp/tidewm-deaf"
check "a shell that never listens for tidewm's window events fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell never listened for the stand-in tidewm's window events"
}

case_126() {
stubs "$tmp/tidewm-layout-deaf" "exit 0" "$loaded"
: >"$tmp/tidewm-layout-deaf/tidewm-layout-deaf" || exit 1
run "$tmp/tidewm-layout-deaf"
check "a shell that never listens for tidewm's layout events fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell never listened for the stand-in tidewm's layout events"
}

case_135() {
stubs "$tmp/tidewm-unknown-event" "exit 0" "$loaded"
echo "  WARN quickshell.I3.ipc: Received unknown event" >"$tmp/tidewm-unknown-event/load-shell.txt" || exit 1
run "$tmp/tidewm-unknown-event"
check "a shell whose I3 module drops an unknown tidewm event fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell couldn't read one of the stand-in tidewm's events:"
}

case_111() {
stubs "$tmp/tidewm-rename" "exit 0" "$loaded"
: >"$tmp/tidewm-rename/tidewm-keeps-rename" || exit 1
run "$tmp/tidewm-rename"
check "a shell that leaves home renamed on tidewm fails" test "$code" -ne 0
check "and says so" contains "$out" "the shell should name home in again once tidewm renames it mail"
}

case_114() {
stubs "$tmp/tidewm-stale" "exit 0" "$loaded"
: >"$tmp/tidewm-stale/tidewm-stale-focus" || exit 1
run "$tmp/tidewm-stale"
check "a shell that doesn't follow tidewm's focus events fails" test "$code" -ne 0
check "and says so" contains "$out" "Super+Z should minimize draft ([con_id=23])"
}

case_127() {
stubs "$tmp/tidewm-keys" "exit 0" "$loaded"
: >"$tmp/tidewm-keys/tidewm-keys-silent" || exit 1
run "$tmp/tidewm-keys"
check "a shell whose workspace keys answer but ask tidewm nothing fails" test "$code" -ne 0
check "and says so" contains "$out" "Super+1 and Super+Tab should each go to in"
}

case_115() {
stubs "$tmp/tidewm-lock" "exit 0" "$loaded"
: >"$tmp/tidewm-lock/tidewm-lock-deaf" || exit 1
run "$tmp/tidewm-lock"
check "a lock that doesn't follow tidewm's input events fails" test "$code" -ne 0
check "and says so" contains "$out" "the lock never listened for the stand-in tidewm's input events"
}

case_116() {
stubs "$tmp/tidewm-lock-ignores" "exit 0" "$loaded"
: >"$tmp/tidewm-lock-ignores/tidewm-lock-ignores" || exit 1
run "$tmp/tidewm-lock-ignores"
check "a lock that listens for tidewm's input events but ignores them fails" test "$code" -ne 0
check "and says so" contains "$out" "the lock should ask tide-msg for the keyboard again on tidewm's input event"
}

case_112() {
stubs "$tmp/tidewm-files" "exit 0" "$loaded"
: >"$tmp/tidewm-files/tidewm-no-files" || exit 1
run "$tmp/tidewm-files"
check "a shell that writes no tidewm settings files fails" test "$code" -ne 0
check "and says which" contains "$out" "the shell should write tidewm's tide-input.conf in"
}

case_113() {
# The stand-in tidewm holds a listener's requests until a drain, answering
# then with the first tick after a subscription to ticks; answers any other
# connection at once, as tide-msg's; refuses a command tidewm doesn't know,
# splitting them only at a ; outside double quotes; and sends each
# listener only the events it subscribed to.
mkdir -p "$tmp/tidewm" || exit 1
python3 shell/tidewm_stand_in.py serve "$tmp/tidewm/ipc" >"$tmp/tidewm/serve.log" 2>&1 &
_serve=$!
i=0
until test -S "$tmp/tidewm/ipc/control.sock" || test "$i" -ge 50; do
    sleep 0.1
    i=$((i + 1))
done
out=$(SWAYSOCK="$tmp/tidewm/ipc/ipc.sock" python3 - "$tmp/tidewm/ipc" <<'EOF' 2>&1
import json, os, socket, struct, subprocess, sys
directory = sys.argv[1]
def message(kind, payload=""):
    data = payload.encode()
    return b"i3-ipc" + struct.pack("=II", len(data), kind) + data
def connect():
    conn = socket.socket(socket.AF_UNIX)
    conn.connect(os.environ["SWAYSOCK"])
    conn.settimeout(5)
    return conn
def read(conn):
    data = b""
    while len(data) < 14:
        data += conn.recv(14 - len(data))
    size, kind = struct.unpack("=II", data[6:])
    body = b""
    while len(body) < size:
        body += conn.recv(size - len(body))
    return kind, json.loads(body)
def ask(command):
    return subprocess.run([sys.executable, "shell/tidewm_stand_in.py", command, directory],
                          capture_output=True, text=True, check=True).stdout
listener = connect()
listener.sendall(message(2, '["window","tick"]') + message(1))
# A tide-msg, while the listener waits: answered at once.
msg = connect()
msg.sendall(message(4))
kind, tree = read(msg)
print("tree:", kind, tree["type"], len(tree["nodes"][0]["nodes"]))
msg = connect()
msg.sendall(message(0, "[con_id=12] focus; frobnicate; [title=x] kill; persist workspace in"))
print("commands:", [r["success"] for r in read(msg)[1]])
msg = connect()
msg.sendall(message(0, 'workspace number "a; frobnicate"; nop'))
print("quoted:", [r["success"] for r in read(msg)[1]])
listener.settimeout(0.3)
try:
    print("before the drain:", listener.recv(1))
except socket.timeout:
    print("before the drain: nothing")
listener.settimeout(5)
print("drained:", ask("drain").splitlines())
print("then:", [(hex(k), b if k != 1 else len(b)) for k, b in (read(listener) for _ in range(3))])
other = connect()
other.sendall(message(2, '["workspace"]'))
ask("drain")
read(other)
print("played to:", ask("play").strip())
kinds = set()
listener.settimeout(0.5)
try:
    while True:
        kinds.add(hex(read(listener)[0]))
except socket.timeout:
    pass
print("listener heard:", sorted(kinds))
EOF
)
kill "$_serve"
wait "$_serve"
check "the stand-in tidewm answers a tide-msg at once, while a listener waits" contains "$out" "tree: 4 root 5"
check "and refuses a command tidewm doesn't know, or criteria it doesn't take" contains "$out" "commands: [True, False, False, True]"
check "and splits commands only at a ; outside double quotes, as tidewm does" contains "$out" "quoted: [True, True]"
check "and holds the listener's requests until a drain" contains "$out" "before the drain: nothing"
check "which answers them, and says so" contains "$out" "drained: ['subscribe [\"window\",\"tick\"]', 'get_workspaces']"
check "with the first tick after the subscription" contains "$out" "then: [('0x2', {'success': True}), ('0x80000007', {'first': True, 'payload': ''}), ('0x1', 5)]"
check "and plays to each listener subscribed to an event" contains "$out" "played to: 2"
check "only what it subscribed to" contains "$out" "listener heard: ['0x80000003']"
}

case_118() {
stubs "$tmp/clean" "exit 0" "$loaded"
run "$tmp/clean"
check "a shell whose clocks take a right-click and a click to Settings… passes" test "$code" -eq 0
check "and says so" contains "$out" "ok: a right-click on the clocks opens their settings, and so does their dropdown's Settings…"
}

case_119() {
stubs "$tmp/no-right-click" "exit 0" "$loaded"
: >"$tmp/no-right-click/no-right-click" || exit 1
run "$tmp/no-right-click"
check "a shell whose clocks take no right-click fails" test "$code" -ne 0
check "and says so" contains "$out" "a right-click on the clocks didn't open Settings on the Clocks page"
}

case_120() {
stubs "$tmp/no-settings-row" "exit 0" "$loaded"
: >"$tmp/no-settings-row/no-settings-row" || exit 1
run "$tmp/no-settings-row"
check "a clocks dropdown with no Settings… fails" test "$code" -ne 0
check "and says so" contains "$out" "the clocks' dropdown's Settings… didn't open Settings on the Clocks page"
}

case_121() {
stubs "$tmp/dropdown-stays" "exit 0" "$loaded"
: >"$tmp/dropdown-stays/dropdown-stays" || exit 1
run "$tmp/dropdown-stays"
check "a clocks dropdown that stays open after Settings… fails" test "$code" -ne 0
check "and says so" contains "$out" "the clocks' dropdown's Settings… didn't close the dropdown"
}

# kde_stubs DIR KDE: stand-ins whose launcher on Plasma does KDE, and the
# rest what they do by default.
kde_stubs() {
    stubs "$1" "exit 0" "$loaded" "" "" "" "$all_runs" "" "" "" "" "" "" "" "$2"
}

case_122() {
kde_stubs "$tmp/kde-runs-wrong" "$kde_borders; $(kde_ran "--application tide-test-probe" "--application other")"
run "$tmp/kde-runs-wrong"
check "a launcher on Plasma that runs the wrong page fails" test "$code" -ne 0
check "and says what it ran" contains "$out" "  kstart --application other"
}

case_123() {
kde_stubs "$tmp/kde-asks-hyprland" "echo '  WARN quickshell.hyprland.ipc: \$HYPRLAND_INSTANCE_SIGNATURE is unset'; $kde_launcher"
run "$tmp/kde-asks-hyprland"
check "a launcher on Plasma that asks Hyprland fails" test "$code" -ne 0
check "and says so" contains "$out" "the launcher on Plasma asked Hyprland, which Plasma doesn't run"
}

case_124() {
kde_stubs "$tmp/kde-unfocused" "$kde_borders; $kde_toggled"
run "$tmp/kde-unfocused"
check "a launcher on Plasma that never takes the keyboard fails" test "$code" -ne 0
check "and says so" contains "$out" "the launcher on Plasma didn't take the keyboard"
}

case_131() {
kde_stubs "$tmp/kde-no-borders" "$(kde_ran "--application tide-test-probe" "--application kcm_tidezebra"); $kde_tabs"
run "$tmp/kde-no-borders"
check "a launcher on Plasma that leaves tide's decoration its old Borders settings fails" test "$code" -ne 0
check "and says so" contains "$out" "the launcher on Plasma didn't give tide's decoration the Borders settings and have KWin read them"
}

case_132() {
kde_stubs "$tmp/kde-borders-twice" "$kde_borders; $kde_launcher"
run "$tmp/kde-borders-twice"
check "a launcher on Plasma that writes the Borders settings twice fails" test "$code" -ne 0
check "and says what it ran" contains "$out" "  kwriteconfig6 --file kwinrc --group tide-decoration --key BorderWidth 2
  kwriteconfig6 --file kwinrc --group tide-decoration --key Shadows all"
}

case_133() {
kde_stubs "$tmp/kde-borders-all" "kwriteconfig6 --file kwinrc --group tide-decoration --key RoundedCorners true; $kde_launcher"
run "$tmp/kde-borders-all"
check "a launcher on Plasma that writes a Borders setting KWin already has fails" test "$code" -ne 0
check "and says what it ran" contains "$out" "  kwriteconfig6 --file kwinrc --group tide-decoration --key RoundedCorners true"
}

case_134() {
stubs "$tmp/greeter-unshown" "exit 0" "$loaded" ":" "" full "$all_runs" "" "" "$(login_as unshown)"
run "$tmp/greeter-unshown"
check "a greeter that never says it's on screen fails" test "$code" -ne 0
check "and says so" contains "$out" "the greeter should leave"
}

# --case N RESULT: run case_N alone, and write its passes and failures to
# RESULT, which a case that exits early leaves unwritten.
if test "${1-}" = --case; then
    "case_$2"
    printf '%d %d\n' "$passes" "$failures" >"$3" || exit 1
    exit 0
fi

# Otherwise every case, each in a process of its own with its own stand-ins
# and directory, $TIDE_TEST_JOBS at a time (the CPUs online by default).
# Each spends most of its time waiting on the integration test, so they run in
# about a quarter of the time on four CPUs that they take one by one.
jobs=${TIDE_TEST_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}
case $jobs in
    '' | *[!0-9]* | 0)
        echo "integration_test_test.sh: TIDE_TEST_JOBS must be a whole number above 0, not '$jobs'" >&2
        exit 1
        ;;
esac
self=$(pwd)/shell/integration_test_test.sh
cases=$(sed -n 's/^case_\([0-9][0-9]*\)() {$/\1/p' "$self")
# A number used twice runs only its last case, so the first never runs.
dups=$(printf '%s\n' $cases | sort -n | uniq -d)
if test -n "$dups"; then
    echo "integration_test_test.sh: case numbers used more than once: $(echo $dups)" >&2
    exit 1
fi
mkdir "$tmp/results" || exit 1
printf '%s\n' $cases | xargs -P "$jobs" -I{} sh "$self" --case {} "$tmp/results/{}"
for n in $cases; do
    if test -f "$tmp/results/$n" && read -r _p _f <"$tmp/results/$n"; then
        passes=$((passes + _p))
        failures=$((failures + _f))
    else
        fail "case_$n ended before it finished"
    fi
done

printf 'integration_test_test.sh: %d passed, %d failed\n' "$passes" "$failures"
test "$failures" -eq 0
