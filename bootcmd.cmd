# U-Boot's boot command: psboot's uefi/build.sh (UBOOT_BOOTCMD) joins its lines into CONFIG_BOOTCOMMAND.
setenv silent 1
# The notch's height from m1n1's device tree, for psboot's logo.
setenv top
if fdt addr ${fdtcontroladdr} && fdt get value notch dcp apple,notch-height; then
    setenv top psboot.screen_top_offset=${notch}
fi
if test -n "${fw_dev_part}" && load nvme ${fw_dev_part} ${kernel_addr_r} EFI/BOOT/BOOTAA64.EFI; then
    if load nvme ${fw_dev_part} ${ramdisk_addr_r} vendorfw/firmware.cpio; then
        setenv bootargs firmware_class.path=/vendorfw quiet loglevel=3 ${top}
        bootefi ${kernel_addr_r} ${ramdisk_addr_r}:${filesize}
    else
        if test -n "${top}"; then
            setenv bootargs quiet loglevel=3 ${top}
        fi
        bootefi ${kernel_addr_r}
    fi
fi
# Without psboot: USB and the console, to boot from a USB drive.
setenv silent
usb start
bootflow scan -b
