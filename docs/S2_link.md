# S2.3d 双路摄像头模块联动

本步先只增加测试台、仿真入口及针对性检查，不修改生产 RTL。
通过公开端口串联真实启动、初始化/SCCB、采集控制、DVP 和监测模块；
SCCB 复用已有引脚级行为模型，不以合成 configured 代替初始化。
不接板级、不改约束、IP 或旧工程，不操作硬件。

## 1. 测试连接契约

每路拥有独立的启动器、初始化器、SCCB 总线、PCLK、DVP 和监测实例。
控制时钟为合成1MHz，PCLK 半周期分别3500ns/5500ns且错相；
图像为4×3合成数据。不是实物频率、帧率或性能门槛。

```text
外部 power_ready/xclk_ready 声明 -> startup_ctrl
sensor_reset_n -> SCCB 行为模型的复位
startup_ready + 人工 start 握手 -> 真实 ov5640_init/SCCB
configured && startup_ready && power_ready && xclk_ready && !failed
    -> 控制域 capture_allowed
capture_allowed + capture_request -> capture_ctrl
每路 pclk_reset_n/capture_enable -> 同域 DVP
monitor_request && capture_allowed && capture_request -> watchdog 开关
DVP frame_done/frame_good -> 同域 watchdog 好帧响应
```

外部声明仅为测试激励，不冒充实际电压/XCLK检测。
初始化失败保持到该路公共复位及新 start，不实现自动重试。
每路复位同时作用于该路握手两端，不只复位 PCLK 一端；
普通采集撤销不当作复位，必须保留 DVP 中止和统计。
监测健康不反馈到采集使能，避免关闭采集后等待好帧才能恢复的死锁。

测试中的 capture_allowed 连线不是已交付板级适配器。
声明撤销会先使控制域流失效，再经过 CDC 到 PCLK；
未来 DDR 消费者仍须独立取消旧事务，不能仅等 PCLK 中止脉冲。
没有像素、结果描述符或多位统计跨域传输，没有 DDR 完整帧发布。

## 2. 已验证的联动范围

- 正常双路：错时启动，提前 start 不起作用，完整真实 SCCB 配置后才采集。
- 后路 ID 错误：后路不采集，前路完整配置且持续取得好帧。
- 半帧撤销：一次中止、统计保留，重新启用丢弃半帧尾。
- 单路停钟：系统域继续超时计时，另一侧健康；停钟短撤销恢复必须实际中止。
- 启动前提丢失：初始化配置撤销并保持失败，新 start 不能绕过复位。
- 单路硬复位：公共握手两端一起取消；无 PCLK 时可完成 SCCB，
  但不释放 PCLK 域复位，恢复时从新帧开始，另一侧不受影响。

每次配置完成都检查真实 SCCB 的39次读、257次写、identified及无忙/失败。
启动完整5/1/20ms等待、表内两次100ms等待均保留，没有加速配置过程。
像素逐项比较前后摄标识、数据、坐标、帧编号、12像素完整性及帧结果统计。
普通撤销检查一次中止和计数保留；硬复位清除该路统计，不将其误当普通禁用。
重新使能先丢弃半帧尾，从新帧边界开始，不提前发布完整帧。

正常场景在后路取得健康证据后，每个控制周期持续检查其健康、
无初始化失败及配置有效，贯穿前路撤销、停钟、启动前提丢失和重新初始化。
后路错误ID场景在前路健康后逐周期检查前路，后路失败不允许新start绕过。
不是仅在各场景结束时抽查另一侧。两个场景并行，各自仍只有前后两路。

## 3. CDC 与撤销边界

| 路径 | 本步处理 | 尚未覆盖 |
| --- | --- | --- |
| 控制域配置/采集请求到各PCLK | 复用真实采集控制器的持续停止握手与同步器 | 物理亚稳态、布局与时序签核 |
| 各PCLK复位 | 异步置位、各自PCLK三拍释放；无PCLK不释放 | 板级复位源与实际释放约束 |
| PCLK/好帧活动到系统监测域 | 真实监测器的往返握手，独立控制时钟计时 | 板级预算及外部状态接口 |
| 初始化、启动与配置前提 | 同一控制域；各路独立复位 | 实际电源/XCLK声明来源及同步 |
| 像素、帧描述符、多位统计 | 仅测试台观察，无业务跨域 | 异步FIFO、描述符CDC及DDR消费者 |

启动前提撤销时，启动器的 `startup_ready` 是寄存输出，
初始化器正常态的 `configured` 撤销可能再滞后一控制周期。
测试连线将控制域 `power_ready/xclk_ready` 也纳入 `capture_allowed`，
不只依赖 `configured`；这不消除采集控制到PCLK的CDC传播延迟。
不能承诺像素瞬时停止，也未实现DDR旧事务取消或完整帧发布。
前提声明均为控制域测试输入，不代表已经检测实物电源或XCLK。

## 4. 本轮实际结果

2026-12-20 本轮实际重新运行，不是仅读取早期通过记录：

