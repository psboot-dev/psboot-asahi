#!/bin/sh
# Usage: ./build.sh <site>   the asahi-installer repository psboot installs from (and web/index.html, its page): installer_data.json,
#                            os/psboot-<date>.zip (an ESP: m1n1/boot.bin, psboot.efi as EFI/BOOT/BOOTAA64.EFI) and install;
#                            latest.zip, that ESP's files alone to update an installed one; update-m1n1/m1n1.bin
#                            (m1n1 with the logo) and update-m1n1/u-boot-nodtb.bin, update-m1n1's M1N1= and U_BOOT=;
#                            SHA256SUMS of all four
# KEPT=<dir>                 the Asahi kernel, hostap and Asahi's U-Boot builds kept there, each while its sources are the same
# PSBOOT=<psboot-aarch64.zip> psboot's ESP files, built on the Asahi kernel, in place of building them here
# PSBOOT_SRC=<dir>           a checkout of psboot at psboot.rev, in place of fetching it
# REPO_BASE=<url>            where <site> is published (default https://asahi.psboot.dev)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1/os"
site=$(realpath "$1")
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
KEPT=$(realpath -m "${KEPT:-$w/kept}")
mkdir -p "$KEPT"
owner=${GITHUB_REPOSITORY_OWNER:-psboot-dev}
REPO_BASE=${REPO_BASE:-https://asahi.psboot.dev}
# kept <dir> <files>...: whether <dir> was built from these files' contents; else it is removed for a new build.
kept() {
    d=$1
    shift
    key=$(cat "$@" | sha256sum | cut -c1-16)
    [ "$(cat "$d.key" 2>/dev/null)" != "$key" ] || return 0
    rm -rf "$d" "$d.key"
    return 1
}
done_() { echo "$key" > "$1.key"; }
# tag <name>: the tag in <name>.rev ("<tag> <commit>").
tag() { cut -d' ' -f1 "$here/$1.rev"; }
# clone <name> <repository> <dir> [git clone options]...: <name>.rev's tag, checked against the commit next to it.
clone() {
    read -r t c < "$here/$1.rev"
    url=$2 d=$3
    shift 3
    git clone -q --depth 1 --branch "$t" "$@" "$url" "$d"
    [ "$(git -C "$d" rev-parse HEAD)" = "$c" ] || { echo "$url $t is not $c" >&2 && exit 1; }
}

# psboot at psboot.rev.
rev=$(cat "$here/psboot.rev")
if [ -n "${PSBOOT_SRC:-}" ]; then
    p=$(realpath "$PSBOOT_SRC")
else
    p=$w/psboot
    git init -q "$p"
    git -C "$p" fetch -q --depth 1 "https://github.com/$owner/psboot" "$rev"
    git -C "$p" checkout -q FETCH_HEAD
fi
[ "$(git -C "$p" rev-parse HEAD)" = "$rev" ] || { echo "$p is not at psboot.rev $rev" >&2 && exit 1; }
v=$(cat "$p/kernel/version")
case "$(tag linux)" in
asahi-"$v"-*) ;;
*) echo "linux.rev $(tag linux) is not of psboot's kernel $v" >&2 && exit 1 ;;
esac

# m1n1 for stage 2, which the stage 1 m1n1 the installer puts in place chainloads.
clone m1n1 https://github.com/AsahiLinux/m1n1 "$w/m1n1" --recurse-submodules --shallow-submodules
make -s -C "$w/m1n1" RELEASE=1 -j"$(nproc)"

# The Asahi kernel release of psboot's kernel version: the Macs' device trees (t*), m1n1 picks the machine's.
clone linux https://github.com/AsahiLinux/linux "$w/linux" --filter=blob:none --sparse
git -C "$w/linux" sparse-checkout set arch/arm64/boot/dts/apple include/dt-bindings include/uapi/linux scripts/dtc
# Its own dtc: the trees have floating-point values (Asahi's dtc patch).
(
    cd "$w/linux/scripts/dtc"
    bison -d -o dtc-parser.tab.c dtc-parser.y
    flex -o dtc-lexer.lex.c dtc-lexer.l
    cc -O2 -DNO_YAML -I. -Ilibfdt -o "$w/dtc" dtc.c flattree.c fstree.c data.c livetree.c treesource.c srcpos.c \
        checks.c util.c dtc-lexer.lex.c dtc-parser.tab.c
    rm dtc-parser.tab.* dtc-lexer.lex.c
)
mkdir "$w/dtb"
for s in "$w/linux/arch/arm64/boot/dts/apple"/t*.dts; do
    cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I "$w/linux/scripts/dtc/include-prefixes" \
        -I "$w/linux/arch/arm64/boot/dts" "$s" |
        "$w/dtc" -q -I dts -O dtb -o "$w/dtb/$(basename "$s" .dts).dtb" -
done

