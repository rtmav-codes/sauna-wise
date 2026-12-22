#!/bin/bash
# Run the real Watch screens on fresh guest journals, without requesting Health access.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p DerivedData
scratch=$(mktemp -d "$PWD/DerivedData/watch-ui.XXXXXXXX")
device=""
cleanup_watch_test() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device"
  fi
}
trap cleanup_watch_test EXIT
trap 'exit 1' HUP INT TERM

# Extend the project only in the temporary copy. The spec includes ../../project.yml.
cp tests/watchOS/{project.yml,WatchPagerTests.swift} SaunaWise.entitlements "$scratch/"
xcodegen generate --spec "$scratch/project.yml"

run_watch_test() {
  local scheme=$1 model=$2
  device=$(xcrun simctl create "SaunaWise $model $$" "com.apple.CoreSimulator.SimDeviceType.$model")
  echo "Checking $scheme on $model"
  xcodebuild -project "$scratch/SaunaWise.xcodeproj" -scheme "$scheme" \
    -destination "platform=watchOS Simulator,id=$device" -derivedDataPath "$scratch/build" \
    -parallel-testing-enabled NO -quiet test
  cleanup_watch_test
  device=""
}

run_watch_test SaunaWiseWatchTimer Apple-Watch-SE-3-40mm
run_watch_test SaunaWiseWatch Apple-Watch-Ultra-4-49mm
rm -rf -- "$scratch"
echo "Passed Watch SE timer and Ultra regular session UI tests."
