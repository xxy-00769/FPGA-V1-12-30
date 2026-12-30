# MES50HP 首次出图对照

目标：先分清下载链、显示模式、摄像头与 DDR 的问题。这里是隔离实验，默认工程仍是 S1。
随板原件和 PDS 2025.2 自主诊断位流分别记录。实际下载由用户操作，助手仅做离线构建和核验。

当前自主前摄回退版本为 [TEST5 实板参考基线](../docs/CAM0_TEST5_reference.md)；
全分辨率阶段见 [单前摄 720p DDR 接入准备](../docs/CAM0_720p_ddr_prep.md)。

## 首次实物反馈（2026-12-21）

用户自行下载 `CMOS1`，现场照片显示真实摄像头画面，用户反馈无明显卡顿。
按当前模组摆放，用户正对两个镜头，遮住右侧镜头时画面变黑。用户指定该镜头为前摄：
**右侧 = CAM0 / FRONT = `cmos1_*` = `camera_id=0`**。

随后用户反馈 `CMOS2` 单路出图正常，但感觉画质偏低。左侧预期为后摄，未单独记录遮挡结果。
两份例程的 `reg_config.v` 和 `sync_vg.v` 分别一致，配置为 1280×720。用户反馈补光后噪点减少，
白纸仍偏绿；无原始 RGB、增益和曝光读数，尚未确定根因。
未核对实际加载文件的哈希和下载日志，未记录显示器输入模式，未测帧率或时延。
两次单路出图不代表双路并发或新工程已通过板测，也不替代电气与 DDR 时序签核。

## 先选文件

| 随板原件 | 用途 | 决策 |
| --- | --- | --- |
| [hdmi_test.sbit](../build_runs/official_p0_hdmi_r1/hdmi_test.sbit) | 05 例程，名义 1080p60 八彩条，板载 MS7210，不用摄像头或 DDR | 黑屏时备用，不能证明 720p30 可用。 |
| [CMOS1.sbit](../build_runs/official_p0_r1/CMOS1.sbit) | 10 例程，CAM0 / FRONT / cmos1 / T12，模组图 CAM1/J4 | 用户反馈已出图，无明显卡顿；正对镜头时右侧已遮挡确认。 |
| [CMOS2.sbit](../build_runs/official_p0_cam1_r1/CMOS2.sbit) | CAM1 / REAR / cmos2 / W6，模组图 CAM2/J5 | 用户反馈单路出图正常；非专用 SRB 路由及下方电气差异仍需核准。 |
| `hdmi_ddr_ov5640_top.sbit` | 高度可能仍是 CAM0，非双画面 | 缺少与最终源文件、布线数据库逐一匹配的证据，不选。 |

摄像头例程每次只选一路进 DDR，两套配置和 RESETB 仍工作。`3035=21`，`3808..380B=05 00 02 D0`，
DVP 上升沿采 8 位，前字节在高位，RGB565 红蓝交换后进帧缓存，显示取回后扩为 RGB888。
`power_on_delay` 输入复位绑高、PWDN 未接端口；`reg_config` 的 357 个索引中 2..101 实际走
`ffffff` 默认项，不等于 357 条有效初始化写入，也不能把配置完成灯当成 ID 读回。
PLL 按 `50 × 49 / (2 × 33) = 37.1212 MHz`，总光栅 1650×750，名义 1280×720 约 29.997 Hz，不是实测帧率。

**需要核准的差异**：10 例程两次历史 P&R 均对 B2/A2/B3/A3/C5 应用 `1.2 V / LVCMOS12`，
与手册 BANK0 可调、默认 3.3 V 不一致。两摄数据脚 `VCCIO=3.3 / LVCMOS12`，同步及 SCCB、RESETB
为 LVCMOS33，模组 DOVDD 标称 2.8 V，SCL 和复位存在推挽高电平。需要板厂针对该板版和模组的适用性
确认或对应电路、电气依据。不要调电源、换电阻或改引脚试错。05 的 B2 是 `3.3 V / LVCMOS33`，
与 10 共用的其余 32 个端口在有效 PCF 和布局报告中位置、标准一致；仍需核对实板 TX 电源和上拉。
05 历史 STA 将时钟按 1 MHz 建模，不可用于新工程签核。

## 硬件步骤（确认适用并授权后）

1. 先断电看清底板版本、核心板标识、配套下载器 1 脚和模组两面。以下编号按 `Mespcie_Base_Board_V1.0` 图；
   实物不一致就停。先测 05 时不需要摄像头；已有接线先拍照，不带电插拔。
2. 显示器接双网口旁的 **HDMI-OUT / J9**，不是 J6 输入。配套下载器 2×5 排线接光纤座与按键旁的
   **JTAG / J13**，按双方 1 脚标识，不按排线颜色猜。使用板卡配套 12 V 电源，确认供电正常。
3. 摄像头另行获准后断电接配套 Double_OV5640：模组 40 针座 J17 对底板 **EXTENAL_IO / J16**，
   两端 1 脚和全排对齐。图中 J8 为光纤座，不能照教程的编号误插；2 脚 5 V，39/40 脚 3.3 V，禁止反插或错位。
4. PDS 2025.2：`Tools → Configuration → Boundary Scan → Scan Device`。确认链上器件是 PGL50H；
   右键 **FPGA 本体** `Assign New Configuration File`，选择表中本次获准的纯英文路径 `.sbit`，
   再右键 FPGA `Program`。只做易失性配置，不选任何 Flash、`.sfc`、eFuse 或擦写操作。
   `COMMAND[Program] execute successfully` 只说明本次下载命令成功。
5. 05 看八彩条；10 等约 10 秒，看实时图像并遮挡单侧镜头确认来源。LED1/2/3/4/5 分别为
   TX 配置、后摄配置、前摄配置、DDR 初始化、心跳，不能单凭灯证明设备应答或图像有效。
6. 黑屏先区分无信号与有同步黑画面，记录显示器报告的模式、下载日志和 LED 状态。核对输入源、输出口、
   线材和显示器是否支持 720p30。1080p60 正常不能排除 720p30 不兼容；再用同模式彩条隔离、检查 DDR 和采集。

