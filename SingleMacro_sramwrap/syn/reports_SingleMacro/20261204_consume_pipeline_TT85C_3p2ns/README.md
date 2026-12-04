# SingleMacro OC 消费使能时序对照

`baseline/` 保存两级消费使能前移前的报告。`consume_pipeline/` 对应本地 `main` 提交 `b9ca9de` 中的 SingleMacro RTL。两组使用 Design Compiler U-2022.12、TT85 标准单元库、TT25 SRAM scalar 模型和 3.2 ns 周期。

最差内部 setup 余量由 +536.68 ps 提升至 +628.12 ps。两组最差 SRAM hold 均为 −116.33 ps。`input_to_clock_gates_*` 和 `input_to_consume_*` 在独立的端口诊断中按最大输入延迟 2.24 ns、最小输入延迟 0 ns 生成。Cluster 顶层需要按实际输入到达时间检查。

`timing_baseline.tcl` 和 `timing_consumer.tcl` 分别生成两组定向路径报告。运行前将 `ANKER_STA_SOURCE` 设为相应 RTL 工作树的根目录，`SINGLEMACRO_DDC` 设为该版本的 DDC 路径，然后从报告输出目录执行 `dc_shell -f`。`functional_regression.log` 记录对提交快照运行的 11 项 ModelSim 功能用例，使用算术 CSA 模型。
