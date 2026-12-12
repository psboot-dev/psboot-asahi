# psboot-asahi

[psboot](https://github.com/psboot-dev/psboot) on Apple Silicon Macs, installed from macOS with
[Asahi Linux](https://asahilinux.org)'s installer:

```sh
curl -sSfL https://asahi.psboot.dev/install | sh
```

It makes a new macOS boot volume with Asahi's m1n1 (stage 1) and a FAT ESP beside it, which holds:

- `m1n1/boot.bin`: m1n1 (stage 2, with `patches/m1n1/`: `/chosen/apfs-preboot-uuid`, the volume group of the stub it
  started from, as aurora-silicon's m1n1 passes it), the Macs' device trees from the Asahi kernel of psboot's kernel version, and
  Asahi's U-Boot at `u-boot.rev` (the Macs' keyboards, the internal one through MTP too, and the ESP m1n1 names) with
  `u-boot.config`'s lines: no prompt for a held key, psboot.efi from that ESP with the Mac's firmware that the
  installer copied from macOS (`vendorfw/firmware.cpio`) as its initrd, for psboot's kernel at `/vendorfw`, EFI
  variables Linux can set;
- `EFI/BOOT/BOOTAA64.EFI` and `psboot/plugins/`: psboot itself, which U-Boot loads from that ESP, built here on the
  Asahi kernel of psboot's kernel version: psboot's kernel config with `kernel.config`'s options (16K pages, which
  Asahi's PCIe driver needs; dual-role USB, which Apple's USB-C controller driver needs; the Thunderbolt driver and its reset, whose switch
  the USB-C ports' chip waits for; the M2 and later MacBooks' keyboard and the trackpad; and Asahi's other
  power-manager driver; the NVRAM's SPI flash, for the `macos` plugin's entries of the Mac's other systems) and `patches/` (the SMC and the keyboard's coprocessor, MTP,
  quiesced before a kexec, as the boot loader leaves them, so that the next kernel wakes them; the MTP's OSLog buffer
  in its SRAM, as U-Boot puts it, since the firmware keeps it across the kexec; the NVMe coprocessor reset, as at
  U-Boot's handoff; the display's locked DART left with the boot loader's tables). Updating psboot is replacing these files; `boot.bin` changes only with m1n1, the device
  trees or U-Boot.

To update an installed psboot, unzip [latest.zip](https://asahi.psboot.dev/latest.zip) over its ESP (the EFI
partition the installer made for psboot, not another OS's) once it matches
[SHA256SUMS](https://asahi.psboot.dev/SHA256SUMS), for example from Linux with the ESP mounted at `/mnt`:

```sh
curl -sSfL -O https://asahi.psboot.dev/latest.zip -O https://asahi.psboot.dev/SHA256SUMS
sha256sum --ignore-missing -c SHA256SUMS && sudo unzip -o latest.zip -d /mnt
```

EFI variables survive reboots in the ESP's `ubootefi.var`, as on the other machines psboot starts under U-Boot.

## Build

`./build.sh <site>` writes what the installer reads (`installer_data.json`, `os/psboot-<time>.zip`, `install`) and
`latest.zip` (that ESP's files alone) with `SHA256SUMS` of both zips: m1n1 at `m1n1.rev`, the device trees and kernel at `linux.rev` (the Asahi
release of psboot's kernel version), Asahi's U-Boot at `u-boot.rev` and psboot at `psboot.rev`. It runs on arm64 Linux with psboot's build needs (see its `qemu-arm` job), Rust
with `aarch64-unknown-none-softfloat` for m1n1, ImageMagick and zip; `KEPT=<dir>` keeps the kernel, hostap and U-Boot builds
between runs. The `pages` workflow builds it on main and publishes it on GitHub Pages.

## License

Apache-2.0. `install.sh` is based on asahi-installer's bootstrap script (MIT). m1n1 (MIT), the device trees
(GPL-2.0 or MIT) and U-Boot (GPL-2.0) are built from their sources at the pinned revisions.
