#!/bin/sh
#
# Tests for bin/tide-greeter, installed in a scratch prefix as `make
# install-session` lays it out, with busctl (localed) and Hyprland
# stubbed.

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
lacks() { ! contains "$@"; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# A prefix with a space in it, as nothing stops one.
prefix="$tmp/the prefix"
mkdir -p "$prefix/bin" "$prefix/share/tide/greeter" "$prefix/share/tide/shell" "$tmp/stubs" || exit 1
cp bin/tide-greeter "$prefix/bin/" || exit 1
: >"$prefix/share/tide/greeter/hyprland.lua" || exit 1
: >"$prefix/share/tide/shell/greeter.qml" || exit 1
printf '#!/bin/sh\n' >"$prefix/bin/tide-greetd" || exit 1
chmod +x "$prefix/bin/tide-greetd" || exit 1

# busctl prints $BUSCTL_OUT and exits $BUSCTL_EXIT, and records its
# arguments; Hyprland records its arguments and the greeter's environment,
# and leaves $QS_EXIT as qs's exit status where it's told to, as the
# greeter's command does (greeter/hyprland.lua), or nothing for `none`.
cat >"$tmp/stubs/busctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >"$STUB_LOG.busctl"
printf '%s' "$BUSCTL_OUT"
exit "${BUSCTL_EXIT:-0}"
EOF
cat >"$tmp/stubs/Hyprland" <<'EOF'
#!/bin/sh
{
    printf 'args'
    printf ' [%s]' "$@"
    printf '\n'
    env | grep -E '^(TIDE_GREETER_|XCURSOR_|HYPRCURSOR_)' | sort
} >"$STUB_LOG"
if test -n "${TIDE_GREETER_QS_STATUS-}" && test "${QS_EXIT:-0}" != none; then
    printf '%s\n' "${QS_EXIT:-0}" >"$TIDE_GREETER_QS_STATUS"
fi
exit "${HYPRLAND_EXIT:-0}"
EOF
# qs exits $QS_EXIT, for the greeter's command on tidewm.
cat >"$tmp/stubs/qs" <<'EOF'
#!/bin/sh
exit "${QS_EXIT:-0}"
EOF
chmod +x "$tmp/stubs/busctl" "$tmp/stubs/Hyprland" "$tmp/stubs/qs" || exit 1
# tidewm, in a directory of its own so only some runs have it, taking
# options as tidewm's getopt does: -v says its version and exits 1, as dwl
# does; -h gives the usage, which lists -k, but for $TIDEWM_NO_K, a tidewm
# older than -k, which rejects it with the usage; $TIDEWM_V_FAILS makes it
# a tidewm that can't run at all. A run records its arguments, the desktop qs gets and its
# config, then runs its -s command, as tidewm does, and exits $TIDEWM_EXIT.
# tide-msg, beside tide-greeter, records what it's asked.
mkdir "$tmp/tw" || exit 1
cat >"$tmp/tw/tidewm" <<'EOF'
#!/bin/sh
if test -n "${TIDEWM_V_FAILS-}"; then
    echo "tidewm: error while loading shared libraries"
    exit 127
fi
usage() {
    if test -n "${TIDEWM_NO_K-}"; then
        echo "Usage: tidewm [-v] [-d] [-c config file] [-s startup command]" >&2
    else
        echo "Usage: tidewm [-v] [-d] [-c config file] [-k] [-s startup command]" >&2
    fi
    exit 1
}
config= command=
while getopts c:ks:hdv opt; do
    case $opt in
        c) config=$OPTARG ;;
        s) command=$OPTARG ;;
        d) ;;
        h) usage ;;
        k)
            if test -n "${TIDEWM_NO_K-}"; then
                echo "tidewm: invalid option -- 'k'" >&2
                usage
            fi
            ;;
        # As dwl's -v does: the version on stderr, and exit 1.
        v) echo "dwl v0.3.120" >&2; exit 1 ;;
        *) usage ;;
    esac
