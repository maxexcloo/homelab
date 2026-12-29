#!/usr/bin/env bash
# Runs an OpenTofu command in the named stacks, or in every stack in dependency order.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command="${1:?usage: run_tofu.sh COMMAND [STACK...] [OPTION...]}"
shift

# Later stacks read the outputs of earlier ones.
all_stacks=(cloud lan clusters)
stacks=()
while (($# > 0)) && [[ "$1" != -* ]]; do
  if [[ " ${all_stacks[*]} " != *" $1 "* ]]; then
    printf 'error: unknown stack %s; expected one of: %s\n' "$1" "${all_stacks[*]}" >&2
    exit 2
  fi
  stacks+=("$1")
  shift
done
if ((${#stacks[@]} == 0)); then
  stacks=("${all_stacks[@]}")
fi

for stack in "${stacks[@]}"; do
  if ((${#stacks[@]} > 1)); then
    printf '==> %s: tofu %s\n' "${stack}" "${command}" >&2
  fi
  TF_DATA_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/opentofu/homelab-${stack}" \
    tofu -chdir="${repo_dir}/stacks/${stack}" "${command}" "$@"
done
