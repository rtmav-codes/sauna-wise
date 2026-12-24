#!/bin/bash
# Build the checked-in Run configurations without signing or selecting a device.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p DerivedData
scratch=$(mktemp -d "$PWD/DerivedData/watch-check.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/home" "$scratch/tmp"
shopt -s nullglob

fail() {
  echo "check-watch: $*" >&2
  exit 1
}

expect() {
  local actual
  actual=$(plutil -extract "$2" raw "$1") || fail "Missing $2 in $1"
  [[ "$actual" == "$3" ]] || fail "$1: expected $2 = $3, got $actual"
}

build_timer() {
  local scheme=$1 platform=$2 target=$3 settings="$scratch/$1.json" flags entitlements
  # Let each scheme select its own configuration, including the embedded Watch build.
  local command=(env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin
    DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select --print-path)}"
    HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home" TMPDIR="$scratch/tmp/"
    xcodebuild -project SaunaWise.xcodeproj -scheme "$scheme"
    -destination "generic/platform=$platform" -derivedDataPath "$scratch/$platform"
    -disableAutomaticPackageResolution -skipPackageUpdates COMPILER_INDEX_STORE_ENABLE=NO SAUNAWISE_SKIP_PROVIDER_CONFIG=YES
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=)

  echo "Checking $scheme for generic $platform"
  "${command[@]}" -showBuildSettings -json > "$settings"
  expect "$settings" 0.target "$target"
  expect "$settings" 0.buildSettings.CONFIGURATION TimerOnly
  expect "$settings" 0.buildSettings.CODE_SIGNING_ALLOWED NO
  expect "$settings" 0.buildSettings.CODE_SIGNING_REQUIRED NO
  flags=$(plutil -extract 0.buildSettings.SWIFT_ACTIVE_COMPILATION_CONDITIONS raw "$settings")
  [[ " $flags " == *" TIMER_ONLY "* ]] || fail "$scheme lacks TIMER_ONLY"
  # Xcode omits empty settings from the JSON output.
  entitlements=$(plutil -extract 0.buildSettings.CODE_SIGN_ENTITLEMENTS raw "$settings" 2>/dev/null || true)
  [[ -z "$entitlements" ]] || fail "$scheme requests $entitlements"
  "${command[@]}" -quiet build
}

check_app() {
  local app=$1 plist="$1/Info.plist" executable
  expect "$plist" DTPlatformName "$2"
  expect "$plist" MinimumOSVersion "$3"
  expect "$plist" CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName AppIcon
  [[ -s "$app/Assets.car" ]] || fail "Missing compiled icons in $app"
  expect "$app/PrivacyInfo.xcprivacy" NSPrivacyAccessedAPITypes.0.NSPrivacyAccessedAPIType NSPrivacyAccessedAPICategoryUserDefaults
  expect "$app/PrivacyInfo.xcprivacy" NSPrivacyAccessedAPITypes.0.NSPrivacyAccessedAPITypeReasons.0 CA92.1
  executable=$(plutil -extract CFBundleExecutable raw "$plist")
  [[ -x "$app/$executable" ]] || fail "Missing executable in $app"
  [[ ! -e "$app/_CodeSignature" && ! -e "$app/embedded.mobileprovision" ]] || fail "Signed or provisioned $app"
  # Debug builds can put the app code in a separate .debug.dylib.
  xcrun otool -arch all -l "$app/$executable" "$app"/*.dylib > "$scratch/loads"
  if grep -Eq 'LC_CODE_SIGNATURE|/HealthKit\.framework/' "$scratch/loads"; then
    fail "Found a signature or HealthKit dependency in $app"
  fi
  grep -q '/WatchConnectivity\.framework/' "$scratch/loads" || fail "No WatchConnectivity dependency in $app"
  if find "$app" \( -name '.env*' -o -name '*.p8' -o -name '*.litertlm' \) -print -quit | grep -q .; then
    fail "Unexpected credentials file or model weights in app"
  fi
  if [[ "$2" == iphoneos ]]; then
    expect "$plist" CFBundleURLTypes.0.CFBundleURLSchemes.0 codes.rtmav.saunawise
    [[ -f "$app/Frameworks/CLiteRTLM.framework/CLiteRTLM" ]] || fail "Missing iOS Gemma runtime"
    grep -q '/CLiteRTLM\.framework/' "$scratch/loads" || fail "Missing iOS runtime linkage"
  elif grep -q '/CLiteRTLM\.framework/' "$scratch/loads" || [[ -d "$app/Frameworks/CLiteRTLM.framework" ]]; then
    fail "iOS inference framework must stay off the Watch"
  fi
}

check_watch() {
  check_app "$1" watchos 10.0
  expect "$1/Info.plist" CFBundleShortVersionString "$version"
  expect "$1/Info.plist" CFBundleVersion "$build"
  expect "$1/Info.plist" WKApplication true
  expect "$1/Info.plist" CFBundleIdentifier "$phone_id.watchkitapp"
  expect "$1/Info.plist" WKCompanionAppBundleIdentifier "$phone_id"
}

build_timer SaunaWiseTimer iOS SaunaWise
phone="$scratch/iOS/Build/Products/TimerOnly-iphoneos/SaunaWise.app"
check_app "$phone" iphoneos 17.0
phone_id=$(plutil -extract CFBundleIdentifier raw "$phone/Info.plist")
[[ -n "$phone_id" ]] || fail "Empty iPhone bundle ID"
version=$(plutil -extract CFBundleShortVersionString raw "$phone/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$phone/Info.plist")
[[ -n "$version" && -n "$build" ]] || fail "Missing iPhone version or build"
check_watch "$phone/Watch/SaunaWiseWatch.app"
rm -rf -- "$scratch/iOS"

build_timer SaunaWiseWatchTimer watchOS SaunaWiseWatch
check_watch "$scratch/watchOS/Build/Products/TimerOnly-watchos/SaunaWiseWatch.app"
echo "Passed both unsigned TimerOnly builds, Watch embedding and companion ID checks for $phone_id $version ($build)."