done
{
    printf 'tidewm'
    printf ' [%s]' "$@"
    printf '\n'
    echo "XDG_CURRENT_DESKTOP=${XDG_CURRENT_DESKTOP-}"
    echo "TIDE_GREETER_MSG=${TIDE_GREETER_MSG-}"
    cat "$config"
} >"$STUB_LOG"
# As tidewm does, a SIGTERM is a request to quit, cleanly.
trap 'echo "tidewm: quit on SIGTERM" >>"$STUB_LOG.msg"; exit 0' TERM
sh -c "$command"
exit "${TIDEWM_EXIT:-0}"
EOF
cat >"$prefix/bin/tide-msg" <<'EOF'
#!/bin/sh
printf 'tide-msg %s\n' "$*" >>"$STUB_LOG.msg"
test -z "${TIDE_MSG_FAILS-}" || exit 1
EOF
# tidesway, in a directory of its own: -v exits 0 with sway's version;
# -h prints usage (with [-k] unless $TIDESWAY_NO_K) and exits 1.
mkdir "$tmp/ts" || exit 1
cat >"$tmp/ts/tidesway" <<'EOF'
#!/bin/sh
if test -n "${TIDESWAY_V_FAILS-}"; then
    echo "tidesway: can't run /opt/tidesway/bin/sway" >&2
    exit 1
fi
{
    printf 'tidesway'
    printf ' [%s]' "$@"
    printf '\n'
} >"$STUB_LOG"
config= command=
while test "$#" -gt 0; do
    case $1 in
        -c) config=$2; shift 2 ;;
        -s) command=$2; shift 2 ;;
        -k)
            if test -n "${TIDESWAY_NO_K-}"; then
                echo "tidesway: unknown argument '-k': usage: tidesway [-c CONFIG] [-s STARTUP] [-v]" >&2
                exit 1
            fi
            shift
            ;;
        -v) echo "sway version 1.12.0-tide.42"; exit 0 ;;
        *)
            if test -n "${TIDESWAY_NO_K-}"; then
                echo "tidesway: unknown argument '$1': usage: tidesway [-c CONFIG] [-s STARTUP] [-v]" >&2
            else
                echo "tidesway: unknown argument '$1': usage: tidesway [-c CONFIG] [-k] [-s STARTUP] [-v]" >&2
            fi
            exit 1
            ;;
    esac
done
{
    echo "XDG_CURRENT_DESKTOP=${XDG_CURRENT_DESKTOP-}"
    echo "TIDE_GREETER_MSG=${TIDE_GREETER_MSG-}"
    cat "$config"
} >>"$STUB_LOG"
trap 'echo "tidesway: quit on SIGTERM" >>"$STUB_LOG.msg"; exit 0' TERM
SWAYSOCK="/run/user/1000/tidewm-ipc.1000.$$.sock" sh -c "sh -c $(printf "'%s'" "$(printf '%s' "$command" | sed "s/'/'\\\\''/g")")"
exit "${TIDESWAY_EXIT:-0}"
EOF
chmod +x "$tmp/ts/tidesway" "$tmp/tw/tidewm" "$prefix/bin/tide-msg" || exit 1
# agreety, in a directory of its own so only some runs have it: it says how
# it was run.
mkdir "$tmp/agreety" || exit 1
printf '#!/bin/sh\necho "agreety $*"\n' >"$tmp/agreety/agreety" || exit 1
chmod +x "$tmp/agreety/agreety" || exit 1
# The system's commands the greeter needs, without the system's Hyprland,
# qs or agreety.
mkdir "$tmp/sys" || exit 1
for c in sh dirname sed test printf tr cat env grep sort rm; do
    ln -s "$(command -v "$c")" "$tmp/sys/$c" || exit 1
done
# sleep says how long it was asked to wait, and doesn't.
cat >"$tmp/sys/sleep" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$STUB_LOG.sleep"
EOF
chmod +x "$tmp/sys/sleep" || exit 1
# The greeter user's runtime directory.
run="$tmp/run"
mkdir "$run" || exit 1

