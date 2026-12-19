#!/bin/sh
#
# Tests for bin/tide-doctor, against recorded answers from fake
# systemctl, busctl, pgrep and hyprctl, and portal
# directories under a temporary XDG tree.

cd "$(dirname "$0")/.." || exit 1
doctor=$PWD/bin/tide-doctor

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
nl='
'

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
fake=$tmp/bin
mkdir "$fake"

# systemctl --user is-active UNIT answers active, or $FAKE_INACTIVE's state
# for the unit it names (UNIT=STATE). $FAKE_AUTOSTART_UNITS holds autostart
# units as NAME=STARTED words, STARTED being the unit's
# ExecMainStartTimestampMonotonic (0: its command never started); list-units
# and show answer from it, or fail with $FAKE_LIST_FAILS or $FAKE_SHOW_FAILS.
cat > "$fake/systemctl" <<'FAKE'
#!/bin/sh
if test "$2" = list-units; then
    printf '%s\n' "$*" > "$FAKE_TMP/systemctl-args"
    if test -n "$FAKE_LIST_FAILS"; then
        echo "$FAKE_LIST_FAILS" >&2
        exit 1
    fi
    # One unit per "NAME=STARTED" word; list-units prints its name.
    for u in $FAKE_AUTOSTART_UNITS; do
        printf '%s loaded inactive dead x\n' "${u%%=*}"
    done
    exit 0
fi
if test "$2" = show && test "$4" = MainPID; then
    if test -n "$FAKE_MAINPID_FAILS"; then
        echo "$FAKE_MAINPID_FAILS" >&2
        exit 1
    fi
    echo "${FAKE_MAIN_PID:-100}"
    exit 0
fi
# show -p Wants --value wayland-session@tide\x2dX.target: the units the
# session's target starts, all of tide's unless $FAKE_WANTS says which, or
# it fails with $FAKE_WANTS_FAILS. The target asked about goes in
# $FAKE_TMP/wants-target.
if test "$2" = show && test "$4" = Wants; then
    printf '%s\n' "$6" >"$FAKE_TMP/wants-target"
    if test -n "$FAKE_WANTS_FAILS"; then
        echo "$FAKE_WANTS_FAILS" >&2
        exit 1
    fi
    echo "${FAKE_WANTS-tide.service tide-clipboard.service tide-fcitx5.service}"
    exit 0
fi
# show -p Id --value dbus.service: the session bus's unit, $FAKE_BUS_UNIT
# or dbus-broker's, or it fails with $FAKE_BUS_UNIT_FAILS.
if test "$2" = show && test "$4" = Id && test "$6" = dbus.service; then
    if test -n "$FAKE_BUS_UNIT_FAILS"; then
        echo "$FAKE_BUS_UNIT_FAILS" >&2
        exit 1
    fi
    echo "${FAKE_BUS_UNIT:-dbus-broker.service}"
    exit 0
fi
if test "$2" = show && test "$4" = ActiveEnterTimestampMonotonic; then
    echo "${FAKE_SESSION_START:-100}"
    exit 0
fi
# show -p LoadState --value UNIT: loaded, or $FAKE_LOADSTATE's state for the
# unit it names (UNIT=STATE); it fails with $FAKE_LOADSTATE_FAILS.
if test "$2" = show && test "$4" = LoadState; then
    if test -n "$FAKE_LOADSTATE_FAILS"; then
        echo "$FAKE_LOADSTATE_FAILS" >&2
        exit 1
    fi
    case " $FAKE_LOADSTATE " in
        *" $6="*) state=${FAKE_LOADSTATE#*"$6"=}; echo "${state%% *}"; exit 0 ;;
    esac
    echo loaded
    exit 0
fi
# show -p Result --value hypridle.service: $FAKE_RESULT, or success, or it
# fails with $FAKE_RESULT_FAILS; show
# -p ExecCondition --value: $FAKE_CONDITIONS, as systemd prints each
# condition and how it exited, or it fails with $FAKE_CONDITIONS_FAILS;
# show -p DropInPaths --value: $FAKE_DROPINS, or it fails with
# $FAKE_DROPINS_FAILS.
if test "$2" = show && test "$4" = Result; then
    if test -n "$FAKE_RESULT_FAILS"; then
        echo "$FAKE_RESULT_FAILS" >&2
        exit 1
    fi
    echo "${FAKE_RESULT:-success}"
    exit 0
fi
if test "$2" = show && test "$4" = ExecCondition; then
    if test -n "$FAKE_CONDITIONS_FAILS"; then
        echo "$FAKE_CONDITIONS_FAILS" >&2
        exit 1
    fi
    printf '%s\n' "$FAKE_CONDITIONS"
    exit 0
fi
if test "$2" = show && test "$4" = DropInPaths; then
    if test -n "$FAKE_DROPINS_FAILS"; then
        echo "$FAKE_DROPINS_FAILS" >&2
        exit 1
    fi
    echo "$FAKE_DROPINS"
    exit 0
fi
if test "$2" = show; then
    if test -n "$FAKE_SHOW_FAILS"; then
        echo "$FAKE_SHOW_FAILS" >&2
        exit 1
    fi
    shift 7 # --user show -p Id -p ExecMainStartTimestampMonotonic --
    for name in "$@"; do
        for u in $FAKE_AUTOSTART_UNITS; do
            if test "${u%%=*}" = "$name"; then
                if test -n "${FAKE_TIME_FIRST:-}"; then
                    printf 'ExecMainStartTimestampMonotonic=%s\nId=%s\n\n' "${u#*=}" "$name"
                else
                    printf 'Id=%s\nExecMainStartTimestampMonotonic=%s\n\n' "$name" "${u#*=}"
                fi
            fi
        done
    done
    exit 0
fi
case " $FAKE_INACTIVE " in
    *" $3="*) state=${FAKE_INACTIVE#*"$3"=}; echo "${state%% *}"; exit 3 ;;
esac
echo active
FAKE
# busctl --user status NAME: the owner is a file of that name in
# $FAKE_OWNED holding "COMM UNIT".
cat > "$fake/busctl" <<'FAKE'
#!/bin/sh
# busctl --user get-property ... Locked: the keyring's answer, $FAKE_KEYRING
# ("b false", unlocked, by default), or fails with $FAKE_KEYRING_FAILS.
# busctl --user get-property ... org.freedesktop.portal.Desktop ...: the
# portal's Settings version, or fails with $FAKE_PORTAL_FAILS.
if test "$2" = get-property; then
    case " $* " in
        *" org.freedesktop.portal.Desktop "*)
            if test -n "$FAKE_PORTAL_FAILS"; then
                echo "$FAKE_PORTAL_FAILS" >&2
                exit 1
            fi
            echo "u 2"
            exit 0
            ;;
    esac
    if test -n "$FAKE_KEYRING_FAILS"; then
        echo "$FAKE_KEYRING_FAILS" >&2
        exit 1
    fi
    echo "${FAKE_KEYRING:-b false}"
    exit 0
fi
# busctl --user call ... ListActivatableNames: the names in
# $FAKE_ACTIVATABLE, or fails with $FAKE_ACTIVATABLE_FAILS.
if test "$2" = call; then
    if test -n "$FAKE_ACTIVATABLE_FAILS"; then
        echo "$FAKE_ACTIVATABLE_FAILS" >&2
        exit 1
    fi
    set -- $FAKE_ACTIVATABLE
    printf 'as %s' "$#"
    for n in "$@"; do printf ' "%s"' "$n"; done
    printf '\n'
    exit 0
fi
test -e "$FAKE_OWNED/$3" || { echo "Failed to get credentials: No such device or address" >&2; exit 1; }
read -r comm unit < "$FAKE_OWNED/$3"
printf 'PID=42\nComm=%s\nUserUnit=%s\n' "$comm" "$unit"
FAKE
# pgrep -u UID -x NAME: one pid per $FAKE_PROCS word (where _ stands for a
# space) that the regex NAME matches whole, or
# failing with $FAKE_PGREP_FAILS.
cat > "$fake/pgrep" <<'FAKE'
#!/bin/sh
if test -n "$FAKE_PGREP_FAILS"; then
    echo "$FAKE_PGREP_FAILS" >&2
    exit 3
fi
found=1
for p in $FAKE_PROCS; do
    # NAME is an extended regex, as in procps.
    if printf '%s\n' "$p" | tr _ ' ' | grep -Eqx -- "$4"; then
        # The pid is 100, or $FAKE_PID_NAME (- as _) if that's set.
        eval "pid=\${FAKE_PID_$(printf '%s' "$p" | tr -c 'A-Za-z0-9_' _):-100}"
        echo "$pid"
        found=0
    fi
done
exit $found
FAKE
# hyprctl configerrors prints $FAKE_CONFIGERRORS; -j monitors and -j layers
# print $FAKE_MONITORS and $FAKE_LAYERS (none of either by default), and -j
# workspaces $FAKE_WORKSPACES (home, persistent, by default). Any of them
# fails with $FAKE_HYPRCTL_FAILS.
cat > "$fake/hyprctl" <<'FAKE'
#!/bin/sh
if test -n "$FAKE_HYPRCTL_FAILS"; then
    echo "$FAKE_HYPRCTL_FAILS"
    exit 1
fi
case "$*" in
    "-j monitors") printf '%s' "${FAKE_MONITORS:-[]}" ;;
    "-j layers") printf '%s' "${FAKE_LAYERS:-{\}}" ;;
    "-j workspaces")
        if test -n "${FAKE_WORKSPACES:-}"; then
            printf '%s\n' "$FAKE_WORKSPACES"
        else
            printf '%s\n' '[{' '    "id": -1338,' '    "name": "in",' '    "monitor": "eDP-1",' \
                '    "lastwindowtitle": "\"name\": \"x\"",' '    "ispersistent": true' '},{' \
                '    "id": -1339,' '    "name": "PR-12",' '    "ispersistent": false' '}]'
        fi
        ;;
    *) printf '%s' "$FAKE_CONFIGERRORS" ;;
esac
FAKE
# dpkg-query -S PATH names the package $FAKE_PACKAGES gives for PATH's
# file name (NAME=PACKAGE words), and fails as dpkg-query does for a file no
# package owns, or with $FAKE_DPKG_FAILS as it does when it can't look.
cat > "$fake/dpkg-query" <<'FAKE'
#!/bin/sh
if test -n "$FAKE_DPKG_FAILS"; then
    echo "$FAKE_DPKG_FAILS" >&2
    exit 2
fi
for p in $FAKE_PACKAGES; do
    if test "${p%%=*}" = "${2##*/}"; then
        printf '%s: %s\n' "${p#*=}" "$2"
        exit 0
    fi
done
echo "dpkg-query: no path found matching pattern $2" >&2
exit 1
FAKE
# rpm -qf PATH answers the same way from $FAKE_RPM_PACKAGES, or fails with
# $FAKE_RPM_FAILS. pacman owns nothing. With all three on PATH, a host's
# own rpm or pacman database never enters a test.
cat > "$fake/rpm" <<'FAKE'
#!/bin/sh
if test -n "$FAKE_RPM_FAILS"; then
    echo "$FAKE_RPM_FAILS" >&2
    exit 1
fi
for p in $FAKE_RPM_PACKAGES; do
    if test "${p%%=*}" = "${4##*/}"; then
        printf '%s\n' "${p#*=}"
        exit 0
    fi
done
echo "file $4 is not owned by any package"
exit 1
FAKE
cat > "$fake/pacman" <<'FAKE'
#!/bin/sh
echo "error: No package owns $2" >&2
exit 1
FAKE
# qs --version answers as Quickshell 0.3.1, or prints $FAKE_QS_VERSION and
# exits $FAKE_QS_VERSION_STATUS. It comes before any real qs on PATH, and in
# a directory of its own, so a run can leave it off.
mkdir "$tmp/qs-bin"
# qs -c tide ipc call polkit status answers $FAKE_QS_POLKIT, and ... agent
# status $FAKE_QS_AGENT (registered by default, both), or either fails with
# $FAKE_QS_IPC_FAILS.
cat > "$tmp/qs-bin/qs" <<'FAKE'
#!/bin/sh
if test "$*" = "-c tide ipc call agent bluetooth"; then
    case " $FAKE_PROCS " in
        *" qs "*) ;;
        *) echo "No running instances for /home/user/.config/quickshell/tide/shell.qml" >&2; exit 255 ;;
    esac
    if test -n "$FAKE_QS_BT_FAILS"; then
        echo "$FAKE_QS_BT_FAILS" >&2
        exit 1
    fi
    printf '%s\n' "${FAKE_QS_BT:-registered}"
    exit 0
fi
if test "$*" = "-c tide ipc call agent status"; then
    # Only a running shell answers: no qs process is waybar's bar.
    case " $FAKE_PROCS " in
        *" qs "*) ;;
        *) echo "No running instances for /home/user/.config/quickshell/tide/shell.qml" >&2; exit 255 ;;
    esac
    if test -n "$FAKE_QS_IPC_FAILS"; then
        echo "$FAKE_QS_IPC_FAILS" >&2
        exit 1
    fi
    printf '%s\n' "${FAKE_QS_AGENT:-registered}"
    exit 0
fi
if test "$*" = "-c tide ipc call polkit status"; then
    if test -n "$FAKE_QS_IPC_FAILS"; then
        echo "$FAKE_QS_IPC_FAILS" >&2
        exit 1
    fi
    printf '%s\n' "${FAKE_QS_POLKIT:-registered}"
    exit 0
