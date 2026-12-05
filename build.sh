#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Justin Lin and contributors
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail
port_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source_dir=$(realpath -- "${1:?Usage: bash build.sh SOURCE_DIR OUTPUT_IMG [JOBS]}")
output_img=$(realpath -m -- "${2:?Output image required}")
jobs=${3:-8}
# yoannjap: apply the device-tree changes on top of the pinned upstream tree
# (skipped when already applied, refused if they no longer fit).
device_dir="$port_dir/device/sony/pdx256"
for patch in "$port_dir"/patches/yoannjap/*.patch; do
  if git -C "$device_dir" apply --reverse --check "$patch" 2>/dev/null; then
    echo "Already applied: $patch"
  else
    git -C "$device_dir" apply --check "$patch"
    git -C "$device_dir" apply "$patch"
    echo "Applied: $patch"
  fi
done
python3 "$port_dir/tools/prepare-factory.py"
python3 "$port_dir/tools/prepare.py" "$source_dir"
cd "$source_dir"
export ALLOW_MISSING_DEPENDENCIES=true
# AOSP envsetup scripts are not nounset-clean.
set +u
source build/envsetup.sh
lunch twrp_pdx256-ap2a-eng
host_out=$(get_build_var HOST_OUT)
m -j"$jobs" recoveryimage "$host_out/bin/checkpolicy" "$host_out/bin/secilc" \
  android.hardware.gatekeeper-V1-ndk android.hardware.security.keymint-V3-ndk \
  android.security.aaid_aidl-cpp android.system.keystore2-V4-ndk libresetprop libsysutils
product_out=$(get_build_var PRODUCT_OUT)
set -u
python3 "$port_dir/tools/package.py" --source "$source_dir" \
  --product-out "$product_out" --host-out "$host_out" --output "$output_img"
# yoannjap: keep the recovery binary with its symbols next to the image (build
# artifact only, not released) to read the addresses of the startup watchdog.
symbols="$product_out/symbols/system/bin/recovery"
if [ -f "$symbols" ]; then
  xz -T0 -6 -c "$symbols" > "$(dirname -- "$output_img")/recovery-symbols.xz" || true
fi