# greeter STATUS [ARG...]: runs the installed tide-greeter, leaving its
# output in $out and what Hyprland got in $ran, and checks that it exits
# STATUS, so no run goes unchecked.
greeter() {
    _want=$1
    shift
    rm -f "$tmp/log" "$tmp/log.busctl" "$tmp/log.sleep" "$tmp/log.msg" "$tmp/log.journal"
    out=$(env -i PATH="${GREETER_PATH:-$tmp/stubs:$tmp/sys}" STUB_LOG="$tmp/log" \
        BUSCTL_OUT="${BUSCTL_OUT-}" BUSCTL_EXIT="${BUSCTL_EXIT:-0}" HYPRLAND_EXIT="${HYPRLAND_EXIT:-0}" \
        QS_EXIT="${QS_EXIT:-0}" XDG_RUNTIME_DIR="${RUNTIME_DIR-$run}" \
        TIDESWAY_V_FAILS="${TIDESWAY_V_FAILS-}" TIDESWAY_NO_K="${TIDESWAY_NO_K-}" TIDESWAY_EXIT="${TIDESWAY_EXIT:-0}" \
        TIDEWM_V_FAILS="${TIDEWM_V_FAILS-}" TIDEWM_NO_K="${TIDEWM_NO_K-}" TIDEWM_EXIT="${TIDEWM_EXIT:-0}" TIDE_MSG_FAILS="${TIDE_MSG_FAILS-}" \
        TIDE_GREETER_AGREETY_DIRS="${AGREETY_DIRS-}" TIDE_GREETER_ICON_DIRS="${ICON_DIRS-$tmp/icons}" \
        ${ON_CONSOLE:+TIDE_GREETER_ON_CONSOLE=1} \
        "$prefix/bin/tide-greeter" "$@" 2>&1)
    _code=$?
    ran=$(cat "$tmp/log" 2>/dev/null)
    slept=$(cat "$tmp/log.sleep" 2>/dev/null)
    msg=$(cat "$tmp/log.msg" 2>/dev/null)
    journal=$(cat "$tmp/log.journal" 2>/dev/null)
    if test "$_code" -eq "$_want"; then
        pass
    else
        fail "tide-greeter $* exited $_code, not $_want: $out"
    fi
}

BUSCTL_OUT='s "us"
s "pc105"
s "dvorak"
s "compose:caps,altwin:menu_win"
'
greeter 0
check "Hyprland gets the greeter's config" \
    contains "$ran" "args [--config] [$prefix/bin/../share/tide/greeter/hyprland.lua]"
check "the greeter's QML is passed on" \
    contains "$ran" "TIDE_GREETER_QML=$prefix/bin/../share/tide/shell/greeter.qml"
check "the greetd client beside it is passed on" \
    contains "$ran" "TIDE_GREETER_GREETD=$prefix/bin/tide-greetd"
check "the layout is localed's" contains "$ran" "TIDE_GREETER_KB_LAYOUT=us"
check "the model is localed's" contains "$ran" "TIDE_GREETER_KB_MODEL=pc105"
check "the variant is localed's" contains "$ran" "TIDE_GREETER_KB_VARIANT=dvorak"
check "the options are localed's" contains "$ran" "TIDE_GREETER_KB_OPTIONS=compose:caps,altwin:menu_win"
check "localed is asked for the four X11 properties, in order" test "$(cat "$tmp/log.busctl")" = \
    "get-property org.freedesktop.locale1 /org/freedesktop/locale1 org.freedesktop.locale1 X11Layout X11Model X11Variant X11Options"
check "a keymap that's read says nothing of it" lacks "$out" "keymap"
check "Hyprland's start is logged" contains "$out" "tide-greeter: starting Hyprland with the greeter"
check "and its end" contains "$out" "tide-greeter: Hyprland exited 0"
check "and the greeter's" contains "$out" "tide-greeter: the greeter is done; greetd starts the session"

# Cursor themes: none installed, then Adwaita.
mkdir -p "$tmp/icons" || exit 1
greeter 0
check "with no cursor theme, Hyprland's own pointer is said" contains "$out" "found no cursor theme"
check "and no theme is passed" lacks "$ran" "XCURSOR_THEME="
check "the pointer's size is the session's" contains "$ran" "XCURSOR_SIZE=24"
mkdir -p "$tmp/icons/breeze_cursors/cursors" "$tmp/icons/Adwaita/cursors" || exit 1
greeter 0
check "an installed theme is passed" contains "$ran" "XCURSOR_THEME=Adwaita"
check "and said" contains "$out" "the pointer's theme is Adwaita"
rm -r "$tmp/icons/Adwaita" || exit 1
greeter 0
check "another one when Adwaita isn't there" contains "$ran" "XCURSOR_THEME=breeze_cursors"

