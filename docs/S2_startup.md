# S2.3 摄像头启动依据与分步验证

日期：2026-12-20。当前最小增量为 **S2.3a 独立 RESETB 启动控制**，
不连接板级顶层，不实现 DDR、显示或 OSD，不操作硬件。

## 1. 只读检查与历史记录

本轮检查 Git，旧目录已有修改和未跟踪文件，均保留，不修改旧工程。
阅读 README、PDS_ModelSim、S2_capture、S2_sccb、S2_init，
以及板级、初始化、采集、POR、reset_sync、cdc_bit_sync 源码。

已读取下列旧运行的结果 JSON、输入清单和仿真日志：
`s2_init_sim_r2`、`s2_init_map_r1`、
`s2_init_baseline_regression_r1`、`s2_init_capture_regression_r1`、
`s2_init_sccb_regression_r1`。
上述记录为 PASS；关键七个 RTL 文件与这五个快照的哈希一致。
这是本轮读取历史证据，不是本轮重新运行通过。

## 2. 启动依据表

资料根目录记为 `D:\BaiduNetdiskDownload\盘古50K开发板`。
下表 PDF 页码为从 1 开始的文件页码；图纸事实不等于实物确认。

| 项目 | 依据路径与位置 | 已确认的资料内容 | 未知项与实现边界 |
| --- | --- | --- | --- |
| 传感器 | `4_IC_datasheet/OV5640/DOUBLE-DVP-OV5640-1113.pdf` 第 1 页；`1_Demo_document/实验例程说明篇/10_OV5640双目摄像头实验例程v1.pdf` 第 1、5 页 | 配套双摄模块为 Double_OV5640，J4/J5 各一路 | 用户实物型号/版本尚未板测，继续按旧代码 OV5640 假设 |
| 命名 | 旧 `rtl/board/fpga_gsv1_top.v`；模块图 J17 | 图纸 CAM1 对应历史 cmos1，图纸 CAM2 对应历史 cmos2 | 新逻辑 CAM0/FRONT=cmos1，CAM1/REAR=cmos2；不能把图纸 CAM1 误写为后摄 |
| 电源 | 模块图 U4/U6、R25/R27/R28 和 R30/R32/R33 | 每路 RT9011 由 A3V3 供电；AVDD/DOVDD=2.8V、DVDD=1.5V 标称；EN 未引至 J17 | 未找到 FPGA 电源控制/PGOOD；真实上电斜率、轨顺序、稳定时间未知，RTL不能保证模拟电源时序 |
| 电源顺序 | `4_IC_datasheet/OV5640/OV5640_DataSheet.pdf` 第 29～30 页，2.7.2/图2-4 | 外部 DVDD 场景要求 DOVDD、AVDD、DVDD 顺序；DVDD 稳定后至少5ms，之后至 RESETB 释放至少1ms | 模块图有外部1.5V，但不足以证明实物满足顺序；本步只在外部 power_ready 后增加等待 |
| 物理 XCLK | 模块图 U27/R153 和 J4/J5 pin13 | U27 标称24.00MHz，OE/ST上拉；同一 XCLK 网络接两路；未引至J17 | 振荡器实际起振/频率/完整性未知；不生成 FPGA XCLK，不把共同XCLK当作双PCLK同相 |
| 旧 camera_clk | 旧 `rtl/board/m364_ref_dividers.v`、顶层 u_ref_div/coms1_reg_config | 50MHz二分频25MHz，用于CAM0配置逻辑 | 不是物理 XCLK，不能据此修改传感器 PLL 或宣称输入25MHz |
| PWDN | 模块图 J4/J5 pin8、R6/R5 | PWDN各以4.7k下拉至GND；J17无PWDN网络 | FPGA无已确认可控线路；不能照搬“FPGA拉高再拉低PWDN”，本步无PWDN输出 |
| RESETB | 模块图 J4/J5 pin6、J17 pin12/35；数据手册第31页2.8 | RESETB低有效，硬复位低脉冲至少1ms；两路独立 | 旧约束cmos1_reset=W10、cmos2_reset=AB4与新S1一致，但本步不新增板级连线或约束 |
| 初始化前等待 | 数据手册第28～31页2.7/2.8；应用指南第10页3.1.1 | XVCLK至少提前1ms；RESETB释放至寄存器访问至少20ms | RTL仅处理就绪声明和时钟周期等待，不检测物理电压/频率 |
| 旧延时模块 | 旧 `rtl/reuse/power_on_delay.v` 和顶层 power_on_delay_inst | 旧计数约5.24ms、1.31ms、20.97ms，但reset_n绑1且PWDN输出悬空 | 无确定复位初态，不原样迁移；旧PWDN逻辑不代表真实硬件PWDN被控制 |
| 采样/IO | 旧摄像头约束与新DVP模块 | 旧约束部分数据脚同时写VCCIO=3.3和LVCMOS12；新模块上升沿采样 | 未签核；不照搬电气/输入延时约束，RGB/BGR、实际帧率及采样裕量仍待核实 |

