#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swift build -c release
bin=$(swift build -c release --show-bin-path)
app="dist/VolumeByApp.app"
contents="$app/Contents"
plugin="$contents/PlugIns/MixerTabs.appex"
extension="$plugin/Contents"
icons=".build/Mixer.iconset"
mkdir -p "$contents/MacOS" "$contents/Resources" "$extension/MacOS" "$extension/Resources" "$icons" dist/Chromium
cp "$bin/VolumeByApp" "$contents/MacOS/"
cp Packaging/App.plist "$contents/Info.plist"
cp -R Packaging/Locales/*.lproj "$contents/Resources/"
swift Packaging/Icon.swift "$icons"
iconutil -c icns "$icons" -o "$contents/Resources/Mixer.icns"

chromium="$contents/Resources/Chromium"
mkdir -p "$chromium"
cp Extension/{manifest.json,popup.html,popup.js,media.js,background.js} "$chromium/"
cp -R Extension/_locales "$chromium/"
cp "$icons/icon_128x128.png" "$chromium/icon.png"
plutil -insert icons -json '{"128":"icon.png"}' "$chromium/manifest.json"
plutil -convert json "$chromium/manifest.json"
cp -R "$chromium/." dist/Chromium/
cp -R "$chromium/." "$extension/Resources/"
manifest="$extension/Resources/manifest.json"
# Safari for macOS supports a persistent background page with Manifest V2.
plutil -replace manifest_version -integer 2 "$manifest"
plutil -replace background -json '{"scripts":["background.js"],"persistent":true}' "$manifest"
plutil -replace permissions -json '["storage","http://*/*","https://*/*"]' "$manifest"
plutil -remove host_permissions "$manifest"
plutil -remove content_scripts.0.match_about_blank "$manifest"
plutil -remove action "$manifest"
plutil -insert browser_action -json '{"default_popup":"popup.html","default_title":"__MSG_actionTitle__"}' "$manifest"
plutil -convert json "$manifest"
cp Packaging/Safari.plist "$extension/Info.plist"
xcrun swiftc -O -target "$(uname -m)-apple-macos14.2" -parse-as-library -application-extension \
  -module-name MixerTabs -Xlinker -e -Xlinker _NSExtensionMain \
  Packaging/SafariWebExtensionHandler.swift -o "$extension/MacOS/MixerTabs"
codesign --force --sign - --entitlements Packaging/Safari.entitlements "$plugin"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
printf 'Built %s/%s\n' "$PWD" "$app"
