#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
references="$(yq -p toml -oy -r '.secrets[] | select(.provider == "automation") | .value' "${repo_dir}/fnox.toml")"
title="$(cut -d/ -f1 <<<"${references}" | sort -u)"
vault="$(yq -er '.onepassword.vaults.automation' "${repo_dir}/data/access.yaml")"

set --
while IFS= read -r reference; do
  set -- "$@" "${reference#*/}[password]="
done <<<"${references}"

items="$(op item list --format json --vault "${vault}")"
if ! printf '%s' "${items}" | jq -e --arg title "${title}" 'any(.[]; .title == $title)' >/dev/null; then
  op item create \
    --category "API Credential" \
    --title "${title}" \
    --vault "${vault}" \
    "notesPlain=Provider environment for the homelab OpenTofu stacks." \
    "$@" \
    >/dev/null
  echo "Created ${vault}/${title}. Populate every field before planning or applying."
  exit 0
fi

# Add only absent fields, empty, so existing values are never overwritten.
labels="$(op item get "${title}" --format json --vault "${vault}" | jq -r '.fields[].label')"
for field do
  shift
  grep -Fqx "${field%%\[*}" <<<"${labels}" || set -- "$@" "${field}"
done
if [ "$#" -eq 0 ]; then
  echo "${vault}/${title} has every field."
  exit 0
fi
op item edit "${title}" --vault "${vault}" "$@" >/dev/null
echo "Added $# empty fields to ${vault}/${title}. Populate them before planning or applying."
