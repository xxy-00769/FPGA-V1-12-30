# CAM0 官网原生 720p：写行握手、显示 CDC 与 DDR 参考复位（2026-12-24）

**仅离线候选，不放行下载。** 接续[仅替换 DVP 拼接](CAM0_official_dvp_compare.md)；
不改相机首次采样沿、寄存器表、HDMI 输出模式、DDR IP、引脚或电气。
TEST5 和 TEST6 原位流哈希已复核，分别作为实景预览回退和颜色诊断，不代替本次原生 720p 验证。

## 1. 写侧 VSYNC 相位

`-Cam0WrVsyncAlign` 将 T12 **已上升沿首拍**的 VSYNC 在下一个 PCLK 下降沿发给
`/2` 写域，与拼接后的 RGB565 和 DE 使用同一发射边沿。派生顶层、`fram_buf` 和
`wr_buf` 只分开两支 VSYNC：写域用 `wr_fsync_pixel`，DDR 域的计数和 IRQ 仍用首拍
VSYNC。`wr_rst` 依旧在写域检测到帧上升事件时重置地址，不按 VSYNC 电平屏蔽 HREF。

[写口 ModelSim](../build_runs/cam0_official_wr_vsync_sim_r1/simulate.log)使用 PDS 分频、
行 RAM 原语模型及候选写缓冲；三张各 921,600 像素的合成帧逐像素、逐 32 位写字通过
（每帧 460,800 字）。覆盖首尾像素及地址、23/24 PCLK 行间隔、HREF 有效时两种 VSYNC
电平、连续帧、启动半帧不写、保持源数据且未漏边沿的停钟、失锁后等待新 VSYNC。
两支 VSYNC 均有检查。不验证真实停钟期间漏掉的同步边沿、DDR 传输或板外输入窗口。

[布线后报告](../build_runs/cam0_official_wr_vsync_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)
直接列出 `wr_vsync_align/vs_wr → fram_buf/wr_buf/wr_fsync_1d` 为原 PCLK 下降沿至
二分频上升沿。精确路径慢/快角 Hold 从 `+0.079/-0.006` 到 `+5.792/+5.788 ns`；
同一组 48 个终点全查，下面表的是组级最差值。新增 7 个快角同域 Hold 失败是 DDR
控制器内部 `mcdq_*` 分布式 FIFO 路径，不是 VSYNC 写口端点，也不因此豁免。

## 2. DDR 与扫描域

在相同写侧候选上增加 `-SyncScanStart`，保留官网摄像头配置，DDR 仍用原 HDMI 配置域解码复位。
复用 `iq_scan_start` 的本地释放、持久请求及 STOP 回执，`iq_read_events` 的 VS/DE 预取同步，
并要求末个读拍的 `RVALID` 才计完成一行。原先 DDR `init_done` 直达光栅寄存器的 26 个
失败端点退出。当前 DDR→像素的两个 Setup 和像素→DDR 的三个 Hold 均定位到
`session_to_pixel`、`start_to_pixel`、`stopped_to_core`、`frame_sync`、`line_sync`
的 `sync_pipe[0]`。按工具的约束模型仍为负值；未加例外，不视为 CDC 物理签核。

[读整帧 ModelSim](../build_runs/cam0_official_scan_cdc_sim_r1/frame.log)校对了 720 行、
3,600 个突发、921,600 个像素，并延迟每行末拍，检查完成信号不过早。
[扫描 ModelSim](../build_runs/cam0_official_scan_cdc_sim_r1/scan.log)通过待启动取消、
像素停钟时掉就绪、STOP 回执和首行重填。编译和仿真均为 0 错误、0 告警；存储返回
由测试台提供，STOP 仅表示扫描和本地读端停止，不证明 DDR 在途读写已排空。

### R1 同步级间与故障反例

[原布线双角复核](../build_runs/cam0_official_scan_stage_timing_r1/scan_stage_timing_result.json)
未改约束、未重布线。五个首级 Q 扇出均为 1，只连各自的次级 D；级间没有时序例外。
PDS 慢角 / 快角原始余量如下，单位 ns：

| 同步链 | 一级信号源 | 级间 Setup | 级间 Hold |
| --- | --- | ---: | ---: |
| `session_to_pixel` | `scan_start/session` | +25.993 / +26.226 | +0.573 / +0.404 |
| `start_to_pixel` | `scan_start/start_held` | +25.993 / +26.226 | +0.573 / +0.405 |
| `stopped_to_core` | `scan_start/idle_pipe[3]` | +8.708 / +8.991 | +0.494 / +0.280 |
| `frame_sync` | `sync_vg/vs_out` | +9.015 / +9.196 | +0.248 / +0.123 |
| `line_sync` | `sync_vg/de_re`，不是 HSYNC | +8.857 / +9.091 | +0.373 / +0.205 |

