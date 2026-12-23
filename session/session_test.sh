#!/bin/sh
#
# Tests for the tide session: the wayland-sessions entry, its
# compositor wrapper, the systemd user units and the portal config
# (SPEC.md §5.2-§5.4). No compositor runs here, so these check the files'
# contracts, verify the units with systemd-analyze where it can run, and
# check what `make install` puts where.

cd "$(dirname "$0")/.." || exit 1

passes=0
failures=0

pass() { passes=$((passes + 1)); }
fail() {
    failures=$((failures + 1))
    printf 'FAIL: %s\n' "$1" >&2
}
# check NAME COMMAND...: passes when COMMAND succeeds.
check() {
    _name=$1
    shift
    if "$@"; then pass; else fail "$_name"; fi
}
has_line() { grep -qxF -- "$2" "$1"; }
lacks_line_matching() { ! grep -qE -- "$2" "$1"; }
# not COMMAND...: succeeds when COMMAND fails.
not() { ! "$@"; }
has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }

unit=systemd/user/tide.service
dropin=systemd/user/hypridle.service.d/tide.conf
entry=session/tide.desktop
wrapper=bin/tide-hyprland
tidewm_entry=session/tide-tidewm.desktop
tidesway_entry=session/tide-tidesway.desktop
tidewm_wrapper=bin/tide-tidewm
portals=xdg-desktop-portal/tide-portals.conf
tidewm_portals=xdg-desktop-portal/tidewm-portals.conf
autostart=systemd/user/app-.service.d/tide-autostart.conf
lock=systemd/user/tide-lock.service
lockfallback=systemd/user/tide-lock-fallback.service
idlefallback=systemd/user/tide-idle-fallback.service
shellfallback=systemd/user/tide-shell-fallback.service
clipboard=systemd/user/tide-clipboard.service
fcitx5=systemd/user/tide-fcitx5.service
sshagent=systemd/user/tide-ssh-agent.service
lidinhibit=systemd/user/tide-lid-inhibit.service
kdelauncher=systemd/user/tide-kde.service

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# --- The session entry and its wrapper ----------------------------------------
# uwsm names the session after the compositor command, so the wrapper's name
# is the session's target; the unit must hang off that same target.
session_id=$(basename "$wrapper")
check "the entry starts the Hyprland session through tide-session" \
    has_line "$entry" "Exec=tide-session hyprland"
check "the entry lists tide first in DesktopNames" \
    has_line "$entry" "DesktopNames=tide;Hyprland"
# The wrapper runs start-hyprland when there is one, and Hyprland otherwise,
# passing its arguments through either way. PATH holds only the stubs, so a
# host with a real start-hyprland never runs it here.
mkdir -p "$tmp/wrapper-bin" "$tmp/wrapper-bin-old"
for cmd in start-hyprland Hyprland; do
    printf '#!/bin/sh\necho "%s $*"\n' "$cmd" > "$tmp/wrapper-bin/$cmd"
    chmod +x "$tmp/wrapper-bin/$cmd"
done
cp "$tmp/wrapper-bin/Hyprland" "$tmp/wrapper-bin-old/"
check "the wrapper starts Hyprland through its watchdog" \
    test "$(PATH="$tmp/wrapper-bin" /bin/sh "$wrapper" --config x)" = "start-hyprland -- --config x"
check "the wrapper falls back to Hyprland without start-hyprland" \
    test "$(PATH="$tmp/wrapper-bin-old" /bin/sh "$wrapper" --config x)" = "Hyprland --config x"
# Without a config of your own, Hyprland gets tide's; with one, or a
# --config given, it's left to Hyprland.
mkdir -p "$tmp/hyprhome/.config/hypr/tide"
: > "$tmp/hyprhome/.config/hypr/tide/hyprland.lua"
check "the wrapper runs tide's config when you have none" \
    test "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' PATH="$tmp/wrapper-bin" /bin/sh "$wrapper")" = "start-hyprland -- --config $tmp/hyprhome/.config/hypr/tide/hyprland.lua"
check "a --config given wins over tide's" \
    test "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' PATH="$tmp/wrapper-bin" /bin/sh "$wrapper" --config x)" = "start-hyprland -- --config x"
check "TIDE_HYPRLAND_CONFIG names another" \
    test "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' TIDE_HYPRLAND_CONFIG=/y PATH="$tmp/wrapper-bin" /bin/sh "$wrapper")" = "start-hyprland -- --config /y"
: > "$tmp/hyprhome/.config/hypr/hyprland.lua"
check "before session.lua is installed, your own hyprland.lua is Hyprland's to read" \
    test "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' PATH="$tmp/wrapper-bin" /bin/sh "$wrapper")" = "start-hyprland --"
# shellcheck disable=SC2069 # stderr alone, as the journal gets it
check "and the journal says to run make install" \
    test -n "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' PATH="$tmp/wrapper-bin:/usr/bin:/bin" /bin/sh "$wrapper" 2>&1 >/dev/null | grep -F "session.lua: run tide's make install")"
# With session.lua, the session's config is tide's, with your hyprland.lua's
# options, then the pages' (SPEC.md §6.8), whether yours is there or not.
: > "$tmp/hyprhome/.config/hypr/tide/session.lua"
check "with session.lua, Hyprland runs it, your hyprland.lua too" \
    test "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' PATH="$tmp/wrapper-bin" /bin/sh "$wrapper")" = "start-hyprland -- --config $tmp/hyprhome/.config/hypr/tide/session.lua"
rm "$tmp/hyprhome/.config/hypr/hyprland.lua"
check "and without it" \
    test "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' PATH="$tmp/wrapper-bin" /bin/sh "$wrapper")" = "start-hyprland -- --config $tmp/hyprhome/.config/hypr/tide/session.lua"
echo 'bind = SUPER, Q, exec, kitty' > "$tmp/hyprhome/.config/hypr/hyprland.conf"
# shellcheck disable=SC2069 # stderr alone, as the journal gets it
check "a hyprland.conf left behind is named as not read" \
    test -n "$(HOME="$tmp/hyprhome" XDG_CONFIG_HOME='' PATH="$tmp/wrapper-bin:/usr/bin:/bin" /bin/sh "$wrapper" 2>&1 >/dev/null | grep -F "hyprland.conf isn't read in tide's session")"
rm -r "$tmp/hyprhome/.config/hypr/hyprland.conf" "$tmp/hyprhome/.config/hypr/tide/session.lua"
check "make install puts session.lua beside tide's hyprland.lua" \
    sh -c 'make -n install 2>/dev/null | grep -qF "hypr/hyprland.lua hypr/session.lua"'
# The input method's variables (SPEC.md §8.6) are the compositor's, so every
# app it starts has them: set where fcitx5 is installed, unless TIDE_IME=0,
# and left as they were otherwise.
mkdir -p "$tmp/ime-bin" "$tmp/ime-bin-none"
for cmd in start-hyprland tidewm; do
    # shellcheck disable=SC2016 # the stub expands them when it runs
    printf '#!/bin/sh\necho "$QT_IM_MODULE|$XMODIFIERS"\n' > "$tmp/ime-bin/$cmd"
