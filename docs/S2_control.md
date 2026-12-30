# S2.3b PCLK 复位与采集控制 CDC

日期：2026-12-20。本步只增加独立控制模块并与已有 DVP RTL 联接自检，
不连接板级顶层、不改约束，不操作硬件。S2.3 尚未整体完成。

## 1. 接口与复用范围

新增 `rtl/capture/camera_capture_ctrl.v`，每路摄像头独立实例化。
复用 `reset_sync.v`、`cdc_bit_sync.v`，并与未修改的 `camera_dvp_rx.v`
联接测试；不直接将 `configured` 连接到采集器的 `capture_enable`。

| 接口 | 所属时钟域 | 契约 |
| --- | --- | --- |
| `ctrl_clk` | 控制域 | 独立于 PCLK，必须持续运行 |
| `reset_n` | 全局复位输入 | 异步断言，调用者须在控制域同步释放 |
| `configured` | 控制域输入 | 持续电平；当前由测试台合成，尚未连接初始化器 |
| `capture_request` | 控制域输入 | 持续电平；需要停止的撤销至少覆盖一个控制采样沿 |
| `pclk` | 每路独立像素域 | 可异步于控制时钟，也可停止 |
| `pclk_reset_n` | PCLK 域输出 | 全局复位异步断言，PCLK 三拍同步释放；普通禁用不拉低它 |
| `capture_enable` | PCLK 域输出 | 同步后的 grant 与 stop 组合限定，供同域 DVP 采样，不作门控时钟 |
| `capture_stopped` | 控制域输出 | 完整停止握手结束并处于 OFF；不是帧结果或传感器停机确认 |

`capture_stopped` 在复位期间为低；PCLK 不运行就不能完成初始停止确认。
若停止期间请求已恢复，OFF 仅保持一个控制周期，随后重新授予采集。
板级实例仍应以 CAM0/FRONT 和 CAM1/REAR 分别连接，不能共用单路停止确认。

## 2. 四相停止握手

控制域先注册 `grant_source` 与 `stop_source`，分别以两级电平同步器送到
PCLK 域；PCLK 域的注册确认再用两级同步器返回控制域。

```text
复位 -> STOP_HIGH：grant=0，stop=1
PCLK 采样到 stop=1 且 grant=0 -> 注册 ACK=1
控制域观察 ACK=1 -> STOP_LOW：清 stop，grant 仍为0
PCLK 采样到 stop=0 -> ACK=0
控制域观察 ACK=0 -> OFF，发布 capture_stopped
OFF 且 configured && capture_request -> 注册 grant=1，进入 RUN
RUN 中任一输入撤销 -> grant=0，stop=1，重新完整执行停止握手
```

ACK 要求同步后的 grant 本身为0，不能只看被 stop 屏蔽的使能；
否则清除 stop 时可能重新露出旧 grant。ACK 注册的 PCLK 沿上，
DVP 已经采样禁用并处理未完成帧。两根正向电平不要求同时到达：
停止时任一先到均使采集禁用；重新授权前必须收齐 ACK 高、低两阶段。
因此停钟期间一个控制周期的撤销不会被随后恢复覆盖。

普通禁用不复位 DVP：若存在未完成帧，DVP 仅产生一次带 `ERR_ABORT`
的坏帧结果，帧编号和累计计数保留；未开帧时不凭空产生坏帧。
重新使能只从下一次新 VSYNC 边界开帧，不接续半帧。
禁用与新 VSYNC 在同一 DVP 采样沿到达时，禁用优先，不另开新帧。

硬复位不同：即使 PCLK 已停止，也异步取消当前状态并清统计，
不保证产生中止脉冲；恢复后重新执行同步释放和停止握手。

## 3. CDC 审查与已知限制

| 路径 | 实现与静态审查结论 | 尚需验证 |
| --- | --- | --- |
| 全局复位到 PCLK 域 | 复用三拍 `reset_sync`；无 PCLK 不释放 | 板级复位来源、恢复/移除时序 |
| 控制域 grant 到 PCLK | 源端寄存、两级 `cdc_bit_sync`；只传持续电平 | 真实时钟约束、布局和亚稳态可靠性 |
| 控制域 stop 到 PCLK | 请求保持到 ACK，经过相同两级同步器 | 物理实现与完整系统 CDC |
| PCLK ACK 到控制域 | 源端寄存、两级同步；高低相完整握手 | 真实约束、系统级复位关系 |
| 像素、帧结果、帧编号和统计 | 本步不传输，不使用逐位电平同步 | 后续 FIFO/描述符握手和一致性方案 |

Map 日志保留了9个寄存器的 `PAP_ASYNC_REG` 属性：复位链3个，
三个电平同步器共6个。属性存在不等于放置、MTBF 或 CDC 签核通过。
独立 Control 项目无板级约束，不能把未约束路径全部切除后宣称通过。

控制输入撤销到 PCLK 实际禁用存在同步延迟；源端撤销不等于接收器瞬时停止。
未来 DDR 消费者必须在源端流失效/复位时使旧事务或 epoch 失效，
不能仅凭稍后到达的好帧结果发布旧事务。本步没有 DDR 发布逻辑。
所有像素仍是暂存数据，只有完整帧最终判定后才有可能进入后续发布流程。

PCLK 停止且输入未撤销时，本模块不会自动发现断流，也不会主动改变
已保持的 PCLK 域输出；普通停止确认会一直等到 PCLK 恢复。
硬复位可异步取消状态，但不能用它代替普通禁用所需的中止语义。
S2.3c 将使用独立系统时钟监测活动，不能依赖已停止的 PCLK 计时。
断流阈值、端到端时延和真实帧率均未在本步冻结或实测。

