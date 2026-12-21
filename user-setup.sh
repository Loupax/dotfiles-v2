#!/bin/bash
# Per-user setup (links, services, browser), run AFTER `emerge -av app-misc/loupax-desktop`.
#
#     ./user-setup.sh [--laptop] [--browser|--no-browser]
#                                         (as your normal user, not root)
#
#   - links the user configs into $HOME (bashrc, tmux, tofi, vifm, scripts)
#   - creates ~/Pictures/Screenshots and ~/Videos/Screencaps
#   - creates ~/.config/dwl (real dir) with env copied from env.example
#   - enables the PipeWire user services (pipewire, pipewire-pulse, wireplumber)
#   - enables seatd, adds you to the seat/pipewire groups (uses sudo)
#   - with --laptop: enables acpid and tlp
#   - browser: if app-misc/loupax-desktop was built with USE=browser (or
#     --browser), builds and installs your `web` browser from $WEB_DIR
#     (default ../web, cloned from $WEB_REPO if missing), its plugins and an
#     initial profile. The first build downloads CEF and takes a while.
#
# Safe to re-run. Anything already at a target path that isn't the expected
# symlink is left alone and reported, never overwritten.
# startdwl, dwl.desktop and the default wallpaper are installed system-wide
# by the ebuild, so they are not linked here.
set -euo pipefail

REPO="$(dirname "$(readlink -f "$0")")"
CFG="$REPO/configs"
LAPTOP=0
BROWSER=auto
WEB_DIR="${WEB_DIR:-$REPO/../web}"
WEB_REPO="${WEB_REPO:-https://github.com/Loupax/web.git}"
for a in "$@"; do
	case "$a" in
		--laptop) LAPTOP=1 ;;
		--browser) BROWSER=yes ;;
		--no-browser) BROWSER=no ;;
		*) echo "usage: $0 [--laptop] [--browser|--no-browser]" >&2; exit 2 ;;
	esac
done
# By default, follow the meta-package's `browser` USE flag.
if [ "$BROWSER" = auto ]; then
	if portageq has_version / 'app-misc/loupax-desktop[browser]' 2>/dev/null; then
		BROWSER=yes
	else
		BROWSER=no
	fi
fi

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
link "$CFG/readline/inputrc"               "$HOME/.inputrc"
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

# --- audio: PipeWire as OpenRC *user* services (shipped by media-video/pipewire
# in /etc/user/init.d), so sound doesn't depend on the compositor ---
mkdir -p "$HOME/.config/rc/runlevels/default"
for svc in pipewire pipewire-pulse wireplumber; do
	rc-update --user add "$svc" default >/dev/null 2>&1 || true
	rc-service --user "$svc" start >/dev/null 2>&1 || warn "could not start user service $svc"
done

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

# --- browser ---
if [ "$BROWSER" = yes ]; then
	if [ ! -d "$WEB_DIR/.git" ]; then
		say "cloning $WEB_REPO -> $WEB_DIR"
		git clone "$WEB_REPO" "$WEB_DIR"
	fi
	say "building and installing web (this can take a long time)"
	"$WEB_DIR/install.sh"
	"$WEB_DIR/plugins/install.sh"
	# Never overwrites an existing init.js (exits 1 if there is one).
	"$WEB_DIR/init-profile.sh" || say "profile already initialised, left as is"
fi

cat <<EOF

Done. Still manual:
  - log out and back in so the new groups apply
  - NVIDIA: add nvidia-drm.modeset=1 nvidia-drm.fbdev=1 to the kernel cmdline
  - then run: startdwl   (from a TTY)
EOF
