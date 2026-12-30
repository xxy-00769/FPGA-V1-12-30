# S2.4b 独立摄像头前端封装

日期：2026-12-20。本步新增单路生产封装 `camera_frontend`，
双实例联动RTL仿真及单实例综合通过；**直接Map未通过，S2.4b尚未全部完成**。
板级仍为S1，不修改有效约束、厂商IP、初始化表、采样边沿或旧工程，不烧录。

## 1. 复用与接口

封装只做命名端口连接及两条控制域资格组合，不引入新状态机、自动启动或自动重试。
复用既有九个RTL：启动、初始化/配置表/SCCB、采集控制、DVP、监测器及复位/单比特同步器。
对照 `s2_link_sim_r2`，90项既有设计输入全部哈希不变；
新增 `rtl/capture/camera_frontend.v`、`project/frontend.json` 后设计输入为92项。

每路实例独立持有状态、SCCB总线及PCLK。CAM0/FRONT对应cmos1/camera_id0，
CAM1/REAR对应cmos2/camera_id1；封装不自行增加物理通信或摄像头编号寄存器。

| 接口组 | 时钟域与契约 |
| --- | --- |
| `ctrl_clk` | 独立持续运行的控制时钟，不来自被监测PCLK |
| `reset_n` | 每路公共复位，异步断言、调用者在控制域同步释放；同时复位所有握手两端 |
| `power_ready/xclk_ready` | 控制域持续声明，不是物理电压/XCLK检测；不得静默绑1 |
| `init_start/start_ready` | 复用显式初始化握手，提前请求不排队；失败需公共复位后再显式请求 |
| `capture_request/monitor_request` | 控制域持续电平；撤销需覆盖控制采样沿 |
| `pclk_timeout_cycles/frame_timeout_cycles` | 外部32位控制周期预算，无实物默认阈值；监测禁用时修改 |
| `sensor_reset_n/startup_ready/startup_phase` | 复用控制域启动器，完整保留5/1/20ms等待 |
| 初始化状态、ID、阶段及诊断 | 全部控制域透传，包含两次ID、寄存器/期望/读值/掩码、NACK/超时 |
| `capture_allowed/capture_stopped` | 控制域资格/停止握手结果；不是像素域立即停机确认或DDR发布许可 |
| `monitor_active`及健康/超时/累计 | 控制域已有安全监测状态；累计计故障段，不是FPS |
| `pclk/vsync/href/data` | 独立传感器像素输入域，不默认双摄同步 |
| `pclk_reset_n/capture_enable` | PCLK域信号，不可直接作为控制域状态使用 |
| 像素、坐标、帧开始/编号、最终结果及好坏累计 | 全部PCLK域原样输出，不进行逐位CDC；停PCLK时也可能保持高电平 |
| `scl/sda` | 沿用真实开漏双向接口及SCCB内同步器，外部需合适上拉，电平尚未签核 |

默认接收器几何1280×720。`FRAME_WIDTH/FRAME_HEIGHT`只设置DVP完整性检查，
不会更改固定720p传感器配置表；不能据此宣称支持任意传感器分辨率。
`ROTATE_180/VSYNC_ACTIVE_HIGH`显式透传，默认值不代表实物安装方向或极性已核实。

```text
capture_allowed = configured && startup_ready &&
                  power_ready && xclk_ready && !failed
monitor_active = monitor_request && capture_request && capture_allowed
```

直接声明项保证控制域资格不等待启动/初始化寄存状态逐级撤销；
随后到PCLK禁用仍有CDC延迟，不保证像素瞬停。
健康状态不反向控制采集，避免恢复死锁。普通撤销保留一次中止及统计，
硬复位异步清状态/统计，不保证发中止脉冲。重启只接受新帧边界。
像素在完整帧结果前仍是暂存数据；未来DDR消费者必须独立使旧事务/epoch失效。

## 2. 双实例测试

新增 `sim/camera_frontend_tb.v`，复用 `camera_link_tb.v` 的驱动、场景和逐像素计分板。
共享测试增加 `USE_FRONTEND` 分支，默认0仍使用原测试专用连接，
新套件两个通道均选择真实生产封装；不是只回归旧连线而未实例化新封装。
正常和错误ID是两个独立场景，不表示系统变为四路实物摄像头。
未修改 `ov5640_sccb_model.v`，不通过force或内部状态推动DUT。

- 合成控制时钟1MHz；前后PCLK半周期3500/5500ns，后路错相137ns，4×3图像。
- 每路保留完整启动等待、257次写、39次读及两处真实100ms表内等待。
- 继承错时就绪、提前start、后路ID错误隔离、半帧撤销、停钟及短撤销、
  XCLK声明丢失、sticky failure、单路停钟硬复位及重新配置恢复。
