# KVM-Opencore

**语言：** 中文 · [English](README.en.md)

QEMU/KVM 专用的 OpenCore 镜像。官方 OpenCore 只保证真机/Hackintosh，本仓库把 **QEMU + OVMF + q35** 上不能乱改的引导项写成契约，升级时必须先对照变更再打包。

本仓库只是 [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) 的**克隆**（其源头是 [Leoyzen/KVM-Opencore](https://github.com/Leoyzen/KVM-Opencore)），不是新的上游项目。这里只加了自己的 QEMU/KVM 自定义配置、自动发版工作流，以及下文的升级/兼容性检查。

Release ISO 按 CD-ROM 挂载（做法参考 [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO)）。Proxmox OS Type 选 Other、USB 3、Navi / RX 6600 XT、较新的 Intel CPU、macOS 26 Tahoe 虚拟硬件等，写在 [docs/hardware.md](docs/hardware.md)；那些是虚拟机侧的修改，不会偷偷改共用的 `config.plist`。若要在 Proxmox/KVM 上尝试 12/13/14 代 Intel Xe-LP 核显（UHD 730 / 770）整卡直通，仓库另提供独立的实验变体（`--variant xe`，不改动标准版 `config.plist`），详见 [docs/whateverxe.md](docs/whateverxe.md)。

## 这是什么

GitHub Actions 下载 [acidanthera](https://github.com/acidanthera) 的官方 RELEASE 包，叠上本仓库的 `EFI/OC/config.plist`、ACPI 和自定义 kext，用**同一版本**的 `ocvalidate` 校验，再跑 `scripts/kvm-compat.json` 契约检查，最后发布：

- `OpenCore-<tag>.iso` — 真正的 ISO 9660 + UEFI El Torito 光盘。上传到 ISO 存储后按 **CD-ROM** 挂载，不用改成硬盘。
- `OpenCore-<tag>.iso.gz` — 同一张 ISO 的 gzip 压缩包
- `OpenCoreEFIFolder-<tag>.zip` — 现成的 `EFI/`
- `upgrade-review.md` — **当前钉住的 OpenCore → 这次构建目标版本** 的官方 Changelog 摘录
- `Configuration.pdf` / `SHA256SUMS`

当前镜像原生面向 **macOS 10.15.1 Catalina 至 macOS 26 Tahoe（Darwin 25）**：默认采用 `MacPro7,1` SMBIOS，配合 `RestrictEvents.kext`、`MCEReporterDisabler.kext`、拆分的 USB 端口映射（`USBPorts.kext` 覆盖 `<=24.99.99`，`USBPorts-Tahoe.kext` 覆盖 `>=25.0.0`）、覆盖 `MacPro7,1`/`iMacPro1,1` 的 `AGPMInjector.kext`、锚定至 `_cpuid_set_info` 的 `cpuid_set_cpufamily` 补丁（`20.4.0`–`25.99.99`）、面向 Sequoia/Tahoe 的 `hv_vmm_present=0` Apple 服务补丁（`24.0.0`–`25.99.99`），以及 `CryptexFixup` / `_apfs_filevault_allowed`（`22.1.0`–`25.99.99`）。正式发布前仍需按流程在目标 macOS 版本的虚拟机上实测验证，不可仅凭配置通过就假定已测通。

> **关于 macOS 27（Golden Gate / Darwin 26）：** Apple 在 macOS 26 Tahoe 之后已完全停止对所有 Intel / x86_64 Mac 的支持，**macOS 27 仅支持 Apple Silicon（M1 及更新机型）**。上游 [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg)、[acidanthera/Lilu](https://github.com/acidanthera/Lilu) 与 [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher) 的 x86_64 支持均止步于 Darwin 25（Tahoe）。因此，**macOS 26 Tahoe 是 OpenCore 与 QEMU/KVM 可引导的最后一个 x86_64 macOS 版本**，本仓库不会添加 macOS 27 / `26.99.99` 相关条目。

## 为什么不能只换核心

`package-release.sh` 换的是官方二进制，**不会**自动理解 1.0.8 到 1.0.9 之间改了什么。新版可能：

- 新增 `config.plist` 键，缺了 `ocvalidate` 直接失败
- 旧键的**官方推荐值**变了：有的能提升虚拟机性能或修已有问题，有的跟了就会砖掉 KVM
- Sample 默认值对真机合适、对 KVM 是致命的（例如 `Vault=Secure`、`SecureBootModel=Default`、`SetupVirtualMap=true`、`ClearTaskSwitchBit=true`）
- 改 VirtIO / 引导设备 / SMBIOS / CPU 行为，虚拟机进不了系统
- kext 的 `MinKernel`/`MaxKernel` 写错会再次出现开机十几分钟（v21 修过的蓝牙问题）

所以升级是固定流程，不是“把 `opencore_version` 改成 latest 再点 Run workflow”，也**不是**永远锁死旧值、错过官方修 bug。

## 新参数和旧参数新值：三类处理

`review-upgrade.py` 会对照目标版 `Sample.plist`，把差异分成三类。打包脚本**不会**自动改已有值。

| 类型 | 怎么处理 |
| --- | --- |
| **新键** | 必须单独决定 KVM 默认值，写进 `EFI/OC/config.plist`。Sample 默认值只能当参考。若 Sample 不安全，把我们的值锁进 `scripts/kvm-compat.json`。 |
| **契约锁死的旧键** | 即使 Sample 改了也不跟。例如 `DummyPowerManagement=true`、`SetupVirtualMap=false`、`Vault=Optional`。只有有意改变 KVM 策略时才改契约。 |
| **未锁死、但和 Sample 不一致的旧键** | 这才是性能或修问题的候选。对照 Changelog，改 `config.plist`，用旧盘做回滚测虚拟机，确认有益再提交。 |

当前相对 OpenCore 1.0.8 Sample 的例子：

- 为安装光盘锁死：`FixupAppleEfiImages=true`、`DmgLoading=Any`、`UnblockFsConnect=true`。
- 不要跟 Sample：`SetupVirtualMap`、`SecureBootModel`、`Vault`、`Timeout`、`DummyPowerManagement`。
- 不要当性能项：MLB / ROM / 序列号 / UUID。

## 升级必备流程（按顺序）

不要跳步。契约检查失败的包**不准发正式版**。

1. **看当前钉住的版本和上游最新版差了什么**

   ```bash
   python3 scripts/review-upgrade.py --to latest
   ```

   默认从 `scripts/component-versions.env` 的 `OPENCORE_VERSION` 比到官方最新 tag。
   先读输出里所有 **`[KVM]`** 行和三张 Sample 对照表，再打开官方 [acidanthera/OpenCorePkg Changelog](https://github.com/acidanthera/OpenCorePkg/blob/master/Changelog.md) 和 [Differences](https://dortania.github.io/OpenCore-Install-Guide/differences.html)。

2. **按三类处理 plist，禁止整份粘贴 Sample.plist**

   用 `scripts/ensure_oc_config.py` 只补**缺失**键。
   然后打开 `review-upgrade.py` 的三张表：新键写进仓库；锁定键保持；候选键逐条评估（该修的修，该提升的提升）。
   不要只把新键留在打包临时目录。

3. **跑契约检查**

   ```bash
   python3 scripts/check-kvm-compat.py EFI/OC/config.plist
   make check
   ```

   契约在 `scripts/kvm-compat.json`，至少包括：

   | 项 | 必须值 | 原因 |
   | --- | --- | --- |
   | `DummyPowerManagement` | `true` | QEMU 没有真 SMC |
   | `ProvideCurrentCpuInfo` | `true` | host-passthrough / Penryn 拓扑 |
   | `SetApfsTrimTimeout` | `0` | 虚拟盘开机 TRIM 极慢 |
   | `SetupVirtualMap` | `false` | 不少 OVMF 上会无法引导 |
   | `ClearTaskSwitchBit` | `false` | 那是 Hyper-V 开关 |
   | `SecureBootModel` | `Disabled` | 虚拟 SMBIOS 不是真机 |
   | `Vault` | `Optional` | Sample 的 `Secure` 会砖掉镜像 |
   | `Timeout` | `0` | 非 0 时安装器可能套娃 |
   | `SystemProductName` | `MacPro7,1` | 本镜像默认机型（原生支持 Catalina 10.15.1 – Tahoe 26） |
   | `Cpuid1Data` | Skylake-SP/W Xeon `0x00050654`（`54060500…`） | 让 macOS 接受虚拟 CPU（匹配 Xeon W 机型） |
   | `RestrictEvents` | 开启 | 抑制 `MacPro7,1` 内存/PCI 弹窗并配合 macOS 26 Tahoe |
   | `USBPorts` / `USBPorts-Tahoe` | `<=24.99.99` / `>=25.0.0` | 分离旧版 `AppleUSBMergeNub` 与 Tahoe `AppleUSBHostMergeProperties` 映射 |
   | `BrcmBluetoothInjector` MaxKernel | `20.99.99` | Monterey+ 加载会开机极慢 |
   | `VirtualSMC` | **关闭** | 这里用 DummyPowerManagement |
   | `CryptexFixup` | 开启 | 无 AVX2 的宿主机跑 Ventura – Tahoe 26 |

4. **用目标版本的 ocvalidate，不要用旧的**

   旧 Configurator / 旧 `ocvalidate` 看不出新键，也放不过新规则。

5. **先 draft，旧盘留着当回滚**

   ```bash
   ./scripts/package-release.sh --version v23 --opencore 1.0.8
   ```

   或在 Actions 里勾选 **draft**。虚拟机同时留着上一块 OpenCore 盘；新盘失败就改回旧盘，不要先删。

6. **最少要测这三条**

   - OpenCanopy 菜单能出来
   - 已安装的 macOS 能进桌面
   - 你如果用恢复/安装器，两条路都还在

7. **通过后再改钉住的版本并正式发版**

   编辑 `scripts/component-versions.env`，提交，再 Run workflow（不要开 `use_latest` 当常规升级）。
   同一 tag 重打用 **overwrite**。

8. **契约本身变了才改 `kvm-compat.json`**

   那是有意修改 KVM 行为，必须在文档 / review 里写原因，不能为了让检查变绿就改契约。

## 发版（已经升级评估过之后）

GitHub → **Actions → Release → Run workflow**：

- `release_version`：例如 `v23`
- `opencore_version`：具体 tag，例如 `1.0.8`。常规升级不要填 `latest`
- `include_xe`（默认 `false`）：勾选后额外构建并附带实验性 Intel Xe-LP 核显直通变体（`-xe`，详见 [docs/whateverxe.md](docs/whateverxe.md)）；`git tag` 推送默认仅构建标准版
- `xe_smbios`（默认 `MacBookPro16,2`）：开启 `include_xe` 时的 SMBIOS，可选 `MacBookPro16,2`（Big Sur–Tahoe 26）或 `Macmini8,1`（Big Sur–Sequoia 15.8）
- `draft` / `overwrite`：建议先勾选 **draft** 实测；同一 tag 重打可打开 **overwrite**

也可以：

```bash
git tag v23
git push origin v23
```

本地（不需要 Xcode）：

```bash
make review                         # 看当前 pin → 上游 latest
make check                          # 标准版 KVM 契约（scripts/kvm-compat.json）
make check-xe                       # 实验性 Xe 变体契约（MacBookPro16,2 + Macmini8,1）
make dist RELEASE_VERSION=v23       # 标准版，调用 scripts/package-release.sh（等价 make package / make ci-dist）
make dist-xe RELEASE_VERSION=v23    # 实验性 Xe 变体（可选 XE_SMBIOS=Macmini8,1，详见 docs/whateverxe.md）
```

`src/*` submodule 仍停在上游 `v21`（OpenCore 0.9.9），已归档至 `make legacy-dist`（仅打旧式 GPT `.dmg`，不是光盘 ISO）。日常发版一律使用 `make dist` / `scripts/package-release.sh`。`OcBinaryData` 已在 `scripts/component-versions.env` 中按 commit 钉住；因镜像未启用 `AudioDxe.efi`，默认省略约 7 MiB 的 `Resources/Audio`（可通过 `INCLUDE_AUDIO_RESOURCES=true` 开启），让 FAT16 El Torito ESP 稳稳留出 32 MiB 边界余量。

## 虚拟机侧注意

- 本仓库工作流打出来的是真正的光盘。Proxmox：把 `OpenCore-<tag>.iso` 传到 ISO 存储，按 CD-ROM 挂上即可。QEMU：`-cdrom OpenCore-<tag>.iso`。不要当成硬盘导入。
- **登录 Apple 服务前务必重新生成 SMBIOS**：仓库里的 `MLB` / `SystemSerialNumber` / `SystemUUID` / `ROM` 是公开共享占位值，登录 Apple ID / iCloud / iMessage 前必须在私有副本中重新生成。
- **[LongQT-sea/macos-iso-builder](https://github.com/LongQT-sea/macos-iso-builder)（`mkmaciso`）打出来的 macOS 安装 ISO 不是 ISO 9660**，而是 UDF + Apple 分区图 + HFS+（`hdiutil makehybrid -hfs -udf`）。Linux 上 `isoinfo` 报“不是 ISO 9660”是正常的。识别仍走 OpenCore 1.0.8 官方 bless 扫描（`BlessOverride` + 内置的 `\System\Library\CoreServices\boot.efi`），不用 `Misc.Entries` 设备路径：
  - `\.IABootFiles\boot.efi` 和 `\com.apple.recovery.boot\boot.efi`（createinstallmedia / 恢复分区）
  - 已挂载卷上若存在 `Install macOS *.app\Contents\SharedSupport\BaseSystem.dmg` 也会被扫到
  - `DmgLoading=Any`，避免 `SecureBootModel=Disabled` 时把这些 DMG 丢掉
  若菜单里还是没有安装器，把**安装 ISO**改成磁盘挂载，让 APM 按 512 字节扇区解析：`qm set 105 --sata0 local:iso/macOS_Sonoma_14.8.8.iso,media=disk`。OpenCore 本身继续按 CD-ROM 挂。然后 Reset NVRAM（或删掉 `efidisk0`），避免 LongQT 留下的 `Boot####` 掩盖真实扫描结果。
- 创建虚拟机时 **OS Type 选 Other**。USB 3 直通要靠这一项，它不是 OpenCore 的 plist 键。详见 [docs/hardware.md](docs/hardware.md)。
- thenickdude 的旧版（`OpenCore-v21.iso` 及更早）仍是 GPT 磁盘改了扩展名，那些还是要按硬盘挂。
- 固件用原版 OVMF 即可，不必再打补丁。
- `libvirt.xml` 默认保留保守的 `Penryn` 回退配置（已去掉仅 AMD 有效的 `+sse4a`），但在 **Ventura – Tahoe 26** 上更推荐切换注释中的 **`Skylake-Client` / `Skylake-Client-v4`**（带 AVX2）。在受支持的较新 Intel 宿主机上若改用 `host-passthrough`，需在**自己的**私有 config 中清空 Skylake-SP/W 的 `Cpuid1Data`（`0x00050654`）与 `Cpuid1Mask` 伪装；12 代及更新的大小核往往需要只绑 P 核或改用具名型号。见 [docs/hardware.md](docs/hardware.md)。
- RX 6600 XT 等 Navi：自己加 `agdpmod=pikera`。共用 ISO 不加（会搞坏 Polaris）。
- Intel 12/13/14 代 Xe-LP 核显（UHD 730 / 770）整卡直通：不要使用标准版 ISO，请按 [docs/whateverxe.md](docs/whateverxe.md) 构建实验性 `--variant xe` 变体镜像（基于 [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe)）。

### macOS 26 Tahoe 注意事项

- **音频（`AppleHDA` 已移除）**：Tahoe 移除了 `AppleHDA`，板载/模拟 HDA 声卡无法再通过 `AppleALC` 发声（`AppleALC.kext` 仍保留给 Catalina–Sequoia，在 Tahoe 上会无害加载）。在 Tahoe 上请改用 **GPU HDMI/DP 音频**、**USB 音频** 或 QEMU **`virtio-sound`**。
- **FileVault 2（`apfs_aligned.efi`）**：Tahoe 自带的 APFS UEFI 驱动存在 FileVault 2 密码被拒的问题。为保留 OVMF 上 PCI 直通 NVMe 所需的 `GlobalConnect`/`JumpstartHotPlug`，本镜像默认保持 `UEFI → APFS → EnableJumpstart = true`，并在 `UEFI → Drivers` 中预置 `EFI/OC/Drivers/apfs_aligned.efi`（来自 `OcBinaryData` 的 macOS 15.5 APFS 驱动，默认 `Enabled = false`、`HideVerbose = true`）。若在 Tahoe 上使用 FileVault 2，请在私有配置中启用 `apfs_aligned.efi`（保持 `HideVerbose = true`）并将 `UEFI → APFS → EnableJumpstart` 设为 `false`。
- **网卡（`virtio-net-pci` / `vmxnet3`）**：`e1000-82545em` 在较新 macOS（含 Tahoe 26）中已废弃/移除。请改用 **`virtio-net-pci`**（libvirt `<model type='virtio'/>`，原生支持 macOS 11–26）或 **`vmxnet3`**（原生支持 macOS 10.11–26），并保持在 PCI `bus='0x00'` 的数字 slot（`0x0y`）。
- **指针设备（`virtio-tablet`）**：`usb-tablet` 在 Tahoe 26 上可能随机导致光标冻结，建议改用 **`virtio-tablet`**（libvirt `<input type='tablet' bus='virtio'/>`）或直通 USB 控制器/设备。
- **蓝牙（`BlueToolFixup` NVRAM 变量）**：`BlueToolFixup` 2.7.2 支持 Tahoe；在 **macOS 15 Sequoia 与 macOS 26 Tahoe** 上**必须**在 NVRAM 中配置 `bluetoothExternalDongleFailed` 与 `bluetoothInternalControllerInfo`（`-btlfxnvramcheck` 仅适用于 macOS 14 Sonoma 及更早系统，在 Sequoia/Tahoe 上不生效；如需修补 board-id 另加 `-btlfxboardid`）。详见 [docs/hardware.md](docs/hardware.md)。

## 感谢

没有下面这些上游项目，就不会有这个克隆仓库：

- [Leoyzen/KVM-Opencore](https://github.com/Leoyzen/KVM-Opencore) — 最初的 QEMU/KVM OpenCore 镜像，以及 ACPI / libvirt 布局。
- [thenickdude/KVM-Opencore](https://github.com/thenickdude/KVM-Opencore) — 本仓库的来源：构建系统、发行编号，以及现在仍在用的 QEMU/KVM `config.plist`。
- [LongQT-sea/OpenCore-ISO](https://github.com/LongQT-sea/OpenCore-ISO)、[LongQT-sea/macos-iso-builder](https://github.com/LongQT-sea/macos-iso-builder)（`mkmaciso`）与 [LongQT-sea/qemu-cpu-guide](https://github.com/LongQT-sea/qemu-cpu-guide) — 真正的 CD-ROM ISO、混合安装 ISO、Proxmox 用法，以及 Skylake 和 `host` 怎么选。
- [acidanthera/OpenCorePkg](https://github.com/acidanthera/OpenCorePkg)、[acidanthera/Lilu](https://github.com/acidanthera/Lilu)、[acidanthera/WhateverGreen](https://github.com/acidanthera/WhateverGreen)、[acidanthera/VirtualSMC](https://github.com/acidanthera/VirtualSMC)、[acidanthera/AppleALC](https://github.com/acidanthera/AppleALC)、[acidanthera/BrcmPatchRAM](https://github.com/acidanthera/BrcmPatchRAM)、[acidanthera/CryptexFixup](https://github.com/acidanthera/CryptexFixup)、[acidanthera/RestrictEvents](https://github.com/acidanthera/RestrictEvents) 与 [acidanthera/OcBinaryData](https://github.com/acidanthera/OcBinaryData) — OpenCore、核心 kext 与 OpenCanopy / `apfs_aligned.efi` 资源的官方 RELEASE。
- [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe)、[b00t0x/WhateverXe-Graphics](https://github.com/b00t0x/WhateverXe-Graphics) 与 [b00t0x/AMFIAnchor](https://github.com/b00t0x/AMFIAnchor) — 实验性 Intel Xe-LP 核显直通变体所用的 Lilu 核显插件、签名图形驱动载荷与 AMFI 受信任 CA 锚点。
- [dortania/OpenCore-Install-Guide](https://github.com/dortania/OpenCore-Install-Guide)、[dortania/GPU-Buyers-Guide](https://github.com/dortania/GPU-Buyers-Guide) 与 [dortania/OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher) — OpenCore 安装指南、显卡购买指南（含 Navi / `agdpmod=pikera`）及 APFS FileVault / Tahoe 兼容方案参考。
- [AMD-OSX/AMD_Vanilla](https://github.com/AMD-OSX/AMD_Vanilla) — 锚定至 `_cpuid_set_info` 的 `cpuid_set_cpufamily` 内核补丁。
- [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM) — QEMU USB/xHCI（`msi=off`）及 `hv_vmm_present=0` Apple 服务补丁参考。
- [Nick Sherlock (nicksherlock.com)](https://www.nicksherlock.com/) — Proxmox 上的 macOS 教程（OS Type Other、`ProvideCurrentCpuInfo`、USB 3）。
