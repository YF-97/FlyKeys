#!/bin/bash
# Never silently downgrade an update to an ad-hoc signature.
set -eu
app="${1:?Provide an app bundle}"
identifier=studio.yunfei.FlyKeys
identity="${FLYKEYS_SIGN_ID:-FlyKeys Local Signing 2026}"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" = "$identifier"
if [[ "$identity" == "-" ]]; then
    echo 'Ad-hoc builds do not preserve the signing identity.' >&2
    exit 1
fi
/usr/bin/codesign --force --timestamp=none --sign "$identity" "$app"
/usr/bin/codesign --verify --deep --strict "$app"
requirement=$(/usr/bin/codesign -d -r- "$app" 2>&1 | sed -n 's/^#* *designated => //p')
[[ -n "$requirement" && "$requirement" != *cdhash* && "$requirement" == *"$identifier"* ]] || { echo "Unstable signing identity" >&2; exit 1; }
if [[ -f .signing-requirement ]]; then
    /usr/bin/codesign -v -R="$(cat .signing-requirement)" "$app"
    [[ "$requirement" == "$(cat .signing-requirement)" ]] || { echo "Designated requirement changed" >&2; exit 1; }
else
    printf '%s\n' "$requirement" >.signing-requirement
fi
echo "Signing identity verified for $identifier"
