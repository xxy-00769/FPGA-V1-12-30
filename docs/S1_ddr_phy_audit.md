# 首次诊断：DDR PHY 复位与约束覆盖审查

2026-12-21 只读分析历史 P&R 结果和板卡例程；没有改 RTL、约束、
厂商 IP 或默认入口，没有重新布线、生成位流或操作硬件。
历史构建的定位见 [S1 布线后报告](S1_post_route.md)，本次快照见
`build_runs/bringup_evidence_r1/`。

2026-12-25 的 [DDR-only 复位边沿与降频专项](S1_ddr_phy_edge_budget.md)
已在原布线 ADF 上复报双角，补足 DM/DLL 正余量明细和三条关键路径的
边沿敏感度。原物理签核仍不放行；没有修改复位约束、生成降频工程或位流。

## 双角违例范围

表内为历史 `s1_timing_recon_r1` 布线后余量（ns）和各时钟对的失败端点数，
从 `report_timing_{slow,fast}_{recovery,removal}.db` 交叉核对 `.rtr`。
同一个物理端点可能被不同启动时钟检查，不按表累加为唯一端点数。

| 检查 | 启动时钟 | 捕获时钟 | 慢角 | 快角 | 失败端点/每角 |
| --- | --- | --- | ---: | ---: | ---: |
| Recovery | `ddrphy_clkin` | `ioclk0` | -2.930 | -0.978 | 3 |
| Recovery | `ddrphy_clkin` | `ioclk1` | -2.260 | -0.476 | 3 |
| Recovery | `ddrphy_clkin` | `ioclk2` | -3.153 | -1.096 | 2 |
| Recovery | `sys_clk` | `ioclk0` | -1.163 | -0.552 | 3 |
| Recovery | `sys_clk` | `ioclk1` | -1.040 | -0.478 | 3 |
| Recovery | `sys_clk` | `ioclk2` | -1.538 | -0.811 | 2 |
| Removal | `sys_clk` | `ddrphy_clkin` | -2.794 | -1.695 | 8 |
| Removal | `sys_clk` | `ioclk0` | -0.211 | -0.280 | 3 |
| Removal | `sys_clk` | `ioclk1` | -0.373 | -0.402 | 3 |
| Removal | `sys_clk` | `ioclk2` | -0.214 | -0.271 | 1 |

最差 recovery 是 `ddrphy_training_ctrl/ddrphy_dqs_training_rstn` 到
`i_ca_group[0].u_ddc_ca/opit_0/RST_TRAINING_N`，STA 以 `ddrphy_clkin`
上升沿 0 ns 发起、`ioclk2` 上升沿 2.500 ns 检查。最差 removal 是
`ddrphy_reset_ctrl/ddrphy_dqs_rst` 到
`i_dqs_group[2].u_ddrphy_data_slice/u_ddc_dqs/opit_0/RST`，
STA 以 `sys_clk` 与 `ddrphy_clkin` 的 0 ns 上升沿检查。
这只是 STA 检查关系，不是训练期间实际开钟、复位释放相位或厂商例外的证明。

可见包装 RTL 中，`ddrphy_clkin` 来自 PLL0 输出的四分频，
`ioclk0/1` 来自 PLL0、`ioclk2` 来自 PLL1，三路并非由同一个分频器输出。
`ddrphy_dqs_rst` 也连接用户时钟分频器的复位。上述连线可见，但复位与训练控制
为厂商保护源；没有依据将分析路径改成异步组、删除时钟或为全部 PHY 复位设置假路径。

## 同配置例程和外部 DDR 时序

- 只读流式检查板卡 `2_Demo/07_ddr3_test.rar` 中的 `ddr3_test.idf`、
  `pnr/ddr_test.fdc`、备份 FDC 和 `pnr/report_timing/test_ddr.rtr`。
  IDF 同为 `022003` Logos HMIC_S `1.4`、PGL50H/-6/FBG484、
  IP Compiler `2022.1` build `99559`。按 XML 比较，两份 IDF 的 259 个
  参数元素（257 个不同名称）完全一致，实例名不同。相同配置不证明 FDC、
  网表或 P&R 结果可以互换。
- 板卡例程的参考/派生时钟周期与 S1 一致，但把 `ref_clk` 和三个 `ioclk` 等
  设为宽范围异步组。例程的双角 recovery/removal 摘要只列同域行，不能证明
  本工程的跨域 PHY 路径满足；其慢角 setup 仍有 -0.049 ns，摘要仍为违例。
  例程 FDC 没有有效 `set_input_delay` / `set_output_delay`，不能当作外部
  DDR 时序覆盖的依据。
- S1 的 `check_timing_summary.db` 报告 `no_clock=0`，同时报告
  `no_input_delay=32`（全部 32 个 `mem_dq`）和 `no_output_delay=78`
  （71 个 DDR 信号位、4 个 LED、3 个外设复位）。外部 DDR 的 DQ/DQS、
  时钟和命令地址需要明确
  的厂商物理约束、训练或外部窗口计算依据；不能因工具识别内部时钟、I/O
  可映射或进入训练就宣告外部时序通过。
