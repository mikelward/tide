#!/bin/sh
#
# Loads the shell, the lock and the greeter in Quickshell, as tide.service,
# tide-lock.service and tide-greeter start them (`qs -c tide`, `qs -p
# .../lock.qml`, `qs -p .../greeter.qml`, over what `make install` puts in
# place), and fails on anything that keeps any of them from loading, or that the shell's own files report as it starts: a
# type or property error, a module Qt's JavaScript engine can't parse, a
# binding that throws. The Node tests can't see these; they only show up in
# Quickshell (SPEC.md §20).
#
# The bar is a layer-shell panel and the lock an ext-session-lock surface,
# which need a Wayland compositor that speaks both, as Hyprland does; sway,
# run headless, is the one here. Hyprland's IPC is a stand-in
# (shell/hyprland_stand_in.py) with workspaces, windows and a script of
# events, so the bar's workspaces, window icons, title and layout symbol
# are built from them. It also loads the shell in tidewm's session (SPEC.md
# §5.3), on a stand-in for tidewm's IPC (shell/tidewm_stand_in.py) with the
# same kind of fixtures and events, and the real tide-msg, and fails if
# that shell asks Hyprland anything, never asks tidewm for its workspaces,
# monitors and windows, writes none of tidewm's settings files, or leaves
# home renamed. Both run in a scratch home and runtime directory, on
# a D-Bus session bus of their own, so a run inside a tide session leaves
# that session alone.
#
# Every file's types and properties are checked, since Quickshell compiles
# them all, but only what runs reports: the bindings of what exists at
# startup and what the stand-in's answers and events make, and what they
# queue. The shell's own commands are on its PATH: tide-tz built for the
# run, so the clocks are drawn from tzdata; a stand-in tide-sysmon whose
# probe finds no sensors, so the system monitor parses one but reads no
# sensor files; a stand-in hyprctl, answering from the stand-in
# Hyprland's fixtures, for the bar's title, the lock's layout name and
# the focus guard's calls, conf's conf_input.reload() and
# conf_appearance.reload() and the Keyboard page's shortcuts; stand-in
# gsettings and nmcli, for light and dark and the VPNs, whose monitors
# report nothing; the real `tide keyboards` over one stand-in keyboard,
# and a stand-in udevadm whose monitor reports no device coming or going,
# for the lock's and the greeter's field focus; a stand-in busctl, whose
# file chooser portal answers at once, for Start at login; and a stand-in systemctl,
# for restarting hypridle once
# the shell has written its timings, which it checks are the defaults, as
# it checks the mouse, touchpad and keyboard settings it writes are none. Data from a timer, a file
# read, a monitor, or any other command isn't covered.
#
# With notify-send, it also runs the shell as the notification server
# (TIDE_NOTIFICATIONS=1, SPEC.md §9), sends it notifications, and expects
# them in its history. That run makes the shell the polkit agent too
# (TIDE_POLKIT=1), so the agent is made, though with no polkitd or logind
# session here it can't register, and no request comes to prompt for. In every run, an icon that can't load fails the
# test: Quickshell draws a placeholder for it, which nothing else reports.
# Every icon the shell asks for is Adwaita's (§15), so that needs Adwaita
# installed.
#
# With wtype, it also types into them. It opens the launcher, types the
# name of an app only it installs, and expects Enter to run that app. It
# starts the launcher on Plasma (kde.qml) and expects it to run an app and
# a System Settings page through kstart, without asking Hyprland, and to
# give tide's decoration there the Borders settings. It
# opens Super+Return's name prompt, with no window focused, and expects a
# name and Enter to go to that workspace. Given
# the password of the user running it, it also unlocks the lock: it types a
# wrong password and then the right one, and expects PAM to turn down the
# first and the lock to unlock and exit on the second. That needs
# tide-lock's PAM service in /etc/pam.d (`make install-session`).
#
# With grim, it also clicks the bar, with a virtual pointer of its own
# (shell/virtual_pointer.py): a right-click on the clocks, and the
# Settings… at the foot of their dropdown, open the Clocks page.
#
# With wtype, it also logs in at the greeter, on a stand-in greetd
# (shell/greetd_stand_in.py) that takes a password of the test's own: it
# types a wrong one, then the right one, and expects the greeter to log in
# to tide, with the environment pam_systemd reads, remember that for next
# time, and exit.
#
#   $QS                  the Quickshell command (default: qs)
#   $GO                  the Go command, to build tide-tz, tide-greetd and
#                        tide-msg (default: go)
#   $TIDE_REQUIRE_QS     set (CI sets it) to fail, not skip, without qs,
#                        sway, python3, Go, wtype, grim or notify-send
#   $TIDE_STEP_WAIT      seconds to wait for each step (default: 60)
#   $TIDE_KEEP_LOG       a file to copy Quickshell's logs to
#   $TIDE_LOCK_PASSWORD  the running user's password, to unlock the lock with.
#                        CI sets one in its throwaway container. It goes on
#                        wtype's command line, so never give it a real one.

cd "$(dirname "$0")/.." || exit 1
prog=shell/integration_test.sh

