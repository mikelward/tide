#!/bin/sh
#
# Tests for bin/tide, against fake systemctl, hyprctl and uwsm on PATH.

cd "$(dirname "$0")/.." || exit 1
qs=$PWD/bin/tide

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
not_contains() { ! contains "$@"; }
nl='
'

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
fake=$tmp/bin
mkdir "$fake"
log=$tmp/log

# Each fake logs its arguments. systemctl sleeps $FAKE_SYSTEMCTL_SLEEP and
# exits $FAKE_SYSTEMCTL_STATUS; hyprctl answers $FAKE_HYPRCTL_REPLY (ok by
# default); uwsm runs the command after --, as `uwsm app` does.
# With $FAKE_IS_ACTIVE set, is-active answers it, and for
# tide-idle-fallback.service $FAKE_IDLE_FALLBACK (inactive by default); with
# $FAKE_LOADSTATE set, show answers it.
cat > "$fake/systemctl" <<'FAKE'
#!/bin/sh
printf "systemctl %s\n" "$*" >> "$FAKE_LOG"
if test -n "${FAKE_IS_ACTIVE:-}" && test "$2" = is-active && test "$3" = tide-idle-fallback.service; then
    echo "${FAKE_IDLE_FALLBACK:-inactive}"
    test "${FAKE_IDLE_FALLBACK:-inactive}" = active
    exit
fi
if test -n "${FAKE_IS_ACTIVE:-}" && test "$2" = is-active; then
    echo "$FAKE_IS_ACTIVE"
    test "$FAKE_IS_ACTIVE" = active
    exit
fi
if test -n "${FAKE_LOADSTATE:-}" && test "$2" = show; then
    echo "$FAKE_LOADSTATE"
    exit 0
fi
sleep "${FAKE_SYSTEMCTL_SLEEP:-0}"
test "${FAKE_SYSTEMCTL_STATUS:-0}" -eq 0 || echo "Job failed" >&2
exit "${FAKE_SYSTEMCTL_STATUS:-0}"
FAKE
# `hyprctl -j activeworkspace` answers $FAKE_WORKSPACE, as Hyprland prints
# a workspace, exiting $FAKE_WORKSPACE_STATUS.
cat > "$fake/hyprctl" <<'FAKE'
#!/bin/sh
printf "hyprctl %s\n" "$*" >> "$FAKE_LOG"
if test "$*" = "-j activeworkspace"; then
    printf '%s\n' "${FAKE_WORKSPACE-{
    \"id\": -1339,
    \"name\": \"PR-12 login\",
    \"monitor\": \"eDP-1\",
    \"monitorID\": 0,
    \"windows\": 1,
    \"hasfullscreen\": false,
    \"lastwindow\": \"0x55aa01\",
    \"lastwindowtitle\": \"name: \\\"x\\\"\",
    \"ispersistent\": false
}}"
    exit "${FAKE_WORKSPACE_STATUS:-0}"
fi
echo "${FAKE_HYPRCTL_REPLY:-ok}"
FAKE
# uwsm also records the TIDE_WORKSPACE it's given, in $FAKE_LOG.env.
cat > "$fake/uwsm" <<'FAKE'
#!/bin/sh
printf "uwsm %s\n" "$*" >> "$FAKE_LOG"
printf '%s\n' "${TIDE_WORKSPACE-unset}" > "$FAKE_LOG.env"
printf '%s\n' "${CALLER_SETTING-unset}" > "$FAKE_LOG.caller"
while test "$1" != --; do shift; done
shift
exec "$@"
FAKE
cat > "$fake/app" <<'FAKE'
#!/bin/sh
printf "app %s\n" "$*" >> "$FAKE_LOG"
FAKE
cat > "$fake/notify-send" <<'FAKE'
#!/bin/sh
printf "notify-send %s\n" "$*" >> "$FAKE_LOG"
FAKE
# tide-msg, tidewm's IPC, logs its arguments, answers --focused-workspace
# with $FAKE_TIDEWM_WORKSPACE, and with $FAKE_TIDEMSG_STATUS set, fails
# with that status, saying $FAKE_TIDEMSG_ERROR.
cat > "$fake/tide-msg" <<'FAKE'
#!/bin/sh
printf "tide-msg %s\n" "$*" >> "$FAKE_LOG"
if test -n "${FAKE_TIDEMSG_STATUS:-}"; then
    echo "tide-msg: ${FAKE_TIDEMSG_ERROR:-refused}" >&2
    exit "$FAKE_TIDEMSG_STATUS"
fi
test "$1" != --focused-workspace || printf '%s\n' "${FAKE_TIDEWM_WORKSPACE-PR-12 login}"
test "$1" != --prompt-may-focus || exit "${FAKE_TIDEWM_PROMPT:-0}"
test "$1 $2" != "--type get_outputs" || printf '%s\n' "${FAKE_TIDEWM_OUTPUTS-[]}"
FAKE
chmod +x "$fake"/*
# tide-grant answers --program with $FAKE_PROGRAM, else the command's first
# word, exiting $FAKE_PROGRAM_STATUS; and --classes with $FAKE_CLASSES
# (words), exiting $FAKE_CLASSES_STATUS; and --opener with $FAKE_OPENER,
# exiting $FAKE_OPENER_STATUS. It logs --classes and --opener calls only, so
# the log shows the lookup where it happens. --workspace-name is the real
# tide-grant's, built here, so TIDE_WORKSPACE's letters and digits are
# Go's; it exits $FAKE_WSNAME_STATUS instead when that's set.
real=$tmp/real
mkdir "$real"
if ! "${GO:-go}" build -buildvcs=false -o "$real/tide-grant" ./cmd/tide-grant; then
    echo "FAIL: couldn't build tide-grant" >&2
    exit 1
fi
cat > "$fake/tide-grant" <<FAKE
#!/bin/sh
if test "\$1" = --workspace-name; then
    test -z "\${FAKE_WSNAME_STATUS:-}" || exit "\$FAKE_WSNAME_STATUS"
    exec "$real/tide-grant" "\$@"
fi
FAKE
cat >> "$fake/tide-grant" <<'FAKE'
if test "$1" = --program; then
    shift 2
    printf '%s\n' "${FAKE_PROGRAM-$1}"
    exit "${FAKE_PROGRAM_STATUS:-0}"
fi
printf "tide-grant %s\n" "$*" >> "$FAKE_LOG"
if test "$1" = --opener; then
    test -z "${FAKE_OPENER:-}" || printf '%s\n' $FAKE_OPENER
    exit "${FAKE_OPENER_STATUS:-0}"
fi
test -z "${FAKE_CLASSES:-}" || printf '%s\n' $FAKE_CLASSES
exit "${FAKE_CLASSES_STATUS:-0}"
FAKE
chmod +x "$fake/tide-grant"
# A copy, for the tests after the ones that take it away.
cp "$fake/tide-grant" "$tmp/tide-grant.fake"

# run ENV... -- ARGS...: runs tide with the fakes first on PATH, in a
# tide session unless the env says otherwise.
run() {
    : > "$log"
    env PATH="$fake:$PATH" FAKE_LOG="$log" XDG_CURRENT_DESKTOP=tide:Hyprland \
        XDG_DATA_HOME="$tmp/home-data" XDG_DATA_DIRS="$tmp/sys-data" \
        XDG_CONFIG_HOME="$tmp/run-config" \
        "$@" > "$tmp/out" 2> "$tmp/err"
}

run "$qs" launch app one two
check "launch exits 0" test $? -eq 0
out=$(cat "$log")
check "launch waits for the shell" contains "$out" "systemctl --user start tide.service"
check "having asked whether it's up" contains "$out" "systemctl --user is-active tide.service"
check "launch grants focus to the command's basename" \
    contains "$out" 'hyprctl eval tide_focus.grant("app", nil, '
check "launch runs the app through uwsm app" contains "$out" "uwsm app -- app one two"
check "the app gets its arguments" contains "$out" "app one two"
check "the focused workspace, the grant, then its desktop-entry lookup, then the wait, then the app" \
    test "$(sed -n 's/ .*//p' "$log" | tr '\n' ' ')" = "hyprctl hyprctl tide-grant systemctl systemctl uwsm app "
check "the focused workspace is read first, to tell whether to ask for a name" \
    test "$(sed -n 1p "$log")" = "hyprctl -j activeworkspace"
check "the app gets the focused workspace's name, sanitized, as TIDE_WORKSPACE" \
    test "$(cat "$log.env")" = PR12login
check "a clean launch says nothing" test ! -s "$tmp/err"

run "$qs" launch --app org.gnome.Nautilus -- "$fake/app" .
check "--app names the grant" \
    contains "$(cat "$log")" 'tide_focus.grant("org.gnome.Nautilus")'
run "$qs" launch --app=kitty app
check "--app=ID works too" contains "$(cat "$log")" 'tide_focus.grant("kitty")'
run "$qs" launch --app org.example.Editor --app=example-editor -- "$fake/app"
check "repeated --app grants a list any of them can use" \
    contains "$(cat "$log")" 'tide_focus.grant({ "org.example.Editor", "example-editor" })'
run "$qs" launch --workspace 'PR-12, login (2)' app one
check "--workspace asks the guard to take the window to that workspace" \
    contains "$(cat "$log")" ', { workspace = "PR-12, login (2)" })'
check "and sets TIDE_WORKSPACE from it, not the focused workspace" test "$(cat "$log.env")" = PR12login2
check "and doesn't read the focused workspace" not_contains "$(cat "$log")" "activeworkspace"
for bad in 'team "x"' "it's" 'a`b' 'a\b' "$(printf 'a\tb')" 're@DP-2'; do
    run "$qs" launch --workspace "$bad" app
    check "--workspace refuses a name with a quote, backslash, @ or control character: $bad" test $? -eq 2
    check "and says why: $bad" contains "$(cat "$tmp/err")" "can't have quotes, backslashes, @ or control characters"
done
run FAKE_WORKSPACE='{
    "id": -1340,
    "name": "made \"outside\" tide \\ here",
    "monitor": "eDP-1"
}' "$qs" workspace
check "a focused workspace's JSON escapes are undone" test "$(cat "$tmp/out")" = madeoutsidetidehere
run "$qs" launch --workspace=docs --app kitty -- app
check "--workspace=NAME works too, with --app" \
    contains "$(cat "$log")" 'tide_focus.grant("kitty", nil, nil, { workspace = "docs" })'
run "$qs" launch --workspace '¿—? 🚀' app
check "a name with no letters or digits gives an empty TIDE_WORKSPACE" test "$(cat "$log.env")" = ""
# Letters and digits in any script stay, whatever the locale, and come out
# NFC: a decomposed é (as macOS can send it) is one letter.
run LC_ALL=C "$qs" launch --workspace 'Café-1' app
check "accented Latin stays, in the C locale too" test "$(cat "$log.env")" = 'Café1'
run "$qs" launch --workspace "$(printf 'Cafe\314\201 2')" app
check "a decomposed é comes out composed" test "$(cat "$log.env")" = "$(printf 'Caf\303\2512')"
run LC_ALL=C "$qs" launch --workspace 'Привет, мир' app
check "Cyrillic stays" test "$(cat "$log.env")" = 'Приветмир'
run "$qs" launch --workspace '日本語 メモ' app
check "CJK stays" test "$(cat "$log.env")" = '日本語メモ'
run "$qs" launch --workspace 'build-١٢ ✨' app
check "digits from another script stay, and emoji go" test "$(cat "$log.env")" = 'build١٢'
run FAKE_WSNAME_STATUS=1 "$qs" launch --workspace docs app
check "a name tide-grant can't clean still launches" contains "$(cat "$log")" "uwsm app -- app"
check "with an empty TIDE_WORKSPACE" test "$(cat "$log.env")" = ""
check "and says why" contains "$(cat "$tmp/err")" "tide-grant couldn't keep the workspace's name to its letters and digits"
check "and says so in a notification too" contains "$(cat "$log")" "notify-send -a tide TIDE_WORKSPACE not set Couldn't keep the workspace's name"
run "$qs" launch --workspace '  ' app
check "a blank --workspace is refused" test $? -eq 2
check "and starts nothing" test ! -s "$log"
run "$qs" launch --workspace "$(printf 'a\nb')" app
check "a --workspace of two lines is refused" test $? -eq 2
check "and says why" contains "$(cat "$tmp/err")" "--workspace takes a workspace's name, one line of text"
run "$qs" launch --workspace
check "--workspace with no name is refused" test $? -eq 2
run FAKE_WORKSPACE_STATUS=1 FAKE_WORKSPACE='no instance' "$qs" launch app
check "a focused workspace that can't be read still launches" contains "$(cat "$log")" "uwsm app -- app"
check "with an empty TIDE_WORKSPACE" test "$(cat "$log.env")" = ""
check "and says why" contains "$(cat "$tmp/err")" "couldn't read the focused workspace: no instance"
check "and says so in a notification too" contains "$(cat "$log")" "notify-send -a tide TIDE_WORKSPACE not set"
run FAKE_WORKSPACE='{}' "$qs" launch app
check "a reply naming no workspace is reported" contains "$(cat "$tmp/err")" "couldn't read the focused workspace's name from: {}"

run "$qs" workspace
check "tide workspace prints the focused workspace's name, sanitized" test "$(cat "$tmp/out")" = PR12login
run FAKE_WORKSPACE='{
    "id": -1338,
    "name": "in",
    "monitor": "eDP-1"
}' "$qs" workspace
check "and home's" test "$(cat "$tmp/out")" = in
run FAKE_WORKSPACE='{
    "id": -1341,
    "name": "PR-12 login@DP-2",
    "monitor": "DP-2"
}' "$qs" workspace
check "a monitor's part is its workspace's name" test "$(cat "$tmp/out")" = PR12login
run FAKE_WORKSPACE_STATUS=1 FAKE_WORKSPACE='oops' "$qs" workspace
check "tide workspace fails when it can't ask" test $? -eq 1
check "and says why" contains "$(cat "$tmp/err")" "tide workspace: couldn't read the focused workspace: oops"
run FAKE_WSNAME_STATUS=1 "$qs" workspace
check "tide workspace fails when tide-grant can't clean the name" test $? -eq 1
check "and says why" contains "$(cat "$tmp/err")" "tide workspace: tide-grant couldn't keep the workspace's name"
run FAKE_WORKSPACE='{
    "id": -1341,
    "name": "Заметки 2",
    "monitor": "eDP-1"
}' LC_ALL=C "$qs" workspace
check "tide workspace keeps letters in any script" test "$(cat "$tmp/out")" = 'Заметки2'
run "$qs" workspace extra
check "tide workspace takes no arguments" test $? -eq 2

run "$qs" launch --new-workspace app one
check "--new-workspace is gone: the name prompt names a workspace" test $? -eq 2

