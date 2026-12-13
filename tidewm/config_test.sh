#!/bin/sh
#
# Tests for tidewm/tide.conf, tide's config for its tidewm session. tidewm
# can't run in CI, so these check the file as tidewm reads it (tidewm's
# docs/config.md): every line is a directive it takes, every binding runs
# commands it knows, no key is bound twice, and its named bindings are
# hypr/hyprland.lua's. From the repo root: `sh tidewm/config_test.sh`.

cd "$(dirname "$0")/.." || exit 1
cfg=tidewm/tide.conf
hypr=hypr/hyprland.lua

passes=0
failures=0
check() {
    _name=$1
    shift
    if "$@"; then passes=$((passes + 1)); else failures=$((failures + 1)); printf 'FAIL: %s\n' "$_name" >&2; fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
empty() { test -z "$1"; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# The file with each binding's --name=NAME and --desc "TEXT" left out,
# for the checks of what a key runs, which don't care what it's called or
# how the Shortcuts page describes it.
sed -e 's/^\([[:space:]]*bind[a-z]* .*\)--name=[a-z0-9_]* /\1/' -e 's/--desc "[^"]*" //' "$cfg" >"$tmp/plain"
# And with only --desc left out, for the checks of a named binding.
sed 's/--desc "[^"]*" //' "$cfg" >"$tmp/named"

# The file's lines, comments and blank lines left out, an input block's
# lines prefixed "  ", a mode's read as the top level's.
lines=$(awk '
    /^[[:space:]]*(#|$)/ { next }
    /^[[:space:]]*}[[:space:]]*$/ { inblock = 0; next }
    inblock == "input" { sub(/^[[:space:]]+/, ""); print "  " $0; next }
    inblock == "mode" { sub(/^[[:space:]]+/, ""); print; next }
    /[{][[:space:]]*$/ { inblock = $1; sub(/[[:space:]]*[{][[:space:]]*$/, ""); print; next }
    { print }' "$tmp/plain")

bad=$(printf '%s\n' "$lines" | grep -v '^  ' | awk '{ print $1 }' | grep -vxE \
    'set|bindsym|bindswitch|for_window|output|input|mode|single_window|dim_inactive|default_border|fade_duration|shadows|shadow_blur_radius|focus_guard|floating_modifier|xwayland_scaling|include' || true)
check "every line is a directive tidewm takes${bad:+: $bad}" empty "$bad"

# As tide on Hyprland: dimming, not a border, shows the focused window.
border=$(printf '%s\n' "$lines" | awk '$1 == "default_border"' | tail -n 1)
check "windows have no border (default_border none, not '$border')" test "$border" = "default_border none"

# As tide on Hyprland: fades over 300 ms, and the focused window's shadow.
fade=$(printf '%s\n' "$lines" | awk '$1 == "fade_duration"' | tail -n 1)
check "windows fade over 300 ms, as on Hyprland (not '$fade')" test "$fade" = "fade_duration 300"
shadows=$(printf '%s\n' "$lines" | awk '$1 == "shadows"' | tail -n 1)
check "the focused window casts a shadow (shadows active, not '$shadows')" test "$shadows" = "shadows active"

blocks=$(grep -E '[{][[:space:]]*$' "$cfg" | grep -vE '^(input|mode) ' || true)
check "the file's blocks are input blocks and modes" empty "$blocks"

bindings=$(printf '%s\n' "$lines" | awk '$1 == "bindsym" || $1 == "bindswitch" {
    i = 2
    while ($i ~ /^--/) i++
    cmd = ""
    for (j = i + 1; j <= NF; j++) cmd = cmd (cmd == "" ? "" : " ") $j
    print cmd }')
unknown=$(printf '%s\n' "$bindings" | while IFS= read -r c; do
    case "$c" in exec\ *) echo exec; continue ;; esac
    printf '%s\n' "$c" | tr ';' '\n' | awk 'NF { print $1 }'
done | grep -vxE 'exec|kill|exit|layout|mfact|nmaster|zoom|focus|maximize|fullscreen|floating|workspace|move|movestack|resize|input|output|mode|reload|grant|dim|sticky|urgent|nop|rename|persist|unpersist|chvt|unlock|switch' || true)
check "every binding runs commands tidewm knows${unknown:+: $unknown}" empty "$unknown"

# A binding with no key, `none`, is left out: it's named for the Keyboard
# shortcuts page to give it one.
keys=$(awk '/^mode / { mode = $2 } /^}/ { mode = "" } $1 == "bindsym" {
    i = 2; flags = mode
    while ($i ~ /^--/) { if ($i == "--release" || $i == "--kept-open") flags = flags $i; i++ }
    if ($i != "none") print (flags == "" ? "-" : flags) " " tolower($i) }' "$tmp/plain" | while read -r f combo; do
    printf '%s %s\n' "$f" "$(printf '%s\n' "$combo" | tr '+' '\n' | sort | tr '\n' '+')"
done)
dup=$(printf '%s\n' "$keys" | sort | uniq -d)
check "no key is bound twice${dup:+: $dup}" empty "$dup"

for k in Ctrl+w Ctrl+Shift+w Ctrl+q Alt+F4; do
    check "a pinned window keeps $k from closing it" contains "$(cat "$tmp/plain")" "bindsym --kept-open $k kill"
done

nogrant=$(grep 'exec tide launch' "$cfg" | grep -v 'tide launch --app ' || true)
check "every tide launch names the app its window grant is for" empty "$nogrant"

# Every binding says what it does, as Hyprland's do, for the Shortcuts
# page (SPEC.md §16): tidewm lists a --desc as its description.
undescribed=$(grep -E '^[[:space:]]*bind(sym|switch|code) ' "$cfg" | grep -v -- '--desc "[^"]' || true)
check "every binding has a description${undescribed:+: $undescribed}" empty "$undescribed"

# The session includes the settings pages' files and nwg-displays' outputs
# after your config (tidewm/session.conf); tide.conf including them too would
# put them before yours on tidesway, which reads a file once.
includes=$(printf '%s\n' "$lines" | grep -E '^include ' || true)
check "tide.conf leaves the settings pages and the outputs to the session${includes:+: $includes}" empty "$includes"
check "the focus guard is on" contains "$(cat "$tmp/plain")" "focus_guard enable"
# The lock key runs what Hyprland's session runs: `tide lock`, which locks
# with no idle daemon running too, where logind's Lock alone has nothing
# to answer it.
hlock=$(sed -n 's/^local lock = tide_session and "\([^"]*\)" or .*/\1/p' "$hypr")
check "hyprland.lua's lock command is found" test -n "$hlock"
# shellcheck disable=SC2016 # $mod is the config's, not the shell's
check "Super+L locks as Hyprland's session does, with tide lock" \
    test "$(sed -n 's/^bindsym --name=lock \$mod+l exec //p' "$tmp/named")" = "$hlock"
check "which locks with no idle daemon running, and falls back to logind" \
    test "$hlock" = "tide lock || loginctl lock-session"

# The reload key runs `tide reload`, as Hyprland's session does: tidewm's
# own reload would leave a shell that isn't running stopped.
# shellcheck disable=SC2016 # $mod is the config's, not the shell's
check "Super+Shift+R reloads with tide reload" \
    test "$(sed -n 's/^bindsym --name=reload \$mod+Shift+r exec //p' "$tmp/named")" = "tide reload"
# shellcheck disable=SC2016 # $mod is the config's, not the shell's
check "and no other binding has Super+Shift+R or Super+Ctrl+R" \
    test "$(grep -c -i -E '\$mod\+(Shift|Ctrl)\+r ' "$tmp/named")" -eq 1

# Super+Shift+B reports a bug with `tide report-bug`, as on Hyprland.
# shellcheck disable=SC2016 # $mod is the config's, not the shell's
check "Super+Shift+B reports a bug with tide report-bug" \
    test "$(sed -n 's/^bindsym --name=report_bug \$mod+Shift+b exec //p' "$tmp/named")" = "tide report-bug"

# Super+Alt+F opens the Floating settings page with a rule for the
# focused window, as on Hyprland.
# shellcheck disable=SC2016 # $mod is the config's, not the shell's
check "Super+Alt+F opens floating rules for the focused window" \
    test "$(sed -n 's/^bindsym --name=floating_rule \$mod+Alt+f exec //p' "$tmp/named")" = \
        "qs -c tide ipc call floating remember || notify-send -a tide 'No floating rules' 'Super+Alt+F opens the floating rules in the tide shell, which is not running.'"

# Every name hyprland.lua binds, so keys.json serves both sessions, but
# the layout used last, which has no tidewm command yet.
hnames=$(grep -oE '^ *bind\("[a-z0-9_]+"' "$hypr" | sed 's/.*"\(.*\)"/\1/' | sort -u | grep -vxE 'last_layout')
tnames=$(sed -n 's/^bindsym .*--name=\([a-z0-9_]*\) .*/\1/p' "$cfg" | sort -u)
missing=$(printf '%s\n' "$hnames" | grep -vxF "$tnames" || true)
check "each of hyprland.lua's named bindings is here too${missing:+: $missing}" empty "$missing"

# Hyprland's bindings with no key have none here too, as tidewm's
# `bindsym --name NAME none`, for the Keyboard shortcuts page to give one.
for name in restore next_attention; do
    check "$name has no key on Hyprland" \
        test "$(grep -c "^bind(\"$name\", {}," "$hypr")" -eq 1
    check "nor here, but it's named for the page to give it one" \
        test "$(grep -c "^bindsym --name=$name none " "$tmp/named")" -eq 1
done
# Restore puts the window back in its tile from either, as Hyprland's.
check "restore takes the window out of fullscreen and maximize" \
    test "$(sed -n 's/^bindsym --name=restore none //p' "$tmp/named")" = "fullscreen disable; maximize disable"

# The next window wanting attention: the shell's `attention next`, or
# without the shell, the window tidewm marked urgent last. Run here with
# stand-ins for qs and tide-msg on PATH.
next_attention=$(sed -n 's/^bindsym --name=next_attention none exec //p' "$tmp/named")
check "next_attention runs a command" test -n "$next_attention"
check "which runs the shell's attention next" \
    contains "$next_attention" "qs -c tide ipc call attention next || "
# shellcheck disable=SC2016 # the stand-ins' variables are their own
if command -v jq >/dev/null 2>&1; then
    mkdir "$tmp/bin"
    # qs succeeds as $QS says; tide-msg prints $TREE for get_tree and
    # records any command it's sent.
    printf '#!/bin/sh\necho "qs $*" >>"$RAN"\ntest "$QS" = up\n' >"$tmp/bin/qs"
    printf '#!/bin/sh\nif test "$1" = --type; then cat "$TREE"; else echo "tide-msg $*" >>"$RAN"; fi\n' >"$tmp/bin/tide-msg"
    chmod +x "$tmp/bin/qs" "$tmp/bin/tide-msg"
    ran_next_attention() {
        : >"$tmp/ran"
        printf '%s\n' "$2" >"$tmp/tree.json"
        PATH="$tmp/bin:$PATH" QS=$1 RAN="$tmp/ran" TREE="$tmp/tree.json" sh -c "$next_attention" >/dev/null 2>&1
        grep '^tide-msg ' "$tmp/ran" || true
    }
    tree='{"nodes":[{"type":"workspace","nodes":[
        {"id":4,"type":"con","urgent":false,"urgent_order":0},
        {"id":7,"type":"con","urgent":true,"urgent_order":3},
        {"id":9,"type":"floating_con","urgent":true,"urgent_order":5}]}]}'
    check "with the shell, the shell goes there" empty "$(ran_next_attention up "$tree")"
    check "without it, the window tidewm marked last comes up" \
        test "$(ran_next_attention down "$tree")" = "tide-msg [con_id=9] focus"
    check "and with none marked, nothing does" \
        empty "$(ran_next_attention down '{"nodes":[{"id":4,"type":"con","urgent":false,"urgent_order":0}]}')"
