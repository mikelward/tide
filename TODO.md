# TODO

Deferred work, with enough notes to pick it up later.

## Decisions needing review

Calls made on autopilot, each chosen for being cheap to undo. Delete an entry
once you have agreed with it or reversed it.

- **Reporting a bug** (2026-11-18, SPEC.md §5.4), guessed where you
  hadn't said:
  - The reasons are journal lines (`tide why:`), not a ring buffer: tide
    decides in three processes (Hyprland's Lua, the shell, `tide`), and the
    journal already outlasts each and orders them by time.
  - Hyprland logs every focus change the guard didn't make, the pointer's
    included, so a busy pointer writes a line per window it crosses.
  - The user name becomes `user1` unless it's shorter than three letters
    or "root", "user" or "tide", where replacing it would mangle the rest.
  - The issue's title is "tide for Linux: ", for you to finish.
  - On tidewm and tidesway the compositor's focus guard logs its own
    `tide why:` reasons to stderr (and the journal), matching Hyprland's
    Lua guard (`tidesway` #58, `tidewm` #122).
- **How reopened windows find their workspaces** (2026-11-17, SPEC.md
  §6.5), guessed where you hadn't said:
  - Only a matching app and title send a window back. Falling back to the
    order windows closed in would place windows whose titles changed, but
    would also send a fresh window of a restarted app somewhere you
    weren't.
  - A closed window is remembered for 10 minutes, an app's reopening lasts
    30 seconds, and a title has 5 seconds to come to match.
  - A window opened by your own launch is matched too: one whose title is
    a closed window's (a new tab's, say) can be sent to that window's
    workspace.
  - Saved across a logout since 2026-11-23, when you asked for Chrome's
    restored windows to go back: the windows open and those remembered
    are saved, and count as closed at the next login. A window you open
    at login whose title matches a saved one's goes to its workspace too.
  Reversible: `shell/lib/reopened.mjs`'s constants and `windowsChanged`.

- **The boot splash no longer stays up for the login screen**
  (2026-11-15, SPEC.md §5.3): you asked on 2026-11-14 for the splash to
  stay until the greeter drew, and setup did it with a drop-in making
  `plymouth-quit.service` quit with `--retain-splash`. That left VT 1 in
  graphics mode, where Linux drops every VT switch, so greetd on Ubuntu's
  VT 7 never came to the front. setup now removes the drop-in whatever
  greetd's VT, and the text console shows briefly between the splash and
  the login screen again. On VT 1 the drop-in was safe, but greetd puts
  VT 1 back in text mode before the greeter starts, so it gained next to
  nothing. The alternative was keeping it for greetd on VT 1, where it
  would break again if greetd's VT changed. The handoff is now done GDM's
  way, from greetd (below). Reversible: `install/tide-setup`'s
  `remove_splash_handoff`.
- **The GDM-style splash handoff's details** (2026-11-15, SPEC.md §5.3),
  guessed where you hadn't said:
  - A run without `--splash` removes the handoff, as you asked, though
    `--splash` otherwise means "leave the splash as it is" when absent: a
    plain rerun brings the brief text console back. The alternative was
    keeping it while tide's splash is Plymouth's default.
  - greetd's VT drop-in is written on every greetd setup runs, even where
    the unit already keeps getty off VT 1 (upstream's), for one code path.
  - greetd's `OnFailure=` starts tide's own quit unit, not GDM's
    `plymouth-quit.service`: greetd conflicts with that, and starting it
    would cancel greetd's restart.
  - The plain quit comes 20 s after greetd starts, as long as
    `plymouth-quit.service` gives its quit.
  - Quickshell's window first being shown counts as "the greeter has
    drawn", rather than tidewm or Hyprland starting it.
  Reversible: `install/tide-setup`'s `greeter_splash_handoff` and
  `greetd_vt_dropin`.
- **A `tide-workspaces.lua` with no `ask_for_name` asks nowhere**
  (2026-11-15, SPEC.md §6.5): only a shell from before `askForName` writes
  one, and `tide launch` used to take it as home asking. Now that no
  workspace asks by default, it takes it as none, so `home_workspace` went.
  The alternative is keeping home asking for an old shell's file.
  Reversible: `bin/tide`'s `asks_for_name`.
- **On Plasma the shell sets tide's decoration only where it's already
  chosen** (2026-11-15, SPEC.md §8.5): it never writes KWin's choice of
  decoration, where tide-kde's `make setup` chooses it once installed. A
  running launcher changing which decoration windows have seemed too
  much. It also takes a bad setting one at a time, as tide-kde's setup
  does, not a file at a time as the settings pages do.
- **On tidesway the shell writes tidewm's appearance file too**
  (2026-11-15, SPEC.md §6.2): the dimming strength, border and shadows go
  to `~/.config/tidewm/tide-appearance.conf`, just as a tidewm session
  writes it, which tidesway reads through the config both share, and
  `tidesway.d/tide-appearance.conf` keeps only what tidewm lacks (the
  corners, a floating window's border). So unsetting a setting on either
  leaves nothing of the other's. The two are one target for
  `shell/lib/writes.mjs`, one reload reading both. A tidewm session still
  writes only its own file, leaving a stale floating border in tidesway's
  until tidesway's shell starts. Reversible: `shell/AppearanceData.qml`'s
  `wanted` and `writeText`, `appearance.mjs`'s `tideswayConf`.
- **A new border width reaches every open window on tidesway**
  (2026-11-15, SPEC.md §6.2): once tidesway has read a width unlike the
  one before, the shell sends `[con_id=N] border pixel W` for every
  window but a floating one drawing its own decorations (sway's `csd`),
  which a new window keeps too. A window a `for_window` rule gave its own
  border gets the new width as well, as the Borders page gives "every
  window" one. A width unset by hand changes no open window: the config's
  own isn't the shell's to know. Reversible: `shell/AppearanceData.qml`'s
  `borderOpenWindows`, `tidewm.mjs`'s `borderCommand`.
- **next_attention goes through the shell** (2026-11-15, SPEC.md §6.6,
  §14.3): the key runs the shell's `qs -c tide ipc call attention next`,
  which goes to the Attention tab's top row as Enter does, on Hyprland and
  tidewm alike, so the two always agree. Without the shell, Hyprland's
  guard goes to the top of its copy of the shell's list
  (`tide_focus.next_attention()`), and tidewm's config to the window
  tidewm marked urgent last (`urgent_order`). Focusing a window now also
  takes it off the guard's copy of the shell's list. Reversible:
  `hypr/hyprland.lua`, `hypr/tide/focus.lua`, `tidewm/tide.conf`,
  `shell/LauncherWindow.qml`.
- **§6.6's key table has a column per platform** (2026-11-14): Hyprland
  and tidewm, KDE, chromeOS and macOS, a row per binding name. "none" is
  a binding with no key by default and "—" no binding there. The rows
  carry no binding-less peer keys but the overview's, which every port
  has; the long descriptions moved to a list under the table. Reversible:
  SPEC.md §6.6.
- **The spec review's calls** (2026-11-14), from fixing SPEC.md:
  - §6.1 keeps the setting names `modes` and `defaultMode`, which the code
    and settings use for a layout; prose says "layout".
  - On tidewm a removed monitor's windows move to the focused monitor and
    stay (`closemon`); SPEC.md §6.7 states it as a difference, not a bug.
  - Remembering a float's size per app is stated as tidewm's only; it isn't
    marked planned on Hyprland.
  - The glossary is an unnumbered section before §1, so nothing is
    renumbered, and the setting-name map lives there, not in §16.
  - §5.2's table gives today's owner as a *Today (M2)* note in each cell,
    not a new column.
  - tidewm's status is a new §3.6.
  - Polkit is out of §5.4's ready check and marked planned, as
    `tide.service` has it.
  - §8 is renamed "Switcher, launcher and text input" rather than moving
    §8.6 out, so every "§8.6" still holds.
  - The config errors' right-click opens the settings panel's first page
    (`barsettings.mjs` maps it to ""); the Bar page might fit better.
  - The notification center has no Settings… row, and the Apps tab's
    "Actions" heading shares the Actions tab's name; both are documented,
    not changed.
  - hypridle keeps its default `inhibit_sleep` (2), not 3: with tide's
    `before_sleep_cmd` and `lock_cmd` it already waits for the lock on
    Hyprland, and 3 leaves its mode undefined on tidewm, which lacks
    `hyprland-lock-notify-v1`. `hypr/hypridle_test.sh` keeps the
    conditions true.
  - "Decided in review" sits at §21's top level; Network and Bluetooth
    share one §16 bullet; a page with no IPC call says "Over IPC: none";
    §17's suspend row points to §10.

- **Only the focused window casts a shadow** (2026-11-14), tiled or
  floating, where only floating ones did. The maintainer asked for the
  choice (None, Floating windows, Focused window, All windows) and
  wondered about focused; the default is the guess. Reversible: `SHADOWS`
  in `hypr/hyprland.lua`, `shadows` in `tidewm/tide.conf` and
  `SHADOWS_DEFAULT` in `shell/lib/appearance.mjs`.
- **A border joins a floating window's resize zone, the shadow doesn't**
  (2026-11-14): `extend_border_grab_area` stays 8 px whatever the shadow's
  size.
- **"Caps Lock is on" reads the keyboards' Caps Lock lights**
  (2026-11-13), through `tide caps-lock`, since tidewm's IPC has no Caps
  Lock state and Hyprland reports it without an event. A keyboard with no
  light can't say.
- **Up and down in the presets** (2026-11-13): i3's, sway's and bspwm's
  up and down keys (`K`/`L`, `J`/`K`, the arrows) are now the window
  above and below, as they are there, not up and down the stack; dwm's
  and xmonad's `J`/`K` stay the stack.
- **Arrows need a window that shares the row** (2026-11-13): on the
  focused monitor, `Super` and an arrow only goes to a window sharing some
  height (width, going up or down), so from the master `Super+Up` goes to
  the monitor above, not the top of the stack. This changes left and right
  too, in a layout with the master on top. tidewm's own `focus up` still
  takes the stack.

- **setup switches any distro's buses to dbus-broker** (2026-11-13), not
  only Debian's and Ubuntu's, wherever systemd says dbus-daemon runs one;
  Fedora and Arch use dbus-broker already, so there it does nothing. Other
  systems get a warning with the commands, and one whose systemd can't say
  which unit runs the bus is left alone. The system enable passes
  `--no-reload`, so nothing changes until a reboot. Reversible:
  `use_dbus_broker` in `install/tide-setup`.
- **The Bar page's Icons list leaves out the pills** (2026-11-12): the
  presenter, sharing and mic pills and tidewm's config-errors warning show
  only while they have something to say, so hiding one would hide that
  the screen or mic is in use. tide for macOS lists "Camera in use" and
  "Microphone". Reversible, in `shell/lib/baricons.mjs`.
- **Bar icon ids are tide for Linux's own** (2026-11-12): `clocks`,
  `keyboard`, `keepawake`, not tide for macOS's `clock`, `source`,
  `awake`, so a module shared with it would need one set. The tray,
  "Other apps' icons", shows by default, as tide for macOS's can't.
  Reversible, in `shell/lib/baricons.mjs`.
- **An unknown id in `barIcons` is dropped, not an error** (2026-11-12),
  as tide for macOS does, so a list from a newer tide still loads; a typo
  in a hand edit says nothing. Reversible, in `shell/lib/baricons.mjs`.

- **A key's app logs as `tide-keys`** (2026-11-11): the systemd-cat a
  key's command runs under waits while `tide launch` runs the app, so an
  app started from a key logs its output there, and a small `sh` and
  `systemd-cat` stay until it exits. The alternative is logging only
  `tide launch`'s own start and handoff. Reversible, in
  `hypr/hyprland.lua`'s `logged`.
- **The splash is an `exec-once`, not a unit** (2026-11-11): it must show
  before the session's units start, so Hyprland's config starts it beside
  `uwsm finalize` (SPEC.md §5.4's rule is now two). It gives up after 2
  minutes and takes no keys. Reversible, in `hypr/hyprland.lua`.
- **Hyprland always logs to stdout too** (2026-11-11), in the session and
  the greeter, so the journal keeps it; it doubles what Hyprland writes,
  at its default level. The greeter's Quickshell goes to the journal as
  `tide-greeter`, through `systemd-cat`. Reversible, in the two
  `hyprland.lua` files.

- **The overview's pictures are stills, taken as it opens** (2026-11-09),
  not live: there may be many windows. On tidewm each is a `grim -T`
  JPEG in `$XDG_RUNTIME_DIR/tide/overview`, all taken at once by one
  `sh`, and the cards show icons until the last is done.
  Reversible, in `Overview.qml`.
- **Arrange displays on tidewm saves sway's file** (2026-11-08):
  nwg-displays runs as on sway, with `--outputs_path
  ~/.config/sway/outputs`, the file the tidewm session's config
  includes after tide-outputs.conf, so an arrangement there wins. The shell makes
  `~/.config/sway` first, and `$XDG_CONFIG_HOME/sway` where that's set,
  since nwg-displays quits unless sway's directory under its config home
  is there. Reversible, in `lib/settings.mjs`'s `advancedFor`.
- **Where apt has no wlroots 0.20, the installer builds it into tidewm's
  own build** (2026-11-08), not a prefix of its own, so a new pin of either
  rebuilds both and an old tidewm keeps its wlroots. Sub-choices, each
  reversible in `install/wlroots`:
  - wayland, wayland-protocols, libdrm, xkbcommon and pixman are pinned and
    built separately, each only where `pkg-config` says the distro's is
    older than wlroots 0.20.2 needs, rather than through wlroots' Meson
    wraps, which follow `HEAD`. meson runs with `--wrap-mode=nodownload`.
  - Run paths (`-Wl,-rpath`) on tidewm and every library built, not a
    wrapper setting `LD_LIBRARY_PATH`, which apps tidewm starts would
    inherit.
  - wlroots builds with `-Dxwayland=enabled`, so a missing Xwayland
    dependency fails at configure, and without the X11 backend
    (`-Dbackends=drm,libinput`), which runs wlroots inside an X server.
  - Debian 13's xdg-desktop-portal-wlr 0.7.1 can't share a window (SPEC.md
    §21.1); it isn't built from source yet.
- **The installer writes tide-tabs's host manifest for Chrome and Brave**
  (2026-11-01), in each one's `NativeMessagingHosts`, when its config
  directory exists or its command is on `PATH`. It allows the Web Store's
  tide for Chrome ID, and an unpacked checkout's at `$TIDECO_DIR` (`~/src/tideco`),
  worked out from the manifest's `key` or else the folder's real path, as
  Chromium does. Sub-choices, each reversible in `install_tabs_host`:
  - setup doesn't clone tide for Chrome; it says where to put it. The alternative
    is cloning it beside tide, one more network fetch per run.
  - No host installed (`--no-install`, or an old tide) writes no manifest
    and warns, rather than a manifest pointing at nothing.
  - Chromium and other Chromium browsers get none; each has its own
    directory to add.
- **mikelward/scripts#288 merges with known gaps in the installer's greeter
  checks.** Review kept finding new edge cases in the root-only checks,
  round after round. So the PR stops at the happy path. Each finding left
  over, and any new one before the merge, goes under *greetd in setup-tide*
  above instead of into code. The alternative was to keep fixing each
  finding before merging. It's reversible: each entry is a follow-up to
  pick up.
- **The installer masks waybar and swaync per user, instead of disabling
  every enablement.** Distro packages enable their user units, and
  hypridle's, for every session, so they started under Plasma. Setup first
  hunted each enablement (global, per-user, runtime) and undid it, but review
  kept finding more places a link can live. Now setup masks waybar's and
  swaync's units for the user running it, and tide's hypridle drop-in
  skips hypridle outside the tide session (tide PR "Run
  hypridle.service only in the tide session"). The alternative was the
  enablement hunt, which also covered other user accounts on the machine;
  the masks cover only the user who ran setup. It's reversible with
  `systemctl --user unmask waybar.service swaync.service`, or by bringing back
  a `sudo systemctl --global disable`.
- **tidewm's shortcuts change by name, with `rebind` lines** (2026-11-08,
  SPEC.md §16): conf names bindings with tidewm's `bindsym --name`, and the
  page writes `rebind NAME KEYS...` to `tide-keys.conf`, as Hyprland's
  page writes names and keys to `tide-keys.lua`. Two alternatives were
  rejected: an `unbindsym` plus a repeated `bindsym`, which would have the
  page copy each binding's command, and one include file per binding. A
  named row says what it does by its name ("Next keyboard layout"),
  since tidewm's lines have no descriptions. A `--description` flag is the
  alternative. Reversible: `nameLabel` in `shell/lib/keys.mjs`.
- **tide's Hyprland config installs per user** (2026-11-08, SPEC.md
  §6.8), in `~/.config/hypr/tide/` beside the layout it loads, not in
  `/usr/share/tide`, and `tide-hyprland` passes `--config` only when you
  have none. Your own config passes options to it rather than tide reading
  an override file, so `apps` binds in the same place conf's did, before
  tide's Keyboard shortcuts and `hyprland.local.lua`.
- **The default config's defaults** (2026-11-08): a US layout,
  right-handed mice at Hyprland's wheel speed (apply-input.sh's 3 is now
  conf's `mouse` option), `xdg-terminal-exec`, `xdg-open ~` for files,
  grim and slurp for screenshots, a notification when the launcher can't
  open. Reversible: the options block at the top of `hypr/hyprland.lua`.

- **On tidewm, a pointing stick copies the first touchpad's settings**
  (2026-11-08, SPEC.md §16): its handedness, natural scrolling, speed and
  wheel speed as `GET_INPUTS` gives them, own settings and all, where
  Hyprland gives it the Touchpad page's every-touchpad settings. Without a
  touchpad it's right-handed at libinput's speed and wheel speed. Copying
  needs no parsing of conf's config or `tide-input.conf`; the cost is a
  `GET_INPUTS` after each reload. `tide-devices.conf` is named to sort
  before `tide-input.conf` in conf's `include tide-*.conf`, so the pages'
  settings win. Reversible: `apply_tidewm` in `hypr/tide/apply-input.sh`.

- **A right-click on the wallpaper opens Appearance, not a menu**
  (2026-11-08, SPEC.md §15), as the bar's right-clicks open their pages.
  A menu (Change wallpaper, Settings) is the alternative. Reversible:
  `shell/Wallpaper.qml`.
- **The wallpaper grid's collections come from folders** (2026-11-08,
  SPEC.md §16). Everything in `/usr/share/wallpapers` is Plasma, even
  Debian's own wallpapers there; pictures loose in `/usr/share/backgrounds`
  take the distro's name from `/etc/os-release`, as Ubuntu's are.
- **A shape within 2% fits your screen** (2026-11-08, SPEC.md §16), so
  2560×1080 fits 3440×1440 but 16:10 doesn't fit 16:9.
- **tide-accents' keys with the list up** (2026-11-08, SPEC.md §8.6).
  Nothing is highlighted at first; Right starts at the first accent, Left
  at the last, and both stop at the ends rather than wrap. Enter with
  nothing highlighted closes the list and goes to the app. A digit past
  the list does the same. More than nine accents show only the first
  nine. Reversible: `Machine::press` in `fcitx5/accents_core.cpp`.
- **tide-accents ignores an app's reset while a letter is held**
  (2026-11-08, SPEC.md §8.6). Schnelle Umlaute's notes say Chromium resets
  the input method after every commit, which would end every hold at once.
  A reset with the list up still closes it. Reversible:
  `Machine::appReset`.
- **A bad accents.conf is refused whole, not failed** (2026-11-08,
  SPEC.md §8.6): each bad setting is logged by name and the settings in
  use stay (the defaults at start), rather than the add-on failing to
  load, which would leave no accents at all. Reversible: `reloadConfig`.
- **ẞ for a held capital S** (2026-11-08): the capital of ß, unchecked
  against macOS.
- **Enter does nothing while the settings search has text**
  (2026-11-08, SPEC.md §16). With it empty, Enter still opens the page's
  app, as before the field. The alternative, Enter always opening it,
  would run an app the query never named. Reversible: the field's
  `Keys.onReturnPressed` in `shell/SettingsWindow.qml`.
- **The settings search field holds the panel's keyboard** (2026-11-08,
  SPEC.md §16): a page's field hands the keyboard back to it, and a click
  on the card focuses it, so typing anywhere but a field searches. The
  alternative, a field that's focused only as the panel opens, leaves
  Up, Down and Escape with nowhere to go after a page's field. Reversible:
  `id: keys` in `shell/SettingsWindow.qml`.
- **Swap gives the other shortcut this one's old keys** (2026-11-08,
  SPEC.md §16): recording keys another shortcut has asks Swap or Cancel,
  and Swap moves this one's old keys to it. The alternative was taking the
  keys and leaving the other off, which the conf loader already does for a
  hand-edited file. It's `withKeys` in `shell/lib/keys.mjs`.
- **A recording gives the keys back after 15 seconds** (2026-11-08): with
  Hyprland's bindings off in the `tide-keys` submap, a page left recording
  would leave every key dead. Esc leaves the submap too, as `conf` binds it
  there. It's `stopRecording` in `shell/KeysData.qml`.
- **A recorded key needs Super, Ctrl or Alt**, except the function keys,
  Print and Pause (2026-11-08), so a shortcut never takes a key you type.
  Shift with a symbol is turned back into its key on a US layout's symbols.
  It's `recordedKeys` in `shell/lib/keys.mjs`.
- **A recorded key replaces all of a shortcut's keys**, so Monocle's two
  become one (2026-11-08). The alternative was an Add keys button beside
  each. It's `withKeys` in `shell/lib/keys.mjs`.
- **Presets use Super, not their own Alt** (2026-11-08, SPEC.md §16):
  dwm's and xmonad's defaults are Alt, which would take keys apps use.
  It's `S()` in `shell/lib/keymaps.mjs`.
- **Each preset's keys map onto tide's nearest action** (2026-11-08): dwm's
  view-previous-tag is Super+Tab's home or back, dwm's focusmon is focus
  left and right, i3's tabbed layout is monocle, i3's toggle split is the
  next layout, xmonad's sink is float or tile, bspwm's swap with the
  biggest is swap with the master. Every other key matches each one's shipped
  config as of 2026-11-08: dwm's `config.def.h`, i3's `etc/config`, sway's
  `config.in`, xmonad's `XMonad/Config.hs` and bspwm's example `sxhkdrc`.
  It's `PRESETS` in `shell/lib/keymaps.mjs`.
- **"The layout used last" names dwm's Super+Space** (2026-11-08,
  SPEC.md §6.6): the binding `last_layout`, beside "Previous layout",
  which is the one before in the cycle. "Most recent layout" read as the
  one showing. It has no key of tide's own. Reversible: conf's
  `bind("last_layout", ...)` and `last_mode` in `hypr/tide/layout.lua`.
