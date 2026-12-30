# S2.3c 独立系统时钟断流监测

日期：2026-12-20。本步已完成独立监测模块及与已有控制器、DVP RTL 的联接自检；
不连接板级，不改已有 RTL、约束或厂商 IP，不操作硬件。
S2.3d 真实初始化与采集的完整联动尚未完成，S2.3 不能标为整体完成。

## 1. 检测依据与最小设计

每路独立实例化 `camera_stream_watchdog`。`ctrl_clk` 必须独立且持续运行，
不使用被监测 PCLK 为超时计时。检测分为两条往返挑战/响应通路：

- PCLK 活动：系统域请求位经两级同步到 PCLK，PCLK 注册应答，
  再经两级同步返回。收到后才反转请求，响应不可能因快时钟连续翻转而抵消。
- 完整好帧活动：相同挑战机制，但 PCLK 域只在 `frame_done && frame_good`
  时应答。输入须来自同域真实 DVP 接收器，不用 VSYNC 或任意像素代替完整帧。

`pclk_progress`、`frame_progress` 为控制域单周期观察脉冲，不是精确帧计数。
挑战未到达或上一响应尚在传递时的帧可能合并/忽略，不能用于测量采集帧率。
每条请求保持到本条响应返回，响应也保持到下一请求到达；不使用开环翻转心跳。

请求握手独立于监测开关继续运行。控制域记录本次请求是否在有效监测期间发起；
禁用或无效预算时清掉资格，但不单方面重置跨域请求/应答。
任一通路新超时时，两条通路的资格和已见标志同时清除，
防止停钟保持的旧好帧脉冲在恢复时重新宣告健康。
重新启用或超时后先丢弃旧响应，再发新挑战；首个合格好帧观察可能需要两次好帧。
因此预算必须包括最坏两帧间隔、复位释放和 CDC 往返余量，不能直接等于一帧周期。

## 2. 参数和状态契约

超时预算为两个控制域32位输入，单位为 `ctrl_clk` 周期；
不提供固定实物默认值。更改预算须先禁用监测，保持稳定后再启用。
任一预算为0时报告预算错误、不计时、不宣称健康，原故障累计保留。

有效监测后分别计无进展周期：进展所在沿清零，连续 N 个无进展采样沿后超时。
同一沿进展优先于超时。故障电平在新进展后恢复；
两种证据均在本次监测及最近一次超时之后重新出现且均未超时，才报告 `stream_healthy`。
它仅为最近证据，不代表每一帧持续正确、像素发布许可或硬件连接证明。

每种超时只在未超时到超时的转变累计一次，32位饱和。
禁用监测清当前状态/年龄/已见标志，保留累计；硬复位清全部累计。
本模块不自动禁用采集或复位摄像头，避免把采集关闭后等待好帧恢复的循环依赖。
后续系统域消费者须在失效时丢弃未发布事务；本步不提供 DDR 发布或 epoch 管理。

| 端口 | 归属和含义 |
| --- | --- |
| `ctrl_clk`、`reset_n` | 系统监测时钟及公共复位；复位须在控制域同步释放 |
| `monitor_enable` | 控制域开关，撤销至少覆盖一个控制采样沿才会清除会话资格 |
| `pclk_timeout_cycles`、`frame_timeout_cycles` | 控制域稳定32位预算，合法范围1～4294967295 |
| `pclk` | 该摄像头独立像素时钟，可停止 |
| `frame_done`、`frame_good` | PCLK 域同拍帧末判定；须使用完整帧最终结果，不是提前发布像素 |
| `budget_error` | 控制域组合状态：开启监测且任一预算为0 |
| `pclk_progress`、`frame_progress` | 控制域注册脉冲，仅表示合格挑战收到响应 |
| `pclk_seen`、`frame_seen` | 控制域已见标志；禁用、无效预算、任一新超时或复位时清除 |
| `pclk_timeout`、`frame_timeout` | 控制域超时电平，分别恢复；禁用或无效预算时清除 |
| `stream_healthy` | 控制域健康组合状态；不直接用作 DVP 使能、门控时钟或 DDR 发布许可 |
| `pclk_timeout_count`、`frame_timeout_count` | 控制域32位饱和累计，计故障段数，不是丢帧/坏帧数 |

超时故障位可在本通路进展后清除，但任一新超时后必须重新取得两种证据，
健康状态才恢复。若一次故障中两种超时先后发生，后发生者会再次清除两种资格，
有意增加恢复所需的新证据，不承诺自动恢复的固定时间。
这些多位统计若将来送往其他时钟域，必须另做一致性传输。

## 3. CDC 与实现边界

