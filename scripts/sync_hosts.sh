#!/usr/bin/env bash
# Syncs generated files, host trees and units for all targets or the named hosts.
set -euo pipefail

# Runs as root on the host from the uploaded staging directory.
install_files() {
  local changed=false owner path paths

  cd "$(dirname "${BASH_SOURCE[0]}")/root"
  paths="$(find . -type f)"
  while IFS= read -r path; do
    [[ -n "${path}" ]] || continue
    path="${path#.}"
    owner="$(jq -r --arg path "${path}" '.[$path] // "root"' ../owners)"
    if ! cmp -s ".${path}" "${path}" || [[ "$(stat -c %a ".${path}")" != "$(stat -c %a "${path}")" || "${owner}" != "$(stat -c %U "${path}")" ]]; then
      echo "Changed ${path}"
      install -D -Z -o "${owner}" -m "$(stat -c %a ".${path}")" ".${path}" "${path}"
      changed=true
    fi
  done <<<"${paths}"

  while IFS= read -r path; do
    if [[ -e "${path}" || -L "${path}" ]]; then
      rm -- "${path}"
      echo "Removed ${path}"
      changed=true
    fi
  done <../retired-files

  if [[ "${changed}" == true ]]; then
    systemctl daemon-reload
  else
    echo "Files up to date"
  fi

  while IFS=$'\t' read -r unit enabled; do
    if [[ "${enabled}" == true ]]; then
      systemctl enable --now "${unit}"
    else
      systemctl disable --now "${unit}"
    fi
  done <../units
}

if [[ "${1:-}" == "--install" ]]; then
  install_files
  exit
fi

hosts_json="$(fnox exec -- tofu output -json hosts)"
inventory_json="$(scripts/read_inventory.sh)"
generated_hosts="$(jq -c 'keys' <<<"${hosts_json}")"
sync_targets="$(jq -c --argjson generated_hosts "${generated_hosts}" '
  .machines | with_entries(
    select(
      .key as $name |
      ($generated_hosts | index($name) != null) or
      ((.value.butane.trees // []) | length > 0) or
      ((.value.butane.units // []) | length > 0) or
      ((.value.retired_files // []) | length > 0)
    ) |
    .value |= "\(.username)@\(.fqdn)"
  )
' <<<"${inventory_json}")"
staging_root="$(mktemp -d)"
trap 'rm -rf -- "${staging_root}"' EXIT

if (($# == 0)); then
  names="$(jq -r 'keys[]' <<<"${sync_targets}")"
  while IFS= read -r name; do
    [[ -n "${name}" ]] || continue
    set -- "$@" "${name}"
  done <<<"${names}"
fi

skipped=()
for name in "$@"; do
  address="$(jq -er --arg name "${name}" '.[$name] // error("No sync target named \($name)")' <<<"${sync_targets}")"
  files="$(jq -c --arg name "${name}" '.[$name].files // {}' <<<"${hosts_json}")"
  staging="${staging_root}/${name}"
  mkdir -p "${staging}/root"
  cp "${BASH_SOURCE[0]}" "${staging}/sync_hosts.sh"
  jq 'with_entries(.value = (.value.user.name // "root"))' <<<"${files}" >"${staging}/owners"
  jq -r --arg name "${name}" '.machines[$name].retired_files[]?' <<<"${inventory_json}" >"${staging}/retired-files"
  jq -r --arg name "${name}" '.machines[$name].butane.units[]? | [.name, .enabled] | @tsv' <<<"${inventory_json}" >"${staging}/units"

  file_entries="$(jq -r 'to_entries[] | [.key, .value.mode] | @tsv' <<<"${files}")"
  while IFS=$'\t' read -r path mode; do
    [[ -n "${path}" ]] || continue
    mkdir -p "$(dirname "${staging}/root${path}")"
    jq -j --arg path "${path}" '.[$path].content' <<<"${files}" >"${staging}/root${path}"
    chmod "${mode}" "${staging}/root${path}"
  done <<<"${file_entries}"

  tree_entries="$(jq -r --arg name "${name}" '.machines[$name].butane.trees[]? | [.local, .path] | @tsv' <<<"${inventory_json}")"
  while IFS=$'\t' read -r source path; do
    [[ -n "${source}" ]] || continue
    mkdir -p "${staging}/root${path}"
    cp -R "${source}/." "${staging}/root${path}/"
  done <<<"${tree_entries}"

  echo "Syncing ${name}" >&2
  if ! remote_staging="$(COPYFILE_DISABLE=1 tar --no-xattrs -C "${staging}" -cf - . |
    ssh -o ConnectTimeout=5 "${address}" "sh -c '
      set -eu
      mkdir -p .cache
      staging=\$(mktemp -d .cache/homelab-sync.XXXXXXXX)
      if tar --no-overwrite-dir -xpf - -C \"\$staging\"; then
        printf \"%s\\n\" \"\$staging\"
      else
        rm -rf -- \"\$staging\"
        exit 1
      fi
    '")"; then
    skipped+=("${name}")
    continue
  fi
  # Runs through bash, as login shells may be fish.
  if ! ssh -t "${address}" bash -c "'sudo bash \"\$1/sync_hosts.sh\" --install; status=\$?; rm -rf -- \"\$1\"; exit \"\$status\"' bash $(printf '%q' "${remote_staging}")"; then
    skipped+=("${name}")
  fi
done

if ((${#skipped[@]} > 0)); then
  echo "Not synced: ${skipped[*]}" >&2
  exit 1
fi