[R1 故障注入](../build_runs/cam0_official_scan_cdc_faults_sim_r2/result.json)显示，仅暂停 DDR
核心时钟且保持 `ready`，三个行事件中复钟后只看到一个；延迟的最后读拍还会在下一行请求
重置计数后被误计，后续突发地址可重复。这是真实的 RTL 协议缺口，不能通过首级例外修复。
五条同域级间有正余量不代表异步首级、停钟协议或 MTBF 已签核。不要在 R1 上应用例外。
后续复用 [S3/S4 单路实现](CAM0_720p_ddr_prep.md)时，应在其独立布线结果上重新逐条核对。

### DDR 同域 Hold 对照

快角的两个失败路径均为厂商控制器 `ddrphy_clkin` 上升沿到上升沿、无例外：
`dcd_wr_addr[10]` Q 至 A 路分布式 FIFO `mem_15/WD` 为 `-0.018 ns`，
`dcd_wr_addr[27]` Q 至 `mem_32/WD` 为 `-0.009 ns`；对应慢角为 `+0.053/+0.069 ns`。
它们不是 PHY 复位检查，也不是业务 CDC。保留原 `0.200 ns` 时钟不确定度。

[150 ps 受控布线对照](../build_runs/cam0_official_scan_hold150_r1/prj_tasks/pnr_1/place_route/run_route_optimize.log)
与 R1 的源码输入和 Audit FDC 哈希一致；唯一路由参数变化没有改变两角 Hold 明细，
最终针位表哈希也一致。两次优化分别因 `5732 ps`、`5782 ps` 触发 `Route-2015`。
PDS 2025.2 安装版用户指南 UG990002 §3.5.6.5（印刷页 147）说明：最差 Hold
违例超过 `5000 ps` 时不执行修复。除显示方向三条首级外，独立的 PCLK 到 DDR
`cmos1_vsync_d0 → fram_buf/wr_buf/rd_fsync_1d` 在慢角也为 `-5.031 ns`。
先解决这些跨域协议并重新核对合法覆盖，再复验同域布线优化；不重复调整阈值，也不修改 IP。

## 3. DDR 参考复位的受控候选

再仅增加 `-DdrLocalReset`，复用 50 MHz `power_on_reset` 代替 HDMI 配置域复位计数解码
作为 `DDR3_50H.resetn`，MS7210 仍使用原复位。原版负 Recovery 是
`rstn_1ms[*] → u_ddrp_rstn_sync/sig_async_r{1,2}[0]/RS`，与 PHY 训练、DQS 及 DM 复位
检查不同。此试验仅针对参考时钟域的上电释放，不改 PHY 或内部控制器复位，也不作为热复位方案。
[ModelSim](../build_runs/cam0_official_ddr_ref_por_sim_r1/frame.log)验证第 50,000 个
参考时钟边沿释放，并继续通过完整读帧；[扫描启停](../build_runs/cam0_official_ddr_ref_por_sim_r1/scan.log)
也通过。两组均为功能仿真，不验证真实校准。布线后，原 `cfg_clk → sys_clk` 的
2 个 Recovery 失败端点从两个角的报告中消失。DDR 控制器同域 Hold 却变差，最差落在
厂商控制器 `SYN_CTRL.wptr[1] → ram16x1d/WADM1`。因此此候选仅作为参考复位对照，
不能替代扫描 CDC 候选作为下一轮的对照基线，也不放行。

## 4. 读事务归属与行截止（2026-12-24）

`-Cam0ReadLineOwner` 只接管读总线与行 RAM 写端。一项突发在途，受理条件为
`ARVALID && ARREADY`，仅接收 `RID=0`、且第 16 个有效拍必须有 `RLAST`。
STOP 或 VS 后旧事务只按原归属排空。原扫描 R1 的反例为第 80 拍迟到时，
下一行重复 `0x0400000`；[读归属 R1 仿真](../build_runs/cam0_official_read_owner_r1_sim/raster_late_read.log)
中旧尾拍写 RAM 79，后两行地址为 `0x0400280`、`0x0400500`。仍可
[复现 DDR 独立停钟时的行电平丢失](../build_runs/cam0_official_read_owner_r1_sim/core_stall_residual.log)：
三个事件仅重放一个。读事务归属不恢复已经错过的显示行。

`-Cam0RowDeadline` 新增 [`iq_read_row_cdc`](../bringup/iq/iq_read_row_cdc.v)，
采用 S4 的持久请求/回执模式。一项行请求从实际光栅事件发出，读到完整行才返回回执；
当行的第一个 `DE_RE` 到来时，一次性判定该行是否可显示。超时则保留 HS/VS/DE，
把整行及该会话后续有效像素置黑，不允许迟到回执或下一次显示 VS 重新放行。
回执在 DDR 停止时保持旧值，只在扫描握手已完成 STOP、且启动新读会话后重新基准化。
[R2 定向反例](../build_runs/cam0_row_ack_stop_repro_r1/row_stop_ack.log)为 DDR
停止已到而像素 STOP 延迟，清零 ACK 被误认作第二行完成；[R3 定向仿真](../build_runs/cam0_official_row_deadline_r3_sim/row_stop_ack.log)
同一用例拒绝该行，并允许完成 STOP 后的新请求。这是功能仿真，不是人为施加的延迟能在板上出现的概率证明。

