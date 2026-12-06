# W8A8 带 SDF 的 Cluster 门级仿真

此目录归档 FICS 123264 和 123266 使用的 testbench、SRAM 仿真模型、SDF 转换脚本和 Makefile。testbench 以 4 ns 时钟驱动已映射的 Cluster，并以 MAXIMUM 模式将 SDF 反标到 tb_power.dut。五个用例均运行 W8A8，启用 Macro 0–3。

在 Linux 环境加载 Synopsys PrimeTime PX、VCS 和 Verdi 后，从此目录运行。

```bash
make list
make run CORNER=tt0p8v85c CASE=0
make run CORNER=ssg0p72v0c CASE=3
```

Makefile 从仓库的混合 VT 网表导出对应角的 PrimeTime SDF，转换 SRAM 条件检查并编译 VCS。可设置 PT_SDF 为已有的原始 .pt.sdf 路径，或设置 CLUSTER_MAPPED_DIR 使用独立的同版本综合网表目录。ANKER_VERILOG_DIR 和 ANKER_NLDM_DIR 分别指定标准单元仿真库和 NLDM 库目录。WORK_DIR 指定运行目录。

每个用例在 work/工艺角/case编号 下生成仿真日志、SDF 注释检查、有效窗口和供 PTPX 读取的活动 FSDB。通过功能检查且 SDF 注释错误数为零后写出 sim.ok。实际运行的输入文件校验值见 SHA256SUMS，[双角仿真和功耗报告](../../syn/artifacts/20261205_ssg0_mixed_4ns/reports/README.md) 随网表归档。
