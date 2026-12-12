#!/bin/sh
# psboot on an Apple Silicon Mac: Asahi Linux's installer with psboot's installer_data.json.
# Usage (macOS): curl -sSfL https://asahi.psboot.dev/install | sh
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
    export REPO_BASE=https://asahi.psboot.dev
    export INSTALLER_DATA=$REPO_BASE/installer_data.json

    TMP=$(mktemp -d -t psboot-asahi-install)
    cd "$TMP"
    VERSION=$(curl -sSfL "$VERSION_FLAG")
    case "$VERSION" in
    "" | *[!A-Za-z0-9._-]*)
        echo "Unexpected installer version from $VERSION_FLAG: $VERSION"
        exit 1
        ;;
    esac
    PKG="installer-$VERSION.tar.gz"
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
