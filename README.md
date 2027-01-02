# 前后双摄辅助驾驶预警系统 — FPGA 视觉主干工程（FPGA_v1）

基于紫光同创 **MES50HP V1（PGL50H-6FBG484）** 开发板实现的**前后双路 OV5640 采集 + DDR3 6-Slot 三缓冲帧存储 + 1920×1080@60Hz HDMI 输出 + 实时显示侧硬件 ISP（灰度/高斯/Sobel/边缘增强/对比分屏）+ 画面内 ADAS 视觉预警叠加（FCW/BSW/RCW）+ 4 按键/8 LED 交互 + 硬件状态与三口径实时帧率仪表盘（OSD）**完整 FPGA 视觉主干工程。

截至 **2027-01-02**，**阶段一（纯 FPGA 视觉主干与本地交互闭环：Step 1 ～ Step 5）已全部收官**，通过 **ModelSim 全量回归仿真、PDS 2025.2 全时钟域双工艺角静态时序签核（`All Constraints Met`）及真机 38 分 44 秒连续零丢帧烤机验收**，现已具备切换 **阶段二（Orange Pi 5 ARM AI 联调）** 的稳定硬件基线。

---

## 一、真机板测验收结果（2027-01-02 · Route-A Step 5 `r5`）

| 验收指标 | CAM0（前摄 / FRONT） | CAM1（后摄 / REAR） | 显示与系统总线 |
| --- | --- | --- | --- |
| 采集分辨率 / 有效输出 | 1280×720 RGB565 | 1280×720 → 640×360 显示 | 1920×1080@60Hz RGB888 |
| 前端采集帧率（`CAP`） | **30 FPS** | **30 FPS** | `HDMI: 60 FPS` |
| DDR3 发布帧率（`DDR`） | **30 FPS** | **30 FPS** | `DDR3: 6-SLOT 800MBPS` |
| 屏幕更新帧率（`DISP`） | **30 FPS** | **30 FPS** | 12 MiB / 1 GiB（1.17%，原始 RGB565 无损存放） |
| 连续烤机验证（`UP 00:38:44`） | 累计发布 **69,705** 帧 | 累计发布 **69,705** 帧 | 合计 **139,410** 帧零掉帧 |
| 异常与丢帧统计 | `BAD: 000 / INC: 000 / MISS: 000` | `BAD: 000 / INC: 000 / MISS: 000` | `DROP: 000 / FAULT: 0` |
| 色彩与曝光配置 | `AWB: SIMPLE`, `LENC OFF`, `EV: -0.5` | `AWB: SIMPLE`, `LENC OFF`, `EV: 0.0` | `DVP: NEG`（20/20 引脚下降沿采样） |
| 实时硬件 ISP 与分屏 | `RAW / GRAY / GAUSS / SOBEL / EDGE+` + 左右对比分屏 | 同步实时 ISP，跨接缝 0 串扰 | VSYNC 帧边界无撕裂切换，DDR 原图不受影响 |
| 画面内 ADAS 预警叠加 | `FCW` 前碰目标框/十字星、`BSW` 两侧盲区带 | `BSW` 盲区带、`RCW` 三段距离倒车引导线+红框 | 右中 Card 3 预警横幅 + `LED7` 4 Hz 联动 |

> **路线 A 边界声明**：Route-A 实板构建采用 64 周期定时写排空栅栏（`FENCE_DRAIN_CYCLES=64`）与官方 DDR PHY 异步时钟组边界，当前仅面向同板 JTAG 易失性下载验证（不写 SPI Flash）；默认 `dual_camera_top` S1 基线与所有 2-Slot 生产模块接口保持 100% 向后兼容。

---

## 二、硬件平台与固定接口约定

