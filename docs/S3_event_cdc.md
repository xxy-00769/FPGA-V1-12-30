# S3.1 采集事件跨域契约

本步仅做PCLK到未来DDR消费域的事件传输，不接DDR控制器或板级顶层。
CAM0/FRONT/cmos1/camera_id0与CAM1/REAR/cmos2/camera_id1不变；
每路独立实例，编号由连接位置确定，不将两路时钟或帧边界视为同步。

## 实现边界

- 复用PDS 2025.2的 Logos DRM Based FIFO 1.14：128位×512深度，异步双时钟，
  无预取、无额外输出寄存器。每路仅一套FIFO指针，低124位有效，高4位补0。
- `scripts/import_event_fifo.ps1` 从本机PDS公开RTL XML模板渲染三份Verilog；
  本地 `index.xml` 列出Logos，`createDrmRsrc.tcl` 列出PGL50H的DRM18K，
  `createCasParam.tcl` 的默认正常模式对该128位、9位地址配置选择DRM18K。
  不依赖旧目录或PDS IP模板现场生成即可构建。来源和产物哈希见
  `vendor/event_fifo/provenance.json`。仿真使用原样复制的 `GTP_DRM18K.v`，
  综合使用器件真实原语，两者均不替代布局后的时序检查。
- RAM RTL有两处兼容调整：显式留空单写端不使用的 `WWCONF` 输出；
  为未使用的深度级联分支索引补两位零，实际RAM地址切片不变。
  未修改原语功能模型、DDR模型或工具警告判定。
- 原旧工程的所有权模块混合网络读者、行写入器复位和旧帧末语义，
  本步仅参考其“未完整判定前不得发布、读者持有不得覆盖”的原则，不照搬连接。
- 本步每事件保留全部字段，便于先验证正确性；四个18K块/路尚非最终最优打包，
  深度不代表已证明DDR仲裁最坏停顿可容纳。后续需按带宽与阻塞预算重新评估。
- `source_ready`属于PCLK域；真正接入前端时须通过持续握手限定采集启动，
  不能直接跨回控制域当作使能，也不能对不可反压摄像头逐像素暂停。

## 事件字

`event_valid && event_ready`在sink_clk上升沿传输一次124位事件：

| 位 | 字段 |
| --- | --- |
| 123 / 122 / 121 / 120 | frame_start / frame_done / frame_good / pixel_valid |
| 119:112 | result_errors |
| 111:80 / 79:48 | result_frame_id / frame_id |
| 47:32 / 31:16 / 15:0 | pixel_y / pixel_x / pixel_data |

仅有pixel_valid、frame_start或frame_done时入队。各flag限定对应字段有效性；
frame_good只在frame_done为1时有意义。DVP同拍结束旧帧并开始新帧时保留两flag、
两ID，消费者必须先结束旧事务，再开始新事务。不可丢掉其中一个事件。
像素始终为暂存；没有最终完整好帧结果和DDR事务完成条件时，禁止发布帧。
事件输出被反压时valid与data稳定；取消和公共复位是允许中断该契约的显式条件。

## 溢出、撤销与复位

- 输入事件不可反压。FIFO满且仍来事件时锁存 `source_overflow/source_fault`，
  停止所有后续写入。开始传输早于对端就绪同样锁存source_fault，但不是FIFO溢出。
- source_fault同步到sink后锁存sink_fault，撤销event_valid，不再自动恢复。
  故障传播之前读出的字仍然是暂存，不是完整帧发布授权；未结束事务必须丢弃。
  之前已完整结束并提交的历史帧不因之后故障变成坏帧。
- `sink_cancel`是sink_clk域持续声明，可在PCLK停转时撤销链路并锁存sink_fault。
  后续需由独立系统域的就绪/看门狗/DDR失效策略产生，不能依赖PCLK里的超时。
  不固定超时阈值，不在本模块凭借队列为空推断摄像头断流。
- sink_cancel撤回、FIFO重新有空间、摄像头恢复供流都不能重启旧session。
  `sink_fault`反馈PCLK，仅停止后续写入，不伪造DVP好/坏帧统计。
- 两端及原生FIFO只允许共同reset_n复位。任何公共复位都必须使调用者的旧帧/
  epoch和未完成DDR事务失效；未排空原生DDR命令前不得重用缓冲区或地址。
- 异步断言、每域三拍释放并同步交换就绪；公共复位需满足厂商最小脉宽及
  双时钟复位恢复规范。仿真延迟不构成实物复位宽度或物理CDC签核。
  停钟端无法完成就绪交换，新session不得开始。

## 本轮结果

| 检查 | 结果与范围 |
| --- | --- |
| r1 首选 `GTP_FIFO9K` | `s3_event_sim_r1` / `s3_event_map_r1` 均在PDS Compile报 `Sdm-4011`，本器件不支持；未进入行为仿真 |
| r2 Logos FIFO | `s3_event_map_r2` 正常映射；`s3_event_sim_r2` 有9个行为PASS，但20条模板展开警告触发失败判定 |
| r3 ModelSim | `s3_event_sim_r3`：9个PASS，0错误/0警告。两个异步合成输入驱动真实DVP RTL；覆盖600个好帧、指针多次绕回、背压保持、同拍帧末/帧首、半帧撤销、满队列、过早事件、停钟取消、复位和健康通道隔离。原始数据用例逐字比对，并检查124位每位都曾为0和1 |
| r3 正常IO Map | `s3_event_map_r3`：PGL50H/-6/FBG484，85 LUT、100 FF、4 DRM、259 IO。IO是把模块端口暴露给独立Map的结果，不是板级IO用量。仍有孤立顶层未约束端口和参数化RTL常量优化等PDS警告 |
| Python | 54项静态检查通过 |
| 回归 | 本次重新运行10套：Baseline、Capture、Sccb、Init、Startup、Control、Watchdog、CameraLink、Frontend、FrontendProbe，均通过；默认S1正常Map也通过。记录见 `s3_event_reg_<suite>_r1`（小写套件名）及 `s3_event_reg_baseline_map_r1` |
| 输入 | r3仿真和映射两份设计清单各101项，已逐项重新核对源文件与运行快照SHA256 |

每个 `build_runs/s3_event_*` 独立保存输入哈希、日志和结果；重新运行换新名称：

```powershell
.\scripts\setup_modelsim.ps1 -Suite EventCdc -RunName s3_event_sim_next
.\scripts\build.ps1 -Target EventCdc -Stage Map -RunName s3_event_map_next
```

厂商模板 `createFile.tcl` 对两方向Gray指针源寄存器到第一级同步寄存器
分别给出以源时钟周期为界的 `set_max_delay -datapath_only`。本次只核对RTL中的
两级同步和约束依据；孤立Map目标无物理约束，尚未将表达式绑定到实际顶层层次。
集成时必须核对双向10位端点数、时钟实际周期、P&R及报告中的路径覆盖，
并确认异步例外不会覆盖这些最大延时约束。完整CDC签核、布局布线、时序、
真实摄像头、DDR、板测均未执行，未生成bitstream。受保护DDR模型兼容阻断不变。
