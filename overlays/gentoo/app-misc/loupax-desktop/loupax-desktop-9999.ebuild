# Copyright 2026 Kostas Loupasakis
# Distributed under the terms of the GNU General Public License v2

EAPI=8

DESCRIPTION="Meta package for the loupax dwl desktop: WM stack, tools, system configs"
HOMEPAGE="https://github.com/Loupax/dotfiles-v2"
S="${WORKDIR}"

LICENSE="metapackage"
SLOT="0"
KEYWORDS=""
IUSE="cuda laptop nvidia +avahi +browser +firewall +ssh +webfonts"

# Window manager stack (this overlay)
RDEPEND="
	gui-wm/dwl[X]
	gui-apps/somebar
	gui-apps/someblocks
	gui-apps/tofi
	gui-apps/waylock
"
# Session plumbing: seat daemon, session bus, sound (libpulse provides pactl,
# which startdwl uses to refresh the bar's volume block)
RDEPEND+="
	sys-auth/seatd[server]
	sys-apps/dbus
	media-video/pipewire[dbus,sound-server]
	media-video/wireplumber
	media-libs/libpulse
"
# elogind creates XDG_RUNTIME_DIR at login, which OpenRC needs to start the
# user services (PipeWire)
RDEPEND+="
	sys-auth/elogind
	sys-auth/pambase[elogind]
"
# What startdwl, dwl's keybinds and configs/scripts call
RDEPEND+="
	gui-terms/foot
	gui-apps/swaybg
	gui-apps/swaync
	media-sound/playerctl
	x11-libs/libnotify
	gui-apps/slurp
	gui-apps/grim
	gui-apps/swappy
	gui-apps/wl-clipboard
	gui-apps/wf-recorder
	app-misc/tmux
	app-shells/fzf
	dev-util/github-cli
	dev-vcs/git
	app-editors/neovim
	app-misc/fastfetch
	sys-process/htop
	sys-process/btop
	app-misc/vifm
"
# Fonts: 0xProto Nerd Font (somebar/someblocks glyphs), VT323 (tofi)
RDEPEND+="
	media-fonts/nerdfonts[0xproto]
	media-fonts/vt323
"
# The `web` browser (built by user-setup.sh, not Portage): its toolchain and
# runtime libraries. USE=-browser to skip, e.g. on a Pi.
RDEPEND+="
	browser? (
		|| ( dev-lang/rust dev-lang/rust-bin )
		dev-libs/nspr
		dev-libs/nss
		net-print/cups
	)
"
# Web fonts, several GB of downloads (USE=-webfonts to skip)
RDEPEND+="
	webfonts? (
		media-fonts/noto
		media-fonts/noto-emoji
		media-fonts/noto-cjk
		media-fonts/dejavu
		media-fonts/inter
	)
"
# Firewall: everything from the LAN, only SSH from outside
RDEPEND+="
	firewall? ( net-firewall/nftables )
"
# SSH server: keys from anywhere, passwords only from the LAN
RDEPEND+="
	ssh? ( net-misc/openssh )
"
# mDNS: reach this machine as <hostname>.local and resolve others
RDEPEND+="
	avahi? (
		net-dns/avahi[dbus]
		sys-auth/nss-mdns
	)
"
# CUDA compiler and libraries (nvcc, libcudart, libcublas are all in the
# toolkit). Does not pull in the driver: running on a GPU needs USE=nvidia.
RDEPEND+="
	cuda? ( dev-util/nvidia-cuda-toolkit )
"
RDEPEND+="
	laptop? (
		gui-apps/wlopm
		sys-power/acpid
		sys-power/tlp
	)
	nvidia? (
		x11-drivers/nvidia-drivers
		sys-process/nvtop
	)
"