像素超时经两级同步后才撤销 DDR 读许可；撤销前已广告的 AR 保持到握手并按旧事务排空。
不承诺从像素截止那一刻起零 AR，不以 DDR `init_done` 跌落替代真实在途排空。
如果 DDR 时钟恢复但就绪始终保持高，黑屏保持，不能宣称热恢复。R2 已通过正常帧、
次帧前两行、跨行停钟、尾拍排空及协调 STOP 重启；R1 仅因新增的两次首行等待超过测试台
5 ms 时限而提前结束，未执行 PDS。R2 将该测试台时限调到 7 ms，实际约 5.704 ms，
未改硬件计时。

**帧槽仍未签核。** 行级回执不能阻止官网的读写独立计数在恢复后指向同一页；
下文的联合 ModelSim 已复现实际地址握手。R3 仍保留写侧就绪、原始 VSYNC 和行事件
三条独立 CDC，不能把读侧改动计为写侧修复。

### R3 实现结果

[R3 构建结果](../build_runs/cam0_official_row_deadline_r3/result.json)确认 Compile、Synthesize、
Map、P&R 和双角报告完成，11,330 个网络全部布线，资源为 8,066 LUT（含常量/旁路）、
6,032 FF、19 DRM、0 APM。未生成位流。与 R2 的 Audit FDC、最终针位及 T12 专用路径一致，
但十路 DVP 首拍物理位置全部变化。以下为 R3 FPGA 球位输入要求，**不是板级采样裕量**：

| 输入 | 球位 / R3 首拍 | 慢角 Setup / Hold (ns) | 快角 Setup / Hold (ns) |
| --- | --- | ---: | ---: |
| D0 | V11 / `CLMA_94_156/M2` | -0.639 / +2.601 | -0.052 / +1.347 |
| D1 | Y10 / `CLMA_90_148/M2` | -0.782 / +2.728 | -0.132 / +1.437 |
| D2 | T11 / `CLMA_94_156/M0` | -0.206 / +2.170 | +0.269 / +1.047 |
| D3 | R11 / `CLMA_94_156/M3` | -0.093 / +2.072 | +0.329 / +0.963 |
| D4 | W11 / `CLMA_98_144/M1` | -0.819 / +2.741 | -0.156 / +1.447 |
| D5 | AB11 / `CLMA_98_144/M3` | -0.343 / +2.310 | +0.161 / +1.134 |
| D6 | AA10 / `CLMA_94_156/AD` | -0.523 / +2.481 | +0.021 / +1.253 |
| D7 | AB13 / `CLMA_94_156/M1` | -0.403 / +2.334 | +0.146 / +1.146 |
| HREF | AB10 / `CLMA_98_144/M0` | -1.255 / +2.945 | -0.377 / +1.687 |
| VSYNC | U12 / `CLMA_98_144/M2` | -0.970 / +2.714 | -0.177 / +1.528 |

T12 上升沿 `USCM_84_113` 时钟网络报告快角 `3.172/3.375 ns`、慢角 `5.188/5.521 ns`；
D2 在 R2 的慢角要求为 `-0.398/+2.313 ns`，不据此认定 R3 更适合实际传感器窗口。
默认 `max_path=12` 没有这六条级间路径。[隔离 STA 回放](../build_runs/cam0_official_row_stage_timing_r3/scan_stage_timing_result.json)
只扩展时序报告，不重新布局布线或修改 FDC，22 项原始与回放文件哈希一致。六条路径均是
首级 Q 直连第二级 D、物理扇出 1、无时序例外；仍不能代替异步首级的协议、复位或 MTBF
签核。下表是 R3 慢角 / 快角余量，单位 ns，仅适用于该布线库。

| 同步链 | 首级检查慢角 / 快角 | 级间 Setup | 级间 Hold |
| --- | ---: | ---: | ---: |
| `session_to_pixel` | Setup -6.334 / -3.903 | +25.992 / +26.225 | +0.574 / +0.406 |
| `start_to_pixel` | Setup -6.351 / -3.926 | +25.812 / +26.115 | +0.728 / +0.501 |
| `ack_sync` | Setup -6.336 / -3.907 | +25.996 / +26.230 | +0.572 / +0.404 |
| `stopped_to_core` | Hold -5.424 / -3.384 | +8.858 / +9.090 | +0.370 / +0.203 |
| `request_sync` | Hold -5.526 / -3.446 | +8.884 / +9.095 | +0.356 / +0.213 |
| `missed_sync` | Hold -5.507 / -3.440 | +8.888 / +9.099 | +0.353 / +0.211 |

