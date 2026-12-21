#!/bin/bash
# Read the shared Run schemes and project directly. No Xcode or device discovery.
set -euo pipefail
cd "$(dirname "$0")/.."
project=SaunaWise.xcodeproj

fail() {
  echo "watch-preflight: $*" >&2
  exit 1
}

[[ -x /usr/bin/plutil && -x /usr/bin/xmllint ]] || fail "Run on macOS with plutil and xmllint."
value() {
  /usr/bin/plutil -extract "$1" raw "$project/project.pbxproj" 2>/dev/null
}

# Look up TimerOnly by name so regenerated IDs and configuration order can change.
timer_settings() {
  local list count i id
  list=$(value "objects.$1.buildConfigurationList") || fail "Cannot read $2 configurations."
  list="objects.$list.buildConfigurations"
  count=$(/usr/bin/plutil -extract "$list" raw -expect array "$project/project.pbxproj" 2>/dev/null) ||
    fail "Invalid $2 configuration list."
  for ((i=0; i<count; i++)); do
    id=$(value "$list.$i") || fail "Invalid $2 configuration."
    if [[ $(value "objects.$id.name") == TimerOnly ]]; then
      echo "objects.$id.buildSettings"
      return
    fi
  done
  fail "Missing $2 TimerOnly configuration."
}

scheme_settings() {
  local scheme="${1}Timer" id settings flags
  local run="/Scheme/LaunchAction[@buildConfiguration='TimerOnly']/BuildableProductRunnable/BuildableReference[@BlueprintName='$1']"
  local build="/Scheme/BuildAction/BuildActionEntries/BuildActionEntry[@buildForRunning='YES']/BuildableReference"
  id=$(/usr/bin/xmllint --nonet --xpath "string($run[@BlueprintIdentifier=$build/@BlueprintIdentifier]/@BlueprintIdentifier)" \
    "$project/xcshareddata/xcschemes/$scheme.xcscheme" 2>/dev/null) || fail "Cannot read $scheme."
  [[ -n "$id" && $(value "objects.$id.name") == "$1" ]] || fail "$scheme must build and run $1 with TimerOnly."
  settings=$(timer_settings "$id" "$1") || exit 1
  [[ -z $(value "$settings.CODE_SIGN_ENTITLEMENTS") ]] || fail "$scheme overrides entitlements."
  flags=$(value "$settings.SWIFT_ACTIVE_COMPILATION_CONDITIONS") || flags='$(inherited)'
  [[ " $flags " == *' $(inherited) '* || " $flags " == *' TIMER_ONLY '* ]] || fail "$scheme drops TIMER_ONLY."
  echo "$settings"
}

root=$(value rootObject) || fail "Cannot read the Xcode project."
base=$(timer_settings "$root" project)
flags=$(value "$base.SWIFT_ACTIVE_COMPILATION_CONDITIONS") || fail "Missing project compilation conditions."
[[ " $flags " == *' TIMER_ONLY '* ]] || fail "TimerOnly lacks TIMER_ONLY."
[[ -z $(value "$base.CODE_SIGN_ENTITLEMENTS") ]] || fail "TimerOnly requests entitlements."

phone=$(scheme_settings SaunaWise)
watch=$(scheme_settings SaunaWiseWatch)
[[ $(value "$phone.IPHONEOS_DEPLOYMENT_TARGET") == 17.0 ]] || fail "Check the iOS 17.0 deployment target."
[[ $(value "$watch.WATCHOS_DEPLOYMENT_TARGET") == 10.0 ]] || fail "Check the watchOS 10.0 deployment target."
[[ $(value "$watch.INFOPLIST_KEY_WKApplication") == YES ]] || fail "Missing WKApplication."
phone_id=$(value "$phone.PRODUCT_BUNDLE_IDENTIFIER") || fail "Missing iPhone bundle ID."
[[ -n "$phone_id" && $(value "$watch.PRODUCT_BUNDLE_IDENTIFIER") == "$phone_id.watchkitapp" ]] || fail "Check the Watch bundle ID."
[[ $(value "$watch.INFOPLIST_KEY_WKCompanionAppBundleIdentifier") == "$phone_id" ]] || fail "Check the companion ID."

df -Pk . | awk 'NR == 2 {print int($4 / 1024), "MiB available on the project volume."}'
echo "Passed static TimerOnly scheme, deployment target and companion checks. No build or device test run."