- **FPGA 芯片**：紫光同创 Logos `PGL50H-6FBG484`（速度等级 `-6`）
- **开发板**：MES50HP V1，板载 50 MHz 晶振（`P20`）
- **内存**：双片 x16 组成 x32 DDR3（1 GiB，400 MHz CK / 800 Mbps，用户侧 `ddrphy_clkin = 100 MHz`，256-bit AXI）
- **摄像头模组**：Double_OV5640 双 DVP 模组（板载 24 MHz XCLK，RGB565 1280×720@30fps，PCLK ≈ 84 MHz）
- **HDMI 输出**：MS7210 24-bit RGB888 SDR 发送芯片（`pix_clk = 148.4375 MHz` 下降沿发射）

### 固定摄像头命名（已遮挡实测确认）

| 逻辑名称 | 含义 | 板级物理接口 | PCLK 引脚 | 模组物理位置（人正对双镜头） | 协议编号 |
| --- | --- | --- | --- | --- | --- |
| **CAM0 / FRONT** | 前摄 | `cmos1_*` | `T12`（专用时钟） | **右侧镜头** | `camera_id = 0` |
| **CAM1 / REAR** | 后摄 | `cmos2_*` | `W6`（非专用 SRB） | **左侧镜头** | `camera_id = 1` |

### 板载按键定义（KEY1–KEY4，LVCMOS33 低电平有效，20 ms 硬件消抖）

| 按键 | FPGA 引脚 | 功能 | 切换循环 / 效果 |
| --- | :---: | --- | --- |
| **KEY1** | `K18` | 切换实时硬件 ISP 模式 | `RAW` → `GRAY`（BT.601）→ `GAUSS`（3×3 彩色高斯）→ `SOBEL`（3×3 梯度）→ `EDGE+`（原图+青色轮廓） |
| **KEY2** | `L15` | 切换 ADAS 视觉预警演示 | `SAFE` → `FCW`（前向碰撞框）→ `BSW`（两侧盲区闪烁带）→ `RCW`（后摄三段倒车线+红框） |
| **KEY3** | `J17` | 切换前摄左右对比分屏 | `FULL` ↔ `SPLIT`（CAM0 左原图｜`x=639..640` 青色分割线｜右实时滤波画面） |
| **KEY4** | `K16` | 一键复位默认状态 | 立刻恢复 `RAW + FULL + SAFE` |

### 板载状态指示灯（LED1–LED8，LVCMOS33 4 mA 高电平有效）

| LED | 引脚 | 含义 | 预期状态 |
| :---: | :---: | --- | --- |
| **LED1** | `B2` | MS7210 初始化完成 且 DDR3 6-Slot 会话无故障 | 常亮 |
| **LED2** | `A2` | CAM0 前摄 ID + 257 写 + 47 项回读通过（Simple AWB + `-0.5 EV`） | 常亮 |
| **LED3** | `B3` | CAM1 后摄 ID + 257 写 + 46 项回读通过（Simple AWB + `0.0 EV`） | 常亮 |
| **LED4** | `A3` | 双摄合计 DDR 发布心跳（双路满 30 fps 时约 0.94 Hz） | 匀速闪烁 |
| **LED5** | `C5` | 硬件 ISP 激活指示 | `RAW` 灭；`GRAY / GAUSS / SOBEL / EDGE+` 常亮 |
| **LED6** | `A5` | 前摄左右对比分屏激活指示 | `FULL` 灭；`SPLIT` 常亮 |
| **LED7** | `F7` | ADAS 预警 / 系统故障告警 | `SAFE` 灭；`FCW / BSW / RCW` 或故障时约 4 Hz 快闪 |
| **LED8** | `F8` | 按键消抖响应确认灯 | 每次有效按键闪烁 `150 ms` |

---

## 三、系统架构与 1080p 屏幕布局

### 3.1 数据流架构

