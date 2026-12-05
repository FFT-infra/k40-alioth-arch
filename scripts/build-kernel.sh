#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_DIR="$SCRIPT_DIR/../patches"

SRC_DIR="${1:?kernel source dir required}"
OUT_DIR="${2:?output dir required}"

mkdir -p "$OUT_DIR"
cd "$SRC_DIR"

if [ -d "$PATCH_DIR" ]; then
  shopt -s nullglob
  for patch_file in "$PATCH_DIR"/*.patch; do
    echo "Applying patch: $(basename "$patch_file")"
    if git apply --check "$patch_file" 2>/dev/null; then
      git apply "$patch_file"
    elif git apply --reverse --check "$patch_file" 2>/dev/null; then
      echo "Patch already applied: $(basename "$patch_file")"
    else
      echo "ERROR: failed to apply patch cleanly: $patch_file" >&2
      exit 1
    fi
  done
  shopt -u nullglob
fi

export ARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-

if [ -f arch/arm64/configs/alioth_defconfig ]; then
  make alioth_defconfig
else
  make defconfig sm8250.config
fi

# Ensure UEFI stub boot, built-in display/panel/simpledrm, USB NCM, systemd & container/Antigravity support
./scripts/config \
  --enable EFI \
  --enable EFI_STUB \
  --enable EFI_GENERIC_STUB \
  --enable EFI_ZBOOT \
  --disable FB_EFI \
  --enable DRM \
  --enable DRM_SIMPLEDRM \
  --enable DRM_MSM \
  --module DRM_PANEL_SAMSUNG_AMS667XX01 \
  --enable BACKLIGHT_CLASS_DEVICE \
  --module TOUCHSCREEN_FT8756 \
  --enable CGROUPS \
  --enable CGROUP_CPUACCT \
  --enable CGROUP_DEVICE \
  --enable CGROUP_FREEZER \
  --enable CGROUP_PIDS \
  --enable MEMCG \
  --enable NAMESPACES \
  --enable UTS_NS \
  --enable IPC_NS \
  --enable USER_NS \
  --enable PID_NS \
  --enable NET_NS \
  --enable SYSVIPC \
  --enable FHANDLE \
  --enable INOTIFY_USER \
  --enable TMPFS_POSIX_ACL \
  --enable OVERLAY_FS \
  --enable EXT4_FS \
  --enable VFAT_FS \
  --enable NLS_CODEPAGE_437 \
  --enable NLS_ISO8859_1 \
  --enable NLS_UTF8 \
  --enable FW_LOADER_COMPRESS \
  --enable FW_LOADER_COMPRESS_ZSTD \
  --enable USB_USBNET \
  --enable USB_NET_CDC_NCM \
  --enable USB_CONFIGFS \
  --enable USB_CONFIGFS_NCM \
  --enable USB_CONFIGFS_RNDIS \
  --module ATH11K \
  --module ATH11K_PCI

# aleph2 sched_ext requirements and desktop latency settings
./scripts/kconfig/merge_config.sh -m -O . .config "$SCRIPT_DIR/../configs/alioth-ci.fragment"

make olddefconfig
make -j"$(nproc)" Image Image.gz dtbs modules

KVER="$(make -s kernelrelease)"
echo "$KVER" > "$OUT_DIR/kernel.release"
cp arch/arm64/boot/Image "$OUT_DIR/Image"
cp arch/arm64/boot/Image.gz "$OUT_DIR/Image.gz"
cp arch/arm64/boot/dts/qcom/sm8250-xiaomi-alioth.dtb "$OUT_DIR/sm8250-xiaomi-alioth.dtb"
cp .config "$OUT_DIR/kernel.config"

rm -rf "$OUT_DIR/modules"
make INSTALL_MOD_PATH="$OUT_DIR/modules" INSTALL_MOD_STRIP=1 modules_install

ls -lh "$OUT_DIR"
