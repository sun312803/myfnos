# BDY G18 Pro（RK3568）eMMC 损坏后改为 SPI 闪存 + M.2 硬盘启动

2026-11-24 编译 · 2026-11-28 真机验证通过 · 编译产物在 `g18-spi-uboot/`

## 1. 背景与结论

**结论：** 把自己编译的 U-Boot 烧进板载的 SPI NOR 闪存，再把加了 initrd 的飞牛镜像写到 M.2 NVMe 硬盘上，板子就能绕过坏掉的 eMMC 启动。**2026-11-28 已在真机上从 NVMe 启动进入飞牛系统。**

- **问题**：路由器 BDY G18 Pro（RK3568）的 eMMC 坏了，原来的系统起不来。
- **为什么不能直接从硬盘启动**：RK3568 芯片里固化的启动代码（BootROM）只会从 SPI 闪存、eMMC 或 SD 卡加载引导程序，读不了 NVMe 和 SATA。
- **为什么不用 SD 卡**：这块板子大概率没有 SD 卡槽，它的设备树里 SD 控制器是关闭的。
- **为什么不能用镜像自带的 U-Boot**：飞牛和 iStoreOS 自带的 U-Boot 都用了别的板子的设备树，不会打开 M.2 插槽的 3.3V 供电。而且它们的第一阶段程序（SPL）里没有 SPI 闪存驱动，烧进 SPI 闪存也起不来。
- **做法**：基于主线 U-Boot v2025.10，按 g18-pro 的实际接线写了设备树，编译出 `u-boot-rockchip-spi.bin`。
- **飞牛镜像也要改**：飞牛内核把 PCIe 3.0 的 PHY 驱动编成了模块，又没有 initrd，所以 rootfs 放在 NVMe 上时内核找不到硬盘。需要在 BOOT 分区里加一个 initrd，详见第 6 节。
- **状态**：已在真机上验证通过。SPI 启动、识别 NVMe、启动内核、进入飞牛系统都正常。

启动链：

