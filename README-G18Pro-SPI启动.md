# BDY G18 Pro（RK3568）eMMC 损坏后改为 SPI 闪存 + M.2 硬盘启动

2026-11-24 · 编译产物在 `g18-spi-uboot/`

## 1. 背景与结论

**结论：** 把自己编译的 U-Boot 烧进一颗 1.8V 的 SPI NOR 闪存，再把飞牛系统整个写到 M.2 NVMe 硬盘上，板子就能绕过坏掉的 eMMC 启动。

- **问题**：路由器 BDY G18 Pro（RK3568）的 eMMC 坏了，原来的系统起不来。
- **为什么不能直接从硬盘启动**：RK3568 芯片里固化的启动代码（BootROM）只会从 SPI 闪存、eMMC 或 SD 卡加载引导程序，读不了 NVMe 和 SATA。
- **为什么不用 SD 卡**：这块板子大概率没有 SD 卡槽，它的设备树里 SD 控制器是关闭的。
- **为什么不能用镜像自带的 U-Boot**：飞牛和 iStoreOS 自带的 U-Boot 都用了别的板子的设备树，不会打开 M.2 插槽的 3.3V 供电。而且它们的第一阶段程序（SPL）里没有 SPI 闪存驱动，烧进 SPI 闪存也起不来。
- **做法**：基于主线 U-Boot v2025.10，按 g18-pro 的实际接线写了设备树，编译出 `u-boot-rockchip-spi.bin`。
- **状态**：已经编译完成并做过检查，**还没在真机上测试过**。

启动链：

```
BootROM（芯片内）
  └─ SPI 闪存 0x8000：idbloader = DDR 初始化 + SPL
       └─ SPI 闪存 0x60000：u-boot.itb = U-Boot + BL31(ATF) + 设备树
            └─ 打开 M.2 供电 → 扫描 NVMe → 读取 BOOT 分区里的 boot.scr
                 └─ 加载内核 + rk3568-bdy-g18-pro.dtb → 按 PARTUUID 挂载 rootfs
```

## 2. 镜像分析结果

两个镜像的系统部分都能原样放到 NVMe 上用，问题只出在它们自带的 U-Boot 上。

| 项目 | 飞牛 `fnos_Mainland-PE_arm_1.1.19_bdy-g18-pro_617.img` | iStoreOS `istoreos-...-bdy_g18-pro-squashfs-sysupgrade.img` |
| --- | --- | --- |
| 大小 | 3.4 GB | 338 MB |
| 分区表 | GPT：BOOT 285 MB（ext4）+ rootfs 3181 MB | MBR：boot 64 MB + rootfs 256 MB + 数据分区 |
| 自带 U-Boot | 2025.10-fnOS，设备树是 **NanoPi R5C** | 2024.10-OpenWrt，设备树是 **EasePi** |
| U-Boot 启动顺序 | usb mmc1 mmc0 nvme scsi … | mmc1 mmc0 nvme scsi usb … |
| 怎么找根分区 | `boot.scr` 取启动盘上分区的 PARTUUID，没有写死 eMMC | 同左 |
| 内核设备树 | `rk3568-bdy-g18-pro.dtb`（由 `fnEnv.txt` 指定） | — |
| 内核 NVMe 驱动 | 编进了内核（`CONFIG_BLK_DEV_NVME=y`） | 有 `nvme_pci` |

飞牛的 BOOT 分区里还残留着一份写有 `rk3568-nanopi-r5c.dtb` 的旧配置数据。实际生效的 `fnEnv.txt` 用的是 g18-pro 的设备树，不影响启动。

**自带 U-Boot 有两个问题：**

1. **找不到 NVMe 硬盘。** R5C 设备树里的 PCIe 3.0 配置与 g18-pro 不符：通道数和复位脚都不一样，也没有打开插槽 3.3V 供电的设置。
2. **不能从 SPI 闪存启动。** 两个镜像的 SPL 里都没有 SFC（SPI 闪存控制器）驱动，从 SPI 闪存启动后读不到后面的 U-Boot。

## 3. 板子硬件信息

以下信息来自飞牛镜像里的内核设备树 `rk3568-bdy-g18-pro.dtb`，型号名是 "BDY-G18 AX3000 Router"。

