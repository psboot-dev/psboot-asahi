# psboot-asahi

[psboot](https://github.com/psboot-dev/psboot) on Apple Silicon Macs, installed from macOS with
[Asahi Linux](https://asahilinux.org)'s installer at `installer.rev` (its version and sha256):

```sh
curl -sSfL https://asahi.psboot.dev/install | sh
```

It makes a new macOS boot volume with Asahi's m1n1 (stage 1) and a 1 GB FAT ESP beside it, which holds:

- `m1n1/boot.bin`: Asahi's m1n1 at `m1n1.rev` (stage 2, as released), psboot's logo, the Macs' device trees
  from the Asahi kernel at `linux.rev` with `dts/fairydust.patch` ([Displays on USB-C](#displays-on-usb-c)), and
  Asahi's U-Boot at `u-boot.rev` with `u-boot.config`'s lines and `bootcmd.cmd`, its boot command.
- `EFI/BOOT/BOOTAA64.EFI` and `psboot/plugins/`: psboot at `psboot.rev`, built here on the Asahi kernel at
  `linux.rev` with psboot's kernel config, `kernel.config`'s options and the kernel patches in `patches/series`;
  each says why it is needed. Its initramfs has psboot's own installer, psboot-install, with `install.conf`, and
  psboot's logo, which psboot draws where m1n1 did, behind its log, from its start to the system it boots.

U-Boot loads psboot from that ESP without a prompt, with the Mac's firmware that the installer copied from macOS
(`vendorfw/firmware.cpio`) as its initrd, and keeps EFI variables Linux can set. It does so over m1n1's logo, with
no logo of its own, no USB and no line on the screen but its version; only without psboot there does it start USB
and show its console, to boot from a USB drive. Updating psboot is replacing the files of the second item;
`boot.bin` changes only with m1n1, the device trees or U-Boot.

On a Mac with a notch, U-Boot passes psboot `psboot.screen_top_offset=` with the notch's height from m1n1's device
tree, so that psboot draws its logo where m1n1 drew it.

A system on the kernel bundle ([Installing Linux](#installing-linux)) updates psboot by itself: the daily timer that
fetches a new bundle gets psboot with it, and `psboot-update.service` puts a newer one on the ESP at the next start, with
its plugins and `boot.bin` (the one before stays as `m1n1/boot.bin.old`); `sudo systemctl mask psboot-update` stops that.
The settings at the end of the `boot.bin` it replaces (`display=`, `chosen.*=` and m1n1's others) go into the new one;
a `boot.bin` with a newer m1n1, or whose parts are not all known, stays as it is.
Without such a system, take **Update psboot** in Settings, in psboot's Advanced menu: with a network, it
downloads the files that changed from [esp/](https://asahi.psboot.dev/esp/SHA256SUMS), checks them and writes them on
the ESP it was started from. Or unzip [latest.zip](https://asahi.psboot.dev/latest.zip) over its ESP (the EFI
partition the installer made for psboot, not another OS's) once it matches
[SHA256SUMS](https://asahi.psboot.dev/SHA256SUMS), for example from Linux with the ESP mounted at `/mnt`:

```sh
curl -sSfL -O https://asahi.psboot.dev/latest.zip -O https://asahi.psboot.dev/SHA256SUMS
sha256sum --ignore-missing -c SHA256SUMS && sudo unzip -o latest.zip -d /mnt
```

When the Mac no longer gets to psboot after `psboot-update.service` put in a new `boot.bin` (the other two ways keep no
old one), hold the power button, start macOS and put the one before it back, in Terminal. `diskutil list` shows psboot's
ESP, the 1 GB EFI partition "EFI - PSBOO…", here `disk0s4`:

```sh
mkdir /tmp/esp && sudo diskutil mount -mountPoint /tmp/esp disk0s4
sudo cp /tmp/esp/m1n1/boot.bin.old /tmp/esp/m1n1/boot.bin
sudo diskutil unmount /tmp/esp
```

Then, in the system on the kernel bundle, `sudo systemctl mask psboot-update` until a build that starts is published: the
next newer psboot brings its own `boot.bin` again.

EFI variables survive reboots in the ESP's `ubootefi.var`, as on the other machines psboot starts under U-Boot.

A Linux with Asahi's `update-m1n1` can make `boot.bin` itself, from
[update-m1n1/m1n1.bin](https://asahi.psboot.dev/update-m1n1/m1n1.bin) (m1n1 with psboot's logo) as `M1N1=`,
[update-m1n1/u-boot-nodtb.bin](https://asahi.psboot.dev/update-m1n1/u-boot-nodtb.bin) as `U_BOOT=` and, as `DTBS=`,
[update-m1n1/dtbs.bin](https://asahi.psboot.dev/update-m1n1/dtbs.bin), the device trees here, or its own kernel's; all are in
`SHA256SUMS`, and in the OCI artifact `ghcr.io/<owner>/psboot-asahi:<commit's first 12 digits>` (`latest` for main),
with `psboot.efi` and its plugins, which images take for `psbootctl update`.
[update-m1n1/LICENSES](https://asahi.psboot.dev/update-m1n1/LICENSES) names the licence and source of each of the three
and has the licences' texts; the artifact has the release's `LICENSES`, which is `psboot/LICENSES` on the ESP. The
sources of m1n1 (with its crates) and U-Boot as built, with what this repository adds to them, are beside the binaries
in both places: `m1n1_<tag>-source.tar.xz` and `u-boot_<tag>-source.tar.xz`.
A newer psboot from the kernel bundle, "Update psboot" and unzipping `latest.zip` put psboot's own `boot.bin` back until
`update-m1n1` runs again.

## macOS in the menu

psboot's `apple` plugin lists macOS and the other systems in the Mac's boot picker; iBoot starts the one picked after a
restart (asahi-bless's `--next`), when psboot came from m1n1. psboot's own stub is not among them: m1n1's
`/chosen/apfs-preboot-uuid` names it (aurora-silicon's m1n1 passes it on; Asahi's does not), else it is the small APFS
container next to the ESP. Last before a kexec, the plugin unbinds the Mac's USB-C ports for the next kernel to start
them anew.

## Installing Linux

psboot, and Fedora through it, boot on a MacBook Pro 14" (M2 Pro), with its keyboard, trackpad, NVMe and USB-C,
and "Install from bootc" has run there; no other Mac has been tried. **It writes the partition table of the disk macOS
is on:** try it only on a Mac whose data is backed up.

1. Leave free space for Linux. In the Asahi installer, `r` ("Resize an existing partition to make space for a new
   OS") shrinks macOS; then `f` ("Install an OS into free space") installs psboot, which takes 3.5 GB of that space
   (its ESP, and the 2.5 GB macOS volume every boot option has). The installer leaves the rest free: free at least
   16 GiB more than psboot's 3.5 GB, and more for the system's updates and your data.
2. In psboot's Advanced menu, "Install from bootc", with Wi-Fi or a cable, offers a few well-known images
   (Fedora Silverblue and Kinoite, AlmaLinux and more), any other arm64 bootc image by its reference,
   such as `quay.io/fedora-ostree-desktops/silverblue:45`, and a size: all of the free space, half of it, or
   less. Before anything is written it says what changes: one new partition in the free space, between psboot's ESP
   and the recovery partition at the end of the disk. The recovery partition's number, and that of any
   other partition after the free space, goes up by one (5 becomes 6, for example); nothing is moved or resized,
   and macOS and its data are not touched. The system is installed on ostree, its kernel in its own `/boot`, or on
   composefs (one such system per ESP), its kernels and entries on psboot's ESP beside psboot's
   files, which stay as they are;
   psboot's menu boots it.
3. "Partition" in the same menu, on that disk, has "Remove" for a system "Install from bootc" put there (a partition
   whose GPT name starts with `psboot:`), after asking twice; the recovery partition gets its number back and
   the space is free again.
   Nothing else can be removed there.

The other way: from a bootc system installed with its own installer, `sudo bootc switch <image>` moves
it to another image.

An image without an Asahi kernel (fedora-bootc, a Fedora or EL image as it comes) boots on psboot's kernel bundle
([Another kernel](https://github.com/psboot-dev/psboot/blob/main/docs/kernel-bundle.md)) in its `/var/lib/psboot/kernel`, with the ESP's
`vendorfw/firmware.cpio` for the Mac's own firmware: Fedora Asahi Remix's kernel-16k (`psboot-asahi-platform`), or for an
EL 10 image the CentOS Hyperscale SIG's (`psboot-asahi-platform-el10`), which is often some releases behind but built with
EL's compiler, for the kernel modules a system builds. "Install from bootc" puts it there for such an image; a daily timer
keeps it at the kernel-16k that `kernel-16k.rev` or `kernel-16k-el10.rev` names on main. Both take it only as
`pages.yml` on main signed it (cosign, without a key). What is not the
kernel's (the speakers' speakersafetyd and asahi-audio, the Touch Bar's tiny-dfr, the battery's charge limit, on EL Mesa
with the GPU's driver) is packages the image does not have: the bundle names them, and where they come from, in
`sysext-packages.d/50-psboot-asahi.toml` for [rpm-sysext](https://github.com/eseiker/rpm-sysext) (0.7.0 or later), which
makes a layer of them over the image. The bundle's `hook` (`platform/hook`) has it done: for a new install before the
first boot, or on a system that is there by `sudo /var/lib/psboot/kernel/hook setup /`, after a restart and once there
is a network. A server image (fedora-bootc, almalinux-bootc, centos-bootc) comes without Wi-Fi and needs a wired adapter
for that. AlmaLinux 10.3 has no LLVM for that Mesa and stays without the GPU; CentOS Stream 10 and AlmaLinux Kitten have
it.

## Displays on USB-C

`boot.bin`'s device trees have what Asahi's experimental
[fairydust](https://github.com/AsahiLinux/linux/tree/fairydust) branch adds for DisplayPort on one USB-C port of the M1
and M2 Macs. A display needs that branch's `tps6598x-core` in the system's kernel too. The kernel bundle (`fairydust/`)
and the [`asahi` images](https://github.com/psboot-dev/images#apple-silicon) have it, off until `sudo systemctl enable
--now asahi-fairydust`; without it the port has no display, as before. Tried on a MacBook Pro 14" (M2 Pro) only, where
it is the front left port. `update-m1n1` keeps it with `update-m1n1/dtbs.bin` as its `DTBS=`; the kernels' own trees do
not have it.

## Build

`./build.sh <site>` writes what the installer reads (`installer_data.json`, `os/psboot-<time>.zip`, `install`),
`latest.zip` (that ESP's files alone), `esp/` (the same, one by one, for "Update psboot") and `update-m1n1/`, with
`SHA256SUMS` of them: m1n1 at `m1n1.rev`, the device trees and kernel at `linux.rev` (its own release, not tied to
psboot's kernel version), Asahi's U-Boot at `u-boot.rev` and psboot at `psboot.rev`, whose version gets this
repository's commit after it (`<psboot's version>+<time>g<hash>`). It runs on arm64 Linux with
psboot's build needs (see its `qemu-arm` job), musl-gcc (`musl-tools`) for psboot-install, Rust with
`aarch64-unknown-none-softfloat` for m1n1, ImageMagick and zip; `KEPT=<dir>` keeps the kernel, hostap and U-Boot builds
between runs. The `pages` workflow builds it on main and publishes it on GitHub Pages, and `update-m1n1/`'s files with
psboot as on the ESP (`psboot.efi`, its plugins) as `psboot-asahi` on ghcr.io. `./bundle.sh <psboot-build>
<psboot-install> <psbootctl> <site>/esp <out>` makes the kernel bundle from the copr's kernel-16k RPMs that `kernel-16k.rev` names by their
sha256 (podman, a Fedora container), with `fairydust/`'s module built for that kernel and `platform/run/`'s files in the
system's `/run`, and that ESP's psboot, plugins and `boot.bin`; `PIN=kernel-16k-el10` the one for EL 10, in a CentOS Stream container. The workflow pushes them as
`psboot-asahi-platform` and `psboot-asahi-platform-el10`, with `platform/hook`, the packages file once more as
`sysext-packages.toml` and the rpm-sysext that `rpm-sysext.rev` names (Apache-2.0 or MIT). `tests/stock-boot.sh`
(the `stock` workflow) installs a stock image with it and that layer, and boots it in QEMU. The `bump` workflow proposes the
newest of each `*.rev` in its own pull request; one that changes what a Mac boots or installs is tried on a Mac before
it is merged, as its text says. The `tests` workflow checks each `*.rev` against what it pins, and that
`.github/bump-pr.sh` and `.github/changes.sh`, the same in psboot's four repositories, are those
`.github/shared.sha256` names.

`aurora/`, an experiment for M1 to M3, has the same from [Aurora Silicon](https://aurorasilicon.org)'s signed RPMs for
Fedora 45, at `aurora/rpms.rev`: `aurora/bundle.sh` makes a kernel bundle of kernel-aurora (GPL-2.0, its
[source](https://github.com/aurora-silicon/linux), a fork of Asahi's), and `aurora/boot.sh` the `m1n1/boot.bin` that
kernel needs, with its device trees, their m1n1 (Aura) and their U-Boot. `aurora/image.sh` makes a Fedora Silverblue with
their packages for Touch ID, which has it off until `sudo touch /etc/aurora-touchid` and a restart: from then on the
Secure Enclave writes to storage macOS shares, and no copy put back undoes that. The `aurora` workflow boots that image
on the bundle in QEMU; a pull request has all three for a trial on a Mac, the bundle unsigned, and nothing else publishes
them. On M4 and later that kernel refuses kexec, so psboot cannot start it.

## License

Apache-2.0. `install.sh` is based on asahi-installer's bootstrap script (MIT). m1n1 (GPL-2.0 or later since 2.0.0, MIT
before), the device trees (GPL-2.0 or MIT) and U-Boot (GPL-2.0) are built from their sources at the pinned revisions,
which the release's `LICENSES` names; `update-m1n1/` has m1n1's and U-Boot's. A kernel bundle has its own `LICENSES`.
`fairydust/` is Linux's `drivers/usb/typec/tipd` with that branch's changes, at 31f16a7e4059 (GPL-2.0).