资料根为 `D:\FPGA_ARM\盘古50K开发板`：`1_Demo_document/实验例程说明篇/10_OV5640双目摄像头实验例程v1.pdf`
第 5/6 页、`5_6_HDMI实验例程说明v2.pdf` 第 7 页；`3_Hardware/MES50HP开发板硬件使用手册_1V1.pdf`
第 4、18 至 20、28、31、36 页和 `3_Hardware/点位图/底板点位图2.pdf` 正面图。PDS 安装目录
`doc/UG990401_Fabric_Configuration_User_Guide.pdf` 第 31 至 33 页。

## 原件溯源

四份均为 2,101,696 字节，PGL50H / -6 / FBG484，Fabric Compiler 2022.1 build 99559。SHA-256：

```text
883DF06E92380319D924FBF97C151FB8678675A88670E90B7D44FBA2309B223C  2_Demo/05_hdmi_test.rar
80E3327B7446DDEEC0C004F82302CA3350C47D7BBDE1A97B5D4F0C4FEDB3E9D4  hdmi_test.sbit             2023-03-03 17:32:25
B056118F39C188F03D8FB8D868FA111BB2ACC6B67E068E16111BFB0949F9FEF5  2_Demo/10_HDMI_DDR3_OV5640_test.rar
681631AD7B9DB07A5922235C8639B6A580846DF5E2D820AD112E652306A7D86D  CMOS1.sbit                 2023-03-30 09:34:15
C217E185B0786823A9B826021E1B88564484C2ED8544BE53880BFDCBE2D0BB44  CMOS2.sbit                 2023-03-30 09:47:02
5DA411B5B7499ED696C98DA68A43D30E603F19932E335403B2C4339DA57A1FF2  hdmi_ddr_ov5640_top.sbit   2023-03-30 10:26:04
```

比对对象为归档 `generate_bitstream/` 非 bak 文件。10 的三个原件与解压版逐字节一致。
通道取证看 `HDMI_DDR3_OV5640_test/place_route/logbackup/` 的 `run_2023-03-30-09-33-38.log`
第 278、309 行和 `run_2023-03-30-09-46-25.log` 第 286、311、1061 行。两份的第 134 至 164 行
可核 LED 属性。最终版与 09:52 前摄备份仅差 15 字节，记录中的 40 MHz 是主配置时钟。
`log/configuration.log` 的旧 Program 成功记录不是本次下载或出图证据。

## PDS 2025.2 复现

从 `D:\FPGA_ARM\FPGA_v1` 用 PowerShell 7 执行；每次换新 RunName。两个独立副本已在，勿重复导入。
首建时 `bringup/import_official.ps1 -ReferenceRoot ..\盘古50K开发板\HDMI_DDR3_OV5640_test`
按 PDS 入口和 IDF 抽取每路 93 个文件，CAM0 原样，CAM1 仅翻转 `CMOS_1/2` 宏。构建不再读原目录。

```powershell
.\bringup\build_official.ps1 -Camera 0 -Mode Audit -RunName cam0_next
.\bringup\build_official.ps1 -Camera 1 -Mode Audit -RunName cam1_next
.\bringup\build_official.ps1 -Hdmi720 -RunName bars_next
.\bringup\hdmi720\sim.ps1 -FromRun bars_next -RunName bars_sim_next
```

每轮 `build_runs/<RunName>/` 保存输入和哈希、日志、结果；最终时序看 `prj_tasks/pnr_1/report_timing/<top>.rtr`。
`flow_completed` 只表示流程完成。脚本不到位流生成阶段，不能按退出码判断可烧录。

- `official_cam0_ref_r1`：Reference 原约束五步完成，旧脚本找错报告目录，保留原失败结果。`official_cam1_ref_r1`
  的非选中分频器被裁掉，FDC 引用失效。`official_cam1_single_r2` 仅去掉未选中分频时钟的三行，P&R 完成。
  两份宽松时序结果均不用于签核。`official_cam0_audit_r2` 漏约束一路配置时钟，保留失败证据。
- `official_cam{0,1}_audit_r3`：去掉整组异步例外，按 PLL 重建 37.1212、9.95935 和 25 MHz，
  分别约束两路 `25 MHz / 2500` 配置节拍。两路均完成 P&R、无 `STA-3011`，仍有 `STA-3002`、
  外部输入未约束和真实违例。DDR 的 67 个 IP 文件与新工程一致，未改保护模型。
- CAM0 慢角 `fram_buf/init_done → sync_vg/v_count` setup -6.525 ns，`vs_out → rd_buf/wr_fsync_1d`
  hold -5.487 ns，跨域须单独处理；`ddrphy_dqs_rst → u_ddc_dqs/RST`（sys_clk 到 ioclk1）recovery
  -5.979 ns，至 `DQ0_GTP_ISERDES/RESET`（sys_clk 到 ddrphy_clkin）removal -4.864 ns。
  快角 DDR 同域 hold -0.013 ns，PCLK 到 /2 为 -0.006 ns。CAM1 慢角 PHY recovery/removal
  -6.081/-4.869 ns，快角 DDR 同域 hold -0.006 ns。两条摄像头链均不放行。

### 画质对照（2026-12-21，未生成位流）

例程仅在 `Audit` 快照中启用，原件不改。`-OfficeWb` 采用 OV5640 DVP 应用指南 4.9.5 节
的室内手动白平衡对照和分组更新，非室外定标；`-LimitGain` 将 `3A19` 从 `F8` 改为 `7C`，
保留自动曝光、自动增益，暗处可能变暗。两项默认关闭。新初始化器 `iq_init_r3` 的 33 个场景
含回读检查，例程原驱动没有等效的应答检查。`-AlignDvp` 对选中通道同步配置完成信号，等新帧，
按行重置 RGB565 字节相位。合成输入下，原版半行启动剩 1 字节时两行 2560 个像素全部不匹配；
这不证明实物偏色由它引起。

`iq_cam{0,1}_combined_sim_r1` 对前、后摄**分别单路**通过 ROM、8 个字节对齐场景、停钟恢复及
两种 VSYNC 电平下的写缓冲打包检查（每行 640 个 32 位字）。检查止于 RAM 写口，不是实物 ISP、
完整帧或 DDR 回读验证。`iq_cam0_wb_align_r3`、`iq_cam1_gain_align_r3` 和 `iq_cam{0,1}_combined_r1`
均完成 P&R，配置完成同步器为 CDC-3 Safe。与各自 `official_cam{0,1}_audit_r3` 相比，实际 FDC
及 136 个端口属性不变。组合版前/后摄慢角 DDR 到显示 setup 为 -6.533/-6.529 ns，
PHY recovery 为 -5.991/-6.293 ns、removal 为 -4.865/-4.870 ns，均未签核。