fi

# tide's own defaults, not anyone's preferences.
for personal in runenv dvorak kitty left_handed; do
    check "nothing personal: no $personal" empty "$(grep -v '^ *#' "$cfg" | grep "$personal" || true)"
done
check "Super+T opens the default terminal" contains "$(cat "$tmp/named")" "--name=terminal \$mod+t exec tide launch --app '*' -- xdg-terminal-exec"

# tidesway's no_screen_share list matches hypr/hyprland.lua's layer rules
# (SPEC.md §12) and leaves tide-bar visible.
tidesway_cfg=tidewm/tidesway.conf
tidesway_bad=$(awk '!/^[[:space:]]*(#|$)/ && $1 != "no_screen_share" { print $1 }' "$tidesway_cfg")
check "tidesway.conf only uses no_screen_share${tidesway_bad:+: $tidesway_bad}" empty "$tidesway_bad"
hypr_nss=$(awk '
    /match = \{ namespace = "\^/ {
        ns = $0
        sub(/.*namespace = "\^/, "", ns)
        sub(/\$.*/, "", ns)
    }
    /no_screen_share = true/ && ns != "" { print ns; ns = "" }
' "$hypr" | sort)
tidesway_nss=$(awk '$1 == "no_screen_share" && NF == 2 { print $2 }' "$tidesway_cfg" | sort)
check "tidesway.conf hides the same namespaces as hyprland.lua" test "$tidesway_nss" = "$hypr_nss"
check "tidesway.conf leaves tide-bar visible in screen shares" \
    empty "$(printf '%s\n' "$tidesway_nss" | grep -x 'tide-bar' || true)"

if command -v shellcheck >/dev/null 2>&1; then
    check "shellcheck passes" shellcheck -s sh tidewm/config_test.sh
fi

printf 'config_test.sh: %d passed, %d failed\n' "$passes" "$failures"
test "$failures" -eq 0
