# MushiPad Pro (RK3399) GPU 硬加速调研与配置准备

调研日期：2026-12-21。仅离线源码/配置分析，未操作设备，未修改在用的
`Image-6.1-full` / `rk3399-mushipad-pro.dtb` / `rootfs` / DTS 正本。

## 0. 结论（推荐路线）

**推荐：6.1 内核启用 `CONFIG_DRM_PANFROST=y` + DTS `&gpu` 切到
`"rockchip,rk3399-mali", "arm,mali-t860"` + Debian 13 Mesa（Panfrost/KMSRO）。**

- 内核侧 vendor Mali (`midgard`) 其实**不是 IRQ 缺失**，`/dev/mali0` 内核驱动
  已正常 probe；报错只是驱动先尝试大写 IRQ 名失败时的 `dev_err_probe` 噪声。
- SDK 里确有 ARM64 glibc 版 `libmali-midgard-t86x-r18p0-x11-gbm`（与 6.1 内核
  `r18p0-01rel0` 版本匹配），但它只有 `x11 + gbm`，**没有 Wayland EGL
  platform**，且安装后会通过 `ld.so.conf.d/00-aarch64-mali.conf` 抢占 Mesa 的
  `libEGL/libgbm/libGLESv2`，不能用于 Debian 13 GNOME Wayland。
- Android vendor 分区里的 `libGLES_mali.so` 是 bionic + Android winsys，不能用于
  glibc Debian。
- 不推荐当前用 mainline v6.19：那边虽有 Panfrost，但 1200x2000 DSI 面板驱动
  尚未实现（`notes/mainline-port-notes.md`），显示还不通；6.1 vendor DRM 的
  DSI 显示可用，在 6.1 上开 Panfrost 是风险最小、落地最快的方案。

交付文件：
- `panfrost.config`：6.1 内核 config fragment
- `dts-kernel-6.1-panfrost.patch`：针对内核树
  `arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro.dts`（`patch -p1`）
- `dts-board-snapshot-panfrost.patch`：针对 SDK 树
  `board/mushipad-pro/kernel/rk3399-mushipad-pro.dts`（仓库根 `patch -p1`）

> 注意：调研时发现 `kernel-6.1/arch/arm64/boot/dts/rockchip/rk3399-mushipad-pro.dts`
> 工作树里已经出现同一行 `compatible`（可能来自并行改动），但
> `board/mushipad-pro/artifacts/rk3399-mushipad-pro.dtb` 反编译仍是 vendor
> compatible，`artifacts/config-6.1-full` 仍是 `# CONFIG_DRM_PANFROST is not set`，
> 即成品 Image/DTB 还没切过来。另观察到 kernel-6.1 构建树当前是
> `CONFIG_DRM_PANFROST=m` 且禁用了 vendor Mali；因为 rootfs 没有 `/lib/modules`，
> **正式集成请改成 `=y`**（见 §2/§5）。

## 1. 事实核查

### 1.1 vendor midgard 的 IRQ 报错：不是缺 interrupts

6.1 实际启动 DTB（反编译 `artifacts/rk3399-mushipad-pro.dtb`）中 GPU 节点：

```dts
gpu@ff9a0000 {
    compatible = "arm,malit860", "arm,malit86x", "arm,malit8xx", "arm,mali-midgard";
    interrupts = <GIC_SPI 20 ...>, <GIC_SPI 21 ...>, <GIC_SPI 19 ...>; /* 0x14,0x15,0x13 */
    interrupt-names = "job", "mmu", "gpu";
    clocks = <&cru ACLK_GPU>;
    power-domains = <&power RK3399_PD_GPU>;
    operating-points-v2 = <&gpu_opp_table>;   /* 来自 rk3399-opp.dtsi */
    mali-supply = <&vdd_gpu>;
    status = "okay";
};
```

