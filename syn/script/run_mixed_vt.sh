#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
    echo "Usage: $0 NEW_RUN_DIRECTORY" >&2
    exit 2
fi

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
release="$repo/syn/artifacts/20261205_ssg0_mixed_4ns"
base=d2b6cfe5ae71835e51c53180ac2006ded2cc6914
command -v dc_shell >/dev/null
git -C "$repo" cat-file -e "$base^{commit}"
mkdir -- "$1"
run=$(cd -- "$1" && pwd)
snapshot="$run/source"

mkdir -p "$snapshot/syn/script"
git -C "$repo" archive "$base" RTL/cluster/rtl RTL/macro/rtl \
    SingleMacro_sramwrap/rtl/MacroClockGate.sv \
    SingleMacro_sramwrap/lib/hdsram256w512btop_tt_scalar.db |
    tar -xf - -C "$snapshot"
cd "$snapshot"
git apply "$release/cluster-phase-predecode.patch"
printf '%s\n' "$base" > "$run/source.rev"
cp "$repo/syn/mixed_vt_dc.setup" syn/
cp "$repo/syn/script/"{dc_singlemacro_ssg0_mixed.tcl,singlemacro_ssg0_mixed_libs.tcl,singlemacro_rtl.f,dc_cluster_ssg0_mixed.tcl,cluster_ssg0_4ns.sdc} syn/script/

export SINGLEMACRO_RUN_DIR="$run/macro_map"
export CLUSTER_SYN_STAGE=compile CLUSTER_SYN_RUN_ID=bare_ssg0_mixed_4ns
export CLUSTER_SINGLE_MACRO_NETLIST="$SINGLEMACRO_RUN_DIR/SingleMacro.syn.v"
mkdir "$run/dc-launch"
cd "$run/dc-launch"
dc_shell -no_log -f "$snapshot/syn/script/dc_singlemacro_ssg0_mixed.tcl" |
    tee "$run/SingleMacro.dc.log"
test -s "$CLUSTER_SINGLE_MACRO_NETLIST"
test -s "$SINGLEMACRO_RUN_DIR/SingleMacro.sdc"
dc_shell -no_log -f "$snapshot/syn/script/dc_cluster_ssg0_mixed.tcl" |
    tee "$run/cluster_top.dc.log"
mapped="$snapshot/syn/mapped/$CLUSTER_SYN_RUN_ID"
test -s "$mapped/cluster_top.syn.v"
test -s "$mapped/cluster_top.sdc"
cd "$run"
sha256sum "macro_map/SingleMacro.syn.v" "macro_map/SingleMacro.sdc" \
    "source/syn/mapped/$CLUSTER_SYN_RUN_ID/cluster_top.syn.v" \
    "source/syn/mapped/$CLUSTER_SYN_RUN_ID/cluster_top.sdc" > SHA256SUMS
