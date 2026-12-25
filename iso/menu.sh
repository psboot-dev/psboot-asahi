#!/bin/bash
# Throwaway: a distribution's ISO as a file on psboot's drive, picked in psboot's menu, booted on the kernel bundle in
# psboot's own directory; its installer onto a second drive; that one by psboot, on the same bundle.
# Usage: sudo PR=<n> menu.sh <inputs> <out>
set -euo pipefail
IN=$(realpath "$1") OUT=$(realpath -m "$2") HERE=$(realpath "$(dirname "$0")")
W=/var/tmp/iso; mkdir -p "$OUT" "$W/modules" "$W/run/systemd/system/multi-user.target.wants" "$W/ps"
export OVMF=/usr/share/OVMF/OVMF_CODE_4M.fd
api=https://ghcr.io/v2/psboot-dev/psboot
token="$(curl -fsS "https://ghcr.io/token?scope=repository:psboot-dev/psboot:pull" | jq -r .token)"
manifest="$(curl -fsS -H "Authorization: Bearer $token" -H "Accept: application/vnd.oci.image.manifest.v1+json" "$api/manifests/pr-$PR")"
for f in psboot-x86_64.efi psboot-build-x86_64 psbootctl-x86_64; do
    d="$(jq -r --arg f $f '.layers[] | select(.annotations["org.opencontainers.image.title"] == $f).digest' <<<"$manifest")"
    curl -fsSL --retry 3 -H "Authorization: Bearer $token" -o "$W/ps/$f" "$api/blobs/$d"
    echo "${d#sha256:}  $W/ps/$f" | sha256sum -c
done
chmod +x "$W"/ps/*
at=https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Workstation/x86_64/iso
url="$at/$(curl -fsSL --retry 3 $at/ | grep -oE 'Fedora-Workstation-Live-[^"<>]*\.iso' | sort -Vu | tail -1)"
curl -fsSL --retry 3 -o "$W/fedora.iso" "$url"; echo "MENU $url $(stat -c %s "$W/fedora.iso")"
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
mcopy -i "$esp" "$W/fedora.iso" ::/isos/; rm "$W/fedora.iso"
# Something to stop the menu at.
printf '%s\n' 'title Nothing' 'linux /none' 'initrd /none' > "$W/none.conf"; mcopy -i "$esp" "$W/none.conf" ::/loader/entries/
truncate -s 40G "$W/disk.img"
extra="console=ttyS0 psboot.quiet=0 printk.time=1"
echo "::group::live"
BOOT="$W/boot.img" SMBIOS="type=11,value=io.systemd.stub.kernel-cmdline-extra=$extra psboot.menu=600" \
STEPS='psboot: menu through=end left ret;psboot: Advanced=ret;psboot: Boot from file=end ret;psboot: ISO images=ret;psboot: fedora.iso=ret;psboot: Kernel arguments=ret' \
    python3 "$HERE/vm.py" live fedora 1500 "$OUT/live" "$W/disk.img" "" "" "" "" "" || echo "MENU live run ended badly"
echo "::endgroup::"
mdel -i "$esp" ::/loader/entries/none.conf
echo "::group::disk"
BOOT="$W/boot.img" SMBIOS="type=11,value=io.systemd.stub.kernel-cmdline-extra=$extra psboot.menu=5" \
    python3 "$HERE/vm.py" disk fedora 400 "$OUT/disk" "$W/disk.img" "" "" "" "" "" || echo "MENU disk run ended badly"
echo "::endgroup::"
ok=0
for r in live disk; do
    grep -a "psboot: .*booting the kernel in" "$OUT/$r.log" | tr -d '\r' | sed "s/^/MENU $r: /" || :
    grep -aq "PSBOOT-TEST uname $rel" "$OUT/$r.said" && echo "MENU $r: up on $rel" || { echo "MENU $r: NOT up on $rel"; ok=1; }
done
exit $ok