## 5. 写侧满行及首行归属

[未改 R3 反例](../build_runs/cam0_official_wr_short_repro_r1/frame.log)在 1270 像素时仅写入
635 个 32 位行 RAM 字，却发出 5 个写突发、80 个 256 位拍；后 10 个像素未输入。
新开关 `-Cam0WriteRows` 在 R3 上复用 `iq_write_session` 和
[`iq_write_lines`](../bringup/iq/iq_write_lines.v)。四相会话等 `/2` 写域确认起停，仅接收
已相位对齐的 VS；不再把原始 VS 或短行脉冲送 DDR 域。完整 1280 像素的末字落 RAM
才翻转一个持久请求位，首行和普通行用不同的位，任一时刻仅有一项在途，直到用户口收完
旧行数据才回执。DDR 只在接收首行请求时重置写行地址并推进历史写页号。遇到短行、
超宽、超高或上一行仍在途而无法提交时，拒绝本帧余下行；不改变已获准的在途行。

[新写侧 ModelSim](../build_runs/cam0_official_wr_rows_r1_wr_sim/result.json)使用合成用户口，
正常、坏行后恢复、掉就绪后恢复均逐像素检查 720 行、3,600 突发、921,600 像素；
另通过写反压下旧行排空及保持就绪时 DDR 停钟的首行保留。停钟用例还检查只有原始
VS 而无对齐 VS 时不写行 RAM，复钟后仅提交正确页地址及完整首行。以上不验证
HMIC 写后可见性、真实 PHY 热复位或物理 CDC。

该候选**没有替换读写页的独立归属**。`frame_wirq` 是第二次及以后已接纳首行的
兼容启动提示，不是好帧发布；此前已传输的部分坏帧也不会自动撤销。正式接入仍需
S3/S4 `frame_slot_owner`、消隐安全换页及真正的排空/可读票据。不在此候选上恢复
旧异步分组或为同步器级间添加例外。

### 写侧试验的物理差异

[新实现结果](../build_runs/cam0_official_wr_rows_r1/result.json)确认 PDS 的五个阶段完成，
11,406 个网络全布通，8,136 LUT、6,070 FF、19 DRM、0 APM；较 R3 增加 70 LUT、38 FF，
不增加块 RAM/DSP。清单只变了派生写缓冲和三项写侧依赖。Audit FDC 哈希保持一致，
不包含新增时序例外；[同输入读侧回归](../build_runs/cam0_official_wr_rows_r1_sim/result.json)
通过，两个仿真方向独立，不是同一帧的并发实存读写。

[R3](../build_runs/cam0_official_row_deadline_r3/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)
和[新写侧](../build_runs/cam0_official_wr_rows_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)
余量为慢角 / 快角，括号是该角的失败端点数，单位 ns。

| 检查 | R3 | 新写侧 |
| --- | ---: | ---: |
| PCLK→`/2` Setup | +3.496 / +4.183 (0/0) | +2.416 / +3.416 (0/0) |
| PCLK→`/2` Hold | +5.629 / +5.690 (0/0) | +5.633 / +5.689 (0/0) |
| 原 PCLK→DDR Hold | -5.134 / -3.275 (1/1) | 原始 VS 直跨路径移除 |
| `/2`→DDR Hold | -4.934 / -3.124 (1/1) | -4.801 / -3.051 (3/3) |
| DDR→`/2` Setup | -5.589 / -3.530 (1/1) | -5.735 / -3.625 (3/3) |
| DDR→显示 Setup | -6.351 / -3.926 (3/3) | -6.350 / -3.926 (3/3) |
| 显示→DDR Hold | -5.526 / -3.446 (3/3) | -5.640 / -3.520 (3/3) |
| DDR 同域 Hold | +0.089 / -0.003 (0/7) | +0.067 / -0.008 (0/12) |
| PHY 最差 Recovery | -5.665 / -3.666 (16/16) | -5.892 / -3.915 (16/16) |
| `sys_clk`→DDR Removal | -4.818 / -2.972 (1297/1297) | -4.866 / -3.005 (1153/1153) |
| 最小脉宽 | +0.397 / +0.568 (0/0) | +0.397 / +0.568 (0/0) |

`cfg_clk`→`sys_clk` 仍有每角 2 个独立 Recovery 失败；SCCB→PCLK Setup 每角 1 个失败。
默认报告仍缺 43 个输入和 113 个输出方向的外部延时。`Route-2015` 仍阻止本次布线器的
Hold 修复（报告 `5740 ps`，上限 `5000 ps`），不以时钟组或例外换取同域路径修复。
写侧六个负余量端点均在新握手的 `sync_pipe[0]`：DDR 发出的会话请求和两个行回执
以 Setup 报告，写域发出的停止回执和两个行请求以 Hold 报告。R3 的级间结果不外推到
这次布局；未用这个试验移除任何真实检查。

