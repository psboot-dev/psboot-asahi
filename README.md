# psboot-asahi

[psboot](https://github.com/psboot-dev/psboot) on Apple Silicon Macs, installed from macOS with
[Asahi Linux](https://asahilinux.org)'s installer:

```sh
curl -sSfL https://asahi.psboot.dev/install | sh
```

It makes a new macOS boot volume with Asahi's m1n1 (stage 1) and a FAT ESP beside it, which holds:

- `m1n1/boot.bin`: Asahi's m1n1 at `m1n1.rev` (stage 2, as released), psboot's logo, the Macs' device trees
  from the Asahi kernel at `linux.rev`, and Asahi's U-Boot at `u-boot.rev` with `u-boot.config`'s lines.
- `EFI/BOOT/BOOTAA64.EFI` and `psboot/plugins/`: psboot at `psboot.rev`, built here on the Asahi kernel at
  `linux.rev` with psboot's kernel config, `kernel.config`'s options and the kernel patches in `patches/series`;
  each says why it is needed.

U-Boot loads psboot from that ESP without a prompt, with the Mac's firmware that the installer copied from macOS
(`vendorfw/firmware.cpio`) as its initrd, and keeps EFI variables Linux can set. Updating psboot is replacing the
files of the second item; `boot.bin` changes only with m1n1, the device trees or U-Boot.

To update an installed psboot, unzip [latest.zip](https://asahi.psboot.dev/latest.zip) over its ESP (the EFI
partition the installer made for psboot, not another OS's) once it matches
[SHA256SUMS](https://asahi.psboot.dev/SHA256SUMS), for example from Linux with the ESP mounted at `/mnt`:

```sh
curl -sSfL -O https://asahi.psboot.dev/latest.zip -O https://asahi.psboot.dev/SHA256SUMS
sha256sum --ignore-missing -c SHA256SUMS && sudo unzip -o latest.zip -d /mnt
```

EFI variables survive reboots in the ESP's `ubootefi.var`, as on the other machines psboot starts under U-Boot.

A Linux with Asahi's `update-m1n1` can make `boot.bin` itself, with its own kernel's device trees, from
[update-m1n1/m1n1.bin](https://asahi.psboot.dev/update-m1n1/m1n1.bin) (m1n1 with psboot's logo) as `M1N1=` and
[update-m1n1/u-boot-nodtb.bin](https://asahi.psboot.dev/update-m1n1/u-boot-nodtb.bin) as `U_BOOT=`; both are in
`SHA256SUMS`, and in the OCI artifact `ghcr.io/<owner>/psboot-asahi:<commit's first 12 digits>` (`latest` for main).
Unzipping `latest.zip` puts psboot's own `boot.bin` back until `update-m1n1` runs again.

## Build

`./build.sh <site>` writes what the installer reads (`installer_data.json`, `os/psboot-<time>.zip`, `install`),
`latest.zip` (that ESP's files alone) and `update-m1n1/`, with `SHA256SUMS` of them: m1n1 at `m1n1.rev`, the device trees and kernel at `linux.rev`
(its own release, not tied to psboot's kernel version), Asahi's U-Boot at `u-boot.rev` and psboot at `psboot.rev`. It runs on arm64 Linux with psboot's build needs (see its `qemu-arm` job), musl-gcc
(`musl-tools`) for psboot-install, Rust with `aarch64-unknown-none-softfloat` for m1n1, ImageMagick and zip; `KEPT=<dir>` keeps the kernel, hostap and U-Boot builds
between runs. The `pages` workflow builds it on main and publishes it on GitHub Pages, and
`update-m1n1/` as `psboot-asahi` on ghcr.io.

## License

Apache-2.0. `install.sh` is based on asahi-installer's bootstrap script (MIT). m1n1 (MIT), the device trees
(GPL-2.0 or MIT) and U-Boot (GPL-2.0) are built from their sources at the pinned revisions.