前摄追加 `-SyncScanStart`（需 `-AlignDvp`），将例程的帧中断在 DDR 域锁存后同步给显示扫描。
`iq_cam0_scan_start_sim_r1` 使用原 `sync_vg` 检查首行 1280 像素和两次停钟恢复，均通过。
中断来自 VSYNC，不是完整帧写入凭据。DDR 失效时原写页计数器清零，读页计数器未同步清零，
重启有同页读写风险；此自检没有覆盖实际读写页，也未验证停钟期间外部 HDMI 消隐。

`iq_cam0_scan_start_r1` 保持组合版 FDC 和最终 I/O 报告哈希不变。DDR 到像素域的 setup 失败端点
由 26 个降为 2 个（请求与原 `rd_buf` 就绪同步器首级，慢角最差 -6.340 ns），但 `ddr_init_done`
到像素域三级复位链新增 3 个 recovery 失败端点（慢/快角 -7.235/-4.594 ns）。PHY 慢角
recovery/removal 仍为 -6.661/-4.867 ns。见[本轮时序报告](../build_runs/iq_cam0_scan_start_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)。
保留为可选诊断试验，不进入默认工程，不作为可下载版本。

```powershell
.\bringup\build_official.ps1 -Camera 0 -OfficeWb -LimitGain -AlignDvp -SyncScanStart -RunName cam0_scan_next
.\bringup\iq\sim.ps1 -FromRun cam0_scan_next -RunName cam0_scan_sim_next
```

### 前摄写侧修复

`-WriteSession` 让写域收到停止与重新启动后等待新 VS；`-CompleteWriteLine` 等满行的末字写入行 RAM，
以 DDR 用户口的 `ddr_wdone` 回执限制在途行。`iq_cam0_wr_lines_{short,interrupt,busy,free,rd,sim}_r1`
分别覆盖五种异常行、DDR 就绪中断（含停钟）、跨 VS 背压、正常写、读和 DVP 打包。整帧用例逐像素比对
921600 点；读写的 DDR 用户口响应为合成激励。`frame_wirq` 仍由 VS 派生，不能当完整帧发布凭据。

`iq_cam0_wr_lines_r1` 布线输入 FDC 和最终 136 个 I/O 与控制组同哈希。写侧请求与回执报告为 CDC-3；
慢角 DDR PHY recovery/removal 仍为 -5.912/-4.863 ns，快角 DDR 同域 hold 为 -0.006 ns。未放行。

### 无 DDR 前摄画质诊断

`-Preview B/C/D` 共用 `preview_top`：B 使用原白平衡及增益设置，C 加室内手动白平衡，D 再限制增益。
A 仍是随板 `CMOS1.sbit`。临时链路只接 CAM0 和 HDMI，通过片上双页缓存保存 320×180 RGB565，
最近邻放大至 1280×720。仅在完整好帧后发布、垂直消隐换页，缓存忙时跳过整帧；断流保留最后好帧。
可比较颜色和明暗，但抽样会改变噪点观感，不用于原始画质、实测帧率或双摄验收。
启动等待是已稳定供电的诊断假设，不是电源或 XCLK 检测。

`iq_cam0_preview_ram_sim_r1` 使用真实 DVP 接收 RTL 与原厂 RAM 模型，验证两帧交叠、坏帧拒绝、
忙帧跳过、整屏 921600 点及共同复位。`iq_cam0_preview_{b_r1,c_r1,d_timing_r1}` 完成独立 P&R，
均占用 128.5/134 DRM18K 等效块，最终 46 个 I/O 报告及 FDC 同哈希。D 档复位各域独立同步释放，
最初的 6 个 recovery 违例清零；展开报告每角各有 6839 条 setup 和 hold 路径，与摘要数量相符。

| D 档同步器级间 | 慢角 setup / hold (ns) | 快角 setup / hold (ns) |
| --- | ---: | ---: |
| 发布 → 显示 | +25.994 / +0.572 | +26.227 / +0.404 |
| 回执 → 采集 | +10.706 / +0.510 | +10.980 / +0.283 |
| 配置许可 → 采集 | +10.858 / +0.370 | +11.092 / +0.203 |

级间路径未添加时序例外；三条异步首级仍保留 PDS 的违例报告，级间余量不是首级任意相位或 MTBF 签核。
新版依然缺实装 DVP 输入窗口、SCCB/RESETB 电气、HDMI 控制与接收时序，以及未用外设安全态。
参阅[板级接口审查](../docs/S2_board_adapter.md)、[未启用接口](../docs/S2_cam0_inactive_io.md)
和 [HDMI 证据](../docs/S4_hdmi_evidence.md)。未生成位流、未操作硬件。

`iq_cam0_preview_top_d_sim_r1` 使用 D 档布线对应的 RTL 和原厂 PLL/DRM 功能模型，
通过摄像头合成 SCCB 应答（52 读、267 写）、采集时整屏黑、发布后 921600 点逐点校验，
以及 PCLK 停钟期间的失锁复位；0 错误、0 警告。该自检没有 MS7210 应答模型。
`iq_cam0_preview_d_tx_transcript_r6` 单独使用 D 档同哈希 TX RTL 与合成 I2C 从机，
核对探测值错误时重试、50 笔初始化写（`000B=00` 在等待前后各一次）、
321.203 ms 间隔、`0502` HPD 连续轮询和复位停发；0 错误、0 警告。
HPD 高低均不改变 `init_over`；依次发完事务不证明芯片已使能有效 HDMI。
原 HDMI 彩条入口 `iq_hdmi720_transcript_wrapper_reg_r1` 回归通过。

`iq_cam0_preview_d_ioreg_r1` 仅增加 DVP 的 10 条 `PAP_IO_REGISTER` 请求；
21 项设计输入同哈希，46 个 I/O 除这 10 项实际变为 `IREGIS` 外属性一致，
PCLK 仍走 T12 的 `INCK → BUFG`，无未布线网络。快慢角同域与复位、脉宽检查
无失败端点，仍有 3 个 setup、2 个 hold 异步首级失败端点；缺少外部约束的
13 个输入和 6 个输出不变。以下为 T12 上升沿参考的 FPGA 球位输入要求，
不是实物源延时，也不是采样余量：

