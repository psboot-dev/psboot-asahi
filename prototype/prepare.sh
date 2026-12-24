#!/bin/bash
# Throwaway: the runtime with other distributions' package managers, psboot's programs and a kernel for the bundle.
# Usage: sudo prepare.sh <out>
set -euo pipefail
HERE=$(realpath "$(dirname "$0")")
mkdir -p "$1" && cd "$1"
exec > >(tee said) 2>&1
command -v podman > /dev/null || { apt-get update -qq; apt-get install -y -qq podman zstd > /dev/null; }
api=https://ghcr.io/v2/psboot-dev/psboot
token="$(curl -fsS "https://ghcr.io/token?scope=repository:psboot-dev/psboot:pull" | jq -r .token)"
manifest="$(curl -fsS -H "Authorization: Bearer $token" -H "Accept: application/vnd.oci.image.manifest.v1+json" $api/manifests/pr-192)"
for f in psboot-x86_64.efi psboot-build-x86_64 psbootctl-x86_64 psboot-stub-x86_64.efi; do
    d="$(jq -r --arg f $f '.layers[] | select(.annotations["org.opencontainers.image.title"] == $f).digest' <<<"$manifest")"
    curl -fsSL --retry 3 -H "Authorization: Bearer $token" -o $f "$api/blobs/$d"
    echo "${d#sha256:}  $f" | sha256sum -c
done
podman pull -q quay.io/fedora/fedora-bootc:44 &
podman build --no-cache -t localhost/runtime "$HERE" 2>&1 | grep -v '^\(Getting\|Copying\|Writing\)'
r() { podman run --rm localhost/runtime "$@"; }
echo "PROTO missing: $(r cat /missing | tr '\n' ' ')"
r rpm -q bootc debootstrap apt dpkg debian-keyring ubu-keyring pacman archlinux-keyring arch-install-scripts distribution-gpg-keys policycoreutils dnf5 rpm xfsprogs e2fsprogs btrfs-progs || :
r sh -c 'rpm -qa --qf "%{SIZE} %{NAME}\n" | sort -rn | head -40; ls -l /usr/share/keyrings /usr/share/pacman/keyrings /etc/pki/rpm-gpg /usr/share/distribution-gpg-keys/alma; dpkg --print-architecture; command -v setfiles gpgv sqv systemd-firstboot pacstrap; grep -h gpgkey /etc/yum.repos.d/* | sort -u; ls -ld /etc/pki/rpm-gpg; ls -l /usr/share/distribution-gpg-keys/fedora | tail -8; ls /usr/share/debootstrap/scripts | tr "\n" " "; mmdebstrap --version; du -sm /usr'
id="$(podman create localhost/runtime)"
podman export "$id" > /var/tmp/runtime.tar
time zstd -q -T0 -19 -f -o runtime.tar.zst /var/tmp/runtime.tar
echo "PROTO runtime $(stat -c %s /var/tmp/runtime.tar) bytes, tar.zst $(stat -c %s runtime.tar.zst)"
rm /var/tmp/runtime.tar
wait
m="$(podman image mount quay.io/fedora/fedora-bootc:44)/usr/lib/modules"
ls "$m"
tar -c --zstd -f modules.tar.zst -C "$m" .
chmod -R a+rX .
ls -l
