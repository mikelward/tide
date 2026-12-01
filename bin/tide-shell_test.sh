#!/bin/sh
#
# Tests for bin/tide-shell, with a fake theme daemon, polkit agent,
# busctl and systemd-notify. A name's owner is described by a file of that
# name in $FAKE_OWNED, which the fake theme daemon fills with the owner's
# unit ($FAKE_UNIT, tide.service by default).

cd "$(dirname "$0")/.." || exit 1
shell=$PWD/bin/tide-shell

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
not_contains() { ! contains "$@"; }

tmp=$(mktemp -d) || exit 1
# The long-lived fakes record their pids here, to be stopped after each run.
cleanup() {
    if test -s "$tmp/pids"; then
        # shellcheck disable=SC2046  # one pid per line
        kill $(cat "$tmp/pids") 2>/dev/null # a fake may have exited already
    fi
    : > "$tmp/pids"
}
trap 'cleanup; rm -rf "$tmp"' EXIT
fake=$tmp/bin
mkdir "$fake"

cat > "$fake/busctl" <<'FAKE'
#!/bin/sh
# busctl --user status NAME
test -e "$FAKE_OWNED/$3" || { echo "Failed to get credentials: No such device or address" >&2; exit 1; }
printf 'PID=1\nComm=fake\nUserUnit=%s\n' "$(cat "$FAKE_OWNED/$3")"
FAKE
# sleep fails for the delay in $FAKE_SLEEP_FAILS and is the real one
# otherwise. It records who ran it in $FAKE_SLEEPERS, when that's the shell
# or a loop of its own, none of which may outlive it: not a fake that
# stays up (sleep 600), nor whatever adopts a sleep whose shell has gone
# (no cmdline to read, or another's).
cat > "$fake/sleep" <<FAKE
#!/bin/sh
if test "\$1" != 600 && grep -q bin/tide-shell "/proc/\$PPID/cmdline" 2>/dev/null; then echo "\$PPID" >> "\$FAKE_SLEEPERS"; fi
if test -n "\$FAKE_SLEEP_FAILS" && test "\$1" = "\$FAKE_SLEEP_FAILS"; then
    echo "sleep: broken" >&2
    exit 1
fi
exec $(command -v sleep) "\$@"
FAKE
# With $FAKE_READY_SAYS it says ready on stderr too, for $stop_on. With
# $FAKE_READY_CLAIMS, that name gets its owner only then: a server that's
# late.
cat > "$fake/systemd-notify" <<'FAKE'
#!/bin/sh
printf 'systemd-notify %s\n' "$*" >> "$FAKE_LOG"
if test -n "$FAKE_READY_SAYS" && test "$*" = --ready; then
    echo "fake ready" >&2
fi
if test -n "$FAKE_READY_CLAIMS" && test "$*" = --ready; then
    echo "${FAKE_UNIT:-tide.service}" > "$FAKE_OWNED/$FAKE_READY_CLAIMS"
fi
exit "${FAKE_NOTIFY_STATUS:-0}"
FAKE
# ps lists the processes it's asked for: its arguments go to the log, and
# it prints two, or fails with $FAKE_PS_ERR.
cat > "$fake/ps" <<'FAKE'
#!/bin/sh
printf 'ps %s\n' "$*" >> "$FAKE_LOG"
if test -n "$FAKE_PS_ERR"; then
    echo "$FAKE_PS_ERR" >&2
    exit 1
fi
printf '   41       00:12 gsettings get org.gnome.desktop.interface color-scheme\n'
printf '   42    01:02:03 swaync --style style.css\n'
FAKE
# Claims the names in $FAKE_NAMES, then exits, which ends the shell's wait;
# with $FAKE_DAEMON_STAYS it stays up until the test kills it.
cat > "$tmp/theme-daemon" <<'FAKE'
#!/bin/sh
printf 'theme-daemon bar=%s\n' "$TIDE_BAR" >> "$FAKE_LOG"
for n in $FAKE_NAMES; do echo "${FAKE_UNIT:-tide.service}" > "$FAKE_OWNED/$n"; done
# With $FAKE_UNIT_OF_NOTIFICATIONS, a process in that unit holds that name.
if test -n "$FAKE_UNIT_OF_NOTIFICATIONS"; then
    echo "$FAKE_UNIT_OF_NOTIFICATIONS" > "$FAKE_OWNED/org.freedesktop.Notifications"
fi
if test -n "$FAKE_DAEMON_STAYS"; then
    echo $$ >> "$FAKE_PIDS"
    exec sleep 600 >/dev/null 2>&1
fi
# With $FAKE_DAEMON_UNTIL it stays until a fake writes that FIFO.
if test -n "$FAKE_DAEMON_UNTIL"; then
    read -r _ < "$FAKE_DAEMON_UNTIL"
fi
exit "${FAKE_DAEMON_EXIT:-0}"
FAKE
# Stays up until the test kills it, or exits at once with $FAKE_AGENT_EXIT,
# the first time only with $FAKE_AGENT_EXIT_ONCE; started again after that,
# it says so on stderr. With $FAKE_AGENT_PIDFILE it records its pid there,
# where the test's cleanup won't kill it, and says it's running, in a
# session of its own, where the kill after each run won't reach it either.
cat > "$tmp/agent" <<'FAKE'
#!/bin/sh
printf 'agent\n' >> "$FAKE_LOG"
if test -n "$FAKE_AGENT_PIDFILE"; then
    echo $$ > "$FAKE_AGENT_PIDFILE"
    echo "fake agent running" >&2
    exec setsid sleep 600 >/dev/null 2>&1
fi
if test -n "$FAKE_AGENT_EXIT_ONCE" && test -e "$FAKE_OWNED/agent-ran"; then
    echo "fake agent started again" >&2
elif test -n "$FAKE_AGENT_EXIT"; then
    : > "$FAKE_OWNED/agent-ran"
    exit "$FAKE_AGENT_EXIT"
fi
echo $$ >> "$FAKE_PIDS"
exec sleep 600 >/dev/null 2>&1
FAKE
# swww-daemon stays up and starts answering at once; swww answers `query`
# once the daemon is up (never, printing $FAKE_QUERY_ERR, if that's set)
# and logs `img`, failing it with $FAKE_IMG_FAILS.
# They're in their own directory so a run can leave them off the PATH.
swww=$tmp/swww-bin
mkdir "$swww"
# With $FAKE_SWWW_UNRECORDED, swww-daemon records its pid there instead,
# where the test's cleanup doesn't look, as it would miss one still on its
# way up.
cat > "$swww/swww-daemon" <<'FAKE'
#!/bin/sh
: > "$FAKE_OWNED/swww-up"
if test -n "$FAKE_SWWW_UNRECORDED"; then
    echo $$ > "$FAKE_SWWW_UNRECORDED"
else
    echo $$ >> "$FAKE_PIDS"
