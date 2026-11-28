#!/usr/bin/env python3
"""Fail if config.plist drifts from the KVM/QEMU compatibility contract."""

from __future__ import annotations

import argparse
import json
import plistlib
import sys
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parent
DEFAULT_CONTRACT = ROOT / "kvm-compat.json"


def load_plist(path: Path) -> dict[str, Any]:
    with path.open("rb") as handle:
        data = plistlib.load(handle)
    if not isinstance(data, dict):
        raise SystemExit(f"{path} is not a dictionary plist")
    return data


def walk(cfg: dict[str, Any], path: list[str]) -> Any:
    node: Any = cfg
    for key in path:
        if not isinstance(node, dict) or key not in node:
            raise KeyError("/".join(path))
        node = node[key]
    return node


def hex_of(value: Any) -> str:
    if isinstance(value, (bytes, bytearray)):
        return bytes(value).hex()
    raise TypeError(f"expected data, got {type(value).__name__}")


def find_kext(cfg: dict[str, Any], bundle: str) -> dict[str, Any] | None:
    entries = cfg.get("Kernel", {}).get("Add", [])
    if not isinstance(entries, list):
        return None
    for item in entries:
        if isinstance(item, dict) and item.get("BundlePath") == bundle:
            return item
    return None


def find_kext_index(cfg: dict[str, Any], bundle: str) -> int | None:
    entries = cfg.get("Kernel", {}).get("Add", [])
    if not isinstance(entries, list):
        return None
    for idx, item in enumerate(entries):
        if isinstance(item, dict) and item.get("BundlePath") == bundle:
            return idx
    return None


def find_kernel_patch(cfg: dict[str, Any], match: dict[str, Any]) -> dict[str, Any] | None:
    entries = cfg.get("Kernel", {}).get("Patch", [])
    if not isinstance(entries, list):
        return None
    for item in entries:
        if not isinstance(item, dict):
            continue
        if "identifier" in match and item.get("Identifier") != match["identifier"]:
            continue
        if "base" in match and item.get("Base") != match["base"]:
            continue
        if "find_hex" in match:
            try:
                if hex_of(item.get("Find", b"")) != match["find_hex"].lower():
                    continue
            except TypeError:
                continue
        if "replace_hex" in match:
            try:
                if hex_of(item.get("Replace", b"")) != match["replace_hex"].lower():
                    continue
            except TypeError:
                continue
        if "comment_contains" in match:
            if match["comment_contains"].lower() not in str(item.get("Comment", "")).lower():
                continue
        return item
    return None


def find_driver(cfg: dict[str, Any], name: str) -> dict[str, Any] | None:
    entries = cfg.get("UEFI", {}).get("Drivers", [])
    if not isinstance(entries, list):
        return None
    for item in entries:
        if isinstance(item, dict) and item.get("Path") == name:
            return item
    return None


def find_acpi(cfg: dict[str, Any], name: str) -> dict[str, Any] | None:
    entries = cfg.get("ACPI", {}).get("Add", [])
    if not isinstance(entries, list):
        return None
    for item in entries:
        if isinstance(item, dict) and item.get("Path") == name:
            return item
    return None


def extract_usbports_models(plist_data: dict[str, Any]) -> set[str]:
    models: set[str] = set()
    personalities = plist_data.get("IOKitPersonalities", {})
    if not isinstance(personalities, dict):
        return models
    for item in personalities.values():
        if not isinstance(item, dict):
            continue
        model = item.get("model")
        if isinstance(model, str):
            models.add(model)
        elif isinstance(model, list):
            for entry in model:
                if isinstance(entry, str):
                    models.add(entry)
    return models


def extract_agpm_models(plist_data: dict[str, Any]) -> set[str]:
    models: set[str] = set()
    personalities = plist_data.get("IOKitPersonalities", {})
    if not isinstance(personalities, dict):
        return models
    for item in personalities.values():
        if not isinstance(item, dict):
            continue
        machines = item.get("Machines")
        if isinstance(machines, dict):
            for key in machines:
                if isinstance(key, str):
                    models.add(key)
    return models


def resolve_kexts_dir(config_path: Path, efi_root: Path | None) -> Path:
    if efi_root is not None:
        return efi_root / "OC" / "Kexts"
    sibling = config_path.resolve().parent / "Kexts"
    if sibling.is_dir():
        return sibling
    repo_kexts = ROOT.parent / "EFI" / "OC" / "Kexts"
    if repo_kexts.is_dir():
        return repo_kexts
    return sibling