复用 `reset_sync` 在每路 PCLK 三拍释放内部复位；
复用四个 `cdc_bit_sync` 传递两组请求/响应。
`reset_n` 异步断言、控制域同步释放；不得只复位握手的一端。
控制器、DVP 和监测器的全局复位关系必须一致；单独复位接收器的集成策略待设计。

往返握手无快时钟采样混叠，但不能测频、证明时钟连续或检测任意短暂间歇。
停钟前已发出的响应可再经过数个控制周期才到达；
从物理停钟到故障会多出这段在途延迟及预算。无物理亚稳态延迟上界保证。
预算小于合法握手延迟会误报，需待真实时钟、帧周期和恢复策略明确后确定。
系统时钟本身停止时不能保证诊断。无像素/描述符/统计总线逐位跨域。
独立项目无板级时序约束，属性、仿真及 Map 不能代替 CDC/P&R/时序签核。

| 路径 | 静态审查与限制 |
| --- | --- |
| 公共复位到 PCLK | 三拍 `reset_sync`；无 PCLK 不释放；不支持单端独立复位 |
| 两条请求：系统到 PCLK | 源端寄存，各自两级 `cdc_bit_sync`，只在对应响应后切换 |
| 两条响应：PCLK 到系统 | 源端寄存，各自两级同步，保持到后续请求；不逐位同步总线 |
| 资格、计时、健康和累计 | 全在 `ctrl_clk`；异步 PCLK 停止不阻止计时 |

Map 中11个复位/同步寄存器保留 `PAP_ASYNC_REG` 属性，未证明物理相邻放置或 MTBF。

## 4. 本轮验证

以下为本次实际执行的结果，不是仅阅读旧记录。所有路径位于 `build_runs/`。

| 项目 | 结果及证据 |
| --- | --- |
| Python 静态/脚本判定测试 | 34项 PASS，包括实际 PowerShell AST 提取函数后的日志判定反例 |
| 最终 Watchdog RTL 联接仿真 | PASS，`s2_watchdog_sim_r4`，5个必需标记，0错误/0警告 |
| 最终 Compile/Synthesize/Map | PASS，`s2_watchdog_map_r2`，最终源码哈希一致 |
| Baseline 本轮回归 | PASS，`s2_watchdog_baseline_regression_r1`，2个标记 |
| Capture 本轮回归 | PASS，`s2_watchdog_capture_regression_r1`，6个标记，保留两路720p合成输入 |
| Sccb 本轮回归 | PASS，`s2_watchdog_sccb_regression_r1`，5个标记 |
| Init 本轮回归 | PASS，`s2_watchdog_init_regression_r1`，19个标记 |
| Startup 本轮回归 | PASS，`s2_watchdog_startup_regression_r1`，5个标记 |
| Control 本轮回归 | PASS，`s2_watchdog_control_regression_r1`，4个标记 |
| 本模块 CDC 路径静态审查 | 已记录；不是完整系统 CDC 签核 |
| 综合网表功能、P&R、时序、完整 CDC 签核 | NOT_RUN |
| 真实双摄、真实断流阈值/延迟/帧率、板级、GUI 波形、烧录 | NOT_RUN |

六套旧回归均为 PDS 正常退出、全部必需标记及所有 ModelSim 摘要0错误/0警告。
最终 Watchdog 仿真在706440ns结束，不是端到端时延、实物超时预算或真实帧率。
未测 DDR 帧发布率、显示端不同帧更新率或 ARM 推理帧率，不用监测脉冲替代它们。

测试中控制时钟周期10ns，CAM0 PCLK半周期7ns，CAM1半周期11ns且延后137ns；
CAM1多运行20个好帧，明确检查 CAM0 停钟故障时 CAM1 仍健康。
两路都连接原有 `camera_capture_ctrl` 和4×3几何 `camera_dvp_rx`，不是假接收器。
PCLK预算40周期、好帧预算240周期只为合成输入测试选择，不推荐用作板级值。
覆盖无时钟启动、只有时钟没有帧、正常帧、错误几何帧不能续命、
停钟超时且只计一次、禁用/重启保留累计、普通撤销恢复、无新帧不恢复健康、
停钟硬复位清累计及正常恢复。

辅助测试使用半周期3ns的快速 PCLK（不是第三路实物摄像头），
覆盖坏判定、预算0/1、70000周期跨16位边界、已禁用时的在途旧响应，
以及停钟保持的旧好帧判定。计时参考模型通过公共进展脉冲逐控制沿检查
无进展周期、精确截止沿、进展优先、健康状态和单次故障累计。
没有通过 force 或内部层次引用驱动 DUT；没有执行累计次数到32位饱和的穷举。