# A launch from home, once its askForName is on, asks the shell's name
# prompt first (SPEC.md §6.5), and waits on a FIFO for its answer, so the
# app starts from here, in the caller's environment, with TIDE_WORKSPACE
# and the grant for the workspace chosen. The fake qs answers $FAKE_ANSWER
# ("workspace docs" by default; "none" answers nothing) once it's asked.
mkdir -p "$tmp/run-config/hypr" "$tmp/prompt-runtime"
# A file from a shell before askForName lists no ask_for_name, and then
# none asks, home included.
printf '%s\n' 'return {' '    home = "PR-12 login",' '    in_apps = {},' '}' > "$tmp/run-config/hypr/tide-workspaces.lua"
cat > "$fake/qs" <<'FAKE'
#!/bin/sh
printf 'qs %s\n' "$*" >> "$FAKE_LOG"
printf '%s\n' "$7" > "$FAKE_LOG.request"
fifo=$(printf '%s' "$7" | sed -n 's/.*"answer": "\([^"]*\)".*/\1/p')
if test "${FAKE_QS_STATUS:-0}" -eq 0 && test "${FAKE_ANSWER-}" != none; then
    # Answered later, as the shell does: not on the reply's pipe, which
    # tide launch reads to its end before it waits on the FIFO.
    (exec >/dev/null 2>&1; printf '%s\n' "${FAKE_ANSWER-workspace docs}" > "$fifo") &
fi
echo "${FAKE_QS_REPLY-asked}"
exit "${FAKE_QS_STATUS:-0}"
FAKE
chmod +x "$fake/qs"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" "$qs" launch app
check "with no ask_for_name, a launch from home doesn't ask" not_contains "$(cat "$log")" "qs -c tide"
check "and starts where you are" contains "$(cat "$log")" "uwsm app -- app"
printf '%s\n' 'return {' '    home = "PR-12 login",' '    in_apps = {},' '    ask_for_name = {' '        "PR-12 login",' '    },' '    pinned = {},' '}' \
    > "$tmp/run-config/hypr/tide-workspaces.lua"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" CALLER_SETTING=kept "$qs" launch --app org.example.Editor -- "$fake/app" one
check "a launch from home asks the name prompt" contains "$(cat "$log")" "qs -c tide ipc call prompt launch"
check "it says which apps, and where to answer" \
    python3 -c 'import json, sys; r = json.load(open(sys.argv[1])); assert r["apps"] == ["org.example.Editor"], r; assert r["grants"] == ["org.example.Editor"], r; assert r["answer"].startswith(sys.argv[2] + "/tide-prompt."), r' "$log.request" "$tmp/prompt-runtime"
check "then grants the window a move to the workspace chosen" \
    contains "$(cat "$log")" 'tide_focus.grant("org.example.Editor", nil, nil, { workspace = "docs" })'
check "and starts the app itself" contains "$(cat "$log")" "uwsm app -- $fake/app one"
check "with that workspace as TIDE_WORKSPACE" test "$(cat "$log.env")" = docs
check "in the caller's environment" test "$(cat "$log.caller")" = kept
check "and leaves no FIFO behind" test -z "$(ls "$tmp/prompt-runtime")"
: > "$log"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_WORKSPACE='{
    "id": -1342,
    "name": "PR-12 login@DP-2",
    "monitor": "DP-2"
}' "$qs" launch app
check "a launch from home's part on another monitor asks too" contains "$(cat "$log")" "qs -c tide ipc call prompt launch"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_ANSWER=cancel "$qs" launch app
check "Esc at the prompt exits 0" test $? -eq 0
check "and launches nothing" not_contains "$(cat "$log")" "uwsm app"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_PROGRAM=thunderbird FAKE_CLASSES="org.mozilla.Thunderbird" "$qs" launch env thunderbird
check "without --app, it names the program past wrappers and its desktop entries' classes" \
    python3 -c 'import json, sys; r = json.load(open(sys.argv[1])); assert r["apps"] == ["thunderbird", "org.mozilla.Thunderbird"], r' "$log.request"
# A key bound to a launcher script grants '*', which names no app, so the
# prompt is told the script's own classes: Super+C's `--app '*' --
# runenv google-chat` is google-chat's, one of home's apps, not a window
# to ask a workspace for (SPEC.md §6.5).
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_PROGRAM=google-chat FAKE_CLASSES="chrome-chat.google.com__-Default" \
    "$qs" launch --app '*' -- runenv google-chat
check "with --app '*', it names the program past wrappers and its classes" \
    python3 -c 'import json, sys; r = json.load(open(sys.argv[1])); assert r["apps"] == ["google-chat", "chrome-chat.google.com__-Default"], r' "$log.request"
check "and still grants any app's window" contains "$(cat "$log")" 'tide_focus.grant("*", nil, nil, { workspace = "docs" })'
check "and tells the prompt the grant is any window's, so a window sent home is matched past the wrapper" \
    python3 -c 'import json, sys; r = json.load(open(sys.argv[1])); assert r["grants"] == ["*"], r' "$log.request"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_ANSWER=gibberish "$qs" launch app
check "an answer it can't read launches nothing" not_contains "$(cat "$log")" "uwsm app"
check "and says so" contains "$(cat "$tmp/err")" "no answer from the name prompt (gibberish)"
run "$qs" launch --workspace docs app
check "a launch naming its workspace doesn't ask" not_contains "$(cat "$log")" "qs -c tide"
check "and starts" contains "$(cat "$log")" "uwsm app -- app"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_QS_STATUS=1 FAKE_QS_REPLY='No running instances for "tide"' "$qs" launch app
check "with no shell to ask, it launches where you are" contains "$(cat "$log")" "uwsm app -- app"
check "and says why" contains "$(cat "$tmp/err")" "the shell's name prompt couldn't be asked for a workspace (No running instances"
check "in a notification too" contains "$(cat "$log")" "notify-send -a tide No name prompt"
check "and leaves no FIFO behind either" test -z "$(ls "$tmp/prompt-runtime")"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_ANSWER=none FAKE_QS_REPLY='refused: not JSON' "$qs" launch app
check "a prompt that refuses the request launches here too" contains "$(cat "$log")" "uwsm app -- app"
run XDG_RUNTIME_DIR= "$qs" launch app
check "with no XDG_RUNTIME_DIR to hear an answer in, it launches here" contains "$(cat "$log")" "uwsm app -- app"
check "and says why" contains "$(cat "$tmp/err")" "no XDG_RUNTIME_DIR"
# --background, as Start at login runs each command (SPEC.md §16): even
# from home, no name prompt and no grant, so nothing it opens takes focus;
# it still waits for the shell and runs through uwsm app.
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" "$qs" launch --background -- app one
check "a background launch exits 0" test $? -eq 0
check "a background launch from home doesn't ask the name prompt" not_contains "$(cat "$log")" "qs -c tide"
check "records no grant" not_contains "$(cat "$log")" "tide_focus"
check "and reads the workspace, waits for the shell, then starts the app" \
    test "$(sed -n 's/ .*//p' "$log" | tr '\n' ' ')" = "hyprctl systemctl systemctl uwsm app "
check "with the focused workspace as TIDE_WORKSPACE" test "$(cat "$log.env")" = PR12login
check "a clean background launch says nothing" test ! -s "$tmp/err"
check "and says it's starting on stdout, as Start at login waits for" test "$(cat "$tmp/out")" = "tide launch: starting"
run FAKE_WORKSPACE_STATUS=1 FAKE_WORKSPACE='no' "$qs" launch --background app
check "a background launch that can't read the workspace still starts" contains "$(cat "$log")" "uwsm app -- app"
check "with an empty TIDE_WORKSPACE, and says why" \
    test "$(cat "$log.env"):$(grep -c 'TIDE_WORKSPACE not set' "$log")" = ":1"
run "$qs" launch --background --app kitty -- app
check "--background with --app is refused" test "$?:$(cat "$log")" = "2:"
check "and says why" contains "$(cat "$tmp/err")" "--background records no focus grant, so it takes no --workspace or --app"
run "$qs" launch --background --workspace docs app
check "--background with --workspace is refused" test $? -eq 2
# Which workspaces ask is each one's askForName (SPEC.md §6.5), which the
# shell writes as ask_for_name; the file above names home.
printf '%s\n' 'return {' '    home = "PR-12 login",' '    in_apps = {},' '    ask_for_name = {' '        "re",' '    },' '    pinned = {},' '}' \
    > "$tmp/run-config/hypr/tide-workspaces.lua"
: > "$log"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_WORKSPACE='{
    "id": -1339,
    "name": "RE",
    "monitor": "eDP-1"
}' "$qs" launch app
check "a launch from a workspace whose askForName is on asks, ignoring case" contains "$(cat "$log")" "qs -c tide ipc call prompt launch"
check "and goes where the prompt says" contains "$(cat "$log")" "workspace = \"docs\" })"
: > "$log"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" "$qs" launch app
check "a launch from home, whose askForName is off, doesn't ask" not_contains "$(cat "$log")" "qs -c tide"
check "and starts where you are" contains "$(cat "$log")" "uwsm app -- app"
printf '%s\n' 'return {' '    home = "PR-12 login",' '    in_apps = {},' '    ask_for_name = {},' '    pinned = {},' '}' \
    > "$tmp/run-config/hypr/tide-workspaces.lua"
: > "$log"
run XDG_RUNTIME_DIR="$tmp/prompt-runtime" FAKE_WORKSPACE='{
    "id": -1339,
    "name": "re",
    "monitor": "eDP-1"
}' "$qs" launch app
check "with no workspace asking, a launch from any doesn't" not_contains "$(cat "$log")" "qs -c tide"
rm "$tmp/run-config/hypr/tide-workspaces.lua" "$fake/qs"
run "$qs" launch app
check "with no home named, a launch doesn't ask" not_contains "$(cat "$log")" "qs -c tide"
run "$qs" launch --app=kitty app
check "a plain launch's grant has no options" \
    contains "$(cat "$log")" 'tide_focus.grant("kitty")'
run "$qs" launch --app '*' --app firefox -- app
check "--app '*' beside another ID is refused" test $? -eq 2
check "--app '*' beside another ID says why" \
    contains "$(cat "$tmp/err")" "--app '*' grants any app's window"
check "--app '*' beside another ID starts nothing" test ! -s "$log"
run "$qs" launch --app firefox --app '*' -- app
check "--app '*' after another ID is refused too" test $? -eq 2
run "$qs" launch --app '' -- "$fake/app"
check "an empty --app falls back to the basename" \
    contains "$(cat "$log")" 'tide_focus.grant("app", nil, '
run FAKE_HYPRCTL_REPLY='error: no tide_focus' "$qs" launch --app a --app b -- app
check "a rejected list grant names every ID" \
    contains "$(cat "$tmp/err")" "couldn't record a focus grant for a, b: error"
run "$qs" launch --app '*' -- "$fake/app"
check "--app '*' grants the next window of any app" \
    contains "$(cat "$log")" 'tide_focus.grant("*")'
for opener in xdg-open "gio open"; do
    printf '#!/bin/sh\n' > "$fake/${opener%% *}"
    chmod +x "$fake/${opener%% *}"
    # shellcheck disable=SC2086  # "gio open" is two words
    run "$qs" launch "$fake"/$opener https://example.com/
    check "$opener whose app isn't found grants the first window of any app" \
        contains "$(cat "$log")" 'tide_focus.grant("*")'
    # shellcheck disable=SC2086
    run FAKE_OPENER="org.mozilla.firefox firefox" "$qs" launch "$fake"/$opener https://example.com/
    check "$opener's whole command goes to the lookup" \
        test "$(grep tide-grant "$log")" = "tide-grant --opener -- $fake/$opener https://example.com/"
    check "$opener grants the app it opens with" \
        contains "$(cat "$log")" 'tide_focus.grant({ "org.mozilla.firefox", "firefox" })'
    check "$opener's lookup comes before the grant" \
        test "$(sed -n 's/ .*//p' "$log" | sed 1d | head -n 2 | tr '\n' ' ')" = "tide-grant hyprctl "
    check "$opener's lookup says nothing" test ! -s "$tmp/err"
done
run FAKE_OPENER=org.example.Editor "$qs" launch "$fake/xdg-open" notes.txt
check "one class is granted as a string" \
    contains "$(cat "$log")" 'tide_focus.grant("org.example.Editor")'
run FAKE_OPENER_STATUS=1 "$qs" launch "$fake/xdg-open" https://example.com/
check "a failed opener lookup is reported" \
    contains "$(cat "$tmp/err")" "tide-grant couldn't find the app $fake/xdg-open opens with"
check "a failed opener lookup grants any app's window" \
    contains "$(cat "$log")" 'tide_focus.grant("*")'
run FAKE_PROGRAM=gio FAKE_OPENER=org.mozilla.firefox "$qs" launch nice -n 5 gio open https://example.com/
check "a wrapped gio open goes to the opener lookup" \
    test "$(grep tide-grant "$log")" = "tide-grant --opener -- nice -n 5 gio open https://example.com/"
check "a wrapped gio open grants the app it opens with" \
    contains "$(cat "$log")" 'tide_focus.grant("org.mozilla.firefox")'
# tide-grant tells an opener from the rest at the program's own position,
# and exits 3 for a command that runs none.
run FAKE_PROGRAM=gio FAKE_OPENER_STATUS=3 "$qs" launch env --unset gio gio trash file.txt
check "a gio command goes to the opener lookup whole" \
    test "$(grep tide-grant "$log")" = "tide-grant --opener -- env --unset gio gio trash file.txt"
check "a command running no opener grants its program" \
    contains "$(cat "$log")" 'tide_focus.grant("gio")'
check "a command running no opener says nothing" test ! -s "$tmp/err"
run FAKE_OPENER_STATUS=3 "$qs" launch "$fake/gio" trash file.txt
check "gio trash opens no app, so it grants no wildcard" \
    contains "$(cat "$log")" 'tide_focus.grant("gio")'
run "$qs" launch --app 'a"b\c' app
check "the grant escapes the ID for Lua" \
    contains "$(cat "$log")" 'tide_focus.grant("a\"b\\c")'

# tide app-classes prints what a launch's grant finds, for the shell's
# home apps (SPEC.md §6.5).
run FAKE_PROGRAM=google-calendar FAKE_CLASSES="chrome-calendar.google.com__-Default" "$qs" app-classes -- google-calendar
check "app-classes exits 0" test $? -eq 0
check "app-classes prints the program and its classes" \
    test "$(cat "$tmp/out")" = "google-calendar
chrome-calendar.google.com__-Default"
run FAKE_OPENER_STATUS=3 "$qs" app-classes -- "$fake/gio" trash file.txt
check "app-classes falls back to gio when gio isn't opening" test $? -eq 0
check "and prints gio" test "$(cat "$tmp/out")" = "gio"
run "$qs" app-classes
check "app-classes needs a command" test $? -eq 2

# A program's desktop entries name the classes its window may have; tide-grant
# reads them (its own tests cover how).
printf '#!/bin/sh\n' > "$fake/editor"
chmod +x "$fake/editor"
run FAKE_CLASSES="org.example.Editor example-editor-x11 EDITOR" "$qs" launch editor
# The grant is keyed by tide's pid, so the extend finds that grant only.
key=$(sed -n '2s/^hyprctl eval tide_focus.grant("editor", nil, \([0-9][0-9]*\))$/\1/p' "$log")
check "the program's own grant goes in first, keyed by tide's pid" test -n "$key"
check "its classes are read after the grant" test "$(sed -n 3p "$log")" = 'tide-grant --classes -- editor'
check "its desktop entries' classes are added to that grant, by its key, without repeats" \
    test "$(sed -n 4p "$log")" = "hyprctl eval tide_focus.extend(\"editor\", { \"org.example.Editor\", \"example-editor-x11\" }, nil, $key)"
