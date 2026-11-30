KEXTS= \
	EFI/OC/Kexts/Lilu.kext \
	EFI/OC/Kexts/WhateverGreen.kext \
	EFI/OC/Kexts/AppleALC.kext \
	EFI/OC/Kexts/VirtualSMC.kext \
	EFI/OC/Kexts/BrcmNonPatchRAM2.kext \
	EFI/OC/Kexts/BrcmPatchRAM2.kext \
	EFI/OC/Kexts/BrcmPatchRAM3.kext \
	EFI/OC/Kexts/BrcmBluetoothInjector.kext \
	EFI/OC/Kexts/BlueToolFixup.kext \
	EFI/OC/Kexts/BrcmFirmwareData.kext \
	EFI/OC/Kexts/CryptexFixup.kext

DRIVERS= \
	EFI/OC/Drivers/OpenHfsPlus.efi \
	EFI/OC/Drivers/OpenRuntime.efi \
	EFI/OC/Drivers/OpenCanopy.efi \
	EFI/OC/Drivers/OpenPartitionDxe.efi \
	EFI/OC/Drivers/ResetNvramEntry.efi \
	EFI/OC/Drivers/ToggleSipEntry.efi

TOOLS = \
	EFI/OC/Tools/Shell.efi \
	EFI/OC/Tools/ResetSystem.efi

MISC= \
	EFI/BOOT/BOOTx64.efi \
	EFI/OC/OpenCore.efi \
	EFI/OC/Resources

EFI_FILES=$(KEXTS) $(DRIVERS) $(TOOLS) $(MISC) EFI/OC/config.plist

SUBMODULES = \
	src/AppleALC/README.md \
	src/Lilu/README.md \
	src/WhateverGreen/README.md \
	src/OpenCorePkg/README.md \
	src/VirtualSMC/README.md \
	src/OcBinaryData/Resources \
	src/MacKernelSDK/README.md \
	src/CryptexFixup/README.md

# Set me to include the version number in the packaged filenames
RELEASE_VERSION ?= master

# SMBIOS used by the experimental Intel Xe-LP variant (MacBookPro16,2 or Macmini8,1)
XE_SMBIOS ?= MacBookPro16,2

# Either DEBUG or RELEASE
OPENCORE_MODE=RELEASE

OPENCORE_UDK_BUILD_DIR=src/OpenCorePkg/UDK/Build/OpenCorePkg/$(OPENCORE_MODE)_XCODE5/X64

.PHONY : help all package ci-dist dist dist-xe review check check-xe legacy-all legacy-dist clean very-clean

help :
	@echo "Maintained targets (official acidanthera binaries + real UEFI El Torito ISO):"
	@echo "  make review                         Compare pinned OpenCore against upstream latest"
	@echo "  make check                          Verify EFI/OC/config.plist against scripts/kvm-compat.json"
	@echo "  make check-xe                       Verify overlaid Xe configs (MacBookPro16,2 + Macmini8,1) against scripts/kvm-compat-xe.json"
	@echo "  make dist RELEASE_VERSION=v23       Package standard release via scripts/package-release.sh (alias: package, ci-dist)"
	@echo "  make dist-xe RELEASE_VERSION=v23    Package experimental Intel Xe-LP iGPU variant (override with XE_SMBIOS=Macmini8,1)"
	@echo ""
	@echo "Legacy macOS source-build targets (src/* submodules are frozen at v21 / OpenCore 0.9.9):"
	@echo "  make legacy-all                     Build EFI from frozen src/* submodules with Xcode"
	@echo "  make legacy-dist                    Build legacy GPT .dmg + .zip after running make check"

all : ci-dist

package : ci-dist

dist : ci-dist

# Assemble a release from official acidanthera binaries (used by GitHub Actions).
ci-dist :
	./scripts/package-release.sh --variant standard --version $(RELEASE_VERSION)

# Assemble the experimental Intel Xe-LP iGPU variant (b00t0x/WhateverXe + b00t0x/AMFIAnchor).
dist-xe :
	./scripts/package-release.sh --variant xe --xe-smbios $(XE_SMBIOS) --version $(RELEASE_VERSION)