```mermaid
flowchart LR
    C0["CAM0 OV5640<br/>cmos1_* (T12, -0.5EV)"] -->|"negedge DVP<br/>RGB565 720p30"| CAP0["cam0_ddr_capture<br/>DVP RX + Async Event FIFO"]
    C1["CAM1 OV5640<br/>cmos2_* (W6, 0.0EV)"] -->|"negedge DVP<br/>RGB565 720p30"| CAP1["cam0_ddr_capture<br/>DVP RX + Async Event FIFO"]

    CAP0 --> STORE["dual_camera_frame_store<br/>6-Slot Triple Buffer (12 MiB)<br/>Arbiter + Native AXI Burst"]
    CAP1 --> STORE
    STORE <-->|"256-bit AXI @ 100 MHz"| DDR["DDR3_50H x32<br/>1 GiB @ 800 Mbps<br/>(Raw RGB565 for Stage 2 ARM)"]

    STORE -->|"Row Reader +<br/>4-Bank Row Mailbox"| SCAN["dual_camera_scanout<br/>OUTPUT_PIPE=1 + pipe0"]
    KEY["key_ctrl (KEY1-4)<br/>20ms Debounce + LED5-8"] -->|"VSYNC Latch"| ISP["video_isp_pipeline<br/>BT.601 / 2-Line BRAM 3x3<br/>Gauss / Sobel / Edge+ / Split"]
    KEY -->|"VSYNC Latch"| OV["adas_overlay<br/>FCW / BSW / RCW Graphics"]
    SCAN --> ISP --> OV --> OSD["osd_dashboard (3-stage)<br/>+ osd_telemetry (1 Hz CDC)"]
    OSD -->|"syn_preserve pipe1<br/>+ negedge IOL"| HDMI["MS7210 HDMI TX<br/>148.4375 MHz RGB888"]
```

### 3.2 1920×1080@60Hz 画面与 OSD 分区（零遮挡摄像头）

```text
+------------------------------------------+---------------------+
|                                          |  CAM1 REAR 640x360  |  y = 0..359
|          CAM0 FRONT 1280x720             |  (1280x720 1/2缩放)  |
|   (原生分辨率 + 可选 SPLIT / FCW / BSW)   |  (+ BSW / RCW 倒车线) |
|                                          +---------------------+
|                                          | ADAS DUAL-CAM SYS   |  y = 368..703
|                                          | DDR3/CAM0/CAM1/HDMI |
|                                          | ARM STANDBY / WARN  |
+--------------------+---------------------+---------------------+
| CAM0 FRONT 1280X720| CAM1 REAR  640X360  | DISPLAY + PIPELINE  |  y = 736..1055
| CAP:30  DDR:30     | CAP:30  DDR:30      | HDMI:60 FPS         |
| DISP:30 FPS        | DISP:30 FPS         | UP HH:MM:SS         |
| PUB / BAD/INC/MISS | PUB / BAD/INC/MISS  | 6-SLOT / DROP/FAULT |
| EV:-0.5 / AWB/DVP  | EV:0.0 / AWB/DVP    | ISP MODE + K1..K4   |
+--------------------+---------------------+---------------------+
  x = 0..639           x = 640..1279         x = 1280..1919
```

---

## 四、关键工程问题与彻底根治记录

1. **OV5640 画面偏绿与镜头暗角偏色**
   - **根因**：官方初始化表 `0x5000=0xA7` 开启了未标定 LENC（镜头阴影校正），且高级 AWB 增益上限不对称导致白墙偏青绿。
   - **方案**：在 [camera_ov5640_profile.v](rtl/capture/camera_ov5640_profile.v) 中新增 `SIMPLE_AWB=1`（关闭 LENC `0x5000=0x27`，启用 Simple AWB `0x5183=0x80` 与对称增益限幅，并增加关键寄存器回读校验），并新增 `EV_TRIM=1` 给前摄 CAM0 微调 `-0.5 EV`（`0x3a0f=0x28`）压制室内高光、统一双摄观感。
