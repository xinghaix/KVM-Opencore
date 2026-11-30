# Experimental Intel Xe-LP iGPU Passthrough Variant (WhateverXe / PVE 9.2 + i5-13400)

**Language:** [中文](whateverxe.md) · English

[Back to README](../README.en.md) · [Back to hardware notes](hardware.en.md)

> **Experimental status:** Upstream [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe) testing is bare-metal only. This repository's `xe` variant builds a cleanly separated OpenCore ISO that satisfies upstream kext/SIP/boot-arg rules and passes both `ocvalidate` and a dedicated KVM contract, but **does not guarantee** physical display output on every motherboard/ROM/Proxmox combination. Always keep a standard OpenCore ISO and a VM snapshot for rollback.

## 1. Strict Boundaries (Read First)

This repository supports WhateverXe via a **separate build variant (`--variant xe`)** so the default shared ISO stays completely untouched. Four layers have distinct responsibilities:

| Layer | Owns | Explicitly does **not** own |
| --- | --- | --- |
| **1. Standard ISO (`--variant standard`)** | Base `EFI/OC/config.plist` + `scripts/kvm-compat.json`, with `WhateverGreen.kext` + `MacPro7,1` enabled for virtual displays and AMD dGPU passthrough (RX 580 / RX 6600 XT, etc.) | No `WhateverXe`, no `AMFIAnchor`, zero behavioral drift from `xe` changes |
| **2. Experimental Xe ISO (`--variant xe`)** | Generated at package time by `scripts/apply_xe_overlay.py` from the base plist, validated by `ocvalidate` + `scripts/kvm-compat-xe.json`, emitting `OpenCore-<tag>-xe.iso`; enables `AMFIAnchor` + `AMFIAnchorInjector` + `WhateverXe`, disables & omits `WhateverGreen.kext`, disables `AGPMInjector.kext`, sets `csr-active-config=0x803` (+ `NVRAM/Delete`), `-allow3d -disablegfxfirmware`, and an iGPU-only SMBIOS (default `MacBookPro16,2`, optional `--xe-smbios Macmini8,1`), and clones matching USB personalities into staged `USBPorts.kext` / `USBPorts-Tahoe.kext` | **Never edits** checked-in `EFI/OC/config.plist` or shared kexts; **never use for AMD dGPUs**; **does not bundle** the guest `.pkg` graphics payloads; does not hardcode per-host 60 MiB DVMT patches or private serials |
| **3. Host BIOS / Proxmox VE 9.2 / QEMU** | VT-d, 96 MiB DVMT, `i915` blacklisting & `vfio-pci` binding, Gen12 GOP ROM, `q35` + `ovmf` + `vga: none`, attaching the iGPU directly on root bus `bus=pcie.0,addr=0x2`, exposing `x-igd-opregion=on` (and `x-igd-gms=3` if needed), i5-13400 CPU model / P-core affinity | An OpenCore ISO cannot substitute for host BIOS settings, VFIO binding, OpRegion/VBT, or a GOP ROM |
| **4. Guest macOS & private overrides** | Installing the matching [b00t0x/WhateverXe-Graphics](https://github.com/b00t0x/WhateverXe-Graphics/releases) `.pkg` inside macOS (writes under `/Library` and rebuilds AuxKC); regenerating unique `MacBookPro16,2` / `Macmini8,1` SMBIOS values before Apple services; adding `-igfxdvmt` + `DeviceProperties` in a private copy if firmware DVMT is locked at 60 MiB | This repo does not mirror signed `WhateverXe-Graphics` payloads or mint private SMBIOS identities |

### Standard vs `xe` Variant Matrix

| Item | `standard` (default) | `xe` (experimental Intel Xe-LP variant) |
| --- | --- | --- |
| Output filenames | `OpenCore-<tag>.iso` / `OpenCoreEFIFolder-<tag>.zip` | `OpenCore-<tag>-xe.iso` / `OpenCoreEFIFolder-<tag>-xe.zip` |
| Target GPU setup | Virtual VGA or AMD dGPU passthrough (Polaris / Vega / Navi) | **Only** full VFIO PF passthrough of supported Intel Xe-LP iGPUs (e.g. 12th/13th/14th-gen UHD 730 / 770) |
| Graphics Lilu plugin | `WhateverGreen.kext` (enabled) | `WhateverXe.kext` (enabled; `WhateverGreen.kext` physically omitted) |
| AMFI trust anchor | None | `AMFIAnchor.kext` + `AMFIAnchorInjector.kext` (immediately after `Lilu.kext`; AMFI stays enabled) |
| `AGPMInjector.kext` | Enabled (`MacPro7,1` / `iMacPro1,1` `GFX0`) | Disabled |
| `USBPorts*.kext` | Matches `MacPro7,1` / `iMacPro1,1` | Automatically clones target SMBIOS personalities in staging (Sequoia-and-earlier + Tahoe) |
| `csr-active-config` | `260f0000` (`0x0F26`) | `03080000` (`0x0803`, plus `NVRAM/Delete` entry so stale NVRAM is replaced) |
| `boot-args` | `keepsyms=1` | `keepsyms=1 -allow3d -disablegfxfirmware` |
| Default SMBIOS | `MacPro7,1` (dGPU workstation, Catalina → Tahoe 26) | Default **`MacBookPro16,2`** (iGPU-only AGDP, Big Sur → Tahoe 26); optional `--xe-smbios Macmini8,1` (iGPU-only desktop, Big Sur → Sequoia 15.8) |
| Compatibility contract | `scripts/kvm-compat.json` | `scripts/kvm-compat-xe.json` |
| CI release default | Always built | **Off by default** (`include_xe=false`); opt-in via workflow dispatch |

## 2. Hardware & macOS Scope (i5-13400 / UHD 730 Notes)

### Supported PCI IDs vs Unsupported Generations

- **Supported desktop UHD 730 / 770 (`GT::ADLSSmall`, automatic detection — no `device-id` spoof needed):**
  - 12th-gen Alder Lake-S: `0x4680` / `0x4690` (UHD 770), `0x4682` / `0x4692` (UHD 730), `0x4693` (UHD 710), etc.
  - 13th/14th-gen Raptor Lake-S: `0xA780` (UHD 770), `0xA782` (UHD 730), etc.
  - **i5-13400 stepping note:** The Core i5-13400 ships in both **B0 stepping (Raptor Lake-S, `0xA782`)** and **C0 stepping (Alder Lake-S, `0x4692`)**. Both IDs are handled by `WhateverXe`'s `GT::ADLSSmall` backend; check your exact PCI ID on the host with `lspci -nn | grep -i vga`.
- **Unsupported (do not use the `xe` variant):**
  - **11th-gen Rocket Lake-S** (e.g. i5-11400 UHD 730 `0x4C8B`, UHD 750 `0x4C8A`): display control not implemented upstream.
  - **Meteor Lake (Xe-LPG) and Xe2+**: no support planned upstream.
  - **Intel SR-IOV VFs** (e.g. `i915-sriov-dkms`): VFs lack the native display engine and VBT; **full VFIO PF passthrough (`0000:00:02.0`) is required**.

### Motherboard Connector Wiring Limit (DDI / PHY)

In `WhateverXe/kern_alderlake_s.hpp` (`0.8.6`), ADL-S / RPL-S currently supports **only physical DDI A / TC1 / TC2 (PHY A / B / C)**. **TC3 / TC4 (PHY D / E) are not yet supported.**

- Community reports already confirm UHD 730 (`0x4692`) Metal 2 + 1536 MiB VRAM on boards whose HDMI sits on PHY A/B/C (e.g. B660 / Z690 motherboards).
- Many budget **H610 motherboards** wire their sole HDMI output to TC3/TC4, causing `ADLSFirmwareRoutes` to exclude all ports (7 MiB VESA or black screen; see upstream Issues #98 / #174 / #207).
- **Check your board wiring on the Proxmox host before passthrough** (while `i915` is still loaded and a monitor is connected):

  ```bash
  # Method 1: inspect DDI / PHY bindings from i915 boot logs (with a monitor connected)
  dmesg | grep -iE 'i915.*(ddi|phy|hdmi|dp|vbt)'

  # Method 2: install intel-gpu-tools and decode the host VBT to see each connector's DVO/DDI
  apt-get update && apt-get install -y intel-gpu-tools
  intel_vbt_decode /sys/kernel/debug/dri/0/i915_vbt | grep -E 'Child device|DVO Port|Device type|DDC Pin|AUX Channel'
  ```

  If the physical HDMI/DP port you need sits only on TC3 / TC4 (PHY D / E), wait for upstream `WhateverXe` to add TC3/TC4 clock routing support.

### SMBIOS & `AppleGraphicsDevicePolicy` (AGDP) Boundary

Upstream `AppleIntelTGLCompat/GraphicsPolicy.plist` currently overrides AGDP only for **Display13** (`N97FramebufferBackendReady=true`, i.e. ADL-N/P), **not** desktop ADL-S / RPL-S (Display12). Desktop UHD 730 / 770 therefore relies on stock `AppleGraphicsDevicePolicy` matching your SMBIOS (confirmed across upstream Issues **#121 / #214 / #215**):

- **Avoid `iMac20,1` / `iMacPro1,1`:** Real `iMac20,1` drives its display from an AMD dGPU (its Intel iGPU is headless), so stock AGDP never attaches to `IntelFBClientControl`, AGDC registration fails, and `WindowServer` aborts (`0 of 3 framebuffers opened`).
- **Avoid `MacPro7,1`:** On Tahoe displays may come up, but AppleGVA rejects the `MacPro7,1` board-id for Intel hardware video decode (Issue #214).
- **Default `MacBookPro16,2` (2020 13" 4×TB3):** The **only** Intel Mac model that is both **iGPU-only** (native AGDP attachment to Intel framebuffers) and **officially supported from Big Sur 11 through macOS 26 Tahoe**.
- **Optional `--xe-smbios Macmini8,1` (desktop, Big Sur 11 → Sequoia 15.8):** iGPU-only desktop SMBIOS verified on Sequoia 15.8.3 in Issues #121 (UHD 770) and #215 (UHD 730 `0x4692`). **Apple dropped `Macmini8,1` in macOS 26 Tahoe**, so use it only for Sequoia and earlier.
- **Bare-metal NVIDIA coexistence note:** An unmasked NVIDIA dGPU in the same machine can hang at `TGL accelerator start entered` (#121). In Proxmox/KVM this is naturally avoided as long as you do not pass through an NVIDIA card and keep `vga: none`.

### Supported macOS Versions

`WhateverXe` and `WhateverXe-Graphics` require exact macOS point-release matching; do not install the `.pkg` on an older point release:

| macOS | Required version |
| --- | --- |
| Big Sur | `11.7.11` |
| Monterey | `12.7.6` |
| Ventura | `13.7.8` |
| Sonoma | `14.8.9` |
| Sequoia | `15.8.x` |
| Tahoe | `26.7` or newer |

## 3. Building & Validating the `xe` Variant

Component versions are pinned in [scripts/component-versions.env](../scripts/component-versions.env) (`WHATEVERXE_VERSION`, `AMFIANCHOR_VERSION`, `WHATEVERXE_GRAPHICS_VERSION`).

Locally (macOS or Linux, no Xcode required):

```bash
# Validate both MacBookPro16,2 and Macmini8,1 overlays + staged USB port maps
make check-xe

# Default build (MacBookPro16,2 — Big Sur through macOS 26 Tahoe)
make dist-xe RELEASE_VERSION=v23

# Desktop Sequoia-and-earlier alternative (Macmini8,1 — Big Sur through Sequoia 15.8)
make dist-xe RELEASE_VERSION=v23 XE_SMBIOS=Macmini8,1
# or directly:
./scripts/package-release.sh --variant xe --xe-smbios Macmini8,1 --version v23
```

The packaging script automatically:
1. Downloads the pinned OpenCore, Lilu (≥ 1.7.2), `WhateverXe-*-RELEASE.zip`, `AMFIAnchor-*-Release.zip`, and the matching-tag `AMFIAnchorInjector.kext/Contents/Info.plist`;
2. Skips and ensures removal of `WhateverGreen.kext`, copying only kext bundles (stripping `.dSYM` directories) to keep the FAT16 El Torito ESP safely below 32 MiB;
3. Runs `scripts/apply_xe_overlay.py` on the staged `config.plist` copy (never modifying checked-in files);
4. Validates with both the **target version of `ocvalidate`** and `scripts/check-kvm-compat.py --contract scripts/kvm-compat-xe.json`;
5. Emits `dist/OpenCore-<tag>-xe.iso`, `dist/OpenCore-<tag>-xe.iso.gz`, `dist/OpenCoreEFIFolder-<tag>-xe.zip`, `dist/release-notes-xe.md`, and `dist/SHA256SUMS-xe`.

In GitHub Actions: run **Actions → Release → Run workflow**, tick **`include_xe`**, and optionally pick `xe_smbios` (`MacBookPro16,2` or `Macmini8,1`, preferably together with **`draft`** for smoke-testing). Standard tag pushes and default dispatches leave `include_xe=false`.

## 4. Proxmox VE 9.2 + i5-13400 Step-by-Step Guide

### Stage 0: Host BIOS & PVE 9.2 Preparation

1. **Motherboard BIOS**:
   - Enable **Intel VT-d** (IOMMU) and **Above 4G Decoding**;
   - Disable **CSM** (pure UEFI);
   - Set **DVMT Pre-Allocated** to **96 MiB** (if BIOS caps at 64 MiB or is locked at 60 MiB, see `x-igd-gms=3` and `-igfxdvmt` in Section 5 below).
2. **Confirm iGPU PCI address and ID**:

   ```bash
   lspci -nn | grep -iE 'vga|display'
   # i5-13400 typically shows: 00:02.0 VGA compatible controller [0300]: Intel Corporation ... [8086:a782] or [8086:4692]
   ```

3. **Enable IOMMU & pre-bind `vfio-pci`**:
   - Check whether PVE 9.2 uses GRUB or `systemd-boot` (common on ZFS UEFI installs):
     - **GRUB**: add `intel_iommu=on iommu=pt initcall_blacklist=sysfb_init` (or `video=efifb:off`) to `GRUB_CMDLINE_LINUX_DEFAULT` in `/etc/default/grub`, then run `update-grub`;
     - **systemd-boot**: add the same flags to `/etc/kernel/cmdline`, then run `proxmox-boot-tool refresh`.
   - Because passing `0000:00:02.0` via raw QEMU `args:` bypasses Proxmox's `hostpci0:` auto-unbind logic, statically pre-bind it to `vfio-pci`:

     ```bash
     cat <<'EOF' > /etc/modprobe.d/vfio-igpu.conf
     softdep i915 pre: vfio-pci
     softdep xe pre: vfio-pci
     blacklist i915
     blacklist xe
     # Replace with your host PCI ID from lspci -nn (8086:a782 or 8086:4692)
     options vfio-pci ids=8086:a782
     EOF

     cat <<'EOF' >> /etc/modules
     vfio
     vfio_iommu_type1
     vfio_pci
     EOF

     update-initramfs -u -k all
     reboot
     ```

   - After reboot, verify `lspci -nnk -s 00:02.0` reports `Kernel driver in use: vfio-pci`.
4. **Stage a Gen12 GOP ROM**:
   - Place a UEFI GOP ROM matching your motherboard / 12th–13th-gen iGPU (extracted from your BIOS or a community-verified `gen12_igd.rom`) at `/usr/share/kvm/gen12_igd.rom`; without it, OVMF usually shows no display and may fail GOP handoff.

### Stage 1: Install macOS First on Virtual VGA & Prepare Rollback

It is **strongly recommended** not to enable iGPU passthrough during initial installation:
1. Install a supported macOS release (e.g. Sequoia `15.8.x` or Tahoe `26.7+`) to the desktop using the **standard** `OpenCore-<tag>.iso` with `vga: vmware` (or `std`);
2. Inside macOS, enable **System Settings → General → Sharing → Remote Login (SSH)** and **Screen Sharing (VNC)** so you can capture `ioreg` diagnostics over SSH instead of guessing if physical display output goes black later;
3. Take a Proxmox VM snapshot and keep the standard OpenCore ISO in ISO storage for instant rollback.

### Stage 2: Swap to `OpenCore-<tag>-xe.iso` (Still on Virtual VGA) & Verify AMFIAnchor

1. Upload `OpenCore-<tag>-xe.iso` to Proxmox ISO storage and replace the VM's OpenCore CD-ROM;
2. Boot to the OpenCore picker and run **Reset NVRAM** once (the `xe` variant already places `csr-active-config` in `NVRAM/Delete` to overwrite stale values, and resetting NVRAM also clears stale `Boot####` entries);
3. Boot to the macOS desktop and verify in Terminal:
   - `csrutil status`: Unsigned Kexts / Unrestricted FS / Unauthenticated Root enabled (matching `0x803`);
   - `ioreg -r -c AMFIAnchor -l`: confirms `InstallStatus = 1` and `LoadedAnchors` includes the `b00t0x` anchor.

### Stage 3: Proxmox VE 9.2 VM Configuration & Key Pitfalls

When editing `/etc/pve/qemu-server/<VMID>.conf`, **avoid these three most common traps**:

1. **Do NOT use `hostpci0: 0000:00:02.0,pcie=1`:** on `q35`, Proxmox places `pcie=1` devices behind `ich9-pcie-port-1` (a PCIe root port). `acidanthera/Lilu`'s `DeviceInfo::grabDevicesFromPciRoot()` only registers Intel graphics directly on the root bus (`PCI0` / `bus=pcie.0`) as `videoBuiltin`; behind a bridge it becomes external `GFX0` and `WhateverXe` will never see the iGPU.
2. **Do NOT declare `0000:00:02.0` in both `hostpci0:` and `args:`:** declaring the same physical device twice causes QEMU to fail on startup.
3. **Do NOT copy older `machine: pc` (`i440fx`) + `legacy-igd=1` guides for 13th-gen (Gen12):** QEMU `hw/vfio/igd.c` restricts legacy mode to Gen6–Gen9. Keep **`machine: q35` + `bios: ovmf`** and expose OpRegion and Stolen Memory via `x-igd-opregion=on` (and `x-igd-gms=3` when needed).

#### Reference Proxmox VE 9.2 + i5-13400 VM Config

Check your host P-core logical CPU IDs with `lscpu -e` first (on an i5-13400, the 6 hyperthreaded P-cores are typically `0-11` and the 4 E-cores are `12-15`; verify on your host):

```ini
ostype: other
bios: ovmf
machine: q35
efidisk0: local-lvm:vm-105-disk-0,efitype=4m,pre-enrolled-keys=0,size=4M
vga: none

# Keep the experimental OpenCore ISO attached as CD-ROM
ide2: local:iso/OpenCore-v23-xe.iso,media=cdrom

# Option 1 (safest starting point): named Skylake-Client-v4 avoids hybrid P+E issues
# sockets: 1
# cores: 8
# cpu: Skylake-Client-v4

# Option 2 (higher performance, pinned to the i5-13400's 6 P-cores only; adjust 0-11 from `lscpu -e`)
sockets: 1
cores: 12
affinity: 0-11
cpu: host

# Notes:
# 1) Ensure 0000:00:02.0 is pre-bound to vfio-pci via /etc/modprobe.d/vfio-igpu.conf, and do NOT also add hostpci0 for 00:02.0.
# 2) For Option 1, replace -cpu host in args: below with Skylake-Client-v4 (otherwise args: overrides cpu: Skylake-Client-v4 back to -cpu host); the xe variant keeps the Cpuid1Data spoof, so 13th-gen host mode does not require manually clearing Cpuid1Data.
# 3) If your host BIOS already sets DVMT to 96 MiB, omit x-igd-gms; if BIOS cannot set 96 MiB, append ,x-igd-gms=3 (3 x 32 MiB = 96 MiB).
args: -device isa-applesmc,osk="ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc" -smbios type=2 -cpu host,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+xsave,+xsaveopt,check -device vfio-pci,host=0000:00:02.0,id=igpu,bus=pcie.0,addr=0x2,romfile=/usr/share/kvm/gen12_igd.rom,x-igd-opregion=on -global nec-usb-xhci.msi=off
```

> **Why `Cpuid1Data` stays spoofed:** Real CPUIDs of 12th/13th/14th-gen Intel CPUs are not in macOS XNU's native supported table. The `xe` variant deliberately keeps `Kernel -> Emulate -> Cpuid1Data` (`54060500...`) so both `Skylake-Client-v4` and P-core-pinned `host` boot cleanly without an unknown-CPUID kernel panic.

### Stage 4: Install `WhateverXe-Graphics` & Verify via SSH

1. Connect a physical monitor to the motherboard HDMI/DP port and boot into macOS (7 MiB VESA framebuffer output before installing the `.pkg` is expected);
2. Inside the macOS guest, download the **`WhateverXe-Graphics-0.4.5.pkg`** matching `WHATEVERXE_VERSION` from [b00t0x/WhateverXe-Graphics Releases](https://github.com/b00t0x/WhateverXe-Graphics/releases), run the installer, and wait for completion (if the installer reports an error, **do not reboot immediately** — inspect `/var/log/install.log` first);
3. After installation succeeds, reboot and verify locally or over SSH:

```bash
# 1) Verify AMFIAnchor trust anchor (expect InstallStatus = 1)
ioreg -r -c AMFIAnchor -l | grep -E 'InstallStatus|LoadedAnchors'

# 2) Verify WhateverXe iGPU detection, OpRegion/VBT, GGC, and port routing
ioreg -r -n IGPU -l | grep -E 'WhateverXe|TGLASLS|TGLVBT|ADLS|model|device-id'

# 3) Verify hardware acceleration and VRAM (expect Metal 2 / 1536 MiB)
system_profiler SPDisplaysDataType
```

## 5. Troubleshooting & Rollback

| Symptom / Diagnostic Clue | Cause & Action |
| --- | --- |
| `ioreg -r -n IGPU -l` is empty; iGPU appears under `GFX0` or `PEGP` | The iGPU is not attached directly to root bus `bus=pcie.0` (typically caused by using `hostpci0: ...,pcie=1`). Switch to `args: -device vfio-pci,...,bus=pcie.0,addr=0x2,...`. |
| `IGPU` is present, but no `TGLASLS` / `TGLVBT`, or `WhateverXeFirmwarePorts` is not `Valid` | QEMU did not pass a valid OpRegion/VBT. Check `x-igd-opregion=on`, your Gen12 GOP ROM (`romfile`), and whether host boot (`i915` / UEFI) left OpRegion uninitialized or corrupted. |
| `ADLSFirmwareRoutes` reports `hdmi=0 / dp=0` with non-zero `excluded` (often `0x60`) | The motherboard routes its display connectors via TC3/TC4 (PHY D/E), which upstream `WhateverXe`'s ADL-S backend does not yet support. |
| `WhateverXePhysicalGGC` reports 60 MiB or crashes in `FBMemMgr_Init` | Firmware DVMT is locked at 60 MiB and cannot be overridden with `x-igd-gms=3`: in a private `config.plist`, add `-igfxdvmt` to `boot-args`, and under `DeviceProperties -> Add -> PciRoot(0x0)/Pci(0x2,0x0)` (verify your exact path with `gfxutil` / `ioreg`) add `framebuffer-patch-enable = 01000000` and `framebuffer-stolenmem = 0000C003`. |
| Black screen after installing `.pkg` and rebooting, while SSH still connects | First capture the `ioreg` outputs above over SSH to confirm the root cause; to restore the desktop, temporarily add `-wexoff` (or Safe Mode `-x`) to OpenCore boot-args, run upstream [b00t0x/WhateverXe-Graphics `uninstall.sh`](https://github.com/b00t0x/WhateverXe-Graphics/blob/main/uninstall.sh) (`sudo bash uninstall.sh`) to remove `/Library` payloads and rebuild AuxKC, then switch back to the standard ISO + `vga: vmware`. |

## 6. Upstream References

- [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe) — Intel Xe-LP iGPU Lilu plugin and device support matrix (`docs/device-selection.md`)
- [b00t0x/WhateverXe-Graphics](https://github.com/b00t0x/WhateverXe-Graphics) — Signed graphics driver payloads and macOS installer (`.pkg` / `uninstall.sh`)
- [b00t0x/AMFIAnchor](https://github.com/b00t0x/AMFIAnchor) — Trusted CA anchor plugin (keeping AMFI enabled) and `AMFIAnchorInjector.kext`
- [qemu/qemu](https://github.com/qemu/qemu/blob/master/hw/vfio/igd.c) (`hw/vfio/igd.c`) — Intel IGD OpRegion / GGC / Gen11+ BDSM (`0xC0`) passthrough logic
