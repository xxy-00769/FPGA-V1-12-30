# DDR-only 首次诊断候选

默认入口仍为 `dual_camera_top`。本候选不代表 DDR 已板测，不接视频业务，
不启用两路 DVP 或 HDMI，三个外设复位输出沿用 S1 的低电平。
DDR 引脚、电气、参考和派生时钟约束、`u_DDR3_50H` 层次均沿用 S1；
既未替换 HMIC_S 1.4，也未增加时序例外。其适用条件见
[DDR PHY 审查](S1_ddr_phy_audit.md)。

## 实现范围

| 文件 | 改动、复用和边界 |
| --- | --- |
| `rtl/memory/ddr_diagnostic.v` | 把已验证的 `ddr_native_burst`、`ddr_readback_probe` 连到同一个 DDR 用户时钟域；系统域观测 PLL、初始化、往返时钟活动和锁存故障。 |
| `rtl/board/ddr_diagnostic_top.v`、`project/ddr_diagnostic.json`、`scripts/build.ps1` | 新增独立诊断顶层和入口；显式绑定真实原生接口。`AP=0` 是本候选的访问模式，不是提交确认。 |
| `sim/ddr_diagnostic_tb.v`、`sim/modelsim_{compile,run}.do`、`scripts/setup_modelsim.ps1` | 脚本化用户口应答器验证整条诊断控制和原生事务，不编译保护模型，也不模拟 PHY。 |
| `scripts/check_ddr_diagnostic_timing.ps1`、`scripts/ddr_diagnostic_timing.tcl` | 接受通过 Map 的诊断快照并拒绝覆盖已有实现；执行 P&R 和时序报告，止于 `report_timing`。 |
| `tests/test_ddr_diagnostic.py` | 核对默认入口、诊断源集合、仿真依赖及禁止生成位流的边界。 |

原诊断的 LED 逻辑编码（扩展版本见下节；不是实物亮灭验收）：

- 无故障：`{0, READBACK_PASS, CALIB_DONE, PLL_LOCK}`。读回需先看到锁定、初始化
  完成和 DDR 用户时钟往返响应，且同一个公共复位周期只发起一次。
- 故障：`{1, error_sys[2:0]}`。1 校准超时，2 用户时钟超时，3 就绪丢失，
  4 读回诊断失败，5 接口传输错误，6 无效预算。故障使通过状态撤销，不自动重试。
- 候选预算：校准 50,000,000 系统周期，时钟往返 50,000 系统周期，原生事务
  进展 1,000,000 用户周期。它们不是板级实测阈值，也不是视频性能指标。

原诊断覆盖用户地址 `0x0380`、`0x0400`、`0x2380`、`0x2400` 起始的
各 16 拍，整写后做字节掩码写和逐拍回读。只适用于隔离诊断，不能与帧存储
共享这些地址，不验证全地址空间，也不把最终写拍当作真实帧发布屏障。

## CDC 和失效行为

- 系统域与 DDR 用户域间只跨单比特电平、往返请求/应答以及复位；数据、地址
  和事务结果在用户域闭合。请求顺序改变并等待每次应答，不直接采快时钟。
- 用户域公共复位同步释放，就绪由锁定、初始化和公共复位组合控制，异步撤销、
  用户时钟域同步释放。PLL 和初始化状态分别同步到系统域用于诊断显示。
- 停钟超时在系统域生效，撤销通过状态不需要 DDR 时钟。停机请求在恢复的
  DDR 用户域经过两级同步才生效，不能当作零周期撤销。就绪仍有效时保持已
  提交的地址握手并排空在途事务；PHY 就绪丢失按原生接口失效处理。
  此处是 RTL 结构审查，不是布线后 CDC 或 PHY 复位签核。

## 本轮结果

```powershell
.\scripts\setup_modelsim.ps1 -Suite DdrDiagnostic -RunName ddr_diagnostic_sim_next
.\scripts\build.ps1 -Target DdrDiagnostic -Stage Map -RunName ddr_diagnostic_map_next
.\scripts\check_ddr_diagnostic_timing.ps1 -RunName ddr_diagnostic_map_next
```

- 首轮 `ddr_diagnostic_{sim,map}_r1`：PDS 拒绝 Verilog 顶层的 `.*`，保留失败日志。
- `ddr_diagnostic_sim_r3`：7 项通过标记、0 错误、0 警告。包含校准门控、掩码
  写读、未起钟和停钟、活动写事务在复钟后排空、不撤回 AW、就绪丢失、坏数据、
  超时、响应 ID 错误及公共复位恢复。未运行真实 DDR 仿真。
- `ddr_diagnostic_map_r2`：编译、综合和映射通过，Map 报告总计 6,609 LUT、
  4,536 FF、311 个 Distributed RAM 单元、79 IO、2 PLL、1 DLL、0 DRM。
  这是含 PHY 的诊断版数据，不是完整视频版的资源评估。
- Python 静态检查：本轮 72 项通过（含 3 项新增边界检查）。
- 公共脚本变更后，Baseline、Capture、Sccb、Init、DdrBurst 的 PDS/ModelSim
  回归均通过，独立目录为 `ddr_diagnostic_reg_<suite>_r1`。

### 布线后复核

2026-12-21 在 `ddr_diagnostic_map_r2` 完成 P&R 和 `report_timing`。最终
`prj_tasks/pnr_1/report_timing/ddr_diagnostic_top.rtr` 写明
`Some Constraints Violated`。下表来自同目录 `report_db` 的最终双角摘要，
不是布线过程中的优化数字。

| 检查 | 慢角最差余量（ns） | 快角最差余量（ns） |
| --- | ---: | ---: |
| Setup | +0.417 | +1.834 |
| Hold | +0.037 | +0.012 |
| Recovery | -3.199 | -1.128 |
| Removal | -2.940 | -1.757 |
| 最小脉宽 | +0.397 | +0.568 |