BUSCTL_OUT='s "de"
s ""
s ""
s ""
'
greeter 0
check "an empty setting is passed on empty" contains "$ran" "TIDE_GREETER_KB_VARIANT=
"
check "another layout is passed on" contains "$ran" "TIDE_GREETER_KB_LAYOUT=de"

BUSCTL_OUT='Failed to connect to bus: No such file or directory'
BUSCTL_EXIT=1
greeter 0
check "without localed no keymap is passed" lacks "$ran" "TIDE_GREETER_KB_"
check "without localed the QML is still passed" contains "$ran" "TIDE_GREETER_QML="
check "without localed it says why" \
    contains "$out" "couldn't read the system keymap from localed: Failed to connect to bus: No such file or directory"
BUSCTL_EXIT=0

BUSCTL_OUT='s "us"
u 3
'
greeter 0
check "a keymap that isn't four strings is ignored" lacks "$ran" "TIDE_GREETER_KB_"
check "a keymap that isn't four strings is reported" contains "$out" "localed's keymap isn't four strings"
check "and Hyprland still runs" contains "$ran" "args [--config]"

BUSCTL_OUT='s "us"
s ""
s ""
s ""
'
rm "$prefix/share/tide/shell/greeter.qml" || exit 1
greeter 1
check "a missing greeter is named" contains "$out" "can't read $prefix/bin/../share/tide/shell/greeter.qml"
check "a missing greeter starts no Hyprland" test -z "$ran"
: >"$prefix/share/tide/shell/greeter.qml" || exit 1

chmod -x "$prefix/bin/tide-greetd" || exit 1
greeter 1
check "a greetd client that can't run is named" contains "$out" "can't run $prefix/bin/tide-greetd"
check "a greetd client that can't run starts no Hyprland" test -z "$ran"
chmod +x "$prefix/bin/tide-greetd" || exit 1

# A greeter that can't run leaves greetd's text login, where there is one.
with_agreety="$tmp/agreety:$tmp/stubs:$tmp/sys"
HYPRLAND_EXIT=1
greeter 1
check "a Hyprland that fails is reported" contains "$out" "tide-greeter: Hyprland exited 1"
check "and without agreety, that's said too" contains "$out" "there's no agreety to log in with instead"
check "and it waits before failing, so greetd doesn't restart it in a tight loop" test "$slept" = 5
GREETER_PATH=$with_agreety
greeter 0
check "a Hyprland that fails leaves the text login" contains "$out" "agreety --cmd /bin/sh"
check "which says why on the console" contains "$out" "tide's greeter could not start: Hyprland exited 1"
HYPRLAND_EXIT=0
greeter 0
check "a Hyprland that exits cleanly starts no text login" lacks "$out" "agreety"
check "a login (qs exits 0) says only that it's done" contains "$out" "the greeter is done; greetd starts the session"
check "with no trouble said" lacks "$out" "can't"
check "and waits for nothing" test -z "$slept"
check "Hyprland is told where to leave qs's exit status" \
    contains "$ran" "TIDE_GREETER_QS_STATUS=$run/tide-greeter-qs"

