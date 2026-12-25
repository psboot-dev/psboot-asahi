#!/bin/bash
# Usage: sudo convert.sh <modules> <ps5-install>: an M.2 SSD of ps5-install init's made plain and back in a virtual
# machine on the PS5's kernel, its root mounted meanwhile, with a restart after each.
set -euo pipefail
HERE=$(realpath "$(dirname "$0")") K=$(echo "$1"/*/vmlinuz) PS5=$(realpath "$2") W=/var/tmp/convert
. "$HERE/lib.sh"
mkdir -p $W/i/bin $W/m
drive $W/ssd.img 8G
"$PS5" --disk $W/ssd.img init --yes
l="$(losetup --show -f -o $((67584 * 512)) --sizelimit $((4 << 30)) $W/ssd.img)"
mke2fs -q -t ext4 "$l"; mount "$l" $W/m
head -c 300M /dev/urandom > $W/m/file; (cd $W/m && sha256sum file > sums); umount $W/m; losetup -d "$l"
tables() { dd if=$W/ssd.img bs=512 skip=65536 count=10 status=none; dd if=$W/ssd.img bs=512 skip=$((8 * 2097152 - 34224 - 9)) count=9 status=none; }
tables > $W/tables; before="$(guards $W/ssd.img)"
cp "$(command -v busybox)" "$PS5" $W/i/bin/
cat > $W/i/init <<'I'
#!/bin/busybox sh
b=/bin/busybox; $b mkdir -p /proc; $b mount -t proc p /proc
for a in $($b --list); do [ $a = busybox ] || $b ln -s busybox /bin/$a; done; export PATH=/bin
mkdir -p /sys /dev /m /none; mount -t sysfs s /sys; mount -t devtmpfs d /dev
exec > /dev/ttyS0 2>&1; dmesg -n 1; sleep 2
d=nvme0n1; run="$(sed 's/.*run=\([a-z]*\).*/\1/' /proc/cmdline)"
say() { echo "M2 $run: $*"; }
look() { say "$1: plain=$(cat /sys/class/block/$d/ps5_plain), $(cat /sys/block/$d/size) sectors; $(for p in /sys/block/$d/${d}p*; do [ -e $p/start ] && echo "$(basename $p)@$(cat $p/start)+$(cat $p/size)"; done | tr '\n' ' ')"; }
ps5() { ps5-install --disk /dev/$d "$@" 2>&1 | sed "s/^/M2 $run: /"; }
look started
mount -t ext4 /dev/${d}p1 /m && (cd /m && for s in sums*; do sha256sum -c $s; done) | sed "s/^/M2 $run: /"
case $run in
convert)
    mount --bind /none /sys/class/block; ps5 plain --yes; umount /sys/class/block
    ps5 plain --yes; ps5 plain --yes; ps5 init --yes ;;
back) ps5 plain --yes; ps5 plain --undo ;;
esac
look after
say "udev: $(ps5-install udev ${d}p1 | grep PART_ENTRY | tr '\n' ' ')"
[ $run = again ] || (cd /m && head -c 50000000 /dev/urandom > file.$run && sha256sum file.$run > sums.$run)
umount /m; sync; say done; poweroff -f
I
chmod +x $W/i/init
(cd $W/i && find . | cpio -o -H newc --quiet) > $W/i.img
for run in convert back again; do
    timeout 200 qemu-system-x86_64 -enable-kvm -cpu host -m 1G -no-reboot -display none -serial stdio -kernel "$K" -initrd $W/i.img \
        -append "console=ttyS0 panic=-1 $NOPS5 run=$run" -drive "file=$W/ssd.img,format=raw,if=none,id=ssd" -device nvme,drive=ssd,serial=ssd > $W/log || :
    tr -d '\r' < $W/log | grep -a '^M2'
    grep -aq "^M2 $run: done" $W/log || { tr -d '\r' < $W/log | tail -60; exit 1; }
    [ "$before" = "$(guards $W/ssd.img)" ] && echo "M2 $run: PS5 OS's areas untouched"
    [ $run != convert ] || { l="$(inner $W/ssd.img)"; sgdisk -v -p "$l"; sfdisk --verify "$l"; parted -s "$l" print; blkid -p "$l"p*; losetup -d "$l"; }
done
tables | cmp - $W/tables && echo "M2 the tables are what they were, byte for byte"
