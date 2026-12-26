#!/bin/sh
# The Asahi kernel bundles (README): a copr's kernel-16k as psboot's kernel bundle (`psboot-build bundle`), which psboot
# boots for an image whose kernel is not an Asahi one (no CONFIG_DRM_ASAHI), with the ESP's vendorfw/firmware.cpio (the
# Mac's own firmware) after it, and psboot-install as its updater. With psboot itself (psboot.efi, its plugins, boot.bin),
# which the bundle's psbootctl puts on the ESP when it is newer.
# Usage: ./bundle.sh <psboot-build> <psboot-install> <psbootctl> <esp> <out>
#            the kernel-16k of $PIN.rev; the programs aarch64's, <esp> as build.sh's <site>/esp
#        ./bundle.sh newest
#            $PIN.rev for the copr's newest, on stdout
# PIN=kernel-16k        Fedora Asahi Remix's, the @asahi/kernel copr (default)
#     kernel-16k-el10   the CentOS Hyperscale SIG's, built on and for EL 10: modules an EL system builds are of its
#                       compiler
# $PIN.rev: sha256sum's lines for the five RPMs, whose names carry the version; kernel-16k-devel builds fairydust/,
#           the USB-C displays' module (README), and is not in the bundle.
# rpm-sysext.rev: "<tag> <sha256>" of the rpm-sysext-aarch64 of a release of it, beside the bundle with the packages file,
#                 for platform/hook to make the layer with (README).
# PODMAN=<podman> (default podman)
set -eu
kernel=${PIN:-kernel-16k}
# A copr signs with one key, known here by its fingerprint: the host that serves the packages serves the key too.
case $kernel in
    kernel-16k)
        copr=@asahi/kernel chroot=fedora-45-aarch64 base=quay.io/fedora/fedora:45
        key=9E4DF9135D39DDFFC77B514EB2D8704E00C08EA0
        ;;
    kernel-16k-el10)
        copr=@centoshyperscale/asahi chroot=epel-10-aarch64 base=quay.io/centos/centos:stream10
        key=FCE54D969DF483FB28A5F31FE2492C6E912BE864
        ;;
    *) echo "no such PIN: $kernel" >&2 && exit 1 ;;
esac
here=$(cd "$(dirname "$0")" && pwd)
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
newest=
if [ "$1" = newest ]; then
    newest=1
else
    build=$(realpath "$1")
    installer=$(realpath "$2")
    ctl=$(realpath "$3")
    esp=$(realpath "$4")
    out=$(realpath -m "$5")
    licenses=$esp/psboot/LICENSES
    cp "$here/$kernel.rev" "$w/rev"
fi

# Its output on stderr: stdout is newest's lines alone.
${PODMAN:-podman} run --rm --arch arm64 -e NEWEST="$newest" -e COPR="$copr" -e CHROOT="$chroot" -e KEY="$key" \
    -v "$w:/out" -v "$here/fairydust:/fairydust:ro" "$base" sh -euc '
    dnf -y -q install cpio curl dnf-plugins-core elfutils-libelf-devel findutils gawk gcc gnupg2 kmod make >/dev/null
    copr=https://download.copr.fedorainfracloud.org/results/$COPR
    cat > /etc/yum.repos.d/asahi-kernel.repo <<EOF