done
printf '#!/bin/sh\n' > "$tmp/ime-bin/fcitx5"
chmod +x "$tmp/ime-bin"/*
cp "$tmp/ime-bin/start-hyprland" "$tmp/ime-bin/tidewm" "$tmp/ime-bin-none/"
# Only the stubs and grep, so a host with a real fcitx5 can't count.
for d in ime-bin ime-bin-none; do ln -s "$(command -v grep)" "$tmp/$d/grep"; done
for w in "$wrapper" "$tidewm_wrapper"; do
    name=$(basename "$w")
    check "$name points Qt and X11 apps at fcitx5" \
        test "$(env -u QT_IM_MODULE -u XMODIFIERS PATH="$tmp/ime-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "fcitx|@im=fcitx"
    check "$name leaves them alone with TIDE_IME=0" \
        test "$(env -u QT_IM_MODULE -u XMODIFIERS TIDE_IME=0 PATH="$tmp/ime-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "|"
    check "$name leaves them alone without fcitx5" \
        test "$(env -u QT_IM_MODULE -u XMODIFIERS PATH="$tmp/ime-bin-none" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "|"
done
# The SSH agent's variables (SPEC.md §5.7): set where ssh-agent is installed,
# unless TIDE_SSH_AGENT=0 or an external live SSH_AUTH_SOCK socket accepting
# connections is already present; custom SSH_ASKPASS and existing
# SSH_ASKPASS_REQUIRE are never overwritten.
mkdir -p "$tmp/ssh-bin" "$tmp/ssh-bin-none" "$tmp/ssh-run"
for cmd in start-hyprland tidewm; do
    # shellcheck disable=SC2016 # the stub expands them when it runs
    printf '#!/bin/sh\necho "$SSH_AUTH_SOCK|$SSH_ASKPASS|$SSH_ASKPASS_REQUIRE"\n' > "$tmp/ssh-bin/$cmd"
done
printf '#!/bin/sh\n' > "$tmp/ssh-bin/ssh-agent"
printf '#!/bin/sh\n' > "$tmp/ssh-bin/tide-ssh-askpass"
ext_sock=$tmp/ssh-run/ext.sock
stale_sock=$tmp/ssh-run/stale.sock
# Both ext_sock and stale_sock exist as Unix socket files on disk; the fake
# tide-ssh-agent --live-socket reports only ext_sock as accepting connections.
python3 -c 'import socket, sys
for p in sys.argv[1:]:
    s = socket.socket(socket.AF_UNIX)
    s.bind(p)
    s.listen(1)
    s.close()
' "$ext_sock" "$stale_sock"
cat > "$tmp/ssh-bin/tide-ssh-agent" <<FAKE
#!/bin/sh
test "\$1" = --live-socket && test "\$2" = "$ext_sock"
FAKE
chmod +x "$tmp/ssh-bin"/*
cp "$tmp/ssh-bin/start-hyprland" "$tmp/ssh-bin/tidewm" "$tmp/ssh-bin-none/"
for d in ssh-bin ssh-bin-none; do ln -s "$(command -v grep)" "$tmp/$d/grep"; done
for w in "$wrapper" "$tidewm_wrapper"; do
    name=$(basename "$w")
    check "$name points apps at tide's ssh-agent socket, askpass and SSH_ASKPASS_REQUIRE=force" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|tide-ssh-askpass|force"
    check "$name replaces distro ksshaskpass with tide-ssh-askpass and sets SSH_ASKPASS_REQUIRE=force" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_ASKPASS=/usr/bin/ksshaskpass XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|tide-ssh-askpass|force"
    check "$name replaces distro gnome-ssh-askpass with tide-ssh-askpass" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_ASKPASS=/usr/libexec/openssh/gnome-ssh-askpass XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|tide-ssh-askpass|force"
    check "$name preserves an existing SSH_ASKPASS_REQUIRE" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS -u TIDE_SSH_AGENT SSH_ASKPASS_REQUIRE=prefer XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|tide-ssh-askpass|prefer"
    check "$name leaves a custom SSH_ASKPASS and unset SSH_ASKPASS_REQUIRE alone" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_ASKPASS=/usr/bin/custom-askpass XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|/usr/bin/custom-askpass|"
    check "$name leaves a /usr/local SSH_ASKPASS alone" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_ASKPASS=/usr/local/bin/ksshaskpass XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|/usr/local/bin/ksshaskpass|"
    check "$name leaves an /opt SSH_ASKPASS alone" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_ASKPASS=/opt/corp/ssh-askpass XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|/opt/corp/ssh-askpass|"
    check "$name stands aside for a live external SSH_AUTH_SOCK" \
        test "$(env -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_AUTH_SOCK="$ext_sock" XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$ext_sock||"
    check "$name overrides a stale disconnected external SSH_AUTH_SOCK socket file" \
        test "$(env -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_AUTH_SOCK="$stale_sock" XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|tide-ssh-askpass|force"
    check "$name overrides a missing SSH_AUTH_SOCK path" \
        test "$(env -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT SSH_AUTH_SOCK="$tmp/ssh-run/missing.sock" XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "$tmp/ssh-run/tide/ssh-agent.sock|tide-ssh-askpass|force"
    check "$name leaves SSH variables alone with TIDE_SSH_AGENT=0" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE TIDE_SSH_AGENT=0 XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "||"
    check "$name leaves SSH variables alone without ssh-agent" \
        test "$(env -u SSH_AUTH_SOCK -u SSH_ASKPASS -u SSH_ASKPASS_REQUIRE -u TIDE_SSH_AGENT XDG_RUNTIME_DIR="$tmp/ssh-run" PATH="$tmp/ssh-bin-none" XDG_CONFIG_HOME="$tmp/none" /bin/sh "$w" | tail -n 1)" = "||"
done
# A Hyprland too old for tide's config isn't started: it would come up
# with no tide keys and no bar. One new enough, or of no version the
# wrapper can read, is.
mkdir -p "$tmp/wrapper-bin-ver"
cp "$tmp/wrapper-bin/start-hyprland" "$tmp/wrapper-bin-ver/"
hyprland_version() {
    # shellcheck disable=SC2016  # the stub's own $1 and $*
    printf '#!/bin/sh\ncase "$1" in --version) echo "Hyprland %s built from branch main" ;; *) echo "Hyprland $*" ;; esac\n' "$1" > "$tmp/wrapper-bin-ver/Hyprland"
    chmod +x "$tmp/wrapper-bin-ver/Hyprland"
}
hyprland_version 0.56.1
check "the wrapper refuses a Hyprland older than 0.56.2" \
    not env PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" /bin/sh "$wrapper" --config x
check "the wrapper says why it refuses" \
    test -n "$(PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" /bin/sh "$wrapper" --config x 2>&1 >/dev/null | grep -F 'needs Hyprland 0.56.2 or later, and this is 0.56.1')"
check "the wrapper starts nothing for a Hyprland too old" \
    test -z "$(PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" /bin/sh "$wrapper" --config x 2>/dev/null)"
hyprland_version 0.56.2
check "the wrapper starts a Hyprland 0.56.2 or later" \
    test "$(PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" /bin/sh "$wrapper" --config x)" = "start-hyprland -- --config x"
hyprland_version 0.60.0
check "the wrapper starts a Hyprland past 0.56.2" \
    test "$(PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" /bin/sh "$wrapper" --config x)" = "start-hyprland -- --config x"
# A config of your own that never names tide, as an old hyprland.conf left
# behind, is Hyprland's, and the journal says the session lacks tide's keys.
mkdir -p "$tmp/own-stale/hypr" "$tmp/own-tide/hypr"
echo 'bind = SUPER, Q, exec, kitty' > "$tmp/own-stale/hypr/hyprland.conf"
echo 'loadfile(os.getenv("HOME") .. "/.config/hypr/tide/hyprland.lua")()' > "$tmp/own-tide/hypr/hyprland.lua"
# shellcheck disable=SC2069 # stderr alone, as the journal gets it
own_err() { PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" XDG_CONFIG_HOME="$tmp/$1" /bin/sh "$wrapper" 2>&1 >/dev/null; }
check "a config of your own that doesn't load tide's is named" \
    test -n "$(own_err own-stale | grep -F "$tmp/own-stale/hypr/hyprland.conf is your own Hyprland config and doesn't load tide's")"
check "and Hyprland still starts with it" \
    test "$(PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" XDG_CONFIG_HOME="$tmp/own-stale" /bin/sh "$wrapper" 2>/dev/null)" = "start-hyprland --"
check "one that loads tide's isn't" \
    test -z "$(own_err own-tide | grep -F 'your own Hyprland config')"
# Each step lands in the journal, as tidewm's wrapper's do.
cat > "$tmp/wrapper-bin-ver/logger" <<STUB
#!/bin/sh
echo "\$*" >> "$tmp/hypr-logged"
STUB
chmod +x "$tmp/wrapper-bin-ver/logger"
PATH="$tmp/wrapper-bin-ver:/usr/bin:/bin" /bin/sh "$wrapper" --config x >/dev/null 2>&1
check "the wrapper logs that the session is starting" \
    grep -qxF -- "-t tide-hyprland -- starting the tide session" "$tmp/hypr-logged"
check "the wrapper logs which Hyprland it starts, and how" \
    grep -qxF -- "-t tide-hyprland -- starting Hyprland 0.60.0 through start-hyprland: --config x" "$tmp/hypr-logged"
check "the wrapper is executable" test -x "$wrapper"
check "the wrapper parses as sh" sh -n "$wrapper"

# The tidewm session, an option beside Hyprland's (SPEC.md §5.3): its own
# wrapper, so its own target, and tidewm first in XDG_CURRENT_DESKTOP, so
# portals read tidewm-portals.conf.
tidewm_id=$(basename "$tidewm_wrapper")
check "the tidewm entry starts the tidewm session through tide-session" \
    has_line "$tidewm_entry" "Exec=tide-session tidewm"
# tide-session, which each entry runs, starts uwsm with the session's
# desktops, name and wrapper, and logs what it ran, uwsm's output and how
# it ended. Stubs: uwsm prints its arguments one per line and exits
# $FAKE_UWSM; systemd-cat runs what it's given, marking its output; logger
# appends to a file, a debug message with its level; systemctl records its
# arguments, and prints $FAKE_SYSTEMCTL_ERR and exits 1 when that's set.
mkdir -p "$tmp/session-bin"
# shellcheck disable=SC2016 # the stubs' own $@, $1 and the rest
printf '#!/bin/sh\nprintf "[%%s]\\n" "$@"\nexit "${FAKE_UWSM:-0}"\n' > "$tmp/session-bin/uwsm"
# shellcheck disable=SC2016 # and here
printf '#!/bin/sh\ntest "$1" = -t && test "$2" = tide-session && test "$3" = -- || exit 99\nshift 3\necho "systemd-cat:"\nexec "$@"\n' > "$tmp/session-bin/systemd-cat"
cat > "$tmp/session-bin/logger" <<FAKE
#!/bin/sh
level=
while test "\$1" != --; do
    case \$1 in user.debug) level="debug: " ;; esac
    shift
done
shift
echo "\$level\$*" >> "$tmp/session-log"
FAKE
cat > "$tmp/session-bin/systemctl" <<FAKE
#!/bin/sh
echo "\$*" >> "$tmp/session-systemctl"
if test -n "\$FAKE_SYSTEMCTL_ERR"; then
    printf '%s\n' "\$FAKE_SYSTEMCTL_ERR" >&2
    exit 1
fi
FAKE
chmod +x "$tmp/session-bin/uwsm" "$tmp/session-bin/systemd-cat" "$tmp/session-bin/logger" "$tmp/session-bin/systemctl"
run_session() { PATH="$tmp/session-bin:/usr/bin:/bin" sh bin/tide-session "$@" 2>"$tmp/session-err"; }
: > "$tmp/session-log"
out=$(run_session tidewm)
check "tide-session tidewm runs uwsm, through systemd-cat, with tidewm's desktops, name and wrapper" \
    test "$out" = "$(printf '%s\n' "systemd-cat:" "[start]" "[-e]" "[-D]" "[tidewm:tide]" "[-N]" "[tide (tidewm)]" "[--]" "[tide-tidewm]")"
check "and logs what it ran" \
    grep -qxF "starting the tide (tidewm) session: uwsm start -e -D tidewm:tide -N 'tide (tidewm)' -- tide-tidewm" "$tmp/session-log"
check "and that it ended" grep -qxF "the tide (tidewm) session ended" "$tmp/session-log"
# Under greetd, stderr is the text console the desktop starts on, so a
# session that starts and ends as it should says nothing there.
check "and says nothing on stderr" test ! -s "$tmp/session-err"
# On a text console, it clears it and hides the cursor until the desktop
# draws, and shows the cursor again once the session ends. script(1) gives
# it a terminal.
if script -qec true /dev/null >/dev/null 2>&1; then
    PATH="$tmp/session-bin:/usr/bin:/bin" script -qec "sh bin/tide-session tidewm" "$tmp/session-tty" >/dev/null 2>&1
    tty_out=$(cat "$tmp/session-tty")
    check "on a text console, it hides the cursor and clears the screen first" \
        test "$(printf '%s' "$tty_out" | od -An -c | tr -d ' \n' | grep -c '033\[?25l033\[H033\[2J')" -eq 1
    check "shows the cursor again once the session ends" \
        test "$(printf '%s' "$tty_out" | od -An -c | tr -d ' \n' | grep -c '033\[?25h')" -eq 1
    check "and writes no message there" not grep -q "tide-session:" "$tmp/session-tty"
    # Without uwsm it can't start, so the console keeps its cursor and the
    # reason why.
    mkdir -p "$tmp/no-uwsm-bin"
    cp "$tmp/session-bin/logger" "$tmp/session-bin/systemctl" "$tmp/no-uwsm-bin/"
    # Only the stubs on PATH, so a uwsm installed here isn't found.
    PATH="$tmp/no-uwsm-bin" "$(command -v script)" -qec "/bin/sh bin/tide-session tidewm" "$tmp/session-tty" >/dev/null 2>&1
    tty_out=$(od -An -c "$tmp/session-tty" | tr -d ' \n')
    check "without uwsm, the cursor isn't hidden" test "$(printf '%s' "$tty_out" | grep -c '033\[?25l')" -eq 0
    check "and it says why on the console" grep -q "uwsm isn't installed" "$tmp/session-tty"
else
    check "script(1) is installed, to give tide-session a terminal" false
fi
out=$(run_session hyprland)
check "tide-session hyprland runs uwsm with Hyprland's desktops, name and wrapper" \
    test "$out" = "$(printf '%s\n' "systemd-cat:" "[start]" "[-e]" "[-D]" "[tide:Hyprland]" "[-N]" "[tide (Hyprland)]" "[--]" "[tide-hyprland]")"
: > "$tmp/session-log"
FAKE_UWSM=3 run_session tidewm >/dev/null
check "a uwsm that fails is tide-session's status" test "$?" -eq 3
check "and is logged with its status" \
    grep -qxF "the tide (tidewm) session ended with uwsm exiting 3: the lines above say why" "$tmp/session-log"
# A user manager that outlived the last login still holds its failures, and
# a shell that hit its start limit there would be refused here. So each
# login clears them first, for every unit of tide's and hypridle.
: > "$tmp/session-systemctl"
: > "$tmp/session-log"
out=$(run_session tidewm)
reset=$(cat "$tmp/session-systemctl")
# clears UNIT: true when the login asked for that unit's failure to go.
clears() { printf '%s\n' "$reset" | tr ' ' '\n' | grep -qxF -- "$1"; }
check "a login clears the last session's failures, once" \
    test "$(printf '%s\n' "$reset" | grep -c '^--user reset-failed ')" -eq 1
for u in systemd/user/tide*.service; do
    u=${u##*/}
    # Plasma's launcher isn't the tide session's.
    test "$u" != tide-kde.service || continue
    check "a login clears a failed $u" clears "$u"
done
check "a login clears a failed hypridle, whose start limit is tide's" clears hypridle.service
check "a login clears a failed fallback bar" clears tide-bar-fallback.service
check "and names units, not every failure the manager holds" test "$reset" != "--user reset-failed"
check "the session starts after its failures are cleared" \
    test "$(printf '%s\n' "$out" | tail -n 1)" = "[tide-tidewm]"
