#!/bin/bash
# Usage: kernel.sh <out>: Linux with the PS5's patches and m2.patch, for a virtual machine, as <out>/<release>/.
set -euo pipefail
HERE=$(realpath "$(dirname "$0")") OUT=$(realpath -m "$1") S=/var/tmp/k
mkdir -p "$OUT" $S
git init -q $S/ps5; git -C $S/ps5 fetch -q --depth 1 https://github.com/psboot-dev/psboot-ps5 "$(cat "$HERE/ps5.rev")"; git -C $S/ps5 checkout -q FETCH_HEAD
bash $S/ps5/kernel/source.sh $S/src > /dev/null
cd $S/src/linux
rm .config
make -s x86_64_defconfig kvm_guest.config
scripts/kconfig/merge_config.sh -m .config "$HERE/config" > /dev/null
make -s olddefconfig
for c in $(grep -E '=(y|m)$' "$HERE/config"); do grep -qx "$c" .config || echo "M2 not in the kernel: $c"; done
make -s -j"$(nproc)" bzImage modules 2>&1 | tail -30
r="$(make -s kernelrelease)"
make -s INSTALL_MOD_PATH=$S/m modules_install
rm -f $S/m/lib/modules/"$r"/build
cp -r $S/m/lib/modules/"$r" "$OUT/"
cp arch/x86/boot/bzImage "$OUT/$r/vmlinuz"; cp .config "$OUT/$r/config"
# OGC's kernel has the same patch on a later Linux of the series.
ls -l "$OUT/$r/vmlinuz"