- **sway is a preset of its own** (2026-11-08): its default config moves
  with h/j/k/l where i3's uses j/k/l/;.
- **KeysData writes and applies as FloatingData does, copied** (2026-11-08):
  the target, apply process and retry are the same in both, and in
  LayoutsData's and WorkspacesData's. A shared `AppliedFile` component would
  hold them once.

- **The light face's colors** (2026-11-08, SPEC.md §11): a pale teal to
  lavender gradient (`#d9edf1` to `#e8e0f3`), the light palette's text and
  accent, a dark red for warnings, and a wallpaper lightened 25% behind
  it. Picked to mirror the dark face, not from a mock. Reversible:
  `facePalette` in `shell/lib/lock.mjs`.
- **The greeter follows the schedule, not a flip**, and the lock follows
  whatever the shell shows, flip included (2026-11-08). The flip lasts
  only until the next scheduled change, and the greeter runs before it
  could matter. Reversible: write the flip into `look.json`.

- **The KDE launcher is a second Quickshell config** (2026-11-07,
  SPEC.md §8.5), rather than `shell.qml` with a KDE mode: a separate config
  can't start the bar or anything else tide's session owns. Its Workspaces
  and Windows tabs (2026-11-11) read KWin's D-Bus as it opens
  (`KWinData.qml`), not `Compositor.qml`, which stays Hyprland's and
  tidewm's.
- **Its apps start through their own `Exec`, and log out asks through
  Plasma's prompt** (2026-11-07), not `tide launch` and not straight
  out, as Kickoff does both.

- **A dropdown's Settings… opens Tide Settings** (2026-11-06), on the
  page its item's right-click opens, rather than the app another row
  already opens (nm-connection-editor, blueman-manager).
  So Network's row for nm-connection-editor is *Network connections…*
  now, not *Network settings…*, and the system monitor's and the sharing
  pill's dropdowns have no Settings…, as no page fits. Reversible:
  `shell/SettingsRow.qml` and the dropdowns that use it.
- **The Floating page lists dialogs under *Also floating*** (2026-11-06),
  every floating window a rule covers, each with *Details*, which fills the
  fields and opens *More about this window*, rather than a page of its own
  for open windows' properties. Tiled windows aren't listed: Super+Alt+F
  fills the page for the focused one. Reversible: `coveredNow` and its
  section in `SettingsWindow.qml`.

- **Pinned windows on tidewm are its own `keep_open`, set by the shell**
  (2026-11-06), rather than tidewm reading the Workspaces settings
  itself. The shell already knows which windows are pinned where they
  are, by the same check the name prompt's Esc uses. tidewm ends it on a
  move to another workspace, so a moved window can't stay kept open
  while the shell catches up. The app's close keys are bound
  `--kept-open`, a binding that counts only in a window kept open,
  rather than tidewm passing a key on from a binding as Hyprland's Lua
  does.
- **A floating rule is two `for_window` lines on tidewm** (2026-11-06),
  one for `app_id` and one for X11's `class`, as tidewm keeps them apart
  as sway does, rather than tidewm gaining a criterion that matches
  either. Reversible: `floatingConf` in `shell/lib/floating.mjs`.
- **tide writes conf's dialog rules for tidewm** (2026-11-06): at the top
  of `tide-floating.conf`, from `BUILT_IN`, rather than conf's tidewm
  config keeping its own copy, so the page's idea of them is tidewm's.
  Reversible: `floatingConf`.
- **tidewm's session puts tidewm first** (2026-11-05):
  `XDG_CURRENT_DESKTOP=tidewm:tide`, against Hyprland's `tide:Hyprland`.
  xdg-desktop-portal reads only the first name's file, and picks any
  backend installed, so `tide:tidewm` would get Hyprland's portal from
  `tide-portals.conf` on a machine with both. Everything else of tide's
  matches `tide` anywhere in the list.
- **tide installs its own `tidewm-portals.conf`** (2026-11-05), beside
  `tide-portals.conf` in `~/.config/xdg-desktop-portal`, though tidewm
  installs one too: xdg-desktop-portal tries every name in a directory
  before the next, so `tide-portals.conf` there would win over tidewm's
  in `/usr/local/share`.
- **The tidewm entry is "tide (tidewm)", shown only with tidewm
  installed** (2026-11-05): `TryExec=tidewm`, which the greeter and other
  display managers honor, so it isn't offered where it can't start.
- **tidewm's session starts on home by the shell's last name for it**
  (2026-11-05): `tide-tidewm` reads home's name from the
  `tide-workspaces.lua` the shell wrote for conf's hyprland.lua, as
  `tide doctor` does, and has tidewm go there and keep it as it starts,
  rather than tidewm gaining a setting for its first workspace. The
  shell keeps home from then on.
- **The shell asks tidewm through Quickshell's I3 module** (2026-11-05),
  which speaks sway's IPC as tidewm does, rather than through a client of
  tide's own: it's in every Quickshell build, and tidewm's output focus
  event keeps its focused monitor right. Its workspaces don't fit
  tidewm's, which span every monitor, so the workspaces step may read
  tidewm's events itself.
- **tidewm's settings pages are files its config includes, applied by
  reload** (2026-11-05): tide writes `~/.config/tidewm/tide-*.conf` in
  tidewm's own lines, conf's tidewm config includes them (tidewm's
  `include`, as sway's), and `tide-msg reload` has tidewm read them, as
  `hyprctl eval conf_*.reload()` has hyprland.lua. A reload starts
  every output and device over, so a shell start doesn't reload when this
  session's record of the last reload (as IdleData's for hypridle) says
  tidewm has the file as it is. Setting each over the IPC instead would apply
  without a reload but last only until the next one, and couldn't unset.
- **The shell doesn't tell tidewm's guard its marks** (2026-11-05), as
  it tells Hyprland's with `tide_focus.set_order`. Hyprland's guard uses
  that list only to stop its own notifications once a shell marks
  windows, and tidewm's guard sends none. `urgent enable` would also come
  back as an `urgent` event, which the shell reads as the guard's mark,
  lasting until the window is focused, so a notification's mark would
  outlast the notification.
- **`Super+PgUp`/`PgDn` pass over a workspace whose only windows are
  minimized** (2026-11-04), as over an empty one, since there's nothing to
  see there and Hyprland has no window on it (§6.7); `Super+Shift+PgUp`/
  `PgDn` still take the window to the very next, empty or not. The same on
  tide for macOS and tide for Chrome. The alternative is counting minimized windows, as the
  bar's tray does. Reversible: conf's `with_windows` in `hyprland.lua`.
- **A local `workspaceSettings` replaces the shared one whole**
  (2026-11-04), as the lists do, rather than merging per workspace: the
  page copies the settings in effect on its first change, so a machine's
  file says exactly what it gets. The cost: a hand-written local entry for
  one workspace drops the shared ones, an `askForName` included. The
  alternative is merging by workspace name and then by field. Reversible:
  `loadWorkspaceSettings`.
- **A window opening on a monitor's part of a workspace that asks asks
  too** (2026-11-04): `in@DP-2` is `in`, as everywhere else in the shell.
  Before, only the main monitor's part asked. Reversible: `promptWanted`.
- **A pinned app's new window still asks** on a workspace that asks, and
  Esc then keeps it open rather than closing it (2026-11-04). The
  alternative is pinned apps never asking, as home's apps don't.
  Reversible: `promptWanted`.
- **An app's swallowed close key says why**, with the same notification
  as `Super+Backspace` (2026-11-04), so a `Ctrl+W` that does nothing
  isn't a mystery. The alternative is swallowing it silently. Reversible:
  `pinned.shortcut`.

- **A launch sent home keeps its window there for 15 s** (2026-11-03):
  its window opens on home and would ask again, so the shell notes the
  launch's classes as it answers home, and their first window that would
  ask within 15 s doesn't (SPEC.md §6.5). That's the grant's 10 s, plus
  time for `tide launch` to start. The cost: a launch granting `*` (a
  terminal) lets any one window opening on home in that time skip the
  prompt. The alternative is the focus guard tagging the windows it
  places, which the shell would read from `hyprctl clients`.
  Reversible: `HOME_LAUNCH_SECONDS` and `homeLaunchWindow`.
- **On the next monitor, Super+Left and Right pick a window at the edge you
  come in by** (2026-11-01), then tide for macOS's rule (most shared height,
  nearest center, first in order) among those. tide for macOS's rule alone, over
  all that monitor's windows, can skip past the nearer stack to a taller
  master on the far side, which isn't the "nearest window" asked for.
  The alternative is tide for macOS's rule as is. Reversible: `direction.at_edge`
  in `hypr/tide/direction.lua`; tide for macOS may want the same change.
- **Super+Left and Right are the layout's, not Hyprland's `movefocus`**
  (2026-11-01), so focus and move share one rule and nothing wraps past
  the last monitor (`movefocus` wraps to the far side of the same monitor
  unless `general:no_focus_fallback` is set). `movewindow` couldn't be used
  for moving: under a Lua layout it swaps in Hyprland's order and never
  leaves the monitor. The alternative for focus is `movefocus` with
  `no_focus_fallback = true` and `binds:focus_preferred_method = 1`.
  Reversible: conf's binds.
- **A moved window lands in the place nearest the edge it came in by**
  (2026-11-01), sharing the most height with where it was, then the first:
  moving right onto a monitor in tile makes it the master; moving left puts
  it in the stack. tide for macOS lands it next to the picked window on that side,
  which in tide's layouts would shuffle the others between sides.
  Reversible: `direction.landing`.
- **The work area a float is placed in is the monitor less what layers
  reserve** (2026-11-01), when Super+Shift+Left and Right move a floating
  window onto the next monitor at the same relative spot, shrunk only to
  fit (SPEC.md §6.6). Hyprland's floating work area also takes off
  `float_gaps` (or `gaps_out`), which conf sets to 0. The alternative is
  to read those gaps too. Reversible: `work_area` in `layout.lua`.
- **Super+Left and Right onto a monitor showing a fullscreen window focus
  the fullscreen window** (2026-11-01), and skip the tiles hidden behind
  it. Reversible: `sides()` in `layout.lua`.

- **The Actions tab comes last, with no key** (2026-11-01), after
  Attention, so the tabs you open by key stay where they were; `Tab` and
  `Shift+Tab` reach it. Settings pages ("Mouse settings") stay on Apps,
  found by a query, under "Tide Settings", not listed on the empty query
  or on Actions. A query on Apps still finds the actions. Reversible:
  `switcher.mjs`'s `TABS` and `launcher.mjs`'s `actionRows`.

- **The tide connector is its own extension** (2026-11-01), in
  `connector/`, beside tide for Chrome's Linux mode: a fallback in case the store
  won't list tide for Chrome while it does both tiling on chromeOS and tabs on
  Linux. Its icon is tide for Chrome's waves for now, and it's named "tide
  connector". Reversible: `connector/`.
- **`tide-tabs` is one binary with two ends** (2026-11-01): the host Chrome
  starts and `tide-tabs serve`, the shell's child, meeting on
  `$XDG_RUNTIME_DIR/tide/tabs.sock`. Chrome starts the host, so the shell
  can't own its pipe as it owns `tide-agent`'s; the relay keeps the
  shell's side the same shape as `tide-agent`'s and needs no socket support
  from Quickshell. The alternative is Quickshell's own socket server.
  Reversible: `cmd/tide-tabs` and the shell's side.
- **The host keeps the port open while the shell is away** (2026-11-01),
  trying the socket from 250 ms doubling to 5 s, rather than exiting so the
  extension restarts it: no process churn, and the worker stays up.
  Reversible: `dialLoop`.
- **A tab row says "tab · BROWSER · showing · HOST"** (2026-11-01), with its
  window's app icon, since favicons would need site access. Tabs whose
  window no toplevel's title matches are listed last rather than dropped.
  Reversible: `tabRows` in `shell/lib/tabs.mjs`.
- **The "not listed" line shows only on the Windows tab with an empty
  query** (2026-11-01), so it never pushes a match down. Reversible: its
  `visible` in `LauncherWindow.qml`.
- **Each browser's tabs go whole on every change** (2026-11-01), not as
  diffs, so a reconnect needs no catching up. Reversible: the protocol, in
  tide for Chrome and here.
- [ ] **Keyboard's shortcuts sit below its settings, under a Shortcuts
  heading,** on the one scrolling page (SPEC.md §16). The alternative was a
  second view on the page, Settings and Shortcuts, switched by ‹ and › or a
  pair of tabs; the panel has no tabs, and ‹ and › already choose a
  keyboard there. `openPage keys` and the launcher's Keyboard shortcuts
  scroll to the heading. Making it a view is the `keyList` column in
  `shell/SettingsWindow.qml` and `SECTIONS` in `shell/lib/settings.mjs`.
- [ ] **The sidebar's group headings look like a page's own headings**:
  small, bold, dimmed capitals (the panel's `Heading`), with no rule or
  extra gap between groups. The alternative was a divider line between
  groups, or the label in sentence case. It's the sidebar's Repeater in
  `shell/SettingsWindow.qml`.
- [ ] **"keys" in the launcher finds Keyboard settings, not Keyboard
  shortcuts.** The name match ("Keyboard settings", shorter) wins over the
  keyword. Both open the Keyboard page; only the second scrolls to the
  shortcuts. The alternative was naming the row "Keys and shortcuts" or
  "Keys settings", which wins "keys" but reads worse. It's `SECTIONS`'
  label in `shell/lib/settings.mjs`.
- [ ] **Floating rules match a class as text, ignoring case, and a title
  pattern anywhere in the title** (SPEC.md §16, Floating). The alternative
  is Hyprland's own whole-text regular expressions for both. Reversible:
  only `floating.mjs`'s `hyprlandMatch` and `covers` change, and a file of
  plain classes stays valid.
- [ ] **The floating rules' `\w` and `\d` are pinned to Unicode 16.0.0**,
  generated by `make unicode` from that version's `UnicodeData.txt` (ICU
  76.1's copy, checked by its SHA-256), not the host's tables, so CI and
  every Node make the same module. The alternative was the host Node's
  `\p{…}`, which differs between Node releases. Reversible: bump `PIN` in
  `shell/unicode/generate.mjs` and rerun it.
- [ ] **`conf` installs no `floating.json`**, so the rules are each
  machine's, as Start at login's are. Reversible: add one to `conf`.
- [ ] **Floating now is one row per class, and leaves out what `conf`'s
  dialog rules cover by a copy of them in `floating.mjs` (`BUILT_IN`)**. A
  dialog Hyprland floats for having a parent still shows. The alternative
  is `conf` writing its list for the shell to read. Reversible: a copy
  out of step only offers a rule that changes nothing.
- [ ] **The title filled in for a window is anchored, `^…$`**, so the rule
  as filled floats only that exact title until it's trimmed. The
  alternative was the escaped title alone, found anywhere in a title.
  Reversible: one line, `literalTitle` in `floating.mjs`.

- [ ] **`tide-agent` is started by the shell, not a systemd unit** (SPEC.md
  §5.6): it lives as long as something can show its prompts, and talks to
  the shell over its stdin and stdout, like `tide-greetd`. The alternative
  is a user unit talking to the shell over `qs ipc`, which would need a
  second channel for passwords. Reversible: the protocol stays the same
  over any pipe.
- [ ] **`tide-agent` reads the keyring over a "plain" Secret Service
  session,** so secrets cross the session bus unencrypted between your own
  processes, as many Go clients do. The alternative is the `dh-ietf1024`
  transport libsecret prefers, which needs Diffie-Hellman and AES code
  here. Reversible inside `cmd/tide-agent/keyring.go`.
- [ ] **godbus v5.1.0, not v5.2.4,** for having no dependencies of its own
  (v5.2 needs `golang.org/x/sys`). Moving up is a `go get`.
- [ ] **`tide-agent` is on by default, and nm-applet autostarted only
  while it isn't running,** once a live session with `TIDE_AGENT=1` had checked SPEC.md
  §5.6's list. `TIDE_AGENT=0` turns it off, and listing nm-applet in
  `~/.config/tide/autostart` brings that back. Reversible: the default is
  `AgentData.enabled`, `tide-doctor`'s `net_agent` and `bin/tide`'s
  `shell_agent_on`.
- [ ] **Nothing is asked on the lock screen.** A request that needs typing
  while locked is declined and turns into a notification after unlock;
  saved secrets still answer. GNOME Shell prompts on its lock screen
  instead, which tide's lock, a process of its own, would need a second
  agent client for. Reversible: the shell's routing decides it.
- [ ] **PPPoE, mobile broadband, WireGuard keys and hidden networks are
  declined** with `NoSecrets`, for `nmcli --ask` or nm-connection-editor.
  Each is an addition to the helper's table, if one comes up.
- [ ] **A Bluetooth pairing is always a notification first.** The agent
  can't tell a pairing you started from one a device started, since
  blueman-manager brings its own agent. The alternative is asking the
  focus guard, as for `nmcli`. Reversible: `route` in
  `shell/lib/agent.mjs`.
- [ ] **A pairing while locked is rejected, and not offered after
  unlock**, since the device asks again. The alternative is to hold it
  for after unlock, which bluetoothd's 60 s rarely allows. Reversible:
  `missedOnDecline`.
- [ ] **The BlueZ PR stacks on #262**, since it needs the shell side,
  and not on #263.
- [ ] **The BlueZ pairing agent goes in the same helper, as its own step
  after the NetworkManager one,** rather than a second helper or nothing:
  blueman-manager brings its own agent while open, so it's for pairing a
  device starts. Reversible: it's a second registration the helper can
  drop.

- [ ] **The launcher leaves out a `Settings` entry that runs another
  desktop's settings app, by program name** (`launcher.mjs`'s
  `SETTINGS_APPS`), on top of honoring `OnlyShowIn` / `NotShowIn`. Every
  GNOME, Xfce, MATE, Cinnamon, LXQt, Budgie and COSMIC settings entry says
  `OnlyShowIn`; KDE's `kdesystemsettings.desktop` says `NotShowIn=KDE`,
  so it needs the list. The alternative is dropping `Settings` entries
  that name a desktop in `Categories` (`KDE`, `GNOME`, `X-XFCE-…`),
  minus the tools tide's pages open; that also drops tools like
  `dconf-editor` and needs an exception list, since `pavucontrol`,
  `nm-connection-editor` and `blueman-manager` carry those categories.
  Reversible by editing the list.

- [ ] **The Workspaces page edits lists as typed text, with no picker for
  home's apps**: an app is typed as its class or site. The alternative is a
  picker from the open windows or the desktop entries. It's an addition.

- [ ] **The lid's Lock and Do nothing hold logind's lid switch from a user
  unit, and `conf` locks.** The alternative is a logind drop-in
  (`HandleLidSwitch=lock`), which needs root for every change. Reversible
  by dropping `tide-lid-inhibit.service`. One action for battery and AC
  alike; per-power-source actions would be an addition.
- [ ] **The Power page sets no idle or battery thresholds.** The Idle page
  owns the timings, and UPower's critical action stays its own. Both
  are additions.

- [ ] **Clipboard history off keeps what's already kept,** until Clear
  history, and the picker still lists it. Off only stops new copies. The
  alternative is wiping as it's turned off. Reversible: one call to
  `tide clipboard wipe` in `ClipboardSettingsData.set`.
- [ ] **The Clipboard page's settings reach `tide clipboard store` through
  a generated `~/.config/hypr/tide-clipboard.conf`,** as the idle page's
  Suspend on AC reaches `tide idle-suspend`, rather than the unit's
  `--max-items` and a restart. The alternative is a drop-in for
  `tide-clipboard.service`, restarted on change. Reversible.

- [ ] **Start at login has a file of its own, `startup.json`
  (`commands`)**, not a `startup` key in `workspaces.json` beside `muted`.
  A bad workspaces file stops home's rules from applying, and a startup
  list has nothing to do with them; tide for macOS reads one more file either way.
  Reversible by moving the key before many machines have a local file.
- [ ] **A command at login is words, with no shell.** Quotes, backslashes
  and `$` are refused rather than read as `sh -c` would, so what the page
  shows is exactly what runs, and a script carries anything fancier. The
  alternative is running each through `sh -c`. Reversible: entries that
  pass today mean the same under `sh -c`.
