#!/usr/bin/env bash
# Assemble a KVM-Opencore release from official acidanthera binaries
# plus this repo's config.plist, ACPI, and custom kexts.
# The .iso is a real ISO 9660 + UEFI El Torito image for CD-ROM boot.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSIONS_FILE="${ROOT}/scripts/component-versions.env"
# shellcheck disable=SC1090
[[ -f "${VERSIONS_FILE}" ]] && source "${VERSIONS_FILE}"

RELEASE_VERSION="${RELEASE_VERSION:-}"
VARIANT="${VARIANT:-standard}"
XE_SMBIOS="${XE_SMBIOS:-MacBookPro16,2}"
OPENCORE_VERSION="${OPENCORE_VERSION:-1.0.8}"
LILU_VERSION="${LILU_VERSION:-latest}"
WHATEVERGREEN_VERSION="${WHATEVERGREEN_VERSION:-latest}"
VIRTUALSMC_VERSION="${VIRTUALSMC_VERSION:-latest}"
APPLEALC_VERSION="${APPLEALC_VERSION:-latest}"
BRCMPATCHRAM_VERSION="${BRCMPATCHRAM_VERSION:-latest}"
CRYPTEXFIXUP_VERSION="${CRYPTEXFIXUP_VERSION:-latest}"
RESTRICTEVENTS_VERSION="${RESTRICTEVENTS_VERSION:-latest}"
OCBINARYDATA_COMMIT="${OCBINARYDATA_COMMIT:-640e7e9240938f2529e725351e1e1150dc3569db}"
WHATEVERXE_VERSION="${WHATEVERXE_VERSION:-latest}"
AMFIANCHOR_VERSION="${AMFIANCHOR_VERSION:-latest}"
WHATEVERXE_GRAPHICS_VERSION="${WHATEVERXE_GRAPHICS_VERSION:-0.4.5}"
# AudioDxe.efi is not bundled and AudioSupport is false; omitting the ~7 MiB
# Resources/Audio files keeps the El Torito FAT16 ESP comfortably under 32 MiB.
INCLUDE_AUDIO_RESOURCES="${INCLUDE_AUDIO_RESOURCES:-false}"
WORK_DIR="${WORK_DIR:-${ROOT}/build}"
OUT_DIR="${OUT_DIR:-${ROOT}/dist}"
# Keep the El Torito EFI image below 32 MiB. Some OVMF versions treat a
# 32 MiB image's 16-bit sector count (0xffff/0) as an invalid boot image.
ELTORITO_MIN_MB="${ELTORITO_MIN_MB:-24}"
ELTORITO_MAX_MB="${ELTORITO_MAX_MB:-31}"
USE_LATEST="${USE_LATEST:-false}"
PINNED_OPENCORE="${OPENCORE_VERSION}"

usage() {
  cat <<'EOF'
Usage: package-release.sh [options]

  --version NAME          Release name used in filenames (e.g. v23)
  --variant NAME          Build variant: "standard" (default, WhateverGreen)
                          or "xe" (experimental Intel Xe-LP iGPU via WhateverXe)
  --xe-smbios MODEL       SMBIOS for --variant xe: "MacBookPro16,2" (default,
                          Big Sur through Tahoe) or "Macmini8,1" (desktop,
                          Big Sur through Sequoia 15.8)
  --opencore TAG          OpenCorePkg release tag or "latest"
  --use-latest            Resolve every component to its latest GitHub release
                          (still requires the KVM contract check to pass)
  --work-dir DIR          Scratch directory (default: ./build)
  --out-dir DIR           Output directory (default: ./dist)
  -h, --help              Show this help

Environment variables of the same names (RELEASE_VERSION, VARIANT,
OPENCORE_VERSION, LILU_VERSION, ...) also work. Component pins live in
scripts/component-versions.env.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) RELEASE_VERSION="$2"; shift 2 ;;
    --variant) VARIANT="$2"; shift 2 ;;
    --xe-smbios) XE_SMBIOS="$2"; shift 2 ;;
    --opencore) OPENCORE_VERSION="$2"; shift 2 ;;
    --use-latest) USE_LATEST=true; shift ;;
    --work-dir) WORK_DIR="$2"; shift 2 ;;
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "${VARIANT}" in
  standard|xe) ;;
  *) echo "unknown variant: ${VARIANT} (expected 'standard' or 'xe')" >&2; exit 2 ;;
esac

case "${XE_SMBIOS}" in
  MacBookPro16,2|Macmini8,1) ;;
  *) echo "unsupported --xe-smbios: ${XE_SMBIOS} (expected 'MacBookPro16,2' or 'Macmini8,1')" >&2; exit 2 ;;
esac

need() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "missing required command: $1" >&2
    exit 1
  }
}

need curl
need unzip
need zip
need python3
need git

DOWNLOADS="${WORK_DIR}/downloads"
STAGE="${WORK_DIR}/stage-${VARIANT}"
EFI="${STAGE}/EFI"

mkdir -p "${DOWNLOADS}" "${STAGE}" "${OUT_DIR}"
rm -rf "${EFI}"
mkdir -p "${EFI}"

github_headers_py() {
  cat <<'PY'
import os
def headers():
    h = {"User-Agent": "KVM-Opencore-packager", "Accept": "application/vnd.github+json"}
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        h["Authorization"] = f"Bearer {token}"
    return h
PY
}

