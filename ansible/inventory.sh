#!/usr/bin/env bash
# Ansible dynamic inventory of every machine with generated files, trees or units.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

hosts="$(fnox exec -- scripts/run_tofu.sh output cloud -json hosts)"
inventory="$(scripts/read_inventory.sh)"
tracked="$(git ls-files --stage -z -- data/hosts | jq -Rsc '
  split("\u0000") | map(select(. != "") | capture("^(?<mode>\\d+) \\S+ \\d\t(?<source>.+)$"))
')"

# Base64 stops Ansible templating generated content.
jq -n --arg repository "${PWD}" --slurpfile hosts <(printf '%s' "${hosts}") \
  --slurpfile inventory <(printf '%s' "${inventory}") --slurpfile tracked <(printf '%s' "${tracked}") '
  $inventory[0].machines | with_entries(
    .key as $name | .value |= (
      (.sync.trees // []) as $trees |
      {
        ansible_host: .fqdn,
        ansible_user: .username,
        login_title,
        login_vault: $inventory[0].access.onepassword.vaults.homelab,
        managed_files: (
          ($hosts[0][$name].files // {} | map_values({content: (.content | @base64), mode, owner: (.user.name // "root")})) +
          ([$trees[] as $tree | $tracked[0][] | select(.source | startswith("\($tree.local)/")) | {
            ("\($tree.path | rtrimstr("/"))/\(.source[($tree.local | length) + 1:])"): {
              mode: ({"100644": "0644", "100755": "0755"}[.mode] // error("Unsupported host file: \(.source)")),
              owner: "root",
              source: "\($repository)/\(.source)"
            }
          }] | add // {})
        ),
        managed_units: (.sync.units // [])
      }
    )
  ) | map_values(select(.managed_files != {} or .managed_units != [])) |
  {_meta: {hostvars: .}, all: {hosts: keys}}
'
