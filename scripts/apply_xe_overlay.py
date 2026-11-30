#!/usr/bin/env python3
"""Transform the base KVM-Opencore config.plist into the experimental Xe variant.

Keeps EFI/OC/config.plist as the single source of truth for the default
WhateverGreen image and deterministically overlays only the changes required
by b00t0x/WhateverXe + b00t0x/AMFIAnchor for Intel Xe-LP iGPU passthrough.
"""

from __future__ import annotations

import argparse
import copy
import plistlib
import sys
from pathlib import Path
from typing import Any


APPLE_NVRAM_GUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
XE_CSR_ACTIVE_CONFIG = bytes.fromhex("03080000")  # 0x803: required by WhateverXe Graphics AuxKC
XE_BOOT_ARGS = ("-allow3d", "-disablegfxfirmware")
XE_FORBIDDEN_BOOT_ARGS = {"amfi=0x80"}
DEFAULT_XE_SMBIOS = "MacBookPro16,2"

# Placeholder SMBIOS values generated and verified with OpenCore 1.0.8 macserial.
# Users must regenerate unique values before signing into Apple services.
XE_SMBIOS_PLACEHOLDERS: dict[str, dict[str, Any]] = {
    "MacBookPro16,2": {
        "SystemSerialNumber": "C02G50KAML7H",
        "MLB": "C02131609GUP8PGUE",
        "SystemUUID": "F1EEE6BA-87E8-4242-9919-0810A06B5807",
        "ROM": bytes.fromhex("02d5d208f2c8"),
    },
    "Macmini8,1": {
        "SystemSerialNumber": "C07F7LZNJYVX",
        "MLB": "C071061024NKXPGFB",
        "SystemUUID": "570E2E30-CED9-464D-A121-4EE5EDFACA4B",
        "ROM": bytes.fromhex("02d1171e5936"),
    },
}
ALLOWED_XE_SMBIOS = tuple(XE_SMBIOS_PLACEHOLDERS)

XE_KEXT_ENTRIES: list[dict[str, Any]] = [
    {
        "Arch": "x86_64",
        "BundlePath": "AMFIAnchor.kext",
        "Comment": "Trusted CA anchor for WhateverXe Graphics (Big Sur through Tahoe)",
        "Enabled": True,
        "ExecutablePath": "Contents/MacOS/AMFIAnchor",
        "MaxKernel": "25.99.99",
        "MinKernel": "20.0.0",
        "PlistPath": "Contents/Info.plist",
    },
    {
        "Arch": "x86_64",
        "BundlePath": "AMFIAnchorInjector.kext",
        "Comment": "Signing CA anchor injector for WhateverXe Graphics",
        "Enabled": True,
        "ExecutablePath": "",
        "MaxKernel": "25.99.99",
        "MinKernel": "20.0.0",
        "PlistPath": "Contents/Info.plist",
    },
    {
        "Arch": "x86_64",
        "BundlePath": "WhateverXe.kext",
        "Comment": "Intel Xe-LP iGPU patches (mutually exclusive with WhateverGreen)",
        "Enabled": True,
        "ExecutablePath": "Contents/MacOS/WhateverXe",
        "MaxKernel": "25.99.99",
        "MinKernel": "20.0.0",
        "PlistPath": "Contents/Info.plist",
    },
]

DISABLE_KEXTS = {"WhateverGreen.kext", "AGPMInjector.kext"}


