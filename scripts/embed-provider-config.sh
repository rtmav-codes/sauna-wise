#!/bin/sh
# Only the iOS app uses browser sign-in. Never source the web environment file.
set -eu
case "${PLATFORM_NAME:-}" in
    iphoneos|iphonesimulator) ;;
    *) exit 0 ;;
esac
plist="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
[ -f "$plist" ] || exit 0
# Xcode omits empty build settings from the script environment. Test builds
# must opt out explicitly so they never fall back to the developer's web app.
if [ "${SAUNAWISE_SKIP_PROVIDER_CONFIG:-}" = YES ]; then
    for key in SUPABASE_URL SUPABASE_PUBLISHABLE_KEY; do
        if /usr/bin/plutil -type "$key" "$plist" >/dev/null 2>&1; then
            /usr/bin/plutil -remove "$key" "$plist"
        fi
    done
    exit 0
fi
local_env=/dev/null
if [ "${SUPABASE_URL+set}" != set ] || [ "${SUPABASE_PUBLISHABLE_KEY+set}" != set ]; then
    if [ -r "$SRCROOT/web/.env.local" ]; then local_env="$SRCROOT/web/.env.local"; fi
fi

plist_command() {
    if /usr/bin/plutil -type "$1" "$plist" >/dev/null 2>&1; then
        printf 'Set :%s' "$1"
    else
        printf 'Add :%s string' "$1"
    fi
}

# Send only a complete, validated pair to PlistBuddy over stdin. Keep both
# values out of command-line arguments and save the plist just once.
LC_ALL=C /usr/bin/awk -v setURL="$(plist_command SUPABASE_URL)" \
    -v setKey="$(plist_command SUPABASE_PUBLISHABLE_KEY)" '
    function trim(s) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
        return s
    }
    function setting(name, value, quote) {
        if (name in ENVIRON) return trim(ENVIRON[name])
        value = trim(localEnv["VITE_" name])
        sub(/[[:space:]]+#.*/, "", value)
        quote = substr(value, 1, 1)
        if ((quote == "\"" || quote == "\047") && substr(value, length(value)) == quote)
            value = substr(value, 2, length(value) - 2)
        return trim(value)
    }
    /^[[:space:]]*VITE_SUPABASE_(URL|PUBLISHABLE_KEY)[[:space:]]*=/ {
        equals = index($0, "=")
        localEnv[trim(substr($0, 1, equals - 1))] = substr($0, equals + 1)
    }
    END {
        url = setting("SUPABASE_URL")
        key = setting("SUPABASE_PUBLISHABLE_KEY")
        if (url !~ /^https:\/\/([A-Za-z0-9._-]+|\[[0-9A-Fa-f:.]+\])(:[0-9]+)?\/?$/) exit
        if (key !~ /^sb_publishable_[A-Za-z0-9_-]+$/) exit
        print setURL, url
        print setKey, key
        print "Save"
    }
' "$local_env" | /usr/libexec/PlistBuddy "$plist" >/dev/null 2>&1
