# PDS 与 ModelSim 联合仿真

模块级联动基线建立于 2026-12-20。2026-12-21 新增独立的
[DDR PHY 行为仿真](#16-ddr-phy-独立行为仿真)。两者都不代表完整厂商库、
双摄整机、时序仿真或板级验收。

## 1. 工具与入口

- PDS：`D:\PDS\pango\PDS_2025.2-ads`，2025.2 build 211867。
- ModelSim：`D:\Modelsim\win64`，SE-64 10.4。
- 稳定入口：`scripts/setup_modelsim.ps1`，在仓库根目录运行。
- 不改变系统环境变量、许可证或安装文件，不生成 bitstream，不操作硬件。

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1
```

允许使用 `-PdsHome`、`-ModelsimBin` 指定安装目录；`-RunName` 指定新的快照名，
已有目录一律拒绝覆盖。每轮先调用原有 `build.ps1 -Stage Compile`，
再复制测试台、配置库和仿真选项，最后由 PDS 的 `launch_simulation`
启动 ModelSim。正常运行不读取旧工程。

## 2. 当前测试范围

综合顶层仍为 `dual_camera_top`，仿真顶层单独设为 `pds_link_tb`。
本次自定义编译只包含三个基础 RTL、两个测试台及所需的三个厂商原语，
不编译或实例化 DDR 控制器，主工程中的 DDR IP 没有被删除。

| 项目 | 验证内容 |
| --- | --- |
| `power_on_reset` | 初始复位、等待周期、单周期参数与保持释放 |
| `reset_sync` | 异步置位复位、三拍同步释放、再次复位与恢复 |
| `cdc_bit_sync` | 持续单比特电平升降、同步延迟、复位与稳定值 |
| `GTP_GRS` | 加载原始厂商模型，实例名 `GRS_INST` |
| `GTP_BUF`、`GTP_INV` | 原始厂商模型的高低电平及恢复检查 |

`pango_sim_libraries/usim` 仅含上述三个原语，不是完整 Logos 库。
空 `vsim` 目录不是布局布线后仿真库；空 `DDR3_50H` 映射用于保持
PDS 的设计库名称一致，不含 DDR 替代模型，也不构成 DDR 验证。
数字 RTL 仿真不能证明亚稳态可靠性，CDC 物理签核仍为 NOT_RUN。

## 3. 文件与影响

| 文件 | 作用与影响 |
| --- | --- |
| `scripts/setup_modelsim.ps1` | 新建隔离快照、启动 PDS、校验日志、记录结果；不改 RTL |
| `project/modelsim.tcl` | 添加测试台、编译选定厂商原语、配置并启动行为仿真 |
| `sim/pds_link_tb.v` | 原语自检并实例化已有 `reset_cdc_tb` |
| `sim/modelsim_compile.do` | 只编译当前模块测试的真实依赖，不编译无关 DDR 源 |
| `sim/modelsim_run.do` | 加载测试顶层、记录信号、批处理退出或 GUI 波形设置 |
| `tests/test_modelsim.py` | 无旧目录依赖、明确模块范围、拒绝覆盖的静态检查 |

实际厂商模型直接来自本机 PDS 安装，未修改。快照中的
`input_manifest.json` 记录设计与 Tcl 输入；`modelsim_manifest.json`
补充测试脚本哈希、ModelSim 版本、可执行文件和入口脚本哈希。

## 4. 结果与证据

首次无错误的 PDS 联动运行：`build_runs/pds_modelsim_r6/`。
脚本最终复跑目录：`build_runs/pds_modelsim_r7/`，PDS 退出码 0，
两个测试 PASS，仿真结束为 0 错误、0 警告。
`python -m unittest discover -s FPGA_v1/tests -v` 共 12 项静态测试通过；
这些静态测试不代替上面的 HDL 仿真。

每轮检查以下文件，不把早期失败轮次当成通过证据：

- `FPGA_v1.pds`：PDS 生成的实际工程，已保存仿真顶层、路径和自定义脚本。
- `pds_modelsim.log`：PDS 调用、原语编译及仿真完成记录。
- `sim/behav/run_behav_simulate.log`：ModelSim 编译、加载及测试输出。
- `modelsim_result.json`：联合仿真结果及 DDR、时序、板测的明确范围。
- `result.json`：仅表示前置 PDS Compile 的结果，其功能仿真字段不是后续联动结果。

通过条件包括 PDS 退出码 0、完成标记、两个 PASS 标记、三个 `usim`
原语实际加载、无 Error/Fatal，以及 `Errors: 0, Warnings: 0`。
通过时测试台在 236 ns 完成。此时不报告摄像头帧率、DDR 帧发布率、
画面更新率、端到端时延或双摄资源占用。

## 5. 图形界面

在 PDS 打开通过轮次的 `FPGA_v1.pds`，不要打开 `simulation_driver.pds`。
`Project -> Project Setting -> Simulation` 中应保留：

| 配置 | 当前值 |
| --- | --- |
| ModelSim 执行目录 | `D:/Modelsim/win64` |
| 编译库目录 | 对应快照的 `pango_sim_libraries` |
| 仿真顶层 | `pds_link_tb` |
| 自定义编译脚本 | `testbench/modelsim_compile.do` |
| 自定义仿真脚本 | `testbench/modelsim_run.do` |

然后使用 `Run Behavior Simulation`。脚本已设置 GUI 模式显示波形并在
`$finish` 停住，批处理模式自动退出；图形界面路径及波形效果**尚未实测确认**。
本次桌面自动化激活 PDS 两次返回 `failed to activate captured window`，
因此只确认命令行联动通过，不据此判断 PDS 本身的 GUI 有故障。
不要在已验证快照里修改源码；新增测试应修改源目录后另建快照。

## 6. 阻断项与后续

1. 完整库编译未通过：`pds_modelsim_r2/pds_modelsim.log` 记录部分
   HSST 厂商模型出现 `syntax error in protected region`。加入 `-sv`
   的单文件兼容性检查仍失败，未据此断定唯一根因。
2. 原有 DDR `.vp` 源在本机 ModelSim 10.4 自动编译时也出现同类错误。
   `pds_modelsim_r3/` 虽打印测试 PASS，但同时有编译错误，整轮作失败处理。
3. 上述失败针对综合 `.vp` 来源。随板例程另有 `sim_lib` 及 DDR3 存储
   模型，可走第 16 节的独立入口；不修改受保护模型，不用空壳代替 PHY。
4. `-FullLibrary` 仅保留用于后续环境匹配后的正式全库重试，当前不是默认路径，
   也不能因本次三个原语通过而标记全库通过。
5. 当前可继续为摄像头初始化与采集等自研模块增加独立测试；
   DDR 校准、帧缓存和双摄并发另行验收，P&R、时序与板级测试未执行。

设置依据为本机 PDS `doc/UG990003_Simulation_User_Guide.pdf`，
以及本机 `compile_simlib`、`launch_simulation` 的实际帮助与执行结果。
未照搬其他板卡的器件、引脚、库或历史流程。

## 7. S2.1 采集测试入口

前述默认入口为 `-Suite Baseline`，仍运行原有 `pds_link_tb`。
S2.1 新增显式选择：

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Capture
```

此模式使用 `project/capture.json` 独立构建 `camera_dvp_rx`，
仿真顶层为 `camera_capture_tb`，并非板级 `dual_camera_top`。
共用脚本按套件选择源码和必需 PASS 标记；Capture 不依赖厂商原语，
启动器仍准备前述三个原语库，但不把它们记为该套件的已测试功能。
图形界面设置的代码已适配两种顶层，GUI 实测仍为待验证。
为限制波形文件大小，只记录两路小尺寸异常测试信号，
两路 1280×720 几何自检不记录完整波形；像素逐项比较仍执行。
具体用例与范围见 `S2_capture.md`。

## 8. S2.2a SCCB 测试入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Sccb
```

此模式使用 `project/sccb.json`，综合顶层为 `camera_sccb_master`，
仿真顶层为 `camera_sccb_tb`。在两条独立开漏总线上检查读写协议、
逐字节 NACK、超时、SCL 延展、复位和恢复，并额外检查宽计数器。
脚本必须收齐两路总线、两个宽计数测试及总测试共五个 PASS 标记。
不包含传感器寄存器表或 ID/配置成功判定，不启动真实摄像头。

`build_runs/s2_sccb_sim_r2` 的五个标记齐全，0 错误、0 警告；
修改共用脚本后已通过 Capture 和 Baseline 回归。
详见 `S2_sccb.md`。默认入口仍为 Baseline，厂商完整库和 DDR 仿真阻断不变，
未修改或分析受保护模型的内部内容，GUI 波形仍未实测。

## 9. S2.2b 初始化测试入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Init
```

此模式使用 `project/init.json`，综合顶层为 `camera_ov5640_init`，
仿真顶层为 `camera_init_tb`，测试源码包含 `ov5640_sccb_model.v`。
引脚级行为模型检查双次 ID、全表写入与完整等待、关键寄存器回读、
总线和数据故障、启动条件丢失与复位恢复；不是完整 OV5640 图像/电气模型。
当前入口必须收齐用例 0～25 和总测试的 27 个 PASS 标记；
新增 DVP 模式、MIPI PHY 下电及输出使能等掩码比较。
只记录两路正常实例的部分外部信号，避免记录模型的大寄存器数组。

`build_runs/s2_init_sim_r2` 是早期 18 用例与总 PASS 的历史记录。
`build_runs/s2_dvp_pad_readback_init_r1` 通过当前 26 用例及总 PASS，
0 错误、0 警告；受影响套件及本轮基础回归见 `S2_init.md`。
真实电源/RESETB/XCLK 时序、配置就绪到 PCLK 的控制 CDC、
双摄实物以及综合后原语功能均未验证。
默认仍为 Baseline，未改变完整厂商库/DDR 仿真阻断。
具体文件、接口和验收范围见 `S2_init.md`。

## 10. S2.3a 启动测试入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Startup
```

此模式使用 `project/startup.json`，综合顶层为 `camera_startup_ctrl`，
仿真顶层为 `camera_startup_tb`，只编译启动控制器和对应测试台。
四组独立参数实例覆盖50MHz默认宽计数、1MHz、非整千赫兹向上取整、
1kHz单周期等待边界；全部执行完整5/1/20ms等待，不使用加速模式。
测试在每阶段中途分别撤销两种就绪声明，并检查异步复位、重启和保持。
必须收齐四个实例及总测试共五个PASS标记，且0错误/0警告。

`build_runs/s2_startup_sim_r2` 已通过；本轮重跑 Baseline、Capture、
Sccb、Init 四套均通过，不与先前历史记录混写。
默认入口仍为 Baseline，独立快照、哈希及拒绝覆盖机制保持不变。
Startup无厂商原语实例，预备的三个原语库不构成该套件原语功能验收。
未联动初始化或DVP，不代表PCLK CDC、实际电源/XCLK、双摄板级或时序验收。
GUI波形未验证，DDR仿真模型阻断未处理。详见 `S2_startup.md`。

## 11. S2.3b 采集控制测试入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Control
```

此模式使用 `project/control.json`，综合顶层为 `camera_capture_ctrl`，
只映射控制器、复位和电平同步器；仿真顶层为 `camera_control_tb`，
额外编译已有真实 `camera_dvp_rx.v` 进行联接，不修改 DVP。
三组独立时钟比自检覆盖复位释放、半帧丢弃、普通禁用中止、
停钟期间短撤销、禁用与VSYNC同沿以及硬复位恢复。
第三组仅为快速 PCLK 辅助测试，不代表第三路摄像头。
必须收齐 `camera_control_case_0`～`2` 与总测试共四个 PASS 标记。

最终 `build_runs/s2_control_sim_r2` 通过，0错误/0警告；
本轮实际重跑 Baseline、Capture、Sccb、Init、Startup 五套也全部通过，
目录为 `s2_control_<套件小写>_regression_r1`。
默认仍为 Baseline，现有独立快照、输入哈希和拒绝覆盖机制保留。
Control 不实例化厂商原语，不因预备三个原语库而记为其功能已验证。

配置就绪是合成输入，未联动真实启动/初始化RTL、断流看门狗或板级接口；
不包含像素/帧结果跨域、DDR、显示、物理双摄和时序签核。
完整库/DDR模型阻断不变，GUI波形未实测。详见 `S2_control.md`。

## 12. S2.3c 断流监测测试入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Watchdog
```

使用 `project/watchdog.json`，综合顶层为 `camera_stream_watchdog`，
仅映射监测器及复位/同步器；仿真顶层为 `camera_watchdog_tb`，
额外编译已有 `camera_capture_ctrl.v` 和 `camera_dvp_rx.v` 做双路联接。
必须收齐两路用例、limits、isolation和总测试共五个 PASS 标记。
第三个辅助实例是快速 PCLK/预算边界测试，不是第三路物理摄像头。

最终 `build_runs/s2_watchdog_sim_r4` 通过，0错误/0警告；
本轮实际重跑原有六套，目录为 `s2_watchdog_<套件小写>_regression_r1`，
均干净通过。默认仍为 Baseline，快照/哈希/拒绝覆盖机制保留。
未使用厂商原语的套件不因预备原语库而标记原语功能已验收。

本步发现公共脚本原先只搜索任一干净摘要，可能漏掉最终警告。
现在 `Assert-CleanModelsimSummary` 检查全部摘要；已通过实际函数反例测试，
并实际拒绝 r1 的22条警告日志。r1自动结果虽曾为true，不列作干净通过；
r3 是旧 RTL 被新增停钟保持判定用例检出的预期失败，最终 r4 已修复。
原快照均保留，完整迭代说明见 `S2_watchdog.md`。

预算是外部控制域输入，测试值不是实物阈值；进展脉冲不能当成 FPS。
未联动真实初始化/启动，不自动恢复摄像头，不含 DDR/显示/板级/时序验收；
完整厂商库与 DDR 模型阻断及 GUI 待验证状态不变。

## 13. S2.3d 双路联动测试入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite CameraLink
```

使用 `project/camera_link.json` 包装九个已有真实RTL，
仿真顶层为 `camera_link_tb`，复用 `ov5640_sccb_model.v`。
两路各自拥有真实启动、初始化/SCCB、控制、DVP及监测实例；
测试使用合成电源/XCLK声明、独立不同速率PCLK和4×3图像，
不跳过完整启动等待或两次100ms表内等待。
正常和后路错误ID两个场景覆盖错时就绪、故障隔离、半帧撤销、
停钟撤销、启动前提丢失及单路公共复位恢复，持续逐周期检查另一侧健康。
必须收齐六个场景、两个case和总测试共九个PASS标记。

2026-12-20 本轮实际运行 `build_runs/s2_link_sim_r2`，
九个标记齐全，所有完成摘要均0错误/0警告。
原有七套也实际重跑通过，目录为 `s2_link_<套件小写>_regression_r1`；
37项Python静态/脚本测试通过。八轮输入清单均已核对当前文件及快照哈希。
r1未含最终持续健康断言，不作为最终版本通过证据。

此入口的PDS Compile顶层仍为 `camera_ov5640_init`，只准备仿真快照，
不是双路综合入口；`build.ps1 -Target CameraLink` 拒绝Synthesize和Map。
没有新增生产RTL或板级连接，不报告联动整体资源、物理CDC或时序通过。
没有像素/描述符CDC、DDR业务、显示或真实双摄验收；完整库/DDR模型阻断不变。
默认仍为Baseline，GUI波形未实测，未烧录。详见 [S2.3d 双路联动](S2_link.md)。

## 14. S2.4b 生产前端封装测试入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Frontend
.\FPGA_v1\scripts\build.ps1 -Target Frontend -Stage Synthesize
```

`project/frontend.json`以 `camera_frontend` 为独立可综合顶层；
`camera_frontend_tb`复用联动激励/计分板，两个通道实际实例化生产封装，
默认CameraLink分支不变且仍Compile-only。
前后不同PCLK、错时配置、单路失败隔离、撤销/停钟/复位恢复、监测预算、
显式电源/XCLK声明与诊断透传共11个必需标记，最终 `s2_frontend_sim_r5`
所有摘要0错误/0警告。本轮原八套实际重跑，最终目录为
`s2_frontend_<套件小写>_regression_r2`，均通过；44项静态检查通过。

正常IO插入独立综合 `s2_frontend_synth_r2` 通过；默认S1 Map亦回归通过，
但封装自身直接Map失败，不能混称其通过。不插入IO实验虽综合退出成功，
网表复查发现SCCB/后续采集逻辑常量化，已撤回，旧实验结果不作为验收。
最终Frontend目标主动拒绝Map，待单独设计有真实端口消费/诊断的验证外壳。
失败轮次、最终哈希、CDC连接边界及NOT_RUN见 [S2.4b 前端封装](S2_frontend.md)。
未接板级、未改有效约束或厂商模型；没有DDR/显示或真实双摄验收，未烧录。

## 15. S2.4c 独立观测外壳入口

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite FrontendProbe
.\FPGA_v1\scripts\build.ps1 -Target FrontendProbe -Stage Map
```

新目标完整复用前端，以控制域/PCLK域各一个32位组合窗口消费全部观测输出。
不是一致快照、像素传输、CDC或ARM协议，不改变原Frontend的Map保护。
正常IO插入 `s2_probe_map_r1` 的Compile/Synthesize/Map均通过，
单前端及观测mux为1222 LUT、704 FF、1 APM、1 DRM9K、155 IO。
未约束时钟/IO告警保留，不据此验收时序或板级引脚。

最终 `s2_probe_sim_r3` 在双路均健康后注入单侧故障，覆盖所有窗口、
停PCLK短撤销/恢复、中止、监测超时/预算、启动声明丢失及公共复位，
9个标记齐全、所有摘要0错误/0警告；r1测试台采样失败记录及r2中间轮保留。
本轮实际重跑原九套 `s2_probe_<套件小写>_regression_r1` 全部通过，
默认S1 Map回归及49项静态检查通过。
独立证据位于 `build_runs/s2_probe_tool_evidence_r1/`。
未改原生产RTL/模型/约束，未板级集成、P&R、正式CDC/时序验收或烧录。
完整窗口表、验证范围及下一步见 [S2.4c 前端观测外壳](S2_frontend_probe.md)。

## 16. DDR PHY 独立行为仿真

从随板 `2_Demo/07_ddr3_test.rar` 读取 `sim/modelsim/sim_file_list.f`，
使用清单指定的 `sim_lib` 及存储行为模型。归档 SHA256 为
`D2466863A4EE792AA45AC51F2421D40BAD2303A9C270218742AB8699FA57F667`。
使用 PDS 2025.2 原语及 SE-64 10.4，在快照内按例程的 `sim/modelsim`
工作目录编译，不把保护综合源送进 ModelSim，不改默认 PDS/ModelSim 入口。

```powershell
.\scripts\check_ddr_reference_compile.ps1 -DemoArchive $boardDdrDemo -RunName ddr_reference_next
.\scripts\check_ddr_reference_compile.ps1 -DemoArchive $boardDdrDemo -RunName ddr_diagnostic_phy_next -Diagnostic -NoVopt
.\scripts\check_ddr_reference_compile.ps1 -DemoArchive $boardDdrDemo -RunName ddr_reference_phy_next -Reference -ReferenceBenchAdapter -NoVopt -SimulationTimeoutSeconds 420
```

从 `FPGA_v1` 运行，`$boardDdrDemo` 为上述归档绝对路径。默认只编译例程。
`-Diagnostic` 改用工程的 `ddr_diagnostic_top`、两层 IP 包装文件和诊断
自检台。运行前核对包装接口代码、IDF 参数及共享明文 RTL 哈希，两颗 x16
存储模型仍用随板文件。`-NoVopt` 是本机行为仿真的显式选项，不改变生产
IP 或时序约束；仿真默认墙钟上限 300 秒，可用 `-SimulationTimeoutSeconds`
调整，超时保留为失败。

| 快照 | 实际结果 |
| --- | --- |
| `ddr_reference_compile_r1` / `r2` | r1 因工作目录未找到相对 include；r2 用正确目录编译 0 错误、0 警告。没有展开或运行该例程。 |
| `ddr_diagnostic_phy_sim_r1` / `r2` | 分别因 IDF 参数顺序比较误判、自检延时语法编译失败；均未通过。 |
| `ddr_diagnostic_phy_sim_r3` / `r4` | r3 默认优化时第二个 PLL 模型出现 Infinity/NaN、`vsim-8890` 和 `SIGILL`；r4 禁用优化后进入写均衡，但 90 秒墙钟预算内未完成。 |
| `ddr_diagnostic_phy_sim_r5` | 编译 0 错误、0 警告；模型锁定、校准和读回自检通过，SE-64 用时 3 分 24 秒。详细计数及告警见 [DDR-only 诊断](S1_ddr_diagnostic.md#ddr-phy-行为模型读回2026-12-21)。 |
| `ddr_reference_phy_sim_r1` | 未改的随板测试台编译通过，但展开连接了 `test_ddr` 不再提供的 `free_clk` 端口，报 `vsim-3389` / `vsim-3365`，不算原厂例程仿真通过。 |
| `ddr_reference_phy_sim_r2` | `-ReferenceBenchAdapter` 只在新快照生成测试台副本，移除已无效的 `free_clk` 连接及两个 FSDB 波形任务。原测试台、例程 RTL、复位/参考钟激励与模型保留。编译 0 错误、0 警告；仿真在 `126.853750 us` 观察到随板校准标记，结束时 0 错误、8 条仿真器告警。未为原厂 BIST 做逐拍计分，因此只验收校准观察。 |
| `ddr_diagnostic_phy_sim_r6` / `r7` | 新增对照入口后，r6 因 PowerShell 不区分变量名大小写，包装比较变量与 `-Reference` 重名，在编译前失败；重命名后 r7 重跑，锁定、校准和读回计数与 r5 一致。 |

各轮保留 `input_manifest.json`、`compile.log`、存在时的 `simulation.log`
及 `result.json`。r5 实际复核 114 项快照输入哈希一致，重复运行被拒绝，
无位流。原厂对照 r2 的 104 项快照输入复核全部一致；两个快照的 73 项
共用 `sim_lib`、存储模型和原语文件哈希一致。两边都复现 4 条复位至 CKE、
20 条 `tWLS`、72 条 `tWLH` 模型告警；原厂对照与诊断版的启动激励不同，
不比较两者的绝对校准耗时，也不凭告警相同确定硬件根因。

两条独立入口均未生成位流。它们不验收实物校准、板级电气、物理 CDC、
布局布线后时序或双摄帧缓存。

`-Diagnostic -FullResetWaits` 仅为对照：在快照内通过仿真编译单元包含原
DDR 包装，临时撤销该文件的 `SIMULATION` 宏，后续源仍用随板仿真定义；
自检打印并核对两个等待参数。没有修改厂商包装文件或存储时序检查。
与同版加速组的成对日志、参数和超时边界见
[复位等待对照](S1_ddr_diagnostic.md#复位等待对照2026-12-21)。
