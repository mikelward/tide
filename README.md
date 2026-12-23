# tide

Formerly quickspace. A small Wayland desktop built for dwm/Krohnkite-style tiling:

- **Hyprland** tiles the windows.
- **Quickshell** draws the bar, launcher, notifications, lock and login
  screens, OSDs and screen-share picker.
- **greetd** logs you in.
- **uwsm** runs the session, with one owner per job, so nothing starts twice.

**Status: milestone 2, session skeleton.** Start with the [spec](SPEC.md).
The mocks are in [`docs/mocks/`](docs/mocks/).

![desktop mock](docs/mocks/desktop.png)

## Installing

Clone this repo and run its installer as yourself (it asks sudo for the
rest) on Debian, Ubuntu, Fedora or Arch:

    git clone https://github.com/mikelward/tide.git
    tide/install/tide-setup

It installs the distro packages, builds what the distro lacks or has too
old from the pins in `deps.lock` (Quickshell, and Hyprland on Debian and
Ubuntu), runs both installs below, enables tide's units, sets up fcitx5
for accents and the browser tabs' host, and checks the session will start.
Where dbus-daemon runs the message buses (Debian, Ubuntu), it installs and
enables dbus-broker in its place, from the next boot (SPEC.md §5.4).
It leaves the display manager as it is, with tide as one more session;
`--greeter` makes greetd, with tide's greeter, the login screen, and
`--no-greeter` puts back the one it replaced. `--splash` makes tide's
boot splash, its logo and a spinner on black, the one shown from the next
boot; with tide's greeter, it stays up until the login screen shows
(SPEC.md §5.3). `--help` lists the rest.
`git pull` and run it again to update.

Each push to main is also a release, tagged `v0.MINOR.<commits>`, on the
repo's Releases page: the source (`tide-TAG.tar.gz`, which the installer
runs from), and the Go commands built for Linux on amd64 and arm64, with
their SHA-256 sums. `make dist` makes the same files in `build/dist`.

By hand, it's:

    make install                       # builds tide-grant, tide-msg, tide-tz, tide-greetd, tide-agent, tide-tabs, tide-pick, tide-kwin-paste, tide-ssh-agent and tide-ssh-askpass (needs Go 1.22+); layout, user units, portal config under ~/.config
    sudo make install-session          # session entry, compositor wrapper, `tide` and the other tide-* commands under /usr/local
    systemctl --user daemon-reload
    systemctl --user enable tide.service tide-clipboard.service tide-fcitx5.service tide-ssh-agent.service tide-kde.service

`make install` also puts tide's Hyprland config, with its keys and rules,
in `~/.config/hypr/tide/hyprland.lua`, which the session runs. Your
`~/.config/hypr/hyprland.lua`, if you have one, returns your options over
tide's defaults, such as your keyboard layout, terminal and app keys; its
first lines list them (SPEC.md §6.8). The settings pages' changes apply
after yours.

