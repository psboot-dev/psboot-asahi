#!/bin/sh
# Usage: ./build.sh <site>   the asahi-installer repository psboot installs from (and web/index.html, its page): installer_data.json,
#                            os/psboot-<date>.zip (an ESP: m1n1/boot.bin, psboot.efi as EFI/BOOT/BOOTAA64.EFI) and install;
#                            latest.zip, that ESP's files alone to update an installed one, and esp/, the same one by one with
#                            their SHA256SUMS for psboot's own "Update psboot"; update-m1n1/m1n1.bin
#                            (m1n1 with the logo), update-m1n1/u-boot-nodtb.bin and update-m1n1/dtbs.bin (the device
#                            trees, one after the other), update-m1n1's M1N1=, U_BOOT= and DTBS=, and
#                            update-m1n1/LICENSES, their licences, sources and the licences' texts, and beside it
#                            m1n1_<tag>-source.tar.xz and u-boot_<tag>-source.tar.xz, the sources of these two;
#                            SHA256SUMS of all these
# KEPT=<dir>                 the Asahi kernel, hostap and Asahi's U-Boot builds kept there, each while its sources are the same
# PSBOOT=<psboot-aarch64.zip> psboot's ESP files, built on the Asahi kernel, in place of building them here
# PSBOOT_SRC=<dir>           a checkout of psboot at psboot.rev, in place of fetching it
# REPO_BASE=<url>            where <site> is published (default https://asahi.psboot.dev)
set -eu
# Where the shell has it (dash 0.5.12, bash, busybox): a pipeline fails when any part of it does.
(set -o pipefail) 2> /dev/null && set -o pipefail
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
# rev <name>: the commit beside it.
rev() { cut -d' ' -f2 "$here/$1.rev"; }
# clone <name> <repository> <dir> [git clone options]...: <name>.rev's tag, checked against the commit next to it.
# The commit is cloned and the tag fetched beside it (m1n1's version is git describe's): --branch with an annotated
# tag warns that it is not a commit.
clone() {
    read -r t c < "$here/$1.rev"
    url=$2 d=$3
    shift 3
    git -c advice.detachedHead=false clone -q --depth 1 --revision "$c" "$@" "$url" "$d"
    git -C "$d" fetch -q --depth 1 origin "refs/tags/$t:refs/tags/$t"
    [ "$(git -C "$d" rev-parse "refs/tags/$t^{commit}")" = "$c" ] || { echo "$url $t is not $c" >&2 && exit 1; }
}
# unpack <name> <files>...: $w/source/<name>-<tag>, the commit's files in $w/<name>, and <files>, this build's own, in
# its psboot/.
unpack() {
    n=$1 t=$w/source/$1-$(tag "$1")
    shift
    mkdir -p "$t/psboot"
    git -C "$w/$n" archive HEAD | tar -x -C "$t"
    cp "$@" "$t/psboot/"
}
# pack <name>: update-m1n1/<name>_<tag>-source.tar.xz of that. The same files are the same bytes: images compares them.
pack() {
    mkdir -p "$site/update-m1n1"
    rm -f "$site/update-m1n1/$1"_*-source.tar.xz
    tar -c -C "$w/source" --sort=name --owner=0 --group=0 --numeric-owner --mode=u=rwX,go=rX \
        --mtime="@$(git -C "$w/$1" log -1 --format=%ct)" "$1-$(tag "$1")" |
        xz -T4 > "$site/update-m1n1/$1_$(tag "$1")-source.tar.xz"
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
# Where the boot command adds to psboot's command line, it gives the whole line in place of the UKI's: psboot-build's.
c=$(sed -n 's/^const CMDLINE: &str = "\(.*\)";$/\1/p' "$p/crates/tools/psboot-build/src/main.rs")
[ -n "$c" ] && ! grep -o 'setenv bootargs [^;]*' "$here/bootcmd.cmd" | grep -vqF -- "$c" ||
    { echo "bootcmd.cmd: a setenv bootargs without psboot-build's command line \"$c\"" >&2 && exit 1; }
# The Asahi installer install runs: installer.rev's version, which it checks against the sha256 there.
iv= is=
[ ! -f "$here/installer.rev" ] || read -r iv is < "$here/installer.rev"
case $iv in "" | *[!A-Za-z0-9._-]*) is= ;; esac
case $is in *[!0-9a-f]*) is= ;; esac
[ ${#is} = 64 ] || { echo "installer.rev: not \"<version> <sha256>\" (the bump workflow writes it)" >&2 && exit 1; }

# m1n1 for stage 2, which the stage 1 m1n1 the installer puts in place chainloads.
clone m1n1 https://github.com/AsahiLinux/m1n1 "$w/m1n1" --recurse-submodules --shallow-submodules
make -s -C "$w/m1n1" RELEASE=1 -j"$(nproc)"
# Its source with the crates in it, where cargo finds them.
unpack m1n1 "$here/build.sh" "$here"/artwork/m1n1-*.png
(
    cd "$w/source/m1n1-$(tag m1n1)"
    mkdir .cargo
    # Its stdout, which -q has nothing on, is the config.
    cargo vendor --locked --manifest-path rust/Cargo.toml rust/vendor > .cargo/config.toml
)
pack m1n1

# The Asahi kernel at linux.rev: the Macs' device trees (t*), m1n1 picks the machine's.
clone linux https://github.com/AsahiLinux/linux "$w/linux" --filter=blob:none --sparse
git -C "$w/linux" sparse-checkout set arch/arm64/boot/dts/apple include/dt-bindings include/uapi/linux scripts/dtc
# Displays on USB-C, which linux.rev's trees leave out. psboot's kernel is built from this tree too: device trees alone.
other=$(git apply --numstat "$here/dts/fairydust.patch" | cut -f3- | grep -v '^arch/arm64/boot/dts/' || true)
[ -z "$other" ] || { echo "dts/fairydust.patch: not a device tree: $other" >&2 && exit 1; }
git -C "$w/linux" apply "$here/dts/fairydust.patch"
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
# apple_m1 with u-boot.config's lines and bootcmd.cmd as its boot command, built by psboot's uefi/build.sh; gzipped:
# m1n1 takes an image without its size so.
u=$KEPT/u-boot
kept "$u" "$here/u-boot.rev" "$here/u-boot.config" "$here/bootcmd.cmd" "$p/uefi/build.sh" || {
    mkdir -p "$u"
    KEPT='' UBOOT_REPO=https://github.com/AsahiLinux/u-boot UBOOT_REV=$(cut -d' ' -f2 "$here/u-boot.rev") UBOOT_PATCH='' \
        UBOOT_DEFCONFIG=apple_m1 UBOOT_CONFIG=$here/u-boot.config UBOOT_BOOTCMD=$here/bootcmd.cmd \
        UBOOT_TARGET=u-boot-nodtb.bin sh "$p/uefi/build.sh" "$u/u-boot-nodtb.bin" aarch64
    done_ "$u"
}
clone u-boot https://github.com/AsahiLinux/u-boot "$w/u-boot"
unpack u-boot "$here/u-boot.config" "$here/bootcmd.cmd" "$p/uefi/build.sh"
pack u-boot
gzip -9n < "$u/u-boot-nodtb.bin" > "$w/u-boot.bin.gz"
mkdir -p "$w/esp/m1n1"
# psboot's logo in place of Asahi's, as m1n1's LOGO= makes it: a payload of the 256 and 128 pixel ones on black.
im=$(command -v magick || command -v convert) || { echo "ImageMagick is needed" >&2 && exit 1; }
{
    printf m1n1_logo_256128
    for s in 256 128; do "$im" "$here/artwork/m1n1-$s.png" -background black -flatten -depth 8 rgba:-; done
} > "$w/logo"
mkdir -p "$site/update-m1n1"
cat "$w/m1n1/build/m1n1.bin" "$w/logo" > "$site/update-m1n1/m1n1.bin"
cp "$u/u-boot-nodtb.bin" "$site/update-m1n1/"
cat "$w/dtb"/*.dtb > "$site/update-m1n1/dtbs.bin"
cat "$site/update-m1n1/m1n1.bin" "$site/update-m1n1/dtbs.bin" "$w/u-boot.bin.gz" > "$w/esp/m1n1/boot.bin"
# boot.bin as m1n1 goes through it, member after member: its version, a device tree for each t*.dts, U-Boot.
b=$w/esp/m1n1/boot.bin
v=$(LC_ALL=C grep -aom 1 '##m1n1_ver##[[:graph:]]*' "$b" || true)
[ "$v" = "##m1n1_ver##$(tag m1n1)" ] || { echo "boot.bin: not m1n1 $(tag m1n1): $v" >&2 && exit 1; }
at=$(stat -c %s "$site/update-m1n1/m1n1.bin") trees=0
while h=$(od -An -v -tx1 -j "$at" -N 8 "$b" | tr -d ' \n') && [ "${h%????????}" = d00dfeed ]; do
    at=$((at + 0x${h#d00dfeed})) trees=$((trees + 1))
done
n=$(find "$w/linux/arch/arm64/boot/dts/apple" -maxdepth 1 -name 't*.dts' | wc -l)
[ "$trees" = "$n" ] || { echo "boot.bin: $trees device trees, not $n" >&2 && exit 1; }
tail -c "+$((at + 1))" "$b" | gzip -dc | cmp - "$u/u-boot-nodtb.bin" ||
    { echo "boot.bin: its last member is not U-Boot" >&2 && exit 1; }
# What those three hold: the licence of each and where its source is, and the texts the licences ask to be given with
# the binaries, m1n1's own files. Its LICENSE is the GPL's text, U-Boot's and Linux's too: a build stops when m1n1's
# licence is another again (MIT until 1.9.9).
for text in 'GNU GENERAL PUBLIC LICENSE' 'Version 2, June 1991'; do
    grep -q "$text" "$w/m1n1/LICENSE" ||
        { echo "m1n1 $(tag m1n1): LICENSE is not the GPL version 2: the lines of LICENSES below are wrong" >&2 && exit 1; }
done
# Their sources stay in this commit's artifact (pages.yml), which a pull request's run names by its head.
c=$(jq -er '.pull_request.head.sha // empty' "${GITHUB_EVENT_PATH:-/dev/null}" 2>/dev/null || git -C "$here" rev-parse HEAD 2>/dev/null || echo latest)
sources=ghcr.io/$(echo "$owner" | tr '[:upper:]' '[:lower:]')/psboot-asahi:$(echo "$c" | cut -c1-12)
{
    echo "m1n1 $(tag m1n1): GPL-2.0-or-later (MIT up to 1.9.9), parts under their own licences; https://github.com/AsahiLinux/m1n1/tree/$(rev m1n1), with psboot's logo; m1n1_$(tag m1n1)-source.tar.xz in the OCI artifact $sources"
    echo "Apple device trees $(tag linux): GPL-2.0-or-later OR MIT; https://github.com/AsahiLinux/linux/tree/$(rev linux)/arch/arm64/boot/dts/apple with dts/fairydust.patch"
    echo "U-Boot $(tag u-boot): GPL-2.0-or-later; https://github.com/AsahiLinux/u-boot/tree/$(rev u-boot), apple_m1 with u-boot.config and bootcmd.cmd; u-boot_$(tag u-boot)-source.tar.xz in the OCI artifact $sources"
} > "$w/boot.licenses"
m1n1_text() { printf '\n==> m1n1 %s: %s <==\n\n' "$(tag m1n1)" "$1" && cat "$w/m1n1/$1"; }
m1n1_text LICENSE > "$w/gpl.text"
(
    cd "$w/m1n1"
    for f in LICENSE.MIT 3rdparty_licenses/*; do
        # m1n1 has the GPL's text twice.
        case $f in 3rdparty_licenses/*GPL-2*) continue ;; esac
        m1n1_text "$f"
    done
) > "$w/boot.texts"
{
    echo "What update-m1n1/'s files hold, the licence of each and where its source is. build.sh of"
    echo "https://github.com/${GITHUB_REPOSITORY:-$owner/psboot-asahi}/tree/$(git -C "$here" rev-parse HEAD 2>/dev/null || echo main) makes them."
    echo
    cat "$w/boot.licenses" "$w/gpl.text" "$w/boot.texts"
} > "$site/update-m1n1/LICENSES"

# psboot on the Asahi kernel with patches/series: psboot's config, with kernel.config's options.
if [ -z "${PSBOOT:-}" ]; then
    k=$KEPT/kernel
    kept "$k" "$here/linux.rev" "$here/kernel.config" "$here"/patches/series "$here"/patches/*.patch \
        "$p/kernel/aarch64.config" "$p/build/kernel.sh" || {
        git -C "$w/linux" sparse-checkout disable
        while read -r f; do
            case $f in '' | '#'*) continue ;; esac
            git -C "$w/linux" apply "$here/patches/$f"
        done < "$here/patches/series"
        KERNEL_TREE=$w/linux KERNEL_CONFIG=$here/kernel.config bash "$p/build/kernel.sh" "$k"
        done_ "$k"
    }
    h=$KEPT/hostap
    kept "$h" "$p/build/hostap.sh" || {
        bash "$p/build/hostap.sh" "$h"
        done_ "$h"
    }
    # "Update psboot" takes the ESP's files from where this site is published; an install of an image without an
    # Asahi kernel, the kernel bundle (bundle.sh) CI pushes from main.
    {
        echo "update=$REPO_BASE/esp"
        bundle=ghcr.io/$(echo "$owner" | tr '[:upper:]' '[:lower:]')/psboot-asahi-platform
        echo "kernel=$bundle:latest"
        # An EL's own kernel sets it, no Fedora's does: PIN=kernel-16k-el10's bundle.
        echo "variants=CONFIG_RHEL_DIFFERENCES $bundle-el10:latest"
        # Who signs both there (pages.yml): an install takes no other.
        echo "signer=https://github.com/$owner/psboot-asahi/.github/workflows/pages.yml@refs/heads/main"
        # bundle.sh's PSBOOT_BUNDLE_NATIVE: an install without the network knows an image with an Asahi kernel.
        echo "native=CONFIG_DRM_ASAHI"
    } > "$w/install.conf"
    # "Install from bootc" in free space and "Partition": psboot with its install feature, and in the initramfs
    # psboot-install with install.conf, and https, by which "Update psboot" downloads. m1n1's logo is psboot's boot
    # logo too, where m1n1 draws it: U-Boot gives none.
    (cd "$p" && PSBOOT_FEATURES=install sh build/install.sh aarch64)
    # LICENSES names this kernel and what boot.bin holds.
    sed 's|$| (m1n1/boot.bin)|' "$w/boot.licenses" > "$w/licenses"
    # The build in psboot's version, by which psbootctl update takes only a newer psboot.efi: this repository's commit,
    # as psboot's own builds have psboot's.
    build=$(TZ=UTC git -C "$here" log -1 --abbrev=7 --date=format-local:%Y%m%d%H%M --format=%cdg%h 2>/dev/null) || build=
    PSBOOT_BUILD_ID=$build PSBOOT_MACHINE=asahi PSBOOT_FEATURES=install \
        PSBOOT_WITH=bt,keymap,net,pad,wifi,https,install,logo PSBOOT_HOSTAP=$h \
        PSBOOT_LICENSE_KERNEL="Linux $(tag linux): GPL-2.0-only; https://github.com/AsahiLinux/linux/tree/$(rev linux) with $(tr '\n' ' ' < "$here/patches/series" | sed 's/ $//') of patches/, configured by psboot-aarch64.config with kernel.config" \
        PSBOOT_LICENSES=$w/licenses \
        PSBOOT_INSTALLER="${CARGO_TARGET_DIR:-$p/target}/aarch64-unknown-linux-musl/release/psboot-install" \
        PSBOOT_INSTALLER_CONF=$w/install.conf PSBOOT_LOGO=$here/artwork/m1n1-256.png \
        sh "$p/build/psboot.sh" aarch64 "$k" "$w/out"
    PSBOOT=$w/out/psboot-aarch64.zip
fi
unzip -q "$PSBOOT" -d "$w/esp"
# The texts of what boot.bin holds, after psboot's own, which have the GPL's.
[ ! -f "$w/esp/psboot/LICENSES" ] || cat "$w/boot.texts" >> "$w/esp/psboot/LICENSES"
# For machines without UEFI: here U-Boot is in boot.bin.
rm -f "$w/esp/psboot/uboot-shim"

name=psboot-$(date -u +%Y%m%d%H%M).zip
# A second run into the same <site> starts these over: zip would add to an old archive, cp -r would nest esp/esp.
rm -rf "$site/os"/psboot-*.zip "$site/latest.zip" "$site/esp"
mkdir "$w/pkg"
cp "$here/artwork/psboot.icns" "$w/pkg/"
mv "$w/esp" "$w/pkg/esp"
# Directories too, before what they hold: the installer makes only those it finds in the zip.
(cd "$w/pkg" && find esp psboot.icns | LC_ALL=C sort | zip -q -X "$site/os/$name" -@)
# The same files to unzip over an installed ESP.
(cd "$w/pkg/esp" && zip -q -X -r "$site/latest.zip" .)
# And one by one with their own SHA256SUMS, for "Update psboot" in psboot's menu.
cp -r "$w/pkg/esp" "$site/esp"
(cd "$site/esp" && find . -type f -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum > "$w/esp.sums")
mv "$w/esp.sums" "$site/esp/SHA256SUMS"
(cd "$site" && sha256sum "os/$name" latest.zip update-m1n1/* > SHA256SUMS)
sed "s/@PACKAGE@/$name/" "$here/installer_data.json" > "$site/installer_data.json"
sed "s|@REPO_BASE@|$REPO_BASE|g" "$here/web/index.html" > "$site/index.html"
cp "$here/web/psboot-log.woff2" "$site/"
cp "$here/artwork/m1n1-256.png" "$site/logo.png"
sed -e "s|@REPO_BASE@|$REPO_BASE|g" -e "s/@INSTALLER_VERSION@/$iv/" -e "s/@INSTALLER_SHA256@/$is/" "$here/install.sh" > "$site/install"
echo "$site/os/$name: m1n1 $(tag m1n1), U-Boot $(tag u-boot), $(tag linux) (device trees, psboot's kernel), psboot $(cut -c1-7 "$here/psboot.rev")"
