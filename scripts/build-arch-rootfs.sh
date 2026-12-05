#!/usr/bin/env bash
set -euo pipefail

KERNEL_DIR="${1:?kernel-out dir required}"
DIST_DIR="${2:?dist dir required}"

if [ -z "${LINUX_PART_UUID:-}" ]; then
  LINUX_PART_UUID="$(cat /proc/sys/kernel/random/uuid)"
fi
TARGET_USER="${TARGET_USER:-k40}"
TARGET_PASS="${TARGET_PASS:-k40}"
KVER="$(cat "$KERNEL_DIR/kernel.release")"

WORK="/tmp/alioth-arch-work"
ROOTFS="$WORK/rootfs"
ESP="$WORK/esp"
TARBALL="$WORK/ArchLinuxARM-aarch64-latest.tar.gz"
TARBALL_URL="http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"

rm -rf "$WORK" "$DIST_DIR"
mkdir -p "$ROOTFS" "$ESP/EFI/BOOT" "$ESP/dtbs" "$DIST_DIR"

curl -L --retry 3 --fail "$TARBALL_URL" -o "$TARBALL"
tar -xzf "$TARBALL" -C "$ROOTFS" --numeric-owner
rm -f "$TARBALL"

mkdir -p "$ROOTFS/boot/dtbs/$KVER" "$ROOTFS/boot/efi" "$ROOTFS/usr/lib/modules"
cp "$KERNEL_DIR/Image" "$ROOTFS/boot/vmlinuz-linux-sm8250"
cp "$KERNEL_DIR/sm8250-xiaomi-alioth.dtb" "$ROOTFS/boot/dtbs/$KVER/sm8250-xiaomi-alioth.dtb"
cp -a "$KERNEL_DIR/modules/lib/modules/." "$ROOTFS/usr/lib/modules/"

echo "k40-linux" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<'EOF'
127.0.0.1 localhost
127.0.1.1 k40-linux
::1 localhost ip6-localhost ip6-loopback
EOF

cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"

cat > "$ROOTFS/etc/fstab" <<EOF
UUID=${LINUX_PART_UUID}  /          ext4  defaults,noatime,errors=remount-ro  0  1
LABEL=ESP                /boot/efi  vfat  umask=0077,iocharset=utf8           0  2
EOF

mkdir -p "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/run"
mount --bind /dev "$ROOTFS/dev"
mount --bind /dev/pts "$ROOTFS/dev/pts"
mount -t proc proc "$ROOTFS/proc"
mount -t sysfs sysfs "$ROOTFS/sys"
mount --bind /run "$ROOTFS/run"
trap 'umount -lf "$ROOTFS/run" "$ROOTFS/dev/pts" "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" 2>/dev/null || true' EXIT

chroot "$ROOTFS" /usr/bin/env -i \
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  HOME=/root TERM=xterm-256color \
  KVER="$KVER" LINUX_PART_UUID="$LINUX_PART_UUID" \
  TARGET_USER="$TARGET_USER" TARGET_PASS="$TARGET_PASS" \
  /bin/bash -eux <<'CHROOT'
pacman-key --init
pacman-key --populate archlinuxarm || true
mkdir -p /var/cache/pacman/pkg
sed -i 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
pacman -Syu --noconfirm --disable-download-timeout

CORE_PKGS=(
  base
  sudo
  kmod
  mkinitcpio
  networkmanager
  openssh
  bluez
  bluez-utils
  wpa_supplicant
  grub
  efibootmgr
  dosfstools
  e2fsprogs
  linux-firmware
  mesa
  vulkan-icd-loader
  vulkan-tools
  mesa-utils
  pipewire
  pipewire-pulse
  pipewire-jack
  wireplumber
  alsa-utils
  alsa-ucm-conf
  gnome-shell
  gnome-session
  gnome-settings-daemon
  gnome-keyring
  gnome-backgrounds
  xdg-desktop-portal-gnome
  gvfs
  gdm
  nautilus
  gnome-terminal
  gnome-control-center
  gnome-text-editor
  gnome-system-monitor
  xorg-xwayland
  network-manager-applet
  zram-generator
  htop
  nano
  vim
  tmux
  iproute2
  iputils
  usbutils
  pciutils
  i2c-tools
  python
  git
  curl
  wget
  ca-certificates
  tar
  gzip
  xz
  zstd
  unzip
)
pacman -S --needed --noconfirm "${CORE_PKGS[@]}"

OPTIONAL_PKGS=(
  linux-firmware-qcom
  linux-firmware-atheros
  noto-fonts
  noto-fonts-cjk
  noto-fonts-emoji
)
for pkg in "${OPTIONAL_PKGS[@]}"; do
  pacman -S --needed --noconfirm "$pkg" || true
done