- 6.1 `rk3399.dtsi` 的 GPU 节点本来就有上述 3 个中断和 OPP/电源；
  Android 4.4 运行时 DTS（`/home/igni/backup/.../fdt.runtime.dts`）也是同样
  3 条中断线（只是名字大写 `GPU/JOB/MMU`、顺序不同）。
- 6.1 vendor midgard `drivers/gpu/arm/midgard/mali_kbase_core_linux.c`
  `assign_irqs()` 先查大写 `"JOB","MMU","GPU"`，失败再查小写
  `"job","mmu","gpu"`。6.1 的 `platform_get_irq_byname()` 在查不到时用
  `dev_err_probe()` 打印 `error -ENXIO: IRQ JOB not found`，所以三条大写查询
  各产生一条报错；随后小写查询全部命中并继续 probe。
- 反证：如果小写也失败，会打印 `No IRQ resource 'JOB'` 和 `IRQ search failed`
  并中止 probe；实际 dmesg 没有这两条，且打印了
  `GPU identified as 0x0860 r2p0` / `Probed as mali0`。
- **结论：IRQ 没缺，DTS 不需要补 interrupts。** 若继续用 vendor 路线，
  可选的消音改法是把驱动大写探测改成 `platform_get_irq_byname_optional()`
  （不要为了消音把 DTS 名字改成大写，否则 Panfrost 找不到 `"job"/"mmu"/"gpu"`）。

### 1.2 ARM64 glibc libmali 是否可获取

- **SDK 内已有**：`debian/packages/arm64/libmali/libmali-midgard-t86x-r18p0-x11-gbm_1.9-1_arm64.deb`
  （Rockchip 2020 打包，`Version: 1.9-1`，`arm64`，GNU/Linux ELF64，`NEEDED`
  全部是 glibc soname：`libc.so.6/libm.so.6/libstdc++.so.6/libdrm.so.2/libX11.so.6...`）。
- 与内核匹配：内核 `drivers/gpu/arm/midgard/Kbuild` 里
  `MALI_RELEASE_NAME ?= "r18p0-01rel0"`；deb 内字符串为
  `gpu=t86x ... hwver=r2p0 ... r18p0-01rel0`，完全对得上。
- 但能力受限：该包是 `x11-gbm` 变体，`_winsys=['x11','gbm']`，EGL 只支持
  X11/GBM（`EGL_KHR_platform_x11`、`EGL_KHR_platform_gbm`），**无 Wayland
  platform**，也无 GLX。安装包会：
  1. 写入 `/etc/ld.so.conf.d/00-aarch64-mali.conf` -> 把
     `/usr/lib/aarch64-linux-gnu/mali` 放到 ld 搜索路径前面，遮蔽系统 Mesa 的
     `libEGL.so.1/libgbm.so.1/libGLESv2.so.2`；
  2. 依赖 `libgcc1`，trixie 由 `libgcc-s1` `Provides: libgcc1` 可满足；其余
     `libxcb-dri2-0` 等 trixie 都有。
- 上游来源为 `https://github.com/rockchip-linux/libmali`（包内 changelog）；
  SDK 的 `external/libmali` 目录当前只带 bifrost/valhall 预编译 blob，没有
  midgard-t86x 的 binary，但有上述 deb 可直接用。
- 结论：**SDK 可取到可用 glibc blob，但只适合 X11/GBM 程序**；不能给
  Debian 13 GNOME Wayland 用。若只做临时测试，必须意识到它会覆盖 Mesa 库路径。

### 1.3 Android bionic `libGLES_mali.so` 不能用于 Debian

从备份 vendor 分区（`mmcblk0p13.img.gz`）`/lib64/egl/libGLES_mali.so`
（29.8 MB）提取验证：

- `NEEDED`: `libhardware.so`, `liblog.so`, `libutils.so`, `libcutils.so`,
  `libc++.so`, `libc.so`, `libdl.so`, `libz.so`（Android bionic/私有库），
  与 glibc 的 `libc.so.6`/`liblog.so.0` 等 ABI 不兼容；