- [ ] **What starts at login opens marked**, as any window you didn't ask
  for does (SPEC.md §14.1), so home's chip shows Calendar's and Chat's
  icons until you look at them. The alternative is a quiet grant in the
  focus guard that leaves a startup window unfocused and unmarked. It's
  one more grant option in `focus.lua`.
- [ ] **Start at login runs once a session, and never from the page.** A
  change waits for the next login; there's no Run now. The alternative is
  a Run now button, or running a command as it's added. Either is an
  addition.
- [ ] **Do not disturb's schedule turns your own toggle on and off at the
  window's edges**, rather than holding it on for the whole window. So the
  bell can end it early, and one you turned on yourself outlives the
  window. The alternative is a third source beside your toggle and
  presenter mode that the bell can't override. Reversible in
  `shell/lib/dnd.mjs`'s `scheduleStep`.
- [ ] **Critical alerts break through is one switch, for Do not disturb
  only.** Off holds even the battery warning; a screen share keeps its own
  rule. The alternative is a three-way choice (system only, every app's,
  none). It's an added value for `criticalsBreakThrough`.
- [ ] **The muted list lives on the Notifications page**, writing
  `workspaces.local.json` beside the switcher's and the center's mute
  actions, not on a Workspaces page. Muting is about being told; the key
  stays where tide for macOS reads it. Reversible by moving the rows.

- [ ] **A laptop's pointing stick and its touchpad's I2C nodes are
  touchpads** (SPEC.md §16): listed on the Touchpad page and given its
  settings, right-handed, so a ThinkPad's buttons above the touchpad aren't
  swapped with the mice. The alternatives were a Pointing stick page of its
  own, or asking udev, which calls the touchpad's `-mouse` node a mouse.
  It's `deviceKind` in `input.mjs` and `is_touchpad` in
  `hypr/tide/apply-input.sh`, kept in step by hand.
- [ ] **A short name's first word loses `.` `,` `:` `;` `!` `?` `|` `…` and
  dashes from its end, and a word with no letter or digit is passed over**
  (SPEC.md §6.5). That makes `ABC-123:` `ABC-123` and skips a lone `—`.
  The alternatives are a shorter list (only `:` `,` `|`), or also trimming
  brackets and quotes. Reversible: one regex in `workspacenames.mjs`.
- [ ] **The volume's % is held two digits wide, not `100%`** (SPEC.md
  §7.4), so the gap before the battery matches the others; at 100% the
  icons after it move over by a digit. The alternative is no held width
  at all, so they move at every 9%/10% crossing. Reversible: the
  TextMetrics text in `StatusIcons.qml`.
- [ ] **The mocks keep their hairline before the clocks**, which the live
  bar has never drawn; only the clocks' padding was tightened to match.
  Reversible: drop `<span class="sep">` before `.clocks` in the mocks.
- [ ] **Each connected Bluetooth audio device gets its own bar icon**
  (SPEC.md §7.4), so a headset and a speaker show two, each with its own
  battery on hover. The alternative is one icon while any is connected,
  its tooltip listing them all. BlueZ's catch-all `audio-card` is drawn as
  speakers (`audio-speakers-symbolic`), though earbuds that don't call
  themselves headphones land there too. Both live in `audioIcons` in
  `shell/lib/bluetooth.mjs`, so either is a small change.
- [ ] **Edge-drag zones: 4 px either side of the master/stack edge, and
  8 px outside a floating window** (SPEC.md §6.4, §6.6). Small enough that
  a click near an edge still reaches the app; Hyprland's default outside a
  floating window is 15 px. The alternatives are wider zones, or a tiled
  zone only on one side of the edge. Reversible: `resize_grab` in
  `layout.lua` and `extend_border_grab_area` in conf's `hyprland.lua`.
- [ ] **The picker on `Super+V` is its own overlay, not two more switcher
  tabs** (SPEC.md §8.4). The switcher goes somewhere; the picker copies
  something, and the switcher's `Tab` cycle stays at four. The
  alternative is Clipboard and Characters tabs in `LauncherWindow.qml`.
  It's reversible by moving the two tabs' rows into the switcher.
- [ ] **The Fill tab lists a 2FA code row for every login,** since
  `rbw list` can't say which have a TOTP secret, and asking `rbw get` for
  each would make the tab slow. Choosing one with none says so. The
  alternative is one `rbw get --raw` per login, cached. Reversible: one
  `printf` in `bin/tide-fill`'s `list`.
- [ ] **The Fill tab types, never pastes,** so a password never reaches
  the clipboard or its history. The cost is wtype's typing speed, and a
  site that blocks typed input. Reversible: `tide fill type` could
  `wl-copy` with the password-manager hint instead.
- [ ] **Fill is in the picker's Tab cycle,** after Characters, rather
  than only on `Super+Shift+V`. Its rows are names, never secrets.
  Reversible: TABS in `shell/lib/picker.mjs`.
- [ ] **Snippets are an object of name to text** in
  `~/.config/tide/snippets.json` and `.local.json`, as tide's other
  settings, with no settings page yet. The alternative is a list with
  tags. Reversible: `bin/tide-fill`'s `snippets`.
- [ ] **Enter in the picker pastes with Ctrl+Shift+V into a terminal,**
  by window class (`TERMINALS` in `shell/lib/picker.mjs`), and Ctrl+V
  anywhere else. A terminal missing from the list gets Ctrl+V, which
  its shell reads as a literal-next. kitty isn't on it, since conf's
  kitty.conf pastes on Ctrl+V and makes Ctrl+Shift+V a literal ^V. The
  alternative is a setting per class. Reversible: the list is one
  constant.
- [ ] **Clipboard history keeps the newest 100 entries**, each for a week,
  and survives logout, encrypted in tide's own store (SPEC.md §8.4). 100
  is a few days of copying and keeps old secrets around for less long. The
  alternatives are another cap, or wiping at logout. It's one flag in
  `tide-clipboard.service`.
- [ ] **`Shift+Delete` forgets one clipboard entry, and Clear clipboard
  history doesn't ask first.** `Shift+Delete` is how a browser's address
  bar forgets a suggestion, and leaves plain `Delete` to the search field.
  Clear is chosen by name in the launcher, and loses only copies. The
  alternative is a confirmation row, as power actions have.
- [ ] **The character list is Unicode 16.0, not 17.0.** An emoji font
  older than 17.0, as a long-term-support distro may ship, would draw 17.0's
  new emoji as boxes. Reversible by regenerating `shell/chars/chars.tsv` from 17.0.

- [ ] **Workspace names can't hold quotes, backslashes or control
  characters.** That's `workspacenames.mjs`'s `UNSAFE`, which the
  settings, the prompt's input and `tide launch --workspace` all refuse.
  It removes every quoting hazard on the way to Hyprland, Lua, JSON, the
  FIFO and sh at once. The alternative is escaping for each of those
  everywhere a name goes. It's reversible by widening the set, once each
  path escapes on its own.
- [ ] **The name prompt's first row is the typed name, when it's new.** So
  Enter on a new name makes it, and `↓` picks a matching workspace. The
  alternative, the best fuzzy match first as in the launcher, would turn
  `docs` into an existing `docs-review` on Enter. It's
  `workspacenames.mjs`'s `promptRows`.
- [ ] **`Super+Shift+Return` with no window focused does nothing**, and
  says why only in the shell's log. There's nothing to move, and the
  prompt would ask a question with no answer. The alternative is a
  notification saying so. It's `PromptData.askMove`.
- [ ] **Esc on `Super+Shift+Return`'s prompt leaves the window where it is**,
  where Esc on a new window's prompt closes the window (SPEC.md §6.5). A
  window you chose to move isn't new, so closing it would lose work.
  It's `PromptData.cancel`.
- [ ] **A click on the name prompt's backdrop does nothing.** The launcher
  closes on one, but here closing means Esc, which closes the window. It's
  one MouseArea in `NamePrompt.qml`.
- [ ] **A window asks for a name when it's first focused on a workspace
  that asks**, judged
  from `hyprctl clients -j` then, by its address, rather than as it opens. That
  covers a window the guard focuses as it opens and one it left waiting
  with one rule. It also means a window moved there before it was ever
  focused asks. It's `PromptData.qml`'s event handler.
- [ ] **A launch's prompt starts empty.** There's no window to take a short
  name from. The app's name would be the other choice. It's
  `NamePrompt.qml`'s `suggested`.
- [ ] **`tide launch` reads the focused workspace before granting focus**,
  to tell a launch from a workspace that asks, which asks for a name and
  grants nothing, from the rest. That's one `hyprctl` call, a few ms,
  before a key press can cancel the grant. Reading it after the grant
  would leave a grant behind for every such launch.

- [ ] **An `inApps` entry shaped like a host is a class and a site both,
  and starts nothing.** SPEC.md §6.5 kept `calendar.google.com` working
  as it did: `calendar.google.com` and `org.gnome.Calendar` look alike, so
  every host-shaped entry matches both ways (`workspacenames.mjs`'s
  `homeAppEntry` and `inAppPatterns`), and since which it is can't be
  told, it starts nothing at login. A web address (`https://…`) is the way
  to name a site that starts. The alternative is dropping host entries
  for web addresses only. Undoing it is those two functions and their
  tests.
- [ ] **Every bare-word `inApps` entry starts at login.** A word such as
  `thunderbird` or `google-calendar` is a program and a class both, so
  home starts it, unless it's running. A word that's only a class, with no
  program of that name, fails to start, and Start at login's notification
  names it; the fix is to write the class qualified, or drop it. The
  alternative is a separate key for what starts (`inApps` matching only,
  `startup` starting). Undoing it is `homeAppLaunches` in
  `workspacenames.mjs` and its call in `StartupData.qml`.
- [ ] **A launcher script's window class is read from its text.**
  `tide-grant --classes` finds `--app=URL` in a `#!` script on PATH and
  names Chrome's default-profile class for it, so `google-calendar`
  resolves to `chrome-calendar.google.com__-Default`; the shell widens
  that to the site, any profile. The alternative is a desktop entry per
  script with `StartupWMClass`. `scripts`' `setup-tide` now writes those
  for the app scripts, for the launcher, but key bindings and terminal
  commands still need the text read. Undoing it is
  `cmd/tide-grant/webapp.go`.
- [ ] **`runenv` is a wrapper wherever it lives**, by its name alone, and
  doesn't count as changing `PATH`, so `runenv google-chat` is looked up
  as `google-chat`. The alternative is matching only `~/scripts/runenv`,
  or treating it like `env PATH=…`, which would find no `--app` class.
  It's `wrapperName` in `cmd/tide-grant/main.go`.
- [ ] **Home's apps' windows that beat their rule are sent home after the
  apply that covers them**, each once, rather than placed by a grant as
  they open. A grant would give each focus at login, and a launcher
  script's window has no class to grant before its lookup. The
  alternative is a grant option that places a window without focusing
  it, in `focus.lua`. Undoing it is `WorkspacesData.qml`'s
  `rulesApplied` and `homeSweep` in `workspacenames.mjs`.
- [ ] **`tide web-app` uses `scripts`' `chrome` first**, then
  `google-chrome`, then `google-chrome-beta`, with no profile flags, as
  `google-calendar` does; no Chromium fallback. Adding one is a word in
  `bin/tide`'s `web_app`.
- [ ] **A standing name matches a workspace's ignoring case, preferring an
  exact match.** The bar puts the standing `re`'s place to a workspace made
  as `RE`. When both `re` and `Re` exist, `re` takes the place and `Re` is
  listed with the rest. The alternative is exact matching only. It's
  `workspaceOrder` in `workspaces.mjs`.