check "reading desktop entries says nothing" test ! -s "$tmp/err"
run "$qs" launch "$fake/editor" --writer letter.odt
check "the command goes to the lookup as written" \
    test "$(grep 'tide-grant' "$log")" = "tide-grant --classes -- $fake/editor --writer letter.odt"
check "a program run by path is still granted by name" \
    contains "$(cat "$log")" 'tide_focus.grant("editor", nil, '
# Past wrappers: the program tide-grant finds is granted, and the whole
# command goes to the lookup.
run FAKE_PROGRAM=editor FAKE_CLASSES="org.example.Editor" "$qs" launch env MODE=a editor
check "a wrapped program is granted by its own name" \
    contains "$(cat "$log")" 'tide_focus.grant("editor", nil, '
check "the wrapped command goes to the lookup whole" \
    test "$(grep 'tide-grant' "$log")" = "tide-grant --classes -- env MODE=a editor"
check "the wrapped command runs as given" contains "$(cat "$log")" "uwsm app -- env MODE=a editor"
run FAKE_PROGRAM=/opt/x/xdg-open FAKE_OPENER=org.mozilla.firefox "$qs" launch nice -n 5 xdg-open https://example.com/
check "a wrapped opener's command goes to the lookup whole" \
    test "$(grep tide-grant "$log")" = "tide-grant --opener -- nice -n 5 xdg-open https://example.com/"
check "a wrapped opener grants the app it opens with" \
    contains "$(cat "$log")" 'tide_focus.grant("org.mozilla.firefox")'
run FAKE_PROGRAM= "$qs" launch env --help > /dev/null
check "a command that runs no program is granted its first word" \
    contains "$(cat "$log")" 'tide_focus.grant("env", nil, '
run FAKE_PROGRAM=editor FAKE_PROGRAM_STATUS=2 "$qs" launch env editor
check "a failed program lookup is reported" \
    contains "$(cat "$tmp/err")" "tide-grant couldn't read the program env runs"
check "a failed program lookup grants the first word" \
    contains "$(cat "$log")" 'tide_focus.grant("env", nil, '
run "$qs" launch editor
check "no classes, no extend" test "$(grep -c 'tide_focus' "$log")" -eq 1
run FAKE_CLASSES_STATUS=1 "$qs" launch editor
check "a failed lookup is reported" contains "$(cat "$tmp/err")" "tide-grant couldn't read editor's desktop entries"
check "a failed lookup still launches the app" contains "$(cat "$log")" "uwsm app -- editor"
run FAKE_HYPRCTL_REPLY='error: no tide_focus' FAKE_CLASSES="org.example.Editor" "$qs" launch editor
check "a failed grant isn't widened" test "$(grep -c 'tide_focus' "$log")" -eq 1
run FAKE_CLASSES="org.example.Editor" "$qs" launch --app editor -- editor
check "--app is taken as given, without reading desktop entries" \
    test "$(grep -c 'tide-grant\|extend' "$log")" -eq 0
rm "$fake/tide-grant"
run "$qs" launch editor
check "without tide-grant the grant names the program alone, and says why" \
    contains "$(cat "$tmp/err")" "no tide-grant, so editor's desktop entries weren't read"
run "$qs" launch "$fake/gio" trash file.txt
check "without tide-grant, gio trash still grants gio" contains "$(cat "$log")" 'tide_focus.grant("gio")'
run "$qs" launch "$fake/xdg-open" https://example.com/
check "without tide-grant, an opener grants any app's window" contains "$(cat "$log")" 'tide_focus.grant("*")'
check "without tide-grant, an opener says why" contains "$(cat "$tmp/err")" "no tide-grant, so the app"
run "$qs" launch --workspace docs app
check "without tide-grant, the app still starts" contains "$(cat "$log")" "uwsm app -- app"
check "with an empty TIDE_WORKSPACE, rather than one tr cut bytes out of" test "$(cat "$log.env")" = ""
check "and says why" contains "$(cat "$tmp/err")" "no tide-grant, so the workspace's name couldn't be kept to its letters and digits"

run XDG_CURRENT_DESKTOP=KDE "$qs" launch app x
out=$(cat "$log")
check "outside tide it just runs the command" test "$out" = "app x"

# A stuck shell, still starting: the wait gives up at the bound and the app
# starts anyway.
run TIDE_LAUNCH_WAIT=1 FAKE_IS_ACTIVE=activating FAKE_SYSTEMCTL_SLEEP=5 "$qs" launch app
check "a stuck shell still launches the app" contains "$(cat "$log")" "app "
check "a stuck shell is reported" contains "$(cat "$tmp/err")" "the shell isn't ready"
for bad in 0 abc -1 3601 999999999999999999999; do
    run TIDE_LAUNCH_WAIT="$bad" "$qs" launch app
    check "TIDE_LAUNCH_WAIT=$bad is reported by name" \
        contains "$(cat "$tmp/err")" "TIDE_LAUNCH_WAIT must be a whole number of seconds from 1 to 3600, not '$bad'"
    check "TIDE_LAUNCH_WAIT=$bad still launches the app" contains "$(cat "$log")" "uwsm app -- app"
done
run FAKE_SYSTEMCTL_STATUS=1 "$qs" launch app
check "a failed shell still launches the app" contains "$(cat "$log")" "uwsm app -- app"
check "a failed shell is reported with systemctl's error" \
    contains "$(cat "$tmp/err")" "Job failed"

# A shell that has failed for good isn't started again by an app key: each
# press would wait out a whole start, and stop the fallback's bar.
run FAKE_IS_ACTIVE=failed FAKE_SYSTEMCTL_SLEEP=5 TIDE_LAUNCH_WAIT=5 "$qs" launch app
check "with the shell failed, launch doesn't start it again" not_contains "$(cat "$log")" "systemctl --user start"
check "with the shell failed, the app still launches" contains "$(cat "$log")" "uwsm app -- app"
check "with the shell failed, it says so, and how to start it" \
    contains "$(cat "$tmp/err")" "tide launch: the shell has failed, so app starts without it; \`systemctl --user restart tide\` starts the shell again"
run FAKE_IS_ACTIVE=failed "$qs" launch --background -- app
check "with the shell failed, a background launch doesn't start it either" not_contains "$(cat "$log")" "systemctl --user start"
check "and still launches" contains "$(cat "$log")" "uwsm app -- app"
# The bound is for the whole wait: a user manager that doesn't answer the
# question isn't then asked to start the shell, for the bound over again.
run FAKE_SYSTEMCTL_SLEEP=5 TIDE_LAUNCH_WAIT=1 "$qs" launch app
check "with no answer about the shell, launch doesn't go on to start it" not_contains "$(cat "$log")" "systemctl --user start"
check "with no answer about the shell, the app still launches" contains "$(cat "$log")" "uwsm app -- app"
check "with no answer about the shell, it says so" \
    contains "$(cat "$tmp/err")" "tide launch: the user manager didn't say in 1 s whether the shell is up; starting app anyway"
# One that's up needs no start, and one on its way up is waited for.
run FAKE_IS_ACTIVE=active "$qs" launch app
check "with the shell up, launch starts nothing" not_contains "$(cat "$log")" "systemctl --user start"
check "with the shell up, launch says nothing of it" not_contains "$(cat "$tmp/err")" "the shell"
check "with the shell up, the app launches" contains "$(cat "$log")" "uwsm app -- app"
run FAKE_IS_ACTIVE=activating "$qs" launch app
check "with the shell starting, launch waits for it" contains "$(cat "$log")" "systemctl --user start tide.service"
run FAKE_IS_ACTIVE=inactive "$qs" launch app
check "with the shell stopped, launch starts it" contains "$(cat "$log")" "systemctl --user start tide.service"

run FAKE_HYPRCTL_REPLY='error: attempt to index a nil value' "$qs" launch app
check "a rejected grant still launches the app" contains "$(cat "$log")" "uwsm app -- app"
check "a rejected grant is reported" \
    contains "$(cat "$tmp/err")" "couldn't record a focus grant for app: error: attempt"

run "$qs" grant google-chrome
check "grant exits 0 once recorded" test $? -eq 0
check "grant records only the grant, falling back to the app's last window" \
    test "$(cat "$log")" = 'hyprctl eval tide_focus.grant_or_recent("google-chrome")'
run "$qs" grant 'a"b'
check "grant escapes the ID for Lua" contains "$(cat "$log")" 'tide_focus.grant_or_recent("a\"b")'
run FAKE_HYPRCTL_REPLY='error: no tide_focus' "$qs" grant app
check "a rejected grant exits 1" test $? -eq 1
check "a rejected grant says why" \
    contains "$(cat "$tmp/err")" "tide grant: couldn't record a focus grant for app: error: no tide_focus"
run "$qs" grant chrome-a__-Default chrome-a__-Profile_1
check "grant takes several IDs as one grant" \
    test "$(cat "$log")" = 'hyprctl eval tide_focus.grant_or_recent({ "chrome-a__-Default", "chrome-a__-Profile_1" })'
run "$qs" focus chrome-a__-Default chrome-a__-Profile_1
check "focus takes several IDs" \
    test "$(cat "$log")" = 'hyprctl eval tide_focus.focus_recent({ "chrome-a__-Default", "chrome-a__-Profile_1" })'
run "$qs" grant app ''
check "grant with an empty ID is a usage error" test $? -eq 2
run XDG_CURRENT_DESKTOP=KDE "$qs" grant app
check "outside tide grant does nothing" test $? -eq 0 -a ! -s "$log"
run "$qs" focus org.example.Chat
check "focus exits 0 once the guard took it" test $? -eq 0
check "focus asks the guard for the app's most recent window" \
    test "$(cat "$log")" = 'hyprctl eval tide_focus.focus_recent("org.example.Chat")'
run FAKE_HYPRCTL_REPLY='error: no tide_focus' "$qs" focus app
check "a rejected focus exits 1" test $? -eq 1
check "a rejected focus says why" \
    contains "$(cat "$tmp/err")" "tide focus: couldn't focus its window for app: error: no tide_focus"
run XDG_CURRENT_DESKTOP=KDE "$qs" focus app
check "outside tide focus does nothing" test $? -eq 0 -a ! -s "$log"
run "$qs" focus
check "focus with no ID is a usage error" test $? -eq 2

run FAKE_HYPRCTL_REPLY=true "$qs" prompt-focus
check "prompt-focus exits 0 when the guard lets the prompt focus" test $? -eq 0
check "prompt-focus asks the guard with repl, which returns its answer" \
    test "$(cat "$log")" = 'hyprctl repl tide_focus.prompt_may_focus()'
run FAKE_HYPRCTL_REPLY=true "$qs" prompt-focus --requester-pid 4321
check "prompt-focus --requester-pid passes the pid to Hyprland's guard" \
    test "$?:$(cat "$log")" = '0:hyprctl repl tide_focus.prompt_may_focus(4321)'
run FAKE_HYPRCTL_REPLY=false "$qs" prompt-focus --requester-pid=4321
check "prompt-focus --requester-pid=PID works too" \
    test "$?:$(cat "$log")" = '1:hyprctl repl tide_focus.prompt_may_focus(4321)'
run FAKE_HYPRCTL_REPLY=false "$qs" prompt-focus
check "prompt-focus exits 1 when the guard says no" test $? -eq 1
check "a no is an answer, not an error" test ! -s "$tmp/err"
run FAKE_HYPRCTL_REPLY='error: attempt to call a nil value (field prompt_may_focus)' "$qs" prompt-focus
check "prompt-focus exits 2 when the guard can't answer" test $? -eq 2
check "prompt-focus says why it can't tell" \
    contains "$(cat "$tmp/err")" "tide prompt-focus: couldn't ask the focus guard: error: attempt to call a nil value"
run FAKE_HYPRCTL_REPLY=ok "$qs" prompt-focus
check "eval's plain ok isn't an answer" \
    test "$?:$(cat "$tmp/err")" = "2:tide prompt-focus: couldn't ask the focus guard: ok"
run XDG_CURRENT_DESKTOP=KDE "$qs" prompt-focus
check "outside tide prompt-focus can't tell" test $? -eq 2 -a ! -s "$log"

# hypridle's displays-off step and its resume (SPEC.md §10).
run "$qs" displays off
check "displays off exits 0 when Hyprland takes it" test $? -eq 0
check "displays off is Hyprland's dpms dispatcher" \
    test "$(cat "$log")" = 'hyprctl dispatch hl.dsp.dpms({ action = "off" })'
run "$qs" displays on
check "displays on turns them on again" \
    test "$(cat "$log")" = 'hyprctl dispatch hl.dsp.dpms({ action = "on" })'
run FAKE_HYPRCTL_REPLY='error: unknown dispatcher' "$qs" displays off
check "displays exits 1 when Hyprland refuses" test $? -eq 1
check "and says why" contains "$(cat "$tmp/err")" "tide displays: couldn't turn the displays off: error: unknown dispatcher"
run "$qs" displays dim
check "displays takes only on or off" test $? -eq 2 -a ! -s "$log"
run "$qs" prompt-focus now
check "prompt-focus takes no positional arguments" test $? -eq 2
for bad in "" "0" "1" "012" "abc" "-5"; do
    run "$qs" prompt-focus --requester-pid "$bad"
    check "prompt-focus rejects --requester-pid '$bad'" test $? -eq 2 -a ! -s "$log"
    run "$qs" prompt-focus "--requester-pid=$bad"
    check "prompt-focus rejects --requester-pid='$bad'" test $? -eq 2 -a ! -s "$log"
done
run "$qs" prompt-focus --requester-pid
check "prompt-focus rejects --requester-pid without a value" test $? -eq 2 -a ! -s "$log"

# In tidewm's session (SPEC.md §5.3), the guard and the focused workspace
# are tidewm's, asked through tide-msg, and Hyprland is never asked.
cp "$tmp/tide-grant.fake" "$fake/tide-grant"
tw=XDG_CURRENT_DESKTOP=tidewm:tide
run "$tw" "$qs" launch app one two
check "on tidewm, launch exits 0" test $? -eq 0
check "on tidewm, the focused workspace comes from tidewm, first" \
    test "$(sed -n 1p "$log")" = "tide-msg --focused-workspace"
check "on tidewm, the grant goes to tidewm, keyed by tide's pid" \
    grep -qE '^tide-msg grant --key [0-9]+ app$' "$log"
check "on tidewm, Hyprland isn't asked" not_contains "$(cat "$log")" hyprctl
check "on tidewm, the app runs through uwsm app" contains "$(cat "$log")" "uwsm app -- app one two"
check "on tidewm, the app gets the workspace's name" test "$(cat "$log.env")" = PR12login
check "on tidewm, a clean launch says nothing" test ! -s "$tmp/err"
run "$tw" FAKE_CLASSES="org.example.Editor example-editor-x11 EDITOR" "$qs" launch editor
key=$(sed -n 's/^tide-msg grant --key \([0-9][0-9]*\) editor$/\1/p' "$log")
check "on tidewm, the program's grant is keyed" test -n "$key"
check "on tidewm, its desktop entries' classes are added to that grant, by its key" \
    test "$(grep 'grant extend' "$log")" = "tide-msg grant extend --key $key editor org.example.Editor example-editor-x11"
