#!/bin/bash
# Update the build chroot that mirrors the laptop, so that this machine has
# binary packages ready for it. Run on the build machine:
#
#     sudo ./binhost/update-chroot.sh
#
# It copies the laptop's Portage settings and world file (or keeps the last
# copy if the laptop is unreachable), pulls this repo, then syncs and updates
# inside the chroot.
#
# The chroot must already exist: a stage3 with dev-vcs/git installed. This
# script does not create it.
#
# Overridable through the environment: LAPTOP, CHROOT, MARCH, JOBS.
set -euo pipefail

LAPTOP="${LAPTOP:-blobby.local}"
CHROOT="${CHROOT:-/var/chroot/blobby}"
MARCH="${MARCH:-znver1}" # the laptop's CPU; "native" would mean this one
JOBS="${JOBS:-$(nproc)}"
REPO="$(dirname "$(dirname "$(readlink -f "$0")")")"

# Everything under /etc/portage that affects what gets built. Each is mirrored,
# so a file deleted on the laptop is deleted in the chroot too.
MIRRORED=(package.accept_keywords package.env package.license package.mask
	package.unmask package.use env patches profile savedconfig repos.conf)

die() { echo "error: $*" >&2; exit 1; }
say() { echo ">>> $*"; }

MOUNTED=()

cleanup() {
	local i
	for ((i = ${#MOUNTED[@]} - 1; i >= 0; i--)); do
		umount -R "${MOUNTED[i]}" || echo "warning: could not unmount ${MOUNTED[i]}" >&2
	done
}

# Run a command as the user who called sudo: the SSH key and the clone are theirs.
as_user() { sudo -H -u "$SUDO_USER" -- "$@"; }

# Fetch the laptop's settings into $STORE. A failed or partial fetch leaves the
# previous copy untouched.
fetch() {
	local new="$STORE.new" name
	local filters=(--include=/make.conf)
	for name in "${MIRRORED[@]}"; do
		filters+=("--include=/$name" "--include=/$name/***")
	done

	as_user rm -rf "$new"
	as_user mkdir -p "$new/portage"
	# -L: the laptop's files are symlinks into its own clone of this repo.
	if as_user rsync -aL -e "ssh -o BatchMode=yes -o ConnectTimeout=10" \
		"${filters[@]}" '--exclude=*' \
		"$LAPTOP:/etc/portage/" "$new/portage/" &&
		as_user rsync -a -e "ssh -o BatchMode=yes -o ConnectTimeout=10" \
			"$LAPTOP:/var/lib/portage/world" "$new/world"; then
		as_user rm -rf "$STORE"
		as_user mv "$new" "$STORE"
		say "copied settings from $LAPTOP"
	else
		as_user rm -rf "$new"
		[ -f "$STORE/world" ] ||
			die "cannot copy settings from $LAPTOP, and there is no earlier copy"
		say "cannot copy from $LAPTOP; using the copy from $(date -r "$STORE/world" '+%F %R')"
	fi
}

# Put the stored copy into the chroot, then adjust make.conf for building here.
apply() {
	local etc="$CHROOT/etc/portage" conf="$CHROOT/etc/portage/make.conf" name

	for name in "${MIRRORED[@]}"; do
		rm -rf "${etc:?}/$name"
		if [ -e "$STORE/portage/$name" ]; then
			cp -r "$STORE/portage/$name" "$etc/$name"
		fi
	done

	cp "$STORE/portage/make.conf" "$conf"
	sed -i "s/-march=native/-march=$MARCH/g" "$conf"
	# Later assignments win, so these override whatever the laptop sets.
	cat >>"$conf" <<-EOF

	# Added by binhost/update-chroot.sh
	MAKEOPTS="-j$JOBS -l$JOBS"
	FEATURES="\${FEATURES} buildpkg binpkg-multi-instance -getbinpkg"
	EOF
	grep -qE -- "^[^#]*-march=$MARCH" "$conf" ||
		die "no -march=$MARCH in $conf: check how the laptop's make.conf sets it"

	cp "$STORE/world" "$CHROOT/var/lib/portage/world"
	# Ownership comes from the unprivileged copy.
	chown -R root:root "$etc"
}

# mount_once <target> <mount arguments...>: mount unless something already is.
mount_once() {
	local target="$1"
	shift
	mountpoint -q "$target" && return
	mount "$@" "$target"
	MOUNTED+=("$target")
}

mount_chroot() {
	local dir conf location
	for dir in sys dev run; do
		if ! mountpoint -q "$CHROOT/$dir"; then
			mount_once "$CHROOT/$dir" --rbind "/$dir"
			# Without this, unmounting would propagate to the host.
			mount --make-rslave "$CHROOT/$dir"
		fi
	done
	mount_once "$CHROOT/proc" -t proc proc

	# This clone appears wherever the laptop's repos.conf expects its own.
	conf="$STORE/portage/repos.conf/loupax-wm.conf"
	location="$(sed -n 's|^location *= *\(.*\)/overlays/gentoo/*$|\1|p' "$conf" 2>/dev/null | head -n1)"
	location="${location:-$REPO}"
	mkdir -p "$CHROOT$location"
	mount_once "$CHROOT$location" --bind "$REPO"

	cp -L /etc/resolv.conf "$CHROOT/etc/resolv.conf"
}

in_chroot() {
	chroot "$CHROOT" /usr/bin/env -i HOME=/root TERM="${TERM:-linux}" \
		/bin/bash -lc "$*"
}

# True if any process is running inside the chroot, such as a manual emerge.
chroot_in_use() {
	local root
	for root in /proc/[0-9]*/root; do
		[ "$(readlink "$root" 2>/dev/null)" = "$CHROOT" ] && return 0
	done
	return 1
}

main() {
	[ $# -eq 0 ] || die "usage: sudo $0"
	[ "$(id -u)" -eq 0 ] || die "must run as root"
	[ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] ||
		die "run with sudo from your own user (its SSH key reaches $LAPTOP)"
	[ -x "$CHROOT/usr/bin/emerge" ] || die "no Gentoo chroot at $CHROOT"
	CHROOT="$(readlink -f "$CHROOT")"
	! chroot_in_use || die "something is already running in $CHROOT; wait for it"

	local home failed=()
	home="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
	STORE="$home/.cache/binhost-laptop"
	as_user mkdir -p "$home/.cache"

	as_user git -C "$REPO" pull --ff-only ||
		say "could not pull $REPO; building from the clone as it is"

	fetch
	apply
	trap cleanup EXIT
	mount_chroot

	say "syncing"
	in_chroot "emerge --sync" || die "sync failed"

	say "updating @world"
	in_chroot "emerge -uDN --with-bdeps=y --keep-going @world" || failed+=("@world")
	in_chroot "emerge --keep-going @preserved-rebuild" || failed+=("@preserved-rebuild")
	# -9999 packages keep their version, so a world update never rebuilds them.
	in_chroot "emerge --keep-going @live-rebuild" || failed+=("@live-rebuild")

	[ ${#failed[@]} -eq 0 ] ||
		die "these did not finish cleanly: ${failed[*]} (see the output above)"
	say "done; packages are in $CHROOT/var/cache/binpkgs"
}

# Everything is in functions so that the git pull above cannot change the
# script while bash is still reading it.
main "$@"; exit
