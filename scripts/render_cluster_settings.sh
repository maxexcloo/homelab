#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_directory="${1:?usage: render_cluster_settings.sh OUTPUT_DIRECTORY}"
inventory_path="${repo_dir}/inventory.json"
clusters="$(yq -r -N '.clusters | keys | .[]' "${inventory_path}")"
if [[ -z "${clusters}" ]]; then
  exit 0
fi

while IFS= read -r cluster; do
  settings="$(CLUSTER_NAME="${cluster}" yq -oy -P '
    {
      "apiVersion": "kustomize.config.k8s.io/v1alpha1",
      "kind": "Component",
      "patches": [{
        "patch": ({
          "apiVersion": "kustomize.toolkit.fluxcd.io/v1",
          "kind": "Kustomization",
          "metadata": {"name": "_"},
          "spec": {"postBuild": {"substitute": (
            pick(["control_d_profile", "unifi_host"]) +
            (.clusters[strenv(CLUSTER_NAME)] | pick([
              "backup_bucket", "backup_endpoint", "dataset_root", "pod_subnet",
              "public_node_private_ipv4", "storage_node", "tailscale_ingress_target"
            ])) +
            # Base64 fits ConfigMap binaryData without quoting.
            {"homelab_inventory": (to_json(0) | sub("\n$", "") | @base64)} | sort_keys(.)
          )}}
        } | to_yaml | sub("\n$", "")),
        "target": {
          "group": "kustomize.toolkit.fluxcd.io",
          "kind": "Kustomization",
          "name": "(apps|automation|platform)"
        }
      }]
    } | .patches[].patch style="literal"
  ' "${inventory_path}")"
  mkdir -p "${output_directory}/${cluster}/settings"
  printf '%s\n' "${settings}" >"${output_directory}/${cluster}/settings/kustomization.yaml"
done <<<"${clusters}"