- 字符串显示 `gpu=t86x hwver=r2p0 ... os=android ... _winsys=['android']`、
  `EGL_KHR_platform_android`、`hardware/rockchip/libgralloc`；
- 结论：**不能在 Debian glibc + 标准 DRM/GBM 栈上使用**，预期内不可行。

## 2. 6.1 Panfrost 路线评估

### 2.1 驱动与依赖

- 6.1 树自带 upstream Panfrost（`drivers/gpu/drm/panfrost/`），`dt_match[]`
  明确支持 `arm,mali-t860`；`panfrost_gpu.c` 识别 `0x860` 为 `t860`，
  T860 的 hw issues/quirks 均有分支。
- `CONFIG_DRM_PANFROST` 依赖：`DRM=y`, `ARM64=y`, `MMU=y`,
  `!GENERIC_ATOMIC64`（满足）；`select DRM_SCHED`, `IOMMU_SUPPORT`,
  `IOMMU_IO_PGTABLE_LPAE`, `DRM_GEM_SHMEM_HELPER`, `PM_DEVFREQ`,
  `DEVFREQ_GOV_SIMPLE_ONDEMAND`, `WANT_DEV_COREDUMP`。当前 config-6.1-full
  中 `DRM=y/MMU=y/IOMMU_IO_PGTABLE_LPAE=y/PM_DEVFREQ=y/
  DEVFREQ_GOV_SIMPLE_ONDEMAND=y/WANT_DEV_COREDUMP=y` 都已满足，
  `DRM_SCHED`/`DRM_GEM_SHMEM_HELPER` 未显式设但会被 select 打开。
- Panfrost 对 RK3399 DT 的要求逐项核对（当前 `&gpu` 已全部满足）：
  - `clocks`: 必需，`devm_clk_get(dev, NULL)` 取第一个 clock，即
    `ACLK_GPU`；`bus` clock 可选，缺失 OK；
  - `power-domains`: 单 domain（`RK3399_PD_GPU`）由驱动核心自动管理，
    Panfrost 的额外 `num_pm_domains=1` 是可选的，OK；
  - `interrupts`/`interrupt-names`: Panfrost 固定按
    `platform_get_irq_byname("job"/"mmu"/"gpu")` 取，现有
    `"job","mmu","gpu"` 与 GIC 20/21/19 完全对应，OK；
  - `mali-supply`: Panfrost 固定 supply 名 `"mali"`，板级
    `mali-supply = <&vdd_gpu>` 已有（syr828 @0x41，712.5~1500 mV，
    覆盖 OPP 825~1100 mV），OK；
  - `operating-points-v2`: 板级已 `#include "rk3399-opp.dtsi"`，
    `&gpu { operating-points-v2 = <&gpu_opp_table>; }` 提供
    200/300/400/600/800 MHz OPP。上游 OPP 框架会忽略表里的
    `rockchip,pvtm-*`/`nvmem-cells` 私有属性，使用标准 `opp-microvolt`，
    devfreq simple_ondemand 可用；OK（可选把 GPU OPP 精简成 mainline 版本，
    非必需）；
  - `resets`: RK3399 GPU 节点无 resets，Panfrost 用
    `devm_reset_control_array_get_optional_exclusive()` 可选处理，OK；
  - `iommu`: Panfrost 用 GPU 内部 MMU，不需要 DT `iommus` 或
    `CONFIG_ROCKCHIP_IOMMU` 绑定，OK；
  - `power_model` 子节点/`power-off-delay-ms`/`upthreshold`/`downdifferential`
    是 vendor midgard 私有属性，Panfrost 忽略，无害。`dynamic-power-coefficient`
    当前是 733（mainline 为 2640），只影响能耗模型，可选改成 2640。
