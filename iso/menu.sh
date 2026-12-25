#!/bin/bash
# Throwaway: a distribution's ISO as a file on psboot's drive, picked in psboot's menu, booted on the kernel bundle in
# psboot's own directory; its installer onto a second drive; that one by psboot, on the same bundle.
# Usage: sudo PR=<n> menu.sh <inputs> <out> [almalinux]
set -euo pipefail
IN=$(realpath "$1") OUT=$(realpath -m "$2") NAME=${3:-fedora} HERE=$(realpath "$(dirname "$0")")
W=/var/tmp/iso; mkdir -p "$OUT" "$W/modules" "$W/run/systemd/system/multi-user.target.wants" "$W/ps"
export OVMF=/usr/share/OVMF/OVMF_CODE_4M.fd
api=https://ghcr.io/v2/psboot-dev/psboot
token="$(curl -fsS "https://ghcr.io/token?scope=repository:psboot-dev/psboot:pull" | jq -r .token)"
manifest="$(curl -fsS -H "Authorization: Bearer $token" -H "Accept: application/vnd.oci.image.manifest.v1+json" "$api/manifests/pr-$PR")"
for f in psboot-x86_64.efi psboot-build-x86_64 psbootctl-x86_64 psboot-x86_64-files.psb; do
    d="$(jq -r --arg f $f '.layers[] | select(.annotations["org.opencontainers.image.title"] == $f).digest' <<<"$manifest")"
    curl -fsSL --retry 3 -H "Authorization: Bearer $token" -o "$W/ps/$f" "$api/blobs/$d"
    echo "${d#sha256:}  $W/ps/$f" | sha256sum -c
done
chmod +x "$W"/ps/*
case "$NAME" in
fedora) at=https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Workstation/x86_64/iso like='Fedora-Workstation-Live-[^"<>]*\.iso' ;;
almalinux) at=https://repo.almalinux.org/almalinux/10/live/x86_64 like='AlmaLinux-10[^"<>]*GNOME[^"<>]*\.iso' ;;
esac
url="$at/$(curl -fsSL --retry 3 $at/ | grep -oE "$like" | sort -Vu | tail -1)"
curl -fsSL --retry 3 -o "$W/live.iso" "$url"; echo "MENU $url $(stat -c %s "$W/live.iso")"
tar -x --zstd -f "$IN/modules.tar.zst" -C "$W/modules"
cp "$HERE/guest.sh" "$W/run/psboot-test.sh"; cp "$HERE/ks.cfg" "$W/run/ks.cfg"
printf '%s\n' '[Unit]' After=basic.target '[Service]' Type=exec Environment=HOME=/root 'ExecStart=/bin/bash /run/psboot-test.sh' > "$W/run/systemd/system/psboot-test.service"
ln -sf ../psboot-test.service "$W/run/systemd/system/multi-user.target.wants/"
printf '#!/bin/sh\necho "$*" > /var/lib/psboot/test-update\n' > "$W/update"; chmod +x "$W/update"
NATIVE=CONFIG_PSBOOT_TEST_NATIVE RUN="$W/run" UPDATER="$W/update" PSBOOTCTL="$W/ps/psbootctl-x86_64" "$W/ps/psboot-build-x86_64" bundle "$W/modules" "$W/bundle"
rel="$(cat "$W/bundle/release")"; echo sha256:kernel > "$W/bundle/digests"; echo "MENU bundle $rel"
truncate -s 5G "$W/boot.img"
sgdisk -n 1:2048:0 -t 1:ef00 "$W/boot.img" > /dev/null
s=$((($(sgdisk -i 1 "$W/boot.img" | sed -n 's/^Last sector: \([0-9]*\).*/\1/p')) - 2047))
esp="$W/boot.img@@1M"
mformat -i "$esp" -F -T $s -v PSBOOT ::
mmd -i "$esp" ::/EFI ::/EFI/BOOT ::/psboot ::/psboot/kernel ::/isos ::/loader ::/loader/entries
mcopy -i "$esp" "$W/ps/psboot-x86_64.efi" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$esp" "$W"/bundle/* ::/psboot/kernel/
mmd -i "$esp" ::/psboot/plugins; mcopy -i "$esp" "$W/ps/psboot-x86_64-files.psb" ::/psboot/plugins/
mcopy -i "$esp" "$W/live.iso" ::/isos/; rm "$W/live.iso"
truncate -s 40G "$W/disk.img"
args="console=ttyS0 psboot.quiet=0 printk.time=1 psboot.dir=LABEL=PSBOOT"
echo "::group::live"
BOOT="$W/boot.img" \
STEPS='psboot: menu through=ret;psboot: Advanced=ret;psboot: Boot from file=end ret;psboot: ISO images=ret;psboot: live.iso=ret;psboot: Kernel arguments=ret' \
    python3 "$HERE/vm.py" live "$NAME" 1200 "$OUT/live" "$W/disk.img" "" "" "$W/ps/psboot-x86_64.efi" "" "$args psboot.menu=600" || echo "MENU live run ended badly"
grep -aq "PSBOOT-TEST uname" "$OUT/live.said" || { echo "MENU live: never up"; exit 1; }
echo "::endgroup::"
echo "::group::disk"
BOOT="$W/boot.img" \
    python3 "$HERE/vm.py" disk "$NAME" 400 "$OUT/disk" "$W/disk.img" "" "" "$W/ps/psboot-x86_64.efi" "" "$args psboot.menu=5" || echo "MENU disk run ended badly"
echo "::endgroup::"
ok=0
for r in live disk; do
    grep -a "psboot: .*booting the kernel in" "$OUT/$r.log" | tr -d '\r' | sed "s/^/MENU $r: /" || :
    grep -aq "PSBOOT-TEST uname $rel" "$OUT/$r.said" && echo "MENU $r: up on $rel" || { echo "MENU $r: NOT up on $rel"; ok=1; }
done
exit $ok
