# Binary packages for blobby

## Repo
- [x] Script that updates the build chroot: `binhost/blobby/update-chroot.sh`
- [x] Package server service: `binhost/blobby/binhost.initd` (IPv4 and IPv6)
- [x] Package signing in the update script
- [x] `bootstrap.sh` keeps its backups out of the directories Portage reads
- [x] Meta-package makes `.local` names resolve over IPv4
- [x] README section
- [x] PRs #9 to #12 merged

## On brain
- [x] SSH key, so brain can reach blobby
- [x] Unpack a stage3 into `/var/chroot/blobby`
- [x] Copy blobby's Portage settings and world file into it
- [x] Mount and enter the chroot, sync, add the overlays
- [x] Install and start the package server (`loupax-binhost`)
- [x] Let `emerge` in the chroot finish (`wlopm` pinned to its last C version, PR #12)
- [x] First real run of the update script
- [ ] Merge the unmount fix (PR #13), pull on brain, and check that
      `grep blobby /proc/mounts` prints nothing after a run
- [ ] Schedule the weekly run (cron on brain, with `SUDO_USER` set; see below)

## On blobby
- [x] Use Gentoo's official binary host (`getbinpkg` in `make.conf`)
- [x] Reinstall rebuilt packages (`--rebuilt-binaries=y`)
- [x] Pull the repo and run `sudo ./bootstrap.sh blobby`
- [x] Emerge `app-misc/loupax-desktop`
- [x] Check that blobby reaches `http://brain.local:8080/`
- [x] Trust brain's key: see "Blobby, once" in `README.md`
- [x] Add `/etc/portage/binrepos.conf/brain.conf` (same section)
- [x] `emerge -avuDN @world` from the binaries
- [ ] Optional: accept `dev-libs/libuv ~amd64` so `neovim` and `luv` can update

## Every later update
1. On brain: `sudo ./binhost/blobby/update-chroot.sh`
2. Soon after, on blobby: `sudo emerge --sync && sudo emerge -avuDN @world`

The update script pulls the repo, copies blobby's settings and world file over
SSH (or reuses the last copy), updates the packages in the chroot and signs
them. It needs `sudo` from your own user, for the SSH key.

Weekly, from root's crontab on brain:

```
0 3 * * 0  SUDO_USER=loupax /home/loupax/src/dotfiles-v2/binhost/blobby/update-chroot.sh >> /var/log/update-blobby-chroot.log 2>&1
```