latest_tag() {
  local repo="$1"
  python3 - "$repo" <<PY
$(github_headers_py)
import json, sys, urllib.request
repo = sys.argv[1]
url = f"https://api.github.com/repos/{repo}/releases/latest"
req = urllib.request.Request(url, headers=headers())
with urllib.request.urlopen(req) as resp:
    data = json.load(resp)
print(data["tag_name"])
PY
}

resolve_tag() {
  local repo="$1" requested="$2"
  if [[ "${USE_LATEST}" == "true" || "${requested}" == "latest" ]]; then
    latest_tag "${repo}"
  else
    printf '%s\n' "${requested}"
  fi
}

download_asset() {
  local repo="$1" tag="$2" pattern="$3" dest="$4"
  local api url
  api="https://api.github.com/repos/${repo}/releases/tags/${tag}"
  url="$(python3 - "$api" "$pattern" <<PY
$(github_headers_py)
import json, sys, urllib.request, fnmatch
api, pattern = sys.argv[1], sys.argv[2]
req = urllib.request.Request(api, headers=headers())
with urllib.request.urlopen(req) as resp:
    data = json.load(resp)
for asset in data.get("assets", []):
    name = asset["name"]
    if fnmatch.fnmatch(name, pattern):
        print(asset["browser_download_url"])
        break
else:
    raise SystemExit(f"no asset matching {pattern!r} in {api}")
PY
)"
  if [[ -s "${dest}" ]]; then
    echo "reusing ${dest}"
    return 0
  fi
  echo "downloading ${repo}@${tag} -> ${dest}"
  curl -fsSL --retry 3 --retry-delay 2 -o "${dest}" "${url}"
}

copy_kext() {
  local src="$1" name="$2"
  local dest="${EFI}/OC/Kexts/${name}"
  rm -rf "${dest}"
  mkdir -p "${EFI}/OC/Kexts"
  cp -a "${src}" "${dest}"
  find "${dest}" -name '.DS_Store' -delete
  # Drop debug symbols if a release zip shipped them next to the kext.
  rm -rf "${dest}.dSYM"
}

OPENCORE_VERSION="$(resolve_tag acidanthera/OpenCorePkg "${OPENCORE_VERSION}")"
LILU_VERSION="$(resolve_tag acidanthera/Lilu "${LILU_VERSION}")"
VIRTUALSMC_VERSION="$(resolve_tag acidanthera/VirtualSMC "${VIRTUALSMC_VERSION}")"
APPLEALC_VERSION="$(resolve_tag acidanthera/AppleALC "${APPLEALC_VERSION}")"
BRCMPATCHRAM_VERSION="$(resolve_tag acidanthera/BrcmPatchRAM "${BRCMPATCHRAM_VERSION}")"
CRYPTEXFIXUP_VERSION="$(resolve_tag acidanthera/CryptexFixup "${CRYPTEXFIXUP_VERSION}")"
RESTRICTEVENTS_VERSION="$(resolve_tag acidanthera/RestrictEvents "${RESTRICTEVENTS_VERSION}")"
if [[ "${VARIANT}" == "xe" ]]; then
  WHATEVERXE_VERSION="$(resolve_tag b00t0x/WhateverXe "${WHATEVERXE_VERSION}")"
  AMFIANCHOR_VERSION="$(resolve_tag b00t0x/AMFIAnchor "${AMFIANCHOR_VERSION}")"
  WHATEVERXE_GRAPHICS_VERSION="$(resolve_tag b00t0x/WhateverXe-Graphics "${WHATEVERXE_GRAPHICS_VERSION}")"
  WHATEVERXE_GRAPHICS_VERSION="${WHATEVERXE_GRAPHICS_VERSION#v}"
else
  WHATEVERGREEN_VERSION="$(resolve_tag acidanthera/WhateverGreen "${WHATEVERGREEN_VERSION}")"
fi

if [[ -z "${RELEASE_VERSION}" ]]; then
  RELEASE_VERSION="oc-${OPENCORE_VERSION}"
fi

echo "=== packaging ${RELEASE_VERSION} (variant: ${VARIANT}) ==="
echo "OpenCore       ${OPENCORE_VERSION}"
echo "Lilu           ${LILU_VERSION}"
if [[ "${VARIANT}" == "xe" ]]; then
  echo "WhateverXe     ${WHATEVERXE_VERSION}"
  echo "AMFIAnchor     ${AMFIANCHOR_VERSION}"
  echo "WhateverXe-Gfx ${WHATEVERXE_GRAPHICS_VERSION}"
  echo "Xe SMBIOS      ${XE_SMBIOS}"
else
  echo "WhateverGreen  ${WHATEVERGREEN_VERSION}"
fi
echo "VirtualSMC     ${VIRTUALSMC_VERSION}"
echo "AppleALC       ${APPLEALC_VERSION}"
echo "BrcmPatchRAM   ${BRCMPATCHRAM_VERSION}"
echo "CryptexFixup   ${CRYPTEXFIXUP_VERSION}"
echo "RestrictEvents ${RESTRICTEVENTS_VERSION}"