| DVP 10 根线最严要求 (ns) | 默认慢角 setup / hold | I/O 寄存器慢角 setup / hold | 默认快角 setup / hold | I/O 寄存器快角 setup / hold |
| --- | ---: | ---: | ---: | ---: |
| PDS 球位报告 | -1.575 / 4.274 | -2.653 / 4.781 | -0.650 / 2.573 | -1.308 / 2.919 |

I/O 打包让采样窗口向后移动，增加了保持要求，不能在未知外部窗口时认定更优，
因此保留原 D 档为首选。打包试验未改 RTL，未做布线后功能仿真。

```powershell
.\bringup\build_official.ps1 -Preview D -DetailedTiming -RunName iq_cam0_preview_d_next
.\bringup\hdmi720\sim.ps1 -FromRun iq_cam0_preview_d_next -RunName iq_cam0_preview_d_sim_next -PreviewTop
.\bringup\hdmi720\sim.ps1 -FromRun iq_cam0_preview_d_next -RunName iq_cam0_preview_d_tx_next -TxTranscript
.\bringup\build_official.ps1 -Preview D -PreviewIoCapture -DetailedTiming -RunName iq_cam0_preview_ioreg_next
```

### 无 DDR 前摄 D 档 CDC 复核（2026-12-22）

当前候选为 `iq_cam0_preview_d_cdc_r4`，沿用 `d_timing_r1` 的画质配方和引脚，不启用 I/O 打包。
`preview_bit_sync.v` 仅替换 `preview_top.v` 的采集许可和 `preview_buffer.v` 的发布、回执同步器，
保留两级异步清零及 `PAP_ASYNC_REG`。原跨域电平仍持续到接收域消费：完整好帧发布后等显示回执，
回执只在垂直消隐换页时变化；`configured` 保持到公共复位。
`cdc_trial.fdc` 只约束上述源寄存器到对应 `stage0` 的 setup/hold。`cdc_r1` 至 `cdc_r3` 的约束解析失败留档。

PDS 2025.2 实跑 Compile、Synthesize、Map、P&R 和快慢角 STA。T12 走 `INCK → BUFG`，布局 DRC
通过，最终未布线网络为 0，46 个 I/O 的最终属性报告与基线同哈希。未新增关键警告；共享脚和默认
端口属性提醒仍在，未执行位流生成阶段的检查。
[例外报告](../build_runs/iq_cam0_preview_d_cdc_r4/prj_tasks/pnr_1/report_timing/preview_top_exception.rtr)
显示每角 3 条 setup、3 条 hold 例外都是预期的首级 D，不涉及复位、级间或 RAM 数据。
三个首级只驱动各自的第二级、无组合逻辑，级间四组检查的最差 setup/hold 为 `+10.803/+0.207 ns`。
同域物理端点计数 `sys_clk` 1114→1108、`cmos1_pclk` 2569→2568，快慢角逐逻辑单元对账确认
同域逻辑单元集合不变，变化在单元物理计时输入数；`configured` 和 `publish` 的本地 D 仍计时。

| 已覆盖路径的最差余量 (ns) | Setup | Hold | Recovery | Removal | 最小脉宽 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 慢角 | +4.117 | +0.175 | +6.950 | +0.524 | +5.052 |
| 快角 | +6.408 | +0.065 | +8.386 | +0.348 | +5.232 |

五类已覆盖检查均为 0 失败端点。`iq_cam0_preview_d_cdc_pages_sim_r1` 通过好帧换页、坏帧拒绝
和 921600 点校验，0 错误、0 警告；对应仿真设计输入与 R4 同哈希。
`iq_cam0_preview_d_cdc_top_sim_r1` 通过合成 SCCB（52 读、267 写）、发布前整屏黑、发布后
921600 点校验及 PCLK 停钟期间注入失锁的复位，0 错误、0 警告。19 个仿真设计输入与 R4 同哈希；
未执行布线后功能仿真或实物 MS7210 应答。
102 项静态检查和 TX 的 50 笔初始化写为历史记录，本轮未重跑。

**不放行位流。** 快慢角仍有 13 个输入方向和 6 个输出方向未建外部延时，其中 10 路高速 DVP
需匹配实装 PCLK、发送窗口和板线偏斜，低速 SCCB/I²C 与复位分别做电气和协议审核。R4 球位报告的
最严 DVP 保持要求为慢角 `+4.091 ns`（VSYNC），这不是摄像头的输出能力。8 根数据线仍为
`BANK2 / 3.3 V / LVCMOS12`，未批准为实装电气。19 个 HDMI 动态输出端点只通过 SDR 接收模型，
未计实物配置、板级偏斜。仍缺 DVP 电平、两组配置总线与复位电气、
`C3` 绑带及 DDR、CAM1 和 HDMI RX 在上电、配置及配后三段的安全态。
用实物核心板/底板版号、模组标签及可见 DDR `U11/U12` 顶标匹配厂商资料，照片不替代电气证据。
不改全局未用 I/O 策略，不生成位流、不操作硬件。

```powershell
.\bringup\build_official.ps1 -Preview D -DetailedTiming -PreviewCdcTrial -RunName iq_cam0_preview_d_cdc_next
```

### 无 DDR 前摄 D 档实验室首测（2026-12-22）

下述判定只适用于已用官网 `CMOS1.sbit` 正常出图的同一块板、同一模组和原接线，
供电稳定后短时 JTAG 下载。它不改变上节的正式板级签核结论，不适用于冷启动、
Flash、长期运行或道路使用。此处记录离线导出时的判断，用户后续板测见下节。

