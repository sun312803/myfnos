#!/bin/bash
# 复制一份飞牛镜像，改成能从 NVMe 启动的版本：
#   - 把 uInitrd 放进 BOOT 分区（第 1 分区）
#   - 在 fnEnv.txt 里加上 initrdfile=uInitrd（飞牛的 boot.scr 支持这个参数）
# 原镜像不会被修改。
#
# 用法（在 WSL / Linux 里用 root 运行）：
#   sudo ./make-nvme-img.sh <原镜像.img> <新镜像.img> <uInitrd>
# 然后用 Rufus（DD 镜像模式）把新镜像写进 NVMe。
set -euo pipefail

SRC=${1:?用法: $0 <原镜像.img> <新镜像.img> <uInitrd>}
DST=${2:?用法: $0 <原镜像.img> <新镜像.img> <uInitrd>}
INITRD=${3:?用法: $0 <原镜像.img> <新镜像.img> <uInitrd>}

[ "$(realpath "$SRC")" != "$(realpath -m "$DST")" ] || { echo "新镜像不能和原镜像是同一个文件" >&2; exit 1; }

echo "复制镜像..."
cp "$SRC" "$DST"
MNT=$(mktemp -d)
LOOP=$(losetup -f --show -P "$DST")
cleanup() { umount "$MNT" 2>/dev/null || true; losetup -d "$LOOP" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; }
trap cleanup EXIT
mount "${LOOP}p1" "$MNT"

cp "$INITRD" "$MNT/uInitrd"
grep -q '^initrdfile=' "$MNT/fnEnv.txt" || echo 'initrdfile=uInitrd' >> "$MNT/fnEnv.txt"
echo "--- fnEnv.txt"
cat "$MNT/fnEnv.txt"
sync

ls -l "$DST"
sha256sum "$DST"
