#!/bin/bash
# 为飞牛 fnOS（RK3568，内核 6.18.18-trim）生成一个最小 initrd，让 rootfs 能放在 NVMe 上。
#
# 原因：飞牛内核把 PCIe 3.0 PHY 驱动编成了模块（CONFIG_PHY_ROCKCHIP_SNPS_PCIE3=m），
# 镜像又没有 initrd。挂载 rootfs 之前加载不了这个模块，M.2 上的 NVMe 就出不来，
# 内核会一直停在 "Waiting for root device PARTUUID=..."。
#
# 这个 initrd 只包含飞牛 rootfs 里自带的 busybox、它依赖的 3 个库和 PHY 模块：
# 加载模块 → 等根分区出现 → 挂载 → switch_root 到 /sbin/init。
#
# 用法（在 WSL / Linux 里用 root 运行）：
#   sudo ./build-initrd.sh <飞牛镜像.img> <输出目录> [内核版本]
# 输出：<输出目录>/uInitrd（U-Boot legacy ramdisk 格式，内容是 gzip 压缩的 cpio）
set -euo pipefail

IMG=${1:?用法: $0 <飞牛镜像.img> <输出目录> [内核版本]}
OUT=${2:?用法: $0 <飞牛镜像.img> <输出目录> [内核版本]}
KVER=${3:-6.18.18-trim}

mkdir -p "$OUT"
MNT=$(mktemp -d)
W=$(mktemp -d)
LOOP=$(losetup -f --show -r -P "$IMG")
cleanup() { umount "$MNT" 2>/dev/null || true; losetup -d "$LOOP" 2>/dev/null || true; rm -rf "$W" "$MNT"; }
trap cleanup EXIT
mount -o ro "${LOOP}p2" "$MNT"
R=$MNT

MOD="$R/lib/modules/$KVER/kernel/drivers/phy/rockchip/phy-rockchip-snps-pcie3.ko"
[ -f "$MOD" ] || { echo "找不到 $MOD，内核版本对吗？" >&2; exit 1; }

mkdir -p "$W"/{bin,dev,proc,sys,root,lib/modules,lib/aarch64-linux-gnu}
cp "$R/bin/busybox" "$W/bin/busybox"
for l in ld-linux-aarch64.so.1 libc.so.6 libresolv.so.2; do
  cp -L "$R/lib/aarch64-linux-gnu/$l" "$W/lib/aarch64-linux-gnu/$l"
done
ln -s aarch64-linux-gnu/ld-linux-aarch64.so.1 "$W/lib/ld-linux-aarch64.so.1"
cp "$MOD" "$W/lib/modules/"
ln -s busybox "$W/bin/sh"

# init 最多等 30 秒根分区；busybox findfs 找不到 PARTUUID 时，5 秒后退回 /dev/nvme0n1p2。
cat > "$W/init" <<'INIT'
#!/bin/sh
export PATH=/bin
bb=/bin/busybox
$bb mount -t devtmpfs devtmpfs /dev 2>/dev/null
$bb mount -t proc proc /proc
$bb mount -t sysfs sysfs /sys
echo "[initrd] loading PCIe 3.0 PHY driver" > /dev/kmsg
$bb insmod /lib/modules/phy-rockchip-snps-pcie3.ko

root=""; rootflags="rw"
for a in $($bb cat /proc/cmdline); do
  case "$a" in
    root=*) root="${a#root=}" ;;
    ro) rootflags="ro" ;;
  esac
done

dev=""
i=0
while [ $i -lt 300 ]; do
  case "$root" in
    PARTUUID=*|UUID=*|LABEL=*) dev=$($bb findfs "$root" 2>/dev/null) ;;
    /dev/*) [ -b "$root" ] && dev="$root" ;;
  esac
  [ -z "$dev" ] && [ -b /dev/nvme0n1p2 ] && [ $i -ge 50 ] && dev=/dev/nvme0n1p2
  [ -n "$dev" ] && break
  $bb sleep 0.1
  i=$((i+1))
done

if [ -z "$dev" ]; then
  echo "[initrd] root device '$root' not found; dropping to shell" > /dev/kmsg
  exec $bb sh
fi
echo "[initrd] mounting $dev ($rootflags) as root" > /dev/kmsg
if ! $bb mount -o "$rootflags" "$dev" /root; then
  echo "[initrd] mount failed; dropping to shell" > /dev/kmsg
  exec $bb sh
fi
$bb umount /proc /sys
$bb mount --move /dev /root/dev 2>/dev/null || $bb umount /dev
exec $bb switch_root /root /sbin/init
INIT
chmod +x "$W/init"

(cd "$W" && find . | cpio -o -H newc --quiet | gzip -9n) > "$OUT/initrd.cpio.gz"

# 加上 U-Boot legacy 镜像头（相当于 mkimage -A arm64 -O linux -T ramdisk -C none）。
# 飞牛的 boot.scr 用 "booti <内核> <initrd地址> <fdt>" 启动，不带长度，
# 所以 initrd 必须带这个头，U-Boot 才知道它有多大。
python3 - "$OUT/initrd.cpio.gz" "$OUT/uInitrd" <<'PY'
import struct, sys, time, zlib
data = open(sys.argv[1], 'rb').read()
name = b'fnOS NVMe initrd'.ljust(32, b'\0')
def hdr(hcrc):
    return struct.pack('>IIIIIIIBBBB32s', 0x27051956, hcrc, int(time.time()), len(data), 0, 0,
                       zlib.crc32(data) & 0xffffffff, 5, 22, 3, 0, name)
h = hdr(0)
h = hdr(zlib.crc32(h) & 0xffffffff)
open(sys.argv[2], 'wb').write(h + data)
PY
rm -f "$OUT/initrd.cpio.gz"

ls -l "$OUT/uInitrd"
sha256sum "$OUT/uInitrd"
