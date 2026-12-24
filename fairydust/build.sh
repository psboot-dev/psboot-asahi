#!/bin/sh
# Usage: build.sh <kernel-devel's tree> <the kernel's modules, <release>/>   fairydust's tps6598x-core for that kernel,
#                 in its fairydust/, where nothing loads it but asahi-fairydust.service. Needs gcc, make and kmod.
set -eu
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
here=$(cd "$(dirname "$0")" && pwd)
cp "$here"/*.c "$here"/*.h "$here/Makefile" "$w/"
make -C "$1" M="$w" modules
# The kernel's own tps6598x runs on this core: what it takes from it must be the same.
symbols() { awk '$3 ~ /tps6598x-core$/ { print $1, $2 }' "$1" | sort; }
ours=$(symbols "$w/Module.symvers")
[ -n "$ours" ] && [ "$ours" = "$(symbols "$1/Module.symvers")" ] ||
    { echo "fairydust: not the symbols of $2's tps6598x-core" >&2 && exit 1; }
own=$(find "$2/kernel" -name "tps6598x-core.ko*")
[ "$(modinfo -F vermagic "$w/tps6598x-core.ko")" = "$(modinfo -F vermagic "$own")" ] ||
    { echo "fairydust: not built for $2" >&2 && exit 1; }
strip --strip-debug "$w/tps6598x-core.ko"
# Without .ko: depmod would take it for tps6598x's.
install -D -m 0644 "$w/tps6598x-core.ko" "$2/fairydust/tps6598x-core"
