# Intel Xe-LP 核显直通实验变体（WhateverXe / PVE 9.2 + i5-13400）

**语言：** 中文 · [English](whateverxe.en.md)

[返回 README](../README.md) · [返回硬件说明](hardware.md)

> **实验状态声明：** [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe) 上游的验证全部基于物理机。本仓库的 `xe` 变体只负责提供符合上游要求且通过 `ocvalidate` 与 KVM 契约检查的 OpenCore 引导盘，**不保证**所有主板/ROM/PVE 组合都能点亮物理输出。操作前务必保留一份标准版 OpenCore ISO 与虚拟机快照用于回滚。

## 1. 职责与兼容边界（先看这里）

本仓库通过**独立变体（`--variant xe`）**支持 WhateverXe，严禁把 WhateverXe 相关改动混入默认共用 ISO。请先明确以下四层边界：

| 层级 | 负责什么 | 明确**不**负责什么 |
| --- | --- | --- |
| **1. 标准版 ISO (`--variant standard`)** | 默认 `EFI/OC/config.plist` + `scripts/kvm-compat.json`，启用 `WhateverGreen.kext` + `MacPro7,1`，服务无直通虚拟显卡与 AMD 独显直通（RX 580 / RX 6600 XT 等） | 不包含 `WhateverXe`、`AMFIAnchor`，不受 `xe` 变体任何影响 |
| **2. 实验变体 ISO (`--variant xe`)** | 打包时由 `scripts/apply_xe_overlay.py` 基于主配置动态生成 `OpenCore-<tag>-xe.iso`，经 `ocvalidate` 与 `scripts/kvm-compat-xe.json` 校验；启用 `AMFIAnchor` + `AMFIAnchorInjector` + `WhateverXe`，禁用并物理移除 `WhateverGreen.kext`、禁用 `AGPMInjector.kext`，设 `csr-active-config=0x803`（含 `NVRAM/Delete`）、`-allow3d -disablegfxfirmware`、纯核显 SMBIOS（默认 `MacBookPro16,2`，可选 `--xe-smbios Macmini8,1`），并在临时打包目录中为 `USBPorts.kext` / `USBPorts-Tahoe.kext` 注入对应机型的 USB 端口映射 | **不修改**仓库中的主 `EFI/OC/config.plist` 和共享 kext；**严禁用于 AMD 独显直通**；**不打包**客机内 `.pkg` 图形驱动载荷；不写死单机 60 MiB DVMT 补丁或私有序列号 |
| **3. 宿主机 BIOS / PVE 9.2 / QEMU 层** | VT-d、96 MiB DVMT、`i915` 黑名单与 `vfio-pci` 绑定、Gen12 GOP ROM、QEMU `q35` + `ovmf` + `vga: none`、将核显直接挂在根总线 `bus=pcie.0,addr=0x2`、传递 `x-igd-opregion=on`（及必要的 `x-igd-gms=3`）、i5-13400 CPU 模型/P 核亲和性 | OpenCore ISO 无法替代宿主机 BIOS、VFIO 绑定、OpRegion/VBT 或 GOP ROM |
| **4. macOS 客户机内 & 私有配置** | 在受支持的 macOS 版本内安装配套 [b00t0x/WhateverXe-Graphics](https://github.com/b00t0x/WhateverXe-Graphics/releases) `.pkg`（写入 `/Library` 并重建 AuxKC）；登录 Apple 服务前重新生成私有 `MacBookPro16,2` / `Macmini8,1` SMBIOS；主板固定 60 MiB DVMT 时在私有副本补 `-igfxdvmt` 与 `DeviceProperties` | 本仓库不托管或二次分发 `WhateverXe-Graphics` 签名载荷，也不自动生成私有序列号 |

### 标准版与 `xe` 实验变体对照

| 项目 | `standard`（默认） | `xe`（实验性 Intel Xe-LP 变体） |
| --- | --- | --- |
| 产物文件名 | `OpenCore-<tag>.iso` / `OpenCoreEFIFolder-<tag>.zip` | `OpenCore-<tag>-xe.iso` / `OpenCoreEFIFolder-<tag>-xe.zip` |
| 适用场景 | 虚拟显卡、AMD 独显直通（Polaris / Vega / Navi） | **仅限** VFIO 整卡直通 Intel Xe-LP 核显（如 12/13/14 代 UHD 730 / 770） |
| 图形 Lilu 插件 | `WhateverGreen.kext`（启用） | `WhateverXe.kext`（启用，**物理移除** `WhateverGreen.kext`） |
| AMFI / 签名锚点 | 无 | `AMFIAnchor.kext` + `AMFIAnchorInjector.kext`（顺序紧跟 `Lilu.kext` 后，保持 AMFI 开启） |
| `AGPMInjector.kext` | 启用（`MacPro7,1` / `iMacPro1,1` `GFX0`） | 禁用 |
| `USBPorts*.kext` | 匹配 `MacPro7,1` / `iMacPro1,1` | 打包阶段自动为临时目录克隆目标 SMBIOS 映射（兼容 ≤Sequoia 与 Tahoe） |
| `csr-active-config` | `260f0000` (`0x0F26`) | `03080000` (`0x0803`，并加入 `NVRAM/Delete` 自动覆盖旧值) |
| `boot-args` | `keepsyms=1` | `keepsyms=1 -allow3d -disablegfxfirmware` |
| 默认 SMBIOS | `MacPro7,1`（纯独显工作站，Catalina → Tahoe 26） | 默认 **`MacBookPro16,2`**（纯核显 AGDP，覆盖 Big Sur → Tahoe 26）；可选 `--xe-smbios Macmini8,1`（纯核显桌面，Big Sur → Sequoia 15.8） |
| 校验契约 | `scripts/kvm-compat.json` | `scripts/kvm-compat-xe.json` |
| CI 默认发版 | 默认构建发布 | 默认**关闭**（`include_xe=false`），需手动勾选才附带 |

## 2. 硬件与系统支持范围（含 i5-13400 / UHD 730 重点）

### 核显 PCI ID 与代际边界

- **支持的桌面 UHD 730 / 770（`GT::ADLSSmall` 后端，自动识别，无需手动伪装 `device-id`）：**
  - 12 代 Alder Lake-S：`0x4680` / `0x4690`（UHD 770）、`0x4682` / `0x4692`（UHD 730）、`0x4693`（UHD 710）等
  - 13/14 代 Raptor Lake-S：`0xA780`（UHD 770）、`0xA782`（UHD 730）等
  - **i5-13400 特别说明**：i5-13400 存在 **B0 步进（Raptor Lake-S，`0xA782`）** 和 **C0 步进（Alder Lake-S，`0x4692`）** 两种芯片，二者都在 `WhateverXe` 的 `GT::ADLSSmall` 列表内，开机前用 `lspci -nn | grep -i vga` 确认本机实际 PCI ID 即可。
- **不支持的硬件（不要尝试 `xe` 变体）：**
  - **11 代 Rocket Lake-S**（如 i5-11400 的 UHD 730 `0x4C8B`、UHD 750 `0x4C8A`）：上游尚未实现显示控制。
  - **Meteor Lake（Xe-LPG）及 Xe2 / 更新架构**：上游明确无支持计划。
  - **Intel SR-IOV VF（如 `i915-sriov-dkms` 切出的虚拟显卡）**：VF 没有独立物理显示引擎与原生 VBT，无法驱动；**必须整卡 VFIO 直通物理功能（PF `0000:00:02.0`）**。

### 主板视频输出口（DDI / PHY）硬限制

根据 `WhateverXe/kern_alderlake_s.hpp`（`0.8.6`），ADL-S / RPL-S 后端目前**仅支持物理 DDI A / TC1 / TC2（对应 PHY A / B / C）**，**尚未支持 TC3 / TC4（PHY D / E）**。

- 社区已在部分 B660 / Z690 等主板上的 UHD 730（`0x4692`）跑通 Metal 2 + 1536 MiB（HDMI 输出）。
- 不少入门级 **H610 主板**把唯一的 HDMI 口布线在 TC3/TC4 上，会导致 `ADLSFirmwareRoutes` 排除全部端口（停在 7 MiB 无加速或进桌面黑屏，见上游 Issues #98 / #174 / #207）。
- **直通前在 PVE 宿主机自查主板布线**（在宿主机还加载着 `i915` 时执行）：

  ```bash
  # 方式 1：看 drm 调试或开机内核日志里的 DDI / PHY 绑定（接上显示器）
  dmesg | grep -iE 'i915.*(ddi|phy|hdmi|dp|vbt)'

  # 方式 2：安装 intel-gpu-tools 直接解码宿主机 VBT，查看每个物理接口对应的 DVO/DDI
  apt-get update && apt-get install -y intel-gpu-tools
  intel_vbt_decode /sys/kernel/debug/dri/0/i915_vbt | grep -E 'Child device|DVO Port|Device type|DDC Pin|AUX Channel'
  ```

  如果实际使用的 HDMI/DP 接口只落在 TC3 / TC4（PHY D / E），需等待上游 `WhateverXe` 补充 TC3/TC4 时钟分配支持。

### SMBIOS 与 `AppleGraphicsDevicePolicy`（AGDP）关键边界

上游 `AppleIntelTGLCompat/GraphicsPolicy.plist` 目前仅覆盖 **Display13**（`N97FramebufferBackendReady=true`，即 ADL-N/P），**尚未覆盖桌面 ADL-S / RPL-S（Display12）**。因此桌面 UHD 730 / 770 强依赖原生 `AppleGraphicsDevicePolicy` 对 SMBIOS 的匹配策略（详见上游 Issues **#121 / #214 / #215**）：

- **不要使用 `iMac20,1` / `iMacPro1,1`**：真机 `iMac20,1` 由 AMD 独显驱动屏幕（核显无输出），原生 AGDP 不会挂载到 Intel 的 `IntelFBClientControl`，导致 AGDC 注册失败、`WindowServer` 启动即崩溃黑屏（`0 of 3 framebuffers opened`）。
- **不要直接用 `MacPro7,1`**：Tahoe 下虽可出画面，但 AppleGVA 会因 board-id 不在 Intel 核显白名单而拒绝硬件视频解码（Issue #214）。
- **默认使用 `MacBookPro16,2`（2020 13" 4×TB3）**：Apple 官方**唯一一款同时满足“纯 Intel 核显（无独显）”且“原生支持 Big Sur 11 → macOS 26 Tahoe”**的机型，原生 AGDP 直接挂载核显帧缓冲，跨版本零冲突。
- **可选 `--xe-smbios Macmini8,1`（纯桌面，Big Sur 11 → Sequoia 15.8）**：2018 Mac mini 同为纯 Intel 核显桌面机型，在 WhateverXe Issues #121（UHD 770）与 #215（UHD 730 `0x4692`）的 Sequoia 15.8.3 上均获实测通过；**但 Apple 已在 macOS 26 Tahoe 中停止支持 `Macmini8,1`**，仅用于 Sequoia 及更早系统。
- **物理机 N 卡共存提示**：物理机插着未屏蔽的 NVIDIA 独显可能卡死在 `TGL accelerator start entered`（Issue #121）；在 PVE 虚拟机中只要不直通 N 卡且保持 `vga: none`，天然规避此问题。

### 支持的 macOS 精确版本

`WhateverXe` 与 `WhateverXe-Graphics` 对系统版本有严格匹配要求，不要在过旧小版本上安装 `.pkg`：

| macOS | 要求版本 |
| --- | --- |
| Big Sur | `11.7.11` |
| Monterey | `12.7.6` |
| Ventura | `13.7.8` |
| Sonoma | `14.8.9` |
| Sequoia | `15.8.x` |
| Tahoe | `26.7` 或更新 |

## 3. 构建与验证 `xe` 变体 ISO

仓库已把上游版本号钉在 [scripts/component-versions.env](../scripts/component-versions.env)（`WHATEVERXE_VERSION`、`AMFIANCHOR_VERSION`、`WHATEVERXE_GRAPHICS_VERSION`）。

本地构建（macOS 或 Linux，无需 Xcode）：

```bash
# 仅检查 overlay 配置（同时校验 MacBookPro16,2 与 Macmini8,1 两种 SMBIOS 及 USB 映射）
make check-xe

# 默认构建（MacBookPro16,2，覆盖 Big Sur → macOS 26 Tahoe）
make dist-xe RELEASE_VERSION=v23

# 如仅面向 Big Sur → macOS 15 Sequoia 纯桌面场景，可切换为 Macmini8,1：
make dist-xe RELEASE_VERSION=v23 XE_SMBIOS=Macmini8,1
# 或直接调用脚本：
./scripts/package-release.sh --variant xe --xe-smbios Macmini8,1 --version v23
```

打包脚本会自动：
1. 下载钉住版本的 OpenCore、Lilu（≥ 1.7.2）、`WhateverXe-*-RELEASE.zip`、`AMFIAnchor-*-Release.zip` 以及同 tag 的 `AMFIAnchorInjector.kext/Contents/Info.plist`；
2. 跳过并确保删除 `WhateverGreen.kext`，仅拷贝 kext 本体（剔除 `.dSYM`），保持 FAT16 El Torito ESP 稳稳低于 32 MiB；
3. 运行 `scripts/apply_xe_overlay.py` 覆写副本 `config.plist`（不改仓库原文件）；
4. 用**目标版本 `ocvalidate`** + `scripts/check-kvm-compat.py --contract scripts/kvm-compat-xe.json` 双重校验；
5. 输出 `dist/OpenCore-<tag>-xe.iso`、`dist/OpenCore-<tag>-xe.iso.gz`、`dist/OpenCoreEFIFolder-<tag>-xe.zip`、`dist/release-notes-xe.md`、`dist/SHA256SUMS-xe`。

GitHub Actions：进入 **Actions → Release → Run workflow**，勾选 **`include_xe`**（并可按需选择 `xe_smbios`：`MacBookPro16,2` 或 `Macmini8,1`，建议同时勾选 **`draft`** 先做实测）即可在同一次构建中额外产出并附带 `-xe` 资产；不勾选时默认只构建标准版。

## 4. PVE 9.2 + i5-13400 分阶段操作指南

### 阶段 0：主板 BIOS 与 PVE 9.2 宿主机准备

1. **主板 BIOS 设置**：
   - 开启 **Intel VT-d**（IOMMU）和 **Above 4G Decoding**；
   - 关闭 **CSM**（纯 UEFI）；
   - 将 **DVMT Pre-Allocated** 设为 **96 MiB**（若 BIOS 最高只能设 64 MiB 或锁定 60 MiB，见下文第 5 节的 `x-igd-gms=3` 与 `-igfxdvmt` 说明）。
2. **确认本机核显 PCI 地址与 ID**：

   ```bash
   lspci -nn | grep -iE 'vga|display'
   # i5-13400 通常显示：00:02.0 VGA compatible controller [0300]: Intel Corporation ... [8086:a782] 或 [8086:4692]
   ```

3. **开启 IOMMU 并防止宿主机抢占核显**：
   - 先看 PVE 9.2 是 GRUB 还是 `systemd-boot`（ZFS UEFI 安装常见为 `systemd-boot`）：
     - **GRUB**：编辑 `/etc/default/grub` 的 `GRUB_CMDLINE_LINUX_DEFAULT`，加入 `intel_iommu=on iommu=pt initcall_blacklist=sysfb_init`（或 `video=efifb:off`），运行 `update-grub`；
     - **systemd-boot**：编辑 `/etc/kernel/cmdline` 加入同样参数，运行 `proxmox-boot-tool refresh`。
   - 将核显提前绑定到 `vfio-pci`（因为下文 QEMU `args:` 直接透传 `0000:00:02.0` 时，PVE 不会像 `hostpci0:` 那样自动解绑 `i915`，**必须提前静态绑定 `vfio-pci`**）：

     ```bash
     cat <<'EOF' > /etc/modprobe.d/vfio-igpu.conf
     softdep i915 pre: vfio-pci
     softdep xe pre: vfio-pci
     blacklist i915
     blacklist xe
     # 按本机 lspci -nn 输出替换为 8086:a782 或 8086:4692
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

   - 重启后确认 `lspci -nnk -s 00:02.0` 显示 `Kernel driver in use: vfio-pci`。
4. **准备 Gen12 GOP ROM**：
   - 将与你主板/12–13 代核显匹配的 UEFI GOP ROM（如提取自本机 BIOS 或社区验证的 `gen12_igd.rom`）放入 `/usr/share/kvm/gen12_igd.rom`，否则 OVMF 阶段通常无画面且可能无法完成 GOP 交接。

### 阶段 1：先用标准版 ISO + 虚拟显卡把系统装稳并留后路

**强烈建议**不要在全新安装阶段就直接开核显直通：
1. 先用标准版 `OpenCore-<tag>.iso` + `vga: vmware`（或 `std`）把目标 macOS（例如 Sequoia `15.8.x` 或 Tahoe `26.7+`）完整安装到桌面；
2. 在 macOS 内开启 **系统设置 → 通用 → 共享 → 远程登录（SSH）** 和 **屏幕共享（VNC）**——这样即使后续直通核显出现黑屏，你仍能通过 SSH 直接捞 `ioreg` 日志排错，而不是盲猜；
3. 在 PVE 里为这台 VM 打一个快照，并把标准版 OpenCore ISO 留在 ISO 存储里随时用于回滚。

### 阶段 2：先仅换用 `OpenCore-<tag>-xe.iso`（保持虚拟显卡），验证 OpenCore 与 AMFIAnchor

1. 把 `OpenCore-<tag>-xe.iso` 上传到 PVE ISO 存储，替换虚拟机的 OpenCore CD-ROM；
2. 开机进 OpenCore 菜单，选一次 **Reset NVRAM**（`xe` 变体已把 `csr-active-config` 放进 `NVRAM/Delete`，顺手清一次旧 `Boot####` 更稳）；
3. 进 macOS 桌面后在终端确认：
   - `csrutil status`：已放开 Unsigned Kexts / Unrestricted FS / Unauthenticated Root（对应 `0x803`）；
   - `ioreg -r -c AMFIAnchor -l`：确认 `InstallStatus` 为 `1`，`LoadedAnchors` 包含 `b00t0x` 锚点。

### 阶段 3：PVE 9.2 虚拟机配置与直通避坑

修改 `/etc/pve/qemu-server/<VMID>.conf` 时，**务必避开这三个最常见坑点**：

1. **不要用 `hostpci0: 0000:00:02.0,pcie=1`**：在 `q35` 上，PVE 会把 `pcie=1` 的设备挂到 `ich9-pcie-port-1` 子总线下；查阅 `acidanthera/Lilu` 的 `DeviceInfo::grabDevicesFromPciRoot()` 可知，Lilu **只把根总线 `PCI0`（`bus=pcie.0`）直连的 Intel 显示设备识别为 `videoBuiltin`**，放进子总线会被当成独显 `GFX0`，导致 `WhateverXe` 完全看不到核显。
2. **不要同时写 `hostpci0:` 和 `args: -device vfio-pci,host=0000:00:02.0,...`**：同一个物理设备声明两次会让 QEMU 启动直接报错。
3. **13 代（Gen12）不要照搬旧教程的 `machine: pc` (`i440fx`) + `legacy-igd=1`**：QEMU `hw/vfio/igd.c` 的 legacy 模式只支持 Gen6–Gen9，在 Gen12 上应坚持 **`machine: q35` + `bios: ovmf`**，通过 `x-igd-opregion=on`（和必要时的 `x-igd-gms=3`）暴露 OpRegion 与 Stolen Memory。

#### PVE 9.2 + i5-13400 参考配置片段

先在 PVE 宿主机跑 `lscpu -e` 核对 i5-13400 的 P 核逻辑 CPU 编号（通常 6 个 P 核超线程为 `0-11`，4 个 E 核为 `12-15`，以本机输出为准）：

```ini
ostype: other
bios: ovmf
machine: q35
efidisk0: local-lvm:vm-105-disk-0,efitype=4m,pre-enrolled-keys=0,size=4M
vga: none

# OpenCore 实验变体仍按 CD-ROM 挂载
ide2: local:iso/OpenCore-v23-xe.iso,media=cdrom

# 方案 1（稳妥起步）：具名 Skylake-Client-v4，避免大小核调度问题
# sockets: 1
# cores: 8
# cpu: Skylake-Client-v4

# 方案 2（更高性能，仅绑 i5-13400 的 6 个 P 核，示例 0-11，按本机 lscpu -e 调整）
sockets: 1
cores: 12
affinity: 0-11
cpu: host

# 注意：
# 1) 必须确保 0000:00:02.0 已通过 /etc/modprobe.d/vfio-igpu.conf 预绑定 vfio-pci，且配置里不要再写 hostpci0 指向 00:02.0。
# 2) 使用方案 1 时把 -cpu host 换成 Skylake-Client-v4；xe 变体已保留 Cpuid1Data 伪装，因此 13 代 host 模式无需手动清空 Cpuid1Data。
# 3) 若宿主机 BIOS 已把 DVMT 设为 96 MiB，可不加 x-igd-gms；若 BIOS 无法设 96 MiB，追加 ,x-igd-gms=3（3 x 32 MiB = 96 MiB）。
args: -device isa-applesmc,osk="ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc" -smbios type=2 -cpu host,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+avx2,+aes,+xsave,+xsaveopt,check -device vfio-pci,host=0000:00:02.0,id=igpu,bus=pcie.0,addr=0x2,romfile=/usr/share/kvm/gen12_igd.rom,x-igd-opregion=on -global nec-usb-xhci.msi=off
```

> **关于 CPU 伪装的细节**：12/13/14 代 Intel CPU 的真实 CPUID 不在 macOS XNU 原生列表内。`xe` 变体刻意保留了 `Kernel -> Emulate -> Cpuid1Data`（`54060500...`），这样无论你用 `Skylake-Client-v4` 还是仅绑 P 核的 `host`，都能顺利引导而不因未知 CPUID panic。

### 阶段 4：安装 `WhateverXe-Graphics` 并用 SSH 验收

1. 接好物理显示器到主板 HDMI/DP 口，启动虚拟机，确认能进入 macOS（此时安装 `.pkg` 前仍是 7 MiB VESA 帧缓冲，属正常现象）；
2. 在 macOS 客户机内下载与 `WHATEVERXE_VERSION` 配套的 **`WhateverXe-Graphics-0.4.5.pkg`**（[b00t0x/WhateverXe-Graphics Releases](https://github.com/b00t0x/WhateverXe-Graphics/releases)），打开安装并等待完成（若安装器报错，**不要直接重启**，先查 `/var/log/install.log`）；
3. 安装成功后重启，通过本机终端或 SSH 验收：

```bash
# 1) 检查 AMFIAnchor 信任锚点（预期 InstallStatus = 1）
ioreg -r -c AMFIAnchor -l | grep -E 'InstallStatus|LoadedAnchors'

# 2) 检查 WhateverXe 对直通核显的识别、OpRegion/VBT、GGC 和端口路由
ioreg -r -n IGPU -l | grep -E 'WhateverXe|TGLASLS|TGLVBT|ADLS|model|device-id'

# 3) 检查硬件加速与显存（预期显示 Metal 2 / 1536 MiB）
system_profiler SPDisplaysDataType
```

## 5. 常见问题排查与回滚

| 现象 / 诊断线索 | 原因与处理 |
| --- | --- |
| `ioreg -r -n IGPU -l` 为空，核显挂在 `GFX0` 或 `PEGP` 下 | 核显没有挂在根总线 `bus=pcie.0` 上（常见于误用 `hostpci0: ...,pcie=1`）。改用 `args: -device vfio-pci,...,bus=pcie.0,addr=0x2,...`。 |
| 找得到 `IGPU`，但没有 `TGLASLS` / `TGLVBT`，或 `WhateverXeFirmwarePorts` 状态非 Valid | QEMU 未正确传递 OpRegion/VBT。检查 `x-igd-opregion=on`、GOP ROM（`romfile`）以及宿主机启动阶段 `i915`/UEFI 是否已破坏或未初始化 OpRegion。 |
| `ADLSFirmwareRoutes` 中 `hdmi=0 / dp=0` 且 `excluded` 非 0（常见 `0x60`） | 主板把视频口布线在 TC3/TC4（PHY D/E），当前上游 `WhateverXe` ADL-S 后端尚未支持这两个 PHY。 |
| `WhateverXePhysicalGGC` 对应 60 MiB 或 `FBMemMgr_Init` 相关崩溃 | 主板 DVMT 固定 60 MiB 且无法用 `x-igd-gms=3` 覆写：在私有 `config.plist` 的 `boot-args` 加 `-igfxdvmt`，并在 `DeviceProperties -> Add -> PciRoot(0x0)/Pci(0x2,0x0)`（按本机 `gfxutil` / `ioreg` 实际路径）加 `framebuffer-patch-enable = 01000000` 和 `framebuffer-stolenmem = 0000C003`。 |
| 安装 `.pkg` 重启后黑屏但 SSH 可连 | 可先用 SSH 抓上面的 `ioreg` 输出确认原因；需要恢复桌面时，在 OpenCore 启动参数临时加 `-wexoff`（或进安全模式 `-x`），然后运行上游 [b00t0x/WhateverXe-Graphics `uninstall.sh`](https://github.com/b00t0x/WhateverXe-Graphics/blob/main/uninstall.sh)（`sudo bash uninstall.sh`）移除 `/Library` 载荷并重建 AuxKC，再换回标准版 ISO + `vga: vmware`。 |

## 6. 参考项目

- [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe) — Intel Xe-LP 核显 Lilu 插件与设备支持表（`docs/device-selection.md`）
- [b00t0x/WhateverXe-Graphics](https://github.com/b00t0x/WhateverXe-Graphics) — 签名图形驱动载荷与 macOS 安装器（`.pkg` / `uninstall.sh`）
- [b00t0x/AMFIAnchor](https://github.com/b00t0x/AMFIAnchor) — 开启 AMFI 下的受信任 CA 锚点插件与 `AMFIAnchorInjector.kext`
- [qemu/qemu](https://github.com/qemu/qemu/blob/master/hw/vfio/igd.c)（`hw/vfio/igd.c`）— Intel IGD OpRegion / GGC / Gen11+ BDSM（`0xC0`）直通机制