- 驱动冲突与二选一：
  - vendor midgard `of_match_table` 只有 `arm,malit7xx` 和 `arm,mali-midgard`；
  - Panfrost 只匹配 `arm,mali-t860`（以及 `rockchip,rk3399-mali` 的 fallback
    节点里含 `arm,mali-t860`）；
  - 把 `&gpu` compatible 覆盖成 `"rockchip,rk3399-mali", "arm,mali-t860"`
    **同时去掉 vendor 的两个匹配串**，所以即使内核里仍编了 midgard 也不会绑定，
    只会由 Panfrost probe，不会打架。
  - 推荐 config fragment 顺手关掉 `CONFIG_MALI_MIDGARD/BIFROST/MALI400`
    （省 Image 体积、减少 `Mali device driver loaded` 噪声）；若想保留回退，
    也可以只加 `CONFIG_DRM_PANFROST=y` 不动 MALI 配置，切回 vendor 只需恢复
    DTS compatible，但 Image+DTB 必须成对切。
- 成品必须成对更新：DTS 在 `resource.img` 的 `rk-kernel.dtb`（second stage）里，
  **重建 Image 后还要重建 DTB 并重新打包 resource/bootimg**，否则会出现
  "Image 关掉 Mali 但旧 DTB 还是 vendor compatible" 或反之导致 GPU 无驱动。
- 已验证：把 board snapshot DTS 复制到 `/tmp` 打上 `compatible` 补丁，用 6.1
  树头文件 `cpp + dtc` 编译通过（rc=0、无 error；仅有原 DTS 已有的 unit-address/
  graph 结构 warning），反编译确认 GPU 节点兼容串为
  `"rockchip,rk3399-mali","arm,mali-t860"`，`interrupts/opp/mali-supply` 均保留。

### 2.2 应用 patch / config（将来重新构建时）

```bash
# DTS（二选一，取决于改哪份源树）
cd <kernel-tree> && patch -p1 < board/mushipad-pro/gpu/dts-kernel-6.1-panfrost.patch
# 或同步 SDK 快照
cd <sdk-root> && patch -p1 < board/mushipad-pro/gpu/dts-board-snapshot-panfrost.patch

# 内核 config（在目标 kernel 源树 O=... 构建目录里）
scripts/kconfig/merge_config.sh -m .config board/mushipad-pro/gpu/panfrost.config
make ARCH=arm64 olddefconfig
# 确认最终 .config 是 y 而不是 m（rootfs 无 /lib/modules）
grep -E '^CONFIG_DRM_PANFROST|^# CONFIG_MALI_(MIDGARD|BIFROST|400)' .config
```

## 3. Debian 13 (trixie) rootfs 环境

最小 trixie rootfs 需要显式装 Mesa（GNOME 包通常只硬依赖 `libegl1`/`libgles2`/
`libgbm1`，不保证装 DRI 驱动包）：

```bash
apt-get update
apt-get install -y \
  libgl1-mesa-dri libegl-mesa0 libglx-mesa0 libgbm1 libgles2 libegl1 libgl1 \
  mesa-utils mesa-utils-bin \
  kmscube glmark2-es2-wayland glmark2-es2-drm \
  gnome-core gdm3          # 若 rootfs 还不是 GNOME 桌面
```

- `mesa-libgallium` 会被 `libegl-mesa0`/`libgl1-mesa-dri` 自动拉取（Panfrost
  编译代码在 `libgallium-*.so` 里；`dri/panfrost_dri.so`、`dri/rockchip_dri.so`
  是指向 `libdril_dri.so` 的符号链接）。确认这两个 symlink 存在。
- 当前两处 rootfs 差异：`RK3399_MushiPad_Linux/.../rootfs`（196M 最小版）没有
  Mesa；`RK3576.../board/mushipad-pro/debian/rootfs`（626M 版）已有 Mesa
  25.0.7 的 `libgallium-25.0.7-...so` 与 `panfrost_dri.so`/`rockchip_dri.so`，
  但没有 libmali。无论哪份，都按上面包清单核对。
