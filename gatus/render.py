# /// script
# dependencies = ["pyyaml"]
# ///
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

import yaml

# Gatus reaches public routes through Cloudflare, so Access-protected ones need
# Homelab's monitoring service token.
CLOUDFLARE_ACCESS_HEADERS = {
    "cf-access-client-id": "op://Flylab/Cloudflare Access Service Token/username",
    "cf-access-client-secret": "op://Flylab/Cloudflare Access Service Token/password",
}


REPOSITORY = Path(__file__).resolve().parents[1]


@contextmanager
def source_repository(name, default=None):
    local_repository = os.environ.get(f"{name.upper()}_DIRECTORY") or default
    with tempfile.TemporaryDirectory(prefix=f"gatus-{name}-") as directory:
        repository = Path(local_repository or directory).resolve()
        if not local_repository:
            subprocess.run(
                [
                    "git",
                    "clone",
                    "--depth=1",
                    "--quiet",
                    f"https://github.com/maxexcloo/{name}.git",
                    directory,
                ],
                check=True,
            )
        head = subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=repository, text=True
        ).strip()
        print(f"Reading {name} {head}")
        yield repository


def monitoring_credentials(inventory):
    headers = {}
    secrets = {}
    for entry in inventory:
        entry_headers = dict(entry["headers"])
        if entry.get("cloudflareAccess"):
            entry_headers.update(CLOUDFLARE_ACCESS_HEADERS)
        for header, reference in entry_headers.items():
            name = (
                "GATUS_HEADER_"
                + hashlib.sha256(reference.encode()).hexdigest()[:16].upper()
            )
            value = "${" + name + "}"
            endpoint_headers = headers.setdefault(entry["monitor"], {})
            if endpoint_headers.get(header.lower(), value) != value:
                raise ValueError(f"Conflicting monitoring header: {entry['monitor']}")
            endpoint_headers[header.lower()] = value
            secrets[name] = reference
    return headers, secrets


def alerts(enabled=True):
    return [{"type": "${GATUS_ALERT_TYPE}"}] if enabled else []


def machine_service_inventory(machines, services):
    return [
        {
            **service.get("probe", {}),
            "alerts": machines[service["machine"]]["monitoring"]
            and service["monitoring"],
            "group": service.get("group") or "Infrastructure",
            "monitor": service["url"],
            "name": service.get("monitoring_name", service["name"]),
        }
        for service in services.values()
        # Home Assistant answers 200 on add-on paths even when the add-on is down.
        if service["monitoring"] or not service.get("path", "").startswith("/app/")
    ]


def endpoints(inventory):
    by_url = {}
    for entry in inventory:
        url = entry["monitor"]
        group = entry["group"]
        name = entry["name"]
        status = entry.get("expected_status", "any(200, 401)")
        conditions = ["[RESPONSE_TIME] < 10000", f"[STATUS] == {status}"]
        if body_pattern := entry.get("expected_body"):
            conditions.append(f"[BODY] == pat({body_pattern})")
        probe = {
            "group": group,
            "name": name,
            "url": url,
            "alerts": alerts(entry.get("alerts") not in (False, "false")),
            "conditions": conditions,
        }
        if url in by_url and by_url[url] != probe:
            raise ValueError(f"Conflicting monitoring URL: {url}")
        by_url[url] = probe

    probes = {}
    for probe in by_url.values():
        identity = (probe["group"], probe["name"])
        if identity in probes:
            raise ValueError(f"Conflicting endpoint: {identity}")
        probes[identity] = probe
    return [
        probes[key]
        for key in sorted(
            probes, key=lambda item: (item[0].casefold(), item[1].casefold())
        )
    ]


