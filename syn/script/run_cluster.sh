#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
syn_dir=$(dirname -- "$script_dir")
export CLUSTER_SYN_STAGE=${1:-compile}
if (( $# > 1 )) || [[ $CLUSTER_SYN_STAGE != link && $CLUSTER_SYN_STAGE != compile ]]; then
    printf 'Usage: bash %s [link|compile]\n' "$0" >&2
    exit 2
fi

dc_shell=${DC_SHELL:-dc_shell}
if ! command -v "$dc_shell" >/dev/null; then
    printf 'Design Compiler shell unavailable: %s\n' "$dc_shell" >&2
    exit 127
fi

export CLUSTER_SYN_RUN_ID="$(date +%Y%m%d_%H%M%S)_$$"
log_dir="$syn_dir/log/$CLUSTER_SYN_RUN_ID"
work_dir="$syn_dir/work/$CLUSTER_SYN_RUN_ID"
mkdir -p -- "$log_dir" "$work_dir"
cd -- "$work_dir"
"$dc_shell" -f "$script_dir/dc_cluster.tcl" 2>&1 | tee "$log_dir/dc_cluster.log"