check "clearing them says nothing" not grep -q "clear failures" "$tmp/session-log"
# Most units aren't loaded when none has failed, which systemctl reports
# for each, exiting 1: nothing to say.
: > "$tmp/session-log"
out=$(FAKE_SYSTEMCTL_ERR="Failed to reset failed state of unit tide-lock.service: Unit tide-lock.service not loaded.
Failed to reset failed state of unit hypridle.service: Unit hypridle.service not loaded." run_session tidewm)
check "units that aren't loaded have nothing to clear, and it isn't said" not grep -q "clear failures" "$tmp/session-log"
check "and the session starts" test "$(printf '%s\n' "$out" | tail -n 1)" = "[tide-tidewm]"
# A first login has no user manager yet where the session starts it: said
# at debug level only, not on the login screen.
: > "$tmp/session-log"
out=$(FAKE_SYSTEMCTL_ERR="Failed to connect to bus: No such file or directory" run_session tidewm)
check "no user manager is only a debug line" \
    grep -qxF "debug: no user manager to clear failures from an earlier session in (Failed to connect to bus: No such file or directory)" "$tmp/session-log"
check "and isn't said on the login screen" not grep -q "clear failures" "$tmp/session-err"
check "and the session starts without one" test "$(printf '%s\n' "$out" | tail -n 1)" = "[tide-tidewm]"
# Anything else is said, with systemctl's own words, and the login goes on.
: > "$tmp/session-log"
out=$(FAKE_SYSTEMCTL_ERR="Failed to reset failed state of unit tide-lock.service: Unit tide-lock.service not loaded.
Failed to reset failed state of unit tide.service: Access denied" run_session tidewm)
check "a failure to clear them is logged with systemctl's reason" \
    grep -qxF "couldn't clear failures from an earlier session (systemctl --user reset-failed exited 1: Failed to reset failed state of unit tide.service: Access denied), so a shell that failed for good then may not start now" "$tmp/session-log"
check "and doesn't stop the login" test "$(printf '%s\n' "$out" | tail -n 1)" = "[tide-tidewm]"
FAKE_SYSTEMCTL_ERR="Access denied" run_session tidewm >/dev/null
check "nor change its status" test "$?" -eq 0
# tidesway's session is tidewm's, with tidesway run in its place: the same
# wrapper, so the same target and units, told which by its first argument,
# and tidewm first in XDG_CURRENT_DESKTOP, so the same portals.
: > "$tmp/session-log"
out=$(run_session tidesway)
check "tide-session tidesway runs uwsm with tidewm's wrapper, told to run tidesway" \
    test "$out" = "$(printf '%s\n' "systemd-cat:" "[start]" "[-e]" "[-D]" "[tidewm:tidesway:tide]" "[-N]" "[tide (tidesway)]" "[--]" "[tide-tidewm]" "[--tidesway]")"
check "and logs what it ran" \
    grep -qxF "starting the tide (tidesway) session: uwsm start -e -D tidewm:tidesway:tide -N 'tide (tidesway)' -- tide-tidewm --tidesway" "$tmp/session-log"
check "and that it ended" grep -qxF "the tide (tidesway) session ended" "$tmp/session-log"
run_session sway >/dev/null
check "an unknown session is an error" test "$?" -eq 2
check "and says which are known" grep -qF "usage: tide-session hyprland|tidewm|tidesway, not 'sway'" "$tmp/session-err"
check "make install-session installs tide-session" grep -qF "bin/tide-session" Makefile
# A login screen hands Exec on in ways that break a quote: GDM wraps it in
# double quotes of its own, unescaped (gdm-session.c's gdm-wayland-session
# "%s"), so a quoted word ends them early, and SDDM's wayland-session
# splits it on spaces with no quoting at all. A session that logged in
# then straight out had -N "tide (tidewm)". Each entry's Exec is plain
# words, nothing a shell or GDM would read as quoting or syntax.
for e in "$entry" "$tidewm_entry" "$tidesway_entry"; do
    check "$(basename "$e")'s Exec has no quotes, escapes or shell syntax" \
        lacks_line_matching "$e" "^Exec=.*[\"'\\\\\`\$()<>|;&*?]"
done
check "the tidewm entry lists tidewm, then tide, in DesktopNames" \
    has_line "$tidewm_entry" "DesktopNames=tidewm;tide"
check "the tidewm entry is offered only where tidewm is installed" \
    has_line "$tidewm_entry" "TryExec=tidewm"
check "the tidewm entry says which compositor it runs" \
    has_line "$tidewm_entry" "Name=tide (tidewm)"
check "and so does Hyprland's" has_line "$entry" "Name=tide (Hyprland)"
check "the tidesway entry starts the tidesway session through tide-session" \
    has_line "$tidesway_entry" "Exec=tide-session tidesway"
check "the tidesway entry lists tidewm first, as tide-session does, then tidesway and tide" \
    has_line "$tidesway_entry" "DesktopNames=tidewm;tidesway;tide"
check "the tidesway entry is offered only where tidesway is installed" \
    has_line "$tidesway_entry" "TryExec=tidesway"
check "the tidesway entry says which compositor it runs" \
    has_line "$tidesway_entry" "Name=tide (tidesway)"
check "make install-session installs it by default" \
    grep -qxF "SESSIONS ?= tide tide-tidewm tide-tidesway" Makefile
# Its file name stays tide.desktop, so a login screen's remembered choice
# and the greeter's ordering, both by file name, still find it.
check "Hyprland's entry keeps its file name" test "$(basename "$entry")" = tide.desktop
# A stub tidewm runs its -s command as tidewm does, under /bin/sh -c, with
# a stub uwsm that prints what it was asked. It records the compositor
# variables it was started with, and gives its command $FAKE_TIDEWM_SWAYSOCK
# as SWAYSOCK, as tidewm sets its socket, and $FAKE_TIDEWM_I3SOCK as I3SOCK.
mkdir -p "$tmp/tidewm-bin"
cat > "$tmp/tidewm-bin/tidewm" <<STUB
#!/bin/sh
echo "tidewm \$*"
for var in WAYLAND_DISPLAY DISPLAY SWAYSOCK I3SOCK HYPRLAND_INSTANCE_SIGNATURE; do
    eval "echo \$var=\\\${\$var-unset}"
done > "$tmp/tidewm-env"
test -z "\$FAKE_TIDEWM_SWAYSOCK" || export SWAYSOCK="\$FAKE_TIDEWM_SWAYSOCK"
test -z "\$FAKE_TIDEWM_I3SOCK" || export I3SOCK="\$FAKE_TIDEWM_I3SOCK"
test "\$1" = -s && /bin/sh -c "\$2"
STUB
# The stub uwsm fails with $FAKE_UWSM_FAILS, and records the sockets it
# would hand the session's units.
cat > "$tmp/tidewm-bin/uwsm" <<STUB
#!/bin/sh
echo "uwsm \$*"
echo "SWAYSOCK=\${SWAYSOCK-unset} I3SOCK=\${I3SOCK-unset}" > "$tmp/tidewm-finalized"
test -z "\$FAKE_UWSM_FAILS"
STUB
# A stub tide-msg prints what it was asked, fails with $FAKE_TIDEMSG_FAILS,
# and with $FAKE_TIDEMSG_HANGS never answers: it waits to read a FIFO that
# nothing ever writes.
cat > "$tmp/tidewm-bin/tide-msg" <<'STUB'
#!/bin/sh
echo "tide-msg $*"
test -n "$FAKE_TIDEMSG_HANGS" && exec cat "$FAKE_TIDEMSG_HANGS"
test -z "$FAKE_TIDEMSG_FAILS"
STUB
# A stub logger keeps what it's asked in $tmp/logged, not the journal.
cat > "$tmp/tidewm-bin/logger" <<STUB
#!/bin/sh
echo "\$*" >> "$tmp/logged"
STUB
chmod +x "$tmp/tidewm-bin/tidewm" "$tmp/tidewm-bin/uwsm" "$tmp/tidewm-bin/tide-msg" "$tmp/tidewm-bin/logger"
# How the startup command ends: telling uwsm, or logging that it couldn't.
fin="test -n \"\$I3SOCK\" || test -z \"\$SWAYSOCK\" || export I3SOCK=\"\$SWAYSOCK\"; uwsm finalize SWAYSOCK I3SOCK || logger -t tide-tidewm -- 'uwsm finalize failed, so uwsm will end the session' 2>/dev/null"
# What the startup command logs before anything else.
up="logger -t tide-tidewm -- 'tidewm is up; going home and telling uwsm the session is ready' 2>/dev/null; "
mkdir -p "$tmp/tidewm-config/hypr"
# tidewm_start [VAR=VALUE...]: what the wrapper's tidewm and its startup
# command print, with the shell's config under $tmp/tidewm-config.
tidewm_start() {
    (
        unset WAYLAND_DISPLAY DISPLAY SWAYSOCK I3SOCK HYPRLAND_INSTANCE_SIGNATURE
        env PATH="$tmp/tidewm-bin:/usr/bin:/bin" HOME="$tmp/tidewm-home" XDG_CONFIG_HOME="$tmp/tidewm-config" "$@" /bin/sh "$tidewm_wrapper" -c x 2>/dev/null
    )
}
mkdir -p "$tmp/tidewm-home"
: > "$tmp/logged"
tidewm_ran=$(tidewm_start)
check "the tidewm wrapper starts tidewm, passing its arguments through" \
    test "$(printf '%s\n' "$tidewm_ran" | head -n 1)" = "tidewm -s ${up}timeout 5 tide-msg 'workspace number in; persist workspace in'; $fin -c x"
# Told --tidesway first, it runs tidesway with the same startup command and
# arguments, and says so.
cp "$tmp/tidewm-bin/tidewm" "$tmp/tidewm-bin/tidesway"
sed -i 's/^echo "tidewm /echo "tidesway /' "$tmp/tidewm-bin/tidesway"
: > "$tmp/logged"
tidesway_ran=$(env PATH="$tmp/tidewm-bin:/usr/bin:/bin" HOME="$tmp/tidewm-home" XDG_CONFIG_HOME="$tmp/tidewm-config" /bin/sh "$tidewm_wrapper" --tidesway -c x 2>/dev/null)
check "told --tidesway, the wrapper starts tidesway as it starts tidewm" \
    test "$(printf '%s\n' "$tidesway_ran" | head -n 1)" = "tidesway -s $(printf '%s' "$up" | sed 's/tidewm is up/tidesway is up/')timeout 5 tide-msg 'workspace number in; persist workspace in'; $fin -c x"
check "and logs which session it's starting" grep -qF -- "-t tide-tidewm -- starting the tide (tidesway) session" "$tmp/logged"
: > "$tmp/logged"
tidewm_ran=$(tidewm_start)
check "before the shell has named home, tidewm goes to in and keeps it" \
    test "$(printf '%s\n' "$tidewm_ran" | sed -n 2p)" = "tide-msg workspace number in; persist workspace in"
check "tidewm's startup command finalizes the session with tidewm's IPC socket, under both names" \
    test "$(printf '%s\n' "$tidewm_ran" | sed -n 3p)" = "uwsm finalize SWAYSOCK I3SOCK"
# The splash covers tidewm's empty background until the shell is ready,
# as in Hyprland's session: started first, in the background, its output
# to the journal as tide-splash. Without it installed, or without qs, the
# session starts as before, and the log says why there's no splash.
check "with no splash installed, the startup command starts none" \
    not has "$tidewm_ran" "qs -p"
check "and the log says so" grep -qF -- "-t tide-tidewm -- no splash at $tmp/tidewm-home/.config/quickshell/tide/splash.qml" "$tmp/logged"
mkdir -p "$tmp/tidewm-home/.config/quickshell/tide"
: > "$tmp/tidewm-home/.config/quickshell/tide/splash.qml"
check "with the splash but no qs, it starts none" not has "$(tidewm_start)" "qs -p"
printf '#!/bin/sh\n' > "$tmp/tidewm-bin/qs"
printf '#!/bin/sh\n' > "$tmp/tidewm-bin/systemd-cat"
chmod +x "$tmp/tidewm-bin/qs" "$tmp/tidewm-bin/systemd-cat"
splash_ran=$(tidewm_start | head -n 1)
check "with both, the startup command starts the splash first, in the background, logged as tide-splash" \
    test "$splash_ran" = "tidewm -s QS_DISABLE_FILE_WATCHER=1 systemd-cat --identifier=tide-splash qs -p '$tmp/tidewm-home/.config/quickshell/tide/splash.qml' & ${up}timeout 5 tide-msg 'workspace number in; persist workspace in'; $fin -c x"
rm "$tmp/tidewm-bin/qs" "$tmp/tidewm-bin/systemd-cat" "$tmp/tidewm-home/.config/quickshell/tide/splash.qml"
# Quickshell's I3 client reads I3SOCK before SWAYSOCK. A tidewm that sets
# only SWAYSOCK has it handed on as I3SOCK too, so one the user manager
# kept from an earlier session is replaced; a tidewm that sets its own
# keeps it.
tidewm_start FAKE_TIDEWM_SWAYSOCK=/run/tidewm.sock >/dev/null
check "a tidewm that sets no I3SOCK has its SWAYSOCK handed on as I3SOCK" \
    test "$(cat "$tmp/tidewm-finalized")" = "SWAYSOCK=/run/tidewm.sock I3SOCK=/run/tidewm.sock"
tidewm_start FAKE_TIDEWM_SWAYSOCK=/run/tidewm.sock FAKE_TIDEWM_I3SOCK=/run/tidewm-i3.sock >/dev/null
check "a tidewm that sets I3SOCK has its own handed on" \
    test "$(cat "$tmp/tidewm-finalized")" = "SWAYSOCK=/run/tidewm.sock I3SOCK=/run/tidewm-i3.sock"
tidewm_start >/dev/null
check "with no socket at all, no empty I3SOCK is handed on" \
    test "$(cat "$tmp/tidewm-finalized")" = "SWAYSOCK=unset I3SOCK=unset"
# What an earlier session left in the environment would mislead tidewm (a
# WAYLAND_DISPLAY or DISPLAY makes wlroots run it as a window there) and
# its clients, so tidewm starts with none of it, and the log says so.
: > "$tmp/logged"
tidewm_start WAYLAND_DISPLAY=wayland-1 DISPLAY=:0 SWAYSOCK=/run/old.sock I3SOCK=/run/old-i3.sock \
    HYPRLAND_INSTANCE_SIGNATURE=old FAKE_TIDEWM_SWAYSOCK=/run/tidewm.sock >/dev/null
check "tidewm starts without an earlier session's compositor variables" \
    test "$(tr '\n' ' ' < "$tmp/tidewm-env")" = "WAYLAND_DISPLAY=unset DISPLAY=unset SWAYSOCK=unset I3SOCK=unset HYPRLAND_INSTANCE_SIGNATURE=unset "
check "so a stale I3SOCK doesn't reach the session's units" \
    test "$(cat "$tmp/tidewm-finalized")" = "SWAYSOCK=/run/tidewm.sock I3SOCK=/run/tidewm.sock"
check "and the log names what was dropped" \
    grep -qxF -- "-t tide-tidewm -- dropping what an earlier session left in the environment: WAYLAND_DISPLAY DISPLAY SWAYSOCK I3SOCK HYPRLAND_INSTANCE_SIGNATURE" "$tmp/logged"
: > "$tmp/logged"
tidewm_start >/dev/null
check "a clean environment has nothing dropped, and nothing said of it" not grep -q "dropping" "$tmp/logged"
# Each step lands in the journal, so a login that shows no desktop says how
# far it got.
check "the tidewm wrapper logs that the session is starting" \
    grep -qxF -- "-t tide-tidewm -- starting the tide (tidewm) session" "$tmp/logged"
check "the tidewm wrapper logs tidewm's start, with home and arguments" \
    grep -qxF -- "-t tide-tidewm -- starting tidewm, home in: -c x" "$tmp/logged"
check "tidewm's startup command logs that tidewm is up" \
    grep -qxF -- "-t tide-tidewm -- tidewm is up; going home and telling uwsm the session is ready" "$tmp/logged"
check "the tidewm wrapper says the same on stderr" \
    test -n "$(env PATH="$tmp/tidewm-bin:/usr/bin:/bin" XDG_CONFIG_HOME="$tmp/tidewm-config" /bin/sh "$tidewm_wrapper" -c x 2>&1 >/dev/null | grep -F 'tide-tidewm: starting the tide (tidewm) session')"
# shellcheck disable=SC2016 # the name has a $ that mustn't expand
printf '%s\n' 'return {' '    home = "my $HOME & mail",' '    in_apps = {},' '}' > "$tmp/tidewm-config/hypr/tide-workspaces.lua"
tidewm_ran=$(tidewm_start)
# shellcheck disable=SC2016 # nor here
check "tidewm goes to the home the shell names, as written" \
    test "$(printf '%s\n' "$tidewm_ran" | sed -n 2p)" = 'tide-msg workspace number my $HOME & mail; persist workspace my $HOME & mail'
tidewm_ran=$(tidewm_start FAKE_TIDEMSG_FAILS=1)
check "the session finalizes even if tidewm refuses home" \
    test "$(printf '%s\n' "$tidewm_ran" | sed -n 3p)" = "uwsm finalize SWAYSOCK I3SOCK"
printf '%s\n' 'return {' '    home = "a;b",' '}' > "$tmp/tidewm-config/hypr/tide-workspaces.lua"
tidewm_ran=$(tidewm_start)
check "a home with a ; goes to tidewm in quotes, as it reads a quoted name" \
    test "$(printf '%s\n' "$tidewm_ran" | sed -n 2p)" = 'tide-msg workspace number "a;b"; persist workspace "a;b"'
printf '%s\n' 'return {' "    home = \"it's\"," '}' > "$tmp/tidewm-config/hypr/tide-workspaces.lua"
tidewm_ran=$(tidewm_start)
check "a home tidewm's start can't name is left to the shell" \
    test "$tidewm_ran" = "tidewm -s ${up}$fin -c x
uwsm finalize SWAYSOCK I3SOCK"
# The session's config is session.conf, which `make install` puts beside
# tide.conf: tide's, then yours, then the settings pages' and the display
# arrangement, each winning over the one before, so a config of yours
# that's missing or broken can't lose tide's keys or the pages' settings.
# A -c given wins over it.
rm -f "$tmp/tidewm-config/hypr/tide-workspaces.lua"
mkdir -p "$tmp/tidewm-config/tidewm"
: > "$tmp/tidewm-config/tidewm/tide.conf"
tidewm_bare() {
    env PATH="$tmp/tidewm-bin:/usr/bin:/bin" HOME="$tmp/tidewm-home" XDG_CONFIG_HOME="$tmp/tidewm-config" \
        /bin/sh "$tidewm_wrapper" 2>/dev/null
}
cfg=$tmp/tidewm-config/tidewm
check "an install from before session.conf runs tide.conf without a config of yours, as it did" \
    test "$(tidewm_bare | head -n 1)" = "tidewm -s ${up}timeout 5 tide-msg 'workspace number in; persist workspace in'; $fin -c $cfg/tide.conf"
# shellcheck disable=SC2016 # sh -c's own $1 to $3
check "and says why" sh -c 'env PATH="$1:/usr/bin:/bin" HOME="$2" XDG_CONFIG_HOME="$3" /bin/sh "$4" 2>&1 >/dev/null | grep -qF "no $3/tidewm/session.conf"' \
    sh "$tmp/tidewm-bin" "$tmp/tidewm-home" "$tmp/tidewm-config" "$tidewm_wrapper"
cp tidewm/session.conf "$cfg/"
check "tidewm runs session.conf" \
    test "$(tidewm_bare | head -n 1)" = "tidewm -s ${up}timeout 5 tide-msg 'workspace number in; persist workspace in'; $fin -c $cfg/session.conf"
: > "$cfg/config"
check "with a config of yours too" \
    test "$(tidewm_bare | head -n 1)" = "tidewm -s ${up}timeout 5 tide-msg 'workspace number in; persist workspace in'; $fin -c $cfg/session.conf"
check "which is tide's, yours, the settings pages' and the display arrangement, in that order, beside it" \
    test "$(grep '^include' tidewm/session.conf)" = "include tide.conf
include config
include tide-*.conf
include ~/.config/sway/outputs"
# shellcheck disable=SC2016 # sh -c's own $1
check "make install puts session.conf beside tide.conf" \
    sh -c 'make -n install XDG_CONFIG_HOME="$1" 2>/dev/null | grep -qF "tidewm/tide.conf tidewm/session.conf \"$1/tidewm/\""' sh "$tmp/xdg"
check "a -c given wins over it" \
    test "$(tidewm_start | head -n 1)" = "tidewm -s ${up}timeout 5 tide-msg 'workspace number in; persist workspace in'; $fin -c x"
# make install puts tide.conf where the wrapper looks: XDG_CONFIG_HOME's
# tidewm, else ~/.config's.
# shellcheck disable=SC2016 # sh -c's own $1
check "make install puts tide.conf in XDG_CONFIG_HOME's tidewm" \
    sh -c 'make -n install XDG_CONFIG_HOME="$1" 2>/dev/null | grep -qF "tidewm/session.conf \"$1/tidewm/\""' sh "$tmp/xdg"
# shellcheck disable=SC2016 # and here
check "and without it, in ~/.config's" \
    sh -c 'env -u XDG_CONFIG_HOME HOME="$1" make -n install 2>/dev/null | grep -qF "tidewm/session.conf \"$1/.config/tidewm/\""' sh "$tmp/home"
# shellcheck disable=SC2016 # sh -c's own $1
check "make install puts tidesway.conf in tidesway.d/tide.conf" \
    sh -c 'make -n install XDG_CONFIG_HOME="$1" 2>/dev/null | grep -qF "tidewm/tidesway.conf \"$1/tidewm/tidesway.d/tide.conf\""' sh "$tmp/xdg"
# A tide-msg that never answers would hold up the finalize after it, and
# uwsm ends a session that never says it's ready.
# The wrapper's 5 seconds, not the stub, end the wait: without them the whole
# start is cut off at 20 and never reaches the finalize.
mkfifo "$tmp/never"
tidewm_ran=$(timeout 20 env PATH="$tmp/tidewm-bin:/usr/bin:/bin" XDG_CONFIG_HOME="$tmp/tidewm-config" \
    FAKE_TIDEMSG_HANGS="$tmp/never" /bin/sh "$tidewm_wrapper" -c x 2>/dev/null)
check "the session finalizes within seconds even if going home hangs" \
    test "$(printf '%s\n' "$tidewm_ran" | tail -n 1)" = "uwsm finalize SWAYSOCK I3SOCK"
: > "$tmp/logged"
tidewm_start FAKE_UWSM_FAILS=1 >/dev/null
check "a failed finalize is logged" \
    grep -qxF -- "-t tide-tidewm -- uwsm finalize failed, so uwsm will end the session" "$tmp/logged"
check "the tidewm wrapper is executable" test -x "$tidewm_wrapper"
check "the tidewm wrapper parses as sh" sh -n "$tidewm_wrapper"
if command -v shellcheck >/dev/null 2>&1; then
    check "shellcheck passes on the wrappers and this test" \
        shellcheck -s sh "$wrapper" "$tidewm_wrapper" bin/tide-session session/session_test.sh
fi

# --- tide.service ---------------------------------------------------------
# uwsm escapes the compositor's ID for the unit name, as systemd-escape
# does, so tide-hyprland's target is wayland-session@tide\x2dhyprland.
target="wayland-session@$(printf '%s' "$session_id" | sed 's/-/\\x2d/g').target"
tidewm_target="wayland-session@$(printf '%s' "$tidewm_id" | sed 's/-/\\x2d/g').target"
check "the unit is wanted by each tide session's target, Hyprland's and tidewm's" \
    has_line "$unit" "WantedBy=$target $tidewm_target"
# Plasma reaches graphical-session.target too; that's how swaync leaked in.
check "the unit is never WantedBy= graphical-session.target" \
    lacks_line_matching "$unit" '^WantedBy=.*graphical-session\.target'
check "the unit is WantedBy= nothing else" \
    test "$(grep -c '^WantedBy=' "$unit")" -eq 1
# after_has UNIT TARGET: UNIT's After= names TARGET.
after_has() { grep "^After=" "$1" | grep -qF "$2"; }
check "the unit is ordered after its session target" \
    after_has "$unit" "$target"
check "the unit is ordered after the tidewm session's target" \
    after_has "$unit" "$tidewm_target"
check "the unit stops with the graphical session" \
    has_line "$unit" "PartOf=graphical-session.target"
check "ready means the shell said so" has_line "$unit" "Type=notify"
check "the shell's helpers may report ready" has_line "$unit" "NotifyAccess=all"
check "a shell that never gets ready fails in 15 s" \
    has_line "$unit" "TimeoutStartSec=15"
check "a bad setting isn't restarted" has_line "$unit" "RestartPreventExitStatus=78"
check "hypridle is wanted, not required" has_line "$unit" "Wants=hypridle.service"
check "hypridle is not required" lacks_line_matching "$unit" '^Requires=.*hypridle'
check "the shell starts after hypridle" has_line "$unit" "After=hypridle.service"
check "once the shell is up, it says if the session won't lock" \
    has_line "$unit" "ExecStartPost=-tide lock-check"
check "the shell is up before autostarted apps" \
    has_line "$unit" "Before=xdg-desktop-autostart.target"

# --- The hypridle drop-in -------------------------------------------------------
check "hypridle is started once it owns org.freedesktop.ScreenSaver" \
    has_line "$dropin" "Type=dbus"
check "the drop-in names the ScreenSaver bus name" \
    has_line "$dropin" "BusName=org.freedesktop.ScreenSaver"
check "a hypridle that never claims the name fails in 10 s" \
    has_line "$dropin" "TimeoutStartSec=10"
# The shell waits for hypridle's start job, which RestartMode=direct keeps
# running across every failed start, to the start limit: 80 s of timeouts.
# The job's own timeout ends the wait just after the first, and leaves
# hypridle restarting. It's a [Unit] setting, ignored anywhere else.
# section_value FILE SECTION KEY: the key's value in that section.
section_value() {
    awk -v section="[$2]" -v key="$3" '
        /^\[/ { in_section = ($0 == section) }
        in_section && index($0, key "=") == 1 { print substr($0, length(key) + 2) }
    ' "$1"
}
idle_job=$(section_value "$dropin" Unit JobRunningTimeoutSec)
idle_start_timeout=$(section_value "$dropin" Service TimeoutStartSec)
check "the shell's wait for a hypridle that keeps failing is bounded" test -n "$idle_job"
check "at more than one start's timeout, so a start that succeeds isn't cut short" \
    test "${idle_job:-0}" -gt "${idle_start_timeout:-0}"
check "and not much more, so the shell isn't held for a second start" \
    test "${idle_job:-99}" -le "$((${idle_start_timeout:-0} + 5))"
check "the shell's wait ends well before hypridle's start limit would end it" \
    test "$((${idle_job:-99} * 2))" -le "$(($(section_value "$dropin" Unit StartLimitBurst) * ${idle_start_timeout:-0}))"
check "the drop-in adds no [Install], so hypridle isn't enabled globally" \
    lacks_line_matching "$dropin" '^\[Install\]'
# The drop-in's condition, as systemd would run it ($$ is a literal $).
idle_condition=$(sed -n 's/^ExecCondition=\/bin\/sh -c //p' "$dropin" | sed "s/^'//; s/'\$//; s/\\$\\$/\\$/g")
idle_runs_in() { XDG_CURRENT_DESKTOP=$1 sh -c "$idle_condition"; }
idle_skips_in() { ! idle_runs_in "$1"; }
check "hypridle's condition is a sh -c script" test -n "$idle_condition"
check "hypridle runs in the tide session" idle_runs_in "tide:Hyprland"
check "hypridle runs in the tidewm session" idle_runs_in "tidewm:tide"
check "hypridle is skipped under Plasma, even when a package enabled it" idle_skips_in "KDE"
check "hypridle's unit is skipped in a plain Hyprland login, which runs its own" idle_skips_in "Hyprland"
check "hypridle is skipped where no desktop is set" idle_skips_in ""
# --- The hyprpolkitagent drop-in -------------------------------------------------
agentdropin=systemd/user/hyprpolkitagent.service.d/tide.conf
agent_condition=$(sed -n 's/^ExecCondition=\/bin\/sh -c //p' "$agentdropin" | sed "s/^'//; s/'\$//; s/\\$\\$/\\$/g")
agent_runs_in() { XDG_CURRENT_DESKTOP=$1 sh -c "$agent_condition"; }
agent_skips_in() { ! agent_runs_in "$1"; }
check "hyprpolkitagent's condition is a sh -c script" test -n "$agent_condition"
check "hyprpolkitagent's unit is skipped in the tide session, whose shell runs the agent" agent_skips_in "tide:Hyprland"
check "hyprpolkitagent's unit is skipped in the tidewm session" agent_skips_in "tidewm:tide"
check "hyprpolkitagent's unit still runs in a plain Hyprland login" agent_runs_in "Hyprland"
check "the agent drop-in adds no [Install]" lacks_line_matching "$agentdropin" '^\[Install\]'
check "make install installs the agent drop-in" \
    grep -q 'hyprpolkitagent.service.d/tide.conf' Makefile

# The drop-in's command, as systemd would run it, against a hypridle that
# says which config it was given, in a home with none of your own, one
# with a link to a config that's gone, and one with your own.
idle_start=$(sed -n 's/^ExecStart=\/bin\/sh -c //p' "$dropin" | sed "s/^'//; s/'\$//; s/\\$\\$/\\$/g")
mkdir -p "$tmp/idle-bin" "$tmp/idle-none/.config/hypr" "$tmp/idle-gone/.config/hypr" \
    "$tmp/idle-own/.config/hypr"
printf '#!/bin/sh\necho "$*"\n' > "$tmp/idle-bin/hypridle"
chmod +x "$tmp/idle-bin/hypridle"
ln -s "$tmp/idle-gone/gone.conf" "$tmp/idle-gone/.config/hypr/hypridle.conf"
: > "$tmp/idle-own/.config/hypr/hypridle.conf"
idle_config() { HOME="$tmp/$1" XDG_CONFIG_HOME='' PATH="$tmp/idle-bin:/usr/bin:/bin" sh -c "$idle_start"; }
check "the drop-in replaces the packaged command" has_line "$dropin" "ExecStart="
# A hypridle that keeps failing gives way to swayidle, which only locks.
check "a failed hypridle starts the idle fallback" has_line "$dropin" "OnFailure=tide-idle-fallback.service"
check "a hypridle crash the next start recovers from doesn't" has_line "$dropin" "RestartMode=direct"
# shellcheck disable=SC2016 # sh -c's own $1
check "a hypridle that times out at every start fails within the limit" \
    sh -c 'test "$(sed -n "s/^StartLimitBurst=//p" "$1")" -le "$(( $(sed -n "s/^StartLimitIntervalSec=//p" "$1") / 11 ))"' sh "$dropin"
check "the idle fallback is swayidle" grep -q '^ExecStart=swayidle -w ' "$idlefallback"
for event in "timeout 300" before-sleep lock; do
    check "swayidle locks on $event" \
        grep -qF "$event 'tide lock --now'" "$idlefallback"
done
check "the idle fallback stops with the session" has_line "$idlefallback" "PartOf=graphical-session.target"
check "and when hypridle runs again" has_line "$idlefallback" "Conflicts=hypridle.service"
check "nothing but hypridle's failure starts the idle fallback" \
    lacks_line_matching "$idlefallback" "^(\[Install\]|WantedBy=)"
check "the idle fallback says it took over" \
    grep -q '^ExecStartPost=.*notify-send --urgency=critical --app-name=tide "hypridle failed"' "$idlefallback"
# shellcheck disable=SC2016 # make's own $(...)
check "make install installs the idle fallback" \
    grep -q '^	install -m 644 .*systemd/user/tide-idle-fallback.service .*"$(SYSTEMD_USER_DIR)/"$' Makefile
check "without a hypridle config of your own, hypridle gets tide's" \
    test "$(idle_config idle-none)" = "--config $tmp/idle-none/.config/hypr/tide-hypridle.conf"
check "a link to a config that's gone gets tide's too" \
    test "$(idle_config idle-gone)" = "--config $tmp/idle-gone/.config/hypr/tide-hypridle.conf"
check "your own hypridle config wins" \
    test "$(idle_config idle-own)" = "--config $tmp/idle-own/.config/hypr/hypridle.conf"
# shellcheck disable=SC2016 # sh -c's own $1
check "make install puts tide's hypridle config beside the tide-idle.conf it sources" \
    sh -c 'env -u XDG_CONFIG_HOME HOME="$1" make -n install 2>/dev/null | grep -qF "hypr/hypridle.conf \"$1/.config/hypr/tide-hypridle.conf\""' sh "$tmp/home"
check "tide's hypridle config sources the Idle page's file beside itself" \
    grep -qx "source = tide-idle.conf" hypr/hypridle.conf

# --- The autostart allowlist -------------------------------------------------
# The drop-in's condition, as systemd would run it for a unit ($$ is a
# literal $, %n the unit's name), with this checkout's tide on PATH.
condition=$(sed -n 's/^ExecCondition=\/bin\/sh -c //p' "$autostart" | sed "s/^'//; s/'\$//; s/\\$\\$/\\$/g")
# condition_status DESKTOP UNIT: the condition's exit status; its stderr is
# kept in $tmp/condition.err for a failing check to show.
condition_status() {
    cmd=$(printf '%s\n' "$condition" | sed "s/%n/$(printf '%s' "$2" | sed 's/\\/\\\\/g')/g")
    env PATH="$PWD/bin:$PATH" XDG_CONFIG_HOME="${config_home:-$tmp/no-config}" XDG_CURRENT_DESKTOP="$1" \
        sh -c "$cmd" 2>"$tmp/condition.err"
    echo $?
}
# A skip is exactly 1; 255 would be a failed unit, which isn't a skip.
runs_in() { s=$(condition_status "$@"); test "$s" -eq 0 || { cat "$tmp/condition.err" >&2; false; }; }
skips_in() { s=$(condition_status "$@"); test "$s" -eq 1 || { echo "status $s: $(cat "$tmp/condition.err")" >&2; false; }; }
agent='app-polkit\x2dmate\x2dauthentication\x2dagent\x2d1@autostart.service'
check "the autostart condition is a sh -c script" test -n "$condition"
check "another desktop's agent is skipped in the tide session" skips_in "tide:Hyprland" "$agent"
check "another desktop's agent is skipped in the tidewm session" skips_in "tidewm:tide" "$agent"
check "another desktop's daemon is skipped in the tide session" \
    skips_in "tide:Hyprland" 'app-xfce4\x2dnotifyd@autostart.service'
# With no Quickshell shell answering (waybar's bar), nm-applet is the
# secret agent; with the shell's tide-agent, it's skipped (SPEC.md §5.6).
# A fake qs answers `ipc call agent status` with $FAKE_AGENT, or fails as
# qs does with no shell running.
mkdir -p "$tmp/shell-bin"
cat > "$tmp/shell-bin/qs" <<'FAKE'
#!/bin/sh
test -n "$FAKE_AGENT" || { echo "No running instances" >&2; exit 255; }
echo "$FAKE_AGENT"
FAKE
chmod +x "$tmp/shell-bin/qs"
path_saved=$PATH
PATH="$tmp/shell-bin:$PATH"
FAKE_AGENT=
export FAKE_AGENT
check "the network applet runs in the tide session when no shell's agent does" \
    runs_in "tide:Hyprland" 'app-nm\x2dapplet@autostart.service'
FAKE_AGENT=registered
check "the network applet is skipped in the tide session whose shell's tide-agent asks for passwords" \
    skips_in "tide:Hyprland" 'app-nm\x2dapplet@autostart.service'
unset FAKE_AGENT
PATH=$path_saved
check "the Bluetooth applet is skipped in the tide session, whose bar draws its icon" \
    skips_in "tide:Hyprland" 'app-blueman@autostart.service'
mkdir -p "$tmp/allow/tide"
echo blueman > "$tmp/allow/tide/autostart"
config_home=$tmp/allow
check "an applet on the user's allowlist runs in the tide session" \
    runs_in "tide:Hyprland" 'app-blueman@autostart.service'
config_home=
check "an app that isn't autostarted runs in the tide session" \
    runs_in "tide:Hyprland" 'app-org.kde.dolphin@1234.service'
check "another desktop's agent still runs under Plasma" runs_in "KDE" "$agent"
check "another desktop's agent still runs under MATE" runs_in "MATE" "$agent"
check "another desktop's agent still runs in a plain Hyprland login" runs_in "Hyprland" "$agent"
check "another desktop's agent still runs where no desktop is set" runs_in "" "$agent"

# Suppressing the legacy agents must not leave the session with none: the
# shell falls back to KDE's, always installed beside Plasma (SPEC.md §5.5).
agents=$(sed -n '/^default_agents="/,/^"/p' bin/tide-shell)
searches_for() { printf '%s\n' "$agents" | grep -q "/$1\$"; }
check "the shell falls back to KDE's polkit agent" \
    searches_for polkit-kde-authentication-agent-1
# Doctor finds the running agent by its process name, the first 15
# characters of the file name, so it must know every one the shell can start.
doctor_names=$(sed -n '/^agent_names="/,/"$/p' bin/tide-doctor | tr -d '"' | sed 's/^agent_names=//')
doctor_knows() { printf '%s\n' "$doctor_names" | grep -qxF -- "$(printf '%.15s' "$1")"; }
for path in $(printf '%s\n' "$agents" | grep '^ */'); do
    check "doctor recognizes the shell's agent $path" doctor_knows "${path##*/}"
done

# --- tide-lock.service ----------------------------------------------------------
# The lock (SPEC.md §10) runs the shell's lock.qml with the file watcher off,
# and only a crash restarts it: an unlock is a clean exit.
check "the lock runs tide-lock, which runs lock.qml from the installed shell" \
    has_line "$lock" "ExecStart=tide-lock"
check "the lock's file watcher is off" \
    has_line "$lock" "Environment=QS_DISABLE_FILE_WATCHER=1"
check "only a crash restarts the lock" \
    has_line "$lock" "Restart=on-failure"
# A lock that fails still locks the session, with hyprlock: at once for a
# lock that can't start, and once a crash loop's restarts run out.
check "a failed lock starts the fallback" \
    has_line "$lock" "OnFailure=tide-lock-fallback.service"
# contains TEXT PART: TEXT holds PART.
contains() {
    case $1 in *"$2"*) return 0 ;; esac
    return 1
}
# A shell that fails for good leaves a terminal saying why, not a session
# with nothing on it; three failed starts in two minutes is for good, so
# 15-second hangs can't restart forever under systemd's default limit.
check "a failed shell falls back to a terminal" \
    has_line "$unit" "OnFailure=tide-shell-fallback.service"
check "the shell gives up after three failed starts" \
    has_line "$unit" "StartLimitBurst=3"
check "in two minutes" has_line "$unit" "StartLimitIntervalSec=120"
check "and falls back only then, not for a failure a restart recovers from" \
    has_line "$unit" "RestartMode=direct"
check "the shell's fallback runs only in a tide session" \
    grep -q "^ExecCondition=.*:tide:" "$shellfallback"
check "the shell's fallback stops with the session" \
    has_line "$shellfallback" "PartOf=graphical-session.target"
check "make install installs the shell's fallback" \
    grep -qF "bin/tide-shell-fallback " Makefile
# The fallback opens the first terminal there is, running itself to show
# why; with none, it says what to do.
mkdir -p "$tmp/sf-foot" "$tmp/sf-none" "$tmp/sf-show"
printf '#!/bin/sh\necho "foot $*"\n' > "$tmp/sf-foot/foot"
printf '#!/bin/sh\necho "xterm $*"\n' > "$tmp/sf-foot/xterm"
chmod +x "$tmp/sf-foot/foot" "$tmp/sf-foot/xterm"
check "the shell's fallback opens the first terminal there is, showing why" \
    test "$(PATH="$tmp/sf-foot" /bin/sh bin/tide-shell-fallback 2>/dev/null)" = "foot bin/tide-shell-fallback --show"
sf_err=$(PATH="$tmp/sf-none" /bin/sh bin/tide-shell-fallback 2>&1)
sf_status=$?
check "with no terminal, the shell's fallback fails" test "$sf_status" -eq 1
check "and says what to do" \
    test -n "$(printf '%s\n' "$sf_err" | grep -F 'no terminal to open: install foot, or log out with Super+Shift+E')"
for cmd in systemctl journalctl; do
    printf '#!/bin/sh\necho "%s $*"\n' "$cmd" > "$tmp/sf-show/$cmd"
done
printf '#!/bin/sh\necho "shell $*"\n' > "$tmp/sf-show/stubshell"
chmod +x "$tmp/sf-show"/*
sf_shown=$(PATH="$tmp/sf-show" SHELL="$tmp/sf-show/stubshell" /bin/sh bin/tide-shell-fallback --show 2>&1)
check "the fallback's terminal says the shell didn't start" \
    contains "$sf_shown" "tide's shell didn't start"
check "and how to log out" contains "$sf_shown" "Super+Shift+E logs out"
check "it shows the shell's status" \
    contains "$sf_shown" "systemctl --user status tide.service"
check "and its log" contains "$sf_shown" "journalctl --user -u tide.service -b"
check "then leaves a shell to fix it from" \
    test "$(printf '%s\n' "$sf_shown" | tail -n 1)" = "shell -i"
# A bar meanwhile: waybar in a unit of its own, where it's installed. The
# stub systemd-run records its arguments and exits $FAKE_RUN_STATUS.
mkdir -p "$tmp/sf-bar"
ln -s "$tmp/sf-foot/foot" "$tmp/sf-bar/foot"
printf '#!/bin/sh\n' > "$tmp/sf-bar/waybar"
# shellcheck disable=SC2016 # the stub's own $* and ${...}
printf '#!/bin/sh\nprintf "%%s\\n" "$*" > "%s"\necho "run failed" >&2\nexit "${FAKE_RUN_STATUS:-0}"\n' "$tmp/sf-run" > "$tmp/sf-bar/systemd-run"
chmod +x "$tmp/sf-bar/waybar" "$tmp/sf-bar/systemd-run"
sf_err=$(PATH="$tmp/sf-bar" /bin/sh bin/tide-shell-fallback 2>&1 >/dev/null)
check "the fallback starts waybar in a unit of its own, which the shell's return stops" \
    test "$(cat "$tmp/sf-run")" = "--user --quiet --collect --unit=tide-bar-fallback --property=PartOf=graphical-session.target --property=Conflicts=tide.service --slice=session-graphical.slice tide-waybar"
check "and says waybar is the bar" contains "$sf_err" "waybar is the bar until the shell runs again"
check "and still opens the terminal" \
    test "$(PATH="$tmp/sf-bar" /bin/sh bin/tide-shell-fallback 2>/dev/null)" = "foot bin/tide-shell-fallback --show"
sf_err=$(FAKE_RUN_STATUS=1 PATH="$tmp/sf-bar" /bin/sh bin/tide-shell-fallback 2>&1 >/dev/null)
check "a waybar that can't start is reported" contains "$sf_err" "couldn't start waybar as the bar: run failed"
check "and the terminal still opens" \
    test "$(FAKE_RUN_STATUS=1 PATH="$tmp/sf-bar" /bin/sh bin/tide-shell-fallback 2>/dev/null)" = "foot bin/tide-shell-fallback --show"
sf_err=$(PATH="$tmp/sf-foot" /bin/sh bin/tide-shell-fallback 2>&1 >/dev/null)
check "without waybar, the fallback says there's no bar" contains "$sf_err" "no waybar, so there's no bar"
check "the shell's fallback parses as sh" sh -n bin/tide-shell-fallback
check "the shell's fallback is executable" test -x bin/tide-shell-fallback
check "a lock that can't start isn't restarted" \
    has_line "$lock" "RestartPreventExitStatus=78"
check "tide-lock exits with the status the unit doesn't restart" \
    has_line bin/tide-lock "EX_CONFIG=78"
check "a crash loop's restarts run out within 10 s" \
    has_line "$lock" "StartLimitIntervalSec=10"
check "and at the fifth start" has_line "$lock" "StartLimitBurst=5"
# A crash that's restarted mustn't also start hyprlock, which would race
# the restarted lock for the session.
check "a restarted lock skips the fallback" has_line "$lock" "RestartMode=direct"
# The fallback's command, as systemd would run it, against a hyprlock that
# says which config it was given: tide's without one of yours, or with a
# link to one that's gone, and yours when it's there.
lock_start=$(sed -n 's/^ExecStart=\/bin\/sh -c //p' "$lockfallback" | sed "s/^'//; s/'\$//; s/\\$\\$/\\$/g")
mkdir -p "$tmp/lock-bin" "$tmp/lock-none/.config/hypr" "$tmp/lock-gone/.config/hypr" \
    "$tmp/lock-own/.config/hypr"
printf '#!/bin/sh\necho "hyprlock $*"\n' > "$tmp/lock-bin/hyprlock"
chmod +x "$tmp/lock-bin/hyprlock"
ln -s "$tmp/lock-gone/gone.conf" "$tmp/lock-gone/.config/hypr/hyprlock.conf"
: > "$tmp/lock-own/.config/hypr/hyprlock.conf"
lock_config() { HOME="$tmp/$1" XDG_CONFIG_HOME='' PATH="$tmp/lock-bin:/usr/bin:/bin" sh -c "$lock_start"; }
check "the fallback is hyprlock, with your config" \
    test "$(lock_config lock-own)" = "hyprlock --config $tmp/lock-own/.config/hypr/hyprlock.conf"
check "without a hyprlock config of your own, the fallback gets tide's" \
    test "$(lock_config lock-none)" = "hyprlock --config $tmp/lock-none/.config/hypr/tide-hyprlock.conf"
check "a link to a hyprlock config that's gone gets tide's too" \
    test "$(lock_config lock-gone)" = "hyprlock --config $tmp/lock-gone/.config/hypr/tide-hyprlock.conf"
# Without hyprlock, the fallback is swaylock, which needs no config.
mkdir -p "$tmp/sway-bin"
printf '#!/bin/sh\necho "swaylock $*"\n' > "$tmp/sway-bin/swaylock"
chmod +x "$tmp/sway-bin/swaylock"
if PATH=/usr/bin:/bin command -v hyprlock >/dev/null 2>&1; then
    echo "session_test.sh: skipping the swaylock fallback: this machine has a hyprlock in /usr/bin" >&2
else
    check "without hyprlock, the fallback is swaylock" \
        test "$(HOME="$tmp/lock-none" XDG_CONFIG_HOME='' PATH="$tmp/sway-bin:/usr/bin:/bin" sh -c "$lock_start" 2>/dev/null)" = "swaylock "
    check "and the journal says so" \
        contains "$(HOME="$tmp/lock-none" XDG_CONFIG_HOME='' PATH="$tmp/sway-bin:/usr/bin:/bin" sh -c "$lock_start" 2>&1 >/dev/null)" "tide-lock-fallback: no hyprlock, so swaylock locks"
fi
# shellcheck disable=SC2016 # sh -c's own $1
check "make install puts tide's hyprlock config beside yours" \
    sh -c 'env -u XDG_CONFIG_HOME HOME="$1" make -n install 2>/dev/null | grep -qF "hypr/hyprlock.conf \"$1/.config/hypr/tide-hyprlock.conf\""' sh "$tmp/home"
check "tide's hyprlock config has a password field" grep -q "^input-field {" hypr/hyprlock.conf
check "and names the host" grep -qF "uname -n" hypr/hyprlock.conf
check "the fallback stops with the session" \
    has_line "$lockfallback" "PartOf=graphical-session.target"
check "a crashed fallback takes the lock back" has_line "$lockfallback" "Restart=on-failure"
check "nothing but the lock's failure starts the fallback" \
    lacks_line_matching "$lockfallback" "^(\[Install\]|WantedBy=)"
check "the fallback has no fallback of its own" \
    lacks_line_matching "$lockfallback" "^OnFailure="
# The fallback's notice, as systemd would run it, with a fake notify-send
# that records its arguments, one per line, and exits $FAKE_NOTIFY_STATUS.
fallback_notice=$(sed -n "s/^ExecStartPost=\/bin\/sh -c '\(.*\)'\$/\1/p" "$lockfallback")
mkdir -p "$tmp/notice-bin"
cat > "$tmp/notice-bin/notify-send" <<FAKE
#!/bin/sh
printf '%s\n' "\$@" > "$tmp/notice"
exit "\${FAKE_NOTIFY_STATUS:-0}"
FAKE
chmod +x "$tmp/notice-bin/notify-send"
notice_err=$(PATH="$tmp/notice-bin:$PATH" sh -c "$fallback_notice" 2>&1)
check "the fallback's notice runs: $notice_err" test "$?" -eq 0
check "the fallback says the lock fell back, and where to look" \
    test "$(cat "$tmp/notice")" = "$(printf '%s\n' --urgency=critical --app-name=tide "The tide lock failed" "hyprlock locked the session instead. Run tide doctor to see why.")"
notice_err=$(FAKE_NOTIFY_STATUS=1 PATH="$tmp/notice-bin:$PATH" sh -c "$fallback_notice" 2>&1)
check "a notice that fails never stops the fallback" test "$?" -eq 0
check "and is logged" test "$notice_err" = "tide-lock-fallback: notify-send failed, so only the journal says the lock fell back"
check "make install installs the fallback's unit" \
    grep -q 'systemd/user/tide-lock-fallback.service' Makefile
check "the lock's PAM service checks the password like a login" \
    has_line pam/tide-lock "auth include login"
check "the lock asks PAM for its own service" \
    grep -qF 'config: "tide-lock"' shell/lock.qml

# --- tide-clipboard.service -----------------------------------------------------
# The picker's history (SPEC.md §8.4): every copy through tide clipboard
# store, which skips a password manager's, capped at 200; the database
# private to you; stopped with the session, and only in tide's.
check "the history watches the clipboard through tide clipboard store" \
    has_line "$clipboard" "ExecStart=wl-paste --watch tide clipboard store --max-items 100"
check "the history's database is private" has_line "$clipboard" "UMask=0077"
check "the history stops with the session" has_line "$clipboard" "PartOf=graphical-session.target"
check "the history runs only in the tide sessions" \
    has_line "$clipboard" 'WantedBy=wayland-session@tide\x2dhyprland.target wayland-session@tide\x2dtidewm.target'
check "and is ordered after either one's target" \
    grep -qF 'After=wayland-session@tide\x2dhyprland.target wayland-session@tide\x2dtidewm.target ' "$clipboard"
# uwsm starts wayland-session@ID.target with the compositor's ID escaped
# for a unit name, as systemd-escape does: tide-tidewm is tide\x2dtidewm.
# A target named with a plain - is another unit, which nothing starts, so
# a unit wanted by it never starts with the session.
for id in tide-hyprland tide-tidewm; do
    escaped=$(systemd-escape "$id" 2>/dev/null || printf '%s' "$id" | sed 's/-/\\x2d/g')
    for unit in systemd/user/tide.service systemd/user/tide-clipboard.service systemd/user/tide-fcitx5.service systemd/user/tide-ssh-agent.service; do
        check "${unit##*/} is wanted by uwsm's own name for $id's target" \
            grep -qF "wayland-session@$escaped.target" "$unit"
    done
done
for unit in systemd/user/*.service; do
    check "${unit##*/} names no session target with a plain -, which uwsm never starts" \
        test -z "$(grep -E 'wayland-session(-pre|-xdg-autostart)?@tide-' "$unit")"
