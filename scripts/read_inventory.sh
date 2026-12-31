#!/usr/bin/env bash
# Derives the shared inventory from data/ without OpenTofu. Its .inventory is
# committed as inventory.json, which OpenTofu and sibling repositories read.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../data"

# yq cannot encode the unsigned 64-bit limits in Talos node configuration.
# shellcheck disable=SC2016
yq -o=json -I=0 'del(.clusters[].nodes[].configuration) | {(filename | sub("\.yaml$", "")): .}' access.yaml clusters.yaml domains.yaml machines.yaml providers.yaml versions.yaml |
  jq -cSs --rawfile beszel_agent ../templates/hosts/beszel-agent.service '
    def title: gsub("(?<start>^|[^\\p{L}\\p{N}_])(?<letter>\\p{Ll})"; .start + (.letter | ascii_upcase));
    def one: if length > 1 then error("expected at most one value") else .[0] end;

    add |
    .access as $access | .versions as $versions | .providers.providers as $providers |
    .clusters.clusters as $clusters | .clusters.dataset_root as $dataset_root | .domains.domains.infrastructure as $domain |

    (.machines.machines | [to_entries[] | .key as $network | .value | to_entries[] | .key as $name | {
      ($name): (
        {name: ($name | title), services: {}, type: null} + .value + {network: $network} |
        .hostname = $name |
        .fqdn = "\($name).\($network).\($domain)" |
        .location = (if .type then "\(.network)-\(.hostname)" else .hostname end) |
        .login_title = (if .type then "\(.type | title): \(.fqdn)" else null end) |
        # Host sync and Ignition install these beside the machine trees.
        if any(.sync.units[]?; .name == "beszel-agent.service") then
          .location as $location |
          .sync.files["/etc/systemd/system/beszel-agent.service"] = {
            content: ($beszel_agent | sub("@SYSTEM_NAME@"; $location)),
            mode: "0644"
          }
        else . end
      )
    }] | add) as $machines |

    ([$machines[] | . as $machine | .services | to_entries[] | .key as $service | .value |
      (.hostname // if .dns_record then "\($service).\($machine.fqdn)" else $machine.fqdn end) as $hostname |
      {"\($machine.hostname)/\($service)": (. + {
        hostnames: [$hostname],
        machine: $machine.hostname,
        monitoring: (.monitoring // false),
        url: "\(.scheme)://\($hostname)\(if [.scheme, .port] | IN(["http", 80], ["https", 443]) then "" else ":\(.port)" end)\(.path // "")"
      } + if .dns_record then {hostname: $hostname} else {} end)}
    ] | add) as $services |

    {
      access: $access,
      inventory: {
        clusters: ($clusters | map_values(
          . as $cluster | [.nodes | keys[] | select($machines[.].services.s3.bucket)] as $backup_nodes | {
            backup_bucket: ($backup_nodes | map($machines[.].services.s3.bucket) | one),
            backup_endpoint: ($backup_nodes | map($services["\(.)/s3"].url) | one),
            dataset_root: $dataset_root,
            pod_subnet,
            public_node_private_ipv4: ($machines[.public_node] | .interfaces[0].address // .private_ipv4),
            storage_node: ([.nodes | to_entries[] | select(.value.container.datasets) | .key] | one),
            tailscale_ingress_target
          }
        )),
        control_d_profile: $providers.control_d.tailscale_profile,
        machines: ($machines | map_values({
          beszel: (.beszel // false),
          fqdn,
          location,
          login_title,
          monitoring: (.monitoring != false),
          name,
          network,
          platform,
          public_fqdn: (if .public_ipv4 or .public_ipv6 or .oci.assign_public_ip then "public.\(.fqdn)" else null end),
          tailscale: (.tailscale.enabled != false),
          type
        })),
        providers: ($providers | map_values(
          with_entries(select(.key | IN("group", "name", "url"))) +
          {monitoring: (.monitoring != false)} +
          if .dns then {dns: ({name: "\(.name) DNS", "query-name": $domain} + .dns)} else {} end
        )),
        services: $services,
        unifi_host: ([$machines[] | select(.platform == "unifi") | .fqdn] | one)
      },
      machines: $machines,
      versions: $versions
    }
  '
