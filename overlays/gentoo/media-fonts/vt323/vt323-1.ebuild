# Copyright 2026 Kostas Loupasakis
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit font

DESCRIPTION="VT323: monospace font inspired by DEC VT320 terminals (used by tofi)"
HOMEPAGE="https://fonts.google.com/specimen/VT323"
# Pinned to a google/fonts commit so the checksum stays valid.
COMMIT="eb8781e516576b414603df8cd267c0f21c9b4ee2"
SRC_URI="https://raw.githubusercontent.com/google/fonts/${COMMIT}/ofl/vt323/VT323-Regular.ttf -> ${P}-Regular.ttf"
S="${WORKDIR}"

LICENSE="OFL-1.1"
SLOT="0"
KEYWORDS="~amd64"

FONT_SUFFIX="ttf"

src_unpack() {
	cp "${DISTDIR}/${P}-Regular.ttf" "${WORKDIR}/VT323-Regular.ttf" || die
}
