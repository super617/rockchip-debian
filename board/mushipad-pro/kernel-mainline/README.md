# MushiPad Pro mainline v6.19 kernel source overlay

These files are the MushiPad Pro additions to a mainline Linux v6.19 tree
(`kernel/` in the original workspace, excluded from this repository because
it is a full upstream source tree). Copy them into the matching paths:

- `rk3399-mushipad-pro.dts`, `rk3399-mushipad-pro-panel.dtsi`,
  `rk3399-mushipad-pro-backlight.dtsi` ->
  `arch/arm64/boot/dts/rockchip/`
- `mushipad_pro_defconfig` -> `arch/arm64/configs/`
- `0001-arm64-dts-rockchip-add-MushiPad-Pro-dtb.patch` -> apply to
  `arch/arm64/boot/dts/rockchip/Makefile` (or add the dtb line manually)

The working Rockchip Linux 6.1 DTS/defconfig/config snapshot used for the
current Debian image lives in `../kernel/`.
