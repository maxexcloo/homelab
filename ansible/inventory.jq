# Map machines, rendered files and tracked host files to an Ansible inventory.
# Base64 stops Ansible templating generated content.
$inventory[0].machines | with_entries(
  .key as $name | .value |= (
    (.sync.trees // []) as $trees |
    {
      ansible_host: .fqdn,
      ansible_user: .username,
      login_title,
      login_vault: $inventory[0].access.onepassword.vaults.homelab,
      managed_files: (
        (($hosts[0][$name].files // {}) + (.sync.files // {}) | map_values({content: (.content | @base64), mode, owner: (.user.name // "root")})) +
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
