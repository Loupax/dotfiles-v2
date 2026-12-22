# Blobby: where the time goes when installing binary packages

Measured on blobby on 2026-12-22, about 19 minutes into the first
`emerge -avuDN @world` run from brain's binaries. Nothing compiles any more;
this is what is left.

## Hardware
| | |
|---|---|
| CPU | Ryzen 5 PRO 2500U, 4 cores / 8 threads, 1.6-2.0 GHz base |
| RAM | 14.5 GiB, 13.5 GiB of it page cache, swap unused |
| Disk | Samsung MZVLB512HAJQ NVMe (512 GB) |
| Network | Wi-Fi only (5 GHz, channel 48, 80 MHz); the Ethernet port has no cable |

## Findings
- **The machine is idle.** `vmstat` shows 86-93% idle, 0% I/O wait. Pressure
  stall info for CPU, I/O and memory is about 0 (I/O 0.3% over 5 minutes).
  Neither the CPU, the disk nor memory is the limit.
- **Downloading is finished.** Network receive was 0 KiB/s over a 30 s sample.
  `/var/cache/binhost/brain` holds 3.3 GB and the last file landed at about
  11:52. Emerge started at 11:41 and the first merge was at 11:47, so about
  six minutes went on downloading before merging began.
- **What is left is per-package overhead, one package at a time.** In 30 s of
  `ps` samples the work was always one package: a new `ebuild.sh` for
  `preinst`, `postinst` and `prerm`, `filter-bash-environment.py`, and
  `pid-ns-init`, each living under a second and using one or two cores.
- **Merge rate: about 13 packages per minute**, roughly 4.6 s each (161
  merged in 12.5 minutes; per-minute counts ranged from 5 to 17). It does not
  depend on package size. A few packages took 10-30 s (`libpng` 31 s,
  `mpdecimal` 15 s, `inter` and `noto` fonts 11-13 s).
- **Emerge itself** runs at about 13% CPU on average (the parent) plus short
  Python children at 40-50%.

## From emerge.log: first two runs (copy taken 12:15)
| | run 1 | run 2 |
|---|---|---|
| started | 11:41 | 12:12 (restart after Ctrl-C) |
| `--jobs` | 2 (from `EMERGE_DEFAULT_OPTS`) | 3 |
| packages in the list | 730 | 428 |
| completed at the time of the copy | 302 (23.6 min of merging) | 22 (2.2 min of merging) |
| before the first merge | 358 s | 57 s |
| merge rate | 12.8 packages/min | 9.9 packages/min (too short to trust) |
| source of the binaries | 239 brain, 64 Gentoo binhost | 40 brain, 6 Gentoo |

- The first run already used `--jobs=2`, so the 13 packages/min measured above
  is with two jobs, not one.
- About 6 minutes of run 1 went on fetching before anything merged. Run 2 had
  the files cached and started merging after 57 s, which is dependency
  resolution and checking.
- From the `>>> emerge` line to `::: completed` a package takes 70-90 s on
  average (up to 250 s), while the throughput is one package per 4.7 s. Jobs
  are started early and wait for the serialised merge step, so the cost per
  package is in that step. It is not related to size: `linux-firmware`
  (860 MB) took 248 s, and so did `nettle` and `libassuan`.
- Roughly 79% of the binaries came from brain, the rest from Gentoo's own
  binhost (packages brain does not build, or whose USE differed).
- `--jobs=3` has too little data (3 minutes) to say whether it helps. It has
  not been clearly faster than `--jobs=2` so far.

## From emerge.log: the finished run (copy taken after 16:06)
The run was restarted in tmux at 12:18 with `--jobs=3`.

| | |
|---|---|
| packages | 369 of 369, finished at 16:06, no failures |
| merge time | 32.5 min, **11.3 packages/min** |
| from brain / Gentoo binhost | 287 / 78 |
| compiled on blobby | 4: `gpep517`, `wheel`, `charset-normalizer` (the ignored-binary USE mismatch) and `libsecret` |

- The 3 h 15 min between the start and the first merge was `--ask` waiting for
  an answer, not work.
- All three runs together: 730 packages in about 61 minutes of merging
  (12.8, 12.1 and 11.3 packages/min).
- **`--jobs=3` was not faster than `--jobs=2`** (11.3 against 12.8
  packages/min, within noise or slightly worse). Merging is serialised, so
  more jobs do not help. Setting `--jobs` back to 2 is fine.
- Run 1 spent 6 minutes fetching before the first merge. That, plus resolving
  dependencies, is the only part that more bandwidth would shorten.

## How this was measured, and its limits
- The first set of numbers (above) comes from the modification times of
  `/var/db/pkg/*/*` entries and from `ps`. The table comes from a copy of
  `/var/log/emerge.log` at `/tmp/emerge.log` on blobby.
- One snapshot of a run in progress. Numbers will change as it finishes and on
  smaller weekly runs.

## Ideas, from most to least likely to help
1. **Do nothing for weekly runs.** Only changed packages are replaced, so a
   normal run is a fraction of this first one.
2. **More `--jobs`: tried, no gain.** 2 gave 12.8 and 3 gave 11.3 packages/min.
3. **Skip needless reinstalls.** `--rebuilt-binaries=y` replaces a package
   whenever brain's binary is newer, even at the same version. Compare with
   `emerge -pvuDN @world` after the first run to see whether the weekly list is
   still inflated.
4. **Wired network** is not the limit now, but would cut the six minutes of
   downloading if the cache grows.
5. **Fewer packages**, for example by dropping rarely used ones from `world`.
   Nothing here is urgent.