By hand, also install what the session runs: Hyprland 0.56.2 or later,
Quickshell 0.3 (`qs`, which draws the bar; without it `tide-shell`
falls back to waybar, and with an older one it says so in a
notification; with Hyprland 0.57 or later, 0.3.2, or the bar can't follow
named workspaces), hypridle, hyprlock
(the lock's fallback, when tide's lock can't run), uwsm, waybar, swaync, a polkit agent, swww
or swaybg (for waybar's bar; the Quickshell shell draws its own wallpaper),
notify-send (libnotify), which the shell reports a bad settings
file with, jq, which `tide doctor` reads Hyprland's JSON with, python3,
which it reads the session bus's config with, and NetworkManager's nmcli,
which the network menu lists VPNs with, and wl-clipboard, openssl and
libsecret-tools' secret-tool, which keep the clipboard history the picker
on `Super+V` lists, encrypted (SPEC.md §8.4), and wtype, which types what the picker's Fill tab on
`Super+Shift+V` chooses. `install/tide-setup` installs them all. Use
dbus-broker for the system and session buses, as it does: install it,
`sudo systemctl enable dbus-broker.service` and `sudo systemctl --global
enable dbus-broker.service`, then reboot. For Bitwarden
logins on the Fill tab, install rbw, the unofficial Bitwarden client, and
run `rbw config set email` and `rbw login` once. For accents on a held
letter, `install/tide-setup` installs fcitx5 and builds tide's own add-on,
`tide-accents`, which `tide-fcitx5.service` runs in the tide session
(SPEC.md §8.6). By hand, it builds with `make fcitx5` (fcitx5's headers,
CMake and extra-cmake-modules) and installs with
`sudo cmake --install build/fcitx5`.
jq and python3 are free distro packages that run locally, with no network
calls; without one, the doctor reports the check it skipped.

For your browser tabs in the switcher, add tide for Chrome (mikelward/tideco) or
the tide connector to Chrome or Brave. The connector loads unpacked from
`connector/` (`connector/README.md`).

Then pick **tide (tidesway)** at the display manager. `install/tide-setup`
builds tidesway (mikelward/tidesway, tide's fork of sway) by default from
its latest main, unless given `--no-tidesway`, on Debian, Ubuntu, Fedora
and Arch, and builds the wlroots 0.20 it needs where the distro has none
(Ubuntu 26.04, Debian 13, a Fedora without it).

**tide (Hyprland)** (`--hyprland`) and **tide (tidewm)** (`--tidewm`,
mikelward/tidewm, tide's fork of dwl) remain available as opt-in sessions.
Hyprland runs through uwsm as `tide-hyprland`, giving the session its own
systemd target so tide's units never start in a plain Hyprland or Plasma
login (SPEC.md §5.3). Each session shows at the login screen only where its
compositor is installed, and setup warns about one that was requested and
couldn't be installed. If the display manager doesn't list a session,
install it with `sudo make install-session PREFIX=/usr`.

In the tidesway and tidewm sessions, the shell reads sway/tidewm IPC: the
bar's workspaces, windows, title and layout symbol, the switcher, the
launcher's screenshots and the Sharing pill all work, and screen sharing
goes through xdg-desktop-portal-wlr, which `tide doctor` checks for. Keys
are tide's own config, `~/.config/tidewm/tide.conf`, which `make install`
puts there. The session reads it first, then your `~/.config/tidewm/config`,
then what tide's settings pages saved, so yours says only what it changes
(SPEC.md §6.8).

`make install-session` also installs tide's greeter, for greetd (SPEC.md
§11): `tide-greeter`, which runs tidesway, tidewm (one with `-k`) or else
Hyprland, with its own config and the greeter on the lock's face, plus a
copy of the shell for it and a greetd config template in
`$(PREFIX)/share/tide/greeter/greetd.toml`. `install/tide-setup --greeter`
switches your display manager to it, and `--no-greeter` switches back. By
hand, as root:

- install greetd, and copy the template to `/etc/greetd/config.toml` with
  `user` set to the greeter account your greetd package created;
- run greetd on VT 1, as the template's `vt = 1` says: where its unit
  keeps getty off another VT, as Debian's and Ubuntu's does VT 7, give it
  a drop-in with `Conflicts=getty@tty1.service` and
  `After=getty@tty1.service`;
- give that account a home it can write, where the greeter remembers the
  last login;
- add `auth optional pam_gnome_keyring.so` and `session optional
  pam_gnome_keyring.so auto_start` to `/etc/pam.d/greetd`, so the login
  unlocks the keyring;
- enable greetd in place of the current display manager.

The greeter user has to be able to run `Hyprland` and `qs`, so a build
under someone's home directory won't do.

Key bindings and the launcher start apps with `tide launch [--app ID]...
COMMAND...`: it waits (at most 15 s) for the shell, gives the app a one-shot
focus grant, and runs it with `uwsm app` so it outlives a shell restart.
Repeat `--app` when the app's window class could be any of several IDs.
`--workspace NAME` takes the app's first window to the workspace named
NAME, made if it's new. Without it, a launch from a workspace whose new
windows ask for a name (none, unless you turn it on in the Workspaces
settings) asks the shell's name prompt for one first, and waits for the
answer. The app gets `TIDE_WORKSPACE`, that workspace's
name (or else the focused one's) with only its letters and digits, in any
script, NFC-normalized,
and `tide workspace` prints the focused workspace's the same way
(SPEC.md §6.5).
Terminal commands get their grants from `tide-grant`, which each shell
runs before a command (SPEC.md §14.3).

Until the Quickshell shell is complete, `tide.service` runs
`tide-shell`, a transitional shell. It runs the Quickshell bar
(`qs -c tide`) when Quickshell and the shell are installed, and waybar
otherwise; conf's theme daemon, which runs swaync (and waybar, when that's
the bar), or without conf, swaync (and waybar) in their default style; a
polkit agent; and, with waybar, swww (or swaybg where swww
isn't packaged) for the wallpaper, which the Quickshell shell draws itself.
It also runs tide's input setup once. It reports ready once
swaync owns the notification name and the bar's tray owns the watcher (see
`TODO.md`). `TIDE_BAR=waybar` in `~/.config/uwsm/env` keeps waybar.

The Quickshell bar has the workspaces by name (the standing ones from
`~/.config/tide/workspaces.json`, home first; SPEC.md §6.5), the layout symbol, the tray, the
clocks and their popover, a keep-awake toggle, network, Bluetooth, volume
and battery with their percentages, the system monitor (CPU %, with top
processes, memory and temperature) and the session menu, plus the volume and mic-mute OSD. It runs
along the top of each monitor, or the bottom with Settings' Bar page
(`barPosition`, SPEC.md §15), which also sets its color in light and
dark mode (`lightBarColor`, `darkBarColor`), places the logo, workspaces,
window title and status icons left, center or right (`barLayout`), and
chooses which icons show and their order (`barIcons`). To use it, install
Quickshell (above), run `make install` and `sudo make install-session`,
then log in to tide again (or `systemctl --user restart tide`).
The clocks need `tide-tz` on `PATH`, and the system monitor's temperature
and process lists need `tide-sysmon`. The shell serves notifications
itself by default (feeding popups, history, and workspace urgency marks),
and tells `conf`'s theme daemon not to start `swaync`. Set
`TIDE_NOTIFICATIONS=0` in the user manager's environment and restart the
shell to fall back to `swaync`.

The shell can be the polkit agent too, which asks for your password when
an app needs privileges: set `TIDE_POLKIT=1` the same way and restart
the shell, and `tide-shell` starts no other agent. Its prompt takes the
keyboard only right after you press a key (a `pkexec` in a terminal);
otherwise a notification offers **Authenticate**.

The shell asks for network passwords itself, in place of nm-applet
(SPEC.md §5.6). It runs `tide-agent`, NetworkManager's secret agent,
which `make install-session` installs; `TIDE_AGENT=0`, set the same way,
turns it off. Autostart skips nm-applet while the shell's agent runs, and
starts it otherwise (under waybar, say), or when
`~/.config/tide/autostart` lists it; `tide-agent` then stands aside. A Wi-Fi password is asked for in the
network popover, and a VPN's in a prompt of the shell's own, or in the
VPN plugin's window. A request NetworkManager makes on its own, such as a
reconnect, arrives as a notification first. `tide-agent` is also BlueZ's
pairing agent: a device asking to pair, or to use a service, shows as a
notification, then a prompt to confirm, type or show the code. It stands
aside while blueman's applet runs.

`tide-ssh-agent.service` runs plain OpenSSH `ssh-agent` in tide sessions
on `$XDG_RUNTIME_DIR/tide/ssh-agent.sock` (SPEC.md §5.7), and sets
`SSH_ASKPASS=tide-ssh-askpass` and `SSH_ASKPASS_REQUIRE=force` (replacing
distro desktop askpasses such as `ksshaskpass` or `gnome-ssh-askpass` while
keeping any custom `SSH_ASKPASS` or existing `SSH_ASKPASS_REQUIRE`) so key
passphrases, security-key PINs and `ssh-add -c` confirmations open tide's
prompt. Each prompt shows the calling process chain, command, working
directory and systemd unit, and logs invocations (never passphrases) to
`~/.local/state/tide/ssh-askpass.log`. On login, `tide-ssh-agent` preloads
keys whose passphrases are saved in the PAM-unlocked login keyring (sharing
GNOME Keyring's `ssh-store` entries) as well as any unencrypted default
keys under `~/.ssh`. `tide-setup` also adds `AddKeysToAgent yes` to
`~/.ssh/config` when unset, so the first `ssh` use of an encrypted key
opens tide's prompt with a **Remember passphrase in login keyring**
checkbox and adds the key to the agent. You can also run
`tide ssh-add [KEY...]` to load a key and save its passphrase in the login
keyring, `tide ssh-add -l` / `-L` to list identities in the agent,
`tide ssh-add --list` to list keyring-saved keys, or
`tide ssh-add --forget [KEY...]` to remove one. If `SSH_AUTH_SOCK` already
points to another live agent (for example on a managed work machine), or
`TIDE_SSH_AGENT=0` is set, tide stands aside and leaves `SSH_AUTH_SOCK`,
`SSH_ASKPASS` and `SSH_ASKPASS_REQUIRE` untouched.

`tide doctor` checks the running session and prints one line per
problem, with its fix: units that aren't running, D-Bus names owned by the
wrong process or that D-Bus could start a rival for, daemons running twice
or rivals to an owner, the portal
config, Hyprland's config errors, autostart entries that run in
tide without being on its allowlist, and a lock that couldn't work: its
unit, `lock.qml` or PAM file missing, or the last lock failed; its
hyprlock fallback missing or failed; and
secret-tool or openssl missing, the keyring locked, no live SSH agent, or
`tide-clipboard.service` stopped. It exits 1
if it found a problem.

To report a bug, press `Super+Shift+B` right after it happens, or tap
`Super`, type "bug" and press Enter. `tide report-bug` copies a report to
the clipboard and opens a new issue here, to paste it in. The report has
tide's version, `tide doctor`'s output, and the 30 seconds before: each
workspace and focus change with its reason, and tide's log. Your home
folder shows as `~`, your hostname as `host1` and your user name as
`user1`; app names, window titles and workspace names stay, so read it
before you submit. Nothing is sent until you do. A copy is kept in
`~/.local/state/tide/reports/`.

XDG autostart is an allowlist in tide. `make install` adds one systemd
drop-in, `app-.service.d/tide-autostart.conf`, that reaches every
autostart unit; in the tide session it skips each entry that
`tide autostart-allowed` doesn't name, so other desktops' daemons and
tray icons stay out, while Plasma runs them all as before. The list is
`nm-applet`, only while the shell's network agent isn't running; add
desktop IDs, one per line, to `~/.config/tide/autostart` to allow more.
When the shell starts, it also stops any autostart program left running from
an earlier login that the list skips, as shpool's sessions keep the user's
services running across a logout.

## Mocks

The mocks are plain HTML/CSS. To re-render the PNGs after editing one:

    make mocks

This needs Node and Playwright with Chromium.

## License

Apache-2.0; see `LICENSE`. The city list (`shell/cities/cities.tsv`) is
from [GeoNames](https://www.geonames.org/), under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The dwl fork explored in SPEC.md §21.1 lives in
its own repository, [mikelward/tidewm](https://github.com/mikelward/tidewm), under
dwl's GPL-3.0-or-later license.