OC_ZIP="${DOWNLOADS}/OpenCore-${OPENCORE_VERSION}-RELEASE.zip"
download_asset acidanthera/OpenCorePkg "${OPENCORE_VERSION}" "OpenCore-*-RELEASE.zip" "${OC_ZIP}"
download_asset acidanthera/Lilu "${LILU_VERSION}" "Lilu-*-RELEASE.zip" "${DOWNLOADS}/Lilu-${LILU_VERSION}-RELEASE.zip"
download_asset acidanthera/VirtualSMC "${VIRTUALSMC_VERSION}" "VirtualSMC-*-RELEASE.zip" "${DOWNLOADS}/VirtualSMC-${VIRTUALSMC_VERSION}-RELEASE.zip"
download_asset acidanthera/AppleALC "${APPLEALC_VERSION}" "AppleALC-*-RELEASE.zip" "${DOWNLOADS}/AppleALC-${APPLEALC_VERSION}-RELEASE.zip"
download_asset acidanthera/BrcmPatchRAM "${BRCMPATCHRAM_VERSION}" "BrcmPatchRAM-*-RELEASE.zip" "${DOWNLOADS}/BrcmPatchRAM-${BRCMPATCHRAM_VERSION}-RELEASE.zip"
download_asset acidanthera/CryptexFixup "${CRYPTEXFIXUP_VERSION}" "CryptexFixup-*-RELEASE.zip" "${DOWNLOADS}/CryptexFixup-${CRYPTEXFIXUP_VERSION}-RELEASE.zip"
download_asset acidanthera/RestrictEvents "${RESTRICTEVENTS_VERSION}" "RestrictEvents-*-RELEASE.zip" "${DOWNLOADS}/RestrictEvents-${RESTRICTEVENTS_VERSION}-RELEASE.zip"

if [[ "${VARIANT}" == "xe" ]]; then
  download_asset b00t0x/WhateverXe "${WHATEVERXE_VERSION}" "WhateverXe-*-RELEASE.zip" "${DOWNLOADS}/WhateverXe-${WHATEVERXE_VERSION}-RELEASE.zip"
  download_asset b00t0x/AMFIAnchor "${AMFIANCHOR_VERSION}" "AMFIAnchor-*-Release.zip" "${DOWNLOADS}/AMFIAnchor-${AMFIANCHOR_VERSION}-Release.zip"
  INJECTOR_PLIST="${DOWNLOADS}/AMFIAnchorInjector-${AMFIANCHOR_VERSION}-Info.plist"
  if [[ ! -s "${INJECTOR_PLIST}" ]]; then
    echo "downloading b00t0x/AMFIAnchor@${AMFIANCHOR_VERSION} AMFIAnchorInjector.kext Info.plist"
    curl -fsSL --retry 3 --retry-delay 2 \
      -o "${INJECTOR_PLIST}" \
      "https://raw.githubusercontent.com/b00t0x/AMFIAnchor/${AMFIANCHOR_VERSION}/Injectors/AMFIAnchorInjector.kext/Contents/Info.plist"
  else
    echo "reusing ${INJECTOR_PLIST}"
  fi
  python3 - "${INJECTOR_PLIST}" <<'PY'
import plistlib, sys
from pathlib import Path
data = plistlib.loads(Path(sys.argv[1]).read_bytes())
if data.get("CFBundleIdentifier") != "org.b00t0x.AMFIAnchorInjector":
    raise SystemExit("unexpected AMFIAnchorInjector Info.plist bundle identifier")
PY
else
  download_asset acidanthera/WhateverGreen "${WHATEVERGREEN_VERSION}" "WhateverGreen-*-RELEASE.zip" "${DOWNLOADS}/WhateverGreen-${WHATEVERGREEN_VERSION}-RELEASE.zip"
fi

OC_EXTRACT="${WORK_DIR}/opencore"
rm -rf "${OC_EXTRACT}"
mkdir -p "${OC_EXTRACT}"
unzip -q -o "${OC_ZIP}" -d "${OC_EXTRACT}"

# Start from this repo's EFI (config, ACPI, custom kexts), then overlay binaries.
cp -a "${ROOT}/EFI" "${STAGE}/"
find "${EFI}" -name '.DS_Store' -delete

mkdir -p "${EFI}/BOOT" "${EFI}/OC/Drivers" "${EFI}/OC/Tools" "${EFI}/OC/Kexts"
cp -a "${OC_EXTRACT}/X64/EFI/BOOT/BOOTx64.efi" "${EFI}/BOOT/BOOTx64.efi"
cp -a "${OC_EXTRACT}/X64/EFI/OC/OpenCore.efi" "${EFI}/OC/OpenCore.efi"
for driver in OpenRuntime.efi OpenHfsPlus.efi OpenCanopy.efi OpenPartitionDxe.efi ResetNvramEntry.efi ToggleSipEntry.efi; do
  cp -a "${OC_EXTRACT}/X64/EFI/OC/Drivers/${driver}" "${EFI}/OC/Drivers/${driver}"
done
cp -a "${OC_EXTRACT}/X64/EFI/OC/Tools/OpenShell.efi" "${EFI}/OC/Tools/Shell.efi"
cp -a "${OC_EXTRACT}/X64/EFI/OC/Tools/ResetSystem.efi" "${EFI}/OC/Tools/ResetSystem.efi"

extract_zip() {
  local zip="$1" dest="$2"
  rm -rf "${dest}"
  mkdir -p "${dest}"
  unzip -q -o "${zip}" -d "${dest}"
}