run "$tw" "$qs" launch --workspace 'PR-12, login (2)' --app kitty --app org.kitty -- app
check "on tidewm, --workspace and the IDs go in as tidewm reads them, quoted where they need it" \
    grep -qxF 'tide-msg grant --workspace "PR-12, login (2)" kitty org.kitty' "$log"
check "on tidewm, --workspace reads no focused workspace" not_contains "$(cat "$log")" "--focused-workspace"
run "$tw" "$qs" launch "$fake/xdg-open" https://example.com/
check "on tidewm, an opener whose app isn't found grants the first window of any app" \
    grep -qxF 'tide-msg grant *' "$log"
run "$tw" FAKE_OPENER="org.mozilla.firefox firefox" "$qs" launch "$fake/xdg-open" https://example.com/
check "on tidewm, an opener grants the app it opens with" \
    grep -qxF 'tide-msg grant org.mozilla.firefox firefox' "$log"
run "$tw" FAKE_OPENER_STATUS=3 "$qs" launch "$fake/gio" trash file.txt
check "on tidewm, a command running no opener grants its program" \
    grep -qxF 'tide-msg grant gio' "$log"
run "$tw" "$qs" grant chrome-a__-Default 'My App'
check "on tidewm, grant falls back to the app's last window, as one grant" \
    test "$(cat "$log")" = 'tide-msg grant --or-recent chrome-a__-Default "My App"'
run "$tw" "$qs" focus org.example.Chat
check "on tidewm, focus brings up the app's most recent window" \
    test "$(cat "$log")" = 'tide-msg focus recent org.example.Chat'
run "$tw" "$qs" displays off
check "on tidewm, displays off is tidewm's output power, for every output" \
    test "$?:$(cat "$log")" = '0:tide-msg output * power off'
run "$tw" FAKE_TIDEMSG_STATUS=1 FAKE_TIDEMSG_ERROR='output * power on: An output refused to power on' "$qs" displays on
check "on tidewm, a refused power exits 1" test $? -eq 1
check "and says why" \
    contains "$(cat "$tmp/err")" "tide displays: couldn't turn the displays on: tide-msg: output * power on: An output refused to power on"
run "$tw" "$qs" grant 'a"b'
check "on tidewm, an ID with a quote is refused" test $? -eq 2
check "and says why" contains "$(cat "$tmp/err")" 'tidewm can'"'"'t be told the ID a"b'
check "and asks nothing" test ! -s "$log"
run "$tw" FAKE_TIDEMSG_STATUS=1 FAKE_TIDEMSG_ERROR='focus recent org.example.Chat: no window of org.example.Chat' "$qs" focus org.example.Chat
check "on tidewm, a refused focus exits 1" test $? -eq 1
check "and says why" \
    contains "$(cat "$tmp/err")" "tide focus: couldn't focus its window for org.example.Chat: tide-msg: focus recent org.example.Chat: no window of org.example.Chat"
run "$tw" FAKE_TIDEMSG_STATUS=2 FAKE_TIDEMSG_ERROR="SWAYSOCK isn't set, so there's no tidewm to ask" "$qs" launch app
check "on tidewm, a launch with no tidewm to ask still launches" contains "$(cat "$log")" "uwsm app -- app"
check "with an empty TIDE_WORKSPACE" test "$(cat "$log.env")" = ""
check "and says why" \
    contains "$(cat "$tmp/err")" "tide launch: couldn't read the focused workspace: tide-msg: SWAYSOCK isn't set, so there's no tidewm to ask"
check "and that the grant failed too" \
    contains "$(cat "$tmp/err")" "tide launch: couldn't record a focus grant for app: tide-msg: SWAYSOCK isn't set"
run "$tw" "$qs" workspace
check "on tidewm, tide workspace prints tidewm's focused one" test "$(cat "$tmp/out")" = PR12login
run "$tw" "$qs" prompt-focus
check "on tidewm, prompt-focus exits 0 when tidewm's guard lets the prompt focus" test $? -eq 0
check "it asks tidewm, not Hyprland" test "$(cat "$log")" = "tide-msg --prompt-may-focus"
run "$tw" "$qs" prompt-focus --requester-pid 4321
check "on tidewm, prompt-focus --requester-pid forwards the pid to tide-msg" \
    test "$?:$(cat "$log")" = "0:tide-msg --prompt-may-focus --requester-pid 4321"
run "$tw" FAKE_TIDEWM_PROMPT=1 "$qs" prompt-focus --requester-pid=4321
check "on tidewm, prompt-focus --requester-pid=PID forwards the pid and status" \
    test "$?:$(cat "$log")" = "1:tide-msg --prompt-may-focus --requester-pid 4321"
run "$tw" FAKE_TIDEWM_PROMPT=1 "$qs" prompt-focus
check "on tidewm, prompt-focus exits 1 when tidewm's guard says no" test $? -eq 1
check "and says nothing" test ! -s "$tmp/err"
run "$tw" FAKE_TIDEMSG_STATUS=2 FAKE_TIDEMSG_ERROR="SWAYSOCK isn't set, so there's no tidewm to ask" "$qs" prompt-focus
check "on tidewm, prompt-focus exits 2 when tidewm can't be asked" test $? -eq 2
check "and says why" \
    contains "$(cat "$tmp/err")" "tide prompt-focus: couldn't ask the focus guard: tide-msg: SWAYSOCK isn't set, so there's no tidewm to ask"
mv "$fake/tide-msg" "$tmp/tide-msg.away"
run "$tw" "$qs" grant app
check "on tidewm, grant without tide-msg exits 1" test $? -eq 1
check "and says how to get it" \
    contains "$(cat "$tmp/err")" "tide grant: no tide-msg, so couldn't record a focus grant for app (make install builds it)"
mv "$tmp/tide-msg.away" "$fake/tide-msg"
run "$qs" grant
check "grant with no ID is a usage error" test $? -eq 2
run "$qs" grant ''
check "grant with an empty ID is a usage error" test $? -eq 2

run "$qs" launch
check "launch with no command is a usage error" test $? -eq 2
run "$qs" launch --bogus app
check "an unknown option is a usage error" test $? -eq 2
run "$qs" frobnicate
check "an unknown subcommand is a usage error" test $? -eq 2

# autostart-allowed: the allowlist the autostart drop-in consults.
allowed() {
    env XDG_CONFIG_HOME="$tmp/config" sh "$qs" autostart-allowed "$1" 2>"$tmp/err"
}
# nm-applet runs only while the Quickshell shell's network agent doesn't
# (SPEC.md §5.6), as the shell says: the fake qs answers
# `ipc call agent status` with $FAKE_AGENT, or, unset, fails as qs does
# with no shell running (waybar's bar). The bar draws Bluetooth, so
# blueman's applet isn't allowed either way.
mkdir "$tmp/agent-bin"
cat > "$tmp/agent-bin/qs" <<'FAKE'
#!/bin/sh
if test "$*" != "-c tide ipc call agent status" || test -z "${FAKE_AGENT:-}"; then
    echo "No running instances for /home/user/.config/quickshell/tide/shell.qml" >&2
    exit 255
fi
echo "$FAKE_AGENT"
FAKE
chmod +x "$tmp/agent-bin/qs"
# Without qs on PATH at all: only what autostart-allowed runs.
mkdir "$tmp/no-qs-bin"
for tool in sh sed grep systemd-escape; do
    ln -s "$(command -v "$tool")" "$tmp/no-qs-bin/$tool"
done
nm_applet() {
    env PATH="${NM_PATH:-$tmp/agent-bin:$PATH}" FAKE_AGENT="${FAKE_AGENT:-}" XDG_CONFIG_HOME="$tmp/config" \
        sh "$qs" autostart-allowed 'app-nm\x2dapplet@autostart.service' 2>"$tmp/err"
    echo $?
}
for state in registered starting waiting "standing-aside 300"; do
    check "nm-applet is skipped while the shell's agent is $state" test "$(FAKE_AGENT=$state nm_applet)" -eq 1
done
check "the skip says why" contains "$(cat "$tmp/err")" "the shell's tide-agent asks for network passwords"
check "nm-applet runs when no shell answers (TIDE_BAR=waybar, or tide-shell's fallback)" test "$(nm_applet)" -eq 0
check "nm-applet runs when qs isn't installed, so tide-shell fell back to waybar" test "$(NM_PATH=$tmp/no-qs-bin nm_applet)" -eq 0
check "nm-applet runs with TIDE_AGENT=0" test "$(FAKE_AGENT=off nm_applet)" -eq 0
check "nm-applet runs when tide-agent couldn't start" test "$(FAKE_AGENT=missing nm_applet)" -eq 0
check "nm-applet runs when NetworkManager refused tide-agent" test "$(FAKE_AGENT='unregistered denied' nm_applet)" -eq 0
check "an answer that isn't a status allows nm-applet, and says so" test "$(FAKE_AGENT=bogus nm_applet)" -eq 0
check "and names it" contains "$(cat "$tmp/err")" "says 'bogus', which isn't a status"
# tide network-agent: the same decision, for tide doctor.
network_agent() {
    env PATH="${NM_PATH:-$tmp/agent-bin:$PATH}" FAKE_AGENT="${FAKE_AGENT:-}" sh "$qs" network-agent 2>"$tmp/err"
    echo "exit $?"
}
check "network-agent prints a registered agent's status and exits 0" \
    test "$(FAKE_AGENT=registered network_agent)" = "registered
exit 0"
check "network-agent prints none and exits 1 with no shell answering" test "$(network_agent)" = "none
exit 1"
check "network-agent exits 1 for a missing tide-agent" test "$(FAKE_AGENT=missing network_agent)" = "missing
exit 1"
check "network-agent takes no arguments" test "$(sh "$qs" network-agent extra 2>/dev/null; echo $?)" -eq 2
check "blueman's autostart is skipped" test "$(allowed 'app-blueman@autostart.service'; echo $?)" -eq 1
check "another desktop's autostart is skipped" test "$(allowed 'app-hplip\x2dsystray@autostart.service'; echo $?)" -eq 1
check "a skip says how to allow it" \
    contains "$(cat "$tmp/err")" "not starting hplip-systray in tide; add hplip-systray to $tmp/config/tide/autostart"
mkdir -p "$tmp/config/tide"
printf '# extra applets\nhplip-systray\n\n  xiccd  \nhas space\nhash#tag\n# commented-out\n\\x23lead\n' > "$tmp/config/tide/autostart"
check "the user's list allows more" allowed 'app-hplip\x2dsystray@autostart.service'
check "surrounding spaces in the user's list are ignored" allowed 'app-xiccd@autostart.service'
check "an ID with a space is matched whole" allowed 'app-has\x20space@autostart.service'
check "an ID with a # is matched whole" allowed 'app-hash\x23tag@autostart.service'
check "half of an ID with a space isn't allowed" test "$(allowed 'app-has@autostart.service'; echo $?)" -eq 1
check "an ID starting with # is allowed by its escaped form" allowed 'app-\x23lead@autostart.service'
check "a commented-out line allows nothing" test "$(allowed 'app-commented\x2dout@autostart.service'; echo $?)" -eq 1
check "nm-applet is still skipped beside the user's list while the shell's agent runs" \
    test "$(FAKE_AGENT=registered nm_applet)" -eq 1
printf 'nm-applet\n' >> "$tmp/config/tide/autostart"
check "nm-applet starts when the user's list names it, whatever the shell's agent" \
    test "$(FAKE_AGENT=registered nm_applet)" -eq 0
check "an applet the user's list lacks is skipped" \
    test "$(allowed 'app-blueman@autostart.service'; echo $?)" -eq 1
check "an entry the user's list lacks is still skipped" \
    test "$(allowed 'app-xfce4\x2dnotifyd@autostart.service'; echo $?)" -eq 1
rm -rf "$tmp/config"
mkdir -p "$tmp/config/tide/autostart"
check "an unreadable allowlist stops the check rather than denying" \
    test "$(allowed 'app-nm\x2dapplet@autostart.service'; echo $?)" -eq 3
check "an unreadable allowlist is named" contains "$(cat "$tmp/err")" "couldn't read $tmp/config/tide/autostart"
rm -rf "$tmp/config"
mkdir -p "$tmp/config/tide"
ln -s "$tmp/nowhere" "$tmp/config/tide/autostart"
check "a dangling allowlist symlink stops the check too" \
    test "$(allowed 'app-hplip\x2dsystray@autostart.service'; echo $?)" -eq 3
rm -rf "$tmp/config"
check "other escaped characters are undone too" \
    test "$(XDG_CONFIG_HOME="$tmp/config" sh "$qs" autostart-allowed 'app-org.example.a\x2bb@autostart.service' 2>&1)" = \
        "tide: not starting org.example.a+b in tide; add org.example.a+b to $tmp/config/tide/autostart to allow it"
check "a unit that isn't an autostart one is a usage error" test "$(allowed 'app-foo.service'; echo $?)" -eq 2

# autostart-sweep: an autostart unit left running from an earlier login,
# when the user manager outlived it (lingering, or a shpool session), never
# met the allowlist; the sweep stops those the allowlist skips. The fake
# systemctl lists $FAKE_UNITS as running, says this session began at
# monotonic 1000, and gives each unit the start time in $FAKE_STARTED
# ("unit=time" words). It logs every call.
mkdir "$tmp/sweep-bin"
cat > "$tmp/sweep-bin/systemctl" <<'FAKE'
#!/bin/sh
printf "systemctl %s\n" "$*" >> "$FAKE_LOG"
case "$*" in
    "--user list-units"*) for u in $FAKE_UNITS; do echo "$u loaded active running $u"; done ;;
    *"--value graphical-session.target") echo 1000 ;;
    "--user show -p Id -p ExecMainStartTimestampMonotonic"*)
        for pair in $FAKE_STARTED; do
            if test -n "${FAKE_TIME_FIRST:-}"; then
                printf 'ExecMainStartTimestampMonotonic=%s\nId=%s\n\n' "${pair##*=}" "${pair%=*}"
            else
                printf 'Id=%s\nExecMainStartTimestampMonotonic=%s\n\n' "${pair%=*}" "${pair##*=}"
            fi
        done ;;
esac
FAKE
chmod +x "$tmp/sweep-bin/systemctl"
sweep() {
    : > "$log"
    env PATH="$tmp/sweep-bin:$tmp/agent-bin:$PATH" FAKE_LOG="$log" FAKE_AGENT="${FAKE_AGENT-registered}" \
        XDG_CURRENT_DESKTOP="${DESKTOP-tide:Hyprland}" XDG_CONFIG_HOME="$tmp/config" \
        FAKE_UNITS="$1" FAKE_STARTED="$2" FAKE_TIME_FIRST="${FAKE_TIME_FIRST:-}" sh "$qs" autostart-sweep 2>"$tmp/err"
    echo $?
}
old='app-nm\x2dapplet@autostart.service app-blueman@autostart.service'
check "the sweep stops leftovers the allowlist skips" \
    test "$(sweep "$old" 'app-nm\x2dapplet@autostart.service=200 app-blueman@autostart.service=300')" -eq 0
check "it stops nm-applet, left from before, while the shell's agent runs" \
    contains "$(cat "$log")" 'systemctl --user stop -- app-nm\x2dapplet@autostart.service'
