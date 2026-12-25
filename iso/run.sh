#!/bin/bash
# Throwaway: a distribution's live ISO on a kernel bundle, its own installer onto a disk, that disk by psboot.
# Usage: sudo run.sh <distribution> <inputs> <out>
set -euo pipefail
NAME=$1 IN=$(realpath "$2") OUT=$(realpath -m "$3")
HERE=$(realpath "$(dirname "$0")")
W=/var/tmp/iso; mkdir -p "$OUT" "$W/m" "$W/iso" "$W/modules" "$W/run/systemd/system/multi-user.target.wants" "$W/platform/usr/lib/psboot" "$W/platform/etc/psboot"
export OVMF=/usr/share/OVMF/OVMF_CODE_4M.fd
newest() {
    local f
    f="$(curl -fsSL --retry 3 "$1/" | grep -oE "href=\"(\./)?$2\"" | sed 's/^href="\(\.\/\)\{0,1\}//; s/"$//' | sort -V | tail -1)"
    [ -n "$f" ] || { echo "$1: no $2" >&2; return 1; }
    echo "$1/$f"
}
case "$NAME" in
fedora) url="$(newest https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Workstation/x86_64/iso 'Fedora-Workstation-Live-[^"]*\.iso')" ;;
almalinux) url="$(newest https://repo.almalinux.org/almalinux/10/live/x86_64 'AlmaLinux-10[^"]*GNOME[^"]*\.iso')" ;;
ubuntu) url="$(newest https://releases.ubuntu.com/26.04 'ubuntu-26.04[^"]*desktop-amd64\.iso')" ;;
debian) url="$(newest https://cdimage.debian.org/debian-cd/current-live/amd64/iso-hybrid 'debian-live-[^"]*-xfce\.iso')" ;;
endeavouros) url="$(newest https://mirror.alpix.eu/endeavouros/iso 'EndeavourOS_[^"]*\.iso')" ;;
esac
echo "ISO $NAME $url"
t=$SECONDS
curl -fsSL --retry 3 -o "$W/live.iso" "$url"
echo "ISO $(stat -c %s "$W/live.iso") bytes in $((SECONDS - t)) s"
mount -o loop,ro "$W/live.iso" "$W/iso"
label="$(blkid -s LABEL -o value "$W/live.iso")"
(set +o pipefail; cd "$W/iso"; find . -maxdepth 2 | grep -v '^./\(firmware\|dists\|pool\)/' | head -40; find . -iname 'grub.cfg' -exec sh -c 'echo "== $1"; grep -vE "^ *(#|$)" "$1" | head -60' _ {} \;)
pick() { for f in "$@"; do [ ! -f "$W/iso/$f" ] || { echo "$W/iso/$f"; return; }; done; echo "no initrd" >&2; exit 1; }
more='' kargs=''
case "$NAME" in
fedora | almalinux) initrd="$(pick boot/x86_64/loader/initrd images/pxeboot/initrd.img boot/initrd boot/x86_64/initrd)" kargs="root=live:CDLABEL=$label rd.live.image rd.live.overlay.overlayfs=1" ;;
ubuntu) initrd="$(pick casper/initrd casper/initrd.gz)" kargs="boot=casper autoinstall" ;;
debian) initrd="$(find "$W/iso/live" -name 'initrd*' | sort -V | tail -1)" kargs="boot=live components" ;;
endeavouros) initrd="$(find "$W/iso/arch/boot" -name 'initramfs*.img' | grep -v ucode | head -1)" kargs="archisobasedir=arch archisolabel=$label" ;;
esac
echo "ISO initrd $initrd"
sq="$W/iso/LiveOS/squashfs.img"; [ ! -f "$sq" ] || echo "ISO live image: magic $(od -An -tx4 -j1024 -N4 "$sq"), EROFS compression bits$(od -An -tx2 -j1108 -N2 "$sq") (1 lz4, 2 lzma, 4 deflate, 8 zstd)"
. "$HERE/../m2/lib.sh"
[ -z "${M2:-}" ] || rmdir "$W/modules"
[ -z "${M2:-}" ] || ln -s "$(realpath "$M2")" "$W/modules"
[ -n "${M2:-}" ] || tar -x --zstd -f "$IN/modules.tar.zst" -C "$W/modules"
cp "$HERE/guest.sh" "$W/run/psboot-test.sh"
cp "$HERE/ks.cfg" "$W/run/ks.cfg"
printf '%s\n' '[Unit]' After=basic.target '[Service]' Type=exec Environment=HOME=/root 'ExecStart=/bin/bash /run/psboot-test.sh' > "$W/run/systemd/system/psboot-test.service"
ln -sf ../psboot-test.service "$W/run/systemd/system/multi-user.target.wants/"
printf '#!/bin/sh\necho "$*" > /var/lib/psboot-test-update\n' > "$W/update"
chmod +x "$IN"/psboot-build-x86_64 "$IN"/psbootctl-x86_64 "$W/update"
NATIVE=CONFIG_PSBOOT_TEST_NATIVE RUN="$W/run" UPDATER="$W/update" "$IN/psboot-build-x86_64" bundle "$W/modules" "$W/bundle"
rel="$(cat "$W/bundle/release")"; echo "ISO bundle $rel; $(cat "$W/bundle/cmdline" 2>/dev/null)"
ls -l "$W/bundle"
if [ "$NAME" = endeavouros ]; then
    # What the bundle's archive lacks for mkinitcpio's busybox initramfs: an early hook, named in its /config.
    apt-get install -y -qq initramfs-tools-core > /dev/null
    mkdir -p "$W/u" "$W/h/hooks"; unmkinitramfs "$initrd" "$W/u"; c="$(find "$W/u" -maxdepth 2 -name config | head -1)"; cat "$c"
    { cat "$c"; echo 'EARLYHOOKS="psboot-kernel $EARLYHOOKS"'; } > "$W/h/config"
    printf 'run_earlyhook() {\n    sh /usr/lib/psboot-kernel/initrd.sh\n}\n' > "$W/h/hooks/psboot-kernel"; chmod +x "$W/h/hooks/psboot-kernel"
    (cd "$W/h" && find . -mindepth 1 | cpio -o -H newc --quiet) > "$W/hook.img"
    python3 -c 'import sys; b=open(sys.argv[1],"rb").read(); open(sys.argv[1],"ab").write(b"\0"*(-len(b)%512)+open(sys.argv[2],"rb").read())' "$W/bundle/bundle.img" "$W/hook.img"