# Qt's font.pixelSize is an int: a fractional literal fails the whole
# config as it loads, and a fractional value in an expression is cut short.
# The mocks' sizes are CSS, where half pixels are common, so this is checked
# here, with no Quickshell needed, to catch one wherever make test runs.
if fractional=$(grep -n -E 'pixelSize:.*[0-9]\.[0-9]' shell/*.qml); then
    echo "FAIL: font.pixelSize takes whole pixels (SPEC.md §2):" >&2
    printf '%s\n' "$fractional" >&2
    exit 1
fi

# Qt matches a RegularExpressionValidator's expression as PCRE, which has
# no \u escape: one with it is invalid, and refuses every key typed, which
# only shows once something is typed. Checked here too, for the same reason.
if escaped=$(grep -n -E 'regularExpression:.*\\u' shell/*.qml); then
    echo "FAIL: a validator's expression is PCRE, with no \\u escape; use \\x or \\x{...}:" >&2
    printf '%s\n' "$escaped" >&2
    exit 1
fi

# Qt's JavaScript has no object spread or rest ({ ...x }, SPEC.md §20): a
# module or binding with one fails the whole config as it loads. qmllint
# catches it in make test, but only where it's installed; this catches the
# usual form anywhere.
if spread=$(grep -n -E '\{[[:space:]]*\.\.\.' shell/*.qml shell/lib/*.mjs | grep -v '_test\.mjs:'); then
    echo "FAIL: Qt's JavaScript has no object spread; list the properties:" >&2
    printf '%s\n' "$spread" >&2
    exit 1
fi

# Theme.qml takes its sizes from the mocks (SPEC.md §15), so the bar is
# as tall as the mocks show it.
theme_bar=$(sed -n 's/^ *readonly property int barHeight: \([0-9]*\)$/\1/p' shell/Theme.qml)
mock_bar=$(sed -n 's/^ *--bar-h: \([0-9]*\)px;$/\1/p' docs/mocks/common.css)
if test -z "$theme_bar" || test "$theme_bar" != "$mock_bar"; then
    echo "FAIL: Theme.qml's barHeight (${theme_bar:-none}) isn't docs/mocks/common.css's --bar-h (${mock_bar:-none})" >&2
    exit 1
fi

# The shell and the lock name their icon theme, since Qt picks none for
# tide's desktop. Quickshell reads the pragma only above the first import.
# Its loss also fails the load below, as icons that won't load, but this
# says why, and runs without qs.
for entry in shell/shell.qml shell/lock.qml shell/greeter.qml; do
    if ! sed '/^import /q' "$entry" | grep -q '^//@ pragma IconTheme Adwaita$'; then
        echo "FAIL: $entry doesn't name the Adwaita icon theme above its imports (SPEC.md §15)" >&2
        exit 1
    fi
done

# Quickshell's polkit module is optional (-DSERVICE_POLKIT=OFF), and an
# import of a missing module fails every file that has it. So it's
# imported only by polkit-agent.qml, which PolkitData loads only with
# TIDE_POLKIT=1; its lowercase name keeps it from being a type that
# anything compiles. A build without polkit isn't here to load, so this
# is checked as text, with no Quickshell needed.
if polkit_imports=$(grep -l '^import Quickshell\.Services\.Polkit' shell/*.qml) &&
    test "$polkit_imports" != shell/polkit-agent.qml; then
    echo "FAIL: only shell/polkit-agent.qml may import Quickshell.Services.Polkit, so the shell loads without it:" >&2
    printf '%s\n' "$polkit_imports" >&2
    exit 1
fi
if ! grep -q '^ *source: root\.enabled ? "polkit-agent\.qml" : ""$' shell/PolkitData.qml; then
    echo "FAIL: PolkitData.qml must load polkit-agent.qml only when TIDE_POLKIT=1, so the shell loads without Quickshell's polkit module" >&2
    exit 1
fi

# missing WHAT: skips the test, or fails it under $TIDE_REQUIRE_QS.
missing() {
    if test -n "${TIDE_REQUIRE_QS:-}"; then
        echo "FAIL: $prog: no $1 on PATH" >&2
        exit 1
    fi
    echo "SKIP: $prog: no $1 on PATH, so the shell isn't loaded; CI loads it" >&2
    exit 0
}
qs=${QS:-qs}
qs_path=$(command -v "$qs") || missing "$qs (Quickshell)"
sway_path=$(command -v sway) || missing "sway (to run headless)"
python_path=$(command -v python3) || missing "python3 (for the stand-in Hyprland and tidewm)"
go_path=$(command -v "${GO:-go}") || missing "${GO:-go} (to build tide-tz, which the bar's clocks run, tide-greetd, which the greeter talks to greetd through, and tide-msg, which the shell asks tidewm through)"
# Without wtype, nothing is typed, so the launcher, the lock's password and
# the greeter go untested.
if ! wtype_path=$(command -v wtype); then
    if test -n "${TIDE_REQUIRE_QS:-}" || test -n "${TIDE_LOCK_PASSWORD:-}"; then
        echo "FAIL: $prog: no wtype on PATH to type into the launcher, the lock and the greeter" >&2
        exit 1
    fi
    wtype_path=
fi
# Without grim, the bar isn't clicked: what a click opens is found in
# screenshots.
if ! clicks_grim=$(command -v grim); then
    if test -n "${TIDE_REQUIRE_QS:-}"; then
        echo "FAIL: $prog: no grim on PATH to find what a click on the bar opens" >&2
        exit 1
    fi
    clicks_grim=
fi
# With $TIDE_SCREENSHOTS, a picture of each loaded face goes there (CI
# uploads them), which needs grim.
grim_path=
if test -n "${TIDE_SCREENSHOTS:-}"; then
    if ! grim_path=$(command -v grim); then
        echo "FAIL: $prog: TIDE_SCREENSHOTS is set, but there's no grim on PATH to take them" >&2
        exit 1
    fi
    if ! mkdir -p "$TIDE_SCREENSHOTS"; then
        echo "FAIL: $prog: couldn't make $TIDE_SCREENSHOTS for the screenshots" >&2
        exit 1
    fi
fi
if ! notify_path=$(command -v notify-send); then
    if test -n "${TIDE_REQUIRE_QS:-}"; then
        echo "FAIL: $prog: no notify-send on PATH to send the shell notifications" >&2
        exit 1
    fi
    notify_path=
fi

wait=${TIDE_STEP_WAIT:-60}
case "$wait" in
    '' | *[!0-9]* | 0*)
        echo "$prog: TIDE_STEP_WAIT must be a whole number of seconds, not '$wait'" >&2
        exit 1
        ;;
esac

tmp=$(mktemp -d) || exit 1
qs_pid=
stand_in_pid=
keyboard_pid=
greetd_pid=
sway_pid=
bus_pid=
cleanup() {
    _status=$?
    for pid in $qs_pid $stand_in_pid $greetd_pid $keyboard_pid $sway_pid; do
        # It may have exited already.
        kill "$pid" 2>/dev/null
        wait "$pid"
    done
    # The daemon forked away, so it isn't this shell's child to wait for.
    test -z "$bus_pid" || kill "$bus_pid"
    # Logs asked for and lost fail the run, even one that passed.
    if test -n "${TIDE_KEEP_LOG:-}" && ! cat "$tmp"/*.qs.log >"$TIDE_KEEP_LOG"; then
        echo "FAIL: $prog: couldn't keep the logs in $TIDE_KEEP_LOG" >&2
        _status=1
    fi
    rm -rf "$tmp"
    exit "$_status"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir -p "$tmp/home" "$tmp/run" || exit 1
chmod 700 "$tmp/run" || exit 1

if ! make -s install-shell SHELL_DIR="$tmp/home/.config/quickshell/tide" >"$tmp/install.log" 2>&1; then
    echo "FAIL: make install-shell: $(cat "$tmp/install.log")" >&2
    exit 1
fi

# The shell's own commands, first on its PATH. Each is a wrapper that adds
# its run to $tmp/helpers.log and then runs the real one, from
# $tmp/helpers/real, so a run's command line names $tmp/helpers throughout
# (children looks for that).
mkdir -p "$tmp/helpers/real" || exit 1
# The real tide-sysmon reads this machine's /proc and /sys, and the sensor
# files its probe names are read in the background, which nothing here can
# wait on. This one's probe is fixed, and names none.
cat >"$tmp/helpers/real/tide-sysmon" <<'EOF' || exit 1
#!/bin/sh
case $1 in
    probe) printf 'page\t4096\n' ;;
    *)
        echo "tide-sysmon: the integration test's stand-in has only probe, not $1" >&2
        exit 2
        ;;
esac
EOF
chmod +x "$tmp/helpers/real/tide-sysmon" || exit 1
# hyprctl answers from the stand-in Hyprland's fixtures, at once: the
# shell runs it as a command, which settle waits for, and a request on the
# stand-in's socket would wait for a drain. Python runs as its child, not
# in its place, so its command line still names $tmp/helpers until it ends.
cat >"$tmp/helpers/real/hyprctl" <<EOF || exit 1
#!/bin/sh
"$python_path" "$PWD/shell/hyprland_stand_in.py" ctl "\$@"
EOF
chmod +x "$tmp/helpers/real/hyprctl" || exit 1
# gsettings and nmcli, for light and dark and the VPNs, and gdbus, for
# waking from sleep (their stand-ins say what they answer), copied so their monitors can exec a tail that
# ends with the shell; systemctl and timedatectl, for hypridle and the
# system's time zone.
for _helper in gsettings gdbus nmcli systemctl timedatectl udevadm busctl; do
    cp "shell/${_helper}_stand_in.sh" "$tmp/helpers/real/$_helper" || exit 1
    chmod +x "$tmp/helpers/real/$_helper" || exit 1
done
# tide keyboards, as the lock and the greeter run it, over one keyboard
# laid out as sysfs and udev's data have it.
mkdir -p "$tmp/input/event0/device/device" "$tmp/udev" || exit 1
printf '13:64\n' >"$tmp/input/event0/dev" || exit 1
printf 'Test keyboard\n' >"$tmp/input/event0/device/name" || exit 1
printf 'E:ID_INPUT=1\nE:ID_INPUT_KEY=1\nE:ID_INPUT_KEYBOARD=1\n' >"$tmp/udev/c13:64" || exit 1
# tide caps-lock, over that keyboard's Caps Lock light, off.
mkdir -p "$tmp/leds/input0::capslock" || exit 1
printf '0\n' >"$tmp/leds/input0::capslock/brightness" || exit 1
cat >"$tmp/helpers/real/tide" <<EOF || exit 1
#!/bin/sh
TIDE_KEYBOARDS_SYS="$tmp/input" TIDE_KEYBOARDS_UDEV="$tmp/udev" TIDE_LEDS_SYS="$tmp/leds" exec sh "$PWD/bin/tide" "\$@"
EOF
chmod +x "$tmp/helpers/real/tide" || exit 1
# With the Go that's installed, as the Makefile builds. Without git's
# status, which git refuses for a checkout another user owns (CI's, in its
# container): a binary for this run needs no stamp.
if ! GOTOOLCHAIN=local "$go_path" build -buildvcs=false -o "$tmp/helpers/real/tide-tz" ./cmd/tide-tz >"$tmp/go.log" 2>&1; then
    echo "FAIL: couldn't build tide-tz: $(cat "$tmp/go.log")" >&2
    exit 1
fi
# The greeter's connection to greetd, which tide-greeter passes it.
if ! GOTOOLCHAIN=local "$go_path" build -buildvcs=false -o "$tmp/tide-greetd" ./cmd/tide-greetd >"$tmp/go.log" 2>&1; then
    echo "FAIL: couldn't build tide-greetd: $(cat "$tmp/go.log")" >&2
    exit 1
fi
# What the shell asks tidewm through in its session, the real one, which
# the stand-in tidewm answers at once.
if ! GOTOOLCHAIN=local "$go_path" build -buildvcs=false -o "$tmp/helpers/real/tide-msg" ./cmd/tide-msg >"$tmp/go.log" 2>&1; then
    echo "FAIL: couldn't build tide-msg: $(cat "$tmp/go.log")" >&2
    exit 1
fi
helpers="tide-sysmon tide-tz hyprctl tide-msg gsettings gdbus nmcli systemctl timedatectl udevadm busctl tide"
: >"$tmp/helpers.log" || exit 1
for _helper in $helpers; do
    cat >"$tmp/helpers/$_helper" <<EOF || exit 1
#!/bin/sh
printf '%s\n' "$_helper \$*" >>"$tmp/helpers.log"
exec "$tmp/helpers/real/$_helper" "\$@"
EOF
    chmod +x "$tmp/helpers/$_helper" || exit 1
done

# A session bus of the test's own; dbus-daemon returns once it's ready.
# Without one, the shell's D-Bus services can't start, which Quickshell
# reports as its own warnings, not the shell's.
bus_address=
if command -v dbus-daemon >/dev/null 2>&1; then
    bus_address=unix:path=$tmp/run/bus
    if ! bus_pid=$(dbus-daemon --session --address="$bus_address" --fork --print-pid=1 --nopidfile); then
        echo "FAIL: couldn't start a session bus for the shell" >&2
        exit 1
    fi
else
    echo "$prog: no dbus-daemon, so the shell runs without a session bus" >&2
fi

# waited FAILURE N: whether N tenths of a second have passed, which ends a
# wait by failing the test with FAILURE.
waited() {
    test "$2" -lt "$((wait * 10))" && return 1
    echo "FAIL: $1 in $wait s" >&2
    return 0
}

# Headless sway, with nothing to draw on and no X server: a compositor for
# the shell's windows, and no more.
printf 'xwayland disable\n' >"$tmp/sway.conf" || exit 1
env -i PATH="$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" \
    WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
    "$sway_path" -c "$tmp/sway.conf" >"$tmp/sway.log" 2>&1 &
sway_pid=$!
i=0
until test -S "$tmp/run/wayland-1"; do
    if ! kill -0 "$sway_pid" 2>/dev/null || waited "sway didn't start" "$i"; then
        echo "FAIL: headless sway didn't start:" >&2
        cat "$tmp/sway.log" >&2
        exit 1
    fi
    sleep 0.1
    i=$((i + 1))
done

# barrier: returns once Quickshell has handled everything that reached it
# before the call. It answers IPC on its event loop, which takes, in one
# pass, all that's arrived since the last; it may answer before the rest of
# that pass, but a second request is only taken in a later pass. A loop
# that's stuck never answers, so each wait has the limit.
barrier() {
    for _ in 1 2; do
        if ! timeout "$wait" env -i PATH="$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" \
            LANG=C.UTF-8 "$qs_path" ipc --pid "$qs_pid" show >"$tmp/ipc.log" 2>&1; then
            echo "FAIL: $_what loaded, but didn't answer IPC within $wait s:" >&2
            cat "$tmp/ipc.log" "$log" >&2
            exit 1
        fi
    done
}

# children: names, one per line, what the shell has started and not yet
# taken in: one of its commands from $tmp/helpers still running, or any
# child that has exited and isn't yet reaped. Quickshell reaps a child
# when it handles its exit, so once there are none, a barrier means their
# output and their exits have been handled too.
children() {
    for _stat in /proc/[0-9]*/stat; do
        # A process that ended since the glob has no stat to read.
        read -r _line 2>/dev/null <"$_stat" || continue
        # After the command name, which is in parentheses and may hold
        # anything: the state, then the parent's PID.
        _fields=${_line##*) }
        _state=${_fields%% *}
        _fields=${_fields#* }
        test "${_fields%% *}" = "$qs_pid" || continue
        if test "$_state" = Z; then
            echo "a command that has exited"
            continue
        fi
        _pid=${_stat#/proc/}
        # Empty, so not one of the helpers, if it ended since its stat was
        # read.
        _command=$(tr '\0' ' ' 2>/dev/null <"/proc/${_pid%/stat}/cmdline")
        case $_command in
            # Long-running event monitors stay up until the shell exits;
            # subscribed() waits for their SUBSCRIBE before settle returns.
            *"$tmp/helpers/real/tide-msg --subscribe "*)
                ;;
            *"$tmp/helpers/"*)
                _command=${_command#*"$tmp/helpers/"}
                _command=${_command#real/}
                echo "${_command%% *}"
                ;;
        esac
    done
}

# subscribed: whether every `tide-msg --subscribe` the shell started in
# this load has had its SUBSCRIBE drained into $tmp/answered. Without
# this, settle could finish before the Go process connects to the
# stand-in's socket.
subscribed() {
    test "$stand_in_name" = tidewm || return 0
    _subs=$(tail -n "+$((${_load_from:-0} + 1))" "$tmp/helpers.log" | awk '$1 == "tide-msg" && $2 == "--subscribe" { n = split($3, a, ","); for (i = 1; i <= n; i++) print a[i] }')
    test -n "$_subs" || return 0
    while IFS= read -r _ev; do
        if ! grep -q "^subscribe .*\"$_ev\"" "$tmp/answered"; then
            return 1
        fi
    done <<EOF
$_subs
EOF
    return 0
}

# helpers: waits until children names nothing, failing the test unless
# that comes in time.
helpers() {
    i=0
    while _running=$(children) && test -n "$_running"; do
        if waited "$_what wasn't done with $(printf '%s\n' "$_running" | head -n 1)" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
}

# stand_in COMMAND: asks the stand-in compositor, Hyprland or tidewm as
# load started it, to drain or play, and prints its answer.
stand_in() {
    if ! timeout "$wait" "$python_path" "$stand_in" "$1" "$stand_in_dir" 2>"$tmp/stand-in.err"; then
        echo "FAIL: the stand-in $stand_in_name didn't $1: $(cat "$tmp/stand-in.err")" >&2
        cat "$tmp/stand-in.log" >&2
        exit 1
    fi
}

# runs: how many times the shell has run one of its commands.
runs() {
    wc -l <"$tmp/helpers.log"
}

# settle: answers the shell's requests of the compositor, and lets it take in the
# answers and its commands' output, until it has nothing more to ask or
# run. Each pass waits for the commands the shell has started to end,
# then takes a barrier, then drains the stand-in, which answers only
# then. The barrier comes after those commands' exits, as after the
# answers of the pass before, so it returns only once the shell has
# handled them, and sent any request or started any command that set off.
# A pass that drains no request and in which no command started ends it.
# A command started since the pass began has added its run to the log, or
# is still running its wrapper: Qt (6.10) starts a process with vfork
# semantics, so it has exec'd before the shell goes on. Each answered
# request is added to $tmp/answered.
settle() {
    _until=$(($(date +%s) + wait))
    while :; do
        _runs=$(runs) || exit 1
        helpers
        barrier
        _answered=$(stand_in drain) || exit 1
        if test -z "$_answered" && test "$(runs)" = "$_runs" && test -z "$(children)" && subscribed; then
            return
        fi
        test -z "$_answered" || printf '%s\n' "$_answered" >>"$tmp/answered"
        if test "$(date +%s)" -ge "$_until"; then
            echo "FAIL: $_what was still asking $stand_in_name, or running commands, after $wait s" >&2
            exit 1
        fi
    done
}

# started FROM CALLS: waits until the shell has made each call in CALLS,
# a line each, since its run log had FROM lines, failing the test unless
# that comes in time. A call is the start of a run's line: the command,
# and as many of its arguments as tell it from the shell's other runs of
# that command. The shell may make one only once it has read files in the
# background (the clocks' tide-tz waits on their settings), which nothing
# else here can wait on.
started() {
    _from=$1
    while IFS= read -r _call; do
        i=0
        until tail -n "+$((_from + 1))" "$tmp/helpers.log" |
            awk -v call="$_call" 'index($0, call) == 1 { found = 1 } END { exit !found }'; do
            if ! kill -0 "$qs_pid" 2>/dev/null; then
                echo "FAIL: $_what exited before it ran \"$_call...\":" >&2
                grep -v '^\[' "$log" >&2
                exit 1
            fi
            if waited "$_what never ran \"$_call...\"" "$i"; then
                grep -v '^\[' "$log" >&2
                exit 1
            fi
            sleep 0.1
            i=$((i + 1))
        done
    done <<EOF
$2
EOF
}

# load NAME WHAT ARG...: starts `qs ARG...` on the headless sway, with a
# fresh stand-in Hyprland and the shell's commands, and fails the test
# unless it loads WHAT, asks Hyprland for its windows, takes in its events
# and its commands' output, and through all of that has nothing reported
# by the shell's own files, nor anything the clocks warn of. Local time is
# New York's, one of the default clocks, so it's hidden as local. With
# $load_compositor set to tidewm, it's tidewm's session instead (SPEC.md
# §5.3), on a stand-in tidewm, and WHAT must ask tidewm for its
# workspaces, monitors and windows, and Hyprland for nothing. With
# $load_env, it starts qs with those settings too; with $load_runs, it
# waits for the shell to make each of those calls (started) before it
# settles;
# and with $after_load, it runs that function once all of that has
# settled. Its log is $tmp/NAME.qs.log. Nothing edits the files during
# the test, so the file watcher is off, as tide-lock.service has it.
# shot NAME: with $TIDE_SCREENSHOTS, the headless screen as NAME.png there,
# to look at; nothing compares it. A screenshot that fails fails the test.
shot() {
    test -n "$grim_path" || return 0
    if ! env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        "$grim_path" "$TIDE_SCREENSHOTS/$1.png" 2>"$tmp/grim.err"; then
        echo "FAIL: couldn't take a screenshot of $_what: $(cat "$tmp/grim.err")" >&2
        exit 1
    fi
}

load() {
    _name=$1
    _what=$2
    log=$tmp/$1.qs.log
    shift 2
    : >"$log" || exit 1
    : >"$tmp/answered" || exit 1

    if test "${load_compositor:-}" = tidewm; then
        # tidewm's session names tidewm first (session/tide-tidewm.desktop),
        # and Quickshell's I3 module and tide-msg find tidewm by SWAYSOCK.
        stand_in=shell/tidewm_stand_in.py
        stand_in_name=tidewm
        stand_in_dir=$tmp/run/tidewm
        compositor_env="XDG_CURRENT_DESKTOP=tidewm:tide SWAYSOCK=$stand_in_dir/ipc.sock"
    else
        # Quickshell finds Hyprland by HYPRLAND_INSTANCE_SIGNATURE, and only
        # if its directory is there as it starts.
        stand_in=shell/hyprland_stand_in.py
        stand_in_name=Hyprland
        stand_in_dir=$tmp/run/hypr/tide-test
        compositor_env=HYPRLAND_INSTANCE_SIGNATURE=tide-test
    fi
    "$python_path" "$stand_in" serve "$stand_in_dir" >"$tmp/stand-in.log" 2>&1 &
    stand_in_pid=$!
    i=0
    until test -S "$stand_in_dir/control.sock"; do
        if ! kill -0 "$stand_in_pid" 2>/dev/null || waited "the stand-in $stand_in_name didn't start" "$i"; then
            echo "FAIL: the stand-in $stand_in_name didn't start:" >&2
            cat "$tmp/stand-in.log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done

    _load_from=$(runs) || exit 1
    # No NetworkManager runs here, so the shell's network agent (SPEC.md
    # §5.6) is off: tide-agent would only fail to start, and say so in a
    # notification the notification checks would count. tide-tabs isn't
    # built here either, so the browser tabs' relay (§8.3) is off too, and
    # wouldn't warn that it couldn't start.
    # shellcheck disable=SC2086 # $compositor_env and $load_env are settings
    env -i PATH="$tmp/helpers:$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" \
        ${bus_address:+DBUS_SESSION_BUS_ADDRESS="$bus_address"} TIDE_AGENT=0 TIDE_TABS=0 \
        LANG=C.UTF-8 TZ=America/New_York QT_QPA_PLATFORM=wayland WAYLAND_DISPLAY=wayland-1 \
        $compositor_env QS_DISABLE_FILE_WATCHER=1 \
        ${load_env:-} "$qs_path" "$@" >"$log" 2>&1 &
    qs_pid=$!

    # Quickshell says either, once the config has compiled and its objects
    # exist, so every binding it starts with has run.
    i=0
    while :; do
        if grep -q 'Configuration Loaded\|Failed to load configuration' "$log"; then
            break
        fi
        if ! kill -0 "$qs_pid" 2>/dev/null; then
            break
        fi
        if waited "Quickshell didn't start" "$i"; then
            cat "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # Loading is synchronous, but what it queued (a Qt.callLater, a queued
    # signal) runs on the event loop afterward, and so does what the
    # compositor's answers and events and the shell's commands set off: settle waits for
    # all of it. What waits on anything else outside (another command, a
    # file read) can't be waited for without a timer, and isn't covered.
    _listeners=0
    if grep -q 'Configuration Loaded' "$log"; then
        if test -n "${load_runs:-}"; then
            started "$_load_from" "$load_runs"
        fi
        settle
        # What the shell runs from here on, it ran for the events.
        _play_from=$(runs) || exit 1
        _listeners=$(stand_in play) || exit 1
        settle
        shot "$_name"
        if test -n "${after_load:-}"; then
            "$after_load"
        fi
    fi
    # It may have exited already, having failed.
    kill "$qs_pid" 2>/dev/null
    wait "$qs_pid"
    qs_pid=
    kill "$stand_in_pid"
    wait "$stand_in_pid"
    stand_in_pid=
    rm -rf "$stand_in_dir"

    if ! grep -q 'Configuration Loaded' "$log"; then
        echo "FAIL: Quickshell couldn't load $_what:" >&2
        cat "$log" >&2
        exit 1
    fi
    reports "$_what loaded"
    # The commands' inputs are fixed (the default zones, $TZ, the system's
    # tzdata; the stand-ins' answers), so anything the shell's commands
    # warn of is a failure.
    # On tidewm, Quickshell's I3 module logs a command tidewm refused.
    if grep -E "tide: (busctl|gdbus|tide-tz|tide-sysmon|tide-msg|tidewm can't|clocks|bar title|focus|gsettings|nmcli|no nmcli|systemctl|hyprctl binds)|tide: couldn't (start (tide-|hyprctl|gsettings|systemctl)|run (nmcli|hyprctl|tide-msg)|replay|tell|apply|keep|read tidewm)|tide-(lock|greeter): (hyprctl|tide-msg|couldn't start (hyprctl|tide-msg)|keyboards|caps lock)|Error occurred while running command" "$log" >"$tmp/reports"; then
        echo "FAIL: $_what loaded, but its commands warned:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    # Without these, the run says nothing about the compositor's data.
    if test "$stand_in_name" = tidewm; then
        tidewm_asked
    elif ! grep -qx 'j/clients' "$tmp/answered"; then
        echo "FAIL: $_what never asked the stand-in Hyprland for its windows" >&2
        exit 1
    fi
    if test "$_listeners" -lt 1; then
        echo "FAIL: $_what never listened for the stand-in $stand_in_name's events" >&2
        exit 1
    fi
    if test -n "${load_compositor:-}"; then
        echo "ok: Quickshell loads $_what in $load_compositor's session"
    else
        echo "ok: Quickshell loads $_what"
    fi
}

# tidewm_asked: fails the test unless, in tidewm's session, the shell, or
# the lock as tidewm-lock, asked Hyprland for nothing, and the shell (its
# run log from $_load_from on, and what the stand-in answered) asked
# tidewm for its workspaces and monitors, as Quickshell's I3 module does,
# listened for its windows' events, and asked tide-msg for its window
# tree, as TidewmData does once it's listening; and asked Hyprland for
# nothing, neither running hyprctl nor making a request of Quickshell's
# Hyprland module, which has no Hyprland to ask and says so.
tidewm_asked() {
    if tail -n "+$((_load_from + 1))" "$tmp/helpers.log" | grep '^hyprctl ' >"$tmp/reports"; then
        echo "FAIL: $_what ran hyprctl in tidewm's session:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    if grep 'quickshell\.hyprland\.ipc' "$log" >"$tmp/reports"; then
        echo "FAIL: $_what asked Hyprland in tidewm's session:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    if grep 'quickshell\.I3\.ipc: Received unknown event' "$log" >"$tmp/reports"; then
        echo "FAIL: $_what couldn't read one of the stand-in tidewm's events:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    # The lock asks only for the keyboard's layout, for its name, and
    # again on each of tidewm's input events (LockKeymap.qml).
    if test "$_name" = tidewm-lock; then
        if ! grep -q '^subscribe .*"input"' "$tmp/answered"; then
            echo "FAIL: $_what never listened for the stand-in tidewm's input events" >&2
            exit 1
        fi
        if ! tail -n "+$((_load_from + 1))" "$tmp/helpers.log" | head -n "$((_play_from - _load_from))" | grep -qx 'tide-msg --type get_inputs'; then
            echo "FAIL: $_what should ask tide-msg for the keyboard as it starts; it ran:" >&2
            tail -n "+$((_load_from + 1))" "$tmp/helpers.log" >&2
            exit 1
        fi
        if ! tail -n "+$((_play_from + 1))" "$tmp/helpers.log" | grep -qx 'tide-msg --type get_inputs'; then
            echo "FAIL: $_what should ask tide-msg for the keyboard again on tidewm's input event; after the events it ran:" >&2
            tail -n "+$((_play_from + 1))" "$tmp/helpers.log" >&2
            exit 1
        fi
        return
    fi
    for _request in get_workspaces get_outputs; do
        if ! grep -qx "$_request" "$tmp/answered"; then
            echo "FAIL: $_what never asked the stand-in tidewm for $_request" >&2
            exit 1
        fi
    done
    if ! grep -q '^subscribe .*"window"' "$tmp/answered"; then
        echo "FAIL: $_what never listened for the stand-in tidewm's window events" >&2
        exit 1
    fi
    # The bar's layout symbol (LayoutData.qml).
    if ! grep -q '^subscribe .*"layout"' "$tmp/answered"; then
        echo "FAIL: $_what never listened for the stand-in tidewm's layout events" >&2
        exit 1
    fi
    if ! tail -n "+$((_load_from + 1))" "$tmp/helpers.log" | grep -qx 'tide-msg --type get_tree'; then
        echo "FAIL: $_what never asked tide-msg for tidewm's windows" >&2
        exit 1
    fi
}

# reports CONTEXT: fails the test on anything the shell's own files reported
# in $log. Quickshell names them @File.qml or @lib/file.mjs.
reports() {
    if grep -E '@[A-Za-z]+\.qml|@lib/[a-z_]+\.mjs' "$log" >"$tmp/reports"; then
        echo "FAIL: $1, but its files reported:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    # Qt's, for an expression it couldn't compile, such as a validator's.
    if grep 'invalid QRegularExpression' "$log" >"$tmp/reports"; then
        echo "FAIL: $1, but a regular expression is invalid:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    # Quickshell's word for an icon it drew as a placeholder.
    if grep 'Could not load icon' "$log" >"$tmp/reports"; then
        echo "FAIL: $1, but an icon wouldn't load; is the Adwaita icon theme installed?" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
}

# lock_files: waits for the lock to name the bad clocks.local.json and the
# bad wallpaper record the test gave it, as it reads them after loading.
# load runs it, as $after_load.
lock_files() {
    i=0
    until grep -qF 'tide-lock: clocks.local.json: hour24 must be true or false; the clock keeps its last settings' "$log" &&
        grep -qF "tide-lock: $wallpaper_record: expected a file's absolute path or a color, on a line of its own; no wallpaper" "$log"; do
        if waited "the lock didn't name the bad hour24 in $clocks_local and the relative path in $wallpaper_record" "$i"; then
            cat "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
}

# notify: sends the shell, the notification server in this run, a
# notification whose icon no theme has and a critical one, then lets it
# take them in. load runs it, as $after_load.
notify() {
    for _args in "-i tide-test-no-such-icon|Probe|An icon no theme has" \
        "-u critical|Probe critical|A critical one, which stays up"; do
        IFS='|' read -r _opts _summary _body <<EOF
$_args
EOF
        # The id it prints says the server took it.
        # shellcheck disable=SC2086 # $_opts is two words on purpose
        if ! _id=$(timeout "$wait" env -i PATH="$PATH" HOME="$tmp/home" \
            ${bus_address:+DBUS_SESSION_BUS_ADDRESS="$bus_address"} LANG=C.UTF-8 \
            "$notify_path" -p -a Probe $_opts "$_summary" "$_body" 2>"$tmp/notify.err") || test -z "$_id"; then
            echo "FAIL: the notification server didn't take \"$_summary\": $(cat "$tmp/notify.err")" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
    done
    settle
    presenter
}

# want_status TARGET WANT WHAT: fails the test unless `ipc call TARGET
# status` answers WANT, after WHAT.
want_status() {
    _status=$(ipc call "$1" status) || exit 1
    if test "$_status" != "$2"; then
        echo "FAIL: $1 should be $2 after $3; it's $_status" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
}

# presenter: presenter mode (SPEC.md §10) over IPC, as Super+P and Super+S
# call it, with the shell as the notification server: on, it holds keep
# awake; turning Do not disturb off ends it and leaves keep awake on, as
# yours; Super+S then turns that off. notify runs it.
presenter() {
    want_status presenter off "the shell started"
    want_status keepawake off "the shell started"
    ipc call presenter toggle >/dev/null || exit 1
    want_status presenter on "Super+P"
    want_status keepawake on "Super+P"
    ipc call notifications setDnd false >/dev/null || exit 1
    want_status presenter off "Do not disturb was turned off while presenting"
    want_status keepawake on "Do not disturb was turned off while presenting"
    ipc call keepawake toggle >/dev/null || exit 1
    want_status keepawake off "Super+S"
    settle
}

# reinstall: `make install-shell` over the running shell, as `make
# install` does, holds its reload until every file is in, then reloads it
# once, and that reload loads (shell/install.sh, SPEC.md §5.4). The file
# watcher is off here, so only the reload it asks for happens.
reinstall() {
    _reloads=$(grep -c 'Reloading configuration' "$log")
    _loaded=$(grep -c 'Configuration Loaded' "$log")
    if ! env -i PATH="$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" LANG=C.UTF-8 \
        TIDE_QS="$qs_path" make -s install-shell SHELL_DIR="$tmp/home/.config/quickshell/tide" \
        >"$tmp/install.log" 2>&1; then
        echo "FAIL: make install-shell over the running shell: $(cat "$tmp/install.log")" >&2
        exit 1
    fi
    if grep -q "couldn't tell the shell" "$tmp/install.log"; then
        echo "FAIL: make install-shell couldn't tell the running shell to reload: $(cat "$tmp/install.log")" >&2
        exit 1
    fi
    _i=0
    until test "$(grep -c 'Configuration Loaded' "$log")" -gt "$_loaded"; do
        if grep -q 'Failed to load configuration' "$log" || waited "the shell didn't reload after make install-shell" "$_i"; then
            echo "FAIL: the shell didn't reload after make install-shell:" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        _i=$((_i + 1))
    done
    if test "$(grep -c 'Reloading configuration' "$log")" -ne $((_reloads + 1)); then
        echo "FAIL: make install-shell should reload the running shell once:" >&2
        grep 'Reloading configuration' "$log" >&2
        exit 1
    fi
    settle
    reports "the shell reloaded after make install-shell"
}

# tidewm_loaded: what's checked of the shell in tidewm's session, once
# it's loaded: that its settings pages wrote tidewm's own files, which
# conf's tidewm config includes (SPEC.md §16), and that it named home `in`
# again once the stand-in tidewm renamed it (§6.5), by tidewm's rename
# command, that the workspace keys' calls go by the bar's order (§6.6),
# and that it followed tidewm's window events, so Super+Z (§6.7)
# minimizes the window they opened and focused last. load runs it, as
# $after_load.
tidewm_loaded() {
    for _page in input appearance outputs layouts floating; do
        if ! grep -q '^# Written by tide' "$tidewm_conf/tide-$_page.conf" 2>/dev/null; then
            echo "FAIL: the shell should write tidewm's tide-$_page.conf in $tidewm_conf; it has: $(cat "$tidewm_conf/tide-$_page.conf" 2>&1)" >&2
            exit 1
        fi
    done
    if ! grep -qxF 'run_command rename workspace mail to in' "$tmp/answered"; then
        echo "FAIL: the shell should name home in again once tidewm renames it mail; it asked tidewm:" >&2
        cat "$tmp/answered" >&2
        exit 1
    fi
    # The workspace keys conf binds on tidewm (SPEC.md §6.6): Super+1 and
    # Super+Tab, from workspace 1, go to home, first on the bar, by name;
    # Super+Shift+1 sends draft, focused, there; and Super+0 goes to the
    # last on the bar, 3, after the standing workspaces and the named ones.
    _went=$(grep -cxF 'run_command workspace number in' "$tmp/answered")
    _went3=$(grep -cxF 'run_command workspace number 3' "$tmp/answered")
    for _key in "go 1" homeOrBack; do
        # shellcheck disable=SC2086 # the function and its argument
        _answer=$(ipc call workspaces $_key) || exit 1
        if test "$_answer" != "went to in"; then
            echo "FAIL: \`workspaces $_key\` should go to home, in, from workspace 1; it answered: $_answer" >&2
            exit 1
        fi
    done
    _answer=$(ipc call workspaces send 1) || exit 1
    if test "$_answer" != "sent 23 to in"; then
        echo "FAIL: \`workspaces send 1\` should send draft (23), focused, home; it answered: $_answer" >&2
        exit 1
    fi
    _answer=$(ipc call workspaces go 0) || exit 1
    if test "$_answer" != "went to 3"; then
        echo "FAIL: \`workspaces go 0\` should go to 3, last on the bar; it answered: $_answer" >&2
        exit 1
    fi
    settle
    if test "$(grep -cxF 'run_command workspace number in' "$tmp/answered")" -ne $((_went + 2)) \
        || test "$(grep -cxF 'run_command workspace number 3' "$tmp/answered")" -ne $((_went3 + 1)) \
        || ! grep -qxF 'run_command [con_id=23] move to workspace number in' "$tmp/answered"; then
        echo "FAIL: Super+1 and Super+Tab should each go to in, Super+Shift+1 send [con_id=23] there, and Super+0 go to 3; the shell asked tidewm:" >&2
        cat "$tmp/answered" >&2
        exit 1
    fi
    # The stand-in's events end by opening draft on workspace 1, which its
    # fixtures keep focused (Quickshell asks for the workspaces again after
    # a workspace event), and focusing it: Super+Z minimizes it, by its
    # container, so the shell followed the window events.
    # `tide reload` (Super+Shift+R) tells the shell it reloaded tidewm's
    # config, which tidewm has no event for, and the shell asks for its
    # errors again (SPEC.md §7.4).
    _asked=$(grep -cxF 'tide-msg --type get_config' "$tmp/helpers.log")
    ipc call configerrors reloaded >/dev/null || exit 1
    settle
    if test "$(grep -cxF 'tide-msg --type get_config' "$tmp/helpers.log")" -le "$_asked"; then
        echo "FAIL: \`configerrors reloaded\` should ask tide-msg for tidewm's config errors again; the shell ran:" >&2
        cat "$tmp/helpers.log" >&2
        exit 1
    fi
    _minimized=$(ipc call windows minimize) || exit 1
    if test "$_minimized" != minimized; then
        echo "FAIL: Super+Z should minimize the window tidewm's events focused; it answered: $_minimized" >&2
        exit 1
    fi
    settle
    if ! grep -qxF 'run_command [con_id=23] minimize enable' "$tmp/answered"; then
        echo "FAIL: Super+Z should minimize draft ([con_id=23]), which tidewm's events opened and focused last; the shell asked tidewm:" >&2
        cat "$tmp/answered" >&2
        exit 1
    fi
}

# The bar's height (Theme.qml's barHeight).
bar_height=36

# drawn_to X: the screen's width and height, then the row under the last
# thing drawn below the bar in column X, or 0 for nothing: under the bar,
# the headless output is black.
drawn_to() {
    env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        "$clicks_grim" -t ppm - 2>"$tmp/grim.err" | "$python_path" -c '
import re, sys
data = sys.stdin.buffer.read()
ppm = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\s", data)
if not ppm:
    sys.exit("grim gave no screenshot")
width, height, x, bar = int(ppm[1]), int(ppm[2]), int(sys.argv[1]), int(sys.argv[2])
column = [data[ppm.end() + (y * width + x) * 3:][:3] for y in range(height)]
print(width, height, max((y + 1 for y in range(bar, height) if column[y] != b"\0\0\0"), default=0))
' "$1" "$bar_height" 2>>"$tmp/grim.err"
}

# drawn X: sets $_width and $_height to the screen's, and $_drawn to
# drawn_to X's row, failing the test if there's no screenshot.
drawn() {
    if ! _screen=$(drawn_to "$1"); then
        echo "FAIL: couldn't take a screenshot of $_what: $(cat "$tmp/grim.err")" >&2
        exit 1
    fi
    read -r _width _height _drawn <<EOF
$_screen
EOF
}

# pointer [COMMAND...]: has the virtual pointer do COMMAND (one of
# shell/virtual_pointer.py's), and waits until the compositor has it; with
# none, waits for it to start. A write to a pointer that's gone kills only
# the subshell, and the read says why.
pointer() {
    test $# -eq 0 || (echo "$*" >&8)
    if ! read -r _said <&9; then
        echo "FAIL: the virtual pointer stopped: $(cat "$tmp/pointer.err")" >&2
        exit 1
    fi
}

# shown_page PAGE FAILURE: waits until Settings shows PAGE, failing the
# test with FAILURE.
shown_page() {
    i=0
    until test "$(ipc call settings shownPage)" = "$1"; do
        if waited "$2" "$i"; then
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
}

# nothing_below X FAILURE: closes Settings, takes the pointer off the bar,
# and waits until nothing's drawn below the bar in column X, failing the
# test with FAILURE.
nothing_below() {
    ipc call settings close >/dev/null || exit 1
    pointer move "$((_width / 2))" "$((_height / 2))"
    i=0
    while :; do
        drawn "$1"
        test "$_drawn" != 0 || return 0
        if waited "$2" "$i"; then
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
}

# bar_clicks: fails the test unless a right-click on the bar's local clock
# opens Settings on the Clocks page, and a click opens the clocks' dropdown,
# whose last row, Settings…, closes it and opens that page too (SPEC.md
# §7.1). The pointer is shell/virtual_pointer.py's. The dropdown is found in
# screenshots, as what's drawn below the bar in a column through it, and
# its last row is 32 px tall, 14 px above its bottom (MenuRow.qml,
# ClocksPopover.qml).
bar_clicks() {
    if test -z "$clicks_grim"; then
        echo "$prog: no grim, so the bar isn't clicked" >&2
        return
    fi
    drawn 0
    # Local's clock ends the bar, and the dropdown, 640 px wide, ends with it.
    _clock_x=$((_width - 40)) _clock_y=$((bar_height / 2)) _column=$((_width - 200))
    mkfifo "$tmp/pointer.in" "$tmp/pointer.out" || exit 1
    env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        "$python_path" shell/virtual_pointer.py "$_width" "$_height" "$wait" \
        <"$tmp/pointer.in" >"$tmp/pointer.out" 2>"$tmp/pointer.err" &
    _pointer_pid=$!
    exec 8>"$tmp/pointer.in" 9<"$tmp/pointer.out"
    pointer

    pointer move "$_clock_x" "$_clock_y"
    pointer click right
    shown_page clocks "a right-click on the clocks didn't open Settings on the Clocks page"
    nothing_below "$_column" "Settings didn't close"

    # Hovering, the clocks may show a tip below the bar: the dropdown is
    # whatever comes once they're clicked.
    pointer move "$_clock_x" "$_clock_y"
    settle
    drawn "$_column"
    _hovered=$_drawn
    pointer click left
    i=0
    until drawn "$_column" && test "$_drawn" != "$_hovered"; do
        if waited "a click on the clocks didn't open their dropdown" "$i"; then
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # Its first frame may come before all it shows.
    settle
    drawn "$_column"
    pointer move "$_column" "$((_drawn - 14 - 32 / 2))"
    pointer click left
    shown_page clocks "the clocks' dropdown's Settings… didn't open Settings on the Clocks page"
    nothing_below "$_column" "the clocks' dropdown's Settings… didn't close the dropdown"

    exec 8>&- 9<&-
    wait "$_pointer_pid" || {
        echo "FAIL: the virtual pointer failed: $(cat "$tmp/pointer.err")" >&2
        exit 1
    }
    echo "ok: a right-click on the clocks opens their settings, and so does their dropdown's Settings…"
}

# shell_loaded: what's checked of the first shell, once it's loaded.
shell_loaded() {
    written_settings
    bar_clicks
    reinstall
}

# written_settings: fails the test unless the shell started by writing
# home's default name for conf's hyprland.lua (SPEC.md §6.5), and
# hypridle's default timings and no suspend on AC (SPEC.md §10), and no
# mouse or touchpad settings for conf's hyprland.lua (§16); then, for each,
# given a hand edit to its .local.json and straight after it settings over
# IPC as the settings panel's pages give them, wrote them all to its
# .local.json and to the file read, and restarted hypridle or reapplied the
# devices again. Then the same for the Clocks page: a zone added, labeled
# and moved, and one refused, written to clocks.local.json and looked up
# by the bar, then 24-hour time turned off there. Then the Layouts page: none written at startup, then two
# settings over a hand edit, written to layouts.local.json and the file
# layout.lua reads, and applied again. Then the Appearance page: two
# settings set over a hand edit, and the same time for light and dark
# refused. Then the Displays page: no monitor settings written at
# startup, then a scale and a place for the stand-in's monitor over a hand
# edit, written to outputs.local.json and the file conf reads, and applied
# again; then the hand-edited monitor reset. Then Start at login: its empty
# list recorded as run in the stand-in's graphical session, and a command
# added over a hand edit and one refused. Then the Notifications page:
# the schedule turned on over a hand edit, a bad day refused, and an entry
# muted and another unmuted over a hand-edited list. Then the Clipboard
# page: its defaults written for tide clipboard store, a cap set over a
# hand edit, and a cap of 0 refused. Then the Power page: Lock set over a
# hand edit, written for conf and the lid switch held, and a lid action
# that isn't one refused. Then the Workspaces page: a standing workspace
# added over a hand edit, a pattern with no capture group refused, and a
# workspace's switch turned on and an app pinned. Before all that, it checks the
# shell recorded no wallpaper for the lock, having none to draw (§15).
# The clicks come before the shell need have heard of the hand edit, and
# the second before the first could be written in the background. load
# runs it, as $after_load.
written_settings() {
    i=0
    # None is an empty line, then the position: fill, with none set, then
    # light or dark, as the shell is now (SPEC.md §10).
    until test -e "$wallpaper_record" && { test "$(cat "$wallpaper_record")" = "$(printf '\nfill\ndark')" ||
        test "$(cat "$wallpaper_record")" = "$(printf '\nfill\nlight')"; }; do
        if waited "the shell didn't record no wallpaper for the lock in $wallpaper_record" "$i"; then
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # The greeter's copy of the look (SPEC.md §11), in the folder setup
    # makes for the user: the default schedule, and no wallpaper to copy.
    i=0
    until test -s "$look_json" && grep -qF '"mode": "schedule"' "$look_json" &&
        grep -qF '"darkWallpaper"' "$look_json"; do
        if waited "the shell didn't keep its look for the greeter in $look_json" "$i"; then
            cat "$look_json" >&2 2>/dev/null
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # Home by its default name, and no apps of its own, for conf's
    # hyprland.lua (SPEC.md §6.5).
    if ! grep -qxF '    home = "in",' "$workspaces_conf" 2>/dev/null ||
        ! grep -qxF '    in_apps = {},' "$workspaces_conf"; then
        echo "FAIL: the shell should write home, in, with no apps to $workspaces_conf; it has: $(cat "$workspaces_conf" 2>&1)" >&2
        exit 1
    fi
    if ! grep -qxF '$tide_idle_lock = 300' "$idle_conf" 2>/dev/null ||
        ! grep -qxF '$tide_idle_suspend_on_ac = 0' "$idle_suspend_conf" 2>/dev/null; then
        echo "FAIL: the shell should write hypridle's default timings to $idle_conf, and no suspend on AC to $idle_suspend_conf; they have: $(cat "$idle_conf" "$idle_suspend_conf" 2>&1)" >&2
        exit 1
    fi
    _restarts=$(grep -c '^systemctl --user try-restart hypridle.service$' "$tmp/helpers.log")
    mkdir -p "${idle_local%/*}" || exit 1
    printf '{\n  "suspend": 900\n}\n' >"$idle_local" || exit 1
    ipc call settings setIdle lock 600 >/dev/null || exit 1
    ipc call settings setIdle dim 120 >/dev/null || exit 1
    ipc call settings setSuspendOnAC true >/dev/null || exit 1
    # Both files are written, and either can be last: wait for both.
    _want='{
  "dim": 120,
  "lock": 600,
  "suspend": 900,
  "suspendOnAC": true
}'
    i=0
    until grep -qxF '$tide_idle_lock = 600' "$idle_conf" 2>/dev/null &&
        grep -qxF '$tide_idle_dim = 120' "$idle_conf" &&
        grep -qxF '$tide_idle_suspend = 900' "$idle_conf" &&
        grep -qxF '$tide_idle_suspend_on_ac = 1' "$idle_suspend_conf" &&
        test "$(grep -c '^systemctl --user try-restart hypridle.service$' "$tmp/helpers.log")" -gt "$_restarts" &&
        test "$(cat "$idle_local")" = "$_want"; do
        if waited "the shell didn't write a lock time of 600, a dim time of 120 and suspend on AC, keeping the hand-edited suspend time of 900, to $idle_conf, $idle_suspend_conf and $idle_local, and restart hypridle" "$i"; then
            cat "$idle_conf" "$idle_suspend_conf" "$idle_local" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    if ! grep -qxF '    mouse = {},' "$input_conf" 2>/dev/null; then
        echo "FAIL: the shell should write no mouse settings to $input_conf; it has: $(cat "$input_conf" 2>&1)" >&2
        exit 1
    fi
    _applies=$(grep -c '^hyprctl eval conf_input.reload()$' "$tmp/helpers.log")
    printf '{\n  "mouse": {\n    "speed": 0.5\n  }\n}\n' >"$input_local" || exit 1
    ipc call settings setInput mouse leftHanded false >/dev/null || exit 1
    ipc call settings setInput touchpad tapToClick false >/dev/null || exit 1
    # A name, which IPC passes as typed, not as a number.
    ipc call settings setInput keyboard layout us,de >/dev/null || exit 1
    # A receiver's own key repeat, as a keyboard, and its own speed, as a
    # mouse, each over its kind's.
    ipc call settings setDevice logitech-usb-receiver repeatRate 40 >/dev/null || exit 1
    ipc call settings setDevice logitech-usb-receiver speed 0.25 >/dev/null || exit 1
    # As idle's: wait for both files.
    _want='{
  "mouse": {
    "speed": 0.5,
    "leftHanded": false
  },
  "touchpad": {
    "tapToClick": false
  },
  "keyboard": {
    "layout": "us,de"
  },
  "devices": {
    "logitech-usb-receiver": {
      "speed": 0.25,
      "repeatRate": 40
    }
  }
}'
    i=0
    until grep -qxF '    mouse = { sensitivity = 0.5, left_handed = false },' "$input_conf" 2>/dev/null &&
        grep -qxF '    touchpad = { tap_to_click = false },' "$input_conf" &&
        grep -qxF '    keyboard = { kb_layout = "us,de" },' "$input_conf" &&
        grep -qxF '        ["logitech-usb-receiver"] = { sensitivity = 0.25, repeat_rate = 40 },' "$input_conf" &&
        test "$(grep -c '^hyprctl eval conf_input.reload()$' "$tmp/helpers.log")" -gt "$_applies" &&
        test "$(cat "$input_local")" = "$_want"; do
        if waited "the shell didn't write a right-handed mouse, a touchpad without tap to click, the us,de keyboard layouts and a receiver's own speed and key repeat, keeping the hand-edited mouse speed of 0.5, to $input_conf and $input_local, and apply them" "$i"; then
            cat "$input_conf" "$input_local" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    printf '[\n  {\n    "zone": "UTC",\n    "label": ""\n  }\n]\n' >"$clocks_local" || exit 1
    ipc call settings addClock Asia/Kolkata >/dev/null || exit 1
    ipc call settings setClockLabel Asia/Kolkata IST >/dev/null || exit 1
    ipc call settings moveClock UTC 1 >/dev/null || exit 1
    # A link name, which the bar wouldn't take either, refused and said so.
    _refused=$(ipc call settings addClock US/Pacific) || exit 1
    case $_refused in
        *"unknown time zone US/Pacific"*) ;;
        *)
            echo "FAIL: the shell should refuse the clock US/Pacific, saying it's an unknown time zone; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    _want='[
  {
    "zone": "Asia/Kolkata",
    "label": "IST"
  },
  {
    "zone": "UTC",
    "label": ""
  }
]'
    i=0
    until test "$(cat "$clocks_local")" = "$_want" &&
        grep -qxF 'tide-tz -- Asia/Kolkata UTC' "$tmp/helpers.log"; do
        if waited "the shell didn't write the clocks for Asia/Kolkata, labeled IST, then the hand-edited UTC to $clocks_local, and look them up" "$i"; then
            cat "$clocks_local" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    ipc call settings setClockSwitch hour24 false >/dev/null || exit 1
    _want='{
  "clocks": [
    {
      "zone": "Asia/Kolkata",
      "label": "IST"
    },
    {
      "zone": "UTC",
      "label": ""
    }
  ],
  "hour24": false
}'
    i=0
    until test "$(cat "$clocks_local")" = "$_want"; do
        if waited "the shell didn't turn 24-hour time off in $clocks_local, keeping its clocks" "$i"; then
            cat "$clocks_local" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # The system's time zone: a link name refused, as for a clock, then a
    # zone set with timedatectl, after which the clocks are looked up again
    # for the local zone tide-tz reads.
    _refused=$(ipc call settings setSystemZone US/Pacific) || exit 1
    case $_refused in
        "unknown time zone US/Pacific; "*"; not changing the time zone") ;;
        *)
            echo "FAIL: the shell should refuse the time zone US/Pacific, saying it's an unknown time zone; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    _lookups=$(grep -c '^tide-tz ' "$tmp/helpers.log")
    ipc call settings setSystemZone Asia/Tokyo >/dev/null || exit 1
    i=0
    until grep -qxF 'timedatectl set-timezone Asia/Tokyo' "$tmp/helpers.log" &&
        test "$(grep -c '^tide-tz ' "$tmp/helpers.log")" -gt "$_lookups"; do
        if waited "the shell didn't set the time zone to Asia/Tokyo with timedatectl and look the clocks up again" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    if ! grep -qxF 'return {' "$layouts_conf" 2>/dev/null || grep -q '=' "$layouts_conf"; then
        echo "FAIL: the shell should write no layout settings to $layouts_conf; it has: $(cat "$layouts_conf" 2>&1)" >&2
        exit 1
    fi
    _reloads=$(grep -c '^hyprctl eval tide_layout.reload()$' "$tmp/helpers.log")
    printf '{\n  "modes": {\n    "tile": {\n      "nmaster": 2\n    }\n  }\n}\n' >"$layouts_local" || exit 1
    ipc call settings setLayout modes.tile.mfact 0.6 >/dev/null || exit 1
    ipc call settings setLayout defaultMode.ultrawide twocol >/dev/null || exit 1
    ipc call settings setLayout newWindow top >/dev/null || exit 1
    _want='{
  "modes": {
    "tile": {
      "nmaster": 2,
      "mfact": 0.6
    }
  },
  "defaultMode": {
    "ultrawide": "twocol"
  },
  "newWindow": "top"
}'
    i=0
    until grep -qxF '    modes = { tile = { mfact = 0.6, nmaster = 2 } },' "$layouts_conf" 2>/dev/null &&
        grep -qxF '    default_mode = { ultrawide = "twocol" },' "$layouts_conf" &&
        grep -qxF '    new_window = "top",' "$layouts_conf" &&
        test "$(grep -c '^hyprctl eval tide_layout.reload()$' "$tmp/helpers.log")" -gt "$_reloads" &&
        test "$(cat "$layouts_local")" = "$_want"; do
        if waited "the shell didn't write tile's mfact of 0.6, twocol for ultrawides and new windows at the top of the stack, keeping the hand-edited two masters, to $layouts_conf and $layouts_local, and apply them" "$i"; then
            cat "$layouts_conf" "$layouts_local" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # Nothing set, so only the shadow's color for the theme in effect.
    if ! grep -qxF 'return {' "$appearance_conf" 2>/dev/null ||
        test "$(grep -c '=' "$appearance_conf")" -ne 1 ||
        ! grep -qE '^    shadow_color = "rgba\((00000044|ededf155)\)",$' "$appearance_conf"; then
        echo "FAIL: the shell should write only the shadow's color to $appearance_conf; it has: $(cat "$appearance_conf" 2>&1)" >&2
        exit 1
    fi
    _dims=$(grep -c '^hyprctl eval conf_appearance.reload()$' "$tmp/helpers.log")
    printf '{\n  "dark": "20:00"\n}\n' >"$appearance_local" || exit 1
    ipc call settings setAppearance light 06:30 >/dev/null || exit 1
    ipc call settings setAppearance latitude 51.5 >/dev/null || exit 1
    ipc call settings setAppearance dimStrength 0.12 >/dev/null || exit 1
    _refused=$(ipc call settings setAppearance light 20:00) || exit 1
    case $_refused in
        *'light and dark must be different times'*) ;;
        *)
            echo "FAIL: the shell should refuse light from 20:00 with dark from 20:00, saying so; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    _want='{
  "light": "06:30",
  "dark": "20:00",
  "latitude": 51.5,
  "dimStrength": 0.12
}'
    i=0
    until test "$(cat "$appearance_local")" = "$_want" &&
        grep -qxF '    dim_strength = 0.12,' "$appearance_conf" &&
        test "$(grep -c '^hyprctl eval conf_appearance.reload()$' "$tmp/helpers.log")" -gt "$_dims"; do
        if waited "the shell didn't write light from 06:30, a latitude of 51.5 and a dim strength of 0.12, keeping the hand-edited dark from 20:00, to $appearance_local and $appearance_conf, and apply the dim" "$i"; then
            cat "$appearance_local" "$appearance_conf" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    if ! grep -qxF 'return {' "$outputs_conf" 2>/dev/null || grep -q '=' "$outputs_conf"; then
        echo "FAIL: the shell should write no monitor settings to $outputs_conf; it has: $(cat "$outputs_conf" 2>&1)" >&2
        exit 1
    fi
    _outputs=$(grep -c '^hyprctl eval conf_outputs.reload()$' "$tmp/helpers.log")
    printf '{\n  "monitors": {\n    "Spare": {\n      "scale": 2\n    }\n  }\n}\n' >"$outputs_local" || exit 1
    ipc call settings setDisplay Headless scale 1.5 >/dev/null || exit 1
    ipc call settings setDisplay Headless position auto-left >/dev/null || exit 1
    _want='{
  "monitors": {
    "Spare": {
      "scale": 2
    },
    "Headless": {
      "scale": 1.5,
      "position": "auto-left"
    }
  }
}'
    i=0
    until grep -qxF '    ["desc:Headless"] = { scale = 1.5, position = "auto-left" },' "$outputs_conf" 2>/dev/null &&
        grep -qxF '    ["desc:Spare"] = { scale = 2 },' "$outputs_conf" &&
        test "$(grep -c '^hyprctl eval conf_outputs.reload()$' "$tmp/helpers.log")" -gt "$_outputs" &&
        test "$(cat "$outputs_local")" = "$_want"; do
        if waited "the shell didn't write a scale of 1.5 to the left for the Headless monitor, keeping the hand-edited Spare one, to $outputs_conf and $outputs_local, and apply them" "$i"; then
            cat "$outputs_conf" "$outputs_local" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    _outputs=$(grep -c '^hyprctl eval conf_outputs.reload()$' "$tmp/helpers.log")
    _listed=$(grep -c '^hyprctl monitors all -j$' "$tmp/helpers.log")
    ipc call settings resetDisplay Spare >/dev/null || exit 1
    _want='{
  "monitors": {
    "Headless": {
      "scale": 1.5,
      "position": "auto-left"
    }
  }
}'
    i=0
    until test "$(cat "$outputs_local" 2>/dev/null)" = "$_want" &&
        ! grep -qF '"desc:Spare"' "$outputs_conf" &&
        test "$(grep -c '^hyprctl eval conf_outputs.reload()$' "$tmp/helpers.log")" -gt "$_outputs" &&
        test "$(grep -c '^hyprctl monitors all -j$' "$tmp/helpers.log")" -gt "$_listed"; do
        if waited "the shell didn't reset the Spare monitor in $outputs_local and $outputs_conf, apply it, and list the monitors again" "$i"; then
            cat "$outputs_conf" "$outputs_local" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # Start at login: an empty list, run once, recorded for the session;
    # then a command added over a hand edit, and one with shell syntax
    # refused, saying why.
    # Keyed by the stand-in systemctl's graphical session, so a later login
    # runs it again even with the runtime directory kept.
    if test "$(cat "$startup_record" 2>/dev/null)" != 0123456789abcdef0123456789abcdef; then
        echo "FAIL: the shell should record running Start at login's (empty) list for the graphical session in $startup_record; it has: $(cat "$startup_record" 2>&1)" >&2
        exit 1
    fi
    mkdir -p "${startup_local%/*}" || exit 1
    printf '{\n  "commands": ["google-chat"]\n}\n' >"$startup_local" || exit 1
    ipc call settings addStartup "google-calendar --new" >/dev/null || exit 1
    _refused=$(ipc call settings addStartup 'sh -c "x"') || exit 1
    case "$_refused" in
        *"put shell syntax in a script"*) ;;
        *)
            echo "FAIL: Start at login should refuse a command with quotes, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    _want='{
  "commands": [
    "google-chat",
    "google-calendar --new"
  ]
}'
    if test "$(cat "$startup_local")" != "$_want"; then
        echo "FAIL: Start at login should add google-calendar --new after the hand-edited google-chat in $startup_local; it has: $(cat "$startup_local" 2>&1)" >&2
        exit 1
    fi
    # Not run: the list ran as the shell started.
    if grep -q -- '--background' "$tmp/helpers.log"; then
        echo "FAIL: a change to Start at login shouldn't run anything until the next login" >&2
        exit 1
    fi
    # The Notifications page: Do not disturb's schedule turned on over a
    # hand edit, a day that isn't one refused, and an app muted and
    # another unmuted over a hand-edited list.
    mkdir -p "${notifications_local%/*}" || exit 1
    printf '{\n  "criticalsBreakThrough": false\n}\n' >"$notifications_local" || exit 1
    ipc call settings setNotifications dndScheduled true >/dev/null || exit 1
    _want='{
  "criticalsBreakThrough": false,
  "dndScheduled": true
}'
    if test "$(cat "$notifications_local")" != "$_want"; then
        echo "FAIL: the Notifications page should turn the schedule on, keeping the hand-edited criticalsBreakThrough, in $notifications_local; it has: $(cat "$notifications_local" 2>&1)" >&2
        exit 1
    fi
    _refused=$(ipc call settings setNotifications dndDays mon,funday) || exit 1
    case "$_refused" in
        *"\"funday\" isn't a day"*) ;;
        *)
            echo "FAIL: the Notifications page should refuse a day that isn't one, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    printf '{\n  "muted": [\n    "org.example.Noisy"\n  ]\n}\n' >"$workspaces_local" || exit 1
    ipc call settings addMuted site:chat.example.com >/dev/null || exit 1
    ipc call settings removeMuted org.example.Noisy >/dev/null || exit 1
    _want='{
  "muted": [
    "site:chat.example.com"
  ]
}'
    if test "$(cat "$workspaces_local")" != "$_want"; then
        echo "FAIL: the Notifications page should mute site:chat.example.com and unmute the hand-edited org.example.Noisy in $workspaces_local; it has: $(cat "$workspaces_local" 2>&1)" >&2
        exit 1
    fi
    # The Clipboard page: the defaults written for tide clipboard store at
    # startup, then a cap set over a hand edit turning history off, and a
    # cap of none refused.
    if test "$(cat "$clipboard_conf" 2>/dev/null)" != "$(printf '%s\n' "# Written by tide's settings panel (SPEC.md §16); edit clipboard.local.json instead." history=on max_items=100 max_age_days=7)"; then
        echo "FAIL: the shell should write the clipboard history's defaults to $clipboard_conf; it has: $(cat "$clipboard_conf" 2>&1)" >&2
        exit 1
    fi
    printf '{\n  "history": false\n}\n' >"$clipboard_local" || exit 1
    # The change writes both files before the call answers
    # (ClipboardSettingsData.set loads and writes synchronously).
    ipc call settings setClipboard maxItems 500 >/dev/null || exit 1
    if ! grep -qx 'history=off' "$clipboard_conf" || ! grep -qx 'max_items=500' "$clipboard_conf"; then
        echo "FAIL: the shell should write history off and a cap of 500 to $clipboard_conf as setClipboard answers; it has: $(cat "$clipboard_conf" 2>&1)" >&2
        exit 1
    fi
    _refused=$(ipc call settings setClipboard maxItems 0) || exit 1
    case "$_refused" in
        *"maxItems must be a whole number from 1 to 10000"*) ;;
        *)
            echo "FAIL: the Clipboard page should refuse a cap of 0, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    # The Power page: Lock over a hand edit, written for conf's hyprland.lua
    # as setPower answers, and logind's lid switch held; a lid action that
    # isn't one refused.
    printf '{}\n' >"$power_local" || exit 1
    _from=$(runs) || exit 1
    ipc call settings setPower lidClose lock >/dev/null || exit 1
    if ! grep -qxF '    lid_close = "lock",' "$power_conf"; then
        echo "FAIL: the Power page should write Lock to $power_conf as setPower answers; it has: $(cat "$power_conf" 2>&1)" >&2
        exit 1
    fi
    started "$_from" "systemctl --user start tide-lid-inhibit.service"
    _refused=$(ipc call settings setPower lidClose hibernate) || exit 1
    case "$_refused" in
        *"lidClose must be suspend, lock, nothing"*) ;;
        *)
            echo "FAIL: the Power page should refuse a lid action that isn't one, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    # Back to Suspend for the shells after this one, which expect to let go
    # of the lid switch as they start.
    rm "$power_local" || exit 1
    # The Workspaces page: a standing workspace added over a hand edit,
    # in workspaces.local.json and the file conf reads as the call answers,
    # and a name pattern with no capture group refused.
    printf '{\n  "inApps": []\n}\n' >"$workspaces_local" || exit 1
    ipc call settings addWorkspaceItem standing docs >/dev/null || exit 1
    _want='{
  "inApps": [],
  "standing": [
    "in",
    "re",
    "oc",
    "me",
    "docs"
  ]
}'
    if test "$(cat "$workspaces_local")" != "$_want" || ! grep -qxF '        "docs",' "$workspaces_conf"; then
        echo "FAIL: the Workspaces page should add docs to the standing workspaces, keeping the hand-edited inApps, in $workspaces_local and $workspaces_conf as it answers; they have: $(cat "$workspaces_local" "$workspaces_conf" 2>&1)" >&2
        exit 1
    fi
    _refused=$(ipc call settings addWorkspaceItem namePatterns '[A-Z]+') || exit 1
    case "$_refused" in
        *"has no capture group"*) ;;
        *)
            echo "FAIL: the Workspaces page should refuse a pattern with no capture group, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    # Each workspace's own settings (SPEC.md §6.5): re's switch turned on,
    # youtube-music starting on re, and gmail pinned on in, in
    # workspaces.local.json, home not asking as it didn't with no
    # workspaceSettings, and all in the file conf reads.
    ipc call settings setWorkspaceAskForName re true >/dev/null || exit 1
    ipc call settings addPinnedApp in gmail >/dev/null || exit 1
    ipc call settings addStartApp re youtube-music >/dev/null || exit 1
    if ! python3 -c 'import json, sys