KEXTS_TMP="${WORK_DIR}/kexts-${VARIANT}"
extract_zip "${DOWNLOADS}/Lilu-${LILU_VERSION}-RELEASE.zip" "${KEXTS_TMP}/Lilu"
extract_zip "${DOWNLOADS}/VirtualSMC-${VIRTUALSMC_VERSION}-RELEASE.zip" "${KEXTS_TMP}/VirtualSMC"
extract_zip "${DOWNLOADS}/AppleALC-${APPLEALC_VERSION}-RELEASE.zip" "${KEXTS_TMP}/AppleALC"
extract_zip "${DOWNLOADS}/BrcmPatchRAM-${BRCMPATCHRAM_VERSION}-RELEASE.zip" "${KEXTS_TMP}/BrcmPatchRAM"
extract_zip "${DOWNLOADS}/CryptexFixup-${CRYPTEXFIXUP_VERSION}-RELEASE.zip" "${KEXTS_TMP}/CryptexFixup"
extract_zip "${DOWNLOADS}/RestrictEvents-${RESTRICTEVENTS_VERSION}-RELEASE.zip" "${KEXTS_TMP}/RestrictEvents"

copy_kext "${KEXTS_TMP}/Lilu/Lilu.kext" Lilu.kext
copy_kext "${KEXTS_TMP}/AppleALC/AppleALC.kext" AppleALC.kext
copy_kext "${KEXTS_TMP}/CryptexFixup/CryptexFixup.kext" CryptexFixup.kext
copy_kext "${KEXTS_TMP}/RestrictEvents/RestrictEvents.kext" RestrictEvents.kext

if [[ "${VARIANT}" == "xe" ]]; then
  rm -rf "${EFI}/OC/Kexts/WhateverGreen.kext"
  extract_zip "${DOWNLOADS}/WhateverXe-${WHATEVERXE_VERSION}-RELEASE.zip" "${KEXTS_TMP}/WhateverXe"
  extract_zip "${DOWNLOADS}/AMFIAnchor-${AMFIANCHOR_VERSION}-Release.zip" "${KEXTS_TMP}/AMFIAnchor"
  copy_kext "${KEXTS_TMP}/WhateverXe/WhateverXe.kext" WhateverXe.kext
  AMFI_KEXT="$(find "${KEXTS_TMP}/AMFIAnchor" -maxdepth 2 -type d -name 'AMFIAnchor.kext' | head -n 1)"
  [[ -n "${AMFI_KEXT}" ]] || { echo "AMFIAnchor.kext not found in release zip" >&2; exit 1; }
  copy_kext "${AMFI_KEXT}" AMFIAnchor.kext
  rm -rf "${EFI}/OC/Kexts/AMFIAnchorInjector.kext"
  mkdir -p "${EFI}/OC/Kexts/AMFIAnchorInjector.kext/Contents"
  cp -a "${INJECTOR_PLIST}" "${EFI}/OC/Kexts/AMFIAnchorInjector.kext/Contents/Info.plist"
else
  rm -rf \
    "${EFI}/OC/Kexts/WhateverXe.kext" \
    "${EFI}/OC/Kexts/AMFIAnchor.kext" \
    "${EFI}/OC/Kexts/AMFIAnchorInjector.kext"
  extract_zip "${DOWNLOADS}/WhateverGreen-${WHATEVERGREEN_VERSION}-RELEASE.zip" "${KEXTS_TMP}/WhateverGreen"
  copy_kext "${KEXTS_TMP}/WhateverGreen/WhateverGreen.kext" WhateverGreen.kext
fi

if [[ -d "${KEXTS_TMP}/VirtualSMC/Kexts/VirtualSMC.kext" ]]; then
  copy_kext "${KEXTS_TMP}/VirtualSMC/Kexts/VirtualSMC.kext" VirtualSMC.kext
else
  copy_kext "${KEXTS_TMP}/VirtualSMC/VirtualSMC.kext" VirtualSMC.kext
fi

for kext in BrcmNonPatchRAM2.kext BrcmPatchRAM2.kext BrcmPatchRAM3.kext BrcmBluetoothInjector.kext BlueToolFixup.kext BrcmFirmwareData.kext; do
  copy_kext "${KEXTS_TMP}/BrcmPatchRAM/${kext}" "${kext}"
done

OCBD_DIR="${WORK_DIR}/OcBinaryData"
if [[ ! -d "${OCBD_DIR}/.git" ]]; then
  rm -rf "${OCBD_DIR}"
  git init -q "${OCBD_DIR}"
  git -C "${OCBD_DIR}" remote add origin https://github.com/acidanthera/OcBinaryData.git
fi
if [[ "${USE_LATEST}" == "true" || "${OCBINARYDATA_COMMIT}" == "latest" ]]; then
  OCBD_REF="master"
else
  OCBD_REF="${OCBINARYDATA_COMMIT}"
fi
ocbd_fetched=false
for attempt in 1 2 3; do
  if git -C "${OCBD_DIR}" fetch --depth 1 origin "${OCBD_REF}"; then
    ocbd_fetched=true
    break
  fi
  if (( attempt < 3 )); then
    echo "OcBinaryData fetch attempt ${attempt}/3 failed; retrying..." >&2
    sleep $(( attempt * 2 ))
  fi
done
if [[ "${ocbd_fetched}" != "true" ]]; then
  echo "failed to fetch OcBinaryData (${OCBD_REF}) after 3 attempts" >&2
  exit 1
fi
git -C "${OCBD_DIR}" checkout --force -q FETCH_HEAD
OCBINARYDATA_RESOLVED="$(git -C "${OCBD_DIR}" rev-parse --short=12 HEAD)"
echo "OcBinaryData   ${OCBINARYDATA_RESOLVED}"

