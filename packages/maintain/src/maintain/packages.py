"""Update local packages and dependency hashes via nix-update."""

from pathlib import Path
from typing import Annotated

import typer

from maintain.common import dotfiles_dir, message, run

app = typer.Typer(help="update local packages and dependency hashes")

# Local packages tracking upstream releases directly with `nix-update --flake <name>`.
UPSTREAM_PACKAGES: tuple[str, ...] = ()


@app.command("update")
def update(
    force: Annotated[
        bool,
        typer.Option(
            "--force",
            help="Re-run nix-update even if lockfiles did not change.",
        ),
    ] = False,
) -> None:
    """Update npm lockfiles and package dependency hashes."""
    root = dotfiles_dir()
    updated = update_npm_packages(root, force=force)
    updated |= update_upstream_packages(root)
    if updated or force:
        run(["nix", "fmt"], cwd=root)


def update_npm_packages(root: Path, *, force: bool = False) -> bool:
    updated = False
    for package_json in sorted((root / "packages").glob("*/package.json")):
        pkg_dir = package_json.parent
        lockfile = pkg_dir / "package-lock.json"
        if not lockfile.is_file():
            continue

        before = lockfile.read_bytes()
        message(f"updating npm lockfile for '{pkg_dir.name}'...")
        run(["npm", "update", "--package-lock-only"], cwd=pkg_dir)

        if force or lockfile.read_bytes() != before:
            message(f"updating nix dependency hash for '{pkg_dir.name}'...")
            run(["nix-update", "--flake", "--version=skip", pkg_dir.name], cwd=root)
            updated = True
    return updated


def update_upstream_packages(root: Path) -> bool:
    updated = False
    for name in UPSTREAM_PACKAGES:
        message(f"updating upstream package '{name}'...")
        run(["nix-update", "--flake", name], cwd=root)
        updated = True
    return updated