fi
exec sleep 600 >/dev/null 2>&1
FAKE
cat > "$swww/swww" <<'FAKE'
#!/bin/sh
case "$1" in
    query)
        if test -n "$FAKE_QUERY_ERR"; then
            echo "$FAKE_QUERY_ERR" >&2
            exit 1
        fi
        test -e "$FAKE_OWNED/swww-up"
        ;;
    img)
        printf 'swww img %s\n' "$2" >> "$FAKE_LOG"
        test -z "$FAKE_IMG_FAILS"
        ;;
esac
FAKE
# swaybg logs its arguments and stays up; it's in its own directory too.
swaybg=$tmp/swaybg-bin
mkdir "$swaybg"
cat > "$swaybg/swaybg" <<'FAKE'
#!/bin/sh
printf 'swaybg %s\n' "$*" >> "$FAKE_LOG"
echo $$ >> "$FAKE_PIDS"
exec sleep 600 >/dev/null 2>&1
FAKE
# qs claims the tray watcher and stays up, or exits with $FAKE_QS_EXIT; it's
# in its own directory so a run can leave it off the PATH. Its --version is
# 0.3.1's, or prints $FAKE_QS_VERSION and exits $FAKE_QS_VERSION_STATUS.
qs=$tmp/qs-bin
mkdir "$qs"
cat > "$qs/qs" <<'FAKE'
#!/bin/sh
if test "$*" = --version; then
    printf '%s\n' "${FAKE_QS_VERSION:-Quickshell 0.3.1 (revision 1a4716c, distributed by test)}"
    exit "${FAKE_QS_VERSION_STATUS:-0}"
fi
printf 'qs %s\n' "$*" >> "$FAKE_LOG"
printf 'qs TIDE_WALLPAPER=%s\n' "${TIDE_WALLPAPER-}" >> "$FAKE_LOG"
if test -n "$FAKE_QS_EXIT"; then
    # Lets a waiting theme daemon go too, so nothing outlives the run.
    if test -n "$FAKE_DAEMON_UNTIL"; then
        echo done > "$FAKE_DAEMON_UNTIL"
    fi
    exit "$FAKE_QS_EXIT"
fi
echo "${FAKE_UNIT:-tide.service}" > "$FAKE_OWNED/org.kde.StatusNotifierWatcher"
if test "$TIDE_NOTIFICATIONS" = 1; then
    echo "${FAKE_UNIT:-tide.service}" > "$FAKE_OWNED/org.freedesktop.Notifications"
fi
echo $$ >> "$FAKE_PIDS"
exec sleep 600 >/dev/null 2>&1
FAKE
# swaync and waybar, which tide-shell starts itself without a theme
# daemon, claim their names and stay up; each is in its own directory.
for d in swaync=org.freedesktop.Notifications waybar=org.kde.StatusNotifierWatcher; do
    mkdir "$tmp/${d%%=*}-bin"
    cat > "$tmp/${d%%=*}-bin/${d%%=*}" <<FAKE
#!/bin/sh
printf '%s\n' "${d%%=*}" >> "\$FAKE_LOG"
echo "\${FAKE_UNIT:-tide.service}" > "\$FAKE_OWNED/${d#*=}"
echo \$\$ >> "\$FAKE_PIDS"
exec sleep 600 >/dev/null 2>&1
FAKE
    chmod +x "$tmp/${d%%=*}-bin/${d%%=*}"
done
swaync=$tmp/swaync-bin
waybar=$tmp/waybar-bin
# notify-send logs its arguments, or fails with $FAKE_NOTIFY_SEND_ERR; it's in
# its own directory so a run can leave it off the PATH.
notify=$tmp/notify-bin
mkdir "$notify"
cat > "$notify/notify-send" <<'FAKE'
#!/bin/sh
if test -n "$FAKE_NOTIFY_SEND_ERR"; then
    echo "$FAKE_NOTIFY_SEND_ERR" >&2
    exit 1
