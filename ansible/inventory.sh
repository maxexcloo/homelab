#!/usr/bin/env bash
# Ansible dynamic inventory of every machine with generated files, trees or units.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

hosts="$(fnox exec -- scripts/run_tofu.sh output cloud -json hosts)"
inventory="$(scripts/read_inventory.sh)"
tracked="$(git ls-files --stage -z -- data/hosts | jq -Rsc '
  split("\u0000") | map(select(. != "") | capture("^(?<mode>\\d+) \\S+ \\d\t(?<source>.+)$"))
')"

jq -n --arg repository "${PWD}" --slurpfile hosts <(printf '%s' "${hosts}") \
  --slurpfile inventory <(printf '%s' "${inventory}") --slurpfile tracked <(printf '%s' "${tracked}") \
  --from-file ansible/inventory.jq
