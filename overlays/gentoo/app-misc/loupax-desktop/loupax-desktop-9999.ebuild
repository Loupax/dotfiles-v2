# Copyright 2026 Kostas Loupasakis
# Distributed under the terms of the GNU General Public License v2

EAPI=8

DESCRIPTION="Meta package for the loupax dwl desktop: WM stack, tools, system configs"
HOMEPAGE="https://github.com/Loupax/dotfiles-v2"
S="${WORKDIR}"

LICENSE="metapackage"
SLOT="0"
KEYWORDS=""
IUSE="laptop nvidia +browser +webfonts"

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
# The `web` browser (built by post-install.sh, not Portage): its toolchain and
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
RDEPEND+="
	laptop? (
		gui-apps/wlopm
		sys-power/acpid
		sys-power/tlp
		sys-auth/elogind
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
	elog "One-time setup this package can't do for you:"
	elog "  rc-update add seatd default && rc-service seatd start"
	elog "  usermod -aG seat,pipewire <you>   (then log in again)"
	elog "  rc-update --user add pipewire-session default"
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
