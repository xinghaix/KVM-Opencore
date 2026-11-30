# KVM-Opencore

**Language:** [中文](README.md) · English

OpenCore images for QEMU/KVM. Upstream OpenCore targets real Macs and Hackintoshes. This tree freezes the QEMU + OVMF + q35 settings that keep a guest booting, and refuses to ship an upgrade until that contract still holds.

This repository is a **clone** of [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) (which itself continues [Leoyzen/KVM-Opencore](https://github.com/Leoyzen/KVM-Opencore)). It is not a new upstream project. The local additions are custom QEMU/KVM configuration, an automated release workflow, and the upgrade/compatibility checks described below.

Release ISOs attach as a CD-ROM (practice aligned with [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO)). Hardware-specific VM settings — Proxmox OS Type Other, USB 3, Navi / RX 6600 XT, newer Intel CPUs, and macOS 26 Tahoe virtual hardware — are in [docs/hardware.en.md](docs/hardware.en.md); those are hypervisor edits, not silent changes to the shared `config.plist`. For experimental 12th/13th/14th-gen Intel Xe-LP iGPU (UHD 730 / 770) VFIO passthrough on Proxmox/KVM, use the separate `--variant xe` build variant (leaves the shared `config.plist` untouched); see [docs/whateverxe.en.md](docs/whateverxe.en.md).

## What this is

GitHub Actions downloads official [acidanthera](https://github.com/acidanthera) RELEASE zips, overlays this tree's QEMU/KVM `config.plist`, ACPI, and custom kexts, runs the **matching** `ocvalidate`, then enforces `scripts/kvm-compat.json` before publishing:

- `OpenCore-<tag>.iso` — real ISO 9660 + UEFI El Torito image. Upload it to the ISO store and attach it as a **CD-ROM**. No disk conversion.
- `OpenCore-<tag>.iso.gz` — the same ISO, gzipped
- `OpenCoreEFIFolder-<tag>.zip` — raw `EFI/` folder
- `upgrade-review.md` — official changelog excerpt from the **pinned OpenCore version to the version in this build**
- `Configuration.pdf` / `SHA256SUMS`

This image natively targets **macOS 10.15.1 Catalina through macOS 26 Tahoe (Darwin 25)** using the `MacPro7,1` SMBIOS, `RestrictEvents.kext`, `MCEReporterDisabler.kext`, split USB port maps (`USBPorts.kext` for `<=24.99.99` and `USBPorts-Tahoe.kext` for `>=25.0.0`), `AGPMInjector.kext` covering both `MacPro7,1` and `iMacPro1,1`, the `_cpuid_set_info`-anchored `cpuid_set_cpufamily` patch (`20.4.0`–`25.99.99`), `hv_vmm_present=0` Apple Services / iCloud patches (`24.0.0`–`25.99.99` for Sequoia & Tahoe), and `CryptexFixup` / `_apfs_filevault_allowed` (`22.1.0`–`25.99.99`). VM smoke-testing on your target macOS releases is still required before publishing; passing config checks is not a substitute for booting a real VM.

> **About macOS 27 (Golden Gate / Darwin 26):** Apple dropped all Intel/x86_64 Macs after macOS 26 Tahoe; **macOS 27 is Apple Silicon-only (M1+)**. Upstream [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg), [acidanthera/Lilu](https://github.com/acidanthera/Lilu), and [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher) all end x86_64 support at Darwin 25 (Tahoe). Therefore **macOS 26 Tahoe is the final x86_64 macOS version** for OpenCore and QEMU/KVM, and this repository does not add macOS 27 / `26.99.99` entries.

## Why a binary bump is not an upgrade

`package-release.sh` swaps official binaries. It does **not** understand the semantic delta between 1.0.8 and 1.0.9. A newer core can:

- Add required `config.plist` keys; missing ones fail `ocvalidate`
- **Change recommended values** for keys we already have — sometimes faster, sometimes a brick
- Ship Sample defaults that are fine on real Macs and fatal on KVM (`Vault=Secure`, `SecureBootModel=Default`, `SetupVirtualMap=true`, `ClearTaskSwitchBit=true`)
- Change VirtIO / boot-device / SMBIOS / CPU behaviour so the guest will not boot
- Reload Bluetooth kexts with the wrong `MinKernel`/`MaxKernel` and bring back the 20-minute boots fixed in v21

So an upgrade is a fixed process. It is not “set `opencore_version` to latest and click Run workflow”, and it is also **not** locking every old value forever and missing official fixes.

## New keys and changed recommended values

`review-upgrade.py` compares the target `Sample.plist` and classifies every delta. The packager **never** overwrites an existing value.

| Class | What to do |
| --- | --- |
| **New keys** | Pick a KVM default and commit it to `EFI/OC/config.plist`. Sample is only a hint. If Sample is unsafe, lock our value in `scripts/kvm-compat.json`. |
| **Locked keys** | Do not follow Sample. Examples: `DummyPowerManagement=true`, `SetupVirtualMap=false`, `Vault=Optional`. Edit the contract only when KVM policy itself changes. |
| **Unlocked value changes** | These are the performance/bugfix candidates. Read the changelog, patch `config.plist`, test with the old disk still attached, commit only if it helps. |

Examples versus OpenCore 1.0.8 Sample:

- Locked for installer CDs: `FixupAppleEfiImages=true`, `DmgLoading=Any`, `UnblockFsConnect=true`.
- Do not follow Sample: `SetupVirtualMap`, `SecureBootModel`, `Vault`, `Timeout`, `DummyPowerManagement`.
- Not performance knobs: MLB / ROM / serial / UUID.

## Required upgrade process

Do these in order. A failed contract check must not be published.

1. **Read the delta**

   ```bash
   python3 scripts/review-upgrade.py --to latest
   ```

   This compares `OPENCORE_VERSION` in `scripts/component-versions.env` to the latest official tag.
   Read every **`[KVM]`** line and the three Sample-delta tables, then the official [acidanthera/OpenCorePkg Changelog](https://github.com/acidanthera/OpenCorePkg/blob/master/Changelog.md) and [Differences](https://dortania.github.io/OpenCore-Install-Guide/differences.html).

2. **Handle the three plist classes. Never paste Sample.plist over this config.**

   `scripts/ensure_oc_config.py` adds **missing** keys only.
   Then use the three tables from `review-upgrade.py`: commit new keys, keep locked values, evaluate candidate value changes one by one.
   Do not leave new keys only in the packager’s temp directory.

3. **Run the contract check**

   ```bash
   python3 scripts/check-kvm-compat.py EFI/OC/config.plist
   make check
   ```

   The contract lives in `scripts/kvm-compat.json` and at least includes:

   | Key | Required value | Why |
   | --- | --- | --- |
   | `DummyPowerManagement` | `true` | QEMU has no real SMC |
   | `ProvideCurrentCpuInfo` | `true` | host-passthrough / Penryn topology |
   | `SetApfsTrimTimeout` | `0` | TRIM on virtual disks is extremely slow at boot |
   | `SetupVirtualMap` | `false` | Breaks boot on many OVMF firmwares |
   | `ClearTaskSwitchBit` | `false` | Hyper-V only |
   | `SecureBootModel` | `Disabled` | Virtual SMBIOS is not a real Mac |
   | `Vault` | `Optional` | Sample `Secure` bricks this image |
   | `Timeout` | `0` | Non-zero can make the installer re-enter itself |
   | `SystemProductName` | `MacPro7,1` | Default SMBIOS for this image (native Catalina 10.15.1 – Tahoe 26) |
   | `Cpuid1Data` | Skylake-SP/W Xeon `0x00050654` (`54060500…`) | Makes macOS accept the virtual CPU (Xeon W signature) |
   | `RestrictEvents` | enabled | Suppresses `MacPro7,1` memory/PCI alerts and supports macOS 26 Tahoe |
   | `USBPorts` / `USBPorts-Tahoe` | `<=24.99.99` / `>=25.0.0` | Splits legacy `AppleUSBMergeNub` and Tahoe `AppleUSBHostMergeProperties` port maps |
   | `BrcmBluetoothInjector` MaxKernel | `20.99.99` | Loading on Monterey+ caused 20-minute boots |
   | `VirtualSMC` | **disabled** | This image uses DummyPowerManagement |
   | `CryptexFixup` | enabled | Required for Ventura – Tahoe 26 on hosts without AVX2 |

4. **Validate with the target `ocvalidate`**, never an older configurator.

   An old tool will not see new keys and will not enforce new rules.

5. **Ship a draft and keep the previous OpenCore disk** for rollback.

   ```bash
   ./scripts/package-release.sh --version v23 --opencore 1.0.8
   ```

   Or tick **draft** in Actions. Keep the previous OpenCore disk attached; switch back if the new one fails. Do not delete it first.

6. **Smoke-test at least these three**

   - OpenCanopy picker appears
   - Installed macOS reaches the desktop
   - Recovery/installer still works if you use them

7. **Then** bump `scripts/component-versions.env` and publish.

   Commit the pin, then Run workflow. Do not use `use_latest` as the normal upgrade path.
   Re-run with **overwrite** to replace the same tag.

8. **Change `scripts/kvm-compat.json` only when the KVM behaviour is intentionally changing.**

   Document why in the docs / review. Do not edit the contract just to make the check green.

## Publishing (after the review)

GitHub → **Actions → Release → Run workflow**:

- `release_version`: e.g. `v23`
- `opencore_version`: a concrete tag such as `1.0.8`. Do not use `latest` for a normal upgrade
- `include_xe` (default `false`): also build and attach the experimental Intel Xe-LP iGPU passthrough variant (`-xe`; see [docs/whateverxe.en.md](docs/whateverxe.en.md)). Tag pushes build the standard variant only
- `xe_smbios` (default `MacBookPro16,2`): SMBIOS for the `-xe` variant when `include_xe=true` (`MacBookPro16,2` for Big Sur–Tahoe 26, or `Macmini8,1` for Big Sur–Sequoia 15.8)
- `draft` / `overwrite`: tick **draft** for initial smoke-testing; re-run the same tag with **overwrite** to replace it

Or:

```bash
git tag v23
git push origin v23
```

Locally (no Xcode):

```bash
make review                         # pinned core → upstream latest
make check                          # standard KVM contract (scripts/kvm-compat.json)
make check-xe                       # experimental Xe variant contract (MacBookPro16,2 + Macmini8,1)
make dist RELEASE_VERSION=v23       # standard release via scripts/package-release.sh (alias: make package, make ci-dist)
make dist-xe RELEASE_VERSION=v23    # experimental Xe variant (optional XE_SMBIOS=Macmini8,1; see docs/whateverxe.en.md)
```

`src/*` submodules are frozen from upstream `v21` (OpenCore 0.9.9) and are kept only under `make legacy-dist` (which builds a legacy GPT `.dmg`, not a CD-ROM ISO). Always use `make dist` / `scripts/package-release.sh` for current releases. `OcBinaryData` is pinned by commit in `scripts/component-versions.env`; because `AudioDxe.efi` is not enabled in this image, the ~7 MiB of unused `Resources/Audio` files is omitted by default (opt in with `INCLUDE_AUDIO_RESOURCES=true`) to keep the FAT16 El Torito ESP safely below the 32 MiB OVMF boundary.

## VM notes

- Releases from this workflow are real CDs. In Proxmox: upload `OpenCore-<tag>.iso` to the ISO storage and attach it as a CD-ROM. In QEMU: `-cdrom OpenCore-<tag>.iso`. Do not import it as a hard disk.
- **Regenerate SMBIOS before signing into Apple services**: `EFI/OC/config.plist` ships shared placeholder `MLB` / `SystemSerialNumber` / `SystemUUID` / `ROM` values. Generate unique values in your own copy before signing into Apple ID, iCloud, or iMessage.
- **macOS installer ISOs from [LongQT-sea/macos-iso-builder](https://github.com/LongQT-sea/macos-iso-builder) (`mkmaciso`)** are not ISO 9660. They are UDF + Apple Partition Map + HFS+ (`hdiutil makehybrid -hfs -udf`). Linux `isoinfo` will say they are not ISO 9660; that is expected. Detection stays on the OpenCore 1.0.8 bless scanner (`BlessOverride` plus the built-in `\System\Library\CoreServices\boot.efi` path), not custom `Misc.Entries` device paths:
  - `\.IABootFiles\boot.efi` and `\com.apple.recovery.boot\boot.efi` (createinstallmedia / recovery)
  - `Install macOS *.app\Contents\SharedSupport\BaseSystem.dmg` if that file exists on a mounted volume
  - `DmgLoading=Any` so those DMGs are not dropped when `SecureBootModel=Disabled`
  If the picker is still empty, attach the **installer** as a disk so APM uses 512-byte sectors (`qm set 105 --sata0 local:iso/macOS_Sonoma_14.8.8.iso,media=disk`). Keep this OpenCore ISO as CD-ROM. Then Reset NVRAM (or delete `efidisk0`) so leftover LongQT `Boot####` entries do not mask the scan.
- Create the VM as **OS Type = Other**. That is required for reliable USB 3 passthrough; it is not an OpenCore plist key. Details: [docs/hardware.en.md](docs/hardware.en.md).
- Older thenickdude releases (`OpenCore-v21.iso` and earlier) were GPT disk images with an `.iso` name. Those still need to be attached as disks.
- Stock OVMF is enough; no patched firmware is required.
- `libvirt.xml` keeps a conservative `Penryn` fallback active (with AMD-only `+sse4a` removed), while recommending the commented **`Skylake-Client` / `Skylake-Client-v4`** (AVX2) model for **Ventura – Tahoe 26**. On a modern Intel host, `host-passthrough` only exposes your real CPU signature if you also clear the Skylake-SP/W `Cpuid1Data` (`0x00050654`) + `Cpuid1Mask` spoof in a **private** config. 12th-gen and newer hybrid CPUs often need P-cores only, or a named model such as `Skylake-Client`. See [docs/hardware.en.md](docs/hardware.en.md).
- RX 6600 XT / other Navi: add `agdpmod=pikera` yourself. It is not in the shared ISO (it breaks Polaris).
- 12th/13th/14th-gen Intel Xe-LP iGPU (UHD 730 / 770) VFIO passthrough: do not use the standard ISO; build the separate experimental `--variant xe` image (powered by [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe)) as documented in [docs/whateverxe.en.md](docs/whateverxe.en.md).

### macOS 26 Tahoe notes

- **Audio (`AppleHDA` removed)**: Apple removed `AppleHDA` in macOS 26 Tahoe, so onboard/emulated analog HDA audio no longer works on Tahoe (`AppleALC.kext` remains enabled for Catalina–Sequoia and loads harmlessly on Tahoe). Use **GPU HDMI/DP audio**, **USB audio**, or QEMU **`virtio-sound`** on Tahoe.
- **FileVault 2 (`apfs_aligned.efi`)**: Tahoe's embedded APFS UEFI driver has a bug that rejects valid FileVault 2 passwords. To keep `GlobalConnect`/`JumpstartHotPlug` working for PCI-passthrough NVMe on OVMF, this image keeps `UEFI → APFS → EnableJumpstart = true` by default and bundles `EFI/OC/Drivers/apfs_aligned.efi` (macOS 15.5 APFS driver from `OcBinaryData`) in `UEFI → Drivers` with `Enabled = false` and `HideVerbose = true`. If you use FileVault 2 on Tahoe, enable `apfs_aligned.efi` (keeping `HideVerbose = true`) and set `UEFI → APFS → EnableJumpstart = false` in a private config.
- **Network (`virtio-net-pci` / `vmxnet3`)**: `e1000-82545em` is obsolete and dropped on newer macOS (including Tahoe 26). Switch to **`virtio-net-pci`** (libvirt `<model type='virtio'/>`, native in macOS 11–26) or **`vmxnet3`** (native in macOS 10.11–26), placed on PCI `bus='0x00'` at a numeric slot (`0x0y`).
- **Pointer (`virtio-tablet`)**: QEMU `usb-tablet` can cause random cursor freezes on Tahoe 26. Switch to **`virtio-tablet`** (libvirt `<input type='tablet' bus='virtio'/>`) or use USB controller/device passthrough.
- **Bluetooth (`BlueToolFixup` NVRAM requirements)**: `BlueToolFixup` 2.7.2 supports Tahoe; on **macOS 15 Sequoia and macOS 26 Tahoe**, the `bluetoothExternalDongleFailed` and `bluetoothInternalControllerInfo` NVRAM variables are **required** (`-btlfxnvramcheck` applies only to macOS 14 Sonoma and earlier and has no effect on Sequoia/Tahoe; add `-btlfxboardid` if board-id patching is needed). See [docs/hardware.en.md](docs/hardware.en.md).

## Acknowledgments

This tree would not exist without the upstream projects it clones and the docs it borrowed:

- [Leoyzen/KVM-Opencore](https://github.com/Leoyzen/KVM-Opencore) — original QEMU/KVM OpenCore image and ACPI/libvirt layout.
- [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) — source clone: build system, release numbering, and the QEMU/KVM `config.plist` this repo still ships.
- [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO), [LongQT-sea/macos-iso-builder](https://github.com/LongQT-sea/macos-iso-builder) (`mkmaciso`), and [LongQT-sea/qemu-cpu-guide](https://github.com/LongQT-sea/qemu-cpu-guide) — real CD-ROM ISO packaging, hybrid installer ISOs, Proxmox usage, and the Skylake-vs-`host` CPU discussion.
- [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg), [acidanthera/Lilu](https://github.com/acidanthera/Lilu), [acidanthera/WhateverGreen](https://github.com/acidanthera/WhateverGreen), [acidanthera/VirtualSMC](https://github.com/acidanthera/VirtualSMC), [acidanthera/AppleALC](https://github.com/acidanthera/AppleALC), [acidanthera/BrcmPatchRAM](https://github.com/acidanthera/BrcmPatchRAM), [acidanthera/CryptexFixup](https://github.com/acidanthera/CryptexFixup), [acidanthera/RestrictEvents](https://github.com/acidanthera/RestrictEvents), and [acidanthera/OcBinaryData](https://github.com/acidanthera/OcBinaryData) — official OpenCore, kext, and OpenCanopy / `apfs_aligned.efi` resource releases.
- [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe), [b00t0x/WhateverXe-Graphics](https://github.com/b00t0x/WhateverXe-Graphics), and [b00t0x/AMFIAnchor](https://github.com/b00t0x/AMFIAnchor) — Lilu iGPU plugin, signed graphics driver payloads, and AMFI trust anchor used by the experimental Intel Xe-LP passthrough variant.
- [dortania/OpenCore-Install-Guide](https://github.com/dortania/OpenCore-Install-Guide), [dortania/GPU-Buyers-Guide](https://github.com/dortania/GPU-Buyers-Guide), and [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher) — OpenCore Install Guide, GPU Buyers Guide (including Navi / `agdpmod=pikera`), and APFS FileVault / Tahoe compatibility references.
- [AMD-OSX/AMD_Vanilla](https://github.com/AMD-OSX/AMD_Vanilla) — `_cpuid_set_info`-anchored `cpuid_set_cpufamily` kernel patch.
- [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM) — QEMU USB/xHCI (`msi=off`) patterns and `hv_vmm_present=0` Apple Services patches.
- [Nick Sherlock (nicksherlock.com)](https://www.nicksherlock.com/) — Proxmox macOS guides (OS Type Other, `ProvideCurrentCpuInfo`, USB 3).