done

check "make install installs the history's unit" \
    grep -q 'systemd/user/tide-clipboard.service' Makefile

# --- tide-fcitx5.service --------------------------------------------------------
# Accents on a held letter (SPEC.md §8.6): fcitx5 in either tide session,
# never Plasma's, skipped where it isn't installed or TIDE_IME=0, and its
# variables in the manager's environment only while it runs.
check "the input method is fcitx5, replacing any already running, with no tray icon" \
    has_line "$fcitx5" "ExecStart=fcitx5 --replace --disable=notificationitem"
check "it's ready once it owns its bus name" has_line "$fcitx5" "BusName=org.fcitx.Fcitx5"
check "and is skipped where fcitx5 isn't installed" \
    has_line "$fcitx5" "ExecCondition=/bin/sh -c 'command -v fcitx5 >/dev/null'"
check "TIDE_IME=0 turns it off" has_line "$fcitx5" "ConditionEnvironment=!TIDE_IME=0"
check "apps started after it get the input method's variables" \
    has_line "$fcitx5" "ExecStartPost=systemctl --user set-environment QT_IM_MODULE=fcitx XMODIFIERS=@im=fcitx"
check "which go once it stops" \
    has_line "$fcitx5" "ExecStopPost=systemctl --user unset-environment QT_IM_MODULE XMODIFIERS"