fi
python3 - "$initrd" "$W/bundle/bundle.img" "$W/live.img" <<'P'
import sys
a, b = (open(f, "rb").read() for f in sys.argv[1:3])
open(sys.argv[3], "wb").write(a + b"\0" * (-len(a) % 512) + b)
P
if [ -n "${M2:-}" ]; then
    drive "$W/disk.img" 40G
    # As a PS5's: ps5-install's root and ESP, then made plain.
    "$PS5" --disk "$W/disk.img" init --yes; "$PS5" --disk "$W/disk.img" plain --yes
    was="$(guards "$W/disk.img")"
else
    truncate -s 40G "$W/disk.img"
fi
if [ "$NAME" = ubuntu ]; then
    mkdir -p "$W/ci"; cp "$HERE/user-data" "$W/ci/user-data"; : > "$W/ci/meta-data"
    genisoimage -quiet -o "$W/cidata.iso" -V CIDATA -J -r "$W/ci"
    more="$W/cidata.iso"
fi
echo "::group::live"
python3 "$HERE/vm.py" live "$NAME" 1500 "$OUT/live" "$W/disk.img" "$W/live.iso" "$more" "$W/bundle/vmlinuz" "$W/live.img" \
    "${M2:+$NOPS5 panic=-1 }$kargs console=tty0 console=ttyS0 systemd.show_status=1 printk.time=1" || echo "ISO live run ended badly"
echo "::endgroup::"
umount "$W/iso"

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
if [ -n "${M2:-}" ]; then
    [ "$was" = "$(guards "$W/disk.img")" ] && echo "M2 the installer left PS5 OS's areas alone" || echo "M2 PS5 OS's areas CHANGED"
    loop="$(inner "$W/disk.img")"; sgdisk -p "$loop"
else
    loop="$(losetup -P --show -f "$W/disk.img")"
