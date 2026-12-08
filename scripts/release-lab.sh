#!/usr/bin/env bash
# Release Tactile Lab through Xcode: archive the TactileLab.xcodeproj scheme, export a Developer ID build
# that Xcode uploads for notarization with the Apple ID signed in to Xcode (Settings > Accounts), then
# export the notarized, stapled app and package it as a DMG and a zip with SHA-256 sums in dist/TactileLab.
# Signing is automatic for team Q73Q75XA2B; no certificate name or notary credentials appear here.
#   scripts/release-lab.sh [--from-archive PATH]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEAM=Q73Q75XA2B
mkdir -p "$ROOT/build" "$ROOT/dist"
WORK="$(mktemp -d "$ROOT/build/lab-release.XXXXXX")"
ARCHIVE="$WORK/Tactile Lab.xcarchive"
echo "Release work and logs: $WORK"

if [[ "${1:-}" == "--from-archive" ]]; then
  ARCHIVE="${2:?archive path}"
else
  xcodebuild -project "$ROOT/TactileLab.xcodeproj" -scheme TactileLab -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$ROOT/build/TactileLabRelease" \
    -archivePath "$ARCHIVE" -allowProvisioningUpdates archive > "$WORK/archive.log" 2>&1 \
    || { tail -60 "$WORK/archive.log"; exit 1; }
fi

cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$WORK/ExportOptions.plist" \
  -exportPath "$WORK/upload" -allowProvisioningUpdates > "$WORK/export-upload.log" 2>&1 \
  || { tail -60 "$WORK/export-upload.log"; exit 1; }
echo "Uploaded for notarization; waiting for Apple."

for attempt in $(seq 1 90); do
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$WORK/notarized" > "$WORK/export-notarized.log" 2>&1; then
    break
  fi
  [[ $attempt == 90 ]] && { tail -40 "$WORK/export-notarized.log"; echo "Notarization did not finish in 45 minutes." >&2; exit 1; }
  sleep 30
done
APP="$WORK/notarized/Tactile Lab.app"

codesign --verify --deep --strict --verbose=2 "$APP" 2> "$WORK/signature.txt"
codesign -dv --verbose=4 "$APP" 2> "$WORK/signing-details.txt"
codesign -d --entitlements :- "$APP" > "$WORK/entitlements.plist" 2>> "$WORK/signature.txt"
xcrun stapler validate "$APP" > "$WORK/staple.txt" 2>&1
spctl --assess --type execute --verbose=4 "$APP" > "$WORK/gatekeeper.txt" 2>&1
python3 - "$APP" "$WORK" <<'PY'
import pathlib, plistlib, subprocess, sys
app, work = map(pathlib.Path, sys.argv[1:])
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
entitlements = plistlib.loads((work / 'entitlements.plist').read_bytes())
details = (work / 'signing-details.txt').read_text()
assert info['CFBundleIdentifier'] == 'dev.tactile.lab'
assert info['LSMinimumSystemVersion'] == '27.0'
assert entitlements.get('com.apple.security.device.audio-input') is True
assert not entitlements.get('com.apple.security.get-task-allow', False)
assert '(runtime)' in details and 'Authority=Developer ID Application:' in details
assert 'Notarized Developer ID' in (work / 'gatekeeper.txt').read_text()
arches = subprocess.check_output(['lipo', '-archs', str(app / 'Contents/MacOS/Tactile Lab')], text=True).strip()
assert arches == 'arm64', arches
PY
echo "Verified: Developer ID, hardened runtime, notarized and stapled, audio entitlement, arm64."

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
NAME="Tactile-Lab-$VERSION-apple-silicon"
DOWNLOAD="$WORK/download"; mkdir -p "$DOWNLOAD" "$WORK/dmg-root"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DOWNLOAD/$NAME.zip"
ditto "$APP" "$WORK/dmg-root/Tactile Lab.app"
ln -s /Applications "$WORK/dmg-root/Applications"
cp "$ROOT/App/Installation.txt" "$WORK/dmg-root/Installation.txt"
cp "$ROOT/LICENSE" "$WORK/dmg-root/LICENSE.txt"; cp "$ROOT/NOTICE" "$WORK/dmg-root/NOTICE.txt"
hdiutil create -volname 'Tactile Lab' -srcfolder "$WORK/dmg-root" -format UDZO -ov "$DOWNLOAD/$NAME.dmg" > "$WORK/dmg-create.txt"
(cd "$DOWNLOAD" && shasum -a 256 "$NAME.zip" "$NAME.dmg" > SHA256SUMS.txt)

DESTINATION="$ROOT/dist/TactileLab"
rm -rf "$DESTINATION"; mkdir -p "$DESTINATION/verification"
cp "$DOWNLOAD"/* "$DESTINATION/"
cp "$WORK"/{signing-details.txt,entitlements.plist,staple.txt,gatekeeper.txt} "$DESTINATION/verification/"
rm -rf "$WORK/dmg-root"
echo "Release: $DESTINATION ($NAME)"
