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
mkdir -p DerivedData
scratch=$(mktemp -d "$PWD/DerivedData/iphone-ui.XXXXXXXX")
device=""
cleanup_test_iphone() {
  rm -rf -- "$scratch"
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device"
  fi
}
trap cleanup_test_iphone EXIT
trap 'exit 1' HUP INT TERM
device=$(xcrun simctl create "SaunaWise tests $$" "${SAUNAWISE_SIMULATOR_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro}")
if ! xcodebuild -project SaunaWise.xcodeproj -scheme SaunaWiseTimer -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$scratch" -resultBundlePath "$scratch/phone.xcresult" -parallel-testing-enabled NO -quiet \
  SAUNAWISE_SKIP_PROVIDER_CONFIG=YES COMPILER_INDEX_STORE_ENABLE=NO \
  "OTHER_SWIFT_FLAGS=$flags" test; then
  xcrun xcresulttool get test-results summary --path "$scratch/phone.xcresult"
  exit 1
fi