最终针位表与 R3 同哈希，T12 原钟 `IOBD_169_0 → IOL_171_6 → USCM_84_113`、
`/2` 专用分频路径及原钟插入范围不变。D0～D7、HREF、VSYNC 十路首拍又全部迁移；
D2/T11 从 `CLMA_94_156/M0` 到 `CLMA_94_152/M2`，球位要求变为慢角
`-0.212/+2.186 ns`、快角 `+0.258/+1.051 ns`。外部采样窗口未测，不能从这组数值
推断青绿闪点复发概率。

### 写行候选的同库 STA 回放

[隔离回放结果](../build_runs/cam0_official_wr_rows_sta_r1/scan_stage_timing_result.json)核对了
27 项实现和报告锚点及 108 项项目输入；不改 FDC、不重布线。6 条读侧、6 条写侧、
1 条 SCCB 同步链的首级 Q 直连次级 D、扇出均为 1，无例外。级间最差慢角
Setup/Hold 为 `+8.855/+0.252 ns`，快角为 `+9.082/+0.127 ns`。首级每角仍报告
7 个 Setup 和 6 个 Hold 失败；未签核任意相位、MTBF 或 43 入/113 出方向的板外窗口。

快角 DDR 同域 `-0.008 ns` 的 12 个失败端点全部在 `u_ipsxb_ddrc_top` 内、对同一个
`ddrphy_clkin` 上升沿检查：9 个 B 路 MCDQ FIFO 写地址、2 个 `dcd_wr_addr[16:17]`
至 A/B FIFO 写数据及 1 个内部 `o_rlast` 至预取 FIFO 写入。最差 `mem_21/WD` 物理
路径为 `CLMA_114_120/Q1 → CLMS_114_109/AD`，对应慢角 `+0.077 ns`。`Route-2015`
的 `5740/5000 ps` 是布线修复的全局门槛，不是上述同域 STA 余量。尚无独立用户 RTL
修改可关闭这些内部端点；等有依据地关闭跨域检查或有明确受支持的修复，再验证真实 Hold。

### 官网证据与候选选择

随板发行包、展开目录及已上板的 `CMOS1.sbit` SHA-256 一致，为
`681631AD7B9DB07A5922235C8639B6A580846DF5E2D820AD112E652306A7D86D`。
已核对 93 个官网输入与发行包一致。2023 年记录能追到 CAM0 布线和位流生成，但现存
实现数据库属于后续构建，不能证明与该位流一一对应。原 FDC 分隔 PCLK 与 `/2`、
DDR 与显示，外部窗口也未覆盖；不恢复这些分组来获取表面通过。`official_cam0_audit_r3`
保留为原 RTL 对照，`cam0_official_scan_cdc_r1` 为读侧修正前对照，参考 POR 只用于
复位比较；新候选是离线改进基线，没有可直接重编译上板的同等放行结论。

## 6. 帧槽所有权与扫描撤销

[旧版反例](../build_runs/cam0_official_slots_model_r6/baseline.log)从 `cam0_official_wr_rows_r1`
的哈希核对输入复现：DDR 掉就绪再恢复，两次地址握手在同一个核心时钟边沿成交，
`AW=AR=0x0000000`。这不是由计数器间接推断，也不是实际 DDR 板测。
[独立模块反例](../build_runs/cam0_official_slots_lease_pre_fix_r1/lease.log)另证实初版
`write_take` 的首行授权沿仍输出上一个槽号；相邻两次切槽均可复现，旧写命令延迟取址曾掩盖这一点。

[`iq_frame_slots`](../bringup/iq/iq_frame_slots.v)复用 S3 `frame_slot_owner`。
`iq_write_lines` 的可选 EOF 好坏票据排在已接纳行的回执之后；仅完整好帧且收到
匹配 `slot/epoch/frame_id` 的排空和可读证明才发布。首行授权沿直接给出授予槽号，
其余行保留已属槽号。读侧不再轮换独立页计数；只有核心收到新的显示 VS 请求且旧读
不在途时才换页。坏帧无排空证明不回收。健康状态不变但已发布会话撤销时，持久启动
模式使用既有扫描 STOP 同步链，旧读地址和返回仍由原读归属模块处理；默认 IRQ 模式不变。

[结果和输入哈希](../build_runs/cam0_official_slots_model_r6/result.json) ·
[清单](../build_runs/cam0_official_slots_model_r6/input_manifest.json) ·
[帧槽单测](../build_runs/cam0_official_slots_model_r6/lease.log) ·
[原生尺寸联调](../build_runs/cam0_official_slots_model_r6/owned.log)。
ModelSim 10.4 的旧版反例、默认扫描、读侧 STOP、帧槽单测及联调均取得预期结果，
编译、运行均零错误、零告警。针对性验证包括：