```
BootROM（芯片内）
  └─ SPI 闪存 0x8000：idbloader = DDR 初始化 + SPL
       └─ SPI 闪存 0x60000：u-boot.itb = U-Boot + BL31(ATF) + 设备树
            └─ 打开 M.2 供电 → 扫描 NVMe → 读取 BOOT 分区里的 boot.scr
                 └─ 加载内核 + uInitrd + rk3568-bdy-g18-pro.dtb
                      └─ initrd 加载 PCIe 3.0 PHY 模块 → 按 PARTUUID 挂载 NVMe 上的 rootfs → 飞牛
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
| 内核 PCIe 3.0 PHY 驱动 | **编成了模块**（`CONFIG_PHY_ROCKCHIP_SNPS_PCIE3=m`），镜像里没有 initrd | — |

飞牛的 BOOT 分区里还残留着一份写有 `rk3568-nanopi-r5c.dtb` 的旧配置数据。实际生效的 `fnEnv.txt` 用的是 g18-pro 的设备树，不影响启动。

**自带 U-Boot 有两个问题：**

1. **找不到 NVMe 硬盘。** R5C 设备树里的 PCIe 3.0 配置与 g18-pro 不符：通道数和复位脚都不一样，也没有打开插槽 3.3V 供电的设置。
2. **不能从 SPI 闪存启动。** 两个镜像的 SPL 里都没有 SFC（SPI 闪存控制器）驱动，从 SPI 闪存启动后读不到后面的 U-Boot。

**飞牛内核还有一个问题：** PCIe 3.0 PHY 驱动是模块，要等 rootfs 挂载后才能加载。原来系统装在 eMMC 上，不受影响；rootfs 放到 NVMe 上，就成了“先有鸡还是先有蛋”的问题。第 6 节用一个最小 initrd 解决。

后来用的是飞牛 **1.1.31** 版（`fnos_Mainland-PE_arm_1.1.31_bdy-g18-pro_1353.img`），分区和启动方式与 1.1.19 相同，内核是 `6.18.18-trim`。它的 BOOT 分区里同时带有 `bdy-g18-pro`、`bdy-g15-plus`、`nsy-g16-plus`、`nsy-g68-plus` 几个型号的 dtb。不同型号镜像之间只有 `fnEnv.txt` 里的 `fdtfile` 不同。

## 3. 板子硬件信息

以下信息来自飞牛镜像里的内核设备树 `rk3568-bdy-g18-pro.dtb`，型号名是 "BDY-G18 AX3000 Router"。

| 部件 | 控制器 / 引脚 | 说明 |
| --- | --- | --- |
| M.2 插槽 | PCIe 3.0 x2，`pcie@fe280000` | 复位脚 **GPIO4_C4**（高电平有效）；3.3V 供电使能 **GPIO0_D4**（高电平有效），上电后延时 5ms |
| PCIe 3.0 PHY 供电 | 固定稳压（0.9V / 1.8V），常开 | 不需要配置 PMIC |
| PCIe 2.0 x1 | `pcie@fe260000`，复位脚 GPIO3_C1 | 接的是 **MT7615E** 无线网卡（实测），启动用不到，驱动见第 7 节 |
| SPI 闪存 | SFC `spi@fe300000`，FSPI M0（GPIO1_C7、GPIO1_D0 ~ D4） | 设备树里声明了 `flash@0`，4 线读，25MHz。**板子出厂就焊着**，见下文 |
| eMMC | `mmc@fe310000`，8bit，HS200 1.8V | 已损坏；引脚和 FSPI 不冲突 |
| SD 卡 | `mmc@fe2b0000` | **关闭**，板子大概率没有 SD 卡槽 |
| 串口 | UART2，1500000 波特率 | 调试必备 |
| PMIC | RK809，挂在 I2C0 上 | 实测内核报 `rk8xx-i2c 0-0020: ... -6`（地址 0x20 无应答），但不影响启动 |
| 内存 | DDR4 **8 GB** | 串口日志：`DDR4 ... Size=8192MB` |

**实测确认的信息（2026-11-28）：**

- **SPI 闪存是原装的**：板子出厂就焊着一颗 **W25Q128JV**（印字 `25Q128JVEQ`，WSON-8 8×6mm，**3.3V**，JEDEC ID `EF 40 18`），里面有厂家的程序。所以 SPI 这组供电是 3.3V，之前“大概率是 1.8V”的推测是错的，**不需要另外买芯片、焊芯片**。
- **M.2 硬盘**：U-Boot 在 PCIe 3.0 上识别到 `8086:0975`（Intel），容量 476.9 GB。设备树按 x2 配置，能正常建立连接。
- **和 NSY-G68-Plus 的区别**：两者外观、型号名（都叫 “AX3000 Router”）很像，但 G18 Pro 是 **8 GB** 内存，G68-Plus 是 4 GB，PCIe 的接法也不一样。按内存大小区分最可靠。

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
| `initrd/uInitrd` | 1.3 MB | 飞牛从 NVMe 启动用的 initrd，**已实测启动成功**，见第 6 节 |
| `initrd/build-initrd.sh` | — | 从飞牛镜像生成 `uInitrd` |
| `initrd/make-nvme-img.sh` | — | 复制飞牛镜像，放入 `uInitrd` 并修改 `fnEnv.txt` |
| `SHA256SUMS` | — | 校验值 |

SHA256：

```
8711f568aa578c640a9a7666ec193257c7caa9c1b361ed89db2b071aff944ba1  u-boot-rockchip-spi.bin
1a160c76bdfe31801dd8072dddc4a0ec7d2f2a3814a546a96ec9374917560184  u-boot-rockchip.bin
65de247c41a8f9cfa12db340ca1f4f50d903fece05f1ac3bcfc718180befc69f  initrd/uInitrd
```

在 Windows 上检出时，如果 `SHA256SUMS` 被转成了 CRLF 换行，`sha256sum -c` 会报 FAILED，可以改用 `tr -d '\r' < SHA256SUMS | sha256sum -c -`。仓库里的 `.gitattributes` 已经固定它用 LF 换行。

### 4.5 编译后检查过的项目

- SPL 已带上 SFC 驱动（`rockchip,sfc`）和 `jedec,spi-nor`。
- SPL 加载顺序：`same-as-spl` → SPI 闪存 → eMMC。
- U-Boot 设备树中的 M.2 插槽：`num-lanes = 2`，配置了 `reset-gpios` 和 `vpcie3v3-supply`，状态为 okay。
- 预启动命令（preboot）：`setenv boot_targets nvme scsi mmc0 usb`。
- SPI 镜像布局：0x0 ~ 0x7FFF 全是 0xFF，`RKNS` 引导头在 **0x8000**，U-Boot 主体在 **0x60000**，符合 RK3568 SPI 启动的规定。

## 5. 烧录 SPI 闪存（实测流程）

板子上原装的 SPI 闪存可以直接用，不用拆焊。用 Windows 上的瑞芯微开发工具（RKDevTool），通过 USB 线刷。

### 5.1 准备工具

| 工具 | 来源 | 说明 |
| --- | --- | --- |
| `DriverAssitant_v5.0` | Radxa 镜像站 `dl.radxa.com/tools/windows/` | 瑞芯微 USB 驱动，以管理员身份运行 `DriverInstall.exe` |
| `RKDevTool_Release_v2.96` | 同上 | 线刷工具。瑞芯微原来的 GitHub 仓库 `rockchip-linux/tools` 已经下线 |
| `rk356x_loader_v1.26.114.bin` | 用 rkbin 生成 | 线刷用的 loader，生成方法见下 |

loader 要从 [rkbin](https://github.com/rockchip-linux/rkbin) 生成，需要 `bin/rk35/` 下的 `rk3568_ddr_1560MHz_v1.26.bin`、`rk356x_usbplug_v1.17.bin`、`rk356x_spl_v1.14.bin`，再加上 `RKBOOT/RK3568MINIALL.ini` 和 `tools/boot_merger`。保持原来的目录结构，在 WSL 里运行：

```bash
cd rkbin
./tools/boot_merger RKBOOT/RK3568MINIALL.ini     # 生成 rk356x_loader_v1.26.114.bin
```

### 5.2 进入 Maskrom

原装 SPI 闪存里有厂家的程序，板子会正常启动，**不会自动进 Maskrom**。进入方法如下：

1. 板子断电，用 USB 线接电脑（要插 OTG 口），打开 RKDevTool。
2. 用镊子把 SPI 芯片的 **1 脚（/CS）和 8 脚（VCC）短接**，让芯片读不到 SPI。也可以把 6 脚（CLK）短接到 4 脚（GND）。
3. 保持短接的同时接通 12V。RKDevTool 底部显示“发现一个MASKROM设备”后，松开镊子。

W25Q128JV（WSON-8，从正面看，圆点所在的角是 1 脚）：

```
   /CS  1 ┤ ●             ├ 8  VCC (3.3V)
   DO   2 ┤  25Q128JVEQ   ├ 7  /HOLD
   /WP  3 ┤               ├ 6  CLK
   GND  4 ┤               ├ 5  DI
