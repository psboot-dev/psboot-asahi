#!/bin/sh
# The Aurora kernel bundle (README): Aurora Silicon's kernel-aurora for Fedora as psboot's kernel bundle, as
# ../bundle.sh makes the Asahi ones. It has no hook, so no layer of packages, no fairydust and no signature: root names
# it for a trial. A Mac boots it with boot.sh's boot.bin alone: that kernel wants Aurora's device trees and its own m1n1
# (Aura).
# Usage: aurora/bundle.sh <psboot-build> <psboot-install, aarch64> <out>
# FEDORA=, PODMAN= as rpms.sh has them
set -eu
here=$(cd "$(dirname "$0")" && pwd)
build=$(realpath "$1")
installer=$(realpath "$2")
out=$(realpath -m "$3")
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
# uboot-aurora for the GPL's text, which the kernel's packages leave out.
"$here/rpms.sh" "$w/rpms" kernel-aurora-core kernel-aurora-modules-extra uboot-aurora
modules=$w/rpms/usr/lib/modules
v=$(ls "$modules")
# As ../bundle.sh has it, but for Aurora's GPU driver: the symbol Asahi's kernels lack, by which an image's own kernel
# is native.
for o in ARCH_APPLE=y ARM64_16K_PAGES=y KEXEC_FILE=y DRM_AURORA NVME_APPLE APPLE_DOCKCHANNEL BRCMFMAC EROFS_FS OVERLAY_FS; do
    case $o in
        *=*) grep -qx "CONFIG_$o" "$modules/$v/config" ;;
        *) grep -qE "^CONFIG_$o=(y|m)$" "$modules/$v/config" ;;
    esac || { echo "kernel-aurora $v: no CONFIG_$o" >&2 && exit 1; }
done
# The Secure Enclave's driver writes to storage macOS shares as soon as it loads. No alias names it, so nothing loads it
# but image/'s aurora-sep, once it is asked to.
[ -n "$(find "$modules/$v" -name 'apple-sep.ko*')" ] && ! grep -q ' apple_sep$' "$modules/$v/modules.alias" ||
    { echo "kernel-aurora $v: apple_sep is not a module that only modprobe loads" >&2 && exit 1; }
PSBOOT_BUNDLE_NATIVE=CONFIG_DRM_AURORA PSBOOT_BUNDLE_ESP=vendorfw/firmware.cpio PSBOOT_BUNDLE_UPDATER=$installer \
    "$build" bundle "$modules" "$out"
release=$(sed -n 's|.*/releases/download/\([^/]*\)/kernel-aurora-core-.*|\1|p' "$here/rpms.rev")
{
    echo "kernel-aurora $v: GPL-2.0-only; https://github.com/aurora-silicon/linux at the commit that"
    echo "https://github.com/aurora-silicon/fedora-aurora/tree/$release/packages/kernel-aurora names"
    echo
    cat "$w/rpms/usr/share/licenses/uboot-aurora/gpl-2.0.txt"
} > "$out/LICENSES"
