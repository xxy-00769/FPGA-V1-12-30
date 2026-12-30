# S1 布线后时序复核

2026-12-20，基于未改的默认 `dual_camera_top`、PGL50H/-6/FBG484，
用 PDS 2025.2 build 211867 实际执行 Compile、Synthesize、Map、P&R
与多角时序报告。摄像头和显示保持复位，DDR 无用户读写。

```powershell
.\scripts\check_baseline_timing.ps1 -RunName s1_timing_recon_next
```

该入口在全新快照完成 Map，再打开同一快照工程执行 `pnr` 和 `report_timing`；
保留源/快照输入哈希、控制台和 `.rtr`，不改约束、生成位流或操作硬件。

## 首次实际结果

`build_runs/s1_timing_recon_r1`：P&R 和报告命令均返回成功；
`prj_tasks/pnr_1/report_timing/dual_camera_top.rtr` 的设计摘要明确为
`Some Constraints Violated`。命令完成不等于通过时序。

| 检查 | Slow Corner 最差余量 | Fast Corner 最差余量 |
| --- | ---: | ---: |
| Setup | +1.546 ns | +1.834 ns |
| Hold | +0.088 ns | +0.013 ns |
| Recovery | −3.153 ns | −1.096 ns |
| Removal | −2.794 ns | −1.695 ns |

此处数字来自最终报告，不使用布线过程中不同阶段的优化摘要。
最差 recovery 起于 `ddrphy_training_ctrl/ddrphy_dqs_training_rstn`，
终到 `i_ca_group[0].u_ddc_ca/RST_TRAINING_N`，`ddrphy_clkin` → `ioclk2`。
最差 removal 起于 `ddrphy_reset_ctrl/ddrphy_dqs_rst`，
终到 `i_dqs_group[2].u_ddrphy_data_slice/u_ddc_dqs/RST`，
`sys_clk` → `ddrphy_clkin`。两者均在厂商 PHY 层次内，不是新 DDR 用户口事务逻辑。

旧 `FPGA_V3.1/constraints/mes50hp.fdc` 和板卡的 `07_ddr3_test.rar` 例程
对参考时钟、用户时钟或 IO 时钟有宽范围异步组；板卡例程自己的历史
`report_timing/test_ddr.rtr` 仍报告违例。没有直接引入这些例外。
需要独立核对该版本厂商 PHY 的复位/训练时钟关系及准确的生效条件，
或使用有明确约束依据的新厂商物料；不能用全局异步组隐藏训练复位路径。

后续只读复核：当前 `DDR3_50H.idf` 标记 Logos HMIC_S `1.4`，由
PDS 2022.1 build 99559 生成；本机 PDS 2025.2 的 `ip/iplist.xml` 对 PGL50H
列出的 Logos HMIC_S 条目为 `1.3` 和 `1.3a`，本机相应归档路径亦未找到。
目录条目不等于相同 IP 已安装，不能用同名的旧版本替换。原厂《HMIC_S IP User
Guide》UG022003 V1.6 的 §2.3.2 / 表2-5说明由 IP 生成例程 FDC 的位置并引用
通用约束编辑器文档，未给出本报告两条 PHY 复位/训练路径的签核例外依据。
本次未修改 IP/约束，也未重新布线；仍需要与该 PGL50H DDR3 配置匹配的厂商物料
和针对这两类路径的说明。不能把 IP 目录或指南当作时序通过。

**烧录状态：未满足。** 本轮无位流，DDR 校准、物理读写、摄像头以及显示均未板测。
双摄引脚、电平、DVP 延时等 [板级开放条件](S2_board_adapter.md) 也未关闭。