check "it starts before autostarted apps" has_line "$fcitx5" "Before=xdg-desktop-autostart.target"
check "and each autostarted app's service waits for it and the SSH agent, not only their target" \
    has_line "$autostart" "After=tide-fcitx5.service tide-ssh-agent.service"
check "it stops with the session" has_line "$fcitx5" "PartOf=graphical-session.target"
check "it runs only in the tide sessions, not Plasma's" \
    has_line "$fcitx5" 'WantedBy=wayland-session@tide\x2dhyprland.target wayland-session@tide\x2dtidewm.target'
check "make install installs the input method's unit" \
    grep -q 'systemd/user/tide-fcitx5.service' Makefile

# --- tide-ssh-agent.service -----------------------------------------------------
# OpenSSH ssh-agent for tide sessions (SPEC.md §5.7): skipped where ssh-agent
# isn't installed, TIDE_SSH_AGENT=0, or an external live SSH_AUTH_SOCK exists.
check "the SSH agent runs tide-ssh-agent" has_line "$sshagent" "ExecStart=tide-ssh-agent"
check "it checks preconditions before starting" has_line "$sshagent" "ExecCondition=tide-ssh-agent --check"
check "TIDE_SSH_AGENT=0 turns it off" has_line "$sshagent" "ConditionEnvironment=!TIDE_SSH_AGENT=0"
check "it notifies readiness once the socket is live and keys preloaded" has_line "$sshagent" "Type=notify"
check "its socket and files are private" has_line "$sshagent" "UMask=0077"
check "it starts before autostarted apps" has_line "$sshagent" "Before=xdg-desktop-autostart.target"
check "it stops with the session" has_line "$sshagent" "PartOf=graphical-session.target"
check "it runs only in the tide sessions, not Plasma's" \
    has_line "$sshagent" 'WantedBy=wayland-session@tide\x2dhyprland.target wayland-session@tide\x2dtidewm.target'