```

**千万别把 8 脚（VCC）和 4 脚（GND）短在一起**，那样会把电源直接短路。芯片底部中间的散热焊盘也不要碰。

如果之前在 WSL 里用过 `usbipd bind`，这个绑定是持久保存的，板子会被 usbipd 抢走，RKDevTool 就看不到它。要先用管理员身份运行 `usbipd unbind --guid <GUID>` 解除。

### 5.3 写入

全部在 RKDevTool 里操作：

1. **“高级功能”页**：“Boot”选 `rk356x_loader_v1.26.114.bin`，点“下载”。
2. 在右边列表选“**5. SPINOR**”，点“**切换存储**”，会弹出“切换存储成功”。如果失败，多半是 loader 没在运行，先重做第 1 步。
3. （建议）点“读取FlashID”确认芯片。之后可以用“导出镜像”备份原装程序：起始扇区 `0`，扇区数 `32768`（16MB）。
4. **“下载镜像”页**：**只勾第 2 行**，存储选 SPINOR，地址 `0x00000000`，文件选 `u-boot-rockchip-spi.bin`。**勾上“强制按地址写”**，然后点“执行”。

**第 1 行 Loader 不要勾。** 勾上它，工具会去往默认存储（已经坏掉的 eMMC）写 IDB，结果报“准备IDB失败”。

## 6. 飞牛从 NVMe 启动：加 initrd

### 6.1 问题

直接把飞牛原版镜像写进 NVMe，U-Boot 能正常加载内核，但内核会一直停在：

```
Waiting for root device PARTUUID=...
3c0800000.pcie: deferred probe pending: missing PHY
```

原因是飞牛内核的 `CONFIG_PHY_ROCKCHIP_SNPS_PCIE3=m`：PCIe 3.0 PHY 驱动在 rootfs 里，rootfs 又在 PCIe 3.0 上的 NVMe 里。镜像本身没有 initrd，所以永远挂载不了。

飞牛的 `fnEnv.txt` 默认设了 `verbosity=1`，内核参数里是 `loglevel=1`，所以卡住的时候串口上什么都看不到。排查时可以在 U-Boot 命令行里临时加参数：`setenv extraboardargs "earlycon=uart8250,mmio32,0xfe660000 ignore_loglevel"`，再运行 `bootflow boot`。

### 6.2 解决：带 initrd 的镜像

`g18-spi-uboot/initrd/` 下的两个脚本，都要在 WSL 里用 root 运行：

```bash
cd g18-spi-uboot/initrd
# 1. 生成 uInitrd：只取飞牛 rootfs 里自带的 busybox、3 个库和 PHY 模块
sudo ./build-initrd.sh <飞牛镜像.img> <输出目录>
# 2. 复制一份镜像，放入 uInitrd，并在 fnEnv.txt 里加 initrdfile=uInitrd
sudo ./make-nvme-img.sh <飞牛镜像.img> <新镜像.img> <输出目录>/uInitrd
```

飞牛的 `boot.scr` 本来就支持 `initrdfile` 参数，只是默认没设。所以除了 BOOT 分区里多一个文件、`fnEnv.txt` 多一行，镜像的其他部分完全不变。

`initrd/uInitrd` 是在 1.1.31 版上实测启动成功的那份。飞牛内核版本没变时，可以直接用它，不用重新生成。

### 6.3 写进 NVMe 并启动

1. 用硬盘盒把 NVMe 接到电脑，用 **Rufus** 写入新镜像：勾选“显示 USB 外置硬盘”，选好硬盘盒，写入方式选“**DD 镜像模式**”。
   - balenaEtcher 打开这个镜像时报 `h.requestMetadata is not a function`，原版 `.img` 用它能写，所以这是 Etcher 自身的问题，换 Rufus 就行。
   - 写完后 Windows 可能会提示格式化磁盘，**点取消**。
2. NVMe 装回板子，插好网线，上电。
3. 一两分钟后串口出现 `fnnas login:`，局域网里出现飞牛的网页 `http://<IP>:5666`。
4. 系统分区只占了 3GB 多，硬盘剩下的空间在飞牛里新建存储空间使用。

