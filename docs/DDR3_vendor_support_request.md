# MES50HP DDR3 时序与 HMIC_S 接口技术咨询

紫光同创和 MES50HP 板卡技术支持您好：

我们正在复核 MES50HP 原生 720p 摄像头工程的 DDR3 接口，先以独立 DDR3 诊断为目标。随板例程中的同配置 IP 可以在 PDS 2025.2 完成实现，但恢复部分检查覆盖后出现 PHY 复位违例。希望确认以下路径的有效检查条件及用户口契约，并取得与实际板版对应的签核资料。以下数据来自离线实现或模型，不是本候选的实板验证结果。

## 器件与复现环境

| 项目 | 配置 |
| --- | --- |
| 板卡、器件 | 已确认核心板 MES50HP V1；FPGA PGL50H / FBG484 / -6；U11/U12 均为芯存 `XCCC256M16EP-EKNAY`，附加顶标 `2413-Z28` |
| DDR IP | Logos HMIC_S `022003` v1.4，由 PDS 2022.1 build `99559` 生成，x32 DQ、800 Mb/s，行/列/Bank 地址 15/10/3 位，IDF 预置 `MT41K256M16xx-15E` |
| 时钟 | 视频及自主 DDR-only 使用 50 MHz 参考；标称 DDR CK 400 MHz、用户时钟 100 MHz |
| 复现工具 | PDS 2025.2 build `211867`；原生成 IP 未升级，受保护 PHY 文件未改 |
| 随板对照 | `07_ddr3_test.rar` 与 `HDMI_DDR3_OV5640_test` 的 259 项 DDR IP 配置参数与自主用件一致；随板教程说明 2022.1 安装 `ipsxb_hmic_s_v1_4.iar`，但本机 2025.2 的 PGL50H IP 目录索引只列 `1.3`、`1.3a` |

## 复现结果

余量单位为 ns，表内顺序为慢角 / 快角。不同构建保留各自检查覆盖，不以数值差异判断哪一实现已经安全。

| 快照 | Recovery | Removal | 检查与差异 |
| --- | ---: | ---: | --- |
| 视频仅替换 DVP 拼接 `cam0_official_dvp_only_r1` | -5.933 / -3.940 | -4.863 / -3.002 | 保留随板 DDR；最差 Recovery 为普通 DQS 复位到 lane 1 的 DQS DDC，最差 Removal 为普通 DQS 复位到 lane 1 的 DQ ISERDES |
| 视频扫描 CDC 基线 `cam0_official_scan_cdc_r1` | -6.350 / -4.237 | -4.797 / -2.954 | 未改 DDR IP；最差 Recovery 改在 lane 2 DQS DDC，最差 Removal 改在 DLL 复位同步器首级，详见下表。该视频全链仍有其他 CDC 和快角 DDR 控制器 Hold 违例 |
| 视频参考复位对照 `cam0_official_ddr_ref_por_r1` | -5.755 / -3.705 | -4.835 / -2.987 | 参考域上电复位取代 HDMI 配置域解码，`cfg_clk` 至 `sys_clk` 每角 2 个 Recovery 失败端点消失；没有改变 PHY 或内部控制器复位，DDR 同域 Hold 变差 |
| 扩展 DDR-only `ddr_diag_extended_local_reset_map_r1` | -3.078 / -1.075 | -2.733 / -1.625 | 只在明文包装增加控制器三级同步释放；对照的慢/快角控制器 Removal 失败端点 `24/22` 变为 `0/0`，PHY Recovery 失败仍为 `16/16`，PHY Removal 失败仍为 `11/15` |
| 随板 DDR-only 原输入、新编译 `ddr_official_2025_original_r2` | +4.377 / +5.786 | +0.406 / +0.283 | 保留原 FDC/RCF/RTL/IP；原异步分组排除了多组内部检查，Recovery/Removal 只覆盖参考钟和用户钟各自同域 |
| 随板原 RTL/IP、扩大覆盖 `ddr_official_2025_reset_scope_r1` | -3.238 / -1.180 | -3.615 / -2.243 | 在独立副本仅调整审计 FDC，恢复 8 个相连时钟方向的检查后重新实现；复现训练和普通 DQS 复位、DM 序列器违例，无新位流 |

