#!/bin/bash
# Dry-run the full provisioning flow in a throwaway Gentoo container:
# bootstrap.sh <machine>, then `emerge --pretend app-misc/loupax-desktop`.
# Nothing is compiled; this only proves the dependency graph resolves.
#
#     tests/emerge-pretend.sh [machine ...]     (default: every machine)
#
# Needs podman (or docker via PODMAN=docker). First run pulls the
# gentoo/stage3 and gentoo/portage images (~1 GB) and a GURU snapshot,
# cached under ${XDG_CACHE_HOME:-~/.cache}/loupax-dotfiles. Pass
# REFRESH=1 to re-download the tree and GURU.
#
# Exit status is non-zero if any machine fails to resolve.
set -euo pipefail

PODMAN="${PODMAN:-podman}"
REPO="$(dirname "$(dirname "$(readlink -f "$0")")")"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/loupax-dotfiles"
TREE=loupax-gentoo-tree
STAGE3=docker.io/gentoo/stage3:latest
PORTAGE=docker.io/gentoo/portage:latest

if [ $# -eq 0 ]; then
	mapfile -t MACHINES < <(ls "$REPO/configs/portage/machines")
else
	MACHINES=("$@")
fi

if [ "${REFRESH:-0}" = 1 ]; then
	"$PODMAN" rm -f -v "$TREE" >/dev/null 2>&1 || true
	rm -rf "$CACHE/guru"
	"$PODMAN" pull -q "$PORTAGE" "$STAGE3" >/dev/null
fi

"$PODMAN" image exists "$STAGE3" || "$PODMAN" pull -q "$STAGE3" >/dev/null
"$PODMAN" image exists "$PORTAGE" || "$PODMAN" pull -q "$PORTAGE" >/dev/null

# The portage image only exposes the tree as a volume; it's populated when
# the container first starts, not when it's created.
if ! "$PODMAN" container exists "$TREE"; then
	"$PODMAN" create --name "$TREE" "$PORTAGE" true >/dev/null
	"$PODMAN" start -a "$TREE" >/dev/null
fi

# stage3 has no git, so fetch GURU as a tarball. The empty .git dir stops
# bootstrap.sh from trying to `emaint sync` it.
if [ ! -d "$CACHE/guru" ]; then
	mkdir -p "$CACHE"
	tmp="$(mktemp -d "$CACHE/guru-dl.XXXXXX")"
	curl -sSL https://github.com/gentoo/guru/archive/refs/heads/master.tar.gz |
		tar xz -C "$tmp"
	mv "$tmp/guru-master" "$CACHE/guru"
	rmdir "$tmp"
	mkdir "$CACHE/guru/.git"
fi

# Runs inside the container as root.
INNER='
set -e
eselect profile set default/linux/amd64/23.0/desktop >/dev/null
echo "USE=\"\${USE} wayland\"" >> /etc/portage/make.conf
/repo/bootstrap.sh "$1" >/dev/null
# Known first-install cycle of the desktop profile itself (see README).
echo "dev-python/pillow -truetype" > /etc/portage/package.use/zz-first-install-cycle
emerge --pretend --color=n app-misc/loupax-desktop
'

failed=()
for m in "${MACHINES[@]}"; do
	echo "################ $m"
	log="$CACHE/emerge-pretend-$m.log"
	if "$PODMAN" run --rm --volumes-from "$TREE" \
		-v "$REPO:/repo:ro,Z" \
		-v "$CACHE/guru:/var/db/repos/guru:ro,Z" \
		"$STAGE3" bash -c "$INNER" _ "$m" >"$log" 2>&1; then
		echo "$(grep -c '^\[ebuild' "$log") packages would be merged"
		echo "ok (full output: $log)"
	else
		grep -vE 'unshare|news item|^$' "$log" | tail -40
		echo "FAILED (full output: $log)"
		failed+=("$m")
	fi
done

[ ${#failed[@]} -eq 0 ] || { echo "failed: ${failed[*]}"; exit 1; }