| 分级 | 核对结果及本次处理 |
| --- | --- |
| 1. 下载前电气 | 对照 `CMOS1.sbit` 的 2023-03-30 09:34 构建，D 档 46 个有效端口的球位、方向、VCCIO、I/O 标准、适用的驱动/沿速及无偏置请求均一致。CAM0 SCCB 的 SCL 由推挽改为只拉低或释放，SDA 仍为开漏逻辑；HDMI TX 串行驱动不变。前摄 `W10` 和 HDMI `R17` 的电气属性不变，仅改变复位时序。未发现新增强驱动或电气冲突，不新增 `C1` 输出或改全局偏置。 |
| 2. 首测功能 | 原版绑定而 D 档省略的 79 项为 71 根 DDR、3 根后摄控制和 5 个指示类端口。HDMI RX 视频脚两版均未绑定。D 档不驱动 DDR 或后摄数据脚，不声称 DDR 已复位或后摄已关停。10 根 DVP 高速输入未有实装时序预算；HDMI 动态输出只按 SDR 模型核对。遇无 HDMI 信号、同步正常但全黑、错行或花屏时分别记录，回退同一官网 `CMOS1.sbit`。 |
| 3. 后续验收 | 继续保留板外逐线时序、温压全范围、冷启动、DDR/后摄状态实测、双摄、采集帧率及原分辨率画质验收。本轮不把这些项目标为通过。 |

板级补充对照：随板 `2_Demo/05_hdmi_test.rar` 的 `hdmi_test.sbit` 同为 `PGL50H-6FBG484`；
同轮管脚报告未绑定 DDR、摄像头或 HDMI RX 视频，`bgr.db` 记录 `PULLDOWN`，
同一路径在 2023-03-03 17:32:54 有 `Program` 成功日志。D 档成品报告实读 `PULLDW`
（同为配后弱下拉），3.125 MHz 主配置时钟及 Done/GOUTEN/GWEN/GRSN=`T1/T2/T3/T4` 与该对照一致。
配前及配置期间仍受板上 `IO_STATUS_C` 等条件控制，不能由配后下拉反推实板 DDR 电平。

本次没有改动 RTL、引脚、CDC 或时序约束。从 R4 已布线 ADF 复用既有快慢角 STA、T12
专用路径、I/O 和仿真证据，不重跑 P&R 或仿真。PDS 2025.2 本轮实际完成离线位流生成与
成品设置检查；`-force_to_run` 只处理新导出工程缺少 P&R 流程状态，输入是校验过哈希的已布线数据库。
导出 r1 因流程状态拒绝；r2 工具生成成功，但旧版报告文件名检查失败；仅使用 r3 的命名交付文件：

- [D 档实验室位流](../build_runs/iq_cam0_preview_d_bit_lab_r3/FPGA_v1_CAM0_PREVIEW_D_LAB_R3.sbit)
- [导出结果与 SHA-256](../build_runs/iq_cam0_preview_d_bit_lab_r3/result.json)

确认下载后，在 FPGA 本体执行 JTAG `Program`，不选 SPI Flash。应看到 CAM0 画面，
为 320×180 缓存放大到 1280×720；用同光照下的白纸、色块和移动物体与原版对照。
暗光清晰度和噪点不可全部归因于增益限制，因为下采样也改变了画面。

### 前摄 B/C 画质对照（2026-12-22）

用户自行下载 D 档 R3 后，CAM0 首次使用自主位流真实出图，人物和背景轮廓可辨；
白衣偏青或粉紫，暗部有异常亮绿点，**画质尚未验收**。320×180 放大可以解释块感，
不能解释严重偏色。D 的手动白平衡 R/G/B 约为 1.32/1.00/1.95 倍，可能加重偏冷。
绿最高位路径是首字节 `cmos1_data[2]`（T11）→ RGB565 `[10]` → `g_out[7]`（L17），
置位错误会使 8 位绿色码值突变 128；照片不能确定故障位或区分采集、RAM 和 HDMI。
原版及 B/C/D 均写 `4300=60`、`501F=01`，均先接高字节并交换一次红蓝；
自主初始化仅掩码回读 `4740`，不能证明实物 DVP 相位。未改颜色通道、采样边沿或电气设置。

| 档位 | 白平衡 / 增益上限 | 位流与导出记录 |
| --- | --- | --- |
| B | 官网原配方 / 15.5 倍 | [B 测试位流](../build_runs/iq_cam0_preview_b_bit_test_r1/FPGA_v1_CAM0_PREVIEW_B_TEST.sbit) · [结果与 SHA-256](../build_runs/iq_cam0_preview_b_bit_test_r1/result.json) |
| C | 室内手动 / 15.5 倍 | [C 测试位流](../build_runs/iq_cam0_preview_c_bit_test_r1/FPGA_v1_CAM0_PREVIEW_C_TEST.sbit) · [结果与 SHA-256](../build_runs/iq_cam0_preview_c_bit_test_r1/result.json) |

B/C/D 的 23 项设计输入仅 `preview_settings.vh` 不同，有效 FDC 和最终 46 个 I/O 属性报告
同哈希。B、C 分别完成 PDS 2025.2 综合映射、P&R 和快慢角 STA；T12 均走 `INCK → BUFG`，
零未布线网络，已覆盖的 setup、hold、recovery、removal、最小脉宽均无违例，
每角 3 条 setup 和 3 条 hold 例外仍只到同步器首级。[B 时序](../build_runs/iq_cam0_preview_b_cdc_r1/prj_tasks/pnr_1/report_timing/preview_top.rtr) ·
[C 时序](../build_runs/iq_cam0_preview_c_cdc_r1/prj_tasks/pnr_1/report_timing/preview_top.rtr)。
两档分别通过 ModelSim 顶层自检（B 43 读 / 257 写，C 50 读 / 267 写），每档核对
921600 个有效输出像素，零错误和警告；输入为合成 SCCB/DVP，不含真实 HDMI 接收芯片。
离线导出核对目标器件、CRC、配后弱下拉和唤醒设置，两份均为 2101696 字节，未输出 `.bin`。

两档仍有 13 个输入方向和 6 个输出方向缺实装外部延时，实物 HDMI 接收仅有模型对照。
T11 的 FPGA 球位保持要求 B/C/D 慢角分别为 4.022/3.851/3.789 ns，并非实测裕量；
独立布线使 B/C/D 不构成严格的硬件单变量试验。

### 前摄绿色闪点隔离

**用户板测**：相同开发板、摄像头、显示器和接线下，B 档严重随机闪绿，C/D 同样闪绿且偏蓝紫；
换回官网 `CMOS1.sbit` 后无同等严重的绿点。改动白平衡或限制增益都没有消除闪点。
故障点未确定：暂停调画质参数，以 B 档自动白平衡和原增益为摄像头诊断配方。