- 本机 PDS 2025.2 `ip/iplist.xml` 在 Logos/PGL50H 下仍只列 `1.3` / `1.3a`；
  原厂 `UG022003` V1.6 为接口/生成说明，未发现针对本配置的窄范围例外或
  与 PDS 2025.2 匹配的 PHY 修订。现有资料不支持改约束或换 IP。
- 另核对同名 `HMIC_S IP` 手册 `UG042003` V1.14。其表 2-1 包含
  `PG2L50H` 等器件，但不列本项目的 `PGL50H`；封装同为 FBG484 不等于
  IP 适用。不能把该文档当成本工程 `022003` V1.4 的训练修订或约束依据。
  本项为文档比对，未复跑或更改 PHY。

## DDR 电气与随板版本核对（2026-12-21）

- 用户提供的 `MES50HP开发板硬件使用手册_1V1.pdf` 第 10 页 §2.2.3
  将 DDR 器件列为多个可选料号，并要求以实物为准；不能用旧版公开手册只写的
  一种 Micron 料号确定实物。现有 IDF 的 `MT41K256M16xx-15E` 是 Pango
  `UG022003 V1.6` 表 2-3 的预置档，不是板卡 BOM。现有参数包括 32 位 DQ、
  行/列/Bank 地址 15/10/3 位、800 Mb/s。拿到实物料号后，按对应数据手册
  复核该预置的几何、工作条件、CL/CWL、刷新及其他时序，不按料号后缀直接换 IP。
- 本地手册第 11～13 页表 2-4 与有效 FDC、历史 DDR-only `.pcf` 逐项核对，
  已映射的 71 个 DDR 信号球位全部一致。手册另外列 `A15=R7`，当前诊断候选
  没有该端口，记录为待确认连接而不是增设引脚。手册给出 1.5 V 和等长设计，
  未提供逐网偏斜。页图、原件哈希和逐针比对在
  `build_runs/ddr_board_{part,pin}_evidence_r1/`。
- `UG022003 V1.6` §2.8.3 对 HMIC_S 要求单端 `SSTL15_I`、差分 CK/DQS
  `SSTL15D_I`，并要求 DQ/DQS 在 FPGA 侧有端接，建议 `DDR_TERM_MODE=ON`。
  历史 `.pcf` 及 `route_opt_io_report.db` 显示 `HSTL15_I`/`HSTL15D_I`，
  DQ/DQS 样例显示内部端接 `OFF`。这是一项独立 I/O 审查问题；不将相同球位
  或原例程沿用的电气参数当作已签核，也不在同一个试验中修改端接。
- 同配置旧例程归档 `07_ddr3_test.rar` 中的 `ddr3_test.rcf` 另有一条
  `ddrphy_ioclk_gate` 到两个 PLL `CLKOUT0_SYN` 负载的优先路由指令；旧
  Place 日志确认当时加载。现有 DDR 包装 RTL 的门控连线及历史最终网表
  均找到对应对象，`UG022003` §2.8.4 说明此类 RCF 优先路由。它不更改
  时序关系或免除检查，可独立核验对当前流程的实际影响；不是 recovery/removal
  已解决的证据。

**历史实物定位（当时仅依据图纸）。** 随板 `3_Hardware/点位图/核心板点位图1.pdf`
标注 `MES50HP V1.0`，在大 BGA `U6` 旁标出两只候选 DDR 封装 `U11`、
`U12`；与手册 §2.2.3 所述两颗 DDR 布置相符。图中不含实际芯片顶标，
不能单凭该图确认实装料号、速度档或用户手中板卡版本。
**2026-12-25 更新：** 用户已确认 MES50HP V1 的 U11/U12 均为芯存
`XCCC256M16EP-EKNAY`。见[实装与 IP 参数适配](S1_ddr_hardware_fit.md)；
不再索取图片或丝印，不改变 DDR 配方、引脚、约束或外部时序。

图 1 和反面的图 2 渲染见 `build_runs/ddr_component_locator_r1/tmp/pdfs/`，
原 PDF SHA256 分别为 `A2D3BDB08C078396F604D404A8C443E2058B47B547B51408935DDA615FCD1AE5`
和 `D31985538CA6A5E43DEC3CFCDA43BD2781A34ACC02133AD8D474F1A9AD0826FB`。

## 最终数据库 I/O 特性报告复核（2026-12-21）

在 `build_runs/ddr_phy_cascade_io_report_r1` 内从 `ddr_phy_cascade_map_r1`
的最终数据库重出报告。复现入口是副本中的 `replay_io_report.tcl`，使用
PDS 2025.2 build 211867 的 `pds_shell`，只执行
`report_timing -force_to_run -report_io_datasheet`。`replay_io_report.log`
记录报告完成；输入清单、最终 `.adf`、十张双角摘要、覆盖和时钟交互报告
与源快照同哈希。没有修改 RTL、FDC 或 IP，也没有重新仿真、映射或布线。