s = json.load(open(sys.argv[1]))["workspaceSettings"]
assert s == {"in": {"askForName": False, "pinnedApps": ["gmail"]}, "re": {"askForName": True, "startApps": ["youtube-music"], "pinnedApps": []}}, s' "$workspaces_local"; then
        echo "FAIL: the Workspaces page should turn on re's askForName, start youtube-music on re and pin gmail on in, in $workspaces_local as it answers; it has: $(cat "$workspaces_local" 2>&1)" >&2
        exit 1
    fi
    # conf's file is written once any apply before it has ended.
    i=0
    until sed -n '/^    ask_for_name = {$/,/^    },$/p' "$workspaces_conf" 2>/dev/null | grep -qxF '        "re",' &&
        sed -n '/^    workspace_apps = {$/,/^    },$/p' "$workspaces_conf" 2>/dev/null | grep -qxF '            workspace = "re",' &&
        grep -qxF '            workspace = "in",' "$workspaces_conf"; do
        if waited "the shell didn't write re's askForName, re's startApps and in's pinned gmail to $workspaces_conf: $(cat "$workspaces_conf" 2>&1)" "$i"; then
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    _refused=$(ipc call settings addPinnedApp in Gmail) || exit 1
    case "$_refused" in
        *"is already in the list"*) ;;
        *)
            echo "FAIL: the Workspaces page should refuse pinning gmail on in twice, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    _refused=$(ipc call settings addStartApp in youtube-music) || exit 1
    case "$_refused" in
        *'already on re'*) ;;
        *)
            echo "FAIL: the Workspaces page should refuse starting youtube-music on two workspaces, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    # The Floating page: a rule added over a hand edit, in
    # floating.local.json and the file conf reads as the call answers, and
    # a title pattern Hyprland would read differently refused.
    printf '{\n  "rules": [\n    {\n      "class": "org.example.Hand"\n    }\n  ]\n}\n' >"$floating_local" || exit 1
    ipc call settings addFloating org.gnome.Calculator '^Calculator$' >/dev/null || exit 1
    _want='{
  "rules": [
    {
      "class": "org.example.Hand"
    },
    {
      "class": "org.gnome.Calculator",
      "title": "^Calculator$"
    }
  ]
}'
    if test "$(cat "$floating_local")" != "$_want" ||
        ! grep -qxF '        { class = "(?i)org\\.gnome\\.Calculator", title = "[^\\n]*(?:^Calculator$)[^\\n]*" },' "$floating_conf"; then
        echo "FAIL: the Floating page should add org.gnome.Calculator titled ^Calculator$, keeping the hand-edited rule, in $floating_local and $floating_conf as it answers; they have: $(cat "$floating_local" "$floating_conf" 2>&1)" >&2
        exit 1
    fi
    _refused=$(ipc call settings addFloating firefox 'a(?=b)') || exit 1
    case "$_refused" in
        *"uses a lookahead or lookbehind"*) ;;
        *)
            echo "FAIL: the Floating page should refuse a title pattern with a lookahead, saying why; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    settle
}