sed -i 's/^#en_US.UTF-8/en_US.UTF-8/; s/^#zh_CN.UTF-8/zh_CN.UTF-8/' /etc/locale.gen
locale-gen
echo 'LANG=zh_CN.UTF-8' > /etc/locale.conf

ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime

if ! id -u "$TARGET_USER" >/dev/null 2>&1; then
  useradd -m -s /bin/bash "$TARGET_USER"
fi
for group in wheel video audio render input power storage network; do
  usermod -aG "$group" "$TARGET_USER" 2>/dev/null || true
done
echo "${TARGET_USER}:${TARGET_PASS}" | chpasswd
echo "${TARGET_USER} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/90-${TARGET_USER}"
chmod 440 "/etc/sudoers.d/90-${TARGET_USER}"

mkdir -p /etc/ssh/sshd_config.d /usr/local/sbin /etc/systemd/system \
  /etc/NetworkManager/conf.d /etc/systemd/zram-generator.conf.d \
  /etc/dconf/profile /etc/dconf/db/local.d /etc/mkinitcpio.conf.d
cat > /etc/ssh/sshd_config.d/99-k40.conf <<'EOF'
PasswordAuthentication yes
PubkeyAuthentication yes
AllowTcpForwarding yes
EOF

cat > /etc/NetworkManager/conf.d/90-usb0-unmanaged.conf <<'EOF'
[keyfile]
unmanaged-devices=interface-name:usb0
EOF

cat > /usr/local/sbin/k40-usb-gadget.sh <<'EOF'
#!/usr/bin/env bash
set -e
modprobe libcomposite 2>/dev/null || true
if [ ! -d /sys/kernel/config/usb_gadget ]; then
  mount -t configfs none /sys/kernel/config 2>/dev/null || true
fi
G=/sys/kernel/config/usb_gadget/k40
[ -d "$G" ] && exit 0
mkdir -p "$G/strings/0x409" "$G/configs/c.1/strings/0x409" "$G/functions/ncm.usb0"
echo 0x1d6b > "$G/idVendor"
echo 0x0104 > "$G/idProduct"
echo "becc4cff" > "$G/strings/0x409/serialnumber"
echo "Xiaomi" > "$G/strings/0x409/manufacturer"
echo "Redmi K40 Linux NCM" > "$G/strings/0x409/product"
echo "NCM" > "$G/configs/c.1/strings/0x409/configuration"
echo 1 > "$G/os_desc/use"
echo 0xcd > "$G/os_desc/b_vendor_code"
echo "MSFT100" > "$G/os_desc/qw_sign"
echo "WINNCM" > "$G/functions/ncm.usb0/os_desc/interface.ncm/compatible_id"
ln -sf "$G/functions/ncm.usb0" "$G/configs/c.1/"
ln -sf "$G/configs/c.1" "$G/os_desc/"
UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1 || true)
if [ -n "$UDC" ]; then
  echo "$UDC" > "$G/UDC" || true
  sleep 1
  ip link set usb0 up 2>/dev/null || true
  ip addr replace 172.16.42.1/24 dev usb0 2>/dev/null || true
fi
EOF
chmod +x /usr/local/sbin/k40-usb-gadget.sh

cat > /etc/systemd/system/k40-usb-gadget.service <<'EOF'
[Unit]
Description=Redmi K40 USB NCM Failsafe Network Gadget (172.16.42.1)
After=systemd-modules-load.service network-pre.target
Before=sshd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/k40-usb-gadget.sh

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
EOF

cat > /etc/dconf/profile/user <<'EOF'
user-db:user
system-db:local
EOF

cat > /etc/dconf/db/local.d/00-k40-power <<'EOF'
[org/gnome/desktop/session]
idle-delay=uint32 0

[org/gnome/desktop/screensaver]
lock-enabled=false
idle-activation-enabled=false

[org/gnome/settings-daemon/plugins/power]
idle-dim=false
sleep-inactive-ac-type='nothing'
sleep-inactive-battery-type='nothing'
power-button-action='interactive'
EOF
dconf update || true
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target 2>/dev/null || true

mkdir -p /usr/share/drirc.d
cat > /usr/share/drirc.d/99-k40-msm.conf <<'EOF'
<?xml version="1.0" standalone="yes"?>
<driconf>
    <device driver="msm">
        <application name="All Apps">
            <option name="allow_rgb10_configs" value="false" />
        </application>
    </device>
</driconf>
EOF
echo 'FD_MESA_DEBUG=noubwc' >> /etc/environment

cat > /etc/mkinitcpio.conf <<'EOF'
MODULES=(ufs_qcom phy_qcom_qmp_ufs panel_samsung_ams667xx01 msm simpledrm)
BINARIES=()
FILES=()
HOOKS=(base udev autodetect modconf block filesystems keyboard fsck)
COMPRESSION="gzip"
EOF

