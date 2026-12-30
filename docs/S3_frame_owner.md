# S3.3a 双缓冲所有权

`rtl/memory/frame_slot_owner.v` 是单时钟域、单通道控制器；CAM0/FRONT 和
CAM1/REAR 各用独立实例并由上游分配互不重叠的地址。模块不定义地址、DDR 写屏障、
显示时钟 CDC 或板级连接。默认板级构建不包含本模块。

## 接口和优先级

| 状态 | 进入与退出 |
| --- | --- |
| `FREE` | 可在 `frame_start` 当拍授权写入。两个均空闲时选槽0；只用拍开始时已空闲的槽，两槽均被占用时整帧丢弃。 |
| `WRITING` | 以 `(slot, epoch, frame_id)` 跟踪。只有同一身份的好帧 verdict、完整传输、真实可读确认全部齐备才发布，两类事件先后不限。 |
| `PENDING` | 数据已发布但未供显示使用。启动顺序更老的有效帧尚在写入时不抢先，防止显示帧倒退。作废时此状态没有读者，可直接释放。 |
| `DISPLAYING` | `display_boundary && display_idle` 才能从 `PENDING` 切换和释放旧槽。没有新帧且旧帧仍有效时重复显示旧帧。无效时立即撤销新读许可，旧槽仍持有到安全边界。 |

- 采集事件同拍含旧帧结束和新帧起始时，可同时递交旧帧 verdict 和新帧申请，
  无需让一类事件丢失。新帧不能占用该拍才回收的槽。槽写入者须记住授权身份；
  被拒帧的像素由接入层消费丢弃，不发 DDR 命令。状态只在 `clk` 上升沿更新。
- `write_retired` 表示该身份的 DDR 命令、待发数据及可能仍持有地址的可读性检查
  都已退出，不再访问该槽。`retired_complete` 表示整帧传输完成；
  `retired_visible` 表示已通过独立、有效的可读性契约。二者都不是本模块推断，
  禁止使用 `wusero_last`、最后一次 AW 或固定延时作为可读依据。没有证据时
  `retired_visible` 只能为0；没有证据证明排空时不能发 `write_retired`。
- 坏帧、`invalidate`、epoch 不匹配或退休失败会阻止发布。同拍冲突中取消优先。
  `write_discard` 让调用者停止提交该帧的新写入；不可撤销的事务须排空后再退休。
  完成和判定仅对匹配的、首次接收的身份有效；必须来自同步的已登记事件，
  不在同一组合路径上互相生成 `write_retired` 和 `write_discard`。
- `display_owned` 表示地址尚被持有，`display_valid` 才允许继续读/显示有效画面。
  `display_idle` 须由实际显示读端和数据消费端共同确认，包含全部已排队、在途及
  待消费的数据；切换边界不得再提交旧地址。两信号以后需要独立设计 CDC 握手，
  不直接跨域连线。显示描述符字段只在 `display_valid` 为1时表示可用帧。
- `published[1:0]` 是每槽一拍脉冲，同一拍可能两个均置位；`display_updated`
  则只在切换到一张不同帧时有一拍，不能拿任一值当物理显示刷新率。
- 软撤销不释放在途槽。硬复位才直接丢弃所有权状态，必须与控制器、生产和消费
  路径协调，确保旧事务无法触达复位后重用的地址。不能以硬复位代替排空。
  同一会话不重复使用 epoch；帧编号重置或回绕前须换 epoch。已释放的槽不会保留
  历史去重表，分配身份的上游不能提前复用 `(epoch, frame_id)`。

## 验证

| 检查 | 结果 |
| --- | --- |
| 双实例 RTL | `s3_owner_sim_r1` 6 个通过标记，0 错误/0 警告。覆盖同拍旧末/新首、逆序退休、两槽耗尽、显示旧读未排空、失败/取消、旧 epoch 和帧 ID、单路隔离、协调复位及双槽同拍发布。 |
| 独立综合 | `s3_owner_synth_r1`，311 LUT、142 FF、0 latch、0 DRM/APM。未做可观测外壳及 Map；暴露的模块端口不是封装 IO 使用量，报告中的无时钟/端口约束警告不作为时序签核。 |
| 静态 | 59 项通过。新增注册一致性和独立板级边界检查；原套件可注册断言不再广泛匹配完整清单。 |
| 当轮回归 | `s3_owner_reg_<suite>_r1` 实际重跑 Baseline、Capture、Sccb、Init、Startup、Control、Watchdog、CameraLink、Frontend、FrontendProbe、EventCdc、DdrBurst，12 套均通过。 |
| 输入 | 两份运行各 106 项设计输入，仿真另有 18 项 testbench 输入；源与快照哈希已核对。 |
| 待执行 | 真实 DDR 退休和可读性、实际地址、显示 CDC、整机 Map、P&R、时序和板测无此步证据；不生成位流。 |

```powershell
.\scripts\setup_modelsim.ps1 -Suite FrameOwner -RunName s3_owner_sim_next
.\scripts\build.ps1 -Target FrameOwner -Stage Synthesize -RunName s3_owner_synth_next
```

后续先做 RGB565 打包与坐标校验，然后编排每帧写事务、双路仲裁及可读性确认。
双缓冲充分性仍需按采集、刷新、仲裁和读排空实测；不通过覆盖读槽来提高帧率。