# keyboard: holds a keyboard on the seat, if nothing does yet. The headless
# seat has none, and the one wtype makes comes and goes with it: a window
# would get its keyboard after the first keys had gone. One held from the
# start keeps every key.
keyboard() {
    test -n "$keyboard_pid" && return
    env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        "$wtype_path" -s 3600000 >"$tmp/keyboard.log" 2>&1 &
    keyboard_pid=$!
}

# typed STATUS WHERE: fails the test unless wtype, which exited STATUS
# under timeout, finished typing into WHERE.
typed() {
    case $1 in
        0) ;;
        124)
            echo "FAIL: wtype didn't finish typing into $2 in $wait s" >&2
            exit 1
            ;;
        *)
            echo "FAIL: wtype couldn't type into $2: $(cat "$tmp/wtype.log")" >&2
            exit 1
            ;;
    esac
}

# focused N: waits until the log shows the shell's Nth keyboard focus,
# failing the test unless it comes in time. WAYLAND_DEBUG logs the protocol,
# so the log shows each time a surface takes the keyboard
# (wl_keyboard.enter); keys typed before it would go nowhere.
focused() {
    i=0
    until test "$(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log")" -ge "$1"; do
        if ! kill -0 "$qs_pid" 2>/dev/null; then
            echo "FAIL: $_what exited before it took the keyboard:" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        if waited "$_what didn't take the keyboard" "$i"; then
            cat "$tmp/keyboard.log" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
}

