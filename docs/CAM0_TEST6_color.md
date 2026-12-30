# CAM0 TEST6 A：显示端颜色诊断

本版只有 FPGA 标准色卡，绕过摄像头、DVP、RGB565、帧 RAM 和 DDR，不做模式切换。
先隔离显示端，再与原 TEST5 的稳定 `BARS`、`LIVE` 画面比较。TEST5 与 TEST6 是不同的
物理实现，不能作为严格同一布局的三模式对照。未修改 TEST5 的采集、自动白平衡、增益或位流。

## 位流与试用

- [FPGA_v1_CAM0_TEST6_RGB888_LAB_R1.sbit](../build_runs/iq_cam0_preview_test6_bit_lab_r1/FPGA_v1_CAM0_TEST6_RGB888_LAB_R1.sbit)，2,101,696 字节，
  SHA-256 `02CB6D86D14E575A2939CB38076A2DA9F741ABEFF110D83ED2EB25B40CE7DA65`。
- [导出结果及有效配置](../build_runs/iq_cam0_preview_test6_bit_lab_r1/result.json)：PGL50H/-6/FBG484、CRC 开启，
  配后未用端口弱下拉，未生成 `.bin`。仅适用于已用 TEST1/TEST5 出图的同一板卡、原接线及稳定供电后的短时诊断。
- PDS `Tools → Configuration → Boundary Scan → Scan Device`，确认是 PGL50H。
  在 FPGA 本体 `Assign New Configuration File` 选择文件，再执行 `Program`；不选 Flash。
  相机可以维持原接线，无需更换接口、带电插拔或遮挡。回退用[原 TEST5 位流](../build_runs/iq_cam0_preview_test5_bit_lab_r1/FPGA_v1_CAM0_TEST5_PAGE_CHECK_LAB_R1.sbit)。

1280×720 静态画面从上到下：

| 像素行（含首尾） | 应显示的内容 |
| --- | --- |
| 0–159 | 黑、白、红、绿、蓝、黄、青、品红八块，顺序从左到右。 |
| 160–255 | 低亮度中性灰，RGB 三通道均为 0、4、8、12、16、20、24、32。 |
| 256–351 | 中高亮度中性灰，三通道均为 48、80、112、144、192、235、248、255。 |
| 352–543 | 红、绿、蓝三条独立渐变，每条从左端 0 到右端 255。 |
| 544–719 | 均匀深灰 `(24,24,24)`，不会主动闪烁或移动。 |

优先直接看屏幕，保留同一个 HDMI 输入和显示设置，手机照片只作辅助。
白或灰阶也偏色时，先查 FPGA HDMI 输出之后的映射、MS7210、HDMI 和显示器；
正常时只降低这些环节在此码型下的嫌疑，再看 TEST5 稳定彩条与实景是否同样偏色。
深灰有随机亮点时，相机、DVP 和帧 RAM 不是本次亮点来源。相邻灰阶合并提示检查范围、
黑电平或显示增强，不能仅凭肉眼签核 0–255/16–235。偏色、暗光噪点和随机闪绿分别记录。
黑屏先区分显示器“无信号”与有信号全黑；同接线回退 TEST5 对照，不换电平或采样沿。

## 颜色链路证据

- 随板 OV5640 表 7-15 的 `4300=60` 是首字节 `{B[4:0],G[5:3]}`、次字节
  `{G[2:0],R[4:0]}`，`501F=01` 选择 ISP RGB。TEST5 高字节先拼，写 RAM 前交换红蓝一次，
  16 位原样保存；指纹的反交换不在视频路径。显示端红蓝补 3 个零、绿补 2 个零；
  对理想截断的中性灰，绿可较红蓝高 0 或 4 个码，不能据此归因实景偏绿或随机亮点。
  TEST6 直接发 RGB888，包括 `FF/FF/FF`，没有此扩展。
- 随板硬件手册表 3-7 及 MS7210 Register Map B/0 默认映射与 RTL 一致：
  `R→D23..16`、`G→D15..8`、`B→D7..0`。写表与 TEST1/TEST5 同哈希，
  未主动写 `0080/0081` CSC 字段，`0508[7:6]` 默认 RGB。现有 AVI 字节声明 RGB、
  量化字段为默认值，未明确声明全或有限范围。不能由写表确认实物 CSC 旁路、
  HDMI 正在发送的包或显示器对范围的解释。
- FPGA 仍在下降沿发 RGB/同步；B/0 §11 图 4 的接收模型以 M22 上升沿计。
  写表的 `1281=04` 有 PA 时钟反相描述，不能据此反推实际 SDR 引脚采样
  和内部锁存关系。接收模型未纳板线偏斜、抖动和实装配置，不是板级签核。

## 本次离线验证

[PDS 输入与哈希](../build_runs/iq_cam0_preview_test6_pnr_r1/input_manifest.json) ·
[双角 STA](../build_runs/iq_cam0_preview_test6_pnr_r1/prj_tasks/pnr_1/report_timing/hdmi_test6_top.rtr) ·
[ModelSim 日志](../build_runs/iq_cam0_preview_test6_sim_r1/simulate.log)。

- 同哈希 PLL、光栅、TX 初始化、复位和有效 FDC（对 TEST1）。对照 TEST1 和 TEST5 的 32 个
  共用端口，球位、方向、电平标准、驱动、沿速、偏置一致。最终封装针表与 TEST1 同哈希；
  24 路 RGB 均置于输出 I/O 寄存器，8 个原恒零低位现在也参与动态时序检查。
  T12 和 DVP 首拍不进入 TEST6，位置对照不适用。未启用任一摄像头、DDR 或 HDMI RX。
- ModelSim 逐点比对两帧 1,843,200 个有效像素，并检查全光栅、下降沿、消隐、失锁清空、
  恢复及 TX 首笔写重启，0 错误、0 警告。没有实物 MS7210、外部采样或收端颜色验证。
- PDS 2025.2 完成编译、综合、映射、布局布线，最终零未布线。慢、快角
  setup/hold/recovery/removal/脉宽最差余量分别为
  `11.044/0.195/98.526/0.723/11.952`、`11.487/0.136/98.904/0.546/12.256 ns`。
  两角 RGB24、HS、VS、DE 全部 27 端点均受接收模型检查。无 STA 例外；
  CDC 仅原 SDA 两级同步器 `CDC-3 Safe`。I²C SDA 输入及 SDA/SCL/复位输出未建板外延时，
  共用脚和默认端口属性提醒与 TEST1 相同。资源为 352 LUT、250 FF、0 APM、
  0.5 DRM（TX 寄存器表 ROM，非帧缓存）。真实板测未执行。

```powershell
.\bringup\build_official.ps1 -Hdmi720 -HdmiTest6 -RunName <new-pnr-run>
.\bringup\hdmi720\sim.ps1 -FromRun <new-pnr-run> -RunName <new-sim-run>
```

固定候选导出入口为 `bringup/preview/export_d_lab.ps1 -Test6`，只接受本次已复核的实现与仿真哈希。
