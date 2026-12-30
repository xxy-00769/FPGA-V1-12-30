# S2.2b 摄像头初始化逻辑与验证

日期：2026-12-20。本步实现独立的 OV5640 初始化控制器、配置表和引脚级
行为仿真，不宣称真实传感器已经初始化，不宣称双摄整机调通。
新文件和改动均在 `FPGA_v1`，旧工程只读；未提交、推送、生成 bitstream、
烧录、连接硬件或操作 ARM。

## 1. 现状核对与复用

在 S2.2a 公共 SCCB 事务主机之上新增控制器，不修改已通过的事务 RTL。
旧 `cam_ov5640_config.v` 提供双次 ID 与 35 项回读参考；
旧 `cam_ov5640_table.v` 提供 259 项整理版表，包含 257 次寄存器写入和
两处 `ffff64` 标记。标记解释为等待 100ms，不作为 SCCB 寄存器写入。
这不等同于认定旧 CAM0 未明确列出的索引对应相同事务。

| 参考内容 | 本步决策 |
| --- | --- |
| 地址 3c，总线字节 78/79 | 复用，初始化专用于当前 OV5640 假设 |
| 300a/300b，期望 5640 | 高/低字节连续读取两遍，必须两遍相同且均为 5640 |
| 旧整理版 259 项顺序和值 | 复用正常档，不重新手写相机图像参数 |
| 3035 半速选择 | 固定 21，不导入 HALF_RATE 或默认后摄半速 |
| 3820/3821 旋转选择 | `ROTATE_180` 显式参数，默认 0 只是独立模块默认，不代表已确认安装方向 |
| 35 项关键寄存器回读 | 复用旧列表，普通项目全字节比较，3008 只比较 C0 |
| 多个物理总线驱动源 | 替换为每个初始化实例仅含一个公共 SCCB 主机 |
| 旧上电延时与摄像头复位 | 未照搬；由后续启动控制器提供 `startup_ready` 前提 |
| 硬件顶层、XCLK、引脚、显示和 DDR | 本步不修改、不连接 |

迁入时逐项比较新旧表，修正初次录入的 4 项差异后才运行首轮 HDL 仿真。
静态测试固定了正常/旋转两种配置各自的表序列及回读序列 SHA-256，
后续测试和构建不读取旧目录。行为模型复用表来检查完整事务顺序；
固定摘要另行防止模型与 DUT 使用同一张错误表而一同通过。

参考原文件 SHA-256：

```text
cam_ov5640_table.v
10550AC63039D1A7ED728808609F11EA83D3CBDFB215A33391743C411A5620D6
cam_ov5640_config.v
DC497123DE254FDBC3D0848A25FDC86A864AF14FB60874A81233162D2A9571D2
```

本轮 RTL 仿真与 Map 对应源码 SHA-256：

```text
camera_ov5640_profile.v
85B47AC54639D309EE011C6BD189FA08483E89B9CA3FD1ED1F5A57C0C9BCCCBA
camera_ov5640_init.v
7E89D7EE99D46800FCA5FE26A8F90EAEBA3333A23C3F5E050F58D7D5A92EFA19
camera_sccb_master.v (未改动)
BE3BA2923BB1AA61656F0D79CD5D1891F1CE27D490286DEED8AB5BC876911D87
```

## 2. 接口与顺序

```text
startup_ready + start 握手
  -> 两次完整 ID
  -> 按序写入配置表，执行显式等待
  -> 35 项掩码回读
  -> configured
任一事务失败 / ID不符 / 回读不符 / 启动前提失效
  -> failed，撤销 configured，保持错误，复位后才允许重新开始
```

