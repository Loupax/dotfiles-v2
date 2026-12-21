#!/bin/bash
# One-time Portage setup for a fresh Gentoo machine, so that
#
#     emerge -av app-misc/loupax-desktop
#
# can do the rest. Run as root from a clone of this repo:
#
#     sudo ./bootstrap.sh <machine>      (machines: see configs/portage/machines/)
#
# What it does, all under /etc/portage:
#   - writes repos.conf/loupax-wm.conf pointing at this clone's overlay
#   - symlinks configs/portage/* (keywords, USE, masks, GURU repo) into place
#   - symlinks each machines/<machine>/<type> file as <type>/loupax-machine
#   - syncs GURU if it isn't there yet
#
# Safe to re-run. A file already at a target path that isn't the expected
# symlink is moved aside (with a diff shown) first, never silently
# overwritten. Backups go to /etc/portage/loupax-backups/, because Portage
# reads every file in package.use, repos.conf and the like, backups included.
set -euo pipefail

REPO="$(dirname "$(readlink -f "$0")")"
SRC="$REPO/configs/portage"
ETC="${PORTAGE_CONFIGROOT:-}/etc/portage"
STAMP="$(date +%Y%m%d-%H%M%S)"

die() { echo "error: $*" >&2; exit 1; }
say() { echo ">>> $*"; }

machines() { ls "$SRC/machines"; }

[ $# -eq 1 ] || die "usage: $0 <machine>   (one of: $(machines | tr '\n' ' '))"
MACHINE="$1"
[ -d "$SRC/machines/$MACHINE" ] ||
	die "unknown machine '$MACHINE' (one of: $(machines | tr '\n' ' '))"
[ "$(id -u)" -eq 0 ] || die "must run as root"
[ -d "$ETC" ] || die "$ETC does not exist; is this Gentoo?"

BACKUPS="$ETC/loupax-backups"

# stash <file> <name>: move a file under $BACKUPS, keeping its path below $ETC.
stash() {
	local file="$1" kept="$BACKUPS/$2"
	mkdir -p "$(dirname "$kept")"
	say "backing up $file -> $kept"
	mv "$file" "$kept"
}

# Move an existing, different file at $1 out of the way.
backup() {
	local dest="$1"
	stash "$dest" "${dest#"$ETC"/}.bak-$STAMP"
}

# link <source> <dest>: make dest a symlink to source.
link() {
	local src="$1" dest="$2"
	if [ -L "$dest" ] && [ "$(readlink -f "$dest")" = "$(readlink -f "$src")" ]; then
		return
	fi
	if [ -e "$dest" ] || [ -L "$dest" ]; then
		diff -u "$dest" "$src" || true
		backup "$dest"
	fi
	ln -s "$src" "$dest"
	say "linked $dest"
}

# write <dest> <content>: write a generated file, backing up a different one.
write() {
	local dest="$1" content="$2"
	if [ -f "$dest" ] && [ "$(cat "$dest")" = "$content" ]; then
		return
	fi
	if [ -e "$dest" ] || [ -L "$dest" ]; then
		diff -u "$dest" <(printf '%s\n' "$content") || true
		backup "$dest"
	fi
	printf '%s\n' "$content" >"$dest"
	say "wrote $dest"
}

# Portage accepts each of these as a single file or a directory; this setup
# needs directories. Convert a lone file into the first entry of a directory.
for d in repos.conf package.use package.accept_keywords package.mask package.license; do
	if [ -f "$ETC/$d" ]; then
		say "converting $ETC/$d from a file to a directory"
		mv "$ETC/$d" "$ETC/$d.tmp-$STAMP"
		mkdir "$ETC/$d"
		mv "$ETC/$d.tmp-$STAMP" "$ETC/$d/00-original"
	fi
	mkdir -p "$ETC/$d"
done

# Earlier versions left backups next to the originals, where they stayed active.
for f in "$ETC"/{repos.conf,package.*}/*.bak-[0-9]*; do
	if [ -e "$f" ] || [ -L "$f" ]; then
		stash "$f" "${f#"$ETC"/}"
	fi
done

write "$ETC/repos.conf/loupax-wm.conf" "[loupax-wm]
location = $REPO/overlays/gentoo
auto-sync = no"

link "$SRC/repos.conf/guru.conf"              "$ETC/repos.conf/guru.conf"
link "$SRC/package.accept_keywords/loupax-wm" "$ETC/package.accept_keywords/loupax-wm"
link "$SRC/package.use/loupax-wm"             "$ETC/package.use/loupax-wm"
link "$SRC/package.mask/loupax-wm"            "$ETC/package.mask/loupax-wm"

# Each file in machines/<machine>/ is named after the /etc/portage directory
# it goes into (package.use, package.license, ...).
for f in "$SRC/machines/$MACHINE"/*; do
	link "$f" "$ETC/$(basename "$f")/loupax-machine"
done

if [ ! -d /var/db/repos/guru/.git ]; then
	command -v git >/dev/null || die "GURU syncs over git: emerge dev-vcs/git first"
	say "syncing GURU"
	emaint sync --repo guru
fi

# package.use/loupax-machine sets VIDEO_CARDS for */*, which wins over
# make.conf, but a stale value there is confusing to find later.
if grep -qE '^[[:space:]]*VIDEO_CARDS=' "$ETC/make.conf" 2>/dev/null; then
	say "note: make.conf also sets VIDEO_CARDS; package.use/loupax-machine overrides it"
fi

cat <<EOF

Portage is set up for machine '$MACHINE'. Next:

EOF
# Go can't bootstrap itself via the solver on a system with no Go at all
# (fzf needs it); see SETUP-LOG.md, "Installing autostart.sh's supporting tools".
if ! command -v go >/dev/null; then
	echo "    emerge --oneshot dev-lang/go-bootstrap"
fi
cat <<EOF
    emerge -av app-misc/loupax-desktop

On a fresh install emerge may report a circular dependency around
dev-python/pillow / harfbuzz / glib. Break it once with:

    USE=-truetype emerge --oneshot dev-python/pillow

then follow the one-time steps it prints at the end (seatd, groups, services).
EOF