## 4. 修改文件与影响范围

| 文件 | 原因与影响范围 |
| --- | --- |
| `rtl/capture/camera_capture_ctrl.v` | 新增每路独立复位和停止握手，不内置 DVP 或初始化器 |
| `project/control.json` | 独立综合顶层与依赖，仅含控制器及复用同步器，Map 不包含 DVP |
| `sim/camera_control_tb.v` | 联接真实 DVP RTL，自检像素、坐标、帧编号、结果和计数 |
| `scripts/build.ps1`、`setup_modelsim.ps1` | 增加 Control，默认仍为 Baseline，沿用快照、哈希和拒绝覆盖 |
| `sim/modelsim_compile.do`、`modelsim_run.do` | 显式编译控制器和 DVP，新增有限波形记录分支 |
| `tests/test_control.py` | 新增3项结构、隔离及测试入口静态检查 |
| `tests/test_capture.py`、`test_sccb.py`、`test_init.py`、`test_startup.py` | 更新合法套件列表断言，保留原检查 |
| `README.md`、`docs/PDS_ModelSim.md`、`docs/S2_startup.md`、本文 | 更新入口、证据和未完成范围 |

既有采集、SCCB、初始化、启动、复位和同步器 RTL 不变；
默认工程、板级顶层、约束、厂商 IP 不变；旧工程只读。

## 5. 本轮验证结果

以下为本次实际运行，不是仅阅读旧通过记录。

| 项目 | 结果与证据目录（均在 `build_runs/` 下） |
| --- | --- |
| Python 静态检查 | 30项 PASS，不代替 HDL 仿真 |
| 首轮 Control RTL 仿真 | PASS，`s2_control_sim_r1` |
| 增补禁用/VSYNC 同沿及禁用时不得报好帧检查 | PASS，最终 `s2_control_sim_r2`，4个必需标记齐全，0错误/0警告 |
| Control Compile/Synthesize/Map | PASS，`s2_control_map_r1`；综合输入与当前哈希一致 |
| Baseline 回归 | PASS，`s2_control_baseline_regression_r1`，2个必需标记 |
| Capture 回归 | PASS，`s2_control_capture_regression_r1`，6个必需标记 |
| Sccb 回归 | PASS，`s2_control_sccb_regression_r1`，5个必需标记 |
| Init 回归 | PASS，`s2_control_init_regression_r1`，19个必需标记 |
| Startup 回归 | PASS，`s2_control_startup_regression_r1`，5个必需标记 |
| 本模块静态 CDC 路径审查 | 已记录上述接口和握手，不构成系统 CDC 签核 |
| 完整 CDC、综合网表功能、P&R、时序验收 | NOT_RUN |
| 真实双摄、板级电源/XCLK、DDR/显示、GUI 波形、烧录 | NOT_RUN |

五套回归均为 PDS 正常退出，ModelSim 0错误/0警告。
最终 Control 在9341ns仿真时刻结束，不是实物时延或帧率测量。
Map 在测试台边界扩展前执行；RTL、项目清单及构建脚本未随该扩展改变，
测试台不参与 Map，不需要把旧测试台冒充最终仿真输入。

Control 测试使用4×3小几何，前路 PCLK 半周期7ns、后路11ns且错开137ns启动、
后路 VSYNC 极性相反，另有半周期3ns的快速 PCLK 辅助用例，控制时钟周期10ns。
辅助编号2仅为第三种时钟比测试，不是系统新增第三路摄像头。
各路独立覆盖无 PCLK 不释放复位、三拍释放、配置未就绪不采集、半帧尾丢弃、
完整帧、用户禁用/配置撤销中止、停止保持、停钟期间短撤销及硬复位恢复。
不通过层次引用强行推动 DUT 内部状态。
原 Capture 回归另保留两路完整720p合成输入，但不等于真实摄像头验收。

默认单实例控制器映射为 **8 LUT、14 FF、0 latch、0 DRM/APM/PLL**，
不含 DVP、初始化或启动控制器。保留未约束时钟/IO告警，
工具推断1000ns时钟不代表真实控制时钟/PCLK时序已通过。
完整厂商库及 DDR 保护模型兼容性阻断不变，不修改模型、不用空壳替代。

复现（仓库根目录，每次使用新运行名）：

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Control
.\FPGA_v1\scripts\build.ps1 -Target Control -Stage Map
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Baseline
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Capture
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Sccb
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Init
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Startup
python -m unittest discover -s FPGA_v1/tests -v
```

下一最小增量是 S2.3c 独立系统时钟断流监测；
随后 S2.3d 再联动真实启动/初始化 RTL、引脚级 SCCB 行为模型和双路 PCLK 采集。
本步 `configured` 为合成输入，不能称为上述初始化到采集链路已经验证。

## 6. 后续记录

2026-12-20 已完成独立 S2.3c 断流监测，见 [S2.3c 断流监测](S2_watchdog.md)。
本页前述30项和对应运行目录保留为 S2.3b 历史记录；
S2.3c 本轮另重跑 Control，`build_runs/s2_watchdog_control_regression_r1`
为 PASS、0错误/0警告。真实初始化到双路采集的 S2.3d 联动仍待完成。

同日后续 S2.3d 已通过真实启动/初始化至双路控制/DVP、监测的模块联动，
见 [S2.3d 双路联动](S2_link.md)。本轮实际重跑 Control 的
`build_runs/s2_link_control_regression_r1` 为PASS、0错误/0警告。
上述30项及阶段边界保留为历史记录，板级连接与物理CDC签核仍未完成。