def check_local_kext_smbios(cfg: dict[str, Any], kexts_dir: Path) -> int:
    failures = 0
    smbios = cfg.get("PlatformInfo", {}).get("Generic", {}).get("SystemProductName")
    if not isinstance(smbios, str) or not smbios:
        report(
            False,
            "PlatformInfo/Generic/SystemProductName is missing or empty; cannot verify local kext SMBIOS consistency",
        )
        return 1

    entries = cfg.get("Kernel", {}).get("Add", [])
    if not isinstance(entries, list):
        return 0

    enabled_bundles: list[str] = []
    for item in entries:
        if not isinstance(item, dict) or not item.get("Enabled"):
            continue
        bundle = item.get("BundlePath")
        if not isinstance(bundle, str):
            continue
        if (bundle.startswith("USBPorts") and bundle.endswith(".kext")) or bundle == "AGPMInjector.kext":
            enabled_bundles.append(bundle)

    if not enabled_bundles:
        return 0

    print()
    print("=== Local Kext SMBIOS Consistency ===")
    for bundle in enabled_bundles:
        info_path = kexts_dir / bundle / "Contents" / "Info.plist"
        if not info_path.is_file():
            report(
                False,
                f"{bundle} Info.plist missing at {info_path}",
                why_en=f"Enabled local kext {bundle} must exist so its SMBIOS personalities can be verified.",
                why_zh=f"已启用的本地 kext {bundle} 必须存在，才能校验其 SMBIOS 配置是否一致。",
            )
            failures += 1
            continue

        plist_data = load_plist(info_path)
        if bundle == "AGPMInjector.kext":
            models = extract_agpm_models(plist_data)
        else:
            models = extract_usbports_models(plist_data)

        ok = smbios in models
        report(
            ok,
            f"{bundle} SMBIOS match for {smbios!r} (models={sorted(models)})",
            why_en=(
                ""
                if ok
                else f"SystemProductName {smbios!r} is missing from {bundle}/Contents/Info.plist; macOS will ignore this kext."
            ),
            why_zh=(
                ""
                if ok
                else f"{bundle}/Contents/Info.plist 缺少 SystemProductName={smbios!r}，macOS 将忽略该 kext。"
            ),
        )
        failures += int(not ok)
    return failures


