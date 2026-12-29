# dotfiles-v2

Personal Gentoo (OpenRC) desktop: the **dwl** Wayland compositor with
somebar/someblocks/tofi, packaged as a local Portage overlay, plus the
configs and scripts around it.

The goal is that a fresh Gentoo install becomes this desktop with:

```sh
git clone https://github.com/Loupax/dotfiles-v2 ~/src/dotfiles-v2
cd ~/src/dotfiles-v2
sudo ./bootstrap.sh <machine>           # laptop | desktop-nvidia
sudo emerge -av app-misc/loupax-desktop
```

and following the short list of one-time steps `emerge` prints at the end.
If anything in that path fails, the manual route is documented in
[`SETUP-LOG.md`](SETUP-LOG.md); every step there is still valid.

---

## Contents

- [Repository layout](#repository-layout)
- [Fresh install, step by step](#fresh-install-step-by-step)
- [Machines](#machines)
- [How the overlay works](#how-the-overlay-works)
- [Testing changes without a Gentoo box](#testing-changes-without-a-gentoo-box)
- [Binary packages for blobby](#binary-packages-for-blobby)
- [Known issues and gotchas](#known-issues-and-gotchas)
- [What is not automated yet](#what-is-not-automated-yet)
- [Notes for agents](#notes-for-agents)

---

## Repository layout

```
bootstrap.sh                 one-time /etc/portage setup (run as root)
configs/
  portage/                   everything bootstrap.sh links into /etc/portage
    repos.conf/guru.conf       GURU overlay (provides gui-apps/swaync)
    package.accept_keywords/   ** for our live ebuilds, ~amd64 for a few deps
    package.use/               machine-independent USE for the stack
    package.mask/              forces prebuilt zig-bin over a zig+LLVM build
    machines/<machine>/        per-machine files, see "Machines"
  dwl/                       startdwl session launcher, .desktop entry,
                             env.example, wallpaper
  bash/ foot/ readline/ tmux/ tofi/ vifm/   app configs (symlinked into $HOME by user-setup.sh)
  scripts/ sessionizer/      helper scripts (symlinked into ~/.local/bin)
  acpi/ tlp/                 laptop-only /etc files (installed by the
                             meta-package with USE=laptop)
packages/<name>/             per-package personal config (config.h etc.)
  packaging/gentoo/          the actual ebuild for that package
overlays/gentoo/             the Portage overlay, repo name "loupax-wm"
  <category>/<pkg>           symlinks into packages/<name>/packaging/gentoo
  app-misc/loupax-desktop/   meta-package that pulls in the whole desktop
  media-fonts/vt323/         VT323 font (not packaged in Gentoo)
binhost/                     build packages for blobby on the desktop
tests/emerge-pretend.sh      dependency-resolution test in a Gentoo container
user-setup.sh              manual post-emerge setup ($HOME links, services)
SETUP-LOG.md                 history of every manual system change + why
TODO.md                      design plan for automating the $HOME symlinks
```

## Fresh install, step by step

Assumes a working Gentoo base install: OpenRC, a kernel, a bootloader, a
regular user, network, and `dev-vcs/git` (needed to clone this repo and to
sync GURU).

1. **Pick the desktop profile** (only matters on a new install):
   `eselect profile set default/linux/amd64/23.0/desktop`
   and add `wayland` to `USE` in `/etc/portage/make.conf`.
   Do **not** set `VIDEO_CARDS` in `make.conf`; the machine file does it.

2. **Clone and bootstrap:**
   ```sh
   git clone https://github.com/Loupax/dotfiles-v2 ~/src/dotfiles-v2
   sudo ~/src/dotfiles-v2/bootstrap.sh desktop-nvidia   # or laptop
   ```
   The repo path is baked into `/etc/portage/repos.conf/loupax-wm.conf`,
   so if you move the clone later, re-run `bootstrap.sh`.

3. **If Go is not installed yet**, bootstrap it first. Portage's solver
   can't pick `go-bootstrap` on its own on a system with no Go at all,
   and `app-shells/fzf` needs Go:
   ```sh
   sudo emerge --oneshot dev-lang/go-bootstrap
   ```

4. **Break the first-install dependency cycle**, if emerge reports one
   around pillow / harfbuzz / glib / docutils (the plain desktop profile
   hits it on its own, without this repo):
   ```sh
   sudo USE=-truetype emerge --oneshot dev-python/pillow
   ```
   It gets rebuilt with normal USE on the next `@world` update.

5. **Install everything:**
   ```sh
   sudo emerge -av app-misc/loupax-desktop
   ```

6. **Reboot** so the NVIDIA kernel module replaces nouveau (NVIDIA machines).
   Without it dwl fails with `Failed to initialize EGL`. `lspci -k` should
   then show `Kernel driver in use: nvidia`.

7. **Post-install** (as your normal user, not root):
   ```sh
   ./user-setup.sh            # add --laptop on a laptop
   ```
   It links the user configs into `$HOME`, creates `~/Pictures/Screenshots`
   and `~/Videos/Screencaps`, creates `~/.config/dwl/env` from
   `env.example`, enables `seatd`, and adds you to the `seat` and `pipewire`
   groups (plus `acpid`/`tlp` with `--laptop`). It never overwrites an
   existing file; it warns and skips. `~/.config/dwl` stays a **real
   directory** with only `wallpaper.png` symlinked in, so the machine-local
   `env` never ends up inside the git tree.

   Then **log out and back in** so the new groups apply. Still manual:
   - NVIDIA: if the cursor glitches, add `export WLR_NO_HARDWARE_CURSORS=1`
     to `~/.config/dwl/env`.
   - Sound: `user-setup.sh` enables PipeWire's own OpenRC user services
     (`pipewire`, `pipewire-pulse`, `wireplumber`). OpenRC starts them at
     login, which needs elogind to have created `XDG_RUNTIME_DIR` first. If
     there is no sound, check `rc-status --user` and `wpctl status`.

8. **Start the session** from a TTY: `startdwl` (installed to `/usr/bin` by
   the meta-package), or pick "dwl" in a display manager (`dwl.desktop` comes
   from `gui-wm/dwl`).

## Machines

Each directory in `configs/portage/machines/` is one machine. Each file in
it is named after the `/etc/portage` directory it belongs in, and
`bootstrap.sh` links it there as `loupax-machine`:

| File in `machines/<m>/` | Linked as |
|---|---|
| `package.use` | `/etc/portage/package.use/loupax-machine` |
| `package.license` | `/etc/portage/package.license/loupax-machine` |
| any other `package.*` | `/etc/portage/package.*/loupax-machine` |

Machines today:

| Machine | Hardware | Notes |
|---|---|---|
| `laptop` | AMD Ryzen with a Radeon Vega iGPU | `VIDEO_CARDS="amdgpu radeonsi"` (both tokens are needed, or mesa falls back to software rendering); USE `laptop cuda`; accepts `~amd64` and the `NVIDIA-CUDA` license for the CUDA toolkit; battery block in the bar |
| `desktop-nvidia` | Ryzen 7 5700X, RTX 3060 12 GB | `VIDEO_CARDS="nvidia"`; USE `nvidia`; accepts the `NVIDIA-r2`/`NVIDIA-2025` licenses; no battery block |

`VIDEO_CARDS` is set with `*/* VIDEO_CARDS: -* ...` in the machine's
`package.use`, which takes precedence over `make.conf`.

**Adding a machine:** copy the closest directory, adjust it, then run
`tests/emerge-pretend.sh <new-machine>`.

### Meta-package USE flags (`app-misc/loupax-desktop`)

| Flag | Effect |
|---|---|
| `laptop` | Pulls in `wlopm`, `acpid`, `tlp`. Installs `/etc/acpi/events/lid`, `/etc/acpi/lid.sh` (screen off on lid close, no suspend) and `/etc/tlp.d/00-battery-tuning.conf`. |
| `firewall` (default on) | Pulls in `nftables`, installs `/etc/loupax-firewall.nft` and the `loupax-firewall` service (boot runlevel). Incoming: everything from private IPv4 and local IPv6 addresses, only SSH from elsewhere (global IPv6 included). Outgoing is not filtered. Before turning the flag off, run `rc-service loupax-firewall stop` and `rc-update del loupax-firewall boot`. |
| `cuda` | Pulls in `dev-util/nvidia-cuda-toolkit` (`nvcc`, `libcudart`, `libcublas`), installed in `/opt/cuda`, about 6 GB of build space. No driver, so without `nvidia` and an NVIDIA GPU you can compile CUDA code but not run it on a GPU. |
| `nvidia` | Pulls in `x11-drivers/nvidia-drivers` and `nvtop`. |
| `avahi` (default on) | Pulls in `avahi` and `nss-mdns`. On install it adds `mdns4_minimal` to `hosts:` in `/etc/nsswitch.conf` (replacing `mdns_minimal`, so `.local` names resolve over IPv4) and enables and starts `avahi-daemon`, so the machine answers as `<hostname>.local` and advertises SSH and SFTP (avahi's own service files). Turning the flag off later does not undo those edits. |
| `browser` (default on) | Pulls in `rust`, `nspr`, `nss`, `cups` for the `web` browser. `user-setup.sh` then builds and installs `web` itself (see below). |
| `ssh` (default on) | Pulls in `openssh`, installs `/etc/ssh/sshd_config.d/00-loupax.conf` (keys from anywhere, passwords only from private IPv4 and local IPv6 addresses) and enables `sshd`. Global IPv6 counts as outside. |
| `webfonts` (default on) | Pulls in `noto`, `noto-emoji`, `noto-cjk`, `dejavu`, `inter`: several GB of downloads. |

The `web` browser (`Loupax/web`, expected at `../web`, cloned if missing) is
built by `user-setup.sh` rather than Portage, because its build downloads
CEF and installs into `~/.local`. The script runs `install.sh`,
`plugins/install.sh` and `init-profile.sh` when the meta-package was built with
`browser`; force it with `--browser` or skip it with `--no-browser`. It does
not set `web` as the default browser (`../web/set-default-browser.sh` does).

On a small machine, turn the heavy ones off in its `package.use`:
`app-misc/loupax-desktop -webfonts -browser`.

`gui-apps/someblocks` has a `battery` flag (default on) that controls the
battery block in the bar.

## How the overlay works

- The overlay is `overlays/gentoo/`, repo name **`loupax-wm`**
  (`profiles/repo_name`), master `gentoo`, thin manifests.
- Each package directory in the overlay is a **symlink** to
  `packages/<name>/packaging/gentoo/`, so a package's ebuild sits next to
  its personal config (`config.h`, `blocks.h`, ...). Files the ebuild
  copies in come from its `files/` directory, which in turn symlinks back
  to the config in `packages/<name>/` or `configs/`. Portage resolves
  per-file symlinks in `files/` fine. Avoid symlinking the whole `files/`
  directory.
- The WM ebuilds (`dwl`, `somebar`, `someblocks`, `tofi`, `waylock`,
  `wlopm`) are **live `-9999` ebuilds** that build from the `Loupax/*`
  forks on GitHub (`git-r3`). They have empty `KEYWORDS`, which is why
  `package.accept_keywords/loupax-wm` accepts `**` for them.
- **Editing an ebuild or a config it compiles in changes nothing until
  that package is re-emerged**, e.g.
  `sudo emerge --oneshot gui-apps/somebar::loupax-wm`. This has caused
  confusion before (see "somebar VT-switch crash" in `SETUP-LOG.md`).
- **Ebuild dependencies can't name a repository.** Write `gui-wm/dwl`,
  not `gui-wm/dwl::loupax-wm`. The `::repo` form only works on the
  command line and in `/etc/portage` files.
- `waylock`'s Zig dependencies are why it has a real `Manifest` and why
  `package.mask` forces `dev-lang/zig-bin`.

## Testing changes without a Gentoo box

```sh
tests/emerge-pretend.sh                  # all machines
tests/emerge-pretend.sh desktop-nvidia   # one machine
REFRESH=1 tests/emerge-pretend.sh        # re-pull the Portage tree and GURU
```

This starts an official `gentoo/stage3` container, switches it to the
desktop profile, runs the real `bootstrap.sh`, and runs
`emerge --pretend app-misc/loupax-desktop`. Nothing is compiled. A
non-zero exit means some machine's dependency graph did not resolve. The
full emerge output is saved to `~/.cache/loupax-dotfiles/emerge-pretend-<machine>.log`.

- Requirements: podman (or `PODMAN=docker`) and roughly 1 GB for the
  images on the first run.
- The `glibc ... masked by: package.mask` notice in the logs comes from
  the stage3 image being older than the tree. It is harmless and does not
  affect the result.
- What it does **not** test: whether the live ebuilds actually compile,
  and anything at runtime (seatd, D-Bus, NVIDIA + wlroots).

## Binary packages for blobby

The desktop can compile for blobby. It keeps a chroot set up like
blobby (`/var/chroot/blobby`), and serves what it builds there. Blobby takes a
package from the desktop if there is a matching one, then tries Gentoo's
official binary host, and otherwise compiles it. The two machines
stay independent: nothing fails on blobby when the desktop is off.

### Desktop, once

1. Unpack an `amd64-openrc` stage3 into `/var/chroot/blobby`, copy
   blobby's `/etc/portage` and world file into it, and install
   `dev-vcs/git` inside (the overlays sync over git).
2. Serve the packages:

   ```sh
   sudo install -m 755 binhost/blobby/binhost.initd /etc/init.d/loupax-binhost
   sudo rc-update add loupax-binhost default
   sudo rc-service loupax-binhost start
   ```

### Desktop, to update

```sh
sudo ./binhost/blobby/update-chroot.sh
```

It copies blobby's settings and world file over SSH (keeping the last
copy if blobby is off), syncs, updates `@world` and the `-9999`
packages, and signs the results. The first run creates the signing key.

Blobby's `package.*` files and `make.conf` decide what runs as root in
the chroot, so treat access to blobby as access to the desktop.

### Blobby, once

After the desktop's first run, copy the public key over an SSH connection
(not over the web server, which anyone on the network could impersonate):

```sh
scp brain.local:/var/chroot/blobby/var/cache/binhost-key.asc /tmp/
sudo getuto        # creates /etc/portage/gnupg if it is missing
g=/etc/portage/gnupg
sudo gpg --homedir $g --import /tmp/binhost-key.asc
fpr=$(gpg --show-keys --with-colons /tmp/binhost-key.asc | awk -F: '$1 == "fpr" { print $10; exit }')
sudo gpg --homedir $g --pinentry-mode loopback --passphrase-file $g/pass --quick-lsign-key "$fpr"
sudo gpg --homedir $g --check-trustdb
sudo chmod go+r $g/trustdb.gpg
```

`/etc/portage/binrepos.conf/brain.conf`:

```ini
[brain]
priority = 10
sync-uri = http://brain.local:8080/
location = /var/cache/binhost/brain
verify-signature = true
```

And at the end of `/etc/portage/make.conf`:

```sh
FEATURES="${FEATURES} getbinpkg"
EMERGE_DEFAULT_OPTS="${EMERGE_DEFAULT_OPTS} --rebuilt-binaries=y"
```

`--rebuilt-binaries` picks up `-9999` packages that the desktop rebuilt under
the same version.

### Keeping them in step

Run the desktop's script, then `emerge --sync` and update blobby soon
after. Packages released in between, or added to blobby since the last
run, compile on blobby. Old packages are not cleaned out of the chroot
yet.

## Known issues and gotchas

- **NVIDIA + wlroots:** wlroots doesn't officially support the
  proprietary driver, but it generally works with recent drivers and
  explicit sync. It requires `nvidia-drm.modeset=1`. If the cursor
  flickers or disappears, add `export WLR_NO_HARDWARE_CURSORS=1` to
  `~/.config/dwl/env`; for rendering glitches, try
  `export WLR_RENDERER=vulkan`. Keep the kernel and `nvidia-drivers` in
  step: a kernel newer than the driver supports breaks the module build.
- **nvidia-drivers flags:** `kernel-open` no longer exists. The open
  kernel modules are always used, which suits Turing and newer cards.
- **No elogind/systemd session bus:** `startdwl` wraps dwl in
  `dbus-run-session`, and PipeWire runs as OpenRC user services. Don't
  "fix" this by launching PipeWire from `startdwl`; keeping audio
  independent of the compositor was a deliberate choice.
- **`XDG_RUNTIME_DIR`** has to exist. elogind provides it.
  Without it, `startdwl` falls back to `/run/user/<uid>` if writable, else a
  private `/tmp/xdg-runtime-<uid>` (mode 0700).
- **Fonts:** `0xProto Nerd Font Mono` (bar) comes from `media-fonts/nerdfonts`
  (GURU, `~amd64`, `USE=0xproto`); `VT323` (tofi) from this overlay's
  `media-fonts/vt323`. Both are pulled in by the meta-package.
- **recorder:** `wf-recorder -a` needs PulseAudio support, and the script
  encodes with libvpx-vp9, so `package.use` enables `wf-recorder[pulseaudio]`
  and `ffmpeg-compat[vpx,pulseaudio]`. After pulling this change run
  `emerge -avuDN app-misc/loupax-desktop` to rebuild them.
- **`pactl`** comes from `media-libs/libpulse` (listed in the meta-package);
  `startdwl` uses it to refresh the bar's volume block when the volume changes.
- **waylock / `lock-session`** (Ctrl+Alt+L): the `Loupax/waylock` fork targets
  Zig 0.16, so the ebuild uses `ZIG_SLOT=0.16` with prebuilt `zig-bin`. The
  fork installs `lock-session` itself. Video backgrounds need `ffmpeg`/`ffprobe`
  (not installed; `ffmpeg-compat` doesn't ship them), but a raw `.bgra` file
  via `WAYLOCK_VIDEO` needs neither. waylock is setuid root; killing it
  crashes dwl by design (see the ebuild's post-install notes).
- **swaybg only loads PNG** (built without `gdk-pixbuf`), which is why the
  wallpaper is a `.png`.
- **CONFIG_PROTECT:** the laptop's `/etc` files are protected config. On a
  machine where they already exist (for example as hand-made symlinks),
  the first merge leaves `._cfg*` files for `dispatch-conf` to resolve.

## What is not automated yet

- **Making `user-setup.sh` part of emerge:** it is a manual script because
  Portage has no notion of the human user. See `TODO.md`.
- **foot themes:** nothing to migrate; `foot.ini` includes the packaged theme from `/usr/share/foot/themes/`.
- **Base system:** kernel, bootloader, `make.conf` (`MAKEOPTS`, global
  `USE`), users. These are per-machine by nature.

## Notes for agents

If you're an AI agent helping set up or debug this:

- Read this file, then `SETUP-LOG.md`. The log records every system
  change and every dead end; most problems you're likely to hit are
  already described there with their fix.
- `SETUP-LOG.md` is the place to record any change you make **outside**
  the repo (in `/etc`, services, groups). Add a dated section and say why,
  not only what.
- Before changing `configs/portage/`, an ebuild, or a machine file, run
  `tests/emerge-pretend.sh`. It catches invalid atoms, wrong categories,
  license and keyword masks, and USE conflicts in a few minutes.
- `/etc/portage` entries created by `bootstrap.sh` are symlinks into this
  repo, so edit the repo copy, not `/etc/portage`. A file that isn't a
  symlink was put there by hand or by an older setup.
- Root-level changes (emerge, rc-update, usermod) have so far been run by
  the user, from scripts or commands the agent wrote out. Ask before
  running anything as root.
- Diagnosing a component that crashes: run it by hand with stderr going
  to a file and reproduce the problem. That's how the somebar layer-shell
  crash was found.
- Live ebuilds build from the `Loupax/*` GitHub forks. A fix may belong
  in the fork rather than in an ebuild patch. Some ebuild patches exist
  only because the fork was never updated, for example somebar's
  `closed` handler.
