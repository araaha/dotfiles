# Personal instructions (all projects)

## Machine

- Artix Linux with the dinit init system: no systemd, so `systemctl` and `journalctl` do not exist. Services are managed with `dinitctl`.
- Packages come from pacman and the AUR. Check what is installed with `pacman -Q`. Don't install packages unless asked.
- Desktop: a Wayland session on the Labwc compositor, with Waybar, Dunst and Rofi. There is no X server and no GNOME/KDE, so use `wl-copy`/`wl-paste` and Wayland tools. The laptop panel `eDP-1` runs at scale 2.
- Terminal: Alacritty running tmux, zsh as the shell. `cat` is aliased to `bat -pp`; use `command cat` where that matters.
- Claude Code's config lives in `~/.config/claude` (`CLAUDE_CONFIG_DIR`), not `~/.claude`.

## Configuration files

- `~/dotfiles/` is the version-controlled source for user config. Many paths under `~/.config` are symlinks into it, so edit the dotfiles copy and check symlinks before editing. Its own AGENTS.md has the full map.
- `~/dotfiles-private/` is private. Treat its contents as sensitive: never reproduce secrets, keys or personal data in output, logs or docs.
- Preserve unrelated local changes.
- Never run `~/dotfiles/setup.sh`, install packages, or change services unless asked: they change the whole system.
