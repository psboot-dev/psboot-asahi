. /etc/os-release
echo "@@ $PRETTY_NAME ID=$ID LIKE=${ID_LIKE:-} VER=$VERSION_ID"
q() { rpm -q "$@" 2>&1; }
q systemd bootc kernel-core kernel kernel-devel mesa-dri-drivers pipewire wireplumber alsa-ucm gdm gnome-initial-setup plasma-setup initial-setup epel-release dnf dnf5 erofs-utils selinux-policy-targeted systemd-boot-unsigned dracut sound-theme-freedesktop kernel-16k linux-firmware NetworkManager-wifi bluez iwd wpa_supplicant brcmfmac-firmware greenboot
ls /usr/lib/modules /usr/lib/dracut/modules.d | tr '\n' ' '; echo
ls /usr/bin/mkfs.erofs /usr/lib/systemd/boot/efi 2>&1; systemctl get-default; ls -l /etc/resolv.conf; ls -ld /opt /usr/local; ls /usr/lib/bootc/kargs.d /usr/lib/bootc/install; cat /usr/lib/bootc/install/*.toml; cat /usr/lib/ostree/prepare-root.conf; grep -s ^wheel /etc/group /usr/lib/group
ls /etc/yum.repos.d
el=; case " $ID ${ID_LIKE:-} " in *rhel*|*centos*) el=1;; esac
[ "$ID" != fedora ] && [ "$ID" != fedora-remix ] || el=
if [ -n "$el" ]; then
cat > /etc/yum.repos.d/p.repo <<R
[pepel]
name=e
metalink=https://mirrors.fedoraproject.org/metalink?repo=epel-10&arch=aarch64
gpgcheck=0
[phs]
name=h
baseurl=https://mirror.stream.centos.org/SIGs/10-stream/hyperscale/aarch64/packages-asahi/
gpgcheck=0
[pcopr]
name=c
baseurl=https://download.copr.fedorainfracloud.org/results/@centoshyperscale/asahi/epel-10-aarch64/
gpgcheck=0
R
else
cat > /etc/yum.repos.d/p.repo <<R
[pcopr]
name=c
baseurl=https://download.copr.fedorainfracloud.org/results/@asahi/fedora-remix-scripts/fedora-\$releasever-\$basearch/
gpgcheck=0
R
fi
echo "@@ available"
for p in speakersafetyd asahi-audio tiny-dfr asahi-battery alsa-ucm-asahi asahi-scripts asahi-fwupdate asahi-platform-metapackage asahi-platform-metapackage-audio asahi-platform-metapackage-core driconf mesa-dri-drivers mesa-vulkan-drivers rpm-sysext erofs-utils; do
 echo "== $p"; dnf -q repoquery --available --qf '%{name} %{evr} %{repoid}\n' $p 2>&1 | sort -u | tail -4
done
echo "@@ requires"
for p in speakersafetyd asahi-audio tiny-dfr asahi-battery alsa-ucm-asahi asahi-platform-metapackage-core asahi-platform-metapackage-audio asahi-platform-metapackage-mesa asahi-platform-metapackage-desktop; do
 echo "== $p"; dnf -q repoquery --latest-limit=1 --requires $p 2>/dev/null | grep -v 'lib.*so\|rpmlib' ; dnf -q repoquery --latest-limit=1 --recommends $p 2>/dev/null | sed 's/^/rec /'
 dnf -q repoquery --latest-limit=1 -l $p 2>/dev/null | grep -v '/doc/\|licenses\|/icons/\|\.wav\|\.json\|/man/\|cargo' | head -40
done
echo "@@ try install"
x=; [ -z "$el" ] || x=asahi-battery
for set in "speakersafetyd" "asahi-audio" "tiny-dfr" "asahi-battery" "alsa-ucm-asahi"; do echo "== $set"; dnf -y --setopt=tsflags=test install $set 2>&1 | grep -v '^\(Extracting\|Updating\|Load\)' | tail -45 | cut -c1-140; done
if rpm -q mesa-dri-drivers; then echo "== mesa"; m=$(rpm -qa --qf '%{NAME}\n' 'mesa-*'); echo $m; rpm -ql mesa-dri-drivers | grep -c asahi; [ -z "$el" ] || dnf -y --setopt=tsflags=test --setopt=pcopr.priority=50 --setopt="pcopr.includepkgs=mesa-dri-drivers,mesa-filesystem,mesa-libEGL*,mesa-libGL*,mesa-libgbm*,mesa-vulkan-drivers" upgrade $m 2>&1 | tail -40 | cut -c1-140; fi
echo "@@ real install, enabled units"
dnf -y install speakersafetyd asahi-audio tiny-dfr asahi-battery alsa-ucm-asahi 2>&1 | tail -3 || true
for p in speakersafetyd asahi-audio tiny-dfr asahi-battery; do dnf -y install $p >/dev/null 2>&1; q $p; done
rpm -ql speakersafetyd tiny-dfr asahi-battery asahi-audio alsa-ucm-asahi 2>/dev/null | grep 'udev\|systemd\|tmpfiles\|sysusers\|modules-load\|modprobe\|wireplumber\|/etc/' 
for u in speakersafetyd tiny-dfr; do echo "$u: $(systemctl is-enabled $u 2>&1)"; done
for f in $(rpm -ql speakersafetyd tiny-dfr | grep 'rules\|\.service$'); do echo "-- $f"; cat $f; done
grep -rsn "speakersafetyd\|tiny-dfr\|asahi" /usr/lib/systemd/system-preset
rpm -q --scripts speakersafetyd tiny-dfr | head -40
