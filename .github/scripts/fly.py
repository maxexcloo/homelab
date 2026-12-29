import hashlib
import json
import os
import subprocess
import time
import tomllib
from pathlib import Path


def fly_json(*arguments):
    # Fly's API drops the odd read; retrying them is safe.
    for attempt in range(3):
        try:
            return json.loads(
                subprocess.check_output(["flyctl", *arguments, "--json"], text=True)
            )
        except subprocess.CalledProcessError:
            if attempt == 2:
                raise
            time.sleep(10)


def reconcile_secrets(app, deployment_path):
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise RuntimeError("Resolve 1Password references only in GitHub Actions")
    config_path = deployment_path / "fnox.toml"
    secrets = tomllib.loads(config_path.read_text())["secrets"]
    desired = sorted(secrets)
    values = json.loads(
        subprocess.check_output(
            [
                "fnox",
                "--config",
                str(config_path),
                # Homelab's Mise configuration selects a profile this file lacks.
                "--profile",
                "default",
                "export",
                "--format",
                "json",
                *desired,
            ],
            text=True,
        )
    )["secrets"]
    missing = [
        name
        for name in desired
        if not values.get(name) and secrets[name].get("if_missing") != "ignore"
    ]
    if missing:
        raise ValueError(f"Unresolved secrets: {', '.join(missing)}")
    desired = [name for name in desired if values.get(name)]
    for name in desired:
        if '"' in values[name]:
            raise ValueError(f"Secret {name} contains a double quote")

    current = {secret["name"] for secret in fly_json("secrets", "list", "--app", app)}
    # Triple quotes keep hashes, spaces and newlines intact in flyctl's parser.
    subprocess.run(
        ["flyctl", "secrets", "import", "--app", app, "--stage"],
        check=True,
        input="".join(f'{name}="""{values[name]}"""\n' for name in desired),
        text=True,
    )
    stale = sorted(current - set(desired))
    if stale:
        subprocess.run(
            ["flyctl", "secrets", "unset", *stale, "--app", app, "--stage"],
            check=True,
        )


def rendered_digest(deployment_path):
    digest = hashlib.sha256()
    for path in sorted(deployment_path.rglob("*")):
        if path.is_file():
            digest.update(str(path.relative_to(deployment_path)).encode() + b"\0")
            digest.update(path.read_bytes() + b"\0")
    return digest.hexdigest()


def main():
    deployment_path = Path(os.environ["FLYLAB_RENDER_DIRECTORY"])
    app = tomllib.loads((deployment_path / "fly.toml").read_text())["app"]

    if not any(candidate["Name"] == app for candidate in fly_json("apps", "list")):
        subprocess.run(["flyctl", "apps", "create", app], check=True)

    digest = rendered_digest(deployment_path)
    if os.environ["FLYLAB_SKIP_UNCHANGED"] == "true":
        machines = fly_json("machines", "list", "--app", app)
        # Fly stores the digest before deployment health checks have passed.
        if machines and all(
            machine["state"] == "started"
            and machine.get("checks")
            and all(check["status"] == "passing" for check in machine["checks"])
            and machine["config"]["env"].get("FLYLAB_RENDER_DIGEST") == digest
            for machine in machines
        ):
            print(f"Rendered configuration {digest} is already deployed and healthy")
            return

    reconcile_secrets(app, deployment_path)
    # Deploy waits for native health checks; --ha=false keeps a new app to one machine.
    subprocess.run(
        [
            "flyctl",
            "deploy",
            str(deployment_path),
            "--env",
            f"FLYLAB_RENDER_DIGEST={digest}",
            "--ha=false",
        ],
        check=True,
    )


if __name__ == "__main__":
    main()