cp -a "${OCBD_DIR}/Drivers/apfs_aligned.efi" "${EFI}/OC/Drivers/apfs_aligned.efi"

rm -rf "${EFI}/OC/Resources"
mkdir -p "${EFI}/OC/Resources/Audio"
for subdir in Font Image Label; do
  cp -a "${OCBD_DIR}/Resources/${subdir}" "${EFI}/OC/Resources/${subdir}"
done
if [[ "${INCLUDE_AUDIO_RESOURCES}" == "true" ]]; then
  cp -a "${OCBD_DIR}/Resources/Audio/." "${EFI}/OC/Resources/Audio/"
fi
find "${EFI}/OC/Resources" -name '.DS_Store' -delete

if [[ "${VARIANT}" == "xe" ]]; then
  echo "=== applying WhateverXe config overlay (${XE_SMBIOS}) ==="
  python3 "${ROOT}/scripts/apply_xe_overlay.py" "${EFI}/OC/config.plist" --smbios "${XE_SMBIOS}" --efi-root "${EFI}" --in-place
fi

python3 "${ROOT}/scripts/ensure_oc_config.py" \
  "${EFI}/OC/config.plist" \
  --sample "${OC_EXTRACT}/Docs/Sample.plist" \
  --in-place

if command -v plutil >/dev/null 2>&1; then
  plutil -convert xml1 "${EFI}/OC/config.plist"
fi

OCVALIDATE=""
case "$(uname -s)" in
  Linux) OCVALIDATE="${OC_EXTRACT}/Utilities/ocvalidate/ocvalidate.linux" ;;
  Darwin) OCVALIDATE="${OC_EXTRACT}/Utilities/ocvalidate/ocvalidate" ;;
esac
if [[ -n "${OCVALIDATE}" && -f "${OCVALIDATE}" ]]; then
  chmod +x "${OCVALIDATE}"
  echo "=== ocvalidate (${VARIANT}) ==="
  "${OCVALIDATE}" "${EFI}/OC/config.plist"
fi

CONTRACT="${ROOT}/scripts/kvm-compat.json"
if [[ "${VARIANT}" == "xe" ]]; then
  CONTRACT="${ROOT}/scripts/kvm-compat-xe.json"
fi

echo "=== KVM compatibility contract (${VARIANT}) ==="
python3 "${ROOT}/scripts/check-kvm-compat.py" "${EFI}/OC/config.plist" --contract "${CONTRACT}" --efi-root "${EFI}"

if [[ "${VARIANT}" == "standard" || ! -f "${OUT_DIR}/upgrade-review.md" ]]; then
  echo "=== upgrade review ${PINNED_OPENCORE} -> ${OPENCORE_VERSION} ==="
  python3 "${ROOT}/scripts/review-upgrade.py" \
    --from "${PINNED_OPENCORE}" \
    --to "${OPENCORE_VERSION}" \
    --config "${ROOT}/EFI/OC/config.plist" \
    --sample "${OC_EXTRACT}/Docs/Sample.plist" \
    --changelog "${OC_EXTRACT}/Docs/Changelog.md" \
    --output "${OUT_DIR}/upgrade-review.md"
fi

required=(
  "${EFI}/BOOT/BOOTx64.efi"
  "${EFI}/OC/OpenCore.efi"
  "${EFI}/OC/config.plist"
  "${EFI}/OC/Drivers/OpenRuntime.efi"
  "${EFI}/OC/Drivers/OpenHfsPlus.efi"
  "${EFI}/OC/Drivers/OpenCanopy.efi"
  "${EFI}/OC/Drivers/OpenPartitionDxe.efi"
  "${EFI}/OC/Drivers/ResetNvramEntry.efi"
  "${EFI}/OC/Drivers/apfs_aligned.efi"
  "${EFI}/OC/Tools/Shell.efi"
  "${EFI}/OC/Kexts/Lilu.kext/Contents/MacOS/Lilu"
  "${EFI}/OC/Kexts/RestrictEvents.kext/Contents/MacOS/RestrictEvents"
  "${EFI}/OC/Kexts/AppleALC.kext/Contents/MacOS/AppleALC"
  "${EFI}/OC/Kexts/VirtualSMC.kext/Contents/MacOS/VirtualSMC"
  "${EFI}/OC/Kexts/CryptexFixup.kext/Contents/MacOS/CryptexFixup"
  "${EFI}/OC/Kexts/BlueToolFixup.kext/Contents/MacOS/BlueToolFixup"
  "${EFI}/OC/Kexts/USBPorts.kext/Contents/Info.plist"
  "${EFI}/OC/Kexts/USBPorts-Tahoe.kext/Contents/Info.plist"
  "${EFI}/OC/Kexts/AGPMInjector.kext/Contents/Info.plist"
  "${EFI}/OC/ACPI/SSDT-EC.aml"
  "${EFI}/OC/Resources/Image"
)
if [[ "${VARIANT}" == "xe" ]]; then
  required+=(
    "${EFI}/OC/Kexts/AMFIAnchor.kext/Contents/MacOS/AMFIAnchor"
    "${EFI}/OC/Kexts/AMFIAnchorInjector.kext/Contents/Info.plist"
    "${EFI}/OC/Kexts/WhateverXe.kext/Contents/MacOS/WhateverXe"
  )
