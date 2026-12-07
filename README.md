# sway-dotfiles

System-wide Sway desktop in `/usr/local/src/sway-dotfiles` (status bar in
`/usr/local/src/bar`). `install.sh` symlinks layered configs into `/`; per-user
files in `~/.config` and `~/.config/sway/config.d/*` take precedence.

## Layout

Each layer mirrors `/`:

- `common/` — Sway config, session/helper scripts, GTK/Qt/font/audio/mpv defaults
- `distros/<ID>/` — session service startup (`gentoo` OpenRC, `fedora` systemd; `ID` from `/etc/os-release`)
- `hosts/<hostname>/` — outputs, GPU env, audio, subpixel, udev, and app overrides (`uname -n`)

| Path | Contents |
| --- | --- |
| `/usr/local/etc/sway/config`, `config.d/` | Main Sway config + distro/host drop-ins (`~/.config/sway/config.d/*` read last) |
| `/usr/local/etc/desktop-session.d/*.sh` | GPU/session env and `SWAY_FLAGS` sourced by `sway-session` and `plasma-session` |
| `/usr/local/bin/` | `sway-session`, `plasma-session`, `bar-toggle`, `brightness-step`, `foot-tmux`, `precache`, `screenshot_*_wl`, `sunshine-session`, `sway-headless-fallback`, host wrappers (`lutris`, `unityhub`) |
| `/usr/local/etc/xdg/`, `/etc/profile.d/sway-dotfiles.sh` | `foot/foot.ini`, `kdeglobals`, `dolphinrc`, `kiorc`, `mimeapps.list` (prepended to `XDG_CONFIG_DIRS`; adds `~/.local/bin` to `PATH`) |
| `/etc/gtk-3.0/settings.ini`, `/etc/dconf/` | Dark theme, cursor, and font hinting/subpixel defaults (compiled via `dconf update`) |
| `/etc/fonts/conf.d/15-*.conf`, `16-*.conf` | Antialiasing/hinting and host subpixel RGB (loaded before `50-user.conf`) |
| `/etc/pipewire/`, `/etc/wireplumber/` | Disable X11 bell, PulseAudio min quantum, no idle suspend for audio devices, host DAC rates/format |
| `/etc/swaylock/config`, `/etc/mpv/mpv.conf`, `/etc/udev/rules.d/` | Lock color, mpv defaults, peripheral and NVMe scheduler udev rules |
| `/var/lib/flatpak/overrides/` | `global` dark theme and host app overrides (edit in repo; `flatpak override` replaces symlinks) |
| `/usr/local/share/sway-dotfiles/sunshine.conf` | Opt-in per-user Sunshine snippet |

## Install

```sh
sudo ./install.sh --dry-run
sudo ./install.sh
sudo ./install.sh --uninstall
```

Files are linked relatively; replaced files are backed up in
`/var/lib/sway-dotfiles/backup/` and tracked in
`/var/lib/sway-dotfiles/manifest`. Repo edits take effect immediately
(`swaymsg reload` for Sway; `sudo dconf update` or `sudo ./install.sh` after
editing `etc/dconf/db/`).

Build and install the bar:

```sh
cd /usr/local/src/bar && make && sudo make install PREFIX=/usr/local
```

From a live USB / chroot target (add `hosts/<hostname>/` or `distros/<ID>/`
first if needed):

```sh
git clone https://github.com/hasufytex/sway-dotfiles /mnt/gentoo/usr/local/src/sway-dotfiles
git clone https://github.com/hasufytex/bar /mnt/gentoo/usr/local/src/bar
/mnt/gentoo/usr/local/src/sway-dotfiles/install.sh --root /mnt/gentoo --host <hostname>
```

## Permissions & Users

Keep both repos `root:wheel`, group-writable, and world-readable:

```sh
sudo chown -R root:wheel /usr/local/src/sway-dotfiles /usr/local/src/bar
sudo chmod -R g+w,o-w /usr/local/src/sway-dotfiles /usr/local/src/bar
sudo find /usr/local/src/sway-dotfiles /usr/local/src/bar -type d -exec chmod g+s {} +
sudo git config --system --add safe.directory /usr/local/src/sway-dotfiles
sudo git config --system --add safe.directory /usr/local/src/bar
git -C /usr/local/src/sway-dotfiles config core.sharedRepository group
git -C /usr/local/src/bar config core.sharedRepository group
```

Add a user (`video` is required for NVIDIA device nodes), then run
`sway-session` (or `plasma-session`) from a TTY:

```sh
sudo useradd -m -G video,audio -s /bin/bash <name>
```

## Sunshine (opt-in)

Runs per user inside the Sway session via `sunshine-session` (with
`sway-headless-fallback` keeping `HEADLESS-1` active while no real monitor is
on), not as an OpenRC or systemd service.

```sh
# Enable (then swaymsg reload or re-login)
mkdir -p ~/.config/sway/config.d
ln -s /usr/local/share/sway-dotfiles/sunshine.conf ~/.config/sway/config.d/

# Disable (and stop in the current session, if running)
rm -f ~/.config/sway/config.d/sunshine.conf
cat "${XDG_RUNTIME_DIR:-/tmp}/sunshine-session-$(id -u).pid" \
    "${XDG_RUNTIME_DIR:-/tmp}/sway-headless-fallback-$(id -u).pid" 2>/dev/null | xargs -r kill
```