双角各有 6 组 recovery、4 组 removal 失败。慢角最差 recovery 起于
`ddrphy_training_ctrl/ddrphy_dqs_training_rstn`，到 `i_ca_group[0]` 的
`RST_TRAINING_N`（`ddrphy_clkin` → `ioclk2`）；最差 removal 起于
`ddrphy_reset_ctrl/ddrphy_dqs_rst`，到 `i_dqs_group[1]` 的 `RST`
（`sys_clk` → `ddrphy_clkin`）。均位于现有 PHY 层次，与历史 S1 的
两类违例相同，但报告余量和个别端点不同。

布线后资源表仍为 6,609 LUT / 4,536 FF；Map 的 79 个约束球位与历史 S1
一致。最终 `check_timing_summary.db` 报告无漏建节点时钟，但仍有 32 个
输入位和 78 个输出位未设置外部延时，不能签核 DDR 外部窗口。Map 保留诊断
同步链的 `PAP_ASYNC_REG`，最终时钟网络含这些同步链，`sys_clk` 与
`ddrphy_clkin` 双向仍被分析，没有引入跨域例外。这不替代物理 CDC 签核，
也不能解决 PHY 复位与训练违例。

**签核与上板：未通过。** 物理 DDR 校准、读写、移植后的时序覆盖和板测均
不能由用户口仿真或映射推出。下一步需要与本板及 HMIC_S 1.4 配置匹配的
厂商复位/训练和外部时序依据，再做最小修订及双角复核。不用假路径掩盖违例。
未生成位流，未操作板卡。

### 最终报告的离线复核

`scripts/audit_ddr_diagnostic_reports.py` 只读已完成的映射、布线及最终 XML
报告，检查慢/快角 setup、hold、recovery、removal、最小脉宽和约束覆盖。
它对失败组保留启动/捕获时钟和失败端点数，并记录输入报告哈希。不以 PDS
正常退出作为通过；报告不完整退出 2，有工具报告的失败或覆盖缺口退出 1。
即使没有报告到失败也不授予板级签核，约束适用性和实际硬件仍需独立验证。

```powershell
python scripts/audit_ddr_diagnostic_reports.py build_runs/ddr_diagnostic_map_r2
```

2026-12-21 实际复核 `ddr_diagnostic_map_r2`，没有重跑 P&R。独立记录
`build_runs/ddr_diagnostic_report_audit_r1/result.json`，退出 1，恢复了上表
慢/快角余量以及 32 个无输入延时、78 个无输出延时条目。重复指定相同输出文件
被拒绝，哈希未变。Python 全量 81 项通过，含干净报告不授予签核、漏报、违例
和覆盖缺口、总摘要失败及清单不匹配测试。原顶层、FDC、IP 和历史结果均未改。

### SSTL 与门控优先路由对照（2026-12-21）

只在独立诊断快照内生效，默认入口、原板级 FDC、RTL 和 HMIC_S IP 不变。
`UG022003 V1.6` §2.8.3 给出 SSTL 电气选型，§2.8.4 说明优先路由文件；
门控网及两个 PLL 负载来自同配置的随板例程，出处见
[DDR PHY 审查](S1_ddr_phy_audit.md)。

```powershell
.\scripts\build.ps1 -Target DdrDiagnostic -Stage Map -DdrSstlTrial -RunName ddr_sstl_next
.\scripts\check_ddr_diagnostic_timing.ps1 -RunName ddr_sstl_next
.\scripts\build.ps1 -Target DdrDiagnostic -Stage Map -DdrSstlTrial -DdrGatePriorityTrial -RunName ddr_gate_next
.\scripts\check_ddr_diagnostic_timing.ps1 -RunName ddr_gate_next
```

| 快照 | 实际结果 |
| --- | --- |
| `ddr_sstl_trial_map_r1` | 首次只换 I/O 标准，PDS `ConstraintEditor-0088` 拒绝旧 `DRIVE=8` 和 `SLEW=FAST`。未完成 Map，失败保留。 |
| `ddr_sstl_trial_map_r2` | 71 个 DDR 球位改用 SSTL，驱动为工具允许的 `7.5`，去掉不适用的 FAST。编译、综合、Map、P&R、双角报告完成；球位和 VCCIO 不变，最终 DQ/DQS 端接仍 `OFF`。 |
| `ddr_sstl_gate_priority_map_r1` | 相对 SSTL r2 有效输入只加 `ddr_ioclk_gate.rcf`。编译、综合、Map、P&R、双角报告完成；`run_route.log` 实际执行优先路由指令，列出并接受两个 `CLKOUT0_SYN` 负载。对照的布线路由数据、路由网表及最终时钟摘要文件哈希分别相同，未观察到路由变化。 |

两份独立审查 `ddr_sstl_trial_audit_r2/result.json` 和
`ddr_sstl_gate_priority_audit_r1/result.json` 均退出 1。五类检查在两个角落的
最差余量都与本页原始 DDR-only 对照表相同：每角 6 组 recovery、4 组 removal
仍失败，慢角最差为 -3.199 / -2.940 ns；仍有 32 位缺输入延时、78 位缺输出延时。
优先路由已被布线器接受，但不解决 PHY 复位/训练违例，也不补外部时序覆盖。

公共入口变更后，本次查验 `ddr_sstl_gate_reg_<suite>_r1` 四个
`modelsim_result.json`，Baseline、Capture、Sccb、Init 均重新仿真通过。
未执行真实 DDR 仿真、物理 CDC 签核或板测；未生成位流。

### 独立端接试验（2026-12-21）

`UG022003 V1.6` §2.8.3 建议对 DQ/DQS 用片内 DDR 端接；
`UG020006 V1.8` §2.2.2 提供 `PAP_IO_DDR_TERM_MODE` FDC 属性。
这里只检查工具和报告行为，不认定符合本板实际端接网络。

```powershell
.\scripts\build.ps1 -Target DdrDiagnostic -Stage Map -DdrSstlTrial -DdrTerminationTrial -RunName ddr_term_next
.\scripts\check_ddr_diagnostic_timing.ps1 -RunName ddr_term_next
python scripts/audit_ddr_diagnostic_reports.py build_runs/ddr_term_next
```

