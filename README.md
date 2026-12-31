# Homelab

OpenTofu configuration for my homelab: infrastructure, host configuration and the
substrate the Kubernetes clusters run on. Kubernetes resources live in
`kubelab`, where Flux reconciles them.

## Setup

Install the [shared Mise configuration](https://github.com/maxexcloo/dotfiles#shared-tools--tasks)
and the 1Password desktop app with its CLI integration, then run:

```shell
mise trust
mise run setup
mise run check
```

Setup creates the `Automation/OpenTofu: Homelab` credential item if missing; set
the ID it prints in `fnox.toml`, fill in the fields and rerun setup.
`truenas_connections` is a JSON map keyed by machine name with each TrueNAS
API's `api_key` and `url`. `github_token` is a fine-grained GitHub token limited
to this repository with **Secrets: Read and write**; renew it before it expires,
or `cloud` plans fail.

The `Homelab` and cluster vaults hold only items OpenTofu or the cluster
reconciler creates. Hand-made items go in `Automation` when a token reads them
and in `Ops` otherwise; grant `Ops` to no Connect token or service account.

## Usage

Run `mise tasks` for the full task list. Common workflows:

| Task                                        | Purpose                                       |
| ------------------------------------------- | --------------------------------------------- |
| `mise run plan` / `mise run apply [stack]`  | Preview or apply local infrastructure changes |
| `mise run check`                            | Validate config and generated files           |
| `mise run gatus:render`                     | Render the Gatus status page configuration    |
| `mise run init:offline`                     | Initialise providers without credentials      |
| `mise run hosts:ignition [host...]`         | Render host installation Ignition files       |
| `mise run oci:image <cluster-or-image-url>` | Download a Talos OCI installation image       |
| `mise run sync:clusters`                    | Sync Kubernetes & Talos client configs        |
| `mise run sync:hosts [host...]`             | Sync host files & services with Ansible       |
| `mise run sync:ssh`                         | Install configured SSH aliases                |

After a provider update, run `mise run init`, then refresh lockfile checksums with
`mise run init:lock`.

## Stacks

Each directory in `stacks/` is an OpenTofu root with its own state. They share
`modules/inventory`, which reads `data/` and `inventory.json`.

| Stack      | Owns                                                                                     | Reads Outputs From |
| ---------- | ---------------------------------------------------------------------------------------- | ------------------ |
| `cloud`    | Backblaze B2, Cloudflare, Control D, GitHub Actions secrets, Resend, Tailscale and hosts | None               |
| `lan`      | TrueNAS and UniFi                                                                        | `cloud`            |
| `clusters` | OCI, Talos and the DNS records for OCI's public addresses                                | `cloud`, `lan`     |

Each stack also owns the 1Password items for its credentials. Name a stack to work
on it alone, for example `mise run plan cloud`; without one, tasks run every stack
in the order above. OpenTofu options go last: `mise run plan cloud -refresh-only`.

Plans use the workstation's own 1Password Connect token, which only needs to read.
Applies run on the Mac: `mise run apply` asks the 1Password desktop app for the
write token in `Ops/Connect Token: OpenTofu Apply`, passes it only to OpenTofu
and stops if it cannot read it.

Outputs change only on apply, so apply `cloud` before planning a stack that needs
its change. After a Talos node first joins or rejoins Tailscale, apply `cloud`,
then `clusters`, to use its new address.

Talos bootstrap keys work once and expire after 90 days. Before a node rejoins,
issue a new one with
`mise run apply cloud '-replace=tailscale_tailnet_key.server["<node>"]'`, or
`talos_container` for a container node, then apply `clusters`.

## Hosts

Preview host sync with `mise run sync:hosts --dry-run [host...]`, then omit
`--dry-run` to apply (omit host names to sync all targets). Sudo passwords come
from each host's 1Password login, which must match the installed password.

Sync restarts a running, enabled service in `sync.units` when its unit, Quadlet
or drop-in file changes; restart it yourself after changing other files it reads.

Render Mercury's Ignition into `${XDG_CACHE_HOME:-$HOME/.cache}/homelab/ignition/`
with `mise run hosts:ignition mercury`. Requires an unlocked 1Password CLI,
OpenSSL (`brew install openssl@3` on macOS) and the
`Workstation: mercury.mbk.excloo.net` login from a reviewed apply. Password
changes in 1Password do not update an installed host.

To retire a file or systemd unit, remove it from `data/` and sync. Sync records
what it manages in each host's `/etc/homelab/managed.json`, then stops and
disables units and deletes files that are no longer listed. Sync a host once
before retiring anything from it, so its record exists.

### Mars Reinstall

Before erasing Mars's disk, verify an off-host Webstation backup and confirm the
RetroDECK library is recoverable from Syncthing or backup.

1. Install Bluemax Bazzite with hostname `mars` and the inventory user, then
   rejoin Tailscale. Update the
   [Kubelab Webstation EndpointSlice](https://github.com/maxexcloo/kubelab/blob/main/apps/base/romm/webstation.yaml)
   if `tailscale ip -4` changed.
2. Restore `~/.local/share/webstation` (including `.config` and saves) from
   backup, and `~/retrodeck/{bios,roms}` from Syncthing or backup.
3. As the Mars user, pipe `streaming-broker-secret` from `Kubelab SYD/App: RoMM`
   into `podman secret create romm-streaming-broker -`.
4. Run `mise run sync:hosts mars` from Homelab, then run `mise trust`,
   `mise run setup` and `mise run setup:finish` from
   [Dotfiles](https://github.com/maxexcloo/dotfiles) on Mars.
5. On Mars, run `sudo tailscale serve --bg --tcp=443 tcp://127.0.0.1:8443`, then
   as the Mars user run `systemctl --user daemon-reload` and
   `systemctl --user start traefik.service romm-streaming.service`. Install the
   SyncThingy Flatpak, enable `syncthingy.service`, and set the Syncthing GUI
   login to the Mars workstation login from 1Password.
6. Reset the Punktfunk console password from `Homelab/Service: Punktfunk` using
   [Punktfunk's password reset procedure](https://docs.punktfunk.unom.io/docs/troubleshooting-startup),
   pair a client, and launch a game from RoMM to verify streaming and saves.
7. Set up `beszel-agent.service` against `/usr/bin/beszel-agent` with the
   `beszel` system user and root-only `/etc/homelab/beszel-agent.env` token
   file from the Beszel hub.

## Cluster Upgrades

Upgrade one cluster at a time after reading the
[Talos](https://docs.siderolabs.com/talos/) and
[Kubernetes](https://docs.siderolabs.com/kubernetes-guides/) upgrade notes
(single-node clusters have downtime; config applies use `no_reboot` and changing
the installer does not upgrade running nodes):

1. Take an etcd snapshot and confirm recovery access.
2. Upgrade installed nodes with the matching Image Factory installer (TrueNAS
   container nodes update image on apply, preserving volumes and bind mounts).
3. Upgrade Kubernetes, verifying node health after each step.
4. For OCI clusters, run `mise run oci:image <image-factory-qcow2-url>` and
   export the printed `TF_VAR_oci_talos_image_path` so rebuilds boot the new
   version.
5. Review and apply the reconciliation plan.

## Gatus

[status.excloo.com](https://status.excloo.com) runs Gatus on Fly.io, configured
from this repository's `inventory.json` and Kubelab's routes.
[gatus.yaml](.github/workflows/gatus.yaml) deploys it after relevant pushes to
`main` and when Kubelab dispatches it, but only if the rendered configuration
changed or Gatus is unhealthy. It removes Fly secrets not declared in the
rendered `secrets.toml`.

The workflow never reads 1Password: the `cloud` stack writes its credentials as
GitHub Actions secrets. After rotating one or changing
`Automation/Fly.io: Gatus Deploy` or `Automation/Pushover: Gatus`, run
`mise run apply cloud`, then run the workflow manually with `force`, as the
rendered configuration is unchanged. Gatus alerts through Pushover, or by Resend
email when either Pushover field is empty.

Rendering fails if a route's monitoring header uses a 1Password reference that
`ACTIONS_SECRETS` in `gatus/render.py` does not map to an Actions secret.

`mise run gatus:render` resolves no secrets, clones Kubelab's `main` and prints
its output directory. To use a local checkout or choose an unused output path:

```shell
KUBELAB_DIRECTORY=../kubelab mise run gatus:render
GATUS_RENDER_DIRECTORY=/tmp/gatus-render mise run gatus:render
```

## NanoKVM

NanoKVM renews its Let's Encrypt certificate via Lego from
`/etc/cron.d/nanokvm-acme`, using the `Cloudflare ACME DNS: <hostname>` token in
`/etc/lego/cloudflare-token`. Keep Lego's `1.1.1.1:53` resolver override (the
appliance resolver drops delegated TXT answers). The hook at
`/usr/local/libexec/nanokvm-certificate` installs the full chain and RSA key,
then stops `NanoKVM-Server` for its supervisor to restart.

## TrueNAS

Managed natively outside OpenTofu:

- Saturn's `truenas-nvme` pool topology.
- Saturn's replication tasks to Pluto.
- Saturn's `/root/.ssh/unifi_backup` key for the UniFi backup job, and Sol's
  entry in its `known_hosts`. Sol accepts the key through
  `mise run sync:hosts sol`; rerun it if a firmware update removes the key.
- S3 HTTPS, buckets and the original Kubelab backup access key.
- Saturn's Beszel app device access: read-only `/dev:/dev`, `/dev/zfs`, and
  cgroup rules `b 8:* rw`, `b 259:* rw` and `c 242:* rw` (avoid per-disk
  mappings, which break startup when a drive is removed; recheck the NVMe
  character major with `ls -l /dev/nvme0` after kernel changes).

## Workstation Access

- Kubernetes: `kubectl --kubeconfig ~/.kube/homelab/syd.yaml` (or set `KUBECONFIG`) after `mise run sync:clusters`.
- SSH: add `Include config.d/homelab` near the start of `~/.ssh/config` after `mise run sync:ssh`.

## State Recovery

Restore a previous object generation in the GCS bucket from
the stack's `backend.tf`, then review a refresh-only plan. Never migrate the
backend to recover.

## Licence

AGPL-3.0 - see [LICENSE](LICENSE).
