# MushiPad Pro (RK3399) mainline Linux v6.19 port notes

## 1. 本次交付文件

| 文件 | 说明 |
|---|---|
| `kernel/arch/arm64/configs/mushipad_pro_defconfig` | 基于 `arch/arm64/configs/defconfig`，打开 MushiPad Pro 所需关键项 |
| `kernel/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro.dts` | 新建设备树，由运行时 FDT / 6.1 DTS 适配到 mainline v6.19 绑定 |
| `kernel/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro-panel.dtsi` | 1200x2000 面板 `panel-init-sequence` / `panel-exit-sequence` 原始数据（从运行时 FDT 提取） |
| `kernel/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro-backlight.dtsi` | PWM 背光 256 级 brightness-levels |
| `kernel/arch/arm64/boot/dts/rockchip/Makefile` | 增加 `rk3399-mushipad-pro.dtb` |

## 2. 编译验证（host GCC 11.4.0）

工具链：`aarch64-linux-gnu-gcc (Ubuntu 11.4.0-1ubuntu1~22.04.3) 11.4.0`

```bash
cd /home/igni/Downloads/RK3399_MushiPad_Linux/kernel
export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
make O=../build-mushipad mushipad_pro_defconfig
make O=../build-mushipad Image -j$(nproc)
make O=../build-mushipad rockchip/rk3399-mushipad-pro.dtb
```

结果：

- `Image`：`../build-mushipad/arch/arm64/boot/Image`，大小 `51800576` 字节（约 49.4 MiB），sha256 `e52102b9bb438a548ea94fa2ce68c65449ac6b6891a33582514a5370e160cfe3`
- `dtb`：`../build-mushipad/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro.dtb`，大小 `69180` 字节，sha256 `2fae40853e840b80f100bdb8a141689c7f6c3f369ab62f0549779bfdbf99028c`
- 编译退出码 0，`warning:` / `Error` 计数 0；DTC 无告警。
- 关键配置在实际 `.config` 中生效：
  `CONFIG_DRM_ROCKCHIP=y`、`CONFIG_ROCKCHIP_DW_MIPI_DSI=y`（select `CONFIG_DRM_DW_MIPI_DSI=y`）、
  `CONFIG_DRM_PANFROST=y`、`CONFIG_DRM_PANEL_SIMPLE=y`、`CONFIG_BACKLIGHT_PWM=y`、
  `CONFIG_PWM_ROCKCHIP=y`、`CONFIG_MMC_DW_ROCKCHIP=y`、`CONFIG_MMC_SDHCI_OF_ARASAN=y`、
  `CONFIG_USB_CONFIGFS=y`、`CONFIG_TYPEC_FUSB302=y`、`CONFIG_REGULATOR_RK808=y`、
  `CONFIG_REGULATOR_FAN53555=y`、`CONFIG_PHY_ROCKCHIP_TYPEC=y`、`CONFIG_PHY_ROCKCHIP_INNO_USB2=y`、
  `CONFIG_PHY_ROCKCHIP_EMMC=y`、`CONFIG_ARM_RK3399_DMC_DEVFREQ=y`、`CONFIG_SND_SIMPLE_CARD=y`。

说明：`CONFIG_DRM_DW_MIPI_DSI` 是隐藏的 selected symbol，defconfig 中无法直接写，
通过 `CONFIG_ROCKCHIP_DW_MIPI_DSI=y` 让 `DRM_ROCKCHIP` select 得到。

## 3. 与 Rockchip Linux 6.1 旧 DTS 的主要差异

1. **头文件与 OPP**
   - 旧：`#include "rk3399.dtsi"` + `#include "rk3399-opp.dtsi"`。
   - 新：只用 `#include "rk3399.dtsi"`（mainline v6.19 的 `rk3399.dtsi` 已包含 `rk3399-base.dtsi` 及 CPU/GPU OPP 表）。
   - 旧 dmc 调频属性（`system-status-freq`、`vop-bw-dmc-freq`、`auto-min-freq`、`upthreshold`、`downdifferential`）依赖下游私有宏/驱动，
     已删除；改为增加 mainline `dmc_opp_table`（400/666/800/928 MHz）并设 `operating-points-v2 = <&dmc_opp_table>`、`center-supply = <&vdd_center>`。
