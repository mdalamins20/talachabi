#!/usr/bin/env bash
# Talachabi Reproducible Android Release Build Script (Phase 7)
# Produces split-per-ABI obfuscated APKs, enforces < 25 MB size budget,
# and outputs SHA-256 checksums for independent verification.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${ROOT_DIR}/apps/mobile"
OUT_DIR="${ROOT_DIR}/build/reproducible"
SYMBOLS_DIR="${OUT_DIR}/debug-symbols"
MAX_APK_BYTES=$((25 * 1024 * 1024))

export TZ=UTC
export LC_ALL=C.UTF-8
if [[ -z "${SOURCE_DATE_EPOCH:-}" ]]; then
  SOURCE_DATE_EPOCH="$(git -C "${ROOT_DIR}" log -1 --pretty=%ct 2>/dev/null || echo 1735689600)"
  export SOURCE_DATE_EPOCH
fi

echo "==> Talachabi Reproducible Build (SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH})"
mkdir -p "${OUT_DIR}" "${SYMBOLS_DIR}"

cd "${APP_DIR}"
flutter pub get --enforce-lockfile
flutter gen-l10n
flutter analyze --fatal-infos

flutter build apk \
  --release \
  --split-per-abi \
  --obfuscate \
  --split-debug-info="${SYMBOLS_DIR}"

APK_DIR="${APP_DIR}/build/app/outputs/flutter-apk"
CHECKSUM_FILE="${OUT_DIR}/SHA256SUMS.txt"
: > "${CHECKSUM_FILE}"

for apk in "${APK_DIR}"/app-*-release.apk; do
  [[ -f "${apk}" ]] || continue
  size_bytes=$(wc -c < "${apk}")
  size_mb=$(awk "BEGIN {printf \"%.2f\", ${size_bytes}/1048576}")
  base="$(basename "${apk}")"
  echo "  -> ${base}: ${size_mb} MB (${size_bytes} bytes)"
  if (( size_bytes > MAX_APK_BYTES )); then
    echo "ERROR: ${base} exceeds 25 MB budget (${size_mb} MB)!" >&2
    exit 1
  fi
  cp "${apk}" "${OUT_DIR}/${base}"
  (cd "${OUT_DIR}" && sha256sum "${base}") >> "${CHECKSUM_FILE}"
done

echo "==> Checksums written to ${CHECKSUM_FILE}"
cat "${CHECKSUM_FILE}"
