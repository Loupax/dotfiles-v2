#!/bin/bash
# Update the build chroot that mirrors blobby, so that this machine has
# binary packages ready for it. Run on the build machine:
#
#     sudo ./binhost/blobby/update-chroot.sh
#
# It copies blobby's Portage settings and world file (or keeps the last
# copy if blobby is unreachable), pulls this repo, then syncs and updates
# inside the chroot.
#
# The chroot must already exist: a stage3 with dev-vcs/git installed. This
# script does not create it. It does create the signing key, on first run,
# and signs every package that isn't signed yet.
#
# Overridable through the environment: BLOBBY, CHROOT, MARCH, JOBS.
set -euo pipefail

BLOBBY="${BLOBBY:-blobby.local}"
CHROOT="${CHROOT:-/var/chroot/blobby}"
MARCH="${MARCH:-znver1}" # blobby's CPU; "native" would mean this one
JOBS="${JOBS:-$(nproc)}"
# Both are paths inside the chroot.
SIGN_HOME=/var/lib/binhost-signing
PUBLIC_KEY=/var/cache/binhost-key.asc
TRUST_HOME=/etc/portage/gnupg # where Portage looks up keys to verify with
REPO="$(dirname "$(dirname "$(dirname "$(readlink -f "$0")")")")"

# Everything under /etc/portage that affects what gets built. Each is mirrored,
# so a file deleted on blobby is deleted in the chroot too.
MIRRORED=(package.accept_keywords package.env package.license package.mask
	package.unmask package.use env patches profile savedconfig repos.conf)

die() { echo "error: $*" >&2; exit 1; }
say() { echo ">>> $*"; }

MOUNTED=()

# Kill whatever still runs inside the chroot (a leftover daemon keeps its
# mounts busy).
kill_in_chroot() {
	local r pid
	for r in /proc/[0-9]*/root; do
		[ "$(readlink "$r" 2>/dev/null)" = "$CHROOT" ] || continue
		pid="${r#/proc/}"; pid="${pid%/root}"
		kill "$pid" 2>/dev/null || true
	done
}

# Unmount one mount point, retrying while daemons shut down.
unmount() {
	local n
	for n in 1 2 3 4 5; do
		umount -R "$1" 2>/dev/null && return 0
		[ "$n" -eq 2 ] && kill_in_chroot
		sleep 2
	done
	umount -R "$1" || echo "warning: could not unmount $1" >&2
}

