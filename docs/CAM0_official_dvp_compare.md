# CAM0 官网全分辨率对照：只替换字节拼接（2026-12-24）

**仅离线对照，不放行下载。** 官网 `CMOS1.sbit` 实物出图不等于本次
PDS 2025.2 重新布局布线的实现也通过实测。未生成位流。

## 板测观察（用户反馈）

TEST6 A 的标准白色、灰阶未见明显偏绿，底部未报告随机亮点。TEST5
彩条白色无明显偏绿，实景白纸偏绿，光照直射时噪点明显减少，面板数值未变。
没有原始像素或曝光读数；不把偏绿、暗部颗粒和历史随机闪绿认定为同一故障。

## 控制变量与复验

`-Cam0DvpOnly` 在新的 Audit 快照中用现有 `iq_dvp_aligned` 替换 CAM0
的 `cmos_8_16bit`，接入配置完成同步和锁定复位。顶层仅两行变化。
与原有 `-AlignDvp` 不同，不改 `reg_config` 或加入其他画质配方。
与 `official_cam0_audit_r3` 对照，93 份原始输入、有效 FDC、PDS 可执行文件和
最终 `route_opt_pinout_report.db` 哈希分别一致。保留官方 DDR、帧缓存及 HDMI。
这是源码级单项对照，不是同一物理布线。七种错误组合均被脚本拒绝。

从 `FPGA_v1` 执行，使用未占用的运行名：

```powershell
.\bringup\build_official.ps1 -Camera 0 -Cam0DvpOnly -RunName cam0_dvp_next
.\bringup\iq\compare_cam0.ps1 -FromRun cam0_dvp_next -RunName cam0_compare_next
```

仿真还需保留 `official_cam0_audit_r3` 的清单和 `iq_cam0_preview_test5_pnr_r2`
的原始输入。新实验的 P&R 和仿真快照均需保留。此模式不使用原画质表测试入口。

## 同源像素验证

[ModelSim 日志](../build_runs/cam0_official_dvp_compare_r1/simulate.log)：
15 份仿真输入哈希复核通过，0 错误、0 警告。同一组已寄存的合成 DVP 字节
输入官网拼接模块、替换模块和 TEST5 接收器。前两路检查帧缓存入口前的
16 位字，TEST5 另检查实际双页 RAM 读出、诊断面板叠加之前的数据。

- 行间空白 24 个 PCLK：三路各 921,600 个像素与输入一致。
- TEST5 仅缓存 57,600 个样本。读出放大后 921,600 点符合抽样预期。
  均匀灰区 51,200 点不变；单像素黑白竖纹区 230,400 点中有 115,200 点改变。
  `(80,400)` 的绿色单点放大为 4×4，`(101,400)` 的绿色单点消失。
  绿点是主动注入的，不是复现了真实故障。
- 两行反例只将行间空白换为 25 个 PCLK，官网拼接输出有 1,279 个像素不符，
  另两路为 0。未测实际摄像头行间节拍，不据此判定原厂实物发生错位。
- 不模拟成像、ISP、板外采样、DDR 读写或 HDMI 接收。抽样能解释细节损失和
  部分单点被放大，不能据此认定白纸偏绿的根因。

## 物理检查

[全链路报告](../build_runs/cam0_official_dvp_only_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)
及[构建结果](../build_runs/cam0_official_dvp_only_r1/result.json)：未布线网络为 0。
配置许可同步器识别为 CDC-3 Safe，未为它或其他路径新增时序例外。

| 检查（ns） | 官网 Audit R3 | 仅替换拼接 R1 |
| --- | ---: | ---: |
| 慢角 DDR 到显示 setup | -6.525 | -6.531 |
| 慢角 PHY recovery / removal | -5.979 / -4.864 | -5.933 / -4.863 |
| 快角 PHY recovery / removal | -3.955 / -3.004 | -3.940 / -3.002 |
| 快角 PCLK 到二分频域 hold | -0.006（3 端点） | -0.006（1 端点） |

剩余快角 PCLK 违例是 `cmos1_vsync_d0` 到 `fram_buf/wr_buf/wr_fsync_1d`。
慢角 DDR 到显示仍有 26 个 setup 失败端点。另有 43 个输入、113 个输出方向
未建外部延时。下一步单独验证 VSYNC 向二分频写域的传递与首像素对齐；
不因拼接仿真通过而放宽 DDR 或显示跨域检查。