- 可选：`mesa-opencl-icd`（Rusticl，OpenCL 非本任务重点）、`mesa-vulkan-drivers`
  （Mali-T860 Midgard 不要指望硬件 Vulkan，可不装）。
- 若 Mesa 25.0.7 在 Panfrost 上出现 `pan_preload_emit_varying_buffer` 之类
  SIGSEGV（RK3576 同版 Mesa 曾命中 issue #13650），SDK 已预置 trixie-backports
  26.1.6 arm64 升级包：`debian/packages/arm64/mesa-upgrade/`，离线 `dpkg -i`
  即可；非必需，先按 trixie 25.0.7 验证。
- **不要安装 libmali deb**（会通过 ld.so.conf 遮蔽 Mesa、且无 Wayland 支持）。
- 环境变量默认不需要设置。调试/兜底：
  - `PAN_MESA_DEBUG=info`：输出 Panfrost 调试信息；
  - `MESA_LOADER_DRIVER_OVERRIDE=panfrost`：若 Mesa 加载器误选 zink/其它后端时强制 Panfrost；
  - `LIBGL_ALWAYS_SOFTWARE=1`：强制 llvmpipe 回退（验证对比用）。
- GNOME Wayland：确保 `/etc/gdm3/daemon.conf` 中 `WaylandEnable=true`；
  GDM 会话选 GNOME (Wayland)，`loginctl show-session $XDG_SESSION_ID -p Type`
  应为 `Type=wayland`。Mutter 走 GBM/EGL 时由 Mesa KMSRO
  (`rockchip_dri.so` -> `kmsro_drm_winsys` -> `panfrost`) 配对显示卡与
  Panfrost render 节点；Panfrost 本身是 render-only DRM（无 KMS），显示仍由
  rockchip-drm/VOP/DSI 负责，这是正常的。

## 4. 验证步骤（将来上板）

```bash
# --- 内核侧 ---
dmesg | grep -Ei 'panfrost|midgard ff9a0000|mali0'
# 期望：
#   panfrost ff9a0000.gpu: mali-t860 id 0x860 major 0x2 minor 0x0 status 0x0
#   panfrost ff9a0000.gpu: Features: L2:... Shader:... ...
#   panfrost ff9a0000.gpu: shader_present=0x... l2_present=0x...
# 不应再出现：midgard ff9a0000.gpu: Probed as mali0

ls -l /dev/dri                       # 期望 rockchip display 节点 + panfrost render 节点
for c in /sys/class/drm/card*/device/driver; do
  echo "$c -> $(basename "$(readlink -f "$c")")"
done                                 # 应有 rockchip-drm 和 panfrost
cat /sys/kernel/debug/dri/*/name 2>/dev/null   # 确认 driver 名/节点对应

# --- 用户态 GL/EGL（在 GNOME Wayland 会话终端里跑） ---
loginctl show-session $XDG_SESSION_ID -p Type   # Type=wayland
glxinfo -B | grep -E 'OpenGL renderer|OpenGL version'  # 期望含 "Mali-T860 (Panfrost)"
eglinfo 2>&1 | grep -E 'renderer|OpenGL ES profile version|EGL platform'
PAN_MESA_DEBUG=info eglinfo 2>&1 | head -60

# 性能/功能测试
glmark2-es2-wayland                   # GNOME Wayland 会话；日志 GL_RENDERER 应含 Panfrost
glmark2-es2-drm --off-screen          # 不依赖显示；renderer 应含 Mali-T860 (Panfrost)
kmscube                               # 或 kmscube -D /dev/dri/card0，指向显示卡而非 render-only 卡
# 判据：renderer 含 "Panfrost"/"Mali-T860" 才算硬加速；
# 出现 llvmpipe/softpipe/swrast 说明落到 CPU 软渲染，需查 DRM/EGL/Wayland 日志。

# 运行中佐证：GPU devfreq 频率/负载
ls /sys/class/devfreq/ | grep -i gpu      # 期望 ff9a0000.gpu 等
cat /sys/class/devfreq/*gpu*/cur_freq /sys/class/devfreq/*gpu*/available_frequencies
# 可选看 GPU 中断计数增长：grep -i gpu /proc/interrupts

# --- 回退 llvmpipe 对照 ---
LIBGL_ALWAYS_SOFTWARE=1 glxinfo -B | grep 'OpenGL renderer'   # 期望 llvmpipe (LLVM ...)
```

