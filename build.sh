#!/bin/bash
set -eu
cd "$(dirname "$0")"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
mkdir -p build
app=build/云飞键鼠.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp Artwork/FlyKeys.icns "$app/Contents/Resources/"
args=()
inc=/Library/Developer/CommandLineTools/usr/include/swift
if [[ -f $inc/module.modulemap && -f $inc/bridging.modulemap ]] && grep -q SwiftBridging "$inc/module.modulemap"; then
    touch .empty
    echo "{\"version\":0,\"roots\":[{\"type\":\"file\",\"name\":\"$inc/module.modulemap\",\"external-contents\":\"$PWD/.empty\"}]}" > .overlay.json
    args=(-vfsoverlay "$PWD/.overlay.json")
fi
swiftc "${args[@]}" -module-cache-path "${CACHE:-$PWD/.cache}" -target arm64-apple-macos13.0 -Osize main.swift Input.swift Edges.swift EdgeSettings.swift Timing.swift Pointer.swift Motion.swift Control.swift Link.swift Pair.swift UI.swift Session.swift -o "$app/Contents/MacOS/FlyKeys"
bash sign.sh "$app"
codesign --verify --deep --strict "$app"
ln -sfn /Applications build/Applications
mkdir -p dist
cp 使用说明.txt build/
hdiutil create -ov -volname 云飞键鼠 -srcfolder build -format UDZO "dist/FlyKeys-${version}-arm64.dmg"
hdiutil verify "dist/FlyKeys-${version}-arm64.dmg"
(cd dist && shasum -a 256 "FlyKeys-${version}-arm64.dmg" > "FlyKeys-${version}-arm64.dmg.sha256")