- 在另一侧故障/复位/完整重配置全过程，逐控制周期持续检查健康侧。
- 每像素检查前后tag、值、坐标、帧ID，逐帧检查12像素及结果/好坏/中止统计。
- 新增外部预算0、独立监测开关检查：健康撤销，但真实采集继续，不影响另一侧。
- 新增成功及错误ID的公开诊断输出检查；前后封装使用不同旋转参数，
  后路低有效合成VSYNC，验证参数透传，不改变板级极性结论。
- XCLK和电源声明分别撤销，在下一控制沿之前检查资格已经无效；
  电源恢复不会自动重试，失败仍保持，中止计数不丢。

预算128/3000控制周期只是测试输入，不是实物阈值。
最终11个必需标记齐全，仿真结束985316us只是场景长度，不是系统时延。
末尾CASE0前好帧3、坏帧1，后好帧1577、坏帧0；前路经历硬复位，
这些不是全过程累计。前坏帧为测试预期电源撤销中止，不是漏检故障。
CASE1前好帧6、后0。未测真实FPS、DDR完整帧发布率或显示不同帧更新率。

## 3. 本轮实际验证

以下均为本轮重新运行，不是读取上一阶段通过记录。路径位于 `build_runs/`。

| 验证 | 证据与实际结果 |
| --- | --- |
| Python静态/脚本检查 | 44项通过，`s2_frontend_tool_evidence_r1/static_tests.log` |
| 最终双实例RTL仿真 | `s2_frontend_sim_r5`，11标记，所有摘要0错误/0警告 |
| 独立Compile/Synthesize | `s2_frontend_synth_r2`，通过，正常IO插入流程 |
| 原八套RTL回归 | `s2_frontend_<套件小写>_regression_r2`，全部0错误/0警告 |
| 默认板级基线Map回归 | `s2_frontend_baseline_map_regression_r2`，通过；仍只是S1，不含双摄业务 |
| 封装直接Map | FAILED/BLOCKED，原始日志见下节；最终入口主动拒绝，不能记为NOT_RUN或PASS |
| CDC连接审查 | 下节所列模块边界静态审查及RTL测试，不是物理CDC签核 |
| 综合网表功能仿真、P&R、时序、完整CDC签核 | NOT_RUN |
| 真实双摄、实际电气/引脚/时钟、DDR/显示、GUI波形、烧录 | NOT_RUN |

八套为Baseline、Capture、Sccb、Init、Startup、Control、Watchdog、CameraLink；
必需标记数分别2/6/5/19/5/4/5/9。CameraLink仍Compile-only，未改变其原验证范围。
11轮最终构建/仿真分别核对92项设计输入、9轮仿真的13项输入、
当前与快照哈希及两入口脚本哈希均一致。对照旧联动12项仿真输入，
仅共享联动测试台和两个do脚本改变，新增一个frontend测试台，原SCCB模型未变。

正常IO插入的单实例**综合阶段估计**为1108 LUT、704寄存器、0 latch、
1 APM、1 DRM9K；不是成功Map资源，不是双路总资源或资源余量签核。
未约束时钟/IO告警如实保留，工具推断1000ns及自动异步分组不是已批准约束。
不能把该值当真实控制时钟、PCLK或时序通过结论。

## 4. Map阻断及实验撤回

| 轮次 | 结果与判定 |
| --- | --- |
| `s2_frontend_sim_r1` | 失败：成功诊断断言把条件丢失后的过渡态也当稳定成功态。以`capture_allowed`限定稳定态后修正测试，未改生产RTL |
| `s2_frontend_map_r1` | 正常流程综合通过，Map报DRC-0018：450个推断IO超过器件296个IO。内部像素和统计总线不应直接当板卡引脚 |
| `s2_frontend_sim_r2/map_r2` | 失败：把synthesize放进Tcl条件分支后，PDS自动入口未推断RTL/ADS，生成post_syn工程后拒绝Verilog；未进入RTL仿真/综合 |
| `s2_frontend_sim_r3/r4` | 双实例RTL通过的中间轮，公共构建设置后来变化，不作为最终快照；以r5为准 |
| `s2_frontend_map_r3` | 官方不插入IO实验：综合退出成功，但Map报DRC-0001，要求物理顶层端口连接IO buffer；未通过 |
| `s2_frontend_synth_r1` | 同一不插入IO实验，虽工具结果true，人工网表检查发现SCCB及采集资格常量化、DVP/监测逻辑被清理，明确排除出有效综合/资源证据 |
| 原八套`regression_r1`及基线`map_regression_r1` | 中间设置下运行，后来恢复原流程，最终均重跑r2，不覆盖旧结果 |

