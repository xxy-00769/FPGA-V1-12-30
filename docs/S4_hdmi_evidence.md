# S4 HDMI 输出只读预审

依据是板卡资料 `3_Hardware/MES50HP开发板硬件使用手册_1V1.pdf` PDF
第31/32页图3-7、表3-7，以及 `4_IC_datasheet/HDMI PHY/《MS7210 Datasheet-CN》-sp(1).pdf`
第6页表1、第9/10页管脚表。资料 SHA256 分别为
`61A854D97606010C47971D99F7E84E410563CABECFFC492FEB4F98E851098F71`、
`2E9EA30AAF970A5B53A6F9D71185959A8145DF45F1EF0D516B77E13F6C5D25F3`。
表格渲染证据在 `build_runs/s4_display_evidence_r1/tmp/pdfs/`；
板卡 PDF 提示 Symbol 字体替代，已目视核对涉及的信号与球位。

| 项目 | 确认可用的资料依据 | 尚未验证 |
| --- | --- | --- |
| 输出链路 | 本板 FPGA 输出并行 RGB、PCLK、HS、VS、DE 到 MS7210，由 MS7210 发送 HDMI。不是 FPGA 直接输出 TMDS。 | 实物板卡版本及显示器实际接受的模式。 |
| 接线 | `PCLK=M22`、`DE=Y22`、`HS=Y21`、`VS=W20`、`RSTN=R17`、`SCL=P17`、`SDA=P18`；手册与旧 `mes50hp.fdc` 一致。RGB映射为 `b_out→D0..7`、`g_out→D8..15`、`r_out→D16..23`，24个球位逐项一致。 | 现阶段仅 R17 复位脚进入 S1；电气/布线/时序未签核。相似型号 MES50H-HDMI 手册的 `PCLK=F17` 不适用。 |
| 数字工作模式 | MS7210 表1列出 RGB444、24位 SDR、分离 H/V、1080p 栏 148.5MHz；旧 `m31_timing.v` 使用 2200×1125 正 HS/VS，配套调用 `AVI_VIC=16`。`148.5 MHz / (2200×1125) = 60 Hz`，作为候选模式。 | 不能用历史 RTL 的画面几何、双拍读延迟或注释签核本工程；显示刷新未实测。 |
| 配置与启动 | 旧 `hdmi_tx_config.v` 和 `ms7210_ctl.v` 可作为地址和初始化顺序的参考；旧顶层的配置时钟声明为 10MHz。 | 核对原厂配套配置说明和旧驱动错误处理、芯片所需复位等待、IIC 电气后才移植。 |
| 源同步输出 | 新实现需让 PCLK、RGB、HS/VS/DE 及数据管线共同约束与对齐。 | 本次资料未给出齐备的接收 setup/hold、经配置的采样边沿及板级偏斜。不能用 0ns 或宽泛例外补齐。 |

本次只读审查，不启用 HDMI 引脚、PLL 或驱动，不改变约束/顶层，不运行硬件。
后续独立验证候选时序和 RGB 测试图、像素与同步对齐，再做板级电气及输出时序。

## MS7210 编程资料复核与只读探针

板卡资料 `4_IC_datasheet/HDMI PHY` 附带的 `2023.03.13 MS7210寄存器配置说明.7z`
SHA256 为 `D8F7728A79AD0953C3E6078CD0108407E02039B69760DF42636F717AA5998E48`。
核对软件开发手册 PDF 第15至17页和 Register Map 第2至3页，渲染在
`build_runs/s4_ms7210_evidence_r1/tmp/pdfs/`。保留 Poppler 的字体替代提示；
涉及的表格和参数已目视检查。

- 手册 §7.1 要求复位先拉低至少 1 ms，再拉高。没有据此假定电源已稳定，
  也不从该要求推导复位后首笔 I2C 的固定延时。
- Register Map 的 SA 表给出线上的 8 位写地址 `0x56` 和 `0xB2`，
  分别换算为 7 位地址 `0x2B`、`0x59`。手册同段有型号拼写不一致，
  这里以寄存器表逐位核对的值为准。旧代码用 `0xB2`；本探针要求外部显式选择，
  不扫描总线，不把旧代码当作实物 SA 接线的证明。
- 手册 §7.2.2 给出五个只读检查的地址和期望值，独立封装只执行这五次读。
  同节另有 `0003=5A` 的写后读回测试示例。只读探针不执行这次写入，
  也不把单个连通性测试的依据扩展到旧版整张初始化写表。
- §7.3 将 I2C 连通、视频输入配置和输出状态检查分开。旧 `init_over`
  进入末状态即拉高，不等同于真实 HPD、输入稳定、发送锁定或显示器接收。

`ms7210_read_probe` 复用未改的 `camera_sccb_master` 完成单主开漏读；
只在 `power_ready` 且同步复位释放后保持足额复位，再等待新请求沿。
结果只叫 `profile_match`，出现 NACK、超时、地址或值不匹配时锁存故障并压住芯片复位；
掉电声明撤销复位和未完成事务。平台电源声明、SA、上拉参数、真实电平、释放后的
命令时机及物理时序仍需签核，不能接入实际引脚。本步无视频使能。

```powershell
.\scripts\setup_modelsim.ps1 -Suite HdmiReadProbe -RunName s4_hdmi_probe_sim_next
.\scripts\build.ps1 -Target HdmiReadProbe -Stage Synthesize -RunName s4_hdmi_probe_synth_next
```

