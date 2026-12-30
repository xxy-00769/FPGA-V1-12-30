# 摄像头帧统计诊断快照

2026-12-21。为首次 CAM0-only 诊断准备控制域统计读取，尚未接入板级。
`FrontendProbe` 原有的域内观测窗口保持不变。

## 接口和 CDC

- `good_frames`、`bad_frames` 接同一 PCLK 域的 DVP 接收器计数。好帧指经完整
  判定的采集帧；坏帧含异常和中止。两者均不是 DDR 完整帧发布计数、显示更新计数
  或 FPS。计数自然按 32 位回绕。
- 控制域通过 `request_valid/request_ready` 提交一次请求。PCLK 在同一边沿把
  两个计数写入双时钟 RAM 的同一个地址并应答。控制域读出两项计数后，通过
  `response_valid/response_ready` 交付；暂停消费时保持数据，不覆盖或排队。
- 由调用方提供本域复位，复用 `cdc_bit_sync` 和未修改的 Logos 双时钟 RAM。
  计数不经逐位同步；只有请求和应答两条持久控制位穿过同步链。共同复位清除
  请求、应答和输出，两域分别同步释放。RAM 旧内容不需要擦除，每次响应前
  必须先有同次请求的写入，复位后旧内容不可见。
- PCLK 在写入前停住时，请求保持等待，不返回零值或旧样本。复钟后的应答不是
  健康信号；控制器应独立读取系统时钟域看门狗。模块不设硬件超时、不自动重试，
  不把计数窗口冻结为实际帧率指标。

## 初版修改与验证

新增 `rtl/diagnostics/camera_stats_snapshot.v`、`project/camera_stats.json`、
`sim/camera_stats_snapshot_tb.v` 和 `tests/test_camera_stats.py`。
公共构建及仿真入口仅新增 `CameraStats`；不改板级顶层、FDC、前端 RTL 或供应商 IP。

| 检查 | 本轮结果 |
| --- | --- |
| 两个不同步 PCLK 下的完整/坏帧/中止计数、64 位载荷、响应背压、停钟及共同复位 | `build_runs/s2_camera_stats_sim_r3`：7 个 PASS，ModelSim 0 错误、0 警告。DVP 输入为合成刺激，RAM 为厂商原始功能模型 |
| PDS Compile/Synthesize | `build_runs/s2_camera_stats_syn_r1`：通过，综合网表中有 2 个 `GTP_DRM18K` 和带 `PAP_ASYNC_REG` 标记的两条握手同步链、两条复位释放链。该结果不是布线后 CDC 签核 |
| Map | 入口按设计拒绝将内部总线视为封装 IO；本轮实测拒绝，未创建 Map 快照 |
| 回归 | Baseline、Capture、Init、RowMailbox：`build_runs/s2_camera_stats_reg_<suite>_r1`；Sccb：`build_runs/s2_pclk_readback_sccb_r2`。均 0 错误、0 警告 |
| 静态 | 75 项通过 |
| 板级集成、物理 CDC、P&R、时序、真实相机 | 未执行；无位流、无板测 |

保留失败快照：`sim_r1` 测试台缺少厂商 RAM 模型要求的 `GTP_GRS` 实例；
`sim_r2` 功能标记齐全但有 22 个未显式列出接收器未用输出的警告，判为失败。
`sim_r3` 只修正测试台，未改生产快照 RTL、厂商模型或告警门槛。

```powershell
.\scripts\setup_modelsim.ps1 -Suite CameraStats -RunName s2_camera_stats_sim_next
.\scripts\build.ps1 -Target CameraStats -Stage Synthesize -RunName s2_camera_stats_syn_next
```

接入 CAM0-only 前还需确认实际 DVP 电气、输入时序和启动声明，绑定诊断消费端，
复核布线后两条握手同步链、RAM 读写时序及共同复位覆盖。此模块只完成统计逻辑
增量，不关闭 [板级签核阻断](bringup_blockers.md)。

## 采集计数的时间区间（2026-12-21）

`camera_stats_snapshot.v` 新增 64 位 `snapshot_request_tick` 和
`snapshot_return_tick`。前者在控制时钟接受请求时取样，后者在控制时钟
锁存同次 RAM 读出数据并令响应有效时取样。两个时刻包含实际 PCLK 写入
时刻，但都不是精确的 PCLK 写入时间戳。计数和两个时刻在响应等待消费期间
一起保持；共同复位清除输出和控制时钟刻度。PCLK 停转使待处理样本的
时间区间变宽，消费端等待不计入区间。原两条握手同步链、复位连接及
RAM 写入和读出时序未改，不增加 CDC。

消费端计算好帧率时，取同一复位周期内的两个快照，设其时刻分别为
`[a0,b0]` 和 `[a1,b1]`。两次实际采样的时间间隔介于
`(a1-b0)/f_ctrl` 与 `(b1-a0)/f_ctrl`，其中 `f_ctrl` 为核实的控制时钟频率。
仅在 `a1 > b0`、计数增量可解释且没有跨复位时，才可按
`delta_good*f_ctrl/(b1-a0)` 到 `delta_good*f_ctrl/(a1-b0)` 报告好帧率范围。
好帧和坏帧增量分别计算；坏帧包括中止，不是传感器原始曝光帧计数。
诊断须同时报告区间内已知的断流或停钟，不能以恢复后的样本声称全程健康。
DDR 发布率、不同画面更新率和显示刷新率不从该数据推导。

