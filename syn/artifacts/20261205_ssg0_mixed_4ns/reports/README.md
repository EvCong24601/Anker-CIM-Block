# 混合 VT Cluster 双角 W8A8 报告

使用本归档的 d2b6cfe 混合 VT Cluster 网表、4.0 ns 时钟和两个工艺角。门级仿真使用每个角的 PrimeTime SDF，PTPX 读取有效 issue 窗口的门级活动。每角五个用例均通过功能检查，PTPX 汇总完整。

- **DC**　[SingleMacro](dc/SingleMacro/) 来自 FICS 123024，[Cluster](dc/cluster/) 来自 FICS 123025。[VT 实例数](dc/mixed_vt_inventory.tsv) 给出两级网表的单元构成。
- **PrimeTime**　[SSG 0.72 V、0 °C](pt/ssg0p72v0c/) 和 [TT 0.80 V、85 °C](pt/tt0p8v85c/) 的 250 MHz STA 来自 FICS 123481。setup WNS 分别为 +1.221 ps 和 +552.261 ps。
- **PTPX**　[最终汇总](ptpx/evidence/suite_results.tsv) 来自 FICS 123314。[SSG 原始报告](ptpx/ssg0p72v0c.raw_reports.tar.gz) 和 [TT 原始报告](ptpx/tt0p8v85c.raw_reports.tar.gz) 各含 39 个计入汇总的功耗窗口及其活动、层次和功耗检查报告。[作业清单](ptpx/evidence/jobs.tsv) 和各用例的窗口、SDF 仿真摘录在 evidence 目录。
- **对照表**　[最终 Excel](Cluster_d2b6cfe_W8A8_双角功耗与能效_含SingleMacro.xlsx) 收录 Cluster、Macro 0–3、STA 和[旧版 119287_1_1314 的 TT 带 SDF 基线](ptpx/prior_tt_119287_1_1314.tsv)，两版按相同有效窗口计算。

Excel 与最终 PTPX 汇总按 SSG 10.5 fJ/bit、TT 12 fJ/bit 估算 SRAM 读动态功耗，各次物理 bank 读计 512 bit。TOPS/W 的分母为 PTPX 功耗加这项 SRAM 读功耗。原始分片中的 sram_read.rpt 保留当时脚本按 12 fJ/bit 得到的值，SSG 统一以最终汇总和 Excel 为准。