# launch: starts the shell again, opens its launcher, types a query, and
# fails the test unless Enter runs the app the query names, through `tide
# launch`. The app is a desktop entry only this test installs, and the
# query leaves out its accent ("Café"), so the match also checks the
# accent folding runs in Qt's engine. A better match that says
# OnlyShowIn=GNOME must be left out. Then "mouse" and Enter must open the
# settings panel on its Mouse page. Then it opens the settings panel and
# expects Down twice, past Displays and Sound, and Enter to open the Network
# page's app, and `openPage keys` to show Keyboard, where the shortcuts
# are. Then the picker's Characters tab to copy é, and checks the
# share picker (share) and Super+Return's name prompt (prompt). A stand-in tide on
# the shell's PATH keeps each command rather than running it. Its log is
# $tmp/launch.qs.log.
launch() {
    _what="the launcher"
    log=$tmp/launch.qs.log
    : >"$log" || exit 1
    mkdir -p "$tmp/home/.local/share/applications" "$tmp/bin" || exit 1
    printf '[Desktop Entry]\nType=Application\nName=Café Probe\nExec=tide-test-probe --flag\n' \
        >"$tmp/home/.local/share/applications/tide-test-probe.desktop" || exit 1
    # A better match for the query, but for GNOME only, so the launcher
    # leaves it out (SPEC.md §8.2).
    printf '[Desktop Entry]\nType=Application\nName=Cafepro\nExec=tide-test-gnome\nOnlyShowIn=GNOME;\n' \
        >"$tmp/home/.local/share/applications/tide-test-gnome.desktop" || exit 1
    # A stand-in tide that records what the launcher runs. The shell also
    # asks it for app classes, for home's and pinned apps (SPEC.md §6.5),
    # whenever it looks a program up; that's no launch, so it answers none.
    printf '#!/bin/sh\ntest "$1" = app-classes && exit 0\nprintf "%%s\\n" "$*" >>"%s/launched"\n' "$tmp" >"$tmp/bin/tide" || exit 1
    chmod +x "$tmp/bin/tide" || exit 1
    keyboard
    env -i PATH="$tmp/bin:$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" \
        ${bus_address:+DBUS_SESSION_BUS_ADDRESS="$bus_address"} \
        LANG=C.UTF-8 QT_QPA_PLATFORM=wayland WAYLAND_DISPLAY=wayland-1 \
        QS_DISABLE_FILE_WATCHER=1 WAYLAND_DEBUG=client \
        "$qs_path" -c tide >"$log" 2>&1 &
    qs_pid=$!
    i=0
    until grep -q 'Configuration Loaded' "$log"; do
        if ! kill -0 "$qs_pid" 2>/dev/null || waited "Quickshell didn't start" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    # The entries' OnlyShowIn and NotShowIn are read by a command of their
    # own, which logs when it's done: followed through a FIFO, so the line
    # ends the wait as it's written.
    mkfifo "$tmp/show-in.fifo" || exit 1
    tail -n +1 -f "$log" >"$tmp/show-in.fifo" &
    _tail=$!
    timeout "$wait" grep -q -m 1 'read OnlyShowIn and NotShowIn' <"$tmp/show-in.fifo"
    _read=$?
    # tail may have gone already, on writing to the FIFO grep closed.
    kill "$_tail" 2>/dev/null
    wait "$_tail" 2>/dev/null
    rm -f "$tmp/show-in.fifo" || exit 1
    if test "$_read" -ne 0; then
        echo "FAIL: the shell didn't read the desktop entries' OnlyShowIn in $wait s" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
    # What loading queued, the desktop entries Quickshell scanned among it,
    # has been handed over once the shell has answered twice: it may answer
    # before the rest of the pass a request arrives in, but a second
    # request is only taken in a later pass.
    for _ in 1 2; do
        ipc show >/dev/null || exit 1
    done
    # The launcher's keyboard focus is the next one the log shows.
    _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
    ipc call launcher open >/dev/null || exit 1
    focused "$_focus"
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "cafepro
" >"$tmp/wtype.log" 2>&1
    typed $? "the launcher"
    i=0
    until test -s "$tmp/launched"; do
        if waited "the launcher didn't run Café Probe" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    _launched=$(cat "$tmp/launched")
    if test "$_launched" != "launch --app tide-test-probe -- tide-test-probe --flag"; then
        echo "FAIL: the launcher should run Café Probe as \`tide launch --app tide-test-probe -- tide-test-probe --flag\`; it ran \`tide $_launched\`" >&2
        exit 1
    fi
    # "mouse" and Enter in the launcher open the settings panel on its Mouse
    # page; it found nothing to run, once. The panel sets its page before it
    # maps, so once it has the keyboard, after the launcher's, and the shell
    # has handled what came before (barrier), it shows the page it opened on.
    _what="the launcher's Mouse settings"
    _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
    ipc call launcher open >/dev/null || exit 1
    focused "$_focus"
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "mouse
" >"$tmp/wtype.log" 2>&1
    typed $? "the launcher"
    _what="the settings panel the launcher's Mouse settings opens"
    focused "$((_focus + 1))"
    barrier
    _page=$(ipc call settings shownPage) || exit 1
    if test "$_page" != mouse; then
        echo "FAIL: the launcher's Mouse settings should open the settings panel on its Mouse page; it shows \"$_page\"" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
    ipc call settings close >/dev/null || exit 1
    _what="the settings panel"
    _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
    ipc call settings open >/dev/null || exit 1
    focused "$_focus"
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" -k Down -k Down -k Return >"$tmp/wtype.log" 2>&1
    typed $? "the settings panel"
    i=0
    until test "$(wc -l <"$tmp/launched")" -ge 2; do
        if waited "the settings panel didn't open the Network page's app" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    _launched=$(sed -n 2p "$tmp/launched")
    if test "$_launched" != "launch -- nm-connection-editor"; then
        echo "FAIL: the settings panel's Network page should run \`tide launch -- nm-connection-editor\`; it ran \`tide $_launched\`" >&2
        exit 1
    fi
    # Keys was a page of its own; its id opens Keyboard, at its shortcuts.
    _page=$(ipc call settings openPage keys) || exit 1
    if test -n "$_page"; then
        echo "FAIL: \`openPage keys\` should open the settings panel at Keyboard's shortcuts; it says \"$_page\"" >&2
        exit 1
    fi
    _page=$(ipc call settings shownPage) || exit 1
    if test "$_page" != keyboard; then
        echo "FAIL: \`openPage keys\` should show the settings panel's Keyboard page; it shows \"$_page\"" >&2
        exit 1
    fi
    ipc call settings close >/dev/null || exit 1
    # The picker (SPEC.md §8.4): its Characters tab reads the installed
    # character list, and "e acute" and Enter copy é with `tide clipboard
    # put é`, which the stand-in tide keeps.
    _what="the picker"
    _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
    ipc call picker open characters >/dev/null || exit 1
    focused "$_focus"
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "e acute
" >"$tmp/wtype.log" 2>&1
    typed $? "the picker"
    i=0
    until grep -q '^clipboard put ' "$tmp/launched" 2>/dev/null; do
        if waited "the picker didn't copy é" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    _copied=$(grep '^clipboard put ' "$tmp/launched")
    if test "$_copied" != "clipboard put é"; then
        echo "FAIL: the picker should copy é with \`tide clipboard put é\`; it ran \`tide $_copied\`" >&2
        exit 1
    fi
    share
    prompt
    kill "$qs_pid"
    wait "$qs_pid"
    qs_pid=
    reports "the launcher ran an app, the settings panel opened one, the picker copied é, the share picker answered and the name prompt went to a workspace"
    echo "ok: the launcher finds an app by a query without its accent, and runs it, not a better match for GNOME"
    echo "ok: the launcher's Mouse settings opens the settings panel on its Mouse page"
    echo "ok: the settings panel changes page with the arrows and opens the page's app"
    echo "ok: the settings panel's openPage keys opens its Keyboard page"
    echo "ok: the picker finds a character by name and copies it"
}

