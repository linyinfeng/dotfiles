"""Idempotently sync a Forgejo OAuth2/OIDC authentication source."""

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

OPTIONAL_STRING_FLAGS = (
    ("group_claim_name", "--group-claim-name"),
    ("admin_group", "--admin-group"),
    ("restricted_group", "--restricted-group"),
    ("icon_url", "--icon-url"),
)


def compute_digest(spec: dict, secret: str) -> str:
    """Return a stable SHA-256 hex digest covering both spec and client secret."""
    payload = json.dumps(
        {"spec": spec, "secret": secret},
        sort_keys=True,
        separators=(",", ":"),
    ).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def parse_auth_id(auth_list_output: str, name: str) -> str | None:
    """Extract the numeric auth source ID matching `name` from `admin auth list`."""
    for line in auth_list_output.splitlines():
        parts = line.split("\t")
        if len(parts) >= 2 and parts[0].isdigit() and parts[1] == name:
            return parts[0]
    return None


def build_oauth_args(spec: dict, secret: str, auth_id: str | None) -> list[str]:
    """Build `forgejo admin auth` subcommand arguments for add or update."""
    if auth_id is not None:
        args = ["admin", "auth", "update-oauth", "--id", auth_id]
    else:
        args = ["admin", "auth", "add-oauth"]

    args.extend(
        [
            "--name",
            spec["name"],
            "--provider",
            spec["provider"],
            "--key",
            spec["key"],
            "--secret",
            secret,
            "--auto-discover-url",
            spec["auto_discover_url"],
        ]
    )

    for scope in spec.get("scopes", []):
        args.extend(["--scopes", scope])

    for key, flag in OPTIONAL_STRING_FLAGS:
        value = spec.get(key)
        if value:
            args.extend([flag, value])

    if spec.get("skip_local_2fa"):
        args.append("--skip-local-2fa")

    return args


def write_stamp_atomic(stamp_path: Path, digest: str) -> None:
    """Atomically write the sync digest stamp file with 0600 permissions."""
    stamp_path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        prefix=f".{stamp_path.name}.",
        dir=stamp_path.parent,
    )
    tmp_path = Path(tmp_name)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(f"{digest}\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_path, stamp_path)
    except BaseException:
        tmp_path.unlink(missing_ok=True)
        raise


def sync_oidc(
    forgejo_bin: str,
    app_ini: Path,
    spec: dict,
    secret: str,
    stamp_path: Path,
    runner=subprocess.run,
) -> str:
    """Ensure the configured OAuth2 auth source exists and matches spec+secret."""
    list_res = runner(
        [forgejo_bin, "--config", str(app_ini), "admin", "auth", "list"],
        capture_output=True,
        text=True,
        check=True,
    )
    auth_id = parse_auth_id(list_res.stdout, spec["name"])
    digest = compute_digest(spec, secret)
    existing_stamp = (
        stamp_path.read_text(encoding="utf-8").strip() if stamp_path.exists() else None
    )

    if auth_id is not None and existing_stamp == digest:
        print(
            f"forgejo-sync-oidc: '{spec['name']}' (id={auth_id}) unchanged, skipping",
            file=sys.stderr,
        )
        return "unchanged"

    oauth_args = build_oauth_args(spec, secret, auth_id)
    runner(
        [forgejo_bin, "--config", str(app_ini), *oauth_args],
        check=True,
    )
    write_stamp_atomic(stamp_path, digest)
    action = "updated" if auth_id is not None else "added"
    print(f"forgejo-sync-oidc: {action} '{spec['name']}'", file=sys.stderr)
    return action


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--forgejo-bin", required=True)
    parser.add_argument("--app-ini", required=True, type=Path)
    parser.add_argument("--spec", required=True, type=Path)
    parser.add_argument("--secret-file", required=True, type=Path)
    parser.add_argument("--stamp-file", required=True, type=Path)
    args = parser.parse_args(argv)

    spec = json.loads(args.spec.read_text(encoding="utf-8"))
    secret = args.secret_file.read_text(encoding="utf-8").strip()
    sync_oidc(
        forgejo_bin=args.forgejo_bin,
        app_ini=args.app_ini,
        spec=spec,
        secret=secret,
        stamp_path=args.stamp_file,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
