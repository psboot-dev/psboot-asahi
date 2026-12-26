# tests/stock-boot.sh's checks, run in the booted system: STOCK <what> on the serial console.
# Opened for each line: a getty that starts hangs the console up.
exec > >(while IFS= read -r l; do echo "$l" >/dev/ttyAMA0; done) 2>&1
echo 1 >/proc/sys/kernel/printk
. /etc/os-release
k=$(uname -r)
say() { echo "STOCK $*"; }
say "os $ID ${VERSION_ID:-} up $(cut -d' ' -f1 /proc/uptime) s"
say "uname $k"
say "selinux $(getenforce)"
[ ! -s /run/psboot-kernel/firmware/psboot-test.fw ] || say "esp file"
say "fairydust $(systemctl is-enabled asahi-fairydust.service)"
say "fairydust module $(stat -c %C "/usr/lib/modules/$k/fairydust/tps6598x-core")"
# With the kernel's own core, then with fairydust's: every symbol is there, in the version it needs.
modprobe tps6598x && modprobe -r tps6598x && insmod "/usr/lib/modules/$k/fairydust/tps6598x-core" && modprobe tps6598x &&
    say "fairydust loads"
journalctl -b -o cat -u 'rpm-sysext-*' | tail -60 | sed "s/^/STOCK journal /"
rpm-sysext status 2>&1 | sed "s/^/STOCK status /"
for p in speakersafetyd asahi-battery tiny-dfr asahi-audio alsa-ucm-asahi mesa-dri-drivers; do
    rpm -q "$p" >/dev/null && say "package $(rpm -q "$p")"
done
say "speakersafetyd $(systemctl is-enabled speakersafetyd.service) $(systemctl is-active speakersafetyd.service)"
[ ! -e /usr/lib64/dri/asahi_dri.so ] || say "asahi_dri.so"
# aurora/image.sh's: Touch ID waits to be asked for, and its driver loads on this kernel, which has no Secure Enclave here.
if rpm -q aurora-sep >/dev/null; then
    for p in aurora-sep libfprint fprintd; do say "package $(rpm -q "$p")"; done
    say "Touch ID waits: $(systemctl is-active aurora-sep.timer) $(systemctl show -P ConditionResult aurora-sep.service) $(lsmod | grep -c ^apple_sep)"
    say "Touch ID's PAM: $(grep -l pam_aurora_touchid /etc/pam.d/system-auth /etc/pam.d/password-auth | wc -l)"
    modprobe apple_sep && say "apple_sep loads: $(dmesg | grep 'apple_sep:' | tail -1)"
    ls -lZ /run/psboot-kernel/firmware/apple/ | sed "s/^/STOCK Touch ID's firmware: /"
fi
say "modules $(findmnt -n -o SOURCE /usr/lib/modules) $(modprobe -n -v dummy)"
journalctl -b -o cat | grep 'avc:  denied' | grep -v 'permissive=1' | sort -u | sed "s/^/STOCK avc /"
systemctl list-units --failed --no-legend --plain | while read -r u _; do
    say "at first $u"
    journalctl -b -o cat -u "$u" | tail -8 | sed "s/^/STOCK its journal: /"
    # An image whose /var is empty has units that fail on its first boot anywhere: before tmpfiles makes /var/tmp.
    systemctl reset-failed "$u"
    systemctl start "$u" || say "failed $u"
done
say "done"
sleep 2
systemctl --no-block poweroff