# Hyprland exits 0 however the greeter (qs) ended, so a qs that failed
# leaves the text login too, instead of greetd starting it again and again.
QS_EXIT=1
greeter 0
check "a qs that fails leaves the text login" contains "$out" "agreety --cmd /bin/sh"
check "which says why in the journal" contains "$out" "tide-greeter: the greeter (qs) exited 1"
check "and on the console" contains "$out" "tide's greeter could not start: the greeter (qs) exited 1"
QS_EXIT=139
greeter 0
check "a qs that's killed leaves the text login" contains "$out" "agreety --cmd /bin/sh"
check "which names the signal" contains "$out" "the greeter (qs) was killed by signal 11"
GREETER_PATH="$tmp/stubs:$tmp/sys" QS_EXIT=1
greeter 1
check "a qs that fails with no agreety is reported" contains "$out" "the greeter (qs) exited 1"
check "and fails after a wait, not at once" test "$slept" = 5
GREETER_PATH=$with_agreety
# A status from an earlier run isn't this one's.
QS_EXIT=none
printf '1\n' >"$run/tide-greeter-qs" || exit 1
greeter 0
check "with no status from qs, there's no text login" lacks "$out" "agreety"
check "and that's said" contains "$out" "left no exit status for the greeter (qs)"
QS_EXIT=garbage
greeter 0
check "a status that isn't a number starts no text login" lacks "$out" "agreety"
check "and that's said" contains "$out" "isn't a number"
# Nowhere to leave the status: as before, with the reason.
QS_EXIT=1 RUNTIME_DIR="$tmp/no-such-dir"
greeter 0
check "with no runtime directory, there's no text login" lacks "$out" "agreety"
check "and that's said" contains "$out" "no runtime directory to write to"
check "and Hyprland is given no file to write" lacks "$ran" "TIDE_GREETER_QS_STATUS"
RUNTIME_DIR=
greeter 0
check "with XDG_RUNTIME_DIR empty, there's no text login either" lacks "$out" "agreety"
unset RUNTIME_DIR
# A Hyprland that failed is reported as that, whatever qs left.
HYPRLAND_EXIT=1
greeter 0
check "a Hyprland that fails is the reason given" contains "$out" "could not start: Hyprland exited 1"
HYPRLAND_EXIT=0 QS_EXIT=0
# Off the PATH, it's found where the distros put it.
GREETER_PATH="$tmp/stubs:$tmp/sys" AGREETY_DIRS="$tmp/nowhere $tmp/agreety" HYPRLAND_EXIT=1
greeter 0
check "agreety is found off the PATH too" contains "$out" "agreety --cmd /bin/sh"
unset AGREETY_DIRS
HYPRLAND_EXIT=0
GREETER_PATH=$with_agreety

rm "$prefix/share/tide/shell/greeter.qml" || exit 1
greeter 0
check "a missing greeter leaves the text login" contains "$out" "agreety --cmd /bin/sh"
check "and starts no Hyprland" test -z "$ran"
: >"$prefix/share/tide/shell/greeter.qml" || exit 1

GREETER_PATH="$tmp/agreety:$tmp/sys"
greeter 0
check "no Hyprland is reported" contains "$out" "there's no Hyprland on the greeter's PATH"
check "and leaves the text login" contains "$out" "agreety --cmd /bin/sh"
mkdir "$tmp/no-qs" || exit 1
ln -s "$tmp/stubs/Hyprland" "$tmp/no-qs/Hyprland" || exit 1
GREETER_PATH="$tmp/agreety:$tmp/no-qs:$tmp/sys"
greeter 0
check "no qs is reported" contains "$out" "there's no qs on the greeter's PATH"
check "and starts no Hyprland" test -z "$ran"
unset GREETER_PATH

greeter 0 --help
check "--help gives the usage" contains "$out" "Usage: tide-greeter"
check "--help starts no Hyprland" test -z "$ran"

greeter 2 extra
check "an argument starts no Hyprland" test -z "$ran"

# On tidewm, where it runs.
BUSCTL_OUT='s "us"
s "pc105"
s "dvorak"
s "compose:caps"
'
BUSCTL_EXIT=0
GREETER_PATH="$tmp/tw:$tmp/stubs:$tmp/sys"
greeter 0
check "with tidewm, the greeter runs on it" contains "$out" "tide-greeter: the greeter runs on tidewm"
check "with its own config, and only its keys (-k)" \
    contains "$ran" "tidewm [-k] [-c] [$run/tide-greeter-tidewm.conf] [-s]"
check "which binds one key to nothing" contains "$ran" "bindsym XF86Tools nop"
check "and drags no windows" contains "$ran" "floating_modifier none"
check "with localed's keymap" contains "$ran" "    xkb_layout us
    xkb_model pc105
    xkb_variant dvorak
    xkb_options compose:caps"
