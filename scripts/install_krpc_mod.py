"""Install the kRPC mod into KSP, at the same version as the Python client.

The mod and the client must be the same release or they will not connect, so
the version comes from the installed krpc package (pinned in pyproject.toml).

    uv run scripts/install_krpc_mod.py            # install
    uv run scripts/install_krpc_mod.py --force    # replace an existing install
"""

from __future__ import annotations

import argparse
import shutil
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

import krpc

DEFAULT_KSP = Path.home() / "Library/Application Support/Steam/steamapps/common/Kerbal Space Program"
URL = "https://github.com/krpc/krpc/releases/download/v{v}/krpc-{v}.zip"
PREFIX = "GameData/kRPC/"
# The mod keeps its settings here; an upgrade leaves them alone
KEEP = "PluginData"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--ksp", type=Path, default=DEFAULT_KSP, help="KSP install folder")
    parser.add_argument("--force", action="store_true", help="replace an existing GameData/kRPC")
    args = parser.parse_args()

    version = krpc.__version__
    game_data = args.ksp / "GameData"
    if not (game_data / "Squad").is_dir():
        print(f"Not a KSP install (no GameData/Squad): {args.ksp}", file=sys.stderr)
        return 1
    target = game_data / "kRPC"
    if target.exists() and not args.force:
        print(f"{target} already exists. Use --force to replace it with {version}.", file=sys.stderr)
        return 1

    url = URL.format(v=version)
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / "krpc.zip"
        print(f"Downloading {url}")
        urllib.request.urlretrieve(url, archive)
        with zipfile.ZipFile(archive) as zf:
            members = [m for m in zf.infolist() if m.filename.startswith(PREFIX) and not m.is_dir()]
            if not any(m.filename == PREFIX + "KRPC.dll" for m in members):
                print("Unexpected archive layout: no GameData/kRPC/KRPC.dll", file=sys.stderr)
                return 1
            staged = Path(tmp) / "kRPC"
            for member in members:
                dest = (staged / member.filename[len(PREFIX) :]).resolve()
                if not dest.is_relative_to(staged.resolve()):
                    print(f"Refusing unsafe path in archive: {member.filename}", file=sys.stderr)
                    return 1
                dest.parent.mkdir(parents=True, exist_ok=True)
                with zf.open(member) as src, dest.open("wb") as out:
                    shutil.copyfileobj(src, out)

        if target.exists():
            for child in target.iterdir():
                if child.name == KEEP:
                    continue
                shutil.rmtree(child) if child.is_dir() else child.unlink()
        shutil.copytree(staged, target, dirs_exist_ok=True)

    print(f"Installed kRPC {version} ({len(members)} files) to {target}")
    print("Restart KSP if it is running: mods load at startup.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
