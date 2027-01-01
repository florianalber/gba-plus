#!/usr/bin/env python3
"""Validate K3V GBA identity, package metadata, artwork, and ZIP isolation."""

from __future__ import annotations

import argparse
import importlib.util
import json
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path


CORE_DIRECTORY = "florianalber.GBAPlus"
CORE_URL = "https://github.com/florianalber/gba-plus"
SEMVER = re.compile(r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")
ICON_BYTES = 36 * 36 * 2
PLATFORM_IMAGE_BYTES = 521 * 165 * 2
INTERACT_MAX_ENTRIES = 16
INTERACT_MAX_NAME = 23


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise ValueError(f"cannot import {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def validate_json(root: Path) -> None:
    documents = sorted((root / "pkg").rglob("*.json"))
    if not documents:
        raise ValueError("no package JSON files found")
    for path in documents:
        json.loads(path.read_text(encoding="utf-8"))
    print(f"Validated {len(documents)} package JSON files")


def validate_core(root: Path) -> None:
    core_root = root / "pkg/Cores" / CORE_DIRECTORY
    document = json.loads((core_root / "core.json").read_text(encoding="utf-8"))
    core = document["core"]
    metadata = core["metadata"]
    expected = {
        "author": "florianalber",
        "shortname": "GBAPlus",
        "url": CORE_URL,
    }
    for key, value in expected.items():
        if metadata.get(key) != value:
            raise ValueError(
                f"core metadata {key} must be {value!r}, found {metadata.get(key)!r}"
            )
    required_directory = f"{metadata['author']}.{metadata['shortname']}"
    if core_root.name != required_directory:
        raise ValueError(
            "core folder must match metadata author and shortname exactly: "
            f"{core_root.name!r} != {required_directory!r}"
        )
    version = metadata.get("version")
    if not isinstance(version, str) or SEMVER.fullmatch(version) is None:
        raise ValueError(f"core version must be semantic x.y.z, found {version!r}")
    # Play Cartridge: cart power on (bit 30), "Play Cartridge" in the asset
    # browser (bit 24), and refuse it when an adapter is fitted (bit 16, ID 0).
    if core["framework"]["hardware"].get("cartridge_adapter") != "0x41010000":
        raise ValueError('cartridge_adapter must be "0x41010000" (Play Cartridge)')
    icon = (core_root / "icon.bin").read_bytes()
    if len(icon) != ICON_BYTES:
        raise ValueError(f"icon.bin is {len(icon)} bytes, expected {ICON_BYTES}")
    if any(icon[index] for index in range(1, len(icon), 2)):
        raise ValueError("icon.bin low bytes must be zero in monochrome format")
    platform_image = root / "pkg/Platforms/_images/gba.bin"
    if platform_image.stat().st_size != PLATFORM_IMAGE_BYTES:
        raise ValueError(
            f"shared platform image is {platform_image.stat().st_size} bytes, "
            f"expected {PLATFORM_IMAGE_BYTES}"
        )
    print("Validated K3V identity and Pocket artwork dimensions")


def validate_data_slots(root: Path) -> None:
    path = root / "pkg/Cores" / CORE_DIRECTORY / "data.json"
    slots = json.loads(path.read_text(encoding="utf-8"))["data"]["data_slots"]
    ids = [slot["id"] for slot in slots]
    addresses = [int(slot["address"], 0) for slot in slots]
    if len(ids) != len(set(ids)):
        raise ValueError("data slot IDs must be unique")
    if len(addresses) != len(set(addresses)):
        raise ValueError("data slot bridge addresses must be unique")
    if ids[:4] != [1, 4, 10, 11]:
        raise ValueError(
            "data slots must remain ordered ROM, BIOS, Save, RTC: "
            "core_top datatable addresses 5 and 7 encode Save/RTC indices 2 and 3"
        )

    by_id = {slot["id"]: slot for slot in slots}
    save_slot = by_id.get(10)
    rtc_slot = by_id.get(11)
    if save_slot is None or rtc_slot is None:
        raise ValueError("Save slot 10 and RTC sidecar slot 11 are required")
    if save_slot.get("size_maximum") != "0x20010":
        raise ValueError("Save slot must retain the legacy-footer import window")
    save_parameters = int(save_slot.get("parameters", "0"), 0)
    rtc_parameters = int(rtc_slot.get("parameters", "0"), 0)
    expected_rtc = {
        "required": False,
        "nonvolatile": True,
        "address": "0x21000000",
        "size_exact": 16,
    }
    for key, value in expected_rtc.items():
        if rtc_slot.get(key) != value:
            raise ValueError(
                f"RTC data slot {key} must be {value!r}, "
                f"found {rtc_slot.get(key)!r}"
            )
    if (rtc_parameters & 0x4) == 0:
        raise ValueError("RTC sidecar filename must be cloned from ROM slot 0")
    if (rtc_parameters & 0x2) != 0:
        raise ValueError("RTC sidecar must share the .sav platform-common path")
    for name, parameters in (("Save", save_parameters), ("RTC", rtc_parameters)):
        if parameters != 0x104:
            raise ValueError(
                f"{name} slot parameters must be 0x104 so every new "
                f"nonvolatile session reloads the FPGA; found 0x{parameters:X}"
            )
    if rtc_slot.get("extensions", [None])[0] != "rtc":
        raise ValueError("RTC sidecar's first extension must be rtc")
    print("Validated separate per-ROM RTC sidecar data slot")

    # Game Pak save backup: the core opens the file itself (target commands),
    # so the Pocket must not load it, the slot must not be tied to the core's
    # own folder (the file goes to common), and its address is where
    # cart_backup answers with the file name. Nothing decodes writes there.
    backup_slot = by_id.get(20)
    if backup_slot is None:
        raise ValueError("Game Pak save backup slot 20 is required")
    if backup_slot.get("deferload") is not True:
        raise ValueError("Game Pak save backup slot must be deferload")
    if int(backup_slot.get("parameters", "0"), 0) != 0:
        raise ValueError("Game Pak save backup slot parameters must be 0x0")
    if backup_slot.get("nonvolatile"):
        raise ValueError("Game Pak save backup slot must not be nonvolatile")
    command_source = (root / "src/fpga/core/core_bridge_cmd.v").read_text(encoding="utf-8")
    top_source = (root / "src/fpga/core/core_top.sv").read_text(encoding="utf-8")
    struct_match = re.search(r"BACKUP_STRUCT\s*=\s*32'h([0-9A-Fa-f_]+)", command_source)
    if not struct_match or "BACKUP_SLOT    = 16'd20" not in command_source:
        raise ValueError("core_bridge_cmd.v must name backup slot 20 and its struct address")
    struct_address = int(struct_match.group(1).replace("_", ""), 16)
    if int(backup_slot["address"], 0) != struct_address:
        raise ValueError("Game Pak save backup slot address must equal BACKUP_STRUCT")
    region = struct_address >> 28
    if f"32'h{region:X}xxxxxxx: bridge_rd_data <= bk_bridge_rd_data;" not in top_source:
        raise ValueError("core_top must answer reads of the backup struct region from cart_backup")
    if f"STRUCT_REGION = 4'h{region:X}" not in (
        root / "src/fpga/core/cart_backup.sv"
    ).read_text(encoding="utf-8"):
        raise ValueError("cart_backup STRUCT_REGION must match the backup slot address")
    print("Validated Game Pak save backup data slot")


def validate_interact(root: Path) -> None:
    # The Pocket stores menu settings by ID: two entries with one ID share one
    # stored value, so a setting silently takes another one's value.
    path = root / "pkg/Cores" / CORE_DIRECTORY / "interact.json"
    variables = json.loads(path.read_text(encoding="utf-8"))["interact"]["variables"]
    ids = [variable["id"] for variable in variables]
    if len(ids) != len(set(ids)):
        raise ValueError(f"interact.json menu IDs must be unique: {ids}")
    addresses = [variable["address"] for variable in variables]
    if len(addresses) != len(set(addresses)):
        raise ValueError(f"interact.json addresses must be unique: {addresses}")

    # What the Pocket shows: at most 16 entries, names of at most 23 characters.
    if len(variables) > INTERACT_MAX_ENTRIES:
        raise ValueError(
            f"interact.json has {len(variables)} entries, the Pocket shows {INTERACT_MAX_ENTRIES}"
        )
    for variable in variables:
        names = [variable["name"]] + [option["name"] for option in variable.get("options", [])]
        for name in names:
            if not name or len(name) > INTERACT_MAX_NAME or not name.isascii():
                raise ValueError(
                    f"interact.json name {name!r} must be 1 to {INTERACT_MAX_NAME} ASCII characters"
                )
        if variable["type"] != "list":
            continue
        # A list numbers its options 0, 1, 2 in menu order, so that
        # "defaultval" means the same as a value and as a position.
        values = [option["value"] for option in variable["options"]]
        if values != list(range(len(values))):
            raise ValueError(
                f"interact.json list {variable['name']!r} must use the values 0, 1, 2 "
                f"in menu order, found {values}"
            )
        if variable.get("defaultval") not in values:
            raise ValueError(
                f"interact.json list {variable['name']!r} has a default that is not an option"
            )

    # Each setting is one register in core_top, written at the entry's
    # address. An entry without a register does nothing; a register without
    # an entry stays at its start value for ever, so it is dead logic.
    top_source = (root / "src/fpga/core/core_top.sv").read_text(encoding="utf-8")
    block = re.search(
        r"if \(bridge_wr\) begin\s*casex \(bridge_addr\)\n(.*?)\n\s*endcase",
        top_source,
        re.DOTALL,
    )
    if not block:
        raise ValueError("core_top.sv: the case that stores the menu settings was not found")
    decoded = {
        int(match.group(1).replace("_", ""), 16): match.group(2)
        for match in re.finditer(
            r"^\s*32'h([0-9A-Fa-f_]+)\s*:\s*(\w+)\s*<=", block.group(1), re.MULTILINE
        )
    }
    menu = {int(variable["address"], 0): variable for variable in variables}
    if set(menu) != set(decoded):
        only_menu = [menu[address]["name"] for address in sorted(set(menu) - set(decoded))]
        only_core = [decoded[address] for address in sorted(set(decoded) - set(menu))]
        raise ValueError(
            "interact.json and core_top.sv must name the same setting addresses; "
            f"only in the menu: {only_menu}, only in the core: {only_core}"
        )
    # A register must be wide enough for the highest option of its list.
    for address, variable in menu.items():
        if variable["type"] != "list":
            continue
        register = decoded[address]
        declaration = re.search(
            rf"^reg\s*(?:\[(\d+):0\])?\s*{register}\s*=", top_source, re.MULTILINE
        )
        if not declaration:
            raise ValueError(f"core_top.sv: no declaration with a start value for {register}")
        width = int(declaration.group(1) or 0) + 1
        highest = len(variable["options"]) - 1
        if highest >= (1 << width):
            raise ValueError(
                f"core_top.sv: {register} is {width} bits wide, but "
                f"{variable['name']!r} has {highest + 1} options"
            )
    print(f"Validated {len(variables)} menu entries against core_top.sv")


def validate_scaler_modes(root: Path) -> None:
    # "Fill Screen" asks the Pocket for an entry of video.json by its number.
    # The numbers in core_top must point at the shapes their names promise.
    modes = json.loads(
        (root / "pkg/Cores" / CORE_DIRECTORY / "video.json").read_text(encoding="utf-8")
    )["video"]["scaler_modes"]
    top_source = (root / "src/fpga/core/core_top.sv").read_text(encoding="utf-8")
    expected = {
        "SLOT_ORIGINAL": (3, 2),
        "SLOT_FILL_POCKET": (10, 9),
        "SLOT_FILL_DOCK": (16, 9),
    }
    used = set()
    for name, shape in expected.items():
        match = re.search(rf"localparam\s*\[2:0\]\s*{name}\s*=\s*3'd(\d)\s*;", top_source)
        if not match:
            raise ValueError(f"core_top.sv must define {name}")
        slot = int(match.group(1))
        if slot >= len(modes):
            raise ValueError(f"{name} = {slot}, but video.json has {len(modes)} scaler modes")
        mode = modes[slot]
        if (mode["aspect_w"], mode["aspect_h"]) != shape:
            raise ValueError(
                f"{name} = {slot} must be {shape[0]}:{shape[1]} in video.json, "
                f"found {mode['aspect_w']}:{mode['aspect_h']}"
            )
        used.add(slot)
    if used != set(range(len(modes))):
        raise ValueError("video.json has a scaler mode that no setting selects")
    for mode in modes:
        # The core draws one picture; the modes only differ in their shape.
        if (mode["width"], mode["height"], mode["rotation"], mode["mirror"]) != (240, 160, 0, 0):
            raise ValueError("every scaler mode must be the 240x160 picture, unrotated")
    print(f"Validated {len(modes)} scaler modes against core_top.sv")


def validate_manifest(root: Path) -> None:
    package_release = load_module(root / "scripts/package_release.py", "package_release")
    files = package_release.collect_package_files(root / "pkg")
    names = [archive_name for _, archive_name in files]
    required_asset_directories = {
        "Assets/",
        "Assets/gba/",
        "Assets/gba/common/",
    }
    missing_asset_directories = required_asset_directories.difference(names)
    if missing_asset_directories:
        raise ValueError(
            "package is missing required asset directories: "
            + ", ".join(sorted(missing_asset_directories))
        )
    if any(name.endswith(".gitkeep") for name in names):
        raise ValueError("placeholder files must not enter the release package")
    foreign = [
        name
        for name in names
        if name.startswith("Cores/")
        and not name.startswith(f"Cores/{CORE_DIRECTORY}/")
    ]
    if foreign:
        raise ValueError(f"foreign core paths entered package: {foreign}")

    with tempfile.TemporaryDirectory(prefix="k3v-package-manifest-") as directory:
        archive_path = Path(directory) / "manifest.zip"
        second_archive_path = Path(directory) / "manifest-second.zip"
        package_release.write_deterministic_zip(archive_path, files)
        package_release.write_deterministic_zip(second_archive_path, files)
        if archive_path.read_bytes() != second_archive_path.read_bytes():
            raise ValueError("package ZIP generation is not deterministic")
        with zipfile.ZipFile(archive_path) as archive:
            archived_names = archive.namelist()
        if archived_names != names:
            raise ValueError("ZIP entries differ from the validated package manifest")
        for directory in required_asset_directories:
            info = archive.getinfo(directory)
            if not info.is_dir():
                raise ValueError(f"ZIP entry is not a directory: {directory}")
        if any(name.startswith("Cores/Spiritualized") for name in archived_names):
            raise ValueError("rejected compatibility core leaked into K3V package")
    print(f"Validated K3V-only package manifest ({len(names)} ZIP entries)")


def tracked_paths(root: Path) -> list[Path]:
    result = subprocess.run(
        ["git", "-C", str(root), "ls-files"],
        check=True,
        capture_output=True,
        text=True,
    )
    return [root / line for line in result.stdout.splitlines() if line]


def validate_public_identity(root: Path) -> None:
    # Import provenance is retained in NOTICE, README's lineage section, and the
    # release sidecar generator. It must not appear in K3V package metadata.
    allow = {
        root / "NOTICE",
        root / "README.md",
        root / "scripts/package_release.py",
    }
    textual_suffixes = {
        ".json", ".md", ".txt", ".tcl", ".py", ".ps1", ".sh", ".sv", ".v", ".vhd"
    }
    # Assemble the forbidden spellings so this validator can scan itself without
    # treating its own rules as stale public identity references.
    stale_tokens = (
        "-".join(("mincer", "ray")),
        ".".join(("k3v", "k3v_gba")),
        "_".join(("REPAIR", "REPORT.md")),
    )
    offenders: list[str] = []
    candidates = set(tracked_paths(root))
    candidates.update(
        path
        for path in (
            root / "README.md",
            root / "AUDIT_REPORT.md",
            root / "pkg/Cores/florianalber.GBAPlus/core.json",
            root / "pkg/Cores/florianalber.GBAPlus/info.txt",
        )
        if path.is_file()
    )
    for path in candidates:
        if path in allow or path.suffix.lower() not in textual_suffixes or not path.is_file():
            continue
        contents = path.read_text(encoding="utf-8", errors="ignore").lower()
        for token in stale_tokens:
            if token.lower() in contents:
                offenders.append(f"{path.relative_to(root)}: {token}")
    if offenders:
        raise ValueError("stale public identity references: " + ", ".join(offenders))
    print("Validated public K3V identity and provenance boundary")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--project-root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
    )
    args = parser.parse_args()
    root = args.project_root.resolve()
    try:
        validate_json(root)
        validate_core(root)
        validate_data_slots(root)
        validate_interact(root)
        validate_scaler_modes(root)
        validate_manifest(root)
        validate_public_identity(root)
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"validation failure: {error}", file=sys.stderr)
        return 1
    print("All project validation checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
