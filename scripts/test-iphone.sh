#!/bin/bash
# A disposable iPhone keeps synthetic cutoffs and the test workout isolated.
set -euo pipefail
cd "$(dirname "$0")/.."
flags='$(inherited) -DSAUNAWISE_UI_TESTS'
case "${1:-}" in
  '') ;;
  --live)
    echo 'The simulator will send one synthetic recap to the local Go server for OpenAI generation.'
    flags="$flags -DLIVE_SUMMARY"
    ;;
  *) echo "Usage: pnpm test:iphone [--live]" >&2; exit 2 ;;
esac
device=$(xcrun simctl create "SaunaWise tests $$" "${SAUNAWISE_SIMULATOR_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro}")
cleanup_test_iphone() {
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device"
}
trap cleanup_test_iphone EXIT
trap 'exit 1' HUP INT TERM
xcodebuild -project SaunaWise.xcodeproj -scheme SaunaWiseTimer -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$PWD/DerivedData/iphone-ui" -parallel-testing-enabled NO -quiet \
  "OTHER_SWIFT_FLAGS=$flags" test
