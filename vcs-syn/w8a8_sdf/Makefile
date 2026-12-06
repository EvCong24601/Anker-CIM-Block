.DEFAULT_GOAL := help
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DELETE_ON_ERROR:

TB_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(TB_DIR)/../..)
CORNER ?= tt0p8v85c
CASE ?= 0
WORK_DIR ?= $(TB_DIR)/work
CLUSTER_MAPPED_DIR ?= $(REPO)/syn/artifacts/20261205_ssg0_mixed_4ns
ANKER_VERILOG_DIR ?= /lamport/shared/hzzhu/techlib/tn22ull/stdcell/TSMCHOME/digital/Front_End/verilog
PT_SHELL ?= pt_shell
VCS ?= vcs
PERL ?= perl

CORNERS := ssg0p72v0c tt0p8v85c
CASES := 0 1 2 3 4
ifeq ($(filter $(CORNER),$(CORNERS)),)
$(error Unsupported CORNER='$(CORNER)'; expected one of $(CORNERS))
endif
ifeq ($(filter $(CASE),$(CASES)),)
$(error Unsupported CASE='$(CASE)'; use make list)
endif

NETLIST := $(abspath $(CLUSTER_MAPPED_DIR))/cluster_top.syn.v
BUILD := $(abspath $(WORK_DIR))/$(CORNER)/build
RUN := $(abspath $(WORK_DIR))/$(CORNER)/case$(CASE)
SDF_SCRIPT := $(REPO)/pt/script/cluster_mixed_vt_sdf.tcl
STD_HVT := $(ANKER_VERILOG_DIR)/tcbn22ullbwp30p140hvt_110a/tcbn22ullbwp30p140hvt.v
STD_SVT := $(ANKER_VERILOG_DIR)/tcbn22ullbwp30p140_110a/tcbn22ullbwp30p140.v
STD_LVT := $(ANKER_VERILOG_DIR)/tcbn22ullbwp30p140lvt_110a/tcbn22ullbwp30p140lvt.v
TB_SOURCES := $(addprefix $(TB_DIR)/,cluster_pkg.sv hdsram256w512btop.sv tb_power.sv)
TB_INCLUDES := $(TB_DIR)/include/cluster_channel_driver.svh
SDF_BUILD := $(BUILD)$(if $(strip $(PT_SDF)),/external)
NORMALIZED_SDF := $(SDF_BUILD)/cluster_top.syn.sdf
SIMV := $(SDF_BUILD)/simv

.PHONY: help list sdf build run
help:
	@printf '%s\n' 'make list' 'make run CORNER=tt0p8v85c CASE=0' 'make run CORNER=ssg0p72v0c CASE=3 PT_SDF=/path/to/cluster_top.pt.sdf'

list:
	@printf '%s\n' '0  OS511 → OS128' '1  OS1 / WS64 ×64' '2  OS1 / WS1 / AS1 ×1024' '3  OS32 / WS16 ×128' '4  OS32 / AS16 ×128'

ifeq ($(strip $(PT_SDF)),)
RAW_SDF := $(BUILD)/cluster_top.pt.sdf
$(RAW_SDF): $(NETLIST) $(SDF_SCRIPT) $(REPO)/pt/script/cluster_mixed_vt_common.tcl
	mkdir -p "$(BUILD)"
	cd "$(BUILD)" && POWER_CORNER="$(CORNER)" CLUSTER_MAPPED_DIR="$(abspath $(CLUSTER_MAPPED_DIR))" \
		$(PT_SHELL) -f "$(SDF_SCRIPT)" > pt_sdf.log 2>&1
	grep -q '^PT_SDF_COMPLETE$$' "$(BUILD)/pt_sdf.log"
	test -s "$@"
else
RAW_SDF := $(abspath $(PT_SDF))
.PHONY: force_normalize
SDF_REFRESH := force_normalize
endif

$(NORMALIZED_SDF): $(RAW_SDF) $(TB_DIR)/normalize_pt_sram.pl $(SDF_REFRESH)
	mkdir -p "$(SDF_BUILD)"
	$(PERL) "$(TB_DIR)/normalize_pt_sram.pl" "$<" > "$@" 2> "$(SDF_BUILD)/sram_sdf_checks.log"
	test -s "$@"

$(SIMV): $(NORMALIZED_SDF) $(NETLIST) $(TB_SOURCES) $(TB_INCLUDES) $(STD_HVT) $(STD_SVT) $(STD_LVT)
	cd "$(SDF_BUILD)" && $(VCS) -full64 -sverilog -top tb_power -debug_access+all -debug_region+cell+lib \
		+neg_tchk -timescale=1ns/1ps '+incdir+$(TB_DIR)' \
		"$(TB_DIR)/cluster_pkg.sv" "$(TB_DIR)/hdsram256w512btop.sv" \
		"$(STD_HVT)" "$(STD_SVT)" "$(STD_LVT)" "$(NETLIST)" "$(TB_DIR)/tb_power.sv" \
		-o "$@" -l compile.log
	test -x "$@"

sdf: $(NORMALIZED_SDF)
build: $(SIMV)

run: $(NORMALIZED_SDF) $(SIMV)
	mkdir -p "$(RUN)"
	cd "$(RUN)" && rm -f sim.ok sdf_annotate.log && ln -sfn "$(NORMALIZED_SDF)" cluster_top.syn.sdf
	cd "$(RUN)" && "$(SIMV)" +P=5 +CASE=$(CASE) +FSDB="$(RUN)/compute.fsdb" +sdfverbose -l sim.log
	grep -q '^SDF end: tb_power.dut MAXIMUM' "$(RUN)/sim.log"
	grep -q '^PASS gate case=$(CASE) precision=5 ' "$(RUN)/sim.log"
	@annotation="$(RUN)/sdf_annotate.log"; if [ ! -s "$$annotation" ]; then annotation="$(SDF_BUILD)/sdf_annotate.log"; fi; \
		grep -Eq 'Total errors:.* 0$$' "$$annotation"
	test -s "$(RUN)/compute.fsdb" && test -s "$(RUN)/issue_windows.txt" && test -s "$(RUN)/window.txt"
	touch "$(RUN)/sim.ok"
