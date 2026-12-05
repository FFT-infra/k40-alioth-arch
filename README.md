# Redmi K40 alioth Arch Linux ARM GNOME

Builds a mainline Linux kernel, Arch Linux ARM rootfs, and ESP boot bundle for Xiaomi Redmi K40, POCO F3, and Mi 11X.

## Build

Run the `Build Redmi K40 (alioth) Arch Linux ARM GNOME` workflow.

Outputs:

- `alioth-arch-gnome-rootfs.ext4.gz`
- `alioth-arch-esp-boot.tar.gz`
- `rootfs.uuid`
- `SHA256SUMS.txt`

`linux_part_uuid` is optional. An empty value generates a new ext4 UUID and writes it to `rootfs.uuid`.

## Flash

```bash
fastboot flash userdata alioth-arch-gnome-rootfs.ext4
```

Extract `alioth-arch-esp-boot.tar.gz` to the ESP partition. Read `rootfs.uuid` and use it for the root filesystem.

## Firmware

Vendor firmware is not bundled. Extract the phone's Qualcomm firmware to `/usr/lib/firmware/qcom/sm8250/xiaomi/alioth/` before boot. The GPU zap firmware must come from the handset. A same-name file from `linux-firmware` is not a substitute.