2. **CAM0 绿噪点 & CAM1 白纸同心彩虹环（物理 DVP 采样眼图边界）**
   - **根因**：84 MHz（11.9 ns）下 OV5640 数据在 `PCLK` 上升沿后约 `+3.0 ns` 翻转；`T12` 时钟树延迟 `5.5 ns` 压在跳变沿产生零星绿噪，`W6` 非专用时钟路由延迟 `7.2 ns` 越过跳变沿引发 `href`/高低字节错相（RGB565 字节颠倒形成同心彩虹环）。
   - **方案**：在 [cam0_ddr_capture.v](rtl/capture/cam0_ddr_capture.v) 新增 `CAPTURE_ON_NEGEDGE=1`（下降沿首级采样 + 零 LUT 上升沿转存），将双路采样点统一移至 `+5.95 ns` 眼图中心，实板 20/20 引脚彻底消除绿噪与彩虹环。
3. **双缓冲异步半频丢帧（`CAP:30 → DDR:15 → DISP:15` + `DROP:999`）**
   - **根因**：双缓冲（每路 2 槽）在 OV5640 短消隐（~1.3 ms）与 60 Hz 显示（16.67 ms）异步运行下必然隔帧丢弃（1 槽 `DISPLAYING` + 1 槽 `PENDING` 导致下一帧 `SOF` 无空闲槽）。
   - **方案**：将 [frame_slot_owner.v](rtl/memory/frame_slot_owner.v) 至 [dual_camera_video_core.v](rtl/display/dual_camera_video_core.v) 参数化扩展为 `SLOTS_PER_CAM=3`（6-Slot 三缓冲 + 无溢出 3 位两两帧龄序 + 过期 `PENDING` 自动释放），实机 38 分 44 秒达成 **139,410 帧 `30/30/30 FPS`、`DROP: 000`**。
4. **Step 5 全芯片高余量静态时序收敛（`pix_clk` +0.491 ns / `ddrphy_clkin` +0.463 ns）**
   - **显示侧 148.4375 MHz**：在 [dual_camera_scanout.v](rtl/display/dual_camera_scanout.v) 增加可选逐 Bank 输出寄存 `OUTPUT_PIPE=1`、在 [display_row_mailbox.v](rtl/memory/display_row_mailbox.v) 将 BRAM 读使能 `rd_clk_en` 精简为局部状态 `read_header || line_valid`（输出门控保持 bit-exact），并在 `dual_cam_1080p_top.v` 加入 `pipe0` 零逻辑隔离寄存与独立 `u_launch_reset`，将 `pix_clk` Fmax 推至 **`160.11 MHz`**。
   - **DDR 侧 100 MHz**：在 [rgb565_beat_pack.v](rtl/memory/rgb565_beat_pack.v) 用局部状态解耦 256-bit `beat_data/CE`、在 [ddr_native_burst.v](rtl/memory/ddr_native_burst.v) 对非总线状态使用等价 `unexpected_non_bus` 切断 `axi_awready → arb_fault` 假链路、在 [frame_slot_owner.v](rtl/memory/frame_slot_owner.v) 对 `DISPLAYING` 描述符增加周期精确 FF 镜像，并在 [reset_sync.v](rtl/clock_reset/reset_sync.v) 加 `syn_preserve` 防止多实例复位寄存器合并成高扇出点，将 `ddrphy_clkin` 推至 **`104.85 MHz`**。

---

## 五、PDS 2025.2 时序与资源签核汇总（`route_a_dual_1080p_step5_r5`）

- **工具版本**：PDS 2025.2（build 211867），器件 `PGL50H-6FBG484`
- **时序结论**：**`All Constraints Met`**（Slow & Fast 双工艺角 Setup / Hold / Recovery / Removal / MPW 全部 0 违例，0 未布通线网）

| 时钟域 | 目标频率 | 实测 Fmax | Slow Setup WNS | Fast Hold WHS |
| --- | --- | --- | --- | --- |
| `sys_clk` | 50.000 MHz | 99.73 MHz | `+9.973 ns` | `+0.265 ns` |
| `ddrphy_clkin` | 100.000 MHz | **104.85 MHz** | **`+0.463 ns`** | `+0.054 ns` |
| `pix_clk` | 148.4375 MHz | **160.11 MHz** | **`+0.491 ns`** | `+0.138 ns` |
| `pix_clk → tx_m22`（27 路 HDMI 输出） | 148.4375 MHz | — | `+1.519 ns` | `+1.652 ns` |
| `cfg_clk` | 9.979 MHz | 217.06 MHz | `+95.603 ns` | `+0.201 ns` |
| `cmos1_pclk` / `cmos2_pclk` | 84.034 MHz | 124.66 / 116.66 MHz | `+3.878 / +3.328 ns` | `+0.058 / +0.110 ns` |