# Mandatory before bumping OpenCore: show changelog + Sample.plist schema delta.
review :
	python3 scripts/review-upgrade.py --to latest

# Fail if QEMU/KVM-required config values drifted.
check :
	python3 scripts/check-kvm-compat.py EFI/OC/config.plist

# Verify the deterministic Xe overlay (and staged USB port maps) for both supported SMBIOS models without touching EFI/.
check-xe :
	@tmp=$$(mktemp -d "$${TMPDIR:-/tmp}/kvm-oc-xe.XXXXXX") && \
	trap 'rm -rf "$$tmp"' EXIT && \
	for model in MacBookPro16,2 Macmini8,1; do \
	  echo "=== Checking Xe overlay ($$model) ===" && \
	  stage="$$tmp/$$model" && \
	  mkdir -p "$$stage/EFI/OC/Kexts" && \
	  cp -a EFI/OC/config.plist "$$stage/EFI/OC/config.plist" && \
	  cp -a EFI/OC/Kexts/USBPorts.kext EFI/OC/Kexts/USBPorts-Tahoe.kext "$$stage/EFI/OC/Kexts/" && \
	  python3 scripts/apply_xe_overlay.py "$$stage/EFI/OC/config.plist" --smbios "$$model" --efi-root "$$stage/EFI" --in-place && \
	  python3 scripts/check-kvm-compat.py "$$stage/EFI/OC/config.plist" --contract scripts/kvm-compat-xe.json || exit 1; \
	done

# Legacy macOS-only source build from upstream v21 submodules (OpenCore 0.9.9).
# Produces a GPT disk image (.dmg), not a CD-ROM ISO. Prefer `make dist` / `make ci-dist`.
legacy-all : $(SUBMODULES) $(EFI_FILES)

legacy-dist : check $(SUBMODULES) OpenCore-$(RELEASE_VERSION).dmg.gz OpenCoreEFIFolder-$(RELEASE_VERSION).zip
	@echo "NOTE: legacy-dist built from frozen src/* submodules (OpenCore 0.9.9) as a GPT .dmg, not a CD-ROM ISO."
	@echo "      For OpenCore 1.0.8 + real UEFI El Torito ISO, run: make dist RELEASE_VERSION=$(RELEASE_VERSION)"

# Create legacy OpenCore GPT disk image (macOS only):

OpenCore-$(RELEASE_VERSION).dmg : Makefile $(EFI_FILES)
	rm -f $@
	hdiutil create -layout GPTSPUD -partitionType EFI -fs "FAT32" -megabytes 150 -volname EFI $@
	mkdir -p OpenCore-Image
	DEV_NAME=$$(hdiutil attach -nomount -plist $@ | xpath -e "/plist/dict/array/dict/key[text()='content-hint']/following-sibling::string[1][text()='EFI']/../key[text()='dev-entry']/following-sibling::string[1]/text()" 2> /dev/null) && \
		mount -tmsdos "$$DEV_NAME" OpenCore-Image
	find EFI -type f -name ".DS_Store" -delete
	cp -a EFI OpenCore-Image/
	hdiutil detach -force OpenCore-Image

OpenCoreEFIFolder-$(RELEASE_VERSION).zip : Makefile $(EFI_FILES)
	rm -f $@
	find EFI -type f -name ".DS_Store" -delete
	zip -X -r $@ EFI

%.gz : %
	gzip -f --keep $<

# AppleALC:

EFI/OC/Kexts/AppleALC.kext : src/AppleALC/build/Release/AppleALC.kext
	cp -a $< $@

src/AppleALC/build/Release/AppleALC.kext : src/AppleALC src/AppleALC/Lilu.kext src/AppleALC/MacKernelSDK
	cd src/AppleALC && xcodebuild -configuration $(OPENCORE_MODE)

# WhateverGreen:

EFI/OC/Kexts/WhateverGreen.kext : src/WhateverGreen/build/Release/WhateverGreen.kext
	cp -a $< $@