只读核对PDS自带 `UG990102_ADS_Synthesis_User_Guide.pdf` PDF第13/21页、
`UG990004_Tcl_Command_User_Guide.pdf`第125/126及54/55页：
`-disable_io_insertion`用于子模块综合，不等于允许物理顶层无IO直接Map。
已渲染并核看关键配置页，保留在 `s2_frontend_tool_evidence_r1/tmp/pdfs/`。
渲染工具有Symbol字体替代警告，使用的命令选项和中文说明均可读。

进一步检查实验网表发现 `assign scl=0`、`assign sda=0`、
`assign capture_allowed=0`，而正常IO插入网表没有这三项常量连接，
且保留真实DVP和监测模块。只据此拒绝该实验模式，不声称已做网表功能等价验证。
实验选项已从配置和公共构建脚本撤回，`project/build.tcl`恢复原哈希；
不修改SCCB端口语义、不屏蔽DRC、不悬空删减统计来制造映射通过。

最终Frontend目标允许Compile/Synthesize，提前拒绝Map且给出明确原因；
默认Baseline与其余旧目标不变。未来必须另做真实集成/验证外壳，
明确保留哪些内部观测和消费路径后再映射，不能据此签核板卡引脚容量。
本阶段不继续扩展串行通信、统计CDC、板级控制或DDR来绕过边界。
完整厂商库及DDR保护仿真模型兼容问题不变，未修改或绕过模型。

## 5. CDC连接审查

| 路径 | 本步审查与限制 |
| --- | --- |
| 电源/XCLK声明、初始化、启动和监测开关/预算 | 同一控制域；外部异步声明须由调用者限定/同步，不在本封装伪造检测 |
| 控制资格和采集请求到PCLK | 复用capture_ctrl持续停止握手，源端寄存及单比特同步；不直连configured到DVP |
| 每路公共复位 | 控制域释放由调用者保证，PCLK域三拍释放；控制器/监测器同时硬复位，无单端复位 |
| DVP帧结果到watchdog像素端 | 同一PCLK；随后通过既有挑战/响应返回控制域，不跨脉冲或逐位同步帧号 |
| 控制域健康、超时和故障累计 | 已有安全域内状态输出，不把健康反向送入采集条件 |
| 像素、帧号/结果、采集好坏累计 | 始终PCLK域。无FIFO、描述符、快照握手，禁止当作控制域一致数据使用 |

连接检查覆盖每个内部实例的完整命名端口映射，针对性静态测试会拒绝遗漏、
交换或常量端口；RTL测试覆盖正常撤销与停钟恢复。但没有物理亚稳态、
MTBF、完整时序例外/复位释放及实际布局签核，不能据仿真称完整CDC通过。

## 6. 文件与下一步

| 文件 | 原因与影响 |
| --- | --- |
| `rtl/capture/camera_frontend.v` | 单路生产封装，复用九模块，明确两个时钟域 |
| `project/frontend.json` | 独立Compile/Synthesize顶层，不改默认工程和有效约束 |
| `sim/camera_frontend_tb.v`、`camera_link_tb.v` | 新双实例顶层，共享驱动/计分板、参数分支及新契约检查 |
| 两个PowerShell入口、两个ModelSim do脚本 | 新增Frontend目标/套件，最终Map保护，原全部摘要清洁判定保留 |
| `tests/test_frontend.py`及原七个阶段测试 | 新增4项检查，旧测试仅扩展合法列表，原断言保留 |
| README、PDS_ModelSim、S2_board_adapter及本文 | 记录实际结果、失败证据和后续门槛，不覆盖历史记录 |

进度：封装已实现、双实例RTL已验证；独立综合已验证、直接Map不满足；
电气/极性/启动声明等7项OPEN不变，正式CDC/时序/板测待验证。
下一步先单独确定映射验证外壳的内部端口消费与诊断方案，关闭Map边界问题；
通过后再逐项推进板级适配，不能直接覆盖S1或跳到烧录。

复现（仓库根目录，每轮新建RunName，拒绝覆盖）：

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Frontend
.\FPGA_v1\scripts\build.ps1 -Target Frontend -Stage Synthesize
python -m unittest discover -s FPGA_v1/tests -v
```

## 7. 后续独立外壳结果

2026-12-20的S2.4c另增 `FrontendProbe`，完整复用本封装，
两个域内观测窗口在正常IO插入流程下通过Map及双实例RTL自检，
原九套仿真和S1 Map重新回归通过，详见 [S2.4c独立观测外壳](S2_frontend_probe.md)。
这解决的是新外壳的独立映射验证，不改变本页历史直接Map失败记录，
也不解除原Frontend入口的直接Map保护。无板级连线/约束变更，7项OPEN保留。