- [ ] **Numbered workspaces are listed after the named ones, by number.**
  A second monitor's workspace, or one made with `hyprctl dispatch
  workspace 3`, has to go somewhere until the multi-display redesign; the
  end of the bar keeps it from pushing the named ones along. It's
  `workspaceOrder` too.
- [ ] **`TIDE_WORKSPACE` is sanitized only in `tide-grant`.** SPEC.md §20
  put it in JS, but nothing in the shell needs it, so `bin/tide` asks
  `tide-grant --workspace-name`, which keeps Unicode letters and digits
  and NFC-normalizes with Go, tested in `cmd/tide-grant` and
  `bin/tide_test.sh`. A JS twin (`\p{L}\p{N}` with the `u` flag, and
  `normalize("NFC")`) is easy to add if the shell ever needs one.
- [ ] **A launch that can't read the focused workspace still starts the
  app**, with an empty `TIDE_WORKSPACE`, a stderr line and a notification.
  The alternative, refusing to launch, would turn a Hyprland hiccup into
  a key that does nothing. It's the `focused_workspace` branch of
  `bin/tide`'s `launch`.
- [ ] **Home's rename is undone by its ID.** The shell keeps home's ID from
  Hyprland's list and the create/destroy events, and a rename of that ID
  to anything else is renamed back. The alternative was the
  `renameworkspace` event's old name, which Hyprland doesn't send. It's
  `WorkspacesData.qml`.

- [ ] **The settings files are read and written synchronously.** The Idle,
  Mouse, Touchpad and Keyboard settings' `FileView`s use `blockAllReads` and
  `blockWrites`, so each change re-reads the file and writes it before
  returning, with no read or write in flight for a change to race. It costs
  a blocking read or write of a file under 1 KB on the shell's UI thread, on
  a settings click or a change to the file; a slow home directory (NFS, say)
  would stall the bar that long. The alternative was keeping the settings in
  memory and sequencing changes around `FileView`'s background reads and
  writes, which review kept finding races in (PR 151). It's
  `shell/SettingsFile.qml`, which every settings page's data uses.

- [ ] **A setting that can't be applied is retried every 30 s, for as long as
  it fails.** A failed write of `tide-idle.conf` or hypridle restart is one
  notification, then tried again on a timer with no limit. Outside a session
  that has hypridle's unit, `try-restart` does nothing and succeeds, so this
  costs nothing there. The input settings do the same, but outside a Hyprland
  running `conf`'s config their `hyprctl eval` fails, so the shell notifies
  once and runs it every 30 s for as long as it runs. The alternative is a few
  tries with a backoff, then giving up until the next change; it's the `retry`
  timer in `shell/IdleData.qml` and `shell/InputData.qml`.

- [ ] **A share's stream that arrives before the picker's choice counts as a
  screen.** The choice reaches `ShareData` when the write to
  `tide-share-picker` exits, and xdph makes its stream only after Chrome's
  Start call, several D-Bus round trips later, so the choice comes first in
  practice. If the stream ever came first, `nodesSeen` would count it as a
  screen and hold popups for the whole window share: safe, but quiet. Review
  found this as the third gap in the same pairing (PR 184), so it's a design
  call rather than a patch. The alternative is pairing either way round: a
  choice that arrives after exactly one unpaired node, within `PAIR_MS`,
  takes it. That's `chose` and `nodesSeen` in `shell/lib/share.mjs`.

- [ ] **A keyboard layout is typed as XKB's name, not picked from a list.**
  The Keyboard page has two text fields, Layout (`us`, or `us,de`) and Variant
  (`dvorak`, or empty), which take any XKB-shaped name and leave it to XKB to
  know it, so a name XKB doesn't have still reaches Hyprland (what it does
  then is a live-session check below). The alternative is a list read from
  xkeyboard-config's `evdev.lst`, which knows every name and its description,
  but needs a picker the panel hasn't got. Only the page's control would
  change; `input.json` holds the same names either way. It's `kind: "layout"`
  and `"variant"` in `shell/lib/input.mjs`.

- [ ] **`clocks.json` may be an object, its list under `clocks`, for the
  24 h and dedupe-local switches.** A bare list is still read as before,
  and the page keeps one a list until a switch is set. The alternative was
  a separate file for the switches, which would leave the list's format
  alone but split one page across two files. It's `parseClocksFile` in
  `shell/lib/clocks.mjs`.

- [ ] **12-hour time reads `4:30 PM`, and the greeter stays 24-hour.**
  The bar's, the popover's and the lock's clocks follow `hour24`; the
  greeter runs before anyone logs in, so it has no `clocks.json` to read.
  The alternatives were `4:30p` or `4:30 pm`, which are shorter on a full
  bar. It's `formatWall` in `shell/lib/clocks.mjs`.

- [ ] **The lock reads the clock files itself.** It keeps its last
  switches when a file is wrong, as the bar does. It can't run `tide-tz`,
  so it checks each zone's form only: a list naming a well-formed zone
  tzdata lacks gives the lock its switch while the bar refuses it. The
  alternative is the shell writing the switches it took to a file the
  lock reads, as the notification count is, so the two always agree.
  It's `lockClocks` in `shell/lib/clocks.mjs` and `loadClocks` in
  `shell/lock.qml`.

- [ ] **The Keyboard page lists every keyboard Hyprland lists.** That
  includes the power and sleep buttons, the video bus's keys and virtual
  keyboards, which have no layout worth setting. The alternative is leaving out names that
  look like buttons, which would hide a real keyboard named oddly. It's
  `connectedDevices` in `shell/lib/input.mjs`.

- [ ] **The system's time zone is on the Clocks page.** It's local's
  zone, which the page's list already marks, and it's typed as the list's
  zones are. The alternative was a page of its own, or a searchable list
  of `timedatectl list-timezones`, which the panel has no widget for. It's
  the time zone row in `shell/SettingsWindow.qml` and `setSystemZone` in
  `shell/ClockData.qml`.

- [ ] **A layout change resets every workspace's `mfact` and master
  count.** `tide_layout.reload()` gives each workspace the new values and
  keeps its mode, so a width set with Super+\ on one workspace is lost.
  The alternative is that only workspaces made after the change take them,
  which would leave the page's change invisible until then. It's
  `M.reload` in `hypr/tide/layout.lua`.

- [ ] **The shell doesn't reapply the layout settings as it starts.** Since
  a reload resets each workspace's `mfact` and master count, a shell start
  applies them only when `tide-layouts.lua` would change, trusting that
  layout.lua read the file as the config loaded. A shell that died with an
  apply still to retry leaves the change unapplied until the next one. The
  alternative is IdleData's record of the last apply. It's `load` in
  `shell/LayoutsData.qml`.

- [ ] **The page and the bar don't see options passed to `setup()`.**
  They assume layout.lua's defaults under `layouts.json`, so an override in
  `hyprland.lua`'s `setup()` call reaches the layout and nothing else. `conf`
  passes none, so its settings go in `layouts.json`. The alternative is
  having layout.lua tell the shell what's in effect, but Hyprland 0.56's
  `hyprctl eval` answers only "ok", and a file written from the compositor
  is one more writer. It's `effectiveLayouts` in `shell/lib/layouts.mjs`.

- [ ] **The layout keeps its own window order, so it can place a new
  window.** Hyprland 0.56.2's Lua layouts add a new window at the end of
  Hyprland's order and can't change it, so `lua:tide` keeps its own and
  makes each of Hyprland's swaps in it. A change that isn't one swap takes
  Hyprland's order. The alternative was moving a new window with
  `hl.dsp.window.move` from a `window.open` handler, which warps the
  pointer, or with `no_warps` focuses the window's monitor, so a window
  opening on the other monitor would take its focus. It's `follow` in
  `hypr/tide/layout.lua`.

- [ ] **A new window can go to four places.** The end of the stack (the
  default), its top, after the focused window, or in as the master, as
  river's `default-attach-mode` and dwm's attach patches offer. A window
  moved from another workspace, or tiled again after floating, counts as
  new. Dropping one is a line in `NEW_WINDOW_NAMES` in
  `shell/lib/layouts.mjs` and in layout.lua's `new_window_rules`.

- [ ] **The dim strength steps a point at a time, from none to 50%.**
  Hyprland takes 0 to 1, and the files do too, but past half an inactive
  window is hard to read, and a point is the smallest step you'd see.
  It's applied as the shell starts even unchanged, as the input settings
  are, rather than trusting Hyprland read the file at its config load. The
  alternative ranges and steps are `DIM_STEP` and `DIM_HI` in
  `shell/lib/appearance.mjs`.

- [ ] **The next keyboard layout is `Super+Alt+Space`.** GNOME's is
  `Super+Space`, which tide's launcher has; KDE's is `Meta+Alt+K`. It's
  one `hl.bind` in `conf`'s `hyprland.lua` and a row in §6.6.

- [ ] **The shell's wallpaper falls back to conf's images, and replaces
  swww under the Quickshell shell.** It shows the mode's own setting, then
  `$TIDE_WALLPAPER`, then `wallpaper-light.jpg` or `-dark.jpg`, then
  `wallpaper.jpg`, so a setup that had a wallpaper keeps it without a
  setting. `tide-shell` stops starting swww or swaybg when the Quickshell
  shell runs, rather than running both and leaving their order on the
  background layer to chance. One that can't be read or decoded is logged,
  not a notification, and the next is tried. The order is `wallpaperCandidates` in
  `shell/lib/appearance.mjs`, and the daemon choice the wallpaper block of
  `bin/tide-shell`.

- [ ] **The lock draws the wallpaper the shell records, and the greeter
  none.** The shell writes the path it draws to `tide-wallpaper` in the
  session's runtime directory, and the lock draws that, blurred, so the
  two can't disagree. The alternative was the lock reading
  `appearance.json` and working out light or dark itself. The greeter has
  no user's settings before login, so it keeps its gradient; a system
  wallpaper for it would be a greetd setting. It's `show` in
  `shell/WallpaperData.qml` and the wallpaper reader in `shell/lock.qml`.

- [ ] **A position per mode, and `wallpaperPosition` kept as both modes'**
  (2026-11-04, asked for): `lightWallpaperPosition` and
  `darkWallpaperPosition` place each picture, as they're different
  pictures. `wallpaperPosition`, which shipped the same day, is still
  taken where a mode sets none, so a file that has it keeps loading; the
  page only writes the per-mode ones. `stretch` joins the positions.
  `fill-top` and `fill-bottom` choose which edge of a tall picture stays;
  one wider than the monitor is trimmed equally at both sides in every
  fill, rather than `fill-top` keeping its left. `fit` fills its bars with
  `Theme.barBg`, since a wallpaper is a picture or a color, never both. The
  record gains the position as a second line, and a one-line record reads
  as `fill`. It's `wallpaperPosition`, `wallpaperFrame` and
  `wallpaperPlacement` in `shell/lib/appearance.mjs`.

- [ ] **The Appearance page's preview loads the picture at its own size.**
  It needs the file's pixel size, which Qt's Image reports only for a
  decode with no `sourceSize`: about 37 MB for a 3840×2400 picture, while
  the page shows. A decode at the preview's size would give only the
  aspect ratio, off by a pixel in the caption. Monitors of one size share
  a preview, and each size has one of its own, rather than every frame on
  one picture. It's `WallpaperPreview.qml`.

- [ ] **A monitor's place is one of Hyprland's automatic ones.** The
  Displays page offers automatic, right, left, above and below; an exact
  position is nwg-displays'. The alternative is a drag-to-arrange map,
  which the panel has no widget for. `outputs.json` would take an exact
  `"1920x0"` alongside. It's `POSITIONS` in `shell/lib/outputs.mjs`.

- [ ] **A monitor is named by its description, not its port.** So a
  monitor's scale follows it between docks and ports; two identical
  monitors with the same description would share their settings. The
  alternative is the port name (`DP-1`), which a dock can change. It's
  `outputsLua` in `shell/lib/outputs.mjs` and conf's `desc:` outputs.

- [ ] **Reset, and a scale of `auto` over IPC, clear only
  `outputs.local.json`'s settings for a monitor.** A scale or place from
  `outputs.json` still applies after them, since the panel writes only the
  `.local` files (§16.1). The Mouse and Touchpad pages' per-device Reset
  already works this way. The alternative is a local entry that masks the
  shared one (`"scale": null`, say), which every reader of the files would
  have to understand. It's `withoutMonitor` in `shell/lib/outputs.mjs` and
  `setDisplay` in `shell/SettingsWindow.qml`.

- [ ] **A clock is added by typing its zone ID, and labeled with its
  city.** The Clocks page takes `Asia/Kolkata` typed and labels it
  Kolkata, refusing what isn't a canonical ID. The alternatives are a list
  from `timedatectl list-timezones` to pick from, which needs a searchable
  picker the panel hasn't got, and a label of `abbr` or none. Only the
  page would change; `clocks.local.json` holds the same either way. It's
  `withClock` and `cityLabel` in `shell/lib/clocks.mjs`.

- [ ] **Keyboard's shortcuts list a binding turned off with
  `set_enabled(false)` as if it were on.** Hyprland 0.57.1's `hyprctl binds -j` lists every
  binding and has no enabled field, and `conf` turns none off. The
  alternative is reading the bindings through `hyprctl eval` from Lua,
  whose binding objects know `is_enabled()`, which needs `conf` to define
  a function that returns them. It's `parseBinds` in `shell/lib/keys.mjs`.

- [ ] **A mouse or touchpad is chosen by name with ‹ and ›, not from a
  list.** The Mouse and Touchpad pages step through every device of the kind
  and each one by name, in one row, as the − and + steppers do. The
  alternative is a list of the devices, which takes more of the page than
  two or three mice need. Only the page's control would change; the
  `devices` table holds the same either way. It's the chooser in
  `shell/SettingsWindow.qml`'s device column.

- [ ] **A wrong password doesn't shake the lock's field.** The mock had it
  shake once; tide-lock only clears it and shows the error under it. You
  insisted keystrokes never wait on an animation, and weren't sure about
  one after Enter. A shake after a failed check could be added back
  without touching keystroke feedback.

- [ ] **A launcher entry with no `StartupWMClass` grants named classes,
  not any app's window.** It grants its desktop ID and program (unless a
  wrapper), where it used to grant `*`. An app whose window class is
  neither now comes up unfocused and marked instead of focused; in
  exchange, an unrelated window that opens first no longer takes the
  focus. Reverting is one line in `grantIds`: return `["*"]` when the entry
  names no class.
- [ ] **A terminal command waits for its desktop-entry lookup.**
  `tide-grant` reads desktop entries before the command runs, about 4 ms
  over 300 entries, so a command costs about 7 ms where it cost 3. Done
  in the background, an already-running app could activate its window
  before its class was granted. The alternative is a cache of program to
  classes, invalidated when the applications directories change; it's
  `extendFromEntries` in `cmd/tide-grant/main.go`.
- [ ] **Entries running one program with different arguments grant
  nothing.** Each `libreoffice --writer`, `--calc` and plain `libreoffice`
  entry is its own app, so a key binding or terminal command running
  `libreoffice` grants only that name, and a Writer window whose class is
  `libreoffice-writer` may come up unfocused. Telling them apart by the
  command's arguments was tried, first in order and then by prefix, and
  review kept finding commands it misread (option values, field codes
  inside an argument, an argument only the shell could expand). The
  alternative is to bring that matching back; the launcher's own entries
  are unaffected, since it grants the entry it launches. It's the
  `slices.Equal` check in `desktopClasses`, `cmd/tide-grant/desktop.go`.
- [ ] **A marked window's icon stays in view past five windows.** SPEC.md
      §7.2 shows five icons then `+n`; when a ringed (urgent) window would
      be past the fifth, it takes a place ahead of unmarked windows, so the
      ring is never hidden in `+n`. The alternative is plain window order,
      leaving the workspace's amber fill as the only cue. It's one function,
      `icons` in `shell/lib/workspaces.mjs`.
- [ ] **A notification's marks stay when its popup times out.** SPEC.md
      §14.4 clears them when it's dismissed; an action invoked from it, a
      reply, or its app closing it counts as that too, but running out of time on
      screen doesn't, since nobody has looked yet. The alternative clears
      them on every close. It's `clearsMarks` in
      `shell/lib/notifications.mjs`.
- [ ] **Focusing one window an app-wide mark covered clears the whole
      mark.** SPEC.md §14.4 says the state clears when a marked window is
      focused; with Nautilus marked on two hidden workspaces, visiting one
      clears both. The alternative clears only the focused window, leaving
      the other workspace amber until visited too. It's the `focused` case
      of `updateMarks` in `shell/lib/workspaces.mjs`.
- [ ] **A history file that isn't valid JSON is replaced.** The shell warns
      and starts an empty history, which its next write saves over the
      damaged file; one it can't read at all (permissions) is left alone,
      and that shell's history isn't saved. The alternative keeps the
      damaged file aside as `notifications.json.bad` first. It's the
      `FileView` in `shell/HistoryData.qml`.
- [ ] **A system critical shows during a share.** SPEC.md §9 shows a
      critical on a monitor that isn't shared, else holds it with the bell
      flashing; for now a system sender's critical gets through a share as
      it does manual Do not disturb, wherever popups go, relying on the
      `no_screen_share` layer rule to black it out of the stream. The
      alternative holds every popup during a share. It's `quiet` in
      `shell/NotificationData.qml`. When the shared output isn't known
      (a share that couldn't be paired, or one restored from a token),
      hold it. On tidewm nothing blacks it out of the stream: tidewm has
      no `no_screen_share` (Hyprland and tidesway do).
- [ ] **Do not disturb lasts until the shell restarts.** It survives a
      config reload (`PersistentProperties` in `shell/NotificationData.qml`),
      but a new shell starts with it off, so it can't be left on by
      accident. The alternative saves it with the history in
      `notifications.json`.
- [ ] **A notification Do not disturb holds is expired at once.** It goes
      to the history and keeps its marks, but its app is told it expired,
      as when a popup times out. The alternative keeps it open until
      Do not disturb ends and shows it then. It's `holdForDnd` in
      `shell/NotificationData.qml`.
- [ ] **The shell puts back a color scheme set elsewhere.**
      `shell/AppearanceData.qml` owns the schedule (SPEC.md §15) and
      watches `color-scheme`: when something else sets it, the shell sets
      its own again at once. conf's theme daemon stops setting it in a tide
      session (mikelward/conf#386), and follows the shell through
      `appearance-hook` instead. The alternative was leaving another
      program's write in place until the shell's next change, which can be
      hours.
- [ ] **GTK 3 gets Adwaita and Adwaita-dark, not adw-gtk3.** SPEC.md §15
      names adw-gtk3, which no setup installs yet, so the shell sets what
      conf's theme script sets today. It's `schemeCommands` in
      `shell/lib/appearance.mjs`; switch it when M7's setup installs
      adw-gtk3.
- [ ] **A light/dark flip lasts until logout at the latest.** It's kept
      across a shell reload (`PersistentProperties`), not in a file, so
      logging back in starts on the schedule. The alternative is saving
      it in `$XDG_STATE_HOME/tide`.
- [ ] **The bar's status icons are the icon theme's symbolic icons, not
      Material Symbols.** SPEC.md §15 picked Material Symbols Rounded for
      the shell's glyphs, and now names symbolic icons instead: no distro
      setup installs that font yet, and a missing font shows the ligature
      names as text. Adwaita's symbolic
      icons are on every GTK desktop; `SymbolicIcon.qml` tints them with
      `QtQuick.Effects`, which Debian and Ubuntu package as
      `qml6-module-qtquick-effects`. Switching means installing the font and
      changing `SymbolicIcon.qml` and the names in `shell/lib/status.mjs`.
- [ ] **The clocks popover names each zone by the city in its zone ID.**
      The mock says "San Francisco" and "Local"; tzdata only knows
      `America/Los_Angeles`, so the popover says "Los Angeles", and local
      shows its own city (or "Local" when it has no zone ID). The
      alternative is an optional `city` field in `clocks.json`. It's
      `cityOf` in `shell/lib/popover.mjs`.
- [ ] **The popover always shows the next DST change, however far off.**
      Within two weeks it leads with "Clocks change soon.", as in the mock;
      otherwise with "Next clock change:". The calendar underlines the days
      the clocks change. The alternative is hiding the line until a change
      is near. It's `dstLead` and `SOON` in `shell/lib/popover.mjs`.
- [ ] **The battery popover always offers the power profiles.** They need
      power-profiles-daemon (or Fedora's tuned-ppd, which serves the same
      D-Bus API). Quickshell 0.3's `PowerProfiles` has no "available" flag,
      so without the daemon the rows still show and choosing one only logs
      a warning. The alternatives are hiding the rows when the D-Bus name
      has no owner, or having `setup` install the daemon. It's
      `shell/BatteryPopover.qml`.
- [ ] **The DST sentence names clocks by their bar labels.** SPEC.md §7.3's
      example says "London moves to GMT"; `dst.mjs` says "LON moves to GMT",
      since `clocks.json` has labels, not city names. A clock labeled `abbr`
      is named by its abbreviation before the change, and one with no label
      by the city in its zone ID (`Europe/London` gives London). The
      alternative is that city name for every clock. It's `clockName` in
      `shell/lib/dst.mjs`.
- [ ] **The DST sentence groups changes and describes one gap.** Review
      kept finding edge cases in the grouping (zones that move together,
      one instant on two calendar days, transitions a day apart), each now
      fixed and tested. The simpler alternative is a plain list of each
      clock's next change, with no gap sentence; it drops SPEC.md §7.3's
      "a week before" line, which is the point of the feature. It's
      `nextDstChange` and `dstMessage` in `shell/lib/dst.mjs`.
- [ ] **Monocle with nothing hidden shows `[M]`, not `[0]`.** SPEC.md §6.1
      says monocle shows the hidden count; with one window there's nothing
      hidden to count. It's `layoutSymbol` in `shell/lib/layouts.mjs`.
- [ ] **Input clears the unplug flag from hypridle, not the shell.**
      Taken on autopilot (maintainer, 2026-10-09). The first version of
      mikelward/tide#182 had the shell keep the time of the last input and
      `tide idle-suspend --unplugged` compare it with the flag's, and review
      found five edges in that comparison: a shell restart, a clock
      stepped back, and input around the check. Now the suspend listener
      in `conf` runs `tide idle-suspend --cancel` on resume, as SPEC.md
      §10's "any input clears it" reads, and nothing compares times. The
      cost is one line in `conf`'s `hypridle.conf`
      (mikelward/conf#414), which has to land first; going back is
      reverting both.
- [ ] **The share picker opens on the focused monitor, away from an
      ultrawide.** SPEC.md §12 named a default only for an ultrawide (the
      focused window). The alternatives were the focused window everywhere,
      or the first option. It's one branch of `preselect` in
      `shell/lib/sharepicker.mjs`.
- [ ] **The share picker gives up after 5 minutes.** `tide-share-picker`
      then closes the dialog and cancels, so a dialog no one answers
      doesn't hold xdph's request forever. The alternative was no limit.
      It's `TIDE_SHARE_PICKER_TIMEOUT`'s default.
- [ ] **With no tide shell, the share picker runs xdph's own.** So a plain
      Hyprland login sharing `conf`'s `xdph.conf` can still share, when
      `hyprland-share-picker` is installed. The alternative was to cancel.
      It's one branch in `bin/tide-share-picker`.
- [ ] **The greeter idles at the lock's default times, with no dim.**
      SPEC.md §11 said nothing about it; the screensaver at 5 minutes and
      the displays off at 5:30 are `idle.json`'s defaults. A dim would
      need the backlight, which the greeter user may not be allowed to
      set. The times are two constants in `shell/lib/greeter.mjs`, and a
      dim could be added beside them.
- [ ] **`Super+Z` minimizes, not `Super+Delete`.** `Super+Delete` is
  ambiguous with `Super+Backspace`, which closes the window: a Mac
  keyboard labels Backspace "delete". A mix-up would close what you meant
  to keep. It's one binding in `conf` and a line in SPEC.md §6.6, §6.7.
- [ ] **A minimized window lives on `special:minimized:NAME`**, NAME
  being the workspace it came from (SPEC.md §6.7). Hyprland then holds the
  state, so a restarted shell needs none. The alternative, one shared
  special workspace with the shell remembering where each came from, loses
  that on a restart. A rename with `hyprctl` strands them under the old
  name, since a special workspace can't be renamed. It's the name the
  minimize dispatch uses.
- [ ] **The tray grows with no limit**, one icon per minimized window, and
  orders them by last use, the latest nearest the corner. A cap with `+n`
  is the alternative if it ever runs long.
- [ ] **Icons on the bar stay ringed**, though every icon left is a marked
  window's, as part of the urgent styling that stays. Dropping the ring
  is one border in `Workspaces.qml`.
- [ ] **`minimized.png` and `narrow.png` keep their recorded options.**
  `minimized.png`'s bars still show every window's icon, since option E
  needs them; `narrow.png`'s chips lost their icons like the rest, and
  its title widths didn't change.
- [ ] **A browser's notification group mutes its newest entry's site**,
  not the browser, when that entry names one. Muting all of Chrome is
  rarely meant, and is one `muted` entry by hand. It's the header's
  action in `NotificationCenter.qml`.
- [ ] **Muted criticals don't pop up either.** System senders, whose
  criticals matter, can't be muted, so an app's critical (Chrome's
  `requireInteraction`, say) is as mutable as the rest. Letting them
  through is one condition in the popup filter.
- [ ] **Muting drops Hyprland's urgent flag too**, not only the guard's
  and notifications' marks, so a muted app's own activation doesn't flag
  it. Keeping it is one condition in `markedWindows`.
- [ ] **Turning Do not disturb or keep awake off while presenting ends
  presenter mode, and the other stays on, as yours** (SPEC.md §10). Both
  read on while presenting, so a toggle can only mean "off". The
  alternatives: put both back as they were before presenter mode, or
  leave presenter mode on and ignore the toggle. It's `dndSet` and
  `keepAwakeToggled` in `shell/lib/presenter.mjs`.
- [ ] **Super+S and Super+P show the OSD; a click on the bar doesn't.** The
  pointer is already on the icon that changed, and the key may be pressed
  with the bar on another monitor. Showing it for clicks too is one call
  in `KeepAwakeData.toggle` and `PresenterData.toggle`.
- [ ] **Under swaync, presenter mode is keep awake alone**, and its OSD
  says so. Driving swaync's own DND (`swaync-client --dnd-on`) would cover
  the transitional setup, at the cost of a second DND to keep in step until
  swaync retires. It's `NotificationData.enabled` in `PresenterData.qml`'s
  pill.
- [ ] **The Presenting pill is in the accent color, first on the right,**
  left of the privacy pills, so it reads as something you turned on, not a
  warning. Moving it is one anchor in `shell/Bar.qml`.

- **Each monitor's part of a workspace is a Hyprland workspace named
  `NAME@OUT`** (2026-11-01), `OUT` being its connector, with the main
  monitor's part keeping the plain name so one monitor works as before
  (SPEC.md §6.5). So a name can't hold `@`. The alternatives are a
  separator nobody types, or every part suffixed, home included, which
  changes conf's home rule. Reversible until parts exist on a live
  session.
- **A part is made on its monitor by a workspace rule** (2026-11-01):
  `hl.workspace_rule({ workspace = "name:PART", monitor = OUT })`, the
  main part's included,
  added before the part is first used, since Hyprland 0.56.2 makes a new
  named workspace on the focused monitor unless a rule binds it. A switch
  then shows each other monitor's part, the focused monitor's last. The
  rules pile up for the session, one per part ever used. The alternative
  is focusing each monitor before showing its part. Reversible:
  `span.rules` and its caller.
- **A window's monitor is noted the first time tide sees it**
  (2026-11-01), from the part it's in, and changed only by a move to
  another monitor on purpose (`span.moved`). A window first seen in a part
  whose monitor is gone isn't noted, and goes to the main monitor.
  Reversible: `span.note`.

## A tidesway session (SPEC.md §5.3)

tide's shell on tidesway, so the Appearance page's rounded corners reach
it (maintainer, 2026-11-14).

- [x] The session: `tide-tidesway.desktop`, `tide-session tidesway`, and
      `tide-tidewm --tidesway`, installed where a `tidesway` command is.
- [x] tidesway installs that command: tidewm's `-s` and `-c` over its
      sway (mikelward/tidesway#21).
- [x] Rounded corners there: the Appearance page shows the row on
      tidesway and writes `corner_radius`, in a file tidewm never reads,
      as tidewm fails on a line it doesn't know.
- [x] A border width changed on tidesway reaches only windows opened
      later, if tidesway's `default_border` is sway's: check on a real
      session, and have the shell run `border pixel N` on the open ones
      if so.
- [x] A dim strength set on tidewm and then unset on tidesway stays, from
      tidewm's own `tide-appearance.conf`, which the config both read
      still includes, until the next tidewm session writes it again.
- [x] `install/tide-setup` builds tidesway by default (with Hyprland and tidewm opt-in).
- [x] A login on a real machine: running as a daily driver.

## One default dim on both compositors (SPEC.md §6.2)

Hyprland's default dim is 0.12 (`hypr/hyprland.lua`, `appearance.mjs`'s
`DIM_STRENGTH`), but tidewm's is 0.07 (`tidewm/tide.conf`), so without an
Appearance setting the two dim differently. SPEC §6.2's reasons for 0.12
were lost on the way to tidewm.

- [ ] The maintainer picks the default again by eye, on both compositors.
- [ ] Both configs, the Appearance page's default and SPEC §6.2 use it.

## Logs that outlast what made them (AGENTS.md **Logs**)

Each process logs its start, its end and how, and its errors, where a
logout and a reboot leave them. Done: the greeter, both Hyprlands and
the session's keys (SPEC.md §5.4). Left:

- [ ] **`tide doctor` says when the journal doesn't outlast a reboot**:
  journald's `Storage=volatile`, or `auto` with no `/var/log/journal`.
- [ ] **Audit the rest**: each `Process` in the shell logs a start that
  fails and a nonzero exit (most do); scripts' session entry points
  (`sessionlib`); tidewm's own spawns, whose output reaches the journal
  through uwsm's unit already.

## Reasons in a bug report (SPEC.md §5.4)

- [x] **tidewm's and tidesway's focus guards say why**: a `tide why:`
  line on stderr for each window they focus or leave unfocused, and each
  grant they drop, as Hyprland's guard does, so `tide report-bug` has
  their reasons, not only what the shell saw (tidesway #58, tidewm #122).
- [ ] **Check on a real Hyprland** that the Lua `print` lines reach the
  journal through `debug:enable_stdout_logs`, and how many the pointer's
  focus changes write in a busy minute.

## "No keyboard" on the maintainer's machine (SPEC.md §10)

Found 2026-11-16 on a desktop with keyd and a KVM: udev tags the ERGO
K860 a mouse too, as Logitech's receiver gives each device both kinds of
reports, and after the KVM switches back it types a second or two before
HID++ adds its battery. `tide keyboards` now counts a mouse tagged a
keyboard and no longer asks the battery.

- [ ] **Stop watching batteries.** The lock and the greeter still run
  `udevadm monitor` on `power_supply`, and read the keyboards again on
  each battery change, though no battery decides a count now. Drop it
  from `LockKeyboards.qml`, `keyboardsCue` and the integration test's
  stand-in.
- [ ] **Bluetooth.** BlueZ makes a Bluetooth keyboard through uhid, under
  `/sys/devices/virtual/misc/uhid/`, but its input device still has the
  HID device as its parent, so "no hardware parent" doesn't drop it (a
  fixture in `bin/tide_test.sh` holds that). The K860 isn't in
  hid-logitech-hidpp's Bluetooth list, so it has hid-generic and no
  battery there. Check that BlueZ removes it when it disconnects; if it
  keeps the device, a Bluetooth keyboard switched off still counts.

## The greeter runs only what setup checked

- [ ] **`tide keyboards` by its full path at the greeter.**
  `LockKeyboards.qml` runs `tide keyboards` through the PATH, so at the
  greeter a `tide` earlier on the PATH, a link into someone's own build
  say, runs as the greeter, though setup checks only the PATH's
  directories. tide-msg had the same gap and now goes by the path
  tide-greeter names (`TIDE_GREETER_MSG`); `tide`, beside tide-greeter,
  should too, with `greeter_ready` checking it as it does tide-greetd.

## The session's splash (SPEC.md §5.3)

- [x] **A splash in tidewm's session too**, from its startup command.
- [ ] **Find why the shell took about a minute to start** on the first
  login after the greeter: the splash logs the time (`journalctl -t
  tide-splash`), and tide.service's journal says where it went.

## Boot splash (SPEC.md §5.3)

- [x] **`tide-setup --splash`**: a Plymouth theme of tide's logo and name,
  with a spinner, on black.
- [x] **Keep the splash's last frame until the greeter draws, GDM's
  way** (SPEC.md §5.3): greetd on VT 1, `plymouth-quit.service` kept from
  running, `plymouth deactivate` before greetd starts, `plymouth quit
  --retain-splash` once the greeter shows, and a plain quit at 20 s or
  when greetd fails. Left: checking it on a real boot (below), including
  that the boot lands on the greeter when the greeter fails, and how long
  greetd's cleared VT 1 shows before the greeter's first frame.
- [ ] **Check it on a real boot**: the disk unlock's layout row, a
  HiDPI screen (Plymouth scales the 1x images), and shutdown.

## Free-standing tide

tide should install without mikelward/scripts or mikelward/conf: `setup`
runs tide's installer, then its owner's extras, and `conf` layers its
owner's preferences over tide's defaults. Done: `deps.lock` holds the pins
(`install/pins`), `tide-shell` starts without conf's theme daemon,
tide ships its own Hyprland config (SPEC.md §6.8), which conf's loads, and
its installer, `install/tide-setup`, which scripts' setup-tide runs.
Next:

- **Fedora's and Arch's packages are unpinned.** Accept them with a
  minimum-version check, as `tide doctor` does for Quickshell, or build the
  pinned sources there too.
- **Later: packages.** An AUR PKGBUILD, a COPR and OBS for Debian and
  Ubuntu, from the releases (one per push to main). No prebuilt
  Quickshell or Hyprland: Quickshell is tied to the exact Qt it was built
  with, and Hyprland on Ubuntu needs GCC 16.

## Find a docked panel that's off

`lid_open`'s fallback, for a lid closed with no saved state (it predates
tide's `hypr/hyprland.lua`, or the state file couldn't be written), looks for an
internal panel that is off with `hl.get_monitors({ all = true })`.
Hyprland 0.56.2's `hl.get_monitors` ignores its argument and lists only
the monitors on (`hlGetMonitors` in `LuaBindingsQuery.cpp`), and
`hl.get_monitor` resolves only those too. With `HYPR_INTERNAL_OUTPUT`
set, the fallback now turns the named panel on when it isn't listed.
Without it, it never finds the panel and the lid opens to a dark panel.
The stub in `hypr/hyprland_test.lua` still lists monitors that are off under
`{ all = true }` for that case's test; `on_only` makes it list as 0.56.2
does, and should become the default once this is fixed.

## Hyprland from source in the installer

The installer builds Hyprland 0.57.1 from source where apt's is older
than 0.56.2, the oldest tide supports (Ubuntu 26.04 ships 0.53). Two follow-ups:

- **Debian 13.** The build needs GCC 16's libstdc++, libxkbcommon 1.11 and
  Lua 5.5; trixie has GCC 14 and older xkbcommon, so setup keeps apt's Hyprland
  there and says why. A newer toolchain from backports, or a container
  build, would cover it.
- **Retire it.** Once Debian and Ubuntu ship Hyprland 0.56.2 or later, the
  build no longer runs; delete it then, with `~/.local/opt/hyprland` and the links
  in `/usr/local/bin` on machines that built it.

## greetd in the installer

- [ ] **Take over Debian's display-manager selection, once tested on a real
      machine.** setup switches to greetd through systemd's
      `display-manager.service` alias alone, and leaves
      `/etc/X11/default-display-manager` as it is. On Debian and Ubuntu that
      file wins: every display manager package's postinst (gdm3, sddm,
      lightdm, and greetd from 0.10.3-6) re-points the alias at whatever the
      file names, on each install and upgrade, so the next upgrade of any of
      them quietly undoes the switch. And greetd from 0.10.3-6 asks which
      display manager to use when it's installed, and writes
      `/usr/sbin/greetd` into the file if it's picked; `--no-greeter` or a
      rollback then brings back GDM or SDDM while their units refuse to
      start, since the file names greetd. The fix: record the file beside
      the replaced unit, point it at greetd, and restore it with the unit.
      Raised in review of mikelward/scripts#288.
- [ ] **Then fall back on that file when systemd can't say.** When greetd is
      the display manager, the run starts by putting its config right, so a
      later step that ends the run can't leave it broken. If systemd can't
      say which display manager this is, that repair is skipped. Stopping the
      run instead would break `setup` in containers and chroots, where
      `systemctl` always fails; the selection file above is the second
      source to read. Also from review of mikelward/scripts#288.
- [ ] **Decide how greetd's profile sourcing is checked.** greetd starts
      every session, the greeter's included, as `/bin/sh -c '. /etc/profile;
      . $HOME/.profile; exec tide-greeter'` (`source_profile`, default
      true). So the greeter's real PATH comes from those files, not the fixed
      PATH setup checks, and a `~/.profile` in the greeter's home could change
      what runs. Two options. Set `source_profile = false`: this is global, so
      users' own sessions would stop getting their profile too, unless tide's
      session sources it. Or check the PATH the sourcing really produces, and
      require the greeter's `~/.profile` to be absent or root's alone. Open
      question from review of mikelward/scripts#288.
