#!/bin/sh
# Aurora Silicon's RPMs for Fedora, one snapshot of them: kernel-aurora, Aura (their m1n1) and their U-Boot go together.
# Usage: aurora/rpms.sh <dir> <package>...   the files of these packages of rpms.rev in <dir>, checked
#        RPM=1 aurora/rpms.sh <dir> <package>...   the packages themselves
#        aurora/rpms.sh newest               rpms.rev for the newest snapshot, on stdout
# rpms.rev: "<sha256>  <URL>" of each. By URL, since Aurora's repository lists its newest snapshot alone, while the
#           releases its packages are in stay.
# FEDORA=<release>   Aurora's Fedora (default 45); PODMAN=<podman> (default podman)
# Aurora signs with one key, known here by its fingerprint (keys/fingerprint.txt of aurora-silicon/fedora-aurora).
key=D6C974933C41AACE00AE3C4591B639B8C6A77AC1
set -eu
here=$(cd "$(dirname "$0")" && pwd)
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
newest=
if [ "$1" = newest ]; then
    newest=1 out=$w
else
    mkdir -p "$1"
    out=$(realpath "$1")
    shift
    for p in "$@"; do
        grep "/$p-[0-9][^/]*\$" "$here/rpms.rev" >> "$w/rev" || { echo "rpms.rev has no $p" >&2 && exit 1; }
    done
fi

# Its output on stderr: stdout is newest's lines alone.
${PODMAN:-podman} run --rm --arch arm64 -e NEWEST="$newest" -e RPM="${RPM:-}" -e KEY="$key" -v "$w:/w" -v "$out:/out" \
    "quay.io/fedora/fedora:${FEDORA:-45}" sh -euc '
    dnf -y -q install cpio curl gnupg2 >/dev/null
    if [ -n "$NEWEST" ]; then
        cat > /etc/yum.repos.d/aurora.repo <<EOF
[aurora]
name=Aurora Silicon for Fedora
baseurl=https://aurorasilicon.org/fedora-aurora/\$releasever/testing/aarch64
EOF
        set -- aura kernel-aurora-core kernel-aurora-modules-extra uboot-aurora \
            aurora-sep aurora-sep-host-state aurora-sep-selinux aurora-touchid-rearm aurora-xart \
            fprintd fprintd-pam libfprint libfprint-selinux
        dnf -q download --repo aurora --arch aarch64 --arch noarch --url "$@" > /tmp/found
        grep ^https: /tmp/found | sort > /tmp/urls
        v=$(sed -n "s|.*/kernel-aurora-core-||p" /tmp/urls)
        ok=$(wc -l < /tmp/urls)
        for p in "$@"; do grep -q "/$p-[0-9][^/]*\$" /tmp/urls || ok=; done
        [ "$ok" = $# ] && grep -qF "/kernel-aurora-modules-extra-$v" /tmp/urls ||
            { echo "not one RPM of each, the kernel two of one version:" && cat /tmp/found && exit 1; } >&2
    else
        sed "s/^[0-9a-f]*  //" /w/rev > /tmp/urls
    fi
    mkdir /tmp/rpms && cd /tmp/rpms
    while read -r u; do curl -sSfL --retry 3 -O "$u"; done < /tmp/urls
    ls
    [ -n "$NEWEST" ] || sed "s|  .*/|  |" /w/rev | sha256sum --quiet --strict -c
    curl -sSfL --retry 3 -o /tmp/aurora.gpg https://raw.githubusercontent.com/aurora-silicon/fedora-aurora/main/keys/RPM-GPG-KEY-aurora
    f=$(gpg --show-keys --with-colons /tmp/aurora.gpg | sed -n "s/^fpr:*\([0-9A-F]*\):\$/\1/p")
    [ "$f" = "$KEY" ] || { echo "RPM-GPG-KEY-aurora is not the one key $KEY: $f" >&2 && exit 1; }
    rpmkeys --import /tmp/aurora.gpg
    for r in *.rpm; do
        # An unsigned package passes with "digests OK" alone.
        case $(rpmkeys --checksig "$r") in
            *" signatures OK") ;;
            *) echo "$r: not signed by Aurora" >&2 && exit 1 ;;
        esac
    done
    if [ -n "$NEWEST" ]; then
        while read -r u; do echo "$(sha256sum < "${u##*/}" | cut -d" " -f1)  $u"; done < /tmp/urls > /w/new
        exit
    fi
    cd /out
    [ -z "$RPM" ] || { cp /tmp/rpms/*.rpm . && exit; }
    for r in /tmp/rpms/*.rpm; do rpm2cpio "$r" | cpio -idm --quiet; done
' >&2
[ -z "$newest" ] || cat "$w/new"