check "and blueman's applet" contains "$(cat "$log")" "systemctl --user stop -- app-blueman@autostart.service"
check "and says why" contains "$(cat "$tmp/err")" "left running from an earlier login"
sweep "$old" 'app-nm\x2dapplet@autostart.service=1200 app-blueman@autostart.service=1300' >/dev/null
check "a unit started this session is left to the allowlist that started it" lacks "$(cat "$log")" "--user stop"
# systemctl show keeps the properties in the order the unit gives them,
# not the order asked for, so each record is read whole.
FAKE_TIME_FIRST=1 sweep "$old" 'app-nm\x2dapplet@autostart.service=1200 app-blueman@autostart.service=300' >/dev/null
check "with the start time printed first, the leftover is the one stopped" \
    contains "$(cat "$log")" "systemctl --user stop -- app-blueman@autostart.service"
check "and this session's unit isn't" lacks "$(cat "$log")" 'stop -- app-nm\x2dapplet@autostart.service'
mkdir -p "$tmp/config/tide"
printf 'blueman\n' > "$tmp/config/tide/autostart"
sweep "$old" 'app-nm\x2dapplet@autostart.service=200 app-blueman@autostart.service=300' >/dev/null
check "a leftover on the user's list stays" lacks "$(cat "$log")" "stop -- app-blueman@autostart.service"
rm -rf "$tmp/config"
FAKE_AGENT='' sweep "$old" 'app-nm\x2dapplet@autostart.service=200' >/dev/null
check "nm-applet stays while no shell's agent answers" lacks "$(cat "$log")" "--user stop"
DESKTOP=KDE sweep "$old" 'app-blueman@autostart.service=300' >/dev/null
check "outside tide the sweep does nothing" test ! -s "$log"
check "the sweep takes no arguments" test "$(sh "$qs" autostart-sweep extra 2>/dev/null; echo $?)" -eq 2
check "tide.service sweeps once the shell is up" \
    grep -qx 'ExecStartPost=-tide autostart-sweep' systemd/user/tide.service

# The drop-in on every app-*.service: only autostart units in tide ask
# the allowlist; everything else passes without asking.
dropin=$(sed -n "s/^ExecCondition=\/bin\/sh -c '\(.*\)'\$/\1/p" systemd/user/app-.service.d/tide-autostart.conf)
check "the drop-in has one ExecCondition" test -n "$dropin"
cat > "$fake/tide" <<'FAKE'
#!/bin/sh
printf "tide %s\n" "$*" >> "$FAKE_LOG"
exit "${FAKE_ALLOWED_STATUS:-0}"
FAKE
chmod +x "$fake/tide"
condition() {
    unit=$1
    shift
    : > "$log"
    # As systemd does: $$ becomes $, and %n the unit's name.
    cmd=$(printf '%s\n' "$dropin" | sed -e 's/\$\$/$/g' -e "s/%n/$(printf '%s' "$unit" | sed 's/\\/\\\\/g')/g")
    env PATH="$fake:$PATH" FAKE_LOG="$log" "$@" sh -c "$cmd"
}
condition 'app-hplip\x2dsystray@autostart.service' XDG_CURRENT_DESKTOP=tide:Hyprland FAKE_ALLOWED_STATUS=1
check "in tide, an autostart unit gets the allowlist's answer" test $? -eq 1
check "the allowlist is asked about that unit" \
    contains "$(cat "$log")" 'tide autostart-allowed app-hplip\x2dsystray@autostart.service'
condition 'app-hplip\x2dsystray@autostart.service' XDG_CURRENT_DESKTOP=KDE FAKE_ALLOWED_STATUS=1
check "under Plasma, an autostart unit runs" test $? -eq 0
check "under Plasma, the allowlist isn't asked" test ! -s "$log"
condition 'app-nm\x2dapplet@autostart.service' XDG_CURRENT_DESKTOP=tide:Hyprland FAKE_ALLOWED_STATUS=0
check "in tide, an allowed autostart unit runs" test $? -eq 0
condition 'app-nm\x2dapplet@autostart.service' XDG_CURRENT_DESKTOP=tide:Hyprland FAKE_ALLOWED_STATUS=127 2>"$tmp/err"
check "a helper that can't run fails the unit, rather than skipping it" test $? -eq 255
check "a failing helper is named in the unit's log" \
    contains "$(cat "$tmp/err")" 'tide autostart-allowed failed (127) for app-nm\x2dapplet@autostart.service'
condition 'app-nm\x2dapplet@autostart.service' XDG_CURRENT_DESKTOP=tide:Hyprland FAKE_ALLOWED_STATUS=2 2>/dev/null
check "a helper usage error fails the unit too" test $? -eq 255
condition 'app-org.kde.dolphin@1234.service' XDG_CURRENT_DESKTOP=tide:Hyprland FAKE_ALLOWED_STATUS=1
check "in tide, an app that isn't autostarted runs" test $? -eq 0
check "in tide, an app that isn't autostarted isn't asked about" test ! -s "$log"

# brightness: brightnessctl answers in its machine-readable form, and qs
# logs the OSD call.
cat > "$fake/brightnessctl" <<'FAKE'
#!/bin/sh
printf "brightnessctl %s\n" "$*" >> "$FAKE_LOG"
echo "${FAKE_BRIGHTNESS_OUT-intel_backlight,backlight,12000,50%,24000}"
exit "${FAKE_BRIGHTNESS_STATUS:-0}"
FAKE
cat > "$fake/qs" <<'FAKE'
#!/bin/sh
printf "qs %s\n" "$*" >> "$FAKE_LOG"
test -z "${FAKE_QS_SAYS:-}" || echo "$FAKE_QS_SAYS" >&2
exit "${FAKE_QS_STATUS:-0}"
FAKE
chmod +x "$fake/brightnessctl" "$fake/qs"
run "$qs" brightness 5%+
check "brightness exits 0" test $? -eq 0
out=$(cat "$log")
check "brightness sets the backlight" contains "$out" "brightnessctl -m set 5%+"
check "brightness shows the new level on the OSD" contains "$out" "qs -c tide ipc call osd brightness 50"
check "a clean brightness change says nothing" test ! -s "$tmp/err"
run FAKE_QS_STATUS=255 FAKE_QS_SAYS="No running instances for /home/user/.config/quickshell/tide/shell.qml" "$qs" brightness 5%-
check "no shell to show the OSD isn't a failure" test $? -eq 0
check "no shell to show the OSD says nothing" test ! -s "$tmp/err"
run FAKE_QS_STATUS=255 FAKE_QS_SAYS="Target not found" "$qs" brightness 5%-
check "an OSD the shell rejects still exits 0" test $? -eq 0
check "an OSD the shell rejects is reported" contains "$(cat "$tmp/err")" "the shell's OSD didn't take it: Target not found"
run FAKE_BRIGHTNESS_STATUS=1 FAKE_BRIGHTNESS_OUT="no backlight" "$qs" brightness 5%+
check "a failed brightnessctl fails" test $? -eq 1
check "a failed brightnessctl is reported" contains "$(cat "$tmp/err")" "brightnessctl set 5%+ failed: no backlight"
check "a failed brightnessctl shows no OSD" test "$(grep -c '^qs ' "$log")" -eq 0
run FAKE_BRIGHTNESS_OUT="something else" "$qs" brightness 40%
check "an unreadable level still exits 0" test $? -eq 0
check "an unreadable level is reported" contains "$(cat "$tmp/err")" "couldn't read the new level"
check "an unreadable level shows no OSD" test "$(grep -c '^qs ' "$log")" -eq 0
run XDG_CURRENT_DESKTOP=KDE "$qs" brightness 5%+
check "outside tide, brightness still changes" contains "$(cat "$log")" "brightnessctl -m set 5%+"
check "outside tide, there's no OSD to tell" test "$(grep -c '^qs ' "$log")" -eq 0
run "$qs" brightness
check "brightness needs a step" test $? -eq 2

# idle-lock: loginctl logs the lock; the flag carries the time it locked.
cat > "$fake/loginctl" <<'FAKE'
#!/bin/sh
printf "loginctl %s\n" "$*" >> "$FAKE_LOG"
exit "${FAKE_LOGINCTL_STATUS:-0}"
FAKE
chmod +x "$fake/loginctl"
runtime=$tmp/runtime
mkdir "$runtime"
before=$(date +%s)
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-lock
check "idle-lock exits 0" test $? -eq 0
check "idle-lock locks through logind" test "$(cat "$log")" = "loginctl lock-session"
flag=$(cat "$runtime/tide-lock-idle" 2>/dev/null)
check "idle-lock leaves the flag with the time it locked" \
    test -n "$flag" -a "$flag" -ge "$before" -a "$flag" -le "$(date +%s)"
check "idle-lock leaves no temporary file" test ! -e "$runtime/tide-lock-idle.tmp"
check "a clean idle-lock says nothing" test ! -s "$tmp/err"
run XDG_RUNTIME_DIR= "$qs" idle-lock
check "without XDG_RUNTIME_DIR, idle-lock still locks" test "$(cat "$log")" = "loginctl lock-session"
check "without XDG_RUNTIME_DIR, idle-lock says which face" contains "$(cat "$tmp/err")" "opens on its password face"
# A directory where the temporary file goes makes the write fail, even for
# root, who could write through a read-only directory.
rm -f "$runtime/tide-lock-idle"
mkdir "$runtime/tide-lock-idle.tmp"
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-lock
check "an unwritable flag still locks" test "$(cat "$log")" = "loginctl lock-session"
check "an unwritable flag is reported" contains "$(cat "$tmp/err")" "couldn't write $runtime/tide-lock-idle"
check "an unwritable flag leaves no flag" test ! -e "$runtime/tide-lock-idle"
check "what blocks the flag is named" contains "$(cat "$tmp/err")" "couldn't remove $runtime/tide-lock-idle.tmp"
rmdir "$runtime/tide-lock-idle.tmp"
run FAKE_LOGINCTL_STATUS=1 XDG_RUNTIME_DIR="$runtime" "$qs" idle-lock
check "a failed lock fails idle-lock" test $? -eq 1
check "a failed lock leaves no flag for the next lock" test ! -e "$runtime/tide-lock-idle"
check "a failed lock is reported" contains "$(cat "$tmp/err")" "lock-session failed (exit 1)"
run "$qs" idle-lock now
check "idle-lock takes no arguments" test $? -eq 2

# lock: with hypridle running, through logind; without it, the lock starts
# without logind: tide-lock.service, or hyprlock where that isn't loaded or
# won't start. pgrep finds a running hyprlock with $FAKE_HYPRLOCK_RUNNING,
# but only when it's asked for this user's.
cat > "$fake/pgrep" <<'FAKE'
#!/bin/sh
printf "pgrep %s\n" "$*" >> "$FAKE_LOG"
test -n "${FAKE_HYPRLOCK_RUNNING:-}" && test "$1" = -u && test "$2" = "$(id -u)"
FAKE
cat > "$fake/fake-hyprlock" <<'FAKE'
#!/bin/sh
printf "hyprlock %s\n" "$*" >> "$FAKE_LOG"
FAKE
cat > "$fake/fake-swaylock" <<'FAKE'
#!/bin/sh
printf "swaylock %s\n" "$*" >> "$FAKE_LOG"
FAKE
chmod +x "$fake/pgrep" "$fake/fake-hyprlock" "$fake/fake-swaylock"
run FAKE_IS_ACTIVE=active TIDE_HYPRLOCK=fake-hyprlock "$qs" lock
check "lock exits 0" test $? -eq 0
check "with hypridle, lock goes through logind" contains "$(cat "$log")" "loginctl lock-session"
check "with hypridle, lock starts nothing itself" lacks "$(cat "$log")" "systemctl --user start"
check "with hypridle, lock sends no notification" lacks "$(cat "$log")" "notify-send"
check "a clean lock says nothing" test ! -s "$tmp/err"
run FAKE_IS_ACTIVE=inactive FAKE_LOADSTATE=loaded TIDE_HYPRLOCK=fake-hyprlock "$qs" lock
check "without hypridle, lock exits 0" test $? -eq 0
check "without hypridle, lock doesn't count on logind" lacks "$(cat "$log")" "loginctl"
check "without hypridle, lock starts tide-lock.service itself" contains "$(cat "$log")" "systemctl --user start tide-lock.service"
check "without hypridle, a notification says idle and suspend won't lock" \
    contains "$(cat "$log")" "notify-send --urgency=critical -a tide Idle and suspend won't lock hypridle isn't running. Run tide doctor to see why."
check "without hypridle, it says why in the journal" contains "$(cat "$tmp/err")" "hypridle.service is inactive, so nothing answers logind's Lock"
check "without hypridle, hyprlock doesn't run too" lacks "$(cat "$log")" "hyprlock "
run FAKE_IS_ACTIVE=active FAKE_LOADSTATE=loaded FAKE_LOGINCTL_STATUS=1 TIDE_HYPRLOCK=fake-hyprlock "$qs" lock
check "a failed lock-session still locks" contains "$(cat "$log")" "systemctl --user start tide-lock.service"
check "a failed lock-session is reported" contains "$(cat "$tmp/err")" "loginctl lock-session failed (exit 1)"
run FAKE_IS_ACTIVE=inactive FAKE_LOADSTATE=not-found TIDE_HYPRLOCK=fake-hyprlock "$qs" lock
check "without tide-lock.service, lock exits 0" test $? -eq 0
check "without tide-lock.service, hyprlock locks" contains "$(cat "$log")" "hyprlock "
check "without tide-lock.service, it isn't started" lacks "$(cat "$log")" "systemctl --user start"
check "without tide-lock.service, a notification says so" \
    contains "$(cat "$log")" "notify-send --urgency=critical -a tide The tide lock failed hyprlock locked the session instead."
check "without tide-lock.service, the journal says why" contains "$(cat "$tmp/err")" "tide-lock.service is not-found, so hyprlock locks instead"
run FAKE_IS_ACTIVE=inactive FAKE_LOADSTATE=loaded FAKE_SYSTEMCTL_STATUS=1 TIDE_HYPRLOCK=fake-hyprlock "$qs" lock
check "a tide-lock.service that won't start leaves it to hyprlock" contains "$(cat "$log")" "hyprlock "
check "and that's reported" contains "$(cat "$tmp/err")" "couldn't start tide-lock.service, so hyprlock locks instead"
run FAKE_IS_ACTIVE=inactive FAKE_LOADSTATE=masked FAKE_HYPRLOCK_RUNNING=1 TIDE_HYPRLOCK=fake-hyprlock "$qs" lock
check "a hyprlock already running counts as the lock" test $? -eq 0
check "and isn't started twice" lacks "$(cat "$log")" "hyprlock "
check "only this user's hyprlock is looked for" contains "$(cat "$log")" "pgrep -u $(id -u) -x fake-hyprlock"
run FAKE_IS_ACTIVE=inactive FAKE_LOADSTATE=not-found TIDE_HYPRLOCK=no-such-hyprlock TIDE_SWAYLOCK=fake-swaylock "$qs" lock
check "without hyprlock, swaylock locks" contains "$(cat "$log")" "swaylock "
check "and a notification says swaylock did" \
    contains "$(cat "$log")" "notify-send --urgency=critical -a tide The tide lock failed swaylock locked the session instead."
