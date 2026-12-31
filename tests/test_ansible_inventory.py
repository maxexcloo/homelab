import base64
import json
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INVENTORY = {
    "access": {"onepassword": {"vaults": {"homelab": "Example"}}},
    "machines": {
        "files": {"fqdn": "files.example.com", "login_title": "Files", "username": "a"},
        "trees": {
            "fqdn": "trees.example.com",
            "login_title": "Trees",
            "sync": {"trees": [{"local": "data/hosts/trees", "path": "/"}]},
            "username": "root",
        },
        "units": {
            "fqdn": "units.example.com",
            "login_title": "Units",
            "sync": {"units": [{"enabled": True, "name": "example.service"}]},
            "username": "root",
        },
        "unmanaged": {
            "fqdn": "unmanaged.example.com",
            "login_title": "Unmanaged",
            "username": "root",
        },
    },
}


def tracked(source, mode="100644"):
    return {"mode": mode, "source": source}


class InventoryTests(unittest.TestCase):
    def render(self, hosts=None, files=(), inventory=INVENTORY):
        # The script slurps each document, so the filter reads single-item arrays.
        documents = {"hosts": hosts or {}, "inventory": inventory, "tracked": files}
        arguments = [
            argument
            for name, document in documents.items()
            for argument in ("--argjson", name, json.dumps([document]))
        ]
        return subprocess.run(
            ["jq", "-n", "--arg", "repository", "/repository", *arguments]
            + ["--from-file", str(ROOT / "ansible/inventory.jq")],
            capture_output=True,
            check=False,
            text=True,
        )

    def hosts(self, **arguments):
        result = self.render(**arguments)
        self.assertEqual(result.returncode, 0, result.stderr)
        inventory = json.loads(result.stdout)
        hosts = inventory["_meta"]["hostvars"]
        self.assertEqual(inventory["all"]["hosts"], sorted(hosts))
        return hosts

    def test_only_managed_machines_are_included(self):
        hosts = self.hosts()
        self.assertEqual(
            hosts,
            {
                "units": {
                    "ansible_host": "units.example.com",
                    "ansible_user": "root",
                    "login_title": "Units",
                    "login_vault": "Example",
                    "managed_files": {},
                    "managed_units": [{"enabled": True, "name": "example.service"}],
                }
            },
        )

    def test_rendered_files_are_encoded_with_their_owner(self):
        content = "{{ not_a_template }}\n"
        files = {
            "/etc/a": {"content": content, "mode": "0600", "user": {"name": "a"}},
            "/etc/b": {"content": content, "mode": "0644"},
        }
        encoded = base64.b64encode(content.encode()).decode()
        self.assertEqual(
            self.hosts(hosts={"files": {"files": files}})["files"]["managed_files"],
            {
                "/etc/a": {"content": encoded, "mode": "0600", "owner": "a"},
                "/etc/b": {"content": encoded, "mode": "0644", "owner": "root"},
            },
        )

    def test_trees_map_tracked_files_and_modes(self):
        files = [
            tracked("data/hosts/trees/etc/example.conf"),
            tracked("data/hosts/trees/usr/local/bin/example", "100755"),
            tracked("data/hosts/trees-other/etc/example.conf"),
        ]
        self.assertEqual(
            self.hosts(files=files)["trees"]["managed_files"],
            {
                "/etc/example.conf": {
                    "mode": "0644",
                    "owner": "root",
                    "source": "/repository/data/hosts/trees/etc/example.conf",
                },
                "/usr/local/bin/example": {
                    "mode": "0755",
                    "owner": "root",
                    "source": "/repository/data/hosts/trees/usr/local/bin/example",
                },
            },
        )

    def test_beszel_agent_is_rendered_for_each_synced_host(self):
        inventory = json.loads(
            subprocess.check_output([ROOT / "scripts/read_inventory.sh"], text=True)
        )
        generated = {"/etc/example": {"content": "", "mode": "0600"}}
        rendered = self.hosts(hosts={"mars": {"files": generated}}, inventory=inventory)
        path = "/etc/systemd/system/beszel-agent.service"
        template = (ROOT / "templates/hosts/beszel-agent.service").read_text()
        names = {"mars": "mbk-mars", "mercury": "mbk-mercury", "pluto": "fre-pluto"}
        self.assertEqual(
            {name for name, host in rendered.items() if path in host["managed_files"]},
            set(names),
        )
        for name, system_name in names.items():
            with self.subTest(host=name):
                unit = template.replace("@SYSTEM_NAME@", system_name)
                self.assertIn(f'"SYSTEM_NAME={system_name}"', unit)
                self.assertEqual(
                    rendered[name]["managed_files"][path],
                    {
                        "content": base64.b64encode(unit.encode()).decode(),
                        "mode": "0644",
                        "owner": "root",
                    },
                )
                self.assertIn(
                    {"enabled": True, "name": "beszel-agent.service"},
                    rendered[name]["managed_units"],
                )
        self.assertIn("/etc/example", rendered["mars"]["managed_files"])

    def test_unsupported_modes_fail(self):
        result = self.render(files=[tracked("data/hosts/trees/link", "120000")])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            "Unsupported host file: data/hosts/trees/link",
            result.stderr,
        )


if __name__ == "__main__":
    unittest.main()