check "qs is told it's on tidewm" contains "$ran" "XDG_CURRENT_DESKTOP=tidewm"
check "and which tide-msg to use, the one beside tide-greeter" contains "$ran" "TIDE_GREETER_MSG=$prefix/bin/tide-msg"
check "the greeter ends tidewm through tide-msg" test "$msg" = "tide-msg exit"
check "and logs both ends" contains "$out" "tide-greeter: the greeter (qs) exited 0"
check "a login on tidewm starts no text login" lacks "$out" "agreety"
check "and runs no Hyprland" lacks "$ran" "args [--config]"

QS_EXIT=1 AGREETY_DIRS="$tmp/agreety"
greeter 0
check "a qs that fails on tidewm leaves the text login" contains "$out" "agreety --cmd /bin/sh"
check "which says why" contains "$out" "could not start: the greeter (qs) exited 1"
QS_EXIT=0 AGREETY_DIRS=

TIDEWM_EXIT=1 AGREETY_DIRS="$tmp/agreety"
greeter 0
check "a tidewm that fails leaves the text login" contains "$out" "could not start: tidewm exited 1"
TIDEWM_EXIT=0 AGREETY_DIRS=

BUSCTL_OUT='s "us"
s ""
s ""
s "grp:alt shift"
'
greeter 0
check "a keymap value that isn't one word is left out" lacks "$ran" "xkb_options"
check "and said" contains "$out" "leaving xkb_options grp:alt shift out of tidewm's config"
check "an empty one is left out" lacks "$ran" "xkb_model"

TIDE_MSG_FAILS=1
greeter 0
check "a tide-msg that can't end tidewm, tidewm is ended with SIGTERM" test "$msg" = "tide-msg exit
tidewm: quit on SIGTERM"
check "and that's said" contains "$out" "tide-msg could not end tidewm; ending it with SIGTERM"
check "and the login goes on" lacks "$out" "agreety"
TIDE_MSG_FAILS=

TIDEWM_V_FAILS=1
greeter 0
check "a tidewm that can't run leaves Hyprland" contains "$ran" "args [--config]"
check "and says why" contains "$out" "tidewm -v failed (tidewm: error while loading shared libraries); the greeter runs on Hyprland"
TIDEWM_V_FAILS=

# A tidewm older than -k would put its own keys, a terminal's among them,
# back on the login screen, so the greeter doesn't run on it.
TIDEWM_NO_K=1
greeter 0
check "a tidewm without -k leaves Hyprland" contains "$ran" "args [--config]"
check "and isn't run" lacks "$ran" "tidewm ["
check "and says why" contains "$out" "tidewm is older than -k"
mkdir "$tmp/qs-only" || exit 1
ln -s "$tmp/stubs/qs" "$tmp/qs-only/qs" || exit 1
GREETER_PATH="$tmp/tw:$tmp/qs-only:$tmp/sys" AGREETY_DIRS="$tmp/agreety"
greeter 0
check "a tidewm without -k and no Hyprland leaves the text login" contains "$out" "agreety --cmd /bin/sh"
check "and tidewm isn't run" test -z "$ran"
check "which says why on the console" \
    contains "$out" "could not start: there's no Hyprland on the greeter's PATH ($tmp/tw:$tmp/qs-only:$tmp/sys), and tidewm is older than -k"
GREETER_PATH="$tmp/tw:$tmp/stubs:$tmp/sys" AGREETY_DIRS=
TIDEWM_NO_K=

mv "$prefix/bin/tide-msg" "$tmp/tide-msg.away" || exit 1
greeter 0
check "without tide-msg to end tidewm, the greeter runs on Hyprland" contains "$ran" "args [--config]"
check "and says why" contains "$out" "can't run $prefix/bin/tide-msg, which ends tidewm"
mv "$tmp/tide-msg.away" "$prefix/bin/tide-msg" || exit 1

# On tidesway, ahead of tidewm and Hyprland.
BUSCTL_OUT='s "us"
s "pc105"
s "dvorak"
s "compose:caps"
'
BUSCTL_EXIT=0
GREETER_PATH="$tmp/ts:$tmp/tw:$tmp/stubs:$tmp/sys"
greeter 0
check "with tidesway, the greeter prefers it over tidewm" contains "$out" "tide-greeter: the greeter runs on tidesway"
check "tidesway gets its own config and -k" \
    contains "$ran" "tidesway [-k] [-c] [$run/tide-greeter-tidesway.conf] [-s]"