**TEST1（无摄像头、无帧 RAM）**：
[JTAG 实验室位流](../build_runs/iq_cam0_preview_test1_bit_lab_r1/FPGA_v1_CAM0_TEST1_HDMI_LAB_R1.sbit) ·
[位流哈希及配置检查](../build_runs/iq_cam0_preview_test1_bit_lab_r1/result.json) ·
[ModelSim 日志](../build_runs/iq_cam0_preview_test1_sim_r1/simulate.log) ·
[快慢角时序](../build_runs/iq_cam0_preview_test1_pnr_r1/prj_tasks/pnr_1/report_timing/hdmi_test1_top.rtr)。
两帧逐点比对通过；同 B 的 32 个 HDMI/系统端口属性一致，已覆盖的五类时序检查无违例，
板外 SDA/SCL/复位延时和实物接收仍未签核。**用户实板**：正常出图，底部绿块从左向右
规则移动，未报告随机绿色闪点，与预设一致。仅表示这一图案和布线未复现。

**TEST2（内部图案走真实双页 RAM）**：
[JTAG 实验室位流](../build_runs/iq_cam0_preview_test2_bit_lab_r2/FPGA_v1_CAM0_TEST2_RAM_LAB_R2.sbit) ·
[位流哈希及配置检查](../build_runs/iq_cam0_preview_test2_bit_lab_r2/result.json) ·
[ModelSim 日志](../build_runs/iq_cam0_preview_test2_sim_r2/simulate.log) ·
[快慢角时序](../build_runs/iq_cam0_preview_test2_pnr_r2/prj_tasks/pnr_1/report_timing/hdmi_test2_top.rtr)。
保留原 `preview_buffer` 和 TEST1 的 32 个端口属性。每页 64 个已布线的 RAM 原语；
同一 PLL 的 `cfg_clk` 写、`pix_clk` 读，不代表外部 DVP PCLK。首轮 `sys_clk` 写时有三条首级
setup 和一条 hold 慢角违例，最差 −0.813/−0.045 ns；R2 改用已有 `cfg_clk`，未增加时序例外。
R2 快慢角五类检查均无违例，三条跨域首级实际计时。仿真逐笔检查三次 57,600 地址写入，
逐像素核对开机黑、页 1、页 0 各一帧，并发写不碰显示页，仅消隐换页，失锁清页并消隐。
**用户实板**：正常出图，底部绿块在两个固定位置交替，显示预设的底部彩色地址花纹，
未报告随机绿色闪点。此结果降低双页 RAM 和换页逻辑嫌疑，但不覆盖真实 PCLK 写入。

**路径核对**：T11 数据位 D2 在首字节进入 RGB565 `[10]`，经两页 RAM 到绿色 `g_out[7]` (L17)；
次字节的同一数据位则经红蓝交换到红色 `r_out[5]` (H21)。不能仅凭闪点认定 T11 故障。
官网与自主 RTL 都在 PCLK 上升沿首拍、先收高字节，后级实现和实际布线不同。

**TEST3（OV5640 内部彩条，经前摄 DVP 和双页 RAM）**：
[JTAG 实验室位流](../build_runs/iq_cam0_preview_test3_bit_lab_r1/FPGA_v1_CAM0_TEST3_OV5640_BARS_LAB_R1.sbit) ·
[位流哈希及配置检查](../build_runs/iq_cam0_preview_test3_bit_lab_r1/result.json) ·
[顶层仿真](../build_runs/iq_cam0_preview_test3_sim_r1/simulate.log) ·
[Init 正反用例](../build_runs/iq_cam0_preview_test3_init_r1/sim/behav/run_behav_simulate.log) ·
[快慢角时序](../build_runs/iq_cam0_preview_test3_pnr_r1/prj_tasks/pnr_1/report_timing/preview_top.rtr)。
B 档白平衡和增益不变，按随板 OV5640 手册表 4-3、7-21 写入并回读 `0x503D=0x80`。
手册将其列为 `PRE ISP` 标准八彩条，未给出精确插入点或保证绕过整个 ISP。没有启用 `0x4741`。
Init 正常用例为 258 写 / 44 读；回读错误时 258 写 / 43 读，阻止 `configured`。
顶层另用合成 SCCB/DVP 验证首帧采集期间黑屏、换页后 921600 像素和失锁复位，
零错误、零警告；不是实物传感器彩条或 HDMI 接收验证。

TEST3 的 46 个有效 I/O、电气属性和有效 FDC 与 B 同哈希，T12 走专用 `INCK → BUFG`，
最终未布线网为 0。快慢角已覆盖的 setup、hold、recovery、removal、最小脉宽无违例，
最小余量是快角 hold `+0.071 ns`。三条既有例外仅到 CDC 同步器首级，级间继续计时。
13 个输入、6 个输出方向仍缺板外延时，真实 DVP 与 MS7210 并未签核。

B 与 TEST3 综合网表的 RGB565 写入位和 HDMI 输出映射一致：

| DVP 数据 / FPGA 球位 | 首字节：RAM 位 / HDMI 球位 | 次字节：RAM 位 / HDMI 球位 |
| --- | --- | --- |
| D0 / V11 | `[8]` / `g[5]` L19 | `[11]` / `r[3]` J20 |
| D1 / Y10 | `[9]` / `g[6]` K20 | `[12]` / `r[4]` K22 |
| D2 / T11 | `[10]` / `g[7]` L17 | `[13]` / `r[5]` H21 |
| D3 / R11 | `[0]` / `b[3]` T22 | `[14]` / `r[6]` H22 |
| D4 / W11 | `[1]` / `b[4]` R20 | `[15]` / `r[7]` H19 |
| D5 / AB11 | `[2]` / `b[5]` R22 | `[5]` / `g[2]` M18 |
| D6 / AA10 | `[3]` / `b[6]` R19 | `[6]` / `g[3]` M16 |
| D7 / AB13 | `[4]` / `b[7]` P19 | `[7]` / `g[4]` N15 |

B 和 TEST3 的八数据加两同步输入中，最严球位 setup 要求都在 D0、最严 hold 都在 VSYNC。
仅看八根数据，B 的最严 hold 为 T11，TEST3 为 D7；这些只是 FPGA 输入要求，不是实装余量。
**用户实板**：正常显示完整竖彩条，明确确认没有随机绿色闪点。三版均未复现 B 的严重
闪绿，降低 HDMI、RAM、换页及彩条模式数字路径的嫌疑；独立实现的布线不同，且彩条
虽然有逐字节翻转，但不覆盖实景中广泛的连续像素组合，不能排除数据相关采样。