check "make install installs the SSH agent's unit" \
    grep -q 'systemd/user/tide-ssh-agent.service' Makefile

# --- tide-lid-inhibit.service -------------------------------------------------
# The Power page's Lock and Do nothing (SPEC.md §16): logind's lid switch
# held while it runs, stopped with the session, and started only by the
# shell, never at login on its own.
check "the lid action holds logind's lid switch" \
    grep -q '^ExecStart=systemd-inhibit --what=handle-lid-switch .*--mode=block systemd-notify --ready --exec \\; sleep infinity$' "$lidinhibit"
check "the lid action counts as started only once the inhibitor is held" has_line "$lidinhibit" "Type=notify"
check "and takes the readiness systemd-inhibit's child sends" has_line "$lidinhibit" "NotifyAccess=all"
check "the lid action stops with the session" has_line "$lidinhibit" "PartOf=graphical-session.target"
check "nothing starts the lid action but the shell" lacks_line_matching "$lidinhibit" "^(\[Install\]|WantedBy=)"
check "make install installs the lid action's unit" \
    grep -q 'systemd/user/tide-lid-inhibit.service' Makefile

# --- tide-kde.service ----------------------------------------------------------
# tide's launcher on KDE Plasma (SPEC.md §8.5): kde.qml, resident, only in
# Plasma's session and never in tide's.
check "the launcher on Plasma runs kde.qml alone" \
    has_line "$kdelauncher" "ExecStart=qs -p %h/.config/quickshell/tide/kde.qml"
