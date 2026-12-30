# S4.2 双时钟显示行缓存

`display_row_mailbox` 是一个单槽跨时钟行缓存，有 DDR 写时钟和显示像素时钟。
端口描述符为 `{camera_id, slot, epoch[31:0], frame_id[31:0], y[15:0]}`。
没有连接板级顶层；仍需扫描调度把行读取、显示描述符和每画面更新统计接起来。

## 所有权和数据有效性

- 写侧先预留行并锁存描述符，按顺序写入256位 RGB565 拍。仅在所有拍齐备、
  `result_desc` 匹配、`result_good` 为真且未撤销时写入头部并发布。
  `row_committed`/`row_discarded` 属 DDR 时钟域；写侧故障若无法拿到终态，
  必须协调复位，不可静默重用槽。
- 复用原 `ipml_sdpram_v1_13_event_fifo` 的通用双时钟 RAM 封装，未修改厂商物料。
  头部与像素都存于同一 RAM；没有逐位同步描述符。发布/释放各跨一条持久翻转位，
  像素侧读出头部后才对外拉高 `line_valid`。
- `pixel_request` 与 `pixel_x` 在像素时钟采样；合法查找在该沿后输出
  `pixel_valid` 和 RGB565。越界返回无效，支持重复或逆序读坐标。扫描端必须核对
  头部与当前行/帧，确保消费完最后一个结果后才 `line_release`。
- 释放翻转位被写侧同步确认以前禁止覆盖。发布后撤销不能通过 `abort_line`
  越权清掉像素域的行，像素侧必须按当前描述符拒绝旧行并安全释放。
  两时钟域共享复位、各自同步释放，不能只复位握手的一端。硬件实现仍需 CDC、
  复位与 RAM 路径审查。

## 验证

| 检查 | 结果 |
| --- | --- |
| `s4_row_mailbox_sim_r1` | 4 项标记，0 错误、0 警告。实际 Logos DRM 功能模型、两个独立错相时钟，每行全宽 1280 像素逐个核对。覆盖一般与同拍末拍/判定、逆序查找、越界、残缺/乱序/身份不匹配/坏结果、发布前取消、消费时钟停止和停钟复位。 |
| `s4_row_mailbox_synth_r1` | 443 LUT、196 FF、8 DRM18K、0 latch；单槽资源，未进行封装 Map 或集成时序。 |
| 回归 | `s4_mb_reg_<suite>_r1` 原 18 套仿真重跑通过，默认 `s4_mb_baseline_map_r1` 通过，68 项 Python 静态检查通过。 |
| 输入 | 两份运行各 125 项设计输入，仿真另有 24 项测试输入，独立快照保留输入哈希。 |
| 待验证 | 与真实读端、双路扫描调度和欠载处理联动；显示边界/旧帧释放 CDC；正式 P&R、物理时序及板测。无烧录产物。 |

单槽只验证交接，不声称能同时填下一行与扫描当前行。后续按行周期和最大服务时间
评估至少双槽预取，实际 DDR 延迟/吞吐仍须验证。没有添加假 DDR 或位流生成入口。

```powershell
.\scripts\setup_modelsim.ps1 -Suite RowMailbox -RunName s4_row_mailbox_sim_next
.\scripts\build.ps1 -Target RowMailbox -Stage Synthesize -RunName s4_row_mailbox_synth_next
```
