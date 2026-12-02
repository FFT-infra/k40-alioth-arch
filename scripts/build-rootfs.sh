#!/usr/bin/env bash
set -euo pipefail

KERNEL_DIR="${1:?kernel-out dir required}"
DIST_DIR="${2:?dist dir required}"

LINUX_PART_UUID="${LINUX_PART_UUID:-293363df-4eb1-4a0d-980a-610f9a6d8dfa}"
TARGET_USER="${TARGET_USER:-k40}"
TARGET_PASS="${TARGET_PASS:-k40}"
KVER="$(cat "$KERNEL_DIR/kernel.release")"

WORK="/tmp/alioth-work"
ROOTFS="$WORK/rootfs"
ESP="$WORK/esp"

rm -rf "$WORK" "$DIST_DIR"
mkdir -p "$ROOTFS" "$ESP/EFI/BOOT" "$ESP/dtbs" "$DIST_DIR"

PKGS=(
  systemd
  systemd-sysv
  systemd-resolved
  udev
  dbus
  dbus-user-session
  sudo
  locales
  tzdata
  kmod
  initramfs-tools
  dosfstools
  e2fsprogs
  grub-efi-arm64-bin
  openssh-server
  network-manager
  wpasupplicant
  bluez
  rmtfs
  protection-domain-mapper
  tqftpserv
  qrtr-tools
  linux-firmware
  wireless-regdb
  curl
  wget
  ca-certificates
  git
  tar
  gzip
  xz-utils
  zstd
  unzip
  python3
  build-essential
  libstdc++6
  libatomic1
  nano
  vim
  htop
  tmux
  iproute2
  iputils-ping
  usbutils
  pciutils
  i2c-tools
  libdrm-tests
  gnome-core
  gdm3
  network-manager-gnome
  gnome-terminal
  gnome-control-center
  gnome-text-editor
  gnome-system-monitor
  nautilus
  xwayland
  mesa-vulkan-drivers
  vulkan-tools
  libgl1-mesa-dri
  libegl-mesa0
  mesa-utils
  pipewire-pulse
  wireplumber
  alsa-utils
  alsa-ucm-conf
  fonts-noto-cjk
  fonts-noto-color-emoji
)

IFS=','
PKG_LIST="${PKGS[*]}"
unset IFS

mmdebstrap \
  --arch=arm64 \
  --variant=minbase \
  --components="main,universe,restricted,multiverse" \
  --include="$PKG_LIST" \
  noble "$ROOTFS" http://ports.ubuntu.com/ubuntu-ports

# Copy kernel, DTB, and modules
mkdir -p "$ROOTFS/boot/dtbs/$KVER" "$ROOTFS/boot/efi" "$ROOTFS/lib/modules"
cp "$KERNEL_DIR/Image" "$ROOTFS/boot/vmlinuz-$KVER"
cp "$KERNEL_DIR/sm8250-xiaomi-alioth.dtb" "$ROOTFS/boot/dtbs/$KVER/sm8250-xiaomi-alioth.dtb"
cp -a "$KERNEL_DIR/modules/lib/modules/." "$ROOTFS/lib/modules/"

# Configure hostname, hosts, fstab, apt sources, locale, SSH, user, and initramfs
echo "k40-linux" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<'EOF'
127.0.0.1 localhost
127.0.1.1 k40-linux
::1 localhost ip6-localhost ip6-loopback
EOF

cat > "$ROOTFS/etc/fstab" <<EOF
UUID=${LINUX_PART_UUID}  /          ext4  defaults,noatime,errors=remount-ro  0  1
LABEL=ESP                /boot/efi  vfat  umask=0077,iocharset=utf8           0  2
EOF

cat > "$ROOTFS/etc/apt/sources.list" <<'EOF'
deb http://ports.ubuntu.com/ubuntu-ports noble main universe restricted multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-updates main universe restricted multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-security main universe restricted multiverse
EOF

mkdir -p "$ROOTFS/etc/ssh/sshd_config.d" "$ROOTFS/usr/local/sbin" "$ROOTFS/etc/systemd/system" "$ROOTFS/etc/NetworkManager/conf.d"
cat > "$ROOTFS/etc/ssh/sshd_config.d/99-k40.conf" <<'EOF'
PasswordAuthentication yes
PubkeyAuthentication yes
AllowTcpForwarding yes
EOF

cat > "$ROOTFS/etc/NetworkManager/conf.d/90-usb0-unmanaged.conf" <<'EOF'
[keyfile]
unmanaged-devices=interface-name:usb0
EOF

cat > "$ROOTFS/usr/local/sbin/k40-usb-gadget.sh" <<'EOF'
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
ln -sf "$G/functions/ncm.usb0" "$G/configs/c.1/"
UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1 || true)
if [ -n "$UDC" ]; then
  echo "$UDC" > "$G/UDC" || true
  sleep 1
  ip link set usb0 up 2>/dev/null || true
  ip addr replace 172.16.42.1/24 dev usb0 2>/dev/null || true
fi
EOF
chmod +x "$ROOTFS/usr/local/sbin/k40-usb-gadget.sh"

cat > "$ROOTFS/etc/systemd/system/k40-usb-gadget.service" <<'EOF'
[Unit]
Description=Redmi K40 USB NCM Failsafe Network Gadget (172.16.42.1)
After=systemd-modules-load.service network-pre.target
Before=ssh.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/k40-usb-gadget.sh

[Install]
WantedBy=multi-user.target
EOF

# Bind mounts for chroot initramfs & user setup
mount --bind /dev "$ROOTFS/dev"
mount --bind /dev/pts "$ROOTFS/dev/pts"
mount -t proc proc "$ROOTFS/proc"
mount -t sysfs sysfs "$ROOTFS/sys"
trap 'umount -lf "$ROOTFS/dev/pts" "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" 2>/dev/null || true' EXIT