src_install() {
	# files/ holds symlinks into configs/; doins would install them as
	# (dangling) symlinks, so dereference them first.
	cp -rL "${FILESDIR}" "${T}"/files || die

	# Session launcher, system-wide so no $HOME links. The wayland-sessions
	# entry (Exec=startdwl) comes from gui-wm/dwl itself.
	dobin "${T}"/files/startdwl
	# Default wallpaper; startdwl prefers ~/.config/dwl/wallpaper.png
	insinto /usr/share/loupax-desktop
	doins "${T}"/files/wallpaper.png

	if use ssh; then
		insinto /etc/ssh/sshd_config.d
		newins "${T}"/files/sshd-loupax.conf 00-loupax.conf
	fi

	if use firewall; then
		insinto /etc
		newins "${T}"/files/loupax.nft loupax-firewall.nft
		newinitd "${T}"/files/loupax-firewall.initd loupax-firewall
	fi

	if use laptop; then
		insinto /etc/acpi/events
		newins "${T}"/files/acpi-lid-event lid
		exeinto /etc/acpi
		newexe "${T}"/files/acpi-lid.sh lid.sh
		insinto /etc/tlp.d
		doins "${T}"/files/00-battery-tuning.conf
	fi
}

pkg_postinst() {
	if [[ -z ${ROOT} ]] && type -P rc-update >/dev/null; then
		rc-update add elogind boot || ewarn "could not enable elogind"
	fi

	# Only on the live system; a broken ruleset is never loaded
	if use firewall && [[ -z ${ROOT} ]] && type -P rc-update >/dev/null; then
		if nft -c -f /etc/loupax-firewall.nft; then
			rc-update add loupax-firewall boot ||
				ewarn "could not enable loupax-firewall"
			if rc-service loupax-firewall status >/dev/null 2>&1; then
				rc-service loupax-firewall reload ||
					ewarn "could not reload the firewall"
			else
				rc-service loupax-firewall start ||
					ewarn "could not start the firewall"
			fi
		else
			ewarn "nft rejected /etc/loupax-firewall.nft: firewall not loaded"
		fi
	fi

	# Only on the live system; never reload onto a config sshd rejects
	if use ssh && [[ -z ${ROOT} ]] && type -P rc-update >/dev/null; then
		ssh-keygen -A
		if /usr/sbin/sshd -t; then
			rc-update add sshd default || ewarn "could not enable sshd"
			if rc-service sshd status >/dev/null 2>&1; then
				rc-service sshd reload || ewarn "could not reload sshd"
			else
				rc-service sshd start || ewarn "could not start sshd"
			fi
		else
			ewarn "sshd -t failed: sshd was not reloaded, check its config"
		fi
		elog "SSH from outside the LAN needs your public key in ~/.ssh/authorized_keys"
	fi

	if use avahi; then
		# Resolve .local names, over IPv4 only: a global IPv6 answer is tried
		# first, and the firewall of the machine being reached drops it
		local nsswitch="${EROOT}"/etc/nsswitch.conf
		if [[ -f ${nsswitch} ]]; then
			sed -i -E '/^hosts:/{s/\<mdns_minimal\>/mdns4_minimal/;/mdns/!s/\<dns\>/mdns4_minimal [NOTFOUND=return] &/}' \
				"${nsswitch}" || ewarn "could not edit ${nsswitch}"
		fi
		# Only on the live system, not when installing into another ROOT
		if [[ -z ${ROOT} ]] && type -P rc-update >/dev/null; then
			rc-update add avahi-daemon default ||
				ewarn "could not enable avahi-daemon"
			rc-service avahi-daemon start ||
				ewarn "could not start avahi-daemon"
		fi
	fi

	elog "One-time setup this package can't do for you (./user-setup.sh does it):"
	elog "  rc-update add seatd default && rc-service seatd start"
	elog "  usermod -aG seat,pipewire <you>   (as root, then log in again)"
	elog "  as your user, without sudo, for each of pipewire, pipewire-pulse"
	elog "  and wireplumber: rc-update --user add <service> default"
	if use laptop; then
		elog "  rc-update add acpid default && rc-update add tlp default"
	fi
	if use nvidia; then
		elog ""
		elog "NVIDIA under wlroots: boot with nvidia-drm.modeset=1 nvidia-drm.fbdev=1."
		elog "If the cursor glitches, add to ~/.config/dwl/env:"
		elog "  export WLR_NO_HARDWARE_CURSORS=1"
	fi
}