| 信号 | 主要含义与约定 |
| --- | --- |
| `clk`、`reset_n` | 单一控制域，异步复位，接入时必须在该域同步释放 |
| `startup_ready` | 外部确认电源、硬件复位、XCLK 和必需等待已就绪的持续电平，必须属于 clk 域 |
| `start`、`start_ready` | 两者在时钟上升沿同时为 1 时开始一次初始化；未就绪的单拍不排队 |
| `busy` | 从接受 start 到成功/失败期间保持 1，表内等待也属于忙状态 |
| `identified` | 两次完整 ID 相同且为 5640；不代表配置或采集成功 |
| `sensor_id`、`confirmation_id` | 第一次和第二次实际读回的 ID；未读完的部分复位为 0 |
| `configured` | 全部写入和回读完成后才置 1，不等于真实视频已经有效 |
| `failed` | 失败保持至复位；禁止同时 configured，禁止自动重试 |
| `phase` | 当前阶段，编码见下表 |
| `error_stage`、`error_code` | 保留失败时阶段与原因 |
| `last_register` | 最近发起的寄存器地址，不是对物理故障根因的断言 |
| `expected_value`、`observed_value`、`compare_mask` | 最近操作的预期、实际读回、比较掩码；写操作不提供读回，observed 为 0 |
| `last_nacks`、`last_timeout` | 最近完成事务的总线结果，位定义沿用 S2.2a |
| `scl`、`sda` | 只由一个内部主机驱动，开漏，需要真实外部上拉 |

成功和失败都是一次性终态，新 start 不会排队或重新初始化；
只有模块复位才清除终态。成功后 `startup_ready` 丢失也会撤销
`configured/identified` 并转为失败，不能继续保留失效的配置就绪状态。
失效在 clk 域下一有效上升沿处理，同时复位内部事务主机以释放其输出。
不保证失效时正在应答的外部传感器也释放 SDA，后续重启仍需要外部启动序列。

本模块**不生成摄像头硬件 RESETB/PWDN，不产生 XCLK，不管理电源**；
未实现确定的板级启动时序。`startup_ready` 不能在未完成上述条件时简单绑 1。
当前只在测试台内由模拟驱动提供；真实电气时序和等待参数留给下一阶段核实。
`configured` 也不能直接跨域连接 PCLK 的 `capture_enable`。

阶段编码：

| 编码 | `phase` | 含义 |
| --- | --- | --- |
| 0 | IDLE | 等待启动握手 |
| 1 | ID | 两遍传感器 ID |
| 2 | WRITE | 配置表写入 |
| 3 | DELAY | 表内显式等待 |
| 4 | VERIFY | 配置回读比较 |
| 5 | DONE | 配置逻辑成功 |
| 6 | FAILED | 失败终态，具体位置看 error_stage |

错误编码：

| 编码 | 名称 | 含义 |
| --- | --- | --- |
| 0 | NONE | 未记录错误 |
| 1 | NACK | 本次事务存在 NACK 或未发送字节 |
| 2 | TIMEOUT | 本次事务等待总线超时 |
| 3 | ID | 两次 ID 不一致或不是 5640 |
| 4 | READBACK | 掩码比较不符 |
| 5 | STARTUP_LOST | 运行中或成功后，外部启动前提失效 |
| 6 | INTERNAL | 不支持的内部状态或表索引 |

总线错误以 `last_nacks/last_timeout` 定位本次事务。
ID 错误须结合两个完整 ID，不能仅用最后的 300b 地址判断出错的是低字节。
STARTUP_LOST 的总线字段可能仍是上一次完成事务的结果，
不能把它解释为已中止事务的真实 ACK 或读回结果。
本步没有覆盖内部寄存器硬件翻转故障，INTERNAL 路径不作为容错验收结论。

两处等待均用 `ceil(CLOCK_HZ/1000) * 100` 个控制时钟周期计数，
另有状态转换开销，不少于 100ms。没有生产/仿真两套延时参数。
默认 CLOCK_HZ=50MHz、SCCB_HZ=100kHz、WAIT_TICKS=400；
SCCB_HZ 仍是上限而非精确线速，限制见 S2.2a。
寄存器尺寸、曝光或分频值不构成真实 30fps 的证明，也没有冻结端到端时延。

## 3. 文件与影响范围

