# 双摄候选 PCLK 专用路由探针

2026-12-20 在 PDS 2025.2 build 211867、Logos/PGL50H/-6/FBG484 执行。
只检查两只候选摄像头时钟球位与缓冲的专用连通性，不连接摄像头数据、DDR 或 HDMI。
FDC 的 20 ns 是探针激励假设，LVCMOS33 沿用旧候选值供工具建模；不代表实物频率、
电平或输入延时验收。探针两个 8 位计数器只用于保留时钟负载，不生成烧录文件。

## 依据和结果

- `PGL50H_FBG484.bsm`，本机 PDS `arch/vendor/pango/logos/common_25/tile_based/valence/parts/pgl50h/bsm/`：
  第557行 `W6 → B2_PAD11`、第593行 `T12 → B2_PAD55`，仅确认封装映射。
  SHA256 `B0599C061FFF28DBBB21425DBD18A38DA107D36D498A43900945CA474A4A77BB`。
- `UG020007` V1.7 §7.1、§7.4：PGL50H 支持全局 `GTP_CLKBUFG` 和区域 `GTP_CLKBUFR`，
  支持该原语不等于任意球位有专用入口。旧 FDC 对后摄关闭专用时钟检查，本次未沿用。
- 同指南 §7.5/§7.6 支持 `GTP_IOCLKBUF` 与 `GTP_IOCLKDIV`。后者在第三个试验中
  只用来检查片内拓扑，不改变摄像头 PCLK 和采集速率，也没有用分频时钟直接丢弃 DVP 字节。
- 三份探针均保持 `PAP_CLOCK_DEDICATED_ROUTE TRUE`，在 Map 日志可见作用于两个输入网；
  第三个试验同时检查后摄 I/O 缓冲输出网和分频输出网。

| 试验 | PDS 观察 |
| --- | --- |
| `s2_camera_clock_route_r2`，双全局缓冲 | Compile、Synthesize、Map 通过；Place 失败 `Place-0170`，后摄 `W6`（`IOL_39_6`）到 `rear_buf/gopclkbufg:CLK` 没有专用路径。`_r1` 首次复现保留。 |
| `s2_camera_clock_region_route_r1`，前全局、后区域缓冲 | Compile、Synthesize、Map 通过；Place 失败 `Place-0170`，同一输入到 `rear_buf/goprclk:CLKIN` 没有专用路径。 |
| `s2_camera_clock_io_route_r1`，后 I/O 缓冲→专用分频→全局缓冲 | Compile、Synthesize、Map 通过；Place 失败 `Place-0170`，同一输入到 `rear_io_buf/gopclkgate:CLK` 没有专用路径，测试未走到分频输出。 |

三个试验都在时钟预规划中止，未完成布线；不能将未点名前摄解释为前摄通过。
上述失败是三个明确拓扑的证据，不声称排除了该封装全部 I/O 采样架构。
要关闭这项阻断，需要厂商支持的 `W6` 专用采样/时钟转移依据及实际通过的路由；
若需要把 PCLK 改接专用时钟输入，
必须有经确认的硬件连接方案，不擅自修改引脚或操作板卡。`PCLK_ROUTING` 保留为烧录阻断。

```powershell
.\scripts\check_camera_clock_route.ps1 -RunName s2_camera_clock_route_next
.\scripts\check_camera_clock_route.ps1 -RearRegional -RunName s2_camera_clock_region_next
.\scripts\check_camera_clock_route.ps1 -RearIoBridge -RunName s2_camera_clock_io_next
```

独立运行目录拒绝覆盖，保存 `input_manifest.json`、Map `result.json`、
`implementation.log` 和 `implementation_result.json`。没有修改默认板级顶层、
有效板级约束或旧工程，不执行 bitgen。实验不替代整机 P&R、时序和板测。

## 首次上板诊断复核

2026-12-21 只读复核，未重跑三个已失败的拓扑。目视复核模组
`DOUBLE-DVP-OV5640-1113.pdf` 第 1 页和 `MES50HP开发板硬件使用手册_1V1.pdf`
第 36 页表 3-12：CAM1/REAR（模组 `CAM2_PCLK`）经 J17 第 32 针、
`EX_IO_5P` 到 `W6`；CAM0/FRONT（模组 `CAM1_PCLK`）经第 18 针、
`EX_IO_8P` 到 `T12`。这是资料接线核对，实物版本和连接方式仍需核实。