# kde: starts the launcher on KDE Plasma (SPEC.md §8.5), kde.qml, alone, as
# Plasma's session does (XDG_CURRENT_DESKTOP=KDE), and fails the test
# unless Meta+Space's `launcher toggle` opens it, "cafepro" and Enter run
# Café Probe through kstart by its desktop ID, and "zebra" and Enter open a
# System Settings page that's hidden from menus. Then, on its Windows tab,
# "probe" and Enter must activate KWin's window of that title, on its
# Workspaces tab, "re" and Enter go to that desktop, and on its Attention
# tab, Enter activates the one window tide on KDE says wants attention.
# Super+Return's `prompt go` must then open the name prompt, where "re"
# and Enter go to that desktop, and "oc", which no desktop has, makes one
# after the last and goes to it; and Super+Shift+Return's `prompt move`,
# where "re" and Enter load, run and unload the KWin script that moves the
# window there. A stand-in kstart on
# its PATH keeps each command, and a stand-in busctl answers as KWin's
# D-Bus does (shell/lib/kwin_test.mjs has KWin's own answers) and keeps
# each call. As it starts, it must give tide's decoration there the Borders
# settings of appearance.json and appearance.local.json (SPEC.md §8.5):
# stand-ins for kreadconfig6, which says KWin's decoration is tide's and its
# corners already rounded, and kwriteconfig6, which keeps each write, must
# see the three that differ written, and busctl KWin asked to read its
# settings again, once. It must not ask Hyprland, which Plasma doesn't
# run, or report from its files. Its icons are Plasma's theme, which isn't
# here, so a placeholder icon passes. Its log is $tmp/kde.qs.log.
kde() {
    _what="the launcher on Plasma"
    log=$tmp/kde.qs.log
    : >"$log" || exit 1
    printf '[Desktop Entry]\nType=Application\nName=Zebra\nIcon=preferences-system\nExec=systemsettings kcm_tidezebra\nNoDisplay=true\nX-KDE-AliasFor=systemsettings\n' \
        >"$tmp/home/.local/share/applications/kcm_tidezebra.desktop" || exit 1
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/kstarted"\n' "$tmp" >"$tmp/bin/kstart" || exit 1
    chmod +x "$tmp/bin/kstart" || exit 1
    cat >"$tmp/bin/busctl" <<EOF || exit 1
#!/bin/sh
printf '%s\n' "\$*" >>"$tmp/busctl"
case "\$*" in
*get-property*desktops*)
    if test -f "$tmp/made-oc"; then
        echo '{"type":"a(uss)","data":[[0,"d1","in"],[1,"d2","re"],[2,"d3","oc"]]}'
    else
        echo '{"type":"a(uss)","data":[[0,"d1","in"],[1,"d2","re"]]}'
    fi
    echo '{"type":"s","data":"d1"}' ;;
*createDesktop\ us\ 2\ oc)
    : >"$tmp/made-oc" ;;
*" loadScript ss "*)
    echo 'i 3' ;;
*Match*)
    echo '{"type":"a(sssida{sv})","data":[[["0_{w1}","Probe page","wayland",100,0.8,{}],["0_{w2}","shell","wayland",100,0.8,{}],["8_d2","re","user-desktop",30,0.5,{}]]]}' ;;
*getWindowInfo*w1*)
    echo '{"type":"a{sv}","data":[{"uuid":{"type":"s","data":"{w1}"},"desktopFile":{"type":"s","data":"tide-test-probe"},"desktops":{"type":"as","data":["d2"]}}]}' ;;
*getWindowInfo*w2*)
    echo '{"type":"a{sv}","data":[{"uuid":{"type":"s","data":"{w2}"},"desktopFile":{"type":"s","data":"foot"},"desktops":{"type":"as","data":["d1"]}}]}' ;;
*evaluateScript*attention*)
    echo '{"type":"s","data":["[\\"{w2}\\"]"]}' ;;
esac
EOF
    chmod +x "$tmp/bin/busctl" || exit 1
    : >"$tmp/busctl" || exit 1
    rm -f "$tmp/kwritten" || exit 1
    mkdir -p "$tmp/home/.config/tide" || exit 1
    printf '{"shadows": "all", "borderWidth": 2, "roundedCorners": true}\n' >"$tmp/home/.config/tide/appearance.json" || exit 1
    printf '{"shadowSize": 8, "dark": "20:00"}\n' >"$appearance_local" || exit 1
    cat >"$tmp/bin/kreadconfig6" <<'EOF' || exit 1
#!/bin/sh
case "$*" in
"--file kwinrc --group org.kde.kdecoration2 --key library") echo org.tide.decoration ;;
"--file kwinrc --group tide-decoration --key RoundedCorners") echo true ;;
*) echo ;;
esac
EOF
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/kwritten"\n' "$tmp" >"$tmp/bin/kwriteconfig6" || exit 1
    chmod +x "$tmp/bin/kreadconfig6" "$tmp/bin/kwriteconfig6" || exit 1
    _reconfigure='call org.kde.KWin /KWin org.kde.KWin reconfigure'
    _written='--file kwinrc --group tide-decoration --key Shadows all