fi
printf '%s\n' "${FAKE_QS_VERSION:-Quickshell 0.3.1 (revision 1a4716c, distributed by test)}"
exit "${FAKE_QS_VERSION_STATUS:-0}"
FAKE
# tidewm's tide-msg answers --type get_outputs with $FAKE_TIDEWM_OUTPUTS
# (a 1920x1080 monitor with tide's 30 px bar by default), get_config
# with $FAKE_TIDEWM_CONFIG (no errors by default) and get_workspaces with
# $FAKE_TIDEWM_WORKSPACES (home, `in`, kept, by default); --outdated
# exits $FAKE_TIDEWM_OUTDATED (1, the one installed, by default), saying
# $FAKE_TIDEWM_VERSIONS; with $FAKE_TIDEMSG_FAILS it says that and fails.
cat > "$fake/tide-msg" <<'FAKE'
#!/bin/sh
if test -n "$FAKE_TIDEMSG_FAILS"; then
    echo "tide-msg: $FAKE_TIDEMSG_FAILS" >&2
    exit 2
fi
outputs=$FAKE_TIDEWM_OUTPUTS
test -n "$outputs" || outputs='[{"name": "eDP-1", "active": true, "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}, "window_area": {"x": 0, "y": 30, "width": 1920, "height": 1050}, "layers": [{"namespace": "wallpaper", "layer": "background", "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}, "exclusive_zone": -1}, {"namespace": "tide-bar", "layer": "top", "rect": {"x": 0, "y": 0, "width": 1920, "height": 30}, "exclusive_zone": 30}]}]'
config=$FAKE_TIDEWM_CONFIG
test -n "$config" || config='{"config": "", "path": "/c", "errors": []}'
workspaces=$FAKE_TIDEWM_WORKSPACES
test -n "$workspaces" || workspaces='[{"id": 2, "name": "in", "num": -1, "focused": true, "persistent": true}]'
case "$*" in
    "--type get_outputs") printf '%s\n' "$outputs" ;;
    "--type get_config") printf '%s\n' "$config" ;;
    "--type get_workspaces") printf '%s\n' "$workspaces" ;;
    --outdated)
        test -z "$FAKE_TIDEWM_VERSIONS" || printf '%s\n' "$FAKE_TIDEWM_VERSIONS"
        exit "${FAKE_TIDEWM_OUTDATED:-1}"
        ;;
    *) echo "tide-msg: unexpected $*" >&2; exit 2 ;;
