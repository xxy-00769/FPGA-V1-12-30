# S2.2a SCCB 事务层实现与验证

日期：2026-12-20。本步只完成摄像头初始化所需的公共总线事务层，
不宣称已完成传感器初始化、ID 判定或两路真实摄像头调通。
所有新增和修改均在 `FPGA_v1`；旧工程只读，保留用户已有修改。
未提交、推送、生成 bitstream、烧录或操作硬件、ARM。

本文件保留 S2.2a 时点的结果，后续 ID、配置表和回读逻辑进展见
[S2.2b 初始化记录](S2_init.md)。SCCB 主机本身未在 S2.2b 修改。

## 1. 检查与复用

旧工程的 `rtl/capture/cam_sccb_read16.v` 和 `cam_sccb_write16.v`
已有开漏、应答采样、SCL/SDA 同步和等待超时，适合作为协议状态机参考。
旧初始化模块通过上层状态机协调 ID 读取器、配置写入器和回读器三个
物理总线驱动源。本步先统一为一个读写事务模块；未来每路相机独立实例化，
不让两路摄像头共享状态，也不让多个主机共同驱动同一组引脚。

| 项目 | 决策 |
| --- | --- |
| 16 位寄存器地址，高字节先发 | 复用 |
| 写：设备地址+W、寄存器高/低字节、数据 | 复用 |
| 读：设备地址+W、寄存器高/低字节、重复 START、设备地址+R、数据、主机 NACK | 复用旧 reader 事务结构；真实传感器兼容性仍待板测 |
| 开漏输出、物理引脚反馈同步、等待 SCL 释放 | 复用机制，补 PDS 同步属性 |
| 两套重复读写代码 | 合并为单一 `camera_sccb_master` |
| 原固定 16 位分频与超时计数器 | 按参数计算位宽，仿真检查支持的参数范围 |
| 原同步器复位预设总线为高 | 改为先等待真实高电平，避免上电立即请求时假定总线空闲 |
| STOP 后未核实 SDA 真正释放 | 增加空闲确认；即使四个 ACK 都收到，SDA 卡低仍报超时 |
| CAM1_HALF_RATE、旋转、寄存器表、上电等待 | 不属于事务层，本步不引入 |
| 旧配置层/采集器/板级顶层 | 本步不迁入、不连接、不改引脚 |

只读参考时的 SHA-256：

```text
cam_sccb_read16.v
AFB2FFACC312A83DFD22788544D580C5FFADE13642FEB68F31C8F0FD3C9182DD
cam_sccb_write16.v
722A2B6819A578CBB22D7AE038FB575DC3E698C92B324C0DC07221F548CCFBB2
```

新模块已经独立存放，不在构建或仿真时读取旧工程。
本轮仿真/Map 对应的 `camera_sccb_master.v` SHA-256：

```text
BE3BA2923BB1AA61656F0D79CD5D1891F1CE27D490286DEED8AB5BC876911D87
```

## 2. 事务接口

文件：`rtl/capture/camera_sccb_master.v`。
所有请求与结果均属于 `clk` 域；物理 SCL/SDA 经各自两级同步后读取。
`reset_n` 异步置低，集成时须由该时钟域同步释放，不可直接跨域接命令总线。

| 信号 | 约定 |
| --- | --- |
| `request`、`ready` | 在时钟上升沿同时为 1 时接受一条请求，锁存所有字段 |
| `read_not_write` | 1=读，0=写 |
| `device_address` | 7 位地址，不是含 R/W 位的总线地址字节；例如 3c 对应 78/79 |
| `register_address`、`write_data` | 16 位寄存器地址、8 位写入数据；接受后允许上游改变 |
| `busy` | 当前事务处理中，`ready=!busy`；忙时的单周期请求丢弃，不排队 |
| `done` | 成功或失败完成时的单周期事件；复位取消不产生完成事件 |
| `nack_mask` | bit0=设备+W、bit1=寄存器高字节、bit2=低字节、bit3=写数据或设备+R |
| `bus_timeout` | 等待总线空闲、SCL 释放或 STOP 后 SDA 释放超时 |
| `read_data` | 仅在读请求的 `done && !bus_timeout && nack_mask==0` 时有效 |
| `scl`、`sda` | 只驱动 0 或高阻；外部上拉是集成前提，不在 RTL 内驱动高电平 |