chroot "$ROOTFS" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive \
  KVER="$KVER" TARGET_USER="$TARGET_USER" TARGET_PASS="$TARGET_PASS" \
  /bin/bash -eux <<'CHROOT'
locale-gen en_US.UTF-8 zh_CN.UTF-8
update-locale LANG=zh_CN.UTF-8

ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
echo "Asia/Shanghai" > /etc/timezone

if ! id -u "$TARGET_USER" >/dev/null 2>&1; then
  useradd -m -s /bin/bash -G sudo,adm,video,audio,render,netdev,plugdev,input "$TARGET_USER"
fi
echo "${TARGET_USER}:${TARGET_PASS}" | chpasswd
echo "${TARGET_USER} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/90-${TARGET_USER}"
chmod 440 "/etc/sudoers.d/90-${TARGET_USER}"

for svc in ssh ssh.socket NetworkManager systemd-resolved gdm3 qrtr-ns pd-mapper tqftpserv rmtfs k40-usb-gadget; do
  systemctl enable "$svc" 2>/dev/null || true
done
ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

# Clean broken build/source symlinks/dirs from unpacked modules artifact before depmod
rm -rf "/lib/modules/$KVER/build" "/lib/modules/$KVER/source"
mkdir -p /etc/initramfs-tools/conf.d
echo "COMPRESS=gzip" > /etc/initramfs-tools/conf.d/99-compress.conf

# Include essential storage/display modules in initramfs (skip silently if built-in)
cat >> /etc/initramfs-tools/modules <<'MODS'
ufs_qcom
phy_qcom_qmp_ufs
panel_samsung_ams667xx01
msm
simpledrm
MODS

depmod -a "$KVER"
update-initramfs -c -k "$KVER"
CHROOT

umount -lf "$ROOTFS/dev/pts" "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys"
trap - EXIT

# Clean apt caches and strip non-Qualcomm vendor firmware to keep rootfs compact
rm -rf "$ROOTFS/var/lib/apt/lists/"* "$ROOTFS/var/cache/apt/archives/"*.deb
FW_DIR="$ROOTFS/usr/lib/firmware"
[ -d "$FW_DIR" ] || FW_DIR="$ROOTFS/lib/firmware"
find "$FW_DIR" -mindepth 1 -maxdepth 1 -type d \
  ! -name 'qcom' ! -name 'ath11k' ! -name 'qca' ! -name 'ath*' \
  -exec rm -rf {} + 2>/dev/null || true

# Build standalone GRUB ARM64 EFI binary + ESP payload
cp "$KERNEL_DIR/Image" "$ESP/vmlinuz-alioth"
cp "$ROOTFS/boot/initrd.img-$KVER" "$ESP/initrd-alioth.img"
cp "$KERNEL_DIR/sm8250-xiaomi-alioth.dtb" "$ESP/dtbs/sm8250-xiaomi-alioth.dtb"

mkdir -p "$ESP/boot/grub"
cat > "$ESP/boot/grub/grub.cfg" <<EOF
search --no-floppy --set=root --label ESP
if [ "\$root" = "memdisk" ]; then
    search --no-floppy --set=root --file /vmlinuz-alioth
fi
set timeout=3
set default=0

menuentry "Ubuntu 24.04 GNOME (Redmi K40 / alioth ${KVER})" {
    linux /vmlinuz-alioth root=UUID=${LINUX_PART_UUID} rw rootwait console=tty0 loglevel=4
    initrd /initrd-alioth.img
    devicetree /dtbs/sm8250-xiaomi-alioth.dtb
}

menuentry "Ubuntu 24.04 GNOME (Fallback Clocks / Verbose)" {
    linux /vmlinuz-alioth root=UUID=${LINUX_PART_UUID} rw rootwait console=tty0 pd_ignore_unused clk_ignore_unused earlycon=efifb loglevel=7
    initrd /initrd-alioth.img
    devicetree /dtbs/sm8250-xiaomi-alioth.dtb
}
EOF

grub-mkstandalone \
  -O arm64-efi \
  -o "$ESP/EFI/BOOT/BOOTAA64.EFI" \
  --modules="part_gpt fat ext2 linux fdt gzio normal configfile search search_label search_fs_file echo test efi_gop all_video" \
  "boot/grub/grub.cfg=$ESP/boot/grub/grub.cfg"

# Package outputs: compressed ext4 rootfs image (compatible with TWRP pigz + e2fsck + resize2fs) & ESP tar.gz
ROOTFS_MB=$(du -sm "$ROOTFS" | awk '{print int($1 * 1.25) + 512}')
EXT4_IMG="$WORK/alioth-ubuntu2404-gnome-rootfs.ext4"
truncate -s "${ROOTFS_MB}M" "$EXT4_IMG"
mke2fs -t ext4 -b 4096 -U "$LINUX_PART_UUID" -L linux -d "$ROOTFS" -F "$EXT4_IMG"
rm -rf "$ROOTFS"
e2fsck -fy "$EXT4_IMG" || true
resize2fs -M "$EXT4_IMG"
e2fsck -fy "$EXT4_IMG"
pigz -6 -c "$EXT4_IMG" > "$DIST_DIR/alioth-ubuntu2404-gnome-rootfs.ext4.gz"
rm -f "$EXT4_IMG"

tar -C "$ESP" -czf "$DIST_DIR/alioth-esp-boot.tar.gz" .

(
  cd "$DIST_DIR"
  sha256sum alioth-ubuntu2404-gnome-rootfs.ext4.gz alioth-esp-boot.tar.gz > SHA256SUMS.txt
)
ls -lh "$DIST_DIR"
