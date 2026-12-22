# MushiPad Pro (RK3399) Debian 13 — ADB over USB 可集成方案

本目录只包含离线调研结论、可复制进 rootfs 的产物、systemd 服务/脚本、离线测试脚本。
**没有改动** `board/mushipad-pro/debian/rootfs`、`rootfs.squashfs`、内核 Image 或真机。

## 结论速览

1. Debian trixie **自带 arm64 `adbd` 包**，可直接用：
   - 包名：`adbd`，版本 `1:34.0.5-12`，来源 `android-platform-tools`
   - 二进制：`/usr/lib/android-sdk/platform-tools/adbd`（符号链接 `/usr/sbin/adbd`）
   - 依赖：`android-libbase` / `android-libcutils` / `android-liblog` /
     `android-libboringssl` / `libbrotli1` / `libprotobuf32t64` +
     rootfs 已有的 `libc6` / `libgcc-s1` / `libstdc++6` / `libsystemd0` /
     `liblz4-1` / `libzstd1` / `zlib1g` / `libbsd0`
   - Debian 补丁已让 adbd：支持 Linux FunctionFS USB、systemd `Type=notify`、
     **不需要 adb 授权弹窗（Linux 下 auth_required=false）**、不依赖 Android property 服务
2. 内核配置已满足（`board/mushipad-pro/kernel/config-6.1-full`）：
   `CONFIG_USB_CONFIGFS=y`、`CONFIG_USB_CONFIGFS_ACM=y`、
   `CONFIG_USB_CONFIGFS_F_FS=y`、`CONFIG_USB_F_FS=y`、
   `CONFIG_USB_LIBCOMPOSITE=y`、`CONFIG_USB_DWC3=y`、`CONFIG_USB_GADGET=y`。
   旧版 `CONFIG_USB_FUNCTIONFS` 不需要。
3. **无需修改 initramfs 的 init**：本方案由 rootfs 里的 systemd 服务在启动时
   unbind 现有 `mushi` gadget → 添加 `ffs.adb` → 挂载 FunctionFS → 启动 adbd →
   等 adbd 写完 descriptors（出现 `ep1`/`ep2`）→ 重新 bind UDC，ACM 与 ADB 共存。
   如果服务失败/停止，脚本会自动恢复 ACM-only 绑定，保留串口控制台兜底。
4. 关键坑：**必须等 adbd 写完 FunctionFS descriptors 再 bind UDC**。
   内核 `ffs_func_bind()` 在没有 descriptors 时返回 `-ENOTSUPP`；
   adbd 的 `sd_notify(READY=1)` 在 USB 线程写完 descriptors 之前就会发出，
   所以不能只依赖 `Type=notify`，必须等 `/dev/usb-ffs/adb/ep1`、`ep2` 出现再写 UDC。
5. 宿主是 Ubuntu 22.04，`/usr/lib/udev/rules.d/51-android.rules` 只按
   **idVendor == 18d1** 给 `plugdev/uaccess` 权限。原 init 的 mushi 是
   `1d6b:0104`，所以本方案 unbind 后把 gadget 改成 **`18d1:0100`**（标准 Android
   ADB gadget），宿主普通用户才能直接 `adb devices`。
   宿主现有 `adb` 版本输出 `1.0.41`，与 adbd 34.0.5 的协议版本相同。

## 目录内容

```
board/mushipad-pro/debian/adb-usb/
├── README.md                     本文件
├── initramfs/README.md           为什么不改 init / 可选改法与风险
├── install-into-rootfs.sh        把 rootfs/ 离线拷进 staging rootfs（默认 ../rootfs）
├── test-offline.sh               离线验证（qemu/readelf/sh -n/systemd-analyze）
├── packages/                     已下载的 7 个 arm64 .deb + SHA256SUMS + PACKAGES.txt
└── rootfs/                       按根目录结构可直接叠加进 rootfs 的产物
    ├── usr/lib/android-sdk/platform-tools/adbd
    ├── usr/lib/aarch64-linux-gnu/android/{libbase,liblog,libcutils,libcrypto,libssl}.so.0
    ├── usr/lib/aarch64-linux-gnu/libbrotli{common,dec,enc}.so.1*
    ├── usr/lib/aarch64-linux-gnu/libprotobuf.so.32*
    ├── usr/local/sbin/mushipad-adb-gadget
    ├── usr/lib/systemd/system/adbd.service
    ├── etc/systemd/system/multi-user.target.wants/adbd.service -> /usr/lib/systemd/system/adbd.service
    └── usr/share/doc/adbd/{README.adbd,copyright}
```

> 没放入 Debian 包里的 `usr/lib/modules-load.d/adbd.conf`（内容 `libcomposite`）：
> 当前内核 `CONFIG_USB_LIBCOMPOSITE=y` 是内建的，不需要 modules-load；
> 若以后改成 `=m`，再补该文件或 `modprobe libcomposite`。

