# CAM0-only 内部诊断

2026-12-21。`camera_capture_diagnostic` 将一份现有 `camera_frontend` 与
`camera_stats_snapshot` 连起来。用途是给后续单前摄板级版本提供一个已验证的
内部诊断模块，不是板级顶层。

- 启动仍需明确提供电源/XCLK 声明和初始化命令，监测预算也由外部输入。
  不自动重试，不绑定硬件就绪，不选择旋转或实际 DVP 采样边沿。
- 共用复位异步断言、在控制域同步释放，再由原模块分别做本地复位和跨域握手。
  控制域读取初始化状态、超时和一份一致的好/坏帧计数；不直接读取 PCLK 域总线。
- PCLK 停止时没有新统计，系统控制时钟仍可诊断超时。复钟后的计数答复不代表
  又收到完整好帧。累计计数不是实测 FPS，也不是 DDR 发布或屏幕更新率。

```powershell
.\scripts\setup_modelsim.ps1 -Suite Cam0Diagnostic -RunName s2_cam0_diag_sim_next
.\scripts\build.ps1 -Target Cam0Diagnostic -Stage Synthesize -RunName s2_cam0_diag_synth_next
```

| 项目 | 本轮实际结果 |
| --- | --- |
| 行为仿真 | `s2_cam0_diag_sim_r2`：5 个 PASS、0 错误、0 警告。覆盖完整 SCCB 初始化、合成好/坏帧、统计背压、停钟时独立超时、复钟、共同复位清除挂起应答。输入为合成模型，不是实物相机。 |
| 失败快照 | `s2_cam0_diag_sim_r1` 的 430 ms 测试截止早于已有同配置模型完成初始化的时间；只修改测试台截止到 600 ms，RTL、SCCB 配置和等待不变。 |
| Compile/Synthesize | `s2_cam0_diag_synth_r1` 通过：968 LUT、541 寄存器、2.5 DRM18K（PDS 综合等效统计），未作整板占用或时序推论。 |
| 回归 | Baseline、Capture、Sccb、Init、Frontend、CameraStats 分别在 `s2_cam0_diag_reg_<suite>_r1` 重跑通过；静态检查 82 项通过。 |
| Map / P&R / 多角时序 / 物理 CDC / 板测 | 未执行该诊断模块的物理流程。入口实测拒绝 Map；`T12/GCLK3` 的最小时钟探针是单独证据，不等于该模块已布线。 |

下一步须先确认前摄模块的实物版本、DVP/SCCB/RESETB 电气、PCLK 输入窗口和
启动声明，再采用独立板级封装、约束与诊断输出做物理签核。未连接 DDR、HDMI
或 CAM1，未生成位流和操作硬件。

## HREF 输入极性（2026-12-21）

