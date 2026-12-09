# Cluster 常规权重 SRAM 读写

单个 Cluster 有 8 个 Macro。每个 Macro 的逻辑容量为 256 行 × 128 B，由两块 256 行 × 64 B 的单端口 SRAM 承载。四个本地 OC 共用同一个 8-bit 行地址，每 OC 每行占 32 B。Cluster 总容量为 256 KiB。

## 端口与寻址

方向以 Cluster 为视角，WLC 驱动所有输入。

| 信号 | 方向 | 位宽 | 定义 |
|---|---|---:|---|
| sram_cs_en | 输入 | 1 | 1 发起常规访问，0 不访问 |
| sram_wr_en | 输入 | 1 | 1 写，0 读；由片选限定 |
| sram_macro_group | 输入 | 1 | 0 选择 Macro 0～3，1 选择 Macro 4～7 |
| sram_bank_sel | 输入 | 2 | 组内所有 Macro 共用的 OC 编号，范围 0～3 |
| sram_row_addr | 输入 | 8 | 组内所有 Macro 共用的行地址，范围 0～255 |
| sram_wmask | 输入 | 4 | bit i 为 1 时屏蔽组内第 i 个 Macro，为 0 时允许写入 |
| sram_wrdata | 输入 | 1024 | 组内四个 Macro 所选 OC 的 32 B 写数据，按 Macro 编号从低位向高位排列 |
| reset_n | 输入 | 1 | 低有效异步复位，清零顶层三项广播配置寄存器和每个 Macro 的 64-bit 修复寄存器 |
| timing_config_i | 输入 | 8 | 广播到全部 16 块 SRAM 的时序配置；顶层上升沿采样，复位为 0 |
| waen_i | 输入 | 1 | 广播到全部 16 块 SRAM 的写辅助使能；顶层上升沿采样，复位为 0 |
| raen_i | 输入 | 1 | 广播到全部 16 块 SRAM 的读辅助使能；顶层上升沿采样，复位为 0 |
| sram_rd_data | 输出 | 1024 | 组内四个 Macro 所选 OC 的 32 B 读数据，排列与写数据一致 |
| sram_rd_valid | 输出 | 1 | 同步读响应有效，配合锁存的组号和 OC 编号返回数据 |

组内第 `i` 个 Macro 的编号为 `4*sram_macro_group+i`，对应读写总线的 `[256*i+:256]`。例如 `group=1`、`bank_sel=2`、`row_addr=37` 时，读回数据从低位到高位依次是 Macro 4～7 第 37 行的 OC2。写入时，`wmask=1010` 只写 Macro 4 和 Macro 6，`0000` 写整组，`1111` 屏蔽整组。读操作返回四段，忽略写掩码。组号用于常规 SRAM 寻址，归约树分组由计算命令控制。

三项广播配置每个 Cluster 时钟沿更新一次，寄存器输出同时送到全部 Macro 的两块 SRAM。若实体 SRAM 在访问时钟沿采样这些引脚，上层应至少提前一个 Cluster 时钟周期设置配置，并用实际宏时序库检查寄存器到 SRAM 引脚的建立、保持时序及广播扇出。
`reset_n` 同时复位广播配置寄存器、各 Macro 的修复寄存器、顶层 8 位修复完成标志以及 MBIST 控制和结果。释放后，广播配置继续逐拍采样；修复码只在 `mbist_repair_we_i=1` 时写入被当前 `mbist_macro_id_i` 选中的 Macro。修复完成标志在写入后的第 3 个时钟沿置位。
## 当前参考模型时序

`MacroWeightSRAM` 在上升沿采样读写请求。Cluster 在普通读的采样沿锁存组号和 OC 编号，并在沿后置 `sram_rd_valid=1`。v3 仿真模型的 SRAM `DOUT` 在沿后 0.8 ns 更新，随后经读回 MUX 到达 `sram_rd_data`。接收端在下一上升沿采样数据和 valid，接口支持每拍一笔请求。

