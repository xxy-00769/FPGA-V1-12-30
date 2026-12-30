# 单前摄 720p DDR 接入准备

先完成只读审查和规划；随后仅适配内部视频核心并做离线自检，未接入板级顶层，
未改 DDR IP 或板级约束，未生成位流或上板。
目标是 CAM0 原生 1280×720 RGB565 经 DDR3 整帧双缓冲后，按现有 720p HDMI 模式满屏显示。
不连 CAM1/W6、不改白平衡、不引入 1080p、OSD 或 ARM。可随时回退到
[已实测的无 DDR TEST5](CAM0_TEST5_reference.md)。

## 已有证据及阻断

| 路径 | 可以复用的成果 | 不可外推的结论 |
| --- | --- | --- |
| S3/S4 内部数据链 | [S3 帧缓存](S3_frame_store.md)已检验打包、分区、帧所有权、写排空及坏帧拒绝；[S4 满尺寸压测](S4_video_core.md#s45-满尺寸读写并发)逐拍和逐像素通过两路合成 720p 并发、消隐换页。 | 内存用脚本应答，写后可读确认由测试台提供。没有真实 DDR 刷新、最坏服务时间或整板时序证据。 |
| 历史前摄写侧 | [满行写侧试验](../bringup/README.md#前摄写侧修复)有等待新 VS、满行才发请求和 `ddr_wdone` 限制在途行；已验证短行、中断、停钟、背压和合成整帧。适合做回归用例。 | `frame_wirq` 来自 VS，不是整帧可读；`ddr_wdone` 不证明写后可见性。历史顶层不直接用作新的板级壳。 |
| 官网及旧工程 | [官网前摄顶层](../bringup/official_cam0/source/rtl/hdmi_ddr_ov5640_top.v)用 `fram_buf → wr_rd_ctrl_top → DDR3_50H`。旧工程 `rtl/board/fpga_gsv1_top.v` 为多个帧缓存加网络/显示仲裁。参考原生口和真实板上链路，保留原件。 | 不沿用多路历史拓扑或写完成推断。原厂位流已能单摄出图，不代表自主 PDS 2025.2 实现已签核；[官网历史 FDC](S1_ddr_phy_audit.md#随板视频例程的时序覆盖对照2026-12-21)跳过了当前要查的跨域路径。 |
| DDR 厂商模型 | [扩展诊断完整上电等待](../build_runs/ddr_diag_extended_phy_full_r1/result.json)通过。200/500 us 等待后校准，覆盖八段地址、五种图案、160 写和 160 读突发，含掩码写，仍有训练模型告警。 | 该范围不证明实际板卡复位满足时序，也不保证帧尺寸写后可见性、持续带宽或外部 DQ/DQS 窗口。 |

当前 [工程 DDR IDF](../vendor/DDR3_50H/DDR3_50H.idf)与隔离官网前摄副本同 SHA-256
`8CCB3FF0BBF48C102C0E91384D4B9B4ED3D62ACE98A9B63C94FF28437C800FCF`。
这是 2022.1 生成的 Logos HMIC_S `022003` v1.4、32 位 DQ、800 Mb/s 配置。
现有包装从板上 50 MHz 参考驱动 IP，约束为 100 MHz 用户时钟及 400 MHz PHY I/O 时钟；
是实现设置，不是实测。S1 默认入口仍无用户读写业务。新候选须在 PLL 和校准就绪后按域释放
用户逻辑，停钟/掉就绪能由独立系统时钟撤销会话；不能只往相机端或 FIFO 一侧打复位。

| 既有 PDS 2025.2 候选 | 最差 recovery/removal（ns） | 仍未满足 |
| --- | --- | --- |
| [官网派生前摄全链 `iq_cam0_wr_lines_r1`](../build_runs/iq_cam0_wr_lines_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr) | 慢角 `-5.912/-4.863`，快角 `-3.693/-3.000` | 快角另有 DDR 同域 hold `-0.006`、旧 PCLK/2 与 DDR/像素跨域项，43 个输入及 85 个输出方向缺外部延时。慢角最差 recovery 与 `ddrphy_dqs_rst` 到 `ioclk0` 的 DQS 复位路径相关。 |
| [隔离 DDR-only 控制器本地复位试验](../build_runs/ddr_controller_reset_map_r1/trial_audit.json) | 慢角 `-3.179/-2.940`，快角 `-1.115/-1.769` | 每角清除 16 个**控制器** removal 端点；保护 PHY 仍有 6 组 recovery、4 组 removal 失败，8 条写均衡 CDC 告警，32 个输入及 78 个输出方向缺外部延时。未合入前摄全链。 |
| [扩展 DDR-only 原电气对照](../build_runs/ddr_diag_extended_local_reset_map_r1/local_reset_comparison_audit.json) | 慢角 `-3.078/-2.733`，快角 `-1.075/-1.625` | 控制器 removal 失败端点已清零；PHY 的 DQS 和训练复位仍未过。DDR-only 仍不可生成上板位流。 |

隔离试验中，最差慢角 recovery 是训练复位到 `RST_TRAINING_N`；DQS 复位则是另一类端点。
[既有行为模型](S1_ddr_phy_audit.md#phy-复位释放的行为模型观测)观察到 DQS 复位在申请停钟时释放，
训练复位却与 I/O 时钟同一模型时间戳。只能分开向厂商核实适用条件，不能据此免检；
最差慢角训练路径即使假设零数据布线仍为 `-1.337 ns`，不值得盲调路由反复试。

[DDR 实装料号与标称电压已核实](S1_ddr_hardware_fit.md)；精确速度档、PCB 偏斜、
训练覆盖、DQ/DQS/DM 及 CK/命令窗口仍需核实。原例程 HSTL15/端接关闭与现有 IP
指南的 SSTL15、端接要求不视为等价；已有端接试验不是电气或板测签核。保持原硬件及电气。

## 最小连接关系

| 层 | 复用与接入边界 |
| --- | --- |
| CAM0 前端 | 从 TEST5 保留 B 配方、SCCB、上电和异步复位同步释放、T12 首拍及 `camera_dvp_rx`。第一版固定实景，把 RGB565 像素、坐标、SOF/EOF、好坏状态及两种帧编号完整送出；不抽样、不接诊断页 RAM。保留 TEST5 写前的红蓝字段交换一次，S4 输入按归一化 RGB565 解释；用已知像素与 TEST5 输出对照，不能重复交换。 |
| PCLK → 用户钟 | 复用 [事件 FIFO](S3_event_cdc.md) `camera_event_cdc`，128 位 × 512 字，124 位有效。同拍 EOF/SOF 必须保留两个 ID，溢出整帧丢弃，失效时协调 epoch 和复位；不要反压传感器。绑定两方向各 10 位 Gray 指针到首级的约束，核对实际端点，勿用宽泛例外覆盖。 |
| DDR 写入及所有权 | `camera_frame_ingress → frame_burst_writer / frame_slot_owner → ddr_burst_arbiter → ddr_native_burst → DDR3_50H`，沿用 S3。内部核心设 `ENABLE_CAM1=0`，只生成 CAM0 写入通道，仅要求两个前摄槽地址对齐、范围合法且互不重叠；默认双路仍验证四个槽。到真实 `DDR3_50H` 的板级连接待做。 |
| 写后可读确认 | S3 的 fence 应答须匹配 `slot/epoch/frame_id`，并证明已排空且可见。取得适用于本 IP 的顺序保证或验证独立读回/屏障机制；不能把 `frame_good`、VS、写末拍、`ddr_wdone`、固定延迟或 DDR-only 自检当作 fence。坏帧、取消和掉线也要排空旧事务才能复用槽。 |
| DDR 读回及 HDMI | 复用 `frame_row_reader → display_row_mailbox → dual_camera_scanout` 的行读、双时钟行槽及扫描边界机制。原 `FITS` 固定为双窗口宽度；现按启用的窗口计算，`ENABLE_CAM1=0` 时 1280×720 足以启用 `frame_prepare`，只生成两个前摄行邮箱。板级接入时保持 TEST5 的 1650×750 总光栅、约 37.1212 MHz 像素时钟、MS7210 配置及输出相位。 |

消隐时停止旧请求，排空在途读和行槽消费，再切换显示所有权；只在新帧首启用新租约。
行迟到时整行黑或等下一扫描，不能读到正在写的页或半路换帧。采集好帧、DDR 完整可读发布、
实际完整呈现和不同帧更新率分开统计；显示名义刷新率及 TEST5 的 G 不当作采集帧率。

每槽 `1,843,200` 字节，`460,800` 个原生地址单位；每行 80 个 256 位拍、5 个 16 拍突发，
每拍为 32 字节、原生地址递增 8。两个 2 MiB 槽仅为地址规划，实际基址与跨列/行/Bank 读回
再验证。假设 30 次采集写入和 30 次整帧扫描每秒，纯载荷 `110.592 MB/s`；未计刷新、
读写切换、排队、fence 和峰值延迟。用真实最坏服务窗口验算 512 深度及逐行预取截止。
TEST5 大页 RAM/诊断已占 133/134 个物理 DRM，不能整体叠加；历史全链 19 个物理 DRM
及孤立 S4 核心的 32 个 DRM18K 都不能代替新候选的映射利用率。

## 本轮内部适配及仿真

- [`dual_camera_video_core`](../rtl/display/dual_camera_video_core.v)、
  [`dual_camera_frame_store`](../rtl/memory/dual_camera_frame_store.v) 和
  [`dual_camera_scanout`](../rtl/display/dual_camera_scanout.v) 的 `ENABLE_CAM1` 默认仍为 `1`。
  设为 `0` 不产生后摄写入、租约同步、行邮箱和统计，也不等待后摄邮箱排空。
- [720p 视频自检](../sim/dual_camera_video_core_tb.v)经实际采集 RTL 和事件 FIFO 输入合成 DVP
  数据，模拟 PCLK、DDR 用户钟和像素钟三个独立域。无降采样，红蓝字段只交换一次；两张各
  921,600 像素的好帧逐像素匹配，DE/HS/VS 对齐，通过写入校验、消隐换帧和 CAM1 隔离。
  错槽、错 epoch、错帧号及未排空响应不能发布，短帧不能发布；DDR 就绪丢失后，单独恢复就绪
  不会重启业务，测试台联合复位后才显示新采集且经 fence 确认的帧；恢复帧检查了完整写入和
  显示开头 32 像素，不计为第三张完整显示校验。
- [PDS 编译](../build_runs/s4_cam0_720p_dvp_sim_r3/result.json)和
  [ModelSim VideoCore](../build_runs/s4_cam0_720p_dvp_sim_r3/modelsim_result.json)通过，
  [仿真日志](../build_runs/s4_cam0_720p_dvp_sim_r3/sim/behav/run_behav_simulate.log)零错误、零警告，
  同次保留默认双路满尺寸读写用例；默认双路
  [FrameStore 回归](../build_runs/s3_frame_store_cam0_compat_r1/modelsim_result.json)及
  [内部综合](../build_runs/s4_cam0_compat_core_synth_r1/result.json)通过。
- [部分写入掉线的 FrameStore 回归](../build_runs/s3_frame_store_ddr_partial_loss_r1/modelsim_result.json)
  在一个写突发实际传入 3/16 拍、另一路仍等 fence 时撤销 DDR 就绪。两页均不发布，
  单独恢复就绪不会继续旧事务；联合复位换 epoch 后拒绝旧 fence，只接受完整新页。
- [短整链 FIFO 压力用例](../build_runs/s4_cam0_fifo_pressure_sim_r1/modelsim_result.json)使用
  256×6 合成 DVP，保持 512 深度的真实事件 FIFO。脚本 DDR 接受首个写地址但暂停接收写数据，
  压满 FIFO 后两端锁存故障；恢复写入只排空 16 拍，坏页即使收到匹配应答也不发布。
  联合复位换 epoch 后拒绝旧应答，新帧在消隐期切换，1,536 像素及 DE/HS/VS 全部匹配。
  ModelSim 退出 0，编译和仿真摘要零错误、零告警。未重跑满尺寸套件，也不验证实际 DDR
  反压时长、720p 行服务预算或物理 CDC。
- [单路 PDS 内部综合](../build_runs/s4_cam0_720p_core_synth_r2/console.log)通过：
  3,821 LUT、1,709 FF、16 DRM18K、0 APM。检查综合网表仅有前摄写入通道和前摄行邮箱。
  运行 `.\scripts\build.ps1 -Target VideoCore -Stage Synthesize -Cam0Only720p -RunName cam0_core_next`。
  此顶层没有接 DVP 事件 FIFO、板级收发、DDR PHY 或真实 fence；不把内部总线映射为物理 I/O。
  保留的综合 r1 接受了参数选项但未应用覆盖，输出仍为默认双路，不作为单路资源证据。

自检使用合成 DVP 源、脚本应答、合成可见性 fence、固定 epoch 和测试台驱动的联合复位，
未连 SCCB 真实摄像头，也未验证真实 DDR 写后可见性、自动恢复策略、物理 CDC 或
DVP/HDMI 板级时序。上述运行未执行映射、P&R 或多角签核。TEST5 仍是实板参考和回退版本。

## 单路写尾延后与行截止自检（2026-12-24）

`.\scripts\check_cam0_line_service.ps1 -RunName s4_cam0_line_service_sim_next` 从当前
`project/video_core.json` 快照输入。新增 `cam0_line_service_tb`，不改生产 RTL。
[r4 结果](../build_runs/s4_cam0_line_service_sim_r4/modelsim_result.json)及
[详细计数](../build_runs/s4_cam0_line_service_sim_r4/modelsim.log)：ModelSim 退出 0，
编译与仿真均 0 错误、0 告警。r1 的检查脚本拒绝了初始化提示，r2 工作 ini 只读，
r3 起在快照内复制可写配置并用宏执行；r4 加并发读阻塞及积压统计。

- 1280×8 合成 DVP，1650 像素行周期，像素周期 26.938 ns，DDR 用户钟周期 10 ns。
  经过实际接收、事件 FIFO、帧缓存控制、行邮箱与扫描 RTL；DDR 原生应答和 fence 为测试台驱动。
- 新页写末拍被接收但可读存储仍为错误值。拒绝未排空应答，越过一次换帧边界仍逐像素
  显示旧页。测试台更新尾拍后再拒绝错槽、错 epoch、错帧号应答；正确匹配后才发布，
  下一扫描换页。只验证消费端，不提供真实硬件排空信号；[模型数据对照](S1_ddr_diagnostic.md)
  也不能代替可读承诺。
- 旧页读和新帧写并发时，第 2 行首突发 AR 握手后阻塞读返回 1,200 周期（12 us），
  源端已接受但下游未消费的事件峰值为 200（含输出寄存器），随后排空，无溢出、缺行。
- 以下独立扫描没有新帧写竞争。两行槽预取中，行 0 末像素后到行 2 首像素前的观察窗口
  约 `(2×1650−1280)×26.938 ns = 54.415 us`，不能当作稳态每行可用时间。
  表中单位为 100 MHz 用户钟周期，按模拟像素负沿观察；余量含行邮箱跨域，不是 STA slack。

| 注入读暂停 | 释放至 AR | AR 至行结果 | 行结果至像素域可用 | 距行首余量 | 结果 |
| ---: | ---: | ---: | ---: | ---: | --- |
| 0 | 9 | 244 | 14 | 5175 | 完整 |
| 4900 | 8 | 5144 | 14 | 275 | 完整 |
| 5600 | 9 | 5847 | 14 | -429 | 仅行 2 全黑，缺行脉冲一次，无半行拼接 |
| 0 | 9 | 256 | 15 | 5162 | 下一扫描恢复 |

六次扫描计完整呈现 5、不同帧 2、不完整 1，检查行同步、有效像素和迟到整行黑。
以上离散测试点不保证实板 720 行持续服务或 512 深度能覆盖所有反压；仍需实测刷新、
仲裁、行切换、最大写阻塞及读服务时间。未重跑满尺寸套件、P&R 或板测。

## DDR 测试图到 HDMI 的离线贯通（2026-12-24）

[`ddr_test_pattern_source`](../rtl/diagnostics/ddr_test_pattern_source.v)在 DDR 用户域生成
满尺寸 RGB565 和 SOF/EOF，用相同 S3/S4 帧缓存、所有权和行扫描；扫描输出交给
[`hdmi_sdr_launch`](../rtl/display/hdmi_sdr_launch.v)在像素下降沿统一送 RGB888 和同步。
不接真实相机、PHY 或 MS7210。新增 `frame_start_ready` 仅供同域的可暂停图案源使用：
DDR、地址配置、会话、写入口和空闲页均有效后才允许开帧，需独占该通道并使用新的帧号。
真实 DVP 仍沿用 `event_ready`，原始事件、写后可读应答、换页条件和默认双路行为不改。

`.\scripts\check_cam0_line_service.ps1 -DdrPattern -RunName <new_run>` 的
[满尺寸仿真](../build_runs/ddr_hdmi_pattern_admission_sim_r1/modelsim.log)在 DDR 离线、
未配置地址和两页都被占用时保持请求但不启动，旧页释放后恢复可启动。
400 周期的写反压期间保持待发事件；两帧 1,843,200 像素逐像素比对，读写各 115,200 拍，
检查突发顺序、消隐换页及下一上升沿的 27 位并口数据，编译和仿真零错误、零告警。
[原前摄短回归](../build_runs/s4_cam0_line_service_admission_compat_r1/modelsim_result.json)通过。

[当前单路核心综合](../build_runs/cam0_core_admission_synth_r1/console.log)为
3,817 LUT、1,709 FF、16 DRM18K、0 APM；不含图案源或并口发数。
早期 [图案源](../build_runs/ddr_hdmi_pattern_source_synth_r1/result.json)（尚无启动门控）
和 [并口发数](../build_runs/ddr_hdmi_pattern_launch_synth_r1/result.json)独立综合为
168 LUT/55 FF 与 0 LUT/27 FF，均为 0 DRM18K/0 APM。这些都是未做板级约束的
内部综合，不能直接相加作板级实现资源，也不代表物理时序。无映射、布线或位流。

仿真用脚本原生响应和合成 fence；[厂商模型紧邻读回和复位边界](S1_ddr_diagnostic.md#原生口紧邻读回与复位边界2026-12-24)
仍不能提供真实 `quiescent/visible`。接入板级前仍需明确控制器写后可见与复位排空契约，
并核查像素停钟时的并口复位及重新起钟，不用测试台行为替代实际 PHY。

## 原生 720p 接入壳与故障恢复

- 内部 [`cam0_ddr_video`](../rtl/display/cam0_ddr_video.v)共用 CAM0 和测试图的帧发布及消隐换页。
  [满尺寸 R5](../build_runs/cam0_ddr_native_720p_sim_r5/modelsim.log)经合成 DVP 逐点核对
  921,600 像素、3,600 个读突发。原生口、复位清空证明及逐槽可读确认仍由测试台生成。
- [联合回归 R9](../build_runs/cam0_ddr_session_integration_sim_r9/modelsim.log)验证坏帧拒绝、
  旧票据拒绝、停钟/掉就绪、配置撤销和复钟后新页发布；会话撤销时 SDR 并口即使无像素边沿也清零。
  [旧版反例](../build_runs/cam0_ddr_native_stall_reproduction_r1/modelsim.log)中读响应停住但时钟仍在线，
  会话未隔离；R9 中原生口的 AW、W、AR、R 四类停顿均在设定阈值触发，阈值拍的有效写数据不误报。
  `64` 周期是仿真/综合输入，不是实装阈值；监测默认关闭，仅适用于当前串行原生口。
- [`ddr_session_guard`](../rtl/memory/ddr_session_guard.v)的启动/复位动作在当前壳内只用于
  模型控制器。不得把超时、会话撤销或 `controller_reset_n` 直接作为物理热复位依据。
  带事务复位的厂商模型已经报错；真实接入须有保持/排空已提交请求及安全复位顺序的依据，
  然后另行确认新票据的旧事务清空。校准成功不能充当清空或帧可读证明。
- [PDS R8](../build_runs/cam0_ddr_session_synth_r8/result.json)只做内部综合：4,341 LUT、
  2,258 FF、20 DRM18K、0 APM，不含 PHY、板级约束或可选统计读出。无 Map/P&R 或多角签核。
  [三域统计](../build_runs/s4_cam0_video_stats_sim_r1/modelsim_result.json)独立验证读取采集好/坏帧、
  DDR 发布和显示不同帧的计数，DDR 停钟或回复反压不挡另两路。只在同会话内由样本区间估计速率，
  不把计数和采样时刻混用，未测实物帧率。
- 读取 [TEST5 最终针位表](../build_runs/iq_cam0_preview_test5_pnr_r2/prj_tasks/pnr_1/place_route/report_db/route_pinout_report.db)
  与 [DDR-only 最终针位表](../build_runs/ddr_diag_extended_local_reset_map_r1/prj_tasks/pnr_1/place_route/report_db/route_pinout_report.db)：
  46 个前摄/显示端口与 71 个 `mem_*` 球位无重叠；完整顶层共有的 P20 是同一时钟输入，
  W10 / R17 则是复位输出，未来只能各有一个所有者。没有合并 FDC 或改变未用接口策略，
  也未据此认定 PLL/专用路由、DVP/HDMI 外部时序和电气已达标。

### 冷启动隔离及复钟首拍

`COLD_CONTROLLER_ONLY` 为内部可选模式、默认关闭。会话撤销时清空 SDR 输出，
关闭新地址和帧确认入口；若 PHY 仍健康，已给出的 AW/AR 保持原内容，
内部暂存的写尾拍及在途读返回按原事务结束，结果不交给已撤销的客户端。
PLL 或校准掉线时不承诺继续服务在途事务，也不重新放行原生口。故障后关闭业务，
不脉冲 HMIC 控制器复位、不凭新 `init_done` 或迟到票据自动重开；不是 DDR 热恢复方案。

- [旧帧确认握手反例](../build_runs/cam0_cold_fence_repro_r2/modelsim.log)在
  `CHECK_OFFER` 停钟并撤销，旧 RTL 在 DDR 复钟后仍能接受已撤销的确认请求。
  当前 `cam0_ddr_video` 在冷隔离中用同一 `transport_admit_ddr` 准许两侧握手，
  关闭请求 `VALID`/返回 `READY`、阻止帧存储内部继续握手及旧发布计数增长，
  不改变正常会话的确认条件或原生总线已发事务的收尾规则。
- [冷隔离仿真](../build_runs/cam0_cold_fence_isolation_r1/modelsim.log)覆盖九个故障位置，
  包括 AW/AR 已给出、部分 W/R、PLL 短暂掉锁、复钟前尚未发出的 AW/AR、以及确认
  请求等待和确认返回等待。两种确认停钟时，业务本地复位尚未到达；复钟后均无旧
  握手、读地址或显示发布。另有一张完整原生 DVP 帧，逐像素核对 921,600 点、
  3,600 个读突发。[默认模式回归](../build_runs/cam0_cold_fence_default_compat_r1/modelsim_result.json)通过。
- [正常并发、旧页保持与同槽复用](../build_runs/cam0_ddr_slot_reuse_sim_r2/modelsim.log)
  已在默认模式用三张不同 720p 帧写 `slot 0,1,0`，四次扫描逐像素核对 3,686,400 点；
  拒绝错 `slot/epoch/frame_id` 及未排空应答，未重跑该用例。
  [调试测试图](../build_runs/cam0_ddr_pattern_frame_id_sim_r1/modelsim.log)使用完整帧号，
  对三张原生 720p 输出逐像素检查，合计 2,764,800 点。以上均用测试台证明和原生应答。
- [PDS 内部综合](../build_runs/cam0_cold_fence_synth_r1/prj_tasks/syn_1/synthesize/cam0_ddr_video.snr)
  为 4,348 LUT、2,271 FF、20 DRM18K、0 APM。不含 PHY 或板级绑定，未映射或布线；
  不把综合报告中未约束的内部顶层端口当成板级引脚或物理时序。

复验入口为 `scripts/check_cam0_line_service.ps1 -ColdIsolation -RunName <new_run>`。

`transport_admit_ddr` 为异步撤销、DDR 本地同步释放；到状态使能、帧确认、
写使能及复钟首拍的物理 CDC、时序和稳定时间均待查。真实确认提供方须与会话撤销
协调：丢弃旧证明、不能由撤销后的握手发起新访存；其自己的在途请求和排空语义
必须另行验证。只禁止已撤销会话继续消费，不产生 DDR 可读性或清空证明。

### 尾突发可读不代表全帧可见

`.\scripts\check_cam0_line_service.ps1 -NontailVisibility -RunName <new_run>` 对
256×4 DVP、S3/S4、原生口适配和 SDR 扫描做独立故障注入，仅改变测试台。
[结果](../build_runs/cam0_ddr_nontail_visibility_r3/modelsim_result.json)及
[日志](../build_runs/cam0_ddr_nontail_visibility_r3/modelsim.log)显示：合成控制器已经接收
待发布槽的全部 64 个写拍，测试端读到尾突发 `0x0010180` 的 16 个新拍，但非尾突发
`0x0010100` 的 16 拍仍来自旧帧。没有确认时继续呈现完整旧页，下一帧被拒绝，
待确认槽未被复用；不会因为尾块匹配而发布。

释放测试台控制的写积压后，经独立模型端口逐拍回读整槽 64 拍，再给出匹配
`slot=0, epoch=1, frame_id=2` 的确认，下一垂直消隐才换页，四次扫描逐像素核对
4,096 点。[默认短回归](../build_runs/cam0_ddr_nontail_session_guard_r1/modelsim_result.json)
也通过。该反例界定消费端需要的确认范围，不声称实物 HMIC 会按此重排写入，也不把
模型全槽读回视为硬件排空、顺序或热复位证据。

## 实施和验证顺序

1. **先关独立 DDR PHY 阻断。** 取得适用于 PGL50H/-6、HMIC_S 1.4、PDS 2025.2 的
   厂商修订或窄范围检查依据，分别处理训练复位和 DQS 门控，核对实装电气与外部窗口。
   在新快照中一次只改一个有依据的项，检查 CDC、零未布线、双角 setup/hold、
   recovery/removal、最小脉宽及外部覆盖；无依据继续保持阻断，不改受保护模型。
2. **离线检查单路 720p 适配。** 内部 RTL 和两张满尺寸帧自检已完成；还需在新板级壳中
   证明真实写后可见机制、会话恢复和最坏行服务窗口，保留 TEST5 前端的逐位布线对照。
   不把脚本应答或测试台复位视为物理实现证据。
3. **下一次有价值的实板测试：DDR-only。** 仅在物理门槛关闭且获用户确认后，用已有
   `ddr_readback_probe` 分开记录 PLL 锁定、校准、掩码/交错地址写后读、跨列/行/Bank、
   数据比对及超时。此试验不接真实相机视频，不把一次读回通过等同于签核全帧发布。
4. **再接单前摄全分辨率。** 先校验已知整帧的 DDR 到 HDMI 读出并确认无欠载，再接真实
   CAM0，核对无撕裂、无错行及绿点是否复发。复测同光照下的白纸、标准色块和运动，
   等全分辨率稳定后再逐项调白平衡、色彩和降噪。当前无需用户操作；下载由用户确认和执行。