| 报表 | 实际覆盖 |
| --- | --- |
| `Input_Ports_Setup_Hold.db` | 32 个 `mem_dq`，每位快慢角各一行，参考时钟为 `sys_clk`，内部时钟为 `ddrphy_clkin`。慢角 `mem_dq[0]` 示例到 write leveling 寄存器 `data_slice_wrlvl/wrlvl_dq_r[0]`。 |
| `Setup_Hold_times_for_input_bus.db` | 明细使用 `input_delay(0.000)`，setup/hold slack 栏为空。工具列出的内部模型窗口不是外部 DQ 相对 DQS 的读接收窗口。 |
| `Output_Ports_Clock_to_out.db`、`Max_Min_delays_for_output_bus.db` | 逐端口表仅列 4 个 LED 和 `mem_rst_n`，总线表仅列 LED。未覆盖 DDR 的 DQ/DQS、CK 和命令地址发送窗口。 |
| `check_timing_summary.db` | 仍缺 32 个输入位和 78 个输出位；DQS 没列在缺输入延时项中，不代表 DQS 接收路径已签核。 |

`replay_audit.json` 仍为 `FAIL`（审查器退出 1）：两角各有 6 组 recovery、
4 组 removal 失败，最差慢角为 `-3.183 / -2.908 ns`，快角为
`-1.445 / -1.772 ns`。报告任务完成不代表时序通过。副本没有位流或板测。

本机 `ip/iplist.xml`（SHA256
`581BD29785AC61714503BA307359DB6895A3C7A3967C4D385F13D3D4F08E4A39`）
对 Logos/PGL50H 的 `022003` 仅列 `1.3/1.3a`，对应归档、模板未在该安装树
找到。`022001` HMIC_H 的条目只列 PGL22G，Logos2 HMIC_S 1.7 不含 PGL50H。
未发现当前工具和器件可用的 1.4 修订；这不是原厂没有修订的证明，也不支持
降版或换硬核。不能以补充报告的数值替代外部时序依据。

## 原厂 HMEMC 应用实例补充核对（2026-12-21）

