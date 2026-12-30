# AGENTS.md

## Scope & Boundaries

Owns homelab infrastructure, host provisioning (OS, hardware, access, network
and boot settings), Kubernetes cluster substrate and Gatus
(`status.excloo.com`). Sibling ownership: `kubelab` owns Flux-reconciled
Kubernetes API resources, `bluemax` owns OS packages and image defaults, and
`dotfiles` owns user configuration, application runtimes and rootless ingress.

OpenTofu stacks in `stacks/` apply locally in order:
`cloud`, `lan`, `clusters`. CI validates and deploys Gatus.

## Invariants

- `scripts/read_inventory.sh` derives `inventory.json` for OpenTofu;
  regenerate with `hk fix`.
- Machine `butane` is install-only; Ansible manages `sync` and Mercury's
  rootful Connect Quadlets.
- Installable Ignition must derive the `core` password hash from the machine's
  1Password login. Never install `--check` output: it locks the
  password and the image disables passwordless sudo.
- `fnox.toml` and `scripts/setup_opentofu_item.sh` own the `Automation/OpenTofu: Homelab`
  credential item; OpenTofu never manages it. Resolve credentials only inside
  Mise tasks with `fnox exec`.
- `stacks/cloud` writes Gatus credentials as Actions secrets; CI never reads
  1Password.
- Generated host credential files use mode `0600` and declare `user` metadata
  when read by a service user.
- Keep consumer settings beside their owner in `data/` without app-name
  wrappers; Homepage UI belongs in `kubelab`.

## OpenTofu & State Safety

- `mise run plan [stack]` is read-only.
- Stacks read only earlier stacks' outputs and share `modules/inventory`.
- Keep temporary `moved`, `removed` and `import` blocks in the stack's
  `migrations.tf`; remove once verified.
- Commit `.terraform.lock.hcl` with `darwin_arm64` and `linux_amd64` checksums.
- Adopt existing TrueNAS resources without altering live ACLs, case
  sensitivity, quotas, share identities or backup schedules; leave system
  datasets, app-managed children and replication receivers native. Never let
  routine destroys reset Talos nodes or retained substrate.
- Title 1Password items `<Kind>: <Subject>`: untagged in `Homelab`;
  `Platform: <Subject>` in cluster vaults, with only the configured
  ownership tag and no cluster name. Use plain `password` for
  managed secrets; `password_wo` with constant `password_wo_version = 1`
  only for ephemeral `random_password` values.

## Pending Updates

A full update check installs nothing and covers:

- **Home Assistant**: every update entity.
- **Hosts**: every machine in `data/machines.yaml` not covered elsewhere,
  including staged `bluemax` images, containers, Flatpaks, side-loaded
  binaries and device firmware. Wake Mars through Home Assistant and also check
  its AppImages against their dotfiles pins, Steam, the game launchers, game
  mods and the distrobox.
- **Platforms**: Talos, Kubernetes, TrueNAS and its apps, and UniFi.
- **Renovate**: open update PRs and dependency dashboards.
- **TRMNL Panels**: firmware, using `mise run upload --check` in
  `~/Projects/trmnl-builds`.
