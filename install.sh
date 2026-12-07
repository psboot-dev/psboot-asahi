#!/bin/sh
# psboot on an Apple Silicon Mac: Asahi Linux's installer with psboot's installer_data.json.
# Usage (macOS): curl -sSfL https://psboot-dev.github.io/psboot-asahi/install | sh
# Based on asahi-installer's scripts/bootstrap-prod.sh (MIT).

# The whole script is read before it runs.
if true; then
    set -e
    if [ ! -e /System ]; then
        echo "Run this from macOS: Apple Silicon installs start there."
        exit 1
    fi
    export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8 PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
    export VERSION_FLAG=https://cdn.asahilinux.org/installer/latest
    export INSTALLER_BASE=https://cdn.asahilinux.org/installer
    export REPO_BASE=https://psboot-dev.github.io/psboot-asahi
    export INSTALLER_DATA=$REPO_BASE/installer_data.json

    TMP=/tmp/psboot-asahi-install
    [ ! -e "$TMP" ] || mv "$TMP" "$TMP-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$TMP"
    cd "$TMP"
    PKG="installer-$(curl -sSfL "$VERSION_FLAG").tar.gz"
    echo "Downloading $PKG and psboot's installer data..."
    curl -sSfL -o "$PKG" "$INSTALLER_BASE/$PKG"
    curl -sSfL -O "$INSTALLER_DATA"
    tar xf "$PKG"
    if [ "$USER" != root ]; then
        echo "The installer runs as root: sudo may ask for your password."
        exec caffeinate -dis sudo -E ./install.sh "$@"
    fi
    exec caffeinate -dis ./install.sh "$@"
fi
