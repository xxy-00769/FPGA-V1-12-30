# MES50HP V1 实装 DDR3 适配核查

日期：2026-12-25。结论：**型号、标称工作电压和容量已对齐；颗粒时序与板级物理签核仍开放。**
现阶段保留原 HMIC 配置，不改 IP 预设、板级引脚、电气或时序例外。

## 证据分层

| 类型 | 已确认或可追溯的信息 |
| --- | --- |
| 实物，由用户确认 | 核心板 `MES50HP V1`；FPGA `PGL50H / FBG484 / -6`；`U11`、`U12` 均为 `XCCC256M16EP-EKNAY`，附加顶标均为 `2413-Z28`。不解读附加顶标，也不从丝印推定速度档。 |
| 随板手册 | `3_Hardware/MES50HP开发板硬件使用手册_1V1.pdf` 的 §2.2.3、图 2-5/2-6、表 2-4（PDF 第 10–11 页起）。列出此选配料号、Bank 3 双 x16 共 x32、板级 400 MHz CK / 800 Mb/s 设计值。DDR-VDDQ 标称 1.5 V，VREF/VTT 设计为 VDDQ 的一半；列出 ZQ 240 Ω、阻抗和等长原则。不是本板的电压、端接或逐线偏斜实测。原件 SHA-256 `61A854D97606010C47971D99F7E84E410563CABECFFC492FEB4F98E851098F71`。 |
| 芯存官方目录 | [产品中心的同料号条目](https://szxincun.com/products?category=dram&type=DDR3&q=XCCC256M16EP-EKNAY)，公开页面 `data-products` 中 `id=dram-41`：`DDR3`、`4Gb(512MB)`、`1.35V/1.5V`、`FBGA96`、`0℃~95℃`。给出了**颗粒标称 1.5 V 支持**，未给电压容差、温度定义、速度档、时序参数或规格书下载。 |
| 外部交叉核对 | [Rockchip DDR SDRAM Support List v2.61](https://lo01.g77k.com/aeb/docs/en/Common/AVL/Rockchip_Support_List_DDR_Ver2.61.pdf#page=17) 第 17 页将该完整型号列为 `DDR3L / 4 Gbit / 256M×16 / 96 ball`。这是其他主控的器件支持表，不证明当前 HMIC/PGL50H 的速率与时序。 |
| 计算及工程目标 | 两颗 256M×16 并联数据总线为 8 Gibit、1 GiB、x32；这是按装配和器件组织计算。当前配置目标 CK = 400 MHz、800 Mb/s **每数据引脚**，`tCK` = 2.5 ns。没有实测或该料号在这组模式和温度条件下的原厂时序保证。 |

目录条目从公开站点读取，只查询完整料号，未发出任何工程内容。可复核该页面的
`data-products` 属性：HTML 解码后按 JSON 精确筛选 `model == XCCC256M16EP-EKNAY`。
同料号公开目录、板厂手册和支持表均未取得完整芯存规格书；其他料号的规格书、
代理商替代关系及美光模型不得填补以下未知项。

## 实装与配置对照

依据 [`DDR3_50H.idf`](../vendor/DDR3_50H/DDR3_50H.idf) 和
[`DDR3_50H.v`](../vendor/DDR3_50H/DDR3_50H.v#L105)。当前为 Logos `HMIC_S`
`022003` v1.4，PDS 2022.1 build 99559 生成、PDS 2025.2 build 211867 实现，
GUI 器件预设 `MT41K256M16xx-15E` **不是 BOM**。表中的控制器值来自实际送入
`u_ipsxb_ddrc_top` 的生成常量，按 CK = 2.5 ns 换算；不是 GUI 的原始 ns 输入、
不是 100 MHz 用户时钟的周期数，也不是厂商 DRAM 模型的门槛。

| 参数名称 | 实装器件要求 | 当前 IP 配置 | 是否兼容 | 证据来源 | 是否需要修改 |
| --- | --- | --- | --- | --- | --- |
| 类型 / 电压 | DDR3L，目录标称支持 1.35 V / 1.5 V；容差未取得 | DDR3 模式；板文件标称 1.5 V | 标称支持；不等于 I/O 或端接签核 | 芯存目录、Rockchip 表、手册 §2.2.3、包装 `MEM_TYPE` | 不改电压或 I/O |
| 容量 / 数据位宽 | 每颗 4 Gibit、256M×16；两颗共 1 GiB / x32 | x32、一组几何 `15/10/3` | 总容量及位宽匹配 | 芯存目录、Rockchip 表、手册图 2-5、包装参数 | 无 |
| Bank / 行 / 列 | 具体 8 Bank 与地址位分配仍待料号级规格确认 | 8 Bank；行 15 位、列 10 位、Bank 3 位；`BANK + ROW + COLUMN` | 总容量吻合不证明位图正确 | 包装 `.ADDR_MAPPING_SEL(1)`；手册另列 `A15=R7` | 无已证冲突；待确认 R7 实接与未驱动要求 |
| CK / 800 Mb/s / `tCK` | 板厂列本料为 400 MHz 方案；该后缀在目标电压的 `tCK` min/max 和允许模式未知 | 400 MHz CK、800 Mb/s、2.5 ns，DFI/用户时钟 100 MHz | 板设计一致，器件时序未签核 | 手册 §2.2.3；IDF、包装 PLL/DFI 参数 | 保持，待规格 |
| CL / CWL / AL / BL | 400 MHz、1.5 V 时允许组合未知 | CL6、CWL5、AL=CL−2（4 CK）、固定 BL8；初始 MR0=`0x1520`、MR1=`0x0014`、MR2/MR3=`0x0000` | 未知 | 包装 MR 和 INIT 字段；历史美光模型初始化日志 | 保持，待规格 |
| `tRCD / tRP / tRAS / tRC` | 各最小值未知 | 6/6/15/20 CK = 15/15/37.5/50 ns | 未知 | 包装控制器常量 | 保持，待规格 |
| `tRFC / tREFI` | 密度、温度、刷新模式对应的界限未知 | 120/3120 CK = 300 ns / 7.8 µs | 未知，尤其高温刷新 | 包装控制器常量；目录温度不是刷新表 | 保持，待规格 |
| `tFAW / tRRD` | 对应 x16 与工作温度的最小值未知 | 18/4 CK = 45/10 ns | 未知 | 包装控制器常量 | 保持，待规格 |
| `tWR / tWTR / tRTP` | 各最小值和模式要求未知 | 6/4/4 CK = 15/10/10 ns | 未知 | 包装控制器常量、MR0 | 保持，待规格 |
| `tDQSQ / tDQSCK`、读写窗口 | 精确料号的 min/max、DQ/DM 建立保持、抖动/降额未知 | 无适用实装的外部 min/max 约束；训练和美光模型不可代用 | 未签核 | 双角覆盖报告；原厂规格及 PCB 偏斜待取 | 仅按实据补约束 |
| ZQ、ODT、驱动 | 板手册 ZQ 240 Ω；该料号的 ZQ 时序、允许 `RTT`、驱动、周期校准要求未知 | 美光模型观测初始 ZQCL；初始 `RTT_NOM` 60 Ω、`RTT_WR` 关闭、颗粒驱动 40 Ω。周期 ZQCS 未证明。 | 模型能启动，不证明实际端接 | 包装 MR1/MR2、模型日志、板手册 | 不改端接及 MR，待确认 |
| 初始化 / 复位 / 写均衡 | 1.5 V 实装的上电、RESET/CKE、DLL、写均衡反馈窗口未知 | 非加速路径 200/500 µs；PHY 参数 `TMRD/TMOD/TZQINIT/TXPR/TRP/TRFC/TRCD = 1/3/128/31/2/30/2`（100 MHz 参数域）。已有美光模型完整校准，不等于物理通过。 | 未知，且独立 PHY 检查失败 | 包装 PHY 例化；[完整模型验证](S1_ddr_diagnostic.md#扩展诊断2026-12-23) | 不改 IP，待规格与 PHY 依据 |

模型中 `den4096Mb/sg25E/x16` 的 `tRFC=260 ns`、`tDQSQ=200 ps`、
`tDQSCK=400 ps` 只属此模型；不要拿来代替实装颗粒，也不要把这些数写进 FDC。
训练期间 PHY 会暂时写模式寄存器，表中的 MR 是初始化设置，不是终始固定线上状态。

## 物理余量及责任

以下为既有 [DDR-only 双角 STA](../build_runs/ddr_diag_extended_local_reset_map_r1/local_reset_comparison_audit.json)
及[逐路径对照](../build_runs/ddr_diag_extended_local_reset_compare_r1/reset_compare.json)，不是本次重新实现。
表内格式为 `余量 ns / 失败端点`；本次未改 DDR RTL、IP、约束或电气，无新 DDR 余量。
复核 DDR-only 布线快照清单中的板级壳、探针、原生突发器、原版 IP 明文包装及 IDF、
两份 FDC 共 7 项源文件哈希均仍一致；派生控制器同步释放包装保留在原试验快照。

| 检查 | 慢角 | 快角 |
| --- | ---: | ---: |
| Setup | +0.893 / 0 | +1.834 / 0 |
| Hold | +0.050 / 0 | +0.014 / 0 |
| PHY Recovery | -3.078 / 16 | -1.075 / 16 |
| PHY Removal | -2.733 / 11 | -1.625 / 15 |
| 最小脉宽 | +0.397 / 0 | +0.568 / 0 |

- **颗粒规格**是上表适配输入，不是内部 `RST_TRAINING_N` 或 `RST_DQS` 的检查条件。
  同配置随板原 RTL/IP 在扩大覆盖后同样失败；料号认定不改变 STA 网表或时钟。
- **控制器**：已跑的三级同步释放对照使控制器 Removal 慢/快 `24/22 → 0/0`，
  不消除 PHY 端点。DDR-only 当前无同域 Hold 失败；官网派生写行视频候选另有
  快角 `-0.008 ns / 12` 个同域端点（MCDQ/预取）。不是同一个数据库，不能混报。
- **PHY**：Recovery 最差为 `ddrphy_clkin → ioclk2` 到 CA DDC 的 `RST_TRAINING_N`；
  Removal 最差为 `sys_clk → ddrphy_clkin` 到 CA DDC 的 `RST_DQS`。训练复位、普通
  DQS 复位、DM 序列器 `LRS` 和 DLL 同步器 `RS` 有不同捕获对象和复钟条件。启动 SDF
  只观测普通复位首次边沿，不能给训练、DM 其他时钟或后续复钟统一豁免。
  4 个 byte lane 仍有共 8 条写均衡反馈 CDC 告警，需要实际稳定/采样窗口依据。
- **PCB**：最终 I/O 报告为 `HSTL15_I/HSTL15D_I` 且 DQ/DQS 片内端接关闭，而
  HMIC 指南 §2.8.3 写 SSTL15 及 DQ/DQS 端接。芯片标称 1.5 V 不证明它们等价。
  缺 32 输入、78 输出方向的端口时序覆盖（其中 71 DDR 输出方向），不能将手册等长
  原则或训练通过当成 DQ/DQS、DQ/DM、CK/CA 的板级 min/max。

## 决策与下一次上板

1. 保留 IP；优先补**芯存该完整料号**的初始模式、速度档、刷新及 I/O 规格，
   并取得**该 V1 板**的 VDDQ/VREF/VTT、端接与逐组相对延时。仅发现明确不匹配
   时才做独立单变量修改。
2. 并行取得匹配 `PGL50H/-6/FBG484 + HMIC_S 1.4 + PDS 2025.2` 的 PHY
   修订、复位/复钟覆盖和写均衡依据，然后重新执行适用的双角检查。现有证据不支持
   改受保护 IP、跨域全局分组、虚假延时或盲布线。
3. DDR-only 可独立放行，不等视频：已有跨行/Bank 八地址区、多图案、掩码、
   连续读回、首错锁存和 LED 编码，缺候选自身的物理、CDC 和板级门槛。
   [历史模型](../build_runs/ddr_diag_extended_local_reset_phy_replay_r3/model_comparison.json)
   完成 160 写/160 读，但有训练提示且不是实装。当前无新位流，不要求用户再拍照、测量或下载。
4. 之后先 DDR-only 临时 JTAG，校准和连续读回实测通过后再做原生 720p DDR 测试图、
   CAM0；真实视频仍须匹配帧级写后可读及排空证明，不能用最后一拍或一次读回代替。
