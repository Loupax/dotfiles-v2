#!/bin/bash
# Manual post-install steps, run AFTER `emerge -av app-misc/loupax-desktop`.
#
#     ./post-install.sh [--laptop]        (as your normal user, not root)
#
#   - links the user configs into $HOME (bashrc, tmux, tofi, vifm, scripts)
#   - creates ~/Pictures/Screenshots and ~/Videos/Screencaps
#   - creates ~/.config/dwl (real dir) with env copied from env.example
#   - enables seatd, adds you to the seat/pipewire groups (uses sudo)
#   - with --laptop: enables acpid and tlp
#
# Safe to re-run. Anything already at a target path that isn't the expected
# symlink is left alone and reported, never overwritten.
# startdwl, dwl.desktop and the default wallpaper are installed system-wide
# by the ebuild, so they are not linked here.
set -euo pipefail

REPO="$(dirname "$(readlink -f "$0")")"
CFG="$REPO/configs"
LAPTOP=0
[ "${1:-}" = "--laptop" ] && LAPTOP=1

say()  { echo ">>> $*"; }
warn() { echo "!!! $*" >&2; }

[ "$(id -u)" -ne 0 ] || { echo "error: run as your normal user" >&2; exit 1; }

link() {
	local src="$1" dest="$2"
	if [ -L "$dest" ] && [ "$(readlink -f "$dest")" = "$(readlink -f "$src")" ]; then
		return
	fi
	if [ -e "$dest" ] || [ -L "$dest" ]; then
		warn "skipping $dest: already exists and is not the expected link"
		return
	fi
	mkdir -p "$(dirname "$dest")"
	ln -s "$src" "$dest"
	say "linked $dest"
}

# --- user configs ---
link "$CFG/bash/bashrc"                    "$HOME/.bashrc"
link "$CFG/tmux/tmux.conf"                 "$HOME/.config/tmux/tmux.conf"
link "$CFG/foot/foot.ini"                 "$HOME/.config/foot/foot.ini"
link "$CFG/tofi"                           "$HOME/.config/tofi"
link "$CFG/vifm"                           "$HOME/.config/vifm"
link "$CFG/scripts/tofi_run_history"       "$HOME/.local/bin/tofi_run_history"
link "$CFG/scripts/recorder"               "$HOME/.local/bin/recorder"
link "$CFG/scripts/vifm"                   "$HOME/.local/bin/vifm"
link "$CFG/sessionizer/tmux-sessionizer"   "$HOME/.local/bin/tmux-sessionizer"

# ~/.config/dwl must stay a real directory: env is machine-local and must
# not end up inside the git tree.
if [ -L "$HOME/.config/dwl" ]; then
	warn "$HOME/.config/dwl is a symlink; it must be a real directory. Fix by hand."
else
	mkdir -p "$HOME/.config/dwl"
	link "$CFG/dwl/wallpaper.png" "$HOME/.config/dwl/wallpaper.png"
	if [ ! -e "$HOME/.config/dwl/env" ]; then
		cp "$CFG/dwl/env.example" "$HOME/.config/dwl/env"
		say "created ~/.config/dwl/env (edit to taste)"
	fi
fi

# Screenshot keybind (Mod+Ctrl+4) tees into this; it fails silently without it.
mkdir -p "$HOME/Pictures/Screenshots" "$HOME/Videos/Screencaps"

# --- system services / groups (sudo) ---
say "enabling services and groups (sudo)"
sudo rc-update add seatd default
sudo rc-service seatd start || warn "seatd did not start"
for g in seat pipewire; do
	id -nG "$USER" | tr ' ' '\n' | grep -qx "$g" || {
		sudo usermod -aG "$g" "$USER"
		say "added $USER to $g (log out and back in)"
	}
done
if [ "$LAPTOP" -eq 1 ]; then
	sudo rc-update add acpid default
	sudo rc-update add tlp default
fi

cat <<EOF

Done. Still manual:
  - log out and back in so the new groups apply
  - NVIDIA: add nvidia-drm.modeset=1 nvidia-drm.fbdev=1 to the kernel cmdline
  - sound: the pipewire-session OpenRC user service isn't in the repo yet
  - then run: startdwl   (from a TTY)
EOF