## 7. 无线网卡（MT7615E）

### 7.1 情况

- 板子的 PCIe 2.0 口上有一张 **MediaTek MT7615E**（`14c3:7615`，802.11ac 双频，即 WiFi 5）。设备树里型号写的是 “AX3000”，但实际不是 WiFi 6 网卡。
- 飞牛 1.1.31 的内核有 `cfg80211`、`mac80211`，`/lib/firmware/mediatek/` 里也有 `mt7615_*.bin` 固件，但内核编译时**关掉了 `CONFIG_MT7615E`**。所以 `lspci` 能看到网卡，系统里却没有无线网卡。
- 飞牛装好了同版本的 `linux-headers-6.18.18-trim`，板子上的 gcc 12.2.0 和编译内核用的是同一个版本，内核也没开模块签名，所以可以直接在板子上把驱动编成外部模块。

### 7.2 安装

把 `g18-spi-uboot/wifi/build-mt7615e.sh` 拷到飞牛上，用 root 运行（需要能上网）：

```bash
sudo ./build-mt7615e.sh
```

它会做这些事：

1. 从 kernel.org 下载同版本内核源码（约 150MB），只解出 `mt76` 目录，放在 `/vol1/@wifi-build/`。
2. 编译出 `mt76`、`mt76-connac-lib`、`mt7615-common`、`mt7615e` 4 个模块，去掉调试信息后装到 `/lib/modules/<内核版本>/updates/mt76/`，运行 `depmod`，以后开机自动加载。
3. 安装 `wpasupplicant` 和 `iw`，加载驱动，重启 NetworkManager。