- `scripts/build.ps1` 新增显式开关，只允许在 SSTL 诊断 Map 下单独试验，
  与优先路由互斥。对照 SSTL r2，派生 FDC 仅新增 32 个 DQ 与 8 个 DQS
  球位的端接属性；原工程、约束和 PHY 不变。`tests/test_ddr_diagnostic.py`
  增加作用域检查，两种不兼容开关组合也实际执行并被拒绝。
- `ddr_sstl_termination_map_r1` 编译、综合、Map、P&R、时序报告均完成。
  最终 `route_opt_io_report.db` 确认 40 个球位从 `OFF` 变为 `ON`，79 条
  I/O 记录的其余属性均一致。这不是实际端接阻抗或信号完整性测量。
- `ddr_sstl_termination_audit_r1/result.json` 退出 1。最差余量、各检查失败组
  和覆盖计数与 SSTL r2 完全相同，未关闭 PHY 复位/训练或外部时序阻断。
  最终网表仍保留诊断的 9 条两级电平同步链与 2 条三级复位释放链；
  这是布线后结构证据，不是物理 CDC 签核，也不为 PHY 内部路径授予例外。
- Python 静态检查 85 项通过；本次 Baseline、Capture、Sccb、Init 四组
  PDS/ModelSim 回归在 `ddr_sstl_term_reg_<suite>_r1` 重新通过。
  未重新验证真实 PHY 功能、板级电气或校准读回；未生成位流，未操作硬件。

### DDR 用户时钟停转时的短暂就绪丢失（2026-12-21）

仅修改 `rtl/memory/ddr_diagnostic.v` 和 `sim/ddr_diagnostic_tb.v`。
读回通过后暂停 DDR 用户时钟，分别给 `INIT_DONE` 和 `PLL_LOCK` 注入
避开 `sys_clk` 采样边沿的 4 ns 低脉冲。旧 RTL 在
`ddr_diag_short_phy_loss_sim_r1` 漏报，仍显示 `pass=1`；失败快照保留。
新 RTL 用系统域 `ready_stretch` 异步置低、三级同步恢复，再用两级
`link_sync` 给状态机采样。个别就绪灯仍来自独立电平同步器。
`ddr_diag_short_phy_loss_sim_r2` 验证两种跌落均在时钟看门狗超时前
锁存 `ERR_LINK=3` 并撤销通过，复钟后不重试。`DdrDiagnostic` 及
`ddr_diag_short_phy_loss_burst_reg_r1` 的 `DdrBurst` 回归均为 0 错误、
0 警告；全量 87 项 Python 静态检查通过。4 ns 是 RTL 注入值，
不代表实物能捕获该宽度或任意短的脉冲。

`ddr_diag_short_phy_loss_map_r1` 实跑编译、综合、Map、P&R 和双角报告。
沿用端接试验，生效的 FDC、顶层和 HMIC_S 输入不变。Map 为 6,634 LUT、
4,540 FF、311 个 Distributed RAM 单元、79 IO、2 PLL、1 DLL、0 DRM；
对照 `ddr_sstl_termination_map_r1` 增 25 LUT、4 FF。
独立审查 `ddr_diag_short_phy_loss_audit_r1/result.json` 退出 1：

| 检查 | 对照慢角 (ns) | 本轮慢角 (ns) | 对照快角 (ns) | 本轮快角 (ns) |
| --- | ---: | ---: | ---: | ---: |
| Setup | +0.417 | +1.074 | +1.834 | +1.834 |
| Hold | +0.037 | +0.028 | +0.012 | +0.012 |
| Recovery | -3.199 | -3.183 | -1.128 | -1.445 |
| Removal | -2.940 | -2.908 | -1.757 | -1.772 |
| 最小脉宽 | +0.397 | +0.397 | +0.568 | +0.568 |

最终时钟报告和网表保留两条新增同步链的全部五级。
`dfi_init_complete` 到 `ready_stretch` 三个 `RS` 端点的
`ddrphy_clkin → sys_clk` recovery/removal 余量，慢角为
`+2.748 / +6.061 ns`，快角为 `+5.332 / +3.871 ns`。
这只是已分析端点的布线证据，未签核物理 CDC 或异步跌落捕获的最小脉宽。

两角仍各有 6 组 recovery、4 组 removal 失败；相同失败组数不等于没有
回归。`sys_clk → ddrphy_clkin` 的 removal 失败端点从每角 8 个增至
24 个；`sys_clk → ioclk0` 从 3 个降至 2 个。只在独立审查副本
`replay_{old,new}_r2` 扩展负余量明细，未重跑布局布线，副本的
最终 `.adf` 哈希与各自原快照相同。明细逐一对应上述计数：
新增 16 个端点起于 `u_ddrp_rstn_sync/sig_async_r2[0]`，止于
HMIC_S 控制器内部异步复位引脚，两个角落均未发现负余量端点在新增诊断链。
首轮 `replay_{old,new}` 显式传入 `.prt` 被 PDS 拒绝，失败保留；
第二轮由 PDS 采用工程登记的布线数据库，仅调整报告明细上限。

**签核仍阻断。** 两角最差路径仍在 HMIC_S 内；新识别的控制器复位路径
同样需要厂商说明，不能用假路径或宽泛异步组处理。仍缺 32 位输入和
78 位输出的外部延时。未做真实 PHY 功能验证、板级电气或硬件读回，
未生成位流、未操作硬件。

### PHY 时钟父子关系对照（2026-12-21）

仅 DDR-only Map 的 SSTL 加端接对照允许 `-DdrPhyCascadeTrial`。派生工程
用 `constraints/diagnostics/ddr_phy_cascade.fdc` 声明包装 RTL 可核实的
层级：PLL0 `CLKOUT0` 400 MHz 到 `ddrphy_clkin`（四分频，100 MHz）和
`ioclk0/1`（400 MHz），PLL1 `CLKOUT0` 400 MHz 到 `ioclk2`（400 MHz）。
保持原标称边沿、门控参考钟、不确定度和位置约束。不改默认入口、板级 FDC、
RTL 或厂商 IP；不增加时序例外和外部延时。该对照不假定两个 PLL 的实际
启动相位或训练窗口。

