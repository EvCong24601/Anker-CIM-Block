# W8main handcut：CSA 输出寄存的两拍实现

本目录为生产 SingleMacro RTL，包含 W2/W4 共用末级 4:2 压缩器，以及固定 HVT CSA。

固定 CSA 和 ClockGate 来自 [SingleMacro_sramwrap1203](https://github.com/EvCong24601/Anker-CIM-Block/tree/9f781a4361ebedd932094a970c319e93f49b8e2d/SingleMacro_sramwrap)。生产 SRAM wrapper 使用 MBIST v3。

## 数据流与时序

```text
n：接受 ACT 和 W2/W4/W8 one-hot 控制，必要时刷新 SRAM 权重
  → 权重预计算 LUT → W2/W4 局部压缩（W8 旁路）→ 固定 CSA
n+1：每 OC 寄存 sum_row[15:0]、carry_row[15:0]、carry_in
     四个 OC 共享寄存 W 模式 2 bit、权重符号、ACT digit 符号
  → 根据共享 4 bit 模式译码 correction
  → CPA：{2'b00, sum_row_q} + {2'b00, carry_row_q} + correction + {17'b0, carry_in_q}
n+2：原输出寄存器输出 signed18 数据及 valid/mask/phase
```

各精度均为 PIPE_LATENCY=2，II=1。两条 CSA 行按位权对齐，零扩展后与 correction 和 carry_in 相加。
每 OC 的 CSA 数据寄存器声明为 33 bit，四个 OC 共 132 bit，另有一组共享的 4 bit CPA 模式和符号寄存器。实际 DFF 数量由综合决定。
CSA 捕获和输出捕获分别受对应流水级的 valid、OC mask 和 result mask 控制。
共享模式仅在 `in_valid && |(mask_in & result_mask_in)` 时更新，CPA correction 按 n+1 对齐后的结果级使能分发给 OC，不能使用下一笔输入的精度或符号标志。
RTL 共 14 个 ICG，分别控制主时钟、SRAM、精度与权重符号、三个 ACT bank、四个 CSA 和四个结果寄存器。至少有一个 OC 消费结果时才捕获本拍所需的 ACT，精度和权重符号也只在有消费且值变化时更新。请求标签和 SRAM Hold 按原请求推进。四个 OC 共用 ACT 选择译码，各 OC 用其 CSA 消费使能隔离 LUT 选择、权重预计算和符号取反。
输入沿把 `cim_ren`、`cim_oc_mask` 和 `cim_result_mask` 合成四位 `consume_in`。它直接驱动 CSA 时钟使能和 LUT 隔离，流水到 `consume_csa` 后驱动结果时钟使能。两级掩码在空拍清零，请求有效位和 OC 标签沿原来的流水传递。

## 文件与综合入口

- [MacroW8MainTreeCSA.sv](MacroW8MainTreeCSA.sv)：已抽取的固定 CSA，包含 543 个 FA 和 35 个逻辑门，绑定 HVT 标准单元。
- [MacroW8MainTreeCSA_golden.sv](MacroW8MainTreeCSA_golden.sv) 提供端口相同的数学模型供功能仿真。
- [MacroW8MainTree.sv](MacroW8MainTree.sv) 实现 33 位 CSA 输出寄存和最终 18 位 CPA。
- [preserve_csa.tcl](preserve_csa.tcl)：保护 CSA，保留 CPA 的优化空间。
- [check_csa.tcl](check_csa.tcl)：沿用上游脚本，检查 SingleMacro 的四个 CSA 核心的单元类型、数量和保护属性。
- [MacroWeightSRAM.sv](MacroWeightSRAM.sv)：无复位功能 SRAM，使用同步读出保持进行刷新/复用。综合可替换为 [blackbox/MacroWeightSRAM.sv](blackbox/MacroWeightSRAM.sv)，不能同时编译两个定义。
- [filelist.f](filelist.f) 包含固定 CSA 和 golden 仿真入口。固定 CSA 使用 check_csa.tcl 列出的 HVT 单元，综合 ICG 使用 SVT CKLNQD8BWP30P140。

在加载 Design Compiler 的环境，从仓库根目录运行：

```sh
dc_shell -f syn/script/dc_singlemacro.tcl
dc_shell -f syn/script/report_singlemacro_setup.tcl
```

综合使用当前生产 RTL 和 MBIST v3，标准单元为 TT85、3.2 ns，SRAM 使用 TT25 scalar .db。产物默认写到 syn/work/singlemacro_*。SINGLEMACRO_RUN_DIR 可指定输出目录，SINGLEMACRO_DDC 可为报告指定 DDC。报告先使用 DDC 约束，再单独导出端口到端口诊断。

## K=256 DW 映射

SingleMacro 使用完整的 256 bit/OC 权重行，W2/W4/W8 分别处理 128/64/32 个 ACT digit，ACT bank 捕获使能分别为 `111/011/001`。所有 16 个 physical pair 由 OC enable 控制，无 DW 专用 pair mask、模式寄存器或 correction 缩放。完整逻辑 pair 数为 64/32/16，修正量在第二拍按精度及符号译码。

Cluster 的 K=256 映射分别启用 2/4/8 个 Macro，按 ACT slot 路由完整槽，通过 OC、split 和 enable mask 控制参与计算、独立输出或归约。命令恢复 102 bit，SingleMacro 不再含 `cim_dw_compact` 端口。

## 本地无库仿真

[CSA golden model](MacroW8MainTreeCSA_golden.sv) 按 ACT 位权累加 64 个 unsigned9 query row。最大总和为 122640，拆成两条 16 位行和一个最低位。实际修正量在 CPA 拍加入。TB 使用独立整数点积检查结果，并检查 CPA 模式捕获、修正量公式及无空拍切换。

从仓库根目录运行：

```sh
python RTL/cluster/tb/py/run_sram_regression.py --csa-golden --full
```

`--csa-golden` 给 ModelSim 传入 `+define+MACRO_W8_CSA_GOLDEN`，由 `MacroW8MainTree` 选择所例化的模块。`sources.json` 记录编译清单中的两个 CSA 文件，`summary.log` 记录选中的模型。默认以及定义 `SYNTHESIS` 时都选固定门级树，展开和仿真需对应工艺单元模型。