| 部件 | 控制器 / 引脚 | 说明 |
| --- | --- | --- |
| M.2 插槽 | PCIe 3.0 x2，`pcie@fe280000` | 复位脚 **GPIO4_C4**（高电平有效）；3.3V 供电使能 **GPIO0_D4**（高电平有效），上电后延时 5ms |
| PCIe 3.0 PHY 供电 | 固定稳压（0.9V / 1.8V），常开 | 不需要配置 PMIC |
| PCIe 2.0 x1 | `pcie@fe260000`，复位脚 GPIO3_C1 | 应该是接 Wi-Fi，启动用不到 |
| SPI 闪存 | SFC `spi@fe300000`，FSPI M0（GPIO1_C7、GPIO1_D0 ~ D4） | 设备树里声明了 `flash@0`，4 线读，25MHz |
| eMMC | `mmc@fe310000`，8bit，HS200 1.8V | 已损坏；引脚和 FSPI 不冲突 |
| SD 卡 | `mmc@fe2b0000` | **关闭**，板子大概率没有 SD 卡槽 |
| 串口 | UART2，1500000 波特率 | 调试必备 |
| PMIC | RK809，挂在 I2C0 上 | — |

**SPI 闪存的电压：** FSPI 引脚和 eMMC 用的是同一组 IO 供电（VCCIO2），eMMC 跑在 1.8V 的 HS200 模式，所以这组供电**大概率是 1.8V**。焊之前请用万用表量一下焊盘 VCC 脚确认。

## 4. 自制 U-Boot

### 4.1 改了什么

以主线 U-Boot v2025.10 的 `rock-3a-rk3568_defconfig` 为模板（它是现成的 RK3568 SPI 启动配置），新增三个文件，都放在 `g18-spi-uboot/source/`：

| 文件 | 放到 U-Boot 源码里的位置 | 内容 |
| --- | --- | --- |
| `rk3568-bdy-g18-pro.dts` | `dts/upstream/src/arm64/rockchip/` | g18-pro 精简设备树，包括 M.2 插槽（PCIe 3.0 x2 + 复位脚 + 3.3V 供电）、eMMC、SPI 闪存、串口 |
| `rk3568-bdy-g18-pro-u-boot.dtsi` | `arch/arm/dts/` | 让 SPL 也带上 SFC 和 SPI 闪存（`bootph-*`）；SPL 加载顺序为 SPI 闪存 → eMMC |
| `bdy-g18-pro-rk3568_defconfig` | `configs/` | 改设备树名；增加 Winbond、GigaDevice、XMC、ISSI、EON、Spansion、Zbit 的 SPI 闪存支持；加入 `sf` 命令；预启动时把启动顺序设为 `nvme scsi mmc0 usb` |

设备树里没有写 `data-lanes`，所以 PCIe 3.0 PHY 工作在普通 x2 模式。如果板子只接了 1 条通道，也能按 x1 正常建立连接。

### 4.2 编译环境

- WSL：Ubuntu-24.04，源码目录 `~/spiboot/u-boot`
- 交叉编译器：`aarch64-linux-gnu-gcc`
- 依赖包：

  ```
  sudo apt install -y swig python3-dev python3-pyelftools python3-libfdt libgnutls28-dev uuid-dev device-tree-compiler
  ```

