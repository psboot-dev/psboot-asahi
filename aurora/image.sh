#!/bin/sh
# An image for a trial of Touch ID on bundle.sh's kernel: Fedora Silverblue with rpms.rev's aurora-sep, libfprint and
# fprintd, off until `sudo touch /etc/aurora-touchid` and a restart (image/). Its kernel is Fedora's: a Mac boots it on a
# bundle.
# Usage: aurora/image.sh <tag>
# BASE=<image>   default quay.io/fedora-ostree-desktops/silverblue:45; FEDORA=, PODMAN= as rpms.sh has them
set -eu
here=$(cd "$(dirname "$0")" && pwd)
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
cp -r "$here/image/." "$w/"
RPM=1 "$here/rpms.sh" "$w/rpms" aurora-sep aurora-sep-host-state aurora-sep-selinux aurora-touchid-rearm aurora-xart \
    fprintd fprintd-pam libfprint libfprint-selinux
${PODMAN:-podman} build --arch arm64 --build-arg "BASE=${BASE:-quay.io/fedora-ostree-desktops/silverblue:45}" -t "$1" "$w"
