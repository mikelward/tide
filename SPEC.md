# tide: design spec (milestone 1)

tide is a small Wayland desktop: **Hyprland** tiles the windows, one
**Quickshell** process draws everything else (bar, launcher, notifications,
OSDs, share picker), the same QML draws the lock and login screens, and
**greetd** logs you in. **tidewm**, tide's own compositor, runs the login
screen, and can stand in for Hyprland in a session of its own (§3.6). It is
built for one workflow, dwm/Krohnkite-style tiling on an ultrawide plus a
laptop, rather than as a general-purpose desktop. It aims to be lighter than
KDE and not to fight itself.

This document is milestone 1: the options, the decisions, and what
"done" looks like for each later milestone. Mocks are in
[`docs/mocks/`](docs/mocks/). Each claim about an upstream project names
the release it was checked against, and [Sources](#sources) lists the
checks by date. §21.1 and §21.2 say which of their claims were checked.

Contents:
[Glossary](#glossary) ·
[Goals](#1-goals) ·
[Mocks](#2-mocks) ·
[Decisions](#3-decisions) ·
[Requirements](#4-requirements-and-how-each-is-met) ·
[Session](#5-session-one-owner-per-job) ·
[Windows](#6-windows-and-layouts) ·
[Bar](#7-bar) ·
[Switcher and input](#8-switcher-launcher-and-text-input) ·
[Notifications](#9-notifications) ·
[Idle and lock](#10-idle-screensaver-and-lock) ·
[Login](#11-login) ·
[Screen sharing](#12-screen-sharing-google-meet) ·
[Screenshots](#13-screenshots) ·
[Focus](#14-focus-and-attention) ·
[Theme](#15-theme) ·
[Settings and apps](#16-settings) ·
[Known problems](#17-known-problems-and-how-this-design-avoids-them) ·
[Repos](#18-where-things-live) ·
[Milestones](#19-milestones) ·
[Testing](#20-testing) ·
[Open questions](#21-open-questions)

---

## Glossary

tide for Linux is this desktop. tide for Chrome (tideco), tide for macOS
(tidemo) and tide on KDE Plasma (tide-kde) bring its tiling, workspaces and
keys to other platforms, and tidewm is its own compositor (§3.6). This spec
uses these words for all of them.

| Term | Meaning |
|---|---|
| **Workspace** | A named set of windows, shown on every monitor at once (§6.5). Workspaces have names, not numbers. |
| **Home** | The first standing workspace, `in` by default. Any workspace can list apps that start and open there (`startApps`, §6.5); `conf` sets `askForName` on home so a new window there asks which workspace it's for (§6.5). |
| **Standing workspace** | One of the names in the `standing` list, `in`, `re`, `oc` and `me` by default. They're always listed on the bar and the switcher, even before they're made (§6.5). |
| **Part** | One monitor's share of a workspace, with its own windows, layout, `mfact` and master count (§6.5, Monitors). |
| **Monitor** | A screen. tide for Chrome and tide for macOS say "display", as chromeOS and macOS do. |
| **Layout** | How a part arranges its tiled windows: tile, three-column, two columns + stack, or monocle (§6.1). tide for Linux's settings files and Lua code call it a "mode" (`defaultMode`, `modes`); the word means layout. |
| **Master, stack** | The master is the main tiled window, or windows: the master count, `nmaster`, says how many. The stack is the rest, in a column of smaller tiles (§6.1). |
| **mfact** | The masters' share of the part's width, from 0.1 to 0.9 (§6.1). |
| **Single-window rule** | How wide a part's only tiled window is: 80% from an aspect of 2.1, 60% from 3.2, and the whole width below 2.1 (§6.1). |
| **Pinned apps** | The apps whose windows a workspace keeps open: tide's close keys leave them open there (`pinnedApps`, §6.5). On Hyprland it's `hypr/tide/pinned.lua`. On tidewm the shell sets each window's `keep_open`, tidewm's IPC command for it. |
| **Dimming inactive windows** | Darkening every window but the focused one, which is the focus cue. How dark is the dimming strength (§6.2). |
| **Focus guard** | What keeps a new window from taking the keyboard unless you just asked for it, by a launch, a key or a click. A window it holds back opens unfocused and is marked urgent (§14). On Hyprland it's `hypr/tide/focus.lua`; tidewm has its own (`focus_guard`). |
| **Super** | The modifier for tide's keys: the Windows-logo key on a PC keyboard. It's **Meta** on KDE Plasma, **Search** (the launcher key) on a Chromebook, and left **Option**, or the PC keyboard's **Win** key, on a Mac (tide for macOS's Keyboard page picks). tidewm's and sway's config say `Mod4`, `Super` or `Logo`. |

**Setting names.** The platforms share settings but don't always spell
them alike. Stored names aren't renamed; this table maps them. tide for
Linux's are keys in `~/.config/tide/workspaces.json` and `layouts.json`
(§16). tidewm's are config lines or IPC commands, tide-kde's are its keys
in KWin's config, and tide for Chrome's are its storage keys. tide for
macOS reads tide for Linux's own files, and its `start()` options use the
names in brackets.

| Setting | tide for Linux | tidewm | tide-kde | tide for Chrome | tide for macOS |
|---|---|---|---|---|---|
| Standing workspaces | `standing` | none: the shell keeps home (§5.3) | `standing` | `standing` | `standing` (`workspaces`) |
| Workspace's apps | `workspaceSettings`' `startApps` (`inApps` fallback for home) | none: the shell sends them to their workspace (§5.3) | none | `workspaceSettings`' `startApps` (`homeApps` fallback for home) | `workspaceSettings`' `startApps` (`inApps` / `home_apps` fallback for home) |
| Pinned apps | `workspaceSettings`' `pinnedApps` | `keep_open`, per window | none: a KWin script can't take an app's keys | `workspaceSettings`' `pinnedApps` | `workspaceSettings`' `pinnedApps` (`workspace_settings`) |
| Single-window rule | `single`, a list of `{minAspect, width}` | `single_window MIN_ASPECT WIDTH` lines | `single`, as `2.1:0.8, 3.2:0.6` | `singleRules`, a list of `{minAspect, width}` | `single` |
| Layout a part starts in | `defaultMode` | `default_layout` | `normalMode`, `ultrawideMode` | `defaultMode` | `defaultMode` |
| Each layout's `mfact` and master count | `modes` | `layout_defaults` | `tileMfact`, `tileNmaster` and so on | `modes` | `modes` |
| Where a new window goes | `newWindow` | `new_window` | `newWindow` | none | `newWindow` |

## 1. Goals

**Must have**

- Tiling in the dwm/Krohnkite style, never binary-space partitioning:
  master + stack, three columns, two columns + a stack, monocle. Layout is
  per workspace, and per monitor within it (§6.5). Any window can be
  maximized or made fullscreen on its own, and dialogs always float.
- A lone window is centered at **80%** width on an ultrawide (an aspect of
  2.1 or more), at **60%** from 3.2, and fills **100%** on a 16:9 or 16:10
  monitor.
- Inactive windows are **darkened**. That is the focus cue: no borders, no
  gaps. The focused window also casts a soft shadow.
- **The same on every compositor.** tide behaves the same on Hyprland,
  tidewm, tidesway and KDE Plasma: the same keys, mouse actions, settings
  and defaults. A difference is a bug unless this spec names it and says
  why, as something the compositor can't do. A change to one is made to
  all of them.
- **Named workspaces**, not numbered ones. The home workspace, **in** by
  default, holds mail, chat, calendar and music; a few standing ones are
  always listed; every other workspace is named for its work. A new window
  on a workspace you choose can ask which workspace it goes to (§6.5).
  Home's mail, chat and calendar are pinned there, so a close key leaves
  them open.
- One full-width bar: every workspace on the left, by name, with
  **urgency** shown on the workspace that wants attention. The tray,
  network, volume, Bluetooth, power and notifications sit on the right.
  Then come clocks for **America/Los_Angeles**, **America/New_York** and
  **Europe/London**, labeled `SF`, `NYC` and `LON`, and last local's
  clock, with its date in place of a label (§7.3).
- A **switcher** on a tap of Super: one overlay with five tabs (§8). They
  are Apps, the launcher (fuzzy search over `.desktop` entries plus quick
  actions); Workspaces; Windows, every window; Attention, the windows
  wanting it; and Actions, every quick action.
- Desktop notifications with history and do-not-disturb.
- **Automatic light and dark modes**: light from 07:00 to 19:00 by default.
  The shell, GTK apps and kitty switch live with no restarts; Qt apps switch
  live where their theme allows, otherwise at their next launch (§15).
- A screensaver/idle policy, and a lock screen that is the **same screen as
  the login screen**, showing the short hostname.
- **Google Meet screen sharing** that works in Chrome, including sharing a
  single window or a whole screen.
- Screenshots of a window, a screen or a region.
- A session that starts **exactly one of each thing** and nothing twice.

**Non-goals**

- Writing a compositor from scratch, or reimplementing tiling in the
  shell. tidewm, tide's own compositor, is a fork of dwl (§3.6).
- A settings suite, file manager, widget system or app store. tide
  links to existing GTK tools where a GUI is needed (§16).
- An X11 session. XWayland apps work, but nothing is designed for X11.
- Being a framework. Settings exist where hardware differs (monitors,
  clocks, idle timings), not for their own sake.

**Principles**

1. **One owner per job.** Every job in the session is done by exactly one
   named component, and everything else that could do it is kept out (§5).
2. **One process for everything you see.** The bar, launcher, notifications,
   OSD, polkit prompt, tray host and share picker are all in the shell. With
   nothing to fight over, there is one theme and one place to debug. There
   are two deliberate exceptions, both short-lived processes:
   - The **lock**. It uses the same QML, but runs as its own process, so a
     bar crash or a hot reload can never break a locked screen.
   - The session's **splash** (§5.3). It covers the seconds before the
     shell is ready, so it can't be part of the shell.
3. **The compositor does windows.** The shell reads compositor state and sends
   commands; it never computes window geometry.
4. **Nothing restarts to change theme or reload config.**
5. **Every requirement names its mechanism** (§4), and each mechanism is
   verified on the pinned versions before it's relied on.
6. **Nothing degrades silently.** Fallbacks are tide's to choose, but when
   something a feature depends on is missing or out of date, tide says so
   where you'll see it: a notification, and a `tide doctor` line (§5.4),
   each naming what's missing and what stops working. That covers a rule
   the Hyprland config should have, a Hyprland feature or version, a
   helper program, a settings file, and later the browser-tabs extension
   (§8.3).

## 2. Mocks

The mocks are HTML/CSS in [`docs/mocks/`](docs/mocks/), rendered to PNG with
`make mocks`. Colors, spacing and type are the proposed defaults: a
libadwaita palette, with Inter for UI text and Ubuntu Mono for code. The
fonts mock shows the pairings that were compared. The shell sets type in
whole pixels, since Qt's `font.pixelSize` takes only an integer, so a
mock's half-pixel size is rounded up: 12.5px is 13.

| | |
|---|---|
| **Desktop**: 3440×1440, three-column layout, focused master in the middle, the rest dimmed. The bar shows the workspaces by name, and `me` is urgent. [`desktop.png`](docs/mocks/desktop.png) | ![desktop](docs/mocks/desktop.png) |
| **Bar**: dark and light, every workspace and status state, the clock rules. [`bar.png`](docs/mocks/bar.png) | ![bar](docs/mocks/bar.png) |
| **Bar at the bottom**: a popover rising from it, popups top right, the minimized tray over it, and the notification center over the bell (§7.1). [`bottom-bar.png`](docs/mocks/bottom-bar.png) | ![bar at the bottom](docs/mocks/bottom-bar.png) |
| **Bar on a narrow screen**: the bar at a laptop's 1536 px with every status icon, and four ways to give the title room. C, local's clock alone, was chosen, and is now what unticking the zones gives (§7.3). [`narrow.png`](docs/mocks/narrow.png) | ![bar on a narrow screen](docs/mocks/narrow.png) |
| **Layouts**: tile, three-column, two columns + stack, monocle, the single-window rule, and how three-column fills up. [`layouts.png`](docs/mocks/layouts.png) | ![layouts](docs/mocks/layouts.png) |
| **Borders and shadows**: each of the Borders page's Shadows choices, and a border, on two tiles and a floating window, with close-ups of where they meet (§6.2). [`borders.png`](docs/mocks/borders.png) | ![borders and shadows](docs/mocks/borders.png) |
| **Switcher**: its five tabs, Apps (the launcher), Workspaces, Windows, Attention and Actions. [`switcher.png`](docs/mocks/switcher.png) | ![switcher](docs/mocks/switcher.png) |
| **Name prompt**: a new window on home, moving a window, going to a workspace, and a window kept on home (§6.5). [`prompt.png`](docs/mocks/prompt.png) | ![name prompt](docs/mocks/prompt.png) |
| **Notifications**: popups, OSD, the notification center while sharing. [`notifications.png`](docs/mocks/notifications.png) | ![notifications](docs/mocks/notifications.png) |
| **Clocks popover**: zones, working-hours strips, DST warning, calendar. [`clocks.png`](docs/mocks/clocks.png) | ![clocks](docs/mocks/clocks.png) |
| **Settings**: the sidebar grouped under Hardware, Windows and General, Keyboard with its shortcuts, and the newer pages: Start at login, Notifications, Clipboard, Power and Workspaces. [`settings.png`](docs/mocks/settings.png) | ![settings](docs/mocks/settings.png) |
| **System monitor popover**: the CPU and Memory tabs, and throttling. [`sysmon.png`](docs/mocks/sysmon.png) | ![system monitor](docs/mocks/sysmon.png) |
| **Login and lock**: greeter, lock, failure, screensaver. [`lock.png`](docs/mocks/lock.png) | ![lock](docs/mocks/lock.png) |
| **Startup**: every screen from power on to the screensaver, in order: the boot splash, the login screen, the session's splash, the desktop, the lock and the screensaver (§5.3). [`startup.png`](docs/mocks/startup.png) | ![startup](docs/mocks/startup.png) |
| **Boot splash**: Plymouth's screens, booting, unlocking the disk, a boot message, and restarting or shutting down (§5.3). [`splash.png`](docs/mocks/splash.png) | ![boot splash](docs/mocks/splash.png) |
| **Screen-share picker**: screens and windows. [`share-picker.png`](docs/mocks/share-picker.png) | ![share picker](docs/mocks/share-picker.png) |
| **Picker**: `Super+V`'s Clipboard tab, and its Characters tab searched by name. [`picker.png`](docs/mocks/picker.png) | ![picker](docs/mocks/picker.png) |
| **Screenshots**: region and window modes. [`screenshot.png`](docs/mocks/screenshot.png) | ![screenshot](docs/mocks/screenshot.png) |
| **Minimized windows**: the five ways to show them that were weighed; C, the corner tray, was chosen (§6.7). Its bars still show the chips' old app icons. [`minimized.png`](docs/mocks/minimized.png) | ![minimized windows](docs/mocks/minimized.png) |
| **Fonts**: the same pieces in Ubuntu + Ubuntu Mono, Ubuntu Sans + Ubuntu Sans Mono, and Inter + JetBrains Mono. [`fonts.png`](docs/mocks/fonts.png) | ![fonts](docs/mocks/fonts.png) |

## 3. Decisions

### 3.1 Compositor: Hyprland, configured in Lua

| | tile | three-col | two cols + stack | lone window 80% / 100% | per-workspace layout | urgency | fit |
|---|---|---|---|---|---|---|---|
| **Hyprland 0.57** | master | master `orientation center` | Lua layout (~50 lines) | Lua layout, or a `w[tv1] m[…]` gaps rule | yes (0.54+) | `urgent>>` event, per-window flag | **chosen** |
| river 0.4 + kwm / river-classic + filtile | yes | yes | own generator | filtile `smart-padding-h` | per tag | none in river 0.4's protocol | runner-up |
| MangoWC 0.17 | tile | `center_tile` | C patch | `center_tile` at mfact | per tag | yes | close |
| niri 26.04 | — | — | — | `default-column-width 0.8` | — | yes | scrolling, not dwm |
| Sway 1.12 | persway `stack_main` | — | — | `smart_gaps` hack | — | yes | manual tree |
| KWin + Krohnkite | yes | yes | — | `soleWindowWidth` per output | yes | yes | not light |

**Why Hyprland.**

- Its master layout already does tile and three-column.
- Since 0.54 a layout can be set **per workspace**, and monocle is built in.
- Since 0.55 a custom layout can be written in **Lua** (`hl.layout.register`)
  with no C++ plugin to rebuild. One Lua layout covers all four modes,
  including the one Hyprland lacks (two columns + stack), and the
  single-window width rule.
- `xdg-desktop-portal-hyprland` shares single windows and whole screens,
  and it accepts a custom picker.
- Its IPC reports urgency.
- The existing config in `conf` is a head start.

**What it costs.** Hyprland breaks config often: window rules changed syntax
in 0.53, layouts were rewritten in 0.54, Lua arrived in 0.55, `.conf` was
deprecated in 0.56.1 and removed in 0.57. The mitigations are:

- Write the config in Lua now.
- Pin the Hyprland version `setup` builds: 0.57.1.
- Keep running on the oldest one a distro ships that has the Lua API tide
  uses: 0.56.2, Debian testing's from August to November 2026. A machine
  that can't upgrade keeps a working session, with only what needs 0.57
  (the `Super` tap) gated on `hl.version()`.
- Test the config in CI. `hypr/hyprland_test.lua` loads it against a stub
  of Hyprland's Lua API, since no compositor runs in CI. Loading it under
  the pinned Hyprland itself is still to do.
- Treat each Hyprland upgrade as its own PR.

The Lua layout API is two releases old, so it is the riskiest dependency.
If it breaks, the fallback is Hyprland's built-in master and monocle layouts
with a gaps rule for the lone window. That loses two columns + stack, not
Hyprland.

**Runner-up: river-classic plus a small layout generator**. The
river-layout-v3 protocol is tiny and stable, and a generator is a few
hundred lines in any language. It loses on the shell side: Quickshell has
no river module, and river 0.4's window-management protocol has no urgency.

### 3.2 Shell: Quickshell (QML), written from scratch

| | covers the list | toolkit | upkeep | verdict |
|---|---|---|---|---|
| **Quickshell 0.3** config of our own | everything built in (below) | Qt/QML, custom-drawn | small config; Quickshell tags 2–3 releases a year | **chosen** |
| DankMaterialShell 1.6 | everything and much more | Qt/QML (Quickshell) + Go backend | a large, fast-moving product; its UI is compiled into the binary since 1.6 | borrow from it (MIT), don't fork |
| AGS 3 / Astal | nearly everything (Hyprland, tray, notifd, wireplumber, network, bluetooth, auth, idle-notify, fuzzy app search) | real GTK4 widgets | TypeScript/GJS; Astal is an unreleased rolling branch | the GTK fallback |
| waybar + fuzzel + swaync + hyprlock/hypridle | yes, loosely | GTK3/4, several | four config dialects; the setup that fought itself before | stopgap only |

Quickshell's built-ins cover every job:

- **Hyprland**: workspaces and toplevels with `urgent`, and `dispatch()`.
- **SystemTray**: SNI + DBusMenu.
- **NotificationServer**.
- **Pipewire**.
- **UPower**, with power profiles.
- **Bluetooth**.
- **Networking** (NetworkManager).
- **Pam**, and **Greetd**. The greeter uses `tide-greetd`, a client of
  tide's own, in its place (§11).
- **Polkit** agent (0.3).
- **WlSessionLock**.
- **IdleMonitor** / **IdleInhibitor**.
- **ScreencopyView**, for live thumbnails.
- **ToplevelManager**.
- **DesktopEntries**, including desktop actions.
- `qs ipc call <target> <fn>`, for keybinds.
- Hot reload.

The one thing to write ourselves is a small fuzzy scorer for the launcher.
Quickshell has no logind binding and no public D-Bus server module. That is
why hypridle keeps two jobs (§10): serving Chrome's idle inhibits and
bridging logind's lock and sleep signals.

**GTK or Qt.** A shell draws its own widgets, so its toolkit doesn't show; what
has to match is the palette, the type and the corner radii. Apps stay GTK, and
portal dialogs (file chooser) are GTK via `xdg-desktop-portal-gtk`. One
palette file drives the shell, GTK 3 (adw-gtk3), GTK 4/libadwaita and Qt
(qt6ct colors), and kitty follows the light/dark switch with its own themes
(§15). If real GTK widgets matter more than that,
AGS/Astal is the drop-in alternative with the same architecture. Nothing
else in this spec changes.

**Risks.**

- **Qt coupling.** Quickshell uses private Qt APIs and must be rebuilt for
  each Qt release.
- **Packaging.** Arch ships it in `extra`, Debian in testing/sid, and Fedora
  via COPR (the official package is unverified). Ubuntu has only a third-party
  PPA. `setup` should prefer the distro package and fall back to a pinned
  source build against the distro's Qt.
- **Version.** The shell needs Quickshell 0.3 or newer: 0.3.0 added
  `IdleInhibitor`, `IdleMonitor` and `Quickshell.Networking`, and an older
  `qs` can't load a file that names one, so there's no bar at all, and no
  lock. Debian's package is 0.2.1 (its `qs --version`, 2026-10-06), so `setup` builds
  there, as it does where there's no package. On Hyprland 0.57 or newer the
  bar needs Quickshell 0.3.2: 0.57 gives a named workspace an address, its
  name, and no ID, and 0.3.2 is the first Quickshell to follow workspaces by
  address (`HyprlandWorkspace.address`). So `setup` builds the pinned 0.3.2
  where apt's Quickshell is older; the greeter and the session checks still
  take 0.3.0, which loads the shell. 0.3.2's `WlSessionLock` doesn't report
  its own unlock (`lockStateChanged` is checked after the lock is released;
  fixed after 0.3.2, in `18c95fa`), so tide's lock exits once the password
  is accepted rather than waiting to hear it.
- **Memory** is unmeasured; M2 measures it and sets a budget.

### 3.3 Session: uwsm and systemd user units

Every long-running piece is a systemd user unit, or a child process of
one, under a [uwsm](https://github.com/Vladimir-csp/uwsm) session. It is
ordered, restarted on failure, scoped to this session only, and visible in
one `systemctl --user status`. §5 is the detail.

### 3.4 Login: greetd plus the tide greeter

greetd runs the tide greeter, the same QML screen as the lock (§11), on
tidewm (§3.6) where it runs, else on a stripped Hyprland (maintainer,
2026-11-11). tidewm is tide's own: its defaults are ours to set, it logs
to stderr, and setup builds it on every distro tide supports. cage was
the other candidate, and multiple monitors rule it out (checked on cage
0.3.1):

- it has no layer shell, so a greeter can't put a surface on each output;
- its `-m extend` stretches one window across every output, and `-m last`
  uses only the last one connected.

tidewm and Hyprland are both installed for the sessions anyway, and
`tide-msg --type get_inputs` or `hyprctl devices` gives the greeter the
same layout name as the lock.

### 3.5 Look

- **Palette:** libadwaita, dark and light.
- **Type:** Inter for UI, Ubuntu Mono for code (decided; the pairings
  compared are in [`fonts.png`](docs/mocks/fonts.png)).
- **Radii:** the shell's are mostly 6–13 px.
- **Windows:** no gaps, and no borders by default. Corners are rounded by
  6 px, which the Borders page can turn off; tidewm's are square.
  Dimming inactive windows, at 0.12, and a shadow under the focused one
  (§6.2).
- **Bar:** 36 px.

### 3.6 tidewm: tide's own compositor

tidewm ([mikelward/tidewm](https://github.com/mikelward/tidewm)) is tide's
fork of dwl, the small dwm-style wlroots compositor. It carries tide's
workspaces, sway's config syntax and sway's IPC. §21.1 has the case for
it and its history. Hyprland stays the default (§3.1). Today tidewm does
two jobs:

- **It runs the login screen** where it runs (§3.4, §11). `tide-greeter`
  checks `tidewm -v`, and falls back to a stripped Hyprland.
- **It's an optional session**, "tide (tidewm)", beside the default
  Hyprland one (§5.3). The shell, the units and `tide doctor` work in
  both. Where tidewm's session differs, the section says so.

`setup` builds tidewm from its latest `main`, against wlroots 0.20, which
`deps.lock` pins where the distro has none. tidesway, tide's fork of sway,
can take tidewm's place in a third session, which is still being built
(§5.3). `setup` builds it the same way, from its latest `main`.

## 4. Requirements and how each is met

| # | Requirement | Mechanism | Kind |
|---|---|---|---|
| R1 | Tile (master + stack) | Lua layout `lua:tide`, mode `tile`, `mfact 0.55` | Lua |
| R2 | Three columns | mode `threecol` (center from 3 windows) | Lua |
| R3 | Two columns + stack | mode `twocol` | Lua |
| R4 | Lone window 80% on ultrawide, 100% otherwise | the layout reads the work area's aspect, in every mode | Lua |
| R5 | Monocle, and maximize or fullscreen the current window | mode `monocle`; Hyprland `fullscreen` states 1 and 0 (§6.3) | Lua / native |
| R6 | Layout per workspace, and per monitor within it | the layout keeps a mode per part (§6.5) | Lua |
| R7 | Dimming inactive windows; no borders, no gaps | `decoration:dim_inactive`, `dim_strength 0.12`, `border_size 0`, gaps 0 | native |
| R8 | One full-width bar, flush to the edges, all workspaces by name | Quickshell `PanelWindow` per monitor + `Quickshell.Hyprland` | shell |
| R9 | Tray icons | `Quickshell.Services.SystemTray`; the shell is the SNI watcher | shell |
| R10 | Network, volume, Bluetooth, power | `Networking`, `Pipewire`, `Bluetooth`, `UPower` | shell |
| R11 | Labeled clocks for America/Los_Angeles, America/New_York, Europe/London | fixed place labels `SF` / `NYC` / `LON` by default; tzdata abbreviations (PDT/PST …), **not** CLDR, in the popover or on request (§7.3) | shell |
| R12 | Local clock shows the date | `MMM d` in place of a label | shell |
| R13 | Urgency on the workspace widget | Hyprland `urgent` on toplevel/workspace, plus attention derived from notifications, since Chrome can't flag urgency on Wayland (§14) | native + shell |
| R14 | Tap Super for the launcher | a release bind on `SUPER_L` → a Hyprland global shortcut → Quickshell `GlobalShortcut`. Fixed in Hyprland 0.57.0; tide's Hyprland config binds it only from 0.57, and `Super+Space` before (§8) | native + shell |
| R15 | Fuzzy search of `.desktop` apps | `DesktopEntries` + our scorer | shell |
| R16 | Quick actions | a built-in action list | shell |
| R16a | Named workspaces, with standing ones and home (`in` by default) first | Hyprland's `name:` workspaces, home kept by a `persistent` workspace rule; the shell's name prompt (§6.5) | native + shell |
| R16b | One switcher: apps, workspaces, windows, attention, actions | one shell overlay with five tabs (§8) | shell |
| R17 | Screenshots | `screenshot` script (grim, including `grim -T` for a window; slurp; wl-copy); region picked on one frozen `grim` capture, then cropped from it, after the MVP (§13) | scripts + shell |
| R18 | Notifications | `NotificationServer`; the shell owns the name | shell |
| R19 | Screensaver, idle, lock | §10 | shell + hypridle |
| R20 | Meet screen sharing | PipeWire + xdph + our picker | portal + shell |
| R21 | Login = lock screen, short hostname | greetd (through `tide-greetd`) + `WlSessionLock` sharing one component | shell |
| R22 | Automatic light/dark (light 07:00–19:00 by default, or sunrise to sunset) | the shell's schedule → gsettings `color-scheme` + adw-gtk3 + palette (§15) | shell |
| R23 | Nothing started twice | §5 | session |
| R24 | Dialogs float | Hyprland floats windows with a parent, modal or fixed-size windows; rules cover the rest; centered on the parent (§6.4) | native |

## 5. Session: one owner per job

### 5.1 What went wrong before

The July 2026 commit that removed Hyprland and Sway recorded no reason. What
is remembered: **two top bars** at once, a bar with rounded corners and gaps
to the screen edge instead of a plain rectangle, and "some stuff didn't
work". The old setup shows how it fought itself:

- **Two bars.** waybar was relaunched by `theme.sh`, not owned by anything.
  Under sway, a distro default config's `bar {}` block starts swaybar too;
  Debian's `/etc/sway/config` ships one. Either way, two things could draw a
  bar and nothing stopped the second.
- **A bar that floated.** waybar's CSS gave the bar margins and 6 px radii.
- **A notification daemon that wouldn't stay away.** `setup --purge-obsolete`
  exists because a packaged **swaync user unit kept starting**, even after the
  move to KDE. Packages ship user units and D-Bus activation files that start
  themselves in *every* session unless something scopes them.
- **Restarts as a feature.** `theme.sh` `pkill`s and relaunches waybar and
  swaync at 07:00 and 19:00.
  - Each restart drops the notification history.
  - It drops every tray registration; apps that don't re-register lose their
    icons.
  - It opens a window in which any D-Bus-activatable daemon (dunst, mako) can
    claim `org.freedesktop.Notifications` first.
- **Double starts.** `nm-applet` and `blueman-applet` were started by
  `exec-once` *and*, under uwsm, by their own XDG autostart entries.
- **Missing owners.** No polkit agent was enabled (the line is commented
  out), so GUI privilege prompts silently failed.
- **Races.** `sleep 1 && swww img` papered over the wallpaper daemon's
  startup.
- **Two desktops sharing one script tree.** The sway config ran scripts
  under `config/hypr/`.
- **KDE alongside.** Plasma's own XDG autostart entries without
  `OnlyShowIn=KDE` also run in other sessions.

### 5.2 Who owns what

The table is the target. Where M2's transitional shell (below) still
differs, a row says so under *Today (M2)*, naming the setting that switches
it.

| Job | Owner | Started by | Kept out |
|---|---|---|---|
| Compositor | Hyprland; tidewm in its optional session (§3.6) | uwsm `wayland-wm@tide\x2dhyprland.service`, or `wayland-wm@tide\x2dtidewm.service` | — |
| Bar (exactly one per monitor), launcher, OSD, wallpaper | tide (`qs -c tide`). *Today (M2):* `tide-shell` runs it where Quickshell 0.3 or newer can load it, else waybar, with swww or swaybg for the wallpaper (`TIDE_BAR`) | `tide.service` | waybar, swaybar, swww, swaybg, fuzzel and rofi aren't started; `doctor` counts top-layer bars |
| Notifications (`org.freedesktop.Notifications`) | tide with the Quickshell bar; swaync with waybar or `TIDE_NOTIFICATIONS=0` | `tide.service`, before any app | dunst, mako and swaync: not installed; `doctor` flags any activatable one. *Today:* `setup` masks swaync's unit, and `tide-shell` exports `TIDE_NOTIFICATIONS=1` so `conf`'s theme daemon skips swaync |
| Tray host (`org.kde.StatusNotifierWatcher`) | tide. *Today (M2):* waybar's tray, when waybar is the bar (`TIDE_BAR`) | `tide.service`, before any app | `nm-applet`, `blueman-applet`, `xembedsniproxy` not run |
| Polkit agent | tide (`Quickshell.Services.Polkit`). *Today (M2):* the first agent `tide-shell` finds, hyprpolkitagent, polkit-gnome's or KDE's, unless `TIDE_POLKIT=1` | `tide.service` | polkit-gnome's and KDE's agents not run; the packaged `hyprpolkitagent.service` is skipped in tide's sessions by a drop-in |
| Lock screen | `tide-lock`, a separate Quickshell process with the same QML (`WlSessionLock` + PAM service `tide-lock`) | hypridle's `lock_cmd`, on logind's `Lock` signal → `tide-lock.service` | hyprlock runs only as the lock's fallback (§10) |
| Idle timeline, `org.freedesktop.ScreenSaver`, logind lock and sleep bridge | hypridle (§10) | `hypridle.service` | swayidle not run; the shell does not time idle |
| Screen-share picker | tide, via xdph `custom_picker_binary`; in tidewm's session, xdg-desktop-portal-wlr's chooser, `tide-share-picker --dmenu` (§12) | the portal, on demand | `hyprland-share-picker`, which runs only where no tide shell does (§12) |
| System and session buses | dbus-broker (§5.4) | `dbus.service`, its alias, in the system and user managers | dbus-daemon: the installer enables dbus-broker where the distro keeps dbus-daemon |
| Portals | `xdg-desktop-portal` + `-hyprland` + `-gtk` | D-Bus activation | `-kde`, `-gnome`, `-wlr` never selected: `tide-portals.conf` names `hyprland;gtk`. tidewm's session (§5.3) reads `tidewm-portals.conf`, `wlr;gtk`, instead |
| Theme schedule | tide | `tide.service` | `theme-daemon.sh` retired. *Today (M2):* conf's `theme-daemon.sh` still runs where it's installed (`TIDE_THEME_DAEMON`), to restart swaync, and waybar when that's the bar, in the new style |
| Audio | PipeWire + WirePlumber | their own socket units | PulseAudio |
| Network, Bluetooth | NetworkManager, BlueZ (system) | system units | tray applets |
| Network passwords (NetworkManager's secret agent), and Bluetooth pairing (BlueZ's agent) | `tide-agent`, asking through the shell (§5.6) | the shell, unless `TIDE_AGENT=0` | nm-applet skipped by autostart while the shell's agent runs, and stood aside for when it runs anyway |
| Secrets | gnome-keyring, unlocked by PAM at login | greetd PAM + `gnome-keyring-daemon.socket` | KWallet in this session |
| SSH agent | OpenSSH `ssh-agent`, with `tide-ssh-askpass` and keyring preload (§5.7) | `tide-ssh-agent.service`, unless `TIDE_SSH_AGENT=0` or another live `SSH_AUTH_SOCK` exists | stands aside for existing corporate or custom agents; never started in Plasma |
| Lid, power button | logind's defaults (`HandleLidSwitch=suspend`, `HandleLidSwitchDocked=ignore`), plus a Hyprland `bindl` pair on the lid switch: closing it with an external monitor attached disables the internal panel, and opening it re-enables the panel with its configured mode and returns the panel's workspaces to it | logind / Hyprland | `lid.sh`'s own suspend logic, and the `HandleLidSwitch=ignore` drop-in the old `setup-hypr` installed |
| "Show in folder" (`org.freedesktop.FileManager1`), planned (§16.2) | Nautilus | D-Bus activation via tide's user-level service file → `tide-filemanager.service`, whose launcher picks Dolphin under Plasma and which stops with the session | the arbitrary pick between Dolphin's and Nautilus's system activation files. *Today:* tide installs neither file nor unit, so the bus still picks one of those |
| Terminal for `Terminal=true` apps | kitty, via `xdg-terminal-exec` | on demand | GLib's fallback list (Konsole) |
| Clipboard history | `tide clipboard store`, encrypted under a key in the keyring (§8.4) | `tide-clipboard.service` | other clipboard managers aren't started |
| Input method, for accents on a held letter | fcitx5 with `tide-accents` (§8.6) | `tide-fcitx5.service`, unless `TIDE_IME=0` | fcitx5's own autostart entry, which the installer hides |
| Apps | you | `tide launch` from keybinds and the launcher, which waits for the shell to be ready, then runs `uwsm app --` (§5.4) | — |

**M2 transitional shell.** Until the Quickshell shell lands (M3 and M4),
`tide.service` runs `tide-shell` instead of `qs -c tide`. It runs each
owner in the unit's cgroup:

- **The bar** (`TIDE_BAR`). The Quickshell bar (`qs -c tide`) when
  Quickshell 0.3 or newer and the shell are installed, and waybar
  otherwise. An older `qs` can't load the bar (§3.2), so the shell logs
  its version and runs waybar, and `doctor` reports it. Once swaync owns
  the notification name, the shell also sends a critical notification:
  "tide's bar couldn't start", with the version and the fix. If it can't
  send it, it logs why.
- **Notifications** (`TIDE_NOTIFICATIONS`). With the Quickshell bar, the
  shell is the notification server by default (`tide-shell` exports
  `TIDE_NOTIFICATIONS=1`, so `conf`'s theme daemon skips swaync, and no
  swaync starts). With waybar or `TIDE_NOTIFICATIONS=0`, `conf`'s theme
  daemon runs swaync (or `tide-shell` starts it itself when there is no
  theme daemon).
- **Light and dark.** With the Quickshell bar they still switch, as the
  Quickshell shell sets them (§15). With waybar's, they switch only where
  `conf`'s theme daemon runs.
- **The polkit agent** (`TIDE_POLKIT`). The first one it finds:
  hyprpolkitagent, polkit-gnome's, then KDE's, which is always installed
  (§5.5).
  - Its registration isn't observable from a script, so it isn't waited
    for.
  - Its exit doesn't fail the unit, either. An agent exits at once when
    another already holds the session, and failing the unit for that
    restarted the bar in a loop at login.
  - **The backoff.** The shell starts the agent alone again instead,
    after 5 s, doubling to once a minute. So it takes over when the other
    agent goes, and comes back after a crash. `doctor` names the other
    agent. Every agent tide runs keeps this backoff.
  - With `TIDE_POLKIT=1` the Quickshell shell is the agent
    (`Quickshell.Services.Polkit`), opt-in until it has run in a live
    session, and `tide-shell` starts no other. Under waybar, where the
    shell doesn't run, it still starts the agent it finds. The shell's
    agent isn't in the ready check yet either. It keeps the backoff:
    polkitd lets one agent register per session, and Quickshell 0.3.1 only
    logs a refusal, so a registration that hasn't happened 5 s on counts as
    refused.
  - Quickshell's polkit module is optional at build time
    (`-DSERVICE_POLKIT=OFF`, Quickshell 0.3.1's `BUILD.md`), and a missing
    module fails every file that imports it. So the agent is a file of its
    own, loaded only with `TIDE_POLKIT=1`, and a Quickshell built without
    polkit still runs the shell when the agent is off. With it on, `tide
    doctor` asks the shell (`qs -c tide ipc call polkit status`) whether
    its agent was made and registered, since `tide-shell` then starts no
    other.
- **The wallpaper**, with waybar's bar: swww, or swaybg where swww isn't
  packaged, supervised but not waited for. The Quickshell shell draws its
  own (§15).
- **Input.** It runs tide's `apply-input.sh` once, which Hyprland's
  autostart ran before it shrank to `uwsm finalize`. Then it starts tide's
  `watch-input.sh` for the session. Hyprland has no event for a new
  device, so that listens to udev and runs `apply-input.sh` again when a
  mouse, touchpad or keyboard is plugged in, such as through a KVM switch.
  In tidewm's session it follows tidewm's `input` event instead, through
  `tide-msg --subscribe input` (§16). Either script missing is logged,
  with what it costs; the session goes on.
- **Ready.** It reports ready once swaync (or the shell) owns
  `org.freedesktop.Notifications` and the bar's tray owns
  `org.kde.StatusNotifierWatcher`, each from inside the unit. It waits
  12 s (`TIDE_SHELL_WAIT`).
  - A tray that hasn't appeared by then fails the start: the bar didn't
    come up.
  - A notification server that hasn't doesn't, once the tray is there.
    Failing would have systemd kill a working bar, three times, and end in
    the fallback terminal. The shell reports ready, logs the missing name,
    who should own it and what the bus last said, and goes on without
    notifications. It looks for the owner for 60 s more
    (`TIDE_SHELL_LATE_WAIT`), and logs when it appears, or that it hasn't.
    `doctor` reports a missing owner at any time.
  - A start that gives up, and one that goes on without notifications,
    also log what the unit was running: each process in its cgroup, with
    its age and command line, so one that was stuck is named.
  - A `TIDE_THEME_DAEMON` that isn't there, or no swaync or waybar where
    one is needed, fails the start.

### 5.3 Start order

```mermaid
flowchart TD
  G[greetd + tide greeter] -->|PAM: auth, unlock keyring| U["uwsm start -e -D tide:Hyprland -- tide-hyprland"]
  U --> W["wayland-wm@tide\x2dhyprland.service (Hyprland)"]
  W -->|"exec-once: the splash, then uwsm finalize"| GS[graphical-session.target]
  GS --> Q["tide.service: bar, launcher, notifications, tray watcher, polkit agent"]
  GS --> I["hypridle.service (Type=dbus: ready once it owns org.freedesktop.ScreenSaver)"]
  I -->|"lock_cmd, on logind Lock"| L["tide-lock.service (on demand)"]
  I -->|Before=| Q
  Q -->|Before=| A["xdg-desktop-autostart.target (allowlist only)"]
  A --> APPS[apps via uwsm app]
```

- **A splash covers the wait** (maintainer, 2026-11-11). Hyprland's
  empty gray background showed for as long as the shell took to start.
  Now the session's first command is `shell/splash.qml`: on every
  monitor, your wallpaper blurred as on the lock (the greeter's copy of
  your look, §11), the hostname, "Starting tide" and a sliding dot.
  - It asks `systemctl --user is-active tide.service` each second, and
    goes once the shell is ready or has failed (the fallback's terminal
    then shows), or after 2 minutes whatever happens.
  - After 10 seconds it says "Still starting tide".
  - The journal gets, as `tide-splash`, each of those with how long it
    took, so a slow start is measured.
  - It takes no keys.
  - tidewm's session starts it too, first in tidewm's startup command
    (`bin/tide-tidewm`), in the background (maintainer, 2026-11-13).
- **A boot splash comes before it** (maintainer, 2026-11-13), with
  `tide-setup --splash`: a Plymouth theme, `plymouth/tide`, of tide's logo
  and name on black, with a spinner under them. Every screen from power on
  to the screensaver is in `docs/mocks/startup.png`.
  - It's drawn by Plymouth's own `two-step` plugin, from images
    `plymouth/render.js` draws (`make splash-images`). No script runs at
    boot.
  - The background is black from the initramfs on, as is the greeter's
    first frame, so neither shows a flash.
  - An encrypted disk asks for its passphrase in the spinner's place.
    Plymouth draws the field, then the prompt under it, then the keyboard
    layout and "Caps Lock is on" in a row. The login screen and the lock
    copy that order (§10). The layout's name comes from the distro's own
    `keymap-render.png`, copied from its spinner theme, since it must match
    the Plymouth that draws it. Plymouth can't tell when there's no
    keyboard, so the splash never says so.
  - Restart and shut down show it too.
  - setup installs Plymouth with the plugin, then the theme (`make
    install-splash`), makes it the default and rebuilds the initramfs. On
    Debian and Ubuntu the default is the `default.plymouth` alternative,
    and a `Theme=` in `plymouthd.conf` is changed to tide's, since it
    wins. On Fedora and Arch it's `plymouth-set-default-theme`. A run that
    finds the theme and the default in place rebuilds nothing, unless a
    note in `/var/lib/setup-tide` says the last run's rebuild didn't
    finish.
  - It warns when the kernel command line has no `splash` (or Fedora's
    `rhgb`), and on Arch when mkinitcpio's `HOOKS` has no `plymouth`:
    either way the boot shows text.
  - With greetd running tide's greeter, greetd ends the splash, as GDM
    does (maintainer, 2026-11-15). The splash stays up until greetd
    starts, and the greeter covers it. Without `--splash`, or with any
    other display manager, Plymouth quits plainly at the end of the boot,
    and the text console shows briefly before the login screen. What
    setup writes, from the next boot:
    - greetd runs on VT 1, where Plymouth draws, as upstream's unit and
      GDM do. A drop-in for greetd's unit, `tide-vt.conf`, keeps getty
      off VT 1 (`Conflicts=` and `After=getty@tty1.service`), and
      greetd's config says `vt = 1`. This one is written whenever setup
      runs greetd, `--splash` or not. Debian's and Ubuntu's unit keeps
      getty off VT 7 too; that stays, since logind starts no getty there
      (`NAutoVTs=6`).
    - With `--splash` and Plymouth installed, a second drop-in,
      `tide-splash.conf`, has greetd take over Plymouth's quit:
      `Conflicts=plymouth-quit.service plymouth-quit-wait.service`.
      systemd drops a unit's start when another unit it conflicts with
      starts in the same transaction, unless it's needed
      (`delete_one_unmergeable_job()` in `src/core/transaction.c`), so
      neither runs at boot.
    - Dropping `plymouth-quit-wait.service` matters: it waits until
      Plymouth quits (`plymouth --wait`, with no timeout), and greetd's
      unit, upstream's and Debian's, comes after it. A drop-in can't
      remove an `After=` (`systemd.unit(5)`), so the conflict takes it
      out of the boot. GDM's unit leaves it out for the same reason.
    - Before greetd starts, as root, `ExecStartPre=-plymouth deactivate`:
      Plymouth stops drawing, closes VT 1 and drops DRM master, so the
      greeter's compositor can take the screen, and the last frame stays
      up until it does (`deactivate_splash()` in Plymouth's `src/main.c`,
      `deactivate()` in its DRM plugin). GDM does the same before its
      display server starts.
    - Once the greeter is on screen, it leaves a file in its runtime
      directory, `/run/user/UID/tide-greeter-shown`, which only greetd's
      user can write. Quickshell writes it when the greeter's window is
      first shown (`shell/greeter.qml`), on tidewm and Hyprland alike. A
      root path unit, `tide-greeter-shown.path`, sees it and runs
      `plymouth quit --retain-splash`, once a boot. The greeter can't do
      that itself: plymouthd refuses every request from a user other
      than root (`ply_boot_connection_on_request()` in
      `src/ply-boot-server.c`).
    - A timer, `tide-splash-quit.timer`, runs a plain `plymouth quit` 20 s
      after greetd starts (it's ordered after greetd, since `Wants=` orders
      nothing and greetd may first wait on other units), so a greeter that never shows can't leave
      Plymouth running. 20 s leaves the greeter time to start its
      compositor and Quickshell from a cold disk, and is what
      `plymouth-quit.service` gives its own quit. GDM's is 10 s, but from
      later on, once its login screen's session has registered.
    - When greetd fails, `OnFailure=tide-splash-quit.service` quits
      Plymouth too. That isn't GDM's `plymouth-quit.service`: greetd
      conflicts with it, so starting it would stop greetd, and a stop
      cancels a pending restart (`service_stop()` in
      `src/core/service.c`).
    - The units run `plymouth` as root at boot, so setup finds it only in
      root's own directories (`/usr/sbin:/usr/bin:/sbin:/bin`), not the
      PATH it was run with, and only if root alone can change it and
      every directory above it. Otherwise it writes none of this, says
      why, and Plymouth quits before the login screen as before.
    - Once deactivated, Plymouth's quit leaves VT 1 alone either way: it
      closed the terminal on deactivating (`deactivate_console()`).
    - greetd still puts VT 1 in text mode and clears it before starting
      the greeter (`session/worker.rs`), so the cleared console may show
      for the moment between that and the greeter's compositor's first
      frame. Only a real boot shows how long.
    - Removing greetd as the display manager removes both drop-ins and
      the units; a run without `--splash` removes `tide-splash.conf` and
      the units, and greetd stays on VT 1.
    - The sources are Plymouth 24.004.60+git20250831, greetd 0.10.3
      (Debian's -7), systemd 261 and GDM 51, Ubuntu's.
  - Plymouth's own quit with `--retain-splash`, as setup first had it
    (`tide-retain-splash.conf`, 2026-11-14), broke Ubuntu's boot, and
    setup removes it. Why, from the source of Plymouth, greetd, Linux 7.0
    and systemd:
    - Plymouth draws on VT 1, which it puts in graphics mode
      (`KD_GRAPHICS`). Quitting with `--retain-splash` skips putting it
      back in text mode, but still hands VT switching back to the kernel
      (`VT_AUTO`): `quit_splash()` and `ply_terminal_close()`.
    - Linux drops every switch away from a VT in graphics mode under
      `VT_AUTO`, with no error: `set_console()` in `drivers/tty/vt/vt.c`.
      That covers an ioctl's switch and Ctrl+Alt+F7's.
    - greetd ran the greeter on Debian's and Ubuntu's VT 7. Its session
      process puts that VT in text mode, then switches to it
      (`VT_SETACTIVATE`) and waits (`VT_WAITACTIVE`). From VT 1 left in
      graphics mode, the switch to VT 7 is dropped.
    - What frees VT 1 is `getty@tty1.service`: systemd puts its VT in text
      mode (`TTYReset=yes`) once `plymouth-quit-wait.service` is done. So
      the screen stayed on the splash, or showed VT 1's login prompt,
      until you switched to VT 7 yourself.
- **The session entry** is `tide.desktop` in `wayland-sessions`, so
  the current display manager lists it too (M2).
- **Each entry's `Exec` is `tide-session hyprland`, `tide-session
  tidewm` or `tide-session tidesway`**, plain words. GDM puts `Exec`
  inside double quotes of its own, unescaped, and SDDM splits it on spaces with no quoting, so a quote in
  `Exec` breaks the command before anything runs: `-N "tide (tidewm)"`
  logged in and straight back out, with nothing in the journal.
  `tide-session` runs the `uwsm start` below, and logs what it ran, uwsm's
  output and how it ended, to the journal as `tide-session`.
- **The login goes straight from the greeter to the desktop**
  (maintainer, 2026-11-13). Under greetd, the session starts on a text
  console, which showed `tide-session`'s first line and a cursor until
  Hyprland drew. Now only a problem goes to stderr; the rest goes to the
  journal alone. On a text console, `tide-session` clears it and hides the
  cursor first, and shows the cursor again when the session ends. The
  login goes greeter, black, then the session's splash (above).
- **The greeter leaves nothing on the console** (maintainer, 2026-11-14).
  greetd runs it on the same text console. Its compositor's log and its
  own lines went there, and showed for a moment as the greeter ended,
  before the session cleared it. On a console, `tide-greeter` now clears
  it with the cursor hidden, then runs under `systemd-cat`, so all of it
  goes to the journal as `tide-greeter`. A greeter that fails brings the
  console back, with its cursor, for agreety's text login.
- **A login starts clean.** The user manager can outlive a logout
  (lingering, a shpool session, or a login straight after), and with it
  the last session's failed units. A shell that hit its start limit
  there is refused its start for the rest of the two minutes (§5.3, below), so the new session
  went straight to the fallback terminal. `tide-session` first runs
  `systemctl --user reset-failed` for tide's units and hypridle, which
  clears the failed state and the start limit's count (systemctl(1)). It
  never stops the login: a failure is logged. Units that aren't loaded, and
  no user manager yet, are normal and only logged at debug level.
- **`-e -D tide:Hyprland`** sets `XDG_CURRENT_DESKTOP` to exactly that;
  without `-e`, uwsm appends to names from other sources.
- **`tide-hyprland`** is a wrapper that execs `start-hyprland`,
  Hyprland's crash watchdog, or `Hyprland` where that's missing. uwsm names a
  session after its compositor command, so the wrapper gives tide
  its own session target, `wayland-session@tide\x2dhyprland.target`:
  uwsm escapes the command's name for the unit name, as `systemd-escape`
  does, so its `-` is `\x2d`. A target named with a plain `-` is another
  unit, which nothing starts. A
  plain Hyprland login gets `wayland-session@hyprland.desktop.target`
  instead, and starts none of tide's units.
- **A login says how far it got.** `tide-hyprland` and `tide-tidewm` log
  each step to stderr and the journal, under their own names: the session
  starting, then the compositor and its arguments. tidewm's startup command
  logs that tidewm is up before it tells uwsm. So `journalctl -b -t
  tide-tidewm` shows where a login that never reached a desktop stopped.
- **Every part leaves a trace that outlasts it** (maintainer,
  2026-11-11). Each process tide starts, the greeter's included, logs that
  it started, that it ended and how, and any error, where it survives a
  logout and a reboot: the journal, or a file under `~/.local/state`.
  Never only `$XDG_RUNTIME_DIR` or `/tmp`, which go at logout.
  - Hyprland's own log is a file in the runtime directory, so tide's and
    the greeter's configs turn on `debug:enable_stdout_logs`. Its stdout is
    the journal's: uwsm's `wayland-wm@` unit, and greetd's. Hyprland
    stops writing to stdout once its config has loaded unless that setting
    is on, so the session config (`session.lua`) and tide's `hyprland.lua`
    set it first, before anything that can fail. A login whose config
    stops part-way is the one whose log is needed.
  - Hyprland sends what `exec` starts to `/dev/null`, so the greeter's
    command pipes Quickshell's output through `systemd-cat`. In the tide
    session, a key's command, `uwsm finalize` and the input script run
    under `systemd-cat` too: the journal gets a line as each starts, its
    output, and how it ended, as `tide-keys`, `tide-hyprland` and
    `tide-input`.
- **Nothing holds up telling uwsm the session is ready.** uwsm ends a
  session that never says so. In tidewm's session, going to home (§6.5)
  before that is given 5 seconds (`tide-msg` has no limit of its own),
  and a failed `uwsm finalize` is logged.
- **A shell that can't run leaves a terminal, not an empty session.**
  `tide.service` gives up after three failed starts in two minutes, wide
  enough that 15-second start timeouts can't restart it forever, and its
  `OnFailure=` starts `tide-shell-fallback.service`. With
  `RestartMode=direct`, a failure that the next start recovers from
  doesn't start the fallback. The fallback opens the first terminal there
  is, saying the shell didn't start and that Super+Shift+E
  logs out, with the shell's status and log, then a shell to fix it from.
  It runs only in a tide session. It first starts waybar, where installed,
  as the transient unit `tide-bar-fallback`, so there's a bar meanwhile; it
  stops when `tide.service` starts again (`Conflicts=`).
- **The fallback bar has tide's config.** `tide-waybar` runs waybar for
  both fallbacks, the one above and `tide-shell`'s where Quickshell can't
  run. A `~/.config/waybar/config` or `config.jsonc` of your own is
  waybar's to read. Without one it gets tide's, which `make install` puts
  beside it: `tide-hyprland.jsonc` or `tide-tidewm.jsonc`, with
  `tide.css`. The distro's default is written for sway and shows little
  on Hyprland. tide's has the workspaces (Hyprland's module, or sway's
  over tidewm's IPC), a clock, the tray, the network, the volume and the
  battery, and says tide's bar isn't running.
- **A Hyprland too old for tide's config never gets a tide session.**
  Before 0.56.2, Hyprland can't run tide's `hypr/hyprland.lua`, and comes
  up with its own banner and no tide keys or bar. So:
  - `tide-hyprland` won't start one. It logs why, and the login screen
    comes back.
  - `install/tide-setup` checks the session's Hyprland last. If it's too
    old, as where the distro's toolchain can't build 0.57.1, the run fails
    saying so, and the tide session's entry comes off the login screen,
    even with `--ignore-errors`. tide (tidewm) keeps its own entry. A
    later run with a Hyprland new enough puts it back.
- **tidewm's session** (§3.6) is an option beside Hyprland's, not the
  default. Here is how it differs.
  - **Its entry and target.** `tide-tidewm.desktop`, listed as "tide
    (tidewm)" only where tidewm is installed, runs `uwsm start -e -D
    tidewm:tide -- tide-tidewm`. The wrapper execs tidewm with `uwsm
    finalize SWAYSOCK I3SOCK` as its startup command, so the session gets
    its own target, `wayland-session@tide\x2dtidewm.target`, and tidewm's
    IPC socket. Quickshell's I3 client reads `I3SOCK` first, so it's
    handed on too: tidewm's own, or `SWAYSOCK`'s value from a tidewm that
    sets none, which replaces one the user manager kept from an earlier
    session.
  - **A clean environment.** The wrapper starts tidewm without
    `WAYLAND_DISPLAY`, `DISPLAY`, `SWAYSOCK`, `I3SOCK` and
    `HYPRLAND_INSTANCE_SIGNATURE`, and logs any it dropped. An earlier
    session can leave them, and wlroots runs a compositor that sees
    `WAYLAND_DISPLAY` or `DISPLAY` as a window in that display.
  - **Portals** (§12). tidewm comes first in `XDG_CURRENT_DESKTOP`.
    xdg-desktop-portal reads the first file it finds for any of the
    session's names, trying each name in a directory before the next
    directory, so tide installs `tidewm-portals.conf` (wlr, then gtk)
    beside `tide-portals.conf`. `tide doctor` checks
    xdg-desktop-portal-wlr is installed there, by its `wlr.portal` file.
  - **Units.** tide's units, hypridle and the autostart allowlist take any
    `XDG_CURRENT_DESKTOP` with `tide` in it.
  - **IPC.** `tide` and `tide-grant` record grants, read the focused
    workspace, and ask whether a polkit prompt may take the keyboard
    (`tide prompt-focus`, from GET_SEATS's `prompt_may_focus`). They do it
    over tidewm's IPC, through `tide-msg`, a small client of sway's
    protocol.
  - **The shell.** It asks tidewm which monitor has focus and which
    workspaces there are, through Quickshell's I3 module. So its popups,
    prompts, OSD and launcher open on the focused monitor, and the bar,
    the switcher and the name prompt list tidewm's workspaces, one per
    name, and go to them.
    - Its windows come from tidewm's `GET_TREE`, asked through
      `tide-msg`, and window events (`TidewmData.qml`). They give the
      bar's icons and title and the switcher's Windows tab, which focus,
      bring back and maximize them.
    - Its marks (§14.4) come from tidewm's window events too: a window
      tidewm marks urgent is the guard's. Notifications' marks are kept as
      on Hyprland, but tidewm's guard isn't told them.
    - The name prompt (§6.5) takes new windows from them, judging each by
      the window its first `focus` event carries. It moves a window or
      closes it there with `move to workspace number` and `kill`.
    - Super+Z minimizes with tidewm's own `minimize` (§6.7).
    - What else the shell takes from Hyprland's events is still
      Hyprland's. The shell asks Hyprland nothing there, and tells no
      layout of the bar's popovers (§6.6): tidewm drags the edge itself,
      and passes a press over a popup to it.
  - **Settings pages** (§16). Each writes a file in `~/.config/tidewm/`
    that tide's tidewm config (`tidewm/tide.conf`) includes, and applies
    it with `tide-msg reload`.
    - The Mouse, Touchpad and Keyboard pages write `tide-input.conf`,
      tidewm's `input type:` lines. A mouse's acceleration is libinput's
      adaptive profile there, or flat at 0, since tidewm has no curve. A
      device's own settings are an `input` block naming it as Hyprland
      does, which tidewm takes too, and the pages list tidewm's devices by
      those names, from its `GET_INPUTS`. tidewm's `type:pointer` is
      anything that can't tap, a laptop's pointing stick included, so
      `apply-input.sh` gives those the touchpad's settings in
      `tide-devices.conf`.
    - The Appearance page's dimming strength (§6.2) is
      `tide-appearance.conf`'s `dim_inactive`.
    - The Displays page writes `tide-outputs.conf`, an `output` line for
      each monitor, with its scale and place. Each is named by the
      description it has on Hyprland, which tidewm takes too. The page
      lists the monitors tidewm's `GET_OUTPUTS` gives.
    - The Layouts page writes `tide-layouts.conf`, tidewm's layout lines.
      A reload that changes the layouts' defaults starts every
      workspace's from them again there, as `tide_layout.reload()` does,
      but one for another page leaves them be.
    - The Floating page writes `tide-floating.conf`: the built-in dialog
      rules (§6.4), and two `for_window` lines a rule, one for a Wayland
      window's app ID and one for an X11 window's class, which tidewm
      keeps apart as sway does. tidewm matches with PCRE2, which reads the
      page's patterns as Hyprland's RE2 does but for `\v`, `\b` and `\B`.
      So each is the same pattern with those spelled out as RE2 means
      them, anchored to match the whole class and title as Hyprland does.
      It floats the open windows a new rule covers too. `ipc call
      floating remember` fills the page in for tidewm's focused window,
      but tide's tidewm config doesn't bind it to Super+Alt+F yet.
  - **Home** (§6.5) is the shell's to keep there, as tidewm's config
    can't know its name. `tide-tidewm` starts tidewm on it and keeps it,
    by the name the shell last wrote to `tide-workspaces.lua`, and the
    shell keeps it from then on, with `persist workspace`. tidewm's window
    rules (`for_window`) name a workspace, but its config can't know
    home's name, which the shell can change. So the shell is home's apps'
    rule there: a window of one of them that opens elsewhere is sent home
    as it opens, unfollowed, as Hyprland's rule sends it, and one that
    opened before the shell knew its app is sent once it does.
  - **Errors.** The bar warns of tidewm's config errors (§7.4). `tide
    doctor` counts bars, reports config errors and checks home from
    tidewm's `GET_OUTPUTS`, `GET_CONFIG` and `GET_WORKSPACES` there.
- **tidesway's session** is tidewm's, with tidesway (mikelward/tidesway,
  tide's fork of sway) run in tidewm's place: `tide-tidesway.desktop`,
  listed as "tide (tidesway)" only where a `tidesway` command is
  installed. tidesway takes tidewm's `-s` and `-c`, reads tidewm's config
  and speaks its IPC, so nothing else differs. It runs `uwsm start -e -D
  tidewm:tidesway:tide -- tide-tidewm --tidesway`. uwsm names a session
  after its compositor command, not that command's arguments (its
  README, "Syntax and behavior"), so the target, the units on it and
  `tide doctor`'s checks are tidewm's. tidewm stays first in
  `XDG_CURRENT_DESKTOP`, so the portals and the shell are tidewm's too;
  `tidesway` there is how the shell can tell the two apart.
  tidesway runs swaybg only for an `output ... bg` line, where sway runs
  one always; it would run in the compositor's unit, beside the shell's
  wallpaper, so `tide doctor` names one there and what starts it.
  `install/tide-setup` builds tidesway's latest `main` by default, unless
  given `--no-tidesway` (while Hyprland and tidewm are opt-in via
  `--hyprland` and `--tidewm`): with meson, into `/opt/tidesway`, with only
  its `tidesway` command linked onto `PATH`, so a distro's `sway` stays the
  one `sway` names. Where the distro has no wlroots 0.20, it builds one
  into tidesway's build too. It installs the entry where a `tidesway` that
  runs is (`tidesway -v`, its sway's `--version`).

### 5.4 Guards that keep it that way

- **Scoped units.** tide's units are `WantedBy=` the tide
  sessions' targets (`wayland-session@tide\x2dhyprland.target`, and
  `wayland-session@tide\x2dtidewm.target` for tidewm's, §5.3) and
  `PartOf=graphical-session.target`, never plainly
  `WantedBy=graphical-session.target`. Plasma also reaches that target, and
  that is exactly how swaync leaked into KDE. Nothing tide installs
  starts in a KDE session but the launcher's own process, which
  `setup-kde` turns on (§8.5). The planned "Show in folder" service
  (§5.2) would be a second: it's user-level, so it answers in every
  session, and opens Dolphin under Plasma.
- **Owners before clients.** `tide.service` is
  `Before=xdg-desktop-autostart.target`, and it counts as started only once
  the shell says every owner it hosts is ready. hypridle, the one owner
  outside the shell, comes first.
  - The `hypridle.service` drop-in makes it `Type=dbus` with
    `BusName=org.freedesktop.ScreenSaver`, so it counts as started only once
    it owns the name, and `tide.service` is `After=` and `Wants=` it.
    Chrome uses the D-Bus inhibitor only if that name is already owned, so
    an app started before hypridle would silently lose its inhibits.
  - The drop-in also runs hypridle only in the tide session, through an
    `ExecCondition=` on `XDG_CURRENT_DESKTOP`. Distro packages enable
    `hypridle.service` for every session, and under Plasma, which owns the
    ScreenSaver name itself, it would time out and restart forever.
  - Both autostart and `tide launch` wait for `tide.service`,
    so they wait for hypridle too. If hypridle fails, the shell still
    starts (`Wants=`, not `Requires=`), and `doctor` reports it.
  - The unit is `Type=notify` with `NotifyAccess=all`. Ordering alone
    isn't enough, because a plain service is "started" the moment `qs` is
    launched.
  - The shell runs `systemd-notify --ready` only after both of these
    report ready:
    - the notification server owns `org.freedesktop.Notifications`;
    - the tray owns `org.kde.StatusNotifierWatcher`.

    The polkit agent isn't waited for yet, the shell's included (§5.2,
    `TODO.md`). It's planned to join once the shell's agent is the
    default: ready once it has registered with polkitd, or found that
    another agent already holds the session. That won't be a failure: the
    shell will report ready, retry the agent with the backoff (§5.2), and
    `doctor` will name the other agent. Waiting on a list of names from
    outside would miss any owner that isn't a name, like the polkit agent.
    The shell is the one place that knows when all of its jobs are up.
  - `TimeoutStartSec=15`: a shell that never gets ready fails the unit,
    and its log says which owner didn't report.
  - So no app starts before the owners exist, and D-Bus activation never
    gets the chance to start a stray daemon. A job added to the shell later
    joins the same ready check.
  - One exception, in the M2 shell (§5.2): a notification server that's
    still missing after the wait, with the tray up, doesn't fail the
    shell. Apps then start with no notification server, until it appears.
    A notification sent meanwhile fails, or starts whatever D-Bus can
    activate for the name, which `setup` masks and `doctor` reports.
- **A logout doesn't hold up the next login.** `uwsm start` refuses while
  `graphical-session.target` is active (its `is_active` check), and the
  target stays active until the units ordered after it have stopped.
  tide's units have nothing to tidy up: a stop kills the cgroup. So each
  sets `TimeoutStopSec=5`, and the hypridle drop-in does too. At
  systemd's default, a process slow to die held the target for 90 s, and
  a login straight after a logout came back to the login screen.
- **dbus-broker runs the buses, not dbus-daemon.** A login straight after
  a logout, on 2026-11-12, waited 2 minutes for the portal:
  - As Hyprland exited, its portal asked the session bus for its GTK
    backend. systemd started `xdg-desktop-portal-gtk`, which failed at
    once, as the display was gone.
  - dbus-daemon never heard of the failure. It held the request for its
    full `service_start_timeout`, 120 s on the session bus.
  - The new session's portal asked for the same name 19 s later and
    joined that wait. It gave up first, with no working backend, and each
    app then waited 25 s per portal call. uwsm's own log suggests
    dbus-broker.
  - dbus-broker's launcher watches the job it asks systemd for, and the
    unit, and fails a pending request as soon as either fails.

  Fedora and Arch use dbus-broker already. Debian and Ubuntu package it
  but keep dbus-daemon. So the installer, finding dbus-daemon behind the
  system's or the user managers' `dbus.service`, installs `dbus-broker`
  and enables its units: `systemctl enable --no-reload` for the system,
  `systemctl --global enable` for every user. Each unit has
  `Alias=dbus.service`, and the alias in `/etc` comes before
  dbus-daemon's unit; Debian's package enables both as it installs,
  too. Nothing is stopped or restarted. The bus can't be swapped under a
  running session, so the switch takes effect at the next boot, and the
  installer says so. Under `--no-sudo`, or where it can't, it warns what
  dbus-daemon costs. `tide doctor` reports a session bus that is still
  dbus-daemon's.
- **Two `exec-once`s.** Hyprland's config starts nothing but the splash
  and `uwsm finalize`, and tide's `hypr/hyprland_test.lua` asserts it.
  The splash has to show before the session's units start, so it can't be one.
- **Autostart is an allowlist.** XDG autostart entries run in tide only
  if they are on its list: `nm-applet` while the shell's agent isn't
  running, plus any desktop IDs in `~/.config/tide/autostart`. Everything
  else is skipped in tide and still runs under KDE. `doctor` reports any
  that ran anyway.
  - **Leftovers are stopped.** The user manager can outlive a logout
    (§5.3, "A login starts clean"), and so can the autostart units it ran,
    which never met the list. Once the shell is up, `tide.service`
    runs `tide autostart-sweep`, which stops each one still running from
    before this session that the list skips now. A unit started this
    session is left alone, since the list let it start.
  - `nm-applet` is NetworkManager's secret agent wherever `tide-agent`
    (§5.6) isn't. `tide autostart-allowed` asks the shell (`ipc call
    agent status`): no Quickshell shell answering means waybar is the bar
    (`TIDE_BAR=waybar`, or `tide-shell`'s fallback from a missing or old
    Quickshell), and nm-applet runs. So it does with `TIDE_AGENT=0`, or a
    `tide-agent` that couldn't start. Listing it starts it anyway, and
    `tide-agent` then stands aside. Its autostart entry uses the X11 tray
    icon, which tide doesn't show, so the bar's network icon is the only
    one.
  - `blueman` isn't on the list: the bar draws Bluetooth. blueman-manager,
    which pairs a device (§7.4), starts blueman's applet, the pairing
    agent, over D-Bus while it's open.
  - One prefix drop-in, `app-.service.d/tide-autostart.conf`, reaches
    every `app-*@autostart.service`, so an entry a package adds later is
    covered without a per-entry file. Its `ExecCondition=` asks
    `tide autostart-allowed` only for autostart units in the
    tide session; every other `app-*.service`, and every unit under
    KDE, passes after a shell `case`. `ConditionEnvironment=` can't express
    the session test, because it matches the variable's whole value.
  - This covers other desktops' autostarted polkit agents (MATE, GNOME,
    LXDE, Xfce), which polkit's one-agent-per-session rule would let break
    the shell's. The shell's own search falls back to KDE's agent, which is
    always installed (§5.5), so the legacy agents are never needed.
- **`XDG_CURRENT_DESKTOP=tide:Hyprland`.**
  - xdg-desktop-portal reads `tide-portals.conf` first, which names the
    backends explicitly.
  - Autostart `OnlyShowIn=Hyprland` entries still match.
  - tide's own entries can say `OnlyShowIn=tide`.
- **Apps outlive the shell.** Keybinds and the launcher start apps through
  `tide launch`, which ends in `uwsm app --`. That puts them in
  `app-graphical.slice`, so restarting or crashing the shell never takes an
  app with it.
- **Key-bound launches wait for the shell too.** Autostart waits for the
  shell's ready signal, and so does `tide launch`: a key pressed in
  the first second after login can't start an app before the notification
  and tray owners exist.
  - `systemctl --user start tide.service` blocks until the shell
    reports ready. A shell that's already up isn't started
    (`is-active`), so a launch later in the session costs one question.
  - A shell that has failed for good isn't started either. Each app key
    would wait out a whole start, 15 s, and the start would stop the
    fallback's bar (`Conflicts=`), which nothing brings back. The app
    launches at once, and the log says how to start the shell:
    `systemctl --user restart tide`, or log in again.
  - The wait has its own bound: `tide launch` gives up after 15 s
    in total and launches the app anyway, because a terminal is how you'd
    fix a stuck start. It doesn't rely on the units' timeouts, which chain
    (the shell waits for hypridle before its own timer starts).
  - The hypridle drop-in also sets `TimeoutStartSec=10`, so a hypridle
    that never claims its name fails quickly, rather than at systemd's
    90 s default. That alone doesn't free the shell. With
    `RestartMode=direct` (below) a failed start goes straight back to
    starting, so hypridle's start job, which the shell is ordered after,
    runs on until the start limit: eight timeouts, 80 s. So the drop-in
    sets `JobRunningTimeoutSec=11`. The job is cancelled just after the
    first timeout and the shell starts without hypridle. The unit itself
    is left as it is (systemd.unit(5)), so it goes on restarting, and
    still falls back to swayidle at the limit.
  - The drop-in starts hypridle with your `~/.config/hypr/hypridle.conf`,
    or tide's copy, `~/.config/hypr/tide-hypridle.conf`, when that's
    missing or a link to a file that's gone. The copy sits beside the
    `tide-idle.conf` it sources, since hypridle reads a relative source
    from the config's own directory. hypridle 0.1.8 aborts without a config, so a
    config repo that dropped its copy before tide's installer ran left
    hypridle crashing at every login.
  - A hypridle that keeps failing gives way to swayidle. The drop-in
    sets `OnFailure=tide-idle-fallback.service` and a start limit of eight
    in 90 s, which a start that times out every 10 s reaches; the packaged
    unit's `Restart=on-failure` with systemd's default limit never did.
    `RestartMode=direct` keeps a crash the next start recovers from away
    from the fallback.
    The fallback runs `swayidle`, which runs `tide lock --now` after
    five minutes, before sleep and on logind's `Lock`: that starts
    `tide-lock.service`, or hyprlock or swaylock where the unit can't
    start. It only locks: no
    dimming, no displays off, no suspend, no `org.freedesktop.ScreenSaver`.
    A critical notification, "hypridle failed", says so. It stops when
    hypridle starts again. `setup` installs swayidle.
  - `tide launch` also records the launch for the focus guard (§14.3),
    before it waits, so a key press or focus change during the wait cancels
    the grant.
- **No restarts for theme or config.** Theme is a property change, and
  Quickshell hot-reloads its config.
  - State kept across a reload (a theme flip, Do not disturb's schedule,
    the resting notifications, the attention marks and focus order) is a
    string, number or bool, with anything richer as JSON text. Quickshell's
    `PersistentProperties` copies each property from the old engine's object
    to the new one's. Qt won't move a JS object to another engine ("JSValue
    can't be reassigned to another engine"), so one read undefined after a
    reload. `persist_test.mjs` checks. Notifications carried over a reload
    keep those persisted marks rather than re-marking on replay, so old
    already-attended notifications don't mark every hidden window of their
    app.
  - `make install` puts each shell file in by renaming a full copy over
    it (`shell/install.sh`). Quickshell's reload can scan the directory
    mid-install, and `install` unlinks a file before writing it. A file
    found missing then stayed out of that reload, and nothing reloaded
    it, since a file that wasn't loaded isn't watched.
  - New files go in before changed ones, so a changed file never loads
    without one it has just started to use.
  - Quickshell reloads at each changed file, so a reload between two
    files that change together (`Bar.qml` setting a property
    `Workspaces.qml` has just gained) failed. A change made during that
    failed reload went unheard, so the shell stayed broken. So
    `install.sh` first asks a shell running from that directory to stop
    watching (`qs ipc call install hold`), and once every file is in, or
    the install fails, to reload once (`install reload`). A shell too old
    to answer reloads per file, as before.
- **`tide doctor`** checks the running session for:
  - who owns each D-Bus name in §5.2;
  - activatable services that could steal those names;
  - duplicate processes (two idle daemons, two polkit agents);
  - more than one bar per monitor: a second bar-shaped layer, or space
    reserved at any edge beyond the height of tide's own bar (its layer
    is named `tide-bar`) at its own edge, top or bottom, which a narrow
    bar or a dock holds;
  - portal backend selection;
  - the session's target starting the shell and the clipboard history.
    Without them, as an older tide linked them to the targets' unescaped
    names, the shell waits for an app key, after the autostart apps it
    should precede;
  - the portal answering within 5 s. Apps ask it for settings as they
    start, and a portal that hangs makes each one wait 25 s per question;
  - dbus-broker, not dbus-daemon, running the session bus (above);
  - `hyprctl configerrors`;
  - unscoped autostart entries;
  - hypridle running, since without it idle, suspend and `Super+L` don't
    lock (§10). One skipped at login by a drop-in's `ExecCondition=` is
    named with that drop-in: the one whose condition systemd says failed.
    The journal says only that it was skipped, and one left by another
    setup can allow only its own desktop;
  - the lock's pieces (§10): `tide-lock.service` installed and loaded, its
    `lock.qml`, and the `tide-lock` PAM file, readable by the user, without
    which PAM falls back to its `other` service; and whether the last lock
    failed. A broken lock otherwise shows only when the session should
    lock. Its fallback too: the `tide-lock` command, hyprlock and
    `tide-lock-fallback.service` installed, and whether the fallback
    failed;
  - a config for hypridle and for the lock's fallback, yours or tide's
    (§10), as each aborts without one, and yours not a link to a file
    that's gone, as a config repo leaves when it drops one;
  - the home workspace (§6.5): there, and kept by tide's Hyprland
    config's `persistent` rule, with the shell's `tide-workspaces.lua`
    naming it;
  - the network agent (§5.6): `tide-agent` registered, or what holds
    the job instead; and, with a Bluetooth adapter, its pairing agent.
  - the keyring unlocked, asked through the Secret Service: logging in
    leaves it locked when the login manager's PAM stack lacks
    `pam_gnome_keyring`, or the keyring's password isn't the login
    password, and every app that keeps a secret then asks again (§11).
  - the SSH agent (§5.7): `SSH_AUTH_SOCK` points to a live socket (tide's
    or an external one), unless `TIDE_SSH_AGENT=0` or `ssh-agent` isn't
    installed; otherwise names `tide-ssh-agent.service`'s state and fix.

  It prints one line per problem, with the fix. Each feature that leans on
  something outside tide adds its check here, by principle 6 (§1).
  - M2's `tide doctor` checks the transitional shell's owners
    (swaync, waybar) and the units, activatable services, rival daemons,
    portal config, config errors, autostart entries, bars per monitor and
    the lock's pieces, and that `qs`, where it's installed, is new enough
    to load the shell.
  - Every activation file in the session bus's service directories (the
    standard ones and any its config adds) that names an owner's D-Bus
    name is judged, since which one the bus would use can't be told from
    outside. One is harmless when it activates
    through a masked systemd unit, which is how `setup` keeps out
    the packaged notification daemons, swaync's included (the transitional
    shell runs swaync itself). Otherwise doctor names the file, the package
    that ships it, and the unit to mask or the package to remove.
  - It also asks the bus which names it can start. One of those names
    that no file claims is reported too: its file was removed after the
    bus read it, or is in a directory doctor doesn't search.
  - The directories the config adds are found by reading it as XML,
    with python3, through its includes, the way both buses do. A config
    file doctor can't read, or no python3, is reported, since either
    leaves directories unsearched.

**Reporting a bug** (maintainer, 2026-11-18). `Super+Shift+B` (§6.6), or the
switcher's "Report a bug" (§8.2), runs `tide report-bug`. It is for a bug
you just saw, such as a workspace that jumped, so it covers only the 30
seconds before it ran (maintainer, 2026-11-18), and nothing after, which
would be its own `tide doctor`'s checks.
- **The report** is plain text:
  - the port, tide's version, the OS, the compositor's and Quickshell's
    versions;
  - `tide doctor`'s output;
  - each workspace and focus change of those 30 seconds, with its
    reason (below);
  - tide's log of those 30 seconds: tide's units and the commands that log
    under their own names (§5.3), and the compositor's unit's lines. Of
    Hyprland's, only those that name tide or are errors, as it logs much.
    A journal it can't read is said in both the changes and the log, so it
    doesn't look like a quiet 30 seconds.
- **What it does with it.** It saves it to
  `~/.local/state/tide/reports/tide-DATE.txt`, readable by you alone,
  copies it to the clipboard, and opens a new issue on mikelward/tide
  with a short body: what it holds, the version, and that the report is
  on the clipboard to paste. The body names the file but not its folder:
  the page's address reaches GitHub before you've read anything, and
  `$XDG_STATE_HOME` can be anywhere. A notification says so. A copy, browser or
  notification that fails is said in the notification and the journal;
  the saved file still has the report.
- **Privacy.** Nothing is sent: you read the report and submit the issue.
  Your home folder is written `~`, your hostname `host1` and your user
  name `user1`, but a name of under three letters, or "root", "user" or
  "tide", which would mangle the rest. App names, window titles and
  workspace names stay. The issue's first line says so.
- **The version** is what `make install` recorded in
  `~/.local/share/tide/version` (`install/version`): the release tag the
  commit would have, and the commit, or a release's tag.
- **The reasons** are journal lines starting `tide why:`, written where
  tide decides, so there's no state to keep:
  - Hyprland's focus guard (`focus.lua`), for each window it focuses, moves
    or leaves unfocused, each grant it drops and why, and each focus
    change it didn't make, with Hyprland's reason: the pointer, a key
    binding, a click, a workspace change or a window closing.
  - tide's Hyprland config, for each workspace key, and for
    `conf_workspaces.go` and `move`, which say what asked, a hyprctl call
    otherwise. Also a monitor coming or going.
  - The shell, for each move it asks for, naming what asked (the bar, the
    switcher, the name prompt, the tray, a reopened window, home's apps,
    a workspace key), and each workspace it sees come up. On tidewm and
    tidesway it also logs each window it sees take focus; their own
    reasons are theirs to log.
- **On KDE** tide on KDE's key runs `tide report-bug` through its own
  unit, and tide's launcher runs `tide report-bug --kde`. Either way,
  under Plasma (`XDG_CURRENT_DESKTOP` names KDE) the report is tide on
  KDE's, for mikelward/tide-kde. It has KWin's and Plasma's versions. Its
  reasons are the KWin script's lines, which reach the user journal
  through kwin_wayland as `js: tide-kde: workspace FROM -> TO (WHY)` and
  `js: tide-kde: focus APP on WORKSPACE (WHY)`. Its log is every other
  line of those 30 seconds that names tide.

### 5.5 Coexisting with KDE

KDE Plasma stays installed as the fallback session.
tide's units are scoped to its own session, its portal config is
desktop-specific, and it installs no global D-Bus activation files. Logging
into Plasma is therefore unaffected. The planned "Show in folder" file
(§5.2) is the one exception: it's user-level, and under Plasma it opens
Dolphin, Plasma's own file manager. The reverse direction is the autostart
allowlist above.

What scripts' `setup` installs for tide stays out of Plasma too. It masks
the packaged waybar and swaync units. nm-applet's autostart entry skips
KDE, GNOME, Budgie and COSMIC, which have applets of their own. blueman's
skips none, so its applet would start beside Plasma's Bluetooth. `setup`
puts a copy of blueman's entry in `~/.config/autostart`, which hides the
package's, adding those four to its `NotShowIn`. tide skips it too,
unless the user adds it to the allowlist (§5.4).

### 5.6 Network passwords and Bluetooth pairing: `tide-agent`

NetworkManager asks a **secret agent** for any password it doesn't have:
a Wi-Fi key, an 802.1X login, a VPN password or one-time code. Today that
agent is nm-applet. Without one, the network popover's own password field
(§7.4) still covers a Wi-Fi network NetworkManager has no key for, since it
shows when the connection fails for want of one. Nothing covers the rest:
the VPN rows run `nmcli connection up` without `--ask`, so a VPN with an
unsaved password fails. And while nm-applet runs, it answers the popover's
Wi-Fi request too, with a dialog of its own beside the popover's field.

`tide-agent` is tide's own agent, so the shell asks for every network
password and nm-applet can come off the autostart list. BlueZ's pairing
agent follows in the same helper (below).

**Cost and reliability.**

- **A new Go dependency:** `github.com/godbus/dbus/v5` at v5.1.0, pure
  Go, BSD-2-Clause, with no dependencies of its own (v5.2 adds
  `golang.org/x/sys`). It makes the one binary that uses it about 2 MB
  bigger, 4.5 MB in all, and costs nothing to run.
- **A new process:** one Go helper per session, started by the shell. It
  sleeps on D-Bus between requests, with no timers and no polling, at a
  few MB of memory. $0.
- **New failure modes,** each with what you see:
  - *`tide-agent` missing or exiting.* The shell restarts it with the
    polkit agent's backoff (§5.2) and says so once in
    a notification; `tide doctor` names it. Meanwhile NetworkManager has no
    agent: a Wi-Fi password falls back to the popover's field, a VPN row
    says "Couldn't connect", and a background reconnect that needs a new
    password fails, as it would with no nm-applet.
  - *NetworkManager not running, or restarted.* The helper waits for
    `org.freedesktop.NetworkManager` on the system bus and registers again
    whenever it reappears. Nothing shows meanwhile, since there's nothing
    to connect.
  - *A shell reload or restart* ends the helper with it (its stdin
    closes). A prompt that was up goes: the helper answers `NoSecrets`, and
    waits up to 5 s for that answer to be sent before it closes the bus.
    NetworkManager fails that connection; you try again.
  - *The keyring locked or missing.* A saved VPN password isn't found, so
    you're asked for it. The keyring is unlocked at login (§11), so this
    means something else is wrong, and the log says what.
  - *A VPN plugin without an auth dialog.* The request is declined and
    the log names the plugin; `nmcli --ask` still works.
- **Latency:** none on any hot path. The helper starts after the shell,
  isn't in its ready check, and a prompt costs one pipe write each way.

**Shape.** NetworkManager calls its agents over D-Bus
(`org.freedesktop.NetworkManager.SecretAgent`, registered with
`AgentManager`), and Quickshell has no D-Bus server module (§3.2). So a
small Go command does the D-Bus side, and the shell does the asking:

- The shell starts `tide-agent` as a child process, as the greeter starts
  `tide-greetd` (§11). They speak JSON, one object per line, on its stdin
  and stdout. It's shell-started rather than a systemd unit because a
  request is only worth taking while a shell can show it: the helper lives
  exactly as long as the shell, and when the shell goes, its pipe closes,
  the helper exits, and NetworkManager drops the agent at once rather than
  waiting out a request nobody can answer.
- That pipe is the only channel that carries a password. `qs ipc call`
  passes its arguments in argv, which any process of yours can read in
  `/proc`, so it's used only for status (`ipc call agent status`, below).
  Neither side logs a line from the pipe, since either direction can hold
  a secret: the helper can hand the shell a saved value to fill in.
- The helper holds the policy NetworkManager defines (which secrets a
  request needs, which are saved where, which to ask for), turned into
  fields: `{type: "request", id, kind, title, message, fields: [{key,
  label, secret, value}], connection: {id, uuid, type}, ssid,
  userRequested}`. It also sends `{type: "cancel", id}`, `{type: "lock",
  locked}`, `{type: "missed", connection}` and `{type: "status", ...}`.
  The shell holds the policy tide defines: where and when to ask. It
  answers `{type: "reply", id, values}`, `{type: "go", id}` (run a VPN's
  own dialog), `{type: "cancel", id}` or `{type: "decline", id}`.
- It answers only NetworkManager: a call from any other sender on the
  system bus is refused, so nothing else can raise a password prompt
  that looks like tide's.
- Its identifier is `io.github.mikelward.tide`, and it registers with the
  `VPN_HINTS` capability, so a VPN asking for one more secret mid-connect
  (a one-time code) says which.
- **On by default.** The shell starts the helper unless `TIDE_AGENT=0` is
  in the session's environment (uwsm's env, like `TIDE_POLKIT`), and
  autostart skips nm-applet while it runs, so exactly one agent answers.
  Under waybar there's no Quickshell shell to run it, so nm-applet is the
  agent there (§5.4).
  It was opt-in, with `TIDE_AGENT=1`, until a live session had run it
  (step 5).

**Standing aside for nm-applet.** NetworkManager asks its agents one at a
time: the requesting process's own agent first (`nmcli --ask`), then
agents in an active session, then the one started *later*. Any error but
"user canceled", or an empty answer, passes the request to the next
(`nm-agent-manager.c`, NetworkManager 1.54.3). So with two agents, which
one prompts depends on which started last, and a shell restart flips it.
The helper makes it fixed instead: while `org.freedesktop.network-manager-applet`
(nm-applet's `GApplication` name) has an owner on the session bus, it
unregisters, and it registers again when the name goes. nm-applet listed
in `~/.config/tide/autostart`, or started by hand, therefore takes over
whole, and `tide doctor` says so.

**What it answers** (`GetSecrets`, by the setting NetworkManager names):

| Setting | Asked for |
|---|---|
| `802-11-wireless-security` | the network's key: `psk` (WPA and WPA3 personal), `wep-key0`–`3`, or `leap-password` |
| `802-1x`, on Wi-Fi or wired | the password for password methods (PEAP, TTLS, FAST, LEAP, MD5, PWD), with the username shown; for TLS, the private key's password; the request's hints first, when it names them. A connection with no username is declined, since the username isn't a secret NetworkManager takes back: it's set in nm-connection-editor |
| `vpn` | through the plugin's auth dialog (below) |
| anything else: `pppoe`, `gsm`/`cdma` PINs and passwords, `wireguard` keys, a hidden network's name | declined with `NoSecrets`, which hands it to the next agent, if any. The log names the setting, and `nmcli --ask connection up` or nm-connection-editor gets it in |

- **Saved secrets first.** Unless the request says `REQUEST_NEW`, or a
  secret is marked "always ask" (`NOT_SAVED`), the helper looks for a
  secret marked agent-owned in the keyring, under the schema nm-applet and
  GNOME Shell use (`org.freedesktop.NetworkManager.Connection`, keyed by
  `connection-uuid`, `setting-name` and `setting-key`;
  `shell-network-agent.c`, GNOME Shell 51.1). So a VPN password nm-applet
  saved keeps working. It talks to the Secret Service over the session
  bus, through godbus; there's no libsecret.
- **Saving.** `SaveSecrets` stores agent-owned secrets there, and
  `DeleteSecrets` removes them. A secret owned by the system is
  NetworkManager's to store, in the connection's own file.
- **No interaction.** A request without `ALLOW_INTERACTION` gets only what's
  saved, or `NoSecrets`.
- **`CancelGetSecrets`** closes whatever the request had open.
- **NetworkManager's 120 s.** It waits that long for an agent's answer
  (`nm-secret-agent.c`), so the helper gives up on a request at 115 s,
  answering `NoSecrets` and telling the shell, which turns it into a missed
  request (below).

**VPNs**, as GNOME Shell does it (`networkAgent.js`, GNOME Shell 51.1). Each
plugin's `.name` file (in `/etc/NetworkManager/VPN`,
`/usr/lib/NetworkManager/VPN`, and `$NM_VPN_PLUGIN_DIR`) names its
`auth-dialog` and says whether it `supports-external-ui-mode` and
`supports-hints`. The helper runs the dialog with `-u UUID -n NAME -s
SERVICE`, `-i` when it may ask, `-r` for new secrets, and each hint as
`-t HINT` where supported, and writes it the connection's data and secrets
(`DATA_KEY=`/`DATA_VAL=`, `SECRET_KEY=`/`SECRET_VAL=`, then `DONE`).

- **External UI mode** (OpenVPN, among others): the dialog prints a
  description of the fields instead of drawing them, a keyfile at
  `Version=2` with a title, a message, and per field a label, a value,
  whether it's secret and whether to ask. The helper sends the ones to
  ask for to the shell as fields, the rest straight to NetworkManager. So
  a password and a one-time code are typed in the shell's own prompt.
  A dialog that prints nothing has everything saved.
- **A dialog of its own** (openconnect, whose SSO login is a web view):
  the helper runs it only once the shell says the request may come up
  (where and when, below). When it may take the keyboard, the shell
  first records a focus grant for its window, as `tide launch` does
  (§14.3); otherwise it opens unfocused and marked, like any window. Its answer is
  `key` and `value` lines; it's told `QUIT` once it's done, and a non-zero
  exit is a cancel.
- **WireGuard** is a connection type of its own, not a plugin, and its
  keys are declined, above.

**Where and when the shell asks** (§14.1's rule, applied):

- **In the popover.** A Wi-Fi key for the network a popover just asked to
  connect is asked for in that popover's own password row (§7.4), which
  already holds the keyboard. Enter answers the agent, rather than
  reconnecting with the key as the row does without one. That's the
  duplicate dialog gone.
- **The prompt.** Every other request opens the shell's network prompt:
  a centered card over a dimmed backdrop, like the polkit prompt, with the
  connection's name, what's needed, and a field per field. It takes the
  keyboard when the request follows your action: a connection the shell
  itself brought up in the last 10 s (a VPN row), or one NetworkManager
  marks as user-requested when the focus guard says you pressed a key in
  the last 2 s (`tide prompt-focus`; `nmcli connection up` in a terminal).
- **A notification** otherwise: "Wi-Fi “Home” needs a password", with
  **Enter password**, which opens the prompt with the keyboard. That's
  every request NetworkManager makes on its own (a reconnect, a changed
  password) and a user-requested one the guard can't vouch for. Dismissing
  it cancels.
- **Esc**, or the prompt's **Cancel**, answers "user canceled", which
  stops NetworkManager asking anyone else. A click on the backdrop does
  nothing, as with polkit, so a stray click can't cancel. A popover that
  lets its row's request go (closed, its monitor unplugged, another
  network clicked) hands it on by the same rule, as if no popover had
  tried it, so a request is never left where nothing shows it.
- **While locked**, the shell shows nothing: the lock is a process of its
  own (principle 2, §1), and a prompt under it can't be seen. The helper
  watches `tide-lock.service` and its fallback, hyprlock's
  `tide-lock-fallback.service` (§10), and tells the shell when the lock
  starts and stops. Either one running is locked. A request that needs
  typing while the lock runs is declined at once, and the
  shell is told it was missed. One already showing or waiting when the
  lock starts is declined and kept the same way: the shell looks at every
  outstanding request again after each change (the lock, a popover
  letting go, `tide-agent` stopping), so each ends shown, rerouted,
  declined or dropped, never held; saved secrets are still answered, since the
  keyring stays unlocked.
- **A missed request** (declined while locked, or timed out) leaves one
  notification per connection once you're back: "Couldn't connect to
  “Home”: it needs a password", with **Connect**, which brings it up again
  through the shell, so the prompt then takes the keyboard.

**`tide doctor`** asks the shell (`qs -c tide ipc call agent status`),
which answers in one of seven states:

- `off`: `TIDE_AGENT=0`;
- `missing`: the helper isn't running, as it isn't installed or keeps
  exiting;
- `starting`: it's running, but hasn't said where it stands;
- `registered`;
- `standing-aside`, with nm-applet's pid;
- `waiting`, for NetworkManager;
- `unregistered`, with the error NetworkManager gave.

It reports:

- with the agent on: a missing or failing helper, NetworkManager not
  running or refusing it, and nm-applet running, which means its dialogs
  ask instead (fine if you listed it);
- with `TIDE_AGENT=0`, or waybar as the bar: no nm-applet either, since
  then nothing asks for a VPN's password.

With a Bluetooth adapter (`/sys/class/bluetooth/hci*`) and the Quickshell
shell running, it also asks `ipc call agent bluetooth`, which answers in
the same states for the pairing agent, standing aside for blueman's
applet, and BlueZ's error for `unregistered`. bluetoothd not running
(`waiting`), BlueZ refusing the agent (`unregistered`), and `tide-agent` missing are reported. `registered`,
`starting` and `standing-aside` are fine. With no
adapter, or under waybar, where blueman-manager brings its own agent,
nothing is checked.

**Bluetooth pairing**, in the same helper. tide had no pairing agent of
its own once blueman's applet left the autostart list, though pairing
from blueman-manager keeps working (§5.4). The helper's second job is
BlueZ's `org.bluez.Agent1`, registered with `AgentManager1` as the default agent, capability
`KeyboardDisplay`. It stands aside while `org.blueman.Applet` has an
owner, as it does for nm-applet. BlueZ uses the agent of the process that
asked to pair, else the most recent default (`agent_get`, BlueZ 5.87), so
standing aside hands blueman-manager's pairings to blueman. Only BlueZ's
own connection may call it, and only bluetoothd's `NameOwnerChanged` is
believed, as for NetworkManager. Its requests use the same prompt, under
the device's name (its alias):

- **Routing.** A pairing the agent sees comes from a device, or from a
  program with no agent of its own, so it can't be told from your action:
  it's always a notification first (**Open**), by §14.1's rule. A code to
  type on the device is shown at once without the keyboard, since there's
  nothing to type here.
- **While locked**, every request is rejected and nothing is offered after:
  the device asks again.

| BlueZ asks | The prompt |
|---|---|
| `RequestConfirmation` | "Does Device show 123456?", **Pair** or **Cancel** |
| `DisplayPasskey`, `DisplayPinCode` | the code to type on the device, zero-padded to six digits, and how many keys it has typed. bluetoothd doesn't reliably call `Cancel` after these, so the code also goes when the device pairs, disconnects or is removed, as bluetoothd reports it, and when bluetoothd itself goes or restarts. **Cancel** or a decline from the shell, the lock, and 55 s with no end cancel the pairing (`Device1.CancelPairing`) |
| `RequestPinCode`, `RequestPasskey` | a field: a PIN of 1–16 characters, or a passkey from 0 to 999999, anything else rejected |
| `RequestAuthorization` | "Pair with Device?", **Pair** or **Cancel** |
| `AuthorizeService` | for a device that isn't trusted: "Allow Device to use SERVICE?", **Allow** or **Deny**, with common services by name (audio playback, hands-free calls, input) |

`Cancel` closes it. Esc and **Cancel** answer `org.bluez.Error.Canceled`,
and **Deny** `org.bluez.Error.Rejected`. bluetoothd waits 60 s for an
answer (`REQUEST_TIMEOUT`, `src/agent.c`, BlueZ 5.87), and the helper gives
up at 55 s. A new request ends the one before it, which BlueZ has
abandoned, and bluetoothd going takes down whatever it had asked. So does
NetworkManager going, for its requests. The popover
gains no pairing of its own: *pair* still opens blueman-manager.

**Steps**, all done:

1. This design.
2. `cmd/tide-agent`: the NetworkManager agent, with the keyring and the
   VPN dialogs, tested against a private D-Bus with stand-ins for
   NetworkManager, the Secret Service and systemd.
3. The shell's side: the prompt, the popover's row, the notifications,
   `ipc call agent status`, and `tide doctor`.
4. The BlueZ agent.
5. **The agent on by default**, unless `TIDE_AGENT=0`. nm-applet stays in
   `autostart_default`, but runs only while the shell's agent doesn't
   (§5.4). This waited for a live session with `TIDE_AGENT=1` that had
   checked: a Wi-Fi key typed in the popover with no second dialog, a VPN
   password and a one-time code, Esc on each, a request while locked
   turning into a notification after, and a clean `tide doctor`.

Neither NetworkManager nor BlueZ runs in CI, so CI tests every step
against stand-ins only.

### 5.7 SSH agent

tide runs plain OpenSSH `ssh-agent` in tide sessions, with login-password
unlock through the existing PAM-unlocked `gnome-keyring` (§11). Plain
OpenSSH `ssh-agent` — rather than `gcr-ssh-agent` — keeps full support
for FIDO2/security keys (`-sk`), `ssh-add -c` confirmation, PKCS#11,
key constraints and new OpenSSH key formats as OpenSSH ships them.

**Unit and environment.**

- `tide-ssh-agent.service` (`Type=notify`, `UMask=0077`, `TimeoutStopSec=5`)
  runs `tide-ssh-agent`, wanted only by tide's session targets
  (`wayland-session@tide\x2dhyprland.target` and
  `wayland-session@tide\x2dtidewm.target`), `PartOf=graphical-session.target`,
  and ordered `Before=xdg-desktop-autostart.target` (and in
  `app-.service.d/tide-autostart.conf`'s `After=`). It never starts in
  KDE Plasma.
- `tide-ssh-agent` spawns `ssh-agent -D -a $XDG_RUNTIME_DIR/tide/ssh-agent.sock`
  with `SSH_ASKPASS` set (defaulting to `tide-ssh-askpass` when unset or
  set to another desktop's distro askpass) and `SSH_ASKPASS_REQUIRE=force`
  (if unset) so `ssh-add -c` confirmations reach tide's prompt even in
  Wayland-only sessions without `DISPLAY`. It waits for `ssh-agent -D`'s
  first stdout line (printed after `bind()` and `listen()`), publishes
  `SSH_AUTH_SOCK` — plus `SSH_ASKPASS=tide-ssh-askpass` and (when unset)
  `SSH_ASKPASS_REQUIRE=force` whenever `SSH_ASKPASS` is unset or a distro
  desktop askpass — to `systemctl --user`, preloads saved keys from the
  unlocked login keyring plus any unencrypted default keys, and sends
  `READY=1` to `$NOTIFY_SOCKET`. On stop, it unsets or restores those
  variables only if they still hold tide's values and removes its socket.
- Both compositor wrappers (`bin/tide-hyprland`, `bin/tide-tidewm`) export
  `SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/tide/ssh-agent.sock`, and when
  `SSH_ASKPASS` is unset or a distro desktop askpass,
  `SSH_ASKPASS=tide-ssh-askpass` and (if unset) `SSH_ASKPASS_REQUIRE=force`,
  so apps launched via `uwsm app` (which keeps its caller's environment)
  inherit them even before `tide-ssh-agent.service` finishes starting.
- `install/tide-setup` enables `tide-ssh-agent.service` with `reenable`
  (never restarting it mid-session so loaded keys stay in memory) and adds a
  trailing `Host *` / `AddKeysToAgent yes` block to `~/.ssh/config` unless
  `~/.ssh/config` already sets `AddKeysToAgent`, is a symlink, or
  `TIDE_SSH_AGENT=0` (creating `~/.ssh` with mode `0700` and
  `~/.ssh/config` with mode `0600` when new). OpenSSH evaluates
  `ssh_config(5)` first-match-wins, so any earlier per-host or included
  `AddKeysToAgent` setting takes precedence.

**Standing aside.**

- If `TIDE_SSH_AGENT=0` is set, `ssh-agent` isn't installed, or
  `SSH_AUTH_SOCK` already points to another live Unix socket accepting
  connections (`tide-ssh-agent --live-socket`, not a stale socket file
  left behind by a crashed agent) other than
  `$XDG_RUNTIME_DIR/tide/ssh-agent.sock`, both compositor wrappers and
  `tide-ssh-agent --check` (`ExecCondition=`) stand aside and leave
  `SSH_AUTH_SOCK`, `SSH_ASKPASS`, and `SSH_ASKPASS_REQUIRE` untouched.
  Managed work machines with custom or corporate SSH agents, forwarded
  agents, or hardware-key daemons keep working unchanged.
- Any custom `SSH_ASKPASS` (anything other than system-installed distro
  desktop askpasses such as `/usr/bin/ksshaskpass`,
  `/usr/libexec/openssh/gnome-ssh-askpass`, or `/usr/bin/ssh-askpass`,
  including custom wrappers under `/usr/local`, `/opt`, or `$HOME`) and any
  already-set `SSH_ASKPASS_REQUIRE` (such as `prefer` or `never` to keep
  terminal prompts) are never overwritten.

**Keyring unlock and preload.**

- No extra PAM rule is needed: `install/tide-setup` already adds
  `pam_gnome_keyring.so` to `/etc/pam.d/greetd` (§11), so logging in
  unlocks the login keyring.
- `internal/sshkeyring` talks to `org.freedesktop.secrets` over the
  session D-Bus using GNOME Keyring's schema
  (`xdg:schema=org.freedesktop.Secret.Generic`,
  `unique=ssh-store:<abs-path>`), so passphrases saved in GNOME or tide
  work in both. It checks `Locked` first and never triggers an unlock
  prompt when the keyring is locked.
- On start, `tide-ssh-agent` lists saved `ssh-store:` key paths from the
  unlocked login keyring and loads each existing file via `ssh-add` with
  `SSH_ASKPASS=tide-ssh-askpass`, `SSH_ASKPASS_REQUIRE=force`,
  `TIDE_SSH_ASKPASS_NONINTERACTIVE=1`, and `TIDE_SSH_ASKPASS_KEY=<path>`.
  Missing files or rejected passphrases are logged without blocking
  startup or showing a popup.
- Next, even when the login keyring is locked, empty, or unavailable,
  `tide-ssh-agent` loads any unseen unencrypted default keys under
  `~/.ssh` (`id_ed25519`, `id_mldsa44_ed25519`, `id_ecdsa`, `id_rsa`) via
  `ssh-add` with `SSH_ASKPASS=false` and `SSH_ASKPASS_REQUIRE=force`
  (never passing `TIDE_SSH_ASKPASS_KEY`). Encrypted default keys not saved
  in the keyring are skipped quietly with no prompt; unexpected failures
  (such as bad file permissions) are logged.

**Prompts and `tide ssh-add`.**

- `tide-ssh-askpass` implements OpenSSH's `SSH_ASKPASS` protocol:
  - `SSH_ASKPASS_PROMPT=confirm`: shows an Allow/Deny prompt (`ssh-add -c`);
    exits 0 on allow, 1 on deny.
  - `SSH_ASKPASS_PROMPT=none`: shows a non-blocking notice (such as
    security-key touch confirmation) and exits 0 when dismissed or
    signaled.
  - Default (passphrase or PIN): parses OpenSSH's prompt. Silent keyring
    lookup is restricted exclusively to `tide-ssh-agent`'s controlled
    preload path (`TIDE_SSH_ASKPASS_NONINTERACTIVE=1` with an absolute
    `TIDE_SSH_ASKPASS_KEY` matching the prompt, guarded against retries
    via `Bad passphrase` and per-caller markers under
    `$XDG_RUNTIME_DIR/tide/askpass-tried`). External `SSH_ASKPASS`
    invocations from `ssh` never return a keyring secret silently, so an
    attacker-controlled SSH server sending `keyboard-interactive` text
    cannot read saved passphrases. Security-key PIN and PKCS#11 prompts
    are never looked up in or saved to the keyring.
- Interactive prompts open `shell/SshPrompt.qml` via
  `qs -c tide ipc call sshprompt ask <json>` and receive the answer over a
  mode-0600 FIFO in `$XDG_RUNTIME_DIR`. `SshPrompt.qml` writes the answer
  to the FIFO over stdin (`dd conv=nocreat`) so passphrases never appear
  in process arguments or logs. File-key prompts offer a **Remember
  passphrase in login keyring** checkbox when the keyring is unlocked;
  with `AddKeysToAgent yes` and `SSH_ASKPASS_REQUIRE=force`, the first
  `ssh` use of an encrypted key opens this prompt, loads the key into
  `ssh-agent`, and (if checked) saves the passphrase for automatic preload
  on subsequent logins.
- Before showing a prompt, `tide-ssh-askpass` inspects `/proc` from its
  parent upward (stopping at session roots such as `systemd` or `uwsm`) to
  collect the calling process chain, an allowlisted summary of the
  immediate caller (for `ssh`: port, key file, destination, and plain git
  transport operations, omitting arbitrary remote commands; for `git`:
  subcommand; for `git-remote-*`: remote name and URL with userinfo
  secrets redacted; for `ssh-add`: key paths; otherwise the executable
  name), its working directory, and its systemd unit or app scope.
  `SshPrompt.qml` displays those details beside the OpenSSH prompt, and
  `tide-ssh-askpass` appends each invocation's start, caller details, and
  exit outcome — never passphrases or secrets — to
  `$XDG_STATE_HOME/tide/ssh-askpass.log` (default
  `~/.local/state/tide/ssh-askpass.log`, mode 0600, rotated at 1 MiB).
- `tide ssh-add [-l | -L | --forget | --list] [KEY...]`:
  - `tide ssh-add -l` and `tide ssh-add -L` delegate to `ssh-add` to list
    identities loaded in the running agent (forwarding extra flags and exit
    status).
  - `tide ssh-add [KEY...]` delegates to `tide-ssh-askpass --save`, running
    `ssh-add` with a mode-0600 temporary capture file in `$XDG_RUNTIME_DIR`
    (wiped with zeros and removed in `defer`) and saving the passphrase to
    the unlocked login keyring only after `ssh-add` exits 0, so a mistyped
    passphrase is never saved.
  - `tide ssh-add --list` delegates to `tide-ssh-askpass --list` and prints
    saved key paths (never passphrases).
  - `tide ssh-add --forget [KEY...]` delegates to
    `tide-ssh-askpass --forget` and removes saved passphrases from the
    keyring.

**Platform differences.**

- **KDE Plasma (`tide-kde`).** Plasma manages its own SSH agent and
  `ksshaskpass`/KWallet; `tide-ssh-agent.service` is wanted only by tide's
  session targets and never starts under Plasma.
- **macOS (`tidemo`).** macOS runs its own launchd `ssh-agent` with
  Keychain integration (`UseKeychain yes` in `~/.ssh/config`).
- **Chrome (`tideco`).** Browser extension only; no local SSH agent.

**Cost and reliability.**

- Free and local; reuses OpenSSH's `ssh-agent`, the existing
  `gnome-keyring` PAM unlock, and `github.com/godbus/dbus/v5` already in
  `go.mod`. No network calls and no new external dependencies.
- `tide doctor` checks that `SSH_AUTH_SOCK` points to a live socket
  (tide's or external) unless `TIDE_SSH_AGENT=0` or `ssh-agent` is
  absent, and `tide report-bug` includes `tide-ssh-agent.service` logs.
  Quickshell can't run in CI, so `SshPrompt.qml` is verified with
  `qmlcachegen`, `qmllint`, `sshprompt_test.mjs`, and fake `qs` stubs in
  `cmd/tide-ssh-askpass` and `cmd/tide-ssh-agent` tests (against real
  `dbus-daemon`, `ssh-agent`, `ssh-keygen`, and `ssh-add`).

## 6. Windows and layouts

See [`layouts.png`](docs/mocks/layouts.png).

### 6.1 Layouts

| Symbol | Layout | Shape |
|---|---|---|
| `[]=` | Tile | the masters on the left, the stack on the right |
| `\|M\|` | Three-column | the master centered, a stack either side; with one stack window, the master on the left as in tile |
| `\|\|=` | Two columns + stack | the masters side by side at full height, the rest stacked on the right |
| `[M]` | Monocle | every window fills the area; the bar shows `[n]`, the hidden count |

**Defaults.** These are tide for Linux's numbers, from `hypr/tide/layout.lua`
and `geometry.lua`; other ports cite this table. tidewm has the same
defaults. `setup()` takes the same settings, snake-cased
(`ultrawide_aspect`). The code and the settings call a layout a *mode*.

| What | Default | Limits | Setting in `layouts.json` (§16) |
|---|---|---|---|
| Tile | `mfact` 0.55, 1 master | 0 masters or more | `modes.tile` |
| Three-column | `mfact` 0.5, 1 master | 1 master or more | `modes.threecol` |
| Two columns + stack | `mfact` 0.72, 2 masters | 1 master or more | `modes.twocol` |
| Monocle | no `mfact` or masters | — | — |
| `mfact`, the masters' share of the width | as above | 0.1 to 0.9; each press of `Super+\` or `Super+/` moves it 0.025 (0.05 on tidewm) | each mode's `mfact`; the step is `setup()`'s `mfact_step` |
| Ultrawide | a work-area aspect of 2.1 or more | | `ultrawideAspect` |
| The layout a new part starts in | three-column on an ultrawide, tile on any other monitor | any of the four | `defaultMode` |
| The layout cycle (`Super+.` and `Super+,`) | tile, three-column, two columns + stack, and round again. Monocle isn't in it: it has its own key, and from monocle the cycle goes on from the layout before it | | none; `setup()`'s `cycle` |
| A lone window's width | 80% from an aspect of 2.1, 60% from 3.2, otherwise 100% | 10% to 100% | `single` |
| Where a new window goes | `end`: the end of the stack | `end`; `top`, just after the masters; `next`, just after the focused window; `master` | `newWindow` |

The work area is the monitor less the bar. A 3440×1440 monitor's has an
aspect of about 2.45, so it's an ultrawide, and a 16:9 one's about 1.84.

- **New windows** go where the table's last row says, `end` unless the
  Layouts page says otherwise (§16). The master stays put, and the others
  keep their order.
  - A window moved here from another workspace, or tiled again after
    floating, counts as new.
- **Per part.** Each part of a workspace, a monitor's share of it (§6.5),
  keeps its own layout, and each layout there its own `mfact` and master
  count. A new part starts in the layout its monitor's work area calls
  for.
  - A part that's removed (§6.5) takes them with it. One made again
    under the same name starts from the defaults.
- **The single-window rule.** A part with one tiled window centers it, at
  the width the table gives for its work area's aspect: 80% on a 21:9
  monitor, 60% on a 32:9 one. Where several rules match, the one with the
  largest aspect wins.
  - The rules go by aspect, not by monitor (§16).
  - Floating and fullscreen windows don't count toward "one window".
  - Dragging the lone window's edge sets that part's own width (§6.6).
- **Turning back from monocle.** Its key goes back to the layout before
  it, or to the cycle's first, tile, for a part that started in monocle.
- **Implementation.** One Lua layout, `lua:tide`, owns all four
  layouts, so the single-window rule lives in one place. It keeps each
  part's layout, `mfact` and master count, and checks its settings when
  the config loads, so a typo is an error rather than silently ignored.
  - It keeps each part's window order too. Hyprland 0.56.2 adds each
    new window at the end of its own order, and a Lua layout can't change
    that order (`CLuaTiledAlgorithm::newTarget`).
  - Each of Hyprland's swaps exchanges two windows in its order, so the
    layout makes the same swap in its own. The keys that move a window
    swap it, so they keep working. A change that isn't one swap takes
    Hyprland's order.
  - Moving a new window with Hyprland's dispatchers instead would warp the
    pointer to it, or with `no_warps`, focus its monitor
    (`CPointerController::warpTo`). A window opening on the other monitor
    would take its focus.
  - A config load starts the layout afresh, so each part takes
    Hyprland's order again, as it takes its default layout.
- **Settings.** The table's rows that name a `layouts.json` key are
  settings, on the Layouts page.
  - `setup()` takes them as options, and the Layouts page's go over those,
    from `~/.config/hypr/tide-layouts.lua`, which the shell writes (§16).
  - The page and the bar see only the defaults and `layouts.json`, not
    `setup()`'s options. So tide's Hyprland config passes none, and a
    setting belongs in `layouts.json`.
  - A settings file that can't be used is a notification, and the layout
    goes on without it, so a bad one never stops the config loading.
- **The bar learns the layout** from Hyprland's event socket. The layout
  keys are Lua bindings in the Hyprland config, so they work even while the
  shell restarts, and each one announces the new layout as
  `custom>>tide-layout>>WORKSPACE,MODE`, `WORKSPACE` being the part. The
  layout also announces a part's layout whenever that part becomes
  active, so a restarted shell catches up on the next switch. Until then,
  a monitor's bar shows the default layout for its part.
  - Each monitor's bar shows the layout of the part on that monitor, so
    two bars can show different layouts.
  - On tidewm, the bar hears tidewm's own `layout` event, which names a
    monitor and its layout as either changes and on each switch. It
    counts monocle's hidden windows itself, since the event's `[n]` goes
    stale as windows come and go. After a restart, the focused monitor
    shows `GET_WORKSPACES`' `layout` for the current workspace, and
    another monitor the default for its `GET_OUTPUTS` `rect`, which is
    already rotated, as tidewm picks a new part's layout.

### 6.2 Focus cue: dimming inactive windows, shadows and borders

- Inactive windows are dimmed, with no borders and no gaps: Hyprland's
  `dim_inactive` on, at a `dim_strength` of **0.12**. Hyprland's
  dimming looks stronger than KDE's Dim Inactive effect at the same
  number: 0.15, the KDE setup's strength, looked too heavy in the first
  real session, and 0.07 too faint to tell which window had the focus.
  - tidewm's `tide.conf` has `dim_inactive 0.12` too: both lay black over
    the window at that opacity. Its first number, 0.07, was too faint to
    tell which window had the focus at night (maintainer, 2026-11-23).
- A monitor showing one window never dims it. With nothing to tell
  apart, a dimmed lone window just looks wrong.
- Video, picture-in-picture and screen-share preview windows get a `nodim`
  window rule, so a call on the other monitor doesn't look washed out.
- Strength is a setting, on the Appearance page (§16), a point at a time.
- Windows' corners are rounded, by 6 px, on Hyprland and tidesway. The
  Borders page's **Rounded corners** turns that off, for square ones,
  and back on (maintainer, 2026-11-14). tidewm's windows are square, so
  the page has no such row there. On tidesway the shell writes
  `corner_radius 6`, or `0`, to
  `~/.config/tidewm/tidesway.d/tide-appearance.conf`, which tidesway reads
  after the config and tidewm never does: tidewm fails on a line it
  doesn't know, and the two share a config.
- On tidesway the shell also writes tidewm's own
  `~/.config/tidewm/tide-appearance.conf`, the dimming strength's, the
  border's and the shadows', just as a tidewm session would. tidesway
  reads it through the config both share, so a setting unset on tidesway
  leaves none of tidewm's behind. The second file holds only what tidewm
  lacks: the corners and a floating window's border.
- Dimming fades as focus moves, over 300 ms, as a new window fades in. On
  tidewm, these are `fade_duration 300`.
- **Shadows.** The focused window casts a soft shadow, tiled or floating:
  black at 27% by its edge, gone 16 px out. In dark mode it's a light
  glow instead, the dark palette's text color `#ededf1` at 33%, as black
  hardly shows on a dark desktop, at night most of all (maintainer,
  2026-11-24). The shell writes the color with the theme, and again as it
  changes: `shadow_color` in Hyprland's `tide-appearance.lua`
  (`decoration:shadow:color`), and a `shadow_color` line, tidesway's
  syntax, in tidewm's `tide-appearance.conf`, which tidesway reads too.
  tide-kde's decoration and tidemo draw the same two colors, which they
  check against `appearance.mjs`'s `SHADOW_COLORS`. tide for Chrome
  draws no shadows: Chrome gives an extension no way to. The Borders page's **Shadows**
  says which windows cast one: None, Floating windows, Focused window or
  All windows (maintainer, 2026-11-14; Focused window as the default is a
  guess, in `TODO.md`). **Shadow size** is how far it reaches, 0 to 32 px.
  On tidewm and tidesway a fullscreen or maximized window casts none.
  - With no gaps, a tile's shadow falls on the tile beside it. Hyprland
    0.57.1 draws the focused tile last of the tiles, so the focused
    tile's shadow shows on its neighbors and theirs is under it
    (`IHyprRenderer::renderWorkspaceWindows`). The bar is above the
    windows, so no shadow shows on it. `docs/mocks/borders.png` draws each
    choice.
  - On Hyprland each choice is a window rule. Floating windows is
    `no-shadow-tiled`: `no_shadow` for `float = false`. Focused window is
    `no-shadow-unfocused`: `no_shadow` for `focus = false`. All windows is
    neither, and None is `decoration:shadow:enabled` off. Hyprland 0.57.1
    matches `focus` against the focused window (`CWindowRule::matches`)
    and applies its rules again to the window losing focus and the one
    gaining it (`CFocusState`, `propertiesChanged(RULE_PROP_FOCUS)`), so
    the shadow follows focus with no Lua of tide's. The size is
    `decoration:shadow:range`.
  - On tidewm and tidesway it is `shadows disable`, `floating`, `active`
    or `all`, and `shadow_blur_radius`. `tide.conf` has `shadows active`
    and `shadow_blur_radius 16`.
  - A shadow reaches 16 px when nothing says, on every compositor
    (maintainer, 2026-11-15). Each draws it alike, so a size is the same
    shadow on all of them: black at 27% (`0x44`) by the window's edge,
    fading as the square of the distance, gone at the size (Hyprland's
    `shadow.glsl` with `render_power 2`; tidewm's `effects.h`).
- **Borders.** None by default. The Borders page's **Border width** gives
  every window one, 0 to 16 px, in one quiet color, the palette's
  `surface-3`, the same on the focused window and the rest, as dimming is
  the focus cue.
  - Hyprland puts a tile inside its box by the border's width, so tiles
    get smaller and two borders meet at a seam; the tide layout's edge
    drag (§6.6) counts the border as the tile's. A floating window's
    border is outside it, and joins its resize zone (§6.4).
  - The shell writes the color for light or dark with the width, and
    again as the theme changes, while there is a border.
  - tidewm and tidesway take the color as sway's `client.focused`,
    `client.focused_inactive` and `client.unfocused` lines, beside the
    width. tidewm colors a border by the last of a line's five colors,
    sway's `child_border`. A tidewm from before it had those lines
    fails a reload over them, keeping the settings it had, and leaves
    them out as it starts. An urgent window's stays the compositor's
    own red. On tidesway a floating window's border is its
    own line, `default_floating_border`, in the file tidesway alone reads.
  - tidewm gives a new width to every window as it reloads (its
    `docs/config.md`). sway's `default_border` sets the width for windows
    opened later only (`cmd_default_border`), and so does tidesway's. So
    on tidesway, once it has read a new width, the shell gives it to the
    windows already open, with `[con_id=N] border pixel W`. A floating
    window that draws its own decorations keeps them, as a new one does.
- `hyprland.local.lua`'s own `dim_strength`, `rounding`, `border_size`,
  border colors and shadow `range`, `enabled` and `color` win over the
  pages'.

### 6.3 One window big: monocle, maximize, fullscreen

There are three ways to give the current window the whole screen. They differ
in how long they last and what stays visible:

| | Keys | What happens | Bar |
|---|---|---|---|
| **Monocle** (a layout) | ``Super+` `` or `Super+O` | Every window on the workspace fills the tiling area. `Super+J` and `Super+K` flip between them, and new windows open full-size too. The same key goes back to the workspace's previous layout. | visible, showing `[n]` |
| **Maximize** (this window) | `Super+X` | Just the current window covers the tiling area; the others stay tiled behind it. It lasts until you toggle it, close the window, or focus another window on the workspace. | visible |
| **Fullscreen** (this window) | `Super+Shift+X`, or the app's own `F11` | The window covers the whole monitor, bar included. | hidden |

- Each key toggles its own state, so pressed again it puts the window back
  in its tile. **Restore** puts it back from either, with no key by
  default; Keyboard's shortcuts can give it one (§16).
- **Hyprland pieces.** Maximize and fullscreen are Hyprland's own `fullscreen`
  states: 1 is maximized, 0 is fullscreen. Monocle is one of the tide
  layout's own (§6.1). Hyprland sends `XDG_TOPLEVEL_STATE_MAXIMIZED` to every
  XDG toplevel on map to hide client-side decorations
  (`src/protocols/XDGShell.cpp`), so apps that remember or echo that state
  (such as kitty with `remember_window_size`) would reopen maximized.
  `hyprland.lua` suppresses client maximize requests
  (`suppress_event = "maximize"`); `Super+X`, `Super+middle-click`, and client
  fullscreen requests are unaffected.
- **The bar** marks a workspace with a maximized or fullscreen window with a
  small corner glyph, so a hidden stack of windows is never a surprise.
- **Popups over fullscreen.** Popups appear over a fullscreen window.
  Holding them while it plays video, as a screen share holds them (§9),
  is planned (`TODO.md`).

### 6.4 Dialogs and other floating windows

- **Dialogs float, always.** A window floats when any of these is true:
  - it has a parent: Wayland `xdg_toplevel.set_parent`, or X11
    `WM_TRANSIENT_FOR`;
  - it is modal;
  - it is an X11 dialog, utility or splash window;
  - it asks for a fixed size (minimum = maximum);
  - it opens with neither an app ID nor a title.

  Hyprland floats most of these on its own. Window rules catch the rest by
  class or title: `pavucontrol`, `nm-connection-editor`, `blueman-manager`,
  portal file choosers, the titles "Open File", "Save File" and "Save As",
  and an empty class with an empty title.
- **Chrome's own notification popups.** Chrome checks for a notification
  server once, as it starts. If none answers, it draws its own popups until
  it restarts. On Wayland each popup is a toplevel with no parent, app ID or
  title, and no maximum size, so only the empty-name rule floats it
  (Chromium 158's `WaylandWindow::Create` and `MessagePopupView`).
  Chrome shows it inactive, and tide honors that: it opens unfocused, even
  from the app you're in, and isn't marked urgent (§14.1).
- **Placement.** A dialog is centered on its parent, or on the focused
  monitor if it has no parent.
  - Its size is whatever it asks for, capped at 80% of the monitor.
  - It stays above its parent and follows it to another workspace.
- **Focus.** A new dialog from the app you're in takes focus, so its parent
  dims like any other inactive window. Closing the dialog returns focus to
  the parent. A dialog from any other app opens unfocused and is marked
  urgent (§14).
- **Resizing by an edge.** Drag a floating window's edge or corner, no key
  held. The grab zone is the window's shadow, with a resize cursor there;
  a click inside the window always reaches the app.
  - The zone reaches as far as the shadow does (16 px, or the Borders
    page's Shadow size, §6.2). With shadows off it's the 8 px just outside
    the window.
  - A floating window that casts no shadow, as an unfocused one doesn't by
    default, has the same zone.
  - That's Hyprland's own `resize_on_border`, with
    `extend_border_grab_area` set to the shadow's reach. A border the
    Borders page turns on is part of the zone, inside it.
  - `hyprland.local.lua`'s own `extend_border_grab_area` wins.
  - Hyprland 0.56.2 grows a floating window's hit box by that zone
    (`CViewHitTester::windowAt`), and starts a resize on a press there
    that's outside the window (`CInputManager::processMouseDownNormal`).
  - So the zone takes clicks from whatever is below it.
- **Any window can be floated** with `Super+Shift+F` or `Super+Insert`.
  On tidewm, a floating window's size and place are remembered per app,
  for the session. tide's Hyprland config sets nothing for that.
- **Your own rules** float more: the Floating settings page (§16), in
  `floating.json` and `floating.local.json`. Each rule names a window class
  and, optionally, a pattern for its title.
  - They add to the dialog rules above, which always stand.
  - A new rule floats every matching window, the ones already open too,
    but not one you tiled by hand under a rule that already covered it.
  - A window floated by hand can become a rule. The page's *Floating now*
    lists it, and `Super+Alt+F` opens the page for the focused window
    (not on tidewm yet, §6.6). Either fills in a rule for you to trim and
    add.
  - Floating a window with `Super+Shift+F` or `Super+Insert`, when none
    of these rules covers it, asks once: a notification, *Always
    float CLASS?*, with **Always float**, which adds the class's rule at
    once, and **Edit rule…**, which opens the page filled in for it.
    - Closing it, or letting it expire, is Not now. Its class isn't asked
      about again until the compositor restarts, at the next login,
      whatever the answer.
    - Only the keys ask. A window that floats on its own (a dialog, a
      rule, picture-in-picture), one the shell floats as a rule applies,
      and one a `Super`+drag floats for the drag alone never do.
- **Picture-in-picture** floats and is pinned, visible on every workspace, in
  the bottom-right corner of its monitor.
- **Floating windows are left out of tiling.** They never take a tile, and
  never count toward the single-window rule.
- **M2 checklist.** Every one of these must open floating and centered:
  - the portal file chooser (from Chrome and from a GTK app);
  - Chrome's "Save as";
  - a GTK "About" dialog;
  - `zenity --question` from kitty;
  - blueman's pairing dialog;
  - an Electron dialog;
  - an XWayland dialog;
  - Chrome's own notification popup, from a Chrome started with no
    notification server.

### 6.5 Workspaces and monitors

**Named workspaces.**

- A workspace has a name, not a number. It exists once it has a name.
- **Standing workspaces** are a list of names in `workspaces.json`
  (`standing`, §16), `in`, `re`, `oc` and `me` by default.
  - The first is the **home workspace** (below), whatever its name.
  - The rest are made on demand: the first time you go to one, or send a
    window to one. Nothing makes them at login.
  - They're always listed, on the bar and on the switcher's Workspaces
    tab, in the list's order, home first, whether they're made yet or
    not. Choosing one that isn't made yet makes it.
  - They're never removed from those lists. Hyprland destroys one left
    empty, as any other (below), and the lists show it as empty until it's
    made again.
  - An empty list is an error at load naming the setting, and so is a
    name listed twice, ignoring case.
- The other workspaces are made by naming them, and follow the standing
  ones, in the order they were made. An empty one is removed once you
  leave it.
- Names come from you: the name prompt (below), which a new window on
  a workspace that asks (home, by default), a launch from one,
  `Super+Return` and `Super+Shift+Return` all open.
- A name is one line of text, trimmed, at most 32 characters, with no
  quotes (`"`, `'`, `` ` ``), backslashes, `@` or control characters. A name
  goes into Hyprland's selectors, Lua, JSON and the shell's command lines,
  and without those it needs quoting in none of them. `@` marks a
  monitor's part of a workspace (Monitors, below). A standing name
  that has one is an error at load naming it, and the prompt won't take
  one as you type; a short name drops them. Matching a
  name you type against the existing ones and the standing ones ignores
  case; the name keeps the case it was made with. So a name typed as
  `RE` uses the standing `re`.
- **Hyprland pieces** (checked in 0.56.2's source):
  - A `name:` selector names a workspace, and makes it if no workspace has
    that name (`getWorkspaceIDNameFromString`, `MiscFunctions.cpp`).
  - Each new named workspace gets an ID below every one that exists, from
    −1338 down (`nextAvailableNamedWorkspace`, `WorkspaceQueryCore.cpp`).
    So falling IDs are the order they were made in, and the bar sorts the
    workspaces that aren't standing by them; a restarted shell needs no
    state of its own to keep the order.
  - A workspace with no windows that no monitor shows is destroyed, unless
    a workspace rule makes it `persistent` (the rule keeps a reference to
    it, `CWorkspace::setPersistent`). So removing an empty workspace once
    you leave it is Hyprland's own behavior.
  - The event socket reports `createworkspacev2>>ID,NAME`,
    `destroyworkspacev2>>ID,NAME` and `renameworkspace>>ID,NAME`. A name
    may hold a comma, so the shell reads the ID up to the first comma and
    the rest as the name.
- **Hyprland 0.57** (checked in 0.57.2's source) gives a named workspace no
  ID. Every workspace has an address instead: a numbered one's is its
  number, a named one's the name it was made with, which a rename keeps
  (`CRegularWorkspace::createNamed`, `RegularWorkspace.cpp`). In Lua a named
  workspace's `id` is nil and its `addressable_name` the address; `hyprctl
  -j` gives `address`, and `id` only for a numbered one.
  - So tide keys a workspace by its address, or by its ID before 0.57: the
    bar, the layout's state for each workspace, and the focus guard's
    record of where you are.
  - Hyprland lists its workspaces in the order they were made: it adds a
    new one to the end of its list (`CState::add`, `State.cpp`). From 0.57
    that list is the order of the named workspaces, for the bar
    (`hyprctl workspaces -j`, read again as each is made or destroyed) and
    for the keys (`hl.get_workspaces`).
  - The events give the address where they gave the ID:
    `createworkspacev2>>ADDRESS,NAME`. An address may hold a comma too, so
    the shell splits where the address is one it knows, or where both
    halves match, as a new workspace's do, or else at the first comma.
    Where two addresses it knows fit, as `in` and `in,docs` both fit
    `in,docs,archive`, the list Hyprland gives next settles it: the
    workspace whose `ADDRESS,NAME` is the event's text, or for one
    destroyed, the one no longer listed.
  - `name:ADDRESS` selects a workspace by its address (`CWorkspaceResolver`,
    `Resolver.cpp`), so home renamed elsewhere is renamed back through it.
  - A numbered workspace is listed after the named ones, by number.

**The home workspace.** The first standing workspace, `in` by default.

- It's made at login and is never removed: tide's Hyprland config
  (`hypr/hyprland.lua`, §6.8) gives it a `persistent` workspace rule, and
  makes it the first monitor's `default`.
  - The config takes its name from `~/.config/hypr/tide-workspaces.lua`,
    which the shell writes from `workspaces.json` and has Hyprland read
    again (`hyprctl eval 'conf_workspaces.reload()'`). Until the shell
    has written one, at a first login, it's `in`. The file lists the
    standing workspaces too, so the workspace keys step through the
    bar's order (§6.6).
  - `tide doctor` names what's wrong when home doesn't exist or isn't
    persistent (the config's rule is missing), or the shell hasn't written
    the file. A `conf_workspaces.reload()` that fails is a notification.
  - On tidewm (§5.3), which reads no such file, the shell keeps home with
    `persist workspace`, and lets an old home go with `unpersist
    workspace` when `standing` names a new home. A `tide-msg` that fails
    is a notification too. The shell sends home's apps there itself
    (§5.3).
- A rename of home from outside tide (`hyprctl` or `swaymsg`) is undone by
  the shell when it hears `renameworkspace`. Renaming home (or any
  standing workspace) through tide updates `standing` first, moves its
  `workspaceSettings` entry, and renames the live workspace (every monitor
  part and any minimized-window workspace).
- **Renaming a workspace.** Each standing workspace and each open ad-hoc
  workspace on the Workspaces settings page has an edit pencil to the right
  of its name for inline renaming, and the launcher's **Rename workspace**
  action renames the current workspace (standing or ad-hoc, on Hyprland,
  tidewm/tidesway, or Plasma) through the name prompt, refusing invalid or
  colliding names while allowing case-only renames. On Hyprland 0.57+,
  `hl.dsp.workspace.rename` leaves a workspace's `addressable_name` at its
  original name while `name:` selectors match `addressable_name` alone; so
  tide renames by migrating each monitor part's windows and layout state to
  a workspace with the new `addressable_name` (`conf_workspaces.rename`),
  and resolves display names to `addressable_name` when switching or moving
  windows so externally or previously renamed workspaces stay reachable.
- Any workspace can list apps that start and open there, in
  `workspaceSettings`' `startApps` (§16). Top-level `inApps` stays as a
  fallback for home when home's own `startApps` isn't set (excluding any
  app another workspace's `startApps` claims). `conf`'s shared config sets
  home's `askForName` and lists `scripts`' launchers for mail, chat,
  calendar and music.
  - **A program** is a bare word, such as `google-calendar` or
    `thunderbird`. tide starts it at login (below). Its windows are those
    of the classes its launch's grant finds (§14.3), through
    `tide app-classes`: its own name, its desktop entries' classes, and,
    for a launcher script that runs `chrome --app=URL`, that site's
    `--app` windows. The shell looks each one up once, as it loads the
    settings, and a lookup that fails is logged, leaving the name alone.
  - **A web address**, such as `https://mail.google.com`, starts at login
    as a Chrome `--app` window (`tide web-app`, below). Its windows are
    its site's `--app` windows, matched the way a notification's site is
    (§14.4), in any profile and in Chromium too.
  - Anything else is a window class, which starts nothing. A class
    matches as the focus guard matches one: ignoring case, and a bare
    name as the last part of a qualified one. An entry shaped like a
    host, such as `calendar.google.com`, is tried as a site too, as it
    always was, so `org.gnome.Calendar` is also a site no `--app` window
    has. It starts nothing, since which it is can't be told.
  - **At login** the shell starts each workspace's programs and web
    addresses (in standing order, then any extra `workspaceSettings`
    entries), at once and alongside Start at login's own list (§16):
    neither waits for the other, nor for the shell to look up their
    classes. It starts them as that list starts its commands: in the
    background, so none takes focus, and a program only if it isn't
    running already. A web address starts whatever runs, since Chrome is
    usually running, so a Chrome that reopened the window itself shows
    two. A command in Start at login's list that is one of those programs
    starts once, with them.
  - A window can open before a rule covers it: a launcher script's class
    is only known once its lookup ends. So the shell notes each window
    that opens while the rules Hyprland has don't cover its class. After
    every apply that succeeds, it sends, without following, each noted
    window that the new rules cover to its configured workspace when it's
    on another workspace (not a special one, such as a minimized
    window's).
    - A window is sent at most once, and one that opened under a rule
      is never sent, so a window you move out of its workspace stays out.
    - What counts is the rules Hyprland took, not the lookups, so no
      order of lookup and apply can leave a window behind.
    - A grant on a workspace (`tide launch --workspace`) would place each
      window as it opens, but a grant gives the window focus, which
      nothing Start at login opens may take, and a launcher script's or
      web address's window has no class to grant until it's looked up.
  - `tide web-app URL` opens the window as `scripts`' launchers do,
    `chrome --app=URL`, with no profile flags. It runs `scripts`'
    `chrome` when that's on `PATH`, else `google-chrome`, else
    `google-chrome-beta`, so it works without `scripts`. With no Chrome
    it fails, and Start at login's notification names it.
  - Their windows always open on their configured workspace, by a window
    rule that sends them there without switching (`workspace_apps` in
    `tide-workspaces.lua`; on tidewm, the shell moves them as they open).
    One you launched takes focus there and the view follows; any other
    opens unfocused and marked (§14.1).
- Home isn't kept for those apps. Any window can be moved there with
  `Super+Shift+Return`, a new window on home can stay there, and a launch
  can open there: the name prompt offers home to all of them (below).
  So an auto-started app you closed can be opened again elsewhere and
  moved back.
- A window of an auto-started app can be moved out with
  `Super+Shift+Return`.
- `Super+Home` goes to home, and `Super+Tab` flips between home and the
  last other workspace you used (§6.6).

**Each workspace's own settings.** `workspaces.json`'s
`workspaceSettings` (§16) sets three things per workspace, by name:

```json
"workspaceSettings": {
  "in": { "askForName": true, "startApps": ["gmail", "google-chat", "google-calendar"], "pinnedApps": ["gmail", "google-chat", "google-calendar"] },
  "mu": { "startApps": ["youtube-music"] }
}
```

- A name matches as names do elsewhere, ignoring case, and a monitor's
  part (Monitors, below) is its workspace.
- **`askForName`** says whether a new window there asks for a workspace
  (below), and whether a launch from there does. The settings page calls
  it "New windows ask for a workspace".
- **`startApps`** lists the apps that start at login and open on that
  workspace. Each entry is a program, a web address, a class or a site,
  matched as above. An app can appear in at most one workspace's
  `startApps`. For home, an unset `startApps` falls back to top-level
  `inApps` (excluding apps claimed by another workspace); an explicit
  `startApps` (including `[]`) overrides `inApps`.
- **`pinnedApps`** lists the apps whose windows stay open there. Each entry
  is as `startApps` has them: a program, a web address, a class or a site,
  matched to windows the same way, through the same lookups.
- All three are optional. A workspace it doesn't list, or a field it leaves
  out, doesn't ask, starts nothing (except home's `inApps` fallback) and
  pins nothing.
- With no `workspaceSettings` in either file, no workspace asks and
  nothing is pinned. Home used to ask by default. A prompt for every new
  window got in the way, so now it's off until you turn it on.
- A key that isn't a workspace's name (§6.5's rules, no space around it),
  one named twice ignoring case, a field that isn't one of the three, an
  `askForName` that isn't `true` or `false`, a `startApps` or `pinnedApps`
  that isn't a list of text, or an app listed in two workspaces'
  `startApps`, is an error at load naming it. The last good settings stay.
- tide for macOS and tide for Chrome read the same key.

**A new window on a workspace that asks goes to a workspace.**

- When any other app's window opens on a workspace whose `askForName` is
  on, including a link a browser opens as a new window,
  tide opens the name prompt for it. An app in any workspace's
  `startApps` (or home's `inApps`) never asks: it goes to its workspace
  by its rule, wherever you are.
  - This holds only for a window that would take focus anyway (§14.1): one
    you launched, or a new window from the app you're in. The prompt holds
    the keyboard, so a background app's window must not open one under
    your typing.
  - Any other such window opens there, unfocused and marked
    (§14.1). The prompt opens when it's first focused.
  - A dialog or other floating window (§6.4) never asks. It stays with
    its parent, and so does a status popup.
  - How: the shell notes each window that opens (`openwindow`), and when
    one is first focused (`activewindowv2`) looks it up by its address in
    Hyprland's client list (`hyprctl clients -j`), since focus may have
    moved on by then. It asks for a name if the window is on a workspace
    that asks, any monitor's part of it, is tiled, has a class or a title,
    and isn't one of home's apps.
    So a window that takes focus as it opens asks at once, and one the
    focus guard left waiting asks when you go to it.
- The prompt's text starts as the window's short name (below), selected,
  so typing replaces it. Until you type, it follows the window's title,
  since a browser often sets the title after the window maps.
- **The rows** below the text are the typed name, first, when no
  workspace has it yet, then the workspaces (standing ones and home
  included) that match it, scored as the launcher scores. The top row is
  selected, so Enter on a new name makes it, and `↓` picks an existing one.
  A name that's an existing one, in any case, puts that one first instead.
  Until you type, the window's short name isn't a filter: it comes first,
  and every workspace follows in the bar's order, so `↓` reaches any of
  them.
- **Enter** makes the workspace, or uses the one already of that name,
  moves the window there, and focus follows. Enter on the workspace it's
  on keeps the window there, and it doesn't ask again.
- **Esc** closes the window, politely, as `Super+Backspace` does.
  - A window pinned where it is (below) stays open, and a notification
    says it's pinned there.
  - A click on the backdrop does nothing, so a stray click can't close a
    window.
- **One prompt at a time.** A prompt asked for while another is open waits
  its turn. One following another is never taken as the first one's Esc.
  A prompt whose window closes goes, unanswered.
- **`Super+Return`** opens the prompt to go to a workspace, moving no
  window, from any workspace, an empty one included.
  - It needs no focused window, so the text starts empty.
  - Enter on an existing name goes there. Enter on a new name goes to a
    new, empty workspace of that name, which goes again once you leave it
    empty.
  - Esc stays where you are.
  - A second press while it's open asks nothing more.
- **`Super+Shift+Return`** opens the prompt for the focused window, on any
  workspace. Enter moves it, and focus follows; Esc leaves it where it is.
  - With no window focused there's nothing to move, so it does nothing,
    and the shell's log says why.
- **tide's own launches** from a workspace that asks (the launcher, app
  keys, `tide launch`) prompt *before* launching, so the process starts
  with the right
  `TIDE_WORKSPACE` (below), and its first window goes to that workspace
  through the launch's grant (§14.3). Esc there cancels the launch, and
  nothing opens. A home app launches straight away.
  - A launch from a workspace that doesn't ask launches where you are,
    with no prompt.
  - Enter on a workspace that asks, home say, launches there. The window
    opens there, so it would ask as a new window there does. The shell
    notes the launch's classes instead, as it answers, and the first window
    of one of them
    that would ask in the next 15 s keeps home without asking. That's the
    grant's 10 s (§14.3), from `tide launch` making it after the answer,
    with time to start. A launch granting `*` covers any window. One
    that opens later asks, as any other would.
  - `tide launch` reads the focused workspace (below). On one that asks,
    it asks the shell (`qs -c tide ipc call prompt launch`), naming the classes the app's
    window may have, found as its grant finds them (§14.3), and a FIFO in
    `$XDG_RUNTIME_DIR` to answer on. Then it waits.
  - It learns which workspaces ask from `tide-workspaces.lua`'s
    `ask_for_name`, which the shell writes from each one's `askForName`,
    matching a name ignoring case. A file from a shell before that setting
    has none, and then none asks.
  - A key bound to a launcher script grants `--app '*'`, which names no
    app, so for the prompt that launch is looked up too: `conf`'s
    `Super+C`, `runenv google-chat`, names `google-chat` and its
    `--app` window's class. Before, it named only `*`, so a home app
    launched from home asked for a workspace, and went there, or nowhere
    on Esc.
  - The shell answers `workspace NAME` after Enter, or at once for one of
    home's apps, or `cancel` on Esc. `tide launch` then starts the app
    itself, as `--workspace NAME` would, so it keeps its caller's
    environment.
  - The prompt's text starts empty, since there's no window to name it
    from.
  - With no shell to ask, the app launches on the focused workspace, and
    a notification says the prompt couldn't be asked.

**Pinned apps.** A window whose app is one of the `pinnedApps` of the
workspace it's on stays open there.

- tide's close actions leave it open, and a notification says it's pinned
  on that workspace:
  - `Super+Backspace`;
  - the name prompt's Esc (above), which would close a new window;
  - an app's own close and quit keys, `Ctrl+W`, `Ctrl+Shift+W`, `Ctrl+Q`
    and `Alt+F4`, while the pinned window is focused. The app never sees
    them, so `Ctrl+W` doesn't close a Chrome app window's tab or the
    window, nor `Ctrl+Q` quit Chrome. Every other window still gets them.
- It's pinned where it is, not as an app: moved to another workspace, it
  closes as any other does. Minimized, it's still pinned (maintainer,
  2026-11-13). Another app's window on that workspace closes as usual.
- **The window's own close button still closes it.** So do the app's menus
  and a `hyprctl dispatch` from elsewhere. Neither Hyprland nor the shell
  hears of those before the app acts.
- A pinned terminal loses `Ctrl+W` and `Ctrl+Q` for its own uses, such as
  a shell's delete word. Pin only what's never typed in that way.
- The shell's own UI closes no other window, so the prompt's Esc is its
  only close.
- **How, on Hyprland.** It's `hypr/tide/pinned.lua`, which tide's Hyprland
  config loads as it loads the layout, and hands `tide-workspaces.lua`'s
  `pinned` list at each load and `conf_workspaces.reload()`. The shell writes that list
  from `pinnedApps`: per workspace, the classes and sites its apps match
  (`appMatchers`, `inAppPatterns`' own), so Lua matches them as the shell
  does, with no regular expressions.
  - `Super+Backspace` is bound to `pinned.close`, which closes the focused
    window, as `hl.dsp.window.close()` does, unless it's pinned.
  - The app's keys are bound to `pinned.shortcut`. A bind can't be
    conditional on the window, so it's bound for every window, and passes
    the key on to any but a pinned one by returning `{ pass_event = true }`.
    Hyprland 0.56.2 reads a Lua bind's result as a dispatch result
    (`dispatchResultFromLua`, `LuaBindingsRegistration.cpp`), and its key
    handler sends a press whose bind passes it on to the focused window, and
    its release too (`CKeybindManager::onKeyEvent`, `handleKeybinds`).
    For a pinned window it returns nothing, and the key goes nowhere.
    So the app gets the key pressed, not a copy that Hyprland's
    `sendshortcut` would make.
  - A window that can't be read, as one going away, is reported, and the
    key does what it would with nothing pinned.
  - Without `pinned.lua`, the config binds `Super+Backspace` to
    Hyprland's own close and leaves the app's keys unbound.
  - A workspace's name matches ignoring ASCII case there, which is all
    Lua's `lower()` knows.
  - The name prompt's Esc asks the shell's own check, `pinnedOn`, which
    reads the window's class and workspace from Quickshell.
- **How, on tidewm.** tidewm has a window state of its own, `keep_open`,
  which the shell sets (`PinnedData.qml`).
  - The shell keeps open exactly the windows pinned where they are, by the
    same `pinnedOn`, as windows open and move and the settings change.
    tidewm ends it when a window moves to another workspace, and the shell
    sets it again if the window's pinned there too.
  - tidewm's `kill` leaves a window kept open, and its `close_refused`
    event is the shell's notification. tide's tidewm config
    (`tidewm/tide.conf`, §6.8) binds `Super+Backspace` to `kill`.
  - It binds the app's close and quit keys with `--kept-open`, a binding
    that counts only while you're typing in a window kept open, so every
    other window still gets them.
  - A minimized window stays kept open, as it's still on its workspace.

**Reopened windows go back to their workspaces.** An app that closes all
its windows and opens them again, as a browser does when it restarts to
update, would otherwise open them all where you are.

- Each window that closes is remembered for 10 minutes: its app, title and
  workspace. A minimized one's is the workspace it was minimized from.
- A window that opens while its app has no other window open starts that
  app's reopening, for 30 seconds. Each of its windows that opens
  meanwhile goes back, unfollowed, to the workspace of a remembered window
  with its app and title, the one that closed first if more than one has
  them. That workspace is made again if it went.
- A window whose title doesn't match as it opens goes back if it comes to
  match within 5 seconds, while it's still where it opened. Later, it
  could be a page you opened yourself.
- Nothing else moves: a window opened while another of its app is open
  (a new browser window), one moved meanwhile, and one with a title no
  closed window had.
- Matching is by title because no app tells the compositor which window
  is which yet. xdg-session-management, in wayland-protocols' staging
  since 1.48, is meant for that: an app names each window and asks for it
  back before it's shown. KWin 6.7.5 implements it and restores a
  window's desktops; Hyprland, wlroots and tidewm don't. Chromium speaks
  only its draft, `xx_session_manager_v1`, behind its
  `WaylandSessionManagement` feature, off by default (checked in
  Chromium's source, 2026-11). tidewm's and tidesway's `TODO.md` have
  implementing it.
- **How.** On Hyprland and tidewm the shell remembers and sends windows
  back, from the windows Compositor.qml lists (`ReopenedData.qml`,
  `lib/reopened.mjs`). A window is sent once it's shown, so it can flash
  where it opened first. tide on KDE does the same in its KWin script,
  with a copy of `lib/reopened.mjs`.
- **Across a logout.** The shell saves the windows open, and those it
  remembers, to `$XDG_STATE_HOME/tide/windows.json` as they change, at
  most every 2 seconds: each one's app, title and workspace, and nothing
  else. At the next login, or when the shell restarts, those count as
  closed just then, and every window open counts as opened. So a browser
  that restores its session puts each window back where it was, by the
  same rules, and so does any app whose windows come back with the same
  titles. A snapshot more than 7 days old is left unused.
  - Of windows with one title, two terminals say, each stays on its own
    workspace if a saved one with that title was there, so a restarted
    shell doesn't swap them.
  - tide on KDE saves the same list through plasmashell's scripting, to
    `~/.local/state/tide/kde-windows`, as a KWin script can't write a file
    itself (tide-kde's SPEC.md); with Plasma's widgets locked, plasmashell
    refuses scripts, so nothing is saved there.

**The short name.**

- `workspaces.json`'s `namePatterns` is a list of regular expressions,
  in JavaScript's syntax, tried against the window's title in order.
- The first that matches gives its first capture group as the name. For
  example, `\b([A-Z]+-[0-9]+)\b` takes a ticket ID out of
  `ABC-123: Fix login - Tracker - Google Chrome`.
- A pattern that matches with an empty group is passed over.
- Patterns are how to get a better name than the first word, such as an
  issue number or a project from a site's title.
- With no match, the name is the title's first word. A trailing
  ` - APP` or ` — APP` is dropped first, where APP is the window's app
  name (`Google Chrome`, `Mozilla Firefox`), runs of space made one, and
  the title cut to 32 characters at a word break.
  - Punctuation clinging to the word's end goes: `.` `,` `:` `;` `!` `?`
    `|` `…` and dashes. So `ABC-123: Fix login - Tracker - Google Chrome`
    gives `ABC-123` with no patterns too.
  - A word left with no letter or digit, such as a lone `—`, is passed
    over for the next.
  - A title with no such word gives an empty name, and the prompt
    starts empty.
- A pattern that doesn't compile, or has no capture group, is an error at
  load naming the pattern (§16.1). The last good list stays in effect.

**`TIDE_WORKSPACE`.**

- It holds the workspace's name with only its letters and digits kept,
  in any script, NFC-normalized, so shpool and tmux sessions can be named
  after it. `PR-12 login` is `PR12login`, and `Café` stays `Café`. A name
  with none of them gives the empty string.
  - Letters and digits are Unicode's categories L and N, so `日本語` and
    `١٢` stay. Punctuation, spaces, symbols, emoji, marks and control
    characters go.
  - The name is normalized before the rest go, so a decomposed `é` (`e`
    and a combining accent, as macOS can send it) is one letter, and kept.
  - `tide-grant --workspace-name` does it, with Go's `unicode` tables and
    `golang.org/x/text` v0.21.0's NFC (both Unicode 15.0.0 from Go 1.21
    on), whatever the locale: `tr` works on bytes, and `[[:alnum:]]` means
    what the locale says. Without `tide-grant`, a launch starts the app
    with an empty value, and says why.
- Two names that sanitize alike (`PR-12`, `PR 12`) give the same value,
  so they'd share a session. That's accepted.
- `tide launch` sets it for the process it starts: the workspace the
  prompt chose (`--workspace NAME`), else the focused workspace.
  - It reads the focused workspace with `hyprctl -j activeworkspace`, or
    on tidewm with `tide-msg --focused-workspace`. If that fails, the app
    still starts, with an empty value, and the launch says why, in a
    notification too.
  - `uwsm app` keeps it: uwsm 0.27.1 starts an app as a scope by default,
    with `systemd-run --scope`, which runs the command in the caller's
    environment. A service unit (`-t service`) would pass only uwsm's
    session variables, so `tide launch` never asks for one.
- **A running process's environment can't change.** A window moved to
  another workspace later keeps the old value, and so does every window a
  single-instance app (Chrome, a `kitty --single-instance`) opens from its
  first process.
- `tide workspace` prints the focused workspace's sanitized name, for
  scripts that need the current one rather than the one they started on.
  It exits 1, saying why, when it can't read it.
- `conf`'s shpool and tmux startup would name its session from it. That's
  `conf`'s work, not done yet (TODO.md).

**Monitors.** A workspace spans every monitor, as in tide for macOS, and each
monitor has its own part of it, with its own windows and layout.

- **Switching** shows that workspace on every monitor at once. Every
  workspace key, the bar, the switcher and the name prompt switch them all
  together. Focus stays on the monitor it was on.
- **An empty part** shows the wallpaper and that monitor's bar, nothing
  else. A second monitor no window has been put on yet looks like that.
- **There is one bar per monitor**, and each shows the same workspaces in
  the same order, with the current one marked on all of them. No
  workspace is shown elsewhere, so the bar has no accent outline for one.
- **A new window** opens in the focused monitor's part.
  `Super+Shift+Left` or `Super+Shift+Right` (§6.6) moves it into the next
  monitor's part of the same workspace. Moving it to another workspace
  keeps its monitor.
- **The name prompt and the switcher** list each workspace once.
  `TIDE_WORKSPACE` and `tide workspace` give its name, never a part's.
- **Minimizing** is per part (§6.7).
- **How, on Hyprland.** A Hyprland workspace is on one monitor, so each
  part is a Hyprland workspace of its own (checked in 0.56.2's source).
  - The main monitor's part has the workspace's own name, so one monitor
    works exactly as before. Each other monitor's part is named `NAME@OUT`,
    where `OUT` is that monitor's connector, such as `DP-2`. That's why a
    name can't hold `@` (above).
  - The main monitor is the one showing the parts with plain names. At
    login it's the first monitor, which tide's Hyprland config gives home.
  - A monitor that connects after it, as a laptop's panel can at login,
    comes up on a numbered workspace of Hyprland's, which is no tide
    workspace: the bar and the switcher listed it as `1`, and going there
    did nothing (maintainer, 2026-11-16). So when a monitor connects, and
    after a reload, any other monitor showing a numbered workspace is
    given its part of the main monitor's workspace, and the numbered one,
    empty and hidden then, goes. tidewm, tidesway and Plasma show the
    current workspace on a new monitor themselves.
  - Each part, the main one's included, has a workspace rule binding it
    to its monitor, added before it's first used, so Hyprland makes it
    there whichever monitor has focus and whatever dispatch makes it
    (`CWorkspaceStateTracker::create` honors a rule's monitor). The main
    part needs one too: a switch has just focused another monitor when it
    shows the main part.
  - A switch shows each other monitor's part first, then the focused
    monitor's. Showing a workspace on another monitor focuses that monitor,
    so the last one shown keeps focus where it was. tide's Hyprland config
    sets `cursor:no_warps`, so the pointer stays put.
  - A part that's empty and not shown is destroyed as any empty workspace
    is, so empty parts cost nothing.
  - The model is `hypr/tide/span.lua`, plain Lua with tests: the parts'
    names, the rules, a switch's order, and where each window goes after
    a monitor change.
  - The bar, the switcher, the prompt, minimizing, `TIDE_WORKSPACE` and
    `tide workspace` read a part as its workspace: `NAME@OUT` is `NAME`
    (`shell/lib/span.mjs`, `bin/tide`).
  - The bar, the switcher and the prompt switch through the config's
    `conf_workspaces.go(name)`, as the keys do. The prompt's move and a
    launch on a named workspace (a grant, §14.3) go through
    `conf_workspaces.move(address, name, follow)`, which puts the window
    in the workspace's part on its own monitor. Without them, as under a
    Hyprland config that doesn't load tide's, each is Hyprland's own
    `name:` dispatch.
- **How, on tidewm.** tidewm's own workspaces span every monitor, with a
  part on each (tidewm's `docs/ipc.md`), so tide needs no `span.lua`
  there. `GET_WORKSPACES` lists each workspace once, and `move window to
  workspace NAME` puts a window in that workspace's part on its own
  monitor.
- **A monitor going away**, as when the lid closes with a display
  attached or a cable is pulled: Hyprland moves its workspaces to another
  monitor, where only one can show. So tide moves the windows of each of
  its parts into that workspace's part on the main monitor. When that
  monitor comes back, they go back to its part, where the layout places
  each as it arrives. Hyprland itself moves a returning monitor's
  workspaces back (`CMonitor::onConnect`); tide then puts every window
  where its own monitor says.
  - A window's monitor is noted as it opens and each time it moves to a
    workspace, from the part it's in, by connector, for the session. The
    handoff's own moves don't count, and Hyprland moving whole workspaces
    moves no window.
  - It's in tide's Hyprland config, on Hyprland's `monitor.removed` and
    `monitor.added`, which fire after Hyprland has moved the workspaces,
    and after the lid's own handler has moved the panel's back.
    `span.handoff` says which window goes where.
  - On tidewm, a monitor going away moves its windows to the focused
    monitor, each keeping its workspace, and they stay there when it comes
    back (tidewm's `closemon`).
- Closing the laptop lid with an external display attached disables the
  internal panel and moves its workspaces over. With no external display,
  logind suspends.

### 6.6 Keys

Carried over from the current Hyprland and KDE setups (same muscle memory),
with tide for Linux's new keys in **bold**. This is the one table of tide's keys, on every
platform tide runs on:
- **Hyprland/tidewm**: tide for Linux, the same on both except where the
  cell says. `hypr/hyprland.lua` and `tidewm/tide.conf` bind them.
- **KDE**: tide on KDE (mikelward/tide-kde), with `Meta` for `Super`.
- **chromeOS**: tide for Chrome (mikelward/tideco), with `Search`.
- **macOS**: tide for macOS (mikelward/tidemo), whose `Super` is left
  Option or the Win key.

Each row is named by its binding name, which tide's Keyboard shortcuts
(§16), `conf`, tidewm's `--name`, the presets (`keymaps.mjs`) and tide
for macOS use. A row without one keeps its keys. In a cell, "none" is a
binding with no key by default, "—" is no binding there, and "differs"
is a platform's other key, with why. The notes under the table say more.
`conf`'s app keys follow.

| Action | Hyprland/tidewm | KDE | chromeOS | macOS |
|---|---|---|---|---|
| the launcher, on a tap | **tap `Super`**: from Hyprland 0.57, and on tidewm | — | differs: chromeOS's launcher | tap `Super` |
| the launcher: the switcher's Apps tab (§8); `launcher` | `Super+Space` | `Meta+Space` | `Search+Space`: the dashboard | `Super+Space` |
| home, or back to the last workspace; `home_or_back` | **`Super+Tab`** | `Meta+Tab` | — | `Super+Tab` |
| the switcher's Attention tab (§8.1); `attention` | **`Super+A`** | — | `Search+A` | `Super+A` |
| **the next window wanting attention** (§14.3); `next_attention` | none | none | none | none |
| the overview of every workspace's windows (§8.7) | — | — | none | differs: `Ctrl+Up`, Mission Control's key |
| next keyboard layout (§16); `next_keyboard_layout` | **`Super+Alt+Space`** | — | — | differs: macOS's own *(unverified)* |
| a terminal; `terminal` | `Super+T` | — | — | `Super+T` |
| your home folder; `files` | `Super+E` | — | — | `Super+E` |
| the picker's Clipboard tab (§8.4); `clipboard` | **`Super+V`** | differs: Plasma's Klipper | differs: chromeOS's clipboard history | `Super+V` |
| the picker's Fill tab (§8.4); `fill` | **`Super+Shift+V`** | — | — | `Super+Shift+V` |
| the picker's Characters tab (§8.4); `characters` | **`Super+;`** | — | — | `Super+;` |
| close the window, unless it's pinned (§6.5); `close` | `Super+Backspace` | `Meta+Backspace` | differs: Chrome's `Ctrl+Shift+W` | `Super+Backspace` |
| the app's own close and quit, kept from a pinned window | **`Ctrl+W`**, **`Ctrl+Shift+W`**, **`Ctrl+Q`**, **`Alt+F4`** | — | — | differs: `Cmd+W`, `Cmd+Shift+W`, `Cmd+Q` |
| minimize (§6.7); `minimize` | **`Super+Z`** | `Meta+Z` | — | `Super+Z` |
| lock; `lock` | `Super+L` | — | chromeOS's `Search+L` | `Super+L` |
| **report a bug** (§5.4); `report_bug` | **`Super+Shift+B`** | `Meta+Shift+B` | `Search+Shift+B` | `Super+Shift+B` |
| reload the config (below); `reload` | **`Super+Shift+R`** | — | — | `Super+Shift+R`: reloads tide |
| quit, ending the session; `quit` | `Super+Shift+E` | — | — | `Super+Shift+E`: logs out |
| keep awake (§10); `keep_awake` | **`Super+S`** | — | `Search+S` | `Super+S` |
| presenter mode (§10); `presenter` | **`Super+P`** | — | — | `Super+P` |
| go home (§6.5); `home` | **`Super+Home`** | `Meta+Home` | `Search+Home` | `Super+Home` |
| go to the Nth workspace on the bar | **`Super+1…9`** | `Meta+1…9` | `Search+1…9` | `Super+1…9` |
| send the window to the Nth | **`Super+Shift+1…9`** | `Meta+Shift+1…9` | `Search+Shift+1…9` | `Super+Shift+1…9` |
| go to the last workspace on the bar, send the window there | **`Super+0`**, **`Super+Shift+0`** | `Meta+0`, `Meta+Shift+0` | `Search+0`, `Search+Shift+0` | `Super+0`, `Super+Shift+0` |
| the last workspace other than home; `last_other_workspace` | **`Super+End`** | `Meta+End` | `Search+End` | `Super+End` |
| focus the window that way; `focus_left`, `focus_right`, `focus_above`, `focus_below` | **`Super` and an arrow** | `Meta` and an arrow | — | `Super` and an arrow |
| move the window that way; `move_left`, `move_right`, `move_above`, `move_below` | **`Super+Shift` and an arrow** | `Meta+Shift` and an arrow | — | `Super+Shift` and an arrow |
| previous, next workspace with a window; `previous_workspace`, `next_workspace` | `Super+PgUp`, `Super+PgDn` | `Meta+PgUp`, `Meta+PgDown` | `Search+PageUp`, `Search+PageDown` | `Super+PgUp`, `Super+PgDn` |
| move the window to the previous, next workspace; `move_to_previous_workspace`, `move_to_next_workspace` | **`Super+Shift+PgUp`**, **`Super+Shift+PgDn`** | `Meta+Shift+PgUp`, `Meta+Shift+PgDown` | `Search+Shift+PageUp`, `Search+Shift+PageDown` | `Super+Shift+PgUp`, `Super+Shift+PgDn` |
| focus down, up the stack; `focus_down`, `focus_up` | `Super+J`, `Super+K` | `Meta+J`, `Meta+K` | `Search+J`, `Search+K` | `Super+J`, `Super+K` |
| move the window down, up the stack; `move_down`, `move_up` | `Super+Shift+J`, `Super+Shift+K` | `Meta+Shift+J`, `Meta+Shift+K` | `Search+Shift+J`, `Search+Shift+K` | `Super+Shift+J`, `Super+Shift+K` |
| go to a workspace, by name (§6.5); `go_to_workspace` | `Super+Return` | `Meta+Return` | differs: `Search+W`, as Chrome can't bind Return | `Super+Return` |
| move the window to a workspace, by name; `move_to_workspace` | **`Super+Shift+Return`** | `Meta+Shift+Return` | differs: `Search+Shift+W` | `Super+Shift+Return` |
| make the window the master, or held, choose it first (below); `swap_master` | **`Alt+Tab`** | `Alt+Tab` | differs: `Search+Shift+M`, as chromeOS keeps `Alt+Tab` | `Alt+Tab`, with Karabiner |
| grow, shrink the master (`mfact`, by §6.1's step); `grow_master`, `shrink_master` | `Super+\`, `Super+/` | `Meta+\`, `Meta+/` | differs: `Search+N`, `Search+H` | `Super+\`, `Super+/` |
| add, remove a master; `add_master`, `remove_master` | `Super+=`, `Super+-` | `Meta+=`, `Meta+-` | differs: `Search+I`, `Search+D` | `Super+=`, `Super+-` |
| next, previous layout in the cycle (§6.1); `next_layout`, `previous_layout` | `Super+.`, `Super+,` | `Meta+.`, `Meta+,` | `Search+.`, `Search+,` | `Super+.`, `Super+,` |
| **the layout used last**; `last_layout` | none; not on tidewm yet | none | — | none |
| monocle; `monocle` | ``Super+` `` or **`Super+O`** | `Meta+O`, ``Meta+` `` | differs: `Search+O`, as Chrome can't bind a backtick | ``Super+` ``, `Super+O` |
| maximize (§6.3); `maximize` | **`Super+X`** | `Meta+X` | differs: chromeOS's `Alt+=` | `Super+X` |
| fullscreen (§6.3); `fullscreen` | **`Super+Shift+X`** | `Meta+Shift+X` | differs: chromeOS's fullscreen key | `Super+Shift+X` |
| **restore**, from maximize or fullscreen; `restore` | none | none | — | none |
| float or tile; `float` | `Super+Shift+F` or `Super+Insert` | `Meta+Shift+F`, `Meta+Ins` | `Search+Shift+F` | `Super+Shift+F`, `Super+Insert` |
| a floating rule for the window (§6.4); `floating_rule` | **`Super+Alt+F`** | — | — | differs: `Super+Shift+I`, as Super can't take Alt |
| maximize the window under the pointer | **`Super`+middle-click** | — | — | `Super`+middle-click |
| resize the master | **drag the edge between the masters and the stack** | the same | differs: a tile's own edge, when let go | differs: a tile's own edge |
| resize a floating window | **drag its edge or corner** (§6.4) | the same | the same | the same |
| move, resize a floating window | `Super`+left-drag, `Super`+right-drag | — | — | `Super`+drag, `Super`+right-drag |
| notification center; `notifications` | **`Super+Shift+N`** | — | chromeOS's `Search+Shift+N` *(unverified)* | — |
| screenshot of the screen; `screenshot` | `Print` | — | differs: chromeOS's screen capture | `Print` |
| screenshot of the window; `screenshot_window` | **`Alt+Print`** | — | differs: chromeOS's screen capture | `Alt+Print` |
| screenshot of a region; `screenshot_region` | `Shift+Print` or `Super+Print` | — | differs: chromeOS's screen capture | `Shift+Print`, `Super+Print` |
| mute the microphone, system-wide; `mute_microphone` | **`XF86AudioMicMute`** or **`Super+Shift+M`** | — | — | the mic-mute key, `Super+Shift+M` |
| media, brightness, volume and calculator keys | as today, with OSD | Plasma's | chromeOS's | macOS's |

**Per platform:**
- **Hyprland and tidewm.** Every key is in both configs but where a cell
  says otherwise. Hyprland's `screenshot` option (§6.8) takes the
  `Print` keys, and its `terminal` and `files` options `Super+T` and
  `Super+E`: `xdg-terminal-exec` and `xdg-open` without them. Hyprland
  binds the tap from 0.57: before it, a release binding fired after every
  `Super` chord. tidewm binds it with `--release Super_L`.
  A binding with no key is named on both, for the Keyboard shortcuts
  page to give it one: Hyprland's `bind(NAME, {}, ...)`, and tidewm's
  `bindsym --name NAME none ...`.
- **KDE.** KWin global shortcuts, each starting `tide:` in System
  Settings' Shortcuts, where you can change them. "—" there leaves the key to Plasma's
  own shortcut, if it has one. `Meta+Space` is tide's launcher, and
  `Meta+Return` and `Meta+Shift+Return` its name prompts, from `tide-kde.service` and scripts'
  `setup-kde` (§8.5). A pinned window
  closes as any other: a KWin script can't take an app's keys.
- **chromeOS.** tide for Chrome's commands work only while a Chrome window
  has focus. "chromeOS's" marks a key the system binds, not tide for
  Chrome. Chrome can't bind `\`, `/`, `=`, `-`, a backtick, Return or
  Backspace to an extension, so those moved; `Search` and an arrow is
  Home, End, Page Up or Page Down there, so the arrows have no key, and
  workspaces step with Page Up and Down. `Search+Shift+M`, swap with the
  master, leaves the microphone no key. A pinned app closes as any window
  does, then reopens.
- **macOS.** Karabiner turns `Super` into Ctrl+Option+Command; without
  it, `Super` is plain Option and `Alt+Tab` has no key. `Super` already
  holds Option, so `Super+Alt+F` moved. The `Print` keys are F13 there
  *(unverified)*. Resize mode has no key, since tide has none.
- **Keys of one platform alone**, such as tide for macOS's dashboard and
  trackpad swipe, tide for Chrome's app keys, and the keys each frees from its
  system, are in that platform's own spec: tide on KDE's README, tide for
  Chrome's §7 and tide for macOS's §7.

**What they do**, beyond the table:
- **`Super+A`** lists every window wanting attention, on any workspace,
  most recent first; Enter goes there.
- **`next_attention`** goes to the top of that list, as Enter there
  does. That clears its mark, so the next press goes to the next one.
  With none, it does nothing.
- **`Super+Alt+Space`** works once there are two layouts, on every
  keyboard (§16), as a click on the bar's layout label does.
- **The picker.** `Super+V` opens what you've copied, and emoji and
  symbols by name; Enter pastes. V as in paste, as on Windows.
  `Super+Shift+V` opens your snippets and each Bitwarden login's
  username, password and 2FA code; Enter types it. `Super+;` opens emoji
  and symbols by name; Enter pastes. It isn't Windows's `Super+.`, which
  is the next layout here.
- **The app's own close and quit keys** pass on to every window but one
  pinned on its workspace, which never sees them (§6.5).
- **`Super+Z`** puts the window's icon in the corner tray, and a click
  there restores it (§6.7).
- **`Super+Shift+R`** also starts tide's shell if it isn't running
  (Reload, below). **`Super+Shift+E`** quits the compositor, and is a
  rescue key too (§6.8).
- **`Super+S`** turns keep awake on or off, as the bar's icon does; the
  OSD says which. **`Super+P`** is Do not disturb and keep awake
  together.
- **`Super+1…9`** count along the bar, so `Super+1` is home, as
  `Super+Home` is; past the last workspace, nothing. `Super+Shift+1…9`
  send the window there and stay where you are. `Super+0` and
  `Super+Shift+0` do the same for the last.
- **`Super+End`** goes from home where `Super+Tab` goes, and from any
  other workspace to the one before it, so presses toggle between two.
  `Super+Tab` goes home from any other workspace, and from home back to
  the last other one still there, so presses toggle.
- **`Super` and an arrow** focuses the window that way. At a monitor's
  edge it takes the nearest window on the next monitor that way, or that
  monitor itself if it shows none; past the last monitor, nothing. The
  rule is below.
- **`Super+Shift` and an arrow** moves the window the same way. On its
  monitor it swaps with the window that way. At the edge it goes onto the
  next monitor, joining the workspace showing there at the edge it came
  in by. A floating window goes straight onto the next monitor, still
  floating, at the same relative spot and its size (below). Either way it
  keeps focus; past the last monitor, nothing.
- **`Super+PgUp` and `Super+PgDn`** step through the bar's order,
  wrapping from the last to home and back. They pass over an empty
  workspace, standing or made, and one whose only windows are minimized
  (§6.7): Hyprland has none on it. With no other that has a window,
  nothing. With `Shift`, they move the window to the very next
  workspace, empty or not, and follow it.
- **`Super+Return`** opens the name prompt (§6.5), listing the existing
  names. Type to filter them or to name a new one; Enter goes there,
  making the workspace if it's new. It moves no window, so it works with
  none focused. **`Super+Shift+Return`** opens the same prompt, and Enter
  moves the focused window there, making the workspace if it's new; with
  no window focused, nothing.
- **The layout used last** is the workspace's layout before this one, so
  two presses come back, as dwm's `Super+Space` does. dwm's preset (§16)
  puts it there, and Keyboard's shortcuts can give it any key.
- **`Super+O`**: O as in one window. It's tide for Chrome's key too.
- **Restore** puts the window back in its tile from maximize or
  fullscreen.
- **`Super+Shift+B`** reports a bug: it copies a report of the last 30
  seconds and opens a new issue to paste it in (§5.4). B as in bug; the
  maintainer's pick, on every platform (2026-11-18).
- **`Super+Alt+F`** opens the Floating settings (§16) with a rule filled
  in for the focused window, its class and exact title, the title
  selected to trim; Enter adds it, Esc doesn't.
- **Dragging the master's edge** resizes it, as `Super+\` and `Super+/`
  do, following the pointer, with no key held (below).

**`conf`'s keys.** `conf` loads tide's configs and adds its owner's app
keys: the `terminal`, `files` and `apps` options on Hyprland (§6.8), and
`bindsym` lines in its tidewm config, which the session reads after `tide.conf`. Most run `scripts`'
launchers through `runenv`. They're `conf`'s, not tide's:

| Keys | Action |
|---|---|
| `Super+T`, `Super+E` | kitty, and yazi in kitty, in place of tide's terminal and files |
| `Super+W` | a terminal on the workstation |
| `Super+G`, `Super+F`, `Super+Shift+G` | the browser, in its first, second and third profiles |
| **`Super+C`**, **`Super+Shift+C`** | Google Chat and Google Calendar (`runenv google-chat`, `runenv google-calendar`) |
| `Super+M` | Google Meet |
| `Super+Y` | YouTube Music |
| `Super+H` | the home folder |
| `Super+N` | a notepad |
| `Super+B` | connect the headphones |

`conf`'s Terminal on the VM, which had `Super+V`, has no key now; the
launcher finds it.

tide for macOS binds the same app keys but `Super+B`.
tide for Chrome binds `Search+G` for the browser and four web apps of
its own (tide for Chrome §9).

**Reload.** `Super+Shift+R` runs `tide reload`, for after editing a
config or when the bar is gone. i3's and sway's `Super+Shift+C` is their
preset's (§16).
- It reloads the compositor's config: `hyprctl reload`, or in tidewm's
  session (§5.3) `tide-msg --if-current reload`. tidewm keeps what it had
  when the file has errors, and says them. A tidewm that was updated
  since login isn't reloaded (§7.4): the notification says to log out
  and back in.
- It starts the shell (`systemctl --user start tide.service`) only if it
  isn't running. A running shell is never restarted, which would close
  its popovers and the launcher. One that has failed is reset first, so a
  shell fixed since starts again.
- In tidewm's session it tells a running shell, which reads the config's
  errors again (§7.4).
- A config that didn't reload, or a shell that didn't start, is said in
  a notification and the journal.
- A plain Hyprland login, outside the tide session, binds it to
  `hyprctl reload` alone.
- It isn't a resize mode, as `Super+Shift+R` is in some setups: tide has
  none. A floating window resizes by its edge or `Super`+right-drag, and
  the master by its edge or `Super+\` and `Super+/`.

The arrows use one rule, tide for macOS's, in the layout's `direction.lua`
(§20). Of the windows or monitors whose center is on that side, it takes
the one sharing the most height with where you are, then the one whose
center is nearest, then the first in layout order. On the focused
monitor, a window must share some height with yours. So in tile, the
stack isn't above or below the master: from the master, `Super+Up` goes
to the monitor above. Up and down are the same rule turned on its side,
sharing width instead of height. The next monitor is
compared against the current monitor. A window on it is one at the edge you
come in by, compared against the focused window. A moved window lands in the
place in that workspace's layout nearest that edge, sharing the most height
with where it was.

A floating window moved onto the next monitor keeps its place and size as
far as it can (`direction.place`):
- It keeps its relative spot. Its top-left corner's offset in the old
  monitor's work area, as a share of that area's width and height, gives
  the offset in the new one. One near the top left lands near the top left.
- It keeps its size, unless it is wider or taller than the new work area.
  Then it shrinks to that width or height, and no further.
- It is then moved just enough to be wholly inside the new work area. One
  in the bottom-right corner stays at that corner on a smaller monitor.

The work area is the monitor less what the bar and other layers reserve.
Hyprland's monitor move keeps the window's offset from the monitor's
corner, so the layout follows it with a resize, where the size changes,
and then a move to the place. The resize comes first because Hyprland's
floating resize keeps the window's center.

Hyprland 0.56's own dispatchers don't do this. At the last monitor's edge,
`movefocus` wraps around to the far side of the same monitor. Under a Lua
layout, `movewindow` swaps the window with its neighbor in Hyprland's own
window order, which isn't the layout's, and never leaves the monitor
(`CLuaTiledAlgorithm::moveTargetInDirection`). For a floating window it only
pushes it against the edge of its own monitor's work area
(`CDefaultFloatingAlgorithm::moveTargetInDirection`). So the keys call the
layout's `focus_side` and `move_side`, and `focus_vertical` and
`move_vertical` for up and down; without the tide layout, tide's Hyprland
config binds the built-in dispatchers instead, with a monitor move for a
floating window.

- **Drag to resize, on every platform and compositor.** A window's shadow
  is where a drag resizes it, floating or tiled, and the zone is at least
  as wide as the shadow. Hover a window to focus it, then drag its shadow.
  - The edges that drag are the focused window's that touch another window
    and have something to resize, and a lone window's sides when it isn't
    the display's full width. An edge at the display's edge doesn't drag.
  - Rows within a stack don't resize yet (`TODO.md`).
  - With shadows off, the zone is 8 px outside a floating window and 4 px
    either side of a tiled edge, so the mouse can still resize.
  - On KDE Plasma it needs tide's window decoration (tide-kde).
  - Hyprland's tiles don't follow this yet: focus follows the pointer onto
    the neighbor before a press, so the focused tile's shadow is never
    under it. Their edge drags from 4 px either side (`TODO.md`).
- **Dragging interior column edges.** A plain left-press within 4 px either
  side of any interior column edge, or on a shadow across it, starts a drag,
  and only that edge follows the pointer until the button is released.
  - The edges are every vertical boundary between adjacent columns: between
    the masters and the stack in `tile` (and `threecol` with one stack
    window), between any two adjacent columns in `twocol` (including between
    masters, with or without a stack), and either side of `threecol`'s
    master with stacks on both sides.
  - Dragging an edge moves only the two columns bordering it, leaving other
    columns in place. Adjusting `mfact`, `nmaster`, or `layout_defaults`
    resets `twocol`'s masters to equal widths and `threecol`'s stacks to
    symmetric widths.
  - **A lone window's** left and right edges drag its width, and it stays
    centered, so both sides move: the edge's distance from the work area's
    center is half the width, from 10% to the whole width. When a lone
    window spans the full work area width, its screen edges do not drag.
    That width is the part's own (`layoutmsg single <value>`, or `single
    reset` for the rule again) in place of the single-window rule. A second
    window tiles as ever, and the width comes back whenever the part is down
    to one. The layout must have placed the window alone: one left alone
    without a recalculate is still where its old tile was.
  - The rows of a stack are always equal, so there's no edge to drag
    between two of them.
  - Anywhere else, and over a floating window, its resize zone, or a
    notification or other top or overlay layer, the press reaches the app
    as usual. Background and bottom layers (wallpapers) sit under the tiles,
    so a centered lone window's edge or shadow over one still drags. Presses
    on a monitor that isn't focused, under a fullscreen or maximized window,
    or with a special workspace shown also pass on.
  - Each press finds the edge from the windows as they are then: the
    workspace's mapped, tiled windows that aren't hidden in a group, where
    Hyprland is putting them (`at` and `size`). Their count picks the
    edges, and the box around them is the work area the drag maps to
    `mfact` or column weights.
  - The layout keeps no copy of where it put the tiles. Hyprland doesn't
    lay out a workspace its last tiled windows leave, so a copy would keep
    an invisible edge there.
  - The same read of the windows finds a floating window over the edge.
    If the windows can't be read, the press passes on.
  - While any of the bar's popovers or menus is open, every press passes
    on. Each is an `xdg_popup` of the bar, and Hyprland 0.56.2's Lua sees
    only a layer's own surface, so the shell tells the layout
    (`tide_layout.set_popups_open`). What it tells is whether the one open
    popover §7.1 allows is there (`PopoverData.qml`). It says again as it
    starts and after a config load, which starts the layout afresh.
  - It's the layout's own, in Lua: `drag_press` and `drag_release`, bound
    to the plain left button's press and release.
  - Hyprland 0.56.2 can't do it for us. With no gaps the edge is inside a
    tile, so `resize_on_border` never starts there. A drag that does reach a
    tiled window is only a relayout to a Lua layout
    (`CLuaTiledAlgorithm::resizeTarget` drops the delta; main, 2026-10-31,
    too). So `Super`+right-drag doesn't resize a tile either.
  - Lua sees no pointer motion, so a 16 ms timer follows the pointer, and
    only while a drag is on. It sends an `mfact` layoutmsg when the value
    changes.
  - There's no resize cursor on this edge: Hyprland's comes only from
    `resize_on_border`, and its Lua can't set one.
  - The grab is `resize_grab`, a `setup()` option, in pixels either side;
    0 turns edge dragging off.
  - A shadow across the edge is part of the zone, as far as it reaches.
    By default that's the focused tile's, on its neighbor's side of the
    edge and only beside that tile. With shadows on every window, it's both sides.
  - A press in the zone doesn't reach the app under it: a scrollbar
    within the shadow of the window beside it, say.
- **The workspace history.** `Super+Tab` and `Super+End` read one
  history: the workspaces other than home, the last used first. On
  Hyprland it's a Lua binding's in tide's Hyprland config, kept from the
  config's load; on tidewm the shell keeps it, from its start. Both keys
  skip a workspace removed since, so from home with none left,
  `Super+Tab` does nothing. `Super+End` never goes to home, so it isn't
  Hyprland's `workspace previous`.
- **Keys the shell does.** These keys call tide's shell, with `qs -c tide
  ipc call`: `Super+Space`, `Super+A`, `Super+V`, `Super+Shift+V`,
  `Super+;`, `Super+Shift+N`, `Super+Z`, `Super+S`, `Super+P`,
  `Super+Alt+F`, `Super+Return` and `Super+Shift+Return`.
  - On tidewm, which knows neither the bar's order nor home, so do
    `Super+1…9`, `Super+0`, their `Shift` forms, `Super+Home`,
    `Super+Tab`, `Super+End`, and `Super+PgUp` and `Super+PgDn` with
    their `Shift` forms: tide's tidewm config runs `workspaces go N`,
    `workspaces send N`, `workspaces home`, `workspaces homeOrBack`,
    `workspaces lastOther`, `workspaces next`, `workspaces prev`,
    `workspaces moveNext` and `workspaces movePrev`. Without the shell,
    `Super+PgUp` and `Super+PgDn` fall back to tidewm's own `workspace
    next` and `prev`, which go in the order the workspaces were made and
    stop at empty ones.
  - Without the shell, a notification says the key needs it, on Hyprland
    and for tidewm's workspace keys; tidewm's others do nothing. On
    Hyprland, `Super+Space` runs the `launcher` option instead where one
    is set (§6.8), `Super+Shift+N` opens swaync's center instead, and
    `Super+A` also focuses the urgent window, or the last one.
- **`Alt+Tab`** was `Super+Return`. It's dwm's zoom, except on the master:
  plain dwm's `zoom` swaps the master with the top of the stack, and this
  swaps it with the window that was master before. The layout remembers
  that window per part, and takes the top of the stack once it's
  gone.
  - Held, it chooses the window first. Each further `Tab` while `Alt` is
    down moves focus to the next window on the workspace, in layout order,
    round from the end; `Alt+Shift+Tab` goes back. Letting go of `Alt` makes
    the focused window the master, or leaves it if it's the master already.
    `Escape` while `Alt` is down puts focus back and makes no master. Focus
    moving is the only cue: there's no switcher to draw. A tap is the swap
    above, made as `Alt` comes up.
  - tidewm and tidesway: `zoom next` and `zoom prev`. Hyprland: from 0.56,
    which reports a key coming up to the config; before it, `Alt+Tab` is the
    swap alone. Hyprland binds `Escape` and `Alt+Shift+Tab` only while
    you're choosing, so they reach apps otherwise.
  - KDE and tide for Chrome can't hear `Alt` come up, so a half-second
    pause after the last `Tab` makes the choice instead; a focus change or
    a workspace switch meanwhile cancels it, and neither has `Escape` or a
    way back. tide for Chrome's key is `Search+Shift+M`. macOS hears Alt
    come up through its event tap, but Karabiner leaves `Alt+Shift+Tab`
    as the app's own key, so there's no way back there either.
  - Hyprland takes a bound key from every app, so `Alt+Tab` no longer
    reaches one, such as a remote desktop or a VM viewer.
- **`Super+Return`** used to move the focused window. It goes to a
  workspace now, so it works with no window to move. Moving is
  `Super+Shift+Return`, which nothing else used.
- **`Super+S`** was left unbound for a per-machine `secureshell` launcher.
  It's keep awake now; `Super+D` stays free for one.

Two keys are dropped: `Super+Shift+\` (toggle to BSP) and `Super+P`
(pseudo-tile). Both exist only for dwindle, which tide doesn't use, and
`Super+P` is presenter mode now.
Rotate master goes too, since the layouts replace it; its `Super+O` is
monocle now. `Super+1…9` and `Super+Shift+1…9`, which went to and sent a
window to a numbered workspace, count along the bar now: a number is a
position in the bar's order (§6.5), home first, not a workspace's name.

### 6.7 Minimized windows

See [`minimized.png`](docs/mocks/minimized.png): option C, floating icons
in the bottom-right corner. The other four options there were weighed and
not taken.

- **`Super+Z` minimizes the focused window.** It leaves the layout, which
  re-tiles without it.
  - Focus goes to the window under the pointer, as when you close one
    (§14.2): usually the one that re-tiled into its spot. With the
    pointer over no window, such as the bar or a gap, focus goes to the
    window you were in before on that monitor. So it does with the
    pointer on another monitor, where it only is when you moved focus
    without it, even over a floating window that overhangs it. The
    pointer stays put.
  - Hyprland's own silent move would focus the window at the old one's
    middle, or else the workspace's first (`Actions::moveToWorkspace`,
    0.57.1). So the shell minimizes through the focus guard,
    `tide_focus.minimize`, which focuses the right one after it.
    tidewm does the same itself.
  - `Super+Delete` was the other candidate. It's ambiguous with
    `Super+Backspace`, which closes the window: a Mac keyboard labels
    Backspace "delete".
  - The key asks the shell to do it (Keys the shell does, §6.6), since
    only the shell can bring a window back. With no shell, the window
    stays.
- **Which windows are minimized:** only the ones `Super+Z` minimized.
  - An app's own minimize button does nothing, as before. Hyprland
    doesn't act on an app's minimize request, and turns another client's
    (a taskbar's) into a `minimized` event, which tide ignores.
- **The tray.** While the part a monitor shows has minimized windows,
  a small tray floats in that monitor's bottom-right corner, with one app
  icon per minimized window.
  - It's drawn like a popover, 12 px in from both edges, and 12 px over
    a bottom bar. It reserves no space, so nothing re-tiles when it comes or goes; it covers the
    corner of the tile under it.
  - The icons are in the order the windows were last used, the latest
    nearest the corner. Since `Super+Z` minimizes the focused window,
    that's the order they were minimized in.
  - It grows to the left, one icon per window.
  - A workspace with no minimized windows shows no tray.
- **An icon's tooltip** is its window's title, above it.
- **Clicking an icon restores its window:** the window goes back to the
  part it came from and takes focus. The layout places it as it places
  any window that arrives.
- **The switcher** (§8.1). The Windows tab lists minimized windows with the
  rest, each under the workspace it came from, marked minimized, and Enter
  restores one. So does Enter on the Attention tab, for a minimized window
  that wants attention.
- **Anything else that brings one up restores it first:** a
  notification's click, its grant running out, or the app's activation
  with a grant (§9, §14.3). The focus guard moves it back to its workspace
  and focuses it there, rather than showing the minimize workspace.
- **Attention** (§14.4). A minimized window can still want attention. Its
  icon shows on its workspace's chip on the bar, as any marked window's
  does, and a click on it there restores it.
- **Several monitors.** Minimizing is per part (§6.5, Monitors). Each
  monitor's tray shows only the windows minimized from the part it shows
  (decided by the maintainer), and a restored window goes back to that
  part, on its own monitor. The bar counts them all toward the
  workspace.
- **A workspace whose windows are all minimized** stays on the bar, with
  no icons (maintainer, 2026-11-13), as on tidewm. Going there shows the
  tray, and the switcher's Workspaces tab says it's minimized.
  - Hyprland destroys it once you leave it, as an empty one is (§6.5),
    since it has no windows left. Its minimized windows wait under its
    name, so the bar lists one for each name a minimized window waits
    under that no workspace has, after the rest, by name, as a standing
    one not made yet is listed. Going there makes it again.
- **Hyprland pieces** (checked in 0.56.2's source):
  - Hyprland has no minimize. A minimized window moves to a special
    workspace named after the part it came from,
    `special:minimized:PART`, where `PART` is the workspace's name on the
    main monitor and `NAME@OUT` on another (§6.5). Nothing shows that workspace, so the window
    is hidden. Only tide puts windows there, so being on one is what
    minimized means, and a restarted shell reads it all back from the
    workspace names, with no state of its own.
  - Minimizing is `hl.dsp.window.move({ workspace =
    "special:minimized:PART", follow = false, window = "address:0x…" })`.
    With `follow` false the move is silent, and focus goes to the window
    under the moved one's middle, else wherever Hyprland refocuses
    (`Actions::moveToWorkspace`, `ConfigActions.cpp`).
  - Restoring is the same dispatch to `name:PART` with `follow` true,
    which shows that part and focuses the window.
  - An app's minimize request only sets `requestsMinimize` on its
    surface, which nothing reads (`XDGShell.cpp`, and `XWM.cpp` for
    XWayland apps). A
    `wlr-foreign-toplevel` request posts `minimized>>ADDRESS,1` and does
    nothing more (`ForeignToplevelWlr.cpp`).
  - A special workspace can't be renamed (`CWorkspace::rename` returns
    early for one). tide offers no rename (§6.5), so only one made with
    `hyprctl` leaves its minimized windows under the old name, where the
    Windows tab still finds them.
  - Special workspaces aren't on the bar (§7.2), and nothing in tide or
    `conf` toggles one into view.
- **tidewm's pieces** (§5.3). tidewm has its own `minimize`, which hides
  a window on the workspace it's on, so the shell reads a window tidewm
  says is `minimized` as one on Hyprland's minimize workspace, and the
  bar, the tray and the switcher treat it alike. Focusing it, by any
  means, brings it back, as `[con_id=N] focus` does from the tray. Its
  workspace stays while it waits, so it's on the bar as Hyprland's is.

### 6.8 The Hyprland config

tide ships its own Hyprland config, `hypr/hyprland.lua`, so it runs
without `conf`. It holds tide's keys (§6.6), window rules, look and input
defaults, loads the layout, focus guard, span and pinned modules, and
reads the settings files the shell writes (`tide-*.lua`).

- **Where.** `make install` puts it in `~/.config/hypr/tide/`, beside
  the layout and the input scripts it runs (`apply-input.sh`,
  `watch-input.sh`, `next-layout.sh`).
- **Who reads it.** With no `~/.config/hypr/hyprland.lua` or
  `hyprland.conf`, `tide-hyprland` starts Hyprland with `--config` on it.
  `TIDE_HYPRLAND_CONFIG` names another.
  A config of your own that never names tide, as an old `hyprland.conf`
  left behind, gives a session without tide's keys: `tide-hyprland` says
  which file in the journal.
- **Your own on top.** Your `hyprland.lua` gives a table of options: the
  terminal, the file manager, a command helper scripts run under, input
  options (a keyboard variant), each mouse's handedness and wheel speed,
  your own app keys (`apps`, a function given tide's `bind`), what a plain
  Hyprland login also starts, the launcher's fallback and the screenshot
  command. An unknown option, or one of the wrong type, fails the load by
  name. `conf` does this with its owner's preferences.
- **Layered, as on tidewm.** The session runs Hyprland on
  `hypr/session.lua`, which `make install` puts beside `hyprland.lua`
  (maintainer, 2026-11-16). It runs your `hyprland.lua` for its options
  alone, then tide's with them, which applies the settings pages, then
  `hyprland.local.lua`. Yours returns its options, or runs tide's
  `hyprland.lua` with them as before, which under the session hands them
  over instead, so tide's runs once. A `hyprland.lua` of yours that's
  missing, broken or never loads tide's still leaves tide's keys, layout
  and the pages' settings, and a notification says what went wrong. What
  else yours does runs before tide's, so a setting tide makes too goes in
  `hyprland.local.lua`. A `hyprland.conf` left behind isn't read, and the
  journal says so. An install from before `session.lua` runs as before.
- **Rescue keys.** The file's first act binds `Super+T`, your terminal,
  `Super+Space`, the launcher, and `Super+Shift+E`, quit: quit, the terminal
  and the launcher always keep a key (§16). A load that stops part-way, on
  a wrong option or a settings file this Hyprland can't take, keeps them,
  so there are keys to fix it with. A load that reaches the real bindings
  unbinds them first. tidewm and tidesway do the same with config.h's
  `Alt+Shift+Q`, `Alt+Shift+Return` and `Alt+P`, under a config with an
  error or no key that quits.
- **Its defaults.** A US layout, right-handed mice at Hyprland's speed,
  `xdg-terminal-exec` on `Super+T`, `xdg-open` on your home folder on
  `Super+E`, grim and slurp for screenshots, and a notification where the
  shell isn't running to open the launcher.
- `hyprland.local.lua` still loads last, so a machine's settings win.
- **tidewm's.** The tidewm session's keys are the same, in tidewm's own
  syntax: `tidewm/tide.conf`, which `make install` puts in
  `~/.config/tidewm/`.
- **Layered.** The tidewm and tidesway sessions read `tide.conf`, then
  your `~/.config/tidewm/config`, then the settings pages' `tide-*.conf`,
  then the display arrangement Displays saves (maintainer, 2026-11-16):
  `tidewm/session.conf`, which `make install` puts beside `tide.conf` and
  `tide-tidewm` passes with `-c`. Its includes are relative, so they're
  beside it; tidesway reads its own `tidesway.d/*.conf` after it. A later one
  wins where two say the same thing, as a later binding of the same keys
  replaces the earlier one. So yours says only what it changes, and one
  that's missing, broken or lost its include of `tide.conf` still has
  tide's keys and the pages' settings. The pages write only what you
  changed there, so they win over yours only for those. An older config
  that includes `tide.conf` and `tide-*.conf` itself works as before.
  `tide.conf` includes neither the pages nor the outputs, as tidesway
  reads a file once, where the first include put it. An install from
  before `session.conf` reads your config alone, as before, and the
  journal says to run `make install`.
- **tide.conf's names.** `tidewm/config_test.sh` checks that `tide.conf`
  binds every name `hyprland.lua` does, so `keys.json` serves both. It leaves out one:
  `last_layout`, which tidewm has no command for yet.
  `restore` and `next_attention` have no key, as on Hyprland, but are
  named, with tidewm's `none` for the keys (§6.6). An older tidewm,
  without `none`, reports both lines as errors and loads the rest.
- **Names.** The Lua calls the shell makes, such as
  `conf_workspaces.reload()`, keep the `conf_` names from when this code
  was `conf`'s.
## 7. Bar

See [`bar.png`](docs/mocks/bar.png).

### 7.1 Layout

- The bar is a layer-shell panel, on the top layer, on every monitor,
  36 px tall, with an exclusive zone so tiling stays off it.
- **It runs along the top edge, or the bottom.** It's at the top unless
  `barPosition` (§15) says `bottom`. Changing it moves every bar at once,
  with no restart, and tiling ends above it. tidewm keeps windows off a
  bottom exclusive zone as off a top one: its `arrangelayers` hands every
  layer surface to wlroots' `wlr_scene_layer_surface_v1_configure`,
  whatever its anchors. Hyprland does too *(unverified)*. waybar's bar,
  the fallback, stays at the top. See
  [`bottom-bar.png`](docs/mocks/bottom-bar.png).
- **Everything that opens from it opens away from its edge:** popovers,
  menus and tooltips drop down from a top bar and rise from a bottom
  one, the same distance from the item. `Theme.hangEdge` and
  `Theme.hang` give the edge and gap (`shell/lib/barside.mjs`).
- **It is a plain rectangle flush with its edge and both sides:** no
  margin, no corner radius, no shadow, no floating pill. Rounded corners
  belong only to things that pop up (popovers, notifications, the launcher).
- **The Bar page places the bar's items** (§16), in three zones: left,
  center and right. The items are the logo, the workspaces (with the
  layout symbol after them), the window title, the status icons as one
  group, and the clocks. Each goes in any zone, in any order, or is
  turned off.
  - By default the bar is as described below: the logo and workspaces
    left, the title centered, the status icons and then the clocks right.
  - **The clocks are an item of their own,** not a status icon, so they
    can sit on the left or in the middle, as the workspaces and the title
    can. They were once one of the status icons: clocks turned off there
    (`barIcons`) stay off until the layout says otherwise. A change to the
    Icons list stores the layout first while it doesn't name the clocks
    (none stored yet, or one from before), so that choice isn't lost with
    the old list.
  - The center zone sits on the bar's true middle, whatever the sides
    hold. With an odd number of items, the middle one is centered on it,
    the others to its left and right. With an even number, the first half
    ends at the middle and the second half starts there, the gap between
    them split evenly: the workspaces and the title both centered meet at
    the middle. It moves over only as far as it must to clear the sides,
    keeping clear of the left when it can't clear both. Spacers between items
    couldn't do that: two stretching spacers center what's between them
    only when the sides are the same width.
  - The window title takes the room its zone leaves, up to its own width,
    and keeps 32 px from what's beside it. In the center it grows only
    until its zone reaches a side, so the zone's middle stays put.
  - The pills aren't placed. They start the right zone, or sit at the
    right edge with it empty, and show only while they have something to
    say, so a warning is never moved off or hidden. The config errors'
    warning stays first in the status icons, wherever they go, and shows
    even with them turned off.
  - An item with nothing to show, such as the title with no window
    focused, takes no place, so it leaves no gap — except a shown title
    sharing the center zone (when it isn't the middle item of an odd
    center), which keeps its half so the other centered items don't shift
    when the title comes and goes.
  - It's `barLayout` in `appearance.json` (§15); `shell/lib/barlayout.mjs`
    makes a stored list whole and places the items.
- **Left:** tide's logo, two waves in the accent blue
  (`shell/icons/tide-symbolic.svg`), then every workspace by name: the
  standing ones, home first, then the rest in the order they were made
  (§6.5), then the layout symbol. A tap on the logo opens the launcher
  (§8.2) on that bar's monitor. With the switcher open there, on any
  tab, the tap closes it: its backdrop covers the bar, and a click on the
  backdrop closes it. Open on another monitor, it moves to this one, on
  Apps. Its click
  target runs out to the bar's left edge, so the corner opens it.
- **Right:** the Presenting pill while presenter mode is on (§10), privacy
  pills (screen shared, mic live), and the compositor's config errors
  while it has any (§7.4). Then, by default, third-party tray icons and
  the built-in status icons: the keyboard layout (once there are two), keep-awake, Bluetooth
  and its audio devices, network, volume %, battery %, CPU %,
  notifications, session. Then the clocks, local's last (§7.3), which
  are their own item.
- **The Bar page chooses which of those show, and their order** (§16).
  - It's `barIcons` in `appearance.json` (§15): a list of `{"id":
    "network", "shown": false}`, in the bar's order. The ids are `tray`,
    `keyboard`, `keepawake`, `bluetooth`, `headphones` (the audio
    devices), `network`, `volume`, `battery`, `sysmon`, `notifications`
    and `session`. A list from before that names `clocks` has it dropped:
    the clocks are the layout's (above).
  - `shell/lib/baricons.mjs` makes a stored list whole, as tide for
    macOS's `bar.icon_list` does. An id it doesn't know or names twice is
    dropped, so a list from a newer tide still loads. An icon the list
    leaves out, one added since, goes in after the one it follows by
    default. Every icon shows unless turned off.
  - **The pills and the config errors aren't.** Each shows only while it
    has something to say: a privacy pill hidden by choice would hide that
    the screen or mic is in use, and a hidden error would leave a missing
    key unexplained.
  - The bar follows a change at once. An icon turned off is gone, and its
    neighbors close up.
- **Middle:** the title of the window your typing goes to. Only the
  focused monitor shows one, wherever on that monitor the window is: under
  an open special workspace, or pinned. Every other monitor's bar leaves it
  blank, so a title never sits over a window that isn't getting your
  input. waybar showed each monitor's last focused window instead; that
  read as live when it wasn't. It's plain text, at most about 60
  characters wide, with an ellipsis where it's cut, never inside a
  character.
  Titles do show up in screenshots and screen shares of the bar; having
  the title where waybar had it is worth that.
- **Hovering the title** shows it in full, uncut, in a tooltip below it
  (above it on a bottom bar), drawn as the minimized tray's titles are
  (§6.7). A long one wraps at about 100 characters. With no title there's
  no tooltip.
- **Double-clicking the title** toggles maximize on the window it names, as
  a title bar's double-click would (§6.3). That's always the focused
  window; a blank title does nothing.
- **Every click on the bar counts, the first one too,** except while a
  popover is open (below). Each target is
  clicked anywhere in its span (icon, text and the room between them), the
  bar's full height, and out to halfway to its neighbor, so no gap is
  dead. That's the logo, each workspace, the window title, each pill, tray icon and
  status icon, and the clocks, which are one target together. A window's
  icon in its workspace is its own small target. Reach is apart from the
  visual spacing (`shell/lib/barclick.mjs`, `shell/BarHit.qml`).
- **A right-click opens that item's settings page** (§16), on any
  platform: tide for Linux, macOS and Chrome share the map
  (`shell/lib/barsettings.mjs`), each naming its own pages.

  | Item | Page |
  |---|---|
  | workspaces, and the icons on them | Workspaces |
  | layout symbol | Layouts |
  | window title | Floating |
  | clocks | Clocks |
  | volume, mic pill | Sound |
  | config errors | the panel's first page, since no page fixes a config |
  | network | Network |
  | Bluetooth and its audio devices | Bluetooth |
  | battery | Power |
  | keyboard layout | Keyboard |
  | keep-awake, session | Idle |
  | notifications, Presenting pill | Notifications |
  | logo, sharing pill, system monitor | Bar, since no other page fits |
  | anywhere else on the bar | Bar |
  | the wallpaper, on bare desktop (§15) | Appearance |

  The bar's own right-click is under every item. An item's grabs the
  press first (`TapHandler.WithinBounds`), so only its page opens
  *(unverified: Quickshell can't run here)*. The page opens even with the
  panel open on another. A tray icon's right-click stays the app's own
  menu, its only way in. The layout symbol takes no other click.
- **Each dropdown ends in Settings…**, under a line, which closes it and
  opens the page its item's right-click opens (`shell/SettingsRow.qml`):
  the clocks, volume, mic, network, Bluetooth, battery and session
  dropdowns.
  - The system monitor's and the sharing pill's have none: their
    right-click opens Bar, which isn't about them.
  - The config errors' list has none either, since no page fixes a config,
    and nor does the notification center (§9).
  - The session menu hides its row while it asks about a blocked action.
- **Hovered, a target shows its own cell** as a rounded rect: its span
  and at most 4 px past each end, never the rest of its reach. So the
  first or last workspace, whose reach can run to the bar's edge or
  across its middle, lights up alone (`hoverRect` in
  `shell/lib/barclick.mjs`). The rect is the text color at 8% over
  whatever fill it has, and 15% while pressed (`Theme.hover`,
  `Theme.pressed`), so it reads on both palettes, on the bar and over a
  pill or workspace.
- **One popover at a time.** Opening one closes any other, and a press off
  it closes it.
- **Each popover sets PopupWindow's `grabFocus`.** Without it, Quickshell
  makes the popup a `Qt::ToolTip` window (0.3.1,
  `src/window/popupwindow.cpp`, `completeWindow`), which takes no hover
  or clicks.
- **So on Hyprland, the first click on another bar icon only closes the
  open popover.**
  `grabFocus` is an `xdg_popup` grab, and Hyprland adds only the popup and
  an `xdg` parent to it, never a layer-shell parent such as the bar
  (Hyprland 0.56.2, `protocols/XDGShell.cpp`, `addOrStartGrab`). A press on
  the bar goes to the popup and only ends the grab (`InputManager.cpp`,
  `mouseMoveUnified`). A `HyprlandFocusGrab` with every bar in it was tried
  instead, and it left every popover as dead as a `Qt::ToolTip` window.
- **The notification center's grab takes in every bar.** It's a layer
  surface, not a popup, so a click on another monitor's bar closes it and
  acts there.

### 7.2 Workspaces

| State | Look |
|---|---|
| current | accent fill |
| occupied | surface fill |
| shown on another monitor only | accent outline, which a workspace spanning every monitor never needs (§6.5) |
| empty (only a standing one stays on the bar empty, made or not) | no fill, its name faint |
| urgent | normal chip with the icon of each window that wants attention in a 2 px amber ring (an empty workspace lifts to the occupied fill; without icons, an inline 6 px amber dot) |

- **Each shows its name**, cut with an ellipsis past 16 characters.
- **App icons only for attention.** A chip shows no icon for an ordinary
  window. It shows one for each of its windows that wants attention
  (§14.4): urgent, kept from focus by the focus guard, or marked by a
  notification, the same windows the switcher's Attention tab lists. Up to
  5, then `+n`.
  - So a chip with an icon is always an urgent one.
  - A minimized window that wants attention shows on the chip of the
    workspace it came from (§6.7).
- **Click** a workspace to go there.
- **Click** one of its app icons to focus that window, going to its
  workspace, which clears its mark. A minimized one is restored (§6.7).
- **Scroll** over the workspaces to move through them, in the bar's order,
  stopping at each, and at either end (`Super+PgUp`/`PgDn` pass over empty
  ones and wrap round instead).
- **Right-click** a workspace, or an icon on it, to open Workspaces
  settings (§7.1). A workspace's layout changes with `Super+.` and
  `Super+,` (§6.6), its default on the Layouts page.
- The chips showed every window's icon before. They're quieter now, and
  the switcher's Workspaces and Windows tabs still show what's where
  (§8.1).

### 7.3 Clocks

- **The bar shows each zone set to be in it, then local's clock.** Every
  zone is in the bar unless its entry says `"bar": false` (below), and the
  popover lists them all, so a machine can keep several zones a click away
  and two or three on the bar. tide for Linux, macOS and Chrome read the
  same setting and show it the same way. The bar used to show local's
  clock alone, by the maintainer's choice after using it on a laptop; turn
  off each zone's **Bar** button on the Clocks page to get that back.
- **Zones:** America/Los_Angeles, America/New_York, Europe/London, shown
  as **`SF HH:MM`**, **`NYC HH:MM`** and **`LON HH:MM`**. Local's clock
  is `MMM d HH:MM`. Times have tabular figures, and are 24-hour unless
  `hour24` is off (below).
- **The bar and its tooltip draw a zone the same way.** Hovering the
  clocks shows each zone that isn't in the bar, in order, on one line of
  the bar's tooltip (§7.4), such as `SF 09:41 · NYC 12:41 · LON 17:41`.
  With every zone in the bar, there's no tooltip. Each rule below for a
  zone's label, its day, hiding the local zone and scrubbing holds in the
  bar and the tooltip alike (`shell/lib/clocks.mjs`'s `barClocks`).
- **The time is right within a second of waking from sleep,** on the
  bar, the popover and the lock, and after the time is set. `WallClock.qml`
  drives minute ticks from `Date.now()` instead of Quickshell's
  `SystemClock`: in Quickshell 0.3.2 (`src/core/clock.cpp`), `SystemClock`'s
  timer stops while the machine sleeps, snaps ticks up to 500 ms early
  (which left callers reading `Date.now()` a minute behind for the whole
  minute), and resolves ambiguous times during a DST fall-back to the
  earlier hour. `WallClock.qml` checks the wall clock at least once a
  second, lands just past each minute's turn, and also redraws at once when
  logind says the machine woke (`PrepareForSleep`, heard through `gdbus
  monitor`, from `Sleep.qml`).
- **Place labels don't change at DST**, so the bar looks the same all year.
  A label can be switched per zone to `"abbr"`, tzdata's current abbreviation
  (PDT↔PST, EDT↔EST, BST↔GMT), or to any fixed text.
- **Abbreviations come from tzdata**, the same source as `date +%Z`. The
  popover shows every zone's, and the bar and tooltip show one for any
  zone set to `"abbr"`. CLDR/ICU, which QML's `Intl` and most JS libraries
  use, can't produce the three in any single locale:
  - **en-US** gives `PDT`, `EDT`, but **`GMT+1`** for London in summer.
  - **en-GB** gives `BST`, but `GMT-7` for Los Angeles.

  (Verified with Node's ICU on 2026-09-28.) So the shell reads abbreviations
  from `tide-tz` (`cmd/tide-tz`), which reads the system's
  tzdata. It lists each zone's periods of constant offset and abbreviation
  for the next 400 days, local's included, and the shell re-reads it at
  each transition. Tests pin both sides of every DST change (§20).
  For local, it also gives the zone's main city and its coordinates from
  tzdata's zone tables, for sunrise and sunset (§15).
- **Local is the bar's last item, on the far right.** A listed zone that
  is the same zone as local is left out of the bar and the tooltip,
  whichever zone that is, while `dedupeLocal` is on, as it is by default
  (below). In London the bar shows SF and NYC, and in New York SF and LON.
  Decided in review of this spec.
  - "Same zone" compares zone IDs. When `$TZ` is set, local's ID is the
    zone it names (`UTC` when it's empty); otherwise it's the target of
    `/etc/localtime`'s link into the zoneinfo tree. A local zone with no ID
    (a `$TZ` that names no zone, a copied file) hides nothing.
  - **Hiding is best effort.** It must work for a zone named by `$TZ` or by
    `/etc/localtime`'s link. Any other setup (a malformed or custom
    `/etc/localtime`, `$ZONEINFO` overrides, link names) may show the local
    zone too; that's accepted, not a bug to chase.
  - A zone that only shares the current offset (Arizona against Los Angeles
    in summer) stays, so no zone appears and disappears at a DST change.
  - The popover still lists the hidden zone, marked as local.
- **Different day.** A zone whose date differs from local's shows `−1` or
  `+1` after its time: small and raised in the bar, after a space in the
  tooltip. `−2` and `+2` happen only between zones either side of the
  date line, such as UTC−12 and UTC+14.
- **Popover** ([`clocks.png`](docs/mocks/clocks.png)): opened by a click on
  the clock. It shows:
  - each zone with its city, current abbreviation and offset from local;
  - a 24-hour strip of night, day and working hours, with a "now" line;
  - the **next DST change**. For example: "London moves to GMT on Sun Oct 25,
    a week before SF and NYC" — the week when the usual gap to London is off
    by an hour;
  - a month calendar with ISO week numbers.
- **Scroll** over the clock to scrub time in 15-minute steps, every clock
  in the bar and the tooltip together, so they answer "what's 3 pm in SF
  here?". The first step lands on the next quarter hour. A scrubbed time
  shows in the accent color, and it snaps back when the pointer leaves.
- **Config:** a list of `{zone, label}` in `~/.config/tide/clocks.json`,
  defaulting to the three above. A machine that needs other zones sets its
  own list in **`clocks.local.json`**, which replaces the shared list
  (§16.1), by hand or on the settings panel's Clocks page (§16). `setup`
  can seed the local file from the existing `~/.timezones`
  that the `clocks` script reads.
  - **`zone` is a canonical IANA zone ID:** the `Area/City` form, such as
    `America/Los_Angeles`, `Europe/London` or `Asia/Kolkata`, plus `UTC`.
    `timedatectl list-timezones` lists them.
  - **Not supported:** the old link names (`US/Pacific`, `GB`);
    abbreviations (`PST`); offsets (`+05:30`); POSIX rules; and file
    paths.
  - **A zone `tide-tz` refuses is an error at load** that names the entry.
    The last good list stays in effect. `tide-tz` checks each zone in two
    steps:
    - **By form.** One that isn't `UTC` or under a tzdata area
      (`America/`, `Europe/` and the rest) gets "unknown time zone", and
      points at `timedatectl list-timezones`. The check isn't against
      tzdata's full list, so an old link name under a city area
      (`Asia/Calcutta`) passes. It shows the right time, but never counts
      as the local zone.
    - **Against the system's tzdata.** One of the right form that tzdata
      doesn't have (`Europe/Atlantis`) fails to load, with Go's own
      error.
  - `label` is any one line of text, `""` for just the time, or `"abbr"`
    (above). A line break is an error, since the bar is one line.
  - `bar`, `true` or `false`, says whether the zone shows in the bar. It's
    in the bar when left out, and only `"bar": false` is written. Anything
    else is an error at load. The Clocks page's **Bar** button on each
    clock sets it.
  - The file can instead be an object: the list as `clocks`, beside two
    switches, `hour24` and `dedupeLocal`, each `true` or `false`. Any of
    the three can be left out.
  - `hour24` off shows the bar's, the tooltip's, the popover's and the
    lock's times as `4:30 PM` rather than `16:30`. The greeter stays
    24-hour: it runs before anyone logs in, with no one's settings to read.
  - `dedupeLocal` off shows a listed zone that is the local one, beside
    local, rather than hiding it.
  - Both default to on. A switch `clocks.local.json` sets wins over the
    shared file's; a list there still replaces the shared list whole.
  - A switch changed alone shows at once. One changed with the list waits
    for the list's zones to load, so a list refused for an unknown zone
    keeps the last good switches as well.
  - The lock reads the two files itself. It runs no `tide-tz`, so it
    refuses a list only for a zone's form, `tide-tz`'s first step.

### 7.4 Status icons

| Icon | Shows | Click | Tooltip, scroll and other |
|---|---|---|---|
| **Presenting** (accent) | presenter mode is on (§10) | turns presenter mode off | tooltip: "Presenting: Do not disturb and keep awake", as tide for macOS's |
| Privacy: **Sharing** (red) | an xdph PipeWire screencast stream has a consumer (§12) | what is being shared (screen or window), and the app reading it; stop it from the app | — |
| Privacy: mic (orange) | any app is capturing the microphone; the mic slashed while every mic being recorded from is muted (`Super+Shift+M` mutes them all), so a headset an app picked still shows live | per-app list with mute | tooltip: "Mic on" or "Mic off", as the OSD says, and how many apps are recording |
| Config errors: a warning triangle, amber | only while the compositor's config has errors, or while an updated tidewm waits for the next login (below) | each error, as the compositor reported it (tidewm gives the file and line, then what's wrong) | tooltip: "tidewm's config has 2 errors", or Hyprland's |
| Tray items | SNI icons from apps | the app's menu (DBusMenu) | as the app defines |
| Keyboard layout | up to three letters of the main keyboard's layout (US, DVO, GER), as tide for macOS's; only once there are two layouts | the next layout, as `Super+Alt+Space` (§6.6) | tooltip: the layout's full name |
| Keep awake: a cup of coffee | there unless the Bar page hides it (§7.1): faint while off, in the accent color while on (you asked for it, presenter mode is on, or the mic is live) | turn on, or off; the OSD says which | tooltip: what it's doing, in the OSD's words |
| Bluetooth | one glyph: faint while off, in the text color while on; hidden with no adapter | device list, connect/disconnect; *pair* opens `blueman-manager` | tooltip: "Bluetooth off", or "Bluetooth on" with what's connected: one or two by name, else how many, or "nothing connected" |
| Bluetooth audio | one icon per connected headphones, headset or speakers, beside Bluetooth | the Bluetooth popover | tooltip: its name and battery |
| Network | wired / Wi-Fi strength / wired connecting or not connected / VPN lock / offline | wired devices, with a choice of saved profiles; network list, with a network's password asked for in place; VPNs; *connections* opens `nm-connection-editor` | tooltip: the Wi-Fi network's name and signal %, or a cable's speed, then no internet and the VPN |
| Volume | an icon for mute and level, then the level as a %, dimmed while muted | output and input devices, per-app levels, mute | scroll changes by 5%; tooltip: the level ("Sound 64%") or "Muted", then the output's name |
| Battery | % and charging, red at 20% and below (red dot when a peripheral is low; on a desktop, the lowest peripheral's icon and %) | peripheral batteries, power profile (performance / balanced / saver), time left | tooltip: %, then charged, charging and when it's full, or the time left, plus peripherals |
| System monitor | CPU %; amber when the CPU is hot or memory is 90% full, red while it throttles or is critically hot | a readout of CPU, memory and temperature, then tabs: **CPU** (the default: temperature, clock, thermal throttling, the five processes using the most CPU) and **Memory** (memory, swap, the five using the most) | tooltip: CPU %, then throttling, hot or memory nearly full |
| Notifications | dot when unread; a slashed bell for DND, Adwaita's `notifications-disabled-symbolic` | notification center | middle-click toggles DND; tooltip: how many arrived since the center was last open, after "Do not disturb" while it's on |
| Session | — | lock, log out, suspend, restart, shut down | tooltip: what it's for |

**Tooltips.** Every status icon says what it shows, % included, in a
tooltip while the pointer is over its click target: one line, below a top
bar and above a bottom one, as tide for macOS's bar does, and in tide for
macOS's words where it has the same icon. It stays away while a popover or
the notification center is open, so it never covers one. It's one
component, `BarTip`, so they all look alike.

**Spacing.**

- The status icons sit 10 px apart. The tray sits 14 px from its
  neighbors. Whatever the order, the last icon ends 11 px from the bar's
  edge (`shell/lib/baricons.mjs`'s `arranged`).
- The clocks keep 5 px inside either side of their text, and the status
  icons 5 px after the last one; that room counts toward the gaps beside
  them (`shell/lib/barlayout.mjs`'s `INSETS`). So by default the last icon
  sits 10 px from the first clock's text, as icons do from each other,
  and the last clock's text ends 11 px from the bar's edge.
- The clocks sit 12 px apart: 5 px inside each, either side of its text,
  and 2 px between them.
- The volume's % and the CPU's are held as wide as two digits, so the
  icons around them don't move as the level changes, except at 100%. Room
  for three would leave a blank after every reading below 100%.

**Config errors.** tidewm leaves a bad config line out and starts
anyway, so a key or a setting is missing with nothing to say why (its
`docs/config.md`). Hyprland does too. Both sessions show them the same
way, in the bar (maintainer, 2026-11-13).

- The shell asks tidewm for its `GET_CONFIG`, whose `errors` lists them,
  with `tide-msg --type get_config`. It asks as it connects, when a key
  bound to `reload` runs (tidewm's `binding` event), after each
  `tide-msg reload` of its own (§16), and when `tide reload`
  (`Super+Shift+R`, §6.6) says it has reloaded (`qs -c tide ipc call
  configerrors reloaded`).
- tidewm also sends i3's and sway's `workspace` event, `reload`, after
  each reload, from anywhere, as `tide-msg reload` in a terminal, and the
  shell asks again on it.
- On Hyprland the shell runs `hyprctl configerrors`, one error a line,
  as it starts and on each `configreloaded` event. tide's Hyprland config
  sets `debug:suppress_errors` in the tide session, so Hyprland's own red
  banner gives way to the bar's warning. A plain Hyprland login keeps the
  banner.
- While there are errors, a warning triangle is the first status icon. A
  click lists them, the first eight, then how many more. It goes when a
  load has none.
- One critical notification says how many there are and where to see
  them. It's sent once per distinct set of errors, not at each reconnect
  or reload that reports the same ones. A set fixed and made again is
  reported again.
- A reply that can't be read, as an older tidewm's without `errors`,
  shows nothing, and the log says why.
- `tide doctor` lists every error (§5.4).

**tidewm updated.** `setup` builds tidewm's latest `main` and installs
tide's config for it. Run from a tidewm session, it leaves the old
tidewm running until logout, beside a config that may use what only the
new one reads. An older tidewm drops each line it doesn't know, so one
reload could take most key bindings with it (maintainer, 2026-11-14).

- `tide-msg --outdated` says whether the tidewm running is the one
  installed. It compares `GET_VERSION`'s `human_readable` with what
  `tidewm -v`, on `PATH`, prints: both are the `git describe` the binary
  was built with. It exits 0 when they differ, 1 when they match or no
  tidewm is installed, and 2 when it can't tell.
  - tidesway answers `GET_VERSION` as tidewm, with its own version in a
    `tidesway` field too (mikelward/tidesway#30). With that field, it's
    the one compared, with what `tidesway -v` prints, its sway's `sway
    version VERSION`. Without it, tidewm's are, as before.
- `tide-msg --if-current COMMAND` sends the command only when they
  match, or it can't tell, and exits 3 otherwise. Everything of tide's
  that reloads tidewm's config goes through it: the settings pages
  (§16), `tide reload` and `apply-input.sh`. A plain `tide-msg reload`,
  typed by hand, is still sent.
- A settings page whose reload wasn't sent keeps its file written, for
  the next login, and doesn't try again. The log says why.
- The shell asks `tide-msg --outdated` whenever it asks for the config's
  errors: two local commands, never on a timer. While tidewm is
  outdated the bar's warning shows, saying "tidewm was updated", and the
  popover says "Log out and back in to use it." over any errors, which
  may be the old tidewm's alone. One notification says the same.
- `setup` ends with "tidewm was updated: the new one runs after you log
  out and back in." `tide doctor` reports it too.
- The config can't wait for the login instead: the new tidewm reads the
  same file as it starts.

**Tray menus.**

- The shell draws an app's menu itself, like its other menus, from the
  app's DBusMenu.
- It doesn't use Quickshell's own menus for this. Those are Qt widget
  menus, which need Quickshell's QApplication mode (`PlatformMenuEntry`,
  Quickshell 0.3.1), and they wouldn't follow tide's palette or its light
  and dark.
- A click on an entry sends it to the app and closes the menu.
- A submenu opens in the menu's place, under a row that goes back.
- A checked entry shows a check mark, as the battery's power profile does.

**Bluetooth** ([`bar.png`](docs/mocks/bar.png)).

- The icon is one glyph with two states, off and on. Off draws it faint,
  as keep awake is while off; blocked (rfkill) and turning off count as
  off.
- Connecting a device doesn't change it. A line through it, or an *x*,
  read as three states where people expect two.
- With no adapter it's hidden: there's nothing to turn on.
- Each connected audio device gets its own icon beside it, by the kind
  BlueZ gives it (`class_to_icon`, BlueZ 5.x): headset, headphones, or any
  other audio device, drawn as speakers. Mice, keyboards and the rest get
  none.
- Its tooltip shows the device's name, and its battery where it reports
  one (Quickshell 0.3's `batteryAvailable` and `battery`). The bar shows
  no battery text.

**Network: wired.** A cable wins over Wi-Fi on the icon. With nothing
else up, the icon shows a wired connection on its way up, and a cable
that's in with nothing up on it. The popover lists each wired device above Wi-Fi: "Wired"
(or "Wired (enp3s0)" when there are several), then what it's doing:
connected with its speed, connecting, or unplugged. A click disconnects
one that's up and connects one with a cable in. A device with two or more
saved profiles lists them under it, the one that's up checked, and a click
on another switches to it with `nmcli connection up uuid … ifname …`,
which takes down the one that's up in the same step. Quickshell 0.3 gives
the devices, cables, speeds and profiles, but not which profile is up, so
that comes from the same `nmcli connection show` as the VPNs. Its own
`connectWithSettings` does nothing on a network that's already connected.

**Battery.** The icon turns red at 20% and below. A critical
notification at 7%, and hibernating at 3% where hibernation is set up
(suspending otherwise), are planned (`TODO.md`). Until then only
UPower's own critical action acts on a dying battery *(unverified)*: the
Power page sets no thresholds (§16).

- **Peripherals.** Battery-reporting peripherals come from UPower's
  `UPower.devices` (`powerSupply == false`, excluding `LinePower` and
  asleep devices reporting `Unknown` state at 0%): Linux's
  `hid-logitech-hidpp` exposes Logitech Unifying, Bolt and Lightspeed
  devices there, and BlueZ exposes Bluetooth Battery Service devices.
  - The battery popover (`BatteryPopover.qml`) and the Power settings page
    (§16) list each peripheral with its device icon, model name and charge,
    tinted red at 20% and below while not charging or full.
  - On a laptop, the system battery stays primary in the bar; a red corner
    dot shows when any peripheral is low, and the tooltip adds connected
    peripherals (low ones first). On a desktop with no system battery, the
    bar shows the lowest-charge discharging peripheral's icon and %.
  - `PeripheralBatteryData.qml` watches `UPower.devices` from shell start
    and sends a `notify-send --app-name=tide` notification once per
    discharge cycle at 20% (`normal`) and 10% or `Empty` (`critical`, so it
    can break through manual DND, §9). Delivered alerts survive a shell
    reload and stay quiet across wireless sleep/wake until the device
    reaches full charge or rises above 25%. Failed deliveries retry every
    30 s.
  - On KDE Plasma (`tide-kde`), Plasma's own Power & Battery applet and
    PowerDevil handle UPower peripherals; on macOS (`tidemo`), the battery
    item opens System Settings and macOS handles peripheral alerts.

**System monitor** ([`sysmon.png`](docs/mocks/sysmon.png)).

- The bar's CPU % is the whole machine's, updated every 3 s; it's cheap
  enough to run all the time, since it reads a few small files and starts
  no process.
- The processes are sampled only while a popover is open, every 2 s. A
  process's CPU is a share of one CPU, as `top` shows it, so one busy
  thread reads 100% on any machine. Memory is resident memory.
- Temperature is the CPU's own sensor where a driver names one (a package
  reading over a single core's), else the ACPI zone. It turns amber at the
  sensor's own max (else 85 °C), and red at its crit (else 95 °C).
- A machine with several CPU packages is read package by package, so heat
  or throttling on a second socket isn't missed. The CPU drivers
  (`coretemp`, `k10temp`, `zenpower`) give a sensor for each, and the one
  shown is the most severe against its own limits, then the hottest. Other
  sensors (an ACPI zone) give one, since a second zone may not be the CPU.
- **Thermal throttling** is shown only where the kernel counts it: Intel's
  thermal driver exposes `package_throttle_count`
  (`drivers/thermal/intel/therm_throt.c`, Linux 7.3-rc5). It's read once
  per package, and the CPU reads as throttling for 30 s after any
  package's count goes up. Other CPUs show the temperature and clock, and
  no throttling line, rather than a guess. A package whose counter stops
  reading, or goes missing, hides the line too, unless another package is
  throttling: "No" has to hold for every package.
- A sensor or counter that drops out (a driver reload) is looked for again
  each minute until it, or one as good, is back.
- `tide-sysmon` reads `/proc` and `/sys` for it, so the parsing is tested
  against a fake tree and needs no privileges.

## 8. Switcher, launcher and text input

The switcher, whose Apps tab is the launcher (§8.1–§8.3), and the
launcher on Plasma (§8.5); the picker for copied text, characters and
snippets (§8.4); accents on a held letter (§8.6); and the overview (§8.7).
See [`switcher.png`](docs/mocks/switcher.png).

### 8.1 One switcher with tabs

- **One overlay, five tabs**, in this order:
  - **Apps:** the launcher (§8.2).
  - **Workspaces:** every workspace in the bar's order, each with its
    name and app icons, the current one marked. Enter goes there. The
    standing ones are always listed, made or not: one that isn't made yet
    says so, and Enter on it makes it (§6.5).
  - **Windows:** every window on any workspace, the one used last first,
    each with its icon, title and workspace. Enter goes to it, switching
    workspace. A minimized window is listed under the workspace it came
    from, marked minimized, and Enter restores it (§6.7). Each browser
    window's tabs are listed under it (§8.3).
  - **Attention:** every window wanting attention (§14.4), on any
    workspace, most recent first. Enter goes there, which clears its
    mark. With none, the tab says so.
  - **Actions:** every quick action (§8.2) but the settings rows, in
    their own order. Enter runs one, as on Apps; a power action asks there
    when something blocks it.
- **Where.** Centered near the top of the focused monitor, over a dimmed
  backdrop. It takes the keyboard while it's open (§14.2).
- **Keys that open it.** Each opens it on its own tab: a tap of `Super`
  and `Super+Space` on Apps, and `Super+A` on Attention (§6.6). The same
  key again, or `Esc`, closes it; another tab's key moves to that tab.
  `next_attention`, with no key by default, goes to Attention's top row
  without opening it (§14.3).
  Workspaces, Windows and Actions have no key of their own: `Tab` reaches
  them.
  - tide's Hyprland and tidewm configs bind them (`hypr/hyprland.lua`,
    `tidewm/tide.conf`) to `qs -c tide ipc call switcher toggle TAB`, and
    `launcher toggle` for Apps. On Hyprland, the tap of `Super` is the
    `tide:launcher` global shortcut instead (§8.2).
- **Keys inside it,** on every tab:
  - `Tab` and `Shift+Tab` move to the next or previous tab, and wrap.
  - `↑`/`↓` or `Ctrl+N`/`Ctrl+P` move the selection.
  - `Enter` runs or goes to the selection; `Esc` closes.
  - Typing filters the tab you're on with the launcher's fuzzy scorer
    (§8.2): names on Workspaces, titles and app names on Windows and
    Attention, and the actions' names on Actions.
- `Ctrl+M` on the Windows and Attention tabs mutes or unmutes the
  selected row's app (§9, *Muted apps*): M for mute, decided by the
  maintainer. tide for macOS's is `Cmd+M`, the same physical key on a Mac.
- **The footer** names only the keys that work on the tab you're on:
  `Ctrl+↵` and `PgDn` on Apps, `Ctrl+M` on Windows and Attention, and
  `Tab` for the next tab on all five. Hints that don't fit on one line
  wrap onto a second.
- **The name prompt** (§6.5) is not one of its tabs. It names a
  workspace, rather than choosing where to go, and opens on its own.

### 8.2 Apps: the launcher

- **Open.** `Super+Space`, a tap of `Super`, or `Tab` from another tab.
  The tap needs Hyprland 0.57 or later, or tidewm.
  - **Hyprland.** The tap is a release bind on `SUPER_L` that fires a
    Hyprland global shortcut, `tide:launcher`, handled by Quickshell's
    `GlobalShortcut`; it opens the switcher on Apps, as on tide for macOS
    and tide for Chrome. That is faster than spawning `qs ipc` per keypress.
  - **Caveat:** on Hyprland 0.56.x a release bind on `SUPER_L` fires on
    *every* Super release, including after `Super+T`. The keybind refactor
    that fixes this (hyprwm/Hyprland#15568, then #15904) is in 0.57.0.
  - So tide's Hyprland config (`hypr/hyprland.lua`) binds the tap only
    when `hl.version()` is 0.57 or later. On 0.56 the tap does nothing, and
    `Super+Space` opens the launcher. Still to check on a real session:
    `Super+T`, `Super`+drag and `Super`+click must not open it.
  - **tidewm.** `tidewm/tide.conf` binds `--release Super_L` to `qs -c
    tide ipc call launcher toggle`. tidewm runs a `--release` binding only
    when no other key, button, scroll or gesture came while the key was
    down, so `Super+T`, `Super`+click and `Super`+drag don't open it
    (tidewm's `docs/config.md`).
- **What it searches.**
  - Every `.desktop` entry on `XDG_DATA_DIRS`, including its desktop actions
    (such as "New Incognito Window").
  - The built-in quick actions.
  - The existing launcher scripts (`browser1`, `google-meet`, …), which
    `scripts`' `setup-tide` writes `.desktop` files for, so they appear by
    name. A web app's entry has its site's icon and names its `--app`
    window's class (§14.3), so its window takes focus. Only the scripts that
    open an app are listed: the rest are command-line tools.
- **What it leaves out.** Entries for other desktops, which don't work
  under tide; its own Settings covers theirs (§16).
  - `NoDisplay` entries, as before.
  - `OnlyShowIn` and `NotShowIn`, by the Desktop Entry spec, against
    `XDG_CURRENT_DESKTOP`'s names in order: `tide`, then `Hyprland` (§5).
    The first name either list holds decides. With none, an entry with
    `OnlyShowIn` is hidden. A shell started without the variable uses
    `tide:Hyprland`.
  - Quickshell 0.3.1's `DesktopEntry` has neither key, only `Categories`
    and `NoDisplay`. So the shell reads them itself, with one `find` and
    `awk` over the same directories, as it starts and whenever the entries
    change. That runs off the launcher's path; opening the launcher reads
    nothing.
  - That hides GNOME's, Xfce's, MATE's, Cinnamon's, LXQt's, Budgie's and
    COSMIC's settings and their panels: every one says `OnlyShowIn`.
  - KDE's System Settings doesn't, for other desktops: its
    `kdesystemsettings.desktop` says `NotShowIn=KDE`. So a `Settings`
    entry is also left out when it runs a desktop's settings app, one of
    `SETTINGS_APPS` (`shell/lib/launcher.mjs`):
    `systemsettings`, `systemsettings5`, `kcmshell6`, `kcmshell5`,
    `gnome-control-center`, `xfce4-settings-manager`, `mate-control-center`,
    `cinnamon-settings`, `lxqt-config`, `budgie-control-center` or
    `cosmic-settings`, past any `env`.
  - The tools Settings' pages open stay, though some carry other desktops'
    categories: `pavucontrol` (`X-XFCE-SettingsDialog`),
    `nm-connection-editor` and `blueman-manager` (`GNOME`), and
    `nwg-displays`.
- **Matching.**
  - Fuzzy subsequence matching, scored fzf-style: consecutive runs and word
    starts beat scattered hits.
  - Searched fields: name, generic name, keywords, and the exec basename.
  - Equal scores go by kind (quick actions first, in their own order),
    then by the shape of the match: a name match before another field, a
    prefix, one unbroken run, an earlier start, a shorter name.
  - Only then does frecency break the tie: how often and how recently you
    ran each row, kept in `$XDG_STATE_HOME/tide/launcher.json`. It never
    lifts a row over a better match, nor an app over a quick action.
  - An empty query lists the apps, most used first, then by name, Tide
    Settings among them. The other quick actions are the Actions tab's
    (§8.1); a query still finds them here, under the Actions heading.
  - The top hit is preselected, so `Super`, `s c r`, `Enter` is a window
    screenshot.
- **Keys,** beside the switcher's (§8.1):
  - `Ctrl+Enter` runs it on a new workspace: it opens the name prompt
    (§6.5) first, and the app's first window goes to the workspace named
    there. It asks for one of home's apps too, which may then name home. A quick action opens no window, so there `Ctrl+Enter` does what
    `Enter` does.
  - From a workspace that asks (§6.5), `Enter` prompts the same way,
    unless the app is one of home's.
    - The focus guard moves the app's first window there as it opens, and
      focus follows (§14.3). Nothing switches before the app starts, so
      nothing you do in between is overridden.
    - Moving on first cancels the grant, and with it the move: the window
      opens where you are, unfocused and marked.
    - A window the app already had, activated instead, is focused where it
      is rather than moved.
  - `PgDn` jumps to the next section, `PgUp` back. `Tab` and `Shift+Tab`
    did, before they moved between the switcher's tabs.
- **Sections,** each under its heading:
  - Empty query: the apps you've used (Recent), then the other apps
    (Apps).
  - A query: the top hit (Best match), then the other quick actions
    (Actions), then the apps and their desktop actions (Apps), each in rank
    order. The Actions heading names the rows the Actions tab lists, plus
    any settings rows.
- **Quick actions,** in their own order, which the Actions tab keeps:
  - Screenshot window, screen and region.
  - Lock, log out, suspend, restart and shut down.
  - Tide Settings, and one for each of its pages ("Mouse settings"),
    which opens the panel on that page (§16). They're not on the Actions
    tab. Tide Settings is one of the empty query's apps; a page's row is
    found by its name and what it covers ("left-handed", "wifi", "time
    zone"), so it's listed only for a query.
  - Do not disturb, dark style, keep awake and presenter mode. Do not
    disturb is there only while the shell is the notification server
    (§9), as the bell is. Dark style shows whether it's on and until when,
    and flips light and dark until the schedule's next change (§15).
  - Clear clipboard history (§8.4).
  - Reload shell.
  - Report a bug (§5.4). On Plasma it's there too, after the session's
    actions, and reports tide on KDE's.

  Power actions check logind inhibitors and ask only when something is
  blocking them.
- **Remembering the previous window.** Opening the launcher records the
  focused window's Hyprland address, so "Screenshot window" means the
  window you were in, not the launcher. The shot looks up its `stableId`
  when it runs, or its rectangle when Hyprland reports none.
  - On tidewm it records the window's container ID, and finds it in
    `GET_TREE` when the shot runs. The scripts' `screenshot` reads only
    Hyprland's `stableId`, so the launcher passes the window's `rect` as
    `--geometry`. A window that's gone or not showing gives the focused
    one.
- **Launching.** Apps start via `tide launch` (§5.4), and the app's
  first window takes focus when it maps, unless you've typed or moved focus
  since (§14.1).

### 8.3 Browser tabs in the Windows tab

- The Windows tab lists every browser tab too: milestone M9 (§19).
- **Nothing on Linux lists a browser's tabs from outside it.** Chrome's
  windows are toplevels; its tabs aren't, and no Wayland or D-Bus
  interface names them.
- So it needs a browser extension: the **tide connector**, in
  `connector/`, or tide for Chrome (mikelward/tideco, tideco SPEC.md §14.6), which does the
  same on Linux. Either reads the tabs with the `chrome.tabs` API and hands
  them to the shell through native messaging, a host program Chrome starts
  that talks over stdio. Enter on a tab asks the extension to activate it,
  then the shell focuses its window.
  - The connector is an extension of its own, for a store listing with one
    purpose. tide for Chrome tiles on chromeOS and lists tabs on Linux, two purposes
    on a listing about tiling; the connector only lists tabs. Linux takes
    either, so the connector is the fallback in case the store won't list
    tide for Chrome with both (`TODO.md`).
  - Chrome's remote debugging port would list tabs with no extension, but
    lets any local process drive the browser, so it isn't used.
  - Firefox has the same extension and native-messaging shape, later.
- **The connector's permissions: three, and no site access.** tide for Chrome asks
  for the first two as optional ones, only on Linux.
  - `tabs`, for each tab's title and URL; without it `chrome.tabs`
    leaves both out. Chrome warns "Read your browsing history".
  - `nativeMessaging`, for the host. Chrome warns "Communicate with
    cooperating native applications".
  - `storage`, with no warning, for the status its popup shows.
  - All three are required: the connector does nothing else, so there's
    nothing to use before allowing them.
  - Activating a tab and raising its window need none of them. Favicons
    would need site access, so a tab's row shows its browser's icon.
- **The connector** (`connector/`, Manifest V3, JavaScript):
  - `bridge.js` connects, sends the tabs, and brings a tab up when asked.
    It is a copy of tide for Chrome's `src/tabsbridge.js`, whose tests came with it.
  - `background.js` asks the platform once per worker. Off Linux it does
    nothing. On Linux it connects at startup and on every window and tab
    event.
  - The toolbar popup says whether it's connected, waiting for tide's
    shell, or missing its host, and what to do.
  - `make connector-zip` packages it for the Chrome Web Store, its version
    the commit count, as tide for Chrome's is. `connector/README.md` has the store
    listing.
- **`tide-tabs`** (`cmd/tide-tabs`, Go) has two ends, which meet on
  `$XDG_RUNTIME_DIR/tide/tabs.sock`, in a directory only you can enter.
  - **The host**, `io.github.mikelward.tide.tabs`: Chrome or Brave starts
    it for the connector or tide for Chrome, with that extension's origin. It reads and writes Chrome's
    frames (a 4-byte length in the machine's byte order, then JSON), and
    passes them on as lines over the socket, keeping only the fields below.
  - **The relay**, `tide-tabs serve`: the shell starts it, as it does
    `tide-agent` (§5.6), and talks JSON lines on its stdin and stdout. It
    takes any number of hosts, one per browser, and names each `source`.
    A lock on `tabs.sock.lock`, held while it listens, keeps it the only
    relay; one left by a relay that died is taken over, since its lock went
    with it.
  - The extension sends `{type: "tabs", browser, windows: [{id, focused,
    title, tabs: [{id, title, url, active}]}]}`, every normal window,
    whole, on each change. A window's title is its active tab's.
  - The relay passes that on with its `source`, then `{type: "gone",
    source}` when that browser closes. The shell answers `{type:
    "activate", source, tabId, windowId}`, the only thing it can ask.
  - The host tells the extension `{type: "hello"}`, `{type: "shell",
    connected}` and `{type: "refresh"}`, so its settings can say whether
    tide is listening.
  - Any process of yours could reach the socket, as it could `qs ipc`; a
    process that can already do that gains nothing. Nothing else can.
- **Each tab goes under its window by the window's title,** which is its
  active tab's, as tide for macOS places tabs (tidemo SPEC.md §9). Two windows showing
  the same title can't be told apart; their tabs go under the first.
- **In the Windows tab** (`shell/TabsData.qml`, `shell/lib/tabs.mjs`):
  - A window's title matches when it is its active tab's title, then
    " - " and parts that include the browser's name, as Chrome and Brave
    title their windows ("Docs - Google Chrome", with a profile's name
    beside it in some versions). Another app's "Docs - kitty" doesn't
    match. A title that's just the tab's matches only a browser's window,
    by its class. Each toplevel is taken once, so two same-titled windows
    find two toplevels when there are two.
  - A tab in a minimized browser window brings the window back to the
    workspace it came from (§6.7), as the window's own row does.
  - Each tab is a row under its window: its title, then "tab", the
    browser, "showing" for the active one, and the site's host. Its icon
    is its window's app. Tabs whose window wasn't found go last.
  - Typing matches a tab's title, browser and host, as it does windows.
  - Enter closes the switcher, asks that browser to bring the tab up, and
    focuses its window, which a browser can't do for itself on Wayland.
  - With no browser connected, the tab says "Browser tabs aren't listed",
    and why: `tide-tabs` isn't running, or no browser has the tide
    connector or tide for Chrome connected. `TIDE_TABS=0` in the session's environment turns it off.
  - The relay restarts with the polkit agent's backoff (5 s, doubling to
    a minute), as `tide-agent` does.
- **It's only for Linux.** tide for Chrome reads tabs itself on chromeOS (tideco SPEC.md
  §9.4), and tide for macOS asks Chrome, Brave and Safari through AppleScript
  (tidemo SPEC.md §9). Neither needs a host.
- **Installing:** the tide connector unpacked from `connector/` in a
  checkout, for Chrome and Brave, which load the same extension; developer
  mode has to stay on for unpacked. Or tide for Chrome, from the Chrome Web Store or
  a checkout. `setup` installs the host's manifest for each browser it
  finds, allowing each extension's IDs.
- **Cost:** nothing to run. Publishing the connector would be a second
  Chrome Web Store item to keep: its listing, its icons, and a review for
  each release.
- **Reliability:**
  - It's one more piece per browser profile, installed by `setup`, and it
    can break when Chrome changes its extension rules.
  - An open native-messaging port keeps a Manifest V3 service worker
    running from Chrome 105. On Chromium 153.0.8010.12 with the real host
    the worker was still running after 70 s idle (tideco SPEC.md §14.6). The
    connector, loaded in Chromium 153 with the real host, connected, sent
    its tabs, and brought one up when the relay asked (2026-11-01).
  - The host keeps trying the socket, from 250 ms doubling to 5 s, so a
    shell restart lists the tabs again within a second or so; the
    extension retries a host that's missing or stopped, from 1 s doubling
    to a minute.
  - Without the extension or the host, or with either down, the tab shows
    windows only and says the browser's tabs aren't listed. No network
    call, so no hang.

### 8.4 The picker: clipboard history, characters and snippets

See [`picker.png`](docs/mocks/picker.png).

- **One overlay, three tabs**, each on its own key:
  - **Clipboard** (`Super+V`): what you've copied, newest first, one
    line each. An image shows as its format, size and dimensions.
  - **Characters** (`Super+;`): emoji and symbols, found by name: `arrow`,
    `e acute`, `shrug`.
  - **Fill** (`Super+Shift+V`): your snippets (an address, a phone
    number) and Bitwarden's logins, one row per field (below).
- **It's its own overlay, not three more switcher tabs.** The switcher
  takes you somewhere; the picker puts text where you're typing. Kept
  apart, the switcher's `Tab` cycles only its own tabs.
- It's drawn and placed like the switcher, and takes the keyboard the
  same way (§8.1).
- **Keys.**
  - A tab's key opens it on that tab. The same key again, `Esc`, or a
    click on the backdrop closes it; another tab's key moves to that tab.
  - `Tab`, `Shift+Tab`, the arrows and `Ctrl+N`/`Ctrl+P` work as in the
    switcher (§8.1), across all three tabs.
  - `Enter` on Clipboard or Characters copies the selection to the
    clipboard, closes, and pastes it into the window the picker opened
    over (below). On Fill it types the value instead (*The Fill tab*,
    below).
  - `Shift+Delete` removes the selected entry from the history, as it
    removes a suggestion in a browser's address bar.
  - tide's Hyprland and tidewm configs bind each key to `qs -c tide ipc
    call picker toggle TAB`, with `clipboard`, `characters` or `fill`.
- **Search.**
  - Clipboard: each entry's one-line preview, whitespace folded: its
    first 1,000 bytes.
    - The launcher's fuzzy scorer reads the first 100 characters, since
      its work grows with the square of the text's length and the rows
      are built as you type. Entries that hold the query as plain text
      further on come after those, so a search past character 100 still
      finds them.
    - With no query, newest first.
  - Characters: each word you type must start a word of the name, in any
    order. Whole words rank before prefixes, then the list's order:
    symbols, then emoji, each in Unicode's order. So `e acute` offers é and É, but
    not á.
  - With no query, the Characters tab lists the whole list in its order.
- **Enter pastes,** on Clipboard and Characters. It copies with `tide
  clipboard copy ID`, or `tide clipboard put TEXT` for a character. Each
  exits once the clipboard holds it, though wl-copy's child stays to
  serve it: its stderr goes to a file,
  since the child keeps it open (wl-copy.c, 2.2.1), and a pipe would wait
  until the clipboard is replaced.
- Once the copy has worked, the shell sends the window
  that was focused when the picker opened `Ctrl+V`, or `Ctrl+Shift+V`
  when its class is a terminal's (foot, Alacritty, WezTerm, Ghostty,
  Konsole, GNOME's terminals). Not kitty: conf's `kitty.conf` maps
  `Ctrl+V` to paste and sends `Ctrl+Shift+V` as a literal `^V`.
  - Hyprland 0.56.2's `hl.dsp.send_shortcut({ mods, key, window })`
    sends it (`LuaBindingsDispatchers.cpp`). Given a window, it moves
    the keyboard there for the one key, then back, so it doesn't wait
    for the picker's surface to go. tidewm's own `send_shortcut` does
    the same there (`[con_id=N] send_shortcut ctrl+v`).
  - With no window focused, or a failed copy, nothing is pasted; the
    copy stays on the clipboard.
  - The focused window is `FocusData.qml`'s, which the bar's title
    (§7.1) uses too. Quickshell 0.3's `activeToplevel` alone is wrong
    twice: on an empty workspace it still names the last window, so the
    picker would paste on another workspace; and until the first focus
    change after the shell starts it's null, so the picker wouldn't
    paste. FocusData watches `activewindowv2` for an empty address, and
    asks `hyprctl activewindow -j` at start.

**The history.**

- `tide-clipboard.service` runs `wl-paste --watch tide clipboard store`,
  which keeps each new copy in tide's own history, encrypted.
  - It watches the clipboard only, not the primary selection
    (middle-click).
  - It's `PartOf=graphical-session.target` and wanted by the tide
    session's target, so it stops at logout, and a Plasma session doesn't
    run it.
  - `UMask=0077`, so anything it writes is yours alone.
- **Where it's kept:** `$XDG_STATE_HOME/tide/clipboard`, mode 700. It
  outlives a logout and a reboot, like the clipboard history on a phone.
  - Each copy is a file of its own in `entries/`, named by its ID.
  - A copy over 5 MiB isn't kept. Only its first 5 MiB and a byte are read,
    so even a huge one never fills the runtime directory.
  - `index` lists them, newest first: each one's ID, when it was last
    copied, its size, its type (`text`, or an image's MIME type), its
    preview and its SHA-256, by which a repeat is found without decrypting
    anything.
  - The type comes from the copy's bytes: a PNG, JPEG, GIF or WebP by its
    signature, and text unless there's a NUL byte. Other data takes the
    first image type `wl-paste --list-types` offered. The list can already
    be the next copy's, but the bytes can't.
  - Every file is mode 600, and the index is written whole, beside the
    last, then renamed over it. An entry's file goes only once an index
    without it is written, so a failed store never loses a copy the index
    still lists.
- **Encrypted:** every entry and the index, by `openssl` (AES-256-CBC, its
  key derived with PBKDF2), under a random 256-bit secret kept in the
  login keyring through `secret-tool`, as "tide clipboard history"
  (`application tide purpose clipboard-history`).
  - The first copy makes the secret, and `secret-tool store` reads it on
    stdin. Every run hands it to `openssl` in its environment, so it's
    in no command's arguments.
  - The plain text is only ever in memory and on the runtime directory's
    tmpfs, readable by you alone, and gone when each command exits.
  - PAM unlocks the keyring at login (§11), so nothing asks. With it
    locked or not running, a copy isn't kept and the history can't be
    listed, each saying why, and `tide doctor` says the keyring is locked
    (§5.4).
  - **What it protects:** the history in a backup, a copied disk or file,
    another account, or a program reading files. Not from a program
    running as you, which can ask the keyring for the secret too.
  - **Cost:** two or three `openssl` runs and one `secret-tool` run per
    copy, tens of milliseconds, on the unit's own time.
- **Size cap: the newest 100 entries**, or as many as the Settings
  panel's Clipboard page says (§16). A copy of one already kept, the same
  type and bytes, moves it to the top rather than keeping it twice.
- **Age: a week.** An entry last copied 7 days ago, or as many days as
  the Clipboard page says, is forgotten: after each copy, and before each
  `list`, so old copies go even with nothing copied since. Copying
  something again starts its week afresh. tide for macOS forgets after the same
  setting (tidemo SPEC.md §9.1).
- **One at a time:** each command that changes the history, wiping
  included, holds `flock` on `clipboard.lock`, beside the history's folder,
  from reading the index to rewriting it, so a list, a copy and a wipe at
  once can't lose one's change. One that can't get it within 10 seconds says
  so and changes nothing. `flock` is util-linux's, on every distro tide
  runs on; without it, the history goes on unlocked, saying so.
- **What isn't kept,** as cliphist kept none of them: a copy that's only
  whitespace, one over 5 MiB, and a password manager's (below).
- **Previews,** as `cliphist list` printed them, which the picker reads:
  a text's first 1,000 bytes, its whitespace folded, or an image's
  `[[ binary data 240 KiB png 1280x720 ]]`, with the dimensions for a PNG.
- **From cliphist:** the first copy after tide kept its own history moves
  cliphist's in, oldest first, each as copied then, and wipes cliphist's,
  so nothing's left unencrypted. It's done once.
- **The Clipboard page** can also turn the history off: then `tide
  clipboard store` keeps no new copy, and what's kept stays until it's
  cleared or ages out. The page saves its settings in
  `clipboard.local.json` (§16.1). The shell copies them, from that and
  `clipboard.json`, to `~/.config/hypr/tide-clipboard.conf`
  (`history=on` or `off`, `max_items=N`, `max_age_days=N`), which
  `store` reads at each copy, so nothing restarts. A line it can't read
  is said on its stderr, in the unit's journal, and passed over, so a bad
  file never stops the history.
  A smaller cap trims the history at the next copy.
- **Wiping it.**
  - The launcher's **Clear clipboard history** action, and `tide
    clipboard wipe`, remove the history's folder, under the lock, and
    cliphist's history if it's still there, so it isn't moved in after. The
    keyring's secret stays, for the next copy, and so does the next ID,
    in `clipboard.next` beside the folder, so an ID a picker still lists
    never names a newer copy. A failure says why: on the terminal, or in
    a notification from the launcher.
  - `Shift+Delete` in the picker removes one entry.
- **Without `secret-tool` or `openssl`**, or with the unit not running,
  the Clipboard tab says so, naming what's missing, and `tide doctor`
  reports it (§5.4). The Characters tab still works.
  - Before the first copy is kept there's no index. `tide clipboard
    list` reads that as an empty history while the unit runs. With the
    unit stopped, it says so, with the command that starts it.

**The Fill tab.** Typing "street", "address" or "github" finds a snippet
or a login's field; Enter types it into the window you were in.

- **Rows** come from `tide fill list` (`bin/tide-fill`): the snippets,
  then a row each for a login's username, password and 2FA code
  ("github.com · password"), with its user and folder below. It prints
  names, never a secret.
- **Snippets** are `snippets.json` and `snippets.local.json` in
  `~/.config/tide`, each an object of name to text:
  `{"Home address": "1 Main St\nSpringfield"}`. The local file's name
  wins, as for every settings file (§16.1). A file that isn't such an
  object is said in the log and left out.
- **Logins** come from `rbw`, the unofficial Bitwarden client, whose agent
  keeps the vault unlocked between uses (an hour by default): `rbw list
  --fields id,name,user,folder,type` for the rows, `rbw get --field` and
  `rbw code` for the value. Cards, notes and identities have no rows. An
  rbw before 1.15 refuses `type`, so the listing goes again without it,
  keeping every entry. Without rbw there are just the snippets.
- **Locked,** the tab shows one row, Unlock Bitwarden: rbw's pinentry
  can't take the keyboard while the picker holds it (§14.2). Enter closes
  the picker, runs `rbw unlock`, and opens the tab again once it's done.
- **Typed, never pasted:** `tide fill type` hands the value to wtype's
  stdin, so it's never in a command line, and never on the clipboard, so
  no history keeps a password. On Plasma it types through
  `tide-kwin-paste --type` instead, as below.
- wtype types into whatever has the keyboard. The picker closes first,
  and Hyprland gives the keyboard back before wtype, a process started
  after, connects.

**On KDE Plasma.** Plasma's own `Super+V` menu (Klipper) copies but
doesn't paste, so `scripts`' `clipboard-menu` takes the key there: fuzzel
lists Klipper's history, and the entry chosen goes back on the clipboard
and is pasted by `tide-kwin-paste`. Its `--type` types stdin by keysym
instead, for the Fill tab's values (scripts' `fill-menu` on KDE).

- **Why a helper.** Wayland has no common way for one program to press
  keys in another's window. wtype's virtual-keyboard protocol is KWin's
  on-screen keyboard's alone, and ydotool needs `/dev/uinput`. KWin's own
  `org_kde_kwin_fake_input` does it.
- **Version 6** (Plasma 6.5) takes keys by keysym, so KWin finds `v` in
  the layout in use, Dvorak's as well as QWERTY's. Before 6.5 it says so
  and doesn't paste.
- **KWin's allow-list.** Plasma 6.5 to 6.7 offer fake-input only to a
  program whose desktop entry, found by the path of its executable, lists
  it in `X-KDE-Wayland-Interfaces` (`wayland_server.cpp`,
  `utils/serviceutils.h`). So the helper is a Go program, not a script,
  whose executable would be its interpreter's, and `make install-session`
  installs `tide-kwin-paste.desktop` naming its path. Plasma 6.8 drops the
  list for programs outside a sandbox.
- **Ctrl+V everywhere,** kitty included (its `Ctrl+V` pastes in conf's
  config): KWin has no D-Bus call for the focused window's class, so
  there's no terminal list as on Hyprland.

**Never storing passwords.**

- Password managers mark a copied password with the
  `x-kde-passwordManagerHint` MIME type, whose data is `secret`.
  - KeePassXC sets it on Linux (`src/gui/Clipboard.cpp`, from 2.5.0
    through 2.7.10).
  - Bitwarden's desktop app sets it through arboard 3.6.1's
    `exclude_from_history`, on Wayland and X11. Its browser extension
    copies through the browser, which doesn't.
- **Released tools don't filter on it yet.**
  - wl-clipboard 2.2.1, the latest release and Ubuntu 24.04's, sets
    `CLIPBOARD_STATE` to `data` or `nil` only. Its main branch (2.3.0 in
    `meson.build`, unreleased) sets `sensitive` when the hint is offered.
  - cliphist 0.5.0 and later skip a copy whose `CLIPBOARD_STATE` is
    `sensitive`. 0.4.0, Ubuntu 24.04's, stores it.
- **So `tide clipboard store` checks for itself**, before keeping
  the copy. It drops it when `CLIPBOARD_STATE` is `sensitive`, or when
  `wl-paste --list-types` lists the hint.
  - **The gap:** the type list is read just after the copy arrives. A
    password replaced by another copy within those few milliseconds is
    checked against its replacement. A wl-clipboard that reports
    `sensitive` closes the gap, since the state comes with the copy.
  - A password copied from an app that sets no hint, a browser's own
    password field say, is stored like any other copy. `Shift+Delete`
    removes it, and Clear clipboard history removes everything.

**The characters.**

- The list ships with the shell as `shell/chars/chars.tsv`: character,
  name and group, one per line, about 3,600 of them in 130 KB.
  - Every fully-qualified emoji, without the skin-tone variants, by its
    CLDR short name: `person shrugging`, `flag: japan`.
  - Accented Latin letters, Greek letters, punctuation, currency,
    arrows, math, technical symbols such as ⌘ and ⏎, shapes and
    dingbats, by their Unicode names: `latin small letter e with acute`,
    `rightwards arrow`, `em dash`.
  - A symbol that is also an emoji is listed once, as the emoji.
  - Names are lowercase ASCII, so `cote` finds Côte d'Ivoire's flag.
- `shell/chars/generate.mjs` builds it from Unicode 16.0's
  `emoji-test.txt` and `UnicodeData.txt`. tide for macOS copies the file
  unchanged.
- **License:** Unicode's data files are under the Unicode License v3,
  which allows copying and redistribution with its notice. The notice
  ships beside the list, as `shell/chars/LICENSE-UNICODE`.
- **Cost and reliability:** nothing to pay, and no network: the list is
  read from disk when the shell first opens the Characters tab.

### 8.5 The launcher on KDE Plasma

Plasma stays the fallback session (§5.5), and it gets tide's launcher
on `Meta+Space` (Plasma's name for `Super`): the same overlay, search and
keys, listing Plasma's apps and its System Settings pages. Kickoff stays
on the tap of `Meta`.

- **Resident.** It's a second Quickshell config, `shell/kde.qml`, holding
  the launcher and the Borders settings' applier (below).
  `tide-kde.service` runs it, `WantedBy=` and
  `PartOf=plasma-workspace.target`, so it starts with Plasma and stops at
  logout. `setup` enables it. It never starts in tide's own session:
  it's `ConditionEnvironment=XDG_CURRENT_DESKTOP=KDE`.
- **Without it,** `Meta+Space` opens KRunner: scripts' `tide-launcher`
  falls back to it when no launcher answers, as with `setup --no-tide`.
- **The key.** `setup-kde` binds `Meta+Space` to a `tide-launcher`
  launcher script, as it binds `clipboard-menu` to `Meta+V`. The script
  runs `qs -p ~/.config/quickshell/tide/kde.qml ipc call launcher
  toggle`. KWin has no global shortcut Quickshell can take, unlike
  Hyprland's.
- **Tabs.** Apps, Workspaces, Windows, Attention and Actions. Muting an
  app's windows (`Ctrl+M`) is tide's notifications' (§9), which Plasma
  doesn't run.
  - `Ctrl+Enter` does what `Enter` does, and the footer leaves it out:
    there are no tide workspaces to open an app on.
  - **Workspaces** are KWin's virtual desktops, in its order, and **Windows**
    every window KWin's own window search lists. Both come from KWin's
    D-Bus as the launcher opens, through `busctl --user --json=short`
    (`shell/lib/kwin.mjs`, `KWinData.qml`):
    `org.kde.KWin.VirtualDesktopManager`'s `desktops` and `current`, the
    `org.kde.krunner1` runner at `/WindowsRunner` with an empty query, and
    `getWindowInfo` for each window's app and desktop, in three
    processes. Enter sets `current`, or runs the window's match, which
    activates it.
  - KWin says nothing a launcher could listen to, so it reads them afresh
    each time it opens, and the tabs fill in a moment after.
  - The runner matches desktops too, by their bare IDs; only matches whose
    ID is a window's UUID, in braces, are windows (checked on KWin 6.7.5).
  - **Attention** lists the windows KWin marks as wanting attention:
    those its focus stealing prevention keeps from taking focus, which
    `setup-kde` turns on, and those that ask. A desktop with one is
    marked on the Workspaces tab. KWin's D-Bus doesn't say which: neither
    `getWindowInfo` nor the runner has such a field (KWin's
    `dbusinterface.cpp`, `windowsrunnerinterface.cpp`). So tide on KDE, a
    KWin script, which sees each window's `demandsAttention`, writes their
    UUIDs as JSON to the desktop's settings in plasmashell, group `tide`,
    key `attention`. The launcher reads them with plasmashell's
    `evaluateScript`, in a fourth process beside the other three.
    Without tide on KDE, it lists none.
  - tide on KDE (mikelward/tide-kde) also tiles those windows and names
    those desktops; the other tabs need none of it.
- **The name prompt.** `Meta+Return` opens §6.5's prompt to go to a
  workspace, over KWin's desktops in its order. Enter sets `current` to
  the desktop of that name, or makes one after the last with
  `createDesktop` and goes to it; KWin doesn't say which it made, so the
  desktops are read again to find it. `setup-kde` binds the key to scripts'
  `tide-go-to-workspace`, which runs `qs -p
  ~/.config/quickshell/tide/kde.qml ipc call prompt go`.
- **Moving a window.** `Meta+Shift+Return` opens the same prompt to move
  the window you're in, through scripts' `tide-move-to-workspace` and
  `prompt move`. It starts empty, as the prompt doesn't know the window.
  KWin's D-Bus can't move a window, so Enter runs a KWin script of its
  own (`moveScript` in `shell/lib/kwin.mjs`): written to a file in the
  runtime directory, loaded through `/Scripting` as `tide-move`, run and
  unloaded. It moves KWin's active window, which keeps being active under
  the prompt *(unverified)*, to the desktop of that name, made after the
  last if there's none, and follows it. With no app window active it
  moves nothing, and says so in the journal.
- The prompts for a new window or a launch aren't on Plasma.
- **Apps.** Every entry `XDG_CURRENT_DESKTOP=KDE` shows, so Plasma's own
  apps and System Settings, which `SETTINGS_APPS` (§8.2) drops only under
  tide.
- **System Settings pages.** Each page ships a desktop entry with
  `NoDisplay=true`, `X-KDE-AliasFor=systemsettings`, and an `Exec` of
  `systemsettings` or `kcmshell6` and the page's ID (kcmutils'
  `tools/kcmmetadatagenerator.cpp`).
  The launcher lists those, under their names with System Settings beside
  them, despite `NoDisplay`.
- **Quick actions.** Screenshots (Spectacle, onto the clipboard), lock
  (`loginctl lock-session`), log out (`org.kde.LogoutPrompt`'s
  `promptLogout`, Plasma's own confirmation), and suspend, restart and
  shut down (`systemctl`), then Report a bug (`tide report-bug --kde`,
  §5.4), in that order. The rest are tide's own, so they're left out: its settings, do not disturb, dark style, keep awake,
  presenter mode, clear clipboard history and reload shell.
- **Launching.** Through KDE's `kstart`, as Kickoff does, not `tide
  launch`, which places windows on tide's workspaces: an app by its
  desktop ID (`--application`), which reads its terminal and working
  directory itself, and a desktop action by its command, in
  `xdg-terminal-exec` when its app runs in a terminal.
- **Nothing of tide's own.** Hyprland, the notification server, the
  appearance schedule and the rest of tide's state aren't asked or
  started: `launcher.mjs`'s `onPlasma` says it's Plasma, from
  `XDG_CURRENT_DESKTOP`.
- **Borders.** tide on KDE has a window decoration, `org.tide.decoration`,
  which draws §6.2's shadows, border and rounded corners. It reads them
  from `kwinrc`'s `[tide-decoration]`, and again each time KWin reads its
  settings (tide-kde's SPEC.md §4.8). The config writes them there, from
  `appearance.json` and `appearance.local.json`, as Plasma's session
  starts and each time either file changes (`KdeBorders.qml`,
  `shell/lib/kdeborders.mjs`). So a change made in tide's session, by
  hand or by a sync, shows on Plasma without tide-kde's `make setup`.
  - The entries are `Shadows` (`none`, `floating`, `focused` or `all`),
    `ShadowSize`, `BorderWidth` and `RoundedCorners` (`true` or `false`),
    with tide's defaults for what neither file sets.
  - **Only tide's decoration.** It writes while `kwinrc`'s
    `[org.kde.kdecoration2]` `library` is `org.tide.decoration`, KWin's
    choice of it, which tide-kde's `make setup` makes. With any other
    decoration it writes nothing and asks KWin for nothing. It never
    chooses the decoration itself.
  - **How.** One `sh` process per change: `kreadconfig6` for the choice
    and each entry, `kwriteconfig6` for each entry that differs, then
    `busctl --user call org.kde.KWin /KWin org.kde.KWin reconfigure`,
    once, and only if something was written. `kreadconfig6` prints an
    entry's value, or an empty line (kconfig's `kreadconfig.cpp`);
    `reconfigure` is KWin's own (`org.kde.KWin.xml`). One runs at a time,
    and a change during a run gets a run of its own after it.
  - **A bad setting** is named in the log and left out, so the decoration
    gets tide's default for it and the other settings still apply. That is
    tide-kde's rule, not the settings pages', which keep the last good
    file: there's no page on Plasma to show the error. A file that can't
    be read leaves `kwinrc` as it is, and so does a change still waiting
    for its run when a file stops being readable.
  - **A failure** is logged: no `kreadconfig6`, a write that fails, or a
    KWin that can't be asked, which leaves the entries for the next login.
  - **One mapping, twice.** tide-kde's `scripts/setup.mjs` writes the same
    entries from the same files, in code of its own. `make check-tide-kde
    TIDE_KDE=DIR` reads both ways over the same sample files and fails
    when the settings, the errors or the entries differ. It is run by
    hand, as nothing in CI has a tide-kde checkout.
  - **Not there:** the Borders page. Settings doesn't run on Plasma, so a
    change there is an edit to the file. A decoration chosen in System
    Settings while the config runs gets tide's settings at the next
    change or login.
  - **Cost and reliability:** nothing to pay, nothing new to install
    beyond Plasma's own `kreadconfig6` and `kwriteconfig6`, and no
    network. Two file watches, and a handful of short processes per
    change. Without tide's decoration it's one `kreadconfig6` per change.
- **Theme.** Plasma's icon theme, as `kde.qml` names none, unlike the
  `Adwaita` pragma `shell.qml` sets for tide's session. Light or dark
  follows Plasma's color scheme, from the palette it gives Qt apps.
- **Cost:** one resident Quickshell process, for nothing to pay and no
  network. Its memory is the launcher's alone, less than tide's whole
  shell; it's measured on a real session before it ships.
- **Still to check on Plasma:** that KWin opens the layer surface on the
  focused monitor and gives it the keyboard under `setup-kde`'s
  FocusFollowsMouse, how soon it opens after `Meta+Space`, and that an
  app it starts gets focus under KWin's focus-stealing prevention.
  `kdeshortcut.py` reports it if Plasma already holds `Meta+Space`.

### 8.6 Accents on a held letter

An accent is typed on the letter itself, as on macOS, rather than through
Compose or the picker. That's fcitx5, the input method framework, with
tide's own add-on, `tide-accents` (`fcitx5/`), for a plain long press.

It replaced
[Schnelle Umlaute](https://github.com/Maik-0000FF/schnelle-umlaute), which
`setup-tide` built at first: hold a letter and press Space, and Space again
for the next accent. Its timeout types the plain letter, so it has no
plain long press.

**The long press** (`tide-accents`):

- **The letter comes at once.** A letter with accents is typed when it's
  pressed, as a synthetic key press and release rather than an IME text
  commit so clients expecting real key events (such as browser terminals)
  receive it, as Plasma Keyboard does (`plasma-keyboard!152`). The
  physical key itself goes no further, so the app never repeats it,
  and its repeats are dropped while it's held. Other keys are left alone.
  So is any key with Ctrl, Alt or Super. Shift gives capitals.
- **Held, its accents show.** Held for the hold time (300 ms), the
  letter's accents appear in fcitx5's own candidate list at the caret,
  across, numbered 1 to 9.
- **Picking one.** A digit picks; Left and Right move the highlight and
  Enter picks it; a click picks. The accent replaces the letter. Esc
  closes the list and keeps the letter. Any other key closes it, keeps the
  letter, and then does what it does. Letting go of the letter leaves the
  list up, as on macOS.
- **A quick tap** is just the letter. Another key before the hold time
  ends the hold too.
- **Replacing the letter.** Where the app reports its surrounding text,
  with the letter just before the cursor, the letter is deleted through
  text-input's delete-surrounding-text. Elsewhere a Backspace press and
  release is sent first. Both are followed by the accent's commit. On
  Wayland, fcitx5 says every app has surrounding text, but drops a
  deletion of text the app never reported. kitty reports none, so it gets
  the Backspace.
- **Not everywhere.** Never in a password field (fcitx5's `Password` or
  `Sensitive`): every key goes straight through. Off in the programs
  listed in `accents.conf`, by fcitx5's name for the program. fcitx5
  knows that name for X11 and Qt apps, but often not for Wayland apps it
  reaches through text-input. The list is empty by default, so it's on in
  terminals too. A held `l` opened a list in Vim, so `l` has no accents
  by default.
- **The table.** One file, `accents.json`, in Plasma Keyboard's format:
  `{"version": 1, "map": {"e": ["è", "é", ...]}}`. Plasma Keyboard can
  read the same file. Capitals are listed too (`"E"`), for Shift. Plasma
  Keyboard looks letters up in lower case, so it never reads them. A
  capital the table leaves out gets its small letter's accents in
  capitals. The order is macOS's, as best known, unchecked on a Mac: a:
  à á â ä æ ã å ā; c: ç ć č; e: è é ê ë ē ė ę; i: î ï í ī į ì; n: ñ ń;
  o: ô ö ò ó œ ø ō õ; s: ß ś š; u: û ü ù ú ū; y: ÿ; z: ž ź ż. The
  capital of ß is listed as ẞ, also unchecked.
- **Your own accents.** `${XDG_CONFIG_HOME:-~/.config}/tide/accents.json`,
  in the same format, overrides the installed table letter by letter.
  Your small letter replaces both cases from the default, unless you give
  the capital too. Add `"l": ["ł"]` there to get ł back. A file that
  doesn't parse is logged and ignored: the default table is used.
- **Settings.** `${XDG_CONFIG_HOME:-~/.config}/tide/accents.conf`, one
  `key = value` per line, `#` for comments:

  ```
  hold_ms = 300           # 50 to 5000
  off = kitty, foot       # programs it's off in, by space or comma
  ```

  A file with a bad line is refused whole, each bad setting named in the
  log, and the settings already in use stay (the defaults, at start), so
  a typo can't leave accents on in a program meant to be off. The files are read when fcitx5 starts the add-on; restart
  `tide-fcitx5.service` after changing them.
- **Build.** `make fcitx5` builds it with CMake against fcitx5's headers
  (Debian and Ubuntu: `libfcitx5core-dev`, `fcitx5-modules-dev`,
  `extra-cmake-modules`, `cmake`, `g++`). `sudo cmake --install
  build/fcitx5` installs the add-on, its two `.conf` files and the
  default table into fcitx5's own directories.
- **Tests.** The keys, the table and the settings are decided in
  `accents_core.cpp`, which has no fcitx5 in it.
  `accents_core_test.cpp` covers it, from `make test`. fcitx5 can't run
  here, so the glue, `tide_accents.cpp`, is only compiled.

| | macOS | Plasma Keyboard | Schnelle Umlaute | tide-accents |
|---|---|---|---|---|
| Trigger | hold | hold (600 ms by default) | hold, then Space | hold (300 ms by default) |
| The letter | typed on press | typed on press | typed on release or the next key | typed on press |
| Its repeats | none | none | not checked | none |
| The accents | a strip at the caret | an overlay | typed in place, Space again for the next | fcitx5's list at the caret |
| Picking | digit, arrows and Return, click | digit, arrows and Return, click | Space | digit, arrows and Enter, click |
| Letting go | the strip stays | the overlay stays | the accent stays | the list stays |
| Table | built in | `base.json`, per locale | its own presets | `accents.json`, Plasma's format |

**Running it:**

- **Compositor-neutral.** fcitx5 reaches apps through the input-method
  and text-input protocols, which Hyprland and tidewm (its `ime.h`) both
  relay, so the switch in §21.1 leaves it as it is.
- **Session.** `tide-fcitx5.service` runs `fcitx5 --replace` in either
  tide session, before autostarted apps, and is skipped where fcitx5 isn't
  installed. It runs without fcitx5's tray icon
  (`--disable=notificationitem`), whose menu only switches input methods,
  configures fcitx5 and restarts it. `QT_IM_MODULE=fcitx` and `XMODIFIERS=@im=fcitx` point Qt and
  X11 apps at it. The compositor's wrapper (`tide-hyprland`,
  `tide-tidewm`) sets them where fcitx5 is installed, so every app the
  compositor starts has them: `uwsm app` keeps its caller's environment.
  Once fcitx5 owns `org.fcitx.Fcitx5` on the session bus, the unit puts
  them in the user manager's environment too, for autostarted apps and
  other units. Each autostarted app's service is ordered after it by
  `tide-autostart.conf`, since ordering before `xdg-desktop-autostart.target`
  doesn't reach the services that target wants. GTK apps, and Qt apps on Wayland, reach it through
  text-input without them. `TIDE_IME=0` in the session's environment
  turns all of it off.
- **Not under KDE.** Plasma runs its own input method, Plasma Keyboard,
  which offers a held key's accents from Plasma 6.7 (`setup-kde`).
  fcitx5's own XDG autostart entry would start a second one there, so
  the installer hides it, and tide's unit is the only thing that starts it.
- **Setup.** The installer (`install/tide-setup`) installs fcitx5 and its GTK and Qt modules,
  builds `tide-accents` from its tide checkout and installs it into
  fcitx5's directories, and writes fcitx5's profile and config where
  there are none: `tide-accents` active by default, the session's keyboard
  layout as fcitx5's, and no hotkeys of fcitx5's own, so Ctrl+Space,
  Ctrl+Alt+P and the rest reach apps. A profile exactly as it was written
  for Schnelle Umlaute is switched over; any other is left alone. Nothing
  points at `tide-accents` until it's installed. `setup-kde` gives Plasma
  Keyboard the same table (as its `base.json` override) and the same
  300 ms hold.
- **Gaps.** Chrome and Electron apps reach an input method on Wayland only
  with `--enable-wayland-ime`. Schnelle Umlaute's troubleshooting guide
  says an X11 app can break fcitx5 input in Chromium and WezTerm until a
  reboot, which may hold for `tide-accents` too.
- **Cost and reliability:** free and local. fcitx5 is packaged by Debian,
  Ubuntu and Fedora. `tide-accents` is ours,
  Apache-2.0, built from this repository; it links fcitx5's LGPL-2.1+
  libraries. A failing input method can
  hold up typing in every app; stopping `tide-fcitx5.service` gives the
  keyboard straight back.

### 8.7 The overview

**An MVP, built 2026-11-09.** Only stubs tested it: Quickshell and the
compositors can't run here. It's tide for macOS's overview (tidemo SPEC.md
§6.9) on tide for Linux.

- **Every workspace's windows as cards,** full screen on the focused
  monitor, grouped by workspace: the current one first, then the rest in
  the bar's order. A workspace with no windows isn't shown.
- **The cards:** each window's picture, its icon and its title.
  - The order is each monitor's in turn, its tiled windows, then its
    floating ones.
  - A minimized window is in the group of the workspace it came from,
    marked "minimized" (§6.7). If that workspace has gone, its group
    comes after the bar's.
- **The pictures** are taken once each time it opens, not live.
  - Hyprland: Quickshell's `ScreencopyView` of the window's toplevel, as
    the share picker's (§12). Hyprland captures windows on workspaces not
    shown too.
  - tidewm: `grim -T`, by the window's ext-foreign-toplevel-list
    identifier, into `$XDG_RUNTIME_DIR/tide/overview`, every window at
    once, the icons showing until they're done. Quickshell's
    `ScreencopyView` captures a window only over Hyprland's own protocol.
    tidewm captures windows on workspaces not shown (its
    `tests/test_capture.py`). It needs grim 1.5 or later.
  - Without a picture, the app's icon.
- **Choosing:**
  - A click on a card, or the arrows and Enter, goes to that window,
    showing its workspace. A minimized one is restored there.
  - The arrows and Tab step through the cards in order. The selection
    starts on the focused window.
  - A click on a group's name goes to that workspace.
  - Typing filters the cards by title and app name, with the launcher's
    fuzzy scorer (§8.2).
- **Closing:** Esc, a click on empty space, or `overview toggle` again.
- **No key yet.** `qs -c tide ipc call overview toggle` opens it, and a
  key of your own can run that. `Super+W`, as planned, is "Terminal on
  the workstation" in conf and tide for macOS, so the key waits until
  tide's keys are settled.
- **The code:** `shell/Overview.qml` shows it; `shell/lib/overview.mjs`
  orders, filters and chooses.
- **Not yet:** a left-click on bare desktop to open it, and whether it
  replaces the switcher's Workspaces tab (`TODO.md`).

## 9. Notifications

See [`notifications.png`](docs/mocks/notifications.png).

With the Quickshell bar, the shell is the notification server by default
(§5.2). With `TIDE_NOTIFICATIONS=0` or waybar, swaync shows notifications
its own way, and of this section only the OSD (*Not a notification*) is
the shell's.

### Popups

- **Where.** Popups appear top-right of the focused monitor, under the bar,
  newest on top. With the bar at the bottom they stay top-right, at the
  screen's edge. Only the center moves. At most three show at once; the rest queue.
- **Timeouts.** Low urgency lasts 4 s and normal 6 s; hovering pauses the
  timer. Critical stays until dismissed.
- **Content.** Popups support body markup, images, action buttons, and inline
  reply where the sender offers it.
- **Icons.** A popup shows the sender's image, else the app's icon, else
  Adwaita's generic app icon (`application-x-executable`). An image that
  names a theme icon the theme lacks is left out, so the app's icon shows
  rather than Quickshell's placeholder. The history's icons fall back the
  same way.
- **Capabilities.** The server advertises `body`, `actions`, `body-markup`,
  `icon-static`, `persistence`, `inline-reply` and `x-kde-origin-name`.
  Chrome sends native notifications only if `body` and `actions` are
  advertised, and Quickshell's `actionsSupported` defaults to false, so it
  has to be switched on.
- **The site.** With `x-kde-origin-name` advertised, Chrome names a web
  notification's site in that hint (`chat.google.com`, or past 28
  characters the registered domain) rather than at the top of its body. The
  popup shows it after the app name, and the center beside the entry's age,
  so you can still see who sent it. Chrome also sends an extension's own
  context message there. That shows the same way, cut at 28 characters,
  and names no site unless it looks like a host, which can't be told
  apart (TODO.md).
- **Clicking.** A click runs the default action, and the shell then brings
  up **the window that sent it**, switching workspace. An app can have
  several windows (Chrome, Nautilus), so matching the `desktop-entry` hint
  or app name alone can't say which one. So:
  - The click writes a launch grant for that app (§14.3), the same one-shot
    grant a launcher launch gets, with `tide grant ID` (the
    `desktop-entry` hint, else the app name), and invokes the action once
    it's recorded. The app's own activation request
    (`urgent>>ADDRESS`) or its first new window within 10 s takes focus,
    so an app with no window yet, or a slow one, still comes up focused.
    Apps such as Chrome activate the right window when a notification is
    clicked, and the shell focuses exactly that window.
  - A web notification from a site with an `--app` window open grants that
    window's class instead of Chrome's (§14.4), so Chat's notification
    brings up the Chat window, not whichever Chrome window was last used.
  - If nothing arrives and the app already has windows, it focuses the app's
    most recently focused window. Anything you do meanwhile (a key, moving
    the pointer into another window) cancels that, like any grant, so it
    never pulls you away from what you moved on to.
  - Quickshell doesn't emit `ActivationToken`, so the app's activation is
    what identifies the window. Chrome listens for that signal and would
    activate the tab's own window with it (`notification_platform_bridge_linux.cc`),
    so a token would also pick the right one of several ordinary Chrome
    windows; that needs Quickshell to ask the compositor for a token at the
    click (TODO.md).
- **Replacement.** Replacing notifications (`replaces_id`,
  `x-canonical-private-synchronous`) update in place.

### History

- The **notification center** opens from the bell or `Super+Shift+N`.
- It hangs from the bar's right end, by the bell: under a top bar, over
  a bottom one.
- It groups entries by app and survives a shell restart (stored in
  `$XDG_STATE_HOME/tide/notifications.json`, capped at 200 entries).
- **Clear all** empties it, and each group has its own ✕.
- **A click on an entry** does what a click on its popup would while the
  notification is still live: runs its default action, or dismisses it
  when it has none. Once it has gone, its action went with it, so the
  click brings up the app's most recently focused window instead. Either
  way the center closes.
- **Persistence.** A popup that times out, or that Do not disturb or a
  share holds, leaves the notification live on the server, out of sight,
  for as long as its entry is in the center. So its entry's click can still
  run its action, and an app that leaves keeping its notifications to the
  server finds them there. Clearing the entry, or the history's cap pushing
  it out, releases it. An update to it shows its popup again, as news.
- A click outside it, or `Escape`, closes it.
- Popups don't show over it on its monitor, since it lists them; a critical
  one comes back when it closes.
- A notification with the `transient` hint stays out of it, as the hint
  asks.

### Do not disturb

- **Manual:** from the center, the bell (middle-click), or the launcher.
- **On a schedule,** set on the Notifications page (§16): from a time to a
  time, on the days chosen. A window starts on a chosen day and runs into
  the next when it ends earlier than it starts, so Friday's 22:00 to 07:00
  ends Saturday morning.
  - As a window starts, the schedule turns your own Do not disturb on, as
    the bell would. As it ends, it turns it off, but only if the schedule
    turned it on: one you turned on yourself stays on, and once you turn it
    off or on during a window, it's yours until that window ends. The next
    window turns it on again, even one that starts while the machine is
    asleep: each window is told by when it started.
  - So you can end it early, or keep it past the window, from the bell.
  - The shell checks every 30 s, and as it starts, so a shell started in a
    window has it on. That state is kept across config reloads, as Do not
    disturb is.
- **Presenter mode** (`Super+P`, §10) holds it on along with keep awake.
- **Automatic while sharing a screen:** popups are held and counted
  in the "held while you were sharing" banner.
  - A **window** share holds nothing, since popups aren't in that stream.
  - A share whose source isn't known, one §12 couldn't pair or one
    restored from a token, counts as a screen share.
  - A system sender's critical gets through a screen share as it gets
    through manual Do not disturb (below), wherever popups go. On
    Hyprland and tidesway, `no_screen_share` blacks it out of the stream
    (§12). tidewm has no such rule, so there the stream shows it.
- **Critical during a screen share** (planned, TODO.md): shown on a monitor
  that isn't being shared, if there is one. Otherwise, or when the shared
  output isn't known (above), it's held, with the bar's bell flashing.
- **Which "critical" gets through manual DND.** Only criticals from system
  senders (battery, the shell, polkit) do, and only while the Notifications
  page's *Critical alerts break through* is on, as it is by default. Off,
  Do not disturb holds those too, into the history; a screen share still
  holds by its own rule, above. A system sender's app name or
  desktop entry is `tide` (the shell, its battery warning, and the
  `tide` tools) or names a polkit agent. Chrome marks every
  `requireInteraction` web notification critical unless the server calls
  itself "Plasma" (or "wf-panel-pi"), so browser criticals are treated as
  normal and persistent. That's `ShouldMarkPersistentNotificationsAsCritical`
  in Chromium's `chrome/browser/notifications/notification_platform_bridge_linux.cc`,
  checked on `main` on 2026-10-02.

### Muted apps

Muting is a backstop for an app that won't stop. The usual fix is the
app's own notification settings, or the site's in Chrome; mute an app when
those can't quiet it.

- **The list.** `muted` (§16) lists muted apps and sites. It's empty by
  default.
  - **An app ID** is a desktop ID or window class, matched as `inApps`
    matches one (§6.5): ignoring case and a `.desktop` suffix, and a bare
    name as the last part of a qualified one. It matches a notification
    by its desktop entry, else its app name, and a window by its class.
  - **`site:HOST`** is a site, matched as §14.4 matches one. It covers
    Chrome's and Chromium's notifications that name that site, or a
    subdomain, in `x-kde-origin-name`, and that site's `--app` windows.
    Another app naming the site in that hint isn't covered, since any app
    can send it.
  - tide for macOS reads the same key from the same `workspaces.json` and
    `workspaces.local.json`, so a list reads the same on both.
- **What muting does.**
  - **No popups.** A muted app's notifications don't pop up, critical
    ones included. Each still goes into the notification center's
    history, as a popup that timed out does, and stays live there
    (*Persistence*, above).
  - **No attention** (§14.4). Its windows get no marks: no icon on their
    workspace's chip, no row on the Attention tab, and `Super+A` skips
    them. Marks it already had clear when it's muted.
  - The focus guard still keeps its new windows from taking focus
    (§14.3). Muting changes what you're told, not who gets the keyboard.
  - **System senders aren't affected.** Their criticals still get through
    (*Do not disturb*, above). A system sender is the shell, its tools or
    a polkit agent, never an app's window or a site, so no entry can name
    one. An entry naming `tide` matches nothing.
- **Muting from where it's noisy.**
  - **The switcher.** On the Windows and Attention tabs, `Ctrl+M` on the
    selected row, or a small button on the row under the pointer, mutes
    that row's app. An `--app` window mutes its site, and once tabs join
    the Windows tab (§8.3), a tab mutes its site. On a muted row, the
    same key and button unmute it. Muted rows say "muted".
  - **The notification center.** Each group's header has a small
    **Mute APP** action, beside its ✕, naming the group's app. A Chrome
    or Chromium group whose newest entry names a site offers that site
    instead (**Mute chat.google.com**), since muting the whole browser is
    rarely what's meant. A muted group's header offers **Unmute**.
  - Either writes `workspaces.local.json`, atomically, as the settings
    panel does (§16.1). It writes the list in effect, with the entry added
    or removed.
- **A bad entry** isn't text, is blank, holds a control character, or is
  `site:` with no host. It's an error at load naming `muted` and the
  entry, and the other entries still apply. An app ID may have spaces: a
  notification with no desktop entry is muted by its app name, such as
  `Example App`. The mute actions check an entry the same way before
  writing it, so nothing they write is refused on loading.

### Not a notification

- Volume, brightness and mic-mute changes show as an **OSD** drawn by the
  shell, not as notifications, so they never reach the history. So do
  `Super+S` and `Super+P`, keep awake's and presenter mode's keys (§10).
- The OSD is a pill at the bottom center of the focused monitor, visible for
  1.2 s. A bottom bar lifts it by the bar's height.
- Volume and mute show whatever changed them. Brightness shows only when
  the brightness keys change it, through `tide brightness STEP`,
  which runs `brightnessctl` and tells the shell the new level. hypridle
  dims with `brightnessctl` directly, so dimming never shows the OSD.

## 10. Idle, screensaver and lock

See [`lock.png`](docs/mocks/lock.png).

**Timeline.** It is cumulative from the last input, with the same numbers as
today's `hypridle.conf`:

| After | What happens |
|---|---|
| 2 min 30 s | dim: backlight to 10% (saving the level first); any input undoes it. Planned (TODO.md): a 40% black overlay on outputs with no backlight |
| 5 min | lock (`tide idle-lock`, which runs `loginctl lock-session`); the lock opens in its **screensaver face** |
| 5 min 30 s | displays off (DPMS); back on at any input |
| 30 min | suspend, on battery only. On AC it doesn't suspend, by default; the displays just stay off. Decided in review of this spec. |

- **The times are settings.** They're `dim`, `lock`, `displaysOff` and
  `suspend`, in seconds, in `idle.json` and `idle.local.json` (§16.1), and
  the settings panel's Idle page changes them.
  - The shell writes them to `~/.config/hypr/tide-idle.conf` as hyprlang
    variables. tide's `hypr/hypridle.conf`, which the installer copies to
    `~/.config/hypr/hypridle.conf` when there's none, sets the numbers above
    first, then sources that file (`source`, hypridle 0.1.7), so its commands stay
    hand-written and a missing file leaves today's timeline.
  - hypridle reads its config only as it starts (its source, 0.1.8), so the
    shell restarts it after writing. A restart drops the idle inhibits apps
    hold over D-Bus until they ask again; the bar's keep awake goes through
    the compositor and isn't affected.
  - A file that fails to parse changes nothing: it's reported once, and
    hypridle keeps the last good timings.
  - A change the shell can't save is reported, and the page keeps the old
    time. One it can't write to hypridle's file or restart hypridle for is
    reported once, and tried again every 30 s, for as long as the
    shell runs, until it's in.
  - A shell restarted before then still gets it in. Each restart's
    timings are recorded in `$XDG_RUNTIME_DIR/tide-idle-applied`, and so
    is the file a shell first finds, if there's no record yet. A shell
    whose record says something other than the file restarts hypridle.
- **Displays off** is `tide displays off`, and back on is `tide displays
  on`, both run by hypridle's step in tide's sessions. On Hyprland that's
  its dpms dispatcher. In tidewm's session (§5.3) it's tidewm's `output *
  power`, which turns each output off as an idle daemon would, keeping its
  windows and place.
- **Suspend on AC** is a setting too, off by default: `suspendOnAC`, true
  or false, in the same files, and the Idle page's "Sleep when plugged in"
  switch.
  - The shell writes it to `~/.config/hypr/tide-idle-suspend.conf` as
    `$tide_idle_suspend_on_ac`, 1 or 0, and `tide idle-suspend` reads that
    line. With it on, it suspends without asking UPower.
  - It's not in `tide-idle.conf`, since hypridle doesn't use it. A change
    there would restart hypridle for nothing, and drop the apps' D-Bus
    inhibits with it.
  - A file it can't read is reported, and it suspends on battery only.
- **Unplugging while idle.** If you unplug after the 30 min have
  passed, the machine suspends then. The suspend step runs
  `tide idle-suspend`, which suspends on battery and otherwise leaves
  a flag, `$XDG_RUNTIME_DIR/tide-idle-suspend`. The first input after the
  step clears it: the step's `on-resume` runs `tide idle-suspend
  --cancel`. When UPower reports the switch to battery, the shell runs
  `tide idle-suspend --unplugged`, which suspends if the flag is still
  there.

- **Undoing the dimming.** The dimming step's `on-resume` restores the
  saved backlight level (`brightnessctl -r` after `brightnessctl -s set
  10%`). Input after the lock or DPMS steps undoes it the same way, as well
  as turning displays back on.

**The screensaver** is the lock's idle face, not a separate program:

- the password face's top two lines, the hostname and the date and
  time, in the same sizes and weights, white on black, with no user,
  field or buttons (maintainer, 2026-11-13);
- it moves to a new spot each minute to spare OLED panels;
- any input brings back the password face, and a typed key lands in the
  password field.
- Only an idle lock opens on it; `Super+L`, suspend and the lid open on the
  password face. All of them reach the lock through logind, so the idle
  step runs `tide idle-lock`, which writes the time to
  `$XDG_RUNTIME_DIR/tide-lock-idle` before `loginctl lock-session`. The lock
  opens on the screensaver when that flag is under 10 s old, and removes it.

**Idle detection** is hypridle's job, not the shell's (§5.2):

- Chrome inhibits idle in two ways at once: Wayland `zwp_idle_inhibit`, and
  D-Bus `org.freedesktop.ScreenSaver.Inhibit`. It uses the D-Bus route only if
  something already owns that name; Chrome never starts an owner itself.
- hypridle owns `org.freedesktop.ScreenSaver`, and it honors:
  - Wayland inhibitors (fullscreen video, the shell's own *keep awake*);
  - D-Bus inhibits;
  - logind idle inhibitors.
- Its listeners run the commands in the timeline above: `brightnessctl`,
  `tide idle-lock`, `tide displays off` and `on`, and `tide idle-suspend`.

Quickshell's `IdleMonitor` sees Wayland inhibitors only, and Quickshell has no
D-Bus server module to own the ScreenSaver name. A shell-only idle timer
would therefore lose Chrome's D-Bus inhibits (Omarchy hit exactly this and
had to add a daemon).

Chromium 146 was reported to hold an inhibitor on ordinary pages, so the
screen never blanked. M5 checks the pinned Chrome. If it still does this,
both of Chrome's paths need handling, because a window rule reaches only
one of them:
- **Wayland:** a per-window `idle_inhibit none` rule for non-media Chrome
  windows covers the Wayland inhibitor.
- **D-Bus:** hypridle can't filter by app; its only switch,
  `ignore_dbus_inhibit`, drops every app's D-Bus inhibits, not just
  Chrome's. So if M5 confirms the bug, the D-Bus side is a choice for
  then:
  - **A filter.** A small owner of `org.freedesktop.ScreenSaver` sits in
    front of hypridle. It drops Chrome's ordinary-page inhibits and turns
    every other app's into a logind idle inhibitor, which hypridle honors.
    Other apps keep working; the cost is one more component.
    - It takes over the readiness role: the filter's unit becomes the
      `Type=dbus` one with `BusName=org.freedesktop.ScreenSaver`, and
      `tide.service` orders after it. hypridle's drop-in goes back
      to a plain service with `ignore_dbus_inhibit = true`, since it no
      longer owns the name and gets the filtered inhibits through logind.
  - **The global switch.** Turn on `ignore_dbus_inhibit` and accept that
    D-Bus-only apps no longer hold the screen awake. Calls stay awake
    through keep-awake-while-the-mic-is-live below, and fullscreen video
    through its Wayland inhibitor.

  Neither is needed if the pinned Chrome no longer has the bug.

**Keep awake.**

- A bar and launcher toggle holds an `IdleInhibitor` on each bar's surface.
  The toggle is in the bar unless the Bar page hides it (`barIcons`,
  §7.1). It stays on until you turn it off: it never times out (decided
  2026-10-04, replacing a two-hour limit). It
  survives a config reload, but a new shell starts with it off, so it's
  never left on by accident across a login.
- It also switches on automatically **while the microphone is live**, so an
  audio-only call with no video on screen doesn't blank.
- **`Super+S`** toggles it as a click on the bar's icon does, and so does
  the switcher's Keep awake. Each time, the OSD (§9) says "Keeping awake"
  or "Not keeping awake", as tide for macOS's alert does, since the bar's icon may
  be on another monitor. When something else holds it, it says what:
  "Keeping awake while the mic is live" or "Keeping awake while
  presenting", since a toggle can't turn that off. Hovering over the bar's
  icon says the same.
- **Its icon is a cup of coffee,** on the bar, the OSD and the switcher, as
  on tide for macOS. It was the sun, which is brightness's icon too.

**Presenter mode** is Do not disturb (§9) and keep awake together, for a
talk, a demo, or a meeting room's screen.

- **Turning it on:** `Super+P`, or the launcher's quick action. Do not
  disturb and keep awake both go on, whatever they were.
- **Showing it:** the bar's accent **Presenting** pill, on every monitor
  (§7.4). The bell and the keep-awake icon show on, as usual. `Super+P`
  shows the OSD: "Presenting", or "Presenter mode off".
- **Turning it off:** `Super+P` again, the launcher, or a click on the
  pill. Each of the two goes back to its own state from just before
  presenter mode came on. Do not disturb you'd already turned on stays
  on; keep awake you hadn't asked for goes off.
- **How it keeps them.** It doesn't change the two toggles. It holds both
  on over them, as a live mic holds keep awake, and what's in effect is
  either. So turning it off is putting nothing back.
- **Either toggle while presenting.** Both read on, so any toggle of one
  turns it off: the bell's middle-click, the center's tile, the
  keep-awake icon, `Super+S`, the launcher. That ends presenter mode. The
  one you turned off goes off, and the other stays on, as if you'd turned
  it on yourself.
- **A live mic** still holds keep awake, during presenter mode and after
  it, as above.
- **A screen share** holds popups on its own, whatever presenter mode
  says (§9). A window share holds nothing, so presenting with one wants
  presenter mode.
- **Without the shell as the notification server** (`TIDE_NOTIFICATIONS`
  until swaync retires, §5.2) there's no Do not disturb to hold. Presenter
  mode holds keep awake alone, and the OSD says "Presenting, keep awake
  only".
- **Lifetime:** like keep awake. It survives a config reload, and a new
  shell starts with it off, so it's never left on across a login.

**Lock.**

- **One lock implementation**: `tide-lock`, a separate Quickshell
  process built from the same QML component as the greeter, using
  `WlSessionLock` and PAM.
  - It has its own PAM service file, `tide-lock`, rather than
    Quickshell's default `login`.
  - Its file watcher is off (`QS_DISABLE_FILE_WATCHER`), so editing the
    shell never reloads a live lock.
  - The unit runs `tide-lock`, which runs `qs -p .../lock.qml`.
- **A lock that can't run still locks** (maintainer, 2026-11-03). An old
  `qs` once left Super+L, idle and suspend doing nothing at all, and the
  session unlocked. Now the session falls back to hyprlock.
  - `tide-lock.service` has `OnFailure=tide-lock-fallback.service`, which
    runs `hyprlock`. `make install` installs both units, and `setup`
    installs hyprlock.
  - hyprlock gets your `~/.config/hypr/hyprlock.conf`, or tide's
    `hypr/hyprlock.conf`, which `make install` puts beside it as
    `tide-hyprlock.conf`, when yours is missing or a link to a file that's
    gone. hyprlock aborts without a config, so the fallback that keeps the
    session locked can't depend on another repo's file.
  - A unit that isn't there never fails, so `OnFailure=` can't cover it.
    That happens when `make install` hasn't run since the unit was added,
    or the unit is masked. So tide's `lock_cmd`, in `hypr/hypridle.conf`,
    starts the unit only when its `LoadState` is `loaded`. Otherwise it runs hyprlock itself, unless
    one is running, and sends the same notification.
  - `tide-lock` fails at once when the lock can't start: no `qs`, a `qs`
    older than 0.3 (§3.2), no `lock.qml`, or no readable
    `/etc/pam.d/tide-lock`, without which PAM refuses every password and
    the lock could never be opened. It says why in the journal
    and exits 78. The unit doesn't restart on 78
    (`RestartPreventExitStatus`), so it fails, and hyprlock locks at once.
    A `qs` version it can't read is let through.
  - A lock that crashes is restarted, as below. A crash loop ends at the
    fifth start in 10 s (`StartLimitBurst=5`, `StartLimitIntervalSec=10`).
    The unit then fails, and hyprlock takes the lock. A restart goes
    straight back to starting (`RestartMode=direct`), so it doesn't fail
    the unit, and a crash that's restarted doesn't start hyprlock too, to
    race the restarted lock. That needs systemd 254 or later. An older one
    ignores the setting, so each crash also starts hyprlock. A `qs` that can't
    load `lock.qml` exits non-zero (Quickshell's `rootwrapper.cpp`), so it
    ends the same way.
  - An unlock is a clean exit, and so is a stop at logout. Neither
    fails the unit, so neither starts hyprlock.
  - A lock the compositor drops before a password was accepted, as when
    it refuses the lock, exits 1, so the unit restarts it and then falls
    back, rather than leaving the session unlocked with a clean exit.
  - Without hyprlock, the fallback unit and `tide lock` run swaylock,
    which `setup` installs too. It needs no config.
  - The fallback says so: a critical notification, "The tide lock
    failed", waiting under the lock. `tide doctor` names the failed unit
    and why.
  - hyprlock has its own face and PAM config, not tide's. It's a way to
    stay locked, not a second lock to design.
- **Every keystroke shows at once** (maintainer, 2026-10-05). Each key
  changes the field on the next frame, with no animation: a dot per
  character, and past 20 a count, so the next key is still visible. Keys
  typed while PAM checks the last attempt go into the field as the next
  one, and Enter then is held until that check fails. "Checking" and PAM's
  messages show under the field. A wrong password clears the field; it
  doesn't shake.
- **Nothing on the face moves** (maintainer, 2026-11-01), on the lock and
  the greeter. The line under the field keeps room for one line, empty or
  not, so "Checking" and PAM's messages appear without shifting anything.
  A message longer than a line grows downward, past the field, never
  moving it. The greeter's session and user chips keep their row while
  the sessions and users load.
- **The field shows where keys go** (maintainer, 2026-10-31), on the lock
  and the greeter. A face that has the keyboard focus, with a keyboard
  plugged in, gives its field an accent border and a caret. The caret
  blinks for 10 s after the last key or the focus arriving, then holds
  still. Any other face has a quiet border and no caret: another
  monitor's, or one with no keyboard to type with, as when a monitor's
  KVM has switched its USB keyboard to another machine. A failed attempt's
  red border wins over both.
  - With no keyboard, "No keyboard" is on the line under the layout, on
    every face, where PAM's message or a failure goes (maintainer,
    2026-11-23). It wins over them, as a failure can't be answered
    without a keyboard, but not over "Checking". The compositor names no
    layout with no keyboard, so the last one named stays.
  - A keyboard is an input device udev tags `ID_INPUT_KEYBOARD`: one with
    every key from Esc to D. A power button isn't one. Nor is any that
    can't be typed on while the keyboard is away (maintainer, 2026-11-15):
    a virtual keyboard a program makes, as keyd's is, which has no
    hardware parent in sysfs.
  - A wireless keyboard counts while its receiver is plugged in, asleep
    or not (maintainer, 2026-11-16). After a KVM switches the receiver
    back, an ERGO K860 types within a moment, but Logitech's HID++ driver
    adds its battery a second or two later, so the battery can't say
    when it's ready. Switching the KVM away takes the receiver, and the
    keyboard with it.
  - A mouse udev tags a keyboard too counts (maintainer, 2026-11-16).
    Logitech's receiver gives every device behind it both a mouse's and a
    keyboard's reports, so an ERGO K860 and a PRO 2 MOUSE look the same to
    udev and in their capabilities.
  - While the laptop's lid is closed, its built-in keyboard isn't one
    (maintainer, 2026-11-14): with an external monitor alone, only a
    keyboard plugged in can be typed on. Built-in is by the device's
    bus: i8042, I2C, SPI or host. A built-in keyboard on USB, as some
    laptops', still counts. The lid is `/proc/acpi/button/lid`'s.
  - A key pressed on a face proves a keyboard, whatever the count says
    (maintainer, 2026-11-15): "No keyboard" goes and the field gets its
    border and caret. Keys through keyd's virtual keyboard count too.
    The proof lasts until a device goes (udev removes one, a battery
    changes, or a lid opens or closes, which hides the built-in keyboard
    with no udev event) and a count started after that finds none, so a
    count already running as the key came can't undo it, and an unplugged keyboard, or one the KVM
    switched away, still shows "No keyboard". Typing reaches the field
    whatever the count, since the face takes every key.
  - `tide keyboards` names them. The lock and the greeter run it at start
    and again on each input or battery event `udevadm monitor` reports,
    so the border follows a KVM switch within moments, and when logind
    says the lid opened or closed (`LidClosed`, on the listener §7.3 has).
  - Each time the keyboards change, the journal names them, or says
    none, so a wake or a KVM switch can be followed. It also says when a
    key stands in for a keyboard none was found for, and when a device
    going ends that.
  - If either command can't run, the field shows its focus as it did
    before, and says why in the journal.
- **A prompt PAM wants answered visibly** (a one-time code it echoes, a
  name) shows what's typed, not dots, and past 24 characters the end of
  it. Keys typed while PAM checked the password were typed blind, as the
  next password, so they don't carry over into a visible answer. The
  password typed before Enter answers PAM's first hidden prompt, never a
  visible one, so a visible prompt that comes first is answered from the
  field.
- **Editing the field:** Backspace drops a character; Escape and Ctrl+U
  erase it all. No other Control chord types into it.
- **Where things sit.** The field is 240 px wide. Top right, in the bar's
  order, where the bar keeps its status: the battery, then the
  notification count. Power is along the bottom (below).
- **Notification count:** how many arrived since the notification center
  was last open, from the history the bar saves (§9). A count, never what
  they say; none when there are none, and none while the shell isn't the
  notification server (`TIDE_NOTIFICATIONS` until swaync retires, §5.2),
  since nothing could then mark a leftover history seen.
- **Keyboard layout:** the main keyboard's layout is named under the
  field, in dim text after a keyboard icon ("Dvorak"), following a switch,
  so a failed password isn't a layout mystery. It sits where the boot
  splash names it, so the two look alike (maintainer, 2026-11-13).
  - On Hyprland, main is Hyprland's word: the keyboard last typed on. On
    tidewm, which marks none main and gives its keyboards one layout, it's
    the first keyboard `GET_INPUTS` lists with a layout.
  - It's read again on each switch, after each failed password, and when
    a keyboard comes or goes, so an unplugged keyboard's layout doesn't
    linger.
- **Caps Lock:** "Caps Lock is on", in the bar's urgent yellow, sits beside
  the layout while it's on, as on the boot splash. `tide caps-lock` reads
  the keyboards' Caps Lock lights, which Hyprland and tidewm both set. The
  lock and the greeter run it at start, when a keyboard comes or goes, and
  each time Caps Lock is released. A keyboard with no light can't say, so
  nothing shows for it, nor with no keyboard.
- **Either mouse button clicks** on the lock and the greeter, so a
  left-handed mouse needs no setting there.
- **Power from the lock:** Suspend at the bottom left, Restart and Shut down
  at the bottom right, through logind like the session menu, but never past
  an inhibitor: what blocks one is named under the buttons. Another
  logged-in session, as a console login is, is named too, and pressing the
  same button again goes ahead (maintainer, 2026-11-13): logind allows the
  active session that (`reboot-multiple-sessions`) and still refuses past
  an inhibitor.
- **Triggers:** `Super+L`, idle, suspend, and closing the lid with no
  other monitor, as the Power page's *Closing the lid* says (§16): Lock
  locks, Suspend locks as the machine sleeps, and Do nothing doesn't lock.
- **All of them go through logind.** `loginctl lock-session` raises logind's
  `Lock` signal; hypridle's `lock_cmd` then starts `tide-lock.service`.
  With hypridle running, there is one path to test.
- **If hypridle fails for good, swayidle takes over locking only** (§5.4).
  It answers logind's `Lock`, and locks after 5 min and before sleep, each
  through `tide lock --now`, which starts `tide-lock.service` without
  going back through logind.
- **Except with neither** (maintainer, 2026-11-05). Then nothing answers
  logind's `Lock`. A leftover drop-in once skipped hypridle at every
  login, and `Super+L` did nothing.
  - So `Super+L` and the shell's Lock run `tide lock`. With hypridle or
    swayidle running, that's `loginctl lock-session`. With neither, it
    starts `tide-lock.service` itself, or hyprlock where that isn't
    installed or won't start, as `lock_cmd` does.
  - A critical notification, "Idle and suspend won't lock", waits under the
    lock, since only hypridle or swayidle locks for those. `tide doctor`
    says why hypridle isn't running.
  - The same notification comes at login, so it's not news only at the
    first lock that doesn't come. `tide.service` runs `tide lock-check`
    once the shell is up to show it, and after each restart of the shell.
    It never fails the shell.
  - tide's `Super+L` binding, in `hypr/hyprland.lua` and
    `tidewm/tide.conf`, falls back to `loginctl lock-session` where `tide
    lock` fails, as it does in a tide from before it.
- **Before sleep.** hypridle runs `before_sleep_cmd`, `loginctl
  lock-session`, on `PrepareForSleep`, and holds the suspend until the
  session has locked, so you wake to the lock. That's hypridle's default,
  `inhibit_sleep = 2`, which waits for the lock when `before_sleep_cmd`
  runs `lock-session` and `lock_cmd` names hyprlock, as tide's fallback
  branch does (hypridle's `Hypridle.cpp`, checked on `main` on
  2026-11-14). `hypr/hypridle_test.sh` keeps both true.
  - The wait needs the compositor's `hyprland-lock-notify-v1`. Hyprland
    has it. tidewm doesn't, so there hypridle lets the suspend go once it
    has started `before_sleep_cmd`, and a quick suspend can come before
    the lock. Waiting there too is planned (TODO.md).
  - `inhibit_sleep = 3`, which waits whatever `lock_cmd` says, isn't set.
    On Hyprland it does the same, and without the protocol it leaves
    hypridle's mode undefined.
- **Crash safety.**
  - If the lock process dies, Hyprland keeps the session locked (the
    "lockscreen dead" screen). tidewm does too, with the screen covered.
  - `misc:allow_session_lock_restore` lets systemd's restart of
    `tide-lock.service` take the lock back. tidewm lets a new locker take
    it over with no setting. You then unlock with your
    password as usual. Once the restarts run out, it lets hyprlock take
    the lock (above).
  - `loginctl unlock-session` is **not** a way out. It changes only logind's
    state; ext-session-lock requires the compositor to stay locked after its
    client dies.
  - The ways out from a TTY, in order:
    1. `systemctl --user restart tide-lock.service`, which re-locks;
       switch back to the session and unlock with your password;
    2. Hyprland 0.56's `hl.clear_crashed_lockscreen()` via
       `hyprctl --instance 0 eval`, if M5 confirms it works from outside
       the session. On tidewm it's tidewm's own `unlock` command, sent
       with tide's `tide-msg`:
       `SWAYSOCK=$(echo "$XDG_RUNTIME_DIR"/tidewm-ipc.*.sock) tide-msg unlock`.
       It drops only a lock whose locker has gone, and keeps the session;
    3. `loginctl terminate-session <id>`, which loses the session. The id
       of the graphical session is
       `loginctl show-user "$USER" -p Display --value`.

    M5 crashes the lock on purpose and walks all three, on each
    compositor.
- **Remote desktop.** Inside a Chrome Remote Desktop session the lock is
  skipped, as `lock-screensaver` does today.

## 11. Login

- **greetd** runs **`tide-greeter`** as greetd's own greeter user. It
  starts a compositor for the greeter (§3.4), and logs which and why:
  - **tidesway**, then **tidewm**, where `-v` runs, the compositor has `-k`
    and `tide-msg` is beside `tide-greeter` to end it. Its config, which
    `tide-greeter` writes to the runtime directory at each start, binds one
    key to `nop`; has no window drags; and has localed's keymap. Its `-s`
    command runs the greeter, then `tide-msg exit`, or, should that fail,
    sends the compositor SIGTERM (by the PID in `SWAYSOCK` or else `$PPID`),
    which it takes as a request to quit. The greeter turns the displays off
    and on with `tide-msg output * power`.
  - Both run with `-k`, so only the config's keys work, and only
    Ctrl+Alt+F1-F12 switch VT. Without `-k`, tidewm turns its built-in keys
    to quit, open a terminal and open the launcher back on for a config
    with an error or no `exit` binding. The greeter's config has none, so
    anyone at the login screen could open a terminal as the greeter user.
  - A build older than `-k` would refuse it and not start. So
    `tide-greeter` reads the usage `-h` prints first: one whose usage lists
    `[-k]` has it. One that doesn't is passed over for the next compositor,
    or for the text login where there's none, and the journal says why.
  - **Hyprland** otherwise, with tide's greeter config
    (`greeter/hyprland.lua`): every monitor at its preferred mode; no key
    bindings, so only Hyprland's built-in VT switch acts on a key; none of
    Hyprland's own popups; a key or a pointer move turns the displays back
    on.
  - Either runs one program, the greeter: Quickshell (`shell/greeter.qml`),
    talking to greetd through `tide-greetd` (below).
  - Once its window is first shown, the greeter leaves
    `$XDG_RUNTIME_DIR/tide-greeter-shown`, where `setup --splash` ends the
    boot splash (§5.3). One it can't write is logged, and the splash ends
    at its timeout.

  Once greetd has the session to start, Quickshell exits, the compositor
  exits after it, and greetd starts the session. `make install-session` installs
  the command, `tide-greetd`, the config, a copy of the shell (the greeter
  user can't read anyone's `~/.config`) and a greetd config template.
- **A greeter that can't run still logs you in.** Without its files,
  a compositor or `qs`, or when the compositor exits non-zero, `tide-greeter` says
  why and runs `agreety`, greetd's own text login, where it's installed.
  - **So does one whose Quickshell fails.** Hyprland exits 0 however
    Quickshell ended. So the greeter's command leaves Quickshell's exit
    status in `$XDG_RUNTIME_DIR/tide-greeter-qs`, which `tide-greeter`
    clears before each start. Quickshell exits 0 once greetd has the
    session. Any other status, a signal's included, gets the text login,
    and the journal says which.
  - A status that's missing or unreadable counts as a normal end, and is
    logged.
  - Without `agreety`, `tide-greeter` waits 5 s and fails, and
    greetd starts it again. The wait keeps a greeter that fails at once
    from flickering, and leaves time to switch VT.

  The greeter's config registers the greeter first, then tries each
  setting alone, so one this Hyprland refuses is logged and skipped.
  Hyprland logs to stdout too, so its log stays in greetd's journal after
  the greeter user's runtime directory goes.
- **Same face as the lock.** Login and lock are one QML component with two
  modes ([`lock.png`](docs/mocks/lock.png)): `shell/LockFace.qml`.
- **Light or dark, with a wallpaper.** The face has a light palette as
  well as its dark one: a pale gradient, dark text, the light accent, and
  a wallpaper lightened behind it rather than darkened. The screensaver
  face stays black.
  - **The lock** follows the shell's mode as it shows now, from the
    wallpaper record (§15).
  - **The greeter** shows the look of the user it has picked: that user's
    light and dark schedule (`schedule`, `sun` or fixed) and wallpapers,
    worked out again each minute. It switches with the user.
  - It reads them from `/var/lib/tide/look/<user>/`, since it runs as
    greetd's user, which can't read anyone's home. The user's shell keeps
    that folder current: `look.json`, the settings that decide light or
    dark and each mode's color, position and whether there's a picture,
    and the pictures copied in as `light` and `dark`, readable by all.
    It copies them again whenever the settings or the candidates change.
  - `setup` makes the folder, owned by the user (mikelward/scripts). With
    none there, the shell says so once in its log and the greeter shows its
    own dark gradient, as it does for a look it can't read.
  - What's shown before login is no more than the lock already shows, and
    the latitude and longitude for `sun` say where the machine is, which
    anyone at it knows (maintainer, 2026-11-08). With none set, the copy
    has the time zone's city's, since the greeter runs no `tide-tz`.
  - A flip from the launcher (§15) isn't copied: the greeter follows the
    schedule.
- **Hostname.** It leads with the short hostname: the first label, with a
  leading `<user>-` removed, the same rule as `i3statusdwm`. It's only a
  size above the user's name (32 px to 20), so neither dwarfs the other.
- **Local's date and time** sit below the hostname. No other zones: the
  bar's clock has them on hover, and the login and lock faces stay simple
  (maintainer, 2026-10-05).
- **What the lock has and the login face doesn't:** the notification
  count, the battery and Suspend, as the mock shows. Under the user's name
  there's nothing on either: no time it locked and no last login, which
  don't help to unlock (maintainer, 2026-10-31).
- **Greeter extras:**
  - The last user and session are preselected. The greeter remembers them
    in its own state directory, written as the session starts.
  - An "Other user" chip lists the people who can log in: `getent passwd`'s
    accounts in `login.defs`' UID range, less those whose shell refuses
    logins. It shows only when there's more than one. Picking one during a
    login cancels the last user's at greetd and starts the field over, and
    the greeter drops whatever that login still gets back (below). greetd
    answers a cancel sent during a password check only once the check
    ends, so the next login waits behind it. It's disabled only once the
    password is taken and the session is starting.
  - A list longer than the room under its chip scrolls.
  - A session chip lists the `wayland-sessions` entries, read from
    `$XDG_DATA_DIRS`:
    - a hidden entry, or one whose `TryExec` isn't installed, is left out,
      along with any entry of the same name further down;
    - a tide entry whose compositor can't run isn't there to offer or
      preselect. `install/tide-setup` takes it off: for a Hyprland too
      old (§5.3), or a tidewm that can't run. It asks `tidewm -v`, and warns
      with the last line of what that said;
    - tide comes first, then the rest by name;
    - **Shell** comes last: the user's login shell on greetd's VT, the way
      out if the desktop is broken.
  - Restart and Shut down, as on the lock: through logind, never past an
    inhibitor, and past another logged-in session, such as your own
    console login, on a second press.
  - **The pickers take keys too.** Tab and Shift+Tab move between the
    field and the chips, which show it with an accent border. On a chip,
    Enter, Space or Down opens its list, Up and Down move through it, and
    Enter or Space picks. Escape closes the list, then goes back to the
    field. Typing on a chip goes back to the field and types there.
  - The pointer starts in the middle of the focused monitor, not
    Hyprland's top left. The greeter user has no cursor theme of its own,
    so `tide-greeter` names an installed one (Adwaita, breeze_cursors or
    DMZ-White) at 24 pixels, and logs which, or that there was none.
- **The session's environment.** The greeter passes greetd
  `XDG_SESSION_TYPE`, `XDG_SESSION_DESKTOP` (the entry's file name) and
  `XDG_CURRENT_DESKTOP` (its `DesktopNames`). pam_systemd records the first
  two, and uwsm sets the third for tide anyway.
- **Keyboard.** The greeter uses the system's X11 keymap, as localed has it,
  which `setup` sets to the session's layout (US Dvorak, Compose on Caps).
  It names the layout under the password field, as the lock does.
- **Keyring.** PAM unlocks gnome-keyring with the login password, so Chrome
  and other secret users don't prompt again. This needs
  `pam_gnome_keyring` in greetd's PAM stack, which `setup --greeter` adds
  (mikelward/scripts#288) to the distro's own `greetd` file rather than
  shipping one. Any other display manager whose PAM stack unlocks the
  keyring works too: tide needs no GDM. `tide doctor` says when the
  keyring is locked (§5.4).
- **PAM messages** (faillock countdowns, fingerprint prompts) show verbatim
  under the field. greetd reports a failure only as PAM's return code
  (`pam_authenticate: AUTH_ERR`, greetd 0.10.3). So a wrong password and
  too many tries get the lock's own words, and any other code is named.
  A prompt greetd marks visible shows what's typed, as on the lock (§10).
- **Idle.** With no one there, the greeter idles as an idle lock does
  (§10), at the lock's default times:
  - after 5 min, the screensaver face;
  - after 5 min 30 s, the displays off, through the compositor: Hyprland's
    `dpms`, or tidewm's `output * power` (above);
  - any input turns them back on, and the face wakes as the lock's does.

  It has no dim, and no one's Idle settings to read. Quickshell's
  `IdleMonitor` sees the input: nothing at the greeter holds a D-Bus
  inhibit, which is what needs hypridle in a session (§10).
- **Enter during a check does nothing** (maintainer, 2026-10-05). Keys
  typed meanwhile still land in the field, and the next Enter sends them.
  Unlike the lock (§10), the greeter doesn't hold that Enter for when the
  check fails.
- **tide's own greetd client** (maintainer, 2026-10-05), in place of
  Quickshell 0.3.1's `Greetd`. That one cancels greetd's session without
  waiting for the answer, so a login started at once takes the cancel's
  answer for its own success, and greetd then refuses to start the session
  (quickshell-mirror/quickshell#1266). Instead:
  - `tide-greetd`, a small Go command, connects to greetd's socket and
    relays the greeter's requests one at a time. It reads greetd's reply to
    each before it sends the next, and hands each back with the type of
    the request it answers.
  - The greeter (`shell/lib/greetd.mjs`) counts every `create_session` and
    `cancel_session` as a new login, and drops a reply to a request sent
    for an earlier one, whatever it says.
  - A login that fails or errors is cancelled at greetd, which otherwise
    keeps it half set up and refuses the next.
    greetd 0.10 has already ended a login PAM refused, so that cancel
    fails with "unable to send message: Connection refused". The greeter
    only logs that, and still says the password was wrong.
  - `tide-greetd` failing ends the connection: the greeter says why, and
    the next login starts it again.

## 12. Screen sharing (Google Meet)

See [`share-picker.png`](docs/mocks/share-picker.png).

- **The stack.**
  - PipeWire and WirePlumber.
  - `xdg-desktop-portal`, with `-hyprland` for ScreenCast/Screenshot and
    `-gtk` for everything else, named in `tide-portals.conf`. In tidewm's
    session (§5.3) it's `-wlr` (xdpw) and `-gtk`, named in
    `tidewm-portals.conf`.
  - Chrome's native Wayland PipeWire capture; no flags needed on current
    Chrome.
- **The picker.** xdph's `screencopy:custom_picker_binary` runs
  `tide-share-picker`, a small script.
  - It reads xdph's window list, `XDPH_WINDOW_SHARING_LIST`: entries of
    `<id>[HC>]<class>[HT>]<title>[HE>]<addr>[HA>]`, the address Hyprland's
    in decimal. xdph 1.4.1 sends no list of outputs; the shell lists them
    itself.
  - It asks the running shell (`qs ipc`) to show the dialog, and waits on a
    pipe in `$XDG_RUNTIME_DIR` for the answer, since the IPC call returns
    first. After 5 min with no answer it closes the dialog and cancels.
  - It prints one line: `[SELECTION]<flags>/screen:<output>` or
    `…/window:<id>`. No `[SELECTION]` means cancel.
  - With no tide shell running, as in a plain Hyprland login with the same
    `xdph.conf`, it runs xdph's own `hyprland-share-picker` if that's
    installed, so a share still works.
  - In tidewm's session (§5.3), xdg-desktop-portal-wlr runs it as its
    chooser, `tide-share-picker --dmenu`, from conf's
    `xdg-desktop-portal-wlr/tidewm` (`chooser_type=dmenu`). xdpw 0.8 writes
    a line for each output, `Monitor: <output> <description>`, and each
    window, `Window: <title> (<identifier>)`, and takes back the line
    chosen. Its identifier is ext-foreign-toplevel-list's, which tidewm's
    tree gives each window too (`foreign_toplevel_identifier`), so the
    dialog names each by the shell's own: its app's icon, its workspace,
    and the focused one. Its thumbnail is taken once as the dialog
    opens, with `grim -T` by that identifier, as the overview's are
    (§8.7), into `$XDG_RUNTIME_DIR/tide/share-picker`; until it's there,
    or if grim can't take it, the app's icon shows (maintainer,
    2026-11-13). It
    offers only the outputs xdpw listed, none for a request for windows
    alone. xdpw's own restore tokens stand in for the reuse box.

  The dialog offers:
  - **Screens:** each output, with a live `ScreencopyView` thumbnail.
  - **Windows:** every window, current workspace first, each with a
    thumbnail.
  - **Default on an ultrawide** (2:1 or wider): the focused window, since a
    whole 3440×1440 screen arrives letterboxed and unreadable in Meet.
    Elsewhere it's the focused monitor.

  The arrow keys move through the options, Enter or a double-click shares
  the highlighted one, and Escape or Cancel says no. A list longer than the
  dialog scrolls to keep the highlighted one in view.
- **Chrome asks more than once.** Chromium opens 2–4 portal sessions for one
  share.
  - The picker still **shows the dialog for every request**, because it isn't
    told which app is asking and so can't prove that two requests belong to
    the same share. A silent reuse could hand a different app your screen.
  - Instead, a request within 10 s of the last one opens with that
    choice preselected and focused, so confirming it is one `Enter`.
  - M6 measures how many prompts a Meet share really produces before
    anything cleverer is considered.
  - xdph's `allow_token_by_default` stays off for the same reason: with it
    on, an old share silently wins and there is no way to pick a new
    source.
  - The dialog's "let this app reuse the choice" box adds the `r` flag, which
    grants a portal restore token.
  - Whether Chrome asks for persistence at all is unverified (xdph#123
    reports it re-prompting), so M6 tests it rather than relying on it.
  - The picker isn't told which app is asking, so the dialog says "Share your
    screen" rather than naming Meet.
- **Knowing that a share is live.** Hyprland's `screencast>>` event is not
  enough on its own. It fires for *any* screencopy, including `grim` and the
  shell's own thumbnails, and it doesn't name the client.
  - The **Sharing** pill is driven by PipeWire instead: an
    `xdph-streaming-*` video source with a running consumer, or on tidewm
    xdg-desktop-portal-wlr's `xdpw-stream-*`. tidewm's `capture` event is
    no better a sign than `screencast>>`: a `grim -T` screenshot sends one
    too.
  - The `screencast>>` event serves only as a prompt to re-check.
- **Knowing what is shared.** Popups are held for a screen share but not a
  window share (§9), so the shell needs the source type.
  - The picker's dialog is the shell's own, so the shell keeps each choice
    it shares, once `tide-share-picker` has the answer: one that never
    reached xdph has no stream.
  - It pairs a choice with a new stream node only when that's unambiguous:
    exactly one choice waiting and exactly one new node within 5 s. A
    second new node in those 5 s undoes a pairing, since either could be
    the choice's. New nodes that don't pair use up the waiting choices,
    so a later stream can't take one of them.
  - So a pairing holds popups for its first 5 s, until no second node
    can undo it: an unrelated stream that came first never shows them.
    A window share's popups start 5 s in.
  - Any other case (overlapping requests, Chrome's extra portal sessions,
    a node with no waiting choice) counts as a screen share, and popups
    are held while any such stream is live.
  - The Sharing pill's popover (§7.4) names each share from its settled
    pairing: the option's kind and label, such as "Window: Meet - Design
    review". One with none says it wasn't chosen in tide's picker. Stopping
    a share is the app's business, and the popover says so.
  - Each row starts with the app reading the stream, such as "Chromium ·
    Window: Meet - Design review". That's the far end of the stream's
    PipeWire link, named as the volume popover names a stream: its
    `application.name`. So a share you didn't start says who started it.
  - A stream restored from a token skips the picker, so there is no record.
    The shell then treats the share as a screen share and holds popups,
    which is the safe way to be wrong. A notification never leaks into a
    stream this way; at worst popups wait for a window share to end.
  - M6 checks whether xdph's stream node or Hyprland's `screencast>>`
    payload names the source type. If either does, it replaces the guess.
- **Mic.**
  - The bar's mic pill shows a running capture of **any** non-monitor audio
    source, not just the default. Meet may be using a USB or Bluetooth
    headset you picked in its own settings.
  - `XF86AudioMicMute` / `Super+Shift+M` toggles a **mute state**, at the
    PipeWire level, rather than muting a snapshot of sources:
    - while it's on, every non-monitor source is muted, including any that
      appears or starts being captured later. Muting before joining, or Meet
      switching to another headset mid-call, stays muted;
    - turning it off unmutes the sources it muted.

    That is a real mute that works whichever window has focus, unlike Meet's
    `Ctrl+D`. The bar's mic pill shows the state, and the OSD confirms each
    toggle.
  - Keep-awake-while-the-mic-is-live (§10) uses the same any-source check.
  - **Camera:** no indicator. Chrome opens V4L2 devices directly, not through
    PipeWire, so there is nothing reliable to watch.
- **While sharing:**
  - the bar shows the red **Sharing** pill, and popups are held as §9
    says;
  - popups, the notification center, the launcher, the picker (§8.4) and
    the share picker carry `no_screen_share`, so if one does appear, the
    stream shows black there instead of its content;
  - `no_screen_share` is Hyprland's and tidesway's (`tidewm/tidesway.conf`,
    installed to `tidesway.d/tide.conf`). tidewm has nothing like it yet
    (deferred in tidewm's `TODO.md`), so there a critical that gets
    through, the launcher or the picker shows in the stream;
  - the bar itself is shared normally, so viewers see an ordinary desktop.

## 13. Screenshots

See [`screenshot.png`](docs/mocks/screenshot.png).

tide's own keys, without the `screenshot` option (§6.8), copy to the
clipboard only: `grim -` of every output, `grim -g` of the focused window's
place, or `grim -g` of a `slurp` region. There's no file, and a
notification only when it fails. What follows is the scripts'
`screenshot`, which the option names, as `conf` does.

| Action | Key | Launcher | How |
|---|---|---|---|
| Screen | `Print` | Screenshot screen | `grim -o <focused output>` |
| Window | `Alt+Print` | Screenshot window | `grim -T <id>`, where `<id>` is Hyprland's `stableId` (from `hyprctl activewindow -j`) for the window focused before the launcher opened. This captures the window's own contents, even where a popup covers it. It needs grim ≥ 1.5 and is what hyprwm's grimblast does. If `grim -T` fails for any reason (an older grim, or a build without toplevel capture), the script falls back to `grim -g <window geometry>`, which captures whatever is on screen there; M4 checks `-T` against the pinned grim. On tidewm the launcher passes the window's place instead (§8.2). |
| Region | `Shift+Print`, `Super+Print` | Screenshot region | one `grim` capture of the output when the overlay opens, shown frozen → drag → crop that capture. After the MVP; until then, a live `slurp` selection → `grim -g` |

- **Output.** Every capture goes to the clipboard (`wl-copy`, `image/png`)
  **and** to `~/Pictures/Screenshots/YYYY-MM-DD_HH-MM-SS.png`. A notification
  follows, with a thumbnail and Open / Annotate (`satty`) / Delete.
  - A second capture in the same second gets `-2`, then `-3`, and so on.
    The script takes the shot into a hidden file beside the saved ones and
    claims each name with a hard link to it. A link is atomic and is
    refused for any name already in use, so two captures racing for a name
    can't both get it, nothing is overwritten, and a name only appears on a
    complete shot.
  - Not `noclobber`: it refuses only regular files, so an existing FIFO
    with the name would take the shot or block the script.
- **Region mode.** It freezes the screen first, so hover menus and tooltips
  can be captured. This comes after the MVP (`TODO.md`); until then
  `screenshot --region` picks a region live with `slurp`, so a hover menu
  can close before the shot.
  - The freeze is a real capture: opening the overlay takes one `grim`
    shot of the output into a temporary file, and the overlay shows that
    image. Confirming crops the same file to the region, after mapping the
    selection from the overlay's logical coordinates to the image's pixels
    through the output's scale (fractional included) and transform.
    `screenshot_test` covers the mapping at scales 1, 1.25 and 2 and on a
    rotated output. There is no second,
    live capture, so the overlay is never in the result and a menu that has
    since closed is still there.
  - Drag to select. Releasing the drag only sets the region.
  - Adjust it with the handles, then capture with `Enter`, the toolbar's
    capture button, or a double-click inside the region.
  - `Space` switches to window picking, and `Esc` cancels.
  - A timer (0/3/5 s) lives in its toolbar. Picking 3 or 5 s hides the
    overlay and shows a countdown in the OSD, which gives you time to open a
    menu or arrange windows. When it runs out, the OSD is hidden first, and
    the capture waits until a frame without it has been presented, so the
    countdown is never in the shot. Then it takes a fresh capture and
    reopens the overlay frozen on that, with your region still selected, so
    you confirm or adjust as before. `--delay=` does the same without the
    first overlay.
- **The work lives in the `screenshot` script** (scripts repo). It gains a
  Wayland path (`--screen`, `--window`, `--region`, `--output=`,
  `--geometry=`, `--delay=`) beside its X11 one, so a keybind, the launcher
  and a terminal all do the same thing. The shell only provides the frozen
  region picker and the remembered window id. grimblast (hyprwm/contrib) does
  most of this already, but the existing script, with its tests, is where
  your own behavior already lives.

## 14. Focus and attention

**Nothing takes the keyboard unless you asked for it.** A window that wants
attention is marked urgent, never focused, and the switcher's Attention tab
(`Super+A`) takes you there.
This is KWin's focus-stealing prevention at Medium, which `setup-kde` runs
because it stops background apps snatching focus mid-typing while still
letting the launcher and the popups you open take it. Decided in review of
this spec.

### 14.1 Who gets the keyboard

| When | Gets focus? |
|---|---|
| A shell surface holds the keyboard: the switcher, the name prompt, share picker, screenshot selection or lock | It keeps it. A window that opens meanwhile doesn't take it; Hyprland already does this for any layer surface with keyboard focus (checked in 0.56's source). |
| A new window from the app you're in: a dialog, a file chooser, a second window | **Yes.** You asked, and KWin's Medium allows the active app too. |
| A status popup: a window with no app ID and no title, like Chrome's own notification (§6.4) | **No**, even from the app you're in, and it isn't marked urgent. The app shows it inactive, and it opens on screen. |
| The first window of an app you launched from tide (launcher, key binding, quick action), or that app bringing forward a window it already had | **Yes**, if you haven't typed or moved focus since launching it. Otherwise a slow app would snatch focus from whatever you moved on to. |
| A window started from the focused terminal (`nautilus .` in kitty) | **Yes**, on the same terms as the launcher. The terminal's shell tells the guard which app the command started (§14.3). |
| Any other new window: a background app, an update prompt, a slow app you've moved on from | **No.** It opens in place, dimmed like any inactive window, and is marked urgent. |
| An existing window asks to be activated (xdg-activation, or `_NET_ACTIVE_WINDOW` from XWayland) | **No.** It's marked urgent, unless a launch you just made asked for it (above). |
| You click a notification | The shell focuses that window itself, because the click was yours (§9). |
| A network password or pairing prompt (§5.6) | Only when it follows your action: a Wi-Fi network you clicked in the popover (asked in place), a connection the shell brought up in the last 10 s (a VPN row), or one NetworkManager marks as user-requested within 2 s of your key press (`nmcli connection up`). Otherwise a notification offers **Enter password**, and every request NetworkManager makes on its own takes that path. |
| A polkit prompt | Only when it follows your action in the app that asks: the requesting process descends from the focused window's, and your last input went to that window within the last 2 s (a click on its "Unlock" button, or Enter on a `pkexec` line). A `sleep 30; pkexec …` left running while you're idle doesn't qualify. Otherwise a notification offers **Authenticate** and the prompt opens from it, so a password field never appears under typing meant for something else. On Hyprland a click doesn't count yet (§14.3, *Not yet pointer buttons*). |

### 14.2 Edge cases

- **Being pulled back to another workspace.** Hyprland opens a window on the
  workspace it was launched from (`initial_workspace_tracking`), and if the
  window takes focus as it opens, Hyprland switches you back there. So
  launching Chrome on `docs` and moving to `review` while it loads would
  pull you back to `docs`. With the rules above, Chrome opens on `docs`
  unfocused, and `docs` turns urgent.
- **A window opening on home** opens the name prompt only if it would take
  focus anyway (§6.5). The prompt holds the keyboard, so one from a
  background app would put a text field under your typing.
- **The launcher must get the keyboard.** Under KWin's FocusUnderMouse,
  Kickoff opened without keyboard focus, so typing didn't filter it; that is
  why `setup-kde` uses FocusFollowsMouse.
  - The tide launcher asks for *exclusive* keyboard focus, so the
    window under the pointer can't take it back while the launcher is open.
  - The same goes for the share picker, screenshot selection and lock.
  - M3 checks by typing into the launcher with the pointer resting on a
    window, then again after moving it across two.
- **When the launcher closes**, focus goes to the app you launched once its
  window appears, and back to the window you were in if you dismissed the
  launcher. On an empty workspace there's no window to go back to, and
  focus staying on nothing there isn't moving on, so the launched app
  still takes focus. Going on to another workspace, empty or not, is. That window is also "the window before the launcher" that
  screenshot-window uses (§13).
- **Focus follows the mouse**, as today (`follow_mouse 1`,
  `mouse_refocus false`). Focus changes when the pointer crosses into
  another window, not when a window moves under a resting pointer.
  - That matters here: an unfocused window that tiles in under the pointer
    mustn't get focus from a one-pixel nudge.
  - Menus and popovers stay open as the pointer moves onto or off them. Your
    Mac config had to turn focus-follows-mouse off because Amethyst
    dismissed every popover. Menus and Chrome extension popovers are
    Wayland popups, which keep their grab here.
  - M2 checks all three.
- **The pointer starts in the middle** of the focused monitor, not at
  Hyprland's top left corner.
- **The pointer never jumps** (`cursor:no_warps true`). `Super+J`,
  the switcher and a new window move focus, not the pointer. The Amethyst and
  qtile configs both turned warping off.
- **Closing a window** focuses the window under the pointer
  (`input:focus_on_close cursor`), like KWin's NextFocusPrefersMouse.
  Minimizing one does the same (§6.7).
- **A link clicked in kitty** is handed to the running Chrome, which asks
  to activate its window.
  - KWin allows that, because kitty's activation token carries a fresh
    input serial. Hyprland doesn't check tokens, so here Chrome's window is
    marked urgent and `Super+A` gets there.
  - M3 tries two fixes: an upstream patch that honors a token whose serial
    is your latest input, and, in the meantime, allowing an activation that
    arrives within a second of a key press in the focused window. That
    covers kitty's keyboard link hints, but not a click (§14.3, *Not yet
    pointer buttons*).

### 14.3 How: a focus guard in the Lua config

- Hyprland 0.56 gives the Lua config what the guard needs (checked in its
  source):
  - `window.open_early`, which fires before a new window's focus is decided;
  - `input.keyboard.key`, for when you last typed;
  - a window's `pid` and `class`;
  - the `no_initial_focus` window rule.
- **Not yet pointer buttons.** Hyprland's internal event bus has
  `input.mouse.button`, but Lua doesn't expose it. M2 adds it upstream,
  mirroring the keyboard binding (a few lines). Until then a click reads
  as no input, so:
  - a click inside the window you're already in doesn't cancel a grant,
    and a late app can still take focus after one;
  - a polkit prompt after a click in the app that asks takes the
    notification path (§14.1);
  - a link clicked in kitty can't count as your input, so Chrome's window
    is only marked (§14.2).
- **Where it lives.** `hypr/tide/focus.lua`, beside the layout, which
  tide's `hypr/hyprland.lua` loads in the tide session only. Nothing outside
  that session grants focus, so there the guard would keep every new
  window unfocused, even an app just launched from a key. It publishes
  itself as the Lua global
  `tide_focus`, and `tide launch` records a grant with
  `hyprctl eval 'tide_focus.grant("APP")'`. A window it keeps from
  focus is announced as `custom>>tide-attention>>ADDRESS`, and so is
  an activation without a grant, so the bar keeps its mark after
  Hyprland's own urgent flag goes (§14.4). The shell
  calls `tide_focus.announce_waiting()`, which announces each
  waiting window again, when it starts and after a config reload, since
  either may have lost or reset what it knew.
- **In tidewm's session** (§5.3) the guard is tidewm's own, in C, with
  the same rules (`focus_guard`, tidewm's `docs/config.md`). `tide
  launch`, `tide grant`, `tide focus` and `tide-grant` send its IPC's
  `grant`, `grant --or-recent`, `focus recent` and `grant extend` through
  `tide-msg`, in place of `hyprctl eval`. A window it holds is marked
  urgent (§14.4). It sees clicks (`GET_SEATS`' `last_input`), so a click
  cancels a grant there. What this section says of Lua, `tide_focus` and
  `custom>>` events is Hyprland's alone.
- **The attention list.** Lua can't set Hyprland's urgent flag, so the
  guard keeps its own list of waiting windows: the ones it kept from focus,
  and activations without a grant. The shell, which sees those, Hyprland's
  urgent windows and the windows notifications mark together, lists them
  all on the switcher's Attention tab, most recently marked first (§8.1).
  - It sends the guard the same order (`tide_focus.set_order`), so the
    guard's list and the tab agree; without a shell, the guard's own order
    stands.
  - Enter on a row focuses that window, switching workspace, which clears
    its mark. The others keep theirs.
  - This replaced `Super+Tab`'s cycle: a press went to the most recent
    mark, and further presses with Super held stepped through the rest,
    falling back to the window you were last in. The cycle's
    `tide_focus.focus_attention()`, `end_cycle()` and `tide-cycle`
    events are gone. With no marks, the tab says so, and there's no
    fallback to the last window.
  - The cycle is back beside the tab, simpler, as `next_attention`, a
    binding with no key by default (§6.6). Each press goes to the tab's
    top row, as Enter does, which clears its mark, so the next press goes
    to the next one. Nothing is held, and with no marks it does nothing.
    It runs the shell's `qs -c tide ipc call attention next`. Without the
    shell, `tide_focus.next_attention()` goes to the top of the guard's
    list, which is the shell's last order; in a plain Hyprland login, with
    no guard, Hyprland's urgent window; and on tidewm, the window tidewm
    marked urgent last. Focusing a window by any means takes it off the
    guard's copy of the shell's list.
- **Polkit prompts in M2.** The transitional polkit agent is a window of
  its own, and Lua can't see which process asked. So the guard applies the
  keyboard half of the §14.1 rule: a known agent's window takes focus when
  you pressed a key in the last 2 s, and otherwise waits for `Super+A`,
  marked on the bar (or, with no shell to mark it, with a Hyprland
  notification). The shell's own agent (`TIDE_POLKIT=1`, §5.2) applies
  the same half: its prompt takes the keyboard after a key press, asking
  the guard through `tide prompt-focus`, and otherwise a notification
  offers **Authenticate**. The requester half waits on Quickshell, whose
  0.3.1 agent doesn't say which process asked (TODO.md).
- **Portal dialogs in M2.** A file chooser from `xdg-desktop-portal-gtk`
  (or `-kde`, `-gnome`) is the portal's window, not the app's, and Lua
  can't see its parent. So the guard treats any portal dialog as the active
  app's: it takes focus while a window is focused, and waits otherwise.
- **The guard withholds focus up front.** Focusing a window and then handing
  focus straight back won't do: the app you're in would see a focus-out and
  close its menus and autocomplete.
- M2 prototypes one of two ways to do that:
  - A catch-all `no_initial_focus` rule, with the guard focusing the windows
    it allows. If the guard fails, windows open unfocused, so the failure
    mode is "never steals".
    - The catch: Hyprland skips a fullscreen request made as the window
      opens when the window gets no initial focus. Lua can't see that
      request in 0.56 (`m_wantsInitialFullscreen` isn't exposed), so such a
      window opens tiled until an upstream patch exposes it (TODO.md).
  - Marking disallowed windows from `window.open_early`, if Lua can set that
    state.
- **Launch records** say which app you asked for, and when. Each is a
  one-shot grant:
  - **Used by** that app's first new window, or its first activation of a
    window it already had (a single-instance app reusing a window), within
    10 s.
  - **An activation before the window maps** is left to the window's
    opening. Chrome asks to activate each new window before showing it,
    and Hyprland 0.56 reports that as urgent (`CWindow::activate`). The
    window can't take focus yet, and using the grant there would leave it
    opening unfocused and marked.
  - **A wildcard** (`tide launch --app '*'`) is used by the first
    window of any app. It's for a key bound to a wrapper script, whose app
    isn't known until its window appears. A grant naming the app is used
    before it, and the same cancel rules apply.
  - **On a named workspace** (`tide launch --workspace NAME`, from the
    name prompt: a launch from a workspace that asks, or the launcher's `Ctrl+Enter`), the
    window that uses the grant goes to that workspace, made if it's new,
    and focus follows. A canceled grant moves nothing, and the window opens
    where you are. `--workspace` also sets `TIDE_WORKSPACE` (§6.5). It
    replaces `--new-workspace`, which took the first empty numbered
    workspace on the monitor.
  - **Several classes** (`--app` repeated) make one grant, used by a
    window of any of them. The launcher grants an entry's
    `StartupWMClass`, its desktop ID (which a Wayland app's app_id usually
    is) and its program, unless that's a wrapper (`env`, `flatpak`, a
    shell). An app whose window has none of these comes up unfocused and
    marked. A terminal app's window is the terminal's, so it grants `*`.
  - **Canceled by** anything you do after launching: a key press, a mouse
    click anywhere (including inside the window you're already in), or
    focus moving to another window by any means (`Super+J`, a workspace
    switch, or the pointer crossing into another window). A passing pointer
    and a deliberate move look the same as focus changes, so both count as
    moving on. Focus returning from the closing launcher doesn't count.
  - On Hyprland, a click inside the window you're already in doesn't
    cancel yet (*Not yet pointer buttons*, above).
  - A canceled or expired grant leaves the window unfocused and marked,
    which is the safe way to be wrong.
  - Matching on the app rather than the process covers a request handed to
    a running instance (`nautilus .` with Nautilus already open) and an app
    that daemonizes.
  - `tide launch` writes one for the launcher and key bindings.
  - A notification click writes one for the sender's app (§9).
  - For the terminal, each shell in `conf` runs `tide-grant` before a
    command, in a tide session only, with the command line and the
    shell's pid.
    - It's a small Go program (`cmd/tide-grant`). Each command gets
      one grant, naming the shell's pid for process ancestry (below), and
      the app of the line's first command, if it names one.
    - The name is for an app that's already running: `firefox URL` hands
      the URL to the Firefox process that was there, whose windows and
      activations don't descend from the shell. Everything else the line
      starts is covered by the pid.
    - It finds the first command's program by parsing the line as bash with
      `mvdan.cc/sh`, past assignments, redirections, `!` and wrappers
      (`env`, `nohup` …), with variables expanded from its environment
      (`$BROWSER`). It doesn't check the name is on PATH: a function, alias
      or typo gets a grant no window uses, which is bounded like any grant.
      A builtin, a block (`if …`), or a program word that needs a command
      substitution names nothing, and the grant is the pid's alone.
    - fish and nushell lines are read as bash too, which works for the
      first word; `nautilus (pwd)` still names `nautilus`.
    - An earlier design granted every program on the line. Reading chains,
      `eval`, `env -S` and other shells' blocks the way each shell does
      kept turning up misses; ancestry covers them without parsing.
    - It costs one short process per command, about 3 ms, plus one
      `hyprctl eval` (`tide-msg` on tidewm); reading desktop entries adds
      about 4 ms over 300, and a second call when they name a class. An
      `xdg-open` or `gio open` line adds two `xdg-mime` calls, some tens of
      ms.
  - The guard resolves a program name to an app the way the launcher does,
    through desktop entries' `Exec` and `StartupWMClass`. `xdg-open` and
    `gio open` resolve through the default handler for the file's type.
    Both `tide launch` (a key binding's program) and `tide-grant` (a
    terminal command's) grant the program's name at once, then add the
    desktop ID and `StartupWMClass` of each entry whose `Exec` runs it, so
    a key press during the lookup still cancels the grant. `tide-grant`
    reads `Exec`, and a key binding's command, as it reads a terminal
    line, past wrappers, so `tide launch env VAR=x editor` grants
    `editor`. `scripts`' `runenv`, wherever it lives, is a wrapper too:
    it sets the login environment, which the session already has, so the
    program past it is looked up as it is.
  - A launcher script, a file on `PATH` starting `#!` whose text passes
    `--app=URL`, as `scripts`' `google-calendar` does, adds the class
    Chrome gives that `--app` window in its default profile (§14.4):
    `chrome-calendar.google.com__-Default`. So does a
    Chrome or Chromium command's own `--app=URL`. The first 64 KiB are
    read. Entries that
    run one program with different arguments (`libreoffice --writer`,
    `--calc`) are different apps, which a command's arguments can't
    reliably tell apart, so none of them is granted. Only application
    entries count, and only those that run the same file as the command, a
    name found on `PATH`. An entry isn't matched if it runs in a directory
    of its own (`Path`, `env --chdir`), in a terminal (`Terminal=true`), or
    with a `PATH` or environment of its own (`env PATH=…`, `env -i`): it
    may run another program. For the same reason a command run that way
    (`PATH=… editor`, `env --chdir DIR ./editor`) is granted only its
    name. Other settings count (`env APP_MODE=writer suite`, `env -u
    WAYLAND_DISPLAY app`); a command run with settings of its own
    (`APP_MODE=calc suite`) matches only an entry with the same settings.
    It finishes the lookup before the command runs, so an app that's already running can't activate its window
    ahead of it.
  - `xdg-open TARGET` or `gio open TARGET`, from a key binding or the
    terminal, grants the app that opens TARGET: the default app for its
    type in `mimeapps.list` (`xdg-mime`), by its desktop ID,
    `StartupWMClass` and program. `tide-grant` finds it, past wrappers.
    - A file's type comes from the file, a URL's from its scheme
      (`x-scheme-handler/https`). A word with a scheme is a URL, as both
      openers read it, even where a path of that spelling exists. A scheme
      with a digit (`s3:`) names nothing: xdg-open reads it as a path.
    - The app is usually running already, so in the terminal its name is
      what lets its window take focus: the shell's pid doesn't reach it.
    - From a key binding, the app's name isn't known until the lookup
      ends, so the grant goes in after it, some tens of ms after the key
      press, and a key pressed in between doesn't cancel it. In the
      terminal the opener's own grant goes in first and the app is added
      to it, as for any program's entries.
    - A `file:` URL is its local file in the one form both openers read
      as that file: `file:///PATH`, escapes undone and a query or
      fragment dropped. They differ on the rest (`FILE:`, `file:/x`,
      `file://localhost/x`), so any other form names nothing.
    - A target that can't be typed (an option, another form of `file:`
      URL, neither a file nor a URL), a glob (what it matches depends on
      the shell and its options), several targets (`gio open A
      B`, whose apps may differ), a command run with settings of its own
      (`XDG_DATA_HOME=… xdg-open URL`, which may pick another app), a
      type with no default app, a failed lookup, or a default whose entry
      is gone or names no window (a terminal app) adds nothing: a key
      binding grants `*`, the first window of any app, and the terminal
      the opener's name and pid.
    - A failed lookup and a default that names no window are reported. A
      type with no default app is too, from a key binding; in the
      terminal the opener says so itself. A message names a URL by its
      scheme alone, since any part of one may carry a secret.
- **Process ancestry** covers the terminal's commands: a script that opens
  a window, the second command on a line, or anything the shell's grant
  can't name. The preexec hook's grant names its shell's pid, and a window
  whose process is that shell (a command it `exec`'d) or descends from it
  uses it up. A launch grant names no process, so it never matches this
  way. Parents are walked in `/proc/<pid>/stat`; if `/proc` can't be read,
  there's no fallback and the window waits.
- **Opting in.** A `focus_on_activate` window rule lets a specific app's
  activations through, if one turns out to need it.

### 14.4 Urgency

Wayland has no urgency hint. The only signal is **activation**: a client asks
to be focused.

- **What raises it.**
  - Hyprland marks an unfocused window urgent on any activation request made
    with a token it issued, and emits `urgent>>ADDRESS`.
  - Quickshell exposes this as `urgent` on the toplevel and on its workspace.
  - `misc:focus_on_activate false`, Hyprland's default, which tide's
    `hypr/hyprland.lua` also sets, keeps it at marking.
  - Hyprland doesn't tell a fresh, user-initiated token from any other token
    it issued, so the setting is global: always focus, or always just mark.
- **A new window the guard kept from focus** gets the same mark. The guard
  announces it on the event socket, and the shell shows it the way it shows
  attention derived from notifications (below).
- **In tidewm's session** (§5.3), tidewm marks a window urgent itself, on
  an activation without a grant or when its guard holds it, and sends an
  `urgent` window event (tidewm's `docs/ipc.md`). It has no
  `focus_on_activate`: an activation only marks. The shell reads each
  mark as the guard's, lasting until the window is focused, and as
  `urgent>>ADDRESS`, the app naming its window (below). Marks from
  notifications stay the shell's own; nothing is sent to tidewm.
- **An unread count isn't attention.** A title's count, such as Gmail's
  "(3) Inbox", rises with every message, wanted or not. A window wants
  attention when it notifies, rings the bell or activates itself.
  tide for macOS follows the same rule. tide for Chrome marks a window
  when its title's unread count rises, on purpose: it can't see other
  sites' notifications, so the count is all it has (its SPEC §10.3).
- **Who actually asks**, checked in each project's source:

  | Client | Raises urgency on Wayland? |
  |---|---|
  | kitty (bell, with `window_alert_on_bell`) | yes: it activates with a token. conf's kitty rings the bell in the window that sent each desktop notification (`notifications.py`) |
  | Chrome/Chromium, native Wayland | **no**. Its "flash frame" is a no-op outside X11, so Meet and Chat windows won't flag new messages. It does activate on a notification click. |
  | GTK 3 urgency hint | no (a stub on Wayland). `present()` activates. |
  | GTK 4 | the urgency API was removed |
  | Firefox | no |
  | XWayland apps | only `_NET_ACTIVE_WINDOW`. The `WM_HINTS` urgency bit and `_NET_WM_STATE_DEMANDS_ATTENTION` are ignored. |

- **Attention from notifications.** Since Chrome can't flag urgency itself,
  the shell derives it. A notification names an app, not a window: the
  `desktop-entry` hint or app name, matched to window classes.
  - So it marks the app. Every workspace holding one of that app's windows
    that isn't visible turns urgent, and each of those windows is marked.
    With two Nautilus windows on different workspaces, both are.
  - Chrome `--app` windows have classes of their own:
    `chrome-HOST_PATH-PROFILE`, the URL's path with its slashes made
    underscores, so `--app=https://chat.google.com/` is
    `chrome-chat.google.com__-Default`. Chrome names a notification's site
    in the `x-kde-origin-name` hint (§9), so a Chat notification marks just
    the Chat window, and a click on it brings that window up. A shortened
    site (`google.com`) matches its subdomains' windows.
  - A site open in two profiles is two classes (`…-Default`,
    `…-Profile_1`), and Chrome doesn't say which profile sent a
    notification. So it marks both, and a click grants both: whichever
    window Chrome raises takes focus, and if neither does, the one focused
    last comes up.
  - Any app can send that hint, so a site counts only on a notification
    whose desktop entry is Chrome's or Chromium's, and only that browser's
    windows. Another app naming a host marks its own windows.
  - A notification from a site with no `--app` window open (a tab in an
    ordinary window) narrows to the browser window(s) holding a tab on
    that site when `tide-tabs` (§8.3) is connected (including a window
    whose title just changed in the connector's gather window, by
    excluding browser windows already placed without that site). Only
    when no open tab matches or `tide-tabs` isn't connected does it fall
    back to marking every ordinary window of the browser. Clicking a gone
    notification in the center focuses the most recently focused matching
    window the same way.
  - An installed web app's class is `chrome-<app id>-Default`, which names
    no site, so its notifications are treated like a tab's. Installed apps
    aren't used today.
  - If the app activates one window (`urgent>>ADDRESS`, or tidewm's
    `urgent` event), that window's own mark replaces the app-wide one,
    whether the activation comes before the notification or after: a
    notification from an app with a window already urgent marks only
    that window. A notification from kitty names no window, so conf's
    kitty rings the sending window's bell, which activates it, and only
    that kitty window is marked.
- **What you see.**
  - The workspace keeps its normal chip (lifting an empty one to the
    occupied fill) and shows each marked window's icon in a 2 px amber
    ring (§7.2). Only marked windows have icons on the bar; a click on one
    focuses that window.
  - The state clears when a marked window is focused, or when its
    notification is dismissed. Invoking one of its actions or replying
    counts, even when a resident notification stays, and so does its app
    closing it; its popup timing out doesn't.
  - `Super+A` lists every mark, most recent first, and Enter goes to one,
    switching workspace (§14.3). Each marked window is its own row, so an
    app-wide mark on two windows is two rows.
- **A muted app wants no attention** (§9, *Muted apps*). Its windows are
  never marked, by Hyprland's urgent flag, the focus guard or a
  notification, and muting one clears the marks it had.

## 15. Theme

- **One palette file** (`tide/theme/palette.json`, dark and light)
  generates:
  - the shell's QML theme singleton;
  - `~/.config/gtk-3.0/gtk.css` and `gtk-4.0/gtk.css` color overrides, on
    **adw-gtk3** / libadwaita;
  - qt6ct/qt5ct color schemes;
  - Hyprland's dim settings.

  kitty keeps its existing `*.auto.conf` light/dark themes, which follow the
  color-scheme setting on their own.
- **Automatic light and dark.** The shell owns the schedule, replacing
  `theme-daemon.sh`. `appearance.json` picks the mode:
  - **`schedule`** (the default): light from **07:00 to 19:00**, dark
    otherwise. These are the existing times, and both are settings.
  - **`sun`**: light from sunrise to sunset. The times are computed locally
    from a latitude and longitude in `appearance.local.json`, with no network
    lookup. With none set, they're the time zone's main city's, from tzdata's
    `zone1970.tab` (else `zone.tab`), which `tide-tz` reports (§7.3). That's
    usually within minutes of a typed location; a zone with no city, such as
    UTC, needs one typed.
  - **`light`** or **`dark`**: fixed.

  The schedule follows the same clock as the bar (§7.3), so a change due while the
  machine slept comes as it wakes. The journal logs each wake and each
  switch.

  The settings are `mode`, `light` and `dark` (24-hour times like
  `"07:00"`), and `latitude` and `longitude` (decimal degrees, east and
  north positive), and `city`, the name the city picker shows for them.
  Either one unset is the time zone's. A `city` names only the
  coordinates set with it. A file that sets a `latitude` or `longitude`
  and no `city` drops the shared file's. An unknown setting,
  a bad value, or `sun` with no location and no time zone city is an error
  at load (§16.1). The shell waits for `tide-tz`'s first answer, up to
  2 minutes, before calling it one: a login can be slow, and a failed
  run is tried again a minute later. Such an error, or `light` and
  `dark` the same time, puts back only light or dark, the last good or
  the default schedule: the bar's layout and position, the wallpapers
  and the borders still hold, and apply while the shell waits. Both
  times are wall
  clock times, so a daylight saving change doesn't move them. Where the sun
  doesn't rise or set that day, `sun` stays dark or light all day.

  A manual flip from the launcher or settings lasts until the next scheduled
  change, then automatic resumes:
  - In `light` or `dark` mode, which never changes on its own, a flip lasts
    until the settings change.
  - Editing the settings drops a flip, so the edit shows at once.
  - Reloading the shell keeps a flip; logging out ends it.

  A machine can use its own mode or times in `appearance.local.json`
  (§16.1). The greeter follows the schedule of the user it has picked
  (§11).

  Switching:
  - sets `org.gnome.desktop.interface color-scheme` (`prefer-dark` /
    `prefer-light`), which `xdg-desktop-portal-gtk` publishes to apps as
    `org.freedesktop.appearance color-scheme`;
  - flips `gtk-theme` between `adw-gtk3` and `adw-gtk3-dark` for GTK 3 apps;
  - selects the matching qt6ct/qt5ct color scheme;
  - changes the shell's palette in place;
  - then runs `~/.config/tide/appearance-hook`, if there is one, with no
    arguments, once the color scheme is set. It reads the scheme itself,
    and switches run one at a time, a change during one running after it,
    so the last run always sees the latest. So nothing can hold up later
    switches, a `gsettings` still running after 10 s, or a hook after 30 s,
    is stopped, and the log says so. conf's hook restyles swaync, and the
    wallpaper where the shell doesn't draw it (waybar's bar); nothing needs
    to watch for the change.

  GTK apps, kitty and the shell follow the switch live. Qt apps are the
  exception:
  - they follow it live only if their platform theme reads the portal's
    color scheme;
  - otherwise they pick it up at their next launch.

  M7 checks which of those qt6ct gives on the pinned Qt, and the spec
  promises no more than that. Few of the apps in use are Qt.

  Something else setting the color scheme is put back at once, so the
  shell's schedule is the one apps see.

  Nothing restarts.
- **One look across three toolkits.** The desktop mixes a custom-drawn shell
  (Qt underneath), GTK 4, GTK 3 and the odd Qt app. They all converge on
  libadwaita's palette, type and radii:

  | Window | How it matches |
  |---|---|
  | The shell (bar, launcher, popups, lock) | draws its own widgets from the palette, so it looks like a GTK 4 app, not a Qt one |
  | GTK 4 / libadwaita apps (Nautilus, Loupe, Papers, Calculator, pavucontrol) | native; the palette *is* theirs |
  | GTK 3 apps and the portal file chooser (blueman, nwg-displays) | adw-gtk3, libadwaita's look ported to GTK 3 |
  | Qt apps | qt6ct colors from the palette; widget shapes stay Qt's. The weak spot, so the app picks (§16.2) avoid Qt |
  | Chrome | follows the color scheme; its own tab strip and toolbar stay Chrome's |
  | kitty | its existing light and dark themes |

- **Wallpaper.** Optional light and dark images or colors, drawn by the
  shell on the background layer, and shown by the lock.
  - **A right-click on it opens Appearance** (§16), as a right-click on
    the bar opens its item's page. Other clicks do nothing, and a window
    keeps the keyboard. With no wallpaper there's nothing to click.
  - Each of `lightWallpaper` and `darkWallpaper` in `appearance.json` is a
    file's path, absolute or from `~/`, or a color as `#rrggbb`. `#rgb` is
    taken too, as `#rrggbb` with each digit doubled. Case doesn't matter.
    Anything else fails at load, naming the setting.
  - A color set for the mode is drawn on every monitor as a plain fill.
    Nothing else is tried.
  - With no color set for the mode, the shell shows the first of these it
    can read:
    - the mode's own image, `lightWallpaper` or `darkWallpaper`;
    - `$TIDE_WALLPAPER`, as `tide-shell` takes it;
    - a picture of your own at `~/.config/hypr/wallpaper-light.jpg` or
      `-dark.jpg`;
    - one at `~/.config/hypr/wallpaper.jpg`, for both.
  - With none of these, the shell draws no wallpaper.
  - `lightWallpaperPosition` and `darkWallpaperPosition` place the mode's
    image on each monitor, since the two are different pictures. One not
    set is `wallpaperPosition`'s, both modes' at once, else `fill`.
    Anything else fails at load, naming the setting.
    - `fill`, the default, covers the monitor, centered, and trims what
      doesn't fit, as swaybg's `fill` does.
    - `fill-top` covers it too, but keeps the picture's top and trims only
      the bottom. `fill-bottom` keeps the bottom and trims the top.
    - A picture wider than the monitor is trimmed equally at both sides in
      each fill. The position only chooses which edge of a tall one stays.
    - `fit` shows the whole picture, centered, scaled to fit. The bars
      beside it are the bar's background color, `Theme.barBg`.
    - `stretch` shows the whole picture across the whole monitor, scaled
      across and down apart, so it's out of its shape where the monitor's
      shape differs.
    - The shell draws it with Qt's Image: a crop, a fit or a stretch,
      aligned to the edge kept. Qt crops from the side away from its
      alignment (`QQuickImage::updatePaintNode`).
  - A directory isn't an image it can read, and one it can't decode is
    logged and passed over for the next. With none, it draws no
    wallpaper, and logs which it tried.
  - It's looked for again as the mode or the settings change, so a switch
    to dark shows the dark one at once.
  - So `tide-shell` runs no wallpaper daemon beside the Quickshell shell.
  - The lock shows the same one behind its password face, blurred and
    darkened, or lightened on the light face (§11), so the face's text
    reads on any picture. It frames a picture at the same position; a
    fit's bars show the lock's gradient. A color isn't blurred, only
    darkened or lightened as a picture is. The screensaver face stays
    black.
  - The shell records what it draws in the session's runtime directory
    (`tide-wallpaper`), and the lock follows that. So the two agree
    without the lock working out the mode or the settings itself.
    - The record is up to three lines. The first is the file's path, the
      color as `#rrggbb`, or empty for none. The second is the position.
      The third is `light` or `dark`, the shell's mode, which the lock's
      face follows.
    - A record from before positions, the first line alone, reads as
      `fill`. One from before colors reads as it did. One without the
      third line is dark.
    - A record whose position isn't one is refused as a bad path is: the
      lock logs it and shows none.
    - With no record, or none in it, the lock keeps its own gradient.
  - The greeter shows the picked user's wallpaper, light or dark by that
    user's schedule, from the copy their shell keeps for it (§11).
- **The bar's edge.** `barPosition` in `appearance.json` is `top`, the
  default, or `bottom` (§7.1). Anything else fails at load, naming the
  setting. A machine can set its own in `appearance.local.json`, which the
  Bar page writes (§16).
- **The bar's color.** `lightBarColor` and `darkBarColor` in
  `appearance.json` are the bar's background in light and dark mode, as
  `#rrggbb` or `#rgb`. Without one, it's the palette's `barBg`. The bar's
  text and icons stay the mode's, so a color must contrast with the
  mode's text by at least 7:1 (WCAG's AAA): a light color for light
  mode, a dark one for dark. Anything else fails at load, naming the
  setting. The minimized windows' tray and the overview's backdrop take
  it too.
- **The bar's layout.** `barLayout` in `appearance.json` lists the bar's
  items, `logo`, `workspaces`, `title` and `icons`, in order, each with a
  `zone` of `left`, `center` or `right` and shown or not (§7.1). Anything
  but a list of `{"id": …, "zone": …, "shown": true or false}` fails at
  load, naming the setting. An id the bar doesn't know is dropped, not an
  error. A local file's list replaces the shared one whole.
- **The bar's icons.** `barIcons` in `appearance.json` lists the status
  icons, in order, each shown or not (§7.1). Anything but a list of
  `{"id": …, "shown": true or false}` fails at load, naming the setting.
  An id the bar doesn't know is dropped, not an error. A local file's
  list replaces the shared one whole.
- **Fonts and icons:**
  - **Inter** for UI and **Ubuntu Mono** (roughly 11 pt) for code. That is
    one setting in `appearance.json`, handed to GTK (`font-name`,
    `monospace-font-name`) and Qt as well as the shell. The pairings
    compared are in [`fonts.png`](docs/mocks/fonts.png).
  - kitty keeps its current look; tide doesn't restyle it.
  - Icons: the Adwaita icon theme for apps. The shell's own glyphs are
    the icon theme's symbolic icons (`battery-level-80-symbolic`), tinted
    to the palette. The mocks draw them with Material Symbols Rounded,
    which may replace them once setup installs that font.
  - The shell and the lock name Adwaita themselves, with Quickshell's
    `//@ pragma IconTheme`. Qt picks an icon theme only for a desktop it
    knows, and `tide:Hyprland` isn't one. Without the pragma, Quickshell
    0.3.1 on Qt 6.10 loads no theme icon at all.
  - Where Adwaita has no icon for a thing, tide ships its own symbolic SVG
    in `shell/icons`, drawn to Adwaita's 16 px grid and tinted the same
    way. So far that is the system monitor's two (Adwaita 46 has neither):
    a square chip with pins on four sides for the CPU, and a module with
    contacts along one edge for memory, the shapes people already read as
    a processor and RAM; and keep awake's cup of coffee with steam, as
    tide for macOS's bar draws it.
  - The cursor theme and size are set once, in the uwsm environment, for
    every toolkit.

## 16. Settings

"Tide Settings" opens a small tide panel. It covers only what is
tide's own, and links out for the rest:

| Page | Contents |
|---|---|
| **Hardware** | |
| Displays | per-output scale and position; *advanced* opens `nwg-displays` |
| Sound | output and input devices, with the level and mute of each in use; *advanced* opens `pavucontrol` |
| Network | *advanced* opens `nm-connection-editor` |
| Bluetooth | *advanced* opens `blueman-manager` |
| Mouse | for every mouse, or one by name: speed, acceleration, scroll speed, natural scrolling, left-handed |
| Touchpad | for every touchpad, or one by name: the mouse's but acceleration, plus tap to click and off while typing |
| Keyboard | for every keyboard, or one by name: layouts and their variants, repeat delay and rate; below them, its shortcuts: the current bindings, generated from the config, where a click on one's keys records new ones |
| Power | the battery, the power profile, and what closing the lid does |
| **Windows** | |
| Layouts | where ultrawide begins, the default layout for it and for other monitors, `mfact`, master count, the width of a lone window for each aspect, and where new windows go (§6.1) |
| Workspaces | the standing workspaces, home first; the patterns that name a workspace from a window's title; and each workspace's ask-for-a-name switch, auto-started apps (`startApps`) and pinned apps (§6.5) |
| Floating | the rules that float a window by its class and title, and the floating windows no rule covers yet (§6.4) |
| Borders | which windows cast a shadow and how far, the border's width, and rounded corners (§6.2) |
| **General** | |
| Appearance | light or dark: by the clock, by sunrise and sunset, or always one; the times and the location; dimming strength; each mode's wallpaper, an image or a color, and its position, with a preview (§15) |
| Bar | where the bar runs, the top edge or the bottom, and which status icons it shows, in what order (§7.1) |
| Notifications | Do not disturb on a schedule, whether critical alerts break through, and the muted apps and sites (§9) |
| Clipboard | the history on or off, how many copies it keeps and for how many days, and Clear history (§8.4) |
| Clocks | the system's time zone; the bar's zones, their order and labels; 24-hour time; Hide a zone that's the local one (§7.3) |
| Idle | the four timings, and Sleep when plugged in, off by default (§10) |
| Start at login | the commands the session runs once as it starts |

Settings that reach the compositor are applied live, and kept in a
generated file the hand-written config includes, so that config stays
hand-written (§16.1).

**The panel.**

- **It opens like the launcher:** centered on the focused monitor over a
  dimmed backdrop, from the launcher's Tide Settings action or
  `qs -c tide ipc call settings toggle`. A page's own action in the
  launcher, or `qs -c tide ipc call settings openPage mouse`, opens it on
  that page, or moves an open one there. Over IPC, `open` and `close` do
  what they say, and `shownPage` names the page showing.
- Escape or a click on the backdrop closes it.
- The pages run down its side in this table's order, under its groups'
  headings: Hardware, Windows and General (the maintainer's grouping,
  2026-11-01).
  - Hardware is the machine and what's plugged into it, Windows is how
    windows are placed, and General is the rest.
  - A heading can't be chosen. Up and Down change the page, passing over
    the headings, and stop at the first and last pages.
  - The groups and each page's group are data in `settings.mjs`, so a new
    page names its group. Floating's joins Windows, after Workspaces.
  - The card is tall enough for every page and heading, and stays that
    tall while a search drops some.
- A page's link out sits at its foot, and Enter opens it. A page with
  nothing of its own yet is only that link, with a line saying what the
  bar already does.
- **Search:** a field tops the sidebar, saying *Search settings*. It has
  the keyboard as the panel opens, and starts empty each time, from
  `openPage` too.
  - The sidebar keeps the pages the query finds, under their headings. A
    heading left with no page hides.
  - A page is found by its label and keywords, and its sections' (so
    *shortcuts* finds Keyboard). Each word typed must start a word of
    them, in any order. `settingssearch.mjs` matches, the same file tide
    for macOS and tide for Chrome use, so a query finds the same pages on
    each.
  - If the page showing is dropped, the first page kept shows. A page
    found only by a section opens scrolled to it.
  - Up and Down move among the kept pages. A click on a page keeps the
    keyboard in the field.
  - Escape empties the field, then closes the panel.
  - Enter opens the page's app only with the field empty: mid-search it
    would run an app the query never named.
  - Finding nothing, the sidebar says *No settings match*, and the page
    showing stays. Emptying the field shows every page, and the page
    showing stays.

**The pages,** in the table's order. What §16.1 says of every page, how
a change is kept, checked and applied, isn't said again here; a page names
only where it differs. Each page's IPC calls are `qs -c tide ipc call
settings NAME ARGS...`; most answer why not, or an empty string.

- **Displays** sets each monitor's scale and where it goes beside the
  others, in `outputs.json` and `outputs.local.json`.
  - A monitor is named by its description as `hyprctl monitors` gives it,
    not its port, so its settings follow it from port to port.
  - The page lists the monitors `hyprctl monitors all -j` gives, a closed
    lid's panel included, then any with settings that isn't connected. It
    lists them again as it shows and once a change applies, so a scale
    Reset hands back to Hyprland shows as Hyprland's. On tidewm (§5.3) the
    list is `GET_OUTPUTS`', each described from its make, model and
    serial as Hyprland describes it, so a monitor's settings are the same
    under either.
  - − and + step a scale a quarter, from 0.5 to 3. Hyprland may round it to
    one that divides the screen evenly; a scale between quarters goes to
    the nearest one that way first. A scale set past either end by hand
    stays put on a press that would move it back across.
  - ‹ and › step its place: automatic, to the right, to the left, above or
    below the others. An exact position is nwg-displays' (*advanced*). On
    tidewm it runs as on sway, saving to `~/.config/sway/outputs`, which
    tide's tidewm config (`tidewm/tide.conf`) and conf's include after
    tide's own outputs file.
  - Reset clears what `outputs.local.json` sets for a monitor. It shows
    only when there's something there to clear. A setting in
    `outputs.json` still applies.
  - It writes `tide-outputs.lua` (§16.1), each monitor as `desc:` and its
    description. tide's Hyprland config applies each with `hl.monitor`,
    leaves a closed lid's panel off, and lets `hyprland.local.lua` win for
    a monitor it sets. Hyprland 0.56 leaves a monitor whose rule hasn't
    changed alone, so applying the file at start costs nothing.
  - The width of a lone window isn't per monitor here: the Layouts page
    sets it by aspect.
  - Over IPC, `setDisplay DESCRIPTION scale SCALE` and `setDisplay
    DESCRIPTION position PLACE` set one. A scale of `auto` clears this
    machine's, leaving `outputs.json`'s or else Hyprland's own. A place is
    `auto`, `auto-right`, `auto-left`, `auto-up` or `auto-down`.
    `resetDisplay DESCRIPTION` does what Reset does.

- **Sound** lists the output and input devices as the volume popover does
  (§7.4), with the level and mute of the one in use of each. A click on a
  device makes it the one in use, through Quickshell's PipeWire module;
  tide keeps no file of its own for it. Over IPC: none.

- **Network** and **Bluetooth** are each only a line and their link out:
  Wi-Fi and VPNs, and connecting a paired device, are in the bar's menus
  (§7.4). Over IPC: none.

- **Mouse, Touchpad and Keyboard** set input devices, in `input.json` and
  `input.local.json`.
  - They write `tide-input.lua` (§16.1), a table in Hyprland's option
    names. tide's Hyprland config applies the touchpad's `input.touchpad`
    options itself, then `apply-input.sh` gives each mouse the mouse
    settings and each touchpad its own, one device at a time
    (`hl.device`). So a left-handed mouse and a right-handed touchpad can
    each have their own speed.
  - It applies the keyboard's options itself. Then `apply-input.sh` gives
    each keyboard them, or its own.
  - **What isn't set shows tide's own default:** a US layout, right-handed,
    and Hyprland's scrolling, as anyone gets them. Shared choices go in
    `input.json`, as conf's do, so the page shows them as set; the pages
    write `input.local.json`.
  - A Mouse, Touchpad or Keyboard page sets every device of its kind, or
    one by name. ‹ and › step through the ones connected and the ones with
    settings of their own of that kind, and Reset clears them.
  - One device's settings apply over its kind's. They go in the file's
    `devices` table, keyed by the name `hyprctl devices` gives it, and
    the config applies them with `hl.device`, so two mice can differ.
  - One name can be a mouse and a keyboard both, as a wireless receiver
    is. It can have a mouse's settings and a keyboard's, since none share a
    name, and Reset on one page leaves the other's.
  - The shell lists the mice, touchpads and keyboards with `hyprctl
    devices -j` as it starts and as any of the pages shows. Every
    keyboard Hyprland lists is one, power buttons included.
  - A touchpad is one whose name says touchpad, trackpad or synaptics, or
    Apple's `bcm5974`. Every other pointer is a mouse, except the rest of
    a laptop's built-in pointing, which counts as a touchpad too:
    - A pointing stick, such as `tpps/2-elan-trackpoint`. A ThinkPad's
      buttons above the touchpad are its, so as a mouse they'd be
      left-handed.
    - Anything named by an ACPI ID, such as
      `elan1200:00-04f3:309f-touchpad`. That's an I2C device in the laptop:
      its touchpad, and the touchpad's extra `-mouse` node.
  - `apply-input.sh` decides the same way, from the name alone, so a
    device's settings of its own are a touchpad's whether or not it's
    plugged in. udev's `ID_INPUT_POINTINGSTICK` would find the stick, but
    it calls the `-mouse` node a mouse.
  - On tidewm (§5.3) the config's `input type:pointer` lines are every
    mouse's, and `type:touchpad`'s every touchpad's; conf's tidewm config
    makes mice left-handed there. tidewm's pointer is anything that can't
    tap, so a pointing stick or a `-mouse` node would take the mice's.
    `apply-input.sh` writes `~/.config/tidewm/tide-devices.conf` instead:
    an `input` block for each of those, by the name Hyprland gives it, with
    the handedness, natural scrolling, speed and wheel speed `GET_INPUTS`
    gives the first touchpad, else libinput's defaults; and
    `HYPR_MOUSE_SCROLL_FACTOR` as `type:pointer`'s `scroll_factor`. It
    sorts before `tide-input.conf`, so the pages' settings win, and tidewm
    reloads only when it changes. `watch-input.sh` runs it again on
    tidewm's `input` event: when a device is added or removed, as the
    touchpad it copies may be, and when a reload sets every device's
    settings, so a change to the touchpad's reaches the stick.
  - Hyprland 0.56.2 leaves a keyboard whose options haven't changed alone
    (`applyConfigToKeyboard`). So applying the settings again doesn't put
    a keyboard back on its first layout.
  - Only what's set reaches Hyprland. The rest stays as the Hyprland
    config has it, yours or tide's (§6.8), and the pages show those values
    until they're changed.
  - The pointer's **speed** is a slider from −1 to 1, a mouse's and a
    touchpad's alike. A mouse's **acceleration** is an On and Off switch,
    and while it's on, an **Amount** slider below it, from 0.05 to 4. Each
    slider moves in steps of 0.05, as tide for macOS's do (its §15), and
    is set when it's let go, or a step at a time with the arrow keys, so
    the files aren't written at every step of a drag. Other settings keep
    − and +.
  - A mouse's **acceleration** is stored as that amount, 0 for Off. 1 is
    libinput's adaptive curve, which tide's config sets and which On
    turns back on; 0, Off, is libinput's `flat` profile, the same gain at
    every speed, with the speed as sensitivity; 2 doubles how fast a fast
    move speeds up, and how far. Off and back On gives 1, not the amount
    before.
    - Hyprland takes it as a curve, `accel_profile = "custom <step>
      <points>"` (Hyprland's `CInputManager::setPointerConfigs`): the
      speed out at each step of speed in, which libinput joins with
      straight lines and carries on past the last point at its slope
      (`filter-custom.c`).
    - The curve is libinput's adaptive one for a mouse
      (`filter-mouse.c`), with the rise and the cap above factor 1 times
      the amount. It's factor 1 from 0.07 units a ms to a threshold, then
      a straight rise to a cap; the speed sets all three, as libinput
      does. Below 1, libinput's slowest speeds slow every move; that's
      kept whatever the amount.
    - 41 points 0.05 units a ms apart, to 2: past the cap at any speed,
      and within libinput's 64.
    - A curve ignores sensitivity, so the speed is built into it. A mouse
      with its own speed, or its own acceleration, gets its own curve.
      With no acceleration set, the speed is sensitivity on the config's
      adaptive curve, as before.
    - libinput's adaptive curve works in units normalized to 1000 dpi
      and a curve in the device's own. They match for a mouse libinput
      doesn't know the dpi of, which is most.
    - Touchpads accelerate by a different libinput curve, so they don't
      get one yet.
  - A keyboard layout and its variant are typed, as XKB's names (`us`, or
    `us,de` for two; `dvorak`, or none), and set with Enter. There's one
    variant, or one for each layout, a keyboard's own paired with every
    keyboard's where it sets only one. Anything else is refused
    (§16.1).
  - `Super+Alt+Space` moves every keyboard to the layout after the main
    keyboard's (§6.6), on the lock screen too. Setting one layout on all
    of them keeps them in step. Hyprland 0.57.1's own `switchxkblayout all
    next` moves each on from its own layout, so a keyboard plugged in after
    a switch would stay out of step.
  - Hyprland 0.56.2's Lua has no dispatcher or query for layouts, so
    tide's `next-layout.sh` (§6.8) reads `hyprctl devices -j` and runs
    `hyprctl switchxkblayout all` with the layout's index. A click on the
    bar's layout label (§7.4) does the same from the shell: it reads the
    main keyboard afresh first, since Hyprland can make another keyboard
    main with no event, and switches once that answer is in.
  - On tidewm (§5.3), the label, and the lock's and the greeter's layout names, read
    the first keyboard tidewm's `GET_INPUTS` lists, again on each of its
    input events, and the click switches with tidewm's `input
    type:keyboard xkb_switch_layout N`, as `tidewm/tide.conf`'s key does
    with `next`.
  - `Super+Space` would be GNOME's key, but it's the launcher.
  - `hyprland.local.lua` still wins, for a single device or an input
    option it sets.
  - Over IPC, `setInput SECTION KEY VALUE` sets one of a page's settings
    (`setInput mouse leftHanded false`), `setDevice NAME KEY VALUE` one
    device's own, and `clearDevice NAME` clears all of a device's own, as
    Reset on each of its pages would.

- **Keyboard's shortcuts** list the bindings Hyprland has now, from
  `hyprctl binds -j`, as the shell starts and again as the Keyboard page
  shows, below its settings under a Shortcuts heading. On tidewm (§5.3)
  they're its config file's, from its own `GET_BINDINGS`, through
  `tide-msg --type get_bindings`. Each says what it does by its
  `--desc`, which tide's `tidewm/tide.conf` gives every binding in
  Hyprland's words (maintainer, 2026-11-13); a line without one shows its
  command, and a named one its name.
  - They were a Keys page of their own. Keyboard has them now, as macOS's
    Keyboard settings have its shortcuts.
  - `openPage keys`, and the launcher's Keyboard shortcuts, open Keyboard
    scrolled to them; `shownPage` says `keyboard`.
  - That needs Hyprland 0.56.2 or later; tide pins 0.57.1. 0.56.0 gives
    each value one field late from `has_description` on, so its JSON
    doesn't parse, and the page says so.
  - A Lua binding's dispatcher says nothing of what it does: `__lua` on
    0.56.2, and on 0.57.1 `HL.Dispatcher(NAME)` or `function: ADDRESS`,
    with a registry number as its argument. So what one does is only its
    `description`, which tide's Hyprland config gives in `hl.bind`'s
    options. One without says so.
  - Each shows its keys as they're printed on the keyboard (`Super+\`,
    `Super+PgUp`), in the config's order, with its submap if it has one.
  - A binding turned off with `set_enabled(false)` still shows. 0.57.1's
    listing includes it and says nothing of it, and tide's config turns
    none off.
  - A Lua binding by keycode (`SUPER + code:28`) shows its code. 0.56.2's
    listing gave neither its key nor its code, so there it shows only that
    it is one.
  - On Hyprland, tide's config names most bindings, and those come first
    and can change. It lists each one's name, what it does, its default
    keys and its keys now in `tide-keys.json`, in its instance's runtime
    directory. The rest, which can't change, follow: the mouse, the media
    and brightness keys, `Super+0…9`, the Super tap, a pinned window's app
    keys, and Esc in the `tide-keys` submap (below). tide has no resize
    submap. With a config from before named bindings, the whole list stays
    read-only.
  - On tidewm, `tidewm/tide.conf` names them with `bindsym --name`, by the
    same names,
    and tidewm's `GET_NAMED_BINDINGS`, through `tide-msg --type
    get_named_bindings`, lists each one's default keys and its keys now.
    The page says what each does by its name (`next_keyboard_layout` is
    "Next keyboard layout"). A mode's named bindings, and the mouse's,
    stay fixed. With a tidewm from before named bindings, the list stays
    read-only.
  - A click on a binding's keys records new ones. The page puts Hyprland
    in tide's `tide-keys` submap, or tidewm in its `tide-keys` mode,
    where no binding but Esc takes a key,
    so the keys pressed reach the page, not the bindings. The next key
    pressed with Super, Ctrl or Alt replaces the binding's keys; a
    function key, Print and Pause need none. Esc, a second click, leaving
    the page or 15 seconds with no key all stop it, and give the keys back.
  - Keys another binding has are asked about: Swap gives that one this
    one's old keys, and Cancel changes nothing. Keys that can't change
    can't be given, and the page says whose they are.
  - Off takes a binding's keys away; Reset, shown once a binding's keys
    aren't its preset's, gives them back.
  - Quit, the terminal and the launcher always keep a key (maintainer,
    2026-11-10), so a session can always be fixed from and left. Off
    refuses them, as does a swap that would leave one with none: "Terminal
    needs a shortcut". A file edited by hand to turn one off is read as
    leaving it alone, and the config keeps its defaults, saying so.
  - Start from sets every key to another tiling window manager's defaults:
    tide's own, dwm, i3, sway, xmonad or bspwm (`shell/lib/keymaps.mjs`).
    Each maps that window manager's default keys onto the binding that does
    the same here, with Super as the modifier, as dwm's and xmonad's Alt
    would take keys apps use. A binding it doesn't name keeps tide's keys,
    unless it gives them to another, when it's off and shows Off.
    What only the other one does (i3's split direction, dwm's tags) is left
    out, and `Super+0…9` stay the workspaces, as in all of them. With keys
    of your own, the page asks first, as they go.
  - Your keys are in `keys.json` and `keys.local.json` (§16.1), as
    `{ "preset": "dwm", "keys": { "terminal": ["SUPER + D"], "lock": [] } }`:
    the preset, and a binding's keys in place of the preset's, an empty
    list for off. A binding back at its preset's keys leaves the file.
  - The shell writes them to `tide-keys.lua` (§16.1), the preset's with
    yours over them, and lists the bindings again once they're bound. With
    no keys of yours and no file, it writes nothing, so an older config is
    left alone.
  - On tidewm, they're written to `~/.config/tidewm/tide-keys.conf`, a
    `rebind NAME KEYS...` line each, `rebind NAME none` for off, which
    `tidewm/tide.conf` includes last (§16.1). Keys are kept as Hyprland
    writes them, so the same files serve both; a key tidewm can't bind, as
    a keycode, is left out and logged. tidewm skips a name its config
    doesn't have. The file is written only once tidewm has answered
    `GET_NAMED_BINDINGS`, as a tidewm from before named bindings would
    reject its config over a `rebind` line.
  - Keys are recorded by what the keyboard layout says the key is, as
    Hyprland binds them. With Shift, Qt reports the shifted symbol, which
    is turned back into its key on a US layout's symbols (`!` is `1`).
  - Over IPC, only `openPage keys`: no call changes a binding.

- **Power** shows the battery and any peripheral batteries, and sets the
  power profile, the profile to switch to on AC power and on battery, and
  what closing the lid does.
  - The system battery's charge and time left, and any battery-reporting
    peripherals, are UPower's, as the bar's battery popover shows them
    (§7.4).
  - The power profiles are power-profiles-daemon's, chosen as in that
    popover; it keeps the choice for the whole machine. As the page shows,
    the shell lists the system bus's names (`busctl --system list
    --acquired --activatable`). Without `net.hadess.PowerProfiles` or
    `org.freedesktop.UPower.PowerProfiles` among them, running or
    activatable, the page says power-profiles-daemon isn't there and
    offers none.
  - **On AC power** and **On battery** switch the power profile as the
    power source changes (maintainer, 2026-11-16): Leave it, Power saver,
    Balanced or Performance. They're `onAC` and `onBattery` in
    `power.json` and `power.local.json`, as power-profiles-daemon names
    them (`power-saver`, `balanced`, `performance`), or `""` for Leave
    it, the default. `conf` ships `performance` on AC and `balanced` on
    battery. ‹ and › step through them; the rows show only where
    power-profiles-daemon is.
  - The shell asks for the profile as it starts, as UPower's `OnBattery`
    changes and as either file does (`PowerFollow.qml`), and logs each
    switch. At start it asks again once Quickshell has read the daemon's
    profile, as until then Quickshell reports Balanced and no Performance. Leave it asks for nothing, so a profile chosen by hand stays
    until the next change. Performance where the machine has none is
    Balanced, as power-profiles-daemon offers Performance only where the
    platform does.
  - It reads the files itself, so it runs on Plasma too (`kde.qml`), where
    the page doesn't and PowerDevil's own per-source profile stays unset.
    tide for macOS gives the same settings to `pmset` (its SPEC.md); tide
    for Chrome has no way to set a power profile, so they're missing there.
  - **Closing the lid** with no other monitor suspends, locks or does
    nothing: `lidClose` in `power.json` and `power.local.json`, `suspend`
    by default. ‹ and › step through them.
  - Suspend is logind's own (`HandleLidSwitch=suspend`), so it needs nothing
    from tide. For Lock and Do nothing, the shell starts
    `tide-lid-inhibit.service`, which holds logind's `handle-lid-switch`
    inhibitor (`systemd-inhibit --mode=block`), so logind leaves the lid
    alone. For Suspend it stops it. It's `PartOf=graphical-session.target`,
    so it goes at logout.
  - The unit counts as started only once logind has granted the inhibitor:
    `systemd-inhibit` runs its command only then, and that command is
    `systemd-notify --ready --exec`, which then becomes the `sleep` that
    keeps it (`Type=notify`; `--exec` needs systemd 254). A refusal exits
    before it, so `systemctl start` fails, and the shell reports it and
    tries again, rather than taking a lid logind still suspends on for
    held.
  - The shell writes the choice to `~/.config/hypr/tide-power.lua`. tide's
    Hyprland config reads it as the lid closes, so it needs no reload. With
    no other monitor, Lock runs `loginctl lock-session`, and Do nothing
    leaves the panel as it is. With another monitor, the lid turns the
    panel off, as it always has, whichever is chosen.
  - In tidewm's session (§5.3), `tidewm/tide.conf` runs `tide lid-closed`
    as the lid closes, and `tide lid-opened` as it opens, even locked. Each
    finds the laptop's panel as `hyprland.lua` does: `$HYPR_INTERNAL_OUTPUT`,
    or the first output named `eDP`, `LVDS` or `DSI`. With another monitor
    on, `lid-closed` turns the panel off, and tidewm moves its windows to
    the others. With none, it reads the same file, and Lock locks, as
    `tide lock` does. If it can't tell whether another monitor is on, it
    locks for Lock. `lid-opened` turns the panel back on if it's off.
  - **A lid already shut** (maintainer, 2026-11-16). At a login with the
    lid shut, libinput says so as the session starts
    (`fallback_interface_sync_initial_state`), usually before any other
    monitor has connected, so the lid's handler finds none and leaves the
    panel on. A shut laptop docked later is the same. So a monitor coming
    on while the lid is shut turns the panel off, as closing the lid would
    have; it never locks.
    - On Hyprland, `hyprland.lua` keeps the lid's last switch event, and
      its `monitor.added` handler turns the panel off. A shut lid is noted
      in `tide-lid-closed` beside `tide-lid`, so a config reload still
      knows it.
    - On tidewm and tidesway, the shell runs `tide lid-docked` as it starts
      and as the number of monitors changes. It asks logind's `LidClosed`
      (`busctl`) and, with the lid shut and another monitor on, turns the
      panel off, as `lid-closed` does.
    - Opening the lid turns the panel back on, as before.
  - The shell puts the unit right as it starts, too, since the unit
    outlives a shell that died with it the other way. A `systemctl` that
    fails is retried as a file is (§16.1).
  - polkit lets an active local session take the inhibitor
    (`org.freedesktop.login1.inhibit-handle-lid-switch`, `allow_active`).
    The unit runs in the user's manager, outside the session, as GNOME's
    power daemon does; whether polkit grants it there is for a live session
    to check (TODO.md).
  - Over IPC, `setPower lidClose suspend`, `lock` or `nothing` sets it.
  - **Cost and reliability:** nothing to pay. `systemd-inhibit` and
    `busctl` ship with systemd; power-profiles-daemon is optional, and
    without it the page says so. The busctl listing runs only as the page
    shows.

- **Layouts** sets §6's: where ultrawide begins, the layout a new
  workspace starts in on an ultrawide and on any other monitor, each
  layout's `mfact` and master count, and the width of a lone window for
  each aspect.
  - They're in `layouts.json` and `layouts.local.json`, in `setup()`'s
    names camelCased (`ultrawideAspect`, `defaultMode`, `modes`,
    `single`). The files call a layout a mode. The shell writes what's
    set to `~/.config/hypr/tide-layouts.lua` and runs `hyprctl eval
    'tide_layout.reload()'`, and the layout reads the file again.
  - A change reaches every workspace. Each keeps its layout, takes the new
    `mfact` and master count, and loses any it was given with the keys.
    The active one is laid out at once, and the rest as they're shown.
  - Since a reload resets those, the shell applies the file as it starts
    only when it would change, unlike the other pages (§16.1): the layout
    read it as the config loaded.
  - − and + step to the next mark. A value set by hand between marks goes
    to the nearest one that way first, and one past an end stays put on a
    press that would move it back across.
  - The bar's guess at a workspace's layout before its first announcement
    follows the settings too.
  - ‹ and › step through where a new window goes (§6.1): the end of the
    stack, its top, after the focused window, or in as the master. It's
    `newWindow` in the files, and takes effect from the next new window.
  - Over IPC, `setLayout PATH VALUE` sets one by its path in the files:
    `setLayout modes.tile.mfact 0.6`, a layout for `defaultMode.normal` or
    `defaultMode.ultrawide`, or `end`, `top`, `next` or `master` for
    `newWindow`.

- **Workspaces** sets §6.5's, in `workspaces.json` and
  `workspaces.local.json`.
  - `standing` is the list of standing workspaces, the first being home.
    It's `in`, `re`, `oc` and `me` by default. An empty one, or one that
    names a workspace twice, is an error at load naming it.
  - `inApps` is the legacy list of apps that live on home: kept as a
    fallback for home when home's `workspaceSettings` entry doesn't set
    `startApps` (excluding any app another workspace's `startApps`
    claims).
  - `namePatterns` is the list of title patterns, tried in order.
  - `muted` is the list of muted apps and sites (§9, *Muted apps*): app
    IDs, or `site:HOST`, empty by default. A bad entry is an error at load
    naming it, and the rest of the list still applies, unlike the other
    settings here. tide for macOS reads the same key.
  - `workspaceSettings` is each workspace's `askForName`, `startApps` and
    `pinnedApps` (§6.5). With neither file setting it, no workspace asks
    for a name, starts apps (except home's legacy `inApps`) or pins apps.
    `conf`'s shared file turns on `in`'s `askForName` and pins mail, chat
    and calendar there.
  - The lists are lists, so a `.local` file's replaces the shared one whole
    (§16.1). So does a `.local` file's `workspaceSettings`, an object, so a
    machine's is exactly what it says.
  - A pattern that doesn't compile or has no capture group is refused
    (§16.1).
  - The page lists `standing` and `namePatterns`, as the files in effect
    have them; `muted` is on the Notifications page.
  - Below them, each standing workspace (and any extra workspace in
    `workspaceSettings`) has a section of its own, home's marked: a "New
    windows ask for a workspace" switch (`askForName`), its auto-started
    apps ("Start here", `startApps`), and its pinned apps (`pinnedApps`),
    each a list with a bin per entry and a field that asks for a program
    or web address, such as `gmail`.
    - The first change copies the `workspaceSettings` in effect into the
      `.local` file, as a list's first change does, so changing one
      workspace leaves the others as they were.
  - Each entry has a bin that takes it out, and the standing workspaces and
    the patterns, whose order counts, have arrows that move one. The first
    standing workspace is marked as home, so moving another first makes it
    home.
  - An entry typed at a list's foot is added with Enter. One listed already,
    ignoring case, or one the files wouldn't take is refused, and the page
    says why: a name with quotes, a pattern that doesn't compile or has no
    capture group, or a `startApps` entry already on another workspace. So
    is taking out the last standing workspace.
  - It writes `tide-workspaces.lua` (§16.1), whose home and `workspace_apps`
    rules tide's Hyprland config applies.
  - Over IPC, `addWorkspaceItem KEY ITEM`, `moveWorkspaceItem KEY ITEM
    STEP` and `removeWorkspaceItem KEY ITEM` do what the page does, and so
    do `setWorkspaceAskForName NAME true|false`, `addStartApp NAME ITEM`,
    `removeStartApp NAME ITEM`, `addPinnedApp NAME ITEM` and
    `removePinnedApp NAME ITEM`.

- **Floating** lists the rules that float a window (§6.4), in
  `floating.json` and `floating.local.json` (`rules`).
  - A rule is `{"class": "org.gnome.Calculator"}`, with an optional
    `title`. The class is the window's, ignoring case, as text, not a
    pattern. The title is a regular expression found anywhere in the title.
  - `conf` installs no `floating.json`, so a machine's rules are its own,
    in `floating.local.json`. A list replaces the shared one whole (§16.1).
  - A rule with no class, a key other than these two, a title that
    doesn't compile, or one listed already is refused, naming `rules` and
    the entry (§16.1). So is a list of more than 64.
  - A title pattern runs in two engines: JavaScript's on the page, with
    the `u` flag, and RE2's in Hyprland. The shell translates it once into
    each one's spelling of the same meaning, writes RE2's to the file, and
    matches with JavaScript's.
  - `\w` is Unicode's letters, marks and numbers, and `_`. `\d` is its
    decimal digits, so `٣` is one and `²` isn't. `\s` is JavaScript's
    whitespace, the no-break and wide spaces and the BOM included. Their
    capitals are the rest.
    - RE2 spells them `\p{L}\p{M}\p{N}_` and `\p{Nd}`. Qt's JavaScript
      parses `\p{…}` but has no tables for it (Qt 6.10's
      `stubs/yarr/YarrUnicodeProperties.cpp`), so the shell lists them as
      ranges in `shell/lib/unicode.mjs`.
    - Those ranges come from Unicode 16.0.0's `UnicodeData.txt`, pinned by
      its SHA-256 (`make unicode UNICODE_DATA=…`), so every host makes the
      same module. The tests check the module, not the host's tables.
    - RE2 has its own Unicode version, so the two can differ on
      characters added since the older one.
  - `\b` and `\B` are an ASCII word boundary in both, unlike `\w`. So in
    `café`, `caf\b` matches, since `é` isn't an ASCII word character, and
    `café\b` doesn't. `^caf\w$` matches it.
  - `.` is anything but a newline in both. JavaScript's would also stop
    at `\r` and the line separators, so it's written `[^\n]`.
  - Also taken: literals, `^`, `$`, `|`, groups and `(?:…)`, the repeats
    and their lazy forms with counts up to 1,000 (RE2's limit), and
    classes. So are the syntax characters' escapes, `\n \t \r \f \v`
    and `\xHH`.
  - Anything else is refused, naming it. That covers a lookaround, a named
    group, a backreference, `[:alpha:]`, `\W` inside a class, and an
    escape the `u` flag refuses, such as `\q` or `\!`.
  - So is a class range from or to `\w`, `\d` or `\s`, such as `[\w-.]`
    or `[+-\d]`, which the `u` flag refuses too. Spelled out, RE2 would
    refuse it or read it as another range. `\-` is a hyphen anywhere in a
    class, and so is `-` first or last: `[\w.-]`.
  - It writes the rules to `tide-floating.lua` (§16.1).
  - Each rule is Hyprland's whole-text match: the class as `(?i)` and the
    class quoted, the title as `[^\n]*(?:PATTERN)[^\n]*`, or `.*` for
    none.
  - tide's Hyprland config makes a window rule for each, `float = true`,
    named `tide-float-N`. Hyprland 0.56.2 can't drop a rule. Adding one by a
    name it has merges into that one (`hlWindowRule`): each match given
    replaces the old, a match not given stays, and each effect is added
    again. So it gives both matches every time and `float` only the first
    time, and turns off the names a shorter list no longer needs.
  - A new rule applies to every matching window, the ones already open
    included. That's the design, chosen over rules for new windows only.
  - Hyprland floats a window by a rule only as it opens: `float` is a
    static effect. So once a change applies, the shell floats the tiled
    windows open now that the new rules cover and nothing covered before,
    with `hl.dsp.window.float({ action = "enable" })`.
    - "Before" counts the config's own dialog rules as well as the old list.
      A window tiled by hand under any rule stays tiled, so a broader rule
      doesn't re-float a tiled Save As.
    - Windows on every workspace and monitor are floated, minimized ones
      included.
    - A fullscreen or maximized window is left as it is, as is a pinned
      one, which floats already.
    - A list only reordered, the same rules applied again, or a rule taken
      out floats nothing. Taking one out tiles nothing either.
  - The shell records the rules it last swept in
    `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/tide-floating-swept.json`.
    A shell that restarts after applying a change, but before sweeping it,
    sweeps from the record. A new Hyprland, at the next login, has no
    record: every window then met the rules in effect as it opened.
  - The page shows the rules, with arrows that move one and a bin that
    takes it out. A class and a title typed at the foot are added with
    Enter. A change names a rule by its place, class and title (§16.1).
  - *Floating now* lists every floating window no rule covers, one each:
    `floating` and `class` from Hyprland's client list, the title
    from Quickshell's toplevel, which follows `windowtitlev2` as the
    client list Quickshell keeps doesn't. Applying a rule and Super+Alt+F
    read a window the same way.
    The config's own dialog rules count. A window with no class can't be
    named, so it isn't listed.
  - *Also floating* lists every other floating window, one each: those a
    rule covers already, the config's dialog rules among them, so a portal's
    file chooser or an app's own Open dialog is there. Each says whose
    rule floats it, *Built in* or *Your rule*.
    - *Details* fills the fields as *Always float* does, and opens *More
      about this window*. That shows a window's class and title, and what
      else the compositor says of it, to look up or copy: a dialog that
      misbehaves can be named in a bug report, or matched by a rule.
  - *Always float* adds nothing yet. It fills the fields at the foot with
    the window's class and a pattern for its exact title: the title with
    its syntax characters escaped (`.` as `\.`), between `^` and `$`.
    - The title field takes the keys with its text selected, to trim, or
      clear for the whole class.
    - Enter or *Add* adds the rule. Esc clears the fields.
    - When a rule covers the window already, the page names it under the
      fields.
    - *More about this window*, under the fields, lists what else
      Hyprland 0.56.2's client list says of it, read-only. That's its
      initial class and title, XWayland, content type, XDG tag and
      description, and tags, each only when it says something.
      - Nothing matches on these yet. They show when a window would need
        one (TODO.md, *More matchers for float rules*).
      - The section starts closed, and stays as you leave it for as long
        as the shell runs.
  - `Super+Alt+F` runs `qs -c tide ipc call floating remember`. It opens
    the panel on the Floating page with the fields filled for the focused
    window, as *Always float* fills them.
    - A focused window with no class, or none at all, is a notification
      saying so, since a key has nowhere else to show it.
    - Once you add the rule, a tiled window it covers floats, as any new
      rule's does.
  - The question after floating by the keys (§6.4) comes from tide's
    Hyprland config. Its float keys run a Lua function that toggles
    floating. When that leaves the window floating, it posts
    `custom>>tide-floated>>ADDRESS` (`hl.dsp.event`).
    - Hyprland 0.56.2's own `changefloatingmode` can't stand in. A
      `Super`+drag floats a tiled window as it starts and tiles it again as
      it ends (`DragController`), and the shell's own sweep sends it too.
    - The shell asks through `notify-send --wait` with two actions, as the
      network prompt does (§5.6). *Always float* goes through the page's
      add, *Edit rule…* through `Super+Alt+F`'s fill-in.
    - The classes not to ask about are kept in
      `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/tide-floating-declined.json`,
      so a restarted shell doesn't ask again, and the next login starts
      with none.
    - In tidewm's session (§5.3), `tidewm/tide.conf`'s float keys bind
      tidewm's `floating toggle`, and tidewm sends a `binding` event before
      it runs a binding's command. The shell listens for those. After one
      whose command toggles or enables floating on the focused window, the
      next window event decides: the focused window's `floating` event, with
      it floating, is the keys'. Any other means the keys floated nothing,
      so no later event is taken for theirs.
    - A `Super`+drag runs no binding, so it never asks there either. The
      declined classes are kept in
      `$XDG_RUNTIME_DIR/tide-floating-declined-SOCKET.json`, `SOCKET` the
      name of tidewm's IPC socket (`SWAYSOCK`).
  - Over IPC, `addFloating CLASS TITLE`, `moveFloating CLASS TITLE STEP`
    and `removeFloating CLASS TITLE` do what the page does, a TITLE of ""
    for none.
  - **Cost and reliability:** nothing to pay, and nothing new to run. The
    page reads the client list Quickshell already keeps; an apply is one
    `hyprctl eval` per change.

- **Borders** sets §6.2's shadows, border width and rounded corners, in
  `appearance.json` and `appearance.local.json`, beside the Appearance
  page's settings. They reach the compositor in `tide-appearance.lua`, as
  dimming strength does.
  - They're `shadows` (`"none"`, `"floating"`, `"focused"` or `"all"`),
    `shadowSize` (0 to 32), `borderWidth` (0 to 16) and `roundedCorners`,
    which was the Appearance page's.
  - ‹ and › step through the shadows, and − and + a pixel at a time.
    Shadow size shows only while a window casts one.
  - Over IPC, `setAppearance shadows`, `shadowSize`, `borderWidth` or
    `roundedCorners`, then the value, sets one.
  - On KDE Plasma they reach tide's window decoration there through
    `kwinrc`, as the files change (§8.5). The page itself is tide's
    session's.

- **Appearance** sets §15's settings, in `appearance.local.json`.
  - It shows light or dark now, and until when, with a button to switch
    until the next change, as the launcher's flip does.
  - ‹ and › step through the modes: by the clock, sunrise and sunset,
    always light and always dark. They step past sunrise and sunset while
    there's no location, typed or from the time zone, so the modes beyond
    it are still reachable.
  - By the clock, − and + move the light and dark times a quarter hour.
    A step that would land on the other time goes past it, so the two can
    cross, as an overnight schedule needs.
  - Under sunrise and sunset, a Location row names the city they're for:
    the one chosen, else the time zone's, such as "Los Angeles, from your
    time zone". Coordinates set by hand show as numbers. Setting one, as
    `setAppearance latitude` does, takes a chosen city's name out of
    `appearance.local.json`: the location is no longer that city's. With
    no location at all, as in UTC, the row shows in every mode, as
    "Location for sunrise and sunset", since that mode can't be chosen
    without one.
  - **Its Change button opens a city picker** under it.
    - It searches `shell/cities/cities.tsv` as you type, with the
      launcher's fuzzy matcher, and lists the best eight. Accents and
      punctuation don't count, so "xian" finds Xi’an, and "St", "Ste",
      "Ft" and "Mt" read as the words they shorten. After a comma, the
      rest narrows by region or country: "springfield, illinois".
    - Of equal matches, bigger and nearer come first, near the location
      in effect. Each counts by orders of magnitude, so London, Ontario
      leads in Toronto and London, England in Los Angeles. With nothing
      typed, it lists the nearest cities.
    - A chosen city is saved as `latitude`, `longitude` and `city`, in
      `appearance.local.json`. Once one is, the first row takes them out
      again, named for where that leaves sunrise and sunset: the
      location `appearance.json` sets, if it sets one, else the time
      zone's city.
    - Closing the panel, or going to another page, closes the picker.
    - ↑ and ↓ move, Enter or a click chooses, and Escape or a click
      elsewhere closes it with nothing set.
    - **Find**, beside the search, asks beacondb.net where this machine
      is, by its IP address, and lists the cities nearest that, for one
      to be chosen. A line under them says how close it is, such as "to
      within about 25 km", and credits beacondb.net and DB-IP's data (CC
      BY 4.0), as DB-IP's license asks.
      - It's one `POST {}` to `https://api.beacondb.net/v1/geolocate`, on a
        click only. It sends the IP address to beacondb.net and nothing
        else. It gives up after ten seconds, and a failure says why under
        the results and in the journal.
      - A VPN or a mobile network can put it hundreds of kilometers off,
        which is why it lists cities rather than choosing one.
      - **Cost and reliability:** free, with no key; beacondb.net is a
        community service, so a lookup can fail, and searching still
        works.
    - The list is read when the picker first opens, not before.
  - **The list** is GeoNames' (CC BY 4.0): every city of 100,000 people
    or more, every capital of a country or a first-level region, and a
    few towns far north and south that neither reaches, such as Fairbanks
    and Kiruna. That's about 8,500 cities in 440 KB. `make cities`
    rebuilds it from download.geonames.org with
    `shell/cities/generate.mjs`; tide for macOS copies it.
  - A setting that wouldn't work with the rest, such as the same time for
    light and dark, is refused (§16.1).
  - − and + step the strength of dimming inactive windows (§6.2) a point
    at a time, from none to 50%. It's `dimStrength` in the files, 0 to 1,
    and shows the config's 0.12 until it's set.
  - A dimming strength that's set is written to `tide-appearance.lua`
    (§16.1), as Hyprland's `dim_strength`. With none set, the config's own
    stands. Setting the same strength again changes nothing.
  - The light and dark wallpapers (§15) are a file's path or a color
    each, typed and set with Enter as the location is. A path is
    absolute, or from `~/`; a color is `#rrggbb` or `#rgb`. Empty is the
    default, `conf`'s images.
  - **Each has a swatch,** showing the color set, or a neutral icon for an
    image or the default. It opens a small popover under it.
    - It offers eight colors from tide's palette: four dark backgrounds,
      the lock's teal and violet among them, then a dusk blue and three
      light ones.
    - A field under them takes any `#rrggbb`, set with Enter.
    - Choosing one sets it as the field would, and closes the popover.
      Escape, or a click anywhere else, closes it with nothing set.
  - **Each has a choose button,** which opens the desktop's file chooser,
    offering images: `tide-pick` (`cmd/tide-pick`) asks the portal's
    FileChooser (`OpenFile`), which `xdg-desktop-portal-gtk` serves with
    GTK's dialog, as every app's file chooser is (§2).
    - It opens where the wallpaper set now is, if one is.
    - The panel closes first, since the chooser is a window and the panel
      is over every window. It opens again on Appearance once the chooser
      answers.
    - The file chosen is set as a typed path is: one in your home folder
      from `~/`, so it reads the same on another machine that shares
      `appearance.json`. A cancel changes nothing.
    - One that can't ask, such as with no portal running, says why on the
      page.
    - `tide-pick` prints the path and exits 0, prints nothing for a cancel,
      and exits 2 with what went wrong. It listens for every request's
      answer before asking, so a portal older than `handle_token`, which
      names its own path, can't answer first.
    - **Cost and reliability:** nothing new to install, since the portal is
      tide's file chooser already; one D-Bus call a choice.
  - **Each has a grid button,** which opens the wallpapers installed, as
    thumbnails over the page, so you can see them together.
    - It shows every picture in `/usr/share/backgrounds` (GNOME's,
      Ubuntu's and Fedora's collections), `/usr/share/wallpapers`
      (Plasma's) and `~/Pictures/wallpapers`, sorted by name. `setup`
      installs the distro's collections.
    - Pictures your monitors' shape come first, under Fits your screen,
      cropped as the monitor would be. The rest follow under Other shapes,
      shown whole so their shape shows. A shape within 2% fits, so a
      2560×1080 picture fits a 3440×1440 monitor. With none fitting, the
      grid says so over them, such as None of these fit your 3440×1440
      screen; with all fitting, there's no heading.
    - JPEG, PNG, WebP, JPEG XL and SVG are shown. An SVG is drawn at the
      monitor's size, so it stays sharp at any size; its shape is its
      `viewBox`'s.
    - `tide-pick --list` lists them, reading each one's size from its
      header, not decoding it. One whose size it can't read goes under
      Other shapes.
    - **A dropdown above the grid** shows Light, Dark, or Light and dark.
      It opens on the setting's own mode. A picture that's one of a light
      and dark pair shows only for its mode; any other shows for either.
      The pairs are GNOME's `-l` and `-d`, Ubuntu's `-light` with `-dark`
      or `dimmed`, Fedora's `-day` and `-night`, and a Plasma wallpaper's
      `images` and `images_dark`.
    - **Chips beside it** pick a collection, or All. A collection is
      Yours (`~/Pictures/wallpapers`), Plasma (`/usr/share/wallpapers`),
      a folder of `/usr/share/backgrounds` such as GNOME or Fedora 40, or
      the distro's name, from `/etc/os-release`, for pictures loose in it,
      as Ubuntu installs its own. With one collection there are no chips.
    - Both filters reset each time the grid opens.
    - A Plasma wallpaper is a folder of one picture at several sizes. It
      shows once, named for its folder, and sets its largest size; its
      dark version, if it has one, shows too.
    - Each picture is drawn from its thumbnail, so a page shows at once:
      Qt decodes the grid's pictures one at a time, and a 4K one takes a
      good part of a second.
      - `tide-pick --thumbnails` gives them, in the grid's order, so the
        first page comes first. Each comes from the freedesktop.org
        thumbnail cache, `~/.cache/thumbnails/x-large`, 512 pixels at most,
        which file managers share, when its `Thumb::MTime` is the picture's.
      - It makes the rest four at once, JPEG and PNG itself, any other type
        with a thumbnailer installed for it (a `.thumbnailer` file, such as
        libjxl's for JPEG XL). A cell shows each as it's made.
      - A picture with no thumbnail is decoded small and in the background,
        as before, so a few hundred don't stall the panel. One Qt can't
        decode, such as JPEG XL without kimageformats, shows its name
        instead.
      - **Cost:** some 100 to 300 KB of cache a picture, kept until
        something clears the cache; nothing new to install.
    - It lists the folders afresh each time it opens, so a picture you've
      just downloaded shows.
    - A folder it can't read all of, a subfolder it may not open say,
      still shows what it could, with why over the grid. A link to
      nothing is passed over, and named in the journal.
    - **Unsplash** and **Wallhaven**, at its top, find more in your
      browser, and close the panel. One saved to `~/Pictures/wallpapers`
      shows in the grid.
      - Unsplash shows free landscape desktop wallpapers (`license=free`,
        so none asks you to pay). It can't search by size.
      - Wallhaven shows general, safe-for-work ones at least as big as
        your widest monitor, and of its shape where Wallhaven names it
        (3440×1440 is its 21×9), else landscape or portrait. They're
        uploads, so check each one's license.
    - Choosing one sets it as the file chooser would, and closes the grid.
      Escape, or a click anywhere else, closes it with nothing set.
    - **Cost and reliability:** nothing new to install; one walk of
      three folders each time it opens, reading a few bytes of each
      picture.
  - **Each picture's position** is a row under its wallpaper, Light
    wallpaper position and Dark wallpaper position, each stepping through
    the positions with ‹ and ›: Fill, centered; Fill, keep top; Fill, keep
    bottom; Fit whole picture; and Stretch to fill. They're
    `lightWallpaperPosition` and `darkWallpaperPosition` (§15). A color has
    no position, so its row is hidden.
    - **A new wallpaper goes back to Fill, centered,** since the position
      was chosen for the picture before. It suits any picture: it covers
      the monitor and trims both sides alike. This holds however it's set:
      typed, chosen, from the grid or a swatch, or by `setAppearance`.
    - Setting the same one again keeps its position.
    - The panel takes the mode's position out of `appearance.local.json`.
      Where `appearance.json` sets another, it writes `fill` to
      `appearance.local.json` instead.
  - **Each picture has a preview** under its row, so a crop is no
    surprise. A color, or no picture, has none. It shows that picture's
    position.
    - It's the whole picture, scaled to fit 240 by 160 px, with a frame
      over it for the part a monitor shows. What the monitor trims is
      dimmed. For a fit, the frame is the whole monitor, its bars around
      the picture. For a stretch, it's the whole picture drawn in the
      monitor's shape, with nothing dimmed.
    - There's one preview for each size of monitor connected, labeled with
      the monitors' names. Monitors of the same size share one.
    - A line under it gives the numbers in the monitor's pixels, such as
      `DP-1, 3440×1440: scaled to 3440×2150, trims 33% of its height (355
      px top, 355 px bottom)`, or for a stretch `DP-1, 3440×1440: stretches
      all of it to 3440×1440, 49% wider`.
    - The mode showing now previews the file the shell draws. The other
      mode previews the first of its candidates (§15) that loads.
    - The preview loads the file at its own size, to learn that size, and
      only while the page shows.
    - `Appearance.wallpaperFrame` does the geometry, as pure functions the
      tests check; the QML only draws.
  - Over IPC, `setAppearance KEY VALUE` sets one: `mode`; `light` or
    `dark`, a time (`07:15`); `latitude` or `longitude`; `dimStrength`
    (0.1); `lightWallpaper` or `darkWallpaper`, a file, a color such as
    `#1a1d2e`, or "" for the default; or `lightWallpaperPosition` or
    `darkWallpaperPosition` (`fill`, `fill-top`, `fill-bottom`, `fit` or
    `stretch`). A new wallpaper goes back to `fill`, so set its position
    after it.

- **Bar** sets where the bar runs, its color, where its items and its
  clocks go, and which status icons it shows (§7.1).
  A right-click on the bar opens it, off any item or on one no other page
  fits (§7.1's table).
  - **Position**, which ‹ and › step between Top and Bottom, is
    `barPosition` in `appearance.local.json` (§15). Every bar moves at
    once, and what opens from it with it.
  - **Light background** and **Dark background** each have a swatch
    that opens the colors: Default, the palette's own, the wallpaper
    colors that mode's text reads on, and a field for any `#rrggbb`. A
    color the text can't be read on is refused. They're `lightBarColor`
    and `darkBarColor` in `appearance.local.json` (§15), and the bar
    changes at once.
  - **Layout** lists the bar's items by zone, Left, Center, then Right:
    the logo, the workspaces (with the layout symbol), the window title,
    the status icons as one group, and the clocks (§7.1). Each shows its zone, has ↑
    and ↓, which move it, past its zone's end into the next, and an On or
    Off switch. It's `barLayout` in `appearance.local.json`, and the bar
    follows at once.
  - **Icons** lists the status icons in the bar's order (§7.1). Each has
    ↑ and ↓, which move it, and an On or Off switch. It's `barIcons` in
    `appearance.local.json`, and the bar follows at once.
  - Over IPC, `setAppearance barPosition top` or `bottom` sets the
    position, and `setAppearance darkBarColor "#13303a"` a color. No call
    changes the layout or the icons.

- **Notifications** sets §9's, in `notifications.json` and
  `notifications.local.json`, and lists `muted` from `workspaces.json`.
  - A switch turns Do not disturb on or off now, as the bell does.
  - *On a schedule* is `dndScheduled`, off by default. `dndFrom` and
    `dndTo` are its times, `22:00` and `07:00` by default; − and + step
    each a quarter hour, past the other, as the Appearance page's times do.
  - `dndDays` is the days a window starts on, every day by default, in the
    files as `mon` to `sun`. A click on a day turns it on or off.
  - *Critical alerts break through* is `criticalsBreakThrough`, on by
    default.
  - A time that isn't one, a day that isn't one or is named twice, a
    switch that isn't true or false, or a schedule from and to the same
    time is refused (§16.1). `dndDays` is a list, so a `.local` one
    replaces the shared one whole.
  - The schedule and the criticals setting reach only the shell's own
    notification server (§9); under the transitional swaync they do
    nothing.
  - *Muted* lists `muted` (§9, *Muted apps*), the list in effect, each
    entry with a bin that unmutes it. An app ID or `site:HOST` typed at the
    foot is muted with Enter. One the list wouldn't take back on loading,
    or one already muted, is refused, and the page says why.
  - They write `workspaces.local.json` as the mute actions do, keeping its
    other settings.
  - Over IPC, `setNotifications KEY VALUE` sets one (a day list as
    `mon,tue`), and `addMuted ENTRY` and `removeMuted ENTRY` change the
    muted list.

- **Clipboard** sets §8.4's history, in `clipboard.json` and
  `clipboard.local.json`.
  - `history` turns keeping new copies on or off, on by default. A click
    on its switch turns it.
  - `maxItems` is how many it keeps, 100 by default, from 1 to 10,000. − and
    + step through 25, 50, 100, 200, 500, 750 and 1,000; one set between
    marks by hand goes to the nearest one that way first.
  - `maxAgeDays` is how many days an entry stays after it was last
    copied, 7 by default, from 1 to 3,650. − and + step through 1, 2, 3,
    7, 14, 30, 90 and 365, the same way.
  - **Clear history** runs `tide clipboard wipe`, as the launcher's Clear
    clipboard history does, and the page says how it went.
  - Over IPC, `setClipboard KEY VALUE` sets one, and `clearClipboard`
    clears the history.

- **Clocks** sets the bar's zones, their order and their labels (§7.3).
  It also sets the system's time zone, which is local's.
  - The time zone row shows the local zone's ID. One typed and set with
    Enter runs `timedatectl set-timezone`, for systemd-timedated to set.
  - It's checked first as a zone the bar would take is: a canonical ID
    (§7.3). Anything else is refused, and the page says why.
  - systemd v258's polkit policy makes setting it `auth_admin_keep`
    (`org.freedesktop.timedate1.set-timezone`), so it asks for a password
    through the session's polkit agent. A failure, a cancel included, is
    shown on the page and logged.
  - Once it's set, the clocks are looked up again: `tide-tz` reads the
    local zone as it starts, so the bar's local clock follows at once.
  - With `$TZ` set in the session, local stays `$TZ`'s zone (§7.3), and the
    page says so: the system's zone changes, the bar's local clock doesn't.
  - It shows the list the bar takes: `clocks.local.json`'s, else
    `clocks.json`'s, else the defaults. The first change copies that list
    into `clocks.local.json` (§16.1).
  - A zone is typed as its ID and added with Enter, just before local,
    labeled with its city. One that isn't a canonical ID (§7.3), or is
    listed already, is refused, and the page says why.
  - A label is typed and set with Enter. The arrows move a clock, and the
    bin takes it out; with none left, the clock has no tooltip.
  - The local zone is marked as local in the list, and as hidden while
    Hide a zone that's the local one is on.
  - A change names the clock it was made on by its place and zone
    (§16.1).
  - While either file can't be read or doesn't parse, the bar keeps its
    last good list.
  - Two switches, 24-hour time and Hide a zone that's the local one, are
    `hour24` and `dedupeLocal` (§7.3). A click writes it to
    `clocks.local.json`, keeping the file's list, and the bar changes at
    once, with no lookup.
  - Over IPC, `addClock ZONE`, `moveClock ZONE STEP`, `setClockLabel ZONE
    LABEL` and `removeClock ZONE` change the list, a step being one place
    to the right on the bar. `setSystemZone ZONE` sets the system's zone,
    and `setClockSwitch hour24` or `dedupeLocal`, then `true` or `false`,
    turns a switch.

- **Idle** sets §10's four timings and Sleep when plugged in, in
  `idle.json` and `idle.local.json`; §10 says how they reach hypridle.
  Over IPC, `setIdle KEY SECONDS` sets a timing (`setIdle lock 600`), and
  `setSuspendOnAC true` or `false` turns Sleep when plugged in.

- **Start at login** lists the commands the shell runs once as the session
  starts, in `startup.json` and `startup.local.json` (`commands`).
  - It's empty by default, and `conf` installs no `startup.json`, so a
    machine's list is its own, in `startup.local.json`.
  - A command is a program and its arguments, separated by spaces, such as
    `google-calendar` or `chrome --app=https://chat.google.com`. It runs as
    those words, with no shell, so a quote, a backslash or a `$` would
    mean nothing there. One with any of them, a control character, a
    program ending in `/`, or nothing at all is refused, and the page says why: put shell syntax in
    a script. So is one listed already.
  - In the files, a bad entry is an error at load naming `commands` and
    the entry, as a bad `muted` entry is, and the others still run.
  - Each runs as `tide launch --background --unless-running -- COMMAND`,
    so it waits for the shell's ready signal and lands in
    `app-graphical.slice`, as any launch does (§5.4).
  - They start in the list's order: the shell starts each once the one
    before it has started, as `tide launch` prints `tide launch: starting`
    just before it does, or has ended, skipped or failed. It doesn't wait
    for a window, so a slow app's window can still open after a later
    one's.
  - `--background` records no focus grant and asks no name prompt, even
    from home (§6.5). So nothing it opens takes focus: its windows open
    where Hyprland's rules put them, unfocused and marked, as any window
    you didn't ask for (§14.1).
  - Each workspace's `startApps` (and home's legacy `inApps`, §6.5) start
    first, so they need no entry here; one listed here as well starts
    once. Each app's window goes to its configured workspace by its window
    rule (`workspace_apps`).
  - `--unless-running` skips a command whose program, past wrappers
    (`env`, `nohup`), a process of yours is already running, as `pgrep -x`
    matches it on its first 15 characters. That catches a daemon or an app
    something else started. It can't catch a wrapper that hands off and
    exits: `google-calendar` runs `chrome --app=…`, which gives the window
    to a Chrome already running and exits, so a Chrome that reopened
    Calendar's window itself gets a second one (TODO.md).
  - Home's apps and the list wait for the file chooser portal to answer
    (`busctl --user get-property` of `org.freedesktop.portal.FileChooser`'s
    `version`, which D-Bus starts the portal for). Chromium and Electron
    apps ask once, as they start, whether the portal is there; one started
    before it draws its own GTK file dialog for as long as it runs, whose
    Enter cancels in Brave's Open dialog and does nothing in Save. After
    30 seconds with no answer, the shell logs why and runs them anyway.
  - The shell runs the list once a graphical session. It records the
    session it ran it in, as `graphical-session.target`'s `InvocationID`,
    in `$XDG_RUNTIME_DIR/tide-startup-ran`, so a shell restarted later runs
    nothing.
  - The ID is new each time uwsm starts the target, at each login. The
    runtime directory alone outlives a logout while an SSH login or
    lingering keeps the user's manager running, and the next login would
    find the record and run nothing.
  - An ID that can't be read is logged. The list then runs only if there's
    no record at all. A record that can't be written is logged, and only
    costs a second run, which `--unless-running` mostly catches, if the
    shell restarts.
  - A command that can't start, or exits with a failure, is a notification
    naming it and what it printed on its standard error, once for each
    command. The shell runs each as the launcher runs an app, so a command
    that keeps running, as Chrome does, is reported only if it fails later.
  - The page shows the list the shell takes: `startup.local.json`'s, else
    `startup.json`'s.
  - A command is typed and added with Enter, at the end. The arrows move
    one, and the bin takes it out.
  - While either file can't be read or doesn't parse, nothing runs, since
    which list is meant can't be told. Once it loads, the list runs, if it
    hasn't this session.
  - A change takes effect at the next login. Nothing runs from the page.
  - Over IPC, `addStartup COMMAND`, `moveStartup COMMAND STEP` and
    `removeStartup COMMAND` do what the page does.

### 16.1 Shared config and per-machine `.local` overrides

The same `.local` convention as `.shrc.local`, `hyprland.conf.local` and
sway's `config.local`. What this section says holds for every page, so
the pages in §16 name only where they differ.

- **One value means one thing everywhere** (maintainer, 2026-11-15). A
  setting's number, and its default, look and act the same on every
  compositor and platform tide runs on: Hyprland, tidewm, tidesway,
  Plasma, Chrome (tideco) and macOS (tidemo). Where a compositor's own
  unit or drawing differs, tide converts the number as it writes that
  compositor's file, or matches how the compositor draws it, so the file
  in `~/.config/tide` holds one value for all. There's never a default
  per compositor. A setting a compositor can't honor at all, such as
  rounded corners on tidewm, is said to be missing there, not given a
  different number.
- **Shared defaults.** Each tide config file is
  `~/.config/tide/<name>.json`: `input`, `keys`, `outputs`, `power`,
  `layouts`, `workspaces`, `floating`, `appearance`, `notifications`,
  `clipboard`, `clocks`, `idle`, `startup` and `snippets` (§8.4). Each
  holds shared defaults, for every machine. `conf` ships two, `input.json`
  and `workspaces.json`. Where there's none, tide's own defaults apply.
- **Per-machine overrides.** An optional **`<name>.local.json`** beside it
  is read last. It is machine-specific and never committed.
  - Objects merge key by key, so a machine can change one setting and
    inherit the rest.
  - Lists, such as the clock zones, are replaced whole, so a machine's zone
    list is exactly what it says.
- **Hyprland** follows the same rule: the Lua config ends by loading an
  optional `hyprland.local.lua`, the successor to today's
  `hyprland.conf.local`. A setting it makes still wins over a page's.
- **Reloads are live.** Either file changing on disk triggers a live reload.
  A file that fails to parse is reported once, as a notification naming the
  file and line, and the last good settings stay in effect. While either
  file can't be read or doesn't parse, its pages refuse changes, naming
  the file.
- **A bad setting fails at load.** In the files, a value tide wouldn't
  take is an error at load naming the setting, and the last good settings
  stay. On a page, it's refused, and the page says why. Two lists differ,
  `muted` and Start at login's `commands`: a bad entry is an error naming
  the list and the entry, and the rest still applies.

**How a page changes a setting:**

- **It writes only `.local` files.** It never edits a file that `conf`
  manages, so a `conf` update can't clobber a setting, and a setting
  can't dirty the `conf` checkout.
  - The shell reads the file just before each change and writes it at
    once, so a change builds on the one before it, and on a hand edit
    made a moment earlier. It keeps the file's other settings.
  - A list's first change copies the list in effect into the `.local`
    file, since a `.local` list replaces the shared one whole.
  - A change names an entry by its place and text, so a hand edit that
    has moved it since is refused, not built on.
- **What the compositor uses reaches it through a generated file.** On
  Hyprland, the shell writes `~/.config/hypr/tide-<name>.lua`, a Lua table
  that tide's Hyprland config (§6.8) reads as data, and runs `hyprctl eval
  'conf_<name>.reload()'`. Layouts, Power and Idle differ, as their pages
  say. On tidewm, it writes `~/.config/tidewm/tide-<name>.conf`, in
  tidewm's own syntax, which `tidewm/tide.conf` includes last, and runs
  `tide-msg --if-current reload` (§5.3, §7.4).
- **It's applied as the shell starts, even unchanged.** Hyprland outlives
  the shell, so a shell restarted before its retry would otherwise leave a
  change unapplied, and applying the same settings again changes nothing.
  tidewm's reload starts every output and device over, so there the shell
  reloads only if this session's record says tidewm hasn't read the file
  as it is. Layouts is the exception: a reload resets each workspace's
  `mfact`.
- **A failure is retried.** A change the shell can't save is reported,
  and the page keeps the old value. One it can't write or apply is
  reported once, and tried again every 30 seconds while the shell runs.

### 16.2 Apps around the shell

tide doesn't ship apps, but a few defaults decide whether the desktop
feels finished. All are GTK 4/libadwaita unless noted, so they follow the
light/dark switch.

**File manager: Nautilus** (decided), with yazi kept for keyboard work
(`Super+E`).

| | Nautilus 51 | Thunar 4.20 (runner-up) |
|---|---|---|
| Toolkit | GTK 4 + libadwaita, same palette as the shell | GTK 3; dark mode needs the `adw-gtk3-dark` switch (§15) |
| "Show in folder" (`FileManager1`) | yes, D-Bus activatable | yes, D-Bus activatable |
| Mounts, trash, network shares | gvfs (hard dependency) | gvfs, udisks2, thunar-volman |
| Split view, type-ahead | no split view; typing starts a search | both |
| Open terminal here | via nautilus-open-any-terminal (supports kitty) | a custom action, `kitty --directory %f` |
| Weight | pulls in localsearch; indexing can be limited or masked | light; no indexer |

- **Why Nautilus:**
  - it is the only candidate that follows the color-scheme switch natively,
    in the same palette;
  - it opens other apps' "Show in folder" requests in tabs;
  - Nautilus 50+ can serve the FileChooser portal later if the GTK 3
    chooser grates.
- **Why Thunar could win:** yazi already covers power use, so the GUI file
  manager mostly handles "Show in folder", mounts, thumbnails and drag and
  drop. If you want split view and custom actions in a GUI too, Thunar is
  lighter and has them.
- Nemo is Thunar-like but pulls in Cinnamon libraries. Dolphin is Qt/KDE.
  COSMIC Files' `FileManager1` works only inside COSMIC.

**Integration, whichever file manager wins:**
- **`FileManager1` has one owner in each session.** *Planned* (TODO.md):
  none of the files below exists yet, in tide or `conf`.
  - Plasma's Dolphin and Nautilus both ship an activation file for that
    name, and dbus-daemon picks arbitrarily between equals. So once both are
    installed, even Plasma's "Show in folder" is a coin flip.
  - tide is to install a user-level
    `~/.local/share/dbus-1/services/org.freedesktop.FileManager1.service`,
    which is searched first.
  - It won't run a file manager directly. It names a user unit
    (`SystemdService=tide-filemanager.service`), and that unit's
    launcher starts Nautilus when the session's `XDG_CURRENT_DESKTOP` is
    tide's, and Dolphin otherwise.
  - The unit is to be `PartOf=graphical-session.target`, so the file
    manager it started stops when the session ends. A later Plasma login
    can't find tide's Nautilus still owning the name, or the other way
    around.
  - **Scope:** this holds for one graphical session at a time, the normal
    case on one seat. Two concurrent sessions for the same user share one
    user bus and one activation environment, so the last session to start
    decides. tide doesn't support that setup.
  - So each session gets its own file manager deterministically, and Plasma
    keeps Dolphin, as §5.5 promises. `doctor` is to check who answers.
  - Chrome's "Show in folder" goes through the portal's
    `OpenURI.OpenDirectory`, which calls `ShowItems` and falls back to the
    `inode/directory` default.
- **`Terminal=true` apps open in kitty.**
  - GLib's built-in terminal list doesn't include kitty, so Konsole (from
    Plasma) would win.
  - `xdg-terminal-exec` with `kitty.desktop` in
    `~/.config/xdg-terminals.list` fixes it. This covers `yazi.desktop` in
    "Open With". *Planned* (TODO.md): the installer installs
    `xdg-terminal-exec`, but nothing in tide or `conf` writes that list
    yet.
- **File chooser.** The file chooser stays xdg-desktop-portal-gtk's GTK 3
  dialog, not Nautilus. It is themed by adw-gtk3.
- **yazi to GUI.** yazi's `reveal` opens the parent folder. A yazi opener
  calling `FileManager1.ShowItems` would select the file too.

**Companion apps:**

| Job | Pick | Note |
|---|---|---|
| Images | Loupe | swayimg if you want a keyboard-driven gallery |
| PDFs | Papers | GNOME's replacement for Evince; zathura for keyboard use |
| Archives | built into Nautilus | File Roller if Thunar wins |
| Displays | nwg-displays (GTK 3) | writes Hyprland's monitor config, or on tidewm sway's `~/.config/sway/outputs`, which the tidewm session includes last (§6.8); also linked from Settings |
| Bluetooth pairing | blueman-manager (GTK 3) | overskride is GTK 4 but thinly packaged |
| Clipboard history | `tide clipboard`, encrypted, with the picker on `Super+V` (§8.4) | `tide-clipboard.service` runs `wl-paste --watch tide clipboard store`, which skips password-manager copies |
| Audio mixer | pavucontrol (GTK 4) | pwvucontrol for the libadwaita look |
| Calculator | GNOME Calculator | qalculate-gtk for power use |

## 17. Known problems and how this design avoids them

| Problem | How it shows up | Here |
|---|---|---|
| Two bars | a second bar stacked above or below the first | exactly one owner; no `bar {}` block, and no second bar beside the shell: waybar runs only as the fallback bar, in the shell's place (§5.2, §5.3); `doctor` counts top-layer bars (§5) |
| A floating, rounded bar | gaps at the screen edges | the bar is a flush rectangle by spec (§7.1) |
| Two notification daemons | notifications vanish, or appear twice in two styles | the shell owns the name and starts before apps; no others installed; `doctor` checks (§5) |
| Units leaking across sessions | KDE shows swaync popups | units scoped to the uwsm Hyprland target (§5.4) |
| Restarting the bar | lost tray icons, lost notifications | nothing restarts; hot reload |
| Apps die with the shell | restarting the bar closes your terminal | apps via `uwsm app` (§5.4) |
| No polkit agent | "Authentication required" silently fails | built into the shell |
| Wrong portal backend | screen sharing shows a black stream or nothing | `tide-portals.conf` + `XDG_CURRENT_DESKTOP=tide:Hyprland` |
| Keyring not unlocked | Chrome asks for the keyring password after login | `pam_gnome_keyring` in greetd's PAM stack |
| Lock screen crashes | red screen, locked out | the lock is its own process with no file watcher; `allow_session_lock_restore` + systemd restart (§10) |
| Suspend without lock | wake to an open desktop | hypridle `before_sleep_cmd` locks via logind, and hypridle's default `inhibit_sleep` waits for the lock on Hyprland (§10) |
| Idle during a Meet call | screen blanks mid-call | hypridle owns `org.freedesktop.ScreenSaver` and honors Chrome's inhibits; keep awake while the mic is live |
| Screen never blanks | Chrome holds an inhibitor on ordinary pages (reported in 146), through both Wayland and D-Bus | if the pinned Chrome still does it: a per-window `idle_inhibit` rule for the Wayland side, plus a D-Bus filter or hypridle's global switch, chosen in M5 (§10) |
| Picker shows up 2–4 times per share | Chrome opens several portal sessions | each repeat opens with the last choice preselected, so it's one `Enter`; never a silent reuse (§12) |
| Privacy pill flickers on | a screenshot or thumbnail counts as a "screencast" | the pill follows PipeWire streams, not `screencast>>` (§12) |
| Chrome notifications fall back or lose buttons | the server didn't advertise `body`/`actions` | advertised explicitly (§9) |
| Meet or Chat never marks its workspace urgent | Chrome can't raise urgency on Wayland | attention derived from notifications (§14) |
| `PATH` missing in keybinds | a launcher key does nothing | `runenv`, as today, and `environment.d` for units |
| XWayland apps blurry at fractional scale | fuzzy Electron/X11 apps | `xwayland:force_zero_scaling`, and Electron on native Wayland (`ELECTRON_OZONE_PLATFORM_HINT=auto`) |
| Cursor size differs per app | big cursor in GTK, small in Qt | one `XCURSOR_*`/`HYPRCURSOR_*` in the uwsm env |
| Dvorak missing at login | the password "doesn't work" | the greeter uses the session layout and names it |
| Hyprland config breaks on upgrade | red config-error banner | pinned version, Lua config, CI runs it against a stub of Hyprland's Lua API (`hypr/hyprland_test.lua`), upgrades as their own PRs |
| Tray icon missing | an app started before the tray watcher | the shell (the watcher) is ordered before autostart |
| `Super` tap misfires | the launcher opens after every `Super+<key>` on Hyprland 0.56.x | tide's Hyprland config binds the tap only from Hyprland 0.57, which has the keybind fix; `Super+Space` before (§8) |
| Dark-on-dark focus hard to see | can't tell which terminal is focused | dimming strength is an Appearance setting (§6.2, §16) |
| Sharing an ultrawide | viewers get a letterboxed strip | the window-first default in the picker |
| "Show in folder" opens the wrong file manager | Dolphin and Nautilus both claim `FileManager1` | planned: a user-level activation file → a session-bound unit with a desktop-aware launcher: Nautilus in tide, Dolphin in Plasma, one session at a time; `doctor` to check (§16.2) |
| `Terminal=true` apps open in Konsole | GLib's terminal list lacks kitty | planned: `xdg-terminal-exec` with kitty listed first (§16.2) |
| CLDR zone names | `GMT+1` instead of `BST` | place labels on the bar; tzdata abbreviations wherever an abbreviation shows (§7.3) |

## 18. Where things live

| Repo | Gets |
|---|---|
| **tide** (this) | The spec and mocks. The Quickshell config (`shell/`): bar, switcher and launcher, the name prompt, the SSH prompt (`SshPrompt`), the clipboard and characters picker with its character list, notifications, lock/greeter, OSD, share picker, settings, theme, and the launcher on KDE Plasma (§8.5). The sessions: the `tide`, `tide-tidewm` and `tide-tidesway` `wayland-sessions` entries, which run `tide-session`, and the `tide-hyprland` and `tide-tidewm` wrappers (§5.3). The units in `systemd/user/`: `tide.service`, `tide-lock.service`, `tide-clipboard.service`, `tide-fcitx5.service`, `tide-ssh-agent.service`, `tide-lid-inhibit.service`, the fallbacks `tide-shell-fallback`, `tide-lock-fallback` and `tide-idle-fallback`, `tide-kde.service`, and drop-ins for `hypridle.service`, `hyprpolkitagent.service` and autostarted apps (`app-.service.d`). `tide-portals.conf` and `tidewm-portals.conf`, the `tide-lock` PAM file, and the fallback bar's waybar config (`tide-waybar`). The greeter: `tide-greeter`, `tide-greetd`, its Hyprland config and the greetd config template. The commands in `bin/`: `tide` (`launch`, `workspace`, `grant`, `lock`, `idle-suspend`, `reload`, `ssh-add` and the rest), `tide doctor`, `tide report-bug`, `tide clipboard`, `tide fill`, `tide-lock`, `tide-shell` and `tide-shell-fallback`, `tide-share-picker` and `tide-sysmon`. The Go commands in `cmd/`: `tide-agent`, the network and Bluetooth agent (§5.6); `tide-ssh-agent` and `tide-ssh-askpass`, the OpenSSH agent and keyring askpass helper (§5.7); `tide-grant`; `tide-msg`, tidewm's IPC client; `tide-pick`, the file chooser and wallpaper lister; `tide-tabs`, the browser tabs' native-messaging host and relay (§8.3); `tide-tz`; and `tide-kwin-paste`, for the picker on Plasma. The Lua tiling layout. The default Hyprland config (§6.8), with tide's keys, rules and input scripts, and the settings pages' files it reads; tidewm's (`tidewm/tide.conf`); and hypridle's (§10). The tide connector, the browser extension in `connector/` (§8.3). `make install`. The installer, `install/tide-setup`: distro packages, dbus-broker for the buses, the pinned source builds and tidewm's and tidesway's, units, fcitx5, greetd and the greeter, and the tabs host manifest. Releases, one per push to main (`make dist`, `release.yml`). `deps.lock`, the pins of what's built from source (Quickshell, Hyprland and its libraries, and wlroots for tidewm and tidesway, whose latest `main`s are built unpinned), which the installer and CI read through `install/pins`. |
| **conf** | The personal config: its own Hyprland config in Lua, loading tide's with its owner's preferences (§6.8): the Dvorak layout, left-handed mice, kitty, the app keys for the launcher scripts, `runenv`; waybar, swaync and fuzzel outside tide; its tidewm config, which includes tide's and changes the same (§6.8); uwsm env; two of the shared `~/.config/tide/*.json` defaults, `input.json` and `workspaces.json` (the standing workspaces, home's apps and each workspace's own settings), with `*.local.json` left per machine (§16.1); shpool and tmux sessions named from `TIDE_WORKSPACE`; `.desktop` files for the launcher scripts. Deleting waybar, swaync, fuzzel, hyprlock, `theme-daemon.sh` and the sway config once M5 lands (§21). |
| **tideco** | tide for Chrome: tiling on chromeOS. On Linux it can list the browser's tabs in the Windows tab, as tide's own connector does (§8.3). |
| **scripts** | `setup`, which runs tide's installer through `setup-tide`, then its owner's extras: the launcher scripts' desktop entries, the GDM hostname banner and the retired lid drop-ins' cleanup. `screenshot` gains a Wayland path. `lock-screensaver` goes through `loginctl lock-session` on Wayland. `setup --purge-obsolete` learns about packages tide replaces. |
| **river window manager** (later, not created) | The Go window manager §21.2 records, under Apache-2.0, if river gains what tide needs. It doesn't exist yet; creating it is §21.2's first step, and this row and the repo guidance's list of repos are updated then. |
| **tidewm** | mikelward/tidewm: tide's fork of dwl, in C on wlroots 0.20, on upstream's history, under dwl's GPL-3.0-or-later license. It carries tide's workspaces, sway's config syntax and sway's IPC, and runs tide's login screen where it's installed, and tide's tidewm session (§3.6, §5.3); §21.1 records how it came about. tide ships its session, `tidewm/tide.conf` and `tide-msg`, and the installer builds it when given `--tidewm`. |
| **tidesway** | mikelward/tidesway: tide's fork of sway, which reads tidewm's config and speaks its IPC, for tide's tidesway session (§5.3). The installer builds it by default, unless told `--no-tidesway`. |
| **tide-kde** | tide on KDE Plasma: tide's tiling, workspaces, dimming inactive windows and keys as a KWin 6 script, with a layout widget for Plasma's panel. tide's launcher on Plasma and `tide-kde.service` stay here (§8.5). |
| **tidemo** | tide on macOS: tide's tiling desktop and tide for Chrome's launcher and dashboard, as a Hammerspoon setup. It copies the city list (§16) and shares `settingssearch.mjs`. |

## 19. Milestones

Each milestone ends in a session you could use daily. The acceptance checks
are what "done" means.

| # | Milestone | Done when |
|---|---|---|
| **M1** | This spec + mocks | agreed; open questions answered |
| **M2** | Session skeleton + layouts | `setup` installs a session selectable from the current display manager. `doctor` reports no duplicate owners. All four layouts and the single-window rule work per workspace on an ultrawide and on the laptop panel. The focus guard follows §14.1, including each case in §14.2. The Hyprland config is Lua and CI-loaded. Shell memory is measured. |
| **M3** | Bar + launcher | the bar shows every state in `bar.png` from live data: tray menus, clocks with correct labels and popover abbreviations across a DST fixture, urgency end to end from a kitty bell and from a Chat notification. `Super+Space` opens the launcher (tap-`Super` too, from Hyprland 0.57), and fuzzy search and quick actions work. |
| **M4** | Notifications, OSD, screenshots | notifications and history survive a shell restart. DND is automatic while sharing a screen, and off for a window share. The OSD works. The screen and window screenshots work, including "the window before the launcher"; the frozen region mode follows after the MVP. |
| **M5** | Idle, lock, login | the idle timeline works, including through a Meet call. Lock via key, idle, suspend and lid. Crash recovery is tested. The greetd greeter shares the lock component. The keyring unlocks at login. The old sway, waybar, swaync, fuzzel and hyprlock configs are deleted from `conf`. |
| **M6** | Screen sharing | a Meet share of a window and a whole screen, from Chrome; restore tokens where Chrome asks for them; the privacy pill and mic mute. |
| **M7** | Theme + settings | one palette drives the shell, GTK 3/4, Qt and Hyprland; light/dark switches the shell, GTK and kitty live, and Qt live or at next launch as §15 says. A side-by-side screenshot of the shell, Nautilus, an adw-gtk3 app, a Qt app and Chrome, in light and in dark, looks like one desktop. The settings panel exists. |
| **M8** | Named workspaces + switcher | Home is made at login, first on the bar, and outlives being empty; its apps open there. The standing workspaces are always listed, and made when first used. A window you open on home, and a launch from it, ask for a name, with the short name from the title patterns, and Enter, Esc and an existing name each do what §6.5 says. Empty workspaces go once left. The bar lists workspaces by name, in the order made. The switcher opens on the right tab for each key, `Tab` moves between them, and the Windows tab lists every window. `Super+Return` (go), `Super+Shift+Return` (move), `Alt+Tab`, `Super+A` and `Super+Home` work as §6.6 says. `TIDE_WORKSPACE` reaches an app through `uwsm app`, and `tide workspace` prints it. |
| **M9** | Browser tabs | the Windows tab lists Chrome's tabs through the extension, Enter brings one up, and the tab says so when the extension is missing (§8.3). |

## 20. Testing

`make test` runs three targets, each of which CI also runs:

- `test-fast`: the Lua (`test-lua`), the shell scripts' `*_test.sh`, the
  integration test, the accents test, `qmllint`, Qt's compiler and the
  Node tests over `shell/lib`, the theme, connector, character and city generators, and
  `go vet` and `go test`.
- `test-selftest`: `shell/integration_test_test.sh`, which runs the whole
  integration test against stand-ins for each of its cases. It takes
  minutes, so CI runs it as a job of its own.
- `test-install`: the installer's eleven `install/tide-setup_*_test`
  scripts, one target each, so `-j` runs them side by side.

What each covers:

- **Pure logic in plain JavaScript** modules, run by `node --test` in CI:
  clock labels, day offsets and hiding the zone that is local, workspace
  states, icons and attention marks, the DST-change finder, fuzzy scoring,
  the system monitor's CPU, memory and process readings, the
  single-window width rule, layout geometry, workspace order and names
  (the short name from a title, checking the name patterns and the
  standing list; `TIDE_WORKSPACE`'s sanitizing is `tide-grant`'s, tested in
  `cmd/tide-grant` and `bin/tide_test.sh`), the light/dark boundaries
  (schedule, sunrise and sunset, manual flip expiry), and config loading (`.local`
  merge rules; a bad file keeps the last good settings). The QML only binds
  to them.
- **The accents add-on's logic in plain C++.** `fcitx5/accents_core.cpp`
  decides what each key does, and reads the table and settings, with no
  fcitx5 in it. `make test-accents` builds `accents_core_test.cpp` with
  the C++ compiler alone and runs it, from `make test` (§8.6).
- **The Borders settings on Plasma** (§8.5). `kdeborders_test.mjs` runs
  the command in `sh` against stand-ins for `kreadconfig6`,
  `kwriteconfig6` and `busctl`: what's written, nothing for another
  decoration, and KWin asked once per change. The integration test's
  Plasma step starts `kde.qml` with such stand-ins and expects the same
  of it. No KWin, KConfig or decoration runs in either.
- **Qt's JavaScript, not Node's.** Quickshell runs those modules in Qt's
  QML engine, which (checked on Qt 6.11; CI runs Ubuntu 26.04's Qt 6.10)
  has no object spread and none of
  the built-ins newer than ECMAScript 2016, such as `flatMap`, `at` or
  `Object.fromEntries`. Its regular expressions have no Unicode property
  escapes, lookbehind or named groups; those match nothing there rather
  than fail. `make test` parses each module with `qmllint`, runs the Node
  tests with those built-ins removed, and scans the modules for those
  regular expressions, so each mistake fails a test rather than the shell.
  `shell/integration_test.sh` also greps the modules and QML for `{ ...`,
  so an object spread fails even where `qmllint` isn't installed.
- **Declared before use.** Qt warns of a name a file uses above the line
  that declares it (`qt.qml.usedbeforedeclared`), even inside a function
  that runs later. A module-level `const` read before its line runs throws.
  `shell/compile_test.sh` compiles each module and QML file with
  `qmlcachegen`, Qt's own compiler, and fails on any such warning. It
  checks every file, where Quickshell warns only of those it loads.
- **The shell, the lock and the greeter load.** `shell/integration_test.sh`
  installs the shell as `make install` does, and starts it with `qs -c
  tide`, the lock with `qs -p .../lock.qml` and the greeter with `qs -p
  .../greeter.qml` under headless sway, a wlroots compositor
  with the layer shell and session lock they need. It fails when Quickshell
  can't load either, or when any of the shell's files reports an error as
  it starts. That covers every file's types and properties, the bindings of
  whatever exists at startup, and what they queue.
  - With `TIDE_SCREENSHOTS`, it also photographs each face once loaded
    (`grim`, on the headless screen). CI keeps those as a `screenshots`
    artifact, so a layout change can be looked at without a session.
    Nothing compares them: a picture that differs isn't a failure.
- **The bar takes in Hyprland's data.** In that test, Hyprland's IPC is a
  stand-in (`shell/hyprland_stand_in.py`) with three workspaces of windows,
  a special workspace and a fullscreen window. It also has a script of
  events: focus moving, tide's layout and attention announcements, and a
  reload. So the bar's workspaces, window icons, title and layout symbol
  are built and rebuilt from them.
  - The stand-in answers only when the test drains it. The test alternates
    an IPC round trip with a drain until a drain finds nothing waiting.
    Then every request the shell made has been answered and taken in, with
    no timed wait.
  - The test fails if the shell never asks for the windows or never listens
    for events.
- **The shell takes in tidewm's data.** The test loads the shell once more
  in tidewm's session (§5.3), on a stand-in for tidewm's IPC
  (`shell/tidewm_stand_in.py`) with the same kind of fixtures: workspaces
  with a home and a name with a comma, windows tiled, floating, minimized,
  fullscreen and X11, and a script of window, workspace, monitor, layout
  and input events, one of them renaming home.
  - Quickshell's I3 module sends its requests on the connection it
    listens on, so a connection that starts by subscribing waits for a
    drain, as Hyprland's requests do.
  - The shell runs the real `tide-msg`, whose connections the stand-in
    answers at once, from the same fixtures. It splits commands at a `;`
    outside double quotes, as tidewm does, takes only the command words
    tidewm's `docs/ipc.md` lists, and only `[con_id=N]` criteria, and
    refuses anything else as tidewm would.
  - The test fails unless the shell asks for the workspaces and monitors,
    listens for window events, asks `tide-msg` for the tree, writes each
    of tidewm's settings files and has tidewm reload them, keeps home, and
    names home `in` again after the rename. It fails if the shell runs
    `hyprctl` there, or makes any request of Quickshell's Hyprland module,
    which says so in its log.
  - The events end by opening a window on the workspace the fixtures keep
    focused, and focusing it, so the test then calls Super+Z's minimize,
    and fails unless the shell asks tidewm to minimize that window, by its
    container: it followed the window events.
  - The lock loads there too, and fails unless it listens for tidewm's
    input events and asks `tide-msg` for the keyboard as it starts and
    again once the input event is played, for its layout's name, and asks Hyprland
    nothing.
  - `hyprctl` is a stand-in too, from the same file, and answers at once
    from the same fixtures. The bar asks it for the window focused at
    startup, the lock and the greeter for the keyboards.
  - The shell also calls the focus guard through it twice at startup: to
    replay the waiting windows, and to set the marked windows' order. They
    get its `ok` only in the two forms `MarkData.qml` writes, and only for
    functions `hypr/tide/focus.lua` defines. Any other `eval` fails, as it
    would in Hyprland.
  - `gsettings` and `nmcli` are stand-ins too
    (`shell/gsettings_stand_in.sh`, `shell/nmcli_stand_in.sh`), each
    checked against Ubuntu 26.04's packages.
  - The shell sets the color scheme and GTK theme through `gsettings`. In
    gsettings-desktop-schemas 50.0, `color-scheme` is an enum of
    `default`, `prefer-dark` and `prefer-light`. GLib 2.88's `gsettings`
    refuses any other value: "The provided value is outside of the valid
    range", exit 1. The stand-in does the same.
  - The shell lists NetworkManager's connections through `nmcli`, and the
    list has a VPN that's up, so the bar draws its lock. The nmcli(1)
    manual in NetworkManager 1.54.3 says to call it as `LC_ALL=C nmcli` in
    a script, and that terse output escapes `:` and `\` by default. So the
    stand-in lists only in the C locale, and one name has an escaped colon.
  - Each starts a monitor too. The stand-ins' monitors report nothing and
    wait for the shell to end, under a command line that no longer names
    the test's wrappers, so settling doesn't wait on them. What the shell
    does with a monitor's line isn't covered.
  - The test fails if the shell, the lock or the greeter never makes one
    of those calls, each told apart by its arguments. It also fails if the
    title, a layout's name, the focus guard calls, `gsettings` or `nmcli`
    warn of anything.
- **The bar's clocks are drawn.** The shell's own commands are on its PATH
  in that test: `tide-tz`, built for the run, and a stand-in `tide-sysmon`.
  So the clocks get their zones from tzdata and are drawn.
  - The stand-in's probe is fixed and names no sensors. So the system
    monitor parses a probe, but reads no sensor files: the shell reads
    those in the background, which the test can't wait on.
  - Local time is New York's, one of the default clocks, so it is hidden
    as local.
  - The shell reads its clock files in the background, and runs `tide-tz`
    only then. So the test first waits for the shell to make each call it
    expects, and fails if one doesn't come in time.
  - Each settle pass first waits until every one of those commands has
    ended and Quickshell has reaped it, then takes the IPC round trip. So
    the round trip means their output has been taken in.
  - A pass in which another of them started goes round again. Qt 6.10
    starts a process with vfork semantics (`clone` with `CLONE_VFORK`,
    seen with strace), so a started command is already running its
    wrapper by the time the shell goes on.
  - The test fails if the clocks or the system monitor warn of anything:
    their inputs are all fixed.
  - Data from a timer, or from any other command, isn't covered.
- **Every icon loads.** Quickshell logs an icon it can't load, and draws
  a placeholder for it. The test fails on that log line, so it needs
  the Adwaita icon theme installed.
- **Notifications arrive.** With `notify-send`, the same test runs the shell
  as the notification server (`TIDE_NOTIFICATIONS=1`). It sends one
  notification whose icon no theme has, and one critical one. The server
  must answer each with an id and keep both in its history. Their popups
  must load with no icon missing.
- **Where it runs.** CI builds the Quickshell release `setup`
  installs, and runs it on Ubuntu 26.04's Qt. Elsewhere it's skipped
  without `qs`, `sway`, `python3` or Go. Its checks for a fractional
  `font.pixelSize`, and for the icon theme pragma (§15), run everywhere.
  A missing pragma also fails the load, as icons that won't load, but
  that check needs `qs`.
- **The launcher runs an app.** With wtype, the same test opens the
  launcher over IPC and types the name of an app only it installs,
  "Café Probe", as `cafepro`. Enter must run that app through `tide
  launch`, which a stand-in on the shell's PATH records. That checks the
  launcher takes the keyboard, has the apps on its first opening, and
  matches without the accent in Qt's engine.
- **The greeter logs in.** With wtype, the same test runs the greeter on
  a stand-in greetd (`shell/greetd_stand_in.py`), which speaks greetd
  0.10.3's IPC and takes a password of the test's own. The greeter must:
  - turn down a wrong password;
  - on the right one, ask greetd to start tide, with the environment
    pam_systemd reads;
  - remember that login, and exit.

  `tide-greeter` runs over stubs, and its Hyprland config against a stub of
  the `hl` API, which also runs the command it starts the greeter with.
- **The lock unlocks.** Given the password of the user running it, the same
  test types into the lock with wtype: a wrong password, then the right
  one, at once. PAM must turn down the first, and the lock must unlock and
  exit on the second, which also checks that keys typed while PAM checks
  are kept. CI gives root a password in its throwaway container, and
  installs the lock's PAM service. Elsewhere this step is skipped.
- **Clock fixtures.** Instants on both sides of every 2026–2027 US and EU DST
  change, asserting each zone's abbreviation and day offset. The `GMT+1`
  trap is a named test.
- **Lua layout geometry** runs against a stub `ctx` with ultrawide, 16:9,
  and 32:9 areas and 1–6 windows.
- **Left and right** (§6.6). `direction_test.lua` runs the rule on
  made-up monitors: side by side, a laptop panel with two stacked on its
  right, an empty one, and none past the last. `layout_test.lua` runs
  `focus_side` and `move_side` against a stub `hl` with two monitors,
  including a scaled one, a fullscreen one, and where a moved window lands.
- **Workspaces across monitors** (§6.5). `span_test.lua` runs the model
  on made-up monitors: the parts' names both ways, a switch's order, a
  display unplugged and plugged back, the lid closed and opened, and a
  window moved to another monitor on purpose.
- **Session.** `hypr/hyprland_test.lua` runs tide's Hyprland config against
  a stub of the `hl` API, and asserts it starts only the splash and `uwsm
  finalize` (§5.4). `greeter/hyprland_test.lua` runs the greeter's config on
  the same kind of stub. `session/session_test.sh` checks what each session
  entry runs. `doctor` has its own tests over recorded `busctl` and
  `systemctl` output, and `tide-sysmon` runs over a fake `/proc` and `/sys`.
- **The focus guard and pinned apps.** `focus_test.lua` and
  `pinned_test.lua` run `hypr/tide/focus.lua` (§14.3) and
  `hypr/tide/pinned.lua` against a stub `hl`.
- **Configs and inputs.** `tidewm/config_test.sh` checks tidewm's config
  binds the names `hyprland.lua` does (§6.8), as tidewm reads the file.
  `hypr/tide/input_test.sh` runs `apply-input.sh`, `next-layout.sh` and
  `watch-input.sh` (§16) against fakes of `hyprctl`, `tide-msg` and
  `udevadm`. `hypr/hypridle_test.sh` checks `hypridle.conf`'s listeners,
  timeouts and commands (§10).
- **The installer.** The `install/tide-setup_*_test` scripts run the
  installer against mocks, one part each: packages, Quickshell, the
  checkout and units; Hyprland; tidewm; fcitx5; the greeter, its PAM stack
  and modules; greetd and its unit; and the splash. One reads greetd's PAM
  stack against the machine's own libpam. `install/pins_test.sh` checks
  `install/pins` and `deps.lock`, and `plymouth/theme_test.sh` the boot
  splash's theme as Plymouth reads it.
- **Scripts.** `screenshot_test` covers the Wayland argument parsing with
  stubbed `grim`/`slurp`/`wl-copy`, in the repo's existing `*_test` style,
  plus two captures in the same second getting distinct names.
- **The network agent** (§5.6). `go test` runs `tide-agent` on a private
  bus from `dbus-daemon`, against stand-ins for NetworkManager's
  `AgentManager`, the Secret Service, systemd's unit and a VPN plugin's
  auth dialog: a request in, the right fields out, the shell's answer back
  as NetworkManager's secrets, a cancel each way, standing aside while
  nm-applet's name is owned, and nothing logged that held a secret. The
  shell's routing (popover, prompt, notification, locked, missed) is
  plain JavaScript under `node --test`. Neither NetworkManager nor BlueZ
  runs in CI, so the live check is §5.6's step 5.
- **Mocks.** `make mocks` fails on any resource that doesn't load, so CI
  can run it to catch broken pages. The PNGs aren't compared pixel for
  pixel.

## 21. Open questions

Named workspaces (§6.5) leave this open. Deferred work, with its notes, is
in `TODO.md`.

- **More workspaces than the bar's left side holds.** The bar cuts names at
  16 characters, but has no rule yet for when they still don't fit.

**Decided in review of this spec:**

- **Monitors:** a workspace spans every monitor, each with its own part,
  and a part with nothing on it shows the wallpaper and the bar
  (2026-11-01, §6.5). Moving between monitors uses tide for macOS's keys
  (§6.6, mikelward/tidemo#90).
- **Named workspaces:** the standing ones first, home (`in`) first of
  them, holding mail, chat, calendar and music; a window opened on home
  asks for a workspace, and Esc closes it;
  an empty workspace is removed once you leave it (§6.5).
- **One switcher:** a tap of `Super` or `Super+Space` opens it on the
  launcher, `Super+A` on Attention, and `Tab` reaches the rest. `Super+Tab` flips
  between home and the last other workspace, `Super+Home` goes to home,
  and `Super+End` to the last workspace other than home (§6.6, §8).
- **Nothing steals focus:** only what you asked for takes the keyboard (the
  app you're in, what you just launched, the launcher). Everything else is
  marked urgent, and `Super+A` lists it (§14).
- **Clock labels:** `SF` / `NYC` / `LON`, with abbreviations in the popover
  (§7.3). Local is always last, and a listed zone that is the local zone is
  hidden, unless Hide a zone that's the local one is off.
- **Per-machine settings** live in `.local` overrides (§16.1).
- **Light and dark** switch automatically, light 07:00–19:00 by default
  (§15).
- **Fonts:** Inter for UI and Ubuntu Mono for code (§15).
- **Suspend on AC:** off by default. After idle the displays just turn
  off; on battery it suspends after 30 minutes (§10). The Idle page's
  "Sleep when plugged in" turns it on.
- **File manager:** Nautilus, with yazi kept for keyboard use (§16.2).
- **The old stack:** once M5 lands, the sway config and the
  waybar/swaync/fuzzel/hyprlock configs are deleted from `conf`. KDE Plasma
  is the fallback if tide breaks (§5.5).

§21.1 records how tidewm came about, and what's left before it could
replace Hyprland. §21.2 records a later option. Neither is an open M1
question: Hyprland stays the baseline M1 accepted.

### 21.1 Deferred exploration: a dwl fork instead of Hyprland

**Status** (2026-11-14): the fork exists, as
[mikelward/tidewm](https://github.com/mikelward/tidewm), and runs tide's
login screen and its tidewm session beside Hyprland's (§3.6). tide ships that session, its
config (`tidewm/tide.conf`), the settings pages' tidewm files (§16.1) and
`tide-msg`, and the installer builds tidewm. tidewm already has runtime
config in sway's syntax, sway's IPC, tide's workspaces and layouts in C,
which answer **Layouts in C**, **An IPC of our own** and **Reloading config
without a restart** below. Hyprland stays the default. What's still open
is whether tidewm replaces it. The rest of this section is the case as it
was made before tidewm was built.

Hyprland 0.57 stays the plan (§3.1). Getting it onto Ubuntu 26.04,
though, means building it from source, since Ubuntu ships 0.53.3. That takes
GCC 16 (0.57.1 is C++26, and uses libstdc++ 16's `std::ranges::starts_with`)
and the pinned projects in `deps.lock`'s `hyprland` group, twelve as of
2026-11-14: `wayland-protocols`, eight hyprwm libraries and tools, re2,
glaze and Hyprland itself. re2 joined on 2026-11-02, when Debian
testing's libre2, built against an older abseil than its headers, stopped
Hyprland linking. Debian 13 can't build it at all (GCC 14, xkbcommon 1.7 and
no Lua 5.5, against 0.57.1's GCC 16, xkbcommon 1.11 and Lua 5.5). Debian
testing has packaged Hyprland 0.56.2 since 2026-08-11. Hyprland also changes
and regresses often. The alternative under consideration is **a tide fork of
dwl**, the dwm-style wlroots compositor (about 3,400 lines of C), built on a
wlroots version we pin and build ourselves.

The fork lives in its own repository,
[mikelward/tidewm](https://github.com/mikelward/tidewm): upstream dwl's history
(from [Codeberg](https://codeberg.org/dwl/dwl)), with tide's changes
on top of a release tag. It keeps dwl's GPL-3.0-or-later license, so keeping
it out of this Apache-2.0 repository keeps each repository under one license.

The facts below that are linked under Sources (dated 2026-09-29) were
checked. Everything else here is a judgment from discussion, not checked
against a pinned release: wlroots' and Hyprland's reputations, dwm patches
such as `centeredmaster`, scenefx, and what niri, sway and KWin can do beyond
§3.1's table. Checking those that matter is part of the next steps.

**For dwl:**

- **Stability, correctness, security.** A small C codebase on wlroots, which
  is conservative and widely used, against Hyprland's large C++ codebase and
  its churn.
- **Build.** One pinned wlroots, a single meson project built from ordinary
  distro packages, plus a `make` for dwl,
  run the same way on every distro (Debian, Ubuntu, Fedora). No C++26, no
  hyprwm chain. A fork of dwl ties each dwl release to one wlroots version,
  and Ubuntu 26.04 ships wlroots 0.19.2 while dwl 0.9 needs 0.20, so the
  distro's wlroots can't be relied on. Its packages meet every minimum
  wlroots 0.20.2 names, though (wayland 1.24.0, wayland-protocols 1.47,
  libdrm 2.4.131, xkbcommon 1.13.1, pixman 0.46.4, libinput 1.31.1, libseat
  0.9.2, libdisplay-info 0.3.0, meson 1.10.1), so the one pin builds from
  them with the default GCC. Where a distro falls short, wlroots carries
  Meson wraps for wayland, wayland-protocols, libdrm, xkbcommon, pixman,
  seatd, libdisplay-info and libliftoff, which build that piece too.
  Those wraps follow each project's `HEAD`, so the installer doesn't use
  them: `deps.lock` pins the five Debian 13 lacks, and each builds only
  where the distro's is older (`install/wlroots`).
- **Layouts in C.** dwm's layouts are the model for §6.1. Tile and monocle
  are built in, and three-column is dwm's `centeredmaster`. Our layouts live
  in their own file, included from `config.h`, without touching `dwl.c`.
- **Dimming** (§6.2) is a translucent rectangle over each unfocused window in
  the wlroots scene graph, about 30 lines. No effects library is needed.
  Nor is one for fades and windows' shadows, tidewm's own
  `effects.h` (maintainer, 2026-11-13). Blur and rounded corners would need
  scenefx.
- **Tap Super** (R14) and the focus guard (§14.3) become our own C, instead
  of waiting on Hyprland's main branch and its Lua API.
- **Resize** is Super+drag: floating windows have it built in, and dragging
  the master split is a small, well-known dwm patch.

**Against dwl:**

- **Single-window capture.** Two separate paths, checked separately:
  - **Meet sharing** of one window or a whole screen (§12) goes through the
    portal: `xdg-desktop-portal-hyprland` today, `xdg-desktop-portal-wlr` on
    a fork. xdg-desktop-portal-wlr has shared single windows since 0.8.0,
    through `ext-image-copy-capture`, and takes an external chooser command.
    It shares monitors and windows, which is all §12 needs.
  - **`grim -T` window screenshots** (§13) don't use the portal. grim asks the
    compositor directly, through its toplevel list and the
    `ext-image-copy-capture` protocols, so the fork itself must expose them.
    sway does, through wlroots' `ext_foreign_toplevel_list_v1`,
    `ext_image_copy_capture_manager_v1` and toplevel image-capture sources, so
    a fork would wire up the same.

  **This is the deciding question.**
- **We maintain a compositor.** A few thousand lines of C, and a port for
  each wlroots release we move to. (The "writing a compositor" non-goal in
  §1 wasn't from the brief, and would go.)
- **An IPC of our own.** Every contract this spec has with Hyprland moves
  onto the fork: its commands and queries (`hyprctl`, the bar's
  `Quickshell.Hyprland` reads and `dispatch()`), its event socket (`urgent>>`,
  `screencast>>`, the layout's `custom>>` events), and its Lua (`hl.`). They
  run through the bar, launcher, screenshots, idle and lock, focus grants,
  live settings and doctor. The fork has to replace each one, not just the
  bar's view of workspaces, so the complete list isn't kept here: it is in
  [`docs/compositor.md`](docs/compositor.md), step 4 below.
- **Reloading config without a restart** (principle 4): dwl's config is
  compiled in, and a Wayland compositor can't restart under its apps. Tunables
  and key bindings would move to a runtime file the fork reads, so only code
  changes need a new session.

**Rejected alongside:** niri (scrolling columns, not dwm layouts; no
minimize or scratchpad), sway (layouts need an IPC daemon that rearranges
windows after the fact), and KWin with Krohnkite. The KWin rejection rests on
the maintainer's own use, not a tracked bug or a pinned version: crashes, and
windows falling out of the tiling when a dialog opens. It is an unverified
local observation.

**Next steps, if pursued,** before rewriting §3.1. The first three use the
sources, then a test session on wlroots 0.19/0.20:

1. Check that xdg-desktop-portal-wlr shares a single window and a whole
   screen in Chrome, through §12's own `tide-share-picker` rather than the
   portal's chooser. The picker reads xdph's `XDPH_OUTPUT_SHARING_LIST` and
   `XDPH_WINDOW_SHARING_LIST` and answers in xdph's `[SELECTION]` format, so it
   needs an adapter for xdpw. Run all of §12's flows end to end: the focused
   window as the default, preselecting the last choice, and the restore
   flag.
2. Check that a dwl build exposing the toplevel and `ext-image-copy-capture`
   protocols takes `grim -T` screenshots of the focused window, found through
   the fork's IPC, which is §13's whole Alt+Print flow.
3. Re-check the Debian 13 toolchain above. Done for Ubuntu 26.04 (under
   **Build**) and for Debian 13 and testing (below).
4. List everything the spec needs from the compositor, with the fork's
   replacement for each and a check for it. That covers every Hyprland
   contract (`hyprctl` commands, IPC events, Quickshell Hyprland calls, Lua
   hooks) and every Wayland protocol and behavior the design relies on
   (layer-shell panels, session lock and its crash recovery, the workspace
   model, focus and activation). That list becomes the fork's acceptance
   test. It is [`docs/compositor.md`](docs/compositor.md), and on
   2026-11-02 each row was checked against dwl 0.9's source: of 39 rows, 5
   already work, 21 work in part and 13 not at all. The biggest new work is
   the IPC with its Quickshell module, the focus guard, a shared workspace
   pool in place of dwl's per-monitor tags, and runtime config with reload.

**Steps 1 and 2, from the sources** (checked 2026-11-02, under Sources).
Nothing ran: Chrome, a dwl session and Quickshell on dwl are still
untested.

- **Window share: covered.** xdg-desktop-portal-wlr 0.8.5 shares one window
  when the compositor offers `ext-foreign-toplevel-list-v1`,
  `ext-image-copy-capture-v1` and both capture-source managers, output and
  toplevel. dwl 0.9 already creates all four. wlroots 0.19, Ubuntu 26.04's,
  has no toplevel source, so the fork needs 0.20. dwl leaves a window's
  popup menus out of its capture, where sway adds them.
- **The picker: an adapter.** With `chooser_type = dmenu`, xdpw runs
  `chooser_cmd`, writes one line per source to its stdin (`Monitor: <name>
  <description>`, `Window: <title> (<identifier>)`), and takes back one of
  those lines. Nothing back means cancel. Which kinds arrive says whether the
  app asked for screens or windows, which xdph never tells the picker. A
  window's key becomes wlroots' identifier, 32 hex digits, so the fork's IPC
  must publish it for every window. xdpw waits for the chooser in its only
  loop, so a share already live may stall while the dialog is open
  (inferred, untested).
- **Restore flag: missing.** xdpw grants a restore token only from its own
  `XDPW_PERSIST_MODE` environment variable, for every app at once, and
  writes restore data only for monitors, so a window share never gets one.
  Asking per share needs an xdpw patch (its own TODO). Until then tide
  leaves the variable unset, which never persists.
- **`grim -T`: covered.** grim 1.5.0 finds the window whose identifier
  matches `-T` in the toplevel list and captures it through the toplevel
  source, both of which dwl 0.9 offers. dwl's only IPC, its status lines,
  doesn't print the identifier, so the fork adds it.

So the deciding question passes. Window sharing and window screenshots work
on dwl 0.9 as it stands. Only the restore flag needs code of our own, in a
patched xdpw.

**Decided** (2026-11-02): a window share is enough for Meet. Until xdpw asks
per share, every share prompts, since the restore flag has nothing to set.

**Step 3, Debian** (checked 2026-11-03, under Sources):

- **Debian 13** can't build Hyprland 0.57 (above). For a dwl fork, its
  packages fall short of five wlroots 0.20.2 minimums: wayland 1.23.1
  (needs 1.24.0), wayland-protocols 1.44 (1.47), libdrm 2.4.124 (2.4.129),
  xkbcommon 1.7.0 (1.8.0) and pixman 0.44.0 (0.46.0). wlroots carries a Meson
  wrap for each, so it still builds, with GCC 14. Its xdg-desktop-portal-wlr
  0.7.1 can't share a window and its grim 1.4.0 has no `-T`, so both would be
  built too.
- **Debian testing** packages wlroots 0.20.2, xdg-desktop-portal-wlr 0.8.4
  and grim 1.5.0, so a fork there builds only itself.

**What an alternative may build on** (decided 2026-11-03): each piece must
have been in Debian testing for six months, or have an open-source license
GitHub recognizes. Licenses were checked with GitHub's API and with
licensee 10.1.0, the detector GitHub runs, locally.

- **dwl's dependencies qualify by mid-December.** wlroots lives on
  freedesktop's GitLab and reached testing on 2026-06-08 (0.20.0), so 0.20
  qualifies from 2026-12-08. grim 1.5.0, for `grim -T`, qualifies from
  2026-12-05. xdg-desktop-portal-wlr's window sharing (0.8.1, in testing
  since 2026-01-16) already does.
- **The fork itself needs a license GitHub recognizes, and dwl's isn't.**
  GitHub reports NOASSERTION for dwl and for mikelward/dwl. dwl's `LICENSE`
  starts with dwl's own header before the GPL text, so it matches no
  license, and `LICENSE.dwm` and `LICENSE.tinywl` match none either.
- **A fork can fix that.** With `LICENSE` holding only the GPL-3.0 text, and
  dwl's header and the dwm, sway and tinywl notices moved to `NOTICE`, a name
  licensee doesn't read, licensee reports GPL-3.0 with 100% confidence. The
  notices still ship: MIT asks that they be included, not where. That is a
  reading, not legal advice.
- **MangoWC fails, and a fork of it inherits a gap.** Its `LICENSE` has the
  same kind of header, so GitHub reports NOASSERTION. On 2026-07-04
  (`d8b1cbd`) it deleted `LICENSE.dwl`, `.dwm`, `.sway`, `.tinywl` and
  `.wlroots`, while `LICENSE` and `src/common/util.c` still point to them.
  A fork would have to restore them.
- **river fails both ways** (§21.2): it isn't in Debian, and its Codeberg
  repository carries four licenses, which licensee can't reduce to one.

**MangoWC as the fork's base** (read 2026-11-03, not checked row by row). It
is dwl grown to about 40,700 lines of C, against dwl 0.9's 4,700 with its
headers. It already
has an IPC (`mmsg`), runtime config, ext-workspace,
wlr-foreign-toplevel-management, window capture, and many layouts,
`center_tile` and `monocle` among them, and it draws with scenefx. That covers
two of the four biggest pieces of new work in
[`docs/compositor.md`](docs/compositor.md). But a fork would carry about
nine times the code, follow a fast-moving upstream, and repair its licenses
first, so dwl stays the proposed base.

### 21.2 A possible later iteration: our own window manager on river

A later tide may own its window management without owning a compositor:
river runs the compositor, and tide's own window manager, a separate program,
makes every policy decision. It waits until river exposes what tide needs
(below). Until then Hyprland stays, and this is not built.

**Why it appeals:**

- **One license.** river is GPL-3.0-only, but tide would only run it, as it
  runs Hyprland today. Its protocols are MIT, and the window manager is our
  own program in its own repository, so it can carry one Apache-2.0
  `LICENSE`. A dwl fork can't be Apache-2.0: it stays GPL-3.0, and it keeps
  MIT and CC0 notices for dwm, sway and tinywl. Kept as license files, they
  leave GitHub naming no license; moved to `NOTICE`, it names GPL-3.0
  (§21.1). river itself fails §21.1's rule for what an alternative may
  build on: it isn't in Debian, and licensee finds four licenses in its
  repository (0BSD, CC-BY-SA-4.0, GPL-3.0-only and MIT), not one.
- **No compositor to maintain.** Rendering, wlroots ports and the protocols
  are river's. We write the policy, so it's far less code than a compositor
  started from tinywl, the fallback if river stalls.
- **Any language.** We'd use Go, which tide already uses for `tide-grant` and
  `tide-tz`.
- **It fits tide's design:**
  - The window manager owns focus outright, so the focus guard (§14.3) stops
    fighting a compositor rule. Its process ancestry reads each window's
    `unreliable_pid` (`river-window-management-v1`, since version 2). That
    PID can be reused, as Hyprland's `pid` can, so it stays a focus
    decision, never a security one.
    A click on a window cancels a grant through `window_interaction`,
    which reports a button press without taking it from the app. Those
    events don't cover tide's own layer surfaces (the bar, popovers,
    notifications), and typing has no such event at all (below).
  - The layouts (§6.1) are ours.
  - Minimize is in the protocol: apps can ask, and the window manager hides
    and shows windows.
  - Pointer operations report live deltas, so dragging to resize a tiled
    window is ours to write.
  - river tells the window manager how many captures are running per window
    and per output. That counts screenshots too, so the Sharing pill (§7.4)
    still keys on a live PipeWire stream (§12); the counts can only name
    what a share is capturing.
- **Restartable.** The window manager can be restarted or swapped without
  restarting the session or any app; a crash in it closes nothing. river
  doesn't remember which workspace a window was on, so the window manager
  saves that and each workspace's layout, keyed by river's window
  `identifier`, and puts windows back where they were when it restarts.

**What it waits for:**

- **Activation.** river 0.4.8 drops xdg-activation requests from windows
  (a TODO in its source). Its maintainer's own issue, "Expose xdg-activation
  information to window managers", is open, and in January 2026 the
  maintainer wrote that it will be exposed "eventually". Without it, an
  app's own request for attention is lost: tide can't mark it (§14.1), and
  an app can't raise its own window. A notification click would still bring
  its app up, through tide's fallback to the app's most recent window.
- **X11 activation too.** river 0.4.8 doesn't listen for an Xwayland
  window's `_NET_ACTIVE_WINDOW` request at all (`XwaylandWindow.zig` has no
  `request_activate` listener), so river#1281 has to cover that path as
  well, or it is a second thing to wait for (§14.1 covers X11 apps).
- **Dialog metadata.** river 0.4.8's window-management protocol tells the
  window manager a window's parent and size hints, so a dialog with a
  parent or a fixed size floats, but not whether it is modal or an X11
  dialog, utility or splash window. Without those, a parentless modal
  dialog or a typed X11 one tiles unless its class or title gives it away,
  which §6.4 doesn't allow. River has to expose them, or this waits too.
- **Input activity.** The focus guard drops a launch grant once you type
  or click anywhere (§14.3), so the window manager has to see every key
  press and every button press, wherever it lands, in river's own order.
  river 0.4.8 reports only some of them:
  - `window_interaction` covers clicks on windows, but a click on a layer
    surface such as the bar, or on bare wallpaper (the margin around a lone
    window, §6.1), isn't reported at all.
  - `river-xkb-bindings-v1` reports only keys that trigger a binding; every
    other key goes straight to the focused window, and binding every key
    would eat it. So a slow window could take focus mid-word.
  - The shell can't stand in by reporting clicks over the window manager's
    IPC: that isn't ordered with river's manage sequence, so the click can
    arrive after a new window has already taken the grant. river orders its
    own interaction events for exactly this reason.

  River has to report every key and button press in its sequence, without
  consuming them, or this waits too.
- **Capture exclusion.** §12 shows the launcher and notifications black to
  the far end of a screen share, while they stay visible on your
  own screen. Hyprland does that with `no_screen_share`. river 0.4.8 has no
  way to mark a surface for that: `river-layer-shell-v1` sets focus,
  exclusive area and the default output, and the window-management
  protocol's capture events only count sessions. Only the compositor can
  black something out of what it hands the portal, so river has to add it,
  or this waits too.
- **Capture checks.** `grim -T`, screen and region screenshots, and window and
  monitor sharing through xdg-desktop-portal-wlr. `tide-share-picker` needs an adapter, as in §21.1: xdg-desktop-portal-wlr
  0.8.4's chooser gets no list of windows and outputs, and takes only
  `Monitor: <name>` or `Window: <identifier>` back, while the picker reads
  xdph's lists and answers `[SELECTION]`. Without it, every choice reads as
  a declined share.
  §12's "let this app reuse the choice" checkbox needs xdpw patched or
  replaced too: 0.8.4 takes persistence only from the process-wide
  `XDPW_PERSIST_MODE` (letting the chooser decide is a TODO in its source)
  and returns restore data only for a monitor, so the adapter has no way to
  pass the checkbox on, and a window share can't be restored.
  The Sharing pill (§7.4) also had to learn the new portal's streams: it
  matched only xdph's `xdph-streaming-*`, and xdg-desktop-portal-wlr 0.8.4
  names its streams `xdpw-stream-*`. It matches both now. The session
  also has to route to it: `tide-portals.conf` goes from `hyprland;gtk` to
  `wlr;gtk`, `setup` installs xdg-desktop-portal-wlr, and the session test
  and doctor expect it. It costs nothing. If it's missing, crashed or too
  old, Meet's share and the portal's screenshots fail with no picker, while
  tide's own `grim` screenshots still work; doctor names which it is.
  river provides the capture protocols; these flows haven't been tried on it.

**What to know first:**

- **No AI in contributions.** river forbids LLM-assisted patches, bug
  reports and comments. Using river is unaffected, but anything we need
  upstream we wait for, unless a person researches and writes the request
  without AI.
- **One main developer.** The maintainer wrote 286 of the 320 commits on
  `main` in the year to 2026-09-23 (see Sources), so river's protocols are our whole contract with it. That is more than
  window management: key bindings come through `river-xkb-bindings-v1`;
  keyboard and pointer settings through `river-xkb-config-v1`,
  `river-input-management-v1` and `river-libinput-config-v1`; and the
  window manager must bind `river-layer-shell-v1`, or river closes every
  layer surface, which is the whole shell. All are MIT, in river 0.4.8.
- **Outputs are a companion's job, not the window manager's.** river 0.4.8
  provides wlr-output-management and wlr-output-power-management, and its
  man page suggests kanshi for output configuration.
  - **Per-output settings** (§16) need a client of the first: kanshi, or
    our own.
  - **The lid** (§6.5) needs more than that. kanshi picks a profile from
    which outputs are connected, and a closed lid leaves the panel
    connected, so kanshi alone never turns it off. A small lid listener
    on logind's `LidClosed` has to tell the output client to disable and
    re-enable the panel; river 0.4.8 has no switch or lid event of its
    own.
  - **Idle screen-off** (§10) needs a client of the second, `wlopm` in
    place of Hyprland's `dpms` dispatch.
  - **Cost:** none in money; Ubuntu 26.04 packages `wlopm` 1.0.0 and
    `kanshi` 1.9.0, so `setup` installs them. `wlopm` runs once per
    idle step; kanshi and the lid listener are resident, two more
    processes for `tide doctor` to check.
  - **When one fails:** without `wlopm` the screens never turn off: the
    session locks at 5 minutes as usual, and the lock screen then stays lit,
    on AC indefinitely and on battery until the 30-minute suspend (§10).
    A lit lock screen is easy to mistake for working; without kanshi, outputs keep river's defaults; without
    the lid listener, closing the lid leaves the panel on and its
    workspaces stay there. Each fails quietly unless doctor checks it, so
    it would, separately.
- **Building it** needs Zig 0.16 and wlroots 0.20, and `-Dxwayland`, which river's
  default build leaves out; without it no X11 app runs. Ubuntu 26.04 ships Zig
  0.14 and wlroots 0.19.2; Debian is not checked. That's a smaller pinned build than Hyprland's (§21.1).
- **Cost and failures.** river costs nothing in money. Its failures are
  Hyprland's today:
  - a missing or broken river build means the session doesn't start;
  - a river crash disconnects every app, so their windows close and
    unsaved work is lost.

  The window manager is the part that can crash and close nothing (above),
  but the desktop stalls until it's back: river leaves window policy to it,
  so new windows aren't shown, and focus and tide's key bindings do
  nothing. It costs nothing. It runs as a user unit that restarts it on
  failure, the session test expects it, and doctor reports it when it isn't
  running.

**When river has all five (activation, X11 activation, dialog metadata,
input activity, capture exclusion),** before any switch:

1. A prototype window manager in Go: tile and monocle, focus only by grant,
   minimize, dimming, an IPC for the shell, and layer shell, so the bar,
   launcher and notifications appear. It runs on a river built with
   `-Dxwayland`, and an X11 app runs on it.
2. The capture flows above, run end to end, and the lid and idle
   screen-off through those output clients and the lid listener.
3. The list of what tide needs from the compositor
   ([`docs/compositor.md`](docs/compositor.md)), each item with river's
   replacement and its check passing.

## Sources

Checked 2026-09-28, against these releases:

- Hyprland 0.56.2: [releases](https://github.com/hyprwm/Hyprland/releases),
  [0.54 layout rewrite](https://github.com/hyprwm/Hyprland/releases/tag/v0.54.0),
  [custom Lua layouts](https://github.com/hyprwm/hyprland-wiki/blob/main/content/configuring/layouts/custom-layouts.md),
  [master layout](https://github.com/hyprwm/hyprland-wiki/blob/main/content/configuring/layouts/master-layout.md),
  [workspace rules](https://github.com/hyprwm/hyprland-wiki/blob/main/content/configuring/core/rules/workspace-rules.md),
  [XDG activation](https://github.com/hyprwm/Hyprland/blob/v0.56.2/src/protocols/XDGActivation.cpp)
- Quickshell 0.3.1: [source](https://github.com/quickshell-mirror/quickshell),
  [0.3.0 changelog](https://github.com/quickshell-mirror/quickshell/blob/master/changelog/v0.3.0.md)
- DankMaterialShell 1.6.2: [repo](https://github.com/AvengeMedia/DankMaterialShell),
  [screen-share DND](https://github.com/AvengeMedia/DankMaterialShell/pull/3316)
- AGS 3.1 / Astal: [ags](https://github.com/Aylur/ags), [astal](https://github.com/Aylur/astal)
- river 0.4 / river-classic 0.3: [river](https://codeberg.org/river/river),
  [filtile](https://github.com/pkulak/filtile), [wideriver](https://github.com/alex-courtis/wideriver)
- MangoWC 0.17: [layouts](https://github.com/mangowm/mango/blob/main/docs/window-management/layouts.md)
- niri 26.04: [layout config](https://github.com/YaLTeR/niri/blob/main/docs/wiki/Configuration:-Layout.md)
- Krohnkite: [repo](https://codeberg.org/anametologin/Krohnkite)
- xdg-desktop-portal-hyprland: [1.3.9 custom picker](https://github.com/hyprwm/xdg-desktop-portal-hyprland/releases/tag/v1.3.9)
- xdg-desktop-portal: [Settings portal](https://github.com/flatpak/xdg-desktop-portal/blob/main/data/org.freedesktop.impl.portal.Settings.xml)

Checked 2026-10-31, for §8.4's picker:

- cliphist 0.7.0 (`v0.7.0`, and 0.4.0 to 0.6.1 for when each change
  landed): [`cliphist.go`](https://github.com/sentriz/cliphist/blob/v0.7.0/cliphist.go)
  (`store`'s `CLIPBOARD_STATE` switch, the 5 MB limit, `-max-items` 750
  and `-max-dedupe-search` 100, the database's 0644 mode and 0700
  directory, `wipe`), [`CHANGELOG.md`](https://github.com/sentriz/cliphist/blob/v0.7.0/CHANGELOG.md).
  License: GPL-3.0.
- wl-clipboard 2.2.1 (`v2.2.1`):
  [`src/wl-paste.c`](https://github.com/bugaevc/wl-clipboard/blob/v2.2.1/src/wl-paste.c)
  (`CLIPBOARD_STATE` is `data` or `nil`); on `master`,
  [`src/wl-paste.c`](https://github.com/bugaevc/wl-clipboard/blob/master/src/wl-paste.c)
  (`sensitive` for `x-kde-passwordManagerHint`) and
  [`meson.build`](https://github.com/bugaevc/wl-clipboard/blob/master/meson.build)
  (2.3.0).
- KeePassXC 2.5.0 to 2.7.10:
  [`src/gui/Clipboard.cpp`](https://github.com/keepassxreboot/keepassxc/blob/2.7.10/src/gui/Clipboard.cpp).
- Bitwarden's desktop app (`main`):
  [`desktop_native/core/src/clipboard`](https://github.com/bitwarden/clients/tree/main/apps/desktop/desktop_native/core/src/clipboard),
  which pins arboard 3.6.1, whose
  [`src/platform/linux/wayland.rs`](https://docs.rs/crate/arboard/3.6.1/source/src/platform/linux/wayland.rs)
  adds the hint.
- Ubuntu 24.04's packages: wl-clipboard 2.2.1, cliphist 0.4.0
  (`apt-cache policy`).
- Unicode 16.0:
  [`emoji-test.txt`](https://www.unicode.org/Public/emoji/16.0/emoji-test.txt),
  [`UnicodeData.txt`](https://www.unicode.org/Public/16.0.0/ucd/UnicodeData.txt),
  [Unicode License v3](https://www.unicode.org/license.txt).

Checked 2026-10-31, for §6.5's named workspaces:

- Hyprland 0.56.2 (`v0.56.2`):
  [`src/helpers/MiscFunctions.cpp`](https://github.com/hyprwm/Hyprland/blob/v0.56.2/src/helpers/MiscFunctions.cpp)
  (`name:` selectors),
  [`src/state/WorkspaceQueryCore.cpp`](https://github.com/hyprwm/Hyprland/blob/v0.56.2/src/state/WorkspaceQueryCore.cpp)
  (named IDs from −1338 down),
  [`src/desktop/Workspace.cpp`](https://github.com/hyprwm/Hyprland/blob/v0.56.2/src/desktop/Workspace.cpp)
  (`persistent`, and the `createworkspacev2`, `destroyworkspacev2` and
  `renameworkspace` events),
  [`src/config/lua/bindings/LuaBindingsConfigRules.cpp`](https://github.com/hyprwm/Hyprland/blob/v0.56.2/src/config/lua/bindings/LuaBindingsConfigRules.cpp)
  (`hl.workspace_rule`'s `persistent` and `default`).
- uwsm 0.27.1:
  [`uwsm/main.py`](https://github.com/Vladimir-csp/uwsm/blob/v0.27.1/uwsm/main.py)
  (`app` starts a scope by default, through `systemd-run --scope`).

Checked 2026-10-01, for §5.4's autostart allowlist, and exercised with
systemd 255's `systemd-analyze verify` in `session_test.sh`:

- systemd 239: prefix drop-ins, so `app-.service.d/` applies to every
  `app-*.service` ([NEWS](https://github.com/systemd/systemd/blob/main/NEWS),
  "CHANGES WITH 239")
- systemd 243: `ExecCondition=`, where exit 1 to 254 skips the unit and 255
  fails it ([NEWS](https://github.com/systemd/systemd/blob/main/NEWS),
  "CHANGES WITH 243";
  [`systemd.service(5)`](https://github.com/systemd/systemd/blob/main/man/systemd.service.xml))
- systemd 246: `systemd-xdg-autostart-generator`, which names each entry
  `app-<desktop ID, unit-name escaped>@autostart.service`
  ([NEWS](https://github.com/systemd/systemd/blob/main/NEWS), "CHANGES WITH 246";
  [`xdg-autostart-service.c`](https://github.com/systemd/systemd/blob/main/src/xdg-autostart-generator/xdg-autostart-service.c))

Checked 2026-10-06, for §5.4's activatable-services check:

- dbus 1.16.2:
  [`dbus-daemon(1)`](https://gitlab.freedesktop.org/dbus/dbus/-/blob/dbus-1.16.2/doc/dbus-daemon.1.xml.in)
  (the standard session service directories; between two files in one
  directory the pick is arbitrary; `$XDG_RUNTIME_DIR/dbus-1/services`
  enforces strict naming and is never monitored) and
  [`bus/activation.c`](https://gitlab.freedesktop.org/dbus/dbus/-/blob/dbus-1.16.2/bus/activation.c)
  (with systemd activation, a file's `SystemdService` is sent to systemd,
  and its `Exec` isn't run)
- dbus-broker 37:
  [`src/launch/launcher.c`](https://github.com/bus1/dbus-broker/blob/v37/src/launch/launcher.c)
  (a service file needs `Name` but not `Exec`; on a user bus a misnamed
  one is loaded, with a warning, in any directory) and
  [`src/launch/service.c`](https://github.com/bus1/dbus-broker/blob/v37/src/launch/service.c)
  (activation starts the `SystemdService` unit, or a transient unit for
  `Exec`; a masked or missing unit fails it)
- The session bus's config:
  dbus 1.16.2's
  [`bus/config-parser.c`](https://gitlab.freedesktop.org/dbus/dbus/-/blob/dbus-1.16.2/bus/config-parser.c)
  and
  [`bus/config-loader-expat.c`](https://gitlab.freedesktop.org/dbus/dbus/-/blob/dbus-1.16.2/bus/config-loader-expat.c),
  and dbus-broker 37's
  [`src/launch/config.c`](https://github.com/bus1/dbus-broker/blob/v37/src/launch/config.c).
  An `<include>` or `<includedir>` is relative to the file naming it; an
  `<includedir>` takes its `*.conf` files, and a missing one is skipped;
  a missing `<include>` is an error unless `ignore_missing="yes"`. An
  element's text is used as is, untrimmed. A relative `<servicedir>` is
  relative to the file in dbus-daemon, but dbus-broker opens it as given
  ([`src/launch/launcher.c`](https://github.com/bus1/dbus-broker/blob/v37/src/launch/launcher.c)),
  from its working directory: a user unit's defaults to the home
  directory (systemd v258,
  [`systemd.exec(5)`](https://github.com/systemd/systemd/blob/v258/man/systemd.exec.xml),
  `WorkingDirectory=`), and `dbus-broker.service` sets none. Both buses
  read an `<include>` marked `if_selinux_enabled` only while SELinux is
  on, and resolve one marked `selinux_root_relative` against the policy
  root, asking libselinux for both.
- libselinux 3.9:
  [`enabled.c`](https://github.com/SELinuxProject/selinux/blob/3.9/libselinux/src/enabled.c)
  and [`init.c`](https://github.com/SELinuxProject/selinux/blob/3.9/libselinux/src/init.c)
  (SELinux is on when selinuxfs is mounted and `/etc/selinux/config`
  exists) and
  [`selinux_config.c`](https://github.com/SELinuxProject/selinux/blob/3.9/libselinux/src/selinux_config.c)
  (the policy root is `/etc/selinux/` plus the config's `SELINUXTYPE`,
  `targeted` by default)

Checked 2026-11-13, for §5.4's switch to dbus-broker:

- dbus-broker 37:
  [`src/launch/service.c`](https://github.com/bus1/dbus-broker/blob/v37/src/launch/service.c)
  (the launcher starts an activation's unit itself, watches systemd's
  `JobRemoved` for its job and the unit's `ActiveState`, and on a failed
  job or a `failed` unit resets the activation, which fails the pending
  requests)
- Ubuntu 24.04's `dbus-session-bus-common` 1.14.10:
  `/usr/share/dbus-1/session.conf` sets `service_start_timeout` to
  120000 ms
- Ubuntu 24.04's `dbus-broker` 35-2ubuntu0.1: its system and user
  `dbus-broker.service` say `Alias=dbus.service`; its postinst enables
  both and asks for a reboot rather than restarting the bus; its
  `README.Debian` says the alias in `/etc` takes precedence over
  dbus-daemon's unit, and that replacing the system bus takes a reboot

Checked 2026-10-05, for §21.2:

- river 0.4.8 (`b028abc`, 2026-08-07):
  [`README.md`](https://codeberg.org/river/river/src/tag/v0.4.8/README.md)
  (the window manager is a separate program; the protocols are stable; no
  LLM contributions; Zig 0.16 and wlroots 0.20),
  [`river-window-management-v1.xml`](https://codeberg.org/river/river/src/tag/v0.4.8/protocol/river-window-management-v1.xml)
  (MIT; `focus_window`, `hide`, `minimize_requested`, `op_start_pointer`,
  `capture_sessions`),
  [`protocol/`](https://codeberg.org/river/river/src/tag/v0.4.8/protocol)
  (seven `river-*-v1` protocols, all MIT, including `river-xkb-bindings-v1`
  for key bindings),
  [`river/OutputManager.zig`](https://codeberg.org/river/river/src/tag/v0.4.8/river/OutputManager.zig)
  (wlr-output-management and wlr-output-power-management) and
  [`doc/river.1.scd`](https://codeberg.org/river/river/src/tag/v0.4.8/doc/river.1.scd)
  (kanshi for output configuration),
  [`LICENSES/`](https://codeberg.org/river/river/src/tag/v0.4.8/LICENSES)
  (GPL-3.0-only for the compositor)
- river's xdg-activation handler, which drops a window's request:
  [`river/Server.zig`](https://codeberg.org/river/river/src/tag/v0.4.8/river/Server.zig)
  (`handleRequestActivate`)
- river's Xwayland windows, which listen for maximize, fullscreen and
  minimize requests but not activation:
  [`river/XwaylandWindow.zig`](https://codeberg.org/river/river/src/tag/v0.4.8/river/XwaylandWindow.zig)
- xdg-desktop-portal-wlr 0.8.4's stream names (`xdpw-stream-XXXXXX`):
  [`src/screencast/pipewire_screencast.c`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.4/src/screencast/pipewire_screencast.c)
- [river#1281](https://codeberg.org/river/river/issues/1281), "Expose
  xdg-activation information to window managers" (open), and
  [river#1358](https://codeberg.org/river/river/issues/1358) (the
  maintainer's "eventually")
- dwl's license files: [`LICENSE`](https://codeberg.org/dwl/dwl/src/tag/v0.9/LICENSE),
  `LICENSE.dwm`, `LICENSE.sway`, `LICENSE.tinywl`

Checked 2026-09-29, for §21.1:

- dwl 0.9: [`config.mk`](https://codeberg.org/dwl/dwl/src/tag/v0.9/config.mk)
  (builds against `wlroots-0.20`),
  [`dwl.c`](https://codeberg.org/dwl/dwl/src/tag/v0.9/dwl.c) (3,415 lines),
  [`config.def.h`](https://codeberg.org/dwl/dwl/src/tag/v0.9/config.def.h)
  (tile and monocle layouts; Super+drag `moveresize`)
- Ubuntu 26.04 wlroots: [`libwlroots-0.19-dev` 0.19.2](https://packages.ubuntu.com/resolute/libwlroots-0.19-dev)
- Ubuntu 26.04 Zig: [`zig`](https://packages.ubuntu.com/resolute/zig), whose default is `zig0.14`, checked 2026-10-05
- Ubuntu 26.04 output tools: [`wlopm` 1.0.0](https://packages.ubuntu.com/resolute/wlopm) and [`kanshi` 1.9.0](https://packages.ubuntu.com/resolute/kanshi), checked 2026-10-05
- kanshi's profile matching:
  [kanshi(1)](https://manpages.ubuntu.com/manpages/resolute/man1/kanshi.1.html)
  on Ubuntu 26.04, "A profile will be automatically activated if all
  specified outputs are currently connected", so the lid doesn't select one
- river's commit history: 286 of the 320 commits on `main` from 2025-10-01
  to `fd5ea7f` (2026-09-23) are the maintainer's, counted with `git log`
- Ubuntu 26.04 Hyprland: 0.53.3 (`hyprland` 0.53.3+ds-4), from `apt-cache
  policy hyprland` on a 26.04 machine
- The nine pinned projects and GCC 15:
  [setup-tide's pins](https://github.com/mikelward/scripts/pull/261),
  built on Ubuntu 26.04's GCC 15.2
- Hyprland 0.56.2's build dependencies:
  [`CMakeLists.txt`](https://github.com/hyprwm/Hyprland/blob/v0.56.2/CMakeLists.txt),
  [`hyprctl/CMakeLists.txt`](https://github.com/hyprwm/Hyprland/blob/v0.56.2/hyprctl/CMakeLists.txt)
  (needs hyprwire)
- xdg-desktop-portal-wlr 0.8.4 (window sharing since 0.8.0):
  [`screencast.c`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.4/src/screencast/screencast.c)
  (monitor and window source types only),
  [`ext_image_copy.c`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.4/src/screencast/ext_image_copy.c),
  [`chooser_cmd`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.4/xdg-desktop-portal-wlr.5.scd)
- sway's toplevel capture:
  [`server.c`](https://github.com/swaywm/sway/blob/1652c54b73f67df17b7b4ab0b0f7048204aa8104/sway/server.c)
  (at 1652c54, 2026-09-29)
  (`ext_foreign_toplevel_list_v1`, `ext_image_copy_capture_manager_v1`)

Checked 2026-11-02, for §21.1's next steps:

- xdg-desktop-portal-wlr 0.8.5 (`308eb5a`):
  [`chooser.c`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.5/src/screencast/chooser.c)
  (the dmenu lines, matched exactly; waited on with `waitpid`),
  [`screencast.c`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.5/src/screencast/screencast.c)
  (`XDPW_PERSIST_MODE` beside "TODO: Chooser option to confirm the persist
  mode"; restore data only for an output),
  [`wlr_screencast.c`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.5/src/screencast/wlr_screencast.c)
  (the four globals window sharing binds),
  [`screencast_common.h`](https://github.com/emersion/xdg-desktop-portal-wlr/blob/v0.8.5/include/screencast_common.h)
  (a target is an output or a toplevel)
- `ext-image-capture-source-v1`, wayland-protocols 1.50:
  [XML](https://gitlab.freedesktop.org/wayland/wayland-protocols/-/blob/1.50/staging/ext-image-capture-source/ext-image-capture-source-v1.xml)
  (output and foreign-toplevel source managers only)
- xdg-desktop-portal 1.22.1:
  [`xdp-session-persistence.c`](https://github.com/flatpak/xdg-desktop-portal/blob/1.22.1/src/xdp-session-persistence.c)
  (a token only when the backend returns restore data)
- wlroots: [0.19.3](https://gitlab.freedesktop.org/wlroots/wlroots/-/tree/0.19.3/include/wlr/types)
  has no foreign-toplevel image capture source;
  [0.20.2's `wlr_ext_image_capture_source_v1.h`](https://gitlab.freedesktop.org/wlroots/wlroots/-/blob/0.20.2/include/wlr/types/wlr_ext_image_capture_source_v1.h)
  adds it and the scene-node source
- dwl 0.9 (`98bea2c`): [`dwl.c`](https://codeberg.org/dwl/dwl/src/tag/v0.9/dwl.c)
  (creates the toplevel list, copy-capture and both source managers; a
  capture scene per client; `printstatus` without the identifier)
- grim 1.5.0 (`b7a9985`):
  [`main.c`](https://gitlab.freedesktop.org/emersion/grim/-/blob/v1.5.0/main.c)
  (`-T` matches the handle's `identifier`, then captures through the
  toplevel source)
- sway 1.12 (`8886939`), for comparison:
  [`xdg_shell.c`](https://github.com/swaywm/sway/blob/1.12/sway/desktop/xdg_shell.c)
  (popups added to a window's capture scene)
- wlroots 0.20.2's minimums:
  [`meson.build`](https://gitlab.freedesktop.org/wlroots/wlroots/-/blob/0.20.2/meson.build)
  (wayland, libdrm, xkbcommon, pixman),
  [`protocol/meson.build`](https://gitlab.freedesktop.org/wlroots/wlroots/-/blob/0.20.2/protocol/meson.build)
  (wayland-protocols 1.47), the backends' `meson.build` files (libinput,
  libseat, libdisplay-info), and
  [`subprojects/`](https://gitlab.freedesktop.org/wlroots/wlroots/-/tree/0.20.2/subprojects)
  (the Meson wraps)
- Ubuntu 26.04's versions of those, from the `resolute` main and universe
  `Packages` indexes on archive.ubuntu.com
- setup-tide's tenth pin, re2:
  [mikelward/scripts#353](https://github.com/mikelward/scripts/pull/353)

Checked 2026-11-03, for §21.1's step 3 and what an alternative may build on:

- Debian package versions, from the `main/binary-amd64/Packages.xz` indexes
  of [trixie](https://deb.debian.org/debian/dists/trixie/) and
  [forky](https://deb.debian.org/debian/dists/forky/) (dated 2026-11-03)
- Migration dates to testing, from the Debian tracker:
  [hyprland](https://tracker.debian.org/pkg/hyprland) (0.56.2+ds-1 on
  2026-08-11), [wlroots](https://tracker.debian.org/pkg/wlroots) (0.20.0-2
  on 2026-06-08), [grim](https://tracker.debian.org/pkg/grim) (1.5.0+ds-1 on
  2026-06-05) and
  [xdg-desktop-portal-wlr](https://tracker.debian.org/pkg/xdg-desktop-portal-wlr)
  (0.8.1-1 on 2026-01-16)
- wlroots 0.20.2's pixman renderer:
  [`render/pixman/meson.build`](https://gitlab.freedesktop.org/wlroots/wlroots/-/blob/0.20.2/render/pixman/meson.build)
  (pixman 0.46.0), always built from
  [`render/meson.build`](https://gitlab.freedesktop.org/wlroots/wlroots/-/blob/0.20.2/render/meson.build)
- Each repository's license, from GitHub's search API (`license.spdx_id`):
  `djpohly/dwl`, `mikelward/dwl` and `mangowm/mango`
- [licensee](https://github.com/licensee/licensee) 10.1.0, run with
  `detect --no-remote` on dwl 0.9, MangoWC at `9d1b0c2`, river at `65a9084`,
  wlroots 0.20.2, sway 1.12, this repository, and a copy of dwl with its
  notices moved to `NOTICE`
- licensee's file names:
  [`license_file.rb`](https://github.com/licensee/licensee/blob/main/lib/licensee/project_files/license_file.rb)
  (`LICENSE`, `COPYING`, `OFL` and their variants; not `NOTICE`)
- MangoWC: [`LICENSE`](https://github.com/mangowm/mango/blob/main/LICENSE),
  [`src/common/util.c`](https://github.com/mangowm/mango/blob/main/src/common/util.c)
  and [`d8b1cbd`](https://github.com/mangowm/mango/commit/d8b1cbd) ("Remove
  the useless certificates")

Checked 2026-10-31, for §8.2's other desktops' settings apps:

- Quickshell 0.3.1's `DesktopEntry`, with no `OnlyShowIn` or `NotShowIn`:
  [`src/core/desktopentry.hpp`](https://github.com/quickshell-mirror/quickshell/blob/1a4716cde794a59928d9d9fc15f2afc7a95de360/src/core/desktopentry.hpp)
  and the directories it scans, in
  [`desktopentry.cpp`](https://github.com/quickshell-mirror/quickshell/blob/1a4716cde794a59928d9d9fc15f2afc7a95de360/src/core/desktopentry.cpp)
- GNOME Settings, `OnlyShowIn=GNOME;`, and each panel `OnlyShowIn`:
  [`shell/org.gnome.Settings.desktop.in`](https://github.com/GNOME/gnome-control-center/blob/d5a89203fae0cb3c82b760fe6018264df57b96d8/shell/org.gnome.Settings.desktop.in)
  (at d5a8920, 2026-10-31)
- KDE System Settings: `systemsettings.desktop` says `OnlyShowIn=KDE;`,
  [`kdesystemsettings.desktop`](https://github.com/KDE/systemsettings/blob/3b9f0a7c01f8948953775dcb34587dfc1a3adb56/app/kdesystemsettings.desktop)
  says `NotShowIn=KDE;` (at 3b9f0a7, 2026-10-30), and Plasma 5.27's
  runs `systemsettings5`
- KCM entries, `NoDisplay=true` with no `OnlyShowIn`, running
  `systemsettings` or `kcmshell6`:
  [`tools/kcmmetadatagenerator.cpp`](https://github.com/KDE/kcmutils/blob/8ac5fbce2f46457e7c44573035ae8b54acc842b6/tools/kcmmetadatagenerator.cpp)
  (at 8ac5fbc, 2026-10-29); KF5's runs `kcmshell5`
- Xfce, each `OnlyShowIn=XFCE;`: xfce4-settings'
  [`xfce4-settings-manager.desktop.in`](https://github.com/xfce-mirror/xfce4-settings/blob/2b7106b873d9d5163146cc383104582247b29f08/xfce4-settings-manager/xfce4-settings-manager.desktop.in)
  and its `dialogs/*/xfce4-*-settings.desktop.in` (at 2b7106b,
  2026-10-26), and the panels in xfwm4, xfce4-panel, xfdesktop,
  xfce4-power-manager, xfce4-notifyd and xfce4-session
- MATE (`OnlyShowIn=MATE;`), Cinnamon (`X-Cinnamon`), LXQt (`LXQt`),
  Budgie (`Budgie`) and COSMIC (`COSMIC`): mate-control-center at 24bc243,
  cinnamon at 4f0f8ed, lxqt-config at 20661be, budgie-control-center at
  910beef and cosmic-settings at d678586
- The tools §16 opens, with no `OnlyShowIn`:
  [`nm-connection-editor.desktop.in`](https://github.com/GNOME/network-manager-applet/blob/57f6d32928bd6baed3d856f0f959e02abdcd324b/nm-connection-editor.desktop.in)
  (`GNOME;GTK;Settings;…`),
  [`blueman-manager.desktop.in`](https://github.com/blueman-project/blueman/blob/ec7c9d20c3a15c80854aa9f4f10a36f381894618/data/blueman-manager.desktop.in)
  (`GTK;GNOME;Settings;…`),
  [`org.pulseaudio.pavucontrol.desktop.in`](https://github.com/pulseaudio/pavucontrol/blob/27980e1fbe3d3c3fb36596a43a99c842dc60ebd6/src/org.pulseaudio.pavucontrol.desktop.in)
  (`…;Settings;X-XFCE-SettingsDialog;…`) and
  [`nwg-displays.desktop`](https://github.com/nwg-piotr/nwg-displays/blob/412eff2779cf123f308753faab1a182dd474ba7a/nwg-displays.desktop)
  (`Settings;DesktopSettings;`)
- Upstream files only: Debian's and Fedora's packaging weren't reachable
  to check for patches.

Checked 2026-10-31, for §5.5's blueman applet:

- blueman:
  [`data/blueman.desktop.in`](https://github.com/blueman-project/blueman/blob/ec7c9d20c3a15c80854aa9f4f10a36f381894618/data/blueman.desktop.in)
  (at ec7c9d2, 2026-10-21), installed to `/etc/xdg/autostart`, with no
  `OnlyShowIn` or `NotShowIn`.
- network-manager-applet:
  [`nm-applet.desktop.in`](https://github.com/GNOME/network-manager-applet/blob/57f6d32928bd6baed3d856f0f959e02abdcd324b/nm-applet.desktop.in)
  (at 57f6d32, 2026-10-11), with `NotShowIn=KDE;GNOME;Budgie;COSMIC;`.

Checked 2026-10-31, for §10's field focus:

- systemd at 5f53c52 (2026-10-31):
  [`src/udev/udev-builtin-input_id.c`](https://github.com/systemd/systemd/blob/5f53c52fa2e735169593574a2e809718c92e0ccd/src/udev/udev-builtin-input_id.c)
  (`ID_INPUT_KEYBOARD` only with every key from Esc to D, the first 32
  bits; `ID_INPUT_KEY` for any key),
  [`src/udev/udevadm-monitor.c`](https://github.com/systemd/systemd/blob/5f53c52fa2e735169593574a2e809718c92e0ccd/src/udev/udevadm-monitor.c)
  (the header printed once each monitor is set up, unflushed; each event
  flushed),
  [`src/libsystemd/sd-device/sd-device.c`](https://github.com/systemd/systemd/blob/5f53c52fa2e735169593574a2e809718c92e0ccd/src/libsystemd/sd-device/sd-device.c)
  and
  [`device-private.c`](https://github.com/systemd/systemd/blob/5f53c52fa2e735169593574a2e809718c92e0ccd/src/libsystemd/sd-device/device-private.c)
  (a character device's data in `/run/udev/data/c<major>:<minor>`, its
  properties as `E:` lines).

Checked 2026-10-31, for §5.6's network agent:

- NetworkManager 1.54.3:
  [`nm-agent-manager.c`](https://github.com/NetworkManager/NetworkManager/blob/1.54.3/src/core/settings/nm-agent-manager.c)
  (agents asked in turn: the requester's own, then active sessions, then
  the one started later; only "user canceled" stops the turn),
  [`nm-secret-agent.c`](https://github.com/NetworkManager/NetworkManager/blob/1.54.3/src/core/settings/nm-secret-agent.c)
  (120 s for an agent's answer),
  [`nm-vpn-plugin-info.c`](https://github.com/NetworkManager/NetworkManager/blob/1.54.3/src/libnm-core-impl/nm-vpn-plugin-info.c)
  (the plugin directories and `$NM_VPN_PLUGIN_DIR`), and
  `nm-dbus-interface.h` (the request flags and `VPN_HINTS`).
- GNOME Shell 51.1:
  [`js/ui/components/networkAgent.js`](https://github.com/GNOME/gnome-shell/blob/main/js/ui/components/networkAgent.js)
  (auth dialogs, external UI mode, a notification for a request not
  user-requested) and
  [`src/shell-network-agent.c`](https://github.com/GNOME/gnome-shell/blob/main/src/shell-network-agent.c)
  (the keyring schema, agent-owned secrets only).
- network-manager-applet 1.37.0: `src/main.c` (the `GApplication` name
  `org.freedesktop.network-manager-applet`).
- Plugins' `.name` files:
  [NetworkManager-openvpn](https://github.com/NetworkManager/NetworkManager-openvpn/blob/main/nm-openvpn-service.name.in)
  (external UI mode and hints) and
  [NetworkManager-openconnect](https://github.com/GNOME/NetworkManager-openconnect/blob/main/nm-openconnect-service.name.in)
  (neither).
- BlueZ 5.87: [`src/agent.c`](https://github.com/bluez/bluez/blob/master/src/agent.c)
  (`agent_get`: the asker's agent, else the latest default). blueman:
  `blueman/main/Applet.py` (`org.blueman.Applet`).
- godbus: v5.1.0's `go.mod` (`go 1.12`, no requirements); v5.2.4's
  requires `golang.org/x/sys`.
- Quickshell master: `src/network` has no secret agent.
