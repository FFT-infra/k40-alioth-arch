# Redmi K40 (`alioth`) Ubuntu 24.04 GNOME — GitHub Actions CI 构建工程

本目录用于通过 GitHub Actions 云端自动构建：
1. **主线 Linux 内核**：`mainlining/linux`（`nikroks/alioth` 分支，Linux 6.15.1），产出 `Image`、`sm8250-xiaomi-alioth.dtb` 与内核模块；
2. **Ubuntu 24.04 LTS (`noble`) ARM64 桌面 Rootfs + ESP 引导包**：
   - 纯 `.deb` 安装 **GNOME 46 (Wayland)** + **Mesa/Turnip GPU 硬件加速** + **PipeWire 音频** + **中文字体**；
   - 预装并启用 **OpenSSH Server**、**NetworkManager**、`rmtfs`、`protection-domain-mapper`、`tqftpserv`、`qrtr-tools`、USB NCM 保底网卡（`172.16.42.1/24`）及高通开源固件（`linux-firmware` 精简保留 `qcom`/`ath11k`/`qca`）；
   - 自动打包带 `devicetree` 加载的独立 `BOOTAA64.EFI`（GRUB ARM64，双菜单含安全调试回退项）与 `initrd-alioth.img`，并将 Rootfs 打包为 `alioth-ubuntu2404-gnome-rootfs.ext4.gz`（保留完整 `xattrs`/权限，TWRP 原生 `pigz` + `resize2fs` 直刷）。

## 默认对应本机分区参数
- `linux` (`sda37`) UUID：`293363df-4eb1-4a0d-980a-610f9a6d8dfa`
- `esp` (`sda36`) 卷标：`ESP`
- 默认登录账户：`k40` / 密码 `k40`（`sudo` 免密，SSH 已放行密码与密钥登录）

## 触发方式
将本目录推送到你的 GitHub 仓库后，在 Actions 页面手动触发 `Build Redmi K40 (alioth) Ubuntu 24.04 GNOME`（或用 `gh workflow run build-alioth-linux.yml`），构建完成后下载 Artifact `alioth-ubuntu2404-gnome` 即可写入 `sda36` / `sda37`（并随后从本地 `V14.0.5.0.TKHCNXM` 提取高通专有固件补入 `/lib/firmware/qcom/sm8250/xiaomi/alioth/`）。