成功后会出现无线网卡 `wlp1s0`。连接 WiFi：

```bash
sudo nmcli dev wifi list
sudo nmcli dev wifi connect <SSID> password '<密码>'
```

实测（2026-11-28）：驱动和固件正常加载，2.4G、5G 都能扫描到网络。网卡还支持 AP 模式，要发热点需要另外装 `hostapd`。

### 7.3 注意

- **MAC 地址每次都变**：网卡 EEPROM 里没有 MAC（日志 `Invalid MAC address, using random address`），每次加载驱动都随机生成一个。需要固定的话，在连接上设置：`nmcli con modify <连接名> 802-11-wireless.cloned-mac-address <MAC>`。
- **发射功率偏低**：没设置国家码时 `iw dev` 显示只有 6 dBm，可以用 `iw reg set CN` 设成中国。
- **内核升级后要重装**：模块只适配当前内核版本，飞牛升级内核后重新运行一次脚本即可。
- 运行 `depmod` 时会报 `fstatat(5, alternatives): No such file or directory`，不影响模块登记。

## 8. 故障排查与注意事项

| 现象 | 可能原因 | 怎么处理 |
| --- | --- | --- |
| 板子不进 Maskrom，正常启动了原装系统 | 原装 SPI 程序能启动 | 按 5.2 短接 SPI 芯片的 1 脚和 8 脚后上电 |
| RKDevTool 看不到设备 | 驱动没装；USB 没插 OTG 口；之前 `usbipd bind` 过 | 装驱动；换口换线；运行 `usbipd unbind` |
| 写入时报“准备IDB失败” | 勾了第 1 行 Loader，工具去写坏掉的 eMMC | 只勾第 2 行（SPINOR），勾上“强制按地址写” |
| “切换存储失败” | loader 没在运行；芯片没识别到 | 先在“高级功能”页下载 Boot 再切换；检查芯片电压和焊接 |
| SPL 报找不到 SPI 闪存 | 芯片的 ID 不在支持列表里，或者 4 线读不兼容 | 在 defconfig 里加上对应厂商，或者把 `spi-rx-bus-width` 改成 1 |
| U-Boot 找不到 NVMe | PCIe 没建立连接，或者插槽供电没打开 | 在 U-Boot 命令行里运行 `pci enum; pci; nvme scan; nvme info; part list nvme 0` |
| `Starting kernel ...` 之后串口没有任何输出，网络上也找不到板子 | 用的是没加 initrd 的原版镜像，内核在等根分区；`loglevel=1` 让串口看起来没有输出 | 按第 6 节换成带 initrd 的镜像；排查时加 `earlycon ignore_loglevel` |
| 内核启动了但挂不上 rootfs | 根分区的 PARTUUID 不对 | 确认硬盘是用整个镜像写进去的，没有手动重新分区 |

**注意事项：**

- **随时可以恢复**：RK3568 的 Maskrom 模式是芯片自带的，SPI 闪存写坏了也能进 Maskrom 重新写，板子不会变砖。
- **不要在飞牛里升级系统或内核**：升级可能覆盖 BOOT 分区里的 `fnEnv.txt` 或换掉内核。如果升级后又卡在“等待根分区”，要确认 `fnEnv.txt` 里还有 `initrdfile=uInitrd`，BOOT 分区里还有 `uInitrd`。如果内核版本变了，要用新镜像重新运行 `build-initrd.sh`。
- **网卡 MAC 可能是随机的**：实测网口 MAC 是 `46:27:be:…`，看起来是系统随机生成的。如果每次重启都变，建议在飞牛里固定 IP。
- **开机时别插 U 盘**：这个 U-Boot 的启动顺序是 NVMe → SATA → eMMC → USB，正常不会受 U 盘影响。但如果 NVMe 没识别到，会落到 U 盘启动。
- **源码要保留**：`g18-spi-uboot/source/` 里的三个文件是 U-Boot 的全部改动，`g18-spi-uboot/initrd/` 是飞牛镜像的全部改动。