else
  required+=(
    "${EFI}/OC/Kexts/WhateverGreen.kext/Contents/MacOS/WhateverGreen"
  )
fi
for path in "${required[@]}"; do
  [[ -e "${path}" ]] || { echo "missing required file: ${path}" >&2; exit 1; }
done

VARIANT_SUFFIX=""
if [[ "${VARIANT}" == "xe" ]]; then
  VARIANT_SUFFIX="-xe"
fi
ARTIFACT_ID="${RELEASE_VERSION}${VARIANT_SUFFIX}"

ISO="${OUT_DIR}/OpenCore-${ARTIFACT_ID}.iso"
ZIP="${OUT_DIR}/OpenCoreEFIFolder-${ARTIFACT_ID}.zip"
NOTES="${OUT_DIR}/release-notes${VARIANT_SUFFIX}.md"
SUMS="${OUT_DIR}/SHA256SUMS${VARIANT_SUFFIX}"
PDF="${OUT_DIR}/Configuration.pdf"

rm -f "${ISO}" "${ISO}.gz" "${ZIP}" "${NOTES}" "${SUMS}" "${OUT_DIR}/versions.txt"
if [[ "${VARIANT}" == "standard" || ! -f "${PDF}" ]]; then
  cp -a "${OC_EXTRACT}/Docs/Configuration.pdf" "${PDF}"
fi

(
  cd "${STAGE}"
  zip -q -X -r "${ZIP}" EFI
)