fi
printf 'notify-send' >> "$FAKE_LOG"
printf ' [%s]' "$@" >> "$FAKE_LOG"
printf '\n' >> "$FAKE_LOG"
FAKE
mkdir -p "$tmp/config/quickshell/tide"
: > "$tmp/config/quickshell/tide/shell.qml"
cat > "$tmp/input-setup" <<'FAKE'
#!/bin/sh
printf 'input-setup\n' >> "$FAKE_LOG"
exit "${FAKE_INPUT_STATUS:-0}"
FAKE
cat > "$tmp/input-watch" <<'FAKE'
#!/bin/sh
printf 'input-watch\n' >> "$FAKE_LOG"
FAKE
: > "$tmp/wallpaper.jpg"
chmod +x "$fake"/* "$swww"/* "$swaybg"/* "$qs"/* "$notify"/* "$tmp/theme-daemon" "$tmp/agent" "$tmp/input-setup" "$tmp/input-watch"

both="org.freedesktop.Notifications org.kde.StatusNotifierWatcher"
tray=org.kde.StatusNotifierWatcher

# run ENV...: runs the shell with the fakes. swaync is on the PATH, as the
# theme daemon needs it to be, though only the shell without one runs it. With $stop_on set, the fakes are
# stopped as soon as the shell prints a line containing it, which ends a
# shell that would otherwise run for the session.
#
# The shell leads a session of its own, as it runs in a cgroup of its own in
# tide.service, and whatever is left in it once the shell exits is killed,
# as stopping the unit would. Stopping the fakes by their pids alone missed
# one that hadn't recorded its pid yet: a daemon the shell started just as
# it exited (the wallpaper's, when qs exits at once) held the pipe below
# open, and the test hung.
stop_on=
run() {
    rm -rf "$tmp/owned"
    mkdir "$tmp/owned"
    : > "$tmp/log"
    : > "$tmp/sleepers"
    : > "$tmp/outlived"
    # stderr goes through a pipe, so `cat` finishes only once every writer
    # has: the shell, and the agent's watcher once cleanup stops the agent.
    # The long-lived fakes drop the pipe, so they can't hold it open.
    {
        # shellcheck disable=SC2016  # the session's own sh expands them
        env PATH="$fake:$swaync:$swww:$PATH" TIDE_BAR=waybar XDG_CONFIG_HOME="$tmp/config" FAKE_OWNED="$tmp/owned" FAKE_LOG="$tmp/log" FAKE_PIDS="$tmp/pids" FAKE_SLEEPERS="$tmp/sleepers" \
            TIDE_THEME_DAEMON="$tmp/theme-daemon" TIDE_POLKIT_AGENT="$tmp/agent" \
            TIDE_WALLPAPER="$tmp/wallpaper.jpg" TIDE_INPUT_SETUP="$tmp/input-setup" TIDE_INPUT_WATCH="$tmp/input-watch" \
            TIDE_SHELL_WAIT=1 "$@" setsid -w sh -c 'echo $$ > "$1"; exec sh "$2"' sh "$tmp/session" "$shell" 2>&1 >/dev/null
        echo $? > "$tmp/status"
        # The shell has exited, so every loop of its own that slept must
        # have too: its exit stops them and waits.
        sort -u "$tmp/sleepers" | while read -r pid; do
            # kill fails for one that's gone, which is the answer wanted.
            if kill -0 "$pid" 2>/dev/null; then echo "$pid" >> "$tmp/outlived"; fi
        done
        cleanup
        # Mostly nothing is left, and kill fails for that; it's a failure
        # only if pgrep still finds something in the group (exit 0), or
        # can't look (over 1). Its message is localized, so it isn't read.
        session=$(cat "$tmp/session")
        if ! err=$(kill -KILL "-$session" 2>&1); then
            pgrep -g "$session" >/dev/null
            case $? in
                1) ;;
                0) echo "$err" > "$tmp/sweep-err" ;;
                *) echo "pgrep -g $session failed after kill failed ($err)" > "$tmp/sweep-err" ;;
            esac
        fi
    } | while IFS= read -r line; do
        printf '%s\n' "$line"
        if test -n "$stop_on"; then
            case "$line" in *"$stop_on"*) cleanup ;; esac
        fi
    done > "$tmp/err"
    status=$(cat "$tmp/status")
    if test -s "$tmp/outlived"; then
        fail "a loop of the shell's outlived it (pid $(tr '\n' ' ' < "$tmp/outlived"))"
    fi
    if test -s "$tmp/sweep-err"; then
        fail "couldn't kill what the shell left: $(cat "$tmp/sweep-err")"
        rm -f "$tmp/sweep-err"
    fi
}

# The race the session kill closes: a daemon the shell started just before
# it exited, which hadn't recorded its pid for cleanup. Its watcher held the
# pipe above, and the run never ended: it ends only once the daemon's
# watcher is gone. The run goes in the background, so a hang fails this check
# within the deadline instead of hanging the suite; the deadline only bounds a
# failure, and a passing run ends as soon as the shell does.
# A failure run reports from there, such as a kill that went wrong, counts
# in that background copy of the counters, so it exits non-zero to say so.
rm -f "$tmp/swww.pid"
failures_before=$failures
(
    run FAKE_NAMES="$both" FAKE_SWWW_UNRECORDED="$tmp/swww.pid"
    test "$failures" -eq "$failures_before"
) &
unrecorded_run=$!
waited=0
while kill -0 "$unrecorded_run" 2>/dev/null && test "$waited" -lt 300; do
    sleep 0.1
    waited=$((waited + 1))
done
if kill -0 "$unrecorded_run" 2>/dev/null; then
    fail "a run whose wallpaper daemon hadn't recorded its pid ends"
    kill -KILL "-$(cat "$tmp/session")" "$(cat "$tmp/swww.pid")"
    wait "$unrecorded_run"
elif wait "$unrecorded_run"; then
    pass
else
    fail "a run whose wallpaper daemon hadn't recorded its pid ends cleanly"
fi

run FAKE_NAMES="$both"
log=$(cat "$tmp/log")
check "the theme daemon starts" contains "$log" "theme-daemon"
check "the polkit agent starts" contains "$log" "agent"
check "ready is reported once both names are owned" contains "$log" "systemd-notify --ready"
# The fake daemon exits right away; in a session that means the bar is gone.
check "the theme daemon exiting ends the shell with a failure" test "$status" -ne 0
check "the exit is reported" contains "$(cat "$tmp/err")" "the theme daemon exited"
check "the wallpaper is set" contains "$log" "swww img $tmp/wallpaper.jpg"
check "the input setup runs" contains "$log" "input-setup"
check "the watcher for devices plugged in later runs" contains "$log" "input-watch"

run FAKE_NAMES="$both" FAKE_IMG_FAILS=1 FAKE_INPUT_STATUS=4
check "a failed wallpaper doesn't hold up ready" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "a failed wallpaper is reported" contains "$(cat "$tmp/err")" "swww img $tmp/wallpaper.jpg failed"
check "a failed input setup is reported" contains "$(cat "$tmp/err")" "input-setup failed (4)"

run FAKE_NAMES="$both" TIDE_WALLPAPER="$tmp/missing.jpg"
check "a missing TIDE_WALLPAPER fails, not to be retried" test "$status" -eq 78
check "a missing TIDE_WALLPAPER is reported by name" \
    contains "$(cat "$tmp/err")" "TIDE_WALLPAPER is '$tmp/missing.jpg'"
check "a missing TIDE_WALLPAPER starts nothing" test ! -s "$tmp/log"

# Without tide's input scripts, the session goes on, and says what that costs:
# a watcher that should be there and isn't was, once, the only reason a
# mouse stayed right-handed after a KVM switch.
mkdir -p "$tmp/no-conf"
run FAKE_NAMES="$both" HOME="$tmp/no-conf" TIDE_INPUT_SETUP= TIDE_INPUT_WATCH=
check "not installed: the session still starts" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "not installed: a missing input setup is said" \
    contains "$(cat "$tmp/err")" "no $tmp/no-conf/.config/hypr/tide/apply-input.sh, so input devices keep their defaults"
check "not installed: a missing watcher is said" \
    contains "$(cat "$tmp/err")" "no $tmp/no-conf/.config/hypr/tide/watch-input.sh, so a mouse, touchpad or keyboard plugged in after login"
run FAKE_NAMES="$both"
check "with both scripts, neither is said to be missing" not_contains "$(cat "$tmp/err")" "/hypr/scripts/"

run FAKE_NAMES="$both" TIDE_INPUT_SETUP="$tmp/no-such-setup"
check "a missing TIDE_INPUT_SETUP fails, not to be retried" test "$status" -eq 78
check "a missing TIDE_INPUT_SETUP is reported by name" \
    contains "$(cat "$tmp/err")" "TIDE_INPUT_SETUP is '$tmp/no-such-setup'"

run FAKE_NAMES="$both" TIDE_INPUT_WATCH="$tmp/no-such-watch"
check "a missing TIDE_INPUT_WATCH fails, not to be retried" test "$status" -eq 78
check "a missing TIDE_INPUT_WATCH is reported by name" \
    contains "$(cat "$tmp/err")" "TIDE_INPUT_WATCH is '$tmp/no-such-watch'"

# swww-daemon never answers: once ready, the shell reports it with swww's
# last error, then runs for the session as usual.
stop_on="never answered"
run FAKE_NAMES="$both" FAKE_DAEMON_STAYS=1 FAKE_QUERY_ERR="swww: protocol version mismatch"
stop_on=
check "a daemon that never answers doesn't hold up ready" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "a daemon that never answers is reported with swww's error" \
    contains "$(cat "$tmp/err")" "swww-daemon never answered; no wallpaper (last swww query error: swww: protocol version mismatch)"

# The theme daemon exiting while the wallpaper waits ends the shell at once,
# rather than after the wallpaper's wait (30 s here).
run FAKE_NAMES="$both" FAKE_QUERY_ERR="not up" TIDE_SHELL_WAIT=30
check "the theme daemon exiting during the wallpaper wait ends the shell" \
    contains "$(cat "$tmp/err")" "the theme daemon exited"
check "it doesn't wait out the wallpaper first" \
    test -z "$(grep 'never answered' "$tmp/err")"

# swww-daemon without its client.
mkdir "$tmp/daemon-only"
cp "$swww/swww-daemon" "$tmp/daemon-only/"
if ! command -v swww >/dev/null 2>&1 && ! command -v swaybg >/dev/null 2>&1; then
    run FAKE_NAMES="$both" PATH="$fake:$swaync:$tmp/daemon-only:$PATH"
    check "swww-daemon without swww is reported" \
        contains "$(cat "$tmp/err")" "swww-daemon is installed but its client, swww, isn't, and swaybg isn't installed either"
    check "swww-daemon without swww isn't started" test ! -e "$tmp/owned/swww-up"
fi

# Without swww or swaybg on the PATH; skipped where the host has a real one,
# which this run would otherwise start.
if ! command -v swww-daemon >/dev/null 2>&1 && ! command -v swaybg >/dev/null 2>&1; then
    run FAKE_NAMES="$both" PATH="$fake:$swaync:$PATH"
    check "no wallpaper program is reported" contains "$(cat "$tmp/err")" "neither swww nor swaybg is installed; no wallpaper"
    check "no wallpaper program doesn't hold up ready" contains "$(cat "$tmp/log")" "systemd-notify --ready"
fi

# swaybg stands in for swww; skipped where the host has a real swww, which
# this run would prefer.
if ! command -v swww-daemon >/dev/null 2>&1; then
    run FAKE_NAMES="$both" PATH="$fake:$swaync:$swaybg:$PATH"
    check "without swww, swaybg shows the wallpaper" contains "$(cat "$tmp/log")" "swaybg -m fill -i $tmp/wallpaper.jpg"
    check "swaybg doesn't hold up ready" contains "$(cat "$tmp/log")" "systemd-notify --ready"
    # The default wallpaper, under a HOME that has none.
    run FAKE_NAMES="$both" PATH="$fake:$swaync:$swaybg:$PATH" TIDE_WALLPAPER= HOME="$tmp/no-home"
    check "swaybg isn't started without a wallpaper" test -z "$(grep '^swaybg' "$tmp/log")"
    check "a missing wallpaper is reported" contains "$(cat "$tmp/err")" "no wallpaper at $tmp/no-home/.config/hypr/wallpaper.jpg"
fi
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$swaybg:$PATH"
check "swww is preferred to swaybg" test -z "$(grep '^swaybg' "$tmp/log")"

run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_STAYS=1
check "a missing owner fails the start" test "$status" -eq 1
check "a missing owner never reports ready" \
    test -z "$(grep systemd-notify "$tmp/log")"
check "the failure names the missing owner" \
    contains "$(cat "$tmp/err")" "no owner in tide.service for: org.kde.StatusNotifierWatcher"
check "the failure doesn't name an owner that is there" \
    test -z "$(grep 'org.freedesktop.Notifications' "$tmp/err")"

run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_STAYS=1
check "the failure passes on busctl's last error" \
    contains "$(cat "$tmp/err")" "(last busctl error: Failed to get credentials: No such device or address)"

# A start that gives up lists what the unit was running, from its cgroup,
# so whatever was stuck is named. The cgroup here is a directory of the
# test's.
mkdir "$tmp/cgroup"
printf '41\n42\n' > "$tmp/cgroup/cgroup.procs"
listed="tide-shell: what tide.service was running (pid, age, command):
tide-shell:    41       00:12 gsettings get org.gnome.desktop.interface color-scheme
tide-shell:    42    01:02:03 swaync --style style.css"
run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_STAYS=1 TIDE_SHELL_CGROUP="$tmp/cgroup"
check "a start that timed out lists the unit's processes, with age and command" contains "$(cat "$tmp/err")" "$listed"
check "they're the ones in the unit's cgroup" \
    test "$(grep '^ps ' "$tmp/log")" = "ps -o pid=,etime=,args= -p 41,42"
check "listing them doesn't change how the start fails" test "$status" -eq 1
run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_EXIT=5 TIDE_SHELL_CGROUP="$tmp/cgroup"
check "a theme daemon that exits early lists the unit's processes too" contains "$(cat "$tmp/err")" "$listed"
stop_on="tide-shell:    42 "
run FAKE_NAMES="$tray" FAKE_DAEMON_STAYS=1 TIDE_SHELL_LATE_WAIT=3600 TIDE_SHELL_CGROUP="$tmp/cgroup"
stop_on=
check "a shell that goes on without notifications lists them" contains "$(cat "$tmp/err")" "$listed"
check "once" test "$(grep -c 'what tide.service was running' "$tmp/err")" -eq 1
# What it can't list it says, and the start fails as it would have.
run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_STAYS=1 TIDE_SHELL_CGROUP="$tmp/cgroup" FAKE_PS_ERR="ps: bad pid list"
check "a ps that fails is reported" \
    contains "$(cat "$tmp/err")" "couldn't list what tide.service was running (ps: ps: bad pid list)"
check "a ps that fails leaves the failure as it was" test "$status" -eq 1
check "with its report" contains "$(cat "$tmp/err")" "not ready after 1 s; no owner in tide.service for: org.kde.StatusNotifierWatcher"
run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_STAYS=1 TIDE_SHELL_CGROUP="$tmp/no-cgroup"
check "a cgroup that can't be read is reported" \
    test -n "$(grep "couldn't list what tide.service was running (cat: .*no-cgroup/cgroup.procs" "$tmp/err")"
check "a cgroup that can't be read leaves the failure as it was" test "$status" -eq 1
: > "$tmp/cgroup/cgroup.procs"
run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_STAYS=1 TIDE_SHELL_CGROUP="$tmp/cgroup"
check "an empty cgroup is reported" \
    contains "$(cat "$tmp/err")" "couldn't list what tide.service was running: $tmp/cgroup/cgroup.procs is empty"
check "an empty cgroup runs no ps" test -z "$(grep '^ps ' "$tmp/log")"
# Run by hand, as here, the shell isn't in tide.service's cgroup.
run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_STAYS=1
check "outside the unit, it says it can't list them" \
    contains "$(cat "$tmp/err")" "couldn't list what tide.service was running"
check "outside the unit, it runs no ps" test -z "$(grep '^ps ' "$tmp/log")"
check "outside the unit, the failure is as it was" test "$status" -eq 1

# A notification server that's late doesn't take a working bar down: once
# the tray is there, the shell reports ready without it, says so, and says
# when it turns up. Here it gets its name as ready is reported. The later
# lines come from a shell still running: its exit ends the look for it.
stop_on="notifications work"
run FAKE_NAMES="$tray" FAKE_DAEMON_STAYS=1 FAKE_READY_CLAIMS=org.freedesktop.Notifications
stop_on=
check "a late notification server doesn't stop ready" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "a late notification server isn't a failed start" test -z "$(grep 'not ready after' "$tmp/err")"
check "a late notification server is named, with who should own it and what busctl said" \
    contains "$(cat "$tmp/err")" "no owner in tide.service for: org.freedesktop.Notifications (swaync) after 1 s (last busctl error: Failed to get credentials: No such device or address); the bar is up, so the shell goes on without notifications for now"
check "a late notification server's arrival is logged" \
    test -n "$(grep 'org.freedesktop.Notifications has its owner now (swaync), [0-9]* s after the shell went on without it; notifications work' "$tmp/err")"
# One that never turns up is said once more, and the shell stays up: it ends
# here only because the test stops the theme daemon.
stop_on="stops looking"
run FAKE_NAMES="$tray" FAKE_DAEMON_STAYS=1 TIDE_SHELL_LATE_WAIT=1
stop_on=
check "a notification server that never appears doesn't stop ready" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "a notification server that never appears is said again, pointing at tide doctor" \
    contains "$(cat "$tmp/err")" "still no owner in tide.service for org.freedesktop.Notifications (swaync) 1 s later (last busctl error: Failed to get credentials: No such device or address); the shell stays up without notifications and stops looking: run \`tide doctor\`"
# The shell's exit ends the look for it: run's own check, that no loop of
# the shell's outlives it, fails otherwise. An hour, so it's still looking.
stop_on="goes on without notifications"
run FAKE_NAMES="$tray" FAKE_DAEMON_STAYS=1 TIDE_SHELL_LATE_WAIT=3600
stop_on=
check "the look for a late notification server sleeps, so run can tell it ended" test -s "$tmp/sleepers"
check "a shell that exits while looking says nothing more of it" test -z "$(grep 'still no owner\|has its owner now' "$tmp/err")"
# A name held outside the unit is late too, and the report says who has it.
stop_on="goes on without notifications"
run FAKE_NAMES="$tray" FAKE_DAEMON_STAYS=1 TIDE_SHELL_LATE_WAIT=3600 FAKE_UNIT_OF_NOTIFICATIONS=other.service
stop_on=
check "a notification server outside the unit is late, not an owner" \
    contains "$(cat "$tmp/err")" "no owner in tide.service for: org.freedesktop.Notifications (swaync; held by fake (pid 1) in other.service) after 1 s; the bar is up"
for bad in 0 soon 3601; do
    run FAKE_NAMES="$both" TIDE_SHELL_LATE_WAIT="$bad"
    check "TIDE_SHELL_LATE_WAIT=$bad fails the start, not to be retried" test "$status" -eq 78
    check "TIDE_SHELL_LATE_WAIT=$bad is reported by name" \
        contains "$(cat "$tmp/err")" "TIDE_SHELL_LATE_WAIT must be a whole number of seconds from 1 to 3600, not '$bad'"
done

run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_EXIT=5
check "a theme daemon that exits early fails the start" test "$status" -eq 1
check "its exit status is reported" contains "$(cat "$tmp/err")" "the theme daemon exited (5) before its owners were up"
check "it isn't reported as a timeout" test -z "$(grep 'not ready after' "$tmp/err")"

run FAKE_NAMES="$both" FAKE_UNIT=other.service FAKE_DAEMON_STAYS=1
check "a name owned outside the unit doesn't count" test "$status" -eq 1
check "a name owned outside the unit never reports ready" \
    test -z "$(grep systemd-notify "$tmp/log")"
check "the failure says who holds a name owned outside the unit" \
    contains "$(cat "$tmp/err")" "org.freedesktop.Notifications (swaync; held by fake (pid 1) in other.service)"
check "a name owned outside the unit isn't blamed on busctl" \
    test -z "$(grep 'last busctl error' "$tmp/err")"

# An agent exits at once when another holds the session: the shell carries
# on to ready, and ends only when the theme daemon does.
run FAKE_NAMES="$both" FAKE_AGENT_EXIT=3
check "the polkit agent exiting doesn't stop ready" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "the agent's exit is reported" contains "$(cat "$tmp/err")" "the polkit agent exited (3); the shell keeps running and starts it again in 5 s"
check "the shell ends with the theme daemon, not the agent" contains "$(cat "$tmp/err")" "the theme daemon exited (0)"

# Once the other agent goes, or after a crash, the agent is started again.
stop_on="fake agent started again"
run FAKE_NAMES="$both" FAKE_DAEMON_STAYS=1 FAKE_AGENT_EXIT=3 FAKE_AGENT_EXIT_ONCE=1 TIDE_AGENT_RETRY=1
stop_on=
check "an agent that exited is started again" test "$(grep -c '^agent$' "$tmp/log")" -eq 2
check "its restart delay is reported" contains "$(cat "$tmp/err")" "starts it again in 1 s"

# Without a working sleep there's no backoff, so the agent isn't respawned.
stop_on="not starting the polkit agent again"
run FAKE_NAMES="$both" FAKE_DAEMON_STAYS=1 FAKE_AGENT_EXIT=3 TIDE_AGENT_RETRY=1 FAKE_SLEEP_FAILS=1
stop_on=
check "a failed backoff sleep is reported" contains "$(cat "$tmp/err")" "sleep 1 failed; not starting the polkit agent again"
check "with sleep's own error" contains "$(cat "$tmp/err")" "sleep: broken"
check "a loop that gave up isn't signaled at exit" test -z "$(grep 'kill:' "$tmp/err")"
check "a failed backoff sleep starts no more agents" test "$(grep -c '^agent$' "$tmp/log")" -eq 1

# The shell's exit stops the agent itself, not just its restart loop.
stop_on="fake agent running"
run FAKE_NAMES="$both" FAKE_DAEMON_STAYS=1 FAKE_AGENT_PIDFILE="$tmp/agent.pid"
stop_on=
check "the shell's exit stops the running agent" test -s "$tmp/agent.pid"
if test -s "$tmp/agent.pid"; then
    agent_pid=$(cat "$tmp/agent.pid")
    # kill -0 failing (no such process) is the pass.
    if kill -0 "$agent_pid" 2>/dev/null; then
        kill "$agent_pid"
        fail "the agent outlived the shell"
    else
        pass
    fi
fi

run FAKE_NAMES="$both" TIDE_AGENT_RETRY=61
check "a TIDE_AGENT_RETRY over a minute fails the start, not to be retried" test "$status" -eq 78
check "a bad TIDE_AGENT_RETRY is reported" contains "$(cat "$tmp/err")" "TIDE_AGENT_RETRY must be a whole number of seconds from 1 to 60, not '61'"
for bad in x 0 08; do
    run FAKE_NAMES="$both" TIDE_AGENT_RETRY=$bad
    check "TIDE_AGENT_RETRY=$bad fails the start" test "$status" -eq 78
done

run FAKE_NAMES="$both" FAKE_NOTIFY_STATUS=1
check "a failed ready notification fails the start" test "$status" -eq 1
check "a failed ready notification is reported" \
    contains "$(cat "$tmp/err")" "systemd-notify --ready failed"

run FAKE_NAMES="$both"
check "the default wait fits the unit's timeout, so it isn't extended" \
    test -z "$(grep EXTEND_TIMEOUT "$tmp/log")"
run FAKE_NAMES="$both" TIDE_SHELL_WAIT=30
check "a longer wait extends the unit's start timeout past it" \
    contains "$(cat "$tmp/log")" "systemd-notify EXTEND_TIMEOUT_USEC=33000000"
run FAKE_NAMES="$both" TIDE_SHELL_WAIT=30 FAKE_NOTIFY_STATUS=1
check "a refused extension is reported" \
    contains "$(cat "$tmp/err")" "couldn't extend the start timeout for TIDE_SHELL_WAIT=30"

for bad in 0 abc 1.5 -1 3601 999999999999999999999; do
    run FAKE_NAMES="$both" TIDE_SHELL_WAIT="$bad"
    check "TIDE_SHELL_WAIT=$bad fails the start, not to be retried" test "$status" -eq 78
    check "TIDE_SHELL_WAIT=$bad is reported by name" \
        contains "$(cat "$tmp/err")" "TIDE_SHELL_WAIT must be a whole number of seconds from 1 to 3600, not '$bad'"
    check "TIDE_SHELL_WAIT=$bad starts nothing" test ! -s "$tmp/log"
done

run FAKE_NAMES="$both" TIDE_POLKIT_AGENT="$tmp/no-such-agent"
check "a missing TIDE_POLKIT_AGENT fails the start, not to be retried" test "$status" -eq 78
check "a missing TIDE_POLKIT_AGENT is reported by name" \
    contains "$(cat "$tmp/err")" "TIDE_POLKIT_AGENT is '$tmp/no-such-agent'"
check "a missing TIDE_POLKIT_AGENT starts nothing" test ! -s "$tmp/log"

mkdir "$tmp/agent-dir"
run FAKE_NAMES="$both" TIDE_POLKIT_AGENT="$tmp/agent-dir"
check "a directory as TIDE_POLKIT_AGENT is rejected" test "$status" -eq 78
check "a directory as TIDE_POLKIT_AGENT starts nothing" test ! -s "$tmp/log"

run FAKE_NAMES="$both" TIDE_THEME_DAEMON="$tmp/nonexistent"
check "a missing theme daemon fails at once, not to be retried" test "$status" -eq 78
check "a missing TIDE_THEME_DAEMON is reported by name" \
    contains "$(cat "$tmp/err")" "TIDE_THEME_DAEMON is '$tmp/nonexistent'"

# Without conf there's no theme daemon, and the shell starts swaync and
# waybar itself. It then runs until one of them exits: the fakes are
# stopped once it's ready.
stop_on="fake ready"
run FAKE_READY_SAYS=1 PATH="$fake:$swww:$swaync:$waybar:$PATH" TIDE_THEME_DAEMON= HOME="$tmp/empty-home"
stop_on=
log=$(cat "$tmp/log")
check "no theme daemon: the shell starts" test "$status" -ne 78
check "no theme daemon: swaync starts" contains "$log" "swaync"
check "no theme daemon: waybar starts" contains "$log" "waybar"
check "no theme daemon: ready is reported" contains "$log" "systemd-notify --ready"
check "no theme daemon: it's said, once" \
    test "$(grep -c "no theme daemon at $tmp/empty-home/.config/hypr/scripts/theme-daemon.sh (conf's), so swaync and waybar start in their default style" "$tmp/err")" -eq 1
check "no theme daemon: swaync exiting ends the shell" contains "$(cat "$tmp/err")" "swaync exited"
check "no theme daemon: and it's a failure, to be restarted" test "$status" -eq 1

# With the Quickshell bar, the shell is the notification server by default
# (no swaync started); TIDE_NOTIFICATIONS=0 falls back to swaync.
stop_on="fake ready"
run FAKE_READY_SAYS=1 PATH="$fake:$swww:$qs:$swaync:$waybar:$PATH" TIDE_BAR=quickshell TIDE_THEME_DAEMON= HOME="$tmp/empty-home"
stop_on=
log=$(cat "$tmp/log")
check "no theme daemon, Quickshell bar: no swaync by default" test -z "$(grep -x swaync "$tmp/log")"
check "no theme daemon, Quickshell bar: no waybar" test -z "$(grep -x waybar "$tmp/log")"
check "no theme daemon, Quickshell bar: the shell's server counts toward ready" \
    contains "$log" "systemd-notify --ready"
check "no theme daemon, Quickshell bar: it's said" \
    contains "$(cat "$tmp/err")" "so the Quickshell shell is the notification server"
stop_on="fake ready"
run FAKE_READY_SAYS=1 PATH="$fake:$swww:$qs:$swaync:$waybar:$PATH" TIDE_BAR=quickshell TIDE_NOTIFICATIONS=0 TIDE_THEME_DAEMON= HOME="$tmp/empty-home"
stop_on=
log=$(cat "$tmp/log")
check "no theme daemon, Quickshell bar, TIDE_NOTIFICATIONS=0: swaync starts" test -n "$(grep -x swaync "$tmp/log")"
check "no theme daemon, Quickshell bar, TIDE_NOTIFICATIONS=0: ready" contains "$log" "systemd-notify --ready"

# Without a theme daemon, swaync and waybar are needed; skipped where the
# host has its own.
if ! command -v swaync >/dev/null 2>&1; then
    run PATH="$fake:$swww:$waybar:$PATH" TIDE_THEME_DAEMON= HOME="$tmp/empty-home"
    check "no theme daemon or swaync fails, not to be retried" test "$status" -eq 78
    check "no theme daemon or swaync is reported" contains "$(cat "$tmp/err")" "and swaync, which serves notifications without one, isn't installed"
    check "no theme daemon or swaync starts nothing" test ! -s "$tmp/log"
fi
if ! command -v waybar >/dev/null 2>&1; then
    run PATH="$fake:$swww:$swaync:$PATH" TIDE_THEME_DAEMON= HOME="$tmp/empty-home"
    check "no theme daemon or waybar for waybar's bar fails, not to be retried" test "$status" -eq 78
    check "no theme daemon or waybar is reported" contains "$(cat "$tmp/err")" "the bar is waybar, but waybar isn't installed"
fi

# With a theme daemon, swaync is the daemon's to start, and as needed: one
# that isn't installed is named at once, not waited for at every start.
# Skipped where the host has its own.
if ! command -v swaync >/dev/null 2>&1; then
    run FAKE_NAMES="$both" PATH="$fake:$swww:$PATH"
    check "a theme daemon without swaync fails, not to be retried" test "$status" -eq 78
    check "a theme daemon without swaync is reported" \
        contains "$(cat "$tmp/err")" "swaync, which the theme daemon ($tmp/theme-daemon) starts to serve notifications, isn't installed"
    check "a theme daemon without swaync starts nothing" test ! -s "$tmp/log"
    # With the Quickshell bar, the shell serves notifications by default,
    # theme daemon or not, so swaync isn't needed.
    stop_on="fake ready"
    run FAKE_READY_SAYS=1 PATH="$fake:$swww:$qs:$PATH" TIDE_BAR=quickshell
    stop_on=
    check "a theme daemon, Quickshell bar and no swaync: the shell still starts" \
        contains "$(cat "$tmp/log")" "systemd-notify --ready"
    check "and swaync isn't called missing" test -z "$(grep "isn't installed" "$tmp/err")"
fi
run FAKE_NAMES="$both"
check "a theme daemon with swaync installed starts" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "and leaves swaync to the daemon" test -z "$(grep -x swaync "$tmp/log")"

# conf's daemon, found by default, is run, and failing is still reported.
mkdir -p "$tmp/conf-home/.config/hypr/scripts"
cp "$tmp/theme-daemon" "$tmp/conf-home/.config/hypr/scripts/theme-daemon.sh"
run FAKE_NAMES="org.freedesktop.Notifications" FAKE_DAEMON_EXIT=5 PATH="$fake:$swww:$swaync:$waybar:$PATH" TIDE_THEME_DAEMON= HOME="$tmp/conf-home"
check "conf's theme daemon runs when it's there" contains "$(cat "$tmp/log")" "theme-daemon"
check "then swaync isn't started here" test -z "$(grep -x swaync "$tmp/log")"
check "conf's theme daemon failing is reported" contains "$(cat "$tmp/err")" "the theme daemon exited (5) before its owners were up"
check "conf's theme daemon present isn't said to be missing" not_contains "$(cat "$tmp/err")" "no theme daemon"

# An empty search list, so no agent installed on this host is found.
run FAKE_NAMES="$both" TIDE_POLKIT_AGENT= TIDE_POLKIT_AGENTS=
check "the shell still gets ready without an agent" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "a missing agent is reported" contains "$(cat "$tmp/err")" "no polkit agent found"

mkdir "$tmp/agents"
cp "$tmp/agent" "$tmp/agents/found-agent"
run FAKE_NAMES="$both" TIDE_POLKIT_AGENT= TIDE_POLKIT_AGENTS="$tmp/agents/missing $tmp/agents/found-agent"
check "the first installed agent on the search list starts" contains "$(cat "$tmp/log")" "agent"

# Debian puts KDE's agent under a multiarch directory, which the search
# matches with a pattern rather than naming each architecture.
# The default list's own pattern must match every Debian triplet, armhf's
# ABI-suffixed one included.
kde_pattern=$(sed -n 's|^ *\(/usr/lib/\*[^ ]*polkit-kde-authentication-agent-1\)$|\1|p' "$shell")
check "the shell searches KDE's multiarch directories by pattern" test -n "$kde_pattern"
for triplet in x86_64-linux-gnu aarch64-linux-gnu arm-linux-gnueabihf; do
    mkdir -p "$tmp/multi/$triplet/libexec"
    cp "$tmp/agent" "$tmp/multi/$triplet/libexec/polkit-kde-authentication-agent-1"
    run FAKE_NAMES="$both" TIDE_POLKIT_AGENT= TIDE_POLKIT_AGENTS="$tmp/multi${kde_pattern#/usr/lib}"
    check "KDE's agent under $triplet is found" contains "$(cat "$tmp/log")" "agent"
    check "KDE's agent under $triplet leaves no agent missing" test -z "$(grep "no polkit agent found" "$tmp/err")"
    rm -rf "$tmp/multi/$triplet"
done

# The Quickshell bar: qs runs the shell and owns the tray watcher, and the
# theme daemon is told so it starts no waybar.
notifications=org.freedesktop.Notifications
run FAKE_NAMES="$notifications" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR=quickshell
log=$(cat "$tmp/log")
check "the Quickshell bar runs the shell" contains "$log" "qs -c tide"
check "the theme daemon is told the bar is Quickshell's" contains "$log" "theme-daemon bar=quickshell"
check "the Quickshell bar's tray counts toward ready" contains "$log" "systemd-notify --ready"
check "the Quickshell shell draws the wallpaper, so no daemon is started" test ! -e "$tmp/owned/swww-up"
check "nor is it set through swww" test -z "$(grep '^swww img' "$tmp/log")"
check "the shell is given TIDE_WALLPAPER" contains "$log" "qs TIDE_WALLPAPER=$tmp/wallpaper.jpg"
# A relative TIDE_WALLPAPER reaches the shell absolute: it draws the file
# from a file: URL, which can't be relative.
cd "$tmp" || exit 1
run FAKE_NAMES="$notifications" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR=quickshell TIDE_WALLPAPER=wallpaper.jpg
cd "${shell%/bin/tide-shell}" || exit 1
check "a relative TIDE_WALLPAPER is found from where tide-shell runs" test "$status" -ne 78
check "and reaches the shell absolute" contains "$(cat "$tmp/log")" "qs TIDE_WALLPAPER=$tmp/wallpaper.jpg"

# With TIDE_POLKIT=1 the Quickshell shell is the agent, so none is started.
run FAKE_NAMES="$notifications" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR=quickshell TIDE_POLKIT=1
log=$(cat "$tmp/log")
check "the shell as polkit agent starts no other" test -z "$(grep -x agent "$tmp/log")"
check "the shell as polkit agent still runs the shell" contains "$log" "qs -c tide"
check "the shell as polkit agent still gets ready" contains "$log" "systemd-notify --ready"
check "the shell as polkit agent is said" \
    contains "$(cat "$tmp/err")" "the Quickshell shell is the polkit agent (TIDE_POLKIT=1), so no other is started"
check "the shell as polkit agent isn't a missing agent" test -z "$(grep 'no polkit agent found' "$tmp/err")"
# Under waybar the shell doesn't run, so an agent found here stands in.
run FAKE_NAMES="$both" TIDE_POLKIT=1
check "TIDE_POLKIT=1 under waybar still starts an agent" test -n "$(grep -x agent "$tmp/log")"
check "TIDE_POLKIT=1 under waybar says why" \
    contains "$(cat "$tmp/err")" "TIDE_POLKIT=1 makes the Quickshell shell the polkit agent, but the bar is waybar"
run FAKE_NAMES="$both" TIDE_POLKIT=0
check "TIDE_POLKIT=0 starts the agent found" test -n "$(grep -x agent "$tmp/log")"
check "TIDE_POLKIT=0 says nothing about it" test -z "$(grep TIDE_POLKIT= "$tmp/err")"
run FAKE_NAMES="$both" TIDE_POLKIT=yes
check "a bad TIDE_POLKIT fails, not to be retried" test "$status" -eq 78
check "a bad TIDE_POLKIT is named" \
    contains "$(cat "$tmp/err")" "TIDE_POLKIT must be 1 (the shell is the polkit agent) or 0, not 'yes'"
check "a bad TIDE_POLKIT starts nothing" test ! -s "$tmp/log"

# Unset, the bar is Quickshell's where qs and the shell are installed...
run FAKE_NAMES="$notifications" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR=
check "the bar defaults to Quickshell's when it's installed" contains "$(cat "$tmp/log")" "qs -c tide"
# ...and waybar where the shell isn't.
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR= XDG_CONFIG_HOME="$tmp/no-config"
log=$(cat "$tmp/log")
check "the bar falls back to waybar without the shell" contains "$log" "theme-daemon bar=waybar"
check "waybar's bar runs no qs" test -z "$(grep '^qs ' "$tmp/log")"

# A Quickshell older than 0.3 can't load the bar (Debian's 0.2.1), so the
# bar is waybar, and the log says why.
qs_021="quickshell 0.2.1, revision 0000000, distributed by: Debian"
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR= FAKE_QS_VERSION="$qs_021"
log=$(cat "$tmp/log")
check "an old Quickshell's bar is waybar" contains "$log" "theme-daemon bar=waybar"
check "an old Quickshell runs no shell" test -z "$(grep '^qs -c tide' "$tmp/log")"
check "an old Quickshell is named, with what the shell needs" \
    contains "$(cat "$tmp/err")" "qs ($qs/qs) is Quickshell 0.2.1, and tide's shell needs 0.3 or newer, so the bar is waybar"
# It says so on screen too, once swaync is up to show it.
notice="notify-send [--urgency=critical] [--app-name=tide] [tide's bar couldn't start] [qs is Quickshell 0.2.1, and tide needs 0.3 or newer. Run tide's installer (install/tide-setup), then log in again; \`tide doctor\` says more.]"
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$notify:$PATH" TIDE_BAR= FAKE_QS_VERSION="$qs_021"
check "an old Quickshell's fallback is a notification too" test "$(grep '^notify-send' "$tmp/log")" = "$notice"
check "sent once the notification server is up" \
    test "$(sed -n -e 's/^\(systemd-notify --ready\)$/\1/p' -e 's/^\(notify-send\) .*/\1/p' "$tmp/log" | tr '\n' ' ')" = "systemd-notify --ready notify-send "