`nack_mask` 初始为 f，每个实际发送字节的 ACK 覆盖对应位：
0 表示收到 ACK，1 也可能表示该字节尚未尝试发送，不能把所有 1 都解释为
物理设备已拒绝该字节。遇首个 NACK 即发 STOP，中止后续字节。
读数据后的主机 NACK 是正常终止，不计入此掩码。

写、读的**成功条件均为 `done && !bus_timeout && nack_mask==0`**，
不能只看 `done` 或只看掩码。超时后释放两个输出；不自动发九拍总线恢复、
不自动重试、不代替传感器硬件复位。失败后允许新请求重新等待空闲。
结果寄存器保留到下次请求或复位，但读数据可在事务内部逐位更新，禁止提前使用。
若上游始终保持 `request=1`，下次 `ready=1` 时会接受下一条请求；
需要单次动作的控制器应在一次握手后撤销请求。

默认参数为 50MHz 逻辑时钟、100kHz SCCB 上限、400 个等待 tick。
`DIV=floor(CLOCK_HZ/(4*SCCB_HZ))`，要求 `DIV>=4`、`WAIT_TICKS>=4`，
参数必须为正且表达式落在 Verilog integer 支持范围。
SCL 同步反馈会增加相位等待，因此 `SCCB_HZ` **不是精确输出频率**。
默认 tick 为 2.5us，400 个连续等待 tick 约 1ms；
这只是总线局部等待预算，不是整个事务、采集断流或系统预警的时延指标。
本模块仅面向单主机总线，不实现多主机仲裁或模拟电气滤波。

## 3. 文件和影响

| 文件 | 修改原因和范围 |
| --- | --- |
| `rtl/capture/camera_sccb_master.v` | 独立读写主机，复用并整合旧状态机 |
| `sim/camera_sccb_tb.v` | 引脚级行为响应和自检，不访问 DUT 内部状态推动事务 |
| `project/sccb.json` | 单模块 Compile/Synthesize/Map 入口，无板级约束 |
| `scripts/build.ps1` | 增加 `-Target Sccb`，默认仍为 Baseline |
| `scripts/setup_modelsim.ps1` | 增加 `-Suite Sccb`、独立 PASS 标记和结果范围 |
| `sim/modelsim_compile.do`、`modelsim_run.do` | 增加 SCCB 源码/测试台/波形分支，不编译 DDR |
| `tests/test_sccb.py`、`tests/test_capture.py` | 检查项目隔离、模块结构和套件入口 |
| `README.md`、`PDS_ModelSim.md`、本记录 | 记录复现方式、实际结果和未完成事项 |

未修改板级顶层、默认工程源列表、厂商 IP、引脚或时钟约束。
摄像头和显示芯片仍保持复位。

## 4. 验证与结果

```powershell
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Sccb
.\FPGA_v1\scripts\build.ps1 -Target Sccb -Stage Map
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Capture
.\FPGA_v1\scripts\setup_modelsim.ps1 -Suite Baseline
python -m unittest discover -s FPGA_v1/tests -v
```