已提取文本并目视核看完整模块图及外部 DVDD 启动图。
原始图像存于 `build_runs/s2_startup_evidence_r1/`，仅作本轮阅读证据；
正常构建不访问资料根目录或旧工程。
应用指南第12页的软件复位地址描述与正式数据手册不一致；
本步采用正式数据手册的硬件时序，不改已验证的软件初始化表。

三份主要资料的 SHA-256（仅用于标识阅读版本，不作为构建输入）：

```text
DOUBLE-DVP-OV5640-1113.pdf
B306D0B407BFF5975E975741422F09C5274BB2DE7702D0D7BEA7456827A7B592
OV5640_DataSheet.pdf
C314BD8CBAE376E1EA215B20501DCBE9BA86777D359EF7F1F2F9C807B41BF4D1
OV5640_AF_Imaging_Module_Application_Guide_(DVP_Interface).pdf
D709BDF8DC26AD2608759B4DFB4BC083DA409F7D3DC7074C47C6B6BFA9D81AD8
```

## 3. 第一个最小改动范围

新增 `rtl/capture/camera_startup_ctrl.v`，每路独立实例化：

```text
power_ready && xclk_ready（已在控制时钟域限定的持续电平）
  -> 电源就绪后再等至少5ms，RESETB保持低
  -> 再等至少1ms，RESETB保持低
  -> 释放RESETB
  -> 再等至少20ms
  -> startup_ready保持高
任一前提丢失 -> 下一控制时钟撤销startup_ready并重新拉低RESETB
前提恢复 -> 重新完整等待，不恢复旧计数进度
```

`clk` 必须独立于摄像头 PCLK，并持续运行；`reset_n` 异步断言、
须在控制域同步释放。`power_ready` 和 `xclk_ready` 不得接未经同步的
异步信号，也不得在缺少依据时绑1；它们是板级适配层未来应提供的
**就绪声明**，不是本模块测得的硬件状态。不得用等待周期替代电源轨顺序验证。
当前只由测试台提供声明，不声称完整板级上电控制已经完成。

等待使用 `ceil(CLOCK_HZ/1000)` 换算1ms，固定5/1/20ms下限；
不采用缩短等待的仿真模式。控制周期舍入和状态转换可增加等待，
不会把这些数值解释为预警阈值、断流预算或系统总时延。
`sensor_reset_n` 是请求输出，不是传感器引脚反馈。

前提丢失为控制域同步处理，不承诺停掉控制时钟仍能撤销输出。
全局 `reset_n` 断言则异步清除输出。
前提恢复后控制器自动重新计时，但已失败的 `camera_ov5640_init`
仍需单独复位和新 start；本步不隐藏这个契约，也不实现自动重试策略。

新增独立 `Startup` 构建/仿真目标及静态检查，默认仍为 Baseline；
改动公共脚本后须回归 Baseline、Capture、Sccb、Init 四套。
不修改已有DVP、SCCB、初始化、复位或CDC RTL，不改默认工程、约束和厂商IP。

`phase` 编码：0等待声明、1电源稳定等待、2复位保持、3复位释放后等待、
4启动前提就绪。就绪不代表ID、寄存器配置或采集成功。
接口和时钟频率声明必须由后续板级适配层保证，不是即插即用的硬件入口。

本轮文件改动：

| 文件 | 原因与影响范围 |
| --- | --- |
| `rtl/capture/camera_startup_ctrl.v` | 新增独立复位时序，不实例化摄像头初始化或采集器 |
| `sim/camera_startup_tb.v` | 公共端口自检，四组参数、完整等待和故障恢复 |
| `project/startup.json` | 独立构建源清单，不引入板级约束 |
| `scripts/build.ps1`、`setup_modelsim.ps1` | 增加Startup目标/套件和必需PASS标记，默认不变 |
| `sim/modelsim_compile.do`、`modelsim_run.do` | 增加Startup独立依赖和有限波形记录，不记录50MHz全时钟 |
| `tests/test_startup.py` | 新增3项隔离、接口和测试入口静态检查 |
| `tests/test_capture.py`、`test_sccb.py`、`test_init.py` | 更新合法套件列表断言，原检查不删除 |
| `README.md`、`docs/PDS_ModelSim.md`、本文 | 补入口、证据、未知项和未完成范围 |

## 4. 后续独立增量

1. S2.3b：每路PCLK复位同步释放、配置/使能控制CDC；普通禁用不能
   简单当异步复位，否则会清掉采集器的 ERR_ABORT 帧末结果。
2. S2.3c：独立系统时钟监测PCLK/帧活动，明确采样方法、混叠限制、
   超时预算和复位后的统计语义，不冻结实物断流阈值。
3. S2.3d：复用真实SCCB引脚模型联动两路初始化与异步PCLK采集，
   验证单路失败隔离、错时就绪、半帧撤销、复位及PCLK停启；
   停钟时未完成帧的丢弃必须由系统域失效机制保证，不能等不存在的PCLK。