check "tidesway config binds one key to nothing" contains "$ran" "bindsym XF86Tools nop"
check "tidesway config carries localed's keymap" contains "$ran" "    xkb_layout us
    xkb_model pc105
    xkb_variant dvorak
    xkb_options compose:caps"
check "qs is told it's on tidesway and tidewm" contains "$ran" "XDG_CURRENT_DESKTOP=tidewm:tidesway"
check "tidesway ends through tide-msg" test "$msg" = "tide-msg exit"
check "tidesway runs neither tidewm nor Hyprland" lacks "$ran" "tidewm ["

TIDE_MSG_FAILS=1
greeter 0
check "when tide-msg fails on tidesway, SWAYSOCK PID gets SIGTERM" test "$msg" = "tide-msg exit
tidesway: quit on SIGTERM"
check "and that's said for tidesway" contains "$out" "tide-msg could not end tidesway; ending it with SIGTERM"
TIDE_MSG_FAILS=

TIDESWAY_V_FAILS=1
greeter 0
check "a tidesway that can't run falls back to tidewm" contains "$ran" "tidewm ["
check "and says why tidesway was skipped" contains "$out" "tidesway -v failed (tidesway: can't run /opt/tidesway/bin/sway); the greeter runs on tidewm"
TIDESWAY_V_FAILS=

TIDESWAY_NO_K=1
GREETER_PATH="$tmp/ts:$tmp/stubs:$tmp/sys"
greeter 0
check "a tidesway without -k falls back to Hyprland" contains "$ran" "args [--config]"
check "and says why" contains "$out" "tidesway is older than -k"
TIDESWAY_NO_K=

TIDESWAY_EXIT=1 AGREETY_DIRS="$tmp/agreety"
greeter 0
check "a tidesway that fails leaves the text login" contains "$out" "could not start: tidesway exited 1"
TIDESWAY_EXIT=0 AGREETY_DIRS=
GREETER_PATH=

if command -v shellcheck >/dev/null 2>&1; then
    check "shellcheck passes" shellcheck -s sh bin/tide-greeter bin/tide-greeter_test.sh
fi

# On the console, as greetd runs it, nothing is left there for the gap
# before the session: the console is cleared, with the cursor hidden, and
# the messages go to the journal. systemd-cat runs the command with its
# output in $STUB_LOG.journal, after a line naming its identifier.
mkdir "$tmp/cat" || exit 1
cat >"$tmp/cat/systemd-cat" <<'EOF'
#!/bin/sh
printf 'identifier %s\n' "${1#--identifier=}" >>"$STUB_LOG.journal"
shift 2
exec "$@" >>"$STUB_LOG.journal" 2>&1
EOF
chmod +x "$tmp/cat/systemd-cat" || exit 1
GREETER_PATH="$tmp/cat:$tmp/stubs:$tmp/sys" ON_CONSOLE=1 greeter 0
check "on the console, it's cleared with the cursor hidden" contains "$out" "$(printf '\033[?25l\033[H\033[2J')"
check "and the greeter says nothing there" lacks "$out" "tide-greeter:"
check "its messages go to the journal as tide-greeter" contains "$journal" "identifier tide-greeter"
check "all of them" contains "$journal" "tide-greeter: the greeter is done; greetd starts the session"
check "and the cursor stays hidden for the session" lacks "$out" "$(printf '\033[?25h')"
GREETER_PATH="$tmp/cat:$with_agreety" ON_CONSOLE=1 HYPRLAND_EXIT=1 greeter 0
check "a greeter that fails on the console brings its cursor back" contains "$out" "$(printf '\033[?25h')"
check "and says why there" contains "$out" "tide's greeter could not start: Hyprland exited 1"
check "with the text login there" contains "$out" "agreety --cmd /bin/sh"
check "while the details go to the journal" contains "$journal" "tide-greeter: Hyprland exited 1"

printf 'tide-greeter_test.sh: %d passed, %d failed\n' "$passes" "$failures"
test "$failures" -eq 0
