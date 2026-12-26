#!/bin/bash
# A stock bootc image on a Mac's kernel bundle: psboot-install puts it in the free space of a disk laid out as a
# Mac's, rpm-sysext makes the layer of the bundle's packages file over it, psboot boots it there in QEMU (emulated) on
# the bundle's kernel, and the system says what it came up with. The ESP has an older psboot than the bundle and another
# boot.bin, which the system updates.
# Usage: sudo tests/stock-boot.sh <psboot's artifact's files> <bundle> <image> <the ESP's boot.bin> <log> [ostree|composefs]
set -euo pipefail
PSBOOT=$(realpath "$1") BUNDLE=$(realpath "$2") IMAGE=$3 FORMER=$(realpath "$4")
LOG=$(realpath "$5") BACKEND=${6:-ostree}
W=$(mktemp -d)
LOOP=
cleanup() {
    set +e
    mountpoint -q "$W/e" && umount "$W/e"
    mountpoint -q "$W/m" && umount "$W/m"
    [ -z "$LOOP" ] || losetup -d "$LOOP"
    [ ! -s "$W/pid" ] || kill "$(cat "$W/pid")" 2>/dev/null
    rm -rf "$W"
}
trap cleanup EXIT
mkdir "$W/m" "$W/e"

# older <psboot.efi>: its version (the section .psbver) with a 0 for each digit.
older() {
    local at size from
    at=$(LC_ALL=C grep -m 1 -obUaP '\.psbver\x00' "$1" | cut -d: -f1) || { echo "::error::$1 has no version"; return 1; }
    # The section's header: its name's 8 bytes, the size, the address, the size in the file, the place there.
    read -r size _ _ from < <(od -An -tu4 -j $((at + 8)) -N 16 "$1")
    dd if="$1" bs=1 skip="$from" count="$size" status=none | tr 0-9 0 >"$W/version"
    dd if="$W/version" of="$1" bs=1 seek="$from" conv=notrunc status=none
}

# 512-byte sectors, as QEMU's disk has them. The ESP as the Asahi installer leaves it, with psboot for QEMU's firmware.
truncate -s 32G "$W/disk.img"
LOOP=$(losetup -P --show -f "$W/disk.img")
sfdisk --quiet "$LOOP" <<PARTS
label: gpt
start=2048, size=1G, type=uefi, name="EFI - PSBOOT"
PARTS
partx -u "$LOOP"
udevadm settle || sleep 1
mkfs.vfat -F 32 -n PSBOOT "${LOOP}p1" >/dev/null
mkdir -p "$W/esp/EFI/BOOT" "$W/esp/m1n1" "$W/esp/vendorfw" "$W/fw/vendorfw"
cp "$PSBOOT/psboot-aarch64.efi" "$W/esp/EFI/BOOT/BOOTAA64.EFI"
older "$W/esp/EFI/BOOT/BOOTAA64.EFI"
cp "$FORMER" "$W/esp/m1n1/boot.bin"
echo firmware >"$W/fw/vendorfw/psboot-test.fw"
(cd "$W/fw" && find vendorfw | cpio -o -H newc -R 0:0 --quiet) >"$W/esp/vendorfw/firmware.cpio"
mcopy -s -i "${LOOP}p1" "$W"/esp/* ::/
sync

# As build.sh writes it for the Macs.
{ echo kernel=ghcr.io/psboot-dev/psboot-asahi-platform:latest; echo "native=$(cat "$BUNDLE/native")"; } >"$W/install.conf"
net=$(awk '$2 == "00000000" { print $1; exit }' /proc/net/route)
printf '%s\n' "image=$IMAGE" target=free "drive=${LOOP#/dev/}" "drive_size=$(blockdev --getsize64 "$LOOP")" size_gib=28 \
    label=stock filesystem=ext4 "backend=$BACKEND" >"$W/settings"
# composefs keeps its boot files on the ESP psboot was started from.
[ "$BACKEND" = ostree ] || echo "esp=${LOOP}p1" >>"$W/settings"
"$PSBOOT/psboot-install-aarch64" --config "$W/install.conf" auto LABEL=stock --settings "$W/settings" --net "$net" </dev/null
udevadm settle || sleep 1
sfdisk --dump "$LOOP"

mount "${LOOP}p2" "$W/m"
if [ "$BACKEND" = ostree ]; then
    var=$(echo "$W"/m/ostree/deploy/*/var) entries=$W/m/boot/loader/entries
    # What build.sh's variants= tells an EL by.
    el=no
    ! grep -qx CONFIG_RHEL_DIFFERENCES=y "$W"/m/ostree/deploy/*/deploy/*.0/usr/lib/modules/*/config || el=yes
    case $el,$(cat "$BUNDLE/release") in
        yes,*.el10.* | no,*.fc*) ;;
        *) echo "::error::$IMAGE: an install does not get this bundle (CONFIG_RHEL_DIFFERENCES: $el)"; exit 1 ;;
    esac
