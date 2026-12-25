#!/bin/bash
# Usage: sudo compat.sh <modules>: what the kernel makes of each kind of M.2 SSD.
set -euo pipefail
HERE=$(realpath "$(dirname "$0")") K=$(echo "$1"/*/vmlinuz) W=/var/tmp/compat
. "$HERE/lib.sh"
mkdir -p $W/i/bin
for d in blank old plain discard; do drive $W/$d.img 2G; done
python3 "$HERE/table.py" old $W/old.img
for d in plain discard; do l="$(inner $W/$d.img)"; sgdisk -n 1:0:+1G -n 2:0:0 "$l" > /dev/null; sgdisk -v "$l"; losetup -d "$l"; done
truncate -s 2G $W/pc.img; sgdisk -n 1:0:0 $W/pc.img > /dev/null
cp "$(command -v busybox)" $W/i/bin/
cat > $W/i/init <<'I'
#!/bin/busybox sh
b=/bin/busybox; $b mkdir -p /proc; $b mount -t proc p /proc
for a in $($b --list); do [ $a = busybox ] || $b ln -s busybox /bin/$a; done; export PATH=/bin
mkdir -p /proc /sys /dev; mount -t sysfs s /sys; mount -t devtmpfs d /dev
exec > /dev/ttyS0 2>&1; dmesg -n 1; sleep 3
say() { echo "M2 $*"; }
look() { for n in /sys/class/nvme/nvme*; do s="$(cat $n/serial)"; b="$(basename $(ls -d $n/nvme*n* | grep -v c[0-9]n | head -1))"
    say "$1 $(echo $s): $(cat /sys/block/$b/size) sectors; $(for p in /sys/block/$b/${b}p*; do [ -e $p/start ] && echo "$(basename $p | sed 's/.*p//')@$(cat $p/start)+$(cat $p/size)"; done | tr '\n' ' ')"
    eval "d_$(echo $s)=/dev/$b"; done; }
look first
for n in /sys/class/nvme/nvme*; do echo 1 > $n/rescan_controller; done; sleep 1; look rescanned
i=0; tr '\0' Z < /dev/zero | head -c 1048576 > /z
say writing $d_plain; while dd if=/z of=$d_plain bs=1M seek=$i conv=notrunc 2> /dev/null; do i=$((i + 1)); done; say $i MiB written; blkdiscard $d_discard; dd if=/dev/zero of=$d_discard bs=1M count=8 conv=fsync; sync
say wrote; dmesg | grep -iE 'nvme|gpt'; say done; poweroff -f
I
chmod +x $W/i/init
(cd $W/i && find . | cpio -o -H newc --quiet) > $W/i.img
before="$(for d in blank old plain discard; do guards $W/$d.img; done)"
a=(); for d in blank old plain discard pc; do a+=(-drive "file=$W/$d.img,format=raw,if=none,id=$d,discard=unmap" -device "nvme,drive=$d,serial=$d"); done
timeout 200 qemu-system-x86_64 -enable-kvm -cpu host -m 1G -no-reboot -display none -serial stdio -kernel "$K" -initrd $W/i.img \
    -append "console=ttyS0 panic=-1 $NOPS5" "${a[@]}" > $W/log || :
tr -d '\r' < $W/log | grep -avE '^\[    0' | tail -80
grep -aq '^M2 done' $W/log || { echo 'M2 the kernel did not get through the checks'; exit 1; }
[ "$before" = "$(for d in blank old plain discard; do guards $W/$d.img; done)" ] && echo "M2 PS5 OS's areas: untouched on every drive" || echo "M2 PS5 OS's areas CHANGED"
echo "M2 not Z between them: $(dd if=$W/plain.img bs=512 skip=65536 count=$((2147483648 / 512 - 65536 - 34224)) status=none | tr -d Z | wc -c) bytes"