check "and the journal says why" contains "$(cat "$tmp/err")" "there's no hyprlock, so swaylock locks instead"
run FAKE_IS_ACTIVE=inactive FAKE_LOADSTATE=not-found FAKE_HYPRLOCK_RUNNING=1 TIDE_HYPRLOCK=no-such-hyprlock TIDE_SWAYLOCK=fake-swaylock "$qs" lock
check "a swaylock already running isn't started twice" lacks "$(cat "$log")" "swaylock "
run FAKE_IS_ACTIVE=inactive FAKE_LOADSTATE=not-found TIDE_HYPRLOCK=no-such-hyprlock TIDE_SWAYLOCK=no-such-swaylock "$qs" lock
check "with nothing to lock, lock fails" test $? -eq 1
check "with nothing to lock, a notification says the session didn't lock" \
    contains "$(cat "$log")" "notify-send --urgency=critical -a tide The session didn't lock"
run "$qs" lock now
check "lock takes no arguments" test $? -eq 2
rm "$fake/pgrep"

# lid-closed, as tidewm/tide.conf runs it as the lid closes: with another
# monitor on, it turns the laptop's panel off; with none, it locks for the
# Power page's Lock.
power=$tmp/run-config/hypr/tide-power.lua
mkdir -p "${power%/*}"
undocked='[{"name": "eDP-1", "active": true}]'
docked='[{"name": "eDP-1", "active": true}, {"name": "DP-1", "active": true}]'
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="$undocked" "$qs" lid-closed
check "lid-closed with no Power setting and no other monitor exits 0" test $? -eq 0
check "and leaves the lid to logind" lacks "$(cat "$log")" "loginctl"
check "and the panel on" lacks "$(cat "$log")" "tide-msg output"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="$docked" "$qs" lid-closed
check "lid-closed with another monitor on turns the panel off, whatever the Power page says" \
    contains "$(cat "$log")" "tide-msg output eDP-1 disable"
printf '%s\n' "-- Written by tide's settings panel (SPEC.md §16); edit power.local.json instead." 'return {' '    lid_close = "lock",' '}' > "$power"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="$undocked" "$qs" lid-closed
check "lid-closed with Lock and no other monitor on exits 0" test $? -eq 0
check "and locks, as tide lock does" contains "$(cat "$log")" "loginctl lock-session"
check "having asked tidewm which monitors are on" contains "$(cat "$log")" "tide-msg --type get_outputs"
check "and leaves the panel to the lock" lacks "$(cat "$log")" "tide-msg output"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="$docked" "$qs" lid-closed
check "lid-closed with Lock and another monitor on exits 0" test $? -eq 0
check "and turns the panel off" contains "$(cat "$log")" "tide-msg output eDP-1 disable"
check "and doesn't lock" lacks "$(cat "$log")" "loginctl"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS='[{"name": "eDP-1", "active": false}, {"name": "DP-1", "active": true}]' "$qs" lid-closed
check "a panel already off isn't turned off again" lacks "$(cat "$log")" "tide-msg output"
# Whatever the laptop's panel is named, eDP, LVDS or DSI: it isn't another
# monitor, and it's the one that goes off.
for panel in LVDS-1 DSI-1 eDP-2; do
    run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="[{\"name\": \"$panel\", \"active\": true}]" "$qs" lid-closed
    check "lid-closed with Lock and only the laptop's $panel on locks" contains "$(cat "$log")" "loginctl lock-session"
    run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="[{\"name\": \"DP-1\", \"active\": true}, {\"name\": \"$panel\", \"active\": true}]" "$qs" lid-closed
    check "but with another monitor on, $panel goes off" contains "$(cat "$log")" "tide-msg output $panel disable"
    check "and it doesn't lock" lacks "$(cat "$log")" "loginctl"
done
run FAKE_IS_ACTIVE=active HYPR_INTERNAL_OUTPUT=HDMI-A-1 \
    FAKE_TIDEWM_OUTPUTS='[{"name": "HDMI-A-1", "active": true}, {"name": "DP-1", "active": true}]' "$qs" lid-closed
check "HYPR_INTERNAL_OUTPUT names the panel, as on Hyprland" contains "$(cat "$log")" "tide-msg output HDMI-A-1 disable"
run FAKE_IS_ACTIVE=active FAKE_TIDEMSG_STATUS=2 FAKE_TIDEMSG_ERROR="SWAYSOCK isn't set" "$qs" lid-closed
check "lid-closed that can't ask tidewm locks" contains "$(cat "$log")" "loginctl lock-session"
check "and says why" contains "$(cat "$tmp/err")" "tide lid-closed: couldn't tell whether another monitor is on (tide-msg: SWAYSOCK isn't set), so it locks"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="not json" "$qs" lid-closed
check "lid-closed that can't read tidewm's answer locks too" contains "$(cat "$log")" "loginctl lock-session"
printf '%s\n' 'return {' '    lid_close = "nothing",' '}' > "$power"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="$undocked" "$qs" lid-closed
check "lid-closed with Do nothing and no other monitor does nothing" lacks "$(cat "$log")" "loginctl"
run FAKE_IS_ACTIVE=active FAKE_TIDEMSG_STATUS=2 FAKE_TIDEMSG_ERROR="SWAYSOCK isn't set" "$qs" lid-closed
check "lid-closed with Do nothing that can't ask tidewm doesn't lock" lacks "$(cat "$log")" "loginctl"
check "and says why" contains "$(cat "$tmp/err")" "tide lid-closed: couldn't tell whether another monitor is on (tide-msg: SWAYSOCK isn't set), so the panel stays on"
rm "$power"
run "$qs" lid-closed now
check "lid-closed takes no arguments" test $? -eq 2

# lid-opened turns the laptop's panel back on if it's off.
run FAKE_TIDEWM_OUTPUTS='[{"name": "eDP-1", "active": false}, {"name": "DP-1", "active": true}]' "$qs" lid-opened
check "lid-opened turns a panel that's off on" test "$?:$(grep 'tide-msg output' "$log")" = "0:tide-msg output eDP-1 enable"
run FAKE_TIDEWM_OUTPUTS='[{"name": "DP-1", "active": true}, {"name": "LVDS-1", "active": false}]' "$qs" lid-opened
check "whatever it's named" contains "$(cat "$log")" "tide-msg output LVDS-1 enable"
run FAKE_TIDEWM_OUTPUTS="$docked" "$qs" lid-opened
check "lid-opened leaves a panel that's on alone" lacks "$(cat "$log")" "tide-msg output"
run FAKE_TIDEWM_OUTPUTS='[{"name": "DP-1", "active": true}]' "$qs" lid-opened
check "and does nothing with no panel" test "$?:$(grep -c 'tide-msg output' "$log")" = "0:0"
run HYPR_INTERNAL_OUTPUT=HDMI-A-1 FAKE_TIDEWM_OUTPUTS='[{"name": "DP-1", "active": true}]' "$qs" lid-opened
check "a panel HYPR_INTERNAL_OUTPUT names is turned on even unlisted" contains "$(cat "$log")" "tide-msg output HDMI-A-1 enable"
run FAKE_TIDEMSG_STATUS=2 FAKE_TIDEMSG_ERROR="SWAYSOCK isn't set" "$qs" lid-opened
check "lid-opened that can't ask tidewm fails" test $? -eq 1
check "and says why" contains "$(cat "$tmp/err")" "tide lid-opened: couldn't ask tidewm for its outputs, so the laptop's panel may stay off: tide-msg: SWAYSOCK isn't set"
run "$qs" lid-opened now
check "lid-opened takes no arguments" test $? -eq 2

# lid-docked, as the shell runs it as tidewm's monitors change: with the lid
# shut, as logind's LidClosed says, and another monitor on, the panel goes
# off; it never locks. busctl answers $FAKE_LID (shut by default).
cat > "$fake/busctl" <<'FAKE'
#!/bin/sh
printf "busctl %s\n" "$*" >> "$FAKE_LOG"
echo "${FAKE_LID-b true}"
exit "${FAKE_BUSCTL_STATUS:-0}"
FAKE
chmod +x "$fake/busctl"
printf '%s\n' 'return {' '    lid_close = "lock",' '}' > "$power"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="$docked" "$qs" lid-docked
check "lid-docked with the lid shut and another monitor on turns the panel off" \
    test "$?:$(grep 'tide-msg output' "$log")" = "0:tide-msg output eDP-1 disable"
check "having asked logind whether the lid is shut" \
    contains "$(cat "$log")" "busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager LidClosed"
run FAKE_IS_ACTIVE=active FAKE_TIDEWM_OUTPUTS="$undocked" "$qs" lid-docked
check "with the lid shut and no other monitor, it neither locks" lacks "$(cat "$log")" "loginctl"
check "nor turns the panel off" lacks "$(cat "$log")" "tide-msg output"
run FAKE_LID="b false" FAKE_TIDEWM_OUTPUTS="$docked" "$qs" lid-docked
check "with the lid open, it leaves the panel on" test "$?:$(grep -c 'tide-msg' "$log")" = "0:0"
run FAKE_BUSCTL_STATUS=1 FAKE_LID="Failed to connect to bus" FAKE_TIDEWM_OUTPUTS="$docked" "$qs" lid-docked
check "without logind's answer, it leaves the panel as it is" lacks "$(cat "$log")" "tide-msg output"
check "and says why" contains "$(cat "$tmp/err")" "tide lid-docked: couldn't ask logind whether the lid is shut"
run FAKE_TIDEMSG_STATUS=2 FAKE_TIDEMSG_ERROR="SWAYSOCK isn't set" "$qs" lid-docked
check "unsure of the monitors, it doesn't lock" lacks "$(cat "$log")" "loginctl"
check "and says why" contains "$(cat "$tmp/err")" "tide lid-docked: couldn't tell whether another monitor is on (tide-msg: SWAYSOCK isn't set), so the panel stays on"
rm "$power"
run "$qs" lid-docked now
check "lid-docked takes no arguments" test $? -eq 2

# lock-check: quiet with hypridle running; without it, a notification says
# idle and suspend won't lock.
run FAKE_IS_ACTIVE=active "$qs" lock-check
check "with hypridle, lock-check exits 0" test $? -eq 0
check "with hypridle, lock-check sends nothing" lacks "$(cat "$log")" "notify-send"
check "with hypridle, lock-check says nothing" test ! -s "$tmp/err"
run FAKE_IS_ACTIVE=inactive "$qs" lock-check
check "without hypridle, lock-check still exits 0" test $? -eq 0
check "without hypridle, a notification says idle and suspend won't lock" \
    contains "$(cat "$log")" "notify-send --urgency=critical -a tide Idle and suspend won't lock hypridle isn't running. Run tide doctor to see why."
check "without hypridle, lock-check says why in the journal" \
    contains "$(cat "$tmp/err")" "hypridle.service is inactive, so idle and suspend won't lock"
run FAKE_IS_ACTIVE=failed FAKE_IDLE_FALLBACK=active "$qs" lock-check
check "with swayidle standing in for hypridle, lock-check sends nothing" lacks "$(cat "$log")" "notify-send"
check "and the journal says swayidle locks" \
    contains "$(cat "$tmp/err")" "hypridle.service is failed, and tide-idle-fallback.service (swayidle) locks instead"
run FAKE_IS_ACTIVE=failed FAKE_IDLE_FALLBACK=active "$qs" lock
check "with swayidle standing in for hypridle, lock goes through logind" \
    contains "$(cat "$log")" "loginctl lock-session"
check "and starts no lock of its own" lacks "$(cat "$log")" "systemctl --user start"
run FAKE_IS_ACTIVE=failed FAKE_IDLE_FALLBACK=active FAKE_LOADSTATE=loaded "$qs" lock --now
check "lock --now, as swayidle runs it, starts the lock without asking logind again" \
    test "$(grep -c 'loginctl' "$log")" -eq 0
check "it starts tide-lock.service" contains "$(cat "$log")" "systemctl --user start tide-lock.service"
check "and sends no notification" lacks "$(cat "$log")" "notify-send"
run FAKE_IS_ACTIVE=failed FAKE_IDLE_FALLBACK=active FAKE_LOADSTATE=masked TIDE_HYPRLOCK=fake-hyprlock "$qs" lock --now
check "lock --now with a masked tide-lock.service locks with hyprlock" contains "$(cat "$log")" "hyprlock "
run FAKE_IS_ACTIVE=inactive "$qs" lock-check
check "lock-check starts nothing" lacks "$(cat "$log")" "systemctl --user start"
run "$qs" lock-check now
check "lock-check takes no arguments" test $? -eq 2

# idle-suspend: busctl answers UPower's OnBattery with $FAKE_ON_BATTERY
# (on battery by default) and exits $FAKE_BUSCTL_STATUS.
cat > "$fake/busctl" <<'FAKE'
#!/bin/sh
printf "busctl %s\n" "$*" >> "$FAKE_LOG"
echo "${FAKE_ON_BATTERY-b true}"
exit "${FAKE_BUSCTL_STATUS:-0}"
FAKE
chmod +x "$fake/busctl"
run "$qs" idle-suspend
check "idle-suspend exits 0" test $? -eq 0
out=$(cat "$log")
check "idle-suspend asks UPower whether it's on battery" \
    contains "$out" "busctl get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower OnBattery"
check "on battery, idle-suspend suspends" contains "$out" "systemctl suspend"
check "a clean idle-suspend says nothing" test ! -s "$tmp/err"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "on AC, idle-suspend exits 0" test $? -eq 0
check "on AC, idle-suspend doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
check "on AC, idle-suspend says nothing" test ! -s "$tmp/err"
left=$(cat "$runtime/tide-idle-suspend")
check "on AC, idle-suspend leaves the time for an unplug" test "$left" -ge "$before"
check "and nothing half written" test ! -e "$runtime/tide-idle-suspend.tmp"
# Unplugged with no one back since, it suspends, and the flag goes.
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend --unplugged
check "unplugged while idle, idle-suspend exits 0" test $? -eq 0
check "unplugged while idle, idle-suspend suspends" contains "$(cat "$log")" "systemctl suspend"
check "unplugged while idle, idle-suspend says nothing" test ! -s "$tmp/err"
check "the flag counts once" test ! -e "$runtime/tide-idle-suspend"
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend --unplugged
check "with no flag, an unplug exits 0" test $? -eq 0
check "with no flag, an unplug doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
check "or ask UPower" test "$(grep -c '^busctl ' "$log")" -eq 0
check "or say anything" test ! -s "$tmp/err"
# Someone back: hypridle's step runs --cancel on the first input after it.
printf '%s\n' "$left" >"$runtime/tide-idle-suspend"
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend --cancel
check "cancel exits 0" test $? -eq 0
check "cancel removes the flag" test ! -e "$runtime/tide-idle-suspend"
check "cancel doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
check "cancel says nothing" test ! -s "$tmp/err"
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend --unplugged
check "after a cancel, an unplug doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend --cancel
check "cancel with no flag exits 0" test $? -eq 0
check "and says nothing" test ! -s "$tmp/err"
run XDG_RUNTIME_DIR= "$qs" idle-suspend --cancel
check "cancel without XDG_RUNTIME_DIR exits 0" test $? -eq 0
# Plugged back in by the time it asks: still idle, so the flag is left again.
printf '%s\n' "$left" >"$runtime/tide-idle-suspend"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend --unplugged
check "back on AC, an unplug doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
check "back on AC, the flag is left again" test -e "$runtime/tide-idle-suspend"
# A flag that can't be removed would count again, so it doesn't count.
rm "$runtime/tide-idle-suspend"
mkdir -p "$runtime/tide-idle-suspend/x"
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend --unplugged
check "a flag that can't be removed fails an unplug" test $? -eq 1
check "and doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
check "and says so" contains "$(cat "$tmp/err")" "couldn't remove $runtime/tide-idle-suspend, so not suspending"
run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend --cancel
check "one that can't be canceled fails" test $? -eq 1
check "and says unplugging may still suspend" contains "$(cat "$tmp/err")" "so unplugging may still suspend"
rm -r "$runtime/tide-idle-suspend"
for bad in "--unplugged now" "--cancel now" "--unplugged --cancel" "--soon"; do
    # shellcheck disable=SC2086  # each is the arguments
    run XDG_RUNTIME_DIR="$runtime" "$qs" idle-suspend $bad
    check "idle-suspend $bad is a usage error" test $? -eq 2