OV5640 规格与应用指南对 `0x4740[1]` 的描述存在分歧，见
[板级核对](S2_board_adapter.md#fpga-输入标准的适用条件)。
`camera_dvp_rx.v` 新增静态参数 `HREF_ACTIVE_HIGH`，在 PCLK 域把引脚值
归一为内部行有效信号；行结束、字节组装、同步重叠和异常判定统一使用该信号。
`camera_frontend.v`、`camera_frontend_probe.v` 和 `camera_capture_diagnostic.v`
透传参数，默认 `1` 保持原高有效行为。没有自适应翻转、运行时切换、新增 CDC、
传感器寄存器写入或采样边沿变化。板级顶层、引脚、电气和 FDC 不变。

| 本轮执行 | 证据与结果 |
| --- | --- |
| 低有效输入对照 | `s2_cam0_href_low_sim_r1`：旧 RTL 完成 SCCB 初始化，但没有确认有效帧，测试超时；保留失败快照。 |
| CAM0 诊断联动 | `s2_cam0_href_low_sim_r2`：显式低有效；初始化、好坏帧计数、停钟和复位 5 个 PASS 标记齐全。 |
| 采集与双路探针 | `s2_href_polarity_capture_r1` 按像素校验高、低有效的两路完整 720p，并覆盖小尺寸异常、同周期行结束和帧边界；`s2_href_polarity_frontend_probe_r1` 验证不同步两路各用一种 HREF 极性。输入均为合成数据。 |
| 其他受影响行为回归 | `s2_href_polarity_{control,watchdog,camera_link,frontend,event_cdc,frame_store,camera_stats}_r1` 全部重新执行。以上 10 组成功仿真均为 0 错误、0 警告；帧缓存用的仍是测试应答器。 |
| 编译与综合 | `s2_href_polarity_cam0_synth_r1` 默认高有效通过：968 LUT、541 寄存器、2.5 DRM18K；资源与综合 CDC 摘要的文件哈希均与原 CAM0 综合相同。这个结论不覆盖低有效配置的物理实现。 |
| 静态及构建边界 | 87 项静态检查通过；实际尝试 `Cam0Diagnostic -Stage Map` 仍被入口拒绝，理由是电气和时序未批准。 |

仍须确认实物 HREF/VSYNC 极性、DVP 采样边沿、2.8 V 模组电气与输入窗口。
本轮未执行物理 CDC、布局布线、快慢角板级时序或真实摄像头测试；未生成位流，
未操作硬件。

## CAM0 统计与 DVP 共用复位（2026-12-21）

控制域诊断复用原控制复位，统计 RAM 写侧及握手复用 `camera_frontend`
的 PCLK 复位，和 DVP 计数器同边界启动。这一增量不改采集配置、
上电声明或板级约束。快照有效和 `capture_stopped` 是两条不同握手：
复钟后可以先收到新快照，随后完成停止应答；未配置时不得恢复采集。

| 本次重跑 | 结果 |
| --- | --- |
| `s2_cam0_stats_shared_reset_Cam0Diagnostic_r1` | 保留失败快照：已读到新快照，但测试台错误地要求独立 STOP 握手同时完成。 |
| `s2_cam0_stats_shared_reset_Cam0Diagnostic_r2` | 只修正测试台的 STOP 等待，保持有界并检查采集未误启动；5 个 PASS，0 错误、0 警告。停钟期间共同复位，复钟后只见新请求结果。 |
| `s2_cam0_stats_shared_reset_synth_r1` | CAM0 内部模块 Compile/Synthesize 通过：1,029 LUT、731 FF、2.5 DRM18K；上一版为 1,032 LUT、733 FF、2.5 DRM18K。CAM0 综合网表不再包含统计自建复位链。 |
| 物理验证范围 | 只对 [P20/T12 合成统计探针](S2_camera_stats.md#复用采集域复位2026-12-21) 重跑布线和双角 STA；CAM0 内部诊断不作为板级顶层映射，实际 DVP 电气和时序未验证。 |

输入哈希与日志随各独立快照保留。完整 CAM0 候选仍未签核，无位流、无板测。

## 好帧率采样区间（2026-12-21）

诊断模块透传 `snapshot_request_tick` 和 `snapshot_return_tick`，可和
同一份好、坏帧计数一并读取。计算方法及断流语义见
[时间区间](S2_camera_stats.md#采集计数的时间区间2026-12-21)。
本增量只改 `camera_stats_snapshot.v`、`camera_capture_diagnostic.v`
及其两份自检；不改板级顶层、DVP、SCCB、初始化配置、公共脚本或 FDC。

| 本轮执行 | 结果 |
| --- | --- |
| `s2_capture_tick_cam0_sim_r1` | 五个自检标记通过，零错误、零警告。复用原 SCCB 应答模型及合成 DVP 输入；核对时间刻度透传、背压保持、停钟期间采样区间扩大以及复位清除。 |
| `s2_capture_tick_stats_sim_r1` | 独立快照仿真回归通过；核对了两种不同步 PCLK 下的采样区间。 |
| `s2_capture_tick_cam0_synth_r1` | Compile/Synthesize 完成：1,032 LUT、733 FF、2.5 DRM18K（综合等效）。与同配置历史综合相比增加 64 LUT、192 FF，只有两个诊断 RTL 输入的哈希改变。 |
| 静态及边界 | 92 项静态测试通过。`Cam0Diagnostic -Stage Map` 实测拒绝，未创建 Map 快照。综合的 305 个顶层端口位包含内部统计总线，不能视为物理 I/O。 |

本次未运行物理 CDC、Map/P&R、板级多角 STA 或真实摄像头；不报告实测 FPS。
仍缺 2.8 V 模组电气、720p 输入窗口、板级偏斜和启动声明。未生成位流，
未操作硬件。

## 首次诊断状态码（2026-12-21）

`camera_capture_diagnostic.v` 新增控制域寄存输出 `diagnostic_status[3:0]`。
它只读取同域状态，不增加 CDC、不反控采集、不依赖 PCLK 返回统计。
状态在 `ctrl_clk` 边沿更新，共同复位清零。不绑定板上 LED、极性或引脚，
不选定实物超时预算；现有 `init_error` 和 `last_register` 仍用于看具体原因。

| 状态码 | 含义 |
| --- | --- |
| `0x0` | 复位中或等待启动前提 |
| `0x1` | 可以接收显式初始化请求 |
| `0x2` | SCCB 初始化中 |
| `0x3` | 已配置，但目前未启用监测 |
| `0x4` | 开始监测或恢复中，尚无一组有效活动证据 |
| `0x5` | 监测状态正常，确认了 PCLK 活动和完整好帧 |
| `0x8` | 初始化/启动失败，详细原因看 `init_error` |
| `0x9` | PCLK 超时；两种超时同时有效时，优先报告停钟 |
| `0xA` | 好帧超时，但无 PCLK 超时 |
| `0xB` | 监测预算非法（任一预算为零） |

这是当前状态，不是故障历史或采集帧率；`0x5` 不表示 DDR 发布、视频输出或板测通过。
`s2_cam0_status_sim_r1` 使用真实诊断 RTL、合成 DVP 和 SCCB 应答模型，
逐项验证上表十种状态、双超时优先级、恢复到好帧状态，以及传感器不应答时的
`0x300A` 传输 NACK。原有计数一致性、背压、停钟和共同复位检查保留。
五个 PASS、0 错误、0 警告；同名入口实测拒绝覆盖，结果哈希保持不变。

`s2_cam0_status_synth_r1` Compile/Synthesize 通过：1,038 LUT、736 FF、
2.5 DRM18K。与 `s2_cam0_stats_shared_reset_synth_r1` 对照，设计输入清单
仅该诊断 RTL 哈希变化；增加 9 LUT、5 FF，4 位状态输出均从 `ctrl_clk`
寄存器导出。全量 98 项静态检查通过。未执行此版本 Map、P&R、物理 CDC、
多角 STA 或板测；未生成位流。启用真实诊断输出仍需板级绑定和时序覆盖。

随板《盘古50开发板(MES50HP)》§3.4.2、表 3-9（本地 PDF 第 33～34 页）
列 `LED1..4` 为 `B2/A2/B3/A3`、高电平点亮；与现有 S1 的
`status_led[0..3]` 引脚表一致。该信息只用于后续候选的观测接口，仍需确认
板卡版本及 Bank 0 实际供电设置。本轮没有把 4 位状态码接入 S1 或生成 CAM0 FDC。

## 停钟期间启动条件丢失（2026-12-21）

只修改 `sim/camera_capture_diagnostic_tb.v`。合成 DVP 的半行停钟、撤销
XCLK 就绪声明后，控制域独立报告 `0x8 / init_error=5` 并断言传感器复位；
此时 PCLK 的 STOP 握手尚未完成。复钟后快照由 `2 好 / 1 坏` 变为
`2 好 / 2 坏`，不误计好帧。就绪恢复后传感器复位按原序列释放，
但诊断失败仍锁存，未重新发出 SCCB 事务或恢复采集；须共同复位才能重新开始。
这并非物理 XCLK 检测，测试通过显式控制域输入模拟前提丢失。

- `build_runs/s2_cam0_startup_loss_sim_r1/`：本次 PDS Compile + ModelSim
  六个 PASS、零错误或警告，对照原快照 161 个设计输入与两个包装脚本均未变，
  仿真输入哈希只变更该测试台。
- `build_runs/s2_cam0_startup_loss_static_r1/static_tests.log`：98 项静态检查通过。
- 本增量未执行综合、Map/P&R、物理 CDC、双角 STA 或板测，不改变板级签核。
  LED 与未启用接口的依据见 [上电及未用引脚审核](S2_cam0_inactive_io.md)。

## 完整好帧首像素（2026-12-21）

旧 `s2_cam0_status_synth_r1` 网表只有 `data[7:0]` 的端口声明，没有负载；
此前的好帧计数能观察帧结构，不能观察像素内容。本次在
`camera_capture_diagnostic.v` 用 PCLK 锁存帧内首个 16 位像素，仅在
`frame_done && frame_good` 时提交。`camera_stats_snapshot.v` 可选用 81 位
RAM 负载，在同一 PCLK 边沿采样两项计数、首像素及有效位。帧判定恰好与
采样同边沿时传递新提交值，避免新计数配旧像素。其余统计使用者维持 64 位，
`camera_front_stats_probe.v` 只补端口连接，不改变探针行为。两份自检已更新。

`snapshot_first_pixel_valid` 为 1 只表示自共同复位以来曾提交好帧；
`snapshot_first_pixel` 是该快照对应的最近好帧首像素。坏帧、半帧和停钟不
替换它，非实时预览或整帧校验；结合原快照有效、采样刻度及超时状态解读。
无新跨域握手，不改变采集器、默认板级顶层、管脚和 FDC。

| 本次执行 | 结果 |
| --- | --- |
| `s2_cam0_first_pixel_sim_r1` | PDS/ModelSim 7 个 PASS，0 错误、0 警告。同几何两帧得到 `0x8114` 和 `0x5EC3`，并覆盖帧尚未结束、帧提交与 RAM 写入同边沿、坏帧、停钟撤销、应答背压和共同复位。输入为合成 DVP。 |
| `s2_cam0_first_pixel_{stats,probe}_reg_r1` | 统计与统计探针行为回归各自通过，0 错误、0 警告；默认格式不发布首像素。 |
| `s2_cam0_first_pixel_static_r1` | 101 项静态测试通过。 |
| `s2_cam0_first_pixel_synth_r1` | PDS 编译、综合通过：1,060 LUT、813 FF、3.5 DRM18K（综合等效）；比分别为 1,038 / 736 / 2.5 的旧版本增加 22 / 77 / 1.0。网表有 8 个 DVP 数据输入缓冲和 17 个首像素输出寄存位。 |
| 综合 CDC 报告复核 | 内部跨域计数不变：控制域到 PCLK 为 5 条 `CDC-3` 加 1 条原复位入口 `CDC-11`，反向为 4 条 `CDC-3`。未约束输入端口到 PCLK 的报告含 151 条 `CDC-1`、16 条数据 `CDC-2`、48 条 `href`/`vsync` `CDC-10`。这是未绑定板级约束的分类，不是物理签核，也未屏蔽告警。 |

快照保存输入哈希、仿真日志、结果、综合网表和 CDC 报告。本轮未执行
Map、P&R、布线后 CDC、板级多角 STA 或板测；未生成位流、未操作硬件。
真实输入窗口、偏斜、电气和未启用接口安全态仍是 CAM0-only 阻断项。
