# S4.1 显示行读端

`frame_row_reader` 是 DDR 用户时钟域的单请求读客户端，准备接入双路帧缓存的第3仲裁端。
它根据被显示端持有且仍有效的 `(camera, slot, epoch, frame_id, base)` 保护读地址，
不接像素时钟、行缓存、板级顶层或 HDMI 引脚。

- 仅接收匹配当前描述符的行请求。检查行号、帧范围和基址对齐。
  行宽须为256像素整数倍；默认720p每行 80 个256位拍，分 5 个16拍突发，
  每行加 640 原生地址单位。行数据支持反压，每拍含16个RGB565像素。
- `beat_valid` 仅代表暂存数据，`beat_row_last` 不代表行可发布。必须等同一请求
  的 `result_valid`、状态 `TRANSFERRED` 且描述符仍有效，才可把整行交给扫描侧。
  取消或失败时丢弃此前暂存的整行。`result_*` 可在等待接收时保持。
- `row_claim` 从合法行请求受理持续到终态报告被消费。请求未受理时可撤回；
  原生端已受理时保留占用直到传输端确认排空。DDR 故障隔离时保留占用，
  只允许协调复位恢复；本地协议故障也须上报共享控制器并协调复位。
- `row_claim == 0` 不等于显示槽能释放。显示控制必须在同一 DDR 时钟域
  排除旧描述符的新请求（包括与切换边界同拍的请求），并确认像素域已释放全部
  暂存数据后，才能通知槽位管理 `display_idle`。

| 验证 | 实际结果 |
| --- | --- |
| `s4_row_reader_sim_r1` | 5 项标记、0 错误、0 警告。真实原生事务 RTL 接脚本化引脚响应；逐拍验两通道首/末行、近地址顶界、不合规描述符、反压、未受理取消、已受理 AR 排空、半行撤销、错误 RID 和 DDR 掉线。 |
| `s4_row_reader_synth_r1` | 独立读端综合 417 LUT、161 FF、0 latch；内部端口不做独立 Map。 |
| 回归 | `s4_row_reg_<suite>_r1` 的原 17 套仿真，以及默认板级 `s4_row_baseline_map_r1`，本轮均重跑通过。 |
| 待执行 | 和帧缓存的系统联动、行数据 CDC、行欠载、布局、像素/同步管线、HDMI 电气和时序、真实 DDR 带宽及板测均未由本步验证。 |

下一步使用独立读写时钟的行缓存，把数据发布与消费释放做成可验证的协议，
再接双路扫描顺序和像素输出。没有生成位流。

```powershell
.\scripts\setup_modelsim.ps1 -Suite RowRead -RunName s4_row_reader_sim_next
.\scripts\build.ps1 -Target RowRead -Stage Synthesize -RunName s4_row_reader_synth_next
```