check "a notification sent says nothing in the log" \
    test -z "$(grep "couldn't show\|notify-send isn't" "$tmp/err")"
run FAKE_NAMES="org.kde.StatusNotifierWatcher" PATH="$fake:$swaync:$swww:$qs:$notify:$PATH" TIDE_BAR= FAKE_QS_VERSION="$qs_021"
check "no notification server, no notification" test -z "$(grep '^notify-send' "$tmp/log")"
# A late server shows it once it's there.
stop_on="notifications work"
run FAKE_NAMES="org.kde.StatusNotifierWatcher" FAKE_DAEMON_STAYS=1 FAKE_READY_CLAIMS=org.freedesktop.Notifications \
    PATH="$fake:$swaync:$swww:$qs:$notify:$PATH" TIDE_BAR= FAKE_QS_VERSION="$qs_021"
stop_on=
check "an old Quickshell's fallback is a notification once a late server is up" \
    test "$(grep '^notify-send' "$tmp/log")" = "$notice"
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$notify:$PATH" TIDE_BAR= FAKE_QS_VERSION="$qs_021" \
    FAKE_NOTIFY_SEND_ERR="GDBus.Error: no reply"
check "a notification that fails doesn't stop the session" contains "$(cat "$tmp/log")" "systemd-notify --ready"
check "a notification that fails is logged" \
    contains "$(cat "$tmp/err")" "couldn't show that the bar is waybar (notify-send: GDBus.Error: no reply)"