- PDS 2025.2 封装 BSM 的 SHA256 仍与上文一致。原厂 `PK02009` V1.1
  图 2-1 是封装机械图，表 3-1 区分 `GCLK` 与 PLL 输入类型，但不提供这两个
  球位的时钟功能映射。`UG020007` V1.7 §7.5-7.7 描述 I/O 时钟缓冲、分频、
  延时原语，不提供 `W6` 到这些资源的专用连通表。既不能据此新增一个
  有依据的 `W6` 探针，也不能宣告器件上没有任何可行路径。
- 需要原厂提供 `PGL50H-6/FBG484` 的逐球位时钟功能表，以及 `B2_PAD11`
  可达的专用接收/转发资源和最小 PDS 实例（包含是否需特定位置、原语与 FDC）。
  有支持拓扑后再跑独立 P&R 并查看实际路由。若原厂确认无可用路径，改接前需
  明确主板/模组版本、可达且不冲突的时钟入口、原链路隔离方式，以及电平与
  相对 DVP 数据的偏斜预算；本次不选择改接球位或操作硬件。
- `PCLK_ROUTING` 保留为启用 CAM1 的上板阻断。`T12` 没有独立路由通过证据，
  单前摄候选仍需自己验证。两路的实际采样边沿、DVP 输入延时和电平签核
  不在本次范围。无摄像头的 DDR-only、HDMI-only 不以 `W6` 为前置条件。

只读证据及哈希：`build_runs/bringup_evidence_r1/`。没有更改 FDC、试验拓扑或顶层。

## T12 单独验证（2026-12-21）

与先前在 W6 中止的双路探针分开，新增 `CameraFrontClockProbe`：只含
`T12`、全局缓冲和一个保活计数器，没接入 DVP 数据、CAM1、DDR 或 HDMI。
独立 FDC 仍使用试验值 20 ns / LVCMOS33，`PAP_CLOCK_DEDICATED_ROUTE TRUE`；
原三个 W6 探针的 RTL 和约束不变，未重跑。入口、专用 FDC、顶层和静态检查均单独登记。

```powershell
.\scripts\check_camera_clock_route.ps1 -FrontOnly -RunName s2_cam0_clock_route_next
```

- `s2_cam0_clock_route_r1` 的 PDS Map 引脚报告
  `prj_tasks/pnr_1/device_map/report_db/device_map_pinout_report.db`
  将 `T12` 列为 `DIFFIO_B2_27P/GCLK3/PLL4_CLK11/PLL5_CLK11`，
  Map 控制台也确认专用路由检查作用于前摄网。同一份器件封装报告中，
  `W6` 为 `DIFFIO_B2_5P`，没有 `GCLK` 或 PLL 入口标记；先前
  `s2_camera_clock_route_r2` 的引脚报告也一致。这是工具器件库的逐球位
  证据，并未证明 W6 在所有可能 I/O 架构下均不可用。
- 本次 Compile、Synthesize、Map、P&R 和 `report_timing` 完成。
  最终 `camera_front_clock_probe.rtr` 及 `report_clock_network_slow.db`
  验证路径 `T12 → IOBD_169_0 → IOL_171_6/INCK → front_buf/gopclkbufg
  (USCM_84_108) → 计数器`。试验约束下内部路径双角均无检查违例；
  LED 输出无外部延时约束，不把报告的 `All Constraints Met` 当成接口签核。
- **T12 到全局时钟缓冲的独立拓扑已通过。** 不代表接入完整前端后的路由、
  DVP 电气、采样边沿、输入延时、启动或统计 CDC 通过。CAM1 的 `W6` 仍阻断；
  需要厂商可复现的专用采样拓扑，或另行确认硬件改接方案。本次没有位流或板测。

## W6 非专用参考复核

官网 2023-03-30 09:46:25 的后摄历史日志明确使用 `W6` 非专用布线；官网目录最后的
默认日志列该网为悬空，不能拿它作为后摄记录。本机 [PDS 2025.2 官网后摄对照](../build_runs/official_cam1_audit_r3/console.log)
与 [历史画质改版](../build_runs/iq_cam1_gain_align_r3/console.log)也布通 SRB → BUFG。
两者有效 `audit.fdc` 同哈希，但 PCLK 负载为 41/61，`T8/D2` 的慢角 hold 要求为
4.616/4.714 ns、快角为 2.641/2.722 ns。这是 FPGA 球位要求，不是输入余量；
两版的 8 位数据及 HREF、VSYNC 均缺外部延时。官网 CMOS2 单独出图只证明该历史位流可用，
不替代双摄实现的逐位签核。无厂商支持的拓扑及对应 720p 输出窗口之前，不再重复三类专用
探针，也不自行改板或关闭专用检查。此项不阻断 DDR-only 或单前摄。