| 文件 | 原因和范围 |
| --- | --- |
| `rtl/capture/camera_ov5640_profile.v` | 独立配置及回读 ROM，保留显式等待和旋转参数 |
| `rtl/capture/camera_ov5640_init.v` | 顺序初始化、错误诊断、就绪撤销与一次性终态 |
| `sim/ov5640_sccb_model.v` | 测试专用的 SCCB 引脚响应、寄存器存储及故障注入，不是完整传感器模型 |
| `sim/camera_init_tb.v` | 18 个并发自检实例，正常两路采用不同控制时钟 |
| `project/init.json` | 独立构建入口，不加板级引脚或时序约束 |
| `scripts/build.ps1`、`setup_modelsim.ps1` | 新增 Init 目标/套件及必需 PASS 标记，默认仍为 Baseline |
| `sim/modelsim_compile.do`、`modelsim_run.do` | Init 独立依赖与有限信号记录，不记录模型寄存器数组 |
| `tests/test_init.py` | 表来源、表与回读一致性、项目隔离及入口检查 |
| `tests/test_capture.py`、`test_sccb.py` | 更新可选套件列表，保留旧测试 |
| README 和阶段文档 | 记录范围、复现方式和未完成项 |

未改动 S1 板级顶层、默认工程源列表、约束、厂商 IP、DVP 或 SCCB 主机 RTL。
真实两路摄像头及显示芯片仍保持复位。

