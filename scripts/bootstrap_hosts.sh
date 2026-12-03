#!/usr/bin/env bash
set -euo pipefail

host="${usage_host?}"
machine="$(scripts/read_inventory.sh | jq -ce --arg host "$host" '
  .machines[$host] |
  select((.platform == "ucore" or .platform == "bazzite") and (.butane.trees | length > 0))
')" || { printf 'No bootstrap file trees for %s\n' "$host" >&2; exit 1; }
target="$(jq -r '"\(.username)@\(.fqdn)"' <<<"$machine")"
project="$(mktemp -d)"
trap 'rm -rf -- "$project"' EXIT

while IFS=$'\t' read -r tree destination; do
  while IFS= read -r -d '' entry; do
    file="${entry#*$'\t'}"
    path="${destination%/}/${file#"$tree"/}"
    case "${entry%% *}" in
      100644) mode=0644 ;;
      100755) mode=0755 ;;
      *) printf 'Unsupported bootstrap file: %s\n' "$file" >&2; exit 1 ;;
    esac
    mkdir -p "$project/files${path%/*}"
    cp "$file" "$project/files$path"
    jq -nr --arg path "$path" --arg mode "$mode" '
      "[bootstrap.files.\($path | @json)]",
      "mode = \($mode | @json)", "os = \"linux\"", "owner = \"root\"",
      "source = \(("./files" + $path) | @json)", ""
    ' >>"$project/mise.toml"
  done < <(git ls-files --stage -z -- "$tree")
done < <(jq -r '.butane.trees[] | [.local, .path] | @tsv' <<<"$machine")

set -- --host "$target" --source "$project" --only files
if [[ "${usage_apply:-false}" == true ]]; then
  set -- "$@" --yes
  if [[ "${usage_ask_sudo_password:-false}" == true ]]; then
    set -- "$@" --ask-sudo-password
  fi
  if [[ -n "${usage_sudo_askpass:-}" ]]; then
    set -- "$@" --sudo-askpass "$usage_sudo_askpass"
  fi
else
  set -- "$@" --dry-run
fi
mise bootstrap remote "$@"