if ! command -v notify-send >/dev/null 2>&1; then
    run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR= FAKE_QS_VERSION="$qs_021"
    check "no notify-send is logged" \
        contains "$(cat "$tmp/err")" "notify-send isn't installed, so only this log says the bar is waybar"
fi
# A bar chosen as waybar, or one with no qs at all, is no fallback to report.
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$notify:$PATH" TIDE_BAR=waybar FAKE_QS_VERSION="$qs_021"
check "TIDE_BAR=waybar sends no notification" test -z "$(grep '^notify-send' "$tmp/log")"
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$notify:$PATH" TIDE_BAR=
check "no qs sends no notification" test -z "$(grep '^notify-send' "$tmp/log")"
run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR=quickshell FAKE_QS_VERSION="$qs_021"
check "TIDE_BAR=quickshell with an old Quickshell fails, not to be retried" test "$status" -eq 78
check "TIDE_BAR=quickshell with an old Quickshell is reported" \
    contains "$(cat "$tmp/err")" "TIDE_BAR is quickshell, but qs ($qs/qs) is Quickshell 0.2.1"
check "TIDE_BAR=quickshell with an old Quickshell starts nothing" test ! -s "$tmp/log"
# 0.3.0 is new enough.
run FAKE_NAMES="$notifications" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR= \
    FAKE_QS_VERSION="Quickshell 0.3.0 (revision 0000000, distributed by Ubuntu)"
