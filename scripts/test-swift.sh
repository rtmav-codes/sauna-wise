#!/bin/sh
# Compile the same non-UI sources as the app, sharing one disposable module cache.
set -eu
cd "$(dirname "$0")/.."
suite=${1:-all}
case "$suite" in
    all|auth|health|thermal|transfer|handoff|feed|activities|sync|stack|ai) ;;
    *) echo 'Usage: sh scripts/test-swift.sh [all|auth|health|thermal|transfer|handoff|feed|activities|sync|stack|ai]' >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then echo "Unexpected arguments" >&2; exit 2; fi

work=$(mktemp -d "$PWD/tests/swift.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 1' HUP INT TERM
compiler=swiftc
if command -v xcrun >/dev/null 2>&1; then
    compiler=$(xcrun --find swiftc)
    SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
    export SDKROOT
fi
export TMPDIR="$work"
compile() {
    "$compiler" -parse-as-library -swift-version 5 -warnings-as-errors \
        -module-cache-path "$work/modules" "$@" -o "$work/check"
}
if [ "$suite" = all ] || [ "$suite" = health ]; then
    compile Apple/Health.swift Apple/ZoneViews.swift Apple/Session.swift Apple/ThermalMetrics.swift Apple/WatchPulse.swift tests/health-zones.swift
    "$work/check"
fi
if [ "$suite" = all ] || [ "$suite" = thermal ]; then
    compile Apple/Session.swift Apple/ThermalMetrics.swift Apple/TimerHandoff.swift Apple/ThermalViews.swift tests/thermal-metrics.swift
    "$work/check"
    compile Apple/Session.swift Apple/ThermalMetrics.swift Apple/Health.swift Apple/ZoneViews.swift Apple/WatchPulse.swift tests/thermal-health.swift
    "$work/check"
fi
if [ "$suite" = all ] || [ "$suite" = transfer ]; then
    compile Apple/Session.swift Apple/ThermalMetrics.swift tests/transfer.swift
    "$work/check"
    compile Apple/Session.swift Apple/ThermalMetrics.swift tests/watch-import.swift
    "$work/check"
fi
if [ "$suite" = all ] || [ "$suite" = handoff ]; then
    compile Apple/Session.swift Apple/ThermalMetrics.swift Apple/TimerHandoff.swift tests/timer-handoff.swift
    "$work/check"
fi
if [ "$suite" = all ] || [ "$suite" = feed ]; then
    compile Apple/Session.swift Apple/ThermalMetrics.swift Apple/TimerHandoff.swift tests/feed.swift
    "$work/check"
fi
if [ "$suite" = all ] || [ "$suite" = activities ]; then
    compile Apple/Session.swift Apple/ThermalMetrics.swift Apple/Health.swift Apple/Activities.swift tests/activity-history.swift
    "$work/check"
fi
if [ "$suite" = all ] || [ "$suite" = sync ] || [ "$suite" = stack ]; then
    # The optional integration run also requires local PostgREST, PostgreSQL and Chrome.
    test_source=tests/supabase-sync.swift
    if [ "$suite" = stack ]; then test_source=tests/supabase-stack.swift; fi
    compile -D SUPABASE_SYNC Apple/Session.swift Apple/ThermalMetrics.swift Apple/TimerHandoff.swift \
        Apple/Welcome.swift Apple/AuthSession.swift Apple/SupabaseSync.swift "$test_source"
    if [ "$suite" = stack ]; then
        sh supabase/tests/run-local.sh --with-api "$work/check"
    else
        "$work/check"
    fi
fi
if [ "$suite" = all ] || [ "$suite" = auth ]; then
    compile Apple/Welcome.swift Apple/AuthSession.swift tests/auth.swift
    "$work/check"
    compile Apple/Welcome.swift Apple/AuthSession.swift tests/auth-session.swift
    "$work/check"
fi
if [ "$suite" = all ] || [ "$suite" = ai ]; then
    compile Apple/Session.swift Apple/ThermalMetrics.swift Apple/Recap.swift Apple/SummaryMarkdown.swift \
        Apple/CloudSummary.swift Apple/Health.swift tests/ai.swift tests/summary-request.swift
    "$work/check"
fi
