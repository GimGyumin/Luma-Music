#!/bin/sh
# Builds an unsigned Release IPA (for sideloading tools that sign on install)
# and copies it to the Desktop. Usage: scripts/make_ipa.sh [output.ipa]
# LUMA_STRIP_WATCH=1 leaves the watch app out, for a re-signer that cannot sign it.
set -eu
cd "$(dirname "$0")/.."

stamp=$(date +%Y%m%d-%H%M)
output=${1:-"$HOME/Desktop/Luma-1.0-$stamp-unsigned.ipa"}
# Override when the default folder's intermediates cannot be cleaned up.
derived=${LUMA_DERIVED_DATA:-build/EvalDerivedData}
archive=build/Unsigned/Luma.xcarchive
log=build/logs/ipa-$stamp.log
mkdir -p build/logs build/Unsigned

rm -rf "$archive"
if ! xcodebuild -project Luma.xcodeproj -scheme Luma -configuration Release \
    -destination generic/platform=iOS -derivedDataPath "$derived" -archivePath "$archive" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= archive >"$log" 2>&1; then
    grep -E "error:|No space" "$log" | sort -u | head -20
    echo "Archive failed. Full log: $log" >&2
    exit 1
fi

app="$archive/Products/Applications/Luma.app"
# A different identifier installs beside the old app, which looks like lost data.
identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
[ "$identifier" = com.kyumin.Music.Luma ] || { echo "Unexpected bundle identifier: $identifier" >&2; exit 1; }
test -d "$app/PlugIns/LumaWidgetsExtension.appex" || { echo "Widget extension missing" >&2; exit 1; }
watch_identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Watch/LumaWatch.app/Info.plist" 2>/dev/null) \
    || { echo "Watch app missing" >&2; exit 1; }
[ "$watch_identifier" = "$identifier.watchkitapp" ] \
    || { echo "Unexpected watch bundle identifier: $watch_identifier" >&2; exit 1; }

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
mkdir "$staging/Payload"
ditto "$app" "$staging/Payload/Luma.app"

# The archive is built without signing, so its binaries carry no entitlements.
# Sideloading re-signers copy the App Group from the binary; without it the app
# and the widget each fall back to private storage and the widget stays empty.
# Ad-hoc sign every bundle with its real entitlements so the group survives.
payload="$staging/Payload/Luma.app"
group=$(/usr/libexec/PlistBuddy -c 'Print :LumaAppGroupIdentifier' "$payload/Info.plist")
sed "s/\$(LUMA_APP_GROUP_IDENTIFIER)/$group/" LumaWidgetsExtension.entitlements >"$staging/widget.ent"
sed "s/\$(LUMA_APP_GROUP_IDENTIFIER)/$group/" Luma/Luma.entitlements >"$staging/app.ent"
for framework in "$payload"/Frameworks/*.framework; do
    if [ -d "$framework" ]; then codesign -f -s - "$framework" >/dev/null 2>&1; fi
done
codesign -f -s - --entitlements "$staging/widget.ent" "$payload/PlugIns/LumaWidgetsExtension.appex" >/dev/null 2>&1
# Nested bundles are signed before the app that contains them.
if [ "${LUMA_STRIP_WATCH:-}" = 1 ]; then
    rm -rf "$payload/Watch"
else
    codesign -f -s - "$payload/Watch/LumaWatch.app" >/dev/null 2>&1
fi
codesign -f -s - --entitlements "$staging/app.ent" "$payload" >/dev/null 2>&1
[ "$group" = group.com.kyumin.Luma ] || { echo "Unexpected App Group: $group" >&2; exit 1; }
for bundle in "$payload" "$payload/PlugIns/LumaWidgetsExtension.appex"; do
    codesign -d --entitlements :- "$bundle" 2>/dev/null | grep -q "$group" \
        || { echo "App Group entitlement missing after signing: $bundle" >&2; exit 1; }
done

rm -f "$output"
(cd "$staging" && zip -qry "$OLDPWD/ipa.tmp" Payload)
mv ipa.tmp "$output"
echo "$output"