src/WhateverGreen/build/Release/WhateverGreen.kext : src/WhateverGreen src/WhateverGreen/Lilu.kext src/WhateverGreen/MacKernelSDK
	cd src/WhateverGreen && xcodebuild -configuration $(OPENCORE_MODE)

# VirtualSMC:

EFI/OC/Kexts/VirtualSMC.kext : src/VirtualSMC/build/Release/VirtualSMC.kext
	cp -a $< $@

src/VirtualSMC/build/Release/VirtualSMC.kext : src/VirtualSMC/Lilu.kext src/VirtualSMC/MacKernelSDK
	cd src/VirtualSMC && xcodebuild -configuration $(OPENCORE_MODE)
	touch $@

# BrcmPatchRAM:

src/BrcmPatchRAM/build/Products/Release/BlueToolFixup.kext \
src/BrcmPatchRAM/build/Products/Release/BrcmNonPatchRAM.kext \
src/BrcmPatchRAM/build/Products/Release/BrcmNonPatchRAM2.kext \
src/BrcmPatchRAM/build/Products/Release/BrcmPatchRAM2.kext \
src/BrcmPatchRAM/build/Products/Release/BrcmPatchRAM3.kext \
src/BrcmPatchRAM/build/Products/Release/BrcmFirmwareData.kext \
src/BrcmPatchRAM/build/Products/Release/BrcmBluetoothInjector.kext : src/BrcmPatchRAM/Lilu.kext src/BrcmPatchRAM/MacKernelSDK
	# Needs macOS 11 SDK rather than 12.0 to meet deployment target, e.g. from https://github.com/phracker/MacOSX-SDKs and:
	# export SDKROOT=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX11.3.sdk
	cd src/BrcmPatchRAM && xcodebuild -configuration $(OPENCORE_MODE)
	touch $@

EFI/OC/Kexts/BrcmNonPatchRAM.kext : src/BrcmPatchRAM/build/Products/Release/BrcmNonPatchRAM.kext
	cp -a $< $@

EFI/OC/Kexts/BrcmNonPatchRAM2.kext : src/BrcmPatchRAM/build/Products/Release/BrcmNonPatchRAM2.kext
	cp -a $< $@

EFI/OC/Kexts/BrcmPatchRAM2.kext : src/BrcmPatchRAM/build/Products/Release/BrcmPatchRAM2.kext
	cp -a $< $@

EFI/OC/Kexts/BrcmPatchRAM3.kext : src/BrcmPatchRAM/build/Products/Release/BrcmPatchRAM3.kext
	cp -a $< $@

EFI/OC/Kexts/BrcmBluetoothInjector.kext : src/BrcmPatchRAM/build/Products/Release/BrcmBluetoothInjector.kext
	cp -a $< $@
	
EFI/OC/Kexts/BlueToolFixup.kext : src/BrcmPatchRAM/build/Products/Release/BlueToolFixup.kext
	cp -a $< $@

EFI/OC/Kexts/BrcmFirmwareData.kext : src/BrcmPatchRAM/build/Products/Release/BrcmFirmwareData.kext
	cp -a $< $@

# CryptexFixup:

EFI/OC/Kexts/CryptexFixup.kext : src/CryptexFixup/build/Release/CryptexFixup.kext
	cp -a $< $@

src/CryptexFixup/build/Release/CryptexFixup.kext : src/CryptexFixup src/CryptexFixup/Lilu.kext src/CryptexFixup/MacKernelSDK
	cd src/CryptexFixup && xcodebuild -configuration $(OPENCORE_MODE)

# Lilu:

EFI/OC/Kexts/Lilu.kext : src/Lilu/build/Release/Lilu.kext
	cp -a $< $@

src/Lilu/build/Release/Lilu.kext src/Lilu/build/Debug/Lilu.kext : src/Lilu/MacKernelSDK 
	cd src/Lilu && xcodebuild -configuration Debug
	cd src/Lilu && xcodebuild -configuration Release

src/WhateverGreen/Lilu.kext \
src/AppleALC/Lilu.kext \
src/VirtualSMC/Lilu.kext \
src/BrcmPatchRAM/Lilu.kext \
src/CryptexFixup/Lilu.kext : src/Lilu/build/Debug/Lilu.kext
	ln -s ../Lilu/build/Debug/Lilu.kext $@