2. **DSI 显示子系统**
   - 旧 label：`&dsi`、`&display_subsystem`，下游 `route`/logo 节点、`vopb_out_dsi`、`dsi_out_panel` / `panel_in_dsi`。
   - 新 label：`&mipi_dsi`（`mipi_out` endpoint 连接 `panel_in_dsi`），删除下游 `display_subsystem` route/logo 配置；
     显示连接使用 mainline 的 `mipi_in_vopb` / `vopb_out_mipi` 默认链路。
3. **PMIC / 稳压器**
   - `rockchip,system-power-controller` 改为 mainline 的 `system-power-controller`。
   - 删除 fan53555 旧属性 `regulator-compatible = "fan53555-reg"`；保留 `fcs,suspend-voltage-selector`、`vsel-gpios`。
   - 删除下游 `rockchip,pm-rk3399` suspend 配置节点（mainline 无该绑定，睡眠走 PSCI/ATF）。
4. **Pinctrl**
   - 补充 mainline 缺失的 `i2s_8ch_mclk` pin group（`<4 RK_PA0 1 &pcfg_pull_none>`），供 rt5651 MCLK 使用。
   - `&pwm2` 不再覆盖 `pinctrl-names = "active"`，沿用 base 的 default pinctrl。
5. **传感器**
   - 光照/距离：下游 `ls_stk3311` 改为 mainline `sensortek,stk3311`（stk3310 驱动），增加 `interrupt-parent/interrupts`。
   - IMU：下游 `lsm6ds3tr_c_gyro` + `lsm6ds3tr_c_acc`（同地址 0x6a 两个节点）合并为单个 mainline `st,lsm6ds3tr-c` 节点（st_lsm6dsx 驱动）并加中断。
   - `pfs173_mcu` 无主线驱动，节点保留但 `status = "disabled"`。
6. **其他**
   - 运行时 Android `bootargs/blkdevparts` 不再写入 `chosen`，改为 `stdout-path = "serial2:1500000n8"`，由 bootloader/rootfs 传参。
   - 删除 `test-power` 占位节点。
   - 面板 compatible 由下游 `simple-panel-dsi` 改为待实现的 `mushipad,mp1200x2000-dsi`（见下）。
   - 音频仍按旧 DTS 选 `&i2s0`；mainline eaidk 参考板用 `&i2s1`，实际需对照原理图确认 I2S 通路。

## 4. 仍需补的驱动 / 待验证点

1. **面板驱动（阻塞显示）**
   - mainline `panel-simple` 的 DSI 匹配表只有 6 个硬编码面板；不支持 `panel-init-sequence` / `panel-exit-sequence` / `dsi,flags` 等 Rockchip 属性。
   - 当前 DT 保留了完整 1200x2000@154MHz timing（`clock-frequency=154000000`，hactive 1200，vactive 2000，porch 10/10/18/60，sync 10/4）及原始 init/exit sequence（见两个 dtsi），
     但 mainline 无驱动解析它，`mushipad,mp1200x2000-dsi` 目前不会 probe。
   - 需要：新建专用 panel 驱动（或扩展 panel-simple 支持 Rockchip sequence），把 `panel-init-sequence` 的 u32 编码拆解为 DCS 写序列，并按 `dsi,flags=0x803`（video sync pulse/burst 等）、`format=RGB888`、`lanes=4` 配置 MIPI DSI。
2. **触摸**
   - Himax `himax,hxcommon`（i2c4@0x48，IRQ `gpio1 RK_PC7`，reset `gpio2 RK_PD4`，1200x2000）为下游驱动；
     mainline 只有 `himax,hx83112b` 触摸驱动，需确认触摸 IC 型号并适配，或移植 himax common 驱动。
3. **音频 RT5651**
   - mainline 有 `sound/soc/codecs/rt5651.c`，但 `SND_SOC_RT5651` 在 Kconfig 中是**无 prompt 的隐藏三态符号**，没有 default，也不被 `simple-audio-card` select；
     直接写 `CONFIG_SND_SOC_RT5651=y` 会被 olddefconfig 丢弃（已实测，本次 defconfig 未保留该无效项）。
   - 需要：给 RT5651 Kconfig 增加 prompt/select，或添加 MushiPad 专用 machine driver（`sound/soc/rockchip/`）。
   - 另旧 DTS 的 `io-channels = <&saradc 3>` + `io-channel-names = "hp_det"`、`spk-con-gpio` 需改成 mainline binding（`hp-det-gpios` 等）并在驱动中确认耳机检测通路。
4. **LED / MCU**
   - `awinic,aw9110_led`（i2c4@0x58，reset `gpio4 RK_PD6`）无主线驱动，需移植或改用 leds-gpio/pinctrl。
   - `pfs173_mcu`（GPIO bit-bang）无主线驱动，本次 disabled。
5. **Wi-Fi / 蓝牙**
   - 旧 `wlan-platdata`（AP6354，SDIO0）与 `bluetooth-platdata`（UART0，BT reset/wake gpios）是 Rockchip 私有绑定；
     mainline 需改为 `brcmfmac` SDIO + `hci_uart`/`brcm,bcm4345c5` 类 DT 绑定，并在 sdio0 上确认 pwrseq/时钟。
   - 本次保留旧节点主要用于记录 GPIO/电源关系，主线不会 probe。
6. **DMC / DFI**
   - 已加 OPP 与 `CONFIG_ARM_RK3399_DMC_DEVFREQ=y`、`CONFIG_DEVFREQ_EVENT_ROCKCHIP_DFI=y`，但下游 `system-status-freq` 动态调频策略不在主线驱动中；
     是否启用/稳定需上板验证（DDR 频率切换依赖 ATF/OPP 电压）。
7. **传感器 IIO**
   - `CONFIG_IIO_ST_LSM6DSX=m` 和 `CONFIG_STK3310=m` 为模块；本次只编 Image+dtb，未编 modules，需要完整 `make modules` 后上板验证。
8. **面板 vendor prefix / dtbs_check**
   - `mushipad,mp1200x2000-dsi` 尚未注册 vendor prefix/binding；如走主线提交需补 `Documentation/devicetree/bindings/` 并跑 dtbs_check。
   - 当前只做了 `dtc` 编译通过，未做 schema 检查。

## 5. 覆盖到的板级资源摘要

- 内存：保留运行时 `reg = <0 0x200000 0 0x8200000 0 0xa200000 0 0xede00000>` 布局。
- PMIC：RK808 @0x1b（system-power-controller、RK808 clkout）、SYR827 @0x40（vdd_cpu_b，vsel gpio0 RK_PA2）、SYR828 @0x41（vdd_gpu，vsel gpio1 RK_PB6）。
- 存储：eMMC `&sdhci`（8-bit、HS400、200MHz、`emmc_phy`）；SDIO0 Wi-Fi（pwrseq）；SDMMC disabled。
- USB：USB-C FUSB302 @0x22 + `&tcphy0`/`&u2phy0`/DWC3 role switch；USB1 DWC3 host；`&tcphy1` 开启、`u2phy1_host` disabled。
- 调试串口：UART2（`serial2`, 1500000n8，`uart2c_xfer`）。
- 显示/背光：`&mipi_dsi` 4-lane 1200x2000；PWM2 backlight（`pinctrl` 沿用 base `pwm2_pin`）。
- 输入/传感器：gpio-keys POWER（gpio0 RK_PA5）；I2C3 STK3311；I2C4 Himax、AW9110、LSM6DS3TR-C、TPS65132。
- GPU：`&gpu` 使用 base 的 `"rockchip,rk3399-mali", "arm,mali-t860"`，`mali-supply = <&vdd_gpu>`，OPP 来自 `rk3399.dtsi`，由 Panfrost 驱动绑定。
