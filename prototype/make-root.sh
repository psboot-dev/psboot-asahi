#!/bin/bash
# Throwaway: a root of <distribution>'s packages on a partition, run chrooted in the runtime. What an installer would ask
# is in the environment: NEW_USER, NEW_NAME, NEW_HASH, NEW_HOST, NEW_LANG, NEW_KEYS (an XKB layout), NEW_ZONE.
# Usage: make-root <distribution> minimal|desktop <partition> <file system>
#        make-root negative <distribution> <scratch>     the same package managers with the wrong keys, which must refuse
set -euo pipefail
CONF=/etc/psboot-install
T=/mnt/target
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH LC_ALL=C.UTF-8
began=$SECONDS
phase() { echo "PROTO phase $1 $((SECONDS - began))s"; began=$SECONDS; }
keyring() { # <a keyring's name>: where the runtime has it
    find -L /usr/share/keyrings /usr/share/distribution-gpg-keys /etc/apt/trusted.gpg.d -name "$1.*" 2>/dev/null | sort | head -1
}

dnf_() { # <repositories' directory> <release> <root> <more>
    local repos=$1 rel=$2 root=$3
    shift 3
    dnf -y --installroot="$root" --use-host-config --setopt=reposdir="$CONF/repos/$repos" --releasever="$rel" \
        --setopt=cachedir="$root/var/cache/psboot-install" --setopt=system_cachedir="$root/var/cache/psboot-install" \
        --setopt=logdir=/var/log --setopt=keepcache=1 --setopt=max_parallel_downloads=10 "$@"
}

if [ "$1" = negative ]; then
    d=$3
    mkdir -p "$d/r" "$d/repos" "$d/gpg"
    case "$2" in
    fedora | almalinux)
        rel=45 other="$(find /usr/share/distribution-gpg-keys/centos -type f | sort | head -1)"
        [ "$2" = fedora ] || rel=10
        sed "s|^gpgkey=.*|gpgkey=file://$other|" "$CONF/repos/$2/$2.repo" > "$CONF/repos/neg.repo"
        mkdir -p "$CONF/repos/neg" && mv "$CONF/repos/neg.repo" "$CONF/repos/neg/"
        dnf_ neg "$rel" "$d/r" --setopt=install_weak_deps=False install basesystem ;;
    debian) debootstrap --variant=minbase --arch=amd64 --keyring="$(keyring ubuntu-archive-keyring)" trixie "$d/r" http://deb.debian.org/debian sid ;;
    ubuntu) debootstrap --variant=minbase --arch=amd64 --keyring="$(keyring debian-archive-keyring)" resolute "$d/r" http://archive.ubuntu.com/ubuntu gutsy ;;
    arch)
        chmod 700 "$d/gpg"
        pacman-key --gpgdir "$d/gpg" --init
        mkdir -p "$d/r/var/lib/pacman" "$d/r/var/cache/pacman/pkg"
        pacman --config "$CONF/pacman.conf" --gpgdir "$d/gpg" --root "$d/r" --cachedir "$d/r/var/cache/pacman/pkg" \
            --noconfirm -Sy filesystem ;;
    esac
    exit
fi

NAME=$1 KIND=$2 PART=$3 FS=$4
sub=
case "$NAME" in fedora) sub=root ;; arch) sub=@ ;; esac
[ "$FS" = btrfs ] || sub=
wipefs -qa "$PART"
case "$FS" in
btrfs) mkfs.btrfs -q -f -L "$NAME" "$PART" ;;
ext4) mkfs.ext4 -q -F -L "$NAME" "$PART" ;;
xfs) mkfs.xfs -q -f -L "$NAME" "$PART" ;;
esac
udevadm settle 2>/dev/null || :
uuid="$(blkid -p -s UUID -o value "$PART")"
mkdir -p "$T"
cleanup() {
    for m in run sys/firmware/efi/efivars dev proc sys; do umount -R "$T/$m" 2>/dev/null || :; done
    umount -R "$T" 2>/dev/null || :
}
trap cleanup EXIT
opts=defaults cmdline="root=UUID=$uuid ro"
if [ -n "$sub" ]; then
    mount "$PART" "$T"
    btrfs -q subvolume create "$T/$sub"
    btrfs subvolume set-default "$T/$sub"
    umount "$T"
    opts="subvol=$sub,compress=zstd:1" cmdline="$cmdline rootflags=subvol=$sub"
fi
[ "$KIND" = minimal ] || cmdline="$cmdline quiet $([ "$NAME" = fedora ] && echo rhgb || echo splash)"
mount -o "$opts" "$PART" "$T"
mkdir -p "$T/etc" "$T/var/tmp" "$T/var/cache"
chmod 1777 "$T/var/tmp"
# No TMPDIR: the packages' scripts inherit it, and in the root that directory has another path.
unset TMPDIR
phase mkfs

