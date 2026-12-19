#!/usr/bin/env python3
"""Turn a GBA Plus package zip into a beta package that installs next to it.

The beta gets its own core ID (florianalber.GBAPlusBeta), so the stable core
stays on the SD card with its own settings and Memories, and its own archive
name, which the openFPGA Library's asset filter for the stable core
(``florianalber\\.GBAPlus_.*\\.zip$``) does not match. The Library has no
notion of a pre-release; the archive name is what keeps a beta out of it.
ROMs, BIOS and save files are shared with the stable core as before.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import zipfile
from pathlib import Path

STABLE_DIRECTORY = "florianalber.GBAPlus"
BETA_SHORTNAME = "GBAPlusBeta"
BETA_DIRECTORY = f"florianalber.{BETA_SHORTNAME}"
STABLE_ASSET_FILTER = re.compile(r"florianalber\.GBAPlus_.*\.zip$")
LABEL = re.compile(r"[A-Za-z0-9][A-Za-z0-9.-]*")
ZIP_TIMESTAMP = (1980, 1, 1, 0, 0, 0)
INFO_BANNER = (
    "GBA Plus BETA ({label})\n\n"
    "Test build. Play Cartridge writes to the save chip of the inserted Game\n"
    "Pak and keeps no copy on the SD card. Back up any save you care about\n"
    "before you try a cartridge.\n\n"
)


def beta_core_json(raw: bytes, label: str) -> bytes:
    document = json.loads(raw)
    metadata = document["core"]["metadata"]
    metadata["shortname"] = BETA_SHORTNAME
    metadata["description"] = "GBA Plus BETA: plays GBA cartridges (test build)"
    metadata["version"] = f"{metadata['version']}-{label}"
    return (json.dumps(document, indent=2) + "\n").encode()


def convert(source: Path, destination: Path, label: str) -> None:
    if LABEL.fullmatch(label) is None:
        raise ValueError(f"label {label!r} must be letters, digits, dots and dashes")
    if STABLE_ASSET_FILTER.search(destination.name):
        raise ValueError(
            f"{destination.name} matches the stable core's Library asset filter"
        )
    stable_prefix = f"Cores/{STABLE_DIRECTORY}/"
    beta_prefix = f"Cores/{BETA_DIRECTORY}/"
    seen_core_json = False
    with zipfile.ZipFile(source) as archive, zipfile.ZipFile(
        destination, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9
    ) as output:
        for entry in archive.infolist():
            name = entry.filename
            data = b"" if entry.is_dir() else archive.read(entry)
            if name.startswith(stable_prefix):
                name = beta_prefix + name[len(stable_prefix) :]
                if name == beta_prefix + "core.json":
                    data = beta_core_json(data, label)
                    seen_core_json = True
                elif name == beta_prefix + "info.txt":
                    data = INFO_BANNER.format(label=label).encode() + data
            elif name.startswith("Cores/") and name != "Cores/":
                raise ValueError(f"unexpected core entry {name}")
            info = zipfile.ZipInfo(name, ZIP_TIMESTAMP)
            info.create_system = entry.create_system
            info.external_attr = entry.external_attr
            info.compress_type = entry.compress_type
            info.flag_bits |= 0x800
            output.writestr(info, data)
    if not seen_core_json:
        destination.unlink()
        raise ValueError(f"{source} holds no {stable_prefix}core.json")
    digest = hashlib.sha256(destination.read_bytes()).hexdigest()
    Path(f"{destination}.sha256").write_text(f"{digest}  {destination.name}\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="stable package zip")
    parser.add_argument("--label", required=True, help="for example beta-cartridge-1")
    parser.add_argument("--output-dir", type=Path, default=Path("dist"))
    args = parser.parse_args()
    args.output_dir.mkdir(parents=True, exist_ok=True)
    destination = args.output_dir / f"GBAPlus-{args.label}.zip"
    convert(args.source, destination, args.label)
    print(destination)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        print(f"beta package failure: {error}", file=sys.stderr)
        sys.exit(1)