done
run XDG_RUNTIME_DIR= FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "on AC without XDG_RUNTIME_DIR, idle-suspend fails" test $? -eq 1
check "and says unplugging won't suspend" contains "$(cat "$tmp/err")" "no XDG_RUNTIME_DIR to note it in, so unplugging won't suspend"
check "and doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
mkdir "$runtime/tide-idle-suspend.tmp"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "on AC with a flag that can't be written, idle-suspend fails" test $? -eq 1
check "and says so" contains "$(cat "$tmp/err")" "couldn't write $runtime/tide-idle-suspend, so unplugging won't suspend"
check "and names what blocks it" contains "$(cat "$tmp/err")" "couldn't remove $runtime/tide-idle-suspend.tmp"
rmdir "$runtime/tide-idle-suspend.tmp"
run FAKE_BUSCTL_STATUS=1 FAKE_ON_BATTERY="Failed to get property" "$qs" idle-suspend
check "without UPower, idle-suspend fails" test $? -eq 1
check "without UPower, idle-suspend doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
check "without UPower, idle-suspend says why" contains "$(cat "$tmp/err")" "couldn't ask UPower"
run FAKE_ON_BATTERY="s maybe" "$qs" idle-suspend
check "an odd answer from UPower fails idle-suspend" test $? -eq 1
check "an odd answer from UPower doesn't suspend" test "$(grep -c '^systemctl ' "$log")" -eq 0
run FAKE_SYSTEMCTL_STATUS=1 "$qs" idle-suspend
check "a refused suspend fails idle-suspend" test $? -eq 1
check "a refused suspend is reported" contains "$(cat "$tmp/err")" "systemctl suspend failed (exit 1)"
run "$qs" idle-suspend now
check "idle-suspend takes no arguments" test $? -eq 2
# Suspend on AC, as the shell writes it for idle-suspend.
mkdir -p "$tmp/run-config/hypr"
printf '%s\n' '# Written by tide' "\$tide_idle_suspend_on_ac = 1" >"$tmp/run-config/hypr/tide-idle-suspend.conf"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "with suspend on AC, idle-suspend exits 0 on AC" test $? -eq 0
check "with suspend on AC, idle-suspend suspends on AC" contains "$(cat "$log")" "systemctl suspend"
check "with suspend on AC, idle-suspend needn't ask UPower" test "$(grep -c '^busctl ' "$log")" -eq 0
check "with suspend on AC, idle-suspend says nothing" test ! -s "$tmp/err"
printf '%s\n' "\$tide_idle_suspend_on_ac = 0" >"$tmp/run-config/hypr/tide-idle-suspend.conf"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "with suspend on AC off, idle-suspend doesn't suspend on AC" test "$(grep -c '^systemctl ' "$log")" -eq 0
rm "$tmp/run-config/hypr/tide-idle-suspend.conf"
mkdir "$tmp/run-config/hypr/tide-idle-suspend.conf"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "an unreadable Suspend on AC file is reported" contains "$(cat "$tmp/err")" "couldn't read $tmp/run-config/hypr/tide-idle-suspend.conf, so suspending on battery only"
check "and suspends on battery only" test "$(grep -c '^systemctl ' "$log")" -eq 0
run "$qs" idle-suspend
check "on battery, it still suspends" contains "$(cat "$log")" "systemctl suspend"
rmdir "$tmp/run-config/hypr/tide-idle-suspend.conf"
# A directory that isn't one can't be searched for the file: that's
# reported too, not taken for no file yet.
rmdir "$tmp/run-config/hypr"
: >"$tmp/run-config/hypr"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "a directory that can't be searched for it is reported" contains "$(cat "$tmp/err")" "couldn't read $tmp/run-config/hypr/tide-idle-suspend.conf, so suspending on battery only"
check "and doesn't suspend on AC" test "$(grep -c '^systemctl ' "$log")" -eq 0
rm "$tmp/run-config/hypr"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" "$qs" idle-suspend
check "no timings directory yet says nothing" test ! -s "$tmp/err"
check "and doesn't suspend on AC" test "$(grep -c '^systemctl ' "$log")" -eq 0
# So is one higher up the path: the config directory itself, say.
: >"$tmp/run-config-file"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" XDG_CONFIG_HOME="$tmp/run-config-file" "$qs" idle-suspend
check "a config directory that can't be searched is reported" contains "$(cat "$tmp/err")" "couldn't read $tmp/run-config-file/hypr/tide-idle-suspend.conf, so suspending on battery only"
rm "$tmp/run-config-file"
run XDG_RUNTIME_DIR="$runtime" FAKE_ON_BATTERY="b false" XDG_CONFIG_HOME="$tmp/no-such-config" "$qs" idle-suspend
check "no config directory at all says nothing" test ! -s "$tmp/err"

# tide clipboard is tide-clipboard, beside it (tide-clipboard_test.sh).
out=$("$qs" clipboard frob 2>&1)
check "tide clipboard reaches tide-clipboard's usage" test $? -eq 2
check "and says so: $out" contains "$out" "tide clipboard store"

# --unless-running starts nothing when a process of yours runs the
# program, past wrappers, matching pgrep -x on its first 15 characters
# with its punctuation escaped. The fake pgrep logs its arguments and
# exits $FAKE_PGREP_STATUS (1, none running, by default).
cat > "$fake/pgrep" <<'FAKE'
#!/bin/sh
printf 'pgrep %s\n' "$*" >> "$FAKE_LOG"
test -z "${FAKE_PGREP_SAYS:-}" || echo "$FAKE_PGREP_SAYS" >&2
exit "${FAKE_PGREP_STATUS:-1}"
FAKE
chmod +x "$fake/pgrep"
run "$qs" launch --background --unless-running -- app one
check "a command that isn't running starts" contains "$(cat "$log")" "uwsm app -- app one"
check "after asking pgrep for this user's processes of that name" contains "$(cat "$log")" "pgrep -u $(id -u) -x -- app"
run FAKE_PGREP_STATUS=0 "$qs" launch --background --unless-running -- app one
check "one that's running exits 0" test $? -eq 0
check "and starts nothing" not_contains "$(cat "$log")" "uwsm"
check "and says so" contains "$(cat "$tmp/err")" "app is running already, so not starting it again"
run "$qs" launch --unless-running -- /opt/google-calendar.sh+x
check "the program is matched by its basename's first 15 characters" \
    test "$(grep '^pgrep' "$log")" = "pgrep -u $(id -u) -x -- google-calendar"
run "$qs" launch --unless-running -- /opt/helpers/
check "a path ending in / asks pgrep nothing" not_contains "$(cat "$log")" "pgrep"
check "and starts it, saying why" contains "$(cat "$tmp/err")" "/opt/helpers/ names no program to look for"
run "$qs" launch --unless-running -- a.b+c
check "regular expressions' punctuation is escaped" contains "$(cat "$log")" 'pgrep -u '"$(id -u)"' -x -- a\.b\+c'
run FAKE_PGREP_STATUS=3 FAKE_PGREP_SAYS="pgrep: no /proc" "$qs" launch --background --unless-running -- app
check "a pgrep that fails still starts the command" contains "$(cat "$log")" "uwsm app -- app"
check "and says why" contains "$(cat "$tmp/err")" "pgrep couldn't say whether app is running (pgrep: no /proc), so starting it"
rm "$fake/pgrep"
# A PATH with everything but pgrep.
nopgrep=$tmp/nopgrep
mkdir "$nopgrep"
for f in /usr/bin/* /bin/*; do
    test "${f##*/}" = pgrep || test -e "$nopgrep/${f##*/}" || ln -s "$f" "$nopgrep/${f##*/}"
done
: > "$log"
env PATH="$fake:$nopgrep" FAKE_LOG="$log" XDG_CURRENT_DESKTOP=tide:Hyprland XDG_CONFIG_HOME="$tmp/run-config" \
    "$qs" launch --background --unless-running -- app > "$tmp/out" 2> "$tmp/err"
check "without pgrep, the command starts" contains "$(cat "$log")" "uwsm app -- app"
check "and says why" contains "$(cat "$tmp/err")" "no pgrep, so starting app without checking whether it's running"

# tide keyboards: udev's keyboards among the input devices, as sysfs and
# /run/udev/data lay them out: a keyboard, a power button (keys, but not a
# keyboard's), a mouse, and a keyboard with no name to read.
input=$tmp/input
udev=$tmp/udev
mkdir -p "$udev"
# input_device NAME NUMBERS EVENT [PROPERTY...]: eventN with its dev
# numbers, its device's name ("" for none), and udev's properties for it.
input_device() {
    # Its parent: hardware, as a device a program makes has none.
    mkdir -p "$input/$3/device/device"
    printf '%s\n' "$2" > "$input/$3/dev"
    test -z "$1" || printf '%s\n' "$1" > "$input/$3/device/name"
    _numbers=$2
    shift 3
    : > "$udev/c$_numbers"
    for _property; do
        printf 'E:%s\n' "$_property" >> "$udev/c$_numbers"
    done
}
input_device "Keychron K2" 13:64 event0 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1
input_device "Power Button" 13:65 event1 ID_INPUT=1 ID_INPUT_KEY=1
input_device "Logitech MX Master" 13:66 event2 ID_INPUT=1 ID_INPUT_MOUSE=1
input_device "" 13:67 event3 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1
keyboards() {
    run TIDE_KEYBOARDS_SYS="$input" TIDE_KEYBOARDS_UDEV="$udev" "$qs" keyboards "$@"
}
keyboards
check "keyboards exits 0" test $? -eq 0
check "keyboards names udev's keyboards, and the device of one with no name" \
    test "$(cat "$tmp/out")" = "Keychron K2
event3"
check "and says nothing else" test ! -s "$tmp/err"
# A mouse with a keyboard's keys, as a gaming mouse has, counts: on
# Logitech's receiver a keyboard looks the same.
input_device "Gaming Mouse" 13:69 event5 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1 ID_INPUT_MOUSE=1
keyboards
check "a mouse udev tags a keyboard too counts" test "$(cat "$tmp/out")" = "Keychron K2
event3
Gaming Mouse"
rm -r "$input/event5"
# A KVM switching away takes the keyboard behind it: its device and udev's
# data go.
rm -r "$input/event0" "$input/event3"
keyboards
status=$?
check "with no keyboard, keyboards prints nothing" test ! -s "$tmp/out"
check "and exits 0" test "$status" -eq 0
# A device whose udev data is gone while it's read is skipped.
input_device "Keychron K2" 13:68 event4 ID_INPUT_KEYBOARD=1
rm "$udev/c13:68"
keyboards
check "a keyboard udev hasn't recorded isn't one yet" test ! -s "$tmp/out"
run TIDE_KEYBOARDS_SYS="$tmp/no-input" TIDE_KEYBOARDS_UDEV="$udev" "$qs" keyboards
check "without the input devices, keyboards exits 1" test $? -eq 1
check "and says where it looked" contains "$(cat "$tmp/err")" "can't read the input devices in $tmp/no-input"
run TIDE_KEYBOARDS_SYS="$input" TIDE_KEYBOARDS_UDEV="$tmp/no-udev" "$qs" keyboards
check "without udev's data, keyboards exits 1" test $? -eq 1
check "and says where it looked" contains "$(cat "$tmp/err")" "can't read udev's data in $tmp/no-udev"

# A laptop used with its lid closed: its built-in keyboard, on the i8042
# bus, can't be typed on, so only one plugged in counts.
rm -r "$input" "$udev"
mkdir -p "$input" "$udev"
# bus EVENT BUSTYPE: the device's bus, as /sys/class/input/EVENT/device/id has it.
bus() {
    mkdir -p "$input/$1/device/id"
    printf '%s\n' "$2" > "$input/$1/device/id/bustype"
}
input_device "AT Translated Set 2 keyboard" 13:70 event0 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1
bus event0 0011
input_device "Keychron K2" 13:71 event1 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1
bus event1 0003
lid=$tmp/lid
mkdir -p "$lid/LID0"
lid_keyboards() {
    run TIDE_KEYBOARDS_SYS="$input" TIDE_KEYBOARDS_UDEV="$udev" TIDE_KEYBOARDS_LID="$lid" "$qs" keyboards
}
printf 'state:      open\n' > "$lid/LID0/state"
lid_keyboards
check "with the lid open, the built-in keyboard and the one plugged in both count" \
    test "$(cat "$tmp/out")" = "AT Translated Set 2 keyboard
Keychron K2"
printf 'state:      closed\n' > "$lid/LID0/state"
lid_keyboards
check "with the lid closed, only the one plugged in does" test "$(cat "$tmp/out")" = "Keychron K2"
# The monitor's KVM switches the plugged-in keyboard away.
rm -r "$input/event1"
lid_keyboards
status=$?
check "with the lid closed and none plugged in, there's no keyboard" test ! -s "$tmp/out"
check "and keyboards exits 0" test "$status" -eq 0
check "and says nothing" test ! -s "$tmp/err"
printf 'state:      open\n' > "$lid/LID0/state"
lid_keyboards
check "which the lid opening brings back" test "$(cat "$tmp/out")" = "AT Translated Set 2 keyboard"
# A built-in keyboard on I2C, SPI or the host bus is one too; Bluetooth's isn't.
printf 'state:      closed\n' > "$lid/LID0/state"
for b in 0018 0019 001c; do
    bus event0 "$b"
    lid_keyboards
    check "behind a closed lid, a keyboard on bus $b doesn't count" test ! -s "$tmp/out"
done
bus event0 0005
lid_keyboards
check "and a Bluetooth one does" test "$(cat "$tmp/out")" = "AT Translated Set 2 keyboard"
# A machine with no lid, or a lid that can't be read, has none closed.
bus event0 0011
run TIDE_KEYBOARDS_SYS="$input" TIDE_KEYBOARDS_UDEV="$udev" TIDE_KEYBOARDS_LID="$tmp/no-lid" "$qs" keyboards
check "with no lid, a keyboard on the i8042 bus counts" test "$(cat "$tmp/out")" = "AT Translated Set 2 keyboard"

# Over Bluetooth, BlueZ makes the keyboard through uhid: its HID device sits
# under /sys/devices/virtual/misc/uhid, with hid-generic and no HID++
# battery, but it's the input device's parent, so it isn't keyd's kind.
rm -r "$input" "$udev"
mkdir -p "$input" "$udev" "$tmp/drivers/hid-generic"
input_device "ERGO K860 Keyboard" 13:84 event0 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1 ID_BUS=bluetooth
bus event0 0005
ln -s "$tmp/drivers/hid-generic" "$input/event0/device/device/driver"
input_device "keyd virtual keyboard" 13:85 event1 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1
rm -r "$input/event1/device/device"
keyboards
check "a Bluetooth keyboard counts beside keyd's" test "$(cat "$tmp/out")" = "ERGO K860 Keyboard"

# A desktop with keyd and a KVM. keyd's virtual keyboard, which sits on no
# hardware, only retypes another keyboard's keys. Logitech's receiver gives
# each device behind it a mouse's reports as well as a keyboard's, so udev
# tags the K860 and the PRO 2 MOUSE alike, and both count.
rm -r "$input" "$udev"
mkdir -p "$input" "$udev" "$tmp/drivers/logitech-hidpp-device"
input_device "Logitech ERGO K860" 13:80 event0 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1 ID_INPUT_MOUSE=1
input_device "keyd virtual keyboard" 13:81 event1 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1
rm -r "$input/event1/device/device"
input_device "Keychron K2" 13:83 event3 ID_INPUT=1 ID_INPUT_KEY=1 ID_INPUT_KEYBOARD=1
# The KVM switches the receiver back: the K860 types a moment later, and
# HID++ adds its battery a second or two after that.
ln -s "$tmp/drivers/logitech-hidpp-device" "$input/event0/device/device/driver"
keyboards
check "a wireless keyboard counts before its battery shows, beside one plugged in, not keyd's" \
    test "$(cat "$tmp/out")" = "Logitech ERGO K860
Keychron K2"
# battery EVENT ONLINE STATUS: its HID++ battery.
battery() {
    mkdir -p "$input/$1/device/device/power_supply/hidpp_battery_0"
    printf '%s\n' "$2" > "$input/$1/device/device/power_supply/hidpp_battery_0/online"
    printf '%s\n' "$3" > "$input/$1/device/device/power_supply/hidpp_battery_0/status"
}
# Asleep, or charging, HID++ says it isn't online; a key wakes it.
battery event0 0 Unknown
keyboards
check "and while its battery says it's asleep" test "$(cat "$tmp/out")" = "Logitech ERGO K860
Keychron K2"
# Switching the KVM away takes the receiver and the keyboard behind it.
rm -r "$input/event0" "$input/event3"
keyboards
status=$?
check "with the KVM switched away, there's no keyboard" test ! -s "$tmp/out"
check "and keyboards exits 0" test "$status" -eq 0

# tide caps-lock: the keyboards' Caps Lock lights, as /sys/class/leds lays
# them out, beside another light that isn't one.
leds=$tmp/leds
# led NAME BRIGHTNESS: a light and its brightness.
led() {
    mkdir -p "$leds/$1"
    printf '%s\n' "$2" > "$leds/$1/brightness"
}
caps_lock() {
    run TIDE_LEDS_SYS="$leds" "$qs" caps-lock
}
led input3::numlock 1
led input3::capslock 0
caps_lock
check "caps-lock exits 0" test $? -eq 0
check "with its light off, caps-lock says off" test "$(cat "$tmp/out")" = off
check "and says nothing else" test ! -s "$tmp/err"
led input3::capslock 1
caps_lock
check "with its light on, caps-lock says on" test "$(cat "$tmp/out")" = on
# Two keyboards, one lit: the other's light may lag behind.
led input3::capslock 0
led input9::capslock 1
caps_lock
check "with any light on, caps-lock says on" test "$(cat "$tmp/out")" = on
rm -r "$leds/input3::capslock" "$leds/input9::capslock"
caps_lock
status=$?
check "with no Caps Lock light, caps-lock prints nothing" test ! -s "$tmp/out"
check "and exits 0" test "$status" -eq 0
run TIDE_LEDS_SYS="$tmp/no-leds" "$qs" caps-lock
check "without the lights, caps-lock exits 1" test $? -eq 1
check "and says where it looked" contains "$(cat "$tmp/err")" "can't read the lights in $tmp/no-leds"
keyboards extra
check "keyboards takes no arguments" test $? -eq 2

# tide web-app opens a URL as scripts' launchers do: `chrome --app=URL`,
# preferring scripts' chrome, then google-chrome, then the beta.
webbin=$tmp/webbin
mkdir "$webbin"
for f in /usr/bin/* /bin/*; do
    case "${f##*/}" in
        chrome | google-chrome | google-chrome-beta) ;;
        *) test -e "$webbin/${f##*/}" || ln -s "$f" "$webbin/${f##*/}" ;;
    esac