**官网与 B 对照**：官网 `source/rtl/reg_config.v` 的 257 条显式写入与 B 快照逐条同序，
包括 PLL、`4300=60`、`501F=01`、`3A18/19=00/F8` 及自动曝光、白平衡、ISP 配方。
官网还会为 2～101 的空索引尝试发送默认 `FFFFFF`，不以 ACK 为完成门槛；B 用两次
明确的 100 ms 等待、4 次 ID 读取及 39 项配置回读，故不能称两份 SCCB 实际流程完全一致。
两版都未写 `4740`，B 只掩码回读。官网首级 PCLK 上升沿，按 HREF 计数后在硬件 `/2`
像素域送全尺寸 DDR；B 同沿首拍，在每行重新对相、等帧边界并判完整帧，只保存每隔四行
四列的像素再放大。抽样放大可能使既有坏点更显眼，但不能单独解释某一色位随机跳变。

**TEST4（单一位流实景／彩条）**：新增 `-PreviewRuntimeBars`，仅 B 派生诊断可启用。
与 B 一样，仅用于供电和摄像头时钟稳定后的暖态 JTAG；完成 B 初始化后先出实景。
以 FPGA 系统钟计每种模式约 12 s。
撤销采集后等 PCLK 域已中止在途帧且缓存已消费结果，再由原 SCCB master 写及读回
`0x503D=0x80/0x00`。回读成功等待约 250 ms，再从下一个 VSYNC 开始收帧；该等待是
实验留量，不代表厂商承诺的在线生效时间。切换可以短暂停在上一完整页；不单独复位
RAM，回读失败不恢复采集。只有两种画面稳定出现，才比较是否闪绿。

- [位流](../build_runs/iq_cam0_preview_test4_bit_lab_r1/FPGA_v1_CAM0_TEST4_OV5640_COMPARE_LAB_R1.sbit) ·
  [大小、SHA-256 及配置记录](../build_runs/iq_cam0_preview_test4_bit_lab_r1/result.json)。
  2,101,696 字节，未生成 `.bin`；导出记录中的 `NOT_RUN` 仅指生成位流时未操作硬件。
- [布局布线及快慢角 STA](../build_runs/iq_cam0_preview_test4_pnr_r1/prj_tasks/pnr_1/report_timing/preview_top.rtr)：
  零未布线网络，T12 仍走专用 `INCK → BUFG`，46 个 I/O 属性及封装针位与 B 一致。
  已覆盖的 setup、hold、recovery、removal 和最小脉宽均无违例，最小余量为快角 hold `+0.072 ns`。
  四条单比特 CDC 例外只到首级，级间和 PCLK 撤权回执管线仍计时。13 个输入和 6 个输出
  方向尚缺板外延时，19 路 HDMI 动态输出基于接收模型，不能签核真实 DVP 或 MS7210 时序。
  T11 的慢/快角球位 hold 要求为 `3.789/2.206 ns`，不是实测裕量。TEST4 与 B 的布线
  仍有差异，只有 TEST4 内实景和竖彩条共用同一次布局布线。
- [专项 ModelSim](../build_runs/iq_cam0_preview_test4_sim_r1/simulate.log) 和
  [Init](../build_runs/iq_cam0_preview_test4_init_regression_r1/modelsim_result.json)、
  [CameraLink](../build_runs/iq_cam0_preview_test4_link_regression_r1/modelsim_result.json) 回归通过。
  专项用加速的测试计时和合成 SCCB/DVP，验证停 PCLK 不提前写、恢复后中止半帧、
  双向回读、完整 720p 输入帧发布并核对显示像素，以及回读错后保留上一页。

**用户板测及视频观察（约 78.6 秒）**：0–8 秒启动黑屏；8–16、28–40、53–65 秒及
77 秒后为实景，均有随机绿色闪点，明亮区域亦可见绿、粉斑块。16–28、40–53、65–77 秒
为彩条，稳定后正常。约 16、65 秒切入彩条时，红条内短暂出现橙黄斑，不计作稳定彩条
持续异常。原视频文件名 `327a922957df4125cf096d2272d20476.mp4`，未并入仓库。
自动交替正常；实景与稳定彩条差异在同一位流、同一次布线中复现。不能仅归因于不同版本
布线，也还不能区分真实成像/ISP、数据相关 DVP 采样或依赖实际画面码型的下游问题。

**TEST5（同页冻结及读写指纹）**：`-PreviewPageCheck` 沿用 B 配方和 TEST4 模式切换。
没有实装逐位输出延迟、PCLK 占空比和走线偏斜证据，无法证明双采样命中同一字节；
保留 T12 上升沿首拍。停采收到回执后，先冻结最后完整页约 3 秒，再写并回读 `0x503D`。
对同页写入和读出的 57,600 个存储位置比较 16 个位平面 CRC8，只比较完整扫描。
检测范围从 RAM 写数据观察点到 RAM 读出观察点，不覆盖 ISP、DVP 首拍和丢弃的像素；
CRC8 也可能碰撞。面板在 HDMI 左下角，不改变原相机配置与引脚电气。

- [TEST5 实验室位流](../build_runs/iq_cam0_preview_test5_bit_lab_r1/FPGA_v1_CAM0_TEST5_PAGE_CHECK_LAB_R1.sbit) ·
  [大小、SHA-256 及配置记录](../build_runs/iq_cam0_preview_test5_bit_lab_r1/result.json)。
  从审核过的 R2 布线库离线导出，2,101,696 字节，仅 `.sbit`、无 Flash `.bin`。
  历史 `NOT_RUN` 是导出时状态，后来由用户单独完成板测。
- [R2 单元仿真](../build_runs/iq_cam0_preview_test5_unit_r2/simulate.log)、
  [R2 顶层仿真](../build_runs/iq_cam0_preview_test5_sim_r2/simulate.log) 均零错误、零警告。
  覆盖首字节 D2、次字节 D6、字节交换、扫长和坏帧注入，以及切换前冻结、两次 `503D`
  回读、合成整帧的 57,600 个缓存采样点、HDMI 面板对齐和回读失败保留上一页。
