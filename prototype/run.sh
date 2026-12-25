#!/bin/bash
# Throwaway: make a root with the runtime unpacked in RAM, set it up for a kernel bundle, boot it by psboot.
# Usage: sudo run.sh <distribution> minimal|desktop <inputs> <out>
#   inputs: runtime.tar.zst, modules.tar.zst (<version>/...) and psboot's files
set -euo pipefail
NAME=$1 KIND=$2 IN=$(realpath "$3") OUT=$(realpath -m "$4")
HERE=$(realpath "$(dirname "$0")")
W=/var/tmp/proto RT=/var/tmp/rt
mkdir -p "$OUT" "$W" "$RT"
export NEW_USER=tester NEW_NAME="Test User" NEW_HOST="proto-$NAME" NEW_LANG=de_DE.UTF-8 NEW_KEYS=de NEW_ZONE=Europe/Berlin
export PASSWORD=correct-horse-7
NEW_HASH="$(openssl passwd -6 "$PASSWORD")"
export NEW_HASH
declare -A fs=([fedora]=btrfs [arch]=btrfs [debian]=ext4 [ubuntu]=ext4 [almalinux]=xfs)

mount -t tmpfs -o size=6g tmpfs "$RT"
zstd -dc "$IN/runtime.tar.zst" | tar -x -C "$RT" --xattrs --xattrs-include='*'
cp /etc/resolv.conf "$W/resolv.conf"
rm -f "$RT/etc/resolv.conf" && cp -L "$W/resolv.conf" "$RT/etc/resolv.conf"
cp "$HERE/make-root.sh" "$RT/usr/libexec/psboot-install/make-root"
truncate -s 40G "$W/disk.img"
printf 'label: gpt\ntype=4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709, name=root\n' | sfdisk -q "$W/disk.img"
loop="$(losetup -P --show -f "$W/disk.img")"

cat > "$W/in.sh" <<I
set -eu
mount --make-rprivate /
mount -t proc proc $RT/proc
mount --rbind /sys $RT/sys
mount --rbind /dev $RT/dev
mount -t tmpfs tmpfs $RT/run
exec chroot $RT /usr/libexec/psboot-install/make-root "\$@"
I
runtime() { unshare --mount --pid --fork --kill-child bash "$W/in.sh" "$@"; }
nic="$(ip route show default | awk '{ print $5; exit }')"
rx0="$(cat "/sys/class/net/$nic/statistics/rx_bytes")"
rm -f "$W/stop"
python3 "$HERE/mem.py" /sys/fs/cgroup/system.slice/proto-root.scope "$RT" "$W/stop" &
mem=$!
t0=$SECONDS bad=0
systemd-run -q --scope --unit=proto-root -p MemoryAccounting=yes -p MemoryMax=$([ "$KIND" = minimal ] && echo 1G || echo 1536M) -p MemorySwapMax=0 \
    unshare --mount --pid --fork --kill-child bash "$W/in.sh" "$NAME" "$KIND" "${loop}p1" "${fs[$NAME]}" || bad=1
echo "PROTO total $((SECONDS - t0))s, $((($(cat "/sys/class/net/$nic/statistics/rx_bytes") - rx0) >> 20)) MiB received"
touch "$W/stop"
wait $mem
[ $bad = 0 ] || exit 1
if [ "$KIND" = minimal ]; then
    if runtime negative "$NAME" /var/tmp/neg > "$W/neg" 2>&1; then echo "PROTO negative BAD: accepted with the wrong keys"; else echo "PROTO negative refused"; fi
    tail -n 6 "$W/neg"
fi
umount "$RT"

# The bundle and a platform's psboot.efi, as in psboot's tests/classic.sh.
mkdir -p "$W/modules" "$W/run" "$W/m" "$W/platform/usr/lib/psboot" "$W/platform/etc/psboot"
tar -x --zstd -f "$IN/modules.tar.zst" -C "$W/modules"
cp "$HERE/check.sh" "$W/run/psboot-test.sh"
printf '#!/bin/sh\necho "$*" > /var/lib/psboot-test-update\n' > "$W/update"
chmod +x "$IN"/psboot-build-x86_64 "$IN"/psbootctl-x86_64 "$W/update"
NATIVE=CONFIG_PSBOOT_TEST_NATIVE RUN="$W/run" UPDATER="$W/update" "$IN/psboot-build-x86_64" bundle "$W/modules" "$W/bundle"
rel="$(cat "$W/bundle/release")"
cat > "$W/platform/usr/lib/psboot/psboot-install" <<I
#!/bin/sh
set -eu
mkdir -p "\$4/var/lib/psboot/kernel" "\$4/usr/lib/modules/$rel"
cp "$W/bundle"/* "\$4/var/lib/psboot/kernel/"
echo sha256:kernel > "\$4/var/lib/psboot/kernel/digests"
I
chmod +x "$W/platform/usr/lib/psboot/psboot-install"
printf 'list=test\nkernel=registry.invalid/test\n' > "$W/platform/etc/psboot/install.conf"
(cd "$W/platform" && find . -mindepth 1 | cpio -o -H newc --quiet | zstd -q > "$W/platform.img")
"$IN/psboot-build-x86_64" uki "$IN/psboot-stub-x86_64.efi" "$W/platform.efi" ".initrd:@$W/platform.img"
mount "${loop}p1" "$W/m"
PSBOOT_EFI="$W/platform.efi" "$IN/psbootctl-x86_64" setup "$W/m"
own="$(find "$W/m/usr/lib/modules" -mindepth 1 -maxdepth 1 -printf '%f\n' | grep -vxF "$rel" | head -1)"
echo "PROTO kernels own $own, bundle $rel"
fsfreeze -f "$W/m"; fsfreeze -u "$W/m"
umount "$W/m" || { sleep 3; umount "$W/m"; }
losetup -d "$loop"
rm -rf "$W/modules" "$W/platform"

export OVMF=/usr/share/OVMF/OVMF_CODE_4M.fd
python3 "$HERE/drive.py" "$NAME" "$KIND" "$rel" "$W/disk.img" "$IN/psboot-x86_64.efi" "$OUT/bundle" "" || bad=1
[ "$KIND" = desktop ] || python3 "$HERE/drive.py" "$NAME" own "$own" "$W/disk.img" "$IN/psboot-x86_64.efi" "$OUT/own" "psboot.kernel=entry" || bad=1
if [ "$NAME-$KIND" = fedora-minimal ]; then
    # Where its first boot's 45 s go: the bundle again, then without a swap in zram.
    python3 "$HERE/drive.py" "$NAME" own "$rel" "$W/disk.img" "$IN/psboot-x86_64.efi" "$OUT/again" "" || bad=1
    python3 "$HERE/drive.py" "$NAME" own "$rel" "$W/disk.img" "$IN/psboot-x86_64.efi" "$OUT/nozram" "systemd.zram=0" || bad=1
fi
exit $bad
