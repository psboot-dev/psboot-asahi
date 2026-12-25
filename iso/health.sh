#!/bin/bash
# Throwaway: psboot's tests/classic.sh on Ubuntu 26.04, with a drop-in for GRUB's units against the ordering cycle.
# Usage: PR=<n> health.sh <inputs> <psboot's tree> <out>
set -euo pipefail
IN=$(realpath "$1") SRC=$(realpath "$2") OUT=$(realpath -m "$3") W=$(mktemp -d -p /var/tmp)
api=https://ghcr.io/v2/psboot-dev/psboot
token="$(curl -fsS "https://ghcr.io/token?scope=repository:psboot-dev/psboot:pull" | jq -r .token)"
manifest="$(curl -fsS -H "Authorization: Bearer $token" -H "Accept: application/vnd.oci.image.manifest.v1+json" "$api/manifests/pr-$PR")"
for f in psboot-x86_64.efi psboot-build-x86_64 psbootctl-x86_64 psboot-stub-x86_64.efi; do
    d="$(jq -r --arg f $f '.layers[] | select(.annotations["org.opencontainers.image.title"] == $f).digest' <<<"$manifest")"
    curl -fsSL --retry 3 -H "Authorization: Bearer $token" -o "$W/$f" "$api/blobs/$d"
    echo "${d#sha256:}  $W/$f" | sha256sum -c
done
chmod +x "$W"/*; mkdir "$W/modules"; tar -x --zstd -f "$IN/modules.tar.zst" -C "$W/modules"
cat > "$W/dropin.conf" <<'D'
[Unit]
DefaultDependencies=no
After=sysinit.target local-fs.target
Conflicts=shutdown.target
Before=shutdown.target
D
cat > "$W/say" <<'S'
sleep 15
journalctl -b -o cat | grep 'ordering cycle' | sed 's/^/PSBOOT-TEST anycycle /'
for u in multi-user.target graphical.target psboot-health.service boot-complete.target grub2-common.service grub-initrd-fallback.service; do
    say health "$(systemctl show -P Id -P ActiveState -P Result -P InactiveExitTimestampMonotonic -P ActiveEnterTimestampMonotonic -P DropInPaths $u | tr '\n' ' ')"
done
S
grep -q '^say done$' "$SRC/tests/classic.sh"
echo "say done" >> "$W/say"
sed -i -e "/^say done\$/{r $W/say" -e "d}" "$SRC/tests/classic.sh"
for with in no yes; do
    cp "$SRC/tests/classic.sh" "$SRC/tests/classic-$with.sh"
    [ $with = no ] || sed -i "s|^ln -s ../psboot-test.service .*|&\nfor u in grub2-common grub-initrd-fallback; do mkdir -p \"\$W/run/systemd/system/\$u.service.d\"; cp $W/dropin.conf \"\$W/run/systemd/system/\$u.service.d/psboot.conf\"; done|" "$SRC/tests/classic-$with.sh"
    echo "HEALTH drop-in: $with"
    PSBOOT_BUILD="$W/psboot-build-x86_64" PSBOOTCTL="$W/psbootctl-x86_64" STUB="$W/psboot-stub-x86_64.efi" OVMF=/usr/share/OVMF/OVMF_CODE_4M.fd \
        bash "$SRC/tests/classic-$with.sh" ubuntu "$W" "$W/modules" "$OUT/$with" | grep -a "PSBOOT-TEST\|ubuntu:" | sed "s/^/HEALTH $with: /" || echo "HEALTH $with: failed"
done
