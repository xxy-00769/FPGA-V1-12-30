# S3.3b RGB565 像素打包

`rtl/memory/rgb565_beat_pack.v` 运行在未来写入端时钟域，与 PCLK 隔离。
单实例一次接收一张光栅图；没有读取源 PCLK、直接停止摄像头或连接 DDR。
默认 1280×720。每拍低 16 位放该组第一个像素，最后一个像素放 `[255:240]`；
每行 80 拍，每帧 57,600 拍。`beat_index` 是槽内拍序，不是物理或原生地址。
此字序为内部约定，板级字节次序仍须读回和显示图样核对。

- `start_valid && start_ready` 后才允许接收光栅。尺寸参数必须非零，宽度须为16的
  整倍数；不做行末短拍、填充或跨行拼接。未授权的帧不交给打包器。
- `pixel_valid && pixel_ready` 每次接收一个坐标和像素。坐标必须按 `(x,y)` 光栅
  顺序递进，错误保持到下一帧被接受。单个完整待交付拍在反压时保持数据、序号
  和末拍标记；没有反压时可同时交付上一拍与接收下一组首像素。
- `abort` 撤销尚未交付的拍及未完成的组，已经交付的数据仍属暂存，必须由上游
  写业务作废并排空。上游拆分采集事件时要处理同拍帧末/帧首、提前帧末、额外像素、
  采集异常及事件 FIFO 溢出，不能把光栅打满当作采集 verdict。
- `packed_frame_done` 只说明最后一个打包拍已被下一级接受，不代表最后一拍进 DDR、
  DDR 可读、数据已发布或能够切换显示。`geometry_error` 也不是摄像头异常统计。

## 验证

| 检查 | 结果 |
| --- | --- |
| RTL | `s3_pack_sim_r1`：4 个通过标记，0 错误/0 警告。对一张完整合成 1280×720 光栅的 57,600 拍逐像素对比，覆盖可重复的周期性背压、严格序号/末拍、提前换行、坐标跳过、取消和复位。 |
| 独立综合 | `s3_pack_synth_r1`：120 LUT、316 FF、0 latch；独立数据总线不是封装引脚，不允许直接 Map。 |
| 当轮回归 | `s3_pack_reg_<suite>_r1`：Baseline、Capture、Sccb、Init、Startup、Control、Watchdog、CameraLink、Frontend、FrontendProbe、EventCdc、DdrBurst、FrameOwner，13 套通过。 |
| 静态 | 61 项通过，包括独立构建入口、板级源码边界及 ModelSim 套件输入。 |
| 默认板级回归 | `s3_pack_reg_baseline_map_r1`：未改动的 S1 默认入口 Compile/Synthesize/Map 通过；没有重新布线，先前 DDR PHY 时序阻断不变。 |
| 输入 | 仿真/综合各 108 项设计输入；仿真另有 19 项 testbench 输入，源/快照哈希均重新核对。 |
| 未执行 | 双路事件到打包/写入的连接、真实 DDR 地址验证、时钟域签核、板级 Map/P&R/时序及板测未完成；不生成位流。 |

```powershell
.\scripts\setup_modelsim.ps1 -Suite PixelPack -RunName s3_pack_sim_next
.\scripts\build.ps1 -Target PixelPack -Stage Synthesize -RunName s3_pack_synth_next
```

下一最小增量：在 DDR 用户域把帧事件绑定到所有权与打包器，另行建立 16 拍
突发命令推进和排空跟踪。不得把帧末、打包完成或最后一次原生写结果视同可读。