- 两张好帧各写入 720 行、921,600 个 RGB565 像素、3,600 个写突发，旧页完整显示时
  写入另一槽；短行坏帧和错/早票据被拒绝，未排空不得回收，丢弃帧的中间行不能启动写入。
- 新帧证明在活动行到达，旧帧完整再显示一次，下一次安全 VS 换到第二张完整帧。
  三次完整扫描共比较 2,764,800 像素。单测另外覆盖忙边界不换页、仅转为空闲不换页。
- 首行读过期后暂停像素时钟，已广告的 AR 保持到握手；旧读的最后一拍延后，收尾期间
  不写显示 RAM、不回执行完成，复钟后不重新出旧帧。单测同时覆盖 epoch 改变后的旧票据拒绝。

**未接真实板级顶层。** 联调脚本只在独立快照生成帧槽版 `fram_buf`、`wr_buf`、`rd_buf`，
输入为已经对齐的 RGB565，行 RAM 用原语模型，HMIC 应答和排空/可读票据均为合成激励。
没验证相机实采或 MS7210，未在此候选上运行 PDS 或量测资源/时序/帧率。上面已有布线的
STA 不能转用于该候选，不以常量绑高释放票据，更不以绑低后被裁剪的链路冒充实现。
该联调后的接入任务（第 1、2 项的定向验证见下一节）：

1. 按 PCLK 与 `/2` 的相关相位传递旧帧字节完整性：一行 2,561 字节仍可能只呈现
   1,280 个像素，现联调无权拒绝它。目标是在 `iq_wr_vsync` 的同一下降沿输出旧帧判据，
   单独覆盖末行、HREF/VS 同采、奇偶行空隙及停钟；不更改传感器第一采样沿。
2. 将写业务的撤销和原生事务的状态分开，复用 S3 的冷隔离原则。官网写传输仍随
   `ddr_rstn` 复位；掉就绪时未获准的 AW 及部分 W 的收尾尚未证明。读侧丢弃尾拍不证明
   HMIC/PHY 排空；无依据不重开旧会话、不释放已中止的槽。
3. 关闭独立 DDR 上板门槛后再接真实确认提供方；视频另查 DVP、HDMI 的板级窗口、
   新 CDC 和原生 720p 行服务时间。不用实验中的等 ACK 空窗或合成应答当作真实带宽证明。

## 7. DVP 帧尾与原生写口隔离（2026-12-25）

- [旧版反例](../build_runs/cam0_dvp_eof_repro_r2/modelsim.log)以冻结的 DVP 和 EOF
  RTL 合成输入：720p 末行 2,561 字节，仍产生 921,600 像素、460,800 个打包字、
  720 行，旧版判 `complete=1`，在给定确认后取得显示页。不是实板录像或 DDR 行为。
- [`iq_dvp_aligned`](../bringup/iq/iq_dvp_aligned.v)在 PCLK 域跨行锁存残留半字；
  在 `iq_wr_vsync` 同一 PCLK 下降沿锁存的是**旧帧**判据，包含 HREF/VS 同采时
  尚未清除的半字。判据保持覆盖 `/2` 的两个取样相位，只进入
  [`iq_write_lines`](../bringup/iq/iq_write_lines.v) 的 `TRACK_FRAME_END` 票据，
  不移动采集沿或更改正常像素。旧 r6 联调脚本仍从已拼接像素开始，新增输入明确绑 0；
  真实字节判据在新的 [DVP 自检](../build_runs/cam0_dvp_eof_sim_r2/modelsim.log)接入。
- 三张原生帧各逐点检查 921,600 像素，同时核对全部打包字，使用 23/24 PCLK
  行间隔。验证 PCLK 暂停/继续、HREF 与 VS 同采的奇偶字节、
  末行 ACK 晚于 VS 时仍锁存坏帧判据、给出合成可见票据也不能换页，以及下一好帧
  仅在消隐换页。结果 `complete` 为 `1,0,1`；ModelSim 编译、运行均零错误、零告警。
- 新 [`iq_native_write_row`](../bringup/iq/iq_native_write_row.v)复用 `ddr_native_burst` 和
  `reset_sync`，用官网行 RAM 的单拍读口组织每行 5×16 个 256 位拍。完整暂存一个突发
  才能发 AW。业务撤销时停止接行，已宣告的 AW 保持、部分 W 只完成对应已暂存突发；
  撤销后不交付旧行 ACK。PHY 许可真正丢失则关断，不试图热复位，也不自动重开。
  `row_done` 是所有五个用户口传输完成，不是存储可读或整帧排空证明。
