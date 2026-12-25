exec >/dev/ttyS1 2>&1
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
say() { echo "PSBOOT-TEST $*"; }
. /etc/os-release
k="$(uname -r)"
say uname "$k"
say root "$(findmnt -n -o SOURCE,FSTYPE,OPTIONS / | cut -c1-120)"
say modules "$(findmnt -n -o TARGET,SOURCE -T "/usr/lib/modules/$k")"
grep -qE 'rd.live.image|boot=(live|casper)|archisobasedir' /proc/cmdline && live=1 || live=
timeout 100 systemctl is-system-running --wait
say loaded "$(lsmod | awk '{print $1}' | grep -E '^(overlay|squashfs|erofs|isofs|loop|dm_|nvme|virtio)' | tr '\n' ' ')"
systemctl list-units --failed --no-legend --plain | sed 's/^/PSBOOT-TEST failed /'
say network "$(ip -4 -br addr show scope global | tr -s ' ' | tr '\n' ' ')"
say lsblk "$(lsblk -nro NAME,SIZE,TYPE,MOUNTPOINTS | tr '\n' ';')"
say sessions "$(loginctl list-sessions --no-legend | tr -s ' ' | tr '\n' ';')"
if [ -z "$live" ]; then
    say kernels "$(cd /usr/lib/modules && echo *)"
    say cmdline "$(cat /proc/cmdline)"
    say selinux "$(getenforce 2>/dev/null)"
    say zram "$(swapon --noheadings --show=NAME | tr '\n' ' ')"
    sleep 20; say done
    systemctl --no-block poweroff; exit
fi
sleep 25
say SHOT
case "$ID" in
fedora | almalinux)
    say installers "$(ls /usr/bin/liveinst /usr/sbin/anaconda /usr/bin/anaconda 2>/dev/null | tr '\n' ' ')$(rpm -q anaconda-core anaconda-live)"
    setenforce 0
    # Root has no session bus here; the user's launcher runs it in one.
    export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/dbus/system_bus_socket
    export PKEXEC_UID=1000 PKEXEC_USER=liveuser
    anaconda --help 2>/dev/null | grep -E '^ +--(liveinst|text|cmdline|noninteractive|kickstart|nosave)'
    # A live anaconda reads no --kickstart: only its defaults, or as said here.
    cp /run/ks.cfg /usr/share/anaconda/interactive-defaults.ks
    py="$(echo /usr/lib64/python3*/site-packages/pyanaconda)"
    grep -rnE 'ksfile|automatedInstall' /usr/sbin/anaconda "$py"/startup_utils.py "$py"/kickstart.py "$py"/ui/tui/spokes/storage.py | cut -c1-200
    sed -i -E 's/(opts|options)\.ksfile and not (opts|options)\.liveinst/\1.ksfile/' /usr/sbin/anaconda "$py"/startup_utils.py
    (while sleep 60; do echo "PSBOOT-TEST log $(tail -qn1 /tmp/anaconda.log /tmp/program.log | tr '\n' '|' | cut -c1-300)"; done) &
    timeout 1000 anaconda --liveinst --text --noninteractive --kickstart /run/ks.cfg < /dev/null 2>&1 | sed -u 's/\x1b\[[0-9;?]*[a-zA-Z]//g'
    say installer exit "${PIPESTATUS[0]}"
    grep -E 'ERR|CRT|WRN' /tmp/anaconda.log | tail -25
    tail -5 /tmp/program.log ;;
ubuntu)
    for _ in $(seq 60); do
        sleep 20
        say subiquity "$(tail -c 300 /var/log/installer/subiquity-server-debug.log 2>/dev/null | tail -1 | cut -c1-200)"
        [ ! -e /var/crash ] || ls /var/crash
        grep -l 'install_fail\|status: ERROR' /var/log/installer/*.log 2>/dev/null
    done ;;
*)
    say calamares "$(command -v calamares) $(ls /etc/calamares /etc/calamares/modules /usr/share/applications | grep -iE 'calam|install|partition|settings' | tr '\n' ' ')"
    grep -vE '^ *(#|$)' /etc/calamares/settings.conf
    grep -vE '^ *(#|$)' /etc/calamares/modules/partition.conf
    f=/etc/calamares/modules/partition.conf
    sed -i '/initialPartitioningChoice/d' $f; echo 'initialPartitioningChoice: erase' >> $f
    u="$(loginctl list-sessions --no-legend | awk '$3 != "root" && $4 != "-" { print $3; exit }')"
    h="$(getent passwd "$u" | cut -d: -f6)"
    ls /tmp/.X11-unix; pgrep -a 'Xorg|wayland|kwin' | cut -c1-200
    export DISPLAY=:0 XAUTHORITY="$(ls "$h/.Xauthority" /var/run/lightdm/root/:0 /run/user/*/xauth_* 2>/dev/null | head -1)"
    export XDG_RUNTIME_DIR=/run/root-x; mkdir -p -m 700 $XDG_RUNTIME_DIR
    calamares -D8 > /run/calamares.log 2>&1 &
    sleep 15; say CALAMARES
    for _ in $(seq 90); do
        sleep 10; [ -d /proc/$! ] || { say calamares gone; break; }
        say cala "$(tail -1 /run/calamares.log | cut -c1-160)"
        grep -qiE 'Installation finished|all jobs done|installation completed' /run/calamares.log && break
    done
    tail -60 /run/calamares.log ;;
esac
say end
sync; systemctl --no-block poweroff
