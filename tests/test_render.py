import importlib.util
import re
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("render", ROOT / "gatus/render.py")
render = importlib.util.module_from_spec(SPEC)
# uv supplies PyYAML when the script runs; nothing tested here uses it.
with patch.dict(sys.modules, yaml=MagicMock()):
    SPEC.loader.exec_module(render)

ALERTS = [{"type": "${GATUS_ALERT_TYPE}"}]
REFERENCE = "op://vault/item/token"
URL = "https://example.com"


class CredentialTests(unittest.TestCase):
    def test_access_routes_use_actions_secrets(self):
        headers, secrets = render.monitoring_credentials(
            [
                {"cloudflareAccess": True, "headers": {}, "monitor": URL},
                {"headers": {}, "monitor": "https://public.example.com"},
            ]
        )
        self.assertEqual(
            headers,
            {
                URL: {
                    "cf-access-client-id": "${CLOUDFLARE_ACCESS_CLIENT_ID}",
                    "cf-access-client-secret": "${CLOUDFLARE_ACCESS_CLIENT_SECRET}",
                }
            },
        )
        self.assertEqual(secrets, set(render.CLOUDFLARE_ACCESS_HEADERS.values()))

    def test_mapped_reference_uses_its_actions_secret(self):
        with patch.dict(render.ACTIONS_SECRETS, {REFERENCE: "EXAMPLE_TOKEN"}):
            headers, secrets = render.monitoring_credentials(
                [{"headers": {"X-Token": REFERENCE}, "monitor": URL}]
            )
        self.assertEqual(headers, {URL: {"x-token": "${EXAMPLE_TOKEN}"}})
        self.assertEqual(secrets, {"EXAMPLE_TOKEN"})

    def test_unmapped_reference_fails(self):
        with self.assertRaisesRegex(ValueError, f"No Actions secret.*{REFERENCE}"):
            render.monitoring_credentials(
                [{"headers": {"X-Token": REFERENCE}, "monitor": URL}]
            )

    def test_declared_secrets_extend_the_base_file(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "secrets.toml"
            path.write_bytes((ROOT / "gatus/secrets.toml").read_bytes())
            render.declare_secrets(path, {"B", "A"})
            secrets = tomllib.loads(path.read_text())["secrets"]
        self.assertEqual(secrets["A"], {})
        self.assertEqual(secrets["B"], {})
        self.assertTrue(secrets["PUSHOVER_USER_KEY"]["optional"])
        self.assertEqual(secrets["RESEND_API_KEY"], {})

    def test_workflow_and_opentofu_supply_every_secret(self):
        declared = tomllib.loads((ROOT / "gatus/secrets.toml").read_text())["secrets"]
        expected = {
            "FLY_API_TOKEN",
            *declared,
            *render.ACTIONS_SECRETS.values(),
            *render.CLOUDFLARE_ACCESS_HEADERS.values(),
        }
        workflow = (ROOT / ".github/workflows/gatus.yaml").read_text()
        passed = re.findall(
            r"^ +(\w+): \$\{\{ secrets\.(\w+) \}\}$", workflow, re.MULTILINE
        )
        self.assertEqual(set(passed), {(name, name) for name in expected})
        stack = (ROOT / "stacks/cloud/github.tf").read_text()
        self.assertEqual(
            set(re.findall(r"^ +([A-Z_]+) += ", stack, re.MULTILINE)),
            expected,
        )


def machine(**overrides):
    return {
        "fqdn": "host.example.net",
        "location": "host",
        "monitoring": True,
        "public_fqdn": None,
        "tailscale": True,
        "type": "server",
        **overrides,
    }


def route(**overrides):
    return {"group": "Apps", "monitor": URL, "name": "Example", **overrides}


def service(**overrides):
    return {
        "machine": "host",
        "monitoring": True,
        "name": "Example",
        "url": URL,
        **overrides,
    }


class MachineServiceTests(unittest.TestCase):
    def inventory(self, *services, **overrides):
        return render.machine_service_inventory(
            {"host": machine(**overrides)}, dict(enumerate(services))
        )

    def test_defaults(self):
        self.assertEqual(
            self.inventory(service()),
            [route(alerts=True, group="Infrastructure")],
        )

    def test_group_monitoring_name_and_probe_settings(self):
        self.assertEqual(
            self.inventory(
                service(
                    group="Apps",
                    monitoring_name="Renamed",
                    probe={"expected_status": 204},
                )
            ),
            [route(alerts=True, expected_status=204, name="Renamed")],
        )

    def test_alerts_need_machine_and_service_monitoring(self):
        for on_machine, on_service in (
            (True, True),
            (True, False),
            (False, True),
            (False, False),
        ):
            with self.subTest(machine=on_machine, service=on_service):
                (entry,) = self.inventory(
                    service(monitoring=on_service), monitoring=on_machine
                )
                self.assertIs(entry["alerts"], on_machine and on_service)

    def test_only_unmonitored_add_on_paths_are_skipped(self):
        entries = self.inventory(
            service(monitoring=False, name="Skipped", path="/app/example"),
            service(name="Monitored Add-On", path="/app/example"),
            service(monitoring=False, name="Other Path", path="/admin"),
        )
        self.assertEqual(
            [entry["name"] for entry in entries], ["Monitored Add-On", "Other Path"]
        )


class EndpointTests(unittest.TestCase):
    def test_default_probe(self):
        self.assertEqual(
            render.endpoints([route()]),
            [
                {
                    "group": "Apps",
                    "name": "Example",
                    "url": URL,
                    "alerts": ALERTS,
                    "conditions": [
                        "[RESPONSE_TIME] < 10000",
                        "[STATUS] == any(200, 401)",
                    ],
                }
            ],
        )

    def test_expected_status_and_body(self):
        (probe,) = render.endpoints([route(expected_body="*ok*", expected_status=204)])
        self.assertEqual(
            probe["conditions"],
            ["[RESPONSE_TIME] < 10000", "[STATUS] == 204", "[BODY] == pat(*ok*)"],
        )

    def test_alerts_accept_booleans_and_strings(self):
        for value, expected in (
            (True, ALERTS),
            ("true", ALERTS),
            (False, []),
            ("false", []),
        ):
            with self.subTest(alerts=value):
                (probe,) = render.endpoints([route(alerts=value)])
                self.assertEqual(probe["alerts"], expected)

    def test_identical_routes_share_a_probe(self):
        self.assertEqual(len(render.endpoints([route(), route()])), 1)

    def test_conflicting_url_fails(self):
        with self.assertRaisesRegex(ValueError, f"Conflicting monitoring URL: {URL}"):
            render.endpoints([route(), route(alerts=False)])

    def test_conflicting_group_and_name_fails(self):
        with self.assertRaisesRegex(ValueError, "Conflicting endpoint: .*Example"):
            render.endpoints([route(), route(monitor=f"{URL}/other")])

    def test_sorted_by_group_then_name_ignoring_case(self):
        probes = render.endpoints(
            [
                route(group=group, monitor=f"{URL}/{index}", name=name)
                for index, (group, name) in enumerate(
                    [("Beta", "A"), ("alpha", "Z"), ("alpha", "b"), ("alpha", "C")]
                )
            ]
        )
        self.assertEqual(
            [(probe["group"], probe["name"]) for probe in probes],
            [("alpha", "b"), ("alpha", "C"), ("alpha", "Z"), ("Beta", "A")],
        )


class InfrastructureTests(unittest.TestCase):
    def test_tailscale_and_external_intervals(self):
        probe = {
            "group": "Servers",
            "alerts": ALERTS,
            "conditions": ["[CONNECTED] == true", "[RESPONSE_TIME] < 10000"],
        }
        self.assertEqual(
            render.infrastructure_endpoints(
                {"host": machine(public_fqdn="host.example.com")}
            ),
            [
                {
                    **probe,
                    "name": "host",
                    "url": "icmp://host.example.net",
                    "interval": "30s",
                },
                {
                    **probe,
                    "name": "host (External)",
                    "url": "icmp://host.example.com",
                    "interval": "60s",
                },
            ],
        )

    def test_unmonitored_machine_does_not_alert(self):
        (probe,) = render.infrastructure_endpoints({"host": machine(monitoring=False)})
        self.assertEqual(probe["alerts"], [])

    def test_untyped_and_unreachable_machines_are_skipped(self):
        probes = render.infrastructure_endpoints(
            {
                "untyped": machine(location="untyped", type=None),
                "unreachable": machine(location="unreachable", tailscale=False),
                "b": machine(location="b"),
                "A": machine(location="A"),
            }
        )
        self.assertEqual([probe["name"] for probe in probes], ["A", "b"])

    def test_empty_inventory_fails(self):
        with self.assertRaisesRegex(ValueError, "non-empty Homelab infrastructure"):
            render.infrastructure_endpoints({"host": machine(type=None)})


class ProviderTests(unittest.TestCase):
    def test_console_and_dns_probes(self):
        self.assertEqual(
            render.provider_endpoints(
                {
                    "example": {
                        "dns": {
                            "name": "Example DNS",
                            "query-name": "example.com",
                            "query-type": "A",
                            "url": "192.0.2.1",
                        },
                        "monitoring": True,
                        "name": "Example",
                        "url": URL,
                    }
                }
            ),
            [
                {
                    "group": "Providers",
                    "name": "Example",
                    "url": URL,
                    "alerts": ALERTS,
                    "conditions": [
                        "[STATUS] == any(200, 401, 403, 429)",
                        "[RESPONSE_TIME] < 10000",
                    ],
                },
                {
                    "group": "Providers",
                    "name": "Example DNS",
                    "url": "192.0.2.1",
                    "dns": {"query-name": "example.com", "query-type": "A"},
                    "alerts": ALERTS,
                    "conditions": [
                        "[CONNECTED] == true",
                        "[DNS_RCODE] == NOERROR",
                        "[RESPONSE_TIME] < 10000",
                    ],
                },
            ],
        )

    def test_unmonitored_provider_keeps_only_its_dns_probe(self):
        probes = render.provider_endpoints(
            {
                "console": {"monitoring": False, "name": "Console", "url": URL},
                "resolver": {
                    "dns": {
                        "name": "Resolver DNS",
                        "query-name": "example.com",
                        "query-type": "A",
                        "url": "192.0.2.1",
                    },
                    "monitoring": False,
                    "name": "Resolver",
                    "url": URL,
                },
            }
        )
        self.assertEqual([probe["name"] for probe in probes], ["Resolver DNS"])


if __name__ == "__main__":
    unittest.main()