- [写口自检](../build_runs/cam0_iq_native_write_row_sim_r1/modelsim.log)复用 r6 的行 RAM
  原语模型，正常八行覆盖 RAM 回卷和两个 DDR 槽，逐拍核对 40 个 AW、640 个 W。
  另覆盖在暂存第 3 拍撤销不出 AW、待 AW 停钟撤销并在复钟首拍同沿 AW/W、
  部分 W 反压后仅送完 13 个尾拍、停钟时短暂 PHY 掉线仍隔离、错误 WID 关闭。
  独立 [PDS Compile/Synthesize](../build_runs/cam0_iq_native_write_row_synth_r1/result.json)
  为 886 LUT（256 个用作分布式 RAM）、82 FF、0 DRM18K/APM，只含写侧适配及 S3
  突发缓存，不含行 RAM 实例、摄像头、PHY 或显示。综合记录了常量裁剪、内部总线未约束
  和 607 端口不能映射到封装的提醒；入口明确禁止 Map。无 P&R、多角 STA 或新位流。

**当前接入边界：** 新逻辑进入定向仿真及内部综合，不进入已实现板级顶层，原来各候选
保持不变。后续将 EOF 判据贯穿真实 `iq_top → fram_buf → wr_buf`，将页槽的
`write_take/slot/row_done` 接新写口，再用健康许可与业务撤销分开控制。完成实际 HMIC
排空、写后可读证明前不开放视频帧发布。新 RTL 必须单独复查 DVP 首拍及 PCLK→`/2`、
复位使能/CDC、最坏行服务间隔、双角时序及 DVP/HDMI 窗口。

## 双角时序与边界

报告链接：[仅拼接基线](../build_runs/cam0_official_dvp_only_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)、
[写侧对齐](../build_runs/cam0_official_wr_vsync_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)、
[扫描 CDC](../build_runs/cam0_official_scan_cdc_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)、
[参考复位](../build_runs/cam0_official_ddr_ref_por_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)。
表中单位 ns，括号为该组失败端点数。PHY Recovery/Removal 为各自最差值。

| 检查 | 仅拼接 | 写侧对齐 | 扫描 CDC | 参考复位 |
| --- | ---: | ---: | ---: | ---: |
| PCLK→`/2` Hold 慢角 / 快角 | +0.079 (0) / -0.006 (1) | +5.634 (0) / +5.689 (0) | +5.656 (0) / +5.709 (0) | +5.655 (0) / +5.709 (0) |
| PCLK→`/2` Setup 慢角 / 快角 | +3.668 (0) / +4.272 (0) | +3.366 (0) / +4.086 (0) | +3.587 (0) / +4.239 (0) | +3.184 (0) / +3.980 (0) |
| DDR→显示 Setup 慢角 / 快角 | -6.531 / -4.049 (各 26) | -6.522 / -4.047 (各 26) | -6.192 / -3.818 (各 2) | -6.346 / -3.921 (各 2) |
| 显示→DDR Hold 慢角 / 快角 | -5.396 / -3.373 (各 2) | -5.516 / -3.447 (各 2) | -5.632 / -3.520 (各 3) | -5.528 / -3.454 (各 3) |
| DDR 同域 Hold 慢角 / 快角 | +0.089 (0) / +0.001 (0) | +0.077 (0) / -0.004 (7) | +0.053 (0) / -0.018 (2) | -0.174 (3) / -0.179 (11) |
| `cfg_clk`→`sys_clk` Recovery 失败端点 慢角 / 快角 | 2 / 2 | 2 / 2 | 2 / 2 | 0 / 0 |
| PHY Recovery 慢角 / 快角 | -5.933 / -3.940 | -5.868 / -3.760 | -6.350 / -4.237 | -5.755 / -3.705 |
| PHY Removal 慢角 / 快角 | -4.863 / -3.002 | -4.864 / -3.004 | -4.797 / -2.954 | -4.835 / -2.987 |
| 最小脉宽慢角 / 快角 | +0.397 / +0.568 (各 0) | +0.397 / +0.568 (各 0) | +0.397 / +0.568 (各 0) | +0.397 / +0.568 (各 0) |

各候选的输入快照、控制台、时序与结果分别保存在独立 `build_runs`。对比有效
FDC 和最终 136 个 I/O 的针位报告哈希，T12 从 `IOL_171_6` 经 `USCM_84_113`，
`/2` 经 `IOCKDIV_85_21` 和 `USCM_84_112`；无专用路由豁免、无未布线网络。
这只能证明时钟资源和已实现的内部时序，不能推导 DVP 各首拍位置不变或传感器在球位的采样裕量。
布局布线后的扫描 CDC 候选使用 8,062 LUT、6,016 FF、19 DRM、0 APM；
参考复位候选为 8,063 LUT、6,033 FF、19 DRM、0 APM。PHY 最差值的变动伴随重新布线，
不能当成 PHY 已被修改或验证通过。

**仍阻断：**

- 摄像头与 DDR 之间仍有独立 CDC 项。显示桥五条级间已在当前数据库核定，首级和协议未签核。
  当前无外部延时的方向为 43 个输入、113 个输出；包括 DVP、DDR 和 HDMI 部分信号。
