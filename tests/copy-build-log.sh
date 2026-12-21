#!/bin/bash
# Copy a failed Portage build log somewhere the normal user can read it.
#
#     sudo tests/copy-build-log.sh [category/package]   (default: gui-apps/waylock)
#
# Copies temp/build.log (and the ebuild environment's tail-relevant bits are
# skipped; only the log) to $DEST, owned by the user who ran sudo.
set -euo pipefail

PKG="${1:-gui-apps/waylock}"
DEST="${DEST:-/tmp/claude-1000/s/124878309052/scratchpad/portage-logs}"
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }

mkdir -p "$DEST"
n=0
for dir in /var/tmp/portage/"$PKG"-*/temp; do
	[ -d "$dir" ] || continue
	out="$DEST/$(echo "$PKG" | tr / _)-$(basename "$(dirname "$dir")" | sed "s#^$(basename "$PKG")-##").log"
	cp "$dir/build.log" "$out"
	chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$out"
	chmod 0644 "$out"
	echo "copied $dir/build.log -> $out"
	n=$((n + 1))
done
[ "$n" -gt 0 ] || { echo "no build log found for $PKG under /var/tmp/portage" >&2; exit 1; }