## 4. 验证与结果

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Init
.\FPGA_v1\scripts\build.ps1 -Target Init -Stage Map
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Sccb
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Capture
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Baseline
python -m unittest discover -s FPGA_v1/tests -v
```

每次生成独立快照，拒绝覆盖。仿真成功的必需条件包含 18 个用例和
总测试共 19 个 PASS 标记、无 Error/Fatal、0 错误/0 警告及 PDS 正常退出。
每个正常完整初始化必须在物理测试引脚上完成 39 次读和 257 次写，
读回来自模型存储的实际总线写入值，不直接把 DUT 的 expected_value 回送给 DUT。

| 检查 | 实际结果和证据 |
| --- | --- |
| 首轮 16 用例 RTL 仿真 | PASS，`build_runs/s2_init_sim_r1`，0 错误、0 警告 |
| 扩展 18 用例 RTL 仿真 | PASS，`build_runs/s2_init_sim_r2`，19 个 PASS 标记齐全，0 错误、0 警告 |
| Compile/Synthesize/Map | PASS，`build_runs/s2_init_map_r1`，输入哈希前后一致 |
| SCCB 事务层回归 | PASS，`build_runs/s2_init_sccb_regression_r1`，0 错误、0 警告 |
| DVP 双路模拟采集回归 | PASS，`build_runs/s2_init_capture_regression_r1`，0 错误、0 警告 |
| 基础复位/CDC/原语回归 | PASS，`build_runs/s2_init_baseline_regression_r1`，两个 PASS 标记及三个厂商原语实际加载，0 错误、0 警告 |
| Python 静态检查 | 24 项通过，不替代 HDL 仿真 |
| 板级 CDC/复位网络、外部 IO 电气和时序 | NOT_RUN |
| 综合后功能、布局布线及布局布线后时序仿真 | NOT_RUN |
| 时序验收、真实双摄、采集帧率、DDR 与显示 | NOT_RUN |
| GUI 波形、bitstream 与烧录 | NOT_RUN |

18 个用例：

| 编号 | 场景与检查重点 |
| --- | --- |
| 0 | 非旋转全表初始化，必须等全部回读才 configured |
| 1 | 旋转全表初始化，与 0 使用不同控制时钟同时运行 |
| 2 | 两次 ID 一致但错误，禁止写配置 |
| 3 | 两次 ID 不一致，保留两遍 ID，禁止写配置 |
| 4 | ID 事务 NACK |
| 5 | 配置写数据 NACK |
| 6 | 回读地址+R NACK |
| 7 | 回读 3808 不符，保存预期/实际/掩码 |
| 8 | 首次事务前 SCL 卡低超时 |
| 9 | 配置写传输中 SCL 卡低超时 |
| 10 | 配置回读传输中 SCL 卡低超时 |
| 11 | 表内 100ms 等待期间启动条件丢失 |
| 12 | 等待期间异步复位，清除状态后重新执行全表至成功 |
| 13 | 3008 standby 位异常，不能被掩码忽略 |
| 14 | 3008 reset 位异常，不能被掩码忽略 |
| 15 | 已 configured 后启动条件丢失，撤销就绪 |
| 16 | 配置写传输中启动条件丢失，退出并释放主机输出 |
| 17 | 配置回读传输中启动条件丢失，退出且不得 configured |

所有用例先检查“启动前提未满足的 start 不生效”和“没有 start 不自行运行”，
并检查忙时 start 不排队、终态 start 不重启、失败诊断保持。
成功用例故意将 3008 低 6 位读成 3f，验证只比较 C0；13/14 则分别破坏两个
必须比较的位。模型在复位写后的下一次事务和最终回读首事务检查两处实际
仿真时间间隔均至少 100ms。最终总测试在 436028us 仿真时刻结束，
不是硬件初始化耗时、图像时延或帧率实测。

默认非旋转单实例 Map：**577 LUT、270 FF、1 APM、1 DRM9K、0 PLL、0 latch**。
PDS 的 DRM18K 等效占用为 0.5，指同一个 DRM9K，不能再额外加一次。
上述数值**包含内部 SCCB 主机**，不可再叠加 S2.2a 的 134 LUT/109 FF。
102 个独立顶层 IO 多为内部诊断端口，不是整机物理 IO 需求。
四个 SCL/SDA 同步寄存器的 PAP_ASYNC_REG 属性在 Map 中保留。

Map 保留了未约束 IO/时钟以及常量/重复寄存器优化告警，未屏蔽。
自动推断的 1000ns 周期不是已验收的 50MHz 指标；没有借此通过时序验收。
综合后的 APM/DRM 原语功能尚未仿真，本次仅报告 RTL 仿真与实际映射资源，
不把映射通过当作综合网表功能、板级 CDC 或物理时序通过。
原有完整厂商库/DDR 仿真兼容性阻断不变，未修改或分析受保护模型内部内容。

## 5. 进度与下一步

| 功能 | 状态 | 下一步 |
| --- | --- | --- |
| 单 PCLK DVP 接收器 | 已实现，独立验证 | 与配置就绪连接前先设计控制 CDC |
| 公共 SCCB 主机 | 已实现，回归通过 | 两路分别实例化，不共用状态 |
| ID/配置表/掩码回读 | 已实现，RTL 与 Map 通过 | 后续真实两路通信验收 |
| 实际摄像头电源/复位/XCLK 启动 | 不满足 | S2.3 核实板级前提，实现确定启动控制 |
| configured 到 PCLK、异常撤销及断流监测 | 不满足 | S2.3 设计控制同步、复位和系统域看门狗 |
| XCLK 来源、安装方向、RGB/BGR/采样沿 | 待确定/验证 | 继续使用资料和旧源码作为参考，不自行冻结实物结论 |
| 真实双摄并发初始化与采集 | 待验证 | 本步模型不能替代实物 |
| DDR 完整帧缓存、稳定显示、OSD/ARM | 不满足 | 后续阶段，不在本步接入 |

S2.3 先梳理确定的启动/复位与采集使能边界，再做配置控制域与两个独立 PCLK
域的联动仿真；断流监测需要独立运行的系统时钟，不能靠相机 PCLK 自行计时。
仍不操作硬件、不自行烧录，也不提前设置未确认的预警或系统时延阈值。

## 6. PCLK 配置回读增量（2026-12-21）

在最终 `0x3008` 之前增加一次 `0x4740` 只读检查：
`(observed & 0x2C) == 0x20`。`camera_ov5640_profile` 检查表提供
`check_last`，初始化器仍只在最后一次成功回读后置 `configured`。
检查范围是 PCLK 极性配置位和 VSYNC/HREF 两个 PCLK 门控位；**不写
`0x4740`，不比较 HREF/VSYNC 有效电平，不修改 FPGA 采样边沿**。
259 项写表、257 次实际写、两次 100 ms 等待、正常速率 `0x3035=0x21`
不变；正常读事务从 39 次变为 40 次（其中配置回读从 35 增为 36 项）。

初始化测试增加 18～20 号用例：分别破坏 bit 5、bit 3、bit 2，要求报出
`0x4740` 的回读异常且不置 `configured`。正常模型故意回 `0x23`，只验证
掩码不会误读 bits 1:0 为失败；该值不是传感器实测，也不用于产生 DVP 边沿。
联动和前端探针的读事务计数同步更新。

| 本轮执行 | 结果 |
| --- | --- |
| Python 静态检查 | 73 项通过 |
| Init PDS/ModelSim | `build_runs/s2_pclk_readback_init_r1`：21 个用例及总 PASS，0 错误、0 警告 |
| Init Compile/Synthesize/Map | `build_runs/s2_pclk_readback_init_map_r1`：通过，581 LUT；保留未约束 I/O 等告警 |
| 联动与前端回归 | CameraLink、Frontend、FrontendProbe 均通过，快照 `build_runs/s2_pclk_readback_<suite>_r1` |
| 基础回归 | Baseline、Capture 的同名前缀 `_r1` 通过；Sccb 的 `_r1` 因入口更新时输入哈希变化被拒绝，独立 `_r2` 通过 |
| 板级 P&R、时序及真实摄像头 | 未执行。本次只校验寄存器比特，不关闭电平、边沿、频率或输入延时阻断 |

## 7. DVP 模式与输出使能回读（2026-12-21）

由 CAM0-only 电气审查引入；两路共用 `camera_ov5640_profile`，所以两路
初始化均执行同样的只读检查。随板 `OV5640_DataSheet.pdf` V2.01 表 7-1
（文件第 101、102 页）将三项标为可读写；DVP 应用指南 V2.13 文件第 6 页
说明 8 位 RGB565 用芯片 `D[9:2]`。转接板 J4/J5 图示是 8 位接口，
实际模组到 FPGA 的位序仍需实物版本证据。

| 寄存器 | 原写值 | 掩码 | 比较结果应为 | 检查内容 |
| --- | --- | --- | --- | --- |
| `0x300E` | `0x58` | `0x1C` | `0x18` | DVP 模式及 MIPI TX/RX PHY 下电，跳过调试字段 |
| `0x3017` | `0xFF` | `0x7F` | `0x7F` | VSYNC、HREF、PCLK 和芯片 `D[9:6]`，不比较 FREX |
| `0x3018` | `0xFF` | `0xF0` | `0xF0` | 芯片 `D[5:2]`，不比较未用的 `D[1:0]` 和 GPIO |

三项排在 `0x4740` 之后、最终 `0x3008` 之前。两种方向的 259 项写表
摘要不变；每次完整启动仍有 257 次写、两段至少 100 ms 的等待，读事务
从 40 增至 43（4 次 ID、39 次回读）。初始化状态机、SCCB 主机、写入
设定、采样边沿、驱动强度、板级约束和顶层未改。只读结果验证受掩码
覆盖的当前配置，不证明物理引脚在活动、输出有效，或读值来自本次写入。

`sim/ov5640_sccb_model.v` 在正常响应时改变未比较的位；`sim/camera_init_tb.v`
新增 21～25 号用例，分别破坏 DVP 选择、两类 PHY 下电位、PCLK 输出使能和一个
DVP 数据位。对应检查在第 40、40、40、41、42 次读处失败；不得发布 `configured`，
应保留地址、期望值、读值及掩码，并且拒绝再次 `start`。原用例仍覆盖通用复位后重启。
联动/诊断测试台、静态断言和 ModelSim 必需标记同步更新，复用原快照入口。

| 本轮执行 | 结果 |
| --- | --- |
| Python 静态检查 | 101 项通过；`s2_dvp_pad_readback_evidence_r1/static_tests.log` |
| PDS/ModelSim 初始化 | `s2_dvp_pad_readback_init_r1`：26 个用例及总 PASS，0 错误、0 警告 |
| PDS/ModelSim 回归 | Baseline、Capture、Sccb、CameraLink、Frontend、FrontendProbe、Cam0Diagnostic 均通过，0 错误/警告；快照 `s2_dvp_pad_readback_<suite>_r1` |
| PDS 综合及映射 | `s2_dvp_pad_readback_init_map_r1`：单初始化器 592 LUT、277 FF、1 APM、1 DRM9K（0.5 DRM）；未约束 I/O 告警保留 |
| 前摄诊断 PDS 综合 | `s2_dvp_pad_readback_cam0_synth_r1`：通过；与前一版前摄综合的 161 项输入相比，仅回读 ROM 变更 |
| 板级管脚/电气、实际 P&R、物理 CDC 与多角 STA、实物摄像头 | 未执行候选签核；仍见 [前摄电气预算](S2_cam0_io_budget.md) 和 [烧录准备](bringup_blockers.md) |

所有快照位于 `build_runs`，含输入哈希及独立日志。没有生成位流或操作硬件。