- [R2 快慢角 STA](../build_runs/iq_cam0_preview_test5_pnr_r2/prj_tasks/pnr_1/report_timing/preview_top.rtr)：
  零未布线，T12 保持专用 `INCK → BUFG`，46 个 I/O 属性和针位报告与 TEST4 同哈希。
  慢/快角最小余量（setup、hold、recovery、removal、脉宽，单位 ns）分别为
  `+5.375/+0.115/+6.370/+0.331/+5.052`、`+7.294/+0.054/+7.999/+0.203/+5.232`。
  六条 CDC 例外只到同步器首级，级间有计时。13 个输入、6 个输出方向仍缺板外延时；
  T11 球位 hold 要求 `3.187/1.753 ns` 不是实测裕量。DVP 首拍物理位置相对 TEST4 已变，
  物理 DRM 用量为 133/134。板级 DVP、HDMI 时序仍未签核。

**上板观察**：同一块板、原接线、供电稳定后，仅 JTAG 易失性下载。观察至少两轮
`LIVE RUN → LIVE HOLD → BARS RUN → BARS HOLD`，盯左下角面板外的闪点并记录面板读数。
`H/L` 是每个 D0～D7 首/次字节指纹不符的完整扫描次数（十六进制），同页可重复累加，
不是坏点数。`G/X` 是最近发布页携带的采集结构好/坏帧累计，不含主动中止；
`OK` 只表示当前模式已比对且未报错，`FAIL` 是指纹不符，`INV` 是扫描长度异常。
换模式后，新模式的第一张完整页显示时才清零 H/L；`RUN` 不保证正在更新。

- `LIVE HOLD` 中闪点固定：异常随冻结画面保留，仍分不出 ISP、DVP 采样和写侧。
- `HOLD` 中仍随机闪且 H/L 增长：优先查写入到读回观察点之间的数据、地址、页和诊断逻辑。
- `HOLD` 中仍随机闪但已显示 `OK`、H/L 全零：优先查读回观察点之后，也不能排除未覆盖或漏检。
- TEST5 若不复现，不能判定已修复，因为相比 TEST4 首拍布线已有变化。

**用户实板更新**：正常光照、遮挡、白纸、动态和连续运行均未复现此前严重的随机闪绿；
四种 LIVE/BARS 运行和冻结状态均正常，面板 `OK`，八位 H/L、X 均为 `00`，运行时长未记录。
实景仍偏绿，白纸偏灰绿且有颗粒。TEST5 保留为当前前摄参考，不代表故障已根治，
不重复生成位流。完整记录、哈希和 TEST4/TEST5 逐位对照见 [基线索引](../docs/CAM0_TEST5_reference.md)。

**TEST6 A（独立显示端色卡）**：直接输出 RGB888，不接摄像头、帧 RAM 或 DDR。
板测文件、色卡位置、判读及放行证据见 [TEST6 颜色诊断](../docs/CAM0_TEST6_color.md)。

### 后摄非专用路由对照

只在后摄审计中保留随板 W6 例外。`official_cam1_audit_r3/console.log:7968,7969,8395` 证实
W6 经 fabric / SRB 到 BUFG，不能按专用路由认定。11.9 ns 参考输入周期下，同域代表路径如下，单位 ns。

| r3 报告行号 | 发/收插入延迟 | CPPR | 偏斜 | 内部余量 |
| --- | --- | --- | --- | --- |
| T12 慢角 setup 9232 | 5.521 / 5.188 | +0.297 | -0.036 | +9.649 |
| T12 快角 hold 49419 | 3.172 / 3.375 | -0.202 | +0.001 | +0.070 |
| W6 慢角 setup 10690 | 7.260 / 6.381 | +0.825 | -0.054 | +9.674 |
| W6 快角 hold 50855 | 4.009 / 4.475 | -0.451 | +0.015 | +0.091 |

W6 到 /2 慢角 setup/hold +8.262/+0.381，快角 +9.390/+0.217。输入数据总线的 FPGA
setup/hold 要求慢角 -1.744/4.616，快角 -0.808/2.641；慢角 HREF/VSYNC hold 4.820/4.804。
这是输入要求，不是采样裕量。缺实装 tCO、有效边沿和板级相对偏斜；受控后摄测试尚未获准，也不能断定必须改板。

### 同模式 HDMI 彩条

`-Hdmi720` 是新诊断，非原厂位流。按摄像头例程复用 PLL、`sync_vg`、TX 配置表和串行驱动，
不用 DDR、摄像头、BANK0 LED。仅适合已稳定供电后的 JTAG 场景；保持复位 100000 个配置周期。
接收模型依据 [MS7210 窗口](../docs/S4_hdmi_evidence.md#sdr-接收窗口与电源稳定后复位2026-12-21)，
按 M22 上升沿、0.879/0.220 ns 分析 27 个输出，未计板上偏斜和额外抖动；三轮 FDC 哈希一致。

| `official_hdmi720_audit_` | 慢角输出 setup/hold (ns) | 快角输出 setup/hold (ns) | 说明 |
| --- | --- | --- | --- |
| r1 | +23.018 / -2.024 | +23.896 / -1.738 | 沿用上升沿发送，两个角各 24 个 hold 失败 |
| r2 | +11.177 / +11.471 | +11.571 / +11.753 | 只改下降沿发送；输入 SDA 为 CDC-1 |
| r3 | +11.028 / +11.471 | +11.472 / +11.753 | 只实例化 TX，复用 `cdc_bit_sync`，SDA 为 CDC-3 Safe，无时序例外 |

r3 最终 32 个球位与参考一致、均为 BANK1。内部最小 setup/hold、recovery/removal、脉宽分别
+7.261/+0.158、+98.516/+0.481、+11.952 ns。`official_hdmi720_sim_r1` 遇原包装重复声明，
r2 仅在仿真副本去重，r3 不再依赖该包装。`official_hdmi720_sim_r3` 直接取 r3 布线输入 RTL 和原厂 PLL 模型：
921600 个有效像素、消隐和换帧、首写、模拟 SDA 回送 `5A` 后的 `1281=04`、失锁复位通过，零错误和警告。
这不是完整初始化或实物应答。随板驱动不拒绝 NACK，SCL/SDA 仍可能主动推高。
`Timing-4086/4087` 的 SDA 输入、SCL/SDA 和复位输出未闭合；上拉与 DVDD、真实采样配置、板上偏斜
和未用接口状态仍需确认。未把 `All Constraints Met` 作为生成位流的依据。
