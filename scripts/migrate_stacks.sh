#!/usr/bin/env bash
# Splits the single-root `homelab` state into the state each stack in stacks/ owns.
# Checks a local copy by default; --push writes the new stack states to GCS. The
# `homelab` state is only ever read. Delete this script after the migration.
set -euo pipefail
umask 077

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mode="${1:---check}"
if [[ "${mode}" != --check && "${mode}" != --push ]]; then
  echo "usage: migrate_stacks.sh [--check | --push]" >&2
  exit 2
fi

stacks=(cloud lan clusters)

# Instances of a resource that more than one stack declares. The rest of
# cloudflare_dns_record.managed goes to cloud.
clusters_instances=(
  'cloudflare_dns_record.managed["cluster/syd/public"]'
  'cloudflare_dns_record.managed["machine/neptune/public-a"]'
)

work_dir="$(mktemp -d)"
trap 'rm -rf -- "${work_dir}"' EXIT
mkdir "${work_dir}/local"

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# Each backend gets a directory without providers or resources.
open_backend() {
  mkdir "${work_dir}/$1"
  sed "s|prefix = .*|prefix = \"$2\"|" "${repo_dir}/stacks/cloud/backend.tf" >"${work_dir}/$1/backend.tf"
  remote "$1" init -input=false >/dev/null
}

remote() {
  local name="$1"
  shift
  TF_DATA_DIR="${work_dir}/${name}/.terraform" tofu -chdir="${work_dir}/${name}" "$@"
}

# Works on local state files, away from any configured backend.
local_state() {
  TF_DATA_DIR="${work_dir}/local/.terraform" tofu -chdir="${work_dir}/local" state "$@"
}

managed_addresses() {
  local_state list -state="$1" | { grep -v '^data\.' || true; } | sort
}

move() {
  local_state mv -backup="${work_dir}/mv.backup" -backup-out="${work_dir}/mv.backup-out" \
    -state="${work_dir}/remaining.tfstate" -state-out="${work_dir}/$1.tfstate" "$2" "$2" >/dev/null
}

# Compares objects by content without printing any of it.
managed_objects() {
  jq -cS '
    .resources[] | select(.mode == "managed") | . as $resource | .instances[] |
    {type: $resource.type, name: $resource.name, provider: $resource.provider, index_key, attributes, private, schema_version, provider_key}
  ' "$@" | sort
}

open_backend legacy homelab
remote legacy state pull >"${work_dir}/legacy.tfstate"
[[ -s "${work_dir}/legacy.tfstate" ]] || fail "the homelab state is empty"

if [[ "${mode}" == --push ]]; then
  backup_dir="${XDG_STATE_HOME:-${HOME}/.local/state}/homelab"
  backup_file="${backup_dir}/homelab-$(date +%Y%m%dT%H%M%S).tfstate"
  mkdir -p "${backup_dir}"
  cp "${work_dir}/legacy.tfstate" "${backup_file}"
  printf 'Backed up the homelab state to %s\n' "${backup_file}"
fi

cp "${work_dir}/legacy.tfstate" "${work_dir}/remaining.tfstate"
managed_addresses "${work_dir}/legacy.tfstate" >"${work_dir}/legacy.addresses"

for address in "${clusters_instances[@]}"; do
  grep -Fqx -- "${address}" "${work_dir}/legacy.addresses" || fail "not in the homelab state: ${address}"
  move clusters "${address}"
done

# Every other resource goes to the stack that declares it.
sed 's/\[.*//' "${work_dir}/legacy.addresses" | sort -u >"${work_dir}/legacy.resources"
while IFS= read -r resource; do
  declaration="resource \"${resource%%.*}\" \"${resource#*.}\" {"
  owners=()
  for stack in "${stacks[@]}"; do
    if grep -Fqxh -- "${declaration}" "${repo_dir}/stacks/${stack}"/*.tf; then
      owners+=("${stack}")
    fi
  done
  if [[ "${resource}" == cloudflare_dns_record.managed ]]; then
    owners=(cloud)
  fi
  ((${#owners[@]} == 1)) || fail "expected one stack to declare ${resource}, found ${#owners[@]}"
  move "${owners[0]}" "${resource}"
done <"${work_dir}/legacy.resources"

# Nothing left behind, duplicated or altered.
[[ -z "$(managed_addresses "${work_dir}/remaining.tfstate")" ]] || fail "resources remain unmapped"
for stack in "${stacks[@]}"; do
  managed_addresses "${work_dir}/${stack}.tfstate" >"${work_dir}/${stack}.addresses"
done
[[ -z "$(sort "${work_dir}"/{cloud,lan,clusters}.addresses | uniq -d)" ]] || fail "resources map to several stacks"
sort "${work_dir}"/{cloud,lan,clusters}.addresses | cmp -s - "${work_dir}/legacy.addresses" ||
  fail "the stack addresses differ from the homelab state"
managed_objects "${work_dir}/legacy.tfstate" >"${work_dir}/legacy.objects"
managed_objects "${work_dir}"/{cloud,lan,clusters}.tfstate | cmp -s - "${work_dir}/legacy.objects" ||
  fail "the stack objects differ from the homelab state"

printf 'Mapped all %d managed resources:\n' "$(wc -l <"${work_dir}/legacy.addresses")"
for stack in "${stacks[@]}"; do
  printf '  %-8s %4d\n' "${stack}" "$(wc -l <"${work_dir}/${stack}.addresses")"
done
printf 'Left out %d data sources, which the next plan reads again.\n' \
  "$(local_state list -state="${work_dir}/remaining.tfstate" | wc -l)"

# Inspect every destination before writing to any of them.
pending=()
for stack in "${stacks[@]}"; do
  open_backend "remote-${stack}" "homelab/${stack}"
  remote "remote-${stack}" state pull >"${work_dir}/remote-${stack}.tfstate"
  : >"${work_dir}/remote-${stack}.addresses"
  if [[ -s "${work_dir}/remote-${stack}.tfstate" ]]; then
    managed_addresses "${work_dir}/remote-${stack}.tfstate" >"${work_dir}/remote-${stack}.addresses"
  fi
  if [[ ! -s "${work_dir}/remote-${stack}.addresses" ]]; then
    pending+=("${stack}")
  elif cmp -s "${work_dir}/remote-${stack}.addresses" "${work_dir}/${stack}.addresses"; then
    printf 'homelab/%s already holds these resources; skipping it.\n' "${stack}"
  else
    fail "homelab/${stack} already holds different resources"
  fi
done

if [[ "${mode}" == --check ]]; then
  echo "Check only: nothing was written. Rerun with --push to write the stack states."
  exit 0
fi

# Pulls order check results randomly, so compare the version rather than the bytes.
[[ "$(remote legacy state pull | jq -c '[.lineage, .serial]')" == "$(jq -c '[.lineage, .serial]' "${work_dir}/legacy.tfstate")" ]] ||
  fail "the homelab state changed during the migration; rerun it"
((${#pending[@]} > 0)) || exit 0
for stack in "${pending[@]}"; do
  remote "remote-${stack}" state push "${work_dir}/${stack}.tfstate"
  remote "remote-${stack}" state pull >"${work_dir}/remote-${stack}.tfstate"
  managed_objects "${work_dir}/remote-${stack}.tfstate" >"${work_dir}/remote-${stack}.objects"
  managed_objects "${work_dir}/${stack}.tfstate" | cmp -s - "${work_dir}/remote-${stack}.objects" ||
    fail "homelab/${stack} does not match what was pushed"
  printf 'Pushed homelab/%s.\n' "${stack}"
done
