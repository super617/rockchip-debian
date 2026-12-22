# initramfs 说明

## 推荐做法：不改 `board/mushipad-pro/initramfs-debian/init`

现有 init 在 rootfs 挂载前创建 `mushi` gadget（`acm.usb0`）并 bind UDC，
且 `fail_shell()` 依赖 `/dev/ttyGS0` 提供 rootfs 挂载失败时的兜底 shell。
因此不建议删除/推迟这里的 ACM gadget。

`adb-usb` 的方案是在 rootfs systemd 启动后由 `adbd.service` 调用
`mushipad-adb-gadget prepare/activate/reset`：

1. unbind 现有 `mushi/UDC`；
2. 给同一 gadget 增加 `functions/ffs.adb` 并链到 `configs/c.1/ffs.adb`，
   保留 `acm.usb0`；
3. 挂载 `functionfs` 到 `/dev/usb-ffs/adb`；
4. 启动 adbd，等待 `/dev/usb-ffs/adb/ep1`、`ep2` 出现（descriptors 已写入）；
5. 重新 bind UDC → ACM + ADB 共存；停止/失败时 `reset` 恢复 ACM-only。

这样 initramfs、内核、`fail_shell` 兜底全部保持原样。

## 可选方案（不推荐，仅供想消除启动时一次 USB 重枚举时参考）

若希望开机第一次枚举就带 ADB，可把 init 改成：创建 `mushi` 时同时链接
`functions/acm.usb0` 与 `functions/ffs.adb`，但 **不要**在 init 里 bind UDC；
由 rootfs 的 `adbd.service` 挂 FunctionFS、启动 adbd、等 ep1/ep2 后再 bind。

风险：
- rootfs 还没启动前 UDC 未绑定，`fail_shell()` 的 `/dev/ttyGS0` 不存在；
  若 squashfs/overlay 挂载失败会失去串口兜底（需要额外在 `fail_shell` 里先
  删掉 `configs/c.1/ffs.adb` 与 `functions/ffs.adb` 再 bind ACM，逻辑更复杂）。
- `ffs.adb` 已链接但 adbd 未启动时写 UDC 会因 `ffs_func_bind()` 无 descriptors
  返回 `-ENOTSUPP`。

因此当前交付物采用“不改 init + 运行期安全重绑”的方案。