--file kwinrc --group tide-decoration --key ShadowSize 8
--file kwinrc --group tide-decoration --key BorderWidth 2'
    keyboard
    env -i PATH="$tmp/bin:$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" \
        ${bus_address:+DBUS_SESSION_BUS_ADDRESS="$bus_address"} \
        LANG=C.UTF-8 QT_QPA_PLATFORM=wayland WAYLAND_DISPLAY=wayland-1 \
        XDG_CURRENT_DESKTOP=KDE QS_DISABLE_FILE_WATCHER=1 WAYLAND_DEBUG=client \
        "$qs_path" -p "$tmp/home/.config/quickshell/tide/kde.qml" >"$log" 2>&1 &
    qs_pid=$!
    i=0
    until grep -q 'Configuration Loaded' "$log"; do
        if ! kill -0 "$qs_pid" 2>/dev/null || waited "the launcher on Plasma didn't start" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    i=0
    until grep -q 'read OnlyShowIn and NotShowIn' "$log"; do
        if waited "the launcher on Plasma didn't read the desktop entries' OnlyShowIn" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    i=0
    until grep -qF -- "$_reconfigure" "$tmp/busctl"; do
        if waited "the launcher on Plasma didn't give tide's decoration the Borders settings and have KWin read them" "$i"; then
            sed 's/^/  kwriteconfig6 /' "$tmp/kwritten" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    for _ in 1 2; do
        ipc show >/dev/null || exit 1
    done
    _kstarts=0
    for _query in cafepro zebra; do
        _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
        ipc call launcher toggle >/dev/null || exit 1
        focused "$_focus"
        timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
            LANG=C.UTF-8 "$wtype_path" "$_query
" >"$tmp/wtype.log" 2>&1
        typed $? "the launcher on Plasma"
        _kstarts=$((_kstarts + 1))
        i=0
        until test -f "$tmp/kstarted" && test "$(wc -l <"$tmp/kstarted")" -ge "$_kstarts"; do
            if waited "the launcher on Plasma didn't run what \"$_query\" found" "$i"; then
                grep -v '^\[' "$log" >&2
                exit 1
            fi
            sleep 0.1
            i=$((i + 1))
        done
    done
    _started=$(cat "$tmp/kstarted")
    _expected='--application tide-test-probe
--application kcm_tidezebra'
    if test "$_started" != "$_expected"; then
        echo "FAIL: the launcher on Plasma should run \`kstart --application tide-test-probe\`, then \`kstart --application kcm_tidezebra\`; it ran:" >&2
        sed 's/^/  kstart /' "$tmp/kstarted" >&2
        exit 1
    fi
    # By now a second apply would have run too.
    if test "$(cat "$tmp/kwritten" 2>&1)" != "$_written" || test "$(grep -cF -- "$_reconfigure" "$tmp/busctl")" -ne 1; then
        echo "FAIL: the launcher on Plasma should write tide's decoration its shadows, shadow size and border width, which differ, and ask KWin to read its settings again, once; it ran:" >&2
        sed 's/^/  kwriteconfig6 /' "$tmp/kwritten" >&2
        grep -F -- "$_reconfigure" "$tmp/busctl" | sed 's/^/  busctl /' >&2
        exit 1
    fi
    # KWin's windows and desktops: each tab reads them as it opens, so the
    # query waits for that read to be in
    for _tab in "windows:probe:Run ss 0_{w1} " "workspaces:re:set-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager current s d2" \
        "attention::Run ss 0_{w2} "; do
        _name=${_tab%%:*}
        _rest=${_tab#*:}
        _query=${_rest%%:*}
        _call=${_rest#*:}
        _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
        _reads=$(grep -c "read 2 of KWin's windows, 1 wanting attention, and 2 desktops" "$log")
        # Each tab's own calls, so one can't pass on another's
        : >"$tmp/busctl" || exit 1
        ipc call switcher toggle "$_name" >/dev/null || exit 1
        focused "$_focus"
        i=0
        until test "$(grep -c "read 2 of KWin's windows, 1 wanting attention, and 2 desktops" "$log")" -gt "$_reads"; do
            if waited "the launcher on Plasma didn't read KWin's windows on its $_name tab" "$i"; then
                cat "$tmp/busctl" >&2
                grep -v '^\[' "$log" >&2
                exit 1
            fi
            sleep 0.1
            i=$((i + 1))
        done
        timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
            LANG=C.UTF-8 "$wtype_path" "$_query
" >"$tmp/wtype.log" 2>&1
        typed $? "the launcher on Plasma"
        i=0
        until grep -qF -- "$_call" "$tmp/busctl" 2>/dev/null; do
            if waited "the launcher on Plasma's $_name tab didn't ask KWin for $_call" "$i"; then
                cat "$tmp/busctl" >&2
                grep -v '^\[' "$log" >&2
                exit 1
            fi
            sleep 0.1
            i=$((i + 1))
        done
    done
    # Super+Return's name prompt: a desktop there, then one made for it
    rm -f "$tmp/made-oc" || exit 1
    for _go in "re:current s d2" "oc:current s d3"; do
        _query=${_go%%:*}
        _call="set-property org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager ${_go#*:}"
        _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
        : >"$tmp/busctl" || exit 1
        ipc call prompt go >/dev/null || exit 1
        focused "$_focus"
        # The prompt reads the desktops as it opens; wait for that
        i=0
        until grep -q 'get-property.*desktops' "$tmp/busctl"; do
            if waited "the name prompt on Plasma didn't read KWin's desktops" "$i"; then
                cat "$tmp/busctl" >&2
                grep -v '^\[' "$log" >&2
                exit 1
            fi
            sleep 0.1
            i=$((i + 1))
        done
        timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
            LANG=C.UTF-8 "$wtype_path" "$_query
" >"$tmp/wtype.log" 2>&1
        typed $? "the name prompt on Plasma"
        i=0
        until grep -qF -- "$_call" "$tmp/busctl" 2>/dev/null; do
            if waited "the name prompt on Plasma didn't go to \"$_query\" ($_call)" "$i"; then
                cat "$tmp/busctl" >&2
                grep -v '^\[' "$log" >&2
                exit 1
            fi
            sleep 0.1
            i=$((i + 1))
        done
    done
    _made=$(cat "$tmp/busctl")
    # Super+Shift+Return's: the window you're in, moved by a KWin script
    _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
    : >"$tmp/busctl" || exit 1
    ipc call prompt move >/dev/null || exit 1
    focused "$_focus"
    i=0
    until grep -q 'get-property.*desktops' "$tmp/busctl"; do
        if waited "the move prompt on Plasma didn't read KWin's desktops" "$i"; then
            cat "$tmp/busctl" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "re
" >"$tmp/wtype.log" 2>&1
    typed $? "the move prompt on Plasma"
    i=0
    until grep -qF -- 'call org.kde.KWin /Scripting/Script3 org.kde.kwin.Script run' "$tmp/busctl" 2>/dev/null &&
        test "$(grep -c 'unloadScript s tide-move' "$tmp/busctl")" -ge 2; do
        if waited "the move prompt on Plasma didn't load, run and unload the KWin script that moves the window" "$i"; then
            cat "$tmp/busctl" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    if ! grep -q 'call org.kde.KWin /Scripting org.kde.kwin.Scripting loadScript ss .*/tide-move\..*\.js tide-move' "$tmp/busctl"; then
        echo "FAIL: the move prompt on Plasma should load its script as tide-move; busctl was asked:" >&2
        cat "$tmp/busctl" >&2
        exit 1
    fi
    if ! printf '%s\n' "$_made" | grep -qF -- '-- call org.kde.KWin /VirtualDesktopManager org.kde.KWin.VirtualDesktopManager createDesktop us 2 oc'; then
        echo "FAIL: the name prompt on Plasma should make the desktop oc after the last; busctl was asked:" >&2
        printf '%s\n' "$_made" >&2
        exit 1
    fi
    kill "$qs_pid"
    wait "$qs_pid"
    qs_pid=
    if grep -v '^\[' "$log" | grep -i hyprland >"$tmp/reports"; then
        echo "FAIL: the launcher on Plasma asked Hyprland, which Plasma doesn't run:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    if grep -E '@[A-Za-z]+\.qml|@lib/[a-z_]+\.mjs' "$log" >"$tmp/reports"; then
        echo "FAIL: the launcher on Plasma ran apps, but its files reported:" >&2
        cat "$tmp/reports" >&2
        exit 1
    fi
    rm "$tmp/home/.config/tide/appearance.json" "$appearance_local" || exit 1
    echo "ok: the launcher on Plasma runs an app, and a System Settings page hidden from menus, through kstart, and goes to KWin's windows and desktops"
    echo "ok: on Plasma, Super+Return's name prompt goes to a desktop by name, making one that's new"
    echo "ok: on Plasma, Super+Shift+Return's name prompt moves the window by a KWin script"
    echo "ok: on Plasma, tide's decoration gets the Borders settings that differ, and KWin is asked to read them once"
}

# share: on the shell launch() started, asks the share picker for a share
# as tide-share-picker does, with one of the stand-in's windows in xdph's
# list, and fails the test unless Right and Enter answer that window, with
# reuse, on the reply pipe. A reply path outside the runtime directory is
# refused first.
share() {
    _what="the share picker"
    _refused=$(ipc call sharepicker pick "$tmp/elsewhere" false '' '*') || exit 1
    case $_refused in
        refused:*) ;;
        *)
            echo "FAIL: the share picker should refuse a reply pipe outside the runtime directory; it answered: $_refused" >&2
            exit 1
            ;;
    esac
    _reply=$tmp/run/tide-share-picker.Probe01
    mkfifo "$_reply" || exit 1
    timeout "$wait" cat "$_reply" >"$tmp/share-answer" &
    _reader=$!
    _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
    # kitty's ~/src on workspace 1 is 0x55aa02, 5614082 in decimal as xdph
    # writes it.
    _shown=$(ipc call sharepicker pick "$_reply" true '7[HC>]kitty[HT>]~/src[HE>]5614082[HA>]' '*') || exit 1
    if test "$_shown" != shown; then
        echo "FAIL: the share picker should show for tide-share-picker's pipe; it answered: $_shown" >&2
        exit 1
    fi
    focused "$_focus"
    # It opens on the screen, which isn't an ultrawide; Right is the window.
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" -k Right -k Return >"$tmp/wtype.log" 2>&1
    typed $? "the share picker"
    if ! wait "$_reader"; then
        echo "FAIL: the share picker didn't answer on its pipe in $wait s" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
    rm -f "$_reply"
    _answer=$(cat "$tmp/share-answer")
    if test "$_answer" != '[SELECTION]r/window:7'; then
        echo "FAIL: the share picker should answer the window with reuse, [SELECTION]r/window:7; it answered: $_answer" >&2
        exit 1
    fi
    echo "ok: the share picker answers tide-share-picker's pipe with the window chosen"
}

# prompt: on the shell launch() started, which has no Hyprland and so no
# window focused, asks for Super+Return's name prompt (SPEC.md §6.5), and
# fails the test unless it shows in its go mode and takes the keyboard,
# and "notes" and Enter go to that new workspace, then nothing is shown.
# With no Hyprland to take it, Quickshell logs the dispatch as one it
# couldn't make, which is how it's seen here.
prompt() {
    _what="the name prompt"
    _focus=$(($(grep -c '} wl_keyboard#[0-9]*\.enter(' "$log") + 1))
    ipc call prompt go >/dev/null || exit 1
    focused "$_focus"
    _shown=$(ipc call prompt shown) || exit 1
    if test "$_shown" != go; then
        echo "FAIL: Super+Return's name prompt should show to go to a workspace, with no window focused; it shows \"$_shown\"" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "notes
" >"$tmp/wtype.log" 2>&1
    typed $? "the name prompt"
    i=0
    until grep 'dispatch' "$log" | grep -qF 'name:notes'; do
        if waited "the name prompt didn't go to the workspace named notes" "$i"; then
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    _shown=$(ipc call prompt shown) || exit 1
    if test -n "$_shown"; then
        echo "FAIL: the name prompt should be gone once Enter went to notes; it shows \"$_shown\"" >&2
        exit 1
    fi
    echo "ok: Super+Return's name prompt opens with no window focused, and Enter goes to a new workspace"
}

# ipc ARG...: runs `qs ipc --pid` on the running shell, within the limit.
ipc() {
    if ! timeout "$wait" env -i PATH="$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" \
        LANG=C.UTF-8 "$qs_path" ipc --pid "$qs_pid" "$@" 2>"$tmp/ipc.log"; then
        echo "FAIL: $_what didn't answer \`qs ipc $*\` within $wait s:" >&2
        cat "$tmp/ipc.log" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
}

# unlock: starts the lock again, types a wrong password and the right one
# in one go, and fails the test unless PAM turns down the first and the
# lock unlocks and exits on the second. Keys typed while PAM checks are
# kept, and an Enter among them waits for that check (SPEC.md §10), so the
# typing needn't wait on PAM. Its log is $tmp/unlock.qs.log.
unlock() {
    log=$tmp/unlock.qs.log
    : >"$log" || exit 1
    keyboard
    env -i PATH="$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" \
        ${bus_address:+DBUS_SESSION_BUS_ADDRESS="$bus_address"} \
        LANG=C.UTF-8 QT_QPA_PLATFORM=wayland WAYLAND_DISPLAY=wayland-1 \
        QS_DISABLE_FILE_WATCHER=1 WAYLAND_DEBUG=client \
        "$qs_path" -p "$tmp/home/.config/quickshell/tide/lock.qml" >"$log" 2>&1 &
    qs_pid=$!
    _what="the lock"
    focused 1
    # wtype reads its text in the locale's encoding, so a password beyond
    # ASCII needs a UTF-8 one.
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "not-$TIDE_LOCK_PASSWORD
$TIDE_LOCK_PASSWORD
" >"$tmp/wtype.log" 2>&1
    typed $? "the lock"
    i=0
    while kill -0 "$qs_pid" 2>/dev/null; do
        if waited "the lock didn't unlock" "$i"; then
            echo "Is TIDE_LOCK_PASSWORD right, and tide-lock's PAM service installed (make install-session)?" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    wait "$qs_pid"
    _status=$?
    qs_pid=
    if test "$_status" -ne 0; then
        echo "FAIL: the lock exited $_status on unlocking:" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
    # Quickshell's PAM subprocess logs each conversation's end.
    _results=$(grep -o 'Failed to authenticate\|Authenticated successfully' "$log" | tr '\n' ' ')
    if test "$_results" != "Failed to authenticate Authenticated successfully "; then
        echo "FAIL: PAM should turn down the wrong password, then take the right one; it said: $_results" >&2
        exit 1
    fi
    reports "the lock unlocked"
    echo "ok: the lock turns down a wrong password and unlocks on the right one"
}