## 已下载的包（离线可复现）

来源 `http://deb.debian.org/debian/pool/...`，全部 `arm64`，校验见
`packages/SHA256SUMS`：

| 包名 | 版本 | 提供 |
|---|---|---|
| `adbd` | `1:34.0.5-12` | `adbd` 二进制（已提取） |
| `android-libbase` | `1:34.0.5-12` | `libbase.so.0` |
| `android-liblog` | `1:34.0.5-12` | `liblog.so.0` |
| `android-libcutils` | `1:34.0.5-12` | `libcutils.so.0` |
| `android-libboringssl` | `14.0.0+r45-2` | `libcrypto.so.0`、`libssl.so.0` |
| `libbrotli1` | `1.1.0-2+deb13u1` | `libbrotlicommon/dec/enc.so.1` |
| `libprotobuf32t64` | `3.21.12-11+deb13u1` | `libprotobuf.so.32` |

rootfs 已有且已验证存在的依赖：`libc.so.6`、`libm.so.6`、`libresolv.so.2`、
`libgcc_s.so.1`、`libstdc++.so.6`、`libsystemd.so.0`、`liblz4.so.1`、
`libzstd.so.1`、`libz.so.1`、`libbsd.so.0`、`libxxhash.so.0`、`libcap.so.2`。

如果以后在 arm64 chroot（有 apt）里重做，等价命令是：

```bash
apt-get update
apt-get install --no-install-recommends adbd
```

（`android-sdk-platform-tools` 是元包，只推荐 `adb`/`fastboot`，**不包含 adbd**；
`adb` 是主机侧客户端；设备侧只需要 `adbd` 这个包。）

## 运行流程（与现有 init 的配合）

现有 `board/mushipad-pro/initramfs-debian/init`：
1. 创建 `/sys/kernel/config/usb_gadget/mushi`，挂 `acm.usb0`，bind UDC；
2. mount squashfs + overlay，switch_root 到 Debian。

`adbd.service` 启动后（顺序：`After=sys-kernel-config.mount local-fs.target`，
`Before=serial-getty@ttyGS0.service`）：

| 阶段 | 动作 |
|---|---|
| `ExecStartPre=mushipad-adb-gadget prepare` | 若 mushi 不存在则创建；`echo "" > mushi/UDC` 解绑；写 `idVendor=0x18d1` / `idProduct=0x0100`；确保 `functions/acm.usb0` 与 `functions/ffs.adb`，并链接进 `configs/c.1/`；`mount -t functionfs adb /dev/usb-ffs/adb` |
| `ExecStart=/usr/lib/android-sdk/platform-tools/adbd` | 检测到 `/dev/usb-ffs/adb/ep0`，打开 ep0 写 FS/HS/SS/MS-OS descriptors 与 strings；打开 ep1/ep2；systemd notify READY=1 |
| `ExecStartPost=mushipad-adb-gadget activate` | 轮询等待 `/dev/usb-ffs/adb/ep1` 和 `ep2` 出现（默认最多 10s），再 `sleep 0.2`，把第一个 UDC 写入 `mushi/UDC` → 主机枚举出 ACM + ADB 两个接口 |
| `ExecStopPost=mushipad-adb-gadget reset` | 解绑 UDC、删 `configs/c.1/ffs.adb`、卸载 FunctionFS、删 `functions/ffs.adb`，若 `acm.usb0` 还在则重新 bind UDC（恢复串口兜底） |

说明：
- 无需 SELinux（本 rootfs 未启用 SELinux）；adbd 需要 root 运行，unit 默认 root。
- Debian 版 adbd 在 Linux 下 `auth_required = false`；`adb shell` 默认直接 root shell，
  使用 rootfs 的 `/bin/sh`（dash）。不需要 adb key 授权。
- 若 UDC 不唯一，可给 service 加 `Environment=ADBD_GADGET_UDC=<udc名>`；
  脚本也支持 `MUSHIPAD_GADGET_NAME`、`MUSHIPAD_ADB_FFS_MOUNT`、
  `MUSHIPAD_ADB_WAIT_TENTHS` 覆盖。
- 没有使用 Debian 包自带的 `adbd.service`/`adbd-usb-gadget`：它固定创建独立
  `g1` gadget（只有 `ffs.adb`，没有 ACM），会和 init 已 bind 的 `mushi` 抢 UDC。
  本目录用自定义 unit + 脚本复用 `mushi`，实现 ACM 与 ADB 共存。

## 集成步骤（由你/主 Agent 执行；本任务未执行）

1. 离线验证：
   ```bash
   cd board/mushipad-pro/debian/adb-usb
   ./test-offline.sh          # 应输出 OFFLINE TEST: PASS
   ```