def infrastructure_endpoints(machines):
    probes = []
    for machine in machines.values():
        if machine["type"] is None:
            continue
        targets = []
        if machine["tailscale"]:
            # Probing every 60s lands on WireGuard's 180s key expiry and drops replies.
            targets.append((machine["location"], machine["fqdn"], "30s"))
        if machine["public_fqdn"]:
            targets.append(
                (f"{machine['location']} (External)", machine["public_fqdn"], "60s")
            )
        for name, target, interval in targets:
            probes.append(
                {
                    "group": "Servers",
                    "name": name,
                    "url": f"icmp://{target}",
                    "interval": interval,
                    "alerts": alerts(machine["monitoring"]),
                    "conditions": ["[CONNECTED] == true", "[RESPONSE_TIME] < 10000"],
                }
            )
    if not probes:
        raise ValueError("Expected a non-empty Homelab infrastructure inventory")
    return sorted(probes, key=lambda probe: probe["name"].casefold())


def provider_endpoints(providers):
    probes = []
    for provider in providers.values():
        if provider["monitoring"]:
            probes.append(
                {
                    "group": "Providers",
                    "name": provider["name"],
                    "url": provider["url"],
                    "alerts": alerts(),
                    # Provider consoles may ask for sign-in; any answer means they are up.
                    "conditions": [
                        "[STATUS] == any(200, 401, 403, 429)",
                        "[RESPONSE_TIME] < 10000",
                    ],
                }
            )
        if "dns" in provider:
            resolver = provider["dns"]
            probes.append(
                {
                    "group": "Providers",
                    "name": resolver["name"],
                    "url": resolver["url"],
                    "dns": {
                        "query-name": resolver["query-name"],
                        "query-type": resolver["query-type"],
                    },
                    "alerts": alerts(),
                    "conditions": [
                        "[CONNECTED] == true",
                        "[DNS_RCODE] == NOERROR",
                        "[RESPONSE_TIME] < 10000",
                    ],
                }
            )
    return sorted(probes, key=lambda probe: probe["name"].casefold())


def write_fnox_secrets(path, secrets):
    with path.open("a") as file:
        for name, reference in sorted(secrets.items()):
            file.write(
                f"\n[secrets.{name}]\n"
                'provider = "flylab"\n'
                f"value = {json.dumps(reference)}\n"
            )


def render(kubelab, homelab, output):
    inventory = json.loads(
        subprocess.check_output(
            ["bash", "scripts/render_service_inventory.sh"],
            cwd=kubelab,
            text=True,
        )
    )
    if not inventory:
        raise ValueError("Expected a non-empty route inventory")
    headers, secrets = monitoring_credentials(inventory)
    homelab_inventory = json.loads((homelab / "inventory.json").read_text())
    machines = homelab_inventory["machines"]
    services = homelab_inventory["services"]
    tailnet_hosts = sorted(
        {
            (machines[service["machine"]]["location"], service["hostname"])
            for service in services.values()
            if service.get("dns_tailscale")
        }
    )
    (output / "app/tailnet-hosts").write_text(
        "".join(f"{machine} {hostname}\n" for machine, hostname in tailnet_hosts)
    )
    inventory.extend(machine_service_inventory(machines, services))
    gatus = homelab_inventory["providers"]["gatus"]
    inventory.append(
        {
            "alerts": gatus["monitoring"],
            "group": gatus["group"],
            "monitor": gatus["url"],
            "name": gatus["name"],
        }
    )
    probes = endpoints(inventory)
    for probe in probes:
        if probe["url"] in headers:
            probe["headers"] = headers[probe["url"]]
            # A rejected token redirects to the Access login page, which would pass.
            if "cf-access-client-id" in probe["headers"]:
                probe["client"] = {"ignore-redirect": True}
    write_fnox_secrets(output / "fnox.toml", secrets)
    infrastructure = infrastructure_endpoints(machines)
    providers = provider_endpoints(homelab_inventory["providers"])
    for name, entries in {
        "infrastructure": infrastructure,
        "providers": providers,
        "services": probes,
    }.items():
        (output / f"app/config/{name}.yaml").write_text(
            yaml.safe_dump({"endpoints": entries}, sort_keys=False)
        )
    print(
        f"Rendered {len(probes)} service, {len(infrastructure)} infrastructure "
        f"and {len(providers)} provider probes"
    )


def main():
    with (
        source_repository("homelab", REPOSITORY) as homelab,
        source_repository("kubelab") as kubelab,
    ):
        render(kubelab, homelab, Path(sys.argv[1]))


if __name__ == "__main__":
    main()