- **芯片资源占用**：`LUT 42% (17,732 / 42,800)` · `FF 20% (12,227 / 64,200)` · `DRM 35% (46.5 / 134)` · `APM 3% (2 / 84)` · `PLL 3 / 5` · `IO 143 / 296`
- **实板验收 `.sbit` 指纹（本地易失性 JTAG 下载，不入库）**：
  - **Step 5 终版（`route_a_dual_1080p_step5_r5`）**：`2,101,696` bytes，CRC Enabled，Unused IO = `PULLDW`，`BIN_COUNT = 0`，SHA-256：`0658FC42D82E983131D6B980554B884733D8130537C2BA1AA049F0816694E8C9`。
  - **Step 4b 纯净回退版（`route_a_dual_1080p_osd_3slot_r1`）**：`2,101,696` bytes，SHA-256：`A78B4AC1432F8923B1CC52F88ACE8894BA48F965C61274EB01D69ED61001AAA2`。

---

## 六、工程目录结构

```text
FPGA_v1/
  rtl/
    board/                  S1 默认安全基线顶层 (dual_camera_top.v)
    clock_reset/            上电复位等待 (power_on_reset) 与局部独立复位同步释放 (reset_sync)
    cdc/                    单比特电平同步器 (cdc_bit_sync)
    capture/                OV5640 启动/SCCB/初始化表(Simple AWB & EV_TRIM)/DVP下降沿采集/事件FIFO封装
    memory/                 DDR 会话守卫、2/3-Slot 帧所有权、RGB565 打包、仲裁器、行读取与行邮箱
    display/                1080p 光栅、帧率/完整度统计、双摄扫描(含 OUTPUT_PIPE)、视频核心、HDMI SDR 发射
    diagnostics/            DDR-only 诊断与测试图模块
  bringup/
    route_a_dual_1080p/     ★ 当前主线：1080p60 双摄 + 6-Slot 三缓冲 + 实时 ISP + ADAS 叠加 + OSD 仪表盘
      dual_cam_1080p_top.v
      pll_1080p.v           50 MHz -> 148.4375 MHz pix_clk + 9.979 MHz cfg_clk
      key_ctrl.v            4 路按键 20 ms 消抖 + 4 Hz 告警闪烁 + LED5..8 控制
      video_isp_pipeline.v  BT.601 灰度 + 双行 2048x24 BRAM + 3x3 高斯/Sobel/EDGE+ + 左右对比分屏
      adas_overlay.v        画面内 FCW / BSW / RCW 预警视觉叠加
      osd_font8x8.v         8x8 ASCII 组合位图字库
      osd_telemetry.v       跨时钟域 1 Hz 遥测聚合 + 停钟检测 + 顺序 Double-Dabble BCD
      osd_dashboard.v       3 级流水 1080p 四卡片状态与帧率仪表盘（含动态预警横幅与按键图例）
      build_route_a_dual_1080p.ps1  PDS 2025.2 两阶段低内存构建与安全校验脚本
      step5_isp_overlay_tb.sv / osd_dashboard_tb.sv / triple_buffer_tb.sv / dual_cam_1080p_top_tb.sv
    route_a_cam0_720p/      单摄 CAM0 720p60 Simple AWB 独立验证顶层与脚本
    hdmi720/                MS7210 初始化与复位封装
    iq/ & preview/          早期 DVP 眼图与画质对比实验
  constraints/              MES50HP 引脚与时钟约束
  project/                  S1~S4 分模块工程清单与 Tcl 入口
  sim/                      全套自检测试平台 (camera_init_tb, rgb565_beat_pack_tb, frame_slot_owner_tb 等)
  scripts/                  S1~S4 构建、厂商 IP 导入及 ModelSim 联调脚本
  tests/                    Python 静态完整性与脚本单元测试
  docs/                     各阶段设计依据、审查结论与调试记录
```

