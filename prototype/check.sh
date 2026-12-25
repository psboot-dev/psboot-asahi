# In the system that was installed, by its first user's sudo. Usage: check.sh minimal|desktop|own
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
say() { echo "PROTO-IN $*"; }
timeout 90 systemctl is-system-running --wait > /tmp/state 2>&1
k="$(uname -r)"
say "uname $k, by ${SUDO_USER:-nobody}, state $(cat /tmp/state)"
say "root $(findmnt -n -o SOURCE,FSTYPE,OPTIONS / | cut -c1-90)"
systemctl list-units --failed --no-legend --plain | sed 's/^/PROTO-IN failed /'
say "time $(systemd-analyze | head -1)"
systemd-analyze blame --no-pager | head -6 | sed 's/^/PROTO-IN blame /'
journalctl -b -k -o short-monotonic | awk -F'[][]' '{ t = $2 + 0; if (t - p > 4) print p " to " t ":" $3; p = t }' | head -5 | cut -c1-160 | sed 's/^/PROTO-IN gap /'
journalctl -b -o short-monotonic --no-hostname | grep -iE 'timed out|zram|dependency failed|expired' | head -12 | cut -c1-190 | sed 's/^/PROTO-IN slow /'
say "swap $(swapon --show=NAME,SIZE --noheadings | tr '\n' ' '), zram $(cd /sys/module && ls -d zram 2>&1)"
say "modules $(findmnt -n -o SOURCE -T "/usr/lib/modules/$k"); all: $(cd /usr/lib/modules && echo *)"
say "user $(id "$SUDO_USER"); root's password $(passwd -S root | cut -d' ' -f2)"
say "host $(cat /proc/sys/kernel/hostname), zone $(timedatectl show -p Timezone --value), date $(date +%z)"
localectl | sed 's/^ */PROTO-IN localectl /'
say "locale there: $(locale -a | grep -i de_DE | tr '\n' ' ') $(LC_ALL=de_DE.UTF-8 date +%A 2>&1)"
say "network $(ip -4 -br addr show scope global | tr -s ' ' | tr '\n' ' ') $(getent hosts deb.debian.org | head -1)"
if command -v getenforce > /dev/null; then
    say "selinux $(getenforce), user's context $(ps -o label= -p "$PPID")"
    { journalctl -b -o cat; cat /var/log/audit/audit.log 2>/dev/null; } | grep -a 'avc: *denied' | sort -u | head -20 | sed 's/^/PROTO-IN avc /'
    say "wrong labels: $(restorecon -Rnv /etc /usr /var /home /boot /root 2>/dev/null | tee /tmp/labels | wc -l)"
    head -12 /tmp/labels | sed 's/^/PROTO-IN label /'
fi
for u in gdm gdm3 display-manager; do systemctl is-active -q $u && say "active $u"; done
say "memory $(free -m | awk '/^Mem/ { print $3 }') MiB used; default $(systemctl get-default)"
[ "$1" = minimal ] || exit 0

# The distribution's own update of its kernel, of the same version.
own="$(ls /usr/lib/modules | grep -vxF "$k" | head -1)"
marks() { find /boot -type f \( -name '*linux*' -o -name '*init*' -o -name '*.conf' \) -printf '%T@ %P\n' | sort -k2; }
marks > /tmp/before
. /etc/os-release
t=$SECONDS
case "$ID" in
fedora | almalinux) dnf -y reinstall kernel-core > /tmp/up 2>&1 ;;
debian | ubuntu) apt-get update > /tmp/up 2>&1 && DEBIAN_FRONTEND=noninteractive apt-get -y install --reinstall "linux-image-$own" >> /tmp/up 2>&1 ;;
arch) pacman -Sy --noconfirm linux > /tmp/up 2>&1 ;;
esac
say "kernel reinstalled: exit $? in $((SECONDS - t)) s"
marks > /tmp/after
diff /tmp/before /tmp/after | grep '^>' | sed 's/^/PROTO-IN written /'
say "files the same as before: $(comm -12 /tmp/before /tmp/after | awk '{ print $2 }' | tr '\n' ' ')"
grep -iE 'error|warn|fail' /tmp/up | head -10 | sed 's/^/PROTO-IN update /'
tail -4 /tmp/up | sed 's/^/PROTO-IN update /'