if [ -f /usr/lib/firmware/qcom/sm8250/xiaomi/alioth/a650_zap.mbn ]; then
  cat > /etc/mkinitcpio.conf.d/k40-gpu-fw.conf <<'EOF'
FILES+=(/usr/lib/firmware/qcom/sm8250/xiaomi/alioth/a650_zap.mbn)
EOF
fi

for unit in sshd NetworkManager systemd-resolved systemd-timesyncd gdm k40-usb-gadget; do
  systemctl enable "$unit" 2>/dev/null || true
done
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

rm -rf "/usr/lib/modules/$KVER/build" "/usr/lib/modules/$KVER/source"
depmod -a "$KVER"
mkinitcpio -k "$KVER" -g /boot/initramfs-linux-sm8250.img

mkdir -p /boot/grub /boot/efi/EFI/BOOT
cat > /boot/grub/grub.cfg <<EOF
search --no-floppy --set=root --label ESP
if [ "\$root" = "memdisk" ]; then
    search --no-floppy --set=root --file /vmlinuz-alioth
fi
set timeout=3
set default=0

menuentry "Arch Linux ARM (Redmi K40 / alioth ${KVER})" {
    linux /vmlinuz-alioth root=UUID=${LINUX_PART_UUID} rw rootwait console=tty0 loglevel=4
    initrd /initrd-alioth.img
    devicetree /dtbs/sm8250-xiaomi-alioth.dtb
}

menuentry "Arch Linux ARM (Fallback Clocks / Verbose)" {
    linux /vmlinuz-alioth root=UUID=${LINUX_PART_UUID} rw rootwait console=tty0 pd_ignore_unused clk_ignore_unused earlycon=efifb loglevel=7
    initrd /initrd-alioth.img
    devicetree /dtbs/sm8250-xiaomi-alioth.dtb
}
EOF

grub-mkstandalone \
  -O arm64-efi \
  -o /boot/efi/EFI/BOOT/BOOTAA64.EFI \
  --modules="part_gpt fat ext2 linux fdt gzio normal configfile search search_label search_fs_file echo test efi_gop all_video" \
  "boot/grub/grub.cfg=/boot/grub/grub.cfg"

pacman -Scc --noconfirm
CHROOT

umount -lf "$ROOTFS/run" "$ROOTFS/dev/pts" "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys"
trap - EXIT

rm -rf "$ROOTFS/var/cache/pacman/pkg/"* "$ROOTFS/var/lib/pacman/sync/"*
FW_DIR="$ROOTFS/usr/lib/firmware"
if [ -d "$FW_DIR" ]; then
  find "$FW_DIR" -mindepth 1 -maxdepth 1 -type d \
    ! -name 'qcom' ! -name 'ath11k' ! -name 'qca' ! -name 'ath*' \
    -exec rm -rf {} + 2>/dev/null || true
fi

cp "$KERNEL_DIR/Image" "$ESP/vmlinuz-alioth"
cp "$ROOTFS/boot/initramfs-linux-sm8250.img" "$ESP/initrd-alioth.img"
cp "$KERNEL_DIR/sm8250-xiaomi-alioth.dtb" "$ESP/dtbs/sm8250-xiaomi-alioth.dtb"
mkdir -p "$ESP/EFI/BOOT" "$ESP/boot/grub"
cp "$ROOTFS/boot/efi/EFI/BOOT/BOOTAA64.EFI" "$ESP/EFI/BOOT/BOOTAA64.EFI"
cp "$ROOTFS/boot/grub/grub.cfg" "$ESP/boot/grub/grub.cfg"

ROOTFS_MB=$(du -sm "$ROOTFS" | awk '{print int($1 * 1.25) + 512}')
EXT4_IMG="$WORK/alioth-arch-gnome-rootfs.ext4"
truncate -s "${ROOTFS_MB}M" "$EXT4_IMG"
mke2fs -t ext4 -b 4096 -U "$LINUX_PART_UUID" -L linux -d "$ROOTFS" -F "$EXT4_IMG"
rm -rf "$ROOTFS"
e2fsck -fy "$EXT4_IMG" || true
resize2fs -M "$EXT4_IMG"
e2fsck -fy "$EXT4_IMG"
pigz -6 -c "$EXT4_IMG" > "$DIST_DIR/alioth-arch-gnome-rootfs.ext4.gz"
rm -f "$EXT4_IMG"

tar -C "$ESP" -czf "$DIST_DIR/alioth-arch-esp-boot.tar.gz" .
printf 'UUID=%s\n' "$LINUX_PART_UUID" > "$DIST_DIR/rootfs.uuid"

(
  cd "$DIST_DIR"
  sha256sum alioth-arch-gnome-rootfs.ext4.gz alioth-arch-esp-boot.tar.gz rootfs.uuid > SHA256SUMS.txt
)
ls -lh "$DIST_DIR"