> **关于未纳入公开 Git 的本地依赖**：遵循 `.gitignore`，本公开仓库不含 `build_runs/` 构建产物，也不再分发紫光同创授权 IP（`vendor/DDR3_50H`、`vendor/event_fifo`）与开发板官方参考例程（`bringup/official_cam0`、`bringup/official_cam1`）。克隆到新机器后，按 [docs/reference_import.json](docs/reference_import.json) 与 [scripts/import_reference.ps1](scripts/import_reference.ps1)、[bringup/import_official.ps1](bringup/import_official.ps1) 从随板资料恢复后即可完整编译。

---

## 七、快速构建与仿真复现

### 1. 环境要求
- **PDS 2025.2**（默认路径 `D:\PDS\pango\PDS_2025.2-ads`）
- **ModelSim SE-64 10.4**（默认路径 `D:\Modelsim\win64`）
- **Windows PowerShell 5.1+**

### 2. 构建当前 Step 5 1080p60 双摄完整位流
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\bringup\route_a_dual_1080p\build_route_a_dual_1080p.ps1 `
  -RunName route_a_dual_1080p_step5_r5
```
脚本自动执行：快照隔离复制 → 注入 DDR 控制器 3 级本地复位同步 → 阶段一（Compile→Synthesize→Map）→ 独立进程阶段二（P&R→TimingReport→仅生成易失性 `.sbit` 并核验 `2,101,696` bytes / CRC / `PULLDW` / `BIN_COUNT=0`）。

### 3. 核心 ModelSim 回归（均已验证 0 Error）
- **Step 5 按键 / ISP / ADAS 叠加（7/7）**：`bringup/route_a_dual_1080p/step5_isp_overlay_tb.sv`
- **OV5640 初始化与 `SIMPLE_AWB`/`EV_TRIM` 校验（38 用例）**：`sim/camera_init_tb.v`
- **2-Slot vs 3-Slot 30Hz/60Hz 零丢帧对照**：`bringup/route_a_dual_1080p/triple_buffer_tb.sv`
- **1920×1080 全帧 OSD 与停钟/故障自检**：`bringup/route_a_dual_1080p/osd_dashboard_tb.sv`
- **DDR 底层、仲裁器、打包器、帧存储与双摄核心回归**：`sim/ddr_native_burst_tb.v`（9/9）、`sim/ddr_burst_arbiter_tb.v`（4/4）、`sim/rgb565_beat_pack_tb.v`、`sim/frame_slot_owner_tb.v`（5/5）、`sim/frame_row_reader_tb.v`、`sim/display_row_mailbox_tb.v`、`sim/dual_camera_frame_store_tb.v`（7/7）、`sim/dual_camera_video_core_tb.v`（12/12）
- **6-Slot 顶层双摄端到端联调**：`bringup/route_a_dual_1080p/dual_cam_1080p_top_tb.sv`

---

## 八、下一阶段计划（Stage 2：Orange Pi 5 ARM AI 联调）

1. **香橙派 5（RK3588S）NPU 推理与决策独立闭环**：部署轻量化 RKNN 目标检测模型（车辆、行人、红绿灯、车道线及后车超车），完成 FCW/BSW/RCW 真实预警规则与 NPU 性能实测。
2. **FPGA ↔ ARM 物理互联与双板闭环**：基于 DDR3 6-Slot 无损原始帧（显示优先借读），经千兆以太网 UDP（或约定协议）向香橙派推流，并接收香橙派回传的真实目标框与预警等级接管 `adas_overlay` 与 `ARM: ONLINE` 状态，同时接入声光报警。
3. **历史分阶段记录**：S1–S4 详细设计审查与单模块验证报告见 [docs/](docs/) 目录。
