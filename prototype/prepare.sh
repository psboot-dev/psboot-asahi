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
for t in base lean trim full; do podman build -q --target $t -t localhost/$t "$HERE"; done
r() { local i=$1; shift; podman run --rm "localhost/$i" "$@"; }
for t in base lean full; do r $t rpm -qa --qf '%{SIZE} %{NAME}-%{VERSION}-%{RELEASE}\n' | sort > /var/tmp/$t.list; done
echo "--- lean adds"; comm -13 /var/tmp/base.list /var/tmp/lean.list | sort -rn
echo "--- full adds"; comm -13 /var/tmp/lean.list /var/tmp/full.list | sort -rn
echo "--- python is for"; r lean sh -c 'rpm -e --test python3-libs; rpm -q --whatrequires "python(abi)" /usr/bin/python3' || :
r full mmdebstrap --version || :
for t in base lean trim; do
    id="$(podman create localhost/$t)"
    podman export "$id" | zstd -q -T0 -19 > /var/tmp/t.zst
    echo "PROTO runtime $t: tar.zst $(stat -c %s /var/tmp/t.zst)"
done
id="$(podman create localhost/full)"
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