```powershell
.\scripts\build.ps1 -Target DdrDiagnostic -Stage Map -DdrSstlTrial -DdrTerminationTrial -DdrPhyCascadeTrial -RunName ddr_phy_cascade_next
.\scripts\check_ddr_diagnostic_timing.ps1 -RunName ddr_phy_cascade_next
python scripts/audit_ddr_diagnostic_reports.py build_runs/ddr_phy_cascade_next
```

- 本次 `ddr_phy_cascade_map_r1` 实跑 Compile、Synthesize、Map、Place、
  Route、Route Optimize 和最终双角报告。与历史 `ddr_diag_short_phy_loss_map_r1`
  比较，75 项有效源码、DDR IP 依赖及派生引脚约束哈希一致，79 个 `.pcf`
  条目相同；最终 I/O、物理时钟、资源报告也逐文件同哈希。
- 最终报告识别了四个子时钟的父时钟和预期周期。快慢角时钟网络新增两个
  父时钟标签；去掉标签后，两角各 4,834 个报告数据节点与对照逐项一致。
  布线数据库文件本身的哈希不同，不宣称数据库完全相同。
- 同版审查器生成 `baseline_audit.json` 和 `trial_audit.json`，两次审查均退出
  1。两个角落五类时序摘要和所输出的 recovery/removal 路径明细分别与对照
  同哈希；各时钟分组的失败和总端点数、最差余量均不变。每角仍为 6 组
  recovery、4 组 removal 失败，慢角最差 `-3.183 / -2.908 ns`，快角
  `-1.445 / -1.772 ns`；`sys_clk` 至 `ddrphy_clkin` 的 removal 仍为
  每角 24 个失败端点。最终时钟交互表、例外报告和覆盖也同哈希：无命中的
  例外，缺 32 个输入位和 78 个输出位的外部延时。
- 本轮 92 项静态检查通过；公共入口变更后，Baseline、Capture、Sccb、Init
  在 `ddr_phy_cascade_reg_r1_<suite>` 重新仿真通过（零错误、零警告）。
  不适用的目标/开关组合在构建前被拒绝；实际复用同名实现和审查文件均被
  拒绝，结果哈希未变。这些检查不覆盖 PHY 功能、物理 CDC 签核或板测。

**结果：时钟层级声明更明确，但没有修复违例或补齐覆盖，不应用到默认工程。**
下一次 PHY 试验需有新的厂商复位/训练或外部时序依据。未生成位流，未操作硬件。

### 诊断同步链和 PHY 综合告警分项核对（2026-12-21）

`audit_ddr_diagnostic_reports.py` 的 `--diagnostic-cdc` 模式只读
已有快慢角时钟树和综合 CDC 摘要，保存输入哈希，不修改 FDC 或授予签核。
任何同步级缺失、重复或归属时钟不符都视为审查不完整；报告中的关键
CDC 告警作为 `SYNTHESIS_CDC_CRITICAL` 保留。

```powershell
python scripts/audit_ddr_diagnostic_reports.py build_runs/ddr_phy_cascade_map_r1 --diagnostic-cdc
```

- `build_runs/ddr_diagnostic_cdc_audit_r1/result.json` 为本轮实跑，退出 1。
  两角都找到诊断模块 10 条两级电平链和 3 条三级释放链：17 级属于
  `sys_clk`，12 级属于 `ddrphy_clkin`。这是布线后时钟归属核对，
  不覆盖级间数据路径、亚稳态裕量、真实异步清零脉宽和 PHY 复位条件。
- 综合 CDC 明列 8 条无例外的 `Critical CDC-1`：8 个 DQ 输入分别到
  四个字节组内部 `data_slice_wrlvl/wrlvl_dq_r[0]/D`，每组两个输入。
  这份综合摘要在原始、端接、就绪修订、PLL 层级四份 Map 快照同哈希，
  不是由本次脚本或最新诊断逻辑引入。它不是外部 DQS 采样覆盖，
  不在缺少原厂训练条件时给这些告警加豁免。
- 95 项静态测试通过；同名审查输出实际拒绝覆盖，原哈希不变。
  本轮没有重新仿真、综合或布线，也未生成位流、未操作硬件。

**级间连线分项复核。** 按本机 `UG990004` §4.57（印刷第 64 页，页图在
慢角快照），在 `ddr_diag_cdc_netlist_{slow,fast}_r1` 各自运行
`replay_cdc_netlist.tcl`：`gen_netlist -force_to_run -process_corner <corner>`。
仅从登记的最终 P&R 数据库导出仿真网表和 SDF；导出目录和日志独立，
两份 `.adf` 均与源快照同哈希。工具只执行 Generate Netlist，
没有重新布线，未生成位流。

`ddr_diag_cdc_netlist_audit_r1/audit_export.py` 和 `result.json` 保留
两角的核对结果、输入哈希和复现入口。两角的 29 个诊断 FF 连接相同，
10 条电平链和 3 条释放链的 16 条内部级间连接均为 Q 直连下一拍 D，
中间节点在导出模型中无额外负载，级间共用同一时钟网。后一级 D 的 SDF
`PORT` 上升/下降值合计范围：慢角 `371～611 ps`、快角 `256～397 ps`。
这些数字是导出模型的 D 端口延时项，不是含时钟和单元时序的完整路径 slack，
也不是亚稳态可靠性或异步最小脉宽证明。没有运行 SDF 仿真、没有板测；
8 条 PHY 写均衡告警及 DDR 快慢角违例仍阻断。

## DDR PHY 行为模型读回（2026-12-21）