4. 独立验证完成后，再单独设计板级适配、真实启动声明来源和约束。

帧结果/多位统计不使用逐位电平同步器；其跨域握手与一致性另行实现。
硬复位取消未完成帧，不保证产生 PCLK 帧末脉冲；将来DDR消费者必须在
流失效/复位时丢弃未发布事务，不能继续使用旧好帧状态。

## 5. 验证状态

| 项目 | 本轮状态 |
| --- | --- |
| 源码/资料/旧证据只读核对 | 已完成 |
| 独立启动RTL与自检 | 已实现，四组实例各有PASS标记 |
| Python静态检查 | 27项通过，不等于HDL仿真 |
| 首轮Startup RTL仿真 | PASS，`build_runs/s2_startup_sim_r1` |
| 中途丢失前提扩展测试 | PASS，`build_runs/s2_startup_sim_r2`，五个PASS标记，0错误/0警告 |
| Compile/Synthesize/Map | PASS，`build_runs/s2_startup_map_r1`，输入哈希未变化 |
| 本轮Baseline回归 | PASS，`build_runs/s2_startup_baseline_regression_r1` |
| 本轮Capture回归 | PASS，`build_runs/s2_startup_capture_regression_r1`，含两路完整720p合成输入 |
| 本轮Sccb回归 | PASS，`build_runs/s2_startup_sccb_regression_r1` |
| 本轮Init回归 | PASS，`build_runs/s2_startup_init_regression_r1`，原18个引脚级用例 |
| 启动模块静态CDC范围审查 | 无内部跨域；要求输入归属控制域，不构成系统CDC签核 |
| 初始化/PCLK使能CDC、停钟监测和双路联动 | 未实现，本轮不标记S2.3整体完成 |
| CDC完整审查、综合网表功能、布局布线、时序验收 | NOT_RUN |
| 真实电源/XCLK/双摄、DDR/显示、GUI波形及烧录 | NOT_RUN |

四套回归均为PDS正常退出、必需标记齐全、ModelSim 0错误/0警告。
Startup四组参数：50MHz默认、1MHz、999999Hz声明按整周期向上取整、
1kHz（1ms=1周期）边界；后两者专用于验证算术和最小周期行为，
不是建议板级控制频率。999999Hz用1MHz测试时钟，
向上取整后仍完整满足时间下限，不据此认可实际频率声明误差。
在每个有效阶段中途分别撤销power_ready和xclk_ready，检查立即在下一
控制边沿撤销就绪/拉低复位，随后必须重新完整计时。
全局复位另检查边沿间异步断言、已就绪及RESETB释放后再复位恢复。
测试不通过层次引用驱动DUT内部状态，不用假初始化器或假DDR冒充联动。
扩展仿真在475ms仿真时刻结束，不是硬件启动耗时或端到端时延。

默认单实例映射为 **67 LUT、27 FF、0 latch、0 DRM/APM/PLL**。
9个顶层IO包含内部声明和诊断端口，不是最终板级IO需求。
Map保留未约束IO/时钟告警，推断1000ns时钟不代表50MHz时序已通过。
行为仿真、综合映射、综合网表功能、P&R和板级验收分开记录；
完整厂商库/DDR模型兼容性阻断没有改变或绕过。

复现（从仓库根目录执行，每次使用新的运行目录）：

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Startup
.\FPGA_v1\scripts\build.ps1 -Target Startup -Stage Map
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Baseline
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Capture
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Sccb
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Init
python -m unittest discover -s FPGA_v1/tests -v
```

## 6. 后续增量记录

2026-12-20 已独立完成 S2.3b PCLK 复位/采集控制 CDC 与 DVP RTL 联接自检，
详见 [S2.3b 采集控制 CDC](S2_control.md)。
本页前述27项静态检查和启动轮次保留为 S2.3a 当时记录，不改写成当前结果。
S2.3b 本轮另实际重跑 Startup，目录为
`build_runs/s2_control_startup_regression_r1`，PASS、0错误/0警告。
断流监测及真实初始化到双路采集的完整联动仍待后续步骤，S2.3 未整体完成。

随后同日完成独立 S2.3c 监测与控制/DVP RTL 自检，
见 [S2.3c 断流监测](S2_watchdog.md)；本轮重跑 Startup 的
`build_runs/s2_watchdog_startup_regression_r1` 为 PASS、0错误/0警告。
上段“断流监测待做”为 S2.3b 当时记录；当前仍待 S2.3d 完整初始化联动和板级工作。

同日后续 S2.3d 已完成真实启动/初始化、控制/DVP及监测RTL的双路模块联动仿真，
见 [S2.3d 双路联动](S2_link.md)。本轮实际重跑 Startup 的
`build_runs/s2_link_startup_regression_r1` 为PASS、0错误/0警告。
保留上文历史时点；板级适配、约束与实物启动仍未验收。
