#!/bin/sh
# Usage: ./build.sh <site>   the asahi-installer repository psboot installs from: installer_data.json,
#                            os/psboot-<date>.zip (an ESP: m1n1/boot.bin, psboot.efi as EFI/BOOT/BOOTAA64.EFI) and install
# PSBOOT=<psboot-aarch64.zip> in place of the nightly release's
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1/os"
site=$(realpath "$1")
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
nightly=https://github.com/psboot-dev/psboot/releases/download/nightly

# m1n1 for stage 2, which the stage 1 m1n1 the installer puts in place chainloads.
git clone -q --depth 1 --branch "$(cat "$here/m1n1.rev")" --recurse-submodules --shallow-submodules \
    https://github.com/AsahiLinux/m1n1 "$w/m1n1"
make -s -C "$w/m1n1" RELEASE=1 -j"$(nproc)"

# The Macs' device trees (t*), from the Asahi kernel release of psboot's kernel version: m1n1 picks the machine's.
git clone -q --depth 1 --branch "$(cat "$here/linux.rev")" --filter=blob:none --sparse \
    https://github.com/AsahiLinux/linux "$w/linux"
git -C "$w/linux" sparse-checkout set arch/arm64/boot/dts/apple include/dt-bindings include/uapi/linux scripts/dtc
# Its own dtc: the trees have floating-point values (Asahi's dtc patch).
(
    cd "$w/linux/scripts/dtc"
    bison -d -o dtc-parser.tab.c dtc-parser.y
    flex -o dtc-lexer.lex.c dtc-lexer.l
    cc -O2 -DNO_YAML -I. -Ilibfdt -o "$w/dtc" dtc.c flattree.c fstree.c data.c livetree.c treesource.c srcpos.c \
        checks.c util.c dtc-lexer.lex.c dtc-parser.tab.c
)
mkdir "$w/dtb"
for s in "$w/linux/arch/arm64/boot/dts/apple"/t*.dts; do
    cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I "$w/linux/scripts/dtc/include-prefixes" \
        -I "$w/linux/arch/arm64/boot/dts" "$s" |
        "$w/dtc" -q -I dts -O dtb -o "$w/dtb/$(basename "$s" .dts).dtb" -
done

# U-Boot for m1n1 (psboot's uefi/build.sh apple), at psboot.rev.
git init -q "$w/psboot"
git -C "$w/psboot" fetch -q --depth 1 https://github.com/psboot-dev/psboot "$(cat "$here/psboot.rev")"
git -C "$w/psboot" checkout -q FETCH_HEAD
sh "$w/psboot/uefi/build.sh" "$w/u-boot.bin" apple

# m1n1 takes U-Boot gzipped: an image without its size.
gzip -9n "$w/u-boot.bin"
mkdir -p "$w/esp/m1n1"
cat "$w/m1n1/build/m1n1.bin" "$w/dtb"/*.dtb "$w/u-boot.bin.gz" > "$w/esp/m1n1/boot.bin"

# psboot itself: the release's ESP files.
if [ -n "${PSBOOT:-}" ]; then
    cp "$PSBOOT" "$w/psboot.zip"
else
    curl -sSfL -o "$w/psboot.zip" "$nightly/psboot-aarch64.zip"
fi
unzip -q "$w/psboot.zip" -d "$w/esp"
# For machines without UEFI: here U-Boot is in boot.bin.
rm -f "$w/esp/psboot/uboot-shim"

name=psboot-$(date -u +%Y%m%d%H%M).zip
mkdir "$w/pkg"
cp "$here/artwork/psboot.icns" "$w/pkg/"
mv "$w/esp" "$w/pkg/esp"
(cd "$w/pkg" && find esp psboot.icns -type f | LC_ALL=C sort | zip -q -X "$site/os/$name" -@)
sed "s/@PACKAGE@/$name/" "$here/installer_data.json" > "$site/installer_data.json"
cp "$here/install.sh" "$site/install"
echo "$site/os/$name: m1n1 $(cat "$here/m1n1.rev"), $(cat "$here/linux.rev") device trees, psboot $(cat "$here/psboot.rev" | cut -c1-7) U-Boot"
