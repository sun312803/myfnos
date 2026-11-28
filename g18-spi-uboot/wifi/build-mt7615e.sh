#!/bin/bash
# 在飞牛 fnOS 上编译并安装 MT7615E 无线网卡驱动（mt76）。
#
# 原因：G18 Pro 的 PCIe 2.0 口上接着一张 MediaTek MT7615E（14c3:7615），
# 飞牛内核里有 cfg80211 / mac80211 和 MT7615 固件，但编译时关掉了 CONFIG_MT7615E，
# 所以网卡识别得到，却没有驱动、没有 wlan 网卡。
#
# 做法：下载同版本的内核源码，只取 drivers/net/wireless/mediatek/mt76，
# 用飞牛自带的 linux-headers 和 gcc 12 在板子上编译成外部模块，
# 装到 /lib/modules/<内核版本>/updates/mt76/，开机自动加载。
#
# 用法（在飞牛上用 root 运行，需要能上网）：
#   sudo ./build-mt7615e.sh [linux-x.y.z.tar.xz]
# 不给源码包时会从 cdn.kernel.org 下载（约 150MB）。
# 飞牛升级内核后，重新运行一次即可。
set -euo pipefail

K=$(uname -r)                     # 例如 6.18.18-trim
V=${K%%-*}                        # 6.18.18
B=/vol1/@wifi-build               # 放在数据盘，根分区只有 3GB 多
KB=/lib/modules/$K/build
[ -d "$KB" ] || { echo "缺少 $KB，先装 linux-headers-$K" >&2; exit 1; }

mkdir -p "$B"; cd "$B"
S=$B/linux-$V/drivers/net/wireless/mediatek/mt76
if [ ! -f "$S/mt7615/pci.c" ]; then
  echo "取 mt76 源码（linux-$V）..."
  if [ -n "${1:-}" ]; then cat "$1"; else curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v${V%%.*}.x/linux-$V.tar.xz"; fi \
    | xz -dc | tar x --wildcards "linux-$V/drivers/net/wireless/mediatek/mt76/*"
fi

# 外部模块编译时 autoconf.h 里没有这几个选项，Makefile 和 C 代码都要告诉它。
CFG="CONFIG_MT76_CORE=m CONFIG_MT76_CONNAC_LIB=m CONFIG_MT7615_COMMON=m CONFIG_MT7615E=m"
DEF="-DCONFIG_MT76_CORE_MODULE=1 -DCONFIG_MT76_CONNAC_LIB_MODULE=1 -DCONFIG_MT7615_COMMON_MODULE=1 -DCONFIG_MT7615E_MODULE=1"
echo "编译..."
make -C "$KB" M="$S" $CFG KCFLAGS="$DEF" -j"$(nproc)" modules

T=/lib/modules/$K/updates/mt76
mkdir -p "$T"
for f in "$S/mt76.ko" "$S/mt76-connac-lib.ko" "$S/mt7615/mt7615-common.ko" "$S/mt7615/mt7615e.ko"; do
  strip --strip-debug -o "$T/$(basename "$f")" "$f"     # 去掉调试信息，从 19MB 缩到 400KB
done
depmod -a "$K" || true            # 飞牛上会报 "fstatat(5, alternatives)"，不影响结果
grep -q 'updates/mt76/mt7615e.ko' "/lib/modules/$K/modules.dep" || { echo "depmod 没登记上模块" >&2; exit 1; }

# 连接 WiFi 需要 wpa_supplicant；iw 用来查看和设置网卡。
dpkg -s wpasupplicant iw >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends wpasupplicant iw

modprobe mt7615e
systemctl restart NetworkManager
sleep 5
ip -br link | grep -E '^wl' || { echo "没有出现无线网卡，看 dmesg | grep mt7615" >&2; exit 1; }
echo "完成。连接 WiFi：nmcli dev wifi connect <SSID> password '<密码>'"