采样之后，输入可以切到下一组、OC 或行，也可以改变片选和读写方向。当前响应按已锁存的组号和 OC 返回。下一沿若仍为读，则发布下一响应。空闲或写周期的读有效和读数据都为 0。低有效异步复位 `reset_n` 清除响应有效及标签，SRAM 阵列保留数据。上层应在复位期间保持 `sram_cs_en=0`。直接使用 SingleMacro 时，上层应在复位期间将 `cim_ren`、`sram_wen` 和 `sram_ren` 置 0。

CIM 刷新在 Macro 接受输入的 C0 沿同步读 SRAM 并寄存 ACT，C1 保存 CSA 中间结果，C2 保存 CPA 与符号修正后的结果，两拍延迟、II=1。SRAM访问时钟与计算时钟独立；常规读也必须打开访问时钟。实际SRAM IP替换须满足这个固定读时序。

常规访问与 CIM 计算分阶段使用同一 SRAM，无并发双端口能力。片选期间 cmd_ready_o 为零；若常规访问与有效 Command、活动计算批次重叠，仿真报告 CLUSTER_SRAM_PROTOCOL 错误，禁止将其当作静默仲裁。

有效写入只使实际写入的 Macro 的输出行标签失效。普通读在组内四个 Macro 上将 `sram_bank_sel` 解码为 one-hot `sram_roc_mask`，并将每个 Macro 的已读 OC 记录重置为这次选中的 OC。该 OC 的 256-bit 读出切片更新，其余切片保持原值。CIM 刷新按 `cim_macro_oc_mask` 读取所需 OC。同一行的后续计算可在发射沿补读尚未有效的 OC。

常规读时，`sram_bank_sel[1]` 决定启用哪块 512-bit SRAM，另一块保持 `CEN=1`。`sram_bank_sel[0]` 决定被选 SRAM 的 `read_mask` 为 `2'b01`（低 256 bit）或 `2'b10`（高 256 bit）。Cluster 仍用采样的组号和 OC 编号选出返回的数据。旧版 `SingleMacro` 映射网表若没有 `sram_roc_mask` 端口，仍按整行读取，返回值由 Cluster 选出。

## 回归和日志

从仓库根目录运行：

VCS 运行入口及各 case 的参数见 [vcs-rtl 使用说明](../vcs-rtl/README.md)。

仿真使用 [VCS case 入口](../vcs-rtl/README.md)，支持独立编译、数据生成、运行及结果检查。

VCS 从 vcs-rtl 目录执行 `make sram`；或在已完成编译后执行 `make sim PVALUE=+SRAM_RW_TEST`。专项成功标志为 `PASS sram_rw`。该专项不生成或覆盖默认计算 suite 的 split/operation CSV，不适用默认 make check。

用例覆盖两组、四个 OC、全部 256 行和 16 种写掩码，包括屏蔽 Macro 和相邻 OC 的数据保持、CS=0、读忽略掩码、连续访问换组或换 OC，以及复位保留。W4A4 用例检查部分写入后的刷新，以及同一行普通读之后发射计算时的 OC 补读。

所有测试在 case 开始打印 `[CASE_START] time=... ns suite=... description=...`，时间为仿真时间。Cluster case 还包含 cim_precision、sign、counts、split、EN、OC mask、slot、pattern、空拍和 seed；SRAM case 包含组号、OC、行号和 mask；SingleMacro 包含场景、精度、phase、刷新/复用等信息；归约树包含树配置和掩码。CMD_SEND/CMD_ACCEPT 日志继续保留。

TB 文件拆分和采样说明见 [Testbench 阅读指南](Testbench_Guide.md)。

同地址复用依赖 SRAM 保持未读取的输出切片。常规读和下次计算的行地址相同时，计算可复用本次读出的 OC，同时补读所需的其他 OC。权重补读、刷新和复用均使用同一个发射沿，Macro 计算延迟为两拍，II=1。