| 检查 | 结果与证据 |
| --- | --- |
| 首轮引脚级 SCCB 仿真 | PASS，`build_runs/s2_sccb_sim_r1`，0 错误、0 警告 |
| 扩展 SCCB 仿真 | PASS，`build_runs/s2_sccb_sim_r2`，五个 PASS 标记齐全，16585503ns 结束，0 错误、0 警告 |
| Compile/Synthesize/Map | PASS，`build_runs/s2_sccb_map_r1`，输入哈希前后一致 |
| DVP 采集回归 | PASS，`build_runs/s2_sccb_capture_regression_r1`，含两路不同步完整 720p 模拟源，0 错误、0 警告 |
| 基础 POR/复位/CDC/原语回归 | PASS，`build_runs/s2_sccb_baseline_regression_r1`，两个 PASS 标记及三个厂商原语实际加载，0 错误、0 警告 |
| Python 静态检查 | 19 项通过；不是 HDL 仿真 |
| 板级 CDC/电气/外部时序、布局布线和时序验收 | NOT_RUN |
| 真实传感器 ID、完整寄存器表和配置回读 | NOT_RUN，尚未接入 |
| 真实双摄、DDR、显示、GUI 波形和烧录 | NOT_RUN |

两路独立测试时钟为 1MHz、2MHz，SCCB 参数分别为 62500、100000，
分频器覆盖 4 和非二次幂 5，不作为真实板级工作频率。
行为响应器在引脚上检查地址字节、寄存器高低字节、写数据、
重复 START、主机最终 NACK 和 STOP；不是由测试台直接注入 ACK 结果。

覆盖：多种地址/00/ff/混合数据、读写各四个字节位置 NACK 后立即中止、
忙时请求不排队、接受后字段改变不影响事务、合法 SCL 延展、
空闲 SCL 卡低、空闲 SDA 卡低、传输中 SCL 卡低、
全部 ACK 后 STOP 的 SDA 卡低、复位取消及恢复、
刚释放复位即请求而总线仍卡低。
扩展轮检查每个正常/NACK 事务的 START/STOP 次数，以及 SCL 高低相位
不短于配置 quarter tick。另有两个加速计数测试分别使用
`DIV=70000`、`WAIT_TICKS=70000`，检查超过旧 16 位范围时不会提前回绕或挂死。

数字测试采用理想上拉，不覆盖真实 RC 上升沿、噪声、亚稳态概率、
实际器件应答时延或器件对重复 START 的兼容性。
测试台少量层次引用仅检查完成/复位后主机已释放输出，不驱动内部信号。

单实例默认参数 Map 为 **134 LUT、109 FF**，无 DRM/APM/PLL。
四个 SCL/SDA 同步寄存器的 `PAP_ASYNC_REG=TRUE` 在 Map 中被保留。
独立模块暴露的 53 个 IO 多为内部事务端口，不是最终板级 IO 需求。
日志中的未约束 IO/时钟告警未屏蔽；工具自动推断的 1000ns 周期
不代表 50MHz 时钟通过时序，更不构成板级时序验收或 CDC 签核。

## 5. 进度与下一增量

| 功能 | 状态 |
| --- | --- |
| 公共 DVP 接收器 | 已实现，独立仿真及 Map 通过 |
| 公共 SCCB 读写事务 | 已实现，本步独立仿真及 Map 通过 |
| 两路真实传感器通信与帧率 | 待验证，未操作硬件 |
| 配置表、双次 ID、配置回读、失败诊断、确定启动顺序 | 不满足，下一增量实现 |
| 物理 XCLK、传感器安装方向、输出颜色顺序 | 待确定，沿用旧配置作为待核实参考 |
| 控制跨域、断流看门狗、DDR 帧缓存和显示 | 不满足，后续阶段 |

下一增量 S2.2b：在本事务主机之上迁移独立寄存器表和初始化控制器，
按“启动条件就绪、重复 ID 检查、表写入及显式等待、掩码回读、配置成功”
组织流程，失败保持可定位的阶段/寄存器/原因，禁止提前发布 configured。
不默认 CAM1 半速，不冻结安装方向；继续用引脚级传感器模型检查正常和异常路径，
先保持与板级顶层隔离，不同时引入 DDR 或显示。
