#!/bin/bash
# Usage: ps5-install.sh <out>: psboot-ps5's ps5-install at ps5.rev, static, as <out>/ps5-install.
set -euo pipefail
HERE=$(realpath "$(dirname "$0")") OUT=$(realpath -m "$1") S=/var/tmp/i
mkdir -p "$OUT"; git init -q $S; cd $S
git fetch -q --depth 1 https://github.com/psboot-dev/psboot-ps5 "$(cat "$HERE/ps5.rev")"; git checkout -q FETCH_HEAD
rustup target add x86_64-unknown-linux-musl
cargo build -q --release --locked --target x86_64-unknown-linux-musl -p ps5-install
cp target/x86_64-unknown-linux-musl/release/ps5-install "$OUT/"; file "$OUT/ps5-install"