check "it starts with Plasma" has_line "$kdelauncher" "WantedBy=plasma-workspace.target"
check "and stops with it" has_line "$kdelauncher" "PartOf=plasma-workspace.target"
check "it is WantedBy= nothing else" test "$(grep -c '^WantedBy=' "$kdelauncher")" -eq 1
check "it runs only where Plasma's session says KDE" \
    has_line "$kdelauncher" "ConditionEnvironment=XDG_CURRENT_DESKTOP=KDE"
check "it never starts in tide's session" \
    lacks_line_matching "$kdelauncher" '(graphical-session|wayland-session@tide)'
check "make install installs it" grep -q 'systemd/user/tide-kde.service' Makefile

# --- A logout that doesn't hold up the next login ------------------------------
# graphical-session.target stays active until every unit ordered after it
# has stopped, and uwsm refuses to start a session while it's active. None
# of tide's units has anything to tidy up, so each is killed after a few
# seconds rather than systemd's 90, and a login straight after a logout
# finds the target gone.
for u in "$unit" "$lock" "$lockfallback" "$idlefallback" "$shellfallback" "$clipboard" "$fcitx5" "$sshagent" "$lidinhibit" "$dropin"; do
    stop=$(section_value "$u" Service TimeoutStopSec)
    check "$u is given a stop timeout" test -n "$stop"
    check "$u is killed within 10 s of a stop, so a logout isn't held up" test "${stop:-99}" -le 10