[asahi-kernel]
name=$COPR
baseurl=$copr/$CHROOT/
EOF
    mkdir /tmp/rpms /out/k && cd /tmp/rpms
    if [ -n "$NEWEST" ]; then
        dnf -q download --repo asahi-kernel kernel-16k-core kernel-16k-modules-core kernel-16k-modules kernel-16k-modules-extra \
            kernel-16k-devel
        v=$(ls kernel-16k-core-*.rpm)
        v=${v#kernel-16k-core-}
        for n in modules-core modules modules-extra devel; do
            [ -e "kernel-16k-$n-$v" ] || { echo "kernel-16k-$n is not at kernel-16k-core-$v" >&2 && exit 1; }
        done
    else
        dnf -q download --repo asahi-kernel $(sed "s/^[0-9a-f]*  \(.*\)\.rpm$/\1/" /out/rev)
        sha256sum --quiet -c /out/rev
    fi
    ls
    # dnf checks signatures in a transaction, not on a download: each package against the copr key, before cpio.
    curl -sSfL -o /tmp/copr.gpg "$copr/pubkey.gpg"
    f=$(gpg --show-keys --with-colons /tmp/copr.gpg | sed -n "s/^fpr:*\([0-9A-F]*\):\$/\1/p")
    [ "$f" = "$KEY" ] || { echo "$copr/pubkey.gpg is not the one key $KEY: $f" >&2 && exit 1; }
    rpmkeys --import /tmp/copr.gpg
    for r in *.rpm; do
        # An unsigned package passes with "digests OK" alone.
        case $(rpmkeys --checksig "$r") in
            *" signatures OK") ;;
            *) echo "$r: not signed by $copr/pubkey.gpg" >&2 && exit 1 ;;
        esac
    done
    if [ -n "$NEWEST" ]; then
        sha256sum *.rpm > /out/rev
        exit
    fi
    # The line of LICENSES: the copr has the source package beside the kernel, and it must still be there.
    core=$(ls kernel-16k-core-*.rpm)
    url=$(dnf -q download --repo asahi-kernel --url "${core%.rpm}" | grep "/$core\$" | head -n 1)
    url=${url%/*}/$(rpm -qp --qf "%{SOURCERPM}" "$core")
    curl -sSfIL -o /dev/null "$url" || { echo "no source at $url" >&2 && exit 1; }
    rpm -qp --qf "Linux %{VERSION}-%{RELEASE} (kernel-16k): %{LICENSE}; $url\n" "$core" > /out/kernel.license
    for r in *.rpm; do rpm2cpio "$r" | (cd /out/k && cpio -idm --quiet); done
    # Their packages list /lib/modules.
    m=/out/k/lib/modules
    [ -d "$m" ] || m=/out/k/usr/lib/modules
    mv "$m" /out/modules
    v=$(ls /out/modules)
    /fairydust/build.sh "/out/k/usr/src/kernels/$v" "/out/modules/$v"
    # depmod -b reads <base>/lib/modules.
    mkdir -p /tmp/b/lib && ln -s /out/modules /tmp/b/lib/modules && depmod -b /tmp/b "$v"
    rm -rf /out/k
' >&2
if [ -n "$newest" ]; then
    cat "$w/rev"
    exit
fi
v=$(ls "$w/modules")
config=$w/modules/$v/config
# What the Macs need, as images checks a kernel-16k in an image; CONFIG_DRM_ASAHI is the bundle's native symbol
# (build.sh's native=).
for o in ARCH_APPLE=y ARM64_16K_PAGES=y KEXEC_FILE=y DRM_ASAHI NVME_APPLE APPLE_DOCKCHANNEL BRCMFMAC EROFS_FS OVERLAY_FS; do
    case $o in
        *=*) grep -qx "CONFIG_$o" "$config" ;;
        *) grep -qE "^CONFIG_$o=(y|m)$" "$config" ;;
    esac || { echo "$kernel $v: no CONFIG_$o" >&2 && exit 1; }
done
[ -s "$w/modules/$v/modules.dep" ] || { echo "$kernel $v: no modules.dep" >&2 && exit 1; }

# Beside the kernel, by these names, in the bundle's list of files.
mkdir "$w/files"
cp "$here/platform/run/sysext-packages.d/50-psboot-asahi.toml" "$w/files/sysext-packages.toml"
cp "$here/platform/hook" "$w/files/"
read -r tag sha < "$here/rpm-sysext.rev"
curl -sSfL --retry 3 -o "$w/files/rpm-sysext" "https://github.com/eseiker/rpm-sysext/releases/download/$tag/rpm-sysext-aarch64"
echo "$sha  $w/files/rpm-sysext" | sha256sum --quiet -c
# psboot's plugins and boot.bin, by the names psbootctl update takes them from beside psboot.efi.
find "$esp/psboot" -name '*.psb' -exec cp {} "$w/files/" \;
cp "$esp/m1n1/boot.bin" "$w/files/"
self=https://github.com/psboot-dev/psboot-asahi/tree/$(git -C "$here" rev-parse HEAD 2>/dev/null || echo main)
{
    echo "What this kernel bundle holds, the licence of each and where its source is."
    echo
    cat "$w/kernel.license"
    echo "tps6598x (the USB-C displays' module): GPL-2.0-only; $self/fairydust"
    echo "platform/ (the hook, the packages file, units): Apache-2.0; $self/platform"
    echo "rpm-sysext $tag: Apache-2.0 OR MIT; https://github.com/eseiker/rpm-sysext/tree/$tag"
    cat "$licenses"
} > "$w/files/LICENSES"
for text in 'Apache License' 'GNU GENERAL PUBLIC LICENSE' 'crates/sigstore'; do
    grep -q "$text" "$w/files/LICENSES" || { echo "$licenses: no \"$text\", of psboot-install or the kernel" >&2 && exit 1; }
done

PSBOOT_BUNDLE_NATIVE=CONFIG_DRM_ASAHI PSBOOT_BUNDLE_ESP=vendorfw/firmware.cpio PSBOOT_BUNDLE_RUN=$here/platform/run \
    PSBOOT_BUNDLE_UPDATER=$installer PSBOOT_BUNDLE_PSBOOTCTL=$ctl PSBOOT_BUNDLE_EFI=$esp/EFI/BOOT/BOOTAA64.EFI \
    PSBOOT_BUNDLE_FILES="$(echo "$w"/files/*)" \
    "$build" bundle "$w/modules" "$out"
chmod 0755 "$out/hook" "$out/rpm-sysext"