fi
udevadm settle; vgchange -ay > /dev/null 2>&1 || :; udevadm settle
lsblk -o NAME,FSTYPE,LABEL,PARTTYPENAME,SIZE "$loop"
found=
for p in $(lsblk -nrpo NAME "$loop" | tail -n +2); do
    # Every partition's boot files, then the root.
    for o in rw rw,subvol=root rw,subvol=@; do
        mount -o "$o" "$p" "$W/m" 2>/dev/null || continue
        [ "$o" != rw ] || (set +eo pipefail; cd "$W/m"; echo "ISO files on $p:"; find . -maxdepth 5 -xdev \( -iname '*.efi' -o -path './loader/*.conf' -o -path './boot/loader/entries/*' -o -name grub.cfg -o -name 'vmlinuz*' -o -name 'init*img*' \) -size +0 2>/dev/null | head -40
            for f in loader/entries/*.conf boot/loader/entries/*.conf; do [ ! -f "$f" ] || { echo "== $f"; cat "$f"; }; done
            for f in grub/grub.cfg boot/grub/grub.cfg grub2/grub.cfg; do [ ! -f "$f" ] || { echo "== $f"; grep -E '^\s*(menuentry|linux|initrd|search) ' "$f" | head -12; }; done)
        if [ -s "$W/m/etc/fstab" ] && [ -e "$W/m/usr/lib/os-release" ]; then found="$p $o"; umount "$W/m"; break; fi
        umount "$W/m"
    done
done
[ -n "$found" ] || { echo "ISO $NAME: no installed root"; exit 1; }
echo "ISO root on $found"
mount -o "${found#* }" "${found% *}" "$W/m"
cat "$W/m/etc/fstab"
subvol="$(awk '$2 == "/var" && $4 ~ /subvol=/ { sub(/.*subvol=/, "", $4); sub(/,.*/, "", $4); print $4 }' "$W/m/etc/fstab")"
[ -z "$subvol" ] || mount -o "subvol=$subvol" "${found% *}" "$W/m/var"
echo "ISO kernels installed: $(ls "$W/m/usr/lib/modules")"
PSBOOT_EFI="$W/platform.efi" "$IN/psbootctl-x86_64" setup "$W/m" || { echo "ISO setup refused, forced"; PSBOOT_EFI="$W/platform.efi" "$IN/psbootctl-x86_64" --force setup "$W/m"; }
if [ -n "${M2:-}" ]; then
    mkdir -p "$W/b"
    for p in "$loop"p*; do
        mount -o ro "$p" "$W/b" || continue
        if ls "$W"/b/loader/entries/*.conf > /dev/null 2>&1; then
            e="$(ls "$W"/b/loader/entries/*.conf | grep -v rescue | head -1)"
            cp "$W/b/$(awk '$1 == "initrd" { print $2 }' "$e")" "$W/own.img"; opts="$(sed -n 's/^options //p' "$e")"
        fi
        umount "$W/b"
    done
    echo "M2 entry: $opts"
    python3 -c 'import sys; a,b=(open(f,"rb").read() for f in sys.argv[1:3]); open(sys.argv[3],"wb").write(a+b"\0"*(-len(a)%512)+b)' "$W/own.img" "$W/bundle/bundle.img" "$W/disk-initrd.img"
fi
fsfreeze -f "$W/m"; fsfreeze -u "$W/m"
umount -R "$W/m" || { sleep 3; umount -R "$W/m"; }
vgchange -an > /dev/null 2>&1 || :
losetup -d "$loop"
echo "::group::disk"
k="$IN/psboot-x86_64.efi" i='' opt=
# psboot's own kernel has no such patch here: the installed system as it would start it.
[ -z "${M2:-}" ] || { k="$W/bundle/vmlinuz" i="$W/disk-initrd.img" opt="$NOPS5 ${opts//quiet/} "; opt="${opt//rhgb/}"; }
python3 "$HERE/vm.py" disk "$NAME" 300 "$OUT/disk" "$W/disk.img" "" "" "$k" "$i" \
    "${opt}console=ttyS0 panic=-1 printk.time=1 psboot.quiet=0 systemd.firstboot=no systemd.show_status=1"
echo "::endgroup::"
grep -aq "PSBOOT-TEST uname $rel" "$OUT/disk.said" && echo "ISO $NAME: the installed disk is up on $rel"
[ -z "${M2:-}" ] || { [ "$was" = "$(guards "$W/disk.img")" ] && echo "M2 PS5 OS's areas: untouched to the end"; }
