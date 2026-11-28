# myfnos

BDY G18 Pro（RK3568）路由器 eMMC 损坏后，改为从 SPI 闪存加载 U-Boot、从 M.2 NVMe 硬盘启动飞牛系统。

- 完整说明：[README-G18Pro-SPI启动.md](README-G18Pro-SPI启动.md)
- 编译好的 U-Boot 和源码改动：[g18-spi-uboot/](g18-spi-uboot/)
- 飞牛从 NVMe 启动所需的 initrd 和脚本：[g18-spi-uboot/initrd/](g18-spi-uboot/initrd/)
- 板载 MT7615E 无线网卡的驱动编译脚本：[g18-spi-uboot/wifi/](g18-spi-uboot/wifi/)

> 2026-11-28 已在真机上验证：SPI 启动 U-Boot → NVMe → 飞牛 1.1.31 正常进入系统。