create_fat_esp() {
  local fat="$1"
  local mb="$2"
  local mkfs=""
  local candidate
  for candidate in mkfs.vfat mkfs.fat \
      /opt/homebrew/sbin/mkfs.vfat /opt/homebrew/sbin/mkfs.fat \
      /usr/local/sbin/mkfs.vfat /usr/local/sbin/mkfs.fat \
      /usr/sbin/mkfs.vfat /usr/sbin/mkfs.fat; do
    if [[ "${candidate}" == /* ]]; then
      if [[ -x "${candidate}" ]]; then
        mkfs="${candidate}"
        break
      fi
    else
      mkfs="$(command -v "${candidate}" || true)"
      if [[ -n "${mkfs}" ]]; then
        break
      fi
    fi
  done
  [[ -n "${mkfs}" ]] || {
    echo "missing required command: mkfs.vfat or mkfs.fat" >&2
    exit 1
  }
  need mcopy
  rm -f "${fat}"
  truncate -s "${mb}M" "${fat}"
  # FAT16 matches the small ESP used by LongQT-sea/OpenCore-ISO and avoids the
  # El Torito 16-bit sector-count boundary that breaks some OVMF builds.
  "${mkfs}" -F 16 -n OPENCORE "${fat}" >/dev/null
  export MTOOLS_SKIP_CHECK=1
  mcopy -i "${fat}" -s "${EFI}" ::
}

# Real ISO 9660 + El Torito UEFI so QEMU/Proxmox can attach it as a CD-ROM.
create_uefi_iso() {
  local iso="$1"
  need xorriso
  local fat="${WORK_DIR}/efiboot-${VARIANT}.img"
  local root="${WORK_DIR}/iso-root-${VARIANT}"
  local efi_kb mb
  efi_kb="$(du -sk "${EFI}" | awk '{print $1}')"
  # Leave filesystem/headroom space, but stay below 32 MiB so xorriso writes
  # a non-zero El Torito sector count that older OVMF versions accept.
  mb=$(( (efi_kb + 8192 + 1023) / 1024 ))
  if (( mb < ELTORITO_MIN_MB )); then mb="${ELTORITO_MIN_MB}"; fi
  if (( mb > ELTORITO_MAX_MB )); then
    echo "EFI tree is too large for a compatible El Torito ESP: ${efi_kb} KiB" >&2
    echo "Reduce EFI resources or raise the format design limit deliberately; do not use a 32 MiB image." >&2
    exit 1
  fi

  echo "building UEFI El Torito ISO (${mb} MiB FAT16 ESP; EFI ${efi_kb} KiB, limit ${ELTORITO_MAX_MB} MiB)"
  create_fat_esp "${fat}" "${mb}"
  rm -rf "${root}"
  mkdir -p "${root}/EFI/BOOT"
  cp -a "${STAGE}/EFI" "${root}/"
  cp -a "${fat}" "${root}/EFI/BOOT/efiboot.img"

  rm -f "${iso}"
  xorriso -as mkisofs \
    -quiet \
    -iso-level 3 \
    -full-iso9660-filenames \
    -joliet \
    -joliet-long \
    -rational-rock \
    -volid "OPENCORE" \
    -eltorito-alt-boot \
    -e EFI/BOOT/efiboot.img \
    -no-emul-boot \
    -isohybrid-gpt-basdat \
    -output "${iso}" \
    "${root}"

  python3 - "${iso}" <<'PY'
import pathlib
import struct
import sys

path = pathlib.Path(sys.argv[1])
data = path.read_bytes()
block = 2048
if len(data) < 19 * block or data[16 * block + 1:16 * block + 6] != b"CD001":
    raise SystemExit("output is not an ISO 9660 image")
boot_record = data[17 * block:(18 * block)]
if boot_record[1:6] != b"CD001" or boot_record[7:39].startswith(b"EL TORITO") is False:
    raise SystemExit("ISO has no El Torito boot record")
catalog_lba = struct.unpack_from("<I", boot_record, 71)[0]
catalog = data[catalog_lba * block:(catalog_lba + 1) * block]
if catalog[30:32] != b"\x55\xaa" or catalog[1] != 0xEF:
    raise SystemExit("El Torito catalog is not a UEFI catalog")
initial = catalog[32:64]
sector_count = struct.unpack_from("<H", initial, 6)[0]
boot_lba = struct.unpack_from("<I", initial, 8)[0]
if initial[0] != 0x88 or initial[1] != 0 or sector_count == 0 or boot_lba == 0:
    raise SystemExit(
        f"incompatible UEFI El Torito entry: indicator={initial[0]:#x}, "
        f"media={initial[1]:#x}, sectors={sector_count}, lba={boot_lba}"
    )
print(f"verified UEFI El Torito boot image: LBA {boot_lba}, {sector_count} sectors")
PY
}

create_uefi_iso "${ISO}"

gzip -f --keep "${ISO}"

if [[ "${VARIANT}" == "xe" ]]; then
  {
    echo "## Experimental Intel Xe-LP iGPU Variant (\`${ARTIFACT_ID}\`)"
    echo
    echo "Separate experimental OpenCore image for **VFIO Intel Xe-LP iGPU passthrough** (e.g. 12th/13th/14th-gen UHD 730 / UHD 770) using [b00t0x/WhateverXe](https://github.com/b00t0x/WhateverXe) and [b00t0x/AMFIAnchor](https://github.com/b00t0x/AMFIAnchor)."
    echo
    echo "**Strict boundary:** Do **NOT** use this \`-xe\` image for AMD dGPUs (RX 580 / RX 6600 XT, etc.) or VMs without an Intel Xe-LP iGPU — \`WhateverGreen.kext\` is intentionally omitted and disabled because it conflicts with \`WhateverXe.kext\`. Use the standard \`OpenCore-${RELEASE_VERSION}.iso\` for all other setups."
    echo
    echo "| Component | Version |"
    echo "| --- | --- |"
    echo "| OpenCorePkg | ${OPENCORE_VERSION} |"
    echo "| Lilu | ${LILU_VERSION} |"
    echo "| WhateverXe | ${WHATEVERXE_VERSION} |"
    echo "| AMFIAnchor (+ AMFIAnchorInjector) | ${AMFIANCHOR_VERSION} |"
    echo "| Companion guest pkg (install inside macOS) | [b00t0x/WhateverXe-Graphics ${WHATEVERXE_GRAPHICS_VERSION}](https://github.com/b00t0x/WhateverXe-Graphics/releases) |"
    echo "| VirtualSMC (disabled) | ${VIRTUALSMC_VERSION} |"
    echo "| AppleALC | ${APPLEALC_VERSION} |"
    echo "| BrcmPatchRAM | ${BRCMPATCHRAM_VERSION} |"
    echo "| CryptexFixup | ${CRYPTEXFIXUP_VERSION} |"
    echo "| RestrictEvents | ${RESTRICTEVENTS_VERSION} |"
    echo "| OcBinaryData | \`${OCBINARYDATA_RESOLVED}\` |"
    echo
    echo "### Experimental Xe Assets"
    echo
    echo "- \`OpenCore-${ARTIFACT_ID}.iso\` — real ISO 9660 + UEFI El Torito CD-ROM image (\`${XE_SMBIOS}\`, \`csr-active-config=0x803\`, \`-allow3d -disablegfxfirmware\`, validated by \`scripts/kvm-compat-xe.json\`)."
    echo "- \`OpenCore-${ARTIFACT_ID}.iso.gz\` — the same ISO, gzipped."
    echo "- \`OpenCoreEFIFolder-${ARTIFACT_ID}.zip\` — raw \`EFI/\` folder."
    echo
    echo "### Required post-boot & host steps (not in this ISO)"
    echo
    echo "- Host/QEMU/Proxmox: full VFIO iGPU PF passthrough on root bus \`pcie.0\` (\`addr=0x2\`) with \`x-igd-opregion=on\`, 96 MiB DVMT (\`x-igd-gms=3\` if host BIOS cannot set 96 MiB), and Gen12 GOP ROM. Intel SR-IOV VFs are unsupported. See \`docs/whateverxe.md\` / \`docs/whateverxe.en.md\`."
    echo "- Guest macOS: boot a supported macOS build and install the matching \`WhateverXe-Graphics-${WHATEVERXE_GRAPHICS_VERSION}.pkg\` inside macOS, then reboot."
    echo "- SMBIOS note: \`MacBookPro16,2\` (default) is iGPU-only and covers Big Sur through macOS 26 Tahoe; rebuild with \`--xe-smbios Macmini8,1\` for a desktop iGPU-only SMBIOS on Big Sur through Sequoia 15.8. Avoid \`iMac20,1\`/\`iMacPro1,1\` on ADL-S/RPL-S (AGDP fails to attach to \`IntelFBClientControl\`)."
    echo "- Regenerate unique \`${XE_SMBIOS}\` SMBIOS fields (\`MLB\`, \`SystemSerialNumber\`, \`SystemUUID\`, \`ROM\`) in a private copy before signing into Apple services."
    echo
    echo "Rebuild locally with \`./scripts/package-release.sh --variant xe --xe-smbios ${XE_SMBIOS} --version ${RELEASE_VERSION} --opencore ${OPENCORE_VERSION}\`."
  } > "${NOTES}"

  (
    cd "${OUT_DIR}"
    if command -v sha256sum >/dev/null 2>&1; then
      sha256sum "OpenCore-${ARTIFACT_ID}.iso" "OpenCore-${ARTIFACT_ID}.iso.gz" "OpenCoreEFIFolder-${ARTIFACT_ID}.zip" > "${SUMS}"
    else
      shasum -a 256 "OpenCore-${ARTIFACT_ID}.iso" "OpenCore-${ARTIFACT_ID}.iso.gz" "OpenCoreEFIFolder-${ARTIFACT_ID}.zip" > "${SUMS}"
    fi
  )
else
  {
    echo "# ${RELEASE_VERSION} — OpenCore ${OPENCORE_VERSION} for QEMU/KVM"
    echo
    echo "Assembled from official acidanthera RELEASE builds, plus this repository's"
    echo "QEMU/KVM \`config.plist\`, ACPI tables, and custom kexts."
    echo
    echo "| Component | Version |"
    echo "| --- | --- |"
    echo "| OpenCorePkg | ${OPENCORE_VERSION} |"
    echo "| Lilu | ${LILU_VERSION} |"
    echo "| WhateverGreen | ${WHATEVERGREEN_VERSION} |"
    echo "| VirtualSMC (disabled) | ${VIRTUALSMC_VERSION} |"
    echo "| AppleALC | ${APPLEALC_VERSION} |"
    echo "| BrcmPatchRAM | ${BRCMPATCHRAM_VERSION} |"
    echo "| CryptexFixup | ${CRYPTEXFIXUP_VERSION} |"
    echo "| RestrictEvents | ${RESTRICTEVENTS_VERSION} |"
    echo "| OcBinaryData | \`${OCBINARYDATA_RESOLVED}\` |"
    echo
    echo "## Assets"
    echo
    echo "- \`OpenCore-${RELEASE_VERSION}.iso\` — real ISO 9660 + UEFI El Torito image. Upload it to the ISO store and attach it as a CD-ROM. Do not convert it to a hard disk."
    echo "- \`OpenCore-${RELEASE_VERSION}.iso.gz\` — the same ISO, gzipped."
    echo "- \`OpenCoreEFIFolder-${RELEASE_VERSION}.zip\` — raw \`EFI/\` folder."
    echo "- \`Configuration.pdf\` — OpenCore ${OPENCORE_VERSION} manual."
    echo "- \`upgrade-review.md\` — changelog between the previously pinned OpenCore and this build. Read it before replacing a working VM disk."
    echo "- \`SHA256SUMS\` — SHA-256 checksums for all release assets."
    echo
    echo "This image keeps the QEMU/KVM contract in \`scripts/kvm-compat.json\`. Do not copy Sample.plist over \`EFI/OC/config.plist\`."
    echo
    echo "Notes:"
    echo "- Regenerate \`PlatformInfo -> Generic\` (\`MLB\`, \`SystemSerialNumber\`, \`SystemUUID\`, \`ROM\`) in a private copy before signing into Apple ID / iCloud / iMessage."
    echo "- Default SMBIOS is now \`MacPro7,1\` (with \`RestrictEvents.kext\`), supporting macOS 10.15.1 Catalina through **macOS 26 Tahoe** (the final x86_64 macOS release; macOS 27 Golden Gate is Apple Silicon-only)."
    echo "- macOS 26 Tahoe removed \`AppleHDA\`: \`AppleALC.kext\` remains enabled for Catalina–Sequoia; on Tahoe use HDMI/DP audio, USB audio, or QEMU \`virtio-sound\`."
    echo "- macOS 26 Tahoe FileVault 2: \`apfs_aligned.efi\` is bundled (disabled by default with \`HideVerbose=true\`); to unlock FileVault 2 volumes on Tahoe, enable \`apfs_aligned.efi\` and set \`UEFI -> APFS -> EnableJumpstart\` to \`false\`."
    echo "- If switching from another OpenCore ISO, Reset NVRAM (or clear \`efidisk0\`) so stale \`Boot####\` entries do not hide volumes."
    echo
    echo "Rebuild locally with \`./scripts/package-release.sh --version ${RELEASE_VERSION} --opencore ${OPENCORE_VERSION}\`."
  } > "${NOTES}"

  (
    cd "${OUT_DIR}"
    if command -v sha256sum >/dev/null 2>&1; then
      sha256sum "OpenCore-${RELEASE_VERSION}.iso" "OpenCore-${RELEASE_VERSION}.iso.gz" "OpenCoreEFIFolder-${RELEASE_VERSION}.zip" Configuration.pdf upgrade-review.md > "${SUMS}"
    else
      shasum -a 256 "OpenCore-${RELEASE_VERSION}.iso" "OpenCore-${RELEASE_VERSION}.iso.gz" "OpenCoreEFIFolder-${RELEASE_VERSION}.zip" Configuration.pdf upgrade-review.md > "${SUMS}"
    fi
  )
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "release_version=${RELEASE_VERSION}"
    echo "opencore_version=${OPENCORE_VERSION}"
    echo "variant=${VARIANT}"
  } >> "${GITHUB_OUTPUT}"
fi

echo "=== outputs (${VARIANT}) ==="
ls -lh "${ISO}" "${ISO}.gz" "${ZIP}" "${NOTES}" "${SUMS}"
echo "done ${ARTIFACT_ID}"
