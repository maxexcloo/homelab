#!/usr/bin/env bash
set -euo pipefail
umask 077

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
access_path="${repo_dir}/data/access.yaml"
clusters_path="${repo_dir}/data/clusters.yaml"
kubeconfig_directory="${HOME}/.kube/homelab"
talosconfig_dest="${HOME}/.talos/config"

cluster_vault_prefix="$(yq -er '.onepassword.cluster_vault_prefix' "${access_path}")"

tmpdir="$(mktemp -d)"
trap 'rm -fr -- "${tmpdir}"' EXIT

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

get_note() {
  # Vault names containing colons cannot be used in op:// references.
  if ! op item get "$2" --format json --vault "$1" |
    jq -er '.fields[] | select(.id == "notesPlain") | .value | select(length > 0)' >"$3"; then
    printf 'Could not read %s from %s\n' "$2" "$1" >&2
    return 1
  fi
}

talosconfig_path=""

yq -r '.clusters | keys | .[]' "${clusters_path}" >"${tmpdir}/clusters"
echo "Fetching credentials from 1Password..."

while IFS= read -r cluster; do
  vault="${cluster_vault_prefix}$(printf '%s' "${cluster}" | tr '[:lower:]' '[:upper:]')"
  kube_file="${tmpdir}/${cluster}.kubeconfig"
  talos_file="${tmpdir}/${cluster}.talosconfig"

  echo "  - Fetching ${cluster} from vault '${vault}'..."

  get_note "${vault}" "Kubernetes Client Configuration" "${kube_file}"
  context="$(kubectl --kubeconfig "${kube_file}" config current-context)"
  if [[ "${context}" != "${cluster}" ]]; then
    kubectl --kubeconfig "${kube_file}" config rename-context "${context}" "${cluster}" >/dev/null
  fi

  get_note "${vault}" "Talos Client Configuration" "${talos_file}"
  talosctl --talosconfig "${talos_file}" config contexts >/dev/null
  if [[ -z "${talosconfig_path}" ]]; then
    talosconfig_path="${tmpdir}/talosconfig"
    if [[ -f "${talosconfig_dest}" ]]; then
      cp "${talosconfig_dest}" "${talosconfig_path}"
    else
      cp "${talos_file}" "${talosconfig_path}"
    fi
  fi
  TALOSCONFIG_SOURCE="${talos_file}" yq -i '.contexts = (.contexts + load(strenv(TALOSCONFIG_SOURCE)).contexts)' "${talosconfig_path}"
done <"${tmpdir}/clusters"

while IFS= read -r cluster; do
  kubeconfig_dest="${kubeconfig_directory}/${cluster}.yaml"
  install_config "${tmpdir}/${cluster}.kubeconfig" "${kubeconfig_dest}"
  echo "Updated ${kubeconfig_dest}"
done <"${tmpdir}/clusters"

if [[ -n "${talosconfig_path}" ]]; then
  install_config "${talosconfig_path}" "${talosconfig_dest}"
  echo "Updated ${talosconfig_dest}"
fi

if [[ -f "${talosconfig_dest}" ]]; then
  echo
  echo "Available talosctl contexts:"
  talosctl --talosconfig "${talosconfig_dest}" config contexts
fi