紫光同创 [UG020011 V1.2](https://www.pangomicro.com/en/uploads/89136045_1711096009.pdf)
原件及相关页图保留在 `build_runs/ddr_hmemc_guide_audit_r1/tmp/pdfs/`，
原件 SHA256 `C91BE73591A2066803954C4EFDC69F6AFC088FD344A620F6E50BC821737B3A40`。
Poppler 提示缺少 Symbol 字体；已目视核对图 2-6 和表 2-3、2-4，表 3-1 及第 4 章首页。

- 第 12 页表 2-3 的异步说明针对列出的 DDRC 系统、用户 AXI、APB 接口时钟；
  没有列 `ddrphy_clkin → ioclk0/1/2` 的训练复位路径，也没有规定当前
  `sys_clk → ddrphy_clkin` 内部异步复位端点可免检。不能据此扩大时钟组例外。
- 第 18 页表 3-1 的实例数据总线是 x8/x16，不能作为现有 x32 HMIC_S 1.4
  的生成约束或 IP 修订。第 23 页的 CK/DQS PCB 路由原则是设计指导，
  不是 MES50HP 实物逐网偏斜，更不是已计入训练的 DQ/DQS 外部时序窗口。
- 在本机 PDS 2025.2 文档目录和发布说明/勘误文件名搜索中，未定位到
  适用于该器件和 IP 组合的修订。仍需原厂说明实际版本、训练复位路径和
  外部时序覆盖方式。没有修改工程输入或重跑 DDR P&R，无位流或板测。

## 随板视频例程的时序覆盖对照（2026-12-21）

只读提取随板 `2_Demo/10_HDMI_DDR3_OV5640_test.rar` 的 DDR IDF、有效
FDC 和最终 `.rtr`；与 `ddr_phy_cascade_map_r1/trial_audit.json` 对照，
输入哈希及逐角时钟对见 `build_runs/ddr_video_demo_audit_r2/result.json`。
这份视频例程的 DDR IDF 整文件哈希与当前 IP 相同，头部及 259 项参数
一致，不只是配置名称相同。

旧 PDS 2022.1 报告的 `All Constraints Met` 不覆盖本工程仍失败的路径：
其快慢角 recovery、removal 摘要各仅有 5 对同域时钟，没有当前每角失败的
6 对 recovery、4 对 removal 跨域检查。旧 FDC 有 13 条异步分组指令，
没有有效的输入或输出延时命令。旧报告不证明这些路径满足，也不能作为
关闭 CAM1 专用路由检查或补写 DDR 外部延时的依据。本次仅对照报告，
没有重跑该视频例程或修改任何约束。

## PHY 负余量与数据布线归因

从 `ddr_controller_reset_trial_detail_r1` 的四张快慢角负余量路径表
提取最差端点；两份最终布线 ADF、四张时序摘要和四张路径表均与
`ddr_controller_reset_validation_r1/path_delta.json` 的输入哈希一致。
每角的 recovery、removal 均为 16 条失败端点路径，`Exception` 列为空。
这是已有控制器复位试验的只读归因，没有复跑 P&R。

| 最差路径（单位 ns） | 慢角余量 / 数据布线延时 | 快角余量 / 数据布线延时 |
| --- | ---: | ---: |
| `ddrphy_dqs_training_rstn` → `i_ca_group[0].../RST_TRAINING_N`，recovery | -3.179 / 1.842 | -1.115 / 1.266 |
| `ddrphy_dqs_rst` → `i_dqs_group[2].../RST`，removal | -2.940 / 2.251 | -1.769 / 1.466 |

若保持边沿关系、时钟网络和其余检查项不变，慢角 recovery 即使把该
路径的数据布线延时假设为零，也只得到 `-3.179 + 1.842 = -1.337 ns`。
removal 检查最早到达，缩短数据路径在其余项不变时反而减小余量。
这只是对现有 STA 分项的算术归因，不是假定可以实现零延时或修订时钟；
它说明仅缩短复位数据布线不能关闭这两项，不据此改位置、时钟或约束。

## PHY 复位释放的行为模型观测

`build_runs/ddr_phy_reset_observation_r1/` 本次使用随板 PHY 和两颗 x16
存储行为模型。与 `ddr_diagnostic_phy_ab_control_r1` 比较，114 个仿真
输入中只有 `sim/ddr_diagnostic_phy_tb.v` 的哈希改变。测试台被动记录明文
包装中的 `ddrphy_dqs_rst`、`ddrphy_dqs_training_rstn`、PLL 门控请求及
最近的时钟上升沿；不改生产 RTL、受保护模型、配置或约束。这个快照使用
加速等待（2/5 us），没有重新执行完整 200/500 us 等待组。

| 观测信号 | 本轮 `simulation.log` |
| --- | --- |
| `ddrphy_dqs_rst` 下降（3 次） | 3 次均与 `sys_clk` 上升沿同时间戳，门控请求为 1。首次无先前 PHY/I/O 上升沿；另两次最近的 `ddrphy_clkin` 上升沿早 `196.25 ns`，三路 I/O 时钟上升沿早 `191.25 ns`。 |
| `ddrphy_dqs_training_rstn` 上升（38 次） | 门控请求均为 0；释放与 `ddrphy_clkin` 及三路 I/O 上升沿同一模型时间戳。 |

校准在 `1.126830 ms` 完成，`1.135700 ms` 读回自检通过；8 个写突发、
128 个写拍（64 个掩码拍）、4 个读突发、64 个读拍。编译 0 错误、
0 告警；仿真 0 错误、8 条既有仿真器告警。另有存储模型的 4 条 CKE
间隔、20 条 `tWLS`、72 条 `tWLH` 告警，次数与加速对照相同。
101 项静态检查本轮重跑通过。

此结果只支持把两类端点分开送审：DQS 复位有停钟期间释放的模型证据，
但训练复位未表现出相同条件。原厂需分别确认硬核端点的有效检查条件、
时钟重新开启及最差条件下释放保证。包装信号的模型时间戳不是布线后端点
到达时间；没有添加例外，没有重跑布局布线或双角 STA，没有生成位流或板测。

```powershell
$boardDdrDemo = 'D:\BaiduNetdiskDownload\盘古50K开发板\2_Demo\07_ddr3_test.rar'
.\scripts\check_ddr_reference_compile.ps1 -DemoArchive $boardDdrDemo -RunName ddr_phy_reset_observation_next -Diagnostic -NoVopt -SimulationTimeoutSeconds 1200
```

### 完整上电等待对照

`build_runs/ddr_phy_reset_observation_full_r1/` 用同一测试台重新执行
200/500 us 完整等待（10 ns DFI 时钟下计数 20,000/50,000）。对加速组的
114 个输入中只改编译清单，并新增完整等待编译单元；对历史完整等待组的
115 个输入中只改测试台。两组快照的本地输入均逐项核验 SHA256，同名
完整等待入口实测拒绝覆盖。原始日志与结果保留在各快照中。

完整等待组同样记录 3 次 DQS 复位释放与 38 次训练复位释放。逐条对比
加速组，顺序、PLL 门控请求及相对 PHY/I/O 上升沿关系不变；前 3 个
释放时间相同，随后 2 个晚 `693 us`，其余 36 个晚 `1386 us`。
其中两次运行期 DQS 复位距最近 I/O 上升沿 `191.25 ns`，38 次训练
复位均与三路 I/O 上升沿同模型时间戳。该差异不是缩短启动等待造成的。

本轮 `2.512830 ms` 完成模型校准，`2.521700 ms` 通过 8 写突发 /
4 读突发及掩码写后读回检查，外部模型接口计数为 128 写 / 64 读。
编译零错误零告警；仿真零错误、8 条既有仿真器告警。存储模型 CKE
间隔告警由 4 条降到 0；`tWLS` 20 条、`tWLH` 72 条不变。
101 项静态检查本轮重跑通过。没有改 RTL、约束或厂商模型，未重新
执行 P&R、双角 STA 或板测，没有位流。仍需原厂分别确认两类端点的
适用检查条件，不能基于行为模型解除物理违例。

```powershell
.\scripts\check_ddr_reference_compile.ps1 -DemoArchive $boardDdrDemo -RunName ddr_phy_reset_observation_full_next -Diagnostic -FullResetWaits -NoVopt -SimulationTimeoutSeconds 1800
```

### 复位双边沿复验（2026-12-23）

检查控制器本地复位试验的完整负余量表时，将时钟边沿与终点
`Trans` 栏分开：两角最差训练 recovery 都是 `ddrphy_clkin` 上升到
`ioclk2` 上升，但 `DQSL_6_28/RST_TRAINING_N` 的数据是下降沿；
慢角 8 条训练 recovery 端点中 5 条取下降，快角 8 条全取下降。
最差 DQS removal 则是 `DQSL_6_224/RST_DQS` 数据上升。已导出的
PDS SDF 和本机 `bsim/V_DDC_E1.v` 对两个信号都列有双边沿 `RECREM`；
行为库 `GTP_DDC_E1.v` 不含这些 `specify` 检查。

本轮 `ddr_phy_reset_edge_observation_r1` 和
`ddr_phy_reset_edge_observation_full_r1` 分别在 114、115 个同哈希历史
输入上只加 `sim/ddr_phy_reset_edges.v` 被动监视器；两组校准、掩码写、
读回均通过，仿真各 0 错误、8 条既有仿真器告警，完整等待为 200/500 us。
两组各 80 条边沿中，逐条对照所得门控请求和前一时钟边沿间隔完全一致：

| 包装信号边沿 | 观测次数 | 门控及相对时钟 |
| --- | ---: | --- |
| `ddrphy_dqs_rst` 上升 / 下降 | 2 / 3 | 均请求门控；上升距上一 I/O 上升沿 11.25 ns；两次运行期下降距上一 I/O 上升沿 191.25 ns。 |
| `ddrphy_dqs_training_rstn` 下降 | 37 | 36 次未请求门控，与用户时钟及三路 I/O 上升同一模型时刻；另 1 次请求门控，距前一 I/O 上升沿 11.25 ns。 |
| `ddrphy_dqs_training_rstn` 上升 | 38 | 均未请求门控，与用户时钟及三路 I/O 上升同一模型时刻。 |

复现入口为 `scripts/check_ddr_phy_reset_edges.ps1`，完整等待加
`-FullResetWaits`，每次用新 `-RunName`。按仅释放沿或仅停钟处理全部
端点都缺乏依据；模型时戳不含落点布线、硅片时序和板级窗口，不修改
任何约束、PHY 或位流。

## 扩展 DDR-only：原引脚和时钟下的控制器复位对照

`ddr_diag_extended_map_r2` 的快慢角负余量明细从同哈希布线 ADF 复放。
每角 `sys_clk → ddrphy_clkin` 各 30 个 removal 失败端点：22 个来自
`u_ddrp_rstn_sync → u_ipsxb_ddrc_top/*/RS`，8 个来自 PHY 的 DQS
复位；无用户诊断端点。保留首错诊断网会重新布局，因此另用
`ddr_diag_extended_trace_map_r1` 做相同顶层的严格对照。

`-DdrControllerResetTrial` 现在可以单独用于 `DdrDiagnostic Map`，
保留默认引脚 FDC、时钟 FDC 和原始 IP。试验
`ddr_diag_extended_local_reset_map_r1` 只在独立快照的明文包装给
控制器 `.rst_n` 增加三级 `ddrphy_clkin` 同步释放；PHY 的原复位
不变。67 个厂商依赖只有该包装的派生件改变。两份 FDC 及最终 79 个
I/O 的完整属性报告逐字节相同；生成 PCF 仅时间标题不同。新增三级
在两角均报告为 `ddrphy_clkin` 负载。没有添加时序例外。

| 角 | Setup | Hold | Recovery | Removal | 最小脉宽 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 慢，对照 → 试验（ns） | 1.161 → 0.893 | 0.058 → 0.050 | -3.158 → -3.078 | -2.948 → -2.733 | 0.397 → 0.397 |
| 快，对照 → 试验（ns） | 1.834 → 1.834 | 0.011 → 0.014 | -1.102 → -1.075 | -1.813 → -1.625 | 0.568 → 0.568 |

- 慢角控制器 removal `24 → 0`、快角 `22 → 0`，新增同步链未出现
  负余量端点。两角 `sys_clk → ddrphy_clkin` 的受检复位端点
  `1458 → 88`，目的域内部 `3260 → 4633` 且仍无 recovery/removal
  失败，复位网不是被约束静默跳过。剩余 PHY removal 慢 `15 → 11`、
  快 `17 → 15`；
  对照中两角各 2 个 ISERDES reset 端点在试验中未再失败，这是本次
  布线结果，不是改变了该 PHY 复位。两角 16 个 PHY recovery 仍失败。
- 最差 recovery 两角均为 `ddrphy_dqs_training_rstn` 数据下降，
  `ddrphy_clkin → ioclk2`，落在 `DQSL_6_28/RST_TRAINING_N`；
  最差 removal 两角均为 `ddrphy_dqs_rst` 数据上升，
  `sys_clk → ddrphy_clkin`，落在 `DQSL_6_100/RST_DQS`。
- 本轮 PDS 编译、综合、映射、布线和双角分析均完成，但时序报告仍为
  `Some Constraints Violated`。8 条 PHY 写均衡 CDC 告警、32 个输入
  和 78 个输出方向缺外部时序覆盖仍在。布线后层级资源为 7565 LUT、
  4966 FF、321 个分布式 RAM LUT、0 DRM、0 APM；布线物理占用含
  常数及旁路共 8509 LUT。比对照多 3 FF。
- [完整路径与输入哈希](../build_runs/ddr_diag_extended_local_reset_compare_r1/reset_compare.json)
  使用每角每组 `-nworst 1 -max_path 128 -slack_less_than 0` 明细，
  失败数逐组与原报告核对。试验只解决可独立归因的控制器端点；
  PHY 及板级覆盖仍不放行，未生成位流或操作硬件。

## PDS 2025.2 随板原样对照（2026-12-24）

入口是随板 `2_Demo/07_ddr3_test.rar` 内层
`ipcore/ddr3_test/pnr/ddr3_test.pds`，顶层 `test_ddr`，器件 PGL50H/-6/FBG484。
`ddr_official_2025_original_r1` 保留首次打开结果：旧 `.pds` 的流程状态让
Compile 被跳过，不是 IP 编译失败。`r2` 仅在构建驱动对各阶段加
`-force_to_run`，不升级 IP。在 `fresh/` 全新编译、综合、映射、布局布线及
双角分析，未复用 `original/` 内的数据库。86 项归档设计输入均逐一验哈希；
原 RTL、FDC、RCF 和 IP 一致。原 RCF 的门控网到两个 PLL `CLKOUT0_SYN` 的
命令获接受，最终未布线网络为零。历史位流只存在于 `original/`，无新位流。

| 对照 | 慢角 setup / hold / recovery / removal / 脉宽（ns） | 快角（同序，ns） |
| --- | --- | --- |
| A：随板 PDS 2022.1 历史报告 | -0.049 / +0.172 / +4.315 / +0.573 / +0.397 | +1.834 / +0.100 / +5.770 / +0.353 / +0.568 |
| B：随板原输入，PDS 2025.2（build 211867） | +1.692 / +0.115 / +4.377 / +0.406 / +0.397 | +1.834 / +0.054 / +5.786 / +0.283 / +0.568 |
| C：自主 DDR-only，本地同步释放 | +0.893 / +0.050 / -3.078 / -2.733 / +0.397 | +1.834 / +0.014 / -1.075 / -1.625 / +0.568 |
| D：随板 RTL/IP，PDS 2025.2 扩大检查 | -0.260 / +0.021 / -3.238 / -3.615 / +0.397 | +1.834 / +0.011 / -1.180 / -2.243 / +0.568 |

- **B 证明原 HMIC_S 1.4 可以完成新版工具的实现流程，不证明时序签核。**
  `free_clk` 无活动定义，该分组被忽略；剩余五条单组约束排除了组外时钟
  的双向检查。B 的 recovery/removal 仅覆盖 `ref_clk` 和 `ddrphy_clkin`
  各自同域；时钟交互报告有 13 个相连时钟对，其中 9 个标为异步组，
  包括 C 违例对应的 `ref_clk/ddrphy_clkin → ioclk0/1/2` 等路径。
- B 有 34 个输入及 76 个输出方向缺外部延时，其中包括全部 32 个 DQ
  输入及 71 个 DDR 输出方向；I/O 特性表不提供 DQ 对 DQS 的板级窗口。
  综合 CDC 有 37 条 Critical、2 条 Warning，含与 C 相同的 8 条写均衡
  CDC；CDC 表未标例外与 STA 被分组排除是两回事。
- A/C 的 64 个有效 DDR RTL 依赖逐文件字节一致，IDF 的 259 项参数一致。
  明文 PHY 包装仅模块名不同；C 的本地同步释放仅改变控制器复位。
  三组映射 PCF 的 71 个 DDR 端口属性一致。P20 参考输入则不同：A/B
  独立例程为 LVCMOS12，而 C、官网视频例程和已实板的 TEST5 均为 LVCMOS33，
  与随板手册图 2-3 的 A3V3 有源晶振和表 2-3 的球位相符。
  A/B 只用于离线对照，不作为电气模板，不移植其分组或引脚属性。
- 布线后层级资源（LUT / FF / 分布式 RAM LUT）：A 为 8,569 / 9,421 / 70，
  B 为 9,281 / 9,706 / 76，C 为 7,565 / 4,966 / 321；均为 0 DRM / 0 APM。
  B 的物理 LUT 10,170（含常数及旁路）和层级 LUT 不可混用。

[B 输入清单](../build_runs/ddr_official_2025_original_r2/input_manifest.json)、
[最终报告](../build_runs/ddr_official_2025_original_r2/fresh/pnr/prj_tasks/pnr_1/report_timing/test_ddr.rtr)、
[构建日志](../build_runs/ddr_official_2025_original_r2/console.log)。
从 `FPGA_v1` 运行 `.\scripts\check_official_ddr_pds.ps1 -DemoArchive $boardDdrDemo -RunName <new-run>`；
`$boardDdrDemo` 指向随板原版 `07_ddr3_test.rar`。重复运行名被拒绝。

随板《7_DDR读写实验例程说明v1》§7.4.1（PDF 第 1–3 页）确认为 PDS 2022.1
另装 `ipsxb_hmic_s_v1_4.iar`，截图为 PGL50H/-6/FBG484。现有随板目录、两个相关
例程归档及 PDS 安装树未找到该安装包。默认 IP 列表不等于既有生成件的编译兼容性；
B 的实跑证明可以构建，不证明可以在本机重新生成该版本。第 8 页 UCE 示例确为
Bank3、1.5 V、`HSTL15_I`，这是例程设置的来源，不能据此认定符合 HMIC_S 的
SSTL 与 FPGA 侧 DQ/DQS 端接要求。教程原件 SHA-256 为
`FF4109F994AC6DC748AE2C7D905ED707949CDD58EE934AA36E6E9A5F0DC8D467`。

### 扩大复位检查范围（D）

相对 B 的 86 项设计输入，只改审计副本的 `pnr/ddr_test.fdc`。取消
`ref_clk` 和 `ioclk0/1/2` 四个单组，保留门控组及三个 I/O 钟两两间的原有排除。
时钟交互报告的 13 个有连接方向中，标为异步组的由 9 个降至 1 个，8 个方向恢复检查。
编译、综合、映射、布线及双角报告均完成，RCF 门控优先路由仍被接受，未布线网络为零。
两轮映射 PCF 去掉注释和空行后相同，综合 CDC 报告同哈希。原约束布线数据库的
同库扩覆盖未执行：本机 `pds_shell` 不支持所试的 `open_dw`；D 是独立重布线，
不是只重出报告或可用于烧录的 FDC。

| 两角复现的 PHY 路径 | 方向和数据边沿 | 慢角 / 快角余量（ns） |
| --- | --- | ---: |
| `ddrphy_dqs_training_rstn` 到 `i_ca_group[0]` 的 `DQSL_6_28/RST_TRAINING_N`，最差 recovery | `ddrphy_clkin → ioclk2`，下降 | -3.238 / -1.180 |
| `ddrphy_dqs_rst` 到 `i_dqs_group[0]` 的 DM 输出 `IOL_7_145/LRS`，最差 removal | `ref_clk → ddrphy_clkin`，下降 | -3.615 / -2.243 |
| 同一 DQS 复位到 `i_dqs_group[3]` 的 `DQSL_6_276/RST_DQS`，与 C 同类 | `ref_clk → ddrphy_clkin`，上升 | -2.814 / -1.702 |

- 每角 6 组 recovery、4 组 removal 失败，按时钟对合计 16 / 18 个失败端点，
  不按物理位置去重。慢角有 8 个 `ddrphy_clkin` 同域 setup 失败端点，最差
  落在 PHY 写均衡步进计数器；快角 setup 和双角 hold、最小脉宽未见负余量。
  同域 setup 变化发生在新的物理实现，不是恢复了这条路径的检查。
- 最差慢角 recovery 的数据布线为 1.900 ns；其余项不变时，即使假设这段零延时，
  仍差 1.338 ns。已证实上述跨域违例在不使用自主 RTL 时也出现；不能据此推断硅片
  必然失效，也不能给训练复位和 DQS 复位共用同一个停钟例外。
- 仍缺 34 个输入及 76 个输出方向的外部延时；37 条 Critical、2 条 Warning 的 CDC
  未消失，含与 C 相同的 8 条写均衡告警。布线后层级资源为 9,276 LUT、9,706 FF、
  76 个分布式 RAM LUT、0 DRM、0 APM。未改任何生产引脚、电气或时序约束，未生成位流。

[D 输入清单](../build_runs/ddr_official_2025_reset_scope_r1/input_manifest.json)、
[最终快慢角报告](../build_runs/ddr_official_2025_reset_scope_r1/fresh/pnr/prj_tasks/pnr_1/report_timing/test_ddr.rtr)、
[时钟交互](../build_runs/ddr_official_2025_reset_scope_r1/fresh/pnr/prj_tasks/pnr_1/report_timing/report_db/report_clock_interaction.db)。
复跑用 `-AuditDdrResetClockPairs` 和未用过的 `-RunName`。

### DDR-only 同库慢角 SDF 启动观测（2026-12-24）

[导出结果](../build_runs/ddr_diag_extended_local_reset_sdf_slow_r1/sdf_export_result.json)
来自 C 的同哈希 ADF，只运行 `gen_netlist`，未重新 P&R。用 PDS 后仿 VOP
原语及参考双 x16 模型，ModelSim 编译 0 错误、0 告警，慢角 `-sdfmax`
启动观测在 `1.050 ms` 结束、退出码 `0`。该窗口只到 PLL 锁定状态
`0001`，不含校准或读回。快角未做 SDF 仿真，原双角 STA 结论不变。

- 捕获端口分开观测：训练是 `DQSL_6_28` 的 `RST_TRAINING_N / CLKA`
  （`ioclk2`）；C 的 DQS 最差是 CA DDC `DQSL_6_100` 的 `RST / CLKB`，
  D 的 DM 最差是 `IOL_7_145` 对应序列器的 `RST / RCLK`。后两者取
  PLL0 四分频的区域时钟，不是直接的 I/O 时钟。SDF 实际运行只用 C 的网表。
- [启动日志](../build_runs/ddr_diag_extended_local_reset_sdf_slow_r1/modelsim_startup_r1/sim/modelsim/startup.log)
  观测到普通 DQS 复位的首次下降，此后 CA DDC、DM 序列器端口分别在
  `5.157866 us`、`5.154097 us` 后出现第一个有效时钟上升沿。只覆盖
  第一次启动，未捕捉窗口内 `RST_TRAINING_N` 的有效双值变化或后续训练复钟，
  不以此推断两个复位弧、两种数据边沿或后续复位均可豁免。
- 仿真摘要 0 错误、3 条告警。另用 `+ntc_warn` 在独立目录只复核注释，
  [明细](../build_runs/ddr_diag_extended_local_reset_sdf_slow_r1/modelsim_ntc_details_r1/annotator.log)
  中 320 个归零的负检查限值均来自 `V_ISERDES`，不在上述三个探测实例；
  另有 `V_FFASYN` 的负限值模型告警。未关闭检查，不把仿真正常退出当成
  全 PHY 的时序通过。仍保留 STA、写均衡 CDC 和外部时序阻断。

### 区分硬核复位检查与行为模型路径

- `ipsxb_ddrphy_slice_top_v1_4.v` 的 CA 实例仍接 `RST_TRAINING_N`，但读数据/FIFO 与
  `GATE_OUT` 没有使用；行为库 `GTP_DDC_E1` 的训练复位不进入 CA 所用的 WCLK/RCLK
  模型方程。相反，PDS 2025.2 `V_DDC_E1` 与既有快慢角 SDF 确实给 CA、DQS 实例
  生成为 CLKA/CLKB 正沿参考的无条件双沿 `RECREM`。须由厂商确认 CA 硬宏的
  检查适用条件，不能由行为模型删弧；DQS 组也不能类推。
- DM 最差 `IOL_7_145/LRS` 是输出序列器 `V_OSERDES`（`OMSER8`, `LRS_EN=TRUE`）
  的复位，不是外部 DM 相对 DQS 的采样约束。既有快慢角 SDF 对 RCLK、OCLK、SERCLK
  都有复位两沿的 `RECREM`；启动观测只到区域时钟首次复钟，不能替代其它时钟、
  边沿或训练期间的检查。普通 DQS 与训练复位仍分别保留阻断。
- 8 条写均衡 CDC 是各 byte lane 两条列报的反馈 DQ 路径，分别进入各 lane 的
  `data_slice_wrlvl/wrlvl_dq_r[0]/D`。既有回标网表显示该 lane 的八位还参与内部归约，
  有 `dq_vld` 和 `wrlvl_dqs_en` 条件。内存模型的 WRITE LEVELING 用 DQS 采 CK 并
  驱动反馈 DQ，不等于实物反馈窗口；模型的 `tWLS/tWLH` 提醒及合成 CK 步进也不能作为豁免。
  仍缺本配置外部 DQ/DQS、DM 与 CK/CA 的有效窗口、端接和实装偏斜证据。

证据是本地生成件、工具回标库及 `ddr_diag_cdc_netlist_{slow,fast}_r1` 的既有网表/SDF。
本次未修改 DDR IP、时序例外或电气属性，未重跑 DDR 布局布线，不生成 DDR 位流。

## 决策与关闭条件

1. 保留已启用 DDR 的候选（含只做校准的候选）为上板阻断。需厂商确认
   HMIC_S `1.4` 在 PDS 2025.2 的支持状态，提供本配置的已签核 FDC/修订，
   说明复位释放与门控关系、跨时钟路径的有效检查条件及 DDR 物理时序覆盖方法。
   [实装料号与标称电压已核实](S1_ddr_hardware_fit.md)，板级预算仍需要具体速度档、
   该版 PCB 的 DDR 走线偏斜与容差，及对应电气/端接依据。
2. 有依据时一次只改一个问题，独立快照复跑 P&R；检查双角 setup、hold、
   recovery、removal、时钟脉宽、例外命中和逐接口覆盖。行为探针不改变
   已有物理违例；未执行板测，DDR 板级签核仍阻断。
3. 离线 DDR-only 诊断应复用 [已验证的读回 RTL](S3_ddr_burst.md)，不重写
   原生事务或再接一份假 PHY。先核对真实端口绑定、地址/模式来源及系统时钟域
   的诊断状态和停钟超时；板测分开记录 `PLL_LOCK`、`CALIB_DONE` 和
   `READBACK_PASS`。读回通过仅覆盖受测地址与工况，不承诺帧发布所需的写后可见性、
   所有区域访问或最坏服务时间。达到放行条件后才生成候选，硬件下载由用户确认。