扫描基线中 `sys_clk` 至 `ddrphy_clkin` Removal 该组每角 1,768 个受检端点、1,172 个失败。默认明细只列部分端点，不把整个组归为同一种复位。DDR-only 的 Setup/Hold/最小脉宽仍为正，不能替代 PHY 复位和板外时序检查。

## 请紫光同创确认

请确认本器件、IP 和工具组合的支持状态。可否提供适用的生成 IP 安装包/修订及版本号，或经验证的参考工程、FDC/RCF 和时序检查说明？如推荐另一版本，请注明适用器件、速率、封装、工具 build、移植条件及与 v1.4 在复位、训练和原生口语义上的差异。
请同时确认 DS02001 V3.0 §1.3.5 通用软控制器的 16 bit 表述与 UG022003 V1.6
表 2-1/2-2 的器件和 32 bit 配置说明分别适用于哪些组合，尤其是本板所用的
PGL50H/FBG484/-6、50 MHz 参考、单 Rank x32、800 Mb/s。

| 问题 | 签核所需的依据 |
| --- | --- |
| **训练复位 `RST_TRAINING_N`** | 扫描版 `ddrphy_dqs_training_rstn` 至 `i_ca_group[0]/u_ddc_ca/RST_TRAINING_N`，`ddrphy_clkin` 至 `ioclk2`，Recovery `-3.170/-1.110 ns`，DDR-only 同类路径为 `-3.078/-1.075 ns`。请分 CA DDC 与 DQS DDC 说明数据上升/下降沿、`CLKA/CLKB` 有效检查条件，在训练、重训练和复钟时是否有明确的时钟静止窗口。行为库的 CA 路径与快慢角 SDF 的双沿 `RECREM` 不同，请明确硬宏适用的检查或工具勘误。 |
| **普通 DQS 复位 `RST_DQS`** | 扫描版 `ddrphy_dqs_rst` 至 lane 2 `u_ddc_dqs/RST`（物理 `RST_DQS`），`sys_clk` 至 `ioclk1`，Recovery `-6.350/-4.237 ns`；DDR-only 最差 Removal 落在 CA DDC `DQSL_6_100/RST_DQS`，`sys_clk` 至 `ddrphy_clkin`，`-2.733/-1.625 ns`。请分 DDC 的各捕获时钟和 DQ ISERDES 的复位端点给出复位极性、两沿检查、停钟/重启顺序以及释放保护要求。不沿用训练复位的假设。 |
| **DM 输出序列器** | 随板扩大覆盖对照中 `ddrphy_dqs_rst` 至 DM 输出 `IOL_7_145/LRS`，`ref_clk` 至 `ddrphy_clkin`，Removal `-3.615/-2.243 ns`。请说明 `V_OSERDES` 的 `RCLK/OCLK/SERCLK` 各与复位两沿的关系、哪条门控实际覆盖这些时钟，以及 DM 何时重新有效。这是硬核序列器复位检查，与板外 DM 相对 DQS 的写时序不同。 |
| **DLL 与复钟** | 扫描版最差 Removal 为 `ddrphy_dll_rst_rg` 至 `u_dll_rst_sync/sig_async_r1[0]/RS`，`sys_clk` 至 `ddrphy_clkin`，`-4.797/-2.954 ns`，同组另列 `sig_async_r2[0]/RS`。请说明 DLL 复位、锁定及 PLL/区域与 I/O 时钟复钟的先后、所需稳定周期、允许的运行方式，以及原随板 RCF 的门控优先路由是否仍适用于此组合。 |
| **写均衡反馈 CDC** | 4 个 byte lane 共 8 条 `CDC-1 Critical`，`mem_dq[0,4,8,12,16,20,24,28]` 至各 lane 的 `data_slice_wrlvl/wrlvl_dq_r[0]/D`。请提供有效采样时钟/窗口、`dq_vld` 与 `wrlvl_dqs_en` 条件下的同步/稳定保证、逐 lane 验证方法，或准确命中该端点的官方约束和适用前提。 |
| **控制器 MCDQ 同域 Hold** | `dcd_wr_addr[10]/Q → mem_15/WD`、`dcd_wr_addr[27]/Q → mem_32/WD`（A 路分布式 FIFO），同 `ddrphy_clkin` 上升沿，快角分别 `-0.018/-0.009 ns`。其他跨域负 Hold 已触发 `Route-2015`，调整目标余量未改变明细。请提供本版本支持的布线路径修复方法、适用补丁或可复现参考，要求保留真实同域 setup/hold 和时钟不确定度。 |
| **外部 DDR 时序** | 扫描版无外部延时的方向为 43 输入、113 输出；DDR-only 为 32 输入、78 输出，其中均含 32 个 DQ 输入和 71 个 DDR 输出方向。请提供基于实际器件速度档和 PCB 延迟的约束或计算方法，分别覆盖读取 DQ/DQS、写 DQ/DM 相对 DQS、CK 相对命令/地址/控制信号的 min/max、双边沿和相关不确定性，并标明训练覆盖范围。 |

