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

# Only apply may write to 1Password, using `Ops/Connect Token: OpenTofu Apply`,
# which only the desktop app can read. Fetching it here, inside `fnox exec`, stops
# fnox overwriting it with the host token.
if [[ "${command}" == apply ]]; then
  if ! write_token="$(env -u OP_CONNECT_HOST -u OP_CONNECT_TOKEN -u OP_SERVICE_ACCOUNT_TOKEN \
    op read "op://Ops/6fjubtdnrn5snrlxrnozotho3i/credential" </dev/null)" || [[ -z "${write_token}" ]]; then
    echo "error: could not read the 1Password Connect write token; applies run on the Mac with the 1Password desktop app unlocked" >&2
    exit 1
  fi
  export OP_CONNECT_TOKEN="${write_token}"
fi

for stack in "${stacks[@]}"; do
  if ((${#stacks[@]} > 1)); then
    printf '==> %s: tofu %s\n' "${stack}" "${command}" >&2
  fi
  TF_DATA_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/opentofu/homelab-${stack}" \
    tofu -chdir="${repo_dir}/stacks/${stack}" "${command}" "$@"
done