done
for c in google-chrome-beta google-chrome chrome; do
    # shellcheck disable=SC2016 # the fake expands them, not this
    printf '#!/bin/sh\nprintf "%s %%s\\n" "$*" >> "$FAKE_LOG"\n' "$c" > "$webbin/$c.off"
done
web() {
    : > "$log"
    env PATH="$webbin" FAKE_LOG="$log" "$qs" web-app "$@" > "$tmp/out" 2> "$tmp/err"
}
web https://mail.google.com
check "web-app with no Chrome exits 127" test $? -eq 127
check "and says why" contains "$(cat "$tmp/err")" "no Chrome to open https://mail.google.com"
mv "$webbin/google-chrome-beta.off" "$webbin/google-chrome-beta" && chmod +x "$webbin/google-chrome-beta"
web https://mail.google.com
check "web-app falls back to the beta" test "$(cat "$log")" = "google-chrome-beta --app=https://mail.google.com"
mv "$webbin/google-chrome.off" "$webbin/google-chrome" && chmod +x "$webbin/google-chrome"
web https://mail.google.com
check "web-app prefers stable to the beta" test "$(cat "$log")" = "google-chrome --app=https://mail.google.com"
mv "$webbin/chrome.off" "$webbin/chrome" && chmod +x "$webbin/chrome"
web https://chat.google.com/
check "web-app prefers scripts' chrome" test "$(cat "$log")" = "chrome --app=https://chat.google.com/"
web mail.google.com
check "web-app refuses what isn't a web address" test "$?:$(cat "$log")" = "2:"
check "and says why" contains "$(cat "$tmp/err")" "mail.google.com isn't a web address"

# reload: Super+Shift+R (SPEC.md §6.6). The compositor's config, then the
# shell, started only when it isn't running.
run FAKE_IS_ACTIVE=active "$qs" reload
check "reload exits 0 when Hyprland reloads and the shell runs" test $? -eq 0
check "reload is hyprctl reload, and leaves a running shell alone" \
    test "$(cat "$log")" = "hyprctl reload${nl}systemctl --user is-active tide.service"
check "a clean reload says nothing" test ! -s "$tmp/err"
run FAKE_IS_ACTIVE=inactive "$qs" reload
check "reload starts a shell that isn't running" \
    test "$?:$(grep '^systemctl' "$log" | tail -n 1)" = "0:systemctl --user start tide.service"
check "without resetting one that hasn't failed" lacks "$(cat "$log")" "reset-failed"
run FAKE_IS_ACTIVE=failed "$qs" reload
check "reload resets a shell that failed, then starts it" \
    test "$(grep '^systemctl' "$log" | tail -n 2 | tr '\n' '|')" = "systemctl --user reset-failed tide.service|systemctl --user start tide.service|"
run FAKE_IS_ACTIVE=inactive FAKE_SYSTEMCTL_STATUS=1 "$qs" reload
check "reload exits 1 when the shell couldn't start" test $? -eq 1
check "and says why" contains "$(cat "$tmp/err")" "tide reload: the shell was inactive, and couldn't start: Job failed"
check "in a notification too" contains "$(cat "$log")" "notify-send -a tide The shell didn't start Run tide doctor to see why."
run FAKE_IS_ACTIVE=active FAKE_HYPRCTL_REPLY='error: config file not found' "$qs" reload
check "reload exits 1 when Hyprland doesn't reload" test $? -eq 1
check "and says what Hyprland said" \
    contains "$(cat "$tmp/err")" "tide reload: Hyprland didn't reload its config: error: config file not found"
check "in a notification too" contains "$(cat "$log")" "notify-send -a tide Config not reloaded error: config file not found"
run FAKE_IS_ACTIVE=inactive FAKE_HYPRCTL_REPLY='error' "$qs" reload
check "a failed reload still starts the shell" contains "$(cat "$log")" "systemctl --user start tide.service"
run FAKE_IS_ACTIVE=active "$tw" "$qs" reload
check "on tidewm, reload is tide-msg reload, then tells the running shell, and asks Hyprland nothing" \
    test "$?:$(cat "$log")" = "0:tide-msg --if-current reload${nl}systemctl --user is-active tide.service${nl}qs -c tide ipc call configerrors reloaded"
run FAKE_IS_ACTIVE=inactive "$tw" "$qs" reload
check "on tidewm, a shell that's started isn't told: it reads the errors as it starts" \
    lacks "$(cat "$log")" "qs "
run FAKE_IS_ACTIVE=active FAKE_TIDEMSG_STATUS=1 FAKE_TIDEMSG_ERROR='reload: /c:3: no setting is called bindcode' "$tw" "$qs" reload
check "on tidewm, reload exits 1 when tidewm refuses the file" test $? -eq 1
check "and says tidewm's errors" \
    contains "$(cat "$tmp/err")" "tide reload: tidewm didn't reload its config: tide-msg: reload: /c:3: no setting is called bindcode"
check "in a notification too" \
    contains "$(cat "$log")" "notify-send -a tide Config not reloaded tide-msg: reload: /c:3: no setting is called bindcode"
check "and the shell is told, so the bar shows the errors" contains "$(cat "$log")" "qs -c tide ipc call configerrors reloaded"
run FAKE_IS_ACTIVE=active FAKE_TIDEMSG_STATUS=3 FAKE_TIDEMSG_ERROR="reload wasn't sent: tidewm was updated (v0.3.100 is running, and v0.3.108 is installed)" "$tw" "$qs" reload
check "on tidewm, reload exits 1 when the tidewm running isn't the one installed" test $? -eq 1
check "and says tidewm was updated" \
    contains "$(cat "$tmp/err")" "tide reload: tide-msg: reload wasn't sent: tidewm was updated (v0.3.100 is running, and v0.3.108 is installed)"
check "and to log out and back in, in a notification" \
    contains "$(cat "$log")" "notify-send -a tide tidewm was updated Log out and back in to reload its config."
check "not that tidewm refused its config" lacks "$(cat "$log")" "Config not reloaded"
check "and the shell is told, so the bar says so too" contains "$(cat "$log")" "qs -c tide ipc call configerrors reloaded"
run FAKE_IS_ACTIVE=active FAKE_QS_STATUS=255 FAKE_QS_SAYS="Target not found" "$tw" "$qs" reload
check "a shell that can't be told isn't a failed reload" test $? -eq 0
check "but is reported" \
    contains "$(cat "$tmp/err")" "tide reload: couldn't tell the shell the config was reloaded, so the bar may show old errors: Target not found"
run XDG_CURRENT_DESKTOP=Hyprland "$qs" reload
check "outside tide, reload exits 2, doing nothing" test "$?:$(cat "$log")" = "2:"
check "and says why" contains "$(cat "$tmp/err")" "tide reload: not in a tide session"
run "$qs" reload now
check "reload takes no arguments" test $? -eq 2

# ssh-add: delegates to tide-ssh-askpass beside tide or on PATH (SPEC.md §5.7).
cat > "$fake/tide-ssh-askpass" <<'FAKE'
#!/bin/sh
printf "tide-ssh-askpass %s\n" "$*" >> "$FAKE_LOG"
FAKE
chmod +x "$fake/tide-ssh-askpass"
run "$qs" ssh-add
check "ssh-add defaults to --save" test "$?:$(cat "$log")" = "0:tide-ssh-askpass --save"
run "$qs" ssh-add /home/user/.ssh/id_ed25519
check "ssh-add passes key paths to --save" \
    test "$?:$(cat "$log")" = "0:tide-ssh-askpass --save /home/user/.ssh/id_ed25519"
run "$qs" ssh-add --forget /home/user/.ssh/id_ed25519
check "ssh-add --forget forwards to tide-ssh-askpass" \
    test "$?:$(cat "$log")" = "0:tide-ssh-askpass --forget /home/user/.ssh/id_ed25519"
run "$qs" ssh-add --list
check "ssh-add --list forwards to tide-ssh-askpass" \
    test "$?:$(cat "$log")" = "0:tide-ssh-askpass --list"
cat > "$fake/ssh-add" <<'FAKE'
#!/bin/sh
printf "ssh-add %s\n" "$*" >> "$FAKE_LOG"
echo "256 SHA256:testkey user@host (ED25519)"
exit "${FAKE_SSH_ADD_STATUS:-0}"
FAKE
chmod +x "$fake/ssh-add"
run "$qs" ssh-add -l
check "ssh-add -l forwards to ssh-add" \
    test "$?:$(cat "$log")" = "0:ssh-add -l"
check "ssh-add -l prints ssh-add's output" contains "$(cat "$tmp/out")" "SHA256:testkey"
run "$qs" ssh-add -L
check "ssh-add -L forwards to ssh-add" \
    test "$?:$(cat "$log")" = "0:ssh-add -L"
run "$qs" ssh-add -l -E sha256
check "ssh-add -l forwards extra flags" \
    test "$?:$(cat "$log")" = "0:ssh-add -l -E sha256"
run FAKE_SSH_ADD_STATUS=1 "$qs" ssh-add -l
check "ssh-add -l forwards ssh-add's exit code" test $? -eq 1
run TIDE_SSH_ADD_COMMAND=no-such-ssh-add "$qs" ssh-add -l
check "ssh-add -l exits 1 when ssh-add isn't installed" test $? -eq 1
check "and says which command is missing" contains "$(cat "$tmp/err")" "no-such-ssh-add isn't installed"
run "$qs" ssh-add --help
check "ssh-add --help exits 0" test $? -eq 0
check "ssh-add --help lists -l and -L" contains "$(cat "$tmp/out")" "-l | -L"
rm "$fake/ssh-add"
run "$qs" ssh-add -- -weird
check "ssh-add -- passes a dash-prefixed path to --save" \
    test "$?:$(cat "$log")" = "0:tide-ssh-askpass --save -weird"
run "$qs" ssh-add --bogus
check "ssh-add refuses an unknown option" test "$?:$(cat "$log")" = "2:"
check "and says which option" contains "$(cat "$tmp/err")" "unknown option --bogus"
rm "$fake/tide-ssh-askpass"
run PATH="$fake:/usr/bin:/bin" "$qs" ssh-add --list
check "ssh-add exits 1 when tide-ssh-askpass isn't installed" test $? -eq 1
check "and says how to install it" contains "$(cat "$tmp/err")" "tide-ssh-askpass isn't installed"

if command -v shellcheck >/dev/null 2>&1; then
    check "shellcheck passes" shellcheck -s sh "$qs" bin/tide_test.sh
fi

printf 'tide_test.sh: %d passed, %d failed\n' "$passes" "$failures"
test "$failures" -eq 0