DDR-only 的慢角同库 SDF 观测只到第一次启动和 PLL 锁定；普通 DQS 首次下降后，所观测 CA DDC 和 DM 序列器的第一个有效时钟边沿相隔约 5.158 和 5.154 us。未覆盖训练复位有效切换或后续复钟。行为模型中多次训练复位变化没有门控请求，因此请按各物理端点及每种阶段说明，而不是统一排除路径。如确有例外，请给出精确对象、边沿、模式、时钟前提及双角报告中应命中的端点和保留检查。

**同库复核补充：** 当前独立 DDR-only 的 DM `IOL_7_145/LRS` 最差 Removal 为
`+0.277/+0.362 ns`，其 DLL `u_dll_rst_sync` 首级为 `+0.033/+0.313 ns`；
上表的负值分别来自其他实现，不是本候选违例。当前生成件的独立 `u_dll_freeze_sync`
因 `ddrphy_dll_rst_n` 无驱动，被绑零优化，回标 DLL `PWD=0`；请确认该版本是否设计为
不启用冻结，以及与实际驱动 `RST` 的同步链的边界。另请说明 v1.4 x32、50 MHz 输入
选择 600 或约 667 Mb/s 时实际生成的 PLL/复钟关系和可用的原厂工具及 IAR；
我们不会用降频假设代替同沿 Removal 检查。路径分项见[专项复报](S1_ddr_phy_edge_budget.md)。

## 请板卡厂家确认

1. 已确认 U11/U12 实装料号，不再需要辨认顶标。请提供与 `XCCC256M16EP-EKNAY` 对应的规格书、适用速度档及 1.5 V / 400 MHz CK 下的有效 CL/CWL/AL、刷新、读写窗口与训练条件，或确认板厂量产验证使用的等效参数。公开目录只覆盖标称电压和容量，细节见[实装适配核查](S1_ddr_hardware_fit.md)。
2. 请核对手册表 2-4 的 `A15=R7`：当前 15 行位配置只使用 `A[14:0]`，请说明该板版 R7 实际连接、各料号所需地址线及未驱动时的电气要求。
3. 请提供 Bank 3 的实际 VDDQ/VREF/VTT、差分 CK/DQS 与单端信号的要求、板端端接拓扑及阻值、DRAM ODT 配置和 FPGA 侧所需端接。手册写 1.5 V SSTL，现有随板实现的最终报告为 `HSTL15_I`/`HSTL15D_I` 且 DQ/DQS 的片内端接为 `OFF`。请确认这一差异是已验证的板卡配置、版本差异，还是需整改。
4. 请提供该板版的 DDR 逐网飞行时间/容差或可用于约束的等效数据：每个 byte lane 的 DQ、DM、DQS 相对偏斜，CK 与 CA/控制相对偏斜，差分对内偏斜，以及数据是否已计入 FPGA/DRAM 封装。手册所述等长和阻抗指标不能替代逐组延迟数据。