def load_plist(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        data = plistlib.load(handle)
    if not isinstance(data, dict):
        raise SystemExit(f"{path} is not a dictionary plist")
    return data


def write_plist(path: Path, data: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as handle:
        plistlib.dump(data, handle, fmt=plistlib.FMT_XML, sort_keys=False)


def apply_xe_overlay(cfg: dict[str, Any], smbios: str = DEFAULT_XE_SMBIOS) -> None:
    # 1. Kernel -> Add: disable WhateverGreen & dGPU AGPMInjector, insert AMFIAnchor + WhateverXe right after Lilu.
    kernel_add = cfg.get("Kernel", {}).get("Add")
    if not isinstance(kernel_add, list):
        raise SystemExit("Kernel/Add is missing or not an array")

    xe_bundles = {entry["BundlePath"] for entry in XE_KEXT_ENTRIES}
    filtered: list[dict[str, Any]] = []
    lilu_idx: int | None = None

    for item in kernel_add:
        if not isinstance(item, dict):
            continue
        bundle = item.get("BundlePath")
        if bundle in xe_bundles:
            continue
        if bundle in DISABLE_KEXTS:
            item["Enabled"] = False
        filtered.append(item)
        if bundle == "Lilu.kext":
            lilu_idx = len(filtered) - 1

    if lilu_idx is None:
        raise SystemExit("Lilu.kext not found in Kernel/Add")

    insert_at = lilu_idx + 1
    for offset, entry in enumerate(XE_KEXT_ENTRIES):
        filtered.insert(insert_at + offset, dict(entry))
    cfg["Kernel"]["Add"] = filtered

    # 2. NVRAM -> Add: set csr-active-config=0x803 and append required WhateverXe boot-args.
    nvram_add = cfg.setdefault("NVRAM", {}).setdefault("Add", {}).setdefault(APPLE_NVRAM_GUID, {})
    if not isinstance(nvram_add, dict):
        raise SystemExit(f"NVRAM/Add/{APPLE_NVRAM_GUID} is not a dictionary")

    raw_args = str(nvram_add.get("boot-args", "")).split()
    tokens = [tok for tok in raw_args if tok not in XE_FORBIDDEN_BOOT_ARGS]
    for required in XE_BOOT_ARGS:
        if required not in tokens:
            tokens.append(required)
    nvram_add["boot-args"] = " ".join(tokens)
    nvram_add["csr-active-config"] = XE_CSR_ACTIVE_CONFIG

    # 3. NVRAM -> Delete: delete stale csr-active-config so switching from standard ISO applies 0x803 immediately.
    nvram_del = cfg.setdefault("NVRAM", {}).setdefault("Delete", {}).setdefault(APPLE_NVRAM_GUID, [])
    if not isinstance(nvram_del, list):
        raise SystemExit(f"NVRAM/Delete/{APPLE_NVRAM_GUID} is not an array")
    for key in ("boot-args", "csr-active-config"):
        if key not in nvram_del:
            nvram_del.append(key)

    # 4. PlatformInfo -> Generic: switch to an iGPU-only SMBIOS (default MacBookPro16,2
    # for Big Sur through Tahoe; optional Macmini8,1 for Big Sur through Sequoia) with
    # matching macserial-validated placeholder identity so Xe builds never carry
    # MacPro7,1's serial/MLB, and stock AppleGraphicsDevicePolicy attaches to
    # IntelFBClientControl on ADL-S/RPL-S.
    if smbios not in XE_SMBIOS_PLACEHOLDERS:
        raise SystemExit(f"unsupported Xe SMBIOS: {smbios!r}")
    generic = cfg.get("PlatformInfo", {}).get("Generic")
    if not isinstance(generic, dict):
        raise SystemExit("PlatformInfo/Generic is missing or not a dictionary")
    placeholder = XE_SMBIOS_PLACEHOLDERS[smbios]
    generic["SystemProductName"] = smbios
    generic["SystemSerialNumber"] = placeholder["SystemSerialNumber"]
    generic["MLB"] = placeholder["MLB"]
    generic["SystemUUID"] = placeholder["SystemUUID"]
    generic["ROM"] = placeholder["ROM"]


def add_smbios_usb_personalities(efi_root: Path, target_model: str = DEFAULT_XE_SMBIOS) -> None:
    """Clone MacPro7,1/iMacPro1,1 USB port personalities for target_model in staged kexts.

    Operates strictly on the temporary staging EFI tree so the repository's shared
    USBPorts.kext / USBPorts-Tahoe.kext remain untouched.
    """
    for bundle in ("USBPorts.kext", "USBPorts-Tahoe.kext"):
        info_path = efi_root / "OC" / "Kexts" / bundle / "Contents" / "Info.plist"
        if not info_path.is_file():
            continue
        info = load_plist(info_path)
        personalities = info.get("IOKitPersonalities")
        if not isinstance(personalities, dict):
            continue
        if any(
            isinstance(v, dict) and v.get("model") == target_model
            for v in personalities.values()
        ):
            continue
        added: dict[str, Any] = {}
        for source_model in ("MacPro7,1", "iMacPro1,1"):
            prefix = f"{source_model}-"
            for name, entry in personalities.items():
                if not (isinstance(entry, dict) and entry.get("model") == source_model):
                    continue
                suffix = name[len(prefix):] if name.startswith(prefix) else name
                cloned = copy.deepcopy(entry)
                cloned["model"] = target_model
                added[f"{target_model}-{suffix}"] = cloned
            if added:
                break
        if added:
            personalities.update(added)
            write_plist(info_path, info)
            print(
                f"added {len(added)} {target_model} USB personalities to {info_path}",
                file=sys.stderr,
            )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path, help="Path to base EFI/OC/config.plist")
    parser.add_argument(
        "--smbios",
        choices=ALLOWED_XE_SMBIOS,
        default=DEFAULT_XE_SMBIOS,
        help=(
            "Target iGPU-only SMBIOS for the Xe variant: "
            "MacBookPro16,2 (default, Big Sur through Tahoe) or "
            "Macmini8,1 (desktop, Big Sur through Sequoia 15.8)"
        ),
    )
    parser.add_argument(
        "--in-place",
        action="store_true",
        help="Rewrite config in place (default if --output is omitted)",
    )
    parser.add_argument("--output", type=Path, help="Write overlaid plist to this path")
    parser.add_argument(
        "--efi-root",
        type=Path,
        help="Optional staged EFI directory whose USBPorts*.kext will receive the target SMBIOS personalities",
    )
    args = parser.parse_args()

    cfg = load_plist(args.config)
    apply_xe_overlay(cfg, smbios=args.smbios)

    dest = args.output or args.config
    write_plist(dest, cfg)
    print(f"wrote Xe overlay config ({args.smbios}) to {dest}", file=sys.stderr)
    if args.efi_root:
        add_smbios_usb_personalities(args.efi_root, args.smbios)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