- 瑞芯微固件（来自 [rockchip-linux/rkbin](https://github.com/rockchip-linux/rkbin)，`bin/rk35/` 目录），放在 `~/spiboot/rkbin/`：
  - `rk3568_ddr_1560MHz_v1.26.bin`（内存初始化）
  - `rk3568_bl31_v1.46.elf`（ATF）

### 4.3 编译步骤

```bash
git clone --depth 1 -b v2025.10 https://github.com/u-boot/u-boot.git
cd u-boot
cp <source>/rk3568-bdy-g18-pro.dts           dts/upstream/src/arm64/rockchip/
cp <source>/rk3568-bdy-g18-pro-u-boot.dtsi   arch/arm/dts/
cp <source>/bdy-g18-pro-rk3568_defconfig     configs/

export CROSS_COMPILE=aarch64-linux-gnu-
export ROCKCHIP_TPL=~/spiboot/rkbin/rk3568_ddr_1560MHz_v1.26.bin
export BL31=~/spiboot/rkbin/rk3568_bl31_v1.46.elf
make bdy-g18-pro-rk3568_defconfig
make -j8
```

编译时会提示缺少 OP-TEE（`tee-os`）。这是可选组件，启动 Linux 用不到，可以忽略。

### 4.4 输出文件（`g18-spi-uboot/`）

| 文件 | 大小 | 用途 |
| --- | --- | --- |
| `u-boot-rockchip-spi.bin` | 1.5 MB | **烧进 SPI 闪存**，从地址 0 开始整个写入 |
| `u-boot-rockchip.bin` | 9.1 MB | 写到 eMMC 或 SD 卡用的版本，从第 64 扇区开始写，备用 |
| `SHA256SUMS` | — | 校验值 |

SHA256：

```
8711f568aa578c640a9a7666ec193257c7caa9c1b361ed89db2b071aff944ba1  u-boot-rockchip-spi.bin
1a160c76bdfe31801dd8072dddc4a0ec7d2f2a3814a546a96ec9374917560184  u-boot-rockchip.bin
```

### 4.5 编译后检查过的项目

- SPL 已带上 SFC 驱动（`rockchip,sfc`）和 `jedec,spi-nor`。
- SPL 加载顺序：`same-as-spl` → SPI 闪存 → eMMC。
- U-Boot 设备树中的 M.2 插槽：`num-lanes = 2`，配置了 `reset-gpios` 和 `vpcie3v3-supply`，状态为 okay。
- 预启动命令（preboot）：`setenv boot_targets nvme scsi mmc0 usb`。
- SPI 镜像布局：0x0 ~ 0x7FFF 全是 0xFF，`RKNS` 引导头在 **0x8000**，U-Boot 主体在 **0x60000**，符合 RK3568 SPI 启动的规定。

## 5. 操作步骤

1. **准备芯片**：买 1.8V 的 128Mbit SPI NOR 闪存，比如 **W25Q128JW** 或 **GD25LQ128**。不要买 3.3V 的 W25Q128JV。焊之前先量焊盘 VCC 脚的电压确认。
2. **烧录 SPI 闪存**，两种方法选一种：
   - **焊之前用编程器写（推荐）**：用 CH341A 这类编程器把 `u-boot-rockchip-spi.bin` 直接写进芯片。1.8V 芯片**一定要加 1.8V 转接座**，否则会烧坏芯片。写完校验一遍再焊上去。
   - **焊好后在板子上写**：板子进 Maskrom 模式，用 USB 接电脑，然后运行：

     ```bash
     rkdeveloptool db rk356x_spl_loader_v1.xx.bin   # rkbin 里的烧写用 loader
     rkdeveloptool cs 9                              # 选择 SPI NOR 作为写入目标
     rkdeveloptool wl 0 u-boot-rockchip-spi.bin
     rkdeveloptool rd                                # 重启
     ```

3. **把系统写到硬盘**：用硬盘盒把 NVMe 硬盘接到电脑，用 Rufus 或 balenaEtcher 把飞牛镜像整个写进去。
4. **第一次启动**：先接好串口（1500000 波特率，8N1），再插上硬盘开机。正常的话日志会依次出现：
   1. `U-Boot SPL 2025.10 ...` 和 `Trying to boot from SPI`
   2. `U-Boot 2025.10 ...`
   3. 识别到 NVMe 硬盘，开始加载 `boot.scr`
   4. 内核启动，进入飞牛系统
5. **启动之后**：系统分区只占了 3G 多，硬盘剩下的空间在飞牛里新建存储空间或扩大分区来使用。

## 6. 故障排查与注意事项

| 现象 | 可能原因 | 怎么处理 |
| --- | --- | --- |
| 串口完全没有输出 | 芯片没焊好、电压不对，或者芯片里没写进东西 | 检查焊接和电压；进 Maskrom 模式重新写入 |
| 卡在 BootROM，不读 SPI 闪存 | 坏掉的 eMMC 里还残留着半好的引导程序，芯片先去读了 eMMC（读取顺序：SPI → eMMC → SD） | 理论上 SPI 排在最前面；如果还是不行，进 Maskrom 模式擦掉 eMMC 开头，或者拆掉 eMMC |
| SPL 报找不到 SPI 闪存 | 芯片的 ID 不在支持列表里，或者 4 线读不兼容 | 把串口日志里的 JEDEC ID 发出来，在 defconfig 里加上对应厂商，或者把 `spi-rx-bus-width` 改成 1 |
| U-Boot 找不到 NVMe | PCIe 没建立连接，或者插槽供电没打开 | 在 U-Boot 命令行里运行 `pci enum; pci; nvme scan; nvme info` 看结果，把日志发出来以便调整设备树 |
| 内核启动了但挂不上 rootfs | 根分区的 PARTUUID 不对 | 确认硬盘是用整个镜像写进去的，没有手动重新分区 |

**注意事项：**

- **随时可以恢复**：RK3568 的 Maskrom 模式是芯片自带的，SPI 闪存写坏了也能进 Maskrom 重新写，板子不会变砖。
- **开机时别插 U 盘**：这个 U-Boot 的启动顺序是 NVMe → SATA → eMMC → USB，正常不会受 U 盘影响。但如果 NVMe 没识别到，会落到 U 盘启动。
- **源码要保留**：`g18-spi-uboot/source/` 里的三个文件就是全部改动。以后升级 U-Boot，换个源码版本照着重新编译就行。