# What the packages' scripts read when they make the initramfs and the entry: before the packages.
before() { # <root>: for every distribution
    local r=$1
    mkdir -p "$r/etc/kernel" "$r/etc/dracut.conf.d" "$r/etc/mkinitcpio.conf.d"
    printf 'layout=bls\nBOOT_ROOT=/boot\n' > "$r/etc/kernel/install.conf"
    echo "$cmdline" > "$r/etc/kernel/cmdline"
    echo "$NAME" > "$r/etc/kernel/entry-token"
    # Not only what the machine that installs has: the bundle's kernel is another.
    printf 'hostonly="no"\n' > "$r/etc/dracut.conf.d/50-psboot.conf"
    printf 'UUID=%s / %s %s 0 %d\n' "$uuid" "$FS" "$opts" "$([ "$FS" = ext4 ] && echo 1 || echo 0)" > "$r/etc/fstab"
    echo "LANG=$NEW_LANG" > "$r/etc/locale.conf"
    printf 'KEYMAP=%s\nXKBLAYOUT=%s\nXKBMODEL=pc105\n' "$NEW_KEYS" "$NEW_KEYS" > "$r/etc/vconsole.conf"
    ln -sfn "../usr/share/zoneinfo/$NEW_ZONE" "$r/etc/localtime"
}
before_deb() { # <root>: what Debian's packages take for their questions' answers, and an entry for each kernel
    local r=$1
    before "$r"
    mkdir -p "$r/etc/default" "$r/etc/kernel/postinst.d" "$r/etc/kernel/postrm.d"
    printf 'XKBMODEL="pc105"\nXKBLAYOUT="%s"\nXKBVARIANT=""\nXKBOPTIONS=""\nBACKSPACE="guess"\n' "$NEW_KEYS" > "$r/etc/default/keyboard"
    echo "$NEW_LANG UTF-8" > "$r/etc/locale.gen"
    echo "$NEW_ZONE" > "$r/etc/timezone"
    # Debian's minimal root goes without: psboot then lists the kernels in /boot by itself.
    [ "$NAME-$KIND" != debian-minimal ] || return 0
    cat > "$r/etc/kernel/postinst.d/zz-psboot-entry" <<'H'
#!/bin/sh
# A Boot Loader Specification entry for a kernel that is installed, none for one that is gone.
set -e
[ -n "$1" ] || exit 0
e="/boot/loader/entries/$(cat /etc/kernel/entry-token)-$1.conf"
case "$0" in */postrm.d/*) rm -f "$e"; exit 0 ;; esac
. /etc/os-release
mkdir -p /boot/loader/entries
printf 'title %s\nversion %s\nsort-key %s\nlinux /vmlinuz-%s\ninitrd /initrd.img-%s\noptions %s\n' \
    "$PRETTY_NAME" "$1" "$ID" "$1" "$1" "$(cat /etc/kernel/cmdline)" > "$e"
H
    chmod +x "$r/etc/kernel/postinst.d/zz-psboot-entry"
    cp "$r/etc/kernel/postinst.d/zz-psboot-entry" "$r/etc/kernel/postrm.d/"
}
mounts() {
    mkdir -p "$T"/{proc,sys,dev,run}
    mount -t proc proc "$T/proc"
    mount -t sysfs -o ro sysfs "$T/sys"
    mount --rbind /dev "$T/dev"
    mount --make-rslave "$T/dev"
    mount -t tmpfs -o mode=755 tmpfs "$T/run"
}
lang=${NEW_LANG%%_*}
log=/var/log/packages.log
mkdir -p /var/log
rc=0
case "$NAME" in
fedora | almalinux)
    before "$T"
    mounts
    if [ "$KIND" = desktop ]; then
        pkgs=(@workstation-product-environment kernel dracut-config-generic btrfs-progs "langpacks-$lang" "glibc-langpack-$lang")
        weak=True
    else
        pkgs=(@core kernel dracut-config-generic NetworkManager "glibc-langpack-$lang")
        weak=False
        [ "$NAME" = almalinux ] || pkgs+=(btrfs-progs)
    fi
    rel=45
    [ "$NAME" = fedora ] || rel=10
    dnf_ "$NAME" "$rel" "$T" --setopt=install_weak_deps=$weak --exclude=dracut-config-rescue install "${pkgs[@]}" > $log 2>&1 || rc=$?
    cache="$T/var/cache/psboot-install"
    ;;
debian | ubuntu)
    { declare -p NAME KIND FS uuid opts cmdline NEW_LANG NEW_KEYS NEW_ZONE; declare -f before before_deb; echo 'before_deb "$1"'; } > /tmp/before.sh
    if [ "$NAME" = debian ]; then
        suite=trixie k="$(keyring debian-archive-keyring)"
        sources="deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] http://deb.debian.org/debian trixie main non-free-firmware
deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] http://deb.debian.org/debian trixie-updates main non-free-firmware
deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] http://security.debian.org/debian-security trixie-security main non-free-firmware"
        include=linux-image-amd64,dracut,systemd-sysv,dbus,sudo,locales,console-setup,keyboard-configuration,network-manager,ca-certificates
    else
        suite=resolute k="$(keyring ubuntu-archive-keyring)"
        sources="deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] http://archive.ubuntu.com/ubuntu resolute main universe
deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] http://archive.ubuntu.com/ubuntu resolute-updates main universe
deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] http://security.ubuntu.com/ubuntu resolute-security main universe"
        include=linux-image-virtual,dracut,systemd-sysv,dbus,sudo,locales,console-setup,keyboard-configuration,network-manager,ca-certificates,ubuntu-minimal
    fi
    recommends=false
    [ "$KIND" = minimal ] || { include="$include,task-gnome-desktop" recommends=true; }
    want="/usr/share/keyrings/$NAME-archive-keyring.gpg"
    [ -e "$want" ] || { echo "PROTO note $want is not in the runtime; $k in its place"; cp "$k" "$want"; }
    if [ "${TOOL:-}" = mmdebstrap ]; then
    # shellcheck disable=SC2016 # mmdebstrap's shell expands it
    TMPDIR=/tmp mmdebstrap --mode=root --variant=important --architectures=amd64 --format=directory --skip=check/empty \
        --dpkgopt=force-unsafe-io --aptopt='Acquire::Retries "5"' --aptopt="Apt::Install-Recommends \"$recommends\"" \
        --essential-hook='bash -eu /tmp/before.sh "$1"' --include="$include" --skip=cleanup/apt/cache --verbose \
        "$suite" "$T" "$sources" > $log 2>&1 || rc=$?
    else
        # Only the essential part by the runtime's program; the rest by the root's own apt.
        before_deb "$T"
        script=
        [ -e "/usr/share/debootstrap/scripts/$suite" ] || { script=gutsy; echo "PROTO note debootstrap does not know $suite"; }
        [ -z "$script" ] || [ "$NAME" = ubuntu ] || script=sid
        mirror="$(sed -n '1s/.*\(http[^ ]*\) .*/\1/p' <<<"$sources")"
        TMPDIR=/tmp debootstrap --arch=amd64 --keyring="$k" "$suite" "$T" "$mirror" $script > $log 2>&1 || rc=$?
        if [ $rc != 0 ]; then
            tail -n 30 "$T/debootstrap/debootstrap.log" >> $log
        else
            phase debootstrap
            for m in proc sys dev run; do umount -R -l "$T/$m" 2>/dev/null || :; done
            mounts
            echo "$sources" > "$T/etc/apt/sources.list"
            rm -f "$T"/etc/apt/sources.list.d/*
            printf '#!/bin/sh\nexit 101\n' > "$T/usr/sbin/policy-rc.d"
            chmod +x "$T/usr/sbin/policy-rc.d"
            echo force-unsafe-io > "$T/etc/dpkg/dpkg.cfg.d/psboot-install"
            rm -f "$T/etc/resolv.conf" && cp /etc/resolv.conf "$T/etc/resolv.conf"
            apt_() { chroot "$T" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive \
                apt-get -qy -o Acquire::Retries=5 -o "APT::Install-Recommends=$recommends" -o APT::Keep-Downloaded-Packages=true "$@"; }
            { apt_ update && apt_ full-upgrade && apt_ install ${include//,/ }; } >> $log 2>&1 || rc=$?
            rm -f "$T/usr/sbin/policy-rc.d" "$T/etc/dpkg/dpkg.cfg.d/psboot-install"
        fi
    fi
    cache="$T/var/cache/apt/archives"
    ;;
arch)
    before "$T"
    echo "HOOKS=(base systemd microcode modconf kms keyboard sd-vconsole block filesystems fsck)" > "$T/etc/mkinitcpio.conf.d/50-psboot.conf"
    pacman-key --init > /var/log/keys.log 2>&1
    pacman-key --populate archlinux >> /var/log/keys.log 2>&1 || { echo "PROTO note pacman-key --populate failed"; tail -5 /var/log/keys.log; }
    phase keyring
    pacstrap -K -C $CONF/pacman.conf "$T" base linux sudo networkmanager btrfs-progs vim > $log 2>&1 || rc=$?
    cache="$T/var/cache/pacman/pkg"
    ;;
esac
grep -iE 'warning|error|fail|cannot|invalid' $log | sort | uniq -c | sort -rn | head -40 || :
if [ $rc != 0 ]; then
    echo "PROTO result packages failed ($rc)"
    tail -n 60 $log
    exit 1
fi
tail -n 4 $log
phase packages
# dnf and pacstrap end well when a kernel's script did not: is there a kernel with its initramfs?
[ -n "$(find "$T/boot" -type f \( -name 'init*' \) -size +8M)" ] || { echo "PROTO result no initramfs"; grep -iE -B5 -A5 'dracut|mkinitcpio' $log | tail -60; exit 1; }
rm -f "$T"/etc/*.pacnew
mountpoint -q "$T/proc" || mounts
echo "PROTO cache $(du -sm "$cache" | cut -f1) MiB"
rm -rf "$T/var/cache/psboot-install" "$T"/var/cache/apt/archives/*.deb "$T"/var/cache/apt/*.bin "$T"/var/cache/pacman/pkg/*

in_t() { chroot "$T" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C TMPDIR=/var/tmp "$@"; }
# What the package manager may have written over, and what only a system that is there takes.
before "$T"
echo "$NEW_HOST" > "$T/etc/hostname"
# Debian's sudo looks its host's name up, and has no nss-myhostname.
printf '127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n127.0.1.1 %s\n' "$NEW_HOST" > "$T/etc/hosts"
tr -d - < /proc/sys/kernel/random/uuid > "$T/etc/machine-id"
wheel=wheel
case "$NAME" in
debian | ubuntu)
    wheel=sudo
    in_t locale-gen | tail -1
    in_t update-locale "LANG=$NEW_LANG"
    ;;
arch)
    # Its kernel's file names never change: one entry does for every update.
    mkdir -p "$T/boot/loader/entries"
    printf 'title Arch Linux\nsort-key arch\nlinux /vmlinuz-linux\ninitrd /initramfs-linux.img\noptions %s\n' "$cmdline" > "$T/boot/loader/entries/arch.conf"
    echo "$NEW_LANG UTF-8" >> "$T/etc/locale.gen"
    in_t locale-gen | tail -1
    echo '%wheel ALL=(ALL:ALL) ALL' > "$T/etc/sudoers.d/10-wheel"
    chmod 440 "$T/etc/sudoers.d/10-wheel"
    in_t systemctl enable NetworkManager systemd-timesyncd
    ;;
esac
if [ "$NAME" = ubuntu ]; then
    printf 'network:\n  version: 2\n  renderer: NetworkManager\n' > "$T/etc/netplan/01-network-manager.yaml"
    chmod 600 "$T/etc/netplan/01-network-manager.yaml"
fi
# X11 and GDM's keyboard, as localectl writes it.
mkdir -p "$T/etc/X11/xorg.conf.d"
printf 'Section "InputClass"\n    Identifier "system-keyboard"\n    MatchIsKeyboard "on"\n    Option "XkbLayout" "%s"\nEndSection\n' \
    "$NEW_KEYS" > "$T/etc/X11/xorg.conf.d/00-keyboard.conf"
in_t useradd -m -s /bin/bash -c "$NEW_NAME" -G "$wheel" -p "$NEW_HASH" "$NEW_USER"
in_t passwd -l root
[ "$KIND" = minimal ] || in_t systemctl set-default graphical.target
phase configure

echo "PROTO packages $(case "$NAME" in
    fedora | almalinux) in_t rpm -qa | wc -l ;;
    debian | ubuntu) in_t dpkg-query -W | wc -l ;;
    arch) in_t pacman -Q | wc -l ;;
    esac)"
find "$T/boot" -maxdepth 4 -not -path '*/grub*' -printf '%P %s\n' | sort | head -40
for e in "$T"/boot/loader/entries/*.conf; do [ ! -e "$e" ] || { echo "--- ${e##*/}"; cat "$e"; }; done
for m in run dev proc sys; do umount -R -l "$T/$m"; done
if [ -e "$T/etc/selinux/config" ]; then
    grep ^SELINUX "$T/etc/selinux/config" || :
    setfiles -F -T 0 -r "$T" "$T/etc/selinux/targeted/contexts/files/file_contexts" "$T" 2>&1 | tail -5
    phase label
fi
rm -rf "$T"/var/tmp/*
sync -f "$T"
echo "PROTO installed $(df -BM --output=used "$T" | tail -1 | tr -d ' ') used on $FS, $(du -sxm "$T" | cut -f1) MiB of files"
phase finish