def report(ok: bool, title: str, why_en: str = "", why_zh: str = "") -> None:
    mark = "OK  " if ok else "FAIL"
    print(f"{mark} {title}")
    if why_en:
        print(f"     EN: {why_en}")
    if why_zh:
        print(f"     ZH: {why_zh}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path, help="Path to EFI/OC/config.plist")
    parser.add_argument(
        "--contract",
        type=Path,
        default=DEFAULT_CONTRACT,
        help="KVM compatibility contract (default: scripts/kvm-compat.json)",
    )
    parser.add_argument(
        "--efi-root",
        type=Path,
        help="Optional EFI root used to check that ACPI/kext files exist on disk",
    )
    args = parser.parse_args()

    contract = json.loads(args.contract.read_text(encoding="utf-8"))
    cfg = load_plist(args.config)
    failures = 0

    print("=== KVM/QEMU compatibility contract ===")
    print(f"config:   {args.config}")
    print(f"contract: {args.contract}")
    print()

    for item in contract.get("settings", []):
        path = item["path"]
        label = "/".join(path)
        why_en = item.get("why_en", "")
        why_zh = item.get("why_zh", "")
        try:
            actual = walk(cfg, path)
        except KeyError:
            report(False, f"{label} is missing", why_en, why_zh)
            failures += 1
            continue
        if "equals_hex" in item:
            try:
                got = hex_of(actual)
            except TypeError as exc:
                report(False, f"{label}: {exc}", why_en, why_zh)
                failures += 1
                continue
            expect = item["equals_hex"].lower()
            ok = got == expect
            report(ok, f"{label} = {got} (want {expect})", why_en, why_zh)
            failures += int(not ok)
            continue
        if "contains_tokens" in item or "forbids_tokens" in item:
            if not isinstance(actual, str):
                report(False, f"{label}: expected string, got {type(actual).__name__}", why_en, why_zh)
                failures += 1
                continue
            tokens = set(actual.split())
            missing = [t for t in item.get("contains_tokens", []) if t not in tokens]
            forbidden = [t for t in item.get("forbids_tokens", []) if t in tokens]
            ok = not missing and not forbidden
            detail = []
            if missing:
                detail.append(f"missing {missing}")
            if forbidden:
                detail.append(f"forbidden {forbidden}")
            suffix = f" ({'; '.join(detail)})" if detail else ""
            report(ok, f"{label} = {actual!r}{suffix}", why_en, why_zh)
            failures += int(not ok)
            continue
        if "contains_items" in item:
            if not isinstance(actual, list):
                report(False, f"{label}: expected array, got {type(actual).__name__}", why_en, why_zh)
                failures += 1
                continue
            missing = [v for v in item["contains_items"] if v not in actual]
            ok = not missing
            suffix = f" (missing {missing})" if missing else ""
            report(ok, f"{label} contains {item['contains_items']}{suffix}", why_en, why_zh)
            failures += int(not ok)
            continue
        if "one_of" in item:
            allowed = item["one_of"]
            ok = actual in allowed
            report(ok, f"{label} = {actual!r} (want one of {allowed!r})", why_en, why_zh)
            failures += int(not ok)
            continue
        expect = item["equals"]
        ok = actual == expect
        report(ok, f"{label} = {actual!r} (want {expect!r})", why_en, why_zh)
        failures += int(not ok)

    print()
    print("=== DeviceProperties ===")
    for pci, spec in contract.get("device_properties", {}).items():
        node = cfg.get("DeviceProperties", {}).get("Add", {}).get(pci)
        why_en = spec.get("why_en", "")
        why_zh = spec.get("why_zh", "")
        if not isinstance(node, dict):
            report(False, f"{pci} is missing", why_en, why_zh)
            failures += 1
            continue
        for key in ("compatible", "name"):
            if key in spec:
                ok = node.get(key) == spec[key]
                report(ok, f"{pci}/{key} = {node.get(key)!r} (want {spec[key]!r})", why_en, why_zh)
                failures += int(not ok)
        if "device-id_hex" in spec:
            try:
                got = hex_of(node.get("device-id"))
            except TypeError:
                got = ""
            expect = spec["device-id_hex"].lower()
            ok = got == expect
            report(ok, f"{pci}/device-id = {got} (want {expect})", why_en, why_zh)
            failures += int(not ok)

    print()
    print("=== Kexts ===")
    for spec in contract.get("kexts", []):
        bundle = spec["bundle"]
        why_en = spec.get("why_en", "")
        why_zh = spec.get("why_zh", "")
        entry = find_kext(cfg, bundle)
        if entry is None:
            report(False, f"{bundle} is not in Kernel/Add", why_en, why_zh)
            failures += 1
            continue
        if "enabled" in spec:
            ok = bool(entry.get("Enabled")) is bool(spec["enabled"])
            report(
                ok,
                f"{bundle} Enabled={entry.get('Enabled')!r} (want {spec['enabled']!r})",
                why_en,
                why_zh,
            )
            failures += int(not ok)
        if spec.get("min") is not None:
            ok = entry.get("MinKernel") == spec["min"]
            report(ok, f"{bundle} MinKernel={entry.get('MinKernel')!r} (want {spec['min']!r})", why_en, why_zh)
            failures += int(not ok)
        if spec.get("max") is not None:
            ok = entry.get("MaxKernel") == spec["max"]
            report(ok, f"{bundle} MaxKernel={entry.get('MaxKernel')!r} (want {spec['max']!r})", why_en, why_zh)
            failures += int(not ok)
        if args.efi_root and spec.get("enabled", True):
            info = args.efi_root / "OC" / "Kexts" / bundle / "Contents" / "Info.plist"
            ok = info.is_file()
            report(ok, f"file {info.relative_to(args.efi_root)}")
            failures += int(not ok)

    for chain in contract.get("kext_order", []):
        indices = [find_kext_index(cfg, bundle) for bundle in chain]
        ok = all(i is not None for i in indices) and indices == sorted(i for i in indices if i is not None)
        report(ok, f"Kernel/Add load order: {' < '.join(chain)} (indices={indices})")
        failures += int(not ok)

    if contract.get("kernel_patches"):
        print()
        print("=== Kernel Patches ===")
        for spec in contract["kernel_patches"]:
            name = spec["name"]
            why_en = spec.get("why_en", "")
            why_zh = spec.get("why_zh", "")
            entry = find_kernel_patch(cfg, spec.get("match", {}))
            if entry is None:
                report(False, f"{name} is not in Kernel/Patch", why_en, why_zh)
                failures += 1
                continue
            if "enabled" in spec:
                ok = bool(entry.get("Enabled")) is bool(spec["enabled"])
                report(
                    ok,
                    f"{name} Enabled={entry.get('Enabled')!r} (want {spec['enabled']!r})",
                    why_en,
                    why_zh,
                )
                failures += int(not ok)
            if spec.get("min") is not None:
                ok = entry.get("MinKernel") == spec["min"]
                report(ok, f"{name} MinKernel={entry.get('MinKernel')!r} (want {spec['min']!r})", why_en, why_zh)
                failures += int(not ok)
            if spec.get("max") is not None:
                ok = entry.get("MaxKernel") == spec["max"]
                report(ok, f"{name} MaxKernel={entry.get('MaxKernel')!r} (want {spec['max']!r})", why_en, why_zh)
                failures += int(not ok)
            if "base" in spec:
                ok = entry.get("Base") == spec["base"]
                report(ok, f"{name} Base={entry.get('Base')!r} (want {spec['base']!r})", why_en, why_zh)
                failures += int(not ok)
            for field_name, plist_key in (("mask_hex", "Mask"), ("replace_hex", "Replace")):
                if field_name in spec:
                    try:
                        got = hex_of(entry.get(plist_key, b""))
                    except TypeError as exc:
                        report(False, f"{name} {plist_key}: {exc}", why_en, why_zh)
                        failures += 1
                        continue
                    expect = spec[field_name].lower()
                    ok = got == expect
                    report(ok, f"{name} {plist_key}={got} (want {expect})", why_en, why_zh)
                    failures += int(not ok)

    failures += check_local_kext_smbios(cfg, resolve_kexts_dir(args.config, args.efi_root))

    if args.efi_root and contract.get("forbid_efi_paths"):
        print()
        print("=== Forbidden EFI paths ===")
        for rel in contract["forbid_efi_paths"]:
            target = args.efi_root / rel
            ok = not target.exists()
            report(ok, f"absent {rel}")
            failures += int(not ok)

    print()
    print("=== Drivers / ACPI ===")
    for item in contract.get("drivers", []):
        if isinstance(item, str):
            name = item
            want_enabled = True
            want_hide_verbose = None
            why_en = ""
            why_zh = ""
        else:
            name = item["path"]
            want_enabled = item.get("enabled", True)
            want_hide_verbose = item.get("hide_verbose")
            why_en = item.get("why_en", "")
            why_zh = item.get("why_zh", "")

        entry = find_driver(cfg, name)
        if entry is None:
            report(False, f"UEFI/Drivers {name} is missing", why_en, why_zh)
            failures += 1
        else:
            ok = bool(entry.get("Enabled")) is bool(want_enabled)
            report(
                ok,
                f"UEFI/Drivers {name} Enabled={entry.get('Enabled')!r} (want {want_enabled!r})",
                why_en,
                why_zh,
            )
            failures += int(not ok)
            if want_hide_verbose is not None:
                hv_ok = bool(entry.get("HideVerbose")) is bool(want_hide_verbose)
                report(
                    hv_ok,
                    f"UEFI/Drivers {name} HideVerbose={entry.get('HideVerbose')!r} (want {want_hide_verbose!r})",
                    why_en,
                    why_zh,
                )
                failures += int(not hv_ok)
        if args.efi_root:
            path = args.efi_root / "OC" / "Drivers" / name
            exists = path.is_file()
            report(exists, f"file OC/Drivers/{name}")
            failures += int(not exists)
    for name in contract.get("acpi", []):
        entry = find_acpi(cfg, name)
        ok = bool(entry and entry.get("Enabled"))
        report(ok, f"ACPI/Add {name} Enabled")
        failures += int(not ok)
        if args.efi_root:
            path = args.efi_root / "OC" / "ACPI" / name
            exists = path.is_file()
            report(exists, f"file OC/ACPI/{name}")
            failures += int(not exists)

    print()
    if failures:
        print(f"{failures} KVM compatibility check(s) failed.")
        print("Do not publish this image. See README.md / README.en.md upgrade process.")
        return 1
    print("KVM compatibility contract passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
