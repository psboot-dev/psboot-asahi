#!/bin/sh
# psboot on an Apple Silicon Mac: Asahi Linux's installer with psboot's installer_data.json.
# Usage (macOS): curl -sSfL @REPO_BASE@/install | sh
# Based on asahi-installer's scripts/bootstrap-prod.sh (MIT).

# The whole script is read before it runs.
if true; then
    set -e
    if [ ! -e /System ]; then
        echo "Run this from macOS: Apple Silicon installs start there."
        exit 1
    fi
    export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8 PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
    export INSTALLER_BASE=https://cdn.asahilinux.org/installer
    export REPO_BASE=@REPO_BASE@
    export INSTALLER_DATA=$REPO_BASE/installer_data.json

    TMP=$(mktemp -d -t psboot-asahi-install)
    cd "$TMP"
    # The installer psboot was published with (installer.rev), not upstream's newest.
    PKG=installer-@INSTALLER_VERSION@.tar.gz
    echo "Downloading $PKG and psboot's installer data..."
    curl -sSfL -o "$PKG" "$INSTALLER_BASE/$PKG"
    curl -sSfL -O "$INSTALLER_DATA"
    echo "@INSTALLER_SHA256@  $PKG" | shasum -a 256 -c || { echo "$PKG is not the one psboot was published with"; exit 1; }
    tar xf "$PKG"
    if [ "$USER" != root ]; then
        echo "The installer runs as root: sudo may ask for your password."
        exec caffeinate -dis sudo -E ./install.sh "$@"
    fi
    exec caffeinate -dis ./install.sh "$@"
fi
