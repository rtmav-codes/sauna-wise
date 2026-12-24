#!/bin/bash
# Exercise the wire format, file protection options and retries on each OS.
# The simulator cannot deliver WCSession.transferUserInfo between the apps.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p DerivedData
scratch=$(mktemp -d "$PWD/DerivedData/transfer.XXXXXXXX")
device=""
cleanup_transfer_device() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device"
    device=""
  fi
}
cleanup_transfer_checks() {
  cleanup_transfer_device
  rm -rf -- "$scratch"
}
trap cleanup_transfer_checks EXIT
trap 'exit 1' HUP INT TERM

check_transfer_runtime() {
  local sdk=$1 target=$2 model=$3
  echo "Testing guest transfer on $model"
  xcrun --sdk "$sdk" swiftc -parse-as-library -swift-version 5 -warnings-as-errors \
    -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" -target "$(uname -m)-apple-$target-simulator" \
    -module-cache-path "$scratch/modules" Apple/Session.swift Apple/ThermalMetrics.swift tests/transfer.swift -o "$scratch/check"
  device=$(xcrun simctl create "SaunaWise transfer $$" "com.apple.CoreSimulator.SimDeviceType.$model")
  xcrun simctl boot "$device"
  xcrun simctl spawn "$device" "$scratch/check"
  cleanup_transfer_device
}

check_transfer_runtime iphonesimulator ios17.0 iPhone-16-Pro
check_transfer_runtime watchsimulator watchos10.0 Apple-Watch-SE-3-40mm
