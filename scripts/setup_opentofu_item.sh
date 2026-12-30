#!/usr/bin/env bash
set -euo pipefail

title="OpenTofu: Homelab"

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
references="$(yq -p toml -oy -r '.secrets[] | select(.provider == "automation") | .value' "${repo_dir}/fnox.toml")"
configured_id="$(cut -d/ -f1 <<<"${references}" | sort -u)"
vault="$(yq -er '.onepassword.vaults.automation' "${repo_dir}/data/access.yaml")"

set --
while IFS= read -r reference; do
  set -- "$@" "${reference#*/}[password]="
done <<<"${references}"

# The configured ID finds the item under any title; the title finds one created
# before fnox.toml was updated.
items="$(op item list --format json --vault "${vault}")"
id="$(printf '%s' "${items}" | jq -r --arg id "${configured_id}" --arg title "${title}" \
  '(map(select(.id == $id)) + map(select(.title == $title)))[0].id // ""')"
if [ -z "${id}" ]; then
  id="$(op item create \
    --category "API Credential" \
    --format json \
    --title "${title}" \
    --vault "${vault}" \
    "notesPlain=Provider environment for the homelab OpenTofu stacks." \
    "$@" | jq -er '.id')"
  echo "Created ${vault}/${title}. Replace ${configured_id} with ${id} in fnox.toml, then populate every field before planning or applying."
  exit 0
fi
if [ "${id}" != "${configured_id}" ]; then
  echo "error: replace ${configured_id} with ${id}, the ID of ${vault}/${title}, in fnox.toml" >&2
  exit 1
fi

# Add only absent fields, empty, so existing values are never overwritten.
labels="$(op item get "${id}" --format json --vault "${vault}" | jq -r '.fields[].label')"
for field do
  shift
  grep -Fqx "${field%%\[*}" <<<"${labels}" || set -- "$@" "${field}"
done
if [ "$#" -eq 0 ]; then
  echo "${vault}/${title} has every field."
  exit 0
fi
op item edit "${id}" --vault "${vault}" "$@" >/dev/null
echo "Added $# empty fields to ${vault}/${title}. Populate them before planning or applying."
