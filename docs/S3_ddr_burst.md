# S3.2a / S3.2b DDR 用户口事务与写后读诊断

## 生产 RTL 及边界

| 文件 | 实现 |
| --- | --- |
| `rtl/memory/ddr_native_burst.v` | 与 HMIC_S 用户口同一时钟域；一次只处理一个 1～16 拍读或写，完整写入缓冲后发 AW，容量预留后发 AR。共享 16×256 位数据暂存和 16×32 位写掩码。 |
| `rtl/memory/ddr_readback_probe.v` | 可独立接在传输入口的诊断客户端；在原生地址 `0x0380/0x0400/0x2380/0x2400` 各操作 16 拍。先全部写不同模式，再按交替字节掩码写反码，最后逐拍比对四段。只在显式 `start` 且就绪时启动。涉及易失 DDR 的四段 512 字节，不能与帧业务并行。 |
| `sim/ddr_native_burst_tb.v`、`sim/ddr_readback_probe_tb.v` | 使用脚本化端口激励实际 RTL，无控制器、PHY 或 DDR 介质模型；包括诊断连真实事务适配器。 |

`cmd_len` 是拍数减一；`cmd_addr` 是原生地址，不是字节地址。
当前适配仅允许 8 个地址单位对齐、且不跨越 1024 单位边界的请求。
这一限制选自 [接口审查](S3_ddr_interface.md) 的候选布局，不宣称已实测映射。
原生 `axi_awuser_ap/axi_aruser_ap` 尚由未来接入层显式决定。

- AW/AR 一旦举出，即使撤销也保持到握手。已受理的写请求仍照常供数，
  已受理的读请求仍收完；撤销只阻止后续发布并产生 `CANCELED`。
  未发 AW 的暂存可立即取消。读暂存全部到齐才输出，撤销可使已交付给上游的部分失效。
- `result_status`：`0=TRANSFERRED`，`1=CANCELED`，`2=REJECTED`（命令地址不支持）。
  写方向的 `TRANSFERRED` **仅表示用户口末拍已传输**，不是提交、排空或读可见性确认。
  已形成的结果遵循握手保持，之后撤销由上游作废事务。
- `fault_code`：`1` 就绪丢失；`2` 非预期读写数据拍；
  `3/4` 写 ID/LAST 错误；`5/6` 读 ID/LAST 错误。
  任一协议错误使端口停用，不自动复用地址或重试。恢复前系统须让真实控制器与
  所有消费者一起失效并在可证明没有旧事务后重新开放。
- 诊断 `progress_budget` 为外部给定的无进展周期数，`0` 拒绝启动；
  无硬编码实物帧时延阈值。诊断失败保持到复位；就绪丢失撤销旧通过指示。
  这里的预算依赖 DDR 用户时钟，**不是**独立停钟看门狗；板级必须另外监测。

## 实际验证

| 检查 | 当前结果 |
| --- | --- |
| 综合 | `s3_ddr_burst_synth_r1`：PDS 2025.2 Compile/Synthesize 通过，适配器 1200 LUT（288 个分布式 RAM LUT）、56 FF；1236 个暴露的模块端口不是器件 I/O 用量，直接 Map 已主动禁用，未评估诊断客户端的物理资源 |
| RTL | `s3_ddr_burst_sim_r1` 原始事务 7 项通过；`s3_ddr_burst_sim_r2` 增加诊断，通过全部 10 项，0 错误/0 警告 |
| 诊断负例 | 错误读回、超时、失去就绪使旧通过过期；即使诊断超时，正在握手的 AW 仍不能凭空撤回 |
| 最终回归 | 已有 `s3_ddr_probe_reg_<suite>_r1` 记录：Baseline、Capture、Sccb、Init、Startup、Control、Watchdog、CameraLink、Frontend、FrontendProbe、EventCdc 共 11 套通过；该轮另有 57 项静态测试通过。不是 S3.3 的重新运行记录 |
| 集成 | 保持默认板级顶层不发 DDR 用户事务；未做 DDR IP/PHY 仿真或实物写后读，未发布帧，保护模型未动 |

```powershell
.\scripts\setup_modelsim.ps1 -Suite DdrBurst -RunName s3_ddr_burst_sim_next
.\scripts\build.ps1 -Target DdrBurst -Stage Synthesize -RunName s3_ddr_burst_synth_next
```

下一步可做不依赖 DDR 提交机制的完整帧事务跟踪、缓冲区所有权及打包；板级接入
则必须先处置 [S1 布线后时序阻断](S1_post_route.md)，然后才可开展真实 DDR 读回。