`sim/ddr_diagnostic_phy_tb.v` 以工程实际 `ddr_diagnostic_top` 和 DDR
包装模块连接随板 `sim_lib` 与两颗 x16 存储行为模型，逐拍检查用户口及
外部读写命令。此测试与早先的用户口应答器仿真不同；仍不是实物或 SDF
仿真。入口和失败轮次见 [DDR 独立仿真](PDS_ModelSim.md#16-ddr-phy-独立行为仿真)。

`ddr_diagnostic_phy_sim_r5` 实跑：PLL 在仿真时间 `1.005270 ms` 锁定，
初始化在 `1.126830 ms` 完成，`1.135700 ms` 完成读回自检。8 个写突发、
128 个写拍（其中 64 个掩码拍）、4 个读突发、64 个读拍全部通过，未在读有效
时发现 X/Z。测试台在校准后于存储器接口观测 128 条写命令、64 条读命令；
两颗存储模型各自也记录了同样数量的校准后写读命令。原生事务计数和存储器
命令计数是不同层级，不互相代替。

ModelSim 最终摘要为 0 错误、8 条仿真器告警（1 条禁用优化、7 条原厂
包装端口诊断）。另有 4 条复位释放至 CKE 的间隔告警、20 条 `tWLS` 和
72 条 `tWLH`，来自 DDR3 行为模型，未计入仿真器摘要；全部早于校准完成，
原始日志保留。不将该结果称为零告警或硬件初始化时序通过。

随板对照 `ddr_reference_phy_sim_r2` 用同哈希的原语、`sim_lib` 和
DDR3 模型，在仅适配测试台后也完成校准，并复现上述三种告警的相同次数。
工程包装 `DDR3_50H.v` 的 `SIMULATION` 分支将 `T200US`、`T500US`
都除以 100，再传入控制器；本轮沿用随板仿真清单的加速模式。
这是复位至 CKE 告警的可检验线索，不据此解释写均衡告警或豁免物理时序。

**签核仍阻断。** 没有改生产 RTL、FDC 或厂商模型；没有重跑 P&R、物理
CDC、双角 STA 或板测。每角 6 组 recovery、4 组 removal、8 条综合
PHY 写均衡 CDC 告警及外部 DQ/DQS 窗口缺口，相应历史证据继续有效。
不以行为读回解除任何一个物理检查，不生成位流。

### 复位等待对照（2026-12-21）

从 `FPGA_v1` 运行，`$boardDdrDemo` 为随板 `07_ddr3_test.rar` 绝对路径：

```powershell
.\scripts\check_ddr_reference_compile.ps1 -DemoArchive $boardDdrDemo -RunName ddr_reset_control_next -Diagnostic -NoVopt -SimulationTimeoutSeconds 540
.\scripts\check_ddr_reference_compile.ps1 -DemoArchive $boardDdrDemo -RunName ddr_full_reset_next -Diagnostic -FullResetWaits -NoVopt -SimulationTimeoutSeconds 540
```

两边都重新编译，0 错误、0 警告。同版自检、存储模型、原厂 IP、生产 RTL
等 113 项共用输入哈希一致。差异仅为编译清单和完整等待组的仿真编译单元；
114 项、115 项快照输入分别复核无差异。10 ns DFI 周期下，加速组
计数为 200/500（2/5 us），完整等待组为 20,000/50,000（200/500 us）。

| 快照 | 本次结果 |
| --- | --- |
| `ddr_diagnostic_phy_ab_control_r1` | 通过，锁定、校准、读回和 128/64 条外部写读命令与 r5 一致。模型日志为 4 条 CKE 间隔告警（首次初始化两条）、20 条 `tWLS`、72 条 `tWLH`。 |
| `ddr_diagnostic_phy_full_reset_r1` | 锁定时间不变；第一个存储模型的首条 MR2 命令为 `1.722461500 ms`，较加速组 `1.029461500 ms` 晚 `693 us`。截至 `1.728958950 ms` 对应的第一段写均衡日志未见 CKE 间隔告警，仍有 12 条 `tWLS`、24 条 `tWLH`。540 秒墙钟超时，未看到校准或读回标记，结果保留为失败。 |

首次 CKE 阶段的差异支持上电等待缩短与该项模型告警有关；不能外推全程
无告警，也不能解释或解除独立的写均衡、布线或硬件阻断。95 项静态检查
通过；参数组合和已有运行覆盖保护已实测。没有位流或板测。下一次若
需继续完整等待对照，应单跑并扩大墙钟预算，保持模型检查和原快照不变。

`ddr_diagnostic_phy_full_reset_r2` 随后用相同生产包装、加长墙钟预算到
1800 秒重跑，实耗 `19:53`。编译 0 错误、0 警告，`1.005270 ms`
锁定、`2.512830 ms` 完成模型校准、`2.521700 ms` 读回通过，写读计数
与加速对照相同。全程 CKE 间隔告警由 4 条降到 0，仍有 20 条 `tWLS`、
72 条 `tWLH`，仿真器另有 8 条告警。完整等待未用于下节的派生包装，
没有据此关闭训练 CDC、PHY STA 或外部时序。

### 控制器本地复位释放试验（2026-12-21）

原厂明文包装 `DDR3_50H.v` 中，`u_ddrp_rstn_sync` 在参考时钟
`pll_clkin` 域释放 `ddr_rstn`，该信号同时进入 PHY 和 `ddrphy_clkin`
域的控制器。只在已有 DDR-only SSTL、端接和时钟层级对照上允许
`-DdrControllerResetTrial`。`scripts/build.ps1` 在独立快照派生明文
包装，为控制器 `.rst_n` 接入现有三级 `reset_sync`；PHY 的复位来源
不变。PDS 编译日志确认使用派生包装；67 个厂商依赖仅该包装的哈希有别，
本次与对照的有效 RTL、有效约束、工具版本一致。没有改生产包装、保护模型、
默认入口或时序例外。

```powershell
.\scripts\build.ps1 -Target DdrDiagnostic -Stage Map -DdrSstlTrial -DdrTerminationTrial -DdrPhyCascadeTrial -DdrControllerResetTrial -RunName ddr_controller_reset_next
.\scripts\check_ddr_diagnostic_timing.ps1 -RunName ddr_controller_reset_next
python scripts/audit_ddr_diagnostic_reports.py build_runs/ddr_controller_reset_next --diagnostic-cdc
```

`ddr_controller_reset_map_r1` 本次编译、综合、映射、P&R 和快慢角报告完成，
`trial_audit.json` 为 `FAIL`。最差余量如下（ns）：

| 角 | 组别 | Setup | Hold | Recovery | Removal | 最小脉宽 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 慢 | 时钟层级对照 | 1.074 | 0.028 | -3.183 | -2.908 | 0.397 |
| 慢 | 控制器复位试验 | 0.429 | 0.095 | -3.179 | -2.940 | 0.397 |
| 快 | 时钟层级对照 | 1.834 | 0.012 | -1.445 | -1.772 | 0.568 |
| 快 | 控制器复位试验 | 1.834 | 0.011 | -1.115 | -1.769 | 0.568 |

- 对照和试验分别在 `ddr_controller_reset_{control,trial}_detail_r1`
  的副本上扩展负余量路径报表，原始布线数据库哈希不变。逐角以完整摘要
  校验明细计数，差异在 `ddr_controller_reset_validation_r1/path_delta.json`。
- 每角 `sys_clk → ddrphy_clkin` 的 16 个控制器 removal 失败端点消失，
  剩余 8 个是原有 PHY 端点。新增三级链均在 `ddrphy_clkin`，报告未见
  原违例转移到该链。两角同域 `ddrphy_clkin` recovery/removal 仍无失败。
  每角 16 个 PHY recovery 端点原样失败，另有 1 个既有 PHY 端点
  `i_ca_group[1].u_ddc_ca/opit_0/RST` 在本次布线落入负余量
  （慢 `-0.069 ns`，快 `-0.180 ns`）。每角仍有 6 组 recovery、
  4 组 removal 失败。不能以控制器端点减少抵消独立的 PHY 违例。
- 外部时序仍缺 32 个输入位、78 个输出位；8 条 PHY 写均衡 CDC 告警
  与对照同哈希。时钟归属、布线完成和诊断逻辑级检查不等于物理 CDC
  或板级签核。
- `ddr_controller_reset_phy_sim_r1` 在已通过的加速对照输入上仅换成
  PDS 实际映射的包装，校准与读回通过：8 写突发、128 写拍（64 掩码拍）、
  4 读突发、64 读拍，外部命令 128 写 / 64 读。PLL 锁定、校准和读回
  完成的仿真时刻与对照一致；仍有 4 条 CKE 间隔、20 条 `tWLS`、
  72 条 `tWLH` 模型告警。不将加速仿真当作完整启动等待或实物证据。
- 96 项静态检查和 Baseline、Capture、Sccb、Init 回归通过。实测非法开关
  组合和重复运行名被拒绝，原清单哈希未变。位流生成与板测均未执行。
- `ddr_controller_reset_clock_restart_r1` 另验证共用 `reset_sync`：目的钟
  停止时可重新拉低复位，撤销请求不会提前释放，恢复后的第 3 个边沿才释放。
  此为模块自检，不证明实际 PHY 的断钟恢复或重新校准。

**不采用为烧录配置。** 控制器试验是有效的路径归因证据，未解除 PHY、
外部接口时序和厂商支持阻断。后续推进需明确原厂支持的复位/训练方案，
不靠重复布线、额外假路径或宽泛异步分组继续试错。

## 扩展诊断（2026-12-23）

`ddr_readback_probe` 保留四段地址的基础模式，`ddr_diagnostic` 启用扩展模式。
每轮在八个地址区执行全零、全一、交替位、地址相关及伪随机五种图案；每种图案
先整写并比对，再掩码写并比对。单个突发为 16 拍，测试相邻地址边界但不发越界突发。
每轮完成后继续测试；锁存首次不符的原生地址、期望及实读数据，统计该读突发的错误拍。
`ddr_diagnostic_top` 保留这些 DDR 域节点供后续调试，不跨域拼接数值，也未启用
板上调试读取。仍不依赖 HDMI，沿用自主 S1 的外设复位及引脚电气设置。

| `status_led[3:0]` | RTL 逻辑含义（高有效，实装电气未放行） |
| --- | --- |
| `0000` / `0001` / `0011` | 等待 PLL / 已锁定 / 已校准、等待用户时钟往返 |
| `0101` / `0111` | 测试中 / 已完整通过一轮、仍持续测试 |
| `1001` / `1010` / `1011` | 校准超时 / 停钟超时 / 就绪丢失 |
| `1100` / `1101` / `1110` | 读回自检失败 / 传输异常 / 预算无效 |

地址别名、掩码保持失效、后续读错、停钟、就绪掉线及公共复位恢复见
[ModelSim 自检](../build_runs/ddr_diag_extended_sim_r1/modelsim_result.json)，零错误、零警告。
[完整等待厂商模型](../build_runs/ddr_diag_extended_phy_full_r1/result.json)在仿真
`2.512830 ms` 完成校准，160 写突发和 160 读突发、各 2,560 拍通过，
其中 1,280 拍为掩码写，存储模型观测 2,560 写及 2,560 读命令。
仿真器零错误、8 条既有告警；只证明受测模型地址和事务，不代表板测通过。

[控制器复位改版的完整等待复验](../build_runs/ddr_diag_extended_local_reset_phy_replay_r1/snapshot/result.json)
在同一套 200/500 us 等待输入上，只替换与布线试验同哈希的明文包装。
编译通过，模型在 `2.512830 ms` 完成校准，与原版同一仿真时刻。
[仿真日志](../build_runs/ddr_diag_extended_local_reset_phy_replay_r1/snapshot/simulation.log)
记录读写推进到约 `2.686 ms`，随后达到 1,200 秒墙钟上限，没有完整读回自检的 PASS
或终结摘要。该次复验只确认模型校准及部分读写进展，不引用原版的完整读回结果；
这不是改版校准失败，也不能解除物理时序阻断。

[第二次复验 `r2`](../build_runs/ddr_diag_extended_local_reset_phy_replay_r2/model_comparison.json)
保持 200/500 us 全等待和 `-novopt`，115 项输入仍只换映射所用的控制器复位包装。
编译零错误、零告警。到 1,800 秒墙钟上限时最后的模型记录是 `1.729153750 ms` 的
训练复位；159 条可比记录与原版逐条同序。未取得仿真退出码、校准标志或读回 PASS，
不能判作模型校准失败或完整读回通过。

[第三次复验 `r3`](../build_runs/ddr_diag_extended_local_reset_phy_replay_r3/snapshot/result.json)
相对 `r2` 只延长墙钟预算，保持完整等待与 `-novopt`。115 项设计输入中，相对原版
仅替换了与 PDS 布线试验同哈希的控制器复位包装。编译零错误、零告警，ModelSim
正常退出（退出码 `0`），仿真摘要零错误、8 条既有告警。`2.512830 ms` 完成校准，
完整通过 160 写和 160 读突发、读写各 2,560 拍，其中掩码写 1,280 拍。
[与原版对照](../build_runs/ddr_diag_extended_local_reset_phy_replay_r3/model_comparison.json)
的 157,323 条检查点逐条同序一致，存储模型 `tWLS` 20 条、`tWLH` 72 条、
CKE 间隔告警 0 条，均与原版一致。该结果补齐控制器复位改版的行为模型读回；
未执行 SDF 仿真或厂商模型故障注入，不证明 PHY 物理时序、帧写后可见性或板测通过。

[原电气下的控制器复位对照](S1_ddr_phy_audit.md#扩展-ddr-only原引脚和时钟下的控制器复位对照)
完成综合、映射、布局布线和快慢角分析；控制器 removal 失败清零，PHY 仍失败。
不要由 LED 码或模型通过推断可以下载。需匹配的原厂 PHY 及 DDR 外部时序依据，
以及实装端接与 Bank 0 `VADJ` 确认；无新位流，无板测。首轮 JTAG 实验只有放行后才可执行。

### 校准后 DQS 记录对照（2026-12-24）

[日志审计](../scripts/audit_ddr_dqs_trace.py)只读取原版和控制器同步释放 `r1` 的记录，
不是 `r3` 完整通过的日志。
`python scripts/audit_ddr_dqs_trace.py ddr_diag_extended_dqs_trace_next` 使用新目录保存
两组日志、原始清单、结果、脚本和哈希。未重跑 PHY 模型。
[本次结果](../build_runs/ddr_diag_extended_dqs_trace_r1/trace_audit.json)以校准标记为起点，
按每片 x16 的芯片编号、时间、方向、Bank/行/列和数据逐条比较；一个 512 字节块对应
两片各 128 条 DQS 数据记录，不是 256 个原生口拍。

| 模型 | DQS 记录 | 完整写块 | 完整读块 | 判定 |
| --- | ---: | ---: | ---: | --- |
| 原版 | 81,920 | 160 | 160 | 原模型有 PASS |
| 控制器同步释放 | 75,683 | 151 | 144 | 已记录部分与原版前缀相同，下一写块仅 163/256 条，仍为超时未完成 |

八个块首地址各异，记录内对应读值与上次整写或掩码合并值相同。另在内存副本注入读值、
块别名、芯片序号和时序顺序错误，四项均触发拒绝。两组中同块最后一次写数据至首次读数据
间隔为 3.7612～6.5112 us，期间还有其他块访问。它既不是用户口服务时间上界，也不是写屏障；
不能据此加延时发布视频帧。缺少对同地址紧邻读、旧写排空及刷新干扰的真实接口保证。

本机 `ip/iplist.xml` 和项目 IDF 哈希与既有审查一致；`022003` 对 PGL50H 仍只列
1.3/1.3a，未找到适用于本项目 1.4 的新约束依据。[两类 PHY 复位阻断](S1_ddr_phy_audit.md)
保留，不变更时序例外。[手册核对](S2_cam0_inactive_io.md)和 `mes50hp_pins.fdc` 均为
LED1～4 对应 B2/A2/B3/A3，手册为高电平亮；不代表实装版本及 Bank 0 VADJ 已核准。

### 原生口紧邻读回与复位边界（2026-12-24）

[紧邻读回 R2](../build_runs/ddr_native_visibility_phy_model_r2/result.json)在同步释放版厂商模型中
保留 200/500 us 上电等待，用户口于 `2.512828750 ms` 可用。先写并校验四段地址的初值，
再覆盖写并在 `ddr_native_burst` 最早允许时对同地址、前一行、前一 Bank 发读；
跨行和跨 Bank 另读回尾区。共 9 写和 9 读突发，各 144 个用户口拍，数据逐拍正确。
[日志](../build_runs/ddr_native_visibility_phy_model_r2/simulation.log)显示编译 0 错误、0 告警，
仿真退出 0，0 错误、8 工具告警；内存模型另有 `tWLS` 20 条、`tWLH` 72 条。
复现入口：`.\scripts\check_ddr_native_visibility_phy.ps1 -RunName <new_run>`。

三例的用户写末拍后 `10 ns` 给出传输完成，`30 ns` 受理 AR。此时尾突发只发出
15/16 条 CK 写命令，最后一条在 AR 后 `3 ns` 才发出。两片 x16 的最后一条尾区
写数据 DQS 记录在 AR 后 `35.550 ns`（日志第 67005、67878、69069 行）；从该记录
到首次读数据记录分别为 `176.2 / 201.2 / 176.2 ns`，后两例首读的是其他地址区。
这否定了用用户口写完成或 AR 受理作为已排空凭据；这些是模型中的命令和数据时刻，
不证明真实器件提交时间，也不证明任意地址、刷新与并发负载下的整帧可见性。

[跨 Bank 压力试验](../build_runs/ddr_hmic_cross_bank_order_model_r1/result.json)复用同配置
HMIC 模型和原生口适配，单次 2/5 us 加速校准，无复位注入。Bank 0 的两个行地址
交替覆盖并切行 6 次，Bank 2 写尾块，先读尾块再读两个前块；8 写突发、128 拍，
6 读突发、96 拍，三块新值各匹配 16 拍。两个 x16 模型的日志显示，前块最后的
DQS 数据在尾块 AR 之前 `464.450 ns` 已到达；尾块自身最后的 DQS 写在 AR 后
`30.550 ns`，且早于尾块 `RLAST` `389.450 ns`。结论为 `PRIOR_WRITE_OVERLAP_NOT_COVERED`，
不是全局排空通过，也不能据此认定只读尾块足够。其中一个前块在刷新期间从 AR 到
`RLAST` 用 `2.410 us`，只是一次观测，不是服务上界。
[原始日志](../build_runs/ddr_hmic_cross_bank_order_model_r1/simulation.log)的编译零错零警，
运行零错、8 工具告警，另仍有 `tWLS` 20、`tWLH` 72 条。复现入口
`.\scripts\check_ddr_native_visibility_phy.ps1 -RunName <new_run> -CrossBankOrder -TimeoutSeconds 240`。

[仅复位用户口的脚本对照](../build_runs/ddr_native_reset_contract_r1/modelsim_result.json)另证实：
复位后新 AR 已受理，旧读响应若保留合法 ID/LAST，且在新读等待期间到达，可以被误当成
新数据；脚本队列真正在复位时清空的对照只收到新数据。编译/仿真零错误、零告警。
该反例不模拟 HMIC，也不指认真实 HMIC 会返回旧数据；必须有控制器清旧事务并与外部
会话复位协调的依据，不能只靠 S3 帧 epoch 区分原生口响应。未改 DDR IP、约束或电气，
未运行新的 DDR P&R；物理阻断和位流结论不变。

#### HMIC 复位中止探针

复用控制器同步释放版厂商行为模型，启用 2/5 us 加速等待。先测无复位对照，再在同一
地址尾写尚未到达两片 x16 模型、旧读请求已由原生口接收但尚未发出读命令时，拉低
实际连接到 HMIC 的 `resetn`。本试验只观测一个在途窗口，不修改生成 IP 或板级设计。

- [R1](../build_runs/ddr_hmic_reset_abort_model_r1/simulation.log) 在注入前主动中止：
  加速模型已发出全部 16 条 CK 写命令，与“尚有 CK 写命令待发”的测试前提不符。
  R2 改用器件模型的存储内容直接核对最后一个 BL8，不将 CK 命令当作写完成。
- [R2](../build_runs/ddr_hmic_reset_abort_model_r2/simulation.log) 中，无复位对照在
  AR 受理时尾块仍为 `0x11` 图案，最后一条 DQS 写数据在 AR 后 `30.550 ns` 记录，
  读回后尾块为 `0x22`。中止组的旧 AR（ID `0xd`）受理后 `1 ps` 注入复位，
  注入前两片尾块仍匹配 `0x22`，并非在途的 `0x33`。检查到控制器复位、DDR
  RESET、校准和用户口就绪均低。重校期间及新命令前未采到闲时 `RVALID/WREADY`；
  同 ID 的新地址、新图案读回 16 拍，ID、数据和 `RLAST` 均匹配。
- R2 的测试台完成了事务检查，但[总体失败](../build_runs/ddr_hmic_reset_abort_model_r2/result.json)：
  注入时器件模型报 22 条命令/地址 `tIPW`，复位释放后又报 8 条 DQS 采样沿错误。
  仿真退出 0 和测试台 `PASS` 不覆盖这些 `ERROR:`；R2 仅在注入前检查旧尾块。
- [R3](../build_runs/ddr_hmic_reset_abort_model_r3/simulation.log) 将注入移到 AR 后
  `1 ns`，115 项模型输入只改变测试台。旧 AR 尚未形成 CK 读命令，尾块在注入前和
  复位保持末端均为 `0x22`。两次器件 RESET 释放所观测的高/低 DQS 检查标志均为
  `00`，在记录窗口内未再报 R2 的 `tIPW` 或复位后缺 DQS 采样沿；但在注入瞬间
  报 8 条 `tDQSH` 和 4 条 `tDSH`。墙钟 `420 s` 到限时模型仍在第二次训练，
  最后一条完整记录为仿真 `1.205611750 ms`，没有取得重校或新地址读回 PASS。
  [历史摘要](../build_runs/ddr_hmic_reset_abort_model_r3/result.json) 在读日志前超时，
  其中模型错误数 `0` 表示未解析；以原始日志的 12 条 `ERROR:` 为准。

复现入口为 `.\scripts\check_ddr_native_visibility_phy.ps1 -RunName <new_run> -ResetAbortProbe`。
新版脚本保留超时前的错误和多次 RESET 释放记录，不放宽判定。不据任何一次同 ID 读回
主张真实控制器已清空，不用 `init_done`、固定延时或写末拍放行视频整帧；
平均带宽、最坏服务时间和双角物理时序均不由该探针签核。

### 独立读写诊断与视频提交的边界

本地 `DDR3_50H.v` 的用户口未暴露 `BVALID` 或排空/提交端口；诊断顶层
`rtl/board/ddr_diagnostic_top.v` 未启用 APB。封装内部 `dfi_wrdata_en` 是传输使能，
`dfi_phyupd_req/ack` 是维护握手，未找到将其定义为提交保证的文档。明文分布式 FIFO
的 `empty` 只表示自身读写指针相等，不能代表 MCDQ、PHY、DRAM 之间所有事务结束。

在[随板 BIST 对照](../build_runs/ddr_official_2025_original_r2/input_manifest.json)中，
`example_design/rtl/test_wr_ctrl_v1_0.v` 的 `write_done_p` 在 AW 握手时触发，
`write_finished` 只比较已请求与由 `WREADY` 接收的拍数；`test_main_ctrl_v1_0.v`
可以在前一脉冲后进入读状态。不能把例程中的信号命名或实板出图当作写入排空保证。
若再做跨 Bank 尾读探针，须实际覆盖前块仍有 CK 写命令或 DQS 写数据，先后关系以
两片 x16 与尾块 `RLAST` 分别核对；即便通过也只是模型，不冻结硬件提交契约。

现有 DDR-only 以受测地址逐拍比对、掩码保持和持续 BIST 为验收，不依赖视频帧确认。
禁止用这项试验替代完整帧发布，也不要求整帧机制先完成才签核 DDR-only。
该候选自身仍须关闭 PHY Recovery/Removal、8 条写均衡 CDC、实装供电/端接与 DDR
外部窗口，并确认诊断 LED 电气。无新增位流。2026-12-25 用户已确认核心板
`MES50HP V1` 和 `U11/U12 = XCCC256M16EP-EKNAY`；芯存目录支持标称 1.5 V，
但晶粒窗口、板级端接与 PCB 偏斜仍未签核，见[配置对照](S1_ddr_hardware_fit.md)。
无需用户重复拍照、找料号或下载。