# U-Boot for m1n1: Asahi's, which has the Macs' keyboards (MTP too) and finds the ESP m1n1 names (fw_dev_part),
# with u-boot.config's lines; gzipped: m1n1 takes an image without its size so.
u=$KEPT/u-boot
kept "$u" "$here/u-boot.rev" "$here/u-boot.config" || {
    clone u-boot https://github.com/AsahiLinux/u-boot "$w/u-boot"
    cat "$w/u-boot/configs/apple_m1_defconfig" "$here/u-boot.config" > "$w/u-boot/configs/psboot_defconfig"
    make -s -C "$w/u-boot" psboot_defconfig
    make -s -C "$w/u-boot" -j"$(nproc)" u-boot-nodtb.bin
    mkdir -p "$u"
    cp "$w/u-boot/u-boot-nodtb.bin" "$u/"
    done_ "$u"
}
gzip -9n < "$u/u-boot-nodtb.bin" > "$w/u-boot.bin.gz"
mkdir -p "$w/esp/m1n1"
# psboot's logo in place of Asahi's, as m1n1's LOGO= makes it: a payload of the 256 and 128 pixel ones on black.
im=$(command -v magick || command -v convert)
{
    printf m1n1_logo_256128
    for s in 256 128; do "$im" "$here/artwork/m1n1-$s.png" -background black -flatten -depth 8 rgba:-; done
} > "$w/logo"
mkdir -p "$site/update-m1n1"
cat "$w/m1n1/build/m1n1.bin" "$w/logo" > "$site/update-m1n1/m1n1.bin"
cp "$u/u-boot-nodtb.bin" "$site/update-m1n1/"
cat "$site/update-m1n1/m1n1.bin" "$w/dtb"/*.dtb "$w/u-boot.bin.gz" > "$w/esp/m1n1/boot.bin"

# psboot on the Asahi kernel with patches/series: psboot's config, with kernel.config's options.
if [ -z "${PSBOOT:-}" ]; then
    k=$KEPT/kernel
    kept "$k" "$here/linux.rev" "$here/kernel.config" "$here"/patches/series "$here"/patches/*.patch \
        "$p/kernel/version" "$p/kernel/aarch64.config" "$p/build/kernel.sh" || {
        git -C "$w/linux" sparse-checkout disable
        while read -r f; do git -C "$w/linux" apply "$here/patches/$f"; done < "$here/patches/series"
        echo "$v" > "$w/linux/.psboot-version"
        cat "$here/kernel.config" >> "$p/kernel/aarch64.config"
        KERNEL_SRC=$w/linux bash "$p/build/kernel.sh" "$k"
        git -C "$p" checkout -q kernel/aarch64.config
        done_ "$k"
    }
    h=$KEPT/hostap
    kept "$h" "$p/build/hostap.sh" || {
        bash "$p/build/hostap.sh" "$h"
        done_ "$h"
    }
    (
        cd "$p"
        sh build/rust.sh aarch64
        rustup target add aarch64-unknown-uefi aarch64-pc-windows-msvc
        cargo build -q --locked --release --manifest-path stub/Cargo.toml --target aarch64-unknown-uefi
        cargo build -q --locked --release --manifest-path winpe/Cargo.toml --target aarch64-pc-windows-msvc
        r=target/aarch64-unknown-linux-musl/release g=plugins/target/aarch64-unknown-linux-gnu/release
        PSBOOT_FILES=$g/libpsboot_files.so PSBOOT_BOOTC=$g/libpsboot_bootc.so PSBOOT_HTTPS=$g/libpsboot_https.so \
            PSBOOT_WINDOWS=$g/libpsboot_windows.so PSBOOT_MACOS=$g/libpsboot_macos.so \
            PSBOOT_LIVE=$r/psboot-live PSBOOTCTL=$r/psbootctl \
            PSBOOT_WINPE=winpe/target/aarch64-pc-windows-msvc/release/psboot-winpe.exe \
            WPA_SUPPLICANT=$h/wpa_supplicant STUB=stub/target/aarch64-unknown-uefi/release/psboot-stub.efi \
            WITH=bt,keymap,net,pad,wifi cargo run -q --locked -p psboot-build -- "$r/psboot" "$k" "$w/out"
        WITH=bt,keymap,net,pad,wifi sh build/esp.sh "$w/out" aarch64
    )
    PSBOOT=$w/out/psboot-aarch64.zip
fi
unzip -q "$PSBOOT" -d "$w/esp"
# For machines without UEFI: here U-Boot is in boot.bin.
rm -f "$w/esp/psboot/uboot-shim"

name=psboot-$(date -u +%Y%m%d%H%M).zip
mkdir "$w/pkg"
cp "$here/artwork/psboot.icns" "$w/pkg/"
mv "$w/esp" "$w/pkg/esp"
# Directories too, before what they hold: the installer makes only those it finds in the zip.
(cd "$w/pkg" && find esp psboot.icns | LC_ALL=C sort | zip -q -X "$site/os/$name" -@)
# The same files to unzip over an installed ESP.
(cd "$w/pkg/esp" && zip -q -X -r "$site/latest.zip" .)
(cd "$site" && sha256sum "os/$name" latest.zip update-m1n1/* > SHA256SUMS)
sed "s/@PACKAGE@/$name/" "$here/installer_data.json" > "$site/installer_data.json"
cp "$here/web/index.html" "$here/web/psboot-log.woff2" "$site/"
cp "$here/artwork/m1n1-256.png" "$site/logo.png"
sed "s|@REPO_BASE@|$REPO_BASE|g" "$here/install.sh" > "$site/install"
echo "$site/os/$name: m1n1 $(tag m1n1), U-Boot $(tag u-boot), $(tag linux) (device trees, psboot's kernel), psboot $(cut -c1-7 "$here/psboot.rev")"
