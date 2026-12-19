#!/bin/sh
# The Asahi kernel bundle (README): Fedora Asahi Remix's kernel-16k (the @asahi/kernel copr) as psboot's kernel bundle
# (its build/kernel-bundle.sh), which psboot boots for an image whose kernel is not an Asahi one (no CONFIG_DRM_ASAHI),
# with the ESP's vendorfw/firmware.cpio (the Mac's own firmware) after it, and psboot-install as its updater.
# Usage: ./bundle.sh <psboot checkout> <psboot-install, aarch64> <out>
# FEDORA=<release>   the copr's Fedora (default 45); PODMAN=<podman> (default podman)
set -eu
p=$(realpath "$1")
installer=$(realpath "$2")
out=$(realpath -m "$3")
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT

${PODMAN:-podman} run --rm --arch arm64 -v "$w:/out" "quay.io/fedora/fedora:${FEDORA:-45}" sh -euc '
    copr=https://download.copr.fedorainfracloud.org/results/@asahi/kernel
    cat > /etc/yum.repos.d/asahi-kernel.repo <<EOF
[asahi-kernel]
name=Fedora Asahi Remix kernel copr
baseurl=$copr/fedora-\$releasever-\$basearch/
EOF
    dnf -y -q install cpio curl kmod >/dev/null
    mkdir /tmp/rpms /out/k && cd /tmp/rpms
    dnf -q download --repo asahi-kernel kernel-16k-core kernel-16k-modules-core kernel-16k-modules kernel-16k-modules-extra
    ls
    # dnf checks signatures in a transaction, not on a download: each package against the copr key, before cpio.
    curl -sSfL -o /tmp/copr.gpg "$copr/pubkey.gpg"
    rpmkeys --import /tmp/copr.gpg
    for r in *.rpm; do
        # An unsigned package passes with "digests OK" alone.
        case $(rpmkeys --checksig "$r") in
            *" signatures OK") ;;
            *) echo "$r: not signed by $copr/pubkey.gpg" >&2 && exit 1 ;;
        esac
    done
    for r in *.rpm; do rpm2cpio "$r" | (cd /out/k && cpio -idm --quiet); done
    # Their packages list /lib/modules.
    m=/out/k/lib/modules
    [ -d "$m" ] || m=/out/k/usr/lib/modules
    mv "$m" /out/modules
    v=$(ls /out/modules)
    # depmod -b reads <base>/lib/modules.
    mkdir -p /tmp/b/lib && ln -s /out/modules /tmp/b/lib/modules && depmod -b /tmp/b "$v"
    rm -rf /out/k
'
v=$(ls "$w/modules")
config=$w/modules/$v/config
# What the Macs need, as images checks a kernel-16k in an image; CONFIG_DRM_ASAHI is the bundle's native symbol.
for o in ARCH_APPLE=y ARM64_16K_PAGES=y KEXEC_FILE=y DRM_ASAHI NVME_APPLE APPLE_DOCKCHANNEL BRCMFMAC EROFS_FS OVERLAY_FS; do
    case $o in
        *=*) grep -qx "CONFIG_$o" "$config" ;;
        *) grep -qE "^CONFIG_$o=(y|m)$" "$config" ;;
    esac || { echo "kernel-16k $v: no CONFIG_$o" >&2 && exit 1; }
done
[ -s "$w/modules/$v/modules.dep" ] || { echo "kernel-16k $v: no modules.dep" >&2 && exit 1; }

NATIVE=CONFIG_DRM_ASAHI ESP=vendorfw/firmware.cpio UPDATER=$installer bash "$p/build/kernel-bundle.sh" "$w/modules" "$out"