| 验证 | 目录或方法 | 结果 |
| --- | --- | --- |
| 双路联动RTL行为仿真 | `build_runs/s2_link_sim_r2` | PASS，9个必需标记，0错误/0警告 |
| Baseline回归 | `s2_link_baseline_regression_r1` | PASS，2个标记，0错误/0警告 |
| Capture回归 | `s2_link_capture_regression_r1` | PASS，6个标记，0错误/0警告 |
| Sccb回归 | `s2_link_sccb_regression_r1` | PASS，5个标记，0错误/0警告 |
| Init回归 | `s2_link_init_regression_r1` | PASS，19个标记，0错误/0警告 |
| Startup回归 | `s2_link_startup_regression_r1` | PASS，5个标记，0错误/0警告 |
| Control回归 | `s2_link_control_regression_r1` | PASS，4个标记，0错误/0警告 |
| Watchdog回归 | `s2_link_watchdog_regression_r1` | PASS，5个标记，0错误/0警告 |
| Python静态/脚本检查 | `unittest discover -s FPGA_v1/tests -v` | 37项通过，不代替HDL仿真 |
| CDC结构与连接检查 | 上述路径人工审查、联动自检和静态检查 | 限模块范围；完整CDC签核NOT_RUN |
| 板级约束检查、联动整体综合/映射/资源评估 | 未建立可综合联动顶层，未接板级 | NOT_RUN |
| P&R、时序、GUI波形、真实双摄板测 | 未执行 | NOT_RUN |

表内回归目录均位于 `build_runs/`。八轮各有90项设计输入和12项仿真输入，
已逐项核对当前文件、快照和清单哈希一致，两个入口脚本哈希也一致。
对照 `s2_watchdog_map_r2` 的89项原设计输入全部未变，
仅新增 `project/camera_link.json`；原9个Verilog测试台/模型也未变。
未修改旧工程；未改完整厂商库或DDR保护模型，兼容性阻断仍在。

最终仿真时刻为957516us，只是测试场景长度，不是启动性能或端到端时延。
测试末尾计数：正常场景前路好帧2、后路1493，坏帧均0；
前路经历硬复位，因此这些不是全场景累计值，复位前的中止已逐项自检。
错误ID场景前路好帧6、后路0，坏帧均0。
这些仅为合成4×3输入的自检计数，不报告实物FPS、DDR发布率或画面更新率。

`s2_link_sim_r1` 是新增持续健康断言前的通过轮次，保留但不作最终证据；
最终源码以r2为准。原有S2.3a/b/c的历史结果不改写成本轮结果。

## 5. 文件与复现

| 文件 | 原因与影响范围 |
| --- | --- |
| `sim/camera_link_tb.v` | 新增测试专用连接、合成图像驱动、两类场景及自检；不是生产封装 |
| `project/camera_link.json` | 九个真实RTL依赖的Compile包装，不是双路可综合顶层 |
| `scripts/build.ps1`、`setup_modelsim.ps1` | 增加CameraLink选择、Compile-only保护及9个必需标记；默认仍为Baseline |
| `sim/modelsim_compile.do`、`modelsim_run.do` | 编译联动真实RTL和既有SCCB模型，限制波形记录范围 |
| `tests/test_link.py` | 三项入口/结构检查，实际执行Synthesize/Map拒绝检查 |
| 其余六个阶段 `tests/test_*.py` | 仅扩展合法套件列表，保留原测试 |
| `README.md`、`docs/PDS_ModelSim.md`、本文及a/b/c阶段记录 | 补充本轮结果、边界和后续引用 |

新增 `CameraLink` 入口只允许 Compile 以准备仿真快照，
其 PDS Compile 顶层仍为既有初始化器；测试台不是可综合整机。
拒绝对该入口执行 Synthesize/Map，防止把单初始化器资源当成双路联动资源。
本步生产 RTL 不变，新增联动的综合映射、P&R、完整 CDC、时序和板级为 NOT_RUN。
快照内 `result.json` 仅记录前置Compile；联动结果看 `modelsim_result.json`，
结合 `pds_modelsim.log`、`sim/behav/run_behav_simulate.log` 及两份输入清单核验。
公共入口要求所有ModelSim完成摘要均0错误/0警告，未退回任一摘要放行的旧逻辑。

复现（仓库根目录，默认生成新运行名，显式指定时不得复用已有目录）：

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite CameraLink
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Baseline
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Capture
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Sccb
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Init
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Startup
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Control
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Watchdog
python -m unittest discover -s FPGA_v1/tests -v
```

下一最小增量为板级适配与约束缺口审查：确认控制时钟、各路RESETB/SCCB/DVP
引脚和电压、输入延时依据、电源/XCLK声明来源、启动请求及失败复位策略。
先记录证据与未知项，再单独建立可综合封装/板级集成及验证；
不能把本测试台直接当成板级连接方案，不在同一次修改中展开DDR、显示或OSD。
当前S2.3d仅完成模块联动仿真，S2/整机及真实双摄验收均未完成。