2. 把产物叠加进 staging rootfs（不会动当前 squashfs）：
   ```bash
   ./install-into-rootfs.sh board/mushipad-pro/debian/rootfs
   ```
   等价于手工：
   ```bash
   cp -a board/mushipad-pro/debian/adb-usb/rootfs/. board/mushipad-pro/debian/rootfs/
   ```
   注意检查 `/usr/local/sbin/mushipad-adb-gadget` 和
   `/usr/lib/android-sdk/platform-tools/adbd` 权限为 0755，
   以及 `etc/systemd/system/multi-user.target.wants/adbd.service` 软链指向
   `/usr/lib/systemd/system/adbd.service`。
3. 按现有流程把 rootfs 重建成新的 `rootfs.squashfs`（不要覆盖正在使用的旧镜像；
   本任务未重建）。不需要重建 kernel Image / initramfs。
4. 真机启动后检查（供后续上板测试）：
   ```bash
   # 板端
   systemctl status adbd.service
   journalctl -u adbd.service --no-pager | tail -50
   ls -l /sys/kernel/config/usb_gadget/mushi/functions/ /sys/kernel/config/usb_gadget/mushi/configs/c.1/
   ls -l /dev/usb-ffs/adb/
   cat /sys/class/udc/*/state
   cat /sys/kernel/config/usb_gadget/mushi/{idVendor,idProduct,UDC}

   # 主机
   lsusb                      # 应看到 18d1:0100，含 ACM 接口和 ADB(ff/42/01) 接口
   adb kill-server; adb devices
   adb shell 'id; uname -a'   # 预期 uid=0(root)
   ls /dev/ttyACM0            # 若 ACM 共存正常
   ```
5. 回滚：
   - 仅停用 ADB：`systemctl disable --now adbd.service`，`reset` 会恢复 ACM-only 绑定；
   - 彻底回滚：从 staging rootfs 删除本目录对应的文件与 enable 软链后重建 squashfs；
     因为完全没改内核/initramfs，旧 squashfs 镜像本身可直接刷回。
   - 若 adbd 启动失败导致一直重启：`systemctl mask adbd.service` 后重启，
     `ExecStopPost reset` 或 init 的 ACM gadget 会保留/恢复串口控制台。

## 风险与注意事项

1. **一次 USB 重枚举**：启动时为了给已绑定的 `mushi` 加 `ffs.adb`，会先 unbind 再
   同时 bind ACM+ADB；主机侧会看到一次断开/重新枚举（约 1 秒级）。已用
   `Before=serial-getty@ttyGS0.service` 尽量避免与 getty 抢设备；
   `serial-getty@` 自带 `Restart=always`，即使 `ttyGS0` 重建也会恢复。
2. **VID/PID 改动**：`prepare` 会把 gadget 写成 `18d1:0100` 以匹配宿主
   `51-android.rules`（原 init 是 `1d6b:0104`）。如果宿主不用 udev 规则/用 root 跑
   adb，也可保留原 VID/PID，但普通用户会因权限看不到设备。Windows 主机驱动匹配
   可能不同，需要另装 Google USB Driver。
3. **必须等 descriptors**：见上，`activate` 已显式等待 `ep1`/`ep2`；
   若 10 秒超时，服务失败并走 `reset` 恢复 ACM。
4. **宿主 adb 版本**：宿主当前 `adb` 输出 `1.0.41`（Debian/Ubuntu 28.0.2 包），
   adbd 34.0.5 也输出 `1.0.41`，协议兼容。若宿主 adb 异常，可升级宿主
   `adb`/`fastboot` 到 Debian trixie 的 `34.0.5-12`（本目录 packages 里是 arm64 版，
   x86 宿主需从 deb.debian.org 取 amd64 的 `adb` 包）。
5. **安全**：Debian 的 Linux 补丁关闭了 adb 认证，USB 物理接入者可直接得到
   root shell。调试板可接受，量产镜像建议评估是否改为认证或限制。
6. **服务重启时**：`ExecStopPost reset` 会短暂恢复 ACM-only 再重绑；若 adbd 崩溃循环，
   会看到多次 USB 重枚举，日志在 `journalctl -u adbd`。
7. 本方案不依赖 `CONFIG_USB_FUNCTIONFS`（legacy g_ffs），只依赖 configfs 的
   `CONFIG_USB_CONFIGFS_F_FS=y` + `CONFIG_USB_F_FS=y`；当前内核两者满足。
8. 离线测试已覆盖：脚本语法 `sh -n`、unit 语法 `systemd-analyze verify`
   （仅宿主机缺可执行文件的预期警告）、`qemu-aarch64-static` 动态加载
   `ld.so --list` 全部依赖解析、`adbd --version` 输出
   `Android Debug Bridge Daemon version 1.0.41`、`readelf` 确认 AArch64 ELF。
