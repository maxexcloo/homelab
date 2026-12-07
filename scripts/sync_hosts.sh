#!/usr/bin/env bash
set -euo pipefail
umask 077

record_file() {
  jq -nc --arg path "$1" --arg mode "$2" --arg owner "$3" '{path: $path, mode: $mode, owner: $owner}'
}

hosts_json="$(fnox exec -- tofu output -json hosts)"
inventory="$(scripts/read_inventory.sh)"
generated_hosts="$(jq -c 'keys' <<<"${hosts_json}")"
targets="$(jq -c --argjson generated "${generated_hosts}" '
  .machines | with_entries(select(
    (.key as $host | $generated | index($host) != null) or
    (.value.butane.trees | length > 0) or (.value.butane.units | length > 0) or
    (.value.retired_files | length > 0)
  ))
' <<<"${inventory}")"

# Mise quotes the variadic arguments for the shell.
eval "set -- ${usage_host:-}"
if (($# == 0)); then
  while IFS= read -r host; do set -- "$@" "${host}"; done < <(jq -r 'keys[]' <<<"${targets}")
fi
for host; do
  if ! jq -e --arg host "${host}" 'has($host)' <<<"${targets}" >/dev/null; then
    echo "No sync target named ${host}" >&2
    exit 1
  fi
done

temporary_directory="$(mktemp -d)"
trap 'rm -rf -- "${temporary_directory}"' EXIT
failed=()
for host; do
  machine="$(jq -c --arg host "${host}" '.[$host]' <<<"${targets}")"
  destination="$(jq -r '"\(.username)@\(.fqdn)"' <<<"${machine}")"
  generated="$(jq -c --arg host "${host}" '.[$host].files // {}' <<<"${hosts_json}")"
  project="${temporary_directory}/${host}"
  mkdir -p "${project}/files"
  : >"${project}/entries"
  while IFS=$'\t' read -r path mode owner; do
    mkdir -p "${project}/files${path%/*}"
    jq -j --arg path "${path}" '.[$path].content' <<<"${generated}" >"${project}/files${path}"
    record_file "${path}" "${mode}" "${owner}" >>"${project}/entries"
  done < <(jq -r 'to_entries[] | [.key, .value.mode, (.value.user.name // "root")] | @tsv' <<<"${generated}")

  while IFS=$'\t' read -r tree path; do
    while IFS= read -r -d '' entry; do
      file="${entry#*$'\t'}"
      target="${path%/}/${file#"${tree}"/}"
      case "${entry%% *}" in
        100644) mode=0644 ;;
        100755) mode=0755 ;;
        *) echo "Unsupported host file: ${file}" >&2; exit 1 ;;
      esac
      mkdir -p "${project}/files${target%/*}"
      cp "${file}" "${project}/files${target}"
      record_file "${target}" "${mode}" root >>"${project}/entries"
    done < <(git ls-files --stage -z -- "${tree}")
  done < <(jq -r '.butane.trees[]? | [.local, .path] | @tsv' <<<"${machine}")

  retired="$(jq -c '.retired_files // []' <<<"${machine}")"
  present="$(jq -sc --argjson retired "${retired}" '
    reduce .[] as $file ({}; .[$file.path] = $file) | delpaths($retired | map([.])) | [.[]]
  ' "${project}/entries")"
  rm "${project}/entries"
  jq -r '.[].path' <<<"${present}" >"${project}/paths"
  {
    jq -r '.[] | "[bootstrap.files.\(.path | @json)]", "mode = \(.mode | @json)", "owner = \(.owner | @json)", "source = \(("./files" + .path) | @json)", ""' <<<"${present}"
    jq -r '.[] | "[bootstrap.files.\(. | @json)]", "state = \"absent\"", ""' <<<"${retired}"
    jq -r '.butane.units[]? | "[bootstrap.services.\(.name | @json)]", "enabled = \(.enabled)", "state = \((if .enabled then "running" else "stopped" end) | @json)", "on_change = \"none\"", ""' <<<"${machine}"
    cat <<'TOML'
[tasks.bootstrap]
run = '''
set -eu
if [ -f preview ]; then
  exec "{{ mise_bin }}" bootstrap --only files,services --dry-run
fi
while IFS= read -r path; do
  parent="${path%/*}"
  if [ ! -d "$parent" ]; then sudo install -d -- "$parent"; fi
done < paths
files_changed=false
"{{ mise_bin }}" bootstrap files status --missing >/dev/null || files_changed=true
"{{ mise_bin }}" bootstrap files apply --yes
if [ -s paths ] && selinuxenabled; then sudo restorecon -f paths; fi
if "$files_changed"; then sudo systemctl daemon-reload; fi
"{{ mise_bin }}" bootstrap services apply --yes
'''
TOML
  } >"${project}/mise.toml"

  options=(--host "${destination}" --source "${project}" --only task --yes)
  if [[ "${usage_dry_run:-false}" == true ]]; then touch "${project}/preview"; fi
  if [[ -n "${usage_sudo_askpass:-}" ]]; then
    options+=(--sudo-askpass "${usage_sudo_askpass}")
  else
    options+=(--ask-sudo-password)
  fi
  if ! mise bootstrap remote "${options[@]}"; then failed+=("${host}"); fi
done

if ((${#failed[@]})); then
  echo "Not synced: ${failed[*]}" >&2
  exit 1
fi
