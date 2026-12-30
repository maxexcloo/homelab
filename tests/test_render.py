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


if __name__ == "__main__":
    unittest.main()