cleanup() {
	local i home
	# gpg leaves agents behind, which would keep the chroot busy: one for the
	# signing key and one for the keyring Portage verifies with.
	for home in "$SIGN_HOME" "$TRUST_HOME"; do
		in_chroot "gpgconf --homedir $home --kill all" >/dev/null 2>&1 || true
	done
	for ((i = ${#MOUNTED[@]} - 1; i >= 0; i--)); do
		unmount "${MOUNTED[i]}"
	done
}

# Run a command as the user who called sudo: the SSH key and the clone are theirs.
as_user() { sudo -H -u "$SUDO_USER" -- "$@"; }

# Fetch blobby's settings into $STORE. A failed or partial fetch leaves the
# previous copy untouched.
fetch() {
	local new="$STORE.new" name
	local filters=(--include=/make.conf)
	for name in "${MIRRORED[@]}"; do
		filters+=("--include=/$name" "--include=/$name/***")
	done

	as_user rm -rf "$new"
	as_user mkdir -p "$new/portage"
	# -L: blobby's files are symlinks into its own clone of this repo.
	if as_user rsync -aL -e "ssh -o BatchMode=yes -o ConnectTimeout=10" \
		"${filters[@]}" '--exclude=*' \
		"$BLOBBY:/etc/portage/" "$new/portage/" &&
		as_user rsync -a -e "ssh -o BatchMode=yes -o ConnectTimeout=10" \
			"$BLOBBY:/var/lib/portage/world" "$new/world"; then
		as_user rm -rf "$STORE"
		as_user mv "$new" "$STORE"
		say "copied settings from $BLOBBY"
	else
		as_user rm -rf "$new"
		[ -f "$STORE/world" ] ||
			die "cannot copy settings from $BLOBBY, and there is no earlier copy"
		say "cannot copy from $BLOBBY; using the copy from $(date -r "$STORE/world" '+%F %R')"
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
	# Later assignments win, so these override whatever blobby sets.
	cat >>"$conf" <<-EOF

	# Added by binhost/blobby/update-chroot.sh
	MAKEOPTS="-j$JOBS -l$JOBS"
	EMERGE_DEFAULT_OPTS="--jobs=4 --load-average=$JOBS"
	FEATURES="\${FEATURES} buildpkg binpkg-multi-instance -getbinpkg"
	EOF
	grep -qE -- "^[^#]*-march=$MARCH" "$conf" ||
		die "no -march=$MARCH in $conf: check how blobby's make.conf sets it"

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

	# This clone appears wherever blobby's repos.conf expects its own.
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

# Create the signing key if there is none, and have Portage sign with it.
setup_signing() {
	local key
	in_chroot "set -e
		mkdir -p -m 700 $SIGN_HOME
		if ! gpg --homedir $SIGN_HOME --batch --list-secret-keys --with-colons | grep -q '^sec'; then
			gpg --homedir $SIGN_HOME --batch --pinentry-mode loopback --passphrase '' \
				--quick-generate-key 'loupax binhost' ed25519 sign never
		fi
		gpg --homedir $SIGN_HOME --batch --armor --export >$PUBLIC_KEY
		chmod 644 $PUBLIC_KEY" || die "could not set up the signing key"

	key="$(in_chroot "gpg --homedir $SIGN_HOME --batch --list-secret-keys --with-colons" |
		awk -F: '$1 == "fpr" { print $10; exit }')"
	[ -n "$key" ] || die "no signing key in $CHROOT$SIGN_HOME"

	# The chroot has to trust its own key: Portage verifies each signed package
	# before indexing it, and leaves out the ones it cannot.
	in_chroot "set -e
		getuto
		gpg --homedir $TRUST_HOME --batch --import $PUBLIC_KEY
		gpg --homedir $TRUST_HOME --batch --yes --pinentry-mode loopback \\
			--passphrase-file $TRUST_HOME/pass --quick-lsign-key $key
		gpg --homedir $TRUST_HOME --batch --check-trustdb
		chmod go+r $TRUST_HOME/trustdb.gpg" || die "could not trust the signing key"

	cat >>"$CHROOT/etc/portage/make.conf" <<-EOF
	FEATURES="\${FEATURES} binpkg-signing"
	BINPKG_GPG_SIGNING_GPG_HOME="$SIGN_HOME"
	BINPKG_GPG_SIGNING_KEY="$key"
	EOF
	say "signing with $key (public key: $CHROOT$PUBLIC_KEY)"
}

# Sign what was built without a key, then rebuild the index to match.
sign_packages() {
	in_chroot 'set -o pipefail
		status=0
		while IFS= read -r -d "" pkg; do
			members="$(tar -tf "$pkg")" || { status=1; continue; }
			grep -q "\.sig$" <<<"$members" && continue
			gpkg-sign --allow-unsigned "$pkg" || status=1
		done < <(find "$(portageq pkgdir)" -name "*.gpkg.tar" -print0)
		emaint binhost --fix || status=1
		# emaint succeeds even when it leaves packages out of the index.
		files="$(find "$(portageq pkgdir)" -name "*.gpkg.tar" | wc -l)"
		indexed="$(grep -c "^CPV:" "$(portageq pkgdir)/Packages")"
		if [ "$files" != "$indexed" ]; then
			echo "only $indexed of $files packages are in the index" >&2
			status=1
		fi
		exit $status'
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
		die "run with sudo from your own user (its SSH key reaches $BLOBBY)"
	[ -x "$CHROOT/usr/bin/emerge" ] || die "no Gentoo chroot at $CHROOT"
	CHROOT="$(readlink -f "$CHROOT")"
	! chroot_in_use || die "something is already running in $CHROOT; wait for it"

	local home failed=()
	home="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
	STORE="$home/.cache/binhost-blobby"
	as_user mkdir -p "$home/.cache"

	as_user git -C "$REPO" pull --ff-only ||
		say "could not pull $REPO; building from the clone as it is"

	fetch
	apply
	trap cleanup EXIT
	mount_chroot
	setup_signing

	say "syncing"
	in_chroot "emerge --sync" || die "sync failed"

	say "updating @world"
	in_chroot "emerge -uDN --with-bdeps=y --keep-going @world" || failed+=("@world")
	in_chroot "emerge --keep-going @preserved-rebuild" || failed+=("@preserved-rebuild")
	# -9999 packages keep their version, so a world update never rebuilds them.
	in_chroot "emerge --keep-going @live-rebuild" || failed+=("@live-rebuild")

	say "signing"
	sign_packages || failed+=(signing)

	[ ${#failed[@]} -eq 0 ] ||
		die "these did not finish cleanly: ${failed[*]} (see the output above)"
	say "done; packages are in $CHROOT/var/cache/binpkgs"
}

# Everything is in functions so that the git pull above cannot change the
# script while bash is still reading it.
main "$@"; exit