check "Quickshell 0.3.0 runs the shell" contains "$(cat "$tmp/log")" "qs -c tide"
# A version that can't be read doesn't cost the bar, but is logged.
run FAKE_NAMES="$notifications" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR= FAKE_QS_VERSION="Quickshell nightly"
check "an unreadable Quickshell version still runs the shell" contains "$(cat "$tmp/log")" "qs -c tide"
check "an unreadable Quickshell version is logged" \
    contains "$(cat "$tmp/err")" "couldn't tell which Quickshell $qs/qs is (qs --version printed 'Quickshell nightly'); running its bar anyway"
run FAKE_NAMES="$notifications" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR= FAKE_QS_VERSION="qs: cannot open display" FAKE_QS_VERSION_STATUS=1
check "a failing qs --version still runs the shell" contains "$(cat "$tmp/log")" "qs -c tide"
check "a failing qs --version is logged" \
    contains "$(cat "$tmp/err")" "couldn't tell which Quickshell $qs/qs is (qs --version: qs: cannot open display)"

# The shell exiting ends the unit, to be restarted.
# The theme daemon waits on the FIFO until qs exits, then exits too: the
# shell ends either way, and no fake is left holding the test's pipe.
mkfifo "$tmp/daemon-until"
run FAKE_NAMES="$notifications" FAKE_DAEMON_UNTIL="$tmp/daemon-until" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR=quickshell FAKE_QS_EXIT=3
check "the Quickshell shell exiting ends the shell with a failure" test "$status" -ne 0
check "the Quickshell shell exiting is reported" contains "$(cat "$tmp/err")" "the Quickshell shell (qs -c tide) exited (3)"

