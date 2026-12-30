#!/usr/bin/env bash
set -euo pipefail
umask 077

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
access_path="${repo_dir}/data/access.yaml"
inventory_path="${repo_dir}/inventory.json"
kubeconfig_directory="${HOME}/.kube/homelab"
talosconfig_dest="${HOME}/.talos/config"

cluster_vault_prefix="$(yq -er '.onepassword.cluster_vault_prefix' "${access_path}")"

temporary_directory="$(mktemp -d)"
trap 'rm -rf -- "${temporary_directory}"' EXIT

mkdir -p "${kubeconfig_directory}" "${HOME}/.talos"
chmod 700 "${kubeconfig_directory}" "${HOME}/.talos"

install_config() {
  local source="$1"
  local destination="$2"

  if [[ -f "${destination}" ]]; then
    install -m 600 "${destination}" "${destination}.bak"
  fi
  install -m 600 "${source}" "${destination}"
}

# Secret references reject the colon in item titles, so notes are read by title.
read_note() {
  op item get "$1" --fields label=notesPlain --format json --vault "$2" | jq -er '.value'
}

talosconfig_path=""

yq -r '.clusters | keys | .[]' "${inventory_path}" >"${temporary_directory}/clusters"
echo "Fetching credentials from 1Password..."

while IFS= read -r cluster; do
  vault="${cluster_vault_prefix}$(printf '%s' "${cluster}" | tr '[:lower:]' '[:upper:]')"
  kube_file="${temporary_directory}/${cluster}.kubeconfig"
  talos_file="${temporary_directory}/${cluster}.talosconfig"

  echo "  - Fetching ${cluster} from vault '${vault}'..."

  read_note "Platform: Kubernetes Client Configuration" "${vault}" >"${kube_file}"
  context="$(kubectl --kubeconfig "${kube_file}" config current-context)"
  if [[ "${context}" != "${cluster}" ]]; then
    kubectl --kubeconfig "${kube_file}" config rename-context "${context}" "${cluster}" >/dev/null
  fi

  read_note "Platform: Talos Client Configuration" "${vault}" >"${talos_file}"
  talosctl --talosconfig "${talos_file}" config contexts >/dev/null
  if [[ -z "${talosconfig_path}" ]]; then
    talosconfig_path="${temporary_directory}/talosconfig"
    if [[ -f "${talosconfig_dest}" ]]; then
      cp "${talosconfig_dest}" "${talosconfig_path}"
    else
      cp "${talos_file}" "${talosconfig_path}"
    fi
  fi
  TALOSCONFIG_SOURCE="${talos_file}" yq -i '.contexts = (.contexts + load(strenv(TALOSCONFIG_SOURCE)).contexts)' "${talosconfig_path}"
done <"${temporary_directory}/clusters"

while IFS= read -r cluster; do
  kubeconfig_dest="${kubeconfig_directory}/${cluster}.yaml"
  install_config "${temporary_directory}/${cluster}.kubeconfig" "${kubeconfig_dest}"
  echo "Updated ${kubeconfig_dest}"
done <"${temporary_directory}/clusters"

if [[ -n "${talosconfig_path}" ]]; then
  install_config "${talosconfig_path}" "${talosconfig_dest}"
  echo "Updated ${talosconfig_dest}"
fi

if [[ -f "${talosconfig_dest}" ]]; then
  echo
  echo "Available talosctl contexts:"
  talosctl --talosconfig "${talosconfig_dest}" config contexts
fi