- [ ] **Read only the PAM files greetd's stacks reach.** The pass that
      collects includes by full path reads every file in `/etc/pam.d` and the
      vendor directory. So a symlink loop in an unrelated file fails
      `find -L`, and setup refuses greetd though greetd never reads it.
      Unreadable files are already skipped. The fix that ends the class:
      drop the directory-wide pass, and have the stack walker resolve each
      include as it reaches it. Raised in review of mikelward/scripts#288.
- [ ] **Bound greetd's start limits and restart delays, or decide not to.**
      setup requires `Restart=always`, but accepts any start limit, restart
      delay or timeout. A root-owned unit with `StartLimitBurst=1` over a
      year would never restart greetd. Open question: bound these, or leave
      the timing to root. Raised in review of mikelward/scripts#288.
- [ ] **Read root-run programs as root.** setup reads the programs greetd's
      unit and `pam_exec` run as the user running setup. So one only root
      can read, mode 0700 say, fails the check, though systemd and PAM run
      it as root just fine. Read those with sudo instead. Raised in review of
      mikelward/scripts#288.

## Transitional shell (M2)

`tide.service` runs `bin/tide-shell`, not `qs -c tide`,
because the Quickshell shell can't be built or tested in the sandbox and the
MVP comes first. The bar and tray watcher are the Quickshell shell's
(`qs -c tide`) when it's installed, else waybar's; swaync (notifications)
is run by `conf`'s theme daemon, as waybar is when that's the bar, or by
`tide-shell` itself without `conf`; plus the
first polkit agent found and swww for the wallpaper (swaybg where swww isn't
packaged). It also runs
`conf`'s `apply-input.sh` once, since Hyprland's config starts nothing but
`uwsm finalize` in this session.

- Replace it piece by piece as M3 (bar, launcher) and M4 (notifications)
  land: each Quickshell owner joins the shell's ready check, and its old
  owner leaves `tide-shell`.
- Until then the polkit agent isn't part of the ready check, the shell's
  agent included, and the tray and notifications look like today's, not
  the mocks.
- The polkit agent is restarted on its own, with backoff, rather than
  failing the unit (SPEC.md §5.2's M2 note). The Quickshell agent has to
  keep that: another desktop's agent can hold the session first, and the
  bar mustn't restart over it.
- Ready is checked once, at start. After that the shell watches only the
  theme daemon, which restarts waybar and swaync at each light/dark
  boundary. For that moment the notification and tray names are unowned,
  and an app launched then doesn't wait for them. Failing the unit on
  their loss would restart the whole shell at every theme change instead.
  It goes away with the Quickshell owners, which change theme without a
  restart (SPEC.md §5.4).
- The shell's polkit agent (`shell/PolkitData.qml`, `shell/PolkitPrompt.qml`,
  `shell/lib/polkit.mjs`) is in, opt-in with `TIDE_POLKIT=1`, and
  `tide-shell` then starts no other. Only parsed with `qmlformat`, and made
  in CI's integration test with no polkitd to register with. Still to do:
  - Try it on a real session: `pkexec true` typed in a terminal gets the
    prompt with the keyboard; `sleep 5; pkexec true`, with your hands off
    the keyboard, gets the **Authenticate** notification, which opens it;
    closing the notification says no; a wrong password, then the right
    one; Cancel and Escape; GNOME Software or another app's Unlock click,
    which takes the notification path (Lua sees no clicks).
  - Check that `hyprctl repl` answers `true` or `false` for
    `tide_focus.prompt_may_focus()` (Hyprland 0.56's source says it does;
    `tide prompt-focus` relies on it).
  - Check the backoff live: with hyprpolkitagent started by hand first,
    the shell logs a refusal and takes over once it's stopped.
  - The requester half of SPEC.md §14.1: `tide prompt-focus --requester-pid PID`
    (and `tide-msg --prompt-may-focus --requester-pid PID` / `focus.lua`'s
    `prompt_may_focus(pid)`) now checks that the last input went to the focused
    window within 2 s and the requester descends from it. Quickshell 0.3.2 still
    keeps polkit's `details` dict from the agent ("nothing seems to use them",
    `src/services/polkit/listener.hpp`), where polkitd puts the requesting
    process's pid; once upstream exposes it, `shell/PolkitData.qml` can pass
    `--requester-pid`.
  - Join the ready check, then make it the default and drop the opt-in and
    `tide-shell`'s agent search.
  - A mock for the prompt (`docs/mocks/`), which it's drawn without; it
    follows the launcher's card.
- A polkit prompt from an agent window (the M2 agents) takes focus only
  after a key press (the keyboard half of SPEC.md §14.1); after a click it
  waits for `Super+Tab`.
- The Quickshell bar marks the windows the focus guard leaves waiting
  (`tide-attention`, in `shell/MarkData.qml`), and it's now the bar
  wherever Quickshell is installed. The guard shows a Hyprland notification
  for each only until the bar first calls `set_order`, so under
  `TIDE_BAR=waybar`, which can't mark them, it still does. Drop
  `notify` once waybar goes.