done
# Any unit added later that stops with the session is covered too.
for u in systemd/user/*.service; do
    grep -q '^PartOf=graphical-session.target$' "$u" || continue
    check "$u, which stops with the session, has a stop timeout" \
        test -n "$(section_value "$u" Service TimeoutStopSec)"
done

# --- systemd-analyze verify ---------------------------------------------------
# Resolves the units as systemd would. tide-shell and hypridle aren't
# installed here, so the copies point ExecStart at a stub; everything else is
# as shipped.
if command -v systemd-analyze >/dev/null 2>&1; then
    mkdir -p "$tmp/run" "$tmp/units/hypridle.service.d"
    chmod 700 "$tmp/run"
    printf '#!/bin/sh\n' > "$tmp/stub"
    chmod +x "$tmp/stub"
    sed -e "s|^ExecStart=tide-shell\$|ExecStart=$tmp/stub|" \
        -e "s|^ExecStartPost=-tide lock-check\$|ExecStartPost=-$tmp/stub|" "$unit" > "$tmp/units/tide.service"
    # A stand-in for the packaged hypridle.service, with the drop-in on top.
    printf '[Unit]\nDescription=hypridle\n[Service]\nExecStart=%s\n' "$tmp/stub" \
        > "$tmp/units/hypridle.service"
    cp "$dropin" "$tmp/units/hypridle.service.d/"
    # A stand-in for a generated autostart unit, under the prefix drop-in.
    agent_unit='app-polkit\x2dmate\x2dauthentication\x2dagent\x2d1@autostart.service'
    mkdir -p "$tmp/units/app-.service.d"
    printf '[Unit]\nDescription=agent\n[Service]\nExecStart=%s\n' "$tmp/stub" \
        > "$tmp/units/$agent_unit"
    cp "$autostart" "$tmp/units/app-.service.d/"
    sed "s|^ExecStart=tide-lock\$|ExecStart=$tmp/stub|" "$lock" > "$tmp/units/tide-lock.service"
    sed "s|^ExecStart=/bin/sh -c .*hyprlock.*\$|ExecStart=$tmp/stub|" "$lockfallback" > "$tmp/units/tide-lock-fallback.service"
    sed "s|^ExecStart=tide-shell-fallback\$|ExecStart=$tmp/stub|" "$shellfallback" > "$tmp/units/tide-shell-fallback.service"
    sed "s|^ExecStart=wl-paste .*\$|ExecStart=$tmp/stub|" "$clipboard" > "$tmp/units/tide-clipboard.service"
    sed "s|^ExecStart=qs .*\$|ExecStart=$tmp/stub|" "$kdelauncher" > "$tmp/units/tide-kde.service"
    sed "s|^ExecStart=fcitx5 .*\$|ExecStart=$tmp/stub|" "$fcitx5" > "$tmp/units/tide-fcitx5.service"
    sed -e "s|^ExecCondition=tide-ssh-agent --check\$|ExecCondition=$tmp/stub|" \
        -e "s|^ExecStart=tide-ssh-agent\$|ExecStart=$tmp/stub|" "$sshagent" > "$tmp/units/tide-ssh-agent.service"
    for u in tide.service tide-lock.service tide-lock-fallback.service tide-shell-fallback.service tide-clipboard.service tide-kde.service tide-fcitx5.service tide-ssh-agent.service hypridle.service "$agent_unit"; do
        out=$(cd "$tmp/units" && XDG_RUNTIME_DIR="$tmp/run" \
            systemd-analyze verify --user --man=no "$u" 2>&1)
        status=$?
        check "systemd-analyze verify $u exits 0: $out" test "$status" -eq 0
        # The system bus doesn't exist in a container; nothing else may print.
        out=$(printf '%s\n' "$out" | grep -v '^Failed to connect to system bus')
        check "systemd-analyze verify $u prints nothing: $out" test -z "$out"
    done
else
    echo "SKIP: systemd-analyze verify (not installed)"
fi

# --- Portals --------------------------------------------------------------------
check "the portal config names hyprland then gtk" \
    has_line "$portals" "default=hyprland;gtk"
check "the portal config never picks kde, gnome or wlr" \
    lacks_line_matching "$portals" '^[^#]*(kde|gnome|wlr)'
check "tidewm's portal config names wlr then gtk" \
    has_line "$tidewm_portals" "default=wlr;gtk"
check "tidewm's portal config never picks hyprland, kde or gnome" \
    lacks_line_matching "$tidewm_portals" '^[^#]*(hyprland|kde|gnome)'

# --- make install / install-session ----------------------------------------------
home="$tmp/home"
# An upgrade removes the per-agent drop-ins earlier versions installed, but
# nothing else beside them.
old_dropin="$home/.config/systemd/user/app-polkit\x2dmate\x2dauthentication\x2dagent\x2d1@autostart.service.d"
old_kept="$home/.config/systemd/user/app-xfce\x2dpolkit@autostart.service.d"
old_custom="$home/.config/systemd/user/app-custom\x2dagent@autostart.service.d"
not_ours="$home/.config/systemd/user/app-other@autostart.service.d"
mkdir -p "$old_dropin" "$old_kept" "$old_custom" "$not_ours"
git show "$(git rev-list -1 HEAD -- systemd/user/not-in-quickspace.conf)^:systemd/user/not-in-quickspace.conf" \
    > "$tmp/old-dropin.conf" 2>/dev/null \
    || printf "# A drop-in for another desktop's autostarted polkit agent: it skips the agent\n[Service]\n" > "$tmp/old-dropin.conf"
for d in "$old_dropin" "$old_kept" "$old_custom"; do cp "$tmp/old-dropin.conf" "$d/quickspace.conf"; done
touch "$old_kept/mine.conf"
printf '[Service]\nEnvironment=MINE=1\n' > "$not_ours/quickspace.conf"
# An install from before the rename from quickspace (2026-10-03) left its
# files behind, as they shipped (651d5ec's drop-in, e36846f's unit, enabled).
# The hypridle drop-in skipped hypridle in tide, so nothing locked.
units="$home/.config/systemd/user"
mkdir -p "$units/hypridle.service.d" "$units/app-.service.d" \
    "$units/wayland-session@quickspace-hyprland.target.wants" "$home/.config/xdg-desktop-portal"
cat > "$units/hypridle.service.d/quickspace.conf" <<'EOF'
# hypridle counts as started only once it owns org.freedesktop.ScreenSaver:
# Chrome uses the D-Bus inhibitor only if that name is already owned, so an
# app started earlier would silently lose its inhibits (SPEC.md §5.4).
[Service]
ExecCondition=/bin/sh -c 'case ":$${XDG_CURRENT_DESKTOP}:" in *:quickspace:*) ;; *) exit 1 ;; esac'
Type=dbus
BusName=org.freedesktop.ScreenSaver
TimeoutStartSec=10
EOF
cat > "$units/app-.service.d/quickspace-autostart.conf" <<'EOF'
# XDG autostart is an allowlist in quickspace (SPEC.md §5.4). systemd's
[Service]
ExecCondition=/bin/sh -c 'case ":$${XDG_CURRENT_DESKTOP}:%n" in *:quickspace:*@autostart.service) quickspace autostart-allowed "%n"; s=$$?; test "$$s" -le 1 && exit "$$s"; echo "quickspace autostart-allowed failed ($$s) for %n" >&2; exit 255 ;; esac'
EOF
printf '# The quickspace shell: bar, launcher, notifications, tray watcher and polkit\n[Service]\nExecStart=quickspace-shell\n' \
    > "$units/quickspace.service"
ln -s ../quickspace.service "$units/wayland-session@quickspace-hyprland.target.wants/quickspace.service"
printf '# Portal backends for XDG_CURRENT_DESKTOP=quickspace:Hyprland. xdg-desktop-portal\n[preferred]\ndefault=hyprland;gtk\n' \
    > "$home/.config/xdg-desktop-portal/quickspace-portals.conf"
# A drop-in of yours that happens to share the name stays.
mine_dir="$tmp/mine-units"
mkdir -p "$mine_dir/hypridle.service.d"
printf '[Service]\nEnvironment=MINE=1\n' > "$mine_dir/hypridle.service.d/quickspace.conf"
# The fake HOME would send Go to an empty module cache, and so the network.
if make -s install HOME="$home" GOMODCACHE="$(go env GOMODCACHE)" GOCACHE="$(go env GOCACHE)" \
    >"$tmp/install.log" 2>&1; then
    for f in .config/hypr/tide/layout.lua \
             .config/hypr/tide/geometry.lua \
             .config/hypr/tide/direction.lua \
             .config/hypr/tide/span.lua \
             .config/hypr/tide/focus.lua \
             .config/hypr/tide/pinned.lua \
             .config/systemd/user/tide.service \
             .config/systemd/user/tide-ssh-agent.service \
             .config/systemd/user/tide-lock.service \
             .config/systemd/user/tide-lock-fallback.service \
             .config/systemd/user/tide-shell-fallback.service \
             .config/quickshell/tide/lock.qml \
             .config/quickshell/tide/LockSurface.qml \
             .config/quickshell/tide/LockFace.qml \
             .config/quickshell/tide/SshPrompt.qml \
             .config/quickshell/tide/lib/sshprompt.mjs \
             .config/quickshell/tide/greeter.qml \
             .config/quickshell/tide/lib/greeter.mjs \
             .config/quickshell/tide/lib/lock.mjs \
             .config/systemd/user/hypridle.service.d/tide.conf \
             .config/xdg-desktop-portal/tide-portals.conf \
             .config/xdg-desktop-portal/tidewm-portals.conf \
             .config/systemd/user/app-.service.d/tide-autostart.conf \
             .config/quickshell/tide/icons/cpu-symbolic.svg \
             .config/quickshell/tide/icons/memory-symbolic.svg; do
        check "make install puts $f in place" test -f "$home/$f"
    done
    check "make install removes an old per-agent drop-in and its directory" test ! -e "$old_dropin"
    check "make install removes our old drop-in beside a file of yours" test ! -e "$old_kept/quickspace.conf"
    check "make install keeps your own drop-in" test -f "$old_kept/mine.conf"
    check "make install removes an old drop-in installed under a custom POLKIT_AUTOSTART" test ! -e "$old_custom"
    check "make install keeps a quickspace.conf it didn't write" test -f "$not_ours/quickspace.conf"
    check "make install removes quickspace's hypridle drop-in, which skipped hypridle in tide" \
        test ! -e "$units/hypridle.service.d/quickspace.conf"
    check "make install removes quickspace's autostart drop-in" \
        test ! -e "$units/app-.service.d/quickspace-autostart.conf"
    check "make install removes quickspace's shell unit" test ! -e "$units/quickspace.service"
    check "and its enablement" test ! -e "$units/wayland-session@quickspace-hyprland.target.wants"
    check "make install removes quickspace's portal config" \
        test ! -e "$home/.config/xdg-desktop-portal/quickspace-portals.conf"
    check "make install says what it removed" \
        grep -qF "make install: removed $units/hypridle.service.d/quickspace.conf, left from quickspace" "$tmp/install.log"
    # What the lock rests on: hypridle answers logind's Lock. systemd runs
    # every ExecCondition in its drop-ins, so each must pass in tide, and
    # fail elsewhere (Plasma keeps the ScreenSaver name).
    conds=$(sed -n 's/^ExecCondition=//p' "$units"/hypridle.service.d/*.conf | sed 's/\$\$/$/g')
    check "hypridle has an ExecCondition" test -n "$conds"
    # Each ExecCondition is `/bin/sh -c '...'`; strip the quotes for sh -c.
    conds=$(printf '%s\n' "$conds" | sed "s/^\/bin\/sh -c '\(.*\)'\$/\1/")
    hypridle_runs() {
        printf '%s\n' "$conds" | while IFS= read -r c; do
            XDG_CURRENT_DESKTOP=$1 sh -c "$c" || exit 1
        done
    }
    check "after make install over a quickspace install, hypridle runs in tide" hypridle_runs tide:Hyprland
    check "and not under Plasma" not hypridle_runs KDE
    # Run as an upgrade would, over a drop-in of yours by the same name.
    if make -s install HOME="$home" SYSTEMD_USER_DIR="$mine_dir" GOMODCACHE="$(go env GOMODCACHE)" GOCACHE="$(go env GOCACHE)" \
        >"$tmp/install-mine.log" 2>&1; then
        check "make install keeps a hypridle quickspace.conf it didn't write" \
            test -f "$mine_dir/hypridle.service.d/quickspace.conf"
    else
        fail "make install over your own drop-in: $(cat "$tmp/install-mine.log")"
    fi
else
    fail "make install: $(cat "$tmp/install.log")"
fi
if make -s install-session DESTDIR="$tmp/root" PREFIX=/usr >"$tmp/session.log" 2>&1; then
    check "make install-session installs the wrapper" \
        test -x "$tmp/root/usr/bin/tide-hyprland"
    check "make install-session installs the tidewm session's wrapper" \
        test -x "$tmp/root/usr/bin/tide-tidewm"
    check "make install-session installs the tide command" \
        test -x "$tmp/root/usr/bin/tide"
    check "make install-session installs tide-grant" \
        test -x "$tmp/root/usr/bin/tide-grant"
    check "make install-session installs tide-msg, tidewm's IPC client" \
        test -x "$tmp/root/usr/bin/tide-msg"
    check "make install-session installs tide-tabs, the browser tabs' host" \
        test -x "$tmp/root/usr/bin/tide-tabs"
    check "make install-session installs tide-pick, the wallpaper's file chooser" \
        test -x "$tmp/root/usr/bin/tide-pick"
    check "make install-session installs tide-ssh-agent" \
        test -x "$tmp/root/usr/bin/tide-ssh-agent"
    check "make install-session installs tide-ssh-askpass" \
        test -x "$tmp/root/usr/bin/tide-ssh-askpass"
    check "make install-session installs the unit's shell" \
        test -x "$tmp/root/usr/bin/tide-shell"
    check "make install-session installs what the lock's unit runs" \
        test -x "$tmp/root/usr/bin/tide-lock"
    check "make install-session installs the session entry" \
        test -f "$tmp/root/usr/share/wayland-sessions/tide.desktop"
    check "make install-session installs the tidewm session's entry" \
        test -f "$tmp/root/usr/share/wayland-sessions/tide-tidewm.desktop"
    check "make install-session installs the lock's PAM service in /etc/pam.d" \
        test -f "$tmp/root/etc/pam.d/tide-lock"
    check "make install-session installs the greeter's command" \
        test -x "$tmp/root/usr/bin/tide-greeter"
    for f in share/tide/greeter/hyprland.lua \
             share/tide/greeter/greetd.toml \
             share/tide/shell/greeter.qml \
             share/tide/shell/LockFace.qml \
             share/tide/shell/lib/greeter.mjs \
             share/tide/shell/lib/lock.mjs; do
        check "make install-session puts the greeter's $f in place" test -f "$tmp/root/usr/$f"
    done
    # The installed command finds the config and the QML beside it.
    mkdir -p "$tmp/greeter-stubs"
    printf '#!/bin/sh\nexit 1\n' > "$tmp/greeter-stubs/busctl"
    cat > "$tmp/greeter-stubs/Hyprland" <<EOF
#!/bin/sh
printf '%s\n' "\$2" "\$TIDE_GREETER_QML" > "$tmp/greeter-ran"
EOF
    # The greeter won't start Hyprland without a qs to run in it.
    printf '#!/bin/sh\n' > "$tmp/greeter-stubs/qs"
    chmod +x "$tmp/greeter-stubs/busctl" "$tmp/greeter-stubs/Hyprland" "$tmp/greeter-stubs/qs"
    # busctl failing makes it warn, so what it says is kept for a failure.
    if PATH="$tmp/greeter-stubs:$PATH" "$tmp/root/usr/bin/tide-greeter" 2>"$tmp/greeter.err"; then
        pass
    else
        fail "the installed tide-greeter exited $?: $(cat "$tmp/greeter.err")"
    fi
    check "the installed tide-greeter runs Hyprland with the installed config and QML" \
        test "$(cat "$tmp/greeter-ran" 2>/dev/null)" = "$tmp/root/usr/bin/../share/tide/greeter/hyprland.lua
$tmp/root/usr/bin/../share/tide/shell/greeter.qml"
else
    fail "make install-session: $(cat "$tmp/session.log")"
fi

printf 'session_test.sh: %d passed, %d failed\n' "$passes" "$failures"
test "$failures" -eq 0