单实例监测器 Map 为 **283 LUT、151 FF、0 latch、0 DRM/APM/PLL**。
不含 DVP、采集控制、初始化、启动控制或双实例总资源。
142个逻辑顶层端口位包含预算和统计总线，不是板级新增142根引脚。
无约束 Map 保留时钟/IO告警，PDS 推断1000ns时钟并自动分组，
不认可其为真实时钟定义或完整 CDC/时序验收。
完整厂商库及 DDR 保护仿真模型的兼容性阻断不变，没有修改或绕过模型。

## 5. 迭代与判定修复

- `s2_watchdog_sim_r1`：功能标记齐，但 DVP 未显式连接的输出导致22条警告。
  旧公共脚本误把前面编译阶段的干净摘要当作整轮通过；即使该轮自动
  `modelsim_result.json` 为 true，本记录明确将其排除出干净通过证据。
  保留原快照和结果，不改写历史。当前判定函数已实际读取该旧日志并正确拒绝。
- `s2_watchdog_sim_r2`：显式标记未使用输出并修复摘要检查后0错误/0警告；
  尚不包含后来增加的停钟保持判定测试，不作最终证据。
- `s2_watchdog_sim_r3`：先添加保持旧好帧的测试、尚未改 RTL，按预期在3920ns
  报 `held pre-timeout verdict revived stream`，证明该用例能检出问题。
- 随后 RTL 在任一新超时时清两条在途请求的资格和已见标志，
  不单独重置握手端点；最终 r4 对同一测试台全部通过。
- `s2_watchdog_map_r1` 为早期 RTL 映射，已由最终 r2 替代，不混用资源数字。

`Assert-CleanModelsimSummary` 现在要求日志存在摘要且**全部摘要**
均为0错误/0警告；不再仅搜索一条匹配。新增单元测试实际执行该函数，
覆盖全干净、多阶段末尾有警告、前段有错误而末段干净、缺少摘要四种日志。
不屏蔽仿真器警告；PDS Map 的未约束告警仍如实保留。

## 6. 文件与复现

| 文件 | 原因与影响范围 |
| --- | --- |
| `rtl/capture/camera_stream_watchdog.v` | 独立监测器和系统域累计，不控制采集器复位/使能 |
| `project/watchdog.json` | 独立源清单和综合顶层，不引入板级约束 |
| `sim/camera_watchdog_tb.v` | 两路真实 RTL 联接、辅助边界及计时参考检查 |
| `scripts/build.ps1`、`setup_modelsim.ps1` | 新增 Watchdog；修复所有摘要判定，默认仍为 Baseline |
| `sim/modelsim_compile.do`、`modelsim_run.do` | 新套件编译和有限波形记录，不记录长预算实例全部时钟 |
| `tests/test_watchdog.py`、`test_modelsim.py` | 新增3项包装/结构检查和1项实际日志判定测试 |
| `tests/test_capture.py`、`test_sccb.py`、`test_init.py`、`test_startup.py`、`test_control.py` | 仅更新套件合法列表断言，保留原测试 |
| `README.md`、`docs/PDS_ModelSim.md`、`S2_startup.md`、`S2_control.md`、本文 | 记录当前进展与验证边界，历史记录不重写 |

已对照 S2.3b 映射清单核验87个原有 RTL、vendor、约束及项目文件均未改；
只增加新 RTL 和新项目清单，公共脚本变化如上表。未修改旧工程。
延续独立快照、输入哈希及拒绝覆盖；最终仿真及映射分别核对当前输入与快照一致。

复现（仓库根目录，每次使用新运行名）：

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Watchdog
.\FPGA_v1\scripts\build.ps1 -Target Watchdog -Stage Map
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Baseline
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Capture
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Sccb
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Init
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Startup
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Control
python -m unittest discover -s FPGA_v1/tests -v
```

下一步 S2.3d：联动真实启动/初始化 RTL、现有引脚级 SCCB 行为模型、
每路独立控制与 DVP、监测器，验证单路配置失败隔离及不同时间就绪。
本步 `configured` 和外部预算均为合成输入，不是物理摄像头初始化或板级断流验收。

## 7. 后续联动记录

2026-12-20 后续 S2.3d 已在测试台中串联真实启动/初始化、控制、DVP和监测RTL，
覆盖不同时间就绪、一侧ID失败、停钟/短撤销、启动前提丢失及单路公共复位恢复；
逐控制周期检查另一侧持续健康。见 [S2.3d 双路联动](S2_link.md)。
本轮实际重跑 Watchdog 的 `build_runs/s2_link_watchdog_regression_r1`
为PASS、0错误/0警告。监测器RTL未改，不把历史34项/映射改写成本轮结果。
外部预算、电源/XCLK声明与图像仍为合成输入，未做板级或真实双摄验收。