# login: starts the greeter on a stand-in greetd, as tide-greeter does
# (`qs -p .../greeter.qml`, talking to greetd through tide-greetd), with a getent that lists root and one person,
# and two session files, tide's own and one whose name sorts first. It types
# a wrong password and then, once greetd has turned it down and Quickshell
# has taken in the answer, the right one: an Enter while greetd checks isn't
# held at the greeter (shell/lib/greeter.mjs), so the two can't go in one
# go as at the lock. greetd then asks for a code as a visible prompt, and
# once Quickshell has that, the code goes in. It fails the test unless
# greetd sees exactly those two attempts and the code, then a request to
# start tide, with the environment pam_systemd reads, and the greeter
# remembers that login and exits. Its log is $tmp/login.qs.log.
login() {
    _what="the greeter"
    log=$tmp/login.qs.log
    : >"$log" || exit 1
    _bin=$tmp/greeter-bin
    _data=$tmp/greeter-data
    mkdir -p "$_bin" "$_data/wayland-sessions" || exit 1
    printf '#!/bin/sh\nprintf "%%s\\n" "root:x:0:0:root:/root:/bin/sh" "probe:x:1000:1000:Probe User,,,:/home/probe:/bin/sh"\n' \
        >"$_bin/getent" || exit 1
    # tide.desktop's TryExec.
    printf '#!/bin/sh\n' >"$_bin/uwsm" || exit 1
    chmod +x "$_bin/getent" "$_bin/uwsm" || exit 1
    cp session/tide.desktop "$_data/wayland-sessions/" || exit 1
    printf '[Desktop Entry]\nName=Alpha\nExec=alpha-session\n' >"$_data/wayland-sessions/alpha.desktop" || exit 1
    _password=tide-greeter-test
    _code=246810
    _socket=$tmp/run/greetd.sock
    : >"$tmp/greetd.log" || exit 1
    "$python_path" shell/greetd_stand_in.py "$_socket" "$tmp/greetd.log" probe "$_password" "$_code" >"$tmp/greetd.err" 2>&1 &
    greetd_pid=$!
    i=0
    until test -S "$_socket"; do
        if ! kill -0 "$greetd_pid" 2>/dev/null || waited "the stand-in greetd didn't start" "$i"; then
            cat "$tmp/greetd.err" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    keyboard
    env -i PATH="$_bin:$PATH" HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run" XDG_DATA_DIRS="$_data" \
        GREETD_SOCK="$_socket" TIDE_GREETER_GREETD="$tmp/tide-greetd" \
        ${bus_address:+DBUS_SESSION_BUS_ADDRESS="$bus_address"} \
        LANG=C.UTF-8 QT_QPA_PLATFORM=wayland WAYLAND_DISPLAY=wayland-1 \
        QS_DISABLE_FILE_WATCHER=1 WAYLAND_DEBUG=client \
        "$qs_path" -p "$tmp/home/.config/quickshell/tide/greeter.qml" >"$log" 2>&1 &
    qs_pid=$!
    focused 1
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "not-$_password
" >"$tmp/wtype.log" 2>&1
    typed $? "the greeter"
    # The greeter cancels greetd's session after a failure; once greetd has
    # answered that, a barrier makes sure Quickshell has taken the answer in.
    i=0
    until grep -qx cancel_session "$tmp/greetd.log"; do
        if ! kill -0 "$qs_pid" 2>/dev/null || waited "the greeter didn't try the wrong password" "$i"; then
            cat "$tmp/greetd.log" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    barrier
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "$_password
" >"$tmp/wtype.log" 2>&1
    typed $? "the greeter"
    # The right password brings greetd's visible prompt for the code; the
    # code goes in once Quickshell has taken that prompt in.
    i=0
    until grep -qx "answer right" "$tmp/greetd.log"; do
        if ! kill -0 "$qs_pid" 2>/dev/null || waited "the greeter didn't try the right password" "$i"; then
            cat "$tmp/greetd.log" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    barrier
    timeout "$wait" env -i PATH="$PATH" XDG_RUNTIME_DIR="$tmp/run" WAYLAND_DISPLAY=wayland-1 \
        LANG=C.UTF-8 "$wtype_path" "$_code
" >"$tmp/wtype.log" 2>&1
    typed $? "the greeter"
    i=0
    while kill -0 "$qs_pid" 2>/dev/null; do
        if waited "the greeter didn't log in" "$i"; then
            cat "$tmp/greetd.log" >&2
            grep -v '^\[' "$log" >&2
            exit 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    wait "$qs_pid"
    _status=$?
    qs_pid=
    kill "$greetd_pid"
    wait "$greetd_pid"
    greetd_pid=
    if test "$_status" -ne 0; then
        echo "FAIL: the greeter exited $_status on logging in:" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
    _want='create_session probe
answer wrong
cancel_session
create_session probe
answer right
answer code right
start_session {"cmd": ["tide-session hyprland"], "env": ["XDG_SESSION_TYPE=wayland", "XDG_SESSION_DESKTOP=tide", "XDG_CURRENT_DESKTOP=tide:Hyprland"]}'
    if test "$(cat "$tmp/greetd.log")" != "$_want"; then
        echo "FAIL: greetd should see a wrong password, then the right one and the code, then tide started; it saw:" >&2
        cat "$tmp/greetd.log" >&2
        exit 1
    fi
    _remembered=$tmp/home/.local/state/tide-greeter/last.json
    if test "$(cat "$_remembered" 2>/dev/null)" != '{"user":"probe","session":"tide"}'; then
        echo "FAIL: the greeter should remember probe and tide in $_remembered; it has: $(cat "$_remembered" 2>&1)" >&2
        exit 1
    fi
    # Once on screen, it says so in its runtime directory, where setup
    # --splash's path unit ends the boot splash (SPEC.md §5.3).
    if ! test -f "$tmp/run/tide-greeter-shown"; then
        echo "FAIL: the greeter should leave $tmp/run/tide-greeter-shown once it's on screen" >&2
        grep -v '^\[' "$log" >&2
        exit 1
    fi
    reports "the greeter logged in"
    echo "ok: the greeter turns down a wrong password, and logs in to tide on the right one and a visible code"
}

# The shell makes all these calls; without them, the run says nothing
# about the clocks, the system monitor, the title, the focus guard (its
# replay of the waiting windows, and the marks' order), light and
# dark, the VPNs, hypridle's timings, the mouse, touchpad and keyboard
# settings, the list of mice and touchpads, the key bindings, the layout
# settings, whether a popover is open, the monitors and their settings, the
# dim strength, home and its apps' rules, or the floating rules.
# The lock and the greeter only ask for the keyboards, for their layout
# names, and Caps Lock, and listen for a wake, for their clocks.
shell_runs='tide-tz
tide-sysmon probe
hyprctl activewindow -j
hyprctl eval tide_focus.announce_waiting()
hyprctl eval tide_focus.set_order(
gsettings monitor org.gnome.desktop.interface color-scheme
gsettings set org.gnome.desktop.interface color-scheme
gsettings set org.gnome.desktop.interface gtk-theme
gdbus monitor --system --dest org.freedesktop.login1
nmcli monitor
nmcli -t -f NAME,UUID,TYPE,ACTIVE,STATE,DEVICE connection show
systemctl --user try-restart hypridle.service
hyprctl eval conf_input.reload()
hyprctl devices -j
hyprctl binds -j
hyprctl configerrors
hyprctl eval tide_layout.reload()
hyprctl eval tide_layout.set_popups_open(false)
hyprctl monitors all -j
hyprctl eval conf_outputs.reload()
hyprctl eval conf_appearance.reload()
hyprctl eval conf_workspaces.reload()
hyprctl eval conf_floating.reload()
systemctl --user stop tide-lid-inhibit.service'
load_runs=$shell_runs
idle_conf=$tmp/home/.config/hypr/tide-idle.conf
idle_suspend_conf=$tmp/home/.config/hypr/tide-idle-suspend.conf
idle_local=$tmp/home/.config/tide/idle.local.json
input_conf=$tmp/home/.config/hypr/tide-input.lua
input_local=$tmp/home/.config/tide/input.local.json
clocks_local=$tmp/home/.config/tide/clocks.local.json
wallpaper_record=$tmp/run/tide-wallpaper
layouts_conf=$tmp/home/.config/hypr/tide-layouts.lua
layouts_local=$tmp/home/.config/tide/layouts.local.json
appearance_local=$tmp/home/.config/tide/appearance.local.json
appearance_conf=$tmp/home/.config/hypr/tide-appearance.lua
outputs_conf=$tmp/home/.config/hypr/tide-outputs.lua
outputs_local=$tmp/home/.config/tide/outputs.local.json
startup_local=$tmp/home/.config/tide/startup.local.json
startup_record=$tmp/run/tide-startup-ran
notifications_local=$tmp/home/.config/tide/notifications.local.json
workspaces_local=$tmp/home/.config/tide/workspaces.local.json
clipboard_local=$tmp/home/.config/tide/clipboard.local.json
clipboard_conf=$tmp/home/.config/hypr/tide-clipboard.conf
power_local=$tmp/home/.config/tide/power.local.json
power_conf=$tmp/home/.config/hypr/tide-power.lua
workspaces_conf=$tmp/home/.config/hypr/tide-workspaces.lua
floating_local=$tmp/home/.config/tide/floating.local.json
floating_conf=$tmp/home/.config/hypr/tide-floating.lua
after_load=shell_loaded
# The folder setup makes for the user's look, for the greeter (§11).
mkdir -p "$tmp/look/tide-test" || exit 1
look_json=$tmp/look/tide-test/look.json
load_env="TIDE_LOOK_DIR=$tmp/look USER=tide-test"
load shell "the shell" -c tide
load_env=
after_load=
# Gone again, so the next shell starts from the defaults, writes them, and
# restarts hypridle and reapplies the devices, too.
rm "$idle_conf" "$idle_suspend_conf" "$idle_local" "$input_conf" "$input_local" "$clocks_local" "$layouts_conf" "$layouts_local" "$appearance_local" "$appearance_conf" "$outputs_conf" "$outputs_local" "$workspaces_conf" "$floating_conf" || exit 1
echo "ok: the shell writes hypridle's timings, and a new one, and restarts it each time"
echo "ok: the shell writes the mouse, touchpad and keyboard settings, and new ones, and applies them each time"
echo "ok: the shell changes the clocks as the Clocks page asks, and looks them up"
echo "ok: the shell writes the layout settings, and new ones, and applies them"
echo "ok: the shell sets the Appearance page's settings, applies the dim, and refuses one that wouldn't work"
echo "ok: the shell writes the display settings, and new ones, and applies them"
echo "ok: make install-shell over the running shell reloads it once, after every file"
load_runs='hyprctl devices -j
tide keyboards
tide caps-lock
udevadm monitor --udev --subsystem-match=input --subsystem-match=power_supply
gdbus monitor --system --dest org.freedesktop.login1'
load greeter "the greeter" -p "$tmp/home/.config/quickshell/tide/greeter.qml"
load_runs=
if test -n "$notify_path"; then
    load_env="TIDE_NOTIFICATIONS=1 TIDE_POLKIT=1"
    load_runs=$shell_runs
    after_load=notify
    load notifications "the notification server and polkit agent" -c tide
    load_env=
    load_runs=
    after_load=
    # The history keeps both; a summary is plain text, so it's in the JSON
    # as it was sent.
    for _summary in '"Probe"' '"Probe critical"'; do
        if ! grep -q "\"summary\":$_summary" "$tmp/home/.local/state/tide/notifications.json" 2>"$tmp/history.err"; then
            echo "FAIL: the notification server didn't record $_summary in its history: $(cat "$tmp/history.err")" >&2
            exit 1
        fi
    done
    echo "ok: the notification server takes notifications and records them"
    echo "ok: presenter mode holds keep awake, and Do not disturb turned off ends it"
else
    echo "$prog: no notify-send, so the shell isn't sent notifications; CI sends them" >&2
fi
# The shell in tidewm's session (SPEC.md §5.3), after the shells that
# check what they write and apply, since it leaves its files and this
# session's records of what it applied, and before the lock, which keeps
# the screen. Without these calls, the run says nothing about the mice and
# touchpads, the key bindings, the monitors, the settings pages' reloads,
# which go only to the tidewm installed (tide-msg's --if-current, after
# the bar asks whether it is, --outdated), or home kept, there.
load_compositor=tidewm
load_runs='tide-msg --type get_inputs
tide-msg --type get_bindings
tide-msg --type get_outputs
tide-msg --outdated
tide-msg --if-current reload
tide-msg persist workspace'
tidewm_conf=$tmp/home/.config/tidewm
after_load=tidewm_loaded
load tidewm "the shell" -c tide
load_compositor=
load_runs=
after_load=
echo "ok: in tidewm's session, the shell writes tidewm's settings files, and names home again"
echo "ok: in tidewm's session, the shell follows tidewm's window events"
if test -n "$wtype_path"; then
    launch
    kde
else
    echo "$prog: no wtype, so nothing is typed into the launcher; CI types into it" >&2
fi
# The lock comes after the other faces: Quickshell ends here without
# unlocking, and sway then keeps the screen locked until another lock
# unlocks it (below), so anything drawn before then, or photographed,
# would be hidden behind it.
# The lock in tidewm's session first: its keyboard's layout, for its
# name, from tidewm's inputs. It too is left holding the screen, which
# the lock below takes over.
load_compositor=tidewm
load_runs='tide-msg --type get_inputs
gdbus monitor --system --dest org.freedesktop.login1'
load tidewm-lock "the lock" -p "$tmp/home/.config/quickshell/tide/lock.qml"
load_compositor=
load_runs='hyprctl devices -j
tide keyboards
tide caps-lock
udevadm monitor --udev --subsystem-match=input --subsystem-match=power_supply
gdbus monitor --system --dest org.freedesktop.login1'
# A clocks.local.json and a wallpaper record the lock refuses, which it
# should name.
printf '{\n  "hour24": "no"\n}\n' >"$clocks_local" || exit 1
printf 'wallpaper.png\n' >"$wallpaper_record" || exit 1
after_load=lock_files
load lock "the lock" -p "$tmp/home/.config/quickshell/tide/lock.qml"
after_load=
load_runs=
# Gone again, or the locks and the greeter after it would report it too.
rm "$clocks_local" || exit 1
echo "ok: the lock names a clocks.local.json it can't take, and keeps its clock's settings"
echo "ok: the lock names a wallpaper record it can't take"
if test -n "${TIDE_LOCK_PASSWORD:-}"; then
    # A wallpaper for the lock to draw, blurred and framed by its position,
    # as it unlocks: a picture it can't load, or an effect it can't make,
    # fails the run.
    "$python_path" -c 'import struct, sys, zlib
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
rows = b"".join(b"\x00" + b"\x40\x80\xc0" * 2 for _ in range(2))
with open(sys.argv[1], "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 2, 2, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))' "$tmp/home/wallpaper.png" || exit 1
    printf '%s\nfill-top\n' "$tmp/home/wallpaper.png" >"$wallpaper_record" || exit 1
    unlock
else
    echo "$prog: no TIDE_LOCK_PASSWORD, so the lock isn't unlocked; CI unlocks it" >&2
fi
if test -n "$wtype_path"; then
    login
else
    echo "$prog: no wtype, so nothing logs in at the greeter; CI logs in" >&2
fi