`s4_hdmi_probe_sim_r1`：5 项标记通过，0 错误/0 警告。开漏合成应答覆盖足额复位、
旧请求不会复用、两种地址的读传输、只读序列、错误保持和传输中电源丢失。
这次历史自检与当时的 RTL 一起采用了高字节先发，不能作为 MS7210 地址顺序证据；
以[下文的线级回归](#ms7210-寄存器地址发送顺序2026-12-21)为准。
`s4_hdmi_probe_synth_r1`：Compile/Synthesize 通过，186 LUT、170 寄存器，
无 DRM18K。未执行物理 Map、CDC/时序签核或板测。
公共入口的 Baseline、Capture、Sccb、Init 在 `s4_hdmi_reg_<suite>_r1`
四个独立快照重跑通过。

## HDMI-only 内部测试图（2026-12-21）

- 同一份 Register Map B/0 的 PDF 第 9～10 页列出 `PA` 基址 `0x1280`、
  偏移 `0x01` 的 bit 2 时钟反相和 bits 1:0 相位选择；配套例程的 `0x1281=0x04`
  有字段出处。软件手册 §4.5 将其描述为输出相位调节，不据此确定外部 RGB SDR
  接收边沿或 setup/hold。PDF 第 6 页 `0x1202[4]` 描述 DDR 首像素边沿，
  也不用于推断 SDR。渲染留在 `build_runs/s4_hdmi_raster_evidence_r1/`。
- 板卡配套 `2_Demo/05_hdmi_test.rar` 档案 SHA256：
  `883DF06E92380319D924FBF97C151FB8678675A88670E90B7D44FBA2309B223C`。
  `src/hdmi_test.v` 和 `ipcore/pll/pll.idf` 交叉印证候选 2200×1125 正同步
  栅格与 148.5 MHz 请求值，`source/hdmi_test.fdc` 使用 `M22`。例程没有
  外部输入/输出 min/max，不将其 PLL、写表或历史位流当作签核依据。
- `hdmi_test_pattern` 复用未修改的 `video_scan_timing` 和 `reset_sync`。
  RGB、DE、HS、VS 使用同一级寄存，消隐期间 RGB 置零；单像素灰边和八条
  彩条用于目视查首末像素、几何和通道映射。模块只接受测试像素时钟，
  无时钟转发、引脚、MS7210 配置、DDR、摄像头或 OSD。复位断言异步，
  释放同步到像素时钟；RTL 检查不替代物理复位时序。

```powershell
.\scripts\setup_modelsim.ps1 -Suite HdmiPattern -RunName s4_hdmi_pattern_sim_next
.\scripts\build.ps1 -Target HdmiPattern -Stage Synthesize -RunName s4_hdmi_pattern_synth_next
```

| 检查 | 本次结果 |
| --- | --- |
| PDS/ModelSim 行为仿真 | `s4_hdmi_pattern_sim_r1`：4 个 PASS，0 错误、0 警告。逐拍核对整帧 2,475,000 拍（有效 2,073,600 拍、HS 高 49,500 拍、VS 高 11,000 拍），另检查帧回绕和半帧复位恢复。 |
| Compile/Synthesize | `s4_hdmi_pattern_synth_r1`：72 LUT、35 寄存器、0 DRM18K。报告中的未约束端口告警与独立内部顶层一致，不作时序推论。 |
| 静态与边界 | 76 项静态检查通过；`HdmiPattern -Stage Map` 实测拒绝，未创建 Map 快照。Baseline、Capture、Sccb、Init、HdmiReadProbe 在 `s4_hdmi_pattern_reg_<suite>_r1` 分别重跑通过，0 错误、0 警告。 |
| P&R、CDC、慢/快角及板测 | 未执行。仍缺 MS7210 完整配置、确定的接收边沿/窗口和与板版匹配的偏斜数据。未生成位流。 |

## 随板写表与像素 PLL 实际复核（2026-12-21）

板卡 `5_6_HDMI实验例程说明v2.pdf` 第 1 页明确写明 MES50HP 的 MS7210
SA 上拉（8 位写地址 `0xB2`，即 7 位 `0x59`）；第 5 页说明配套环回例程
的目标模式为 1080p60 RGB888。由此确认**图纸版本的候选地址**，不是实物读回。
手册 SHA256 `F6F726377118F51A54B74F4069A66C7FC9CD8EC0F5B307323E176CCD0EAE7049`；
页图与 MS7210 寄存器表渲染位于 `build_runs/s4_hdmi_profile_audit_r1/`。

- 同一 `05_hdmi_test.rar` 的 `src/ms7210_ctl.v` 与旧工程同名表各有 49 项、
  32 个不同地址；地址及顺序相同，仅 AVI InfoFrame 的两处值表达式不同。
  两套 FSM 还写 `0x0003` 作为连接检查，该项见软件手册 §7.2.2；
  初始化表中的 `0x0007` 等仍缺随板 Register Map B/0 的可写依据，
  不能从历史同表或默认值推断省略、替写的结果。需要原厂完整的
  24 位 RGB SDR 初始化/状态判定方案或批准的
  寄存器序列；不导入旧写表，也不把 `init_over` 当真实视频状态。
- 参考 PLL 的 IDF 请求 `148.5000 MHz`；随板旧 `report_timing/hdmi_test.rtr`
  把参考及两个输出都按 **1000 ns** 建模，不能用其 “All Constraints Met”
  证明目标时钟已约束。用 `sim/hdmi_reference_pll_tb.sv`、原样的随板 PLL
  和本机 PDS 2025.2 `GTP_PLL_E3` 行为模型，在 ModelSim 10.4 锁定后各量测
  1000 周期：像素输出 `6.736800 ns`（`148.438428 MHz`），配置输出
  `100.209900 ns`（`9.979054 MHz`）。`build_runs/s4_hdmi_reference_pll_sim_r1/`
  为首次实跑；`s4_hdmi_reference_pll_sim_r2/` 使用独立脚本重跑，数字相同，
  编译与仿真均 0 错误、0 警告。它保存输入哈希与 `result.json`，同名快照
  实测拒绝覆盖且结果哈希不变。
  这是模型频率，不能当成实物或显示标准容差签核。以后须按生成后相符频率、
  占空比和相位约束，不照抄 IDF 请求值、历史 `.rtr` 或备注。
- 此增量无 HDMI 输出引脚、无时序例外、无位流。仍需 MS7210 输入接收
  边沿、setup/hold、PCB 偏斜和 I/O 电气依据；不把内部图案仿真、
  原厂 PLL 模型仿真或随板历史演示当成本板输出验收。

```powershell
$demo = 'D:\BaiduNetdiskDownload\盘古50K开发板\2_Demo\05_hdmi_test.rar'
.\scripts\check_hdmi_reference_pll.ps1 -DemoArchive $demo -RunName s4_hdmi_reference_pll_next
```

## 像素 PLL 到内部栅格的布线探针（2026-12-21）

`HdmiPixelProbe` 与 `HdmiPattern`、默认 `dual_camera_top` 分开。
新增 `rtl/diagnostics/hdmi_pixel_probe.v`、同名项目 JSON/FDC、布线脚本和自检；
公共构建/仿真入口仅增加可选目标。探针复用未改的栅格和复位逻辑。
物理端口只有 `P20` 板载 50 MHz 参考和 `B2` 探针灯。
内部 RGB/DE/HS/VS 作为寄存器负载保留，不接 MS7210，不启用任何摄像头或 DDR。

- 手册 `UG021001_PLL_IP.pdf`（随 PDS 2025.2 的 `ipml_flex_pll` 示例，
  SHA256 `6BCC19AAF675229E4F5F981E262FE22AB459EC9DFFBB6C1580101A09A13C7033`）
  表 2-10/2-11 及第 33 页给出分频公式和低带宽 PFD 范围。
  沿用随板例程的像素通道公开参数：内部反馈，`IDIV=4, MDIV=1, FDIV=95,
  ODIV0=8, DUTY0=8, BANDWIDTH=LOW`。PFD 为 `12.5 MHz`（LOW 为 `5–20 MHz`），
  VCO 为 `1187.5 MHz`（原厂 `DS02001 V3.0` 表 4-9 为 `600–1250 MHz`），
  像素标称 `148.4375 MHz`、`6.736842 ns`。FDC 用 `95/32`，不把请求值
  `148.5 MHz` 当成实得频率；不由理想占空比推断实际转发时钟的占空比或偏斜。
- `s4_hdmi_pixel_link_sim_r1` 功能断言通过但有 8 条 PLL 未显式连接输出的
  elaboration 告警，未通过洁净门槛；保留。显式留空后，
  `s4_hdmi_pixel_link_sim_r2` 使用快照中的原厂 `GTP_PLL_E3`/`GTP_CLKBUFG`
  行为模型，4 个自检标记通过、0 错误、0 告警。
  测得 `6.736800 ns` 周期、`3.368400 ns` 高电平；验证首行同步、图案负载
  以及注入 LOCK 丢失后的清零和首像素恢复。没有模拟或量测模拟电路失锁延迟。
- `s4_hdmi_pixel_route_r1` 是改动未用端口前的独立 P&R。最终
  `s4_hdmi_pixel_route_r2` 完成 Compile、Synthesize、Map、P&R 及双角报告。
  综合占用 99 LUT、62 个寄存器、1 个 PLL、0 DRM18K；这些不是整机资源。
  Map 报告对 `nt_sys_clk`、`pll_clk`、`pix_clk` 记录专用路由检查 `TRUE`。
  最终路径通过 `P20 → IOL_327_210/INCK → PLL_158_55/CLK_OUT0
  → USCM_84_108/CLK_USCM → pix_clk`，最终报告 56 个时钟负载；
  `probe_pixel` 周期为 `6.7368 ns`，参考为 `20.0000 ns`。
- 复位/CDC：没有像素数据跨域，PLL LOCK 只用于像素域异步复位、三级同步释放。
  综合合并两条同源同钟复位链，Place 仍识别 3 级异步寄存器组。报告的
  recovery/removal 是末级同步释放到有效负载，不证明原始 LOCK 的模拟特性、
  异步输入的亚稳态概率或实物上电/失锁恢复。

| 内部时序检查 | 慢角最差余量 (ns) | 快角最差余量 (ns) |
| --- | ---: | ---: |
| Setup | 2.984 | 4.047 |
| Hold | 0.341 | 0.265 |
| Recovery | 3.839 | 4.615 |
| Removal | 1.377 | 0.966 |
| 最小脉宽 | 2.748 | 2.872 |

已分析端点在双角均无违例。`no_clock=0`、`no_input_delay=0`；
`no_output_delay=1` 是不带外部时序协议的观察灯 `probe_led`，不填假延时。
没有虚拟时钟，也没有命中的时序例外。覆盖的是内部寄存器路径和受检时钟，
不是 MS7210 外部输出、实物参考振荡器的抖动/占空比或 HDMI 模式容差。
原厂原始报告、输入哈希和结果在上述各 `build_runs` 中。

本轮 87 项 Python 静态/脚本检查通过（`s4_hdmi_pixel_pll_evidence_r1/static_tests_r2.log`）。
Baseline、Capture、Sccb、Init、HdmiPattern 在 `s4_hdmi_pixel_reg_r2_<suite>`
独立快照重新仿真，均 0 错误、0 告警。以同名 P&R 快照复跑入口被拒绝，
`implementation_result.json` 的哈希未变。默认项目 JSON、顶层及两份板级 FDC
与先前快照及当前源码的哈希一致。

```powershell
.\scripts\setup_modelsim.ps1 -Suite HdmiPixelProbe -RunName s4_hdmi_pixel_sim_next
.\scripts\check_hdmi_pixel_route.ps1 -RunName s4_hdmi_pixel_route_next
```

还未绑定实际输出。仍需经确认的 MS7210 初始化/状态序列、RGB SDR 接收边沿、
setup/hold 和 PCB 偏斜，取得后才约束并验证真实输出。未生成位流，没有板测。

## M22 像素时钟转发对照（2026-12-21）

`HdmiClockForwardProbe` 是独立的离线路由试验，不代替上文的 `HdmiPixelProbe`，
也不是可上板版本。输入 `P20`、观察口 `B2`、`M22` 像素时钟和恒低的 `R17`
复位是全部端口。没有 RGB、HS/VS/DE、I2C、DDR 或摄像头端口。

- **历史依据**：随板 `05_hdmi_test.rar` 的 `src/hdmi_test.v` 把同一个 `pix_clk`
  同时连到 PLL `clkout0`、内部栅格和输出；`ipcore/pll/pll.v` 用的是
  `CLKOUT0`，不是 `CLKOUT0_EXT`。例程 FDC 和历史 `.dmr` 一致为 `M22 /
  BANK1 3.3 V` 对应的 `LVCMOS33 / DRIVE 8 / FAST` 候选配置（银行号
  以 MES50HP 手册表 2-6 的 `B1_L29_N` 及本次 I/O 报告核实）。本机
  `PGL50H_FBG484.bsm`（SHA256 同 [摄像头时钟探针](S2_camera_clock_route.md)）
  第 509、542 行分别将 `M22`、`R17` 对应到 `B1_PAD59`、`B1_PAD106`。
  原例程不是新工程的电气、复用功能或外部延时证明。
- **改动范围**：新增同名 RTL、FDC、JSON 和 ModelSim 自检；公共脚本只注册
  新目标并复用现有原厂 PLL/全局缓冲仿真和离线 P&R 入口。探针把 `CLKOUT0`
  直接接到顶层端口及显式内部全局缓冲，内部用 4 位计数器保留负载。
  默认顶层、板级 FDC、既有 `HdmiPixelProbe` 源码/FDC/项目的哈希均未变。
- **本次实跑**：`s4_hdmi_m22_sim_r1` 因公共编译清单漏登新测试而失败；
  `s4_hdmi_m22_route_r1` 在综合约束解析拒绝已合并的 `pll_clk` 别名，
  未进入 Map。两份失败快照都保留。取顶层真实网名后，Map 报告确认
  `nt_sys_clk`、`nt_hdmi_pclk` 和 `pix_clk` 均使用 `PAP_CLOCK_DEDICATED_ROUTE TRUE`。
- **仿真**：`s4_hdmi_m22_sim_r2` 的 3 个自检标记通过，0 错误、0 警告。
  在原厂功能模型下两分支核对 2,000 个边沿，测得周期 `6.736800 ns`、高电平
  `3.368400 ns`；注入 LOCK 状态丢失时内部计数器清零，三级同步释放后恢复，
  `rstn_out` 在模型中始终低。不用于推断实际球位相位、占空比或失锁波形。
- **综合、Map 与布线**：`s4_hdmi_m22_route_r2` 完成 Compile、Synthesize、
  Map、Place、Route、Route Optimize 及双角报告；占用 4 LUT、7 FF、
  1 PLL、0 DRM18K。`P20 → IOL_327_210/INCK → PLL_158_55/CLK_OUT0`，
  再分两支：显式 `USCM_84_109` 服务 7 个内部时钟负载；PDS 另插入
  `nt_hdmi_pclk_rt_0_clkbufg`（`USCM_84_108`）服务 1 个非时钟负载。
  最终输出缓冲绑定于 `IOL_327_201 / M22`，即 **RTL 直连不等于物理无缓冲**。
  路由日志无未布通时钟网；根据 Place 日志、最终 `route_opt_clock_summary.db`、
  `route_opt_io_report.db` 和慢/快角时钟网络交叉核对。未拿到 pad 到接收器的
  路径延时或数据相对时钟偏斜。

| 内部时序检查 | 慢角最差余量 (ns) | 快角最差余量 (ns) |
| --- | ---: | ---: |
| Setup | 5.599 | 5.918 |
| Hold | 0.344 | 0.268 |
| Recovery | 4.901 | 5.360 |
| Removal | 1.029 | 0.734 |
| 最小脉宽 | 2.748 | 2.872 |

已检查端点无违例；无命中的例外。无像素数据 CDC，布局日志记录三级异步复位同步链。
Recovery/removal 覆盖到计数器的同步释放路径，不覆盖 PLL LOCK 的模拟行为。
`no_clock=0`、`no_input_delay=0`，`no_output_delay=3` 明确是 `hdmi_pclk`、
`probe_led`、`rstn_out`；未填假延时。工具保留 `ConstraintEditor-4040`
（M22 复用脚）及 `ConstraintEditor-2022`（默认端口属性），后者包括输出
`OFF_CHIP_TERMINATION=Y`、`OPEN_DRAIN=OFF` 和输入 `NOHYS`，不能当作实物
端接依据。手册表 3-6 和 3-7 都把 HDMI 复位列为 `R17`，量产/上板前须
核对实物上的复位作用范围。随板 `06_hdmi_loop.rar`（SHA256
`979BDF5F4608A59287433404025FFF22E5C15D65A76C19058C472310E70B5926`）
在 `src/hdmi_loop.v/.fdc` 中也只使用一个 `R17` 复位输出；
软件控制器共用输入声明不能证明实物两颗芯片的复位接线。本探针只验证 RTL
的该输出恒低。

本轮 89 项 Python 静态检查通过；Baseline、Capture、Sccb、Init 和
`HdmiPixelProbe` 在 `s4_hdmi_m22_reg_r2_<suite>` 独立快照重跑，均为 0 错误、
0 警告。同名 P&R 快照实测拒绝覆盖，
`implementation_result.json` 哈希不变。复现入口：

```powershell
.\scripts\setup_modelsim.ps1 -Suite HdmiClockForwardProbe -RunName s4_hdmi_m22_sim_next
.\scripts\check_hdmi_pixel_route.ps1 -ForwardClock -RunName s4_hdmi_m22_route_next
```

**独立的输出时钟约束对照**：本机 PDS 2025.2 的 `Create Generated Clocks.tmp`
模板（SHA256 `507338F187695E622724BCE8DC37D0C1BCC4FB56533EE70CF3852D5155CBABEE`）
明确支持把生成时钟目标放在顶层端口。`s4_hdmi_m22_output_clock_r1` 的设计输入
与上表 `s4_hdmi_m22_route_r2` 相比只增加了 FDC 的 `probe_m22`：从 PLL 输出的
`probe_pixel` 以 1:1 派生至 `hdmi_pclk`，无数据延时或例外。

- Compile、Synthesize、Map、P&R、快/慢角报告均完成；最终时钟/I/O 路由报告
  `route_opt_clock_summary.db`、`route_opt_io_report.db` 与上一对照的哈希相同，
  上表五类内部时序余量和端点数不变。静态检查 89 项重跑通过。仅改 FDC，
  本对照未重跑 RTL 仿真；功能结果引用上文 `s4_hdmi_m22_sim_r2`。
- 最终 `.rtr` 识别 `probe_m22` 来源为 `hdmi_pclk`，父时钟 `probe_pixel`、
  周期 `6.7368 ns`、内部时钟负载为 0。`no_output_delay` 从 3 降为 2
  （只列 `probe_led`、`rstn_out`），是 **端口被识别为输出时钟**，
  不是新增了外部相位、脉宽或 MS7210 接收时序检查。两角网络报告均没有
  `probe_m22` 下的负载延时行；该输出不能引用上表的内部脉宽结果。
- 原快照和本对照均拒绝同名覆盖，结果哈希不变。没有位流文件。

**未签核**：还缺经确认的 MS7210 配置/状态流程、RGB SDR 接收边沿、setup/hold、
板级偏斜和实物电气/复用条件。取得后应将 RGB 和同步信号与实际转发支路一同
约束并重跑 P&R；不继承本探针的内部时序作为外部接口通过。未生成位流，未做板测。

## M22 转发与内部测试图联动（2026-12-21）

在同一离线 `HdmiClockForwardProbe` 入口内，用现有 `hdmi_test_pattern` 和
内部观测移位寄存器替换四位测试计数器。只改探针 RTL、工程清单和自检，
PLL 参数、四个端口、FDC、默认工程和单独的 `HdmiPixelProbe` 不变。
无 RGB/HS/VS/DE 输出脚、I2C、DDR 或摄像头，R17 始终保持低。

```powershell
.\scripts\setup_modelsim.ps1 -Suite HdmiClockForwardProbe -RunName s4_hdmi_m22_raster_sim_next
.\scripts\check_hdmi_pixel_route.ps1 -ForwardClock -RunName s4_hdmi_m22_raster_route_next
```

- `s4_hdmi_m22_raster_sim_r1` 四个自检标记通过，0 错误、0 警告。在转发
  模型的边沿检查首扫描行、消隐和同步、第二行跨色条及前一拍观测值。
  原厂功能模型的 2,000 个两分支边沿一致，周期 `6.736800 ns`、高电平
  `3.368400 ns`。注入 LOCK 低时清空图案和观测寄存器，同步释放后从左上角
  恢复。整帧逐拍结果由本轮独立 `HdmiPattern` 回归提供，不视作物理球位仿真。
- `s4_hdmi_m22_raster_route_r1` 完成 Compile、Synthesize、Map、P&R 和
  双角报告。Map 的四条 `.pcf` 属性记录与 `s4_hdmi_m22_output_clock_r1`
  一致（文件头时间戳不同）；最终 I/O 报告同哈希。P20 到 PLL 的路径和两个
  全局缓冲位置不变：`USCM_84_109` 服务 56 个内部时钟负载，
  `USCM_84_108` 转发至 `IOL_327_201 / M22`。最后无未布线网络。
  按最终分层逻辑资源表计 99 LUT、62 FF、4 I/O、1 PLL、0 DRM。
- PDS 识别三级复位释放链，未加入时序例外。双角 `.rtr` 内部检查无失败端点，
  两角的最差余量如下。覆盖仍为 `no_clock=0`、`no_input_delay=0`、
  `no_output_delay=2`（观察灯和复位）。未签核 PLL 模拟行为或 M22 外部接收。
  M22 复用脚和默认端口属性警告仍在，不视为电气批准。

| 内部时序检查 | 慢角最差余量 (ns) | 快角最差余量 (ns) |
| --- | ---: | ---: |
| Setup | +2.515 | +3.692 |
| Hold | +0.312 | +0.251 |
| Recovery | +4.064 | +4.743 |
| Removal | +1.250 | +0.884 |
| 最小脉宽 | +2.748 | +2.872 |

本轮 92 项静态检查通过；Baseline、Capture、Sccb、Init、HdmiPixelProbe、
HdmiPattern 在 `s4_hdmi_m22_raster_reg_r1_<suite>` 重跑，均零错误、零警告。
同名 P&R 实测拒绝覆盖，清单和结果哈希未变。

**独立 I/O 特性报告复核。** 本机 `UG990004` §4.108（印刷第 105～106 页，
SHA256 `95BEAEBCA320A980B140B9CE68BE5EAB1C4B669DF2D9E42493887A2D04123E88`）
说明 `report_timing -report_io_datasheet`。仅在 `s4_hdmi_m22_raster_io_report_r1`
副本内强制重出报告，保留 Tcl、原厂指南页图及日志。未重跑布线，最终 P&R
数据库及十张双角时序表与源快照同哈希；设置确认未禁用封装延时。

`Combinational_Delays.db` 列出 `P20/sys_clk` 到 `M22/hdmi_pclk` 的工具
模型路径：慢角 `8.181～9.411 ns`、快角 `5.833～6.636 ns`，明细含 PLL、
全局缓冲、输出缓冲及球位。`Output_Ports_Clock_to_out.db` 只列观察灯；
M22 不在该表中。P20 到 M22 的模型弧延时不是倍频输出相对 RGB 的相位、
脉宽、抖动或 PCB 延时，不能用这些数填接收约束。

**仍不可上板。** 需要批准的 MS7210 初始化及状态序列、RGB SDR 接收边沿、
setup/hold、板级偏斜和实物电气。RGB 未连接，未做真实 HDMI 或板测，
未生成位流，未操作硬件。

## MS7210 寄存器地址发送顺序（2026-12-21）

只读流式核对随板 `05_hdmi_test.rar`、`06_hdmi_loop.rar` 及
`10_HDMI_DDR3_OV5640_test.rar` 的 `ms72xx_ctl.v` 和 `iic_dri.v`。
三份例程都给 MS7210 TX 实例指定 `ADDR_BYTE=2`，驱动先送 `addr[7:0]`，
后送 `addr[15:8]`。分别使用 `src/`、`src/`、`source/rtl/` 下的文件；
三个归档的 SHA256：

| 归档 | SHA256 |
| --- | --- |
| `05_hdmi_test.rar` | `883DF06E92380319D924FBF97C151FB8678675A88670E90B7D44FBA2309B223C` |
| `06_hdmi_loop.rar` | `979BDF5F4608A59287433404025FFF22E5C15D65A76C19058C472310E70B5926` |
| `10_HDMI_DDR3_OV5640_test.rar` | `B056118F39C188F03D8FB8D868FA111BB2ACC6B67E068E16111BFB0949F9FEF5` |

`ms7210_read_probe.v` 在总线调用边界转换地址顺序；五个逻辑寄存器索引、
读回期望和通用 `camera_sccb_master` 不变。不改摄像头配置、公共构建入口、
板级顶层、引脚或时序约束。`ms7210_read_probe_tb.v` 独立按线序预期字节。

| 本轮快照 | 实跑结果 |
| --- | --- |
| `s4_hdmi_byte_order_fail_r1` | 先只改测试。原 RTL 在 `0x0001` 发出 `00` 而非期望的 `01`，自检失败；保留测试、输入哈希和日志。 |
| `s4_hdmi_byte_order_sim_r1` | 使用同哈希测试，五个通过标记齐全，0 错误/0 警告；包括 `0x1001` 按 `01 10` 发送及原只读、复位、故障场景。 |
| `s4_hdmi_byte_order_sccb_r1` | 摄像头 SCCB 的两路源及两个宽等待回归通过，0 错误/0 警告；共用传输 RTL 哈希不变。 |
| `s4_hdmi_byte_order_synth_r1` | Compile/Synthesize 完成：185 LUT、170 FF、0 DRM。不是板级资源或物理时序结果。 |

另外，随板 Register Map B/0 第 12 页明确 `0x0502[0]` 是只读 HPD 状态，
与输入稳定、发送锁定和显示器接受图像分开。此轮未增加该读取，也未实现
或猜测状态判定序列。95 项静态测试通过。本轮未执行 Map、布局布线、
物理 CDC、双角板级时序或真实芯片读回；未生成位流、未操作硬件。

## MS7210 HPD 只读诊断（2026-12-21）

随板 Register Map B/0 的 PDF 第 12 页将 `0x0502[0]` 标为高有效只读 HPD。
原 PDF 在 `build_runs/s4_ms7210_evidence_r1/tmp/pdfs/ms7210_register_map.pdf`，
SHA256 `09E34F97ADFC2163701356762B9BC6DBCBF7A45BDF2367FA32181F5C577D3EF0`。
此位不表明 RGB 输入稳定、发送锁定或显示器出图。

- `ms7210_read_probe` 在五项识别均匹配后开放独立的 HPD 请求。只接受空闲时
  与 `clk` 同步的新上升沿；提前或忙时的请求不排队、不重试。总线上只发
  `0x0502` 的读事务（索引字节 `02 05`），不写配置寄存器。
- 接收请求先清旧快照。`hpd_done` 单拍；`hpd_valid=1` 时 `hpd_sample=0`
  是有效的低电平结果。NACK 和超时单独报告，不改识别结果或数据，
  不自动重试。平台电源就绪撤销会中止事务、释放开漏总线并清除状态。
- 只改探针 RTL 与自检。摄像头共用 SCCB 主机与上一轮输入哈希一致；
  公共入口、板级顶层、约束及视频使能不变。

| 本轮实跑 | 结果 |
| --- | --- |
| `s4_hdmi_hpd_sim_r1` | 六个 PASS，包含 `PASS hdmi_probe_hpd`；0 错误、0 警告。覆盖提前/常高请求不重发、有效高低、只取 bit 0、NACK、超时、显式重读和读中掉电。 |
| `s4_hdmi_hpd_busy_sim_r1` | 只改测试台，专门在活动读事务中注入一个新请求沿并保持到完成，确认不排队、不重放、原快照有效。六个 PASS，0 错误、0 警告；RTL 输入哈希与上一行相同。 |
| `s4_hdmi_hpd_synth_r1` | Compile/Synthesize 通过：215 LUT、179 FF、0 DRM18K。未约束内部端口有综合提醒，不据此签核时序。 |
| Python 静态检查 | 95 项通过。 |

复现使用 `setup_modelsim.ps1 -Suite HdmiReadProbe` 和
`build.ps1 -Target HdmiReadProbe -Stage Synthesize`，各用新的 `-RunName`。
输入清单、源文件及日志留在各自快照。本轮未执行 Map、P&R、物理 CDC、
双角板级时序或板测。未生成位流、未操作硬件。

再次查阅公开的板卡手册和厂商例程，能交叉核对接线和候选显示模式，未找到
适用于实物的完整 MS7210 RGB SDR 初始化/状态序列、接收边沿和 setup/hold，
也没有取得 PCB 逐网偏斜。上述条件仍阻断 HDMI-only 的外部接口签核。

## SDR 接收窗口与电源稳定后复位（2026-12-21）

本节更新此前缺接收时序的记录。随板数据手册是 14 页 V1.0；本轮找到
宏晶微 `HJ-BMJL-PD-002` B/0 的 22 页公开副本，版本记录末项为
2023-11 V1.1.3。原件 SHA256
`BE817EF43CEAFAC1178A734C21081295FEF005A783E99A6F52EF666C146931D2`；
两份原件、页图和哈希见 `build_runs/s4_ms7210_sdr_window_evidence_r1/`。
公开副本的 PDF 元数据标题不是料号；封面、引脚图及正文均标明 MS7210。
Poppler 对流长度和 Symbol 字体有告警，已与网页渲染逐项目视核对关键页。

- 第 13 页表 11.1 的 SDR 接收端 `tSU=0.879 ns`、`tH=0.22 ns`，
  PCLK 占空比 40%～60%；第 14 页图 4 把窗口标在 PCLK 上升沿。
  表注明确为仿真数据、非实测；也没有给出不同实际配置对边沿的影响。
  这些数值可用于接收端预算建模，不是 FPGA 球位上的输出延时。
- 若 PDS 捕获时钟的参考点选在 FPGA 的 `M22` 球位，定义每信号
  `delta = PCB 数据延时 - PCB PCLK 延时`。芯片窗口贡献之外，
  对应的输出预算为 `max = 0.879 ns + delta_max`、
  `min = -0.22 ns + delta_min`，再独立按来源计入时钟/抖动预算，
  不重复计入 FPGA 已建模的路径延时。适用到 `RGB[23:0]` 和
  `DE/HS/VS` 前需确认图 4 所述窗口范围、实际采样配置、各线偏斜和
  时钟参考点。当前既不知道 `delta`，也没有完整板级数据路径；
  不填零，不把模型窗口写入生产 FDC。
- 第 12 页典型电路不等于 MES50HP 实装电路；第 13 页注 2 要求
  `SCL/SDA/RSTN/INT` 上拉与器件 `DVDD` 一致。仍需核对板上电源、
  上拉及对应 FPGA Bank，不用典型电路推定实物电平。
- 第 15 页图 6 给的是建议上电条件：`T1 < 10 ms`，电源稳定后
  `T2 > 10 ms` 再释放复位。离线 `ms7210_read_probe` 现从平台
  `power_ready` 声明并同步后计数 `floor(RESET_CLOCK_MAX_HZ/100)+1`
  拍；板级调用方仍须提供真实稳定声明和实际时钟上界，不能用 FPGA 启动
  或 PLL 锁定代替。此改动不决定 I2C 首笔间隔、视频初始化或 `T1`。
- `s4_ms7210_power_stable_sim_r1` 本次 ModelSim 通过，0 错误、
  0 警告；自检覆盖初次等待未满时掉电、再上电重新计时，以及无旧请求
  重放，保留只读、HPD 和错误路径检查。`s4_ms7210_power_stable_synth_r1`
  综合通过（219 LUT、182 FF、0 DRM18K），96 项静态检查通过。
  未进行 Map、P&R、物理 CDC、外部时序或实物视频验证，无位流。

下一步先核对与板版匹配的接收配置、逐网偏斜和电气条件，再确定 RGB/同步
与转发时钟绑定。公开第三方驱动可参考输入模式分层，但不是 MES50HP 的原厂
初始化、时序或电源证据，不直接移植进本工程。

## HDMI 引脚与 Bank 供电复核（2026-12-21）

`build_runs/s4_ms7210_pins_bank_audit_r1/result.json` 保留旧 FDC 和本机
PDS 2025.2 `PGL50H_FBG484.bsm` 的哈希及逐针结果。24 根 RGB、PCLK、
DE/HS/VS、RSTN、SCL/SDA 共 31 根均归属 `B1`，旧 FDC 均声明
`3.3 V / LVCMOS33`。此范围不含音频引脚及中断。

随板硬件手册 PDF 第 20 页（印刷 19 / 38）图 2-8 明示核心板
`VCCIO_1` 与 `VCCIO_2` 同接标称 3.3 V，`VCCIO_0` 才是可调支路。
这是对 Bank 1 **设计供电**的独立依据，不是旧约束的推测，也不是
实物确认。第 31 页图 3-7 是接口框图，不给出底板 MS7210 的 `DVDD`、
SCL/SDA 上拉电源、阻值或 R17 的实际负载。第 30 页只说明 SA 上拉，
无法据此批准其他线。不同于计划复用的开漏总线，旧 FDC 的 SCL 声明
是 `OUTPUT`；不复制旧方向属性作为新总线电气签核。

公开的板卡厂商手册和随板文件仍未提供与实物版号对应的该部分原理图、
各 RGB/同步线相对 PCLK 的 PCB 偏斜或批准的完整初始化及状态流程。
此复核不改生效引脚和时序约束，未验证实物电气。

## K21 参考时钟转发对照（2026-12-21）

随板硬件手册 PDF 第 10 页（印刷 9 / 38）图 2-4 和表 2-3 把
`U13 → R69 → FPGA_GCLK_27M` 指到 `K21`。本机封装库将 `K21` 映射到
`B1_PAD52`。图中文字和网名是 27 MHz，但 `U13` 型号后缀仍写
`-50.000`，不能由图推断实装频率或抖动。随板核心板点位图 1 将
`U13` 标在 `U6` 右侧、`R69` 的上方；它只定位元件，不给出实物顶标。
硬件手册页图和哈希保存在 `build_runs/s4_hdmi_ref27_evidence_r1/`。

新增独立 `HdmiClockForward27Probe` 工程和探针 FDC，通过同一 RTL 的
显式参数选用 K21；原 `HdmiClockForwardProbe` 仍默认使用 P20。
按 `UG021001` 的内部反馈公式，`IDIV=2`、`MDIV=1`、`FDIV=88`、
`ODIV0=8`，假定输入 27 MHz 时，PFD 13.5 MHz、VCO 1188 MHz、
输出标称 148.5 MHz，分别落在前述 PFD/VCO 范围。R17 仍保持低，
不增加 RGB/HS/VS/DE、I2C 或其他外设端口。

| 本轮快照 | 实际结果 |
| --- | --- |
| `s4_hdmi_ref27_sim_r1`、`s4_hdmi_ref27_route_r1` | 分别因漏登记厂商仿真模型和未加入布线目标列表停止；布线 r1 已通过综合、Map，未开始 Place。两份失败快照保留。 |
| `s4_hdmi_ref27_sim_r2` | 四个自检标记齐全，0 错误、0 警告。原厂行为模型测得周期 `6.734007 ns`、高电平 `3.367040 ns`；检查两个分支的 2,000 个边沿及首行、色条对齐、注入 LOCK 丢失及复位恢复。P20 对照重跑仍为 `6.736800 ns`。 |
| `s4_hdmi_ref27_route_r2` | Compile、Synthesize、Map、Place、Route、Route Optimize 和双角 STA 完成。占用 99 LUT、62 FF、1 PLL、4 I/O、0 DRM。三个时钟网均保持专用路由检查，未用例外隐藏路径。 |

最终报告确认 `K21 → IOL_327_214/INCK → PLL_158_55/CLK_OUT0`，
然后由 `USCM_84_109` 服务 56 个内部时钟负载，另由 `USCM_84_108`
经 `IOL_327_201/DO` 转发到 `M22`。`probe_ref` 为 `37.0370 ns`，
`probe_pixel` 与 `probe_m22` 为 `6.7340 ns`。Place 识别三级复位
释放链，无像素数据 CDC；复位 STA 只覆盖同步释放到内部负载，
不证明实际 PLL 失锁或振荡器稳定条件。

| 内部检查 | 慢角最差余量 (ns) | 快角最差余量 (ns) | 失败端点 |
| --- | ---: | ---: | ---: |
| Setup | +2.831 | +3.996 | 0 |
| Hold | +0.341 | +0.265 | 0 |
| Recovery | +3.898 | +4.626 | 0 |
| Removal | +1.320 | +0.948 | 0 |
| 最小脉宽 | +2.747 | +2.871 | 0 |

`no_clock=0`、`no_input_delay=0`、`no_output_delay=2`（`probe_led`、
`rstn_out`）；无命中的时序例外。M22 仍有复用脚提醒；该端口作为输出
时钟被识别不代表已分析板外相位、偏斜、脉宽或 MS7210 接收时序。
没有用未连接的 RGB 端口作覆盖通过统计。逐项结果及报告哈希见
`build_runs/s4_hdmi_ref27_evidence_r1/pnr_audit.json`。

97 项静态检查通过。Baseline、Capture、Sccb、Init、HdmiClockForwardProbe
在 `s4_hdmi_ref27_reg_<suite>_r2` 重新仿真通过，均零错误、零警告；
独立 HdmiPixelProbe、HdmiPattern、HdmiReadProbe 回归也在本轮
`s4_hdmi_ref27_reg_<suite>_r1` 完成。同名 P&R 入口拒绝覆盖，结果哈希
未变。默认工程清单、顶层和两份生效板级 FDC 与此前对照哈希相同。

```powershell
.\scripts\setup_modelsim.ps1 -Suite HdmiClockForward27Probe -RunName s4_hdmi_ref27_sim_next
.\scripts\check_hdmi_pixel_route.ps1 -ForwardClock -Ref27 -RunName s4_hdmi_ref27_route_next
```

27 MHz 配方只作为额外的离线选项，不替换 P20，不是可烧录候选。
启用前须确认实际 `U13` 的频率、容差、抖动和启动，并关闭上节的
MS7210 配置、电气和逐线偏斜缺口。未生成位流、未操作实物。

## MS7210 输入稳定与输出状态复核

随板 `2023.03.13 MS7210寄存器配置说明.7z` 只有软件开发手册和寄存器表，
没有软件手册 §7.3 引用的 SDK Sample Code。软件手册
`HJ-BMJL-PD-010 B/0` 的 SHA256 为
`0070DDACBEE26F903E5A47BC418F6F577D4DF3AC62263725A82F8601D80B10D2`；
寄存器表哈希见上文 HPD 小节。原件留在 `s4_ms7210_evidence_r1/tmp/pdfs/`，
本次核对的页图在 `build_runs/s4_ms7210_status_map_evidence_r1/tmp/pdfs/`。
渲染有 Symbol 字体提示，相关字段和板卡引脚表已目视核对。

| 现象 | 可核对的依据 | 不能据此推断 |
| --- | --- | --- |
| 芯片识别及 HPD | 软件手册 §4.8 及寄存器表第 12 页；现有探针在识别匹配后读 `0x0502[0]`。 | 输入稳定、发送锁定、显示器已接受视频。 |
| 输入时序稳定 | 软件手册 §4.10 定义 `ms7210_hdmitx_input_timing_stable_get`。§7.3 先配置 DVIN 模式和输入时序，再按状态控制 TX 输出。 | 手册未给出该 API 的寄存器位、判定及重检条件。 |
| DVIN 检测计数 | 寄存器表第 7 页：`0x1207` 选择、使能、清除检测，`0x1208..0x120A` 是检测读数。 | 这些计数不是已确认的只读稳定标志；未确认读取一致性和配置前提。 |
| TX 启用与实际出图 | `0x0507[1]` 为视频静音控制。板卡手册第 30～32 页区分 TX 的 I2C、复位和 RGB 信号。 | 解除静音不表示 TX 已锁定或画面有效；没有实物证据。 |

需要与所用芯片版本匹配的原厂 SDK 样例，或正式给出的 RGB SDR 初始化及
状态步骤（含 DVIN 稳定判定、TX 启停顺序和等待/失败条件）。本次只增补证据，
没有新增状态读、写寄存器、改约束或启用真实接口；没有新的 RTL 或 P&R 结果。