## 请确认 HMIC 原生口的排空、可见性与复位契约

v1.4 包装的用户口使用 256 位数据、32 位字节掩码，未暴露 `WVALID`、`BVALID` 或 `RREADY`。以下是同配置的模型观察，不能当作真实器件保证：

- 保留 200/500 us 上电等待的厂商模型，两组均完成校准、160 个写突发、160 个读突发及掩码校验，157,323 条有序检查点一致；每组仍有写均衡 `tWLS` 20 条、`tWLH` 72 条提醒。
- 紧邻读回覆盖同址、跨行和跨 Bank 三种顺序，合计 9 个写突发、9 个读突发。三例 AR 受理时仅发出尾突发 16 条 CK 写命令中的 15 条，最后 CK 写命令在 AR 后 3 ns，尾区最后 DQS 写数据在 AR 后 35.550 ns。比对通过不表示用户口完成或 AR 受理时已排空。
- 在途拉低 HMIC `resetn` 的探针出现存储模型时序错误。一次新读回匹配但伴随 `tIPW` 和 DQS 采样沿错误；另一轮记录 `tDQSH/tDSH` 后在重校期间到限，未取得读回通过。不据此宣称硬件会清旧事务，也不把 `init_done` 当作清空确认。

1. 用户端看到 AW、写末拍或写命令完成时，控制器承诺的是数据已收、已发往 PHY，还是对后续读可见？同地址 RAW 与跨行、跨 Bank、不同 ID 的排序规则相同吗？是否存在缓存转发，或刷新和并发读写下的顺序差异？
2. 有无官方支持的 drain/idle/commit 确认接口、寄存器或操作序列？若用读回作为屏障，请明确哪些地址/返回事件可证明所有相关写已排空并对后续读可见，以及如何对坏帧或取消帧安全回收地址。只校验最后一块或采用固定等待是否有文档保证？
3. 运行中丢失 PLL/就绪、停钟、请求超时和计划热复位时，分别允许何种故障隔离、停止接单、在途排空、复位及重校顺序？哪些动作可保证不再返回旧 `RVALID`/ID 或接收旧写数据？是否支持在 AW/AR 已受理、仍有尾拍时复位，何时可复用原生 ID 和帧地址？

期望收到可复现的、与上述版本匹配的答复：具体文档号/修订、生成参数、支持边界、示例时钟和复位时序、逐条约束及双角参考报告。我们将按单变量复核，不以模型 PASS 或宽范围异步分组替代物理签核。谢谢。

## 本地复现索引

- [视频布线报告与对照表](CAM0_official_720p_timing.md)；[扫描基线最终报告](../build_runs/cam0_official_scan_cdc_r1/prj_tasks/pnr_1/report_timing/hdmi_ddr_ov5640_top.rtr)。
- [DDR-only 及随板原样、扩大覆盖、SDF 对照](S1_ddr_phy_audit.md)；[DDR-only 输入及完整复位路径](../build_runs/ddr_diag_extended_local_reset_compare_r1/reset_compare.json)。
- [完整厂商模型对照](../build_runs/ddr_diag_extended_local_reset_phy_replay_r3/model_comparison.json)；[紧邻读回与热复位探针、原始日志索引](S1_ddr_diagnostic.md#原生口紧邻读回与复位边界2026-12-24)。

本索引仅供本地定位。向厂家发送工单时可仅附获准分享的时钟及路径报告节选、器件/IP 配置信息和板版信息。
