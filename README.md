# psboot-asahi

[psboot](https://github.com/psboot-dev/psboot) on Apple Silicon Macs, installed from macOS with
[Asahi Linux](https://asahilinux.org)'s installer:

```sh
curl -sSfL https://psboot-dev.github.io/psboot-asahi/install | sh
```

It makes a new macOS boot volume with Asahi's m1n1 (stage 1) and a FAT ESP beside it, which holds:

- `m1n1/boot.bin`: m1n1 (stage 2), the Macs' device trees from the Asahi kernel of psboot's kernel version, and
  psboot's U-Boot (`uefi/build.sh apple`: mainline's Apple board, plus the ESP m1n1 names and psboot's EFI variable
  store);
- `EFI/BOOT/BOOTAA64.EFI`: psboot itself, which U-Boot loads from that ESP. Updating psboot is replacing this file;
  `boot.bin` changes only with m1n1, the device trees or U-Boot.

EFI variables survive reboots in the ESP's `ubootefi.var`, as on the other machines psboot starts under U-Boot.

Not tried on a Mac yet. The first test is a Mac Studio (M2 Max) with a USB keyboard: the MacBooks' own keyboards
need a driver not in mainline Linux yet, and whether the NVMe drive comes back after a kexec is still unknown.

## Build

`./build.sh <site>` writes what the installer reads (`installer_data.json`, `os/psboot-<time>.zip`, `install`),
with m1n1, the device trees and psboot's U-Boot at `m1n1.rev`, `linux.rev` and `psboot.rev`, and psboot.efi from
psboot's nightly release (`PSBOOT=<psboot-aarch64.zip>` for another). It needs `aarch64-linux-gnu-gcc`, Rust with
`aarch64-unknown-none-softfloat`, bison, flex and zip. The `pages` workflow builds it every night and publishes it on
GitHub Pages.

## License

Apache-2.0. `install.sh` is based on asahi-installer's bootstrap script (MIT). m1n1 (MIT), the device trees
(GPL-2.0 or MIT) and U-Boot (GPL-2.0) are built from their sources at the pinned revisions.