若上板 log 显示 Panfrost probe 失败，重点检查：`CONFIG_DRM_PANFROST=y` 是否真
编进 Image、DTB 是否为 `arm,mali-t860` 版本并打包进 resource、`vdd_gpu` 是否
成功 regulator get、时钟 `ACLK_GPU` 是否存在、power domain `pd_gpu` 是否注册
（`/sys/kernel/debug/pm_genpd/pm_genpd_summary`）。

## 5. 预期性能、风险与回退

**预期（本任务未上板实测，属合理预期）**
- Panfrost + Mesa 可让 Debian 13 GNOME Wayland 稳定使用 Mali-T860 MP4 硬加速；
  桌面/2D/WebGL/轻度 3D 远好于 llvmpipe，GLES2/3 与桌面 GL 可用；
- 相比 vendor r18p0 blob：GLES 基准通常略慢（经验约 60~90% 厂商 blob，取决于
  负载与 AFBC），但厂商 blob 在本机只能走 X11/GBM，无法服务 GNOME Wayland；
- Mali-T860 无成熟硬件 Vulkan 路线，不要以 Vulkan 为目标；OpenCL 可用 Mesa
  Rusticl 作为可选项，非本次必要目标。

**风险与注意**
1. **必须重建 Image + DTB 并重新打包 resource**（DTB 在 second-stage
   `resource.img` 内），且保持成对切换；不要只刷 Image 或只换 DTB。
2. **不要用 `=m`**：当前 rootfs 无 `/lib/modules`，也非 dpkg 管理内核模块。
   `CONFIG_DRM_PANFROST=m` 构建出的 `panfrost.ko`（及 `DRM_SCHED=m` 等依赖）
   不会自动进 rootfs/加载；碎片化构建产物中 `Image-6.1-full` 也还是旧版。
3. **vendor OPP 表带 Rockchip PVTM 私有属性**：上游 OPP 只读
   `opp-microvolt`，不会做 PVTM/leakage 电压微调；800 MHz 用 1100 mV，热/功耗
   可能高于厂商调优。观察 gpu-thermal/温升；必要时改用 mainline 干净 OPP 表。
4. **Mesa 25.0.7 Panfrost 稳定性**：若 WebGL/glmark2 触发 compiler SIGSEGV，用
   SDK 预置 `debian/packages/arm64/mesa-upgrade/*26.1.6*.deb` 升级。
5. **多 DRM 卡编号不固定**：显示卡（rockchip）与 GPU 卡（panfrost）谁是
   card0/renderD128 不要写死；用 `/sys/class/drm/*/device/driver` 判断。
   脚本/文档/test 不要假设 `renderD128` 一定是 Panfrost。
6. **与 mainline v6.19 关系**：v6.19 已有 Panfrost 配置和 DTS 适配，但 DSI
   面板驱动缺失；等面板/mushipad 驱动完成后可整体切 mainline，Mesa 侧无需改动。
7. **回退**：
   - Panfrost 路线失败：恢复旧 DTB（vendor compatible）+ 恢复
     `CONFIG_MALI_MIDGARD=y` 的旧 Image（不要混用），内核侧 vendor midgard 本来
     就能 probe；用户态再考虑 libmali（仅 X11/GBM，接受遮蔽 Mesa 的代价）。
   - 仅 `CONFIG_DRM_PANFROST=y` 但保留 Mali 配置时，切回只用旧 DTB 即可（Image
     里仍有 midgard）；但推荐把 Image/DTB 作为整体版本管理。