else
    mount "${LOOP}p1" "$W/e"
    var=$W/m/state/os/default/var entries=$W/e/loader/entries
fi
kernel=$var/lib/psboot/kernel
ls -l "$kernel"
# This tree's bundle in place of the one installed, and after its archive the test's unit among its run files.
cp "$BUNDLE"/* "$kernel/"
mkdir -p "$W/t/usr/lib/psboot-kernel/run/systemd/system/multi-user.target.wants"
cp "$(dirname "$0")/stock-boot-inside.sh" "$W/t/usr/lib/psboot-kernel/run/stock-boot.sh"
printf '%s\n' '[Unit]' After=multi-user.target '[Service]' Type=oneshot 'ExecStart=/bin/bash /run/stock-boot.sh' \
    >"$W/t/usr/lib/psboot-kernel/run/systemd/system/stock-boot.service"
ln -s ../stock-boot.service "$W/t/usr/lib/psboot-kernel/run/systemd/system/multi-user.target.wants/"
(cd "$W/t" && find . -mindepth 1 | cpio -o -H newc -R 0:0 --quiet) | zstd -q >>"$kernel/bundle.img"
# As psboot-install has it done, before the first boot.
"$BUNDLE/hook" install "$W/m"
for e in "$entries"/*.conf; do
    # No first user is asked for: nobody answers. This tree's bundle stays, not the published one.
    sed -i 's/^options .*/& console=ttyAMA0 systemd.firstboot=no systemd.mask=psboot-kernel-update.timer/' "$e"
    cat "$e"
done
[ "$BACKEND" = ostree ] || umount "$W/e"
umount "$W/m"
losetup -d "$LOOP"
LOOP=

cp /usr/share/AAVMF/AAVMF_VARS.fd "$W/vars.fd"
# 16K pages need a CPU with them; AAVMF hangs on an emulated -cpu max.
start=$SECONDS
qemu-system-aarch64 -M virt -cpu cortex-a76 -accel tcg,thread=multi -smp 4 -m 6144 -no-reboot -display none \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=/usr/share/AAVMF/AAVMF_CODE.no-secboot.fd \
    -drive "if=pflash,format=raw,unit=1,file=$W/vars.fd" -drive "file=$W/disk.img,format=raw,if=virtio" \
    -device ramfb -device virtio-rng-pci -nic user,model=virtio-net-pci -serial "file:$W/serial" -pidfile "$W/pid" -daemonize
while kill -0 "$(cat "$W/pid" 2>/dev/null)" 2>/dev/null; do
    [ $((SECONDS - start)) -lt "${TIMEOUT:-1800}" ] || { echo "no power-off"; kill "$(cat "$W/pid")"; break; }
    sleep 2
done
echo "=== booted and off again: $((SECONDS - start)) s"
tr -d '\r' <"$W/serial" | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' >"$LOG"
sed -n "s/.*STOCK //p" "$LOG" | tee "$W/said"

bad=
check() { # <pattern> <what is wrong without it>
    grep -aqE "^$1" "$W/said" || { echo "::error::$IMAGE: $2"; bad=1; }
}
check "uname $(sed 's/[.+]/\\&/g' "$BUNDLE/release")$" "not on the bundle's kernel"
check "modules .*psboot-kernel/modules.* insmod " "/usr/lib/modules is not the bundle's with the layer"
check "esp file" "the ESP's firmware is not there"
check "fairydust disabled" "asahi-fairydust.service is not known, or on"
check "fairydust module .*modules_object_t" "fairydust's module is not there as a module"
check "fairydust loads" "fairydust's module does not load"
check "package speakersafetyd-" "no speakersafetyd in the layer"
check "package asahi-battery-" "no asahi-battery in the layer"
check "speakersafetyd enabled" "speakersafetyd is not enabled"
check "psboot-update active success" "psboot-update.service did not succeed"
check "done" "did not get to the end"
LOOP=$(losetup -P --show -r -f "$W/disk.img")
udevadm settle || sleep 1
mount -o ro "${LOOP}p1" "$W/e"
same() { # <file on the ESP> <the file it has to be>
    cmp "$W/e/$1" "$2" || { echo "::error::$IMAGE: $1 on the ESP is not $2"; bad=1; }
}
same EFI/BOOT/BOOTAA64.EFI "$BUNDLE/psboot.efi"
same m1n1/boot.bin "$BUNDLE/boot.bin"
same m1n1/boot.bin.old "$FORMER"
# Without a Mac's speakers speakersafetyd can only fail. Bluefin's ldconfig may not read its own image loaders.
# Kitten's getty may not read its own console messages, nor its tuned-ppd write its log (RHEL-130547).
! grep -aE "^(avc|failed) " "$W/said" |
    grep -vE 'speakersafetyd|libexec/glycin-loaders|clhm_|tuned-ppd' ||
    { echo "::error::$IMAGE: failed units or denials"; bad=1; }
[ -z "$bad" ]
