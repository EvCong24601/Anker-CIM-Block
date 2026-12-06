# Cluster 混合 VT 综合网表与分析入口

此版本对应 2026 年 12 月 5 日 FICS 的 SingleMacro 综合作业 `123024` 和 Cluster 综合作业 `123025`。DC 使用 SSG 0.72 V / 0 °C 的 HVT、SVT、LVT 标准单元库及 TT 0.8 V / 25 °C 的 SRAM scalar 库。两级综合的时钟周期均为 4.000 ns，Cluster 输入和输出延迟分别为 2.8 ns 和 1.2 ns。Cluster 网表包含已映射的 SingleMacro 层次和 16 个外部 SRAM 实例。

- `cluster_top.syn.v` / `cluster_top.sdc` 来自同一次 Cluster DC 写出，供 PrimeTime 双角 STA 作业 `123481` 和 W8A8 双角 PTPX 使用。
- `SingleMacro.syn.v` / `SingleMacro.sdc` 来自作业 `123024`，这份 SingleMacro 网表是 Cluster 综合阶段的输入。
- `cluster-phase-predecode.patch` 记录 FICS 源码快照相对于 `d2b6cfe` 的 Cluster phase 预解码改动。复跑时将补丁应用到独立的源码快照。

在本目录运行 `sha256sum -c SHA256SUMS` 可核对 FICS 原始产物。复跑会在新的目录中生成产物和校验值，DC 网表及 SDC 的文件头含工具写出的时间戳。

## DC 复跑

在已加载 Design Compiler 2022.12 的 Linux 环境中运行。建议使用含 `d2b6cfe` 历史的完整 Git checkout，并给命令传入尚未创建的运行目录。

```bash
repo=$(git rev-parse --show-toplevel)
bash "$repo/syn/script/run_mixed_vt.sh" /scratch/wcwu/anker/mixed_vt_4ns_new
```

输出位于运行目录的 `macro_map/`、`source/syn/mapped/bare_ssg0_mixed_4ns/` 和 `source/syn/report/bare_ssg0_mixed_4ns/`。若标准单元库的 NLDM 根路径与 FICS 不同，可设置 `ANKER_NLDM_DIR`，DC、PT 和 PTPX 均读取该变量。

## PrimeTime 和 PTPX

双角 W8A8 的 [DC、STA、PTPX 报告和最终功耗表](reports/README.md) 与[带 SDF 的门级 testbench 和 Makefile](../../../vcs-syn/w8a8_sdf/README.md) 均随此网表归档。

在加载 PrimeTime 2022.12 后，从各自独立的输出目录运行。先在 Git checkout 内设置 `repo=$(git rev-parse --show-toplevel)`。以下入口接受 `POWER_CORNER=tt0p8v85c` 或 `POWER_CORNER=ssg0p72v0c`，默认读取本目录的归档产物。设置 `CLUSTER_MAPPED_DIR` 可改用复跑产生的配套网表和 SDC。

```bash
# Setup STA，沿用原生 4.0 ns SDC 的时序约束
POWER_CORNER=tt0p8v85c pt_shell -f "$repo/pt/script/cluster_mixed_vt_sta.tcl"

# 为门级仿真导出 PT SDF，沿用该批 GLS 的 4.0 ns、0 ns 输入延迟配置
POWER_CORNER=tt0p8v85c pt_shell -f "$repo/pt/script/cluster_mixed_vt_sdf.tcl"

# 用现有 250 MHz 门级活动波形跑 time-based power
POWER_CORNER=tt0p8v85c CASE_DIR=/absolute/path/to/case/activity \
    pt_shell -f "$repo/ptpx/cluster_mixed_vt_power.tcl"
```

STA 与 PTPX 将 DC SDC 中 102 个 `cmd_i` 字段约束映射到 PrimeTime 的 packed 端口，转换后的 SDC 写在当前运行目录。PTPX 从 `CASE_DIR` 读取 `compute.fsdb`（scope 为 `tb_power/dut`）及 `issue_windows.txt`。使用 `POWER_WINDOWS_FILE` 可指定分片窗口，文件每行依次为起始 ns、结束 ns、SRAM bank 读次数。PTPX 只写报告，`sram_read.rpt` 按双角 W8A8 汇总所用的 12.0 / 10.5 fJ 每 bit 分别给出 TT85 / SSG0 SRAM 读功耗估计。
