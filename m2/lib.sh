START=33554432 TAIL=$((34224 * 512))
guards() { { head -c $START "$1"; tail -c $TAIL "$1"; } | sha256sum | cut -c1-16; }
drive() { # <file> <size>: an M.2 SSD with something of PS5 OS's at both ends
    truncate -s "$2" "$1"
    head -c $START /dev/urandom | dd of="$1" conv=notrunc bs=1M status=none
    head -c $TAIL /dev/urandom | dd of="$1" conv=notrunc bs=512 seek=$(($(stat -c %s "$1") / 512 - 34224)) status=none
}
inner() { losetup -P --show -f -o $START --sizelimit $(($(stat -c %s "$1") - START - TAIL)) "$1"; }