esac
FAKE
chmod +x "$fake"/* "$tmp/qs-bin/qs"

# A healthy session: every owner in place, one of each daemon, the portal
# config installed, and no autostart unit running.
healthy() {
    rm -rf "${tmp:?}/owned" "${tmp:?}/proc" "${tmp:?}/config" "${tmp:?}/etc" "${tmp:?}/share" \
        "${tmp:?}/runtime" "${tmp:?}/datadir" "${tmp:?}/sysconf" "${tmp:?}/no-data-home"
    mkdir -p "$tmp/owned" "$tmp/config/xdg-desktop-portal" "$tmp/etc" "$tmp/share"
    echo "swaync tide.service" > "$tmp/owned/org.freedesktop.Notifications"
    echo "waybar tide.service" > "$tmp/owned/org.kde.StatusNotifierWatcher"
    echo "hypridle hypridle.service" > "$tmp/owned/org.freedesktop.ScreenSaver"
    # Every other fake pgrep match is pid 100, in tide.service.
    mkdir -p "$tmp/proc/100"
    echo "0::/user.slice/user-1000.slice/user@1000.service/session.slice/tide.service" > "$tmp/proc/100/cgroup"
    # hypridle is pid 101, in its own unit.
    mkdir -p "$tmp/proc/101"
    echo "0::/user.slice/user-1000.slice/user@1000.service/session.slice/hypridle.service" > "$tmp/proc/101/cgroup"
    printf 'HOME=/home/user\0' > "$tmp/proc/100/environ"
    cp xdg-desktop-portal/tide-portals.conf xdg-desktop-portal/tidewm-portals.conf "$tmp/config/xdg-desktop-portal/"
    # xdg-desktop-portal-wlr, which tidewm's session shares screens through,
    # as its package installs it.
    mkdir -p "$tmp/share/xdg-desktop-portal/portals"
    printf '[portal]\nDBusName=org.freedesktop.impl.portal.desktop.wlr\n' > "$tmp/share/xdg-desktop-portal/portals/wlr.portal"
    # Home's name, as the shell writes it.
    mkdir -p "$tmp/config/hypr"
    printf '%s\n' 'return {' '    home = "in",' '    in_apps = {},' '}' > "$tmp/config/hypr/tide-workspaces.lua"
    # tide's hypridle and hyprlock configs, as make install puts them.
    : > "$tmp/config/hypr/tide-hypridle.conf"
    : > "$tmp/config/hypr/tide-hyprlock.conf"
    # The lock's QML, where its unit runs it from, and its PAM file.
    mkdir -p "$tmp/home/.config/quickshell/tide" "$tmp/sysconf/pam.d"
    cp shell/lock.qml "$tmp/home/.config/quickshell/tide/"
    cp pam/tide-lock "$tmp/sysconf/pam.d/"
    # The session bus's config, laid out as dbus ships it: the standard
    # directories, then the local files under (here) $tmp/sysconf.
    mkdir -p "$tmp/datadir/dbus-1"
    bus_conf
}
# bus_conf [LINE...]: writes the session bus's config, the one doctor
# starts from, with LINEs inside <busconfig> after the shipped ones.
bus_conf() {
    {
        printf '%s\n' '<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"' \
            ' "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">' \
            '<busconfig>' '  <standard_session_servicedirs />' \
            "  <include ignore_missing=\"yes\">$tmp/sysconf/dbus-1/session.conf</include>" \
            '  <includedir>session.d</includedir>' \
            "  <includedir>$tmp/sysconf/dbus-1/session.d</includedir>" \
            "  <include ignore_missing=\"yes\">$tmp/sysconf/dbus-1/session-local.conf</include>" \
            '  <include if_selinux_enabled="yes" selinux_root_relative="yes">contexts/dbus_contexts</include>'
        printf '%s\n' "$@"
        printf '%s\n' '</busconfig>'
    } > "$tmp/datadir/dbus-1/session.conf"
}

# A Unix socket standing in for ssh-agent's socket in healthy runs, with a
# fake tide-ssh-agent --live-socket that treats only $ssh_sock as live.
ssh_sock=$tmp/ssh-agent.sock
python3 -c 'import socket, sys; s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1); s.close()' "$ssh_sock"
cat > "$fake/tide-ssh-agent" <<FAKE
#!/bin/sh
test "\$1" = --live-socket && test "\$2" = "$ssh_sock"
FAKE
chmod +x "$fake/tide-ssh-agent"

# run ENV...: runs the doctor in a tide session unless ENV says
# otherwise, with the given fakes' answers. Any command that's there, sh,
# stands in for secret-tool, openssl, tide-lock, hyprlock and ssh-agent.
run() {
    env PATH="$fake:$tmp/qs-bin:$PATH" FAKE_OWNED="$tmp/owned" FAKE_TMP="$tmp" \
        XDG_CURRENT_DESKTOP=tide:Hyprland XDG_CONFIG_HOME="$tmp/config" TIDE_PROC="$tmp/proc" HOME="$tmp/home" \
        XDG_CONFIG_DIRS="$tmp/etc" XDG_DATA_HOME="$tmp/no-data-home" XDG_DATA_DIRS="$tmp/share" \
        XDG_RUNTIME_DIR="$tmp/runtime" TIDE_DATADIR="$tmp/datadir" TIDE_SYSCONFDIR="$tmp/sysconf" TIDE_SYSFS="$tmp/sys" \
        FAKE_PROCS="hypridle swaync waybar hyprpolkitagent nm-applet" FAKE_PID_hypridle=101 TIDE_SECRET_TOOL=sh TIDE_OPENSSL=sh \
        TIDE_LOCK_PROGRAM=sh TIDE_HYPRLOCK=sh SSH_AUTH_SOCK="$ssh_sock" TIDE_SSH_AGENT_BIN=sh \
        "$@" sh "$doctor" > "$tmp/out" 2> "$tmp/err"
    status=$?
    out=$(cat "$tmp/out")
}

healthy
run
check "a healthy session exits 0" test "$status" -eq 0
check "a healthy session says so" test "$out" = "No problems found."

run XDG_CURRENT_DESKTOP=GNOME
check "outside tide it exits 2" test "$status" -eq 2

check "outside tide it says why" contains "$(cat "$tmp/err")" "not in a tide session"

# On KDE Plasma, only tide's launcher there (SPEC.md §8.5).
healthy
cp shell/kde.qml "$tmp/home/.config/quickshell/tide/"
run XDG_CURRENT_DESKTOP=KDE
check "on Plasma, a running launcher exits 0" test "$status" -eq 0
check "and says so" test "$out" = "No problems found."
run XDG_CURRENT_DESKTOP=KDE FAKE_INACTIVE="tide-kde.service=inactive"
check "on Plasma, a launcher that isn't running is a problem" test "$status" -eq 1
check "and says how to start it, and nothing of tide's own units" test "$out" = "tide-kde.service is inactive, so Meta+Space has no launcher: \`systemctl --user enable --now tide-kde.service\`, as \`setup\` does; \`journalctl --user -u tide-kde.service\` says why it stopped"
run XDG_CURRENT_DESKTOP=KDE FAKE_LOADSTATE="tide-kde.service=not-found"
check "on Plasma, a launcher unit that isn't installed is a problem" \
    test "$out" = "tide-kde.service isn't installed, so Meta+Space has no launcher: run \`make install\` in the tide checkout, then \`systemctl --user daemon-reload\`"
rm "$tmp/home/.config/quickshell/tide/kde.qml"
run XDG_CURRENT_DESKTOP=KDE
check "on Plasma, a missing kde.qml is a problem" test "$status" -eq 1
check "and names it, with the fix" \
    test "$out" = "$tmp/home/.config/quickshell/tide/kde.qml isn't installed, so tide-kde.service has nothing to run: run \`make install\` in the tide checkout"

healthy
run XDG_CURRENT_DESKTOP=tidewm:tide FAKE_WANTS="tide-fcitx5.service"
check "a shell the session doesn't start is a problem" test "$status" -eq 1
check "and says what that costs and how to fix it" contains "$out" \
    "tide.service doesn't start with the tide (tidewm) session (wayland-session@tide\\x2dtidewm.target doesn't want it), so the shell starts only when an app key asks for it, after nm-applet and the other autostart apps: \`systemctl --user reenable tide.service\`, as \`setup\` does"
check "and the clipboard's too" contains "$out" \
    "tide-clipboard.service doesn't start with the tide (tidewm) session (wayland-session@tide\\x2dtidewm.target doesn't want it), so Super+V keeps no history"
check "and asks about the target uwsm starts, its name's - escaped as systemd does" \
    test "$(cat "$tmp/wants-target" 2>/dev/null)" = 'wayland-session@tide\x2dtidewm.target'
run FAKE_WANTS_FAILS="Failed to connect to bus"
check "a manager that won't say is a problem too" contains "$out" "couldn't ask which units wayland-session@tide\\x2dhyprland.target starts (Failed to connect to bus)"

healthy
run FAKE_PORTAL_FAILS="Failed to get property version: Connection timed out"
check "a portal that doesn't answer is a problem" test "$status" -eq 1
check "and says what apps wait for, and where to look" \
    test "$out" = "xdg-desktop-portal didn't answer in 5 s (Failed to get property version: Connection timed out), so apps wait up to 25 s for it as they open: \`journalctl --user -b -u xdg-desktop-portal.service\` says why"
run XDG_CURRENT_DESKTOP=tidewm:tide FAKE_PORTAL_FAILS="Failed to get property version: Connection timed out"
check "in tidewm's session too" contains "$out" "xdg-desktop-portal didn't answer in 5 s"

healthy
run FAKE_BUS_UNIT=dbus.service
check "dbus-daemon as the session bus is a problem" test "$status" -eq 1
check "and says what it costs and that setup switches it" \
    test "$out" = "dbus-daemon runs the session bus, so logging in right after logging out can leave apps waiting 2 minutes for the portal: \`setup\` switches it to dbus-broker, after a reboot"
run FAKE_BUS_UNIT_FAILS="Failed to connect to bus: No medium found"
check "a session bus that can't be named is a problem" \
    test "$out" = "couldn't ask which program runs the session bus (Failed to connect to bus: No medium found): \`systemctl --user status dbus.service\` says"

healthy
run FAKE_KEYRING="b true"
check "a locked keyring is a problem" test "$status" -eq 1
check "and says how logging in unlocks it" contains "$out" "the keyring is locked, so Chrome and saved Wi-Fi passwords ask for it again: logging in unlocks it only if the login manager's PAM stack has pam_gnome_keyring"
healthy
run FAKE_KEYRING_FAILS="Failed to get property Locked: The name org.freedesktop.secrets was not provided by any .service files"
check "no keyring is a problem" test "$status" -eq 1
check "and says busctl's error and how to look" contains "$out" "couldn't ask the keyring whether it's unlocked (Failed to get property Locked: The name org.freedesktop.secrets was not provided by any .service files)"

# The home workspace (SPEC.md §6.5).
rm "$tmp/config/hypr/tide-workspaces.lua"
run
check "no tide-workspaces.lua is a problem" test "$status" -eq 1
check "and says the shell writes it" contains "$out" "tide-workspaces.lua, so conf doesn't know which workspace is home: is tide's shell running?"
printf 'return {}\n' > "$tmp/config/hypr/tide-workspaces.lua"
run
check "a tide-workspaces.lua naming no home is a problem" contains "$out" "couldn't read home's name from $tmp/config/hypr/tide-workspaces.lua"
printf '%s\n' 'return {' '    home = "PR-12",' '}' > "$tmp/config/hypr/tide-workspaces.lua"
run
check "a home that isn't persistent is a problem, naming conf" \
    contains "$out" "home (PR-12) isn't persistent, so it goes when it's left empty and its apps' rules may be missing: update conf"
printf '%s\n' 'return {' '    home = "ho\"me",' '}' > "$tmp/config/hypr/tide-workspaces.lua"
run
check "a missing home is a problem, naming it and conf" \
    contains "$out" "there's no home workspace (ho\"me), so its apps open where you are: update conf"
run FAKE_WORKSPACES='[{
    "id": -1338,
    "name": "ho\"me",
    "ispersistent": true
}]'
check "a home whose name has a quote is found" test "$status" -eq 0
healthy

run FAKE_INACTIVE="hypridle.service=failed"
check "a failed unit is a problem" test "$status" -eq 1
check "a failed unit is named, with where to look" \
    contains "$out" "hypridle.service is failed, so idle, suspend and Super+L don't lock the session: see \`systemctl --user status hypridle.service\`"
run FAKE_INACTIVE="tide.service=failed"
check "a failed shell is named, with where to look" \
    contains "$out" "tide.service is failed: see \`systemctl --user status tide.service\`"

# hypridle skipped at login by a drop-in's ExecCondition= (Result=
# exec-condition): the drop-in whose condition systemd says failed is
# named, matched by its command, and not tide's own, one whose condition
# passed, or one with none.
d=$tmp/units/hypridle.service.d
mkdir -p "$d"
printf '%s\n' '[Service]' "ExecCondition=/bin/sh -c 'case \":\$\${XDG_CURRENT_DESKTOP}:\" in *:tide:*) ;; *) exit 1 ;; esac'" > "$d/tide.conf"
printf '%s\n' '[Service]' "ExecCondition=/bin/sh -c 'case \":\$\${XDG_CURRENT_DESKTOP}:\" in *:quickspace:*) ;; *) exit 1 ;; esac'" > "$d/quickspace.conf"
printf '%s\n' '[Service]' 'ExecCondition=/usr/bin/true' > "$d/passes.conf"
printf '%s\n' '[Service]' 'TimeoutStartSec=20' > "$d/timeout.conf"
# How systemd shows each condition: unquoted, $$ unescaped, with how it
# exited. TIDE and QUICKSPACE say which desktop the case allows.
# A fourth argument, yes, marks a condition whose failure is ignored
# (ExecCondition=-...).
condition() {
    printf '{ path=%s ; argv[]=%s ; ignore_errors=%s ; start_time=[Thu 2026-11-05 09:00:00 UTC] ; stop_time=[Thu 2026-11-05 09:00:00 UTC] ; pid=900 ; code=exited ; status=%s }\n' "$1" "$2" "${4:-no}" "$3"
}
# shellcheck disable=SC2016  # the ${...} is systemd's text, not ours
tide_cond=$(condition /bin/sh '/bin/sh -c case ":${XDG_CURRENT_DESKTOP}:" in *:tide:*) ;; *) exit 1 ;; esac' 0)
# shellcheck disable=SC2016  # the ${...} is systemd's text, not ours
qs_cond=$(condition /bin/sh '/bin/sh -c case ":${XDG_CURRENT_DESKTOP}:" in *:quickspace:*) ;; *) exit 1 ;; esac' 1)
true_cond=$(condition /usr/bin/true /usr/bin/true 0)
all_dropins="$d/tide.conf $d/passes.conf $d/quickspace.conf $d/timeout.conf"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$tide_cond$nl$true_cond$nl$qs_cond" FAKE_DROPINS="$all_dropins"
check "a skipped hypridle is a problem" test "$status" -eq 1
check "a skipped hypridle names the drop-in whose condition failed, and what to do" \
    contains "$out" "hypridle.service was skipped at login by the ExecCondition= in $d/quickspace.conf, so idle, suspend and Super+L don't lock the session: remove it if no other session needs it, then \`systemctl --user daemon-reload\` and \`systemctl --user start hypridle.service\`"
check "but not tide's own, which passed" lacks "$out" "$d/tide.conf"
check "or one whose condition passed" lacks "$out" "passes.conf"
check "or one with no condition" lacks "$out" "timeout.conf"
check "and not as merely inactive" lacks "$out" "hypridle.service is inactive"
# Skipped by tide's own condition: XDG_CURRENT_DESKTOP lacked tide when it
# started. A condition that passed elsewhere isn't blamed.
# shellcheck disable=SC2016  # the ${...} is systemd's text, not ours
tide_failed=$(condition /bin/sh '/bin/sh -c case ":${XDG_CURRENT_DESKTOP}:" in *:tide:*) ;; *) exit 1 ;; esac' 1)
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$true_cond$nl$tide_failed" FAKE_DROPINS="$d/passes.conf $d/tide.conf"
check "a hypridle skipped by tide's own condition says so" \
    contains "$out" "hypridle.service was skipped at login by tide's own ExecCondition=, which runs it only where XDG_CURRENT_DESKTOP has tide, so idle, suspend and Super+L don't lock the session"
check "and blames no other drop-in" lacks "$out" "passes.conf"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT_FAILS="Failed to connect to bus"
check "a Result that can't be read is reported, not taken for no skip" \
    contains "$out" "hypridle.service is inactive, so idle, suspend and Super+L don't lock the session, and whether a condition skipped it isn't known (Failed to connect to bus)"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition FAKE_CONDITIONS_FAILS="Failed to connect to bus"
check "conditions that can't be read are reported" \
    contains "$out" "hypridle.service was skipped at login by an ExecCondition=, so idle, suspend and Super+L don't lock the session, and which one isn't known (Failed to connect to bus)"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition FAKE_CONDITIONS="$true_cond"
check "with no failed condition recorded, nothing is blamed" \
    contains "$out" "and systemd doesn't say which"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$qs_cond" FAKE_DROPINS_FAILS="Failed to connect to bus"
check "drop-ins that can't be listed are reported, with the condition" \
    contains "$out" "skipped at login by its ExecCondition= \`/bin/sh -c case \":\${XDG_CURRENT_DESKTOP}:\" in *:quickspace:*) ;; *) exit 1 ;; esac\`, so idle, suspend and Super+L don't lock the session, and its drop-ins couldn't be listed (Failed to connect to bus)"
# A drop-in that can't be read (a directory, here, which even root can't
# grep) is named, and isn't taken for one with no condition.
mkdir "$d/unreadable.conf"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$qs_cond" FAKE_DROPINS="$d/unreadable.conf"
check "a drop-in that can't be read is reported" \
    contains "$out" "couldn't read $d/unreadable.conf ("
check "and nothing else is blamed for want of it" lacks "$out" "no drop-in has it"
# A drop-in deleted since systemd read it still counts until a reload.
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$qs_cond" FAKE_DROPINS="$d/deleted.conf"
check "a drop-in deleted since systemd read it says to reload" \
    contains "$out" "$d/deleted.conf is gone, but systemd still has it for hypridle.service: \`systemctl --user daemon-reload\`, then \`systemctl --user start hypridle.service\`"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$qs_cond" FAKE_DROPINS="$d/tide.conf $d/timeout.conf"
check "a failed condition in no drop-in says so" contains "$out" "and no drop-in has it"
# Conditions that differ only in an operator aren't the same: = passed and
# != failed, and only the drop-in with != is named, whichever comes first.
# shellcheck disable=SC2016  # the $XDG_... is the drop-in's, not ours
printf '%s\n' '[Service]' 'ExecCondition=test "$XDG_CURRENT_DESKTOP" = tide' > "$d/is.conf"
# shellcheck disable=SC2016  # as above
printf '%s\n' '[Service]' 'ExecCondition=test "$XDG_CURRENT_DESKTOP" != tide' > "$d/isnt.conf"
# shellcheck disable=SC2016  # the $XDG_... is systemd's text, not ours
is_cond=$(condition /usr/bin/test 'test $XDG_CURRENT_DESKTOP = tide' 0)
# shellcheck disable=SC2016  # as above
isnt_cond=$(condition /usr/bin/test 'test $XDG_CURRENT_DESKTOP != tide' 1)
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$is_cond$nl$isnt_cond" FAKE_DROPINS="$d/is.conf $d/isnt.conf"
check "conditions differing in an operator are told apart" \
    contains "$out" "by the ExecCondition= in $d/isnt.conf,"
check "and the one that passed isn't named" lacks "$out" "$d/is.conf"
# A failure that's ignored (ExecCondition=-...) is a yes to systemd, so a
# later condition is the one that skipped it.
printf '%s\n' '[Service]' 'ExecCondition=-/usr/bin/false' > "$d/ignored.conf"
ignored_cond=$(condition /usr/bin/false /usr/bin/false 1 yes)
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$ignored_cond$nl$qs_cond" FAKE_DROPINS="$d/ignored.conf $d/quickspace.conf"
check "a condition whose failure is ignored isn't blamed" lacks "$out" "ignored.conf"
check "the one after it that skipped hypridle is" \
    contains "$out" "by the ExecCondition= in $d/quickspace.conf,"
# The same failed condition in two drop-ins names both, as candidates.
cp "$d/quickspace.conf" "$d/quickspace-copy.conf"
run FAKE_INACTIVE="hypridle.service=inactive" FAKE_RESULT=exec-condition \
    FAKE_CONDITIONS="$qs_cond" FAKE_DROPINS="$d/quickspace.conf $d/quickspace-copy.conf"
check "the same condition in two drop-ins names both" \
    contains "$out" "which each of these has: $d/quickspace.conf $d/quickspace-copy.conf, so idle, suspend and Super+L don't lock the session: remove it from those no other session needs"
rm -rf "$tmp/units"

# The clipboard history (§8.4): secret-tool and openssl, and the unit that
# feeds it.
run TIDE_SECRET_TOOL=no-such-secret-tool
check "no secret-tool is a problem" test "$status" -eq 1
check "no secret-tool is named, with its package" \
    contains "$out" "no-such-secret-tool isn't installed, so Super+V keeps no clipboard history: install the libsecret-tools package"
run TIDE_OPENSSL=no-such-openssl
check "no openssl is named, with its package" \
    contains "$out" "no-such-openssl isn't installed, so Super+V keeps no clipboard history: install the openssl package"
run FAKE_INACTIVE="tide-clipboard.service=inactive"
check "a stopped history unit is a problem" test "$status" -eq 1
check "a stopped history unit is named, with the fix" \
    contains "$out" "tide-clipboard.service is inactive, so what you copy doesn't reach Super+V's history: \`systemctl --user enable --now tide-clipboard.service\`"

# The lock (§10): its unit, its QML and its PAM file, each a lock that
# never comes or never unlocks if it's missing.
run FAKE_LOADSTATE="tide-lock.service=not-found"
check "an uninstalled lock unit is a problem" test "$status" -eq 1
check "an uninstalled lock unit is named, with the fix" \
    contains "$out" "tide-lock.service isn't installed, so nothing locks the session: run \`make install\` in the tide checkout, then \`systemctl --user daemon-reload\`"
run FAKE_LOADSTATE="tide-lock.service=masked"
check "a masked lock unit is named, with the fix" \
    contains "$out" "tide-lock.service is masked, so nothing locks the session: \`systemctl --user unmask tide-lock.service\`"
run FAKE_LOADSTATE="tide-lock.service=bad-setting"
check "a lock unit that won't load says where to look" \
    contains "$out" "tide-lock.service is bad-setting, so the session can't lock: \`systemctl --user status tide-lock.service\` says why"
run FAKE_LOADSTATE_FAILS="Failed to connect to bus"
check "a lock unit systemd can't be asked about is reported" \
    contains "$out" "couldn't check that tide-lock.service is installed (Failed to connect to bus), so whether the session can lock isn't known"
run FAKE_INACTIVE="tide-lock.service=failed"
check "a failed last lock is a problem" test "$status" -eq 1
check "a failed last lock says where to look" \
    contains "$out" "the last lock failed (tide-lock.service is failed): \`journalctl --user -u tide-lock.service\` says why"
run FAKE_INACTIVE="tide-lock.service=inactive"
check "an unlocked session is no problem" test "$out" = "No problems found."
rm "$tmp/home/.config/quickshell/tide/lock.qml"
run
check "a missing lock.qml is a problem" test "$status" -eq 1
check "a missing lock.qml is named, with the fix" \
    contains "$out" "$tmp/home/.config/quickshell/tide/lock.qml isn't installed, so tide-lock.service has nothing to run and the session can't lock: run \`make install\` in the tide checkout"
healthy
rm "$tmp/sysconf/pam.d/tide-lock"
run
check "a missing lock PAM file is a problem" test "$status" -eq 1
check "a missing lock PAM file is named, with the fix" \
    contains "$out" "$tmp/sysconf/pam.d/tide-lock isn't installed, so the lock checks the password with PAM's \`other\` service, which may refuse every password: run \`make build\`, then \`sudo make install-session PREFIX=/usr\`, in the tide checkout"
healthy
chmod 000 "$tmp/sysconf/pam.d/tide-lock"
if ! cat "$tmp/sysconf/pam.d/tide-lock" >/dev/null 2>&1; then
    run
    check "an unreadable lock PAM file is named, with the fix" \
        contains "$out" "couldn't read $tmp/sysconf/pam.d/tide-lock, which the lock reads as you to check the password, so it may never unlock: \`sudo chmod 644 $tmp/sysconf/pam.d/tide-lock\`"
fi # root reads it anyway
chmod 644 "$tmp/sysconf/pam.d/tide-lock"
healthy

# The lock's fallback (§10): hyprlock, from tide-lock.service's OnFailure=,
# so a lock that fails still locks the session.
run TIDE_LOCK_PROGRAM=no-such-tide-lock
check "no tide-lock is a problem" test "$status" -eq 1
check "no tide-lock is named, with the fix" \
    contains "$out" "no-such-tide-lock isn't installed, so every lock is the fallback's, hyprlock: run \`make build\`, then \`sudo make install-session PREFIX=/usr\`, in the tide checkout"
run TIDE_HYPRLOCK=no-such-hyprlock
check "no hyprlock is a problem" test "$status" -eq 1
check "no hyprlock is named, with the fix" \
    contains "$out" "no-such-hyprlock isn't installed, so a lock that fails leaves the session unlocked: install the hyprlock package (scripts' \`setup\` does)"
run FAKE_LOADSTATE="tide-lock-fallback.service=not-found"
check "an uninstalled fallback unit is a problem" test "$status" -eq 1
check "an uninstalled fallback unit is named, with the fix" \
    contains "$out" "tide-lock-fallback.service isn't installed, so a lock that fails leaves the session unlocked: run \`make install\` in the tide checkout, then \`systemctl --user daemon-reload\`"
run FAKE_LOADSTATE="tide-lock-fallback.service=masked"
check "a masked fallback unit is named, with the fix" \
    contains "$out" "tide-lock-fallback.service is masked, so a lock that fails leaves the session unlocked: \`systemctl --user unmask tide-lock-fallback.service\`"
run FAKE_LOADSTATE="tide-lock-fallback.service=bad-setting"
check "a fallback unit that won't load says where to look" \
    contains "$out" "tide-lock-fallback.service is bad-setting, so a lock that fails may leave the session unlocked: \`systemctl --user status tide-lock-fallback.service\` says why"
run FAKE_LOADSTATE_FAILS="Failed to connect to bus"
check "a fallback unit systemd can't be asked about is reported" \
    contains "$out" "couldn't check that tide-lock-fallback.service is installed (Failed to connect to bus), so whether a failed lock still locks the session isn't known"
run FAKE_INACTIVE="tide-lock-fallback.service=failed"
check "a failed fallback is a problem" test "$status" -eq 1
check "a failed fallback says where to look" \
    contains "$out" "the fallback lock failed too (tide-lock-fallback.service is failed), so the session may not have locked: \`journalctl --user -u tide-lock-fallback.service\` says why"
run FAKE_INACTIVE="tide-lock-fallback.service=inactive"
check "an unused fallback is no problem" test "$out" = "No problems found."

# A Quickshell older than 0.3 can't load tide's shell (Debian's 0.2.1),
# so tide-shell runs waybar, and says so only in its log.
run FAKE_QS_VERSION="quickshell 0.2.1, revision 0000000, distributed by: Debian"
check "an old Quickshell is a problem" test "$status" -eq 1
check "an old Quickshell is named, with the fix" \
    contains "$out" "qs ($tmp/qs-bin/qs) is Quickshell 0.2.1, and tide's shell needs 0.3 or newer, so the bar is waybar and the lock is hyprlock: install a newer Quickshell (on Debian and Ubuntu, \`setup\` builds one), then \`systemctl --user restart tide.service\`"
run FAKE_QS_VERSION="Quickshell 0.3.0 (revision 0000000, distributed by Ubuntu)"
check "Quickshell 0.3.0 is no problem" test "$out" = "No problems found."
run FAKE_QS_VERSION="Quickshell nightly"
check "an unreadable Quickshell version is a problem" \
    contains "$out" "couldn't tell which Quickshell $tmp/qs-bin/qs is (qs --version printed 'Quickshell nightly'), so the version check is skipped"
run FAKE_QS_VERSION="qs: cannot open display" FAKE_QS_VERSION_STATUS=1
check "a failing qs --version is a problem" \
    contains "$out" "couldn't tell which Quickshell $tmp/qs-bin/qs is (qs --version: qs: cannot open display), so the version check is skipped"

healthy
rm "$tmp/owned/org.freedesktop.ScreenSaver"
run
check "a missing owner is reported with busctl's error" \
    contains "$out" "org.freedesktop.ScreenSaver has no owner (Failed to get credentials: No such device or address): hypridle.service should own it"

healthy
echo "dunst app-dunst@autostart.service" > "$tmp/owned/org.freedesktop.Notifications"
run
check "a name owned by the wrong unit names the owner" \
    contains "$out" "org.freedesktop.Notifications is owned by dunst in app-dunst@autostart.service, not tide.service"

# Activation files: service DIR NAME [LINE...] writes DIR/dbus-1/services/
# NAME, declaring the name LINEs name.
service() {
    mkdir -p "$1/dbus-1/services"
    _file=$1/dbus-1/services/$2
    shift 2
    printf '[D-BUS Service]\n' > "$_file"
    printf '%s\n' "$@" >> "$_file"
}
dunst() {
    service "$1" org.knopwob.dunst.service Name=org.freedesktop.Notifications \
        Exec=/usr/bin/dunst SystemdService=dunst.service
}
healthy
dunst "$tmp/datadir"
service "$tmp/datadir" org.knopwob.other.service Name=org.knopwob.dunst Exec=/usr/bin/other
run FAKE_PACKAGES="org.knopwob.dunst.service=dunst"
check "an activatable rival is a problem" test "$status" -eq 1
check "an activatable rival is named by its unit, file and package, with the fix" \
    contains "$out" "$tmp/datadir/dbus-1/services/org.knopwob.dunst.service (from the dunst package) lets D-Bus start dunst.service whenever org.freedesktop.Notifications has no owner, and it would then keep the name from tide: \`systemctl --user mask dunst.service\`"
check "an activation file for another name isn't a problem" test -z "$(grep 'other' "$tmp/out")"
run
check "an activation file no package owns is named alone" \
    contains "$out" "$tmp/datadir/dbus-1/services/org.knopwob.dunst.service lets D-Bus start dunst.service"
run FAKE_LOADSTATE="dunst.service=masked"
check "an activation file whose unit is masked starts nothing" test "$out" = "No problems found."
run FAKE_LOADSTATE="dunst.service=not-found"
check "an activation file whose unit isn't installed starts nothing" test "$out" = "No problems found."
run FAKE_LOADSTATE_FAILS="Failed to connect to bus"
check "failing to read a unit's state is reported, not taken as masked" \
    contains "$out" "couldn't check whether dunst.service is masked (Failed to connect to bus), so $tmp/datadir/dbus-1/services/org.knopwob.dunst.service may let D-Bus start it whenever org.freedesktop.Notifications has no owner"

healthy
service "$tmp/share" org.xfce.xfce4-notifyd.Notifications.service \
    "Name = org.freedesktop.Notifications" "Exec = /usr/lib/xfce4/notifyd/xfce4-notifyd --replace"
run FAKE_PACKAGES="org.xfce.xfce4-notifyd.Notifications.service=xfce4-notifyd"
check "one with no unit is named by its command, with the package to remove" \
    contains "$out" "$tmp/share/dbus-1/services/org.xfce.xfce4-notifyd.Notifications.service (from the xfce4-notifyd package) lets D-Bus start /usr/lib/xfce4/notifyd/xfce4-notifyd whenever org.freedesktop.Notifications has no owner, and it would then keep the name from tide; it has no unit to mask: remove the xfce4-notifyd package"
run
check "one with no unit and no package is the file to remove" \
    contains "$out" "$tmp/share/dbus-1/services/org.xfce.xfce4-notifyd.Notifications.service lets D-Bus start /usr/lib/xfce4/notifyd/xfce4-notifyd whenever org.freedesktop.Notifications has no owner, and it would then keep the name from tide; it has no unit to mask: remove that file"
run FAKE_DPKG_FAILS="dpkg-query: error: parsing file '/var/lib/dpkg/status' near line 9"
check "a package lookup that fails is reported, not taken for no package" \
    contains "$out" "(which package ships it couldn't be told: dpkg-query: error: parsing file '/var/lib/dpkg/status' near line 9)"
check "a package lookup that fails doesn't say to remove the file alone" \
    contains "$out" "it has no unit to mask: remove the package that ships it, or the file if none does"
run FAKE_RPM_PACKAGES="org.xfce.xfce4-notifyd.Notifications.service=xfce4-notifyd"
check "a file dpkg doesn't know is looked up in rpm too" \
    contains "$out" "(from the xfce4-notifyd package) lets D-Bus start /usr/lib/xfce4/notifyd/xfce4-notifyd"
run FAKE_RPM_FAILS="error: cannot open Packages database in /var/lib/rpm"
check "one manager failing, with none owning the file, is a failed lookup" \
    contains "$out" "(which package ships it couldn't be told: error: cannot open Packages database in /var/lib/rpm)"


healthy
service "$tmp/datadir" org.kde.plasma.Notifications.service Name=org.freedesktop.Notifications \
    "Exec=/usr/bin/plasma_waitforname org.freedesktop.Notifications"
run
check "KDE's plasma_waitforname entry starts nothing" test "$out" = "No problems found."
service "$tmp/datadir" org.example.Wrapped.service Name=org.freedesktop.Notifications \
    "Exec=/usr/bin/env HELPER=plasma_waitforname /usr/bin/dunst"
service "$tmp/datadir" org.example.False.service Name=org.freedesktop.Notifications \
    "Exec=/home/user/bin/false"
run
check "plasma_waitforname as another command's argument isn't KDE's" \
    contains "$out" "$tmp/datadir/dbus-1/services/org.example.Wrapped.service lets D-Bus start /usr/bin/env"
check "a script named false isn't an override" \
    contains "$out" "$tmp/datadir/dbus-1/services/org.example.False.service lets D-Bus start /home/user/bin/false"

# Which file the bus uses can't be told from outside (an arbitrary pick in
# one directory, a cached XDG_RUNTIME_DIR), so every one is judged and none
# shadows another.
healthy
dunst "$tmp/datadir"
service "$tmp/no-data-home" quiet.service Name=org.freedesktop.Notifications Exec=/bin/false
run
check "an Exec=false override is no problem itself" test -z "$(grep 'quiet.service' "$tmp/out")"
check "an override doesn't excuse the rival it would shadow" \
    contains "$out" "$tmp/datadir/dbus-1/services/org.knopwob.dunst.service lets D-Bus start dunst.service"
service "$tmp/no-data-home" quiet.service Name=org.freedesktop.Notifications Exec=/bin/false SystemdService=quiet.service
run
check "Exec=false doesn't stop a unit from being activated" \
    contains "$out" "$tmp/no-data-home/dbus-1/services/quiet.service lets D-Bus start quiet.service"
rm -r "$tmp/no-data-home"
service "$tmp/runtime" org.freedesktop.Notifications.service Name=org.freedesktop.Notifications Exec=/usr/bin/swaync SystemdService=swaync.service
service "$tmp/runtime" misnamed.service Name=org.freedesktop.Notifications Exec=/usr/bin/mako
run FAKE_LOADSTATE="dunst.service=masked"
check "a file in XDG_RUNTIME_DIR named after its name is judged" \
    contains "$out" "$tmp/runtime/dbus-1/services/org.freedesktop.Notifications.service lets D-Bus start swaync.service"
check "so is a misnamed one, which dbus-broker loads though dbus-daemon doesn't" \
    contains "$out" "$tmp/runtime/dbus-1/services/misnamed.service lets D-Bus start /usr/bin/mako"
rm -r "$tmp/runtime"
dunst "$tmp/share"
chmod 000 "$tmp/share/dbus-1/services/org.knopwob.dunst.service"
if ! cat "$tmp/share/dbus-1/services/org.knopwob.dunst.service" >/dev/null 2>&1; then
    run FAKE_LOADSTATE="dunst.service=masked"
    check "an unreadable activation file is reported, not passed over" \
        contains "$out" "couldn't read $tmp/share/dbus-1/services/org.knopwob.dunst.service, so the activatable-services check is incomplete"
fi # root reads it anyway
rm -f "$tmp/share/dbus-1/services/org.knopwob.dunst.service"
dunst "$tmp/share"
chmod 000 "$tmp/share/dbus-1/services"
if ! ls "$tmp/share/dbus-1/services" >/dev/null 2>&1; then
    run FAKE_LOADSTATE="dunst.service=masked"
    check "a service directory that can't be listed is reported, not taken for empty" \
        contains "$out" "couldn't list $tmp/share/dbus-1/services, so the activatable-services check is incomplete"
fi # root lists it anyway
chmod 755 "$tmp/share/dbus-1/services"
rm -f "$tmp/share/dbus-1/services/org.knopwob.dunst.service"
service "$tmp/share" swaync.service Name=org.freedesktop.Notifications Exec=/usr/bin/swaync SystemdService=swaync.service
run
check "files in every directory are judged" \
    test "$(grep -c 'lets D-Bus start' "$tmp/out")" -eq 2
run FAKE_LOADSTATE="swaync.service=masked dunst.service=masked"
check "every file masked is no problem" test "$out" = "No problems found."
service "$tmp/datadir" org.erikreider.swaync.service Name=org.freedesktop.Notifications Exec=/usr/bin/swaync SystemdService=swaync-other.service
run FAKE_LOADSTATE="swaync.service=masked dunst.service=masked"
check "a second file in one directory is judged too, whichever the bus picks" \
    contains "$out" "$tmp/datadir/dbus-1/services/org.erikreider.swaync.service lets D-Bus start swaync-other.service"

# The bus config can add service directories, through its includes,
# absolute or relative: to the file naming them for dbus-daemon, and to
# the home directory for dbus-broker. It's read as XML, as the buses read
# it: a commented-out one isn't one, and neither is one spread over lines,
# since neither bus trims an element's text.
healthy
mkdir -p "$tmp/sysconf/dbus-1/session.d" "$tmp/datadir/dbus-1/session.d/more" "$tmp/extra" \
    "$tmp/nested" "$tmp/commented" "$tmp/spread" "$tmp/home/more"
printf '<busconfig>\n  <servicedir>%s</servicedir>\n  <!-- <servicedir>%s</servicedir> -->\n  <servicedir>\n    %s\n  </servicedir>\n</busconfig>\n' \
    "$tmp/extra" "$tmp/commented" "$tmp/spread" > "$tmp/sysconf/dbus-1/session-local.conf"
printf '<busconfig><servicedir>more</servicedir></busconfig>\n' > "$tmp/datadir/dbus-1/session.d/more.conf"
printf '<busconfig><include>%s</include></busconfig>\n' "$tmp/nested/inner.xml" \
    > "$tmp/sysconf/dbus-1/session.d/outer.conf"
printf '<busconfig><servicedir>%s</servicedir><include>%s</include></busconfig>\n' \
    "$tmp/nested" "$tmp/sysconf/dbus-1/session.d/outer.conf" > "$tmp/nested/inner.xml"
printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/mako\n' > "$tmp/extra/mako.service"
printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/fnott\n' \
    > "$tmp/datadir/dbus-1/session.d/more/fnott.service"
printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/dunst\n' > "$tmp/home/more/dunst.service"
printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/nested\n' > "$tmp/nested/nested.service"
printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/commented\n' > "$tmp/commented/commented.service"
printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/spread\n' > "$tmp/spread/spread.service"
run HOME="$tmp/home"
check "a service directory the bus config's included file adds is searched" \
    contains "$out" "$tmp/extra/mako.service lets D-Bus start /usr/bin/mako"
check "a relative one is searched relative to the file naming it" \
    contains "$out" "$tmp/datadir/dbus-1/session.d/more/fnott.service lets D-Bus start /usr/bin/fnott"
check "and relative to the home directory" \
    contains "$out" "$tmp/home/more/dunst.service lets D-Bus start /usr/bin/dunst"
check "includes are followed through an includedir, and a cycle ends" \
    contains "$out" "$tmp/nested/nested.service lets D-Bus start /usr/bin/nested"
check "a commented-out service directory isn't searched" test -z "$(grep commented "$tmp/out")"
check "nor is one spread over lines" test -z "$(grep spread "$tmp/out")"
rm "$tmp/extra/mako.service" "$tmp/datadir/dbus-1/session.d/more/fnott.service" "$tmp/nested/nested.service" \
    "$tmp/home/more/dunst.service"
run HOME="$tmp/home"
check "a bus config adding only clean directories is no problem" test "$out" = "No problems found."
chmod 000 "$tmp/sysconf/dbus-1/session-local.conf"
if ! cat "$tmp/sysconf/dbus-1/session-local.conf" >/dev/null 2>&1; then
    run
    check "an unreadable bus config file is reported" \
        contains "$out" "couldn't read $tmp/sysconf/dbus-1/session-local.conf (Permission denied) while reading the session bus's config, so the activatable-services check may miss a service directory it adds"
fi # root reads it anyway
chmod 644 "$tmp/sysconf/dbus-1/session-local.conf"
chmod 000 "$tmp/sysconf/dbus-1/session.d"
if ! ls "$tmp/sysconf/dbus-1/session.d" >/dev/null 2>&1; then
    run
    check "an unreadable bus config directory is reported" \
        contains "$out" "couldn't read $tmp/sysconf/dbus-1/session.d (Permission denied) while reading"
fi # root lists it anyway
chmod 755 "$tmp/sysconf/dbus-1/session.d"
printf '<busconfig><servicedir>\n' > "$tmp/sysconf/dbus-1/session-local.conf"
run
check "a bus config file that isn't XML is reported" \
    contains "$out" "couldn't read $tmp/sysconf/dbus-1/session-local.conf (not valid XML:"
bus_conf "  <include>$tmp/sysconf/dbus-1/gone.conf</include>"
rm "$tmp/sysconf/dbus-1/session-local.conf"
run
check "a missing include is reported" \
    contains "$out" "couldn't read $tmp/sysconf/dbus-1/gone.conf (it doesn't exist) while reading"
check "a missing ignore_missing one isn't" test -z "$(grep session-local "$tmp/out")"

# SELinux decides two of the includes, as libselinux decides it for both
# buses: one marked if_selinux_enabled is read only while selinuxfs is
# mounted and SELinux's config exists, and one marked selinux_root_relative
# is relative to the policy root SELINUXTYPE names.
healthy
mkdir -p "$tmp/selinux-only" "$tmp/sysconf/selinux/mls/contexts" "$tmp/proc/self"
bus_conf "  <include if_selinux_enabled=\"yes\">$tmp/selinux-only.conf</include>"
printf '<busconfig><servicedir>%s</servicedir></busconfig>\n' "$tmp/selinux-only" > "$tmp/selinux-only.conf"
printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/gated\n' > "$tmp/selinux-only/gated.service"
printf '<busconfig><servicedir>%s</servicedir></busconfig>\n' "$tmp/selinux-only" \
    > "$tmp/sysconf/selinux/mls/contexts/dbus_contexts"
printf 'proc /proc proc rw 0 0\n' > "$tmp/proc/self/mounts"
printf '# SELINUXTYPE=targeted\nSELINUXTYPE=mls\n' > "$tmp/sysconf/selinux/config"
run
check "with selinuxfs unmounted, an if_selinux_enabled include isn't read" \
    test "$out" = "No problems found."
printf 'selinuxfs /sys/fs/selinux selinuxfs rw 0 0\n' >> "$tmp/proc/self/mounts"
rm "$tmp/sysconf/selinux/config"
run
check "nor without SELinux's config" test "$out" = "No problems found."
printf '# SELINUXTYPE=targeted\nSELINUXTYPE=mls\n' > "$tmp/sysconf/selinux/config"
run
check "with SELinux on, an if_selinux_enabled include is read" \
    contains "$out" "$tmp/selinux-only/gated.service lets D-Bus start /usr/bin/gated"
rm "$tmp/selinux-only.conf"
bus_conf
run
check "and a root-relative one is read from the policy root" \
    contains "$out" "$tmp/selinux-only/gated.service lets D-Bus start /usr/bin/gated"
rm "$tmp/sysconf/selinux/mls/contexts/dbus_contexts"
run
check "a missing root-relative include with ignore_missing unset is reported" \
    contains "$out" "couldn't read $tmp/sysconf/selinux/mls/contexts/dbus_contexts (it doesn't exist)"

healthy
service "$tmp/datadir" org.example.Watcher.service Name=org.kde.StatusNotifierWatcher Exec=/usr/bin/snixembed
service "$tmp/datadir" org.example.Saver.service Name=org.freedesktop.ScreenSaver Exec=/usr/bin/saver
service "$tmp/datadir" org.example.Near.service Name=org.freedesktop.NotificationsX Exec=/usr/bin/near
run
check "an activatable tray watcher is a problem" \
    contains "$out" "lets D-Bus start /usr/bin/snixembed whenever org.kde.StatusNotifierWatcher has no owner"
check "an activatable screensaver is a problem" \
    contains "$out" "lets D-Bus start /usr/bin/saver whenever org.freedesktop.ScreenSaver has no owner"
check "a name is matched whole" test -z "$(grep 'near' "$tmp/out")"

# A name the bus can start that no file claims is reported.
healthy
run FAKE_ACTIVATABLE="org.freedesktop.Notifications org.example.Other"
check "a name the bus can start with no file left is a problem" \
    contains "$out" "D-Bus can start something for org.freedesktop.Notifications whenever it has no owner, but no activation file doctor reads names it"
check "another activatable name isn't" test -z "$(grep 'org.example.Other' "$tmp/out")"
dunst "$tmp/datadir"
run FAKE_ACTIVATABLE="org.freedesktop.Notifications" FAKE_LOADSTATE="dunst.service=masked"
check "a name a judged file claims isn't reported again" test "$out" = "No problems found."
run FAKE_ACTIVATABLE_FAILS="Failed to connect to bus: No such file or directory"
check "failing to ask the bus is reported" \
    contains "$out" "couldn't ask the session bus which names it can start (Failed to connect to bus: No such file or directory)"

# The bus trims a value's trailing space, so doctor does too.
healthy
service "$tmp/datadir" org.example.Spaced.service "Name=org.freedesktop.Notifications   " \
    "Exec=/usr/bin/spaced  " "SystemdService=spaced.service  "
run
check "a value's trailing space doesn't hide its name or unit" \
    contains "$out" "lets D-Bus start spaced.service whenever org.freedesktop.Notifications has no owner, and it would then keep the name from tide: \`systemctl --user mask spaced.service\`"
run FAKE_LOADSTATE="spaced.service=masked"
check "the trimmed unit is the one looked up" test "$out" = "No problems found."

healthy
run FAKE_PROCS="hypridle hypridle swaync waybar hyprpolkitagent"
check "a daemon running twice is a problem" contains "$out" "2 hypridle processes are running"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent swww-daemon swww-daemon"
check "two wallpaper daemons are a problem" contains "$out" "2 swww-daemon processes are running"

healthy
mkdir -p "$tmp/proc/200"
echo "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-swww.scope" > "$tmp/proc/200/cgroup"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent swww-daemon" FAKE_PID_swww_daemon=200
check "a daemon outside its unit is a problem, named by its scope" contains "$out" "swww-daemon (pid 200) runs in app-swww.scope, not tide.service"

run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent polkit-gnome-au"
check "two polkit agents are a problem" contains "$out" "2 polkit agents are running"

run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent mako"
check "a rival daemon is a problem" contains "$out" "mako is running, but tide owns its job"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent swayidle"
check "swayidle is a rival to hypridle" contains "$out" "swayidle is running, but tide owns its job"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent swaybg"
check "the shell's own swaybg isn't a problem" test -z "$(grep swaybg "$tmp/out")"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent swww-daemon swaybg"
check "swww-daemon and swaybg together are a problem, even in the unit" \
    contains "$out" "swww-daemon and swaybg are both running"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent swaybg" FAKE_PID_swaybg=200
check "a swaybg outside the shell is a problem" \
    contains "$out" "swaybg (pid 200) runs in app-swww.scope, not tide.service"
printf '%s\n' '0::/user.slice/user-1000.slice/user@1000.service/session.slice/wayland-wm@tide\x2dtidewm.service' > "$tmp/proc/200/cgroup"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent swaybg" FAKE_PID_swaybg=200
check "the compositor's swaybg says where it comes from" \
    contains "$out" "swaybg (pid 200) was started by the compositor: tide's shell draws the wallpaper, so remove any \`output ... bg\`"
check "and doesn't send you to restart tide.service" \
    test -z "$(grep 'swaybg.*restart tide.service' "$tmp/out")"
echo "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-swww.scope" > "$tmp/proc/200/cgroup"

run FAKE_PROCS="hypridle swaync waybar"
check "no polkit agent is a problem" contains "$out" "no polkit agent is running"

healthy
printf '%s\n' '0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-polkit\x2dgnome@autostart.service' > "$tmp/proc/100/cgroup"
run FAKE_PROCS="hypridle swaync waybar polkit-gnome-au"
check "a polkit agent outside tide.service is a problem" \
    contains "$out" "the polkit agent (pid 100) runs in app-polkit\\x2dgnome@autostart.service, not tide.service"
rm "$tmp/proc/100/cgroup"
run
check "a polkit agent with no cgroup (gone) is reported with no unit" contains "$out" "runs in no user unit"
healthy

healthy
printf 'HOME=/home/user\0TIDE_POLKIT_AGENT=/opt/agents/my-polkit-agent-with-a-long-name\0' > "$tmp/proc/100/environ"
run FAKE_PROCS="hypridle swaync waybar my-polkit-agent"
check "an agent set with TIDE_POLKIT_AGENT counts, by its first 15 characters" test -z "$(grep 'polkit agent' "$tmp/out")"
printf 'TIDE_POLKIT_AGENTS=/opt/a/agent-one /opt/b/agent-two\0' > "$tmp/proc/100/environ"
run FAKE_PROCS="hypridle swaync waybar agent-two"
check "an agent from TIDE_POLKIT_AGENTS counts" test -z "$(grep 'polkit agent' "$tmp/out")"
printf 'TIDE_POLKIT_AGENT=/opt/My Agent/bin/my agent\0' > "$tmp/proc/100/environ"
run FAKE_PROCS="hypridle swaync waybar my_agent"
check "a TIDE_POLKIT_AGENT path with spaces is one agent" test -z "$(grep 'polkit agent' "$tmp/out")"
printf 'TIDE_POLKIT_AGENT=/opt/bin/agent+foo\0' > "$tmp/proc/100/environ"
run FAKE_PROCS="hypridle swaync waybar agent+foo"
check "a configured agent name is matched literally, not as a regex" test -z "$(grep 'polkit agent' "$tmp/out")"
run FAKE_PROCS="hypridle swaync waybar agenttfoo"
check "a configured agent name's metacharacters match only themselves" contains "$out" "no polkit agent is running"
healthy

healthy
printf 'TIDE_POLKIT=1\0' > "$tmp/proc/100/environ"
run FAKE_PROCS="hypridle swaync waybar qs"
check "with the shell as polkit agent, no other agent is fine" test "$out" = "No problems found."
run FAKE_PROCS="hypridle swaync waybar"
check "with TIDE_POLKIT=1 but no shell running (waybar), no agent is still a problem" \
    contains "$out" "no polkit agent is running"
mkdir -p "$tmp/proc/300"
echo "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-qs.scope" > "$tmp/proc/300/cgroup"
run FAKE_PROCS="hypridle swaync waybar qs" FAKE_PID_qs=300
check "a qs outside tide.service isn't the shell's agent" contains "$out" "no polkit agent is running"
mkdir -p "$tmp/proc/200"
printf '%s\n' '0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-polkit\x2dgnome@autostart.service' > "$tmp/proc/200/cgroup"
run FAKE_PROCS="hypridle swaync waybar qs polkit-gnome-au" FAKE_PID_polkit_gnome_au=200
check "with the shell as polkit agent, another agent holding the session is a problem" \
    contains "$out" "a polkit agent (pid 200) runs in app-polkit\\x2dgnome@autostart.service, and polkit lets one agent register per session, so the shell's own (TIDE_POLKIT=1) can't"
run FAKE_PROCS="hypridle swaync waybar qs" FAKE_QS_POLKIT=missing
check "a shell that couldn't make its agent is a problem, with the fix" \
    contains "$out" "the shell couldn't make its polkit agent, and with TIDE_POLKIT=1 tide-shell starts no other, so apps can't ask for a password"
run FAKE_PROCS="hypridle swaync waybar qs" FAKE_QS_POLKIT=unregistered
check "a shell agent polkitd hasn't taken is a problem" \
    contains "$out" "the shell's polkit agent hasn't registered with polkitd"
run FAKE_PROCS="hypridle swaync waybar qs polkit-gnome-au" FAKE_PID_polkit_gnome_au=200 FAKE_QS_POLKIT=unregistered
check "one held off by another agent is named once, by that agent" \
    test "$(grep -c polkit "$tmp/out")" -eq 1
run FAKE_PROCS="hypridle swaync waybar qs" FAKE_QS_IPC_FAILS="ipc: no running instance"
check "failing to ask the shell is reported" \
    contains "$out" "couldn't ask the shell whether its polkit agent works (qs ipc: ipc: no running instance)"
# Under waybar tide-shell starts an agent of its own in the unit, and
# nm-applet is the network one.
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent nm-applet"
check "with the shell as polkit agent, tide-shell's stand-in under waybar is fine" test "$out" = "No problems found."
healthy

# The pairing agent (SPEC.md §5.6), with an adapter to pair with.
healthy
mkdir -p "$tmp/sys/class/bluetooth/hci0"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs"
check "a registered pairing agent is fine" test "$out" = "No problems found."
for state in starting "standing-aside 400" off; do
    run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT="$state"
    check "a pairing agent that's $state is fine" test "$out" = "No problems found."
done
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT=waiting
check "no bluetoothd is a problem, with the fix" contains "$out" "bluetoothd isn't running, so no device can pair"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT="unregistered agent already exists"
check "a refused pairing agent is a problem, with BlueZ's reason" \
    contains "$out" "BlueZ didn't take the shell's pairing agent (agent already exists)"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT=missing
check "a missing tide-agent is a pairing problem too" contains "$out" "tide-agent isn't running, so a device that asks to pair goes unanswered"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT_FAILS="ipc: no function bluetooth"
check "failing to ask about the pairing agent is reported" \
    contains "$out" "couldn't ask the shell whether its Bluetooth pairing agent works (qs ipc: ipc: no function bluetooth)"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT=bogus
check "a status doctor doesn't know is named" contains "$out" "couldn't tell whether the shell's pairing agent works (qs ipc said 'bogus')"
# Under waybar, no shell runs it: blueman-manager pairs with its own.
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent nm-applet" FAKE_QS_BT=missing
check "under waybar the pairing agent isn't asked about" test "$out" = "No problems found."
# No adapter, nothing to pair with: the check is skipped.
rm -r "$tmp/sys/class/bluetooth/hci0"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT=waiting
check "with no Bluetooth adapter, the pairing agent isn't checked" test "$out" = "No problems found."
rm -r "$tmp/sys"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_BT=waiting
check "with no Bluetooth class in sysfs at all, it isn't either" test "$out" = "No problems found."

# The shell's network agent (SPEC.md §5.6), on by default.
healthy
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs"
check "a registered network agent is fine" test "$out" = "No problems found."
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_AGENT="standing-aside 300"
check "nm-applet holding the job is a problem, naming it" \
    contains "$out" "nm-applet (pid 300) is running, so its dialogs ask for network passwords instead of the shell's"
mkdir -p "$tmp/config/tide"
printf '# kept\nnm-applet\n' > "$tmp/config/tide/autostart"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_AGENT="standing-aside 300"
check "nm-applet you listed may hold the job" test "$out" = "No problems found."
rm "$tmp/config/tide/autostart"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_AGENT=missing
check "a missing tide-agent with no nm-applet means nothing asks" \
    contains "$out" "tide-agent isn't running, and nm-applet isn't running, so nothing asks for a VPN's or Wi-Fi network's password"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs nm-applet" FAKE_QS_AGENT=missing
check "a missing tide-agent with nm-applet standing in says so, not that nothing asks" \
    contains "$out" "tide-agent isn't running, so nm-applet asks for network passwords instead of the shell"
check "and doesn't say nothing asks" test -z "$(grep 'nothing asks' "$tmp/out")"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_AGENT=waiting
check "no NetworkManager is a problem" contains "$out" "NetworkManager isn't running"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_AGENT="unregistered permission denied"
check "a refused agent is a problem, with NetworkManager's reason" \
    contains "$out" "NetworkManager didn't take the shell's network agent (permission denied)"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_IPC_FAILS="ipc: no running instance"
check "a shell that doesn't answer, with no nm-applet, is reported" \
    contains "$out" "the shell didn't answer whether its network agent runs (is it starting?), and nm-applet isn't running"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent nm-applet" FAKE_QS_AGENT=missing
check "under waybar the shell's agent isn't asked about, and nm-applet is the agent" test "$out" = "No problems found."
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent"
check "under waybar with no nm-applet, nothing asks for passwords" \
    contains "$out" "the Quickshell shell isn't running (the bar is waybar), so neither is its network agent, and nm-applet isn't running"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_AGENT=starting
check "a tide-agent still starting is fine" test "$out" = "No problems found."
printf 'TIDE_AGENT=0\0' > "$tmp/proc/100/environ"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_QS_AGENT=off
check "with TIDE_AGENT=0 and no nm-applet, nothing asks for passwords" \
    contains "$out" "TIDE_AGENT=0 turns off the shell's network agent, and nm-applet isn't running"
check "with TIDE_AGENT=0, the shell's agent isn't asked about" test -z "$(grep "tide-agent isn't running" "$tmp/out")"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs nm-applet"
check "with TIDE_AGENT=0, nm-applet doing the job is fine" test "$out" = "No problems found."
healthy

healthy
run FAKE_MAINPID_FAILS="Failed to connect to bus"
check "failing to read the shell's MainPID is a problem" \
    contains "$out" "couldn't read tide.service's MainPID (Failed to connect to bus), so an agent set with TIDE_POLKIT_AGENT may be missed"
rm "$tmp/proc/100/environ"
run FAKE_PROCS="hypridle swaync waybar"
check "an unreadable shell environment is a problem" \
    contains "$out" "couldn't read tide.service's environment (pid 100:"
check "an unreadable shell environment doesn't claim there's no polkit agent" test -z "$(grep 'no polkit agent' "$tmp/out")"
run FAKE_PROCS="hypridle swaync waybar" FAKE_MAIN_PID=0 FAKE_INACTIVE=tide.service=inactive
check "a stopped shell has no environment to read" test -z "$(grep "tide.service's environment" "$tmp/out")"
healthy

run FAKE_PGREP_FAILS="cannot read /proc"
check "pgrep failing is a problem, not a clean bill" test "$status" -eq 1
check "pgrep failing doesn't claim there's no polkit agent" test -z "$(grep 'no polkit agent' "$tmp/out")"
check "pgrep failing is reported once, with its error" \
    test "$(grep -c 'pgrep failed (3: cannot read /proc), so the process checks are incomplete' "$tmp/out")" -eq 1

run XDG_CURRENT_DESKTOP=Hyprland:tide
check "tide not first in XDG_CURRENT_DESKTOP is a problem" \
    contains "$out" "XDG_CURRENT_DESKTOP is 'Hyprland:tide': tide must come first"

healthy
rm "$tmp/config/xdg-desktop-portal/tide-portals.conf"
run
check "a missing portal config is a problem" contains "$out" "tide-portals.conf isn't installed"
mkdir -p "$tmp/data/xdg-desktop-portal"
cp xdg-desktop-portal/tide-portals.conf "$tmp/data/xdg-desktop-portal/"
run XDG_DATA_HOME="$tmp/data"
check "a portal config under XDG_DATA_HOME counts" test "$status" -eq 0
rm -r "$tmp/data"
mkdir -p "$tmp/share/xdg-desktop-portal"
cp xdg-desktop-portal/tide-portals.conf "$tmp/share/xdg-desktop-portal/"
run
check "a portal config under XDG_DATA_DIRS counts" test "$status" -eq 0

healthy
printf '[preferred]\ndefault=kde\n' > "$tmp/config/xdg-desktop-portal/tide-portals.conf"
# A good one later in the search path doesn't help: only the first is read.
mkdir -p "$tmp/share/xdg-desktop-portal"
cp xdg-desktop-portal/tide-portals.conf "$tmp/share/xdg-desktop-portal/"
run
check "the first portal config found must be the shipped one" \
    contains "$out" "$tmp/config/xdg-desktop-portal/tide-portals.conf isn't the one tide ships"
: > "$tmp/config/xdg-desktop-portal/tide-portals.conf"
run
check "an empty portal config is a problem" contains "$out" "isn't the one tide ships"
{ echo "not a key file line"; cat xdg-desktop-portal/tide-portals.conf; } > "$tmp/config/xdg-desktop-portal/tide-portals.conf"
run
check "an edited portal config is a problem even with the right default" contains "$out" "isn't the one tide ships"
chmod 000 "$tmp/config/xdg-desktop-portal/tide-portals.conf"
if ! cat "$tmp/config/xdg-desktop-portal/tide-portals.conf" >/dev/null 2>&1; then
    run
    check "an unreadable portal config is reported" contains "$out" "couldn't read $tmp/config/xdg-desktop-portal/tide-portals.conf"
fi # root reads it anyway
chmod 644 "$tmp/config/xdg-desktop-portal/tide-portals.conf"

# A file for another of the session's desktops, read first, is a problem:
# xdg-desktop-portal tries each desktop in a directory before the next.
healthy
rm "$tmp/config/xdg-desktop-portal/tide-portals.conf"
mkdir -p "$tmp/etc/xdg-desktop-portal" "$tmp/share/xdg-desktop-portal"
printf '[preferred]\ndefault=hyprland;gtk\n' > "$tmp/etc/xdg-desktop-portal/hyprland-portals.conf"
cp xdg-desktop-portal/tide-portals.conf "$tmp/share/xdg-desktop-portal/"
run
check "Hyprland's portal config read before tide's is a problem" \
    contains "$out" "portals read $tmp/etc/xdg-desktop-portal/hyprland-portals.conf, not tide's tide-portals.conf"

# The doctor's copies of the shipped configs must match the repo's.
check "the doctor's copy of tide-portals.conf is the shipped one" \
    test "$(sed -n "/<<'TIDE_PORTALS'$/,/^TIDE_PORTALS$/p" "$doctor" | sed '1d;$d')" = "$(cat xdg-desktop-portal/tide-portals.conf)"
check "the doctor's copy of tidewm-portals.conf is the shipped one" \
    test "$(sed -n "/<<'TIDEWM_PORTALS'$/,/^TIDEWM_PORTALS$/p" "$doctor" | sed '1d;$d')" = "$(cat xdg-desktop-portal/tidewm-portals.conf)"

# tidewm's session (SPEC.md §5.3): its own portal config, read before
# tide's, and none of the checks that ask Hyprland.
healthy
run XDG_CURRENT_DESKTOP=tidewm:tide FAKE_HYPRCTL_FAILS="HYPRLAND_INSTANCE_SIGNATURE not set"
check "a healthy tidewm session exits 0" test "$status" -eq 0
check "a healthy tidewm session says so" test "$out" = "No problems found."
check "and leaves no check out" test ! -s "$tmp/err"
tw=XDG_CURRENT_DESKTOP=tidewm:tide
bar='{"namespace": "tide-bar", "layer": "top", "rect": {"x": 0, "y": 0, "width": 1920, "height": 30}, "exclusive_zone": 30}'
waybar='{"namespace": "waybar", "layer": "top", "rect": {"x": 0, "y": 30, "width": 1920, "height": 30}, "exclusive_zone": 30}'
monitor() { # monitor WINDOW_AREA LAYER...: one monitor of tidewm's, as JSON
    area=$1
    shift
    printf '[{"name": "eDP-1", "active": true, "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}, "window_area": %s, "layers": [%s]}]' \
        "$area" "$(printf '%s\n' "$@" | paste -sd, -)"
}
run "$tw" FAKE_TIDEWM_OUTPUTS="$(monitor '{"x": 0, "y": 60, "width": 1920, "height": 1020}' "$bar" "$waybar")"
check "a second bar on tidewm is a problem" \
    contains "$out" "2 bars on eDP-1 (tide-bar, waybar): only tide's should be there"
run "$tw" FAKE_TIDEWM_OUTPUTS="$(monitor '{"x": 0, "y": 30, "width": 1920, "height": 1010}' "$bar")"
check "space reserved beyond tide's bar on tidewm is a problem" \
    contains "$out" "eDP-1 reserves 40 px at the bottom beyond tide's bar"
run "$tw" FAKE_TIDEWM_OUTPUTS="$(monitor '{"x": 50, "y": 30, "width": 1870, "height": 1050}' "$bar")"
check "and on the left" contains "$out" "eDP-1 reserves 50 px on the left beyond tide's bar"
bottombar='{"namespace": "tide-bar", "layer": "top", "rect": {"x": 0, "y": 1050, "width": 1920, "height": 30}, "exclusive_zone": 30}'
run "$tw" FAKE_TIDEWM_OUTPUTS="$(monitor '{"x": 0, "y": 0, "width": 1920, "height": 1050}' "$bottombar")"
check "tide's bar at the bottom on tidewm reserving its own height is fine" test -z "$(grep 'reserves\|bars on' "$tmp/out")"
run "$tw" FAKE_TIDEWM_OUTPUTS="$(monitor '{"x": 0, "y": 30, "width": 1920, "height": 1020}' "$bottombar")"
check "and space reserved at the top, then, is a problem" contains "$out" "eDP-1 reserves 30 px at the top beyond tide's bar"
run "$tw" FAKE_TIDEWM_OUTPUTS='[{"name": "eDP-1", "active": true, "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}}]'
check "a tidewm too old to list layer surfaces is a problem" \
    contains "$out" "tidewm doesn't list eDP-1's layer surfaces, so its bars weren't counted: update tidewm"
run "$tw" FAKE_TIDEWM_OUTPUTS='[{"name": "HDMI-A-1", "active": false}]'
check "an output that's off has no bars to count" test "$status" -eq 0
run "$tw" FAKE_TIDEWM_CONFIG='{"config": "x", "errors": ["/c:3: no setting is called bindcode", "/c:9: bad value"]}'
check "each tidewm config error is a problem" test "$(grep -c '^tidewm config error: /c:' "$tmp/out")" -eq 2
check "naming the file and line" \
    contains "$out" "tidewm config error: /c:3: no setting is called bindcode: fix it, then reload tidewm's config"
check "a tidewm that's the one installed isn't a problem" lacks "$out" "tidewm was updated"
run "$tw" FAKE_TIDEWM_OUTDATED=0 FAKE_TIDEWM_VERSIONS="tidewm v0.3.100 is running, and v0.3.108 is installed" \
    FAKE_TIDEWM_CONFIG='{"config": "x", "errors": ["/c:3: bindsym has no flag --desc"]}'
check "a tidewm older than the one installed is a problem" \
    contains "$out" "tidewm was updated (tidewm v0.3.100 is running, and v0.3.108 is installed): log out and back in to use it"
check "which fails the check" test "$status" -eq 1
check "and its config errors say to log out, not to fix them and reload" \
    contains "$out" "tidewm config error: /c:3: bindsym has no flag --desc: log out and back in, which may fix it"
check "not to reload" lacks "$out" "reload tidewm's config"
run "$tw" FAKE_TIDEWM_OUTDATED=2 FAKE_TIDEWM_VERSIONS="tide-msg: couldn't tell whether tidewm was updated: /usr/local/bin/tidewm -v said nothing"
check "a tidewm that can't be compared is said" \
    contains "$out" "couldn't tell whether tidewm was updated since login (tide-msg: couldn't tell whether tidewm was updated: /usr/local/bin/tidewm -v said nothing)"
run "$tw" FAKE_TIDEMSG_FAILS="SWAYSOCK isn't set, so there's no tidewm to ask"
check "tidewm not answering leaves the bar check incomplete" \
    contains "$out" "tide-msg: SWAYSOCK isn't set, so there's no tidewm to ask, so the one-bar-per-monitor check is incomplete: is tidewm running?"
check "and the config check" \
    contains "$out" "tide-msg: SWAYSOCK isn't set, so there's no tidewm to ask, so tidewm's config errors aren't checked: is tidewm running?"
mv "$fake/tide-msg" "$tmp/tide-msg.away"
run "$tw"
check "on tidewm, no tide-msg is a problem" \
    contains "$out" "no tide-msg, so tidewm's bars, config errors and home aren't checked"
check "said once" test "$(grep -c 'tide-msg' "$tmp/out")" -eq 1
mv "$tmp/tide-msg.away" "$fake/tide-msg"
# Home on tidewm: the shell keeps it with `persist workspace`.
run "$tw" FAKE_TIDEWM_WORKSPACES='[{"id": 2, "name": "in", "num": -1, "focused": true, "persistent": false}]'
check "a home tidewm doesn't keep is a problem, naming the shell" \
    contains "$out" "home (in) isn't persistent, so it goes when it's left empty: \`systemctl --user restart tide.service\`, whose shell keeps it"
check "and nothing about conf, which doesn't keep it there" lacks "$out" "update conf"
run "$tw" FAKE_TIDEWM_WORKSPACES='[{"id": 4, "name": "1", "num": 1, "focused": true, "persistent": false}]'
check "no home on tidewm is a problem" \
    contains "$out" "there's no home workspace (in), so its apps open where you are: \`systemctl --user restart tide.service\`, whose shell makes it"
printf '%s\n' 'return {' '    home = "my mail",' '}' > "$tmp/config/hypr/tide-workspaces.lua"
run "$tw" FAKE_TIDEWM_WORKSPACES='[{"id": 4, "name": "my mail", "num": -1, "focused": true, "persistent": true}]'
check "home is the one the shell names, spaces and all" test "$status" -eq 0
run "$tw" FAKE_TIDEWM_WORKSPACES='[{"id": 4, "name": "in", "num": -1, "focused": true, "persistent": true}]'
check "and another workspace kept under the old name isn't home" \
    contains "$out" "there's no home workspace (my mail)"
run "$tw" FAKE_TIDEWM_WORKSPACES='not json'
check "a reply that isn't JSON is a problem" \
    contains "$out" "couldn't read tidewm's workspaces ("
run "$tw" FAKE_TIDEMSG_FAILS="SWAYSOCK isn't set, so there's no tidewm to ask"
check "tidewm not answering leaves home unchecked, saying so" \
    contains "$out" "tide-msg: SWAYSOCK isn't set, so there's no tidewm to ask, so whether home (my mail) is kept isn't known: is tidewm running?"
rm "$tmp/config/hypr/tide-workspaces.lua"
run "$tw"
check "on tidewm too, no tide-workspaces.lua is a problem" \
    contains "$out" "tide-workspaces.lua, so conf doesn't know which workspace is home: is tide's shell running?"
run XDG_CURRENT_DESKTOP=tide:tidewm
check "tidewm not first in its session is a problem" \
    contains "$out" "XDG_CURRENT_DESKTOP is 'tide:tidewm': tidewm must come first, or portals ignore tidewm-portals.conf; start the session from its tide-tidewm.desktop entry"
healthy
rm "$tmp/config/xdg-desktop-portal/tidewm-portals.conf"
mkdir -p "$tmp/share/xdg-desktop-portal"
cp xdg-desktop-portal/tidewm-portals.conf "$tmp/share/xdg-desktop-portal/"
run XDG_CURRENT_DESKTOP=tidewm:tide
check "tide's portal config read before tidewm's is a problem in tidewm's session" \
    contains "$out" "portals read $tmp/config/xdg-desktop-portal/tide-portals.conf, not tide's tidewm-portals.conf"
healthy
cp xdg-desktop-portal/tide-portals.conf "$tmp/config/xdg-desktop-portal/tidewm-portals.conf"
run XDG_CURRENT_DESKTOP=tidewm:tide
check "Hyprland's choice in tidewm's portal config is a problem" \
    contains "$out" "$tmp/config/xdg-desktop-portal/tidewm-portals.conf isn't the one tide ships (default=wlr;gtk under [preferred])"

# tidesway shares tidewm's target, portals and IPC, while naming itself in
# diagnostic messages and its session entry.
healthy
ts=XDG_CURRENT_DESKTOP=tidewm:tidesway:tide
run "$ts" FAKE_HYPRCTL_FAILS="HYPRLAND_INSTANCE_SIGNATURE not set"
check "a healthy tidesway session exits 0" test "$status" -eq 0
check "a healthy tidesway session says so" test "$out" = "No problems found."
run "$ts" FAKE_WANTS="tide-fcitx5.service"
check "a missing unit in tidesway's session names tidesway and tidewm's target" \
    contains "$out" "tide.service doesn't start with the tide (tidesway) session (wayland-session@tide\\x2dtidewm.target doesn't want it)"
run "$ts" FAKE_TIDEWM_OUTPUTS='[{"name": "eDP-1", "active": true, "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}}]'
check "an outdated tidesway missing layer surfaces names tidesway" \
    contains "$out" "tidesway doesn't list eDP-1's layer surfaces, so its bars weren't counted: update tidesway"
run "$ts" FAKE_TIDEWM_CONFIG='{"errors":["/c:3: no setting is called bindcode"]}'
check "a tidesway config error names tidesway" \
    contains "$out" "tidesway config error: /c:3: no setting is called bindcode: fix it, then reload tidesway's config"
run "$ts" FAKE_TIDEWM_OUTDATED=0 FAKE_TIDEWM_VERSIONS="tidesway 1.12 (abc) is running, and 1.12 (def) is installed"
check "an outdated tidesway names tidesway" \
    contains "$out" "tidesway was updated (tidesway 1.12 (abc) is running, and 1.12 (def) is installed): log out and back in to use it"
run "$ts" FAKE_TIDEWM_OUTDATED=2 FAKE_TIDEWM_VERSIONS="tide-msg: couldn't tell whether tidesway was updated"
check "an uncheckable tidesway update names tidesway" \
    contains "$out" "couldn't tell whether tidesway was updated since login (tide-msg: couldn't tell whether tidesway was updated)"
run "$ts" FAKE_TIDEMSG_FAILS="SWAYSOCK isn't set, so there's no tidesway to ask"
check "tidesway not answering names tidesway in bar, config and home checks" \
    contains "$out" "is tidesway running?"
check "tidesway config errors message names tidesway" \
    contains "$out" "so tidesway's config errors aren't checked: is tidesway running?"
run "$ts" FAKE_TIDEWM_WORKSPACES="not json"
check "unreadable tidesway workspaces names tidesway" \
    contains "$out" "couldn't read tidesway's workspaces ("
mv "$fake/tide-msg" "$tmp/tide-msg.away"
run "$ts"
check "on tidesway, missing tide-msg names tidesway" \
    contains "$out" "no tide-msg, so tidesway's bars, config errors and home aren't checked"
mv "$tmp/tide-msg.away" "$fake/tide-msg"
run XDG_CURRENT_DESKTOP=tide:tidesway
check "tidewm missing before tidesway names tide-tidesway.desktop" \
    contains "$out" "XDG_CURRENT_DESKTOP is 'tide:tidesway': tidewm must come first, or portals ignore tidewm-portals.conf; start the session from its tide-tidesway.desktop entry"

# xdg-desktop-portal-wlr, which tidewm-portals.conf names (SPEC.md §12):
# xdg-desktop-portal finds it by its wlr.portal file.
healthy
rm "$tmp/share/xdg-desktop-portal/portals/wlr.portal"
run XDG_CURRENT_DESKTOP=tidewm:tide
check "no xdg-desktop-portal-wlr in tidewm's session is a problem" \
    contains "$out" "xdg-desktop-portal-wlr isn't installed, so sharing a screen or window fails: install your distro's xdg-desktop-portal-wlr package"
run
check "Hyprland's session doesn't need it" test "$status" -eq 0
mkdir -p "$tmp/no-data-home/xdg-desktop-portal/portals"
printf '[portal]\n' > "$tmp/no-data-home/xdg-desktop-portal/portals/wlr.portal"
run XDG_CURRENT_DESKTOP=tidewm:tide
check "one under XDG_DATA_HOME counts" lacks "$out" "xdg-desktop-portal-wlr"
rm -r "$tmp/no-data-home"
mkdir -p "$tmp/portals"
printf '[portal]\n' > "$tmp/portals/wlr.portal"
run XDG_CURRENT_DESKTOP=tidewm:tide XDG_DESKTOP_PORTAL_DIR="$tmp/portals"
check "and so does one in XDG_DESKTOP_PORTAL_DIR, which xdg-desktop-portal reads instead" lacks "$out" "xdg-desktop-portal-wlr"
printf '[portal]\n' > "$tmp/share/xdg-desktop-portal/portals/wlr.portal"
rm "$tmp/portals/wlr.portal"
run XDG_CURRENT_DESKTOP=tidewm:tide XDG_DESKTOP_PORTAL_DIR="$tmp/portals"
check "where it's read alone" contains "$out" "xdg-desktop-portal-wlr isn't installed"
rm -r "$tmp/portals"

healthy
run FAKE_CONFIGERRORS="$(printf 'line 3: bad keyword\nline 9: bad value\n')"
check "each config error is a problem" test "$(grep -c '^Hyprland config error' "$tmp/out")" -eq 2
check "config errors fail the check" test "$status" -eq 1
run FAKE_HYPRCTL_FAILS="HYPRLAND_INSTANCE_SIGNATURE not set"
check "hyprctl failing is reported" \
    contains "$out" "hyprctl configerrors failed (HYPRLAND_INSTANCE_SIGNATURE not set)"
check "hyprctl failing leaves the bar check incomplete" \
    contains "$out" "hyprctl monitors failed: HYPRLAND_INSTANCE_SIGNATURE not set, so the one-bar-per-monitor check is incomplete"

# Bars: a 3440x1440 monitor at scale 1.25 is 2752x1152 logical, and a
# rotated 1920x1080 one beside it is 1080 wide.
if command -v jq >/dev/null 2>&1; then
    monitors='[{"name":"DP-1","x":0,"y":0,"width":3440,"height":1440,"scale":1.25,"transform":0},
               {"name":"DP-2","x":2752,"y":0,"width":1920,"height":1080,"scale":1,"transform":1}]'
    bar() { printf '{"x":%s,"y":%s,"w":%s,"h":%s,"namespace":"%s"}' "$@"; }
    healthy
    run FAKE_MONITORS="$monitors" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"0\":[$(bar 0 0 2752 1152 wallpaper)],\"2\":[$(bar 0 0 2752 32 waybar)],\"3\":[$(bar 2400 40 340 100 notifications)]}},\"DP-2\":{\"levels\":{\"2\":[$(bar 2752 0 1080 32 waybar)]}}}"
    check "one bar per monitor, a wallpaper and a popup are fine" test -z "$(grep 'bars on' "$tmp/out")"
    run FAKE_MONITORS="$monitors" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 0 2752 32 waybar),$(bar 0 0 2752 30 tide-bar)]}},\"DP-2\":{\"levels\":{\"2\":[$(bar 2752 0 1080 32 waybar)],\"3\":[$(bar 2752 0 1080 28 other)]}}}"
    check "two bars on a monitor are a problem, named" \
        contains "$out" "2 bars on DP-1 (waybar, tide-bar): only tide's should be there"
    check "a bar on the overlay layer counts, on a rotated monitor" \
        contains "$out" "2 bars on DP-2 (waybar, other)"
    run FAKE_MONITORS="$monitors" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 1120 2752 32 bottom-bar),$(bar 0 0 2752 32 waybar),$(bar 1076 300 600 400 launcher)]}}}"
    check "a bottom bar or the launcher isn't counted" test -z "$(grep 'bars on' "$tmp/out")"
    run FAKE_MONITORS="$monitors" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 0 2752 32 waybar),$(bar 8 40 1800 30 floating-bar)]}}}"
    check "a bar with margins and a set width still counts" contains "$out" "2 bars on DP-1 (waybar, floating-bar)"
    run FAKE_MONITORS="$monitors" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"1\":[$(bar 0 0 2752 32 bottom-layer-bar)],\"2\":[$(bar 0 0 2752 32 waybar)]}}}"
    check "a bar on the bottom layer counts" contains "$out" "2 bars on DP-1 (bottom-layer-bar, waybar)"
    # Reserved space: tide's 34 px bar on DP-1 reserves 34 at the top.
    reserved() {
        printf '[{"name":"DP-1","x":0,"y":0,"width":3440,"height":1440,"scale":1.25,"transform":0,"reserved":[%s]}]' "$1"
    }
    ours="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 0 2752 34 tide-bar)]}}}"
    run FAKE_MONITORS="$(reserved 0,34,0,0)" FAKE_LAYERS="$ours"
    check "tide's bar reserving its own height is fine" test -z "$(grep 'reserves\|bars on' "$tmp/out")"
    run FAKE_MONITORS="$(reserved 0,62,0,48)" FAKE_LAYERS="$ours"
    check "space reserved beyond tide's bar is a problem, by edge" \
        contains "$out" "DP-1 reserves 28 px at the top, 48 px at the bottom beyond tide's bar"
    run FAKE_MONITORS="$(reserved 0,74,0,0)" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 40 2752 34 tide-bar)]}}}"
    check "a monitor rule's reservation above tide's bar is found though it moves the bar down" \
        contains "$out" "DP-1 reserves 40 px at the top beyond tide's bar"
    bottom="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 1118 2752 34 tide-bar)]}}}"
    run FAKE_MONITORS="$(reserved 0,0,0,34)" FAKE_LAYERS="$bottom"
    check "tide's bar at the bottom reserving its own height is fine" test -z "$(grep 'reserves\|bars on' "$tmp/out")"
    run FAKE_MONITORS="$(reserved 0,32,0,34)" FAKE_LAYERS="$bottom"
    check "with tide's bar at the bottom, space reserved at the top is a problem" \
        contains "$out" "DP-1 reserves 32 px at the top beyond tide's bar"
    run FAKE_MONITORS="$(reserved 40,34,0,0)" FAKE_LAYERS="$ours"
    check "a side dock is caught by the space it reserves" contains "$out" "DP-1 reserves 40 px on the left beyond tide's bar"
    run FAKE_MONITORS="$(reserved 0,34,0,48)" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 0 2752 34 waybar)]}}}"
    check "without tide's bar (under waybar) reserved space isn't judged" test -z "$(grep 'reserves' "$tmp/out")"
    run FAKE_MONITORS="$(reserved 0,64,0,0)" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 0 2752 34 tide-bar),$(bar 0 34 2752 30 waybar)]}}}"
    check "a second full-width bar is named once, as a bar" contains "$out" "2 bars on DP-1 (tide-bar, waybar)"
    check "a second full-width bar isn't also reported as reserved space" test -z "$(grep 'reserves' "$tmp/out")"
    run FAKE_MONITORS="$(reserved 0,34,0,0)" FAKE_LAYERS="{\"DP-1\":{\"levels\":{\"2\":[$(bar 0 0 2752 34 tide-bar)],\"3\":[$(bar 2000 0 700 34 popup)]}}}"
    check "a layer that reserves nothing isn't counted" test -z "$(grep 'reserves\|bars on' "$tmp/out")"
    run FAKE_MONITORS="$monitors" FAKE_LAYERS="not json"
    check "unreadable layers leave the bar check incomplete" \
        contains "$out" "so the one-bar-per-monitor check is incomplete"
fi
mkdir "$tmp/no-jq"
for cmd in sh cat sed awk grep tr tail head mktemp rm id dirname; do
    real=$(command -v "$cmd") && ln -s "$real" "$tmp/no-jq/$cmd"
done
healthy
out=$(env PATH="$fake:$tmp/no-jq" FAKE_OWNED="$tmp/owned" FAKE_TMP="$tmp" XDG_CURRENT_DESKTOP=tide:Hyprland \
    XDG_CONFIG_HOME="$tmp/config" TIDE_PROC="$tmp/proc" XDG_CONFIG_DIRS="$tmp/etc" XDG_DATA_DIRS="$tmp/share" HOME="$tmp/home" \
    XDG_DATA_HOME="$tmp/no-data-home" XDG_RUNTIME_DIR="$tmp/runtime" TIDE_DATADIR="$tmp/datadir" TIDE_SYSCONFDIR="$tmp/sysconf" \
    FAKE_PROCS="hypridle swaync waybar hyprpolkitagent nm-applet" FAKE_PID_hypridle=101 \
    "$tmp/no-jq/sh" "$doctor" 2>&1)
check "no jq is reported" contains "$out" "jq isn't installed, so the one-bar-per-monitor check is skipped"
check "no python3 is reported" \
    contains "$out" "python3 isn't installed, so service directories the session bus's config adds aren't searched"
check "no qs isn't a problem: waybar is the bar" test -z "$(printf '%s\n' "$out" | grep Quickshell)"

healthy
mkdir -p "$tmp/config/tide"
echo xiccd > "$tmp/config/tide/autostart"
run FAKE_AUTOSTART_UNITS="app-xiccd@autostart.service=123 app-hplip\\x2dsystray@autostart.service=789 app-oneshot@autostart.service=456 app-skipped@autostart.service=0 app-earlier@autostart.service=50 app-blueman@autostart.service=321 app-nm\\x2dapplet@autostart.service=654"
rm "$tmp/config/tide/autostart"
check "each autostart unit off the allowlist whose command started is a problem" \
    test "$(grep -c '^autostart unit' "$tmp/out")" -eq 3
check "blueman is off the allowlist, since the bar draws Bluetooth" \
    contains "$out" "autostart unit app-blueman@autostart.service ran in tide but isn't on the autostart allowlist"
check "nm-applet, allowed while no shell's agent runs (waybar), isn't a problem" test -z "$(grep 'nm\\x2dapplet' "$tmp/out")"
check "an autostart unit that ran and exited counts" contains "$out" "autostart unit app-oneshot@autostart.service ran in tide"
check "an autostart unit is named, with the fix" \
    contains "$out" "autostart unit app-hplip\\x2dsystray@autostart.service ran in tide but isn't on the autostart allowlist: run tide's make install, whose app-.service.d drop-in skips it, then systemctl --user daemon-reload, then systemctl --user stop 'app-hplip\\x2dsystray@autostart.service'"
check "an allowlisted autostart unit isn't a problem" test -z "$(grep 'app-xiccd' "$tmp/out")"
check "a unit whose condition stopped its command isn't a problem" test -z "$(grep 'app-skipped' "$tmp/out")"
check "a unit that ran before this session began isn't a problem" test -z "$(grep 'app-earlier' "$tmp/out")"
# systemctl show keeps the unit's own property order, so each record is
# read whole.
run FAKE_TIME_FIRST=1 FAKE_AUTOSTART_UNITS="app-blueman@autostart.service=321 app-earlier@autostart.service=50"
check "with the start time printed first, each unit keeps its own" \
    test "$(grep -c '^autostart unit' "$tmp/out")" -eq 1
check "and the one this session ran is named" \
    contains "$out" "autostart unit app-blueman@autostart.service ran in tide"
check "systemctl is asked for every loaded autostart unit, dead ones too" \
    contains "$(cat "$tmp/systemctl-args")" "list-units --all --plain --no-legend app-*@autostart.service"
echo xiccd > "$tmp/config/tide/autostart"
run FAKE_PROCS="hypridle swaync waybar hyprpolkitagent qs" FAKE_AUTOSTART_UNITS="app-nm\\x2dapplet@autostart.service=654"
rm "$tmp/config/tide/autostart"
check "an autostarted nm-applet beside the shell's agent is off the allowlist" \
    contains "$out" "autostart unit app-nm\\x2dapplet@autostart.service ran in tide but isn't on the autostart allowlist"
run FAKE_AUTOSTART_UNITS="app-hplip\\x2dsystray@autostart.service=789" TIDE_CMD="$tmp/no-such-tide"
check "a failed allowlist check is reported as one, not as a unit off the list" \
    contains "$out" "couldn't check autostart unit app-hplip\\x2dsystray@autostart.service against the allowlist ("
check "a failed allowlist check doesn't suggest allowing the unit" test -z "$(grep "isn't on the autostart allowlist" "$tmp/out")"
run FAKE_LIST_FAILS="Failed to connect to bus"
check "systemctl failing to list the units is a problem" \
    contains "$out" "systemctl couldn't read the autostart units (Failed to connect to bus)"
run FAKE_AUTOSTART_UNITS="app-x@autostart.service=1" FAKE_SHOW_FAILS="Access denied"
check "systemctl failing to show the units is a problem" \
    contains "$out" "systemctl couldn't read the autostart units (Access denied)"

# hypridle and the lock's fallback each need a config: yours, or tide's.
healthy
ln -s "$tmp/conf-gone/hypridle.conf" "$tmp/config/hypr/hypridle.conf"
run
check "a link to a hypridle config that's gone is a problem" test "$status" -eq 1
check "and says which, and that tide's is used" \
    test "$out" = "$tmp/config/hypr/hypridle.conf is a link to $tmp/conf-gone/hypridle.conf, which is gone, so hypridle uses tide's config: remove the link, or put the file back"
healthy
: > "$tmp/config/hypr/hyprlock.conf"
mv "$tmp/config/hypr/tide-hyprlock.conf" "$tmp/config/hypr/tide-hyprlock.conf.moved"
run
check "your own hyprlock config is enough without tide's" test "$status" -eq 0
healthy
mv "$tmp/config/hypr/tide-hyprlock.conf" "$tmp/config/hypr/tide-hyprlock.conf.moved"
run
check "with neither config, the lock's fallback is a problem" test "$status" -eq 1
check "and says to run make install" \
    test "$out" = "the lock's fallback, hyprlock, has no config, neither $tmp/config/hypr/hyprlock.conf nor tide's $tmp/config/hypr/tide-hyprlock.conf, so it can't start: run \`make install\` in tide, as its installer does"

doctor_out=$(env PATH="$fake:$PATH" XDG_CURRENT_DESKTOP=GNOME sh bin/tide doctor 2>&1)
check "tide doctor runs it" contains "$doctor_out" "tide-doctor: not in a tide session"

# Second mktemp (agent_err) failure exits 1 (not 2, which means outside a session).
healthy
mktemp_dir=$tmp/mktemp-fail
mkdir "$mktemp_dir"
cat > "$mktemp_dir/mktemp" <<'FAKE'
#!/bin/sh
if test -e "$FAKE_TMP/mktemp-once"; then
    exit 1
fi
: > "$FAKE_TMP/mktemp-once"
exec /usr/bin/mktemp "$@"
FAKE
chmod +x "$mktemp_dir/mktemp"
run PATH="$mktemp_dir:$fake:$tmp/qs-bin:$PATH"
check "agent_err mktemp failure exits 1, not 2" test "$status" -eq 1
check "and reports the temp file failure" contains "$(cat "$tmp/err")" "couldn't create a temporary file"
rm -f "$tmp/mktemp-once"

# SSH agent (§5.7): passes with any live SSH_AUTH_SOCK (tide's or external),
# with TIDE_SSH_AGENT=0, or without ssh-agent; reports inactive unit or
# missing/stale socket otherwise.
healthy
stale_ssh_sock=$tmp/stale-agent.sock
python3 -c 'import socket, sys; s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1); s.close()' "$stale_ssh_sock"
run SSH_AUTH_SOCK="$ssh_sock" FAKE_INACTIVE="tide-ssh-agent.service=inactive"
check "an external live SSH_AUTH_SOCK passes even when tide-ssh-agent.service is inactive" test "$status" -eq 0
run SSH_AUTH_SOCK="$stale_ssh_sock" FAKE_INACTIVE="tide-ssh-agent.service=inactive"
check "a stale disconnected SSH_AUTH_SOCK socket file is reported as a problem" test "$status" -eq 1
check "and says how to enable tide-ssh-agent.service" contains "$out" "SSH_AUTH_SOCK isn't set to a live agent and tide-ssh-agent.service is inactive"
run SSH_AUTH_SOCK="" FAKE_INACTIVE="tide-ssh-agent.service=inactive"
check "unset SSH_AUTH_SOCK with inactive tide-ssh-agent.service is a problem" test "$status" -eq 1
check "and says how to enable it" contains "$out" "SSH_AUTH_SOCK isn't set to a live agent and tide-ssh-agent.service is inactive"
run SSH_AUTH_SOCK="$tmp/missing-agent.sock"
check "stale SSH_AUTH_SOCK with active tide-ssh-agent.service is a problem" test "$status" -eq 1
check "and advises logging out and back in" contains "$out" "tide-ssh-agent.service is active, but SSH_AUTH_SOCK"
run SSH_AUTH_SOCK="" TIDE_SSH_AGENT=0 FAKE_INACTIVE="tide-ssh-agent.service=inactive"
check "TIDE_SSH_AGENT=0 skips the SSH agent check" test "$status" -eq 0
run SSH_AUTH_SOCK="" TIDE_SSH_AGENT_BIN=no-such-ssh-agent FAKE_INACTIVE="tide-ssh-agent.service=inactive"
check "missing ssh-agent binary skips the SSH agent check" test "$status" -eq 0

if command -v shellcheck >/dev/null 2>&1; then
    check "shellcheck passes" shellcheck -s sh "$doctor" bin/tide-doctor_test.sh
fi

printf 'tide-doctor_test.sh: %d passed, %d failed\n' "$passes" "$failures"
test "$failures" -eq 0
