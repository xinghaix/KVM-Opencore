# Hardware-specific VM notes

**Language:** [中文](hardware.md) · English

[Back to README](../README.en.md) · [Experimental Intel Xe-LP iGPU Variant](whateverxe.en.md)

These settings live in **Proxmox / QEMU / libvirt**, not in the OpenCore ISO. OpenCore 1.0.8 does not replace them. The default `EFI/OC/config.plist` stays conservative (Skylake-SP/W Xeon `Cpuid1Data` `0x00050654`, `MacPro7,1` SMBIOS + `RestrictEvents.kext`, `boot-args=keepsyms=1`) so guests from Catalina 10.15.1 through macOS 26 Tahoe — including VMs without a dGPU or on older hosts — still boot.

Do not paste these extras into the shared ISO unless you have tested that hardware. Wrong GPU boot-args or a host CPUID spoof will brick other VMs that use the same image.

## LongQT-sea/macos-iso-builder (mkmaciso) installer CDs

Those files are UDF + Apple Partition Map + HFS+, not ISO 9660. Keep the OpenCore release as CD-ROM. If the picker has no installer entry, attach the **installer** as a disk (`media=disk`) so the HFS+ partition is visible at 512-byte sectors, then Reset NVRAM. Details: [README.en.md](../README.en.md#vm-notes).

## Guest OS type: Other (USB 3.0)

On Proxmox, create the VM as **OS Type = Other** (`ostype: other`). Nick Sherlock’s Monterey/Ventura Proxmox guides say the same.

This is a **hypervisor** setting, not an OpenCore 1.0.8 key. “Other” keeps Proxmox from injecting Linux/Windows extras (USB tablet, balloon, a Windows-style xHCI) that conflict with macOS USB.

For USB 3 passthrough, the same guides and [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM) also use:

```text
-device nec-usb-xhci,id=xhci,addr=0x8
-global nec-usb-xhci.msi=off
```

`msi=off` avoids QEMU panics when a USB 3 device is passed through. Some setups use `qemu-xhci` instead of `nec-usb-xhci`; if passthrough still dies, try the other controller plus `msi=off`.

Pass **whole USB controllers** (IOMMU group) when you can. Single-port passthrough is less reliable. This image splits USB port maps by kernel version: `USBPorts.kext` (`MaxKernel=24.99.99`, legacy `AppleUSBMergeNub`) and `USBPorts-Tahoe.kext` (`MinKernel=25.0.0`, Tahoe's `AppleUSBHostMergeProperties` + `usb-port-type`/`usb-port-number`), both covering `MacPro7,1` and `iMacPro1,1`. Do not turn on `XhciPortLimit` unless you have tested it on your target guest; OpenCore 1.0.7+ fixed that quirk for macOS 26 Tahoe, but it stays disabled by default here.

## AMD RX 6600 XT (and other Navi)

[dortania/GPU-Buyers-Guide](https://github.com/dortania/GPU-Buyers-Guide) ([AMD GPU Buyers Guide](https://dortania.github.io/GPU-Buyers-Guide/modern-gpus/amd-gpu.html)) lists Navi 23 (RX 6600 / 6600 XT) as working with **Lilu + WhateverGreen** and:

```text
agdpmod=pikera
```

Add that to `NVRAM → Add → 7C436110-AB2A-4BBB-A880-FE41995C9F82 → boot-args` **only** for Navi 10/20/23 cards. It can break Polaris (RX 580/590). This image does **not** ship `agdpmod=pikera` because the default tree must still boot VMs without a Navi card.

Also required on the **host / QEMU** side (not OpenCore quirks):

- Use a dGPU-only Xeon desktop SMBIOS: `MacPro7,1` (this image's default, Catalina 10.15.1 – Tahoe 26) or `iMacPro1,1` (up to Sequoia 15), so macOS treats the dGPU as the only GPU. Consumer desktop iMac models (such as `iMac20,1`) as well as MacBook SMBIOSes expect an Intel iGPU.
- Do not keep a QEMU `std`/`vmware` display next to the passed-through card. Use `none` / no virtual VGA.
- Bind the GPU and its audio function to vfio; pass both. `video=efifb:off` on the host helps.
- Resizable BAR is a **firmware + QEMU** feature. It is not an OpenCore 1.0.8 performance switch.

There is no credible OpenCore 1.0.8 key that “makes a 6600 XT smoother and faster in benchmarks.” Display coming up at all is `agdpmod=pikera` + WEG. Extra frames usually come from: P-core-only `host-passthrough`, no extra virtual GPU, both GPU functions passed through, and a correct SMBIOS. Boot-args such as `unfairgva` / `shikigva` are for DRM / Apple TV, not 3D scores. Unofficial kexts (NootRX and similar) are out of scope here.

## Intel Xe-LP iGPU passthrough (experimental variant)

If you want to pass through a 12th/13th/14th-gen desktop Intel Xe-LP iGPU (such as i5-13400 UHD 730 / 770) via full VFIO PF passthrough on Proxmox / QEMU, do not modify the shared standard `EFI/OC/config.plist` (which keeps `WhateverGreen.kext` and `MacPro7,1` for virtual GPUs and AMD dGPUs). This repository provides a separate experimental build variant (`--variant xe` / `make dist-xe`) powered by [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe) and [b00t0x/AMFIAnchor](https://github.com/b00t0x/AMFIAnchor); see [docs/whateverxe.en.md](whateverxe.en.md) for hardware boundaries, host BIOS/VFIO/QEMU setup, SMBIOS choice (`MacBookPro16,2` / `Macmini8,1`), and troubleshooting.

## Newer Intel CPUs

OpenCore’s KVM-facing CPU work is already in this image: `Kernel → Quirks → ProvideCurrentCpuInfo = true`. Nick Sherlock documents that this replaces the old topology patches and means `+invtsc` is no longer mandatory.

QEMU’s own manual still recommends **`host` / host-passthrough** when you do not live-migrate.

Use it like this on a **supported Intel** host:

```text
-cpu host,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+aes,+xsave,+xsaveopt,check
```

(`kvm=on` is the QEMU default.)

Then **clear** `Kernel → Emulate → Cpuid1Data` and `Cpuid1Mask` in a **private** copy of `config.plist`. The shared image spoofs **`0x00050654` (Family 6, Model 0x55, Stepping 4 = Skylake-SP/W Xeon, matching `iMacPro1,1` Xeon W and compatible with `MacPro7,1` Cascade Lake-W)** — NOT Penryn — masking only CPUID leaf 1 EAX (family/model/stepping) while leaving feature flags intact. If you leave that spoof in place, macOS still sees the Skylake-SP/W signature even when QEMU exposes a 12th/13th/14th-gen host, defeating native `host-passthrough` CPU identification.

Do **not** change those two keys in the shared ISO. Keeping the Skylake-SP/W spoof (together with the [AMD-OSX/AMD_Vanilla](https://github.com/AMD-OSX/AMD_Vanilla) `_cpuid_set_info`-anchored `cpuid_set_cpufamily` patch) is what lets AMD hosts, older macOS releases, and conservative fallback configs boot reliably.

### When `host` is a bad default

[LongQT-sea/qemu-cpu-guide](https://github.com/LongQT-sea/qemu-cpu-guide) and [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO) default macOS guests to **`Skylake-Client-v4`** (macOS 10.11–26). That is an AVX2 compatibility default, not a claim that Skylake benches higher than a working `host`.

Prefer a **named Intel model** (**`Skylake-Client`** / **`Skylake-Client-v4`**, or `Cascadelake-Server`, always `vendor=GenuineIntel`) when:

- The host is **AMD** (macOS needs an Intel vendor string).
- The host is **12th gen or newer with P+E cores**. macOS does not understand Intel hybrid topology; passthrough of E-cores is a common source of stalls and odd performance. Pin **P-cores only**, or use a named model.
- `host-passthrough` panics, or the guest still sees the spoofed signature because you did not clear `Cpuid1Data` (or lacks AVX2 when using a `Penryn` CPU model).

`libvirt.xml` in this tree keeps a conservative `Penryn` fallback active (with AMD-only `+sse4a` removed), with the recommended **`Skylake-Client` / `Skylake-Client-v4`** (for Ventura–Tahoe 26) and `host` models in comments. Flip those comments only after you test.

## SMBIOS, Apple services, and PCI bus placement (`libvirt.xml`)

- **Default SMBIOS `MacPro7,1` (Catalina 10.15.1 – Tahoe 26)**: `MacPro7,1` is a dGPU-only Xeon desktop model that natively supports macOS 10.15.1 through macOS 26 Tahoe without `-no_compat_check`. This image enables `RestrictEvents.kext` (suppresses `MacPro7,1` RAM/PCI misconfiguration alerts), `MCEReporterDisabler.kext` (covers `MacPro7,1` and `iMacPro1,1`), and `hv_vmm_present=0` Apple Services / iCloud kernel patches (`24.0.0`–`25.99.99` for Sequoia & Tahoe).
- **SMBIOS matching warning for local kexts**: The bundled `USBPorts.kext`, `USBPorts-Tahoe.kext`, and `AGPMInjector.kext` define personalities only for **`MacPro7,1`** and **`iMacPro1,1`**. If you switch `SystemProductName` to another SMBIOS (such as `iMac20,1`) in a private config, you must also update the model names in those kexts' `Info.plist` files, or USB port mapping and AGPM injection will silently stop matching.
- **Unique SMBIOS for Apple ID / iMessage**: The shared `EFI/OC/config.plist` carries public placeholder `MLB`, `SystemSerialNumber`, `SystemUUID`, and `ROM`. Regenerate them with `macserial` / `uuidgen` in a private copy before signing into Apple services.
- **PCI slot rules in libvirt**: Keep the virtual NIC (`virtio-net-pci` / `vmxnet3`; `e1000-82545em` is dropped on newer macOS) and any passed-through onboard audio (AppleALC on Catalina–Sequoia only) on `bus='0x00'` at a numeric slot (`0x0y`), otherwise App Store built-in NIC checks or AppleALC may fail. Passed-through GPU video and HDMI audio functions must share the same PCI bus with different functions (`0x0` and `0x1`, `multifunction='on'`).
- **Switching from another OpenCore ISO**: Reset NVRAM (or clear `efidisk0`) so leftover `Boot####` entries do not mask the boot picker scan.

## macOS 26 Tahoe (and why macOS 27 is Apple Silicon-only)

- **Why macOS 26 Tahoe is the final x86_64 release**: Apple dropped all Intel/x86_64 Macs after macOS 26 Tahoe. **macOS 27 (Golden Gate / Darwin 26) is Apple Silicon-only (M1+)** and removed x86_64 kernel/driver support. Upstream [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg), [acidanthera/Lilu](https://github.com/acidanthera/Lilu), and [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher) all end Intel support at Darwin 25 (Tahoe). macOS 27 cannot be booted on x86_64 QEMU/KVM + OpenCore.
- **Audio (`AppleHDA` removed)**: Apple removed `AppleHDA` starting in macOS 26 Tahoe, so onboard or emulated analog HDA audio no longer works via `AppleALC` (`AppleALC.kext` stays enabled for Catalina–Sequoia and loads harmlessly on Tahoe). On Tahoe, use **GPU HDMI/DP audio (`AppleGFXHDA`)**, **USB audio passthrough**, or QEMU **`virtio-sound`**.
- **FileVault 2 (`apfs_aligned.efi` + `HideVerbose=true`)**: Tahoe's embedded APFS UEFI driver has a known bug that rejects valid FileVault 2 passwords. In OpenCore 1.0.8, setting `UEFI → APFS → EnableJumpstart = false` also disables `GlobalConnect` and `JumpstartHotPlug`, which can hide late-attached PCI-passthrough NVMe drives on OVMF. Therefore this image keeps `EnableJumpstart = true` by default and bundles `EFI/OC/Drivers/apfs_aligned.efi` (macOS 15.5 APFS driver from `OcBinaryData`) in `UEFI → Drivers` with `Enabled = false` and `HideVerbose = true`. If you use FileVault 2 on Tahoe, enable `apfs_aligned.efi` (keeping `HideVerbose = true`) and set `UEFI → APFS → EnableJumpstart = false` in a private `config.plist` (verify NVMe discovery if passing through an NVMe controller). Separately, the `_apfs_filevault_allowed` broken-seal kernel patch remains enabled (`22.1.0`–`25.99.99`) alongside `CryptexFixup`.
- **Network (`virtio-net-pci` / `vmxnet3` instead of `e1000-82545em`)**: `e1000-82545em` is obsolete and dropped on newer macOS (including Tahoe 26). Switch to **`virtio-net-pci`** (libvirt `<model type='virtio'/>`, native in macOS 11–26) or **`vmxnet3`** (libvirt `<model type='vmxnet3'/>`, native in macOS 10.11–26), kept on PCI `bus='0x00'` at a numeric slot (`0x0y`).
- **Pointer & input (`virtio-tablet` vs `usb-tablet`)**: QEMU `usb-tablet` can cause random cursor freezes on macOS 26 Tahoe. Switch to **`virtio-tablet`** (`virtio-tablet-pci` / libvirt `<input type='tablet' bus='virtio'/>`) or use USB controller/device passthrough. If you rely on the PS/2 mouse/keyboard entries in `libvirt.xml`, enable `VoodooPS2Controller.kext` (disabled by default in `config.plist`).
- **CPU model (`Skylake-Client` AVX2 and 26.4+ Penryn `-nomt_core` caveat)**: For Ventura–Tahoe 26, prefer an AVX2 named model such as **`Skylake-Client`** or **`Skylake-Client-v4`** with `vendor=GenuineIntel,+invtsc,kvm=on,vmware-cpuid-freq=on`. Non-AVX2 `Penryn` configs continue to rely on `CryptexFixup`; note that on **macOS 26.4+**, physical/non-AVX2 Penryn CPUs can hit monotonic PMU panics and require adding **`-nomt_core`** to `boot-args` (per OCLP).
- **Bluetooth (`BlueToolFixup` NVRAM vars)**: `BlueToolFixup` 2.7.2 supports Tahoe; on **macOS 15 Sequoia and macOS 26 Tahoe**, `bluetoothExternalDongleFailed` (`<00>`) and `bluetoothInternalControllerInfo` (`<0000000000000000000000000000>`) under `NVRAM → Add → 7C436110-AB2A-4BBB-A880-FE41995C9F82` are **required** (`-btlfxnvramcheck` applies only to macOS 14 Sonoma and earlier and has no effect on Sequoia/Tahoe per upstream [acidanthera/BrcmPatchRAM](https://github.com/acidanthera/BrcmPatchRAM); add `-btlfxboardid` if board-id patching is needed).
- **USB port map (`USBPorts-Tahoe.kext`)**: Tahoe replaced legacy `AppleUSBMergeNub` (`UsbConnector`/`port`) with `AppleUSBHostMergeProperties` (`usb-port-type`/`usb-port-number`). This image handles both automatically by splitting `USBPorts.kext` (`<=24.99.99`) and `USBPorts-Tahoe.kext` (`>=25.0.0`).

## What we borrowed

ISO-as-CD-ROM layout, hybrid installer notes, and the Skylake-vs-`host` discussion follow [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO), [LongQT-sea/macos-iso-builder](https://github.com/LongQT-sea/macos-iso-builder), and [LongQT-sea/qemu-cpu-guide](https://github.com/LongQT-sea/qemu-cpu-guide). USB `msi=off`, OS Type Other, and `hv_vmm_present=0` patches follow [Nick Sherlock (nicksherlock.com)](https://www.nicksherlock.com/) ([thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore)) and [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM). GPU boot-args, Tahoe FileVault / USB mapping, and `-nomt_core` notes follow [dortania/GPU-Buyers-Guide](https://github.com/dortania/GPU-Buyers-Guide), [dortania/OpenCore-Install-Guide](https://github.com/dortania/OpenCore-Install-Guide), and [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher); `MacPro7,1` alert suppression and the `_cpuid_set_info`-anchored CPU patch come from [acidanthera/RestrictEvents](https://github.com/acidanthera/RestrictEvents) and [AMD-OSX/AMD_Vanilla](https://github.com/AMD-OSX/AMD_Vanilla). None of those projects are replaced by this clone.