`s2_capture_tick_stats_sim_r1` 实际重跑两个不同步的 PCLK 测试实例，
核对控制边沿刻度之差、PCLK 样本边沿位于区间、背压稳定、停钟区间扩大
及复位清除。七个自检标记通过，ModelSim 零错误、零警告；同名运行实测
拒绝覆盖，原结果哈希未变。测试时钟、输入帧和厂商 RAM 功能模型均不能
作为板级帧率和物理 CDC 验收。CAM0 联动和资源见
[诊断集成记录](S2_cam0_diagnostic.md#好帧率采样区间2026-12-21)。

## P20/T12 物理统计探针（2026-12-21）

`CameraFrontStatsProbe` 只复用统计快照、原样双时钟 RAM 和复位/同步器。
外部仅 `P20` 控制钟、`T12` 测试 PCLK、`B2` 观察灯；片内合成两项计数，
触发统计后将完整快照及时间刻度压缩到观察位。没有真实 DVP、SCCB、
摄像头复位输出、CAM1、DDR 或 HDMI。独立 FDC 的 20 ns、18 ns 是试验激励，
不是实测 PCLK 配置或 IO 电气批准。未加时序例外、假输入延时或宽范围分组。

```powershell
.\scripts\setup_modelsim.ps1 -Suite CameraFrontStatsProbe -RunName s2_cam0_stats_probe_sim_next
.\scripts\check_camera_clock_route.ps1 -FrontStats -RunName s2_cam0_stats_physical_next
```

- `s2_cam0_stats_probe_sim_r1` 因新测试台缺 `GRS_INST` 未加载模型；只修正
  测试台后，`s2_cam0_stats_probe_sim_r2` 逐次核对双计数同拍写入、读回、
  观察位及停钟/复钟，0 错误、0 警告。`CameraStats`、`Cam0Diagnostic`、
  `Baseline`、`Capture`、`Sccb`、`Init` 均在 `s2_cam0_stats_probe_reg_<suite>_r1`
  重跑通过；98 项静态测试通过。
- `s2_cam0_stats_physical_r1` 完成综合、Map、布局、布线和快慢角 STA。
  综合为 191 LUT、340 FF、2 个 DRM18K，非 CAM0 资源统计。Map 四条
  时钟网均启用专用路由检查；最终路径中 `P20 / IOL_327_210` 到
  `USCM_84_108`，`T12 / IOL_171_6` 到 `USCM_84_109`，布线无未布通网。
  Place 识别两条两级握手同步器及两条三级复位释放链。
- PDS 综合 CDC 对 `request_token → request_sync[0]` 和
  `sampled_token → sampled_sync[0]` 各报 `CDC-3 / Safe`。对探针共用
  POR 跨入 PCLK 复位链另报 `CDC-11 / Critical`。最终报告将该复位的
  异步入口列为 3 个跨域 recovery/removal 端点，复位释放到 RAM 的检查在
  相应本地域。RAM 写输入及控制在 PCLK 下检查，读出在控制域检查；
  没有把 64 位跨域数据当成 64 个直接同步的触发器路径。

| 测试约束下最差余量 | 慢角 (ns) | 快角 (ns) |
| --- | ---: | ---: |
| Setup | +0.614 | +0.994 |
| Hold | +0.179 | +0.085 |
| Recovery | +0.440 | +0.811 |
| Removal | +0.269 | +0.301 |
| 最小脉宽 | +8.102 | +8.282 |

已报告端点在这组试验关系下均无违例；`no_clock=0`、`no_input_delay=0`，
`no_output_delay=1` 为观察灯。但 `stats_ctrl` 与 `stats_pclk` 在实物上
没有固定相位。跨域首级 setup/hold 及异步复位入口的余量不能用作任意相位、
复位分配和亚稳态签核；`CDC-11` 未豁免。应在完整 CAM0 板级顶层与真实时钟
和复位声明确认后，核对同域级间路径、解析复位扇出，并逐条审查 CDC 约束覆盖。
现阶段不针对未知硬件补设约束，也不将探针替代 CAM0-only 验收。
逐角 32 条检查、CDC 状态和报告哈希在 `build_runs/s2_cam0_stats_physical_audit_r1/`。
默认板级不变，未生成位流，未做板测。

## 复用采集域复位（2026-12-21）

`camera_stats_snapshot.v` 不再内部生成两条复位链；分别接收 `ctrl_reset_n`、
`pclk_reset_n`。两者必须由同一次复位事件触发，时钟停止时仍能断言，并在各自
时钟域同步释放，不支持只复位一侧。`camera_capture_diagnostic.v` 将快照写侧
和 DVP 计数器接到同一个 PCLK 复位末级；`camera_front_stats_probe.v` 复用
既有两域复位。未改 RAM IP、DVP、通用同步器、FDC 或默认入口。

| 本次重跑 | 结果 |
| --- | --- |
| `s2_cam0_stats_shared_reset_CameraStats_r1` | 7 个 PASS，ModelSim 0 错误、0 警告；两种 PCLK 下，复位取消停钟时的旧请求，控制域可先受理新请求；复钟后只返回新样本。 |
| `s2_cam0_stats_shared_reset_Cam0Diagnostic_r2` | 5 个 PASS，0 错误、0 警告；含 SCCB 初始化、合成帧、断流诊断及共同复位。 |
| `s2_cam0_stats_shared_reset_CameraFrontStatsProbe_r1` | 1 个 PASS，0 错误、0 警告；保留原样双时钟 RAM 模型。 |
| 静态 | 修正 CAM0 测试台后完整重跑，98 项通过；日志和变更输入哈希在 `s2_cam0_stats_shared_reset_static_r1`。 |
| `s2_cam0_stats_shared_reset_route_r1` | 探针 Compile、Synthesize、Map、P&R 完成；191 LUT、340 FF、2 DRM18K，与前一探针相同。P20 和 T12 分别经过 `IOL_327_210`、`IOL_171_6` 到 `USCM_84_108`、`USCM_84_109`，四条时钟网保留专用路由检查。 |

在快慢两角共 32 行时序摘要中，报告的失败端点数均为零。最差余量如下，仅适用
于探针声明的 20/18 ns 关系。PDS 最终覆盖仍为 `no_clock=0`、
`no_input_delay=0`、`no_output_delay=1`，缺项是观察灯。

| 检查 | 慢角 (ns) | 快角 (ns) |
| --- | ---: | ---: |
| Setup | +0.737 | +1.075 |
| Hold | +0.179 | +0.085 |
| Recovery | +0.434 | +0.805 |
| Removal | +0.275 | +0.307 |
| 最小脉宽 | +8.102 | +8.282 |

Place 保留两条两级握手同步链和两条三级复位释放链。最终 RAM 路径报告辨明
`RSTA` 由 `pixel_reset/release_pipe[2]` 驱动，`RSTB` 由
`ctrl_reset/release_pipe[2]` 驱动；各自在本地域检查。两条握手仍是
`CDC-3 / Safe`。`CDC-11` 仍指向 POR 到 PCLK 复位链，最终 recovery/removal
明细逐一列出该链的 `[0]`、`[1]`、`[2]` 三个异步复位端，没有用豁免隐藏。
这是探针的物理核对，不等于异步任意相位、亚稳态、真实 DVP 或完整 CAM0
签核；未生成位流，未做板测。32 行时序摘要、CDC、复位路径及原始报告哈希见
`build_runs/s2_cam0_stats_shared_reset_route_audit_r1/result.json`。

## 同域级间路径与 RAM 复位端点（2026-12-21）

本轮用 `scripts/replay_cam0_stats_timing.tcl` 从既有布线数据库在独立副本
`build_runs/s2_cam0_stats_chain_timing_r1/` 重新出报告。PDS 默认每组只展示
3 条路径；本次将路径明细上限改到 1024，不改分析约束、工艺角或网表。
最终布线 ADF、快慢角十份检查摘要、覆盖、时钟交互和两份时钟网络报告
均与原快照逐份同哈希，没有重新布局布线。

| 同域端点最差已报告余量（ns） | 慢角 | 快角 |
| --- | ---: | ---: |
| 两条握手和两条复位链共 6 段，级间 setup | +17.157 | +17.390 |
| 同 6 段，级间 hold | +0.447 | +0.321 |
| 两块 DRM 的 `RSTA`，PCLK 域 recovery / removal | +16.794 / +0.780 | +17.160 / +0.557 |
| 两块 DRM 的 `RSTB`，控制域 recovery / removal | +18.692 / +0.672 | +19.117 / +0.499 |

`scripts/audit_cam0_stats_timing.py` 按报告 XML 核对每角 691 条 setup、691 条
hold、278 条 recovery 和 278 条 removal 明细与摘要的端点数一致。
共核对 72 条指定路径记录：含同域级间、两路首级 CDC、POR 到两条复位链
各三级，以及两块 RAM 复位口。当端点缺失、域归属异常、出现时序例外或
试验余量无效时审计失败。可用 Python 分别传入原布线快照和重出报告的快照；
输出为后者的 `cam0_stats_chain_audit.json`，同名拒绝覆盖已实测。
`build_runs/s2_cam0_stats_chain_static_r1/static_tests.log`：101 项静态检查通过。

在这份探针中，两路跨域数据只到各自同步链首级 D；从 POR 跨入 PCLK 域的
复位路径只落在该域三级释放链的 3 个异步入口，`CDC-11` 原样保留。
这些跨域入口的正余量仍仅对应 20/18 ns 试验关系，不用于任意相位或
亚稳态签核。真实 CAM0 候选必须用启用后的实际网表重验，不继承探针结论。
观察灯仍缺外部输出延时。未重跑 RTL 仿真，未验证实板、生成位流或操作硬件。