# MacKernelSDK:

src/Lilu/MacKernelSDK \
src/WhateverGreen/MacKernelSDK \
src/AppleALC/MacKernelSDK \
src/VirtualSMC/MacKernelSDK \
src/BrcmPatchRAM/MacKernelSDK \
src/CryptexFixup/MacKernelSDK : src/MacKernelSDK
	ln -s ../MacKernelSDK $@
	
# OpenCore:

EFI/OC/OpenCore.efi : $(OPENCORE_UDK_BUILD_DIR)/OpenCore.efi
	cp -a $< $@

EFI/OC/Drivers/OpenRuntime.efi EFI/OC/Drivers/OpenHfsPlus.efi EFI/OC/Drivers/OpenPartitionDxe.efi \
EFI/OC/Drivers/ResetNvramEntry.efi EFI/OC/Drivers/ToggleSipEntry.efi \
 : $(OPENCORE_UDK_BUILD_DIR)/OpenRuntime.efi $(OPENCORE_UDK_BUILD_DIR)/OpenHfsPlus.efi $(OPENCORE_UDK_BUILD_DIR)/OpenPartitionDxe.efi $(OPENCORE_UDK_BUILD_DIR)/ResetNvramEntry.efi $(OPENCORE_UDK_BUILD_DIR)/ToggleSipEntry.efi
	mkdir -p EFI/OC/Drivers
	cp -a $? EFI/OC/Drivers/

EFI/BOOT/BOOTx64.efi : $(OPENCORE_UDK_BUILD_DIR)/Bootstrap.efi
	mkdir -p EFI/BOOT
	cp -a $< $@

$(OPENCORE_UDK_BUILD_DIR)/OpenCore.efi $(OPENCORE_UDK_BUILD_DIR)/OpenRuntime.efi \
$(OPENCORE_UDK_BUILD_DIR)/Bootstrap.efi $(OPENCORE_UDK_BUILD_DIR)/Shell.efi \
$(OPENCORE_UDK_BUILD_DIR)/ResetSystem.efi $(OPENCORE_UDK_BUILD_DIR)/OpenCanopy.efi \
$(OPENCORE_UDK_BUILD_DIR)/OpenHfsPlus.efi $(OPENCORE_UDK_BUILD_DIR)/OpenPartitionDxe.efi \
 :
	cd src/OpenCorePkg && ARCHS=X64 ./build_oc.tool --skip-package $(OPENCORE_MODE)

# Tools

EFI/OC/Tools/Shell.efi : $(OPENCORE_UDK_BUILD_DIR)/Shell.efi
	mkdir -p EFI/OC/Tools
	cp -a $< $@

EFI/OC/Tools/ResetSystem.efi : $(OPENCORE_UDK_BUILD_DIR)/ResetSystem.efi
	mkdir -p EFI/OC/Tools
	cp -a $< $@

EFI/OC/Drivers/OpenCanopy.efi : $(OPENCORE_UDK_BUILD_DIR)/OpenCanopy.efi
	mkdir -p EFI/OC/Drivers
	cp -a $< $@

EFI/OC/Resources : src/OcBinaryData/Resources
	cp -a $< EFI/OC/

# Fetch submodules:

$(SUBMODULES) :
	git submodule update --init

EFI/BOOT/ EFI/OC/Drivers/ EFI/OC/Tools/ :
	mkdir $@

# Also check out the UDK and its dependencies from scratch again - useful when build errors occur in UDK
very-clean : clean
	rm -rf src/OpenCorePkg/UDK

clean :
	rm -rf OpenCore-Image/ src/Lilu/build src/WhateverGreen/build src/OpenCorePkg/UDK/Build src/BrcmPatchRAM/build \
		src/AppleALC/build src/CryptexFixup/build $(KEXTS) $(DRIVERS) $(TOOLS) $(MISC)
	rm -f OpenCore-${RELEASE_VERSION}.dmg* OpenCore-${RELEASE_VERSION}.iso* OpenCoreEFIFolder-${RELEASE_VERSION}.zip 