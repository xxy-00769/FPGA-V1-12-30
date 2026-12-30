# S3.3e 双路帧缓存

`camera_frame_ingress` 在 DDR 用户时钟域联接 RGB565 打包、帧写入及双缓冲所有权。
`dual_camera_frame_store` 实例化 CAM0/FRONT、CAM1/REAR 两路，经既有三端仲裁器
连接一个原生事务适配器。第 3 端留给显示读端；本步不接默认板级顶层。

| 事项 | 接口契约 |
| --- | --- |
| 分区 | `config_bases` 从低到高排列 CAM0槽0、CAM0槽1、CAM1槽0、CAM1槽1。只接收一次合法配置；检查 128 原生单位对齐、总范围及六对区间不重叠。720p 每槽需要 57,600 × 8 原生地址单位。真实基地址及物理映射未签核。 |
| 帧事件 | 同一 FIFO 字可以关闭旧帧并提出新帧。EOF 按 `result_frame_id` 检查；SOF 按新 `frame_id` 单独暂存。允许在无像素的空白期等待槽释放；后续有效事件出现时仍无空槽则整帧丢弃，不占显示槽，也不从半帧开始。 |
| 会话 | FIFO 字不含 epoch。会话管理必须撤销旧流、刷新 FIFO、重启采集后，才用新 `stream_epoch` 接收像素；不能把旧队列重新标为新会话。`active_epoch` 与 `stream_epoch` 不匹配时不再接收。 |
| 写屏障 | 已受理的帧写入必须等独立 fence；请求携带槽、epoch、帧编号、基址及整帧传输状态。应答必须精确匹配且 `quiescent`，陈旧、身份错误或未排空的应答不释放槽。坏帧及旧会话同样先排空。好帧、全量传输及 `visible` 齐备才可发布。 |
| 显示 | 只在 `display_boundary && display_idle` 时切换。`display_idle` 须由读事务及下游数据消费共同保证；本步未设计其跨域协议。显示槽失效后立即撤销有效性，DDR 共享故障时不释放在途槽。 |
| 故障恢复 | 上线后 DDR 掉就绪则隔离两路，`ddr_ready` 恢复不自动续传。协调复位须覆盖控制器、生产/消费端及 fence 提供者，避免旧请求/应答触达新会话。 |

## 本轮验证

| 检查 | 结果 |
| --- | --- |
| 双路联动 | `s3_frame_store_sim_r2`：7 项标记通过，0 错误、0 警告。两路独立合成 PCLK 和不同像素图样经真实 DVP、导入的真实 FIFO RTL及 `GTP_DRM18K` 功能模型。用 16×32 光栅检查每路地址、每个像素、EOF 先于尾部传输、拒绝陈旧/非排空应答、不可读退休、忙槽丢弃、显示边界、取消排空、单路新会话恢复和 DDR 掉就绪。 |
| 综合 | `s3_frame_store_synth_r1`：默认 1280×720 双接入端加仲裁/原生适配器为 4015 LUT（769 为分布式 RAM）、1569 FF、0 latch。内部端口被当成 1972 个外部 IO，故仅接受综合，不做模块直接 Map，不是整机资源或时序结果。 |
| 回归 | 原 16 套 PDS/ModelSim 已重跑通过，见 `s3_store_reg_<suite>_r1`；FrameOwner、PixelPack、FrameWrite、DdrArbiter 的通过记录为 `_r2`。FrameOwner 的 `_r1` 有新增输出未连的 4 个警告，按失败保留；第二轮补接并断言。默认 S1 `s3_store_baseline_map_r1` 仍通过。 |
| 输入 | FrameStore 仿真和综合各 115 项设计输入，仿真另有 22 项测试输入，独立快照保留输入哈希。 |
| 静态 | 本增量源码、入口及隔离检查通过；全量测试的最新计数见随后阶段。 |
| 未执行 | 实物 DDR 地址及写后可见性、显示跨域、双摄板级约束、整机 P&R/时序和真实板测。本步不生成位流。 |

测试提供的是脚本化原生口响应和合成 fence；没有编译或替换受保护 DDR 模型。
已有单写端的整帧 720p 测试仍有效，小光栅联动不证明双路 720p 的持续吞吐。
下一增量先验证显示行读取和租约失效后的读排空，再做跨域行缓存和显示输出。

[帧头等待复验](../build_runs/s4_cam0_slot_cadence_wait_r1/modelsim.log)区分空白期提前腾槽和
首像素到来后才腾槽：[帧缓存](../build_runs/s3_frame_store_pending_admission_r2/modelsim_result.json)
及 [S4 满尺寸兼容回归](../build_runs/s4_video_pending_slot_compat_r2/modelsim_result.json)均通过。

```powershell
.\scripts\setup_modelsim.ps1 -Suite FrameStore -RunName s3_frame_store_sim_next
.\scripts\build.ps1 -Target FrameStore -Stage Synthesize -RunName s3_frame_store_synth_next
```