run FAKE_NAMES="$both" TIDE_BAR=quickshell
check "TIDE_BAR=quickshell without qs fails, not to be retried" test "$status" -eq 78
check "TIDE_BAR=quickshell without qs is reported" contains "$(cat "$tmp/err")" "qs (Quickshell) isn't installed"
check "TIDE_BAR=quickshell without qs starts nothing" test ! -s "$tmp/log"

run FAKE_NAMES="$both" PATH="$fake:$swaync:$swww:$qs:$PATH" TIDE_BAR=quickshell XDG_CONFIG_HOME="$tmp/no-config"
check "TIDE_BAR=quickshell without the shell fails, not to be retried" test "$status" -eq 78
check "TIDE_BAR=quickshell without the shell is reported" contains "$(cat "$tmp/err")" "no shell at $tmp/no-config/quickshell/tide/shell.qml"

run FAKE_NAMES="$both" TIDE_BAR=polybar
check "a bad TIDE_BAR fails, not to be retried" test "$status" -eq 78
check "a bad TIDE_BAR is reported by name" contains "$(cat "$tmp/err")" "TIDE_BAR must be quickshell or waybar, not 'polybar'"

if command -v shellcheck >/dev/null 2>&1; then
    check "shellcheck passes" shellcheck -s sh "$shell" bin/tide-shell_test.sh
fi

printf 'tide-shell_test.sh: %d passed, %d failed\n' "$passes" "$failures"
test "$failures" -eq 0