- **已布线版本**的 `frame_wirq` 仍是旧事件，读写页计数独立；**帧槽联调版本**已改用
  [S3/S4](CAM0_720p_ddr_prep.md) 所有权，但仍未接实物。厂商模型紧邻读回中，AR 受理后
  仍有 DQS 写数据；不能用写末拍、AR 受理、VSYNC、STOP 或固定延时替代可见/排空证明。
- PHY 的训练复位、DQS 普通复位、DM 序列器和 DLL 同步链必须分别核实。
  PDS 仍报告 8 条写均衡 CDC-1。需厂商提供匹配 `PGL50H/-6/FBG484`、
  HMIC_S `022003` v1.4（x32 / 800 Mb/s）、PDS 2025.2 build 211867 的时序及复位说明；
  [实装料号及标称电压已核实](S1_ddr_hardware_fit.md)，仍需具体速度档、端接及逐线偏斜。现有报告的 HSTL/端接关闭不等同于
  IP 指南的 SSTL/端接要求，本轮不猜测或修改。

## 上板门槛

| 级别 | 必需证据 | 当前结果 |
| --- | --- | --- |
| 独立 DDR 实验 | 只审核参与实验的板级管脚与电气、专用时钟、复位/校准、原生口及涉及的 PHY/板外双角时序；用已核对 LED 区分校准、读写匹配与错误 | DDR-only 仍有 PHY、写均衡 CDC 和板外窗口阻断，不等待视频逻辑，但不放行 |
| 前摄完整链 | 在 DDR 实测校准与持续读写后，先验证完整高清测试图；再加 DVP 帧几何、完整帧归属/可读、换页和 HDMI，复核本次实现的板外窗口与故障恢复 | 帧槽联调仿真通过但未装入板级顶层；真实排空、板外窗口与该实现的时序未关闭 |
| 正式可靠性 | 已支持工况的全部约束和多角覆盖、连续运行/反复启动、异常恢复和实测帧率/画质，不从历史位流或单次诊断外推 | 未开始正式板级签核 |

本轮没有新可下载位流。DVP 残缺像素和故障写收尾已获离线证据；DDR-only 不需等待
视频的帧级确认，但仍须关闭其自身的物理阻断。
没有排空/板外依据前不接通实际整帧发布，也不生成上板位流。TEST5/6 位流哈希不变。

## 复现入口

在 `FPGA_v1` 下运行，`RunName` 使用未占用名称。构建只到双角时序，不生成位流。

```powershell
.\bringup\build_official.ps1 -Camera 0 -Cam0DvpOnly -Cam0WrVsyncAlign -RunName cam0_wr_vsync_next
.\bringup\iq\check_cam0_wr_vsync.ps1 -FromRun cam0_wr_vsync_next -RunName cam0_wr_vsync_sim_next
.\bringup\build_official.ps1 -Camera 0 -Cam0DvpOnly -Cam0WrVsyncAlign -SyncScanStart -RunName cam0_scan_next
.\bringup\iq\sim.ps1 -FromRun cam0_scan_next -ReadFrame -RunName cam0_scan_sim_next
.\bringup\build_official.ps1 -Camera 0 -Cam0DvpOnly -Cam0WrVsyncAlign -SyncScanStart -DdrLocalReset -RunName cam0_ddr_por_next
.\bringup\iq\sim.ps1 -FromRun cam0_ddr_por_next -ReadFrame -RunName cam0_ddr_por_sim_next
.\bringup\build_official.ps1 -Camera 0 -Cam0DvpOnly -Cam0WrVsyncAlign -SyncScanStart -Cam0ReadLineOwner -Cam0RowDeadline -RunName cam0_row_deadline_next
.\bringup\iq\sim.ps1 -FromRun cam0_official_row_deadline_r3 -WriteFrame -WriteFault ShortRepro -RunName cam0_wr_short_repro_next
.\bringup\build_official.ps1 -Camera 0 -Cam0DvpOnly -Cam0WrVsyncAlign -SyncScanStart -Cam0ReadLineOwner -Cam0RowDeadline -Cam0WriteRows -RunName cam0_wr_rows_next
.\bringup\iq\check_cam0_frame_slots.ps1 -RunName cam0_slots_model_next
.\bringup\iq\check_cam0_ingress.ps1 -Baseline -RunName cam0_dvp_eof_repro_next
.\bringup\iq\check_cam0_ingress.ps1 -RunName cam0_dvp_eof_sim_next
.\bringup\iq\check_cam0_ingress.ps1 -WriteRow -RunName cam0_iq_native_write_row_sim_next
.\scripts\build.ps1 -Target Cam0IqWriteRow -Stage Synthesize -RunName cam0_iq_native_write_row_synth_next
```

`-Cam0ReadLineOwner` 自动先跑通过回归，满足后才进入 PDS；新增门槛不产生位流。
`-Cam0WriteRows` 增加同输入的写侧回归门槛，不改原 R3、旧 `-WriteSession` 组合或 HDMI/DDR 配置。