- The theme daemon restarts swaync at each light/dark boundary (and waybar,
  when it's the bar); the Quickshell bar changes theme in place.
- A Chrome that starts while nothing owns `org.freedesktop.Notifications`
  (that restart, or swaync down) draws its own popups until it restarts.
  They float now (SPEC.md §6.4). Retiring swaync (M4) narrows the gap.

## Bar (M3)

The Quickshell bar replaces waybar piece by piece (SPEC.md §7), each piece
tested where it can be without a live session.

- **Let the first click on another bar icon open it** (SPEC.md §7.1).
  With a popover open, that click only ends its `xdg_popup` grab, since
  Hyprland never adds the layer-shell bar to the grab. A `HyprlandFocusGrab`
  around the popover and every bar was tried, but a popover needs
  `grabFocus` to take input at all, and the two grabs can't both hold the
  seat. Options: a Quickshell change so a popup without `grabFocus` is
  `Qt::Popup` rather than `Qt::ToolTip`; a Hyprland change adding a layer
  parent to the popup grab; or a full-screen transparent layer catching
  the press.
- **Test the popovers' input with the pointer** (mikelward/tide#254).
  `shell/integration_test.sh` types with wtype but has no pointer, so
  nothing checks that a popover's rows take hover and clicks; a static
  check in `barhit_test.mjs` only guards `grabFocus`. Headless sway can
  move and press its cursor (`swaymsg seat - cursor set X Y`, `cursor
  press button1`): click a bar icon, then a row whose action is a stand-in
  command (the network popover's "Network settings…" runs `tide launch`),
  and expect it to run.

- The integration test (`shell/integration_test.sh`) stops the shell once it
  has taken in the stand-in Hyprland's answers and events and the output of
  its own commands (`tide-tz`, stand-ins for `tide-sysmon`, `hyprctl`,
  `gsettings` and `nmcli`). So an error the shell reports later, from a timer, a file
  read or a monitor's line (`gsettings monitor`, `nmcli monitor`, whose
  stand-ins report nothing), isn't caught. Keeping it
  running a few seconds more would catch some, at that cost on every run,
  and as a timed wait. Kept as it is for now.
- The integration test's `tide-sysmon` probe names no sensors, so the system
  monitor's sensor and throttle reads aren't covered. Covering them needs
  a fake `/sys` the shell reads through (the probe names real paths today),
  and a way to wait for the shell's background reads of it.
- Keep awake (SPEC.md §10) is the bar toggle, and it also holds while the
  mic is live: an app's capture stream with an active PipeWire link from a
  microphone (`shell/MicData.qml`, `shell/lib/mic.mjs`), the same signal
  the orange mic indicator (§7.4) will use. Meters don't count: a stream
  marked `media.category` Monitor or Manager, or `stream.monitor`
  (pavucontrol's, through pipewire-pulse). On a live session, check that a Meet call holds it, and
  that pavucontrol's level meters don't.
- `Super+S` toggles keep awake and `Super+P` presenter mode (SPEC.md
  §10), through `qs -c tide ipc call keepawake toggle` and `presenter
  toggle`, each with an OSD; presenter mode's pill is
  `shell/PresenterPill.qml`, its state `shell/PresenterData.qml` and
  `shell/lib/presenter.mjs`. CI calls both over IPC with the shell as the
  notification server. On a live session, check the keys, the OSD, the
  pill on every monitor, and that hypridle stays off while presenting.
- The orange mic pill (§7.4) is `shell/MicPill.qml`, left of the tray
  beside the Sharing pill, shown while `MicData.live`; a click lists each
  app recording, and a click on one mutes or unmutes its recording
  (`shell/MicPopover.qml`, `captureRows` in `shell/lib/mic.mjs`). Only
  parsed with `qmlformat`: on a live session, check that a Meet call shows
  it and its mute works.
  On a live session, check that hypridle honors the bar's inhibitor,
  including while a fullscreen window covers the bar.
- The launcher (SPEC.md §8) is `shell/LauncherWindow.qml`: fuzzy search
  over desktop entries and their actions (`shell/lib/fuzzy.mjs`,
  `shell/lib/launcher.mjs`), run through `tide launch`. It answers
  Hyprland's `tide:launcher` global shortcut and
  `qs -c tide ipc call launcher toggle`. CI opens it in Quickshell,
  types a query and runs the app it names (`shell/integration_test.sh`).
  Still to do:
  - Point `conf`'s `Super+Space` at `global, tide:launcher` instead of
    fuzzel, once it's been tried live.
  - Show a launcher script's key hint (`Super+M` beside Google Meet), as
    the quick actions show theirs, read from `conf`'s binds. `scripts`'
    `setup-tide` gives the scripts their entries, names and icons; on a
    live session, check that Gmail is listed with its site icon and its
    window takes focus.
  - Quick actions: screenshots, the session actions, Do not disturb (while
    the shell serves notifications), keep awake and reload are in, with
    their keys shown. A blocked power action
    keeps the launcher open and asks, naming what blocks it, as the
    session menu does. Dark style is in too: it flips light and dark
    until the schedule's next change (§15). Settings opens the settings
    panel (below).
  - Frecency is in: the empty query lists the apps you run most and most
    recently first, and a query puts them first among equal matches; kept in
    `$XDG_STATE_HOME/tide/launcher.json`.
  - Sections are in, with `Tab` and `Shift+Tab` stepping through them.
  - `Ctrl+Enter` is in: the focus guard takes the app's first window to
    the first empty workspace as it opens (`tide launch --new-workspace`).
    On a live session, check that the window doesn't flash on the
    workspace you were on before it moves, and that the launcher's unmap
    doesn't refocus the window you were in after the move.
  - "Screenshot window" records Hyprland's focused window's address as the
    launcher opens, then looks it up with `hyprctl clients -j` as the
    screenshot runs and passes its `stableId` to `screenshot --window-id`,
    which captures it with `grim -T`, its own contents even under a popup.
    A Hyprland reporting no `stableId` gets `--geometry` instead. On a live
    session, check it takes the window you were in, and that `grim -T`
    accepts the `stableId` Hyprland reports.
  - "Screenshot screen" records the focused monitor's name as the launcher
    opens and passes it to `screenshot --output`, so a focus change while
    it closes can't move the capture to another display. On a live session
    with two monitors, check it takes the one the launcher was on.
  - On a live session, check that typing reaches it with the pointer over
    a window (§14.2), and that an app it starts takes focus.
  - Accentless matching and word starts in every script. Qt's JavaScript
    has no Unicode property escapes, so `fuzzy.mjs` spells out its classes
    by hand. They fold Latin, Greek and Cyrillic accents, but miss some
    punctuation, such as the Arabic comma and Armenian and Hebrew marks,
    so a letter after one gets no word-start bonus. The fix is to generate
    exact tables from Node's Unicode data, the way `palette.mjs` is
    generated, and have `make test` check they're current.
    A name in decomposed form (`e` then U+0301) also ranks below the same
    name precomposed (`é`), in Node as in Qt: the combining mark counts as
    a word break, and as a skipped letter between matches. Scoring should
    pass over marks while keeping their positions for highlighting.
    Deferred: other things come first.
- The system monitor (SPEC.md §7.4) is built but unchecked on a live
  session: the CPU % against `top`, the sensor picked on an Intel and an
  AMD machine, and the throttling line under load.
- The system monitor reads every CPU package's throttle counter and
  sensor; on a live multi-socket machine, check both packages are found
  and that the bar follows the hotter one.
- The bar shows local's clock alone, and the other zones on hover
  (SPEC.md §7.3). On a live session, check the hover line follows a
  scroll, and stays away while the clocks popover is open.

- Clock logic is in `shell/lib/clocks.mjs`: the `.local` list rule, hiding
  the local zone, day offsets and labels, tested with `node --test`.
- Workspace logic is in `shell/lib/workspaces.mjs`: the four states, icons
  up to five then `+n`, urgency from Hyprland and from notification marks
  (§14.4), the maximized/fullscreen glyph and scroll steps. Marks are kept
  as events arrive (`updateMarks`), since what a notification marked
  depends on what was on screen when it came; the QML feeds it Hyprland's
  and the notification daemon's events.
- Reconsider, once the bar is in daily use, whether a replaced
  notification should mark its workspace again after a focus cleared it.
  Today it does: Chat in Chrome replaces one conversation's notification
  with each new message, and a reply to a conversation already looked at
  is news. If that turns out noisy, keep a focused notification cleared
  until it's dismissed. Agreed with the maintainer; it's the `notified`
  and `focused` cases of `updateMarks` in `shell/lib/workspaces.mjs`.
- The tzdata reader is `cmd/tide-tz`, and `shell/lib/tzdata.mjs` turns
  its output into the clocks' lookups and the time of the next re-run.
- The bar itself is `shell/*.qml` (`qs -c tide`): one panel per
  monitor with the workspaces and clocks. It has only been parsed with
  `qmlformat`, not run, since Quickshell can't run in the sandbox. Next:
  - Try it on a real session, beside waybar.
  - `Super+Tab` and `Super+Home` both run the focus guard's
    `focus_attention()`, on trial: keep whichever sticks in daily use and
    free the other. It steps through the guard's waiting windows and the
    shell's notification marks while Super is held (§14.3). On a live
    session, check that conf's release binding on Super fires after
    Super+Tab, and that a window focused by stepping doesn't lose its mark
    on the bar.
  - `updateMarks` is fed the focus guard's events (`shell/MarkData.qml`,
    via `markEvent`), Hyprland's urgent flag and `urgent` events, and
    notifications' events while the shell is the notification server
    (`TIDE_NOTIFICATIONS=1`). On a live session, check:
    - that the Lua side's addresses match Quickshell's
      (`normalizeAddress` takes either form);
    - which window classes the apps in use give, against the desktop
      entry or app name their notifications send (`sameApp`). Chrome's
      `--app` windows are the known gap (§14.4).
  - The layout symbol is `shell/LayoutSymbol.qml`, from
    `shell/lib/layouts.mjs`. On a live session, check that a Hyprland
    config reload resets `layout.lua`'s modes, as `LayoutData.qml` assumes
    when it forgets them on `configreloaded`.
  - Right-click a workspace for the layout menu (§7.2): not wanted yet, so
    decide whether to keep it before building it. If it stays, choose
    between switching to the workspace before the menu opens and adding a
    workspace argument to `layout.lua`'s `layoutmsg`. A plain `layoutmsg`
    also doesn't announce the new mode today.
  - A bad clocks file is a notification naming the file and line
    (§16.1), and a zone in it that doesn't load one naming the file and
    entry, at most once per distinct error while the shell runs
    (`shell/lib/report.mjs`, through `notify-send`; one undelivered at
    login is retried). On a live session,
    check that one arrives, and that a reload with the same error is quiet.
  - `Theme.qml` reads its light and dark colors from `theme/palette.json`,
    which `make palette` turns into `shell/lib/palette.mjs` (`make test`
    fails when that's stale, or when the palette and the mocks'
    `common.css` disagree). The light/dark schedule is the shell's
    (`shell/AppearanceData.qml`, from `appearance.json`): it sets
    `color-scheme` and `gtk-theme` for apps. On a live session, check a
    flip from the launcher, the switch at a boundary, and one after a
    suspend across it. Next for §15: generate GTK's, Qt's and Hyprland's
    colors from the same file (M7), and have conf's theme daemon leave the
    color scheme to tide in a tide session.
  - Status icons (§7.4): `shell/StatusIcons.qml` has volume (scroll by 5%)
    and battery (red below 15%), from `shell/lib/status.mjs`, and the
    session menu (`shell/SessionMenu.qml`, from `shell/lib/session.mjs`).
    On a live session, check that a blocked suspend lists its inhibitors.
    The battery popover (`shell/BatteryPopover.qml`) has the time left and
    the power profile. The volume popover (`shell/VolumePopover.qml`, from
    `shell/lib/audio.mjs`) picks the output and input and sets each app's
    level. Bluetooth (`shell/BluetoothPopover.qml`, from
    `shell/lib/bluetooth.mjs`) shows on or off and the devices, and connects
    paired devices; pairing opens blueman-manager. Its bar icon is one glyph,
    faint while off, with an icon beside it for each connected audio
    device; on a live session, check those icons and their battery tooltip.
    The network icon and popover (`shell/NetworkPopover.qml`, from
    `shell/lib/network.mjs`) use Quickshell 0.3's `Quickshell.Networking`
    (NetworkManager): wired, Wi-Fi strength, no route or offline; Wi-Fi on
    and off, connecting with a password asked for in place, and
    nm-connection-editor for the rest. Wi-Fi scanning is shared across
    monitors' popovers, in `shell/NetworkData.qml`. VPNs (§7.4), which
    `Quickshell.Networking` 0.3 doesn't list, come from `nmcli`
    (`shell/lib/vpn.mjs`): a lock on the network icon while one is up,
    faint while it connects, and a row each in the popover that brings it
    up or down. They're read again on each `nmcli monitor` line, when a
    popover opens, and every minute. On a live session, check that the
    lock follows a VPN brought up from elsewhere without the minute's
    wait, and that one needing a password asks through the polkit or
    nm-applet secret agent.
    Wired devices get rows of their own above Wi-Fi (§7.4), from
    Quickshell's `WiredDevice`: connected with the link speed, connecting,
    or unplugged, a click to connect or disconnect, and a row per saved
    profile when there are two or more, the active one from the same
    `nmcli` list. On a live session, check: unplugging and replugging a
    cable, a USB or dock adapter appearing as a second device, switching
    between two profiles, and the bar icon while a cable is in but
    nothing is up on it.
  - The tray (`shell/Tray.qml`, from `shell/lib/tray.mjs`) shows apps'
    StatusNotifierItems, hiding passive ones as waybar did: a left or
    right click opens the menu (§7.4), which `shell/TrayMenu.qml` draws,
    and a middle click activates.
    With it the Quickshell bar replaced waybar in `tide-shell`.
    Try it live: an app's menu, with its submenus and checkboxes, and an
    app that registers before the bar.
  - The clocks popover (§7.3) is `shell/ClocksPopover.qml`, from
    `shell/lib/popover.mjs` and `shell/lib/dst.mjs`. Scrolling over the
    clocks scrubs them (`scrubbed` in `shell/lib/clocks.mjs`).

## Settings panel (SPEC.md §16)

`shell/SettingsWindow.qml`, from the launcher's Settings action or
`qs -c tide ipc call settings toggle`, with its pages in
`shell/lib/settings.mjs`. CI opens it and opens the Network page's app
from the keyboard (`shell/integration_test.sh`).

- **Find by Wi-Fi.** The city picker's Find (SPEC.md §16) goes by IP
  address. GeoClue, or Location Services on the Mac, could place it by
  Wi-Fi instead, to within a city where a VPN would mislead it.
- In: Idle (below), Sound (the devices, as the volume popover lists them,
  and `pavucontrol`), Network (`nm-connection-editor`) and Bluetooth
  (`blueman-manager`).
- Idle steps each of SPEC.md §10's times along a ladder of durations
  (`shell/lib/idle.mjs`), and switches Suspend on AC, writing
  `idle.local.json`; `shell/IdleData.qml` writes
  `~/.config/hypr/tide-idle.conf` and restarts hypridle, and Suspend on AC
  to `tide-idle-suspend.conf` beside it, which `tide idle-suspend` reads.
  CI checks the shell writes the default timings and restarts hypridle at
  startup, then three settings over IPC, Suspend on AC among them. Still
  to do:
  - On a live session, check a change restarts hypridle with the new
    times, and that Fedora's hypridle is 0.1.7 or later for `source`
    (Ubuntu 26.04 has 0.1.7).
- Mouse, Touchpad and Keyboard (`shell/lib/input.mjs`,
  `shell/InputData.qml`) write `~/.config/hypr/tide-input.lua` and run
  `hyprctl eval 'conf_input.reload()'`, which `conf`'s `hyprland.lua`
  defines (its PR "Apply tide's Mouse, Touchpad and Keyboard settings").
  CI checks the shell writes no settings at startup, then five set over
  IPC, a keyboard layout and a receiver's own speed and key repeat among
  them, applying each, and lists the devices. Still to do:
  - On a live session, check `Super+Alt+Space` switches every keyboard to
    the next layout, and on the lock screen too.
  - On a live session, check that one keyboard chosen by name takes its
    own layout while another keeps every keyboard's, and that a settings
    change leaves each keyboard on the layout it was switched to.
  - On a live session, check a change reaches a mouse and a touchpad at
    once, and survives `hyprctl reload`; that one mouse chosen by name
    takes its own speed while another keeps every mouse's, and that Reset
    gives it back; that a layout typed on the
    Keyboard page takes at once, and what a name XKB doesn't know does;
    and that the text field takes the keyboard and gives it back on Enter,
    on Escape, and on a click on a button or blank space, which also puts
    back a name typed but not set.
- Clocks (`shell/lib/clocks.mjs`, `shell/ClockData.qml`) adds, moves,
  relabels and takes out the bar's clocks, writing `clocks.local.json`, and
  has the bar look them up at once. CI checks three changes over IPC on a
  hand-edited list, and a zone refused. Still to do:
  - On a live session, check the switches change the bar and the popover
    at once, and that a 12-hour bar still fits beside the title.
  - On a live session, check the page's fields take the keyboard and give
    it back as the Keyboard page's do, and that the bar changes at once.
  - On a live session, check setting the time zone asks for a password
    once, moves the bar's local clock at once, and that a cancel shows on
    the page.
- Keys (`shell/lib/keys.mjs`, `shell/KeysData.qml`) lists `hyprctl
  binds -j` as the shell starts and as the page shows. CI checks the shell
  lists them. Still to do:
  - On a live session, check the listing parses as 0.57.1 gives it, and
    that a binding added to `hyprland.local.lua` shows after a reload.
- Layouts (`shell/lib/layouts.mjs`, `shell/LayoutsData.qml`,
  `hypr/tide/layout.lua`) sets where ultrawide begins, each monitor shape's
  starting mode, each mode's `mfact` and master count, and a lone window's
  widths, and where a new window goes, writing
  `~/.config/hypr/tide-layouts.lua` and running `hyprctl eval
  'tide_layout.reload()'`. CI checks the startup write and apply, and
  three settings over IPC on a hand edit. Still to do:
  - On a live session, check a change re-lays the active workspace at
    once, and that `tide_layout.reload()` answers `hyprctl eval` with a
    bad file's error.
  - On a live session, check each place a new window goes, and that
    Alt+Tab and Super+Shift+J and K still move the window they
    should once a new window has gone somewhere other than the end.
- Appearance (`shell/lib/appearance.mjs`, `shell/AppearanceData.qml`)
  sets the mode, the light and dark times, the location and the inactive
  dim's strength, writing `appearance.local.json`, and switches light or
  dark until the next change. The dim goes to
  `~/.config/hypr/tide-appearance.lua`, applied with `hyprctl eval
  'conf_appearance.reload()'`. CI checks three settings over IPC on a hand
  edit, the dim's write and apply, and sunrise and sunset refused without
  a longitude. Still to do:
  - On a live session, check the lock shows the wallpaper blurred, that
    its text reads on a light picture, and that a switch to dark while
    locked changes it.
  - On a live session, check the wallpaper fills each monitor, follows a
    switch to dark at once, and sits under every window and layer.
  - On a live session, check a mode or a time changes the theme at once,
    and that the location fields take and give back the keyboard.
  - On a live session, check a dim step shows at once on an inactive
    window, and that a `dim_strength` in `hyprland.local.lua` holds.
- Displays (`shell/lib/outputs.mjs`, `shell/OutputsData.qml`) sets each
  monitor's scale and place by its description, writing
  `~/.config/hypr/tide-outputs.lua` and running `hyprctl eval
  conf_outputs.reload()`, which `conf`'s `hyprland.lua` defines
  (mikelward/conf#409). CI checks the startup write and apply, a scale and
  a place over IPC on a hand edit, and a reset. Still to do:
  - On a live session, check a scale and a place take at once, that a
    closed lid's panel stays off, and what Hyprland does with a scale that
    doesn't divide the screen.

- Start at login (`shell/lib/startup.mjs`, `shell/StartupData.qml`) lists
  the commands the shell runs once a session through `tide launch
  --background --unless-running`, writing `startup.local.json`. Still to
  do:
  - On a live session, check `google-calendar` and `google-chat` at login
    open on home, unfocused, and that a shell restart runs neither again.
  - Tell a Chrome `--app` window that's already open from a command that
    would open another (`--unless-running` sees only processes), say by
    the site's window being on Hyprland's client list.
- Notifications (`shell/lib/dnd.mjs`, `shell/NotificationSettingsData.qml`)
  sets Do not disturb's schedule and whether criticals break through,
  writing `notifications.local.json`, and lists and edits `muted`. Still
  to do:
  - On a live session, check a window's start and end flip the bell, that
    the bell ends one early, and that a shell restarted in a window has it
    on.

- Clipboard (`shell/lib/clipboard.mjs`, `shell/ClipboardSettingsData.qml`)
  turns the history on or off and sets its cap, writing
  `clipboard.local.json` and `~/.config/hypr/tide-clipboard.conf`, and
  clears it. Still to do:
  - On a live session, check a copy with history off isn't kept, and that
    a smaller cap trims the picker's list at the next copy.

- Power (`shell/lib/power.mjs`, `shell/PowerData.qml`) shows the battery,
  sets the power profile through power-profiles-daemon, and sets what
  closing the lid does, writing `power.local.json` and
  `~/.config/hypr/tide-power.lua` and starting or stopping
  `tide-lid-inhibit.service`. `conf`'s `hyprland.lua` locks for Lock. Still
  to do:
  - On a live session, check polkit lets `tide-lid-inhibit.service`, a
    user unit outside the session, take `handle-lid-switch`, and that Lock
    locks without suspending and Do nothing leaves the machine up.

- Workspaces (`shell/lib/workspacepage.mjs`, `WorkspacesData.qml`) adds,
  moves and takes out the standing workspaces, home's apps and the name
  patterns, writing `workspaces.local.json`; `muted` is the Notifications
  page's. Still to do:
  - On a live session, check that moving a workspace first makes it home
    at once, on the bar and in `conf`'s rules.

## Notifications (M4)

SPEC.md §9. So far the shell has the server and the popups. They're
opt-in, with `TIDE_NOTIFICATIONS=1`, until swaync retires: Quickshell
claims `org.freedesktop.Notifications` whenever the name is free, and it's
free for a moment each time the theme daemon restarts swaync, so an
always-on server would take it over by accident. `shell/NotificationData.qml`
holds the queue, and
`shell/NotificationPopups.qml` draws it on the focused monitor, from
`shell/lib/notifications.mjs`. A click grants focus to the sender's app
(`tide grant`) before invoking the action. CI's integration test runs the
server headless: it takes a notification and a critical one, keeps both in
the history, and draws their popups with every icon loaded (SPEC.md §20).
Nothing has run in a live session. Still to do:

- Try it on a real session: stop swaync, set `TIDE_NOTIFICATIONS=1` in
  the user manager's environment (README), restart the shell, and check Chrome's notifications, a reply,
  and that a click brings up the right window.
- When a click's app sends no activation and opens no window within 10 s,
  and you haven't moved on, the focus guard brings up its most recently
  focused window, switching workspace (`grant_or_recent` in
  `hypr/tide/focus.lua`, through `tide grant`). On a live session, check it
  with an app that doesn't activate on a click, and that Chrome's own
  activation still wins.
- A Chrome notification goes to its site's `--app` window when one is
  open: the server advertises `x-kde-origin-name`, and `targetApp` in
  `shell/lib/notifications.mjs` matches the site to the window's class for
  marks, clicks and the center (§14.4). Checked against Chromium's source,
  not a live Chrome. On a live session, check a Chat and a Meet
  notification each mark and bring up their own `--app` window, that the
  popup and the center show the site, and that a tab's notification still
  marks the ordinary Chrome windows.
- Bring up the right one of several ordinary Chrome windows (a tab's
  notification). Chrome already handles it given an xdg-activation token:
  it listens for the server's `ActivationToken` signal and activates with
  it (`OnActivationToken` in Chromium's
  `notification_platform_bridge_linux.cc`). Quickshell 0.3.1 declares that
  signal but never sends it, and has no xdg-activation client to get a
  token from the compositor. So it's an upstream Quickshell change: get a
  token for the click's serial and emit `ActivationToken` before
  `ActionInvoked`. Then check the focus guard focuses Chrome's activation
  under the click's grant rather than just marking it.
- A Chrome extension whose context message looks like a host
  (`chat.google.com`) is taken for that site, and routes to its `--app`
  window. Chrome puts the site and an extension's context message in the
  same hint, with nothing to tell them apart. Rare enough to leave for now;
  the fix needs a way to know which one Chrome sent.
- A packaged Chrome (Flatpak) prefixes its `--app` window classes with
  its desktop ID (`com.google.Chrome.chrome-chat.google.com__-Default`,
  `CHROME_WEB_APP_DESKTOP_ID_PREFIX`), which the site match doesn't
  allow for, so its notifications go to Chrome as before. Rare; allow the
  prefix if a packaged Chrome is ever used.
- A site with an internationalized domain (`öbb.at`) comes in the hint as
  Unicode, while its `--app` class has the Punycode host
  (`chrome-xn--bb-eka.at__-Default`), so it doesn't match and goes to
  Chrome as before. Rare; convert the host to ASCII if one is ever used.
- History: the center (`shell/NotificationCenter.qml`), the bell, and
  `notifications.json` (`shell/HistoryData.qml`, `shell/lib/history.mjs`)
  are in, behind the same opt-in; only parsed with `qmlformat`.
  `Super+Shift+N` in `conf` opens it (swaync's panel while the call
  fails). Persistence is in: a popup that times out leaves its notification
  resting, live on the server, until the center lets its entry go
  (`rest`, `unkept` in `shell/lib/notifications.mjs`). On a live session,
  check a timed-out Chrome notification's entry still opens its page, and
  that clearing the center releases it.
- A click on a center entry does what its popup's click does while its
  notification is live (shown or held), and otherwise brings up its app's
  most recent window (`tide focus`, `focus_recent` in
  `hypr/tide/focus.lua`). On a live
  session, check both, and that the center closes after.
- Do not disturb: manual DND is in (the center's tile, the bell's
  middle-click, and `qs -c tide ipc call notifications dnd`), with
  only system senders' criticals getting through (`passesDnd` in
  `shell/lib/notifications.mjs`); only parsed with `qmlformat`. Popups
  are also held while a share is live (`shell/ShareData.qml`,
  `shell/lib/share.mjs`: an `xdph-streaming-*` node with an active link
  out of it), with the center's "held while you were sharing" banner.
  Do not disturb is a launcher quick action too. A window share holds
  nothing: the share picker's choice is paired with the stream that
  follows it (§12, `nodesSeen` in `shell/lib/share.mjs`). The Sharing
  pill (`shell/SharingPill.qml`) opens a popover naming each share and
  the app reading it (`shareRows`). Still to do: showing a critical on a
  monitor that isn't shared. On a live session, check that Chrome's
  consumer link reads as active, that a window share from Meet lets popups
  through, and that the pill's popover names it and Chrome.
- ~~Retire swaync: the shell owns the name, joins the ready check, and
  `tide-shell` stops starting it; drop the opt-in.~~ Done: with the
  Quickshell bar, `tide-shell` exports `TIDE_NOTIFICATIONS=1` and serves
  notifications itself by default (with `TIDE_NOTIFICATIONS=0` as an
  opt-out back to swaync).

## OSD (M4)

SPEC.md §9's OSD is `shell/Osd.qml`, from `shell/OsdData.qml` and
`shell/lib/osd.mjs`: a change to the default output's volume or mute, or the
default input's mute, from any source, and the backlight when the keys in
`conf` change it through `tide brightness STEP` and the shell's `osd`
`IpcHandler`. Only parsed with `qmlformat`. Still to do:

- Try it on a real session: the volume and brightness keys, the bar's
  scroll and the volume popover should each show it, and switching
  outputs or hypridle dimming shouldn't.

## Lock (M5)

SPEC.md §10's lock is `tide-lock`: `shell/lock.qml` and
`shell/LockSurface.qml`, with the face it shares with the greeter
(`shell/LockFace.qml`), from `shell/lib/lock.mjs`, run by
`tide-lock.service` (`qs -p .../tide/lock.qml`) with PAM service
`tide-lock`. It has the password face (the short hostname, the time and
date, the user, the field and PAM's messages) and the screensaver face, which
an idle lock opens on (`tide idle-lock`). CI runs it in Quickshell under
headless sway: it loads, turns down a wrong password through PAM, and
unlocks on the right one (`shell/integration_test.sh`). Nothing has run it on
Hyprland yet. Still to do:

- Try it on a real session: `make install`, `sudo make install-session`
  (for `/etc/pam.d/tide-lock`), then `systemctl --user start
  tide-lock.service`. A right password unlocks; a wrong one clears the
  field and says so; every key shows at once. `tide doctor` first: it
  names a missing unit, `lock.qml` or PAM file, and a last lock that
  failed.
- `conf` locks the tide session with tide-lock (mikelward/conf#384,
  #385): hypridle's `lock_cmd` starts `tide-lock.service`, its 5-minute
  listener runs `tide idle-lock`, `Super+L` runs `loginctl lock-session`,
  and `misc:allow_session_lock_restore` is on. hyprlock stays for a
  plain Hyprland login, and as tide-lock's fallback (SPEC.md §10). On a
  real session, check all three paths reach tide-lock, and before sleep
  too.
- [ ] **The idle fallback's sleep doesn't wait for the lock.** swayidle's
      `before-sleep` starts `tide-lock.service` and returns once systemd
      has forked it (`Type=simple`), so a suspend can freeze the lock
      before it covers the screen; hypridle waits for the lock on
      Hyprland, through its default `inhibit_sleep` (SPEC.md §10). Have the hook wait for the session lock,
      tide-lock's or its fallback's, before it returns (Codex on #439).
- On a real session, check the lock's fallback (SPEC.md §10): with `qs`
  hidden from the user manager's `PATH`, Super+L locks with hyprlock at
  once, and the notification waits under it; `kill -SEGV` on a live
  tide-lock five times inside 10 s ends with hyprlock holding the lock; an
  unlock and a logout start no hyprlock. Only stubs and `systemd-analyze
  verify` have tested it.
- On a real session, check the screensaver: an idle lock opens on it, the
  first pointer report doesn't wake it but a move does, and the first key
  lands in the field.
- On a real session, check the notification count: a notification that
  arrives while locked bumps it, and opening the center after unlocking
  clears it. It follows the history file the bar rewrites atomically, so
  this also checks that the file watch survives the rename.
- On a real session, check Suspend, Restart and Shut down from the lock,
  and that an inhibitor's name shows instead of the action going through.
- On a real session, check the layout badge: it names the main keyboard's
  layout, follows a switch, and what it shows after a YubiKey's code (which
  may make the YubiKey Hyprland's main keyboard) and after unplugging an
  external keyboard while locked.
- Skip the lock inside a Chrome Remote Desktop session. Kept for when
  tide runs in one; not built yet because the signal is unsafe as it
  stands. `lock-screensaver` checks `CHROME_REMOTE_DESKTOP_SESSION=1` in
  its own environment, but `tide-lock.service` reads the systemd user
  manager's, which a remote session and the local one share. A remote
  session that exports it there would stop the local screen locking, so
  the check has to be per session (logind's session type, or the
  variable in the session that raised `Lock`), and it must fail toward
  locking.
- Crash it on purpose and walk the three ways out (§10).
- `tide idle-suspend` is hypridle's 30-minute step in `conf`: it suspends
  on battery only, and on AC leaves the flag for unplugging while idle,
  which `shell/UnplugSuspend.qml` acts on (§10, `shell/lib/unplug.mjs`),
  and the step's `on-resume` clears (mikelward/conf#414). UPower is on the
  system bus, which the integration test doesn't fake, so the switch to battery
  is only driven in node. On a real session, check that unplugging after
  the 30 minutes suspends, and that unplugging after coming back to the
  machine doesn't. Three edges are left:
  - Input, or plugging back in, in the moment between `--unplugged`
    reading the power and logind suspending still suspends. Logind takes
    no "unless there's input" condition, so no design removes it. For a
    replug, the shell could stop the check when the power returns to AC,
    which narrows the moment but can't stop a suspend logind has begun.
    (Codex on mikelward/tide#182.)
  - A hypridle restarted after the flag was left, by the shell applying
    new Idle timings or by a crash, has no step to resume, so input
    doesn't clear the flag and a later unplug suspends. Open question:
    have the shell clear the flag when it restarts hypridle, or leave it.
  - Input in the moment the step runs can leave the flag behind.
    hypridle starts `on-timeout` and `on-resume` without waiting for
    either (`spawn` in hypridle 0.1.8's `Hypridle.cpp`), so `--cancel`
    can finish before the step has written the flag, and a later unplug
    suspends. hypridle always starts the step first, so a lock that both
    take as their first act would order them, in practice if not by
    guarantee. (Codex on mikelward/tide#182.)
- Keep Hyprland's own notifications off the lock. One showed on the lock
  screen (maintainer, 2026-10-08). tide's popups can't show there: once the
  lock client has locked, Hyprland 0.56.2 draws no layer except one with
  the `above_lock` rule, and tide sets none. But it draws its own
  notifications after the lock surface, on the focused monitor
  (`renderMonitor` in `src/render/Renderer.cpp`), with no setting to keep
  them off it. They come from:
  - tide's Lua: the focus guard's "… is waiting", shown only when no shell
    has given it an order (`hypr/tide/focus.lua`), and a bad layout setting
    (`hypr/tide/layout.lua`);
  - Hyprland itself: a runtime error in tide's Lua, and monitor warnings
    when a screen comes back, such as a mode or scale it couldn't set, or
    overlapping monitors. `misc:disable_scale_notification` turns off only
    the scale one.

  Open question: which one it was. Its text decides the fix. Keeping the
  guard's off the lock needs the guard to know the session is locked, which
  Lua can't see today. Hyprland's own need an upstream change: drawing them
  under the lock, or a setting to.

## Login (M5)

SPEC.md §11's greeter is `tide-greeter`: Hyprland with
`greeter/hyprland.lua`, running `shell/greeter.qml` on the lock's face
(`shell/LockFace.qml`), logging in through greetd. `make install-session`
installs it under `$(PREFIX)`, with a greetd config template. CI loads it in
Quickshell under headless sway and logs in on a stand-in greetd
(`shell/integration_test.sh`); nothing has run it under greetd or Hyprland yet.
`setup --greeter` makes greetd the display manager (mikelward/scripts#288):
it installs greetd and the template, gives the greeter user a home, builds
Hyprland and Quickshell under `/opt` where the greeter user can run them,
and adds the keyring to greetd's PAM stack. It switches only when everything
greetd and the greeter run is root's alone, and `--no-greeter` switches
back. The checks it doesn't make yet are in `scripts`' TODO.md, under
*greetd in setup-tide*. Still to do:

- Try it on a real machine:
  - every monitor gets the face, and the keyboard goes to one of them;
  - the badge reads the system layout;
  - a wrong password, then the right one, logs in to tide;
  - Plasma and Shell from the session chip;
  - Restart and Shut down;
  - the last user and session preselected at the next boot;
  - Ctrl+Alt+F2 to a text console.
- A user `getent` doesn't list (LDAP without enumeration) can't log in:
  "Other user" lists only `getent passwd`'s accounts. Typing a user name
  into the field isn't built.
- The mock's "last signed in yesterday" line under the user isn't built.
- The greeter talks to greetd through `tide-greetd` (SPEC.md §11), in
  place of Quickshell's `Greetd` and its cancel race
  (quickshell-mirror/quickshell#1266). CI logs in through it on the
  stand-in greetd. On a real machine, check a wrong password, then the
  right one at once, logs in, with no "session is not ready".
- On a real machine, check the greeter's idle (SPEC.md §11): the
  screensaver after 5 minutes, the displays off at 5 minutes 30 seconds,
  and a key, a move and a click each turn them back on.
- On a real machine, check the greeter's look (SPEC.md §11): with
  `/var/lib/tide/look/<you>/` made by setup and a session logged in once,
  the greeter shows your wallpaper, light by day and dark at night, and
  the lock's face is light by day too. Only the unit tests and the
  integration test's `look.json` check have run it.

- [ ] **Keep a last-login line off the lock and the greeter** (SPEC.md
  §11: nothing under the user's name). The faces draw none of their own
  any more, but PAM's `pam_lastlog` or `pam_lastlog2`, in the stack
  greetd or the lock runs, may still pass "Last login: …" through as an
  info message under the field. Check whether either does; if so, either
  stop showing PAM info messages that only report the last login, or have
  `setup` leave that module out of greetd's stack (mikelward/scripts).
  Keep the greeter remembering the last user it picked (`last.json`),
  which is a different thing.

## Screen sharing (M6)

The picker (SPEC.md §12) is `bin/tide-share-picker` and
`shell/SharePicker.qml`, with its logic in `shell/lib/sharepicker.mjs`.
The integration test answers it with a window from Right and Enter; the
thumbnails and xdph itself are unchecked. Still to do:

- `conf`'s `xdph.conf` runs the picker through its own `share-picker.sh`,
  which falls back to xdph's picker where tide isn't installed, and keeps
  the `tide-share-picker` layer out of screen shares
  (mikelward/conf#415). xdph reads it as it starts.
- On a real session, share from Meet in Chrome: a window and a whole
  screen, then a second request within 10 s,
  which should open on the first choice. Count the prompts one share
  makes, and check whether Chrome asks for a restore token.

## The rest of `tide doctor`

M2's `tide doctor` (`bin/tide-doctor`) checks units, D-Bus
owners and the activation files that could start a rival for them,
duplicate and rival daemons, the portal config, Hyprland's config errors,
autostart entries, and a second bar on any monitor. Still to do:

- **Activatable services on a live session.** Check that doctor says
  nothing about them after `setup`, and that unmasking
  `swaync.service` gets it named, with the package and the mask to restore.

- **Bars by a better signal than geometry.** Where tide's bar (layer
  `tide-bar`) is on a monitor, the check now also reports space reserved
  beyond its height, which catches a narrow bar or a dock that reserves
  space. A bar that reserves none, narrower than half the monitor, still
  goes unseen; `hyprctl layers` has no anchors to say more. On a live
  session, check that the bar's reservation matches its height at each
  scale, so a lone tide bar reports nothing.

## Network and Bluetooth agents (SPEC.md §5.6)

`tide-agent` is NetworkManager's secret agent, in place of nm-applet,
which autostart runs only while the shell's agent doesn't (waybar), and
BlueZ's pairing agent. What's left:

- [ ] **Run §5.6's live check** in a session with the agent on: a Wi-Fi
  key typed in the popover with no second dialog, a VPN password and a
  one-time code, Esc on each, a request while locked turning into a
  notification after, and a clean `tide doctor`. Until then everything
  here is tested against stand-ins only.
- [ ] **nm-applet's fallback is decided once, at login.** `tide
  autostart-allowed` skips nm-applet when the shell's agent says
  `starting` or `waiting`; if `tide-agent` then fails to register
  (`agent.go`'s `reconcile`), or gives up after its restart backoff,
  nm-applet stays skipped all session and nothing asks for passwords.
  The fix is to make the fallback event-driven: whenever the shell's
  agent settles at anything but `registered` or `standing-aside`
  (`missing`, `unregistered`, `off`, or the helper given up), the shell
  starts nm-applet's autostart unit itself (`systemctl --user start` of
  its `app-nm\x2dapplet@autostart.service`), and login-time autostart
  just defers to that. Waybar, with no shell to decide, keeps the
  plain login-time start. `tide network-agent` stays the one decision
  doctor and autostart read. Deferred by the maintainer, who rarely
  uses a VPN.

## Grants for terminal commands

Every shell in `conf` runs `tide-grant` (SPEC.md §14.3) before a
command, mesh included since mikelward/conf#398. Nothing has run it in a
live session yet.

## Grants through desktop entries

The focus guard matches a grant against the window class alone (SPEC.md
§14.3), so a grant lists every class the app's window may have. The
launcher grants each entry its `StartupWMClass`, desktop ID and
program at once (`grantIds` in `shell/lib/launcher.mjs`, repeated `--app`).
Key bindings (`tide launch COMMAND`) and terminal commands (`tide-grant`)
grant the program the command runs, past wrappers, and the desktop ID and
`StartupWMClass` of each entry whose `Exec` runs it
(`cmd/tide-grant/desktop.go`). On a live session, check which apps in use
come up unfocused because their window class is none of those.

- `xdg-open` and `gio open`, from a key binding or the terminal, grant
  the default app for the target's type (`openerClasses` in
  `cmd/tide-grant/opener.go`). On a live session, check a URL and a file
  each bring up their app focused, with the browser already running.

## Screenshot region on a frozen screen

Deferred until after the MVP, which needs only "Screenshot window" and
"Screenshot screen" (both done). SPEC.md §13's region mode takes one `grim`
capture of the output as the overlay opens, shows it frozen while you drag,
and crops that same capture to the region. Until then, `Shift+Print` and
"Screenshot region" pick a live region with `slurp`.

- Open question: what the `screenshot` script crops the capture with. §13
  puts the crop, and the mapping through the output's scale and transform,
  in the script, where its tests can reach them, but nothing tide installs
  today can crop an image. Pick the tool, and assess its cost, packaging
  and failure mode, when this is built.
- The shell's part is the overlay: the frozen image, the drag and handles,
  `Enter` or a double-click to confirm, `Space` for window picking, `Esc`
  to cancel, and the 0/3/5 s timer.

## Fullscreen on open, under the focus guard

Deferred: it needs a Hyprland patch, and the MVP comes first.

- The guard's catch-all `no_initial_focus` rule makes Hyprland 0.56 skip a
  fullscreen request made as a window opens (`Window.cpp`: the initial
  fullscreen is applied only when `!m_noInitialFocus`).
- The guard can't re-apply it: Lua's window object has no field for
  `m_wantsInitialFullscreen`, and `fullscreen_client` stays 0 because the
  request was never applied.
- Until then, a window that opens fullscreen (a game, a video player
  started with `--fullscreen`) comes up tiled; `Super+Shift+X` makes it
  fullscreen.
- Plan: expose the request as a window field (a few lines in
  `LuaWindow.cpp`), next to the pointer-button event (§14.3); the guard
  then re-applies it when it focuses the window.

## Drag to resize a tiled window

Dragging the master/stack edge works now, with no key held (SPEC.md §6.6),
through `drag_press` / `drag_release` in `layout.lua` and a 16 ms
`hl.timer` while a drag is on. Tested only against the `hl` stub.

- On a real session, check: dragging the master/stack edge in tile, and
  either side of threecol's centered master; a click 5 px or more from the
  edge still focuses and clicks the window; a click on a floating window,
  popover or notification over the edge still reaches it; the drag ends
  when the button comes up with `Shift` or `Super` pressed meanwhile; a
  click on a bar popover (the clocks, say) over the edge reaches it.
- Also check that the press finds the edge from the windows as they are:
  after moving a workspace to another monitor, with a group's tabs on the
  master, and on a workspace whose last tiled window has just closed,
  where a press on the old edge reaches the app.
- The split follows the pointer live during a drag, through the timer,
  as confirmed (2026-10-31). That reverses the earlier call against
  polling the cursor: the timer runs only during a drag, and the press it
  starts from is taken, so Hyprland's own drag never starts to fight it.
  What's left on the hot path is a Lua call on every plain left click.
- Still wanted: a small upstream patch passing a tiled resize's delta and
  corner to an optional Lua `resize` callback
  (`CLuaTiledAlgorithm::resizeTarget` in
  `src/config/lua/layout/LuaLayoutProvider.cpp` drops it, on 0.56.2 and on
  main). With it, `Super`+right-drag on a tile resizes too, and the timer
  goes. Pick it up on the Hyprland upgrade PR that brings the patch in.
- No resize cursor on the tiled edge: Hyprland 0.56.2's Lua can't set one,
  and its own comes only from `resize_on_border`.
- [ ] Resize within a stack by dragging (asked 2026-11-15, not the
  priority). Rows within a stack are equal, so they have no edge to drag.
  Per-window weights in `geometry.lua` would add one, and the same on
  tidewm, tidesway and KDE Plasma.
- [ ] One standard for drag to resize on every platform and compositor
  (SPEC.md §6.6, asked 2026-11-15): a window's shadow is its drag zone, on
  each edge that isn't at the display's edge and has something to resize.
  - tidewm, tidesway, KDE Plasma (tide-kde's decoration): done.
  - Hyprland: floating windows done. Tiles aren't: with `follow_mouse`,
    moving onto the focused tile's shadow focuses the neighbor first, and
    tide's Lua sees no pointer motion to hold focus as tidewm does. So a
    tile edge drags from 4 px either side only. Fix it, how not yet
    decided; low priority while Hyprland's future is open, and not at the
    cost of diverging from the other compositors.
  - tide for Chrome and tide for macOS: not looked at yet.

## Double-click the bar to maximize

- Double-clicking the window title in the middle of the bar (SPEC.md §7.1)
  toggles maximize on the window it names, like a title bar:
  `Title.barWindow` and `Dispatch.toggleMaximize`, wired in
  `shell/WindowTitle.qml`. Only the focused monitor shows a title, so
  that's always the focused window. Only parsed with `qmlformat`; on a
  real session, check it, and that other monitors' bars stay blank.
- `Super`+middle-click does the same from the keyboard and mouse (SPEC.md
  §6.6, in `conf`'s `hyprland.lua`).
- Rejected: title bars from the `hyprbars` plugin. A plugin is rebuilt against
  every Hyprland upgrade (SPEC.md §3.1).

## Named workspaces and the switcher (M8, M9)

SPEC.md §6.5, §6.6, §7, §8 and §14 replace the nine numbered workspaces
with named ones and fold the launcher into a tabbed switcher.

Built, tested against stubs and fixtures only (no live Hyprland here):
the bar by name, with the standing workspaces (`standing`, home first)
always listed; home's rename undone; `workspaces.json` loaded and checked,
and `tide-workspaces.lua` written for `conf`; `tide launch --workspace` and
`TIDE_WORKSPACE`; `tide workspace`; the name prompt, with `namePatterns`,
for a new window on home, a launch from home, the launcher's Ctrl+Enter
Super+Return (`qs -c tide ipc call prompt go`) and Super+Shift+Return
(`... prompt move`), bound in conf; the
workspace keys in conf; Alt+Tab's previous master; the switcher, its four
tabs, and Super+A's Attention tab in place of the attention cycle. To check on a live session: home exists
from the first frame and survives a config reload; a standing workspace is
made by clicking it on the bar; a rename of home is undone; with home's
"New windows ask for a workspace" on, the prompt opens for a window you
open on home and for one first focused there, not for a dialog, and Enter,
Esc and an existing name do what SPEC.md §6.5 says; a launch from home
asks first, and Esc launches nothing; with it off, as by default, neither
asks; each
switcher key opens its tab, Tab moves between them, Enter on a window
or workspace goes there.

- **A workspace spans every monitor** (SPEC.md §6.5, decided
  2026-11-01). **Built**, tested against stubs only: the model
  (`hypr/tide/span.lua`); `conf`'s keys switching every monitor's part
  together, `conf_workspaces.go` and `.move` (mikelward/conf#462, #463);
  the shell reading `NAME@OUT` as `NAME` (#291, #292); and the monitor
  handoff in `conf` (mikelward/conf#464). **Check on a live session**
  with two monitors:
  - a workspace key, a click on the bar and the switcher show the
    workspace on both monitors at once, focus and the pointer staying put,
    and a second monitor with nothing on it shows the wallpaper and its
    bar;
  - a new workspace's parts are made each on its own monitor, never two on
    one, the plain one included;
  - the bar lists each workspace once on both monitors, and scrolling,
    `Super+PgUp`/`PgDn` and `Super+1…9` step through the same order;
  - the name prompt's move and a launch on a named workspace keep the
    window on its monitor;
  - unplugging the second monitor moves its windows to the main one, and
    plugging it back moves them back; closing and opening the lid does the
    same the other way round; Hyprland's `monitor.removed` and
    `monitor.added` fire after it has moved the workspaces, as its source
    says;
  - a window dragged to the other monitor with the mouse is noted there
    only if Hyprland fires `window.move_to_workspace` for it.
- **Check the left and right keys live on Hyprland 0.57.1** (SPEC.md §6.6).
  Tested only against a stub `hl`: on two monitors side by side,
  `Super+Left`/`Right` walk the windows and cross at the edge, stop past
  the last monitor, and focus an empty monitor; `Super+Shift+Left`/`Right`
  swap on a monitor and, at the edge, move the window onto the next one at
  the edge it came in by, keeping focus; a scaled or rotated monitor's box
  is right; `Super+Shift+PgUp`/`PgDn` move the window to the previous /
  next workspace and follow it.
- **Check muting live** (SPEC.md §9, *Muted apps*). Tested only against
  stubs: `Ctrl+M` and the row's button on the Windows and Attention tabs
  write `workspaces.local.json` and the row says "muted"; a muted app's
  notification doesn't pop up but is in the center; its windows lose
  their chip icons and Attention rows; the center's **Mute APP** and
  **Unmute** work; a bad entry is a notification naming it.
- **Check minimizing live on Hyprland 0.57.1** (SPEC.md §6.7; conf's
  `Super+Z` is mikelward/conf#440). Tested only against stubs: `Super+Z`
  hides the window and focus goes to the one under the pointer, or with
  the pointer on the bar, to the window you were in before; the corner tray
  appears on that monitor with the app's icon, shows the title on hover,
  and a click brings the window back focused; the Windows tab lists it as
  minimized and Enter restores it; a minimized window wanting attention
  shows on its chip and a click there restores it.
- **Decide what the bar does when named workspaces outgrow its left side**
  (SPEC.md §7.3, §21).
- **Check home in `conf` on 0.57.1** (mikelward/conf#434): home exists
  from the first frame, as the first monitor's workspace, and survives a
  config reload; home's apps open there without switching. Shell sessions
  named from `TIDE_WORKSPACE` (conf#435): a terminal launched on a named
  workspace attaches to `NAME:1`.
- **The tap of `Super`** opens the switcher on Apps. tide binds it on
  Hyprland 0.57 and on tidewm (`--release Super_L`); check SPEC.md §8.2's
  three tap checks on a real session.
- **Browser tabs (M9).** tide for Chrome on Linux lists tabs with `chrome.tabs`,
  and `tide-tabs` hands them to the shell (SPEC.md §8.3).
  - [x] An open native-messaging port keeps a Manifest V3 service worker
    running: Chrome 105+, and checked on Chromium 153.0.8010.12 with the
    real host (still running after 70 s idle). Recheck on the Chrome the
    machines run, since none is pinned.
  - [x] **The tide connector**, the extension in `connector/` (SPEC.md
    §8.3), a single-purpose alternative to tide for Chrome's Linux tab list.
  - [ ] **`setup` allows the connector**: its checkout's ID in the host
    manifest, beside tide for Chrome's (scripts). Until then it loads, but its
    popup says `tide-tabs` doesn't know it.
  - [ ] **Publish the connector**, if tide for Chrome can't keep its Linux tab
    list: a new Chrome Web Store item from `make connector-zip`
    (`connector/README.md`), then its ID in `setup`'s host manifest.
  - [ ] **Release artifacts for the connector**, if it goes ahead: a CI job
    on `main` that runs `make connector-zip` and keeps the ZIP for the
    store upload.
  - [x] `tide-tabs`: the host and the shell's relay, `cmd/tide-tabs`.
  - [ ] **Brave too**: `setup` installs the host manifest in
    `~/.config/BraveSoftware/Brave-Browser/NativeMessagingHosts/` beside
    Chrome's `~/.config/google-chrome/NativeMessagingHosts/` (scripts).
  - [x] The shell's side: the relay as the shell's child, the Windows tab's
    tab rows under their windows, Enter, and the "not listed" line.
  - [ ] On a live session: Chrome and Brave both connected, a shell
    restart, and Enter on a tab in a window on another workspace.

## Keys with no default on tidewm

- [x] `restore` and `next_attention`, which have no key by default
  (SPEC.md §6.6), are named in `tidewm/tide.conf` with tidewm's
  `bindsym --name NAME none COMMAND` (mikelward/tidewm), which
  `GET_NAMED_BINDINGS` lists with no keys, so the Keyboard shortcuts page
  can give them one there too, and `tidewm/config_test.sh` no longer
  leaves them out.

## An overview of every workspace

Plan A, agreed 2026-11-09: build an overview of every workspace's windows,
opened only two ways:

- **`Super+W`** (W for workspaces), though conf has it for "Terminal on
  the workstation" (see below):
  `qs -c tide ipc call overview toggle`, bound in `conf` for Hyprland and
  tidewm. The same key again, or Esc, closes it.
- **A left-click on bare desktop**, on the wallpaper window
  (`shell/Wallpaper.qml`), beside its right-click to Appearance (SPEC.md
  §15). With no wallpaper set there's no window to click: decide whether
  the wallpaper window should then exist anyway, filled with the theme's
  background.

Not the logo, which stays the launcher, and not a bar button.

**Match tide for macOS's overview** (tidemo SPEC.md §6.9, built
2026-11-05): a full-screen page of cards grouped by workspace, current
workspace first then bar order, one card per window with its icon, title
and app; a click or arrows and Enter go to the window, a click on a header
goes to the workspace, typing filters with the launcher's fuzzy matcher,
and Esc, the key again or a click on empty space closes it. Differences to
settle across both, in tidemo's `TODO.md` too:

- **Keys.** tidemo uses Ctrl+Up (every workspace) and Ctrl+Down (this one),
  Mission Control's keys. Pick one set for both, or say why they differ.
- **Thumbnails.** Hyprland can capture windows on hidden workspaces
  (Quickshell's `ScreencopyView` with a toplevel), once as it opens rather
  than live. tidewm exposes toplevel capture, which `grim -T` uses;
  Quickshell's `ScreencopyView` can't use it.
- **A click on bare desktop.** tidemo has none yet.

**MVP built 2026-11-09** (SPEC.md §8.7), only stub-tested:

- [x] `shell/Overview.qml` and `shell/lib/overview.mjs`: the cards,
      grouped and ordered as tidemo's, filtering, arrows, Enter, clicks.
- [ ] A key. No key yet (the maintainer, 2026-11-09): `Super+W` is
      "Terminal on the workstation" in conf (`hyprland_test.lua`'s
      personal fixture) and tide for macOS, so the overview waits for
      tide's keys to be settled. `qs -c tide ipc call overview toggle`
      opens it.
- [x] Pictures: Hyprland's `ScreencopyView`; tidewm's `grim -T`, which
      tidewm's tests now check for a window on a workspace not shown
      (mikelward/tidewm#76).
- [ ] On a live session, Hyprland and tidewm: the pictures, how long
      opening takes with many windows, a minimized window restored,
      and keys reaching the overlay.
- [ ] A left-click on bare desktop.
- [ ] tidesway: sway's IPC has `foreign_toplevel_identifier` and sway
      captures toplevels, so the tidewm path should work there; untried.

**Needs more thought:** whether it replaces the switcher's Workspaces tab
(SPEC.md §8.1), which lists workspaces by name and icons, or stays its own
overlay. Until that's decided, it's its own overlay.

**Cost and reliability:** no new dependencies; on Hyprland, one still
capture per window each time it opens.

## Accents on a plain long press (SPEC.md §8.6)

Schnelle Umlaute, which setup-tide built first, needs Space after the
held letter. A plain long press, as
on macOS: hold a letter, and a strip of its accents appears at the text
cursor; a number, the arrows and Enter, or a click picks one, and Esc
keeps the letter.

- [x] Choose: an fcitx5 add-on of our own in this repo (`fcitx5/`,
      `tide-accents`), not a change to Schnelle Umlaute.
- [x] Type the letter on press, as macOS does, and replace it through
      text-input's delete-surrounding-text, with Backspace where an app
      lacks it, rather than holding the letter until release.
- [x] Candidates in fcitx5's own list at the caret.
- [x] One table, `fcitx5/accents.json`, in Plasma Keyboard's format, so
      KDE can read the same file; a user's
      `~/.config/tide/accents.json` overrides it letter by letter. (Not
      `shell/chars/chars.tsv`, as first planned: Plasma Keyboard can't
      read that.)
- [x] No key repeat for a letter with accents, as on macOS.
- [ ] Try it in a real session: GTK, Qt, Chrome with
      `--enable-wayland-ime`, foot, an X11 app. Only its core is tested;
      the fcitx5 glue is only compiled. Check that Backspace and the
      accent arrive in order where an app lacks surrounding text.
- [x] `setup-tide` (scripts repo) builds and installs it, and switches
      fcitx5's profile from Schnelle Umlaute to `tide-accents`
      (mikelward/scripts#423); §8.6, §5's table and the README follow.
- [x] KDE: `setup-kde` installs the shared table at
      `~/.local/share/plasma/keyboard/diacritics/base.json` and sets
      `plasmakeyboardrc` `[General]` `diacriticsHoldThresholdMs=300`
      (mikelward/scripts#423).
- [x] Terminals keep accents (the user's call), so the Mac's
      `ApplePressAndHoldEnabled` stays on everywhere.
- [ ] Verify the accents' order on a Mac, and the capital ß (ẞ), and fix
      `fcitx5/accents.json` to match.
- [ ] One hold time everywhere. On the Mac, measure when the
      press-and-hold strip appears: it's believed to follow
      `InitialKeyRepeat`, which tilemo sets to 40 (600 ms), unverified.
      Then align tide (300 ms), KDE and the Mac on one time. Lowering the
      Mac's delay also makes every key repeat sooner.
      - An idea to try, not decided: change the key-repeat delay
        everywhere together, so the hold time and the repeat delay match
        on every machine: tide's Hyprland `input` `repeat_delay`
        (600 in conf's `hyprland.lua` and tidewm's config), KDE's, and the Mac's
        `InitialKeyRepeat`.
- [ ] An idea, not built: the accent hold time beside the repeat delay and
      rate in Settings, on every platform tide's settings reach. The
      Keyboard page (SPEC.md §16) already has repeat delay and rate, so
      the hold time goes under them.
      - tide on Hyprland and tidewm: repeat in `tide-input.lua` and
        tidewm's input lines, as now; the hold time as `hold_ms` in
        `~/.config/tide/accents.conf`, then restart
        `tide-fcitx5.service` (the add-on reads it at start).
      - KDE: `kcminputrc`'s repeat delay and rate, and
        `plasmakeyboardrc`'s `diacriticsHoldThresholdMs`.
      - The Mac, through tilemo: `InitialKeyRepeat` and `KeyRepeat`. Its
        accent delay may follow the repeat delay, so it may have no
        setting of its own.

## Later: our own window manager on river (SPEC.md §21.2)

Not started, and not to start until river exposes xdg-activation to window
managers ([river#1281](https://codeberg.org/river/river/issues/1281)),
including X11 apps' `_NET_ACTIVE_WINDOW`, which river 0.4.8 doesn't listen
for either, and the modal and X11 window-type information §6.4 floats
dialogs by, which 0.4.8 doesn't expose, and a way to see every key and
button press, wherever it lands (bar, wallpaper or window), in river's order
and without eating it, which the focus guard needs, and a way to keep the
launcher and notifications out of a screen share (§12). Re-check that issue now and
then. When all of these have landed, not just the issue, §21.2's steps: a Go
prototype window manager, the capture flows, and each compositor need with
river's replacement checked. If river stalls, the fallback is our own
compositor started from tinywl (check its CC0 license before copying).

## Prebuilt Hyprland and tidewm from tide's CI

Planned 2026-11-09. Building Hyprland 0.57.1 needs g++-16, libxkbcommon
1.11 and Lua 5.5; where apt lacks them (Debian 13), setup now stops rather
than leave a session that can't run (#424), and the build takes 10-20
minutes where it can run. tidewm builds wlroots 0.20 where the distro has
none. Ship both as release assets instead, with the source build as the
fallback.

- **What's in one:** the directory setup's build makes,
  `/opt/hyprland/<tag>-<pins>` (and tidewm's `/opt/tidewm/...`), as a
  tarball: the binaries, the hyprwm libraries, and the newer libraries the
  distro lacks, found by rpath. Graphics and input (Mesa, libdrm,
  libinput, wayland) come from the distro, so a tarball is per distro and
  architecture: built against that distro's own versions in a container of
  it, amd64 and arm64.
- **Built by:** a workflow that runs setup's own build (`build_hyprland`,
  `build_tidewm`) in each distro's container when a pin in `deps.lock`
  moves, and attaches the tarballs and their SHA-256 to a release.
- **Pinned:** each tarball's URL and SHA-256 in `deps.lock`, beside the
  source pins. setup picks the one for `/etc/os-release`'s ID and
  VERSION_ID and the machine's architecture, checks the sum, unpacks it
  where its build would go, and links it as `link_hyprland` does. Any
  miss (no tarball for this distro, a download or sum that fails) falls
  back to the source build, which still fails loudly.
- **The catch, Debian 13:** a tarball has to be built against the oldest
  glibc it runs on, so Debian 13's has to be built on Debian 13, which has
  no GCC 16. Its build needs a GCC 16 toolchain from elsewhere, then
  libstdc++ either linked statically or shipped in the tarball. Ubuntu
  26.04 packages g++-16, so it can come first.
- **Cost:** a matrix of 10-20 minute builds per pin move, free on a public
  repository; release assets of tens of MB. **Trust:** the sums pinned in
  this repository, and GitHub's build attestations, so a tarball can be
  traced to the workflow run that built it.

- [ ] Workflow: Ubuntu 26.04, amd64, Hyprland; tarball and sum on a release.
- [ ] setup: download, check and unpack it, with the source build as the
      fallback; tests with a stub download.
- [ ] arm64.
- [ ] Maybe: tidewm release builds. Per-distro tarballs attached to
      tidewm's own GitHub releases, which `setup --tidewm` could download
      instead of building `main`. `prebuilt.yml` already builds tidewm
      tarballs, but only as a CI run's artifacts, and tidewm's releases
      have no assets yet.
- [ ] Debian 13: a GCC 16 toolchain for the build container.

## Compositor: explore a dwl fork (SPEC.md §21.1)

Hyprland stays the baseline, but building it on Debian and Ubuntu is heavy,
so §21.1 records a tide fork of dwl on a pinned wlroots as the
alternative. The fork's code goes in
[mikelward/tidewm](https://github.com/mikelward/tidewm), which holds upstream's
history; tide's changes go on top of v0.9 there. Before rewriting §3.1 around it, work through §21.1's next steps:

- Screen sharing through `tide-share-picker` on xdg-desktop-portal-wlr,
  with an adapter.
- `grim -T` on a dwl build that exposes the toplevel-capture protocols:
  tidewm does, and its tests check a frame arrives (mikelward/tidewm#76).
- Re-check Debian 13's toolchain.
- Inventory everything the spec needs from the compositor, with the fork's
  replacement and a check for each: first draft in `docs/compositor.md`.
  Its fork column is a proposal; check it against dwl 0.9 and wlroots 0.20.

**A session on it**, as an option beside Hyprland's, never the default
until it's done (SPEC.md §5.3). The entry, the wrapper, the units' target
and the portals are in, `setup --tidewm` (scripts) builds tidewm's
latest `main`, building wlroots 0.20 where the distro has none, and conf has a
tidewm config with tide's keys and inputs. `tide`'s grants, focused
workspace and `prompt-focus`, and `tide doctor`'s bar, config-error
and home checks, read tidewm's IPC, and so does the shell:
`Compositor.qml` asks whichever compositor the session runs, and says
which monitor has focus, for the popups, prompts, OSD
and launcher; which workspaces there are, for the bar, the switcher's
Workspaces tab and the name prompt, which go to them and keep home's
name and home itself, which tidewm starts on; and which windows there
are and which has focus, from tidewm's tree and window events, for the
bar's icons and title, the switcher's Windows tab, the marks, the
guard's and notifications', the name prompt, which moves and closes
them, and minimizing, with tidewm's own `minimize`, which conf binds to
Super+Z. Every settings page is in too: each writes a
`tide-*.conf` conf's tidewm config includes, or says it's Hyprland's
only; the keyboard shortcuts list tidewm's `GET_BINDINGS`; and pinned
apps are tidewm's `keep_open`, set by the shell (SPEC.md §6.5), with the
app's close keys bound `--kept-open`. Sharing a window or a whole screen
is all the share picker needs there (maintainer, 2026-11-06), so its
windows need no thumbnails. What's left:

- A first real login: everything so far ran headless, against tidewm's
  own tests and tide's stand-in.
- The greeter's displays off, should the greeter move to tidewm (it runs
  Hyprland), which is part of the switch.

Machines build tidewm's latest `main` (maintainer, 2026-11-09). A pinned
tag lagged tidewm's fixes: `v0.0.1466` refused conf's config, leaving a
gray screen, after the fix had merged. `main` is CI-gated, and every push
to it is tagged:

- **Tags.** `v0.MINOR.PATCH` on the fork's `main`, PATCH being the
  commits on `main` at the tag, as tidewm's README says. The first is
  `v0.0.1448`. MINOR goes up for a change that breaks a config or an IPC
  client, and 1.x waits on the maintainer. Upstream dwl's own tags stop
  at `v0.9`, so they can't collide.
- **`setup --tidewm` builds `main`**: it asks GitHub which commit `main`
  is at, builds that commit into a directory named for it, and rebuilds
  only once `main` moves. Its clone has the tags, so `tidewm -v` names
  the release it's at or follows.
- **Protection.** `main` gets the fleet ruleset from `repo setup`, like
  every other repository, and so does a tag ruleset, `release tags`, that
  stops anyone moving or deleting a `v*` tag. The repository is public, so
  nothing secret ever goes in it, on any branch: per-machine settings stay
  in an untracked local file.

## Launcher on KDE Plasma (SPEC.md §8.5)

tide's launcher on Plasma's `Super+Space`, resident, listing Plasma's apps
and System Settings pages. Each step is its own PR.

- [x] **`shell/kde.qml`**, the System Settings pages and Plasma's actions.
  Tested by `launcher_test.mjs` and `switcher_test.mjs`, and the
  integration test's kde step on sway: `launcher toggle` opens it, and it
  runs an app and a hidden System Settings page through a stand-in
  `kstart`, without asking Hyprland. Not checked on Plasma: Breeze icons,
  the color scheme, Spectacle's flags and Plasma's log-out prompt.
- [x] **`tide-kde.service`**, `WantedBy=` and `PartOf=plasma-workspace.target`,
  and `tide doctor`'s check under Plasma: qs, `kde.qml` and the unit.
  Tested by `session_test.sh` (with `systemd-analyze verify`) and
  `tide-doctor_test.sh`; not yet started by a real Plasma.
- [x] **scripts** (mikelward/scripts#411): `setup-tide` enables the
  unit, and `setup-kde` binds `Meta+Space` to `tide-launcher`, which opens
  KRunner when no launcher answers.
- [x] **Workspaces and Windows tabs**, from KWin's D-Bus through
  `busctl` (`kwin.mjs`, `KWinData.qml`). Tested by `kwin_test.mjs` on
  what a headless KWin 6.7.5 answered, and the commands run against one:
  the lists, going to a desktop and activating a window. Quickshell
  didn't run there, so `KWinData.qml` and the launcher's wiring are only
  linted.
- [ ] **On a real Plasma 6 session**: the surface opens on the focused
  monitor with the keyboard, how long `Meta+Space` takes, that a started
  app gets focus, and the process's memory.
- [x] **The Borders settings reach tide's decoration** (tide-kde's
  `org.tide.decoration`) as `appearance.json` or `appearance.local.json`
  changes, and as Plasma's session starts: `KdeBorders.qml` writes
  `kwinrc`'s `[tide-decoration]` and has KWin read it, while that
  decoration is KWin's. Tested by `kdeborders_test.mjs`, which runs the
  command against stand-ins for `kreadconfig6`, `kwriteconfig6` and
  `busctl`, and the integration test's kde step, with the same stand-ins
  under Quickshell. `make check-tide-kde` passed against tide-kde
  23b9c33. Not checked on Plasma: that the decoration redraws on
  `reconfigure`, and that Quickshell sees KConfig's and an editor's
  rewrites of the files (CI turns its file watcher off).
- [ ] **The Borders page on Plasma.** Settings doesn't run there, so a
  change is an edit to `appearance.local.json`. Either a Settings window
  in `kde.qml` with the pages that make sense on Plasma, or a quick
  action that opens the file.
- [ ] **Follow KWin's choice of decoration.** One chosen in System
  Settings while `kde.qml` runs gets tide's settings only at the next
  change or login. Watching `kwinrc` would apply them at once, at a read
  per write of that file, which KWin makes often.
- [ ] **One mapping for tide-kde's setup too.** Its `scripts/setup.mjs`
  restates `kdeborders.mjs`; `make check-tide-kde` compares them by hand.
  Either tide-kde's CI runs that check with its tide checkout, or its
  setup calls a `tide` command that applies them.

## Edit a clipboard entry before pasting

Let the picker (SPEC.md §8.4) change an
entry before it's copied, so a paste needs no tidying afterward. Ideas so far:

- **Last path component.** Turn `/some/dir/file.txt` into `file.txt`, and maybe
  the directory too.
- **Build `key=value` pairs.** Join two entries, or an entry and a typed name,
  into `key=value`, with quoting where the value needs it.

Each would be an action on the highlighted row, with a single-modifier key.
The same actions would suit tide for macOS's picker on the Mac.

## More matchers for float rules

A float rule (SPEC.md §16, the Floating page) matches a window's class and,
optionally, its title. Consider more of what Hyprland's window rules can
match, each once a real window needs it, and check it against Hyprland
0.56's source first:

- **The class and title a window opened with.** Terminals, editors and
  Chrome app windows change their title as they run, and some apps rename
  their class after mapping; the first one is steadier to match.
- **XWayland or native,** for old X11 apps that open at odd sizes or call
  themselves dialogs.
- **Content type** (video, game, photo), which an app sets through the
  content-type protocol. Few do yet.
- **xdg tag,** a stable name an app gives one of its windows, such as
  `preferences`, through the xdg-toplevel-tag protocol. Rarely set yet, but
  the right hook for an app's settings window.
- **Tags** are labels a config gives windows, not something apps set; tide
  sets none, so they'd matter only once something does.

Size, aspect ratio and parent aren't matchable: Hyprland's rules set a
size but don't match one, and it already floats windows with a parent.

## Hold a key for its accents

On a Mac, holding a letter shows a row of its accented forms, picked by
number or click; the user wants the same here. Each Mac stays as it is.
To work out:

- **Where to catch the hold.** Key repeat starts after 600 ms (SPEC.md §16,
  Keyboard), so the hold has to be seen before then, by the compositor or
  an input method, and its repeats held back.
- **Which keys.** Letters with accented forms, from the Compose table
  (`/usr/share/X11/locale/en_US.UTF-8/Compose`) or Unicode's
  decompositions, so it needs no table of its own. Other keys keep
  repeating, as games and editors expect.
- **Where the row shows.** Under the text cursor needs the app's caret
  through text-input-v3, which not every app gives; under the window's
  middle otherwise.

## The spec review's follow-ups (2026-11-14)

Work the review of every tide spec found but didn't do; SPEC.md marks each
one planned.

- [ ] **Decide tidewm's dimming strength.** `tidewm/tide.conf` ships 0.07
      and `hypr/hyprland.lua` 0.12 (SPEC.md §6.2). Test both on tidewm's
      black layer, then make them one number or say why they differ.
- [x] **Where focus goes after a minimize.** The window under the pointer,
      or with none, the window you were in before, on both sessions
      (SPEC.md §6.7; maintainer, 2026-11-15).
- [ ] **Hold popups during fullscreen video,** as a screen share does
      (SPEC.md §6.3, §9).
- [ ] **"Show in folder."** A user-level
      `org.freedesktop.FileManager1.service` activation file and
      `tide-filemanager.service` (`PartOf=graphical-session.target`;
      Nautilus in tide, Dolphin under Plasma), and a `tide doctor` check of
      who owns FileManager1 (SPEC.md §5.2, §16.2).
- [ ] **`xdg-terminals.list`.** Write it with `kitty.desktop` first
      (SPEC.md §16.2), unless scripts' `setup` already does.
- [ ] **Load the Hyprland config under the pinned Hyprland in CI,** not
      only the `hl` stub (SPEC.md §3.1).
- [ ] **`Super+Alt+F` on tidewm.** Bind it to `qs -c tide ipc call floating
      remember` in `tidewm/tide.conf`, with a `config_test.sh` case
      (SPEC.md §5.3).
- [ ] **A critical battery.** Notify at 7%, and hibernate at 3% where
      hibernation is set up, else suspend (SPEC.md §7.4). Today only
      UPower's own critical action applies.
- [ ] **Dim outputs with no backlight.** A 40% black overlay at the dimming
      step, removed on any input (SPEC.md §10); hypridle's dimming step
      only runs `brightnessctl` today.
- [ ] **Sleep waits for the lock on tidewm.** hypridle waits only with
      `hyprland-lock-notify-v1`, which tidewm lacks, so a quick suspend can
      beat the lock there (SPEC.md §10). Add the protocol to tidewm; don't
      set `inhibit_sleep = 3`.
- [ ] **`bin/tide-shell_test.sh` failed once** ("the agent's exit is
      reported") under heavy load, and passed when rerun. Find what it
      races.
- [ ] **Stale comments.** `shell/kde.qml` says `qs -c tide-kde ipc call`,
      but the service runs `qs -p …/kde.qml`; `shell/PickerWindow.qml` and
      `shell/LauncherWindow.qml` say "conf's Super+V" and "conf's
      Super+A"; shell comments and tests say "hover text" for a tooltip.
- [ ] **Session management (`xdg-session-management-v1`).** Implement
      pre-map window restoration in `tidewm` and `tidesway` (see their
      `TODO.md`s) and coordinate with `ReopenedData.qml` / `askForName` so
      windows already restored by the compositor aren't moved a second time
      or prompted for a workspace name (SPEC.md §6.5). Status (2026-12):
      staging in `wayland-protocols` 1.48+; KWin 6.7.5+ implements it
      natively; Hyprland has none; wlroots has no helper yet (MR 5321
      open); Chromium speaks only the draft `xx_session_manager_v1` behind
      `--enable-features=WaylandSessionManagement` (off by default); most
      other apps (Firefox, kitty, GTK4/Qt) do not speak it yet, so
      `ReopenedData.qml` title matching stays as the fallback.

