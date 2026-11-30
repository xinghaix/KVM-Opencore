# 硬件相关的虚拟机说明

**语言：** 中文 · [English](hardware.en.md)

[返回 README](../README.md) · [Intel Xe-LP 核显直通实验变体](whateverxe.md)

这些项在 **Proxmox / QEMU / libvirt** 里改，不在 OpenCore ISO 里。OpenCore 1.0.8 不会自动替你改好。仓库默认的 `EFI/OC/config.plist` 仍然偏保守（Skylake-SP/W Xeon `Cpuid1Data` `0x00050654`、`MacPro7,1` SMBIOS + `RestrictEvents.kext`、`boot-args=keepsyms=1`），兼顾从 Catalina 10.15.1 到 macOS 26 Tahoe 以及无独显/老宿主机的引导。

不要把下面这些“针对某块卡/某颗 CPU”的参数写进共用 ISO，除非你已经在那台机器上测过。错误的显卡 boot-args 或宿主 CPUID 伪装，会让用同一张盘的其他虚拟机起不来。

## LongQT-sea/macos-iso-builder（mkmaciso）安装光盘

那些文件是 UDF + Apple 分区图 + HFS+，不是 ISO 9660。OpenCore 发行版继续按 CD-ROM 挂。若菜单里没有安装器，把**安装 ISO**改成磁盘（`media=disk`），让 HFS+ 按 512 字节扇区露出来，然后 Reset NVRAM。详见 [README.md](../README.md#虚拟机侧注意)。

## 客户机类型选 Other（USB 3.0 直通）

在 Proxmox 里创建虚拟机时，**OS Type 选 Other**（`ostype: other`）。Nick Sherlock 的 Monterey / Ventura Proxmox 教程也是这样写的。

这是**虚拟机管理器**的选项，不是 OpenCore 1.0.8 的新键。选 Other 是为了避免 Proxmox 按 Linux/Windows 塞进 USB tablet、气球内存、Windows 风格 xHCI，这些经常和 macOS 的 USB 冲突。

USB 3 直通时，同一批教程和 [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM) 还会加上：

```text
-device nec-usb-xhci,id=xhci,addr=0x8
-global nec-usb-xhci.msi=off
```

`msi=off` 是为了避免直通 USB 3 设备时 QEMU 崩溃。有的环境用 `qemu-xhci` 比 `nec-usb-xhci` 稳；如果还是断，换控制器并保持 `msi=off`。

能整卡直通（整个 IOMMU 组）就不要只直通单个口。本镜像按内核版本拆分了 `USBPorts.kext`（`MaxKernel=24.99.99`，旧版 `AppleUSBMergeNub`）与 `USBPorts-Tahoe.kext`（`MinKernel=25.0.0`，Tahoe 所需的 `AppleUSBHostMergeProperties` + `usb-port-type`/`usb-port-number`），两者均同时涵盖 `MacPro7,1` 与 `iMacPro1,1`。不要随便打开 `XhciPortLimit`，除非你在目标系统上实测需要；OpenCore 1.0.7+ 修复了该 quirk 在 macOS 26 Tahoe 上的崩溃，但默认仍保持关闭。

## AMD RX 6600 XT（以及其他 Navi）

[dortania/GPU-Buyers-Guide](https://github.com/dortania/GPU-Buyers-Guide)（[AMD GPU 购买指南](https://dortania.github.io/GPU-Buyers-Guide/modern-gpus/amd-gpu.html)）写明：Navi 23（RX 6600 / 6600 XT）可用，前提是 **Lilu + WhateverGreen**，并且 boot-args 带：

```text
agdpmod=pikera
```

**仅**为 Navi 10/20/23 显卡在 `NVRAM → Add → 7C436110-AB2A-4BBB-A880-FE41995C9F82 → boot-args` 中加入这一项。它可能搞坏 Polaris（RX 580/590）。本镜像**默认不加** `agdpmod=pikera`，因为还要照顾没有 Navi 的虚拟机。

另外要在 **宿主机 / QEMU** 上做（不是 OpenCore 里某个 1.0.8 新开关）：

- SMBIOS 用 `MacPro7,1`（本镜像默认，支持 Catalina 10.15.1 – Tahoe 26）或 `iMacPro1,1`（最高 Sequoia 15），两者都是纯独显 Xeon 桌面机型，不依赖核显。消费级桌面 iMac（例如 `iMac20,1`）和 MacBook 机型都会预期存在 Intel 核显（iGPU）。
- 直通独显后不要再挂 QEMU 的 `std`/`vmware` 虚拟显卡，显示选 `none`。
- GPU 和音频功能一起绑 vfio、一起直通。宿主机内核参数可加 `video=efifb:off`。
- Resizable BAR 是**主板固件 + QEMU** 的能力，不是 OpenCore 1.0.8 的跑分开关。

没有可信资料表明 OpenCore 1.0.8 里有某个参数能让 6600 XT“画面更流畅、跑分更强”。能出画面，靠的是 `agdpmod=pikera` + WEG。帧数和分数通常来自：只直通 P 核的 `host-passthrough`、去掉多余虚拟显卡、GPU 两个功能都直通、机型选对。`unfairgva` / `shikigva` 是给 DRM / Apple TV 用的，不是 3D 跑分项。NootRX 这类非官方 kext 不在本仓库范围。

## Intel Xe-LP 核显直通（实验变体）

如果你打算在 Proxmox / QEMU 上整卡 VFIO 直通 12/13/14 代桌面 Intel Xe-LP 核显（如 i5-13400 的 UHD 730 / 770），不要修改标准版 `EFI/OC/config.plist`（标准版保留 `WhateverGreen.kext` 与 `MacPro7,1` 给虚拟显卡与 AMD 独显）。本仓库提供了基于 [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe) 与 [b00t0x/AMFIAnchor](https://github.com/b00t0x/AMFIAnchor) 的独立实验变体（`--variant xe` / `make dist-xe`），完整的硬件边界、BIOS/VFIO/QEMU 配置、SMBIOS 选择（`MacBookPro16,2` / `Macmini8,1`）与排错步骤见 [docs/whateverxe.md](whateverxe.md)。

## 较新的 Intel CPU

OpenCore 面向 KVM 的 CPU 工作，本镜像已经开了：`Kernel → Quirks → ProvideCurrentCpuInfo = true`。Nick Sherlock 写过：它取代了旧的拓扑补丁，因此不再强制 `+invtsc`。

QEMU 自己的文档在不需要热迁移时，仍然建议 **`host` / host-passthrough**。

在**受支持的 Intel** 宿主机上可以这样用：

```text
-cpu host,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+aes,+xsave,+xsaveopt,check
```

（`kvm=on` 是 QEMU 默认值。）

然后在**你自己的** `config.plist` 副本里，把 `Kernel → Emulate → Cpuid1Data` 和 `Cpuid1Mask` **清空**。共用镜像里这两项是 **`0x00050654`（Family 6, Model 0x55, Stepping 4 = Skylake-SP/W Xeon，对应 `iMacPro1,1` Xeon W 并兼容 `MacPro7,1` Cascade Lake-W）**——仅掩盖 CPUID leaf 1 的 EAX（family/model/stepping），不屏蔽指令集标志，并非 Penryn。如果不清掉，即使 QEMU 暴露的是 12/13/14 代宿主 CPU，macOS 看到的 CPU 签名仍会被改写为 Skylake-SP/W，`host-passthrough` 的原生签名就失去意义。

**不要**改共用 ISO 里这两项。保留 Skylake-SP/W CPUID 伪装（配合 [AMD-OSX/AMD_Vanilla](https://github.com/AMD-OSX/AMD_Vanilla) 锚定至 `_cpuid_set_info` 的 `cpuid_set_cpufamily` 补丁）是为了让 AMD 宿主机、老系统以及保守回退配置仍能正常启动。

### 什么时候不该用 `host`

[LongQT-sea/qemu-cpu-guide](https://github.com/LongQT-sea/qemu-cpu-guide) 和 [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO) 把 macOS 客户机默认 CPU 设成 **`Skylake-Client-v4`**（覆盖 10.11–26）。这是带 AVX2 的高兼容性默认值，不是说 Skylake 一定比能正常工作的 `host` 跑分更高。

遇到下面情况，改用**具名 Intel 型号**（推荐 **`Skylake-Client`** / **`Skylake-Client-v4`**，或 `Cascadelake-Server`，并始终 `vendor=GenuineIntel`）：

- 宿主机是 **AMD**（macOS 需要 Intel 厂商字符串）。
- 宿主机是 **12 代及更新的大小核**。macOS 不理解 Intel 混合架构，把 E 核也透进去很容易卡顿、性能怪异。只绑定 **P 核**，或改用具名型号。
- `host-passthrough` 直接 panic，或你没清 `Cpuid1Data`，客户机仍被识别为伪装签名（或因使用 `Penryn` 型号缺少原生 AVX2）。

本仓库 `libvirt.xml` 默认仍保留保守的 `Penryn` 回退参数（已移除仅 AMD 有效的 `+sse4a`），注释中提供了面向 Ventura–Tahoe 26 推荐的 **`Skylake-Client` / `Skylake-Client-v4`** 以及 `host`。切换前先在虚拟机实测。

## SMBIOS、Apple 服务与 `libvirt.xml` PCI 总线规则

- **默认 SMBIOS 为 `MacPro7,1`（Catalina 10.15.1 – Tahoe 26）**：`MacPro7,1` 是无核显 Xeon 桌面机型，原生支持 macOS 10.15.1 至 macOS 26 Tahoe，无需 `-no_compat_check`。本镜像已默认启用 `RestrictEvents.kext`（抑制 `MacPro7,1` 内存/PCI 配置弹窗）、`MCEReporterDisabler.kext`（已包含 `MacPro7,1` 与 `iMacPro1,1` board-id），以及面向 Sequoia/Tahoe 的 `hv_vmm_present=0` Apple 服务内核补丁（`24.0.0`–`25.99.99`）。
- **更换 SMBIOS 时的 kext 匹配警告**：本镜像内置的 `USBPorts.kext`、`USBPorts-Tahoe.kext` 与 `AGPMInjector.kext` 仅包含 **`MacPro7,1`** 与 **`iMacPro1,1`** 的机型匹配项。如果你在私有配置中将 `SystemProductName` 改成其他机型（例如 `iMac20,1`），必须同步修改这些 kext `Info.plist` 中的机型字段，否则 USB 端口映射与 AGPM 注入会静默失效。
- **登录 Apple ID / iMessage 前更换 SMBIOS 序列号**：共用 `EFI/OC/config.plist` 里是公开占位 `MLB`、`SystemSerialNumber`、`SystemUUID`、`ROM`，使用 Apple 服务前必须在私有副本里用 `macserial` / `uuidgen` 重新生成。
- **libvirt PCI 插槽坑点**：虚拟网卡（推荐 `virtio-net-pci` / `vmxnet3`；`e1000-82545em` 在新版 macOS 已失效）和直通板载声卡（仅 Catalina–Sequoia 使用 AppleALC）必须放在 `bus='0x00'` 的数字 slot（`0x0y`），否则可能出现 App Store 不认内建网卡或 AppleALC 失效；直通独显的视频与 HDMI 音频功能必须在同一 PCI bus、不同 function（`0x0` / `0x1` 且开启 `multifunction='on'`）。
- **从其他 OpenCore 镜像切换过来**：建议 Reset NVRAM（或清理 `efidisk0`），避免旧的 `Boot####` 项遮蔽启动菜单扫描。

## macOS 26 Tahoe（以及为什么 macOS 27 仅支持 Apple Silicon）

- **为什么 macOS 26 Tahoe 是最后一个 x86_64 版本**：Apple 在 macOS 26 Tahoe 之后彻底移除了所有 Intel / x86_64 Mac 支持。**macOS 27（Golden Gate / Darwin 26）仅支持 Apple Silicon（M1 及更新机型）**，已移除 x86_64 内核与驱动；上游 [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg)、[acidanthera/Lilu](https://github.com/acidanthera/Lilu) 与 [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher) 均止步于 Darwin 25（Tahoe）。因此 QEMU/KVM + OpenCore 无法引导 macOS 27。
- **音频（`AppleHDA` 移除）**：Tahoe 移除了 `AppleHDA`，板载或模拟 HDA 音频设备无法再靠 `AppleALC` 工作（`AppleALC.kext` 保留给 Catalina–Sequoia，在 Tahoe 上无害加载）。在 Tahoe 上请改用 **GPU HDMI/DP 音频（`AppleGFXHDA`）**、**USB 音频直通** 或 QEMU **`virtio-sound`**。
- **FileVault 2（`apfs_aligned.efi` + `HideVerbose=true`）**：Tahoe 内置的 APFS UEFI 驱动存在 FileVault 2 密码验证失败的已知问题。在 OpenCore 1.0.8 中，关闭 `UEFI → APFS → EnableJumpstart` 会同时跳过 `GlobalConnect` 与 `JumpstartHotPlug`，可能导致 OVMF 上延迟挂载的 PCI 直通 NVMe 不可见；因此本镜像默认保持 `EnableJumpstart = true`，并在 `UEFI → Drivers` 中预置 `EFI/OC/Drivers/apfs_aligned.efi`（来自 `OcBinaryData` 的 macOS 15.5 APFS 驱动，默认 `Enabled = false`、`HideVerbose = true`）。若需要在 Tahoe 上启用 FileVault 2，请在私有 `config.plist` 中打开 `apfs_aligned.efi`（保持 `HideVerbose = true`）并将 `UEFI → APFS → EnableJumpstart` 改为 `false`（如直通 NVMe 请实测磁盘可见性）。另外，针对无 AVX2 / 破坏卷封印场景的 `_apfs_filevault_allowed` 补丁仍与 `CryptexFixup` 一并启用（`22.1.0`–`25.99.99`）。
- **虚拟网卡（替换 `e1000-82545em`）**：`e1000-82545em` 在较新 macOS（含 Tahoe 26）中已移除。请改用 **`virtio-net-pci`**（libvirt `<model type='virtio'/>`，原生支持 macOS 11–26）或 **`vmxnet3`**（libvirt `<model type='vmxnet3'/>`，原生支持 macOS 10.11–26），并保持放在 PCI `bus='0x00'` 的数字 slot（`0x0y`）。
- **指针与输入设备（`virtio-tablet` 替代 `usb-tablet`）**：QEMU `usb-tablet` 在 macOS 26 Tahoe 上可能触发随机光标冻结，建议改用 **`virtio-tablet`**（`virtio-tablet-pci` / libvirt `<input type='tablet' bus='virtio'/>`）或直接直通 USB 控制器/设备。若依赖 `libvirt.xml` 中的 PS/2 键鼠，需先在 `config.plist` 中启用默认关闭的 `VoodooPS2Controller.kext`。
- **CPU 型号（推荐 `Skylake-Client` AVX2 与 26.4+ Penryn 提示）**：在 Ventura–Tahoe 26 上推荐使用带 AVX2 的 **`Skylake-Client`** 或 **`Skylake-Client-v4`**（配合 `vendor=GenuineIntel,+invtsc,kvm=on,vmware-cpuid-freq=on`）。仍使用非 AVX2 `Penryn` 的配置依赖 `CryptexFixup`；需注意在 **macOS 26.4+** 上，真实/非 AVX2 Penryn CPU 可能触发 monotonic PMU panic，此时可参考 OCLP 在 `boot-args` 中加入 **`-nomt_core`**。
- **蓝牙（`BlueToolFixup` NVRAM 变量）**：`BlueToolFixup` 2.7.2 支持 Tahoe；在 **macOS 15 Sequoia 与 macOS 26 Tahoe** 上，**必须**在 `NVRAM → Add → 7C436110-AB2A-4BBB-A880-FE41995C9F82` 中提供 `bluetoothExternalDongleFailed`（`<00>`）和 `bluetoothInternalControllerInfo`（`<0000000000000000000000000000>`）（`-btlfxnvramcheck` 仅适用于 macOS 14 Sonoma 及更早系统，在 Sequoia/Tahoe 上不生效，见上游 [acidanthera/BrcmPatchRAM](https://github.com/acidanthera/BrcmPatchRAM)；若需 board-id 补丁另加 `-btlfxboardid`）。
- **USB 端口映射（`USBPorts-Tahoe.kext`）**：Tahoe 将旧版 `AppleUSBMergeNub`（`UsbConnector`/`port`）替换为 `AppleUSBHostMergeProperties`（`usb-port-type`/`usb-port-number`），本镜像通过按内核版本拆分 `USBPorts.kext`（`<=24.99.99`）与 `USBPorts-Tahoe.kext`（`>=25.0.0`）自动兼容新旧系统。

## 文档借鉴来源

光盘 ISO 与混合安装盘的用法，以及 Skylake 和 `host` 怎么选，参考了 [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO)、[LongQT-sea/macos-iso-builder](https://github.com/LongQT-sea/macos-iso-builder) 与 [LongQT-sea/qemu-cpu-guide](https://github.com/LongQT-sea/qemu-cpu-guide)。USB `msi=off`、OS Type Other 及 `hv_vmm_present=0` 补丁参考了 [Nick Sherlock (nicksherlock.com)](https://www.nicksherlock.com/)（[thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore)）和 [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM)。显卡 boot-args、Tahoe FileVault / USB 映射与 `-nomt_core` 参考了 [dortania/GPU-Buyers-Guide](https://github.com/dortania/GPU-Buyers-Guide)、[dortania/OpenCore-Install-Guide](https://github.com/dortania/OpenCore-Install-Guide) 与 [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher)；`MacPro7,1` 告警抑制与 `_cpuid_set_info` 补丁来自 [acidanthera/RestrictEvents](https://github.com/acidanthera/RestrictEvents) 与 [AMD-OSX/AMD_Vanilla](https://github.com/AMD-OSX/AMD_Vanilla)。这些项目都不会被这个克隆仓库替代。
