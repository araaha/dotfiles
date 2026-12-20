# Dotfiles map

Use this file as a map of the configuration in this repository (`~/dotfiles`) and of the live user configuration in `/home/araaha`. Facts that matter in every project (Artix/dinit, Wayland/labwc, backups, `~/dotfiles-private`) are in `.config/claude/CLAUDE.md`, which Claude Code loads everywhere. The current session reports `XDG_SESSION_TYPE=wayland` and `XDG_CURRENT_DESKTOP=labwc`.

## Configuration sources

- `~/dotfiles/` is the main, version-controlled configuration source. `~/dotfiles/setup.sh` installs its user configuration and system files; inspect it before suggesting or running setup because it makes system-wide changes and replaces some paths with symlinks.
- `~/dotfiles-private/` contains private/personal configuration. Treat it and its contents as sensitive; do not reproduce secrets, credentials, private keys, or personal data in generated documentation or logs.
- `~/.config/` also contains live application state/configuration that is not necessarily managed by the main dotfiles. Check the corresponding file before changing behavior rather than assuming the dotfiles copy is authoritative.
- `~/scripts` points to `~/dotfiles/scripts`; user executables are in `~/dotfiles/.local/bin`.
- `~/dotfiles/install/arch-apps.txt` and `aur-apps.txt` are package manifests. `~/dotfiles/etc/` holds system-level configuration installed by setup.

## Desktop and session

- Labwc configuration: `~/dotfiles/.config/labwc/`; `rc.xml` contains window-manager bindings, four virtual desktops, window rules, and snap regions. `autostart` starts the panel and background/session services.
- Waybar: `~/dotfiles/.config/waybar/`.
- Rofi launcher and menus: `~/dotfiles/.config/rofi/` and Labwc menu: `~/dotfiles/.config/labwc/menu.xml`.
- Input remapping: `~/dotfiles/.config/xremap/config.yml`.
- Notifications: `~/dotfiles/.config/dunst/dunstrc`.
- Output scale is set by the Labwc autostart entry for `eDP-1` (`wlr-randr --output eDP-1 --scale 2`). Review before changing display assumptions.
- Labwc autostart launches services including Waybar, Dunst, PipeWire/WirePlumber, clipboard history, wallpaper, and user scripts. Avoid launching duplicate instances when debugging.
- The main setup configures dinit services and uses `/etc/dotfiles-network` to select the network setup; the actual selected mode was not read while preparing this map.

## Other notable dotfiles

- Shell: `~/dotfiles/.config/zsh/` and `~/dotfiles/etc/zsh/zshenv`.
- Terminal and multiplexer: `~/dotfiles/.config/alacritty/` and `~/dotfiles/.config/tmux/`.
- Editor: `~/dotfiles/.config/nvim/`.
- File manager and portal chooser: `~/dotfiles/.config/yazi/` and `~/dotfiles/.config/xdg-desktop-portal-termfilechooser/`.
- Media, images, and documents: `mpv/`, `swayimg/`, and `yavcpdf/` under `~/dotfiles/.config/`.

## Change guidance

- Keep changes in the appropriate source tree: managed user settings in `~/dotfiles/`, private settings in `~/dotfiles-private/`, and live-only state in `~/.config/` where appropriate.
- Do not overwrite existing user data or private configuration. Check symlinks and repository status before editing; preserve unrelated local changes.
- Do not run `setup.sh`, package installation, service changes, or commands that replace files unless explicitly requested.
- This inventory is a summary, not a complete specification. Read the relevant config and scripts before making changes; settings and installed packages can change over time.
