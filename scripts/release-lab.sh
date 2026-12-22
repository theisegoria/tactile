#!/usr/bin/env bash
# Release Tactile Lab through Xcode: archive the TactileLab.xcodeproj scheme, export a Developer ID build
# that Xcode uploads for notarization with the Apple ID signed in to Xcode (Settings > Accounts), then
# export the notarized, stapled app and package it as a DMG and a zip with SHA-256 sums in dist/TactileLab.
# Signing is automatic for team Q73Q75XA2B; no certificate name or notary credentials appear here.
#   scripts/release-lab.sh [--signed-only] [--from-archive PATH]
# --signed-only exports the Developer ID build locally without notarization (first launch: System Settings > Privacy & Security > Open Anyway).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEAM=Q73Q75XA2B
mkdir -p "$ROOT/build" "$ROOT/dist"
WORK="$(mktemp -d "$ROOT/build/lab-release.XXXXXX")"
ARCHIVE="$WORK/Tactile Lab.xcarchive"
SIGNED_ONLY=0; [[ "${1:-}" == "--signed-only" ]] && { SIGNED_ONLY=1; shift; }
DESTINATION_KIND=upload; [[ $SIGNED_ONLY == 1 ]] && DESTINATION_KIND=export
echo "Release work and logs: $WORK"

# LICENSE, NOTICE and THIRD_PARTY_NOTICES.md go in the app's Resources (project.yml copies them in before
# signing) and at the top level of the zip and disk image. The adapted MIT code requires its notice in every copy.
NOTICES=(LICENSE NOTICE THIRD_PARTY_NOTICES.md)
# require_notices DIR WHAT: stop unless DIR holds a current copy of each file.
require_notices() {
  local file
  for file in "${NOTICES[@]}"; do
    [[ -f "$1/$file" ]] || { echo "$2: $file is missing." >&2; exit 1; }
    cmp -s "$ROOT/$file" "$1/$file" || { echo "$2: $file differs from the repository's copy." >&2; exit 1; }
  done
}

if [[ "${1:-}" == "--from-archive" ]]; then
  ARCHIVE="${2:?archive path}"
else
  xcodebuild -project "$ROOT/TactileLab.xcodeproj" -scheme TactileLab -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$ROOT/build/TactileLabRelease" \
    -archivePath "$ARCHIVE" -allowProvisioningUpdates archive > "$WORK/archive.log" 2>&1 \
    || { tail -60 "$WORK/archive.log"; exit 1; }
fi
require_notices "$ARCHIVE/Products/Applications/Tactile Lab.app/Contents/Resources" "Archived app"

cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>$DESTINATION_KIND</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$WORK/ExportOptions.plist" \
  -exportPath "$WORK/upload" -allowProvisioningUpdates > "$WORK/export-upload.log" 2>&1 \
  || { tail -60 "$WORK/export-upload.log"; exit 1; }
if [[ $SIGNED_ONLY == 1 ]]; then
APP="$WORK/upload/Tactile Lab.app"
else
echo "Uploaded for notarization; waiting for Apple."
for attempt in $(seq 1 90); do
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$WORK/notarized" > "$WORK/export-notarized.log" 2>&1; then
    break
  fi
  [[ $attempt == 90 ]] && { tail -40 "$WORK/export-notarized.log"; echo "Notarization did not finish in 45 minutes." >&2; exit 1; }
  sleep 30
done
APP="$WORK/notarized/Tactile Lab.app"
fi

codesign --verify --deep --strict --verbose=2 "$APP" 2> "$WORK/signature.txt"
codesign -dv --verbose=4 "$APP" 2> "$WORK/signing-details.txt"
codesign -d --entitlements :- "$APP" > "$WORK/entitlements.plist" 2>> "$WORK/signature.txt"
if [[ $SIGNED_ONLY == 1 ]]; then
  echo "signed only: not notarized, not stapled" > "$WORK/staple.txt"; : > "$WORK/gatekeeper.txt"
else
  xcrun stapler validate "$APP" > "$WORK/staple.txt" 2>&1
  spctl --assess --type execute --verbose=4 "$APP" > "$WORK/gatekeeper.txt" 2>&1
fi
python3 - "$APP" "$WORK" "$SIGNED_ONLY" <<'PY'
import pathlib, plistlib, subprocess, sys
app, work = map(pathlib.Path, sys.argv[1:3]); signed_only = sys.argv[3] == '1'
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
entitlements = plistlib.loads((work / 'entitlements.plist').read_bytes())
details = (work / 'signing-details.txt').read_text()
assert info['CFBundleIdentifier'] == 'dev.tactile.lab'
assert info['LSMinimumSystemVersion'] == '27.0'
assert entitlements.get('com.apple.security.device.audio-input') is True
assert not entitlements.get('com.apple.security.get-task-allow', False)
assert '(runtime)' in details and 'Authority=Developer ID Application:' in details
assert signed_only or 'Notarized Developer ID' in (work / 'gatekeeper.txt').read_text()
arches = subprocess.check_output(['lipo', '-archs', str(app / 'Contents/MacOS/Tactile Lab')], text=True).strip()
assert arches == 'arm64', arches
PY
echo "Verified: Developer ID, hardened runtime, audio entitlement, arm64$([[ $SIGNED_ONLY == 1 ]] && echo ", signed only (not notarized)" || echo ", notarized and stapled")."

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
NAME="Tactile-Lab-$VERSION-apple-silicon"
DOWNLOAD="$WORK/download"; mkdir -p "$DOWNLOAD" "$WORK/dmg-root"
ditto "$APP" "$WORK/dmg-root/Tactile Lab.app"
for file in "${NOTICES[@]}"; do cp "$ROOT/$file" "$WORK/dmg-root/$file"; done
# The zip holds the app and the notices; the disk image adds the Applications link and the instructions.
ditto -c -k --sequesterRsrc "$WORK/dmg-root" "$DOWNLOAD/$NAME.zip"
ln -s /Applications "$WORK/dmg-root/Applications"
cp "$ROOT/App/Installation.txt" "$WORK/dmg-root/Installation.txt"
[[ $SIGNED_ONLY == 1 ]] && printf '\n%s\n' "This build is signed with a Developer ID but not notarized, so macOS blocks the first launch: open the app once, then choose System Settings > Privacy & Security > Open Anyway (one time only)." >> "$WORK/dmg-root/Installation.txt"
hdiutil create -volname 'Tactile Lab' -srcfolder "$WORK/dmg-root" -format UDZO -ov "$DOWNLOAD/$NAME.dmg" > "$WORK/dmg-create.txt"

# Check the finished downloads as a user would unpack them.
ditto -x -k "$DOWNLOAD/$NAME.zip" "$WORK/zip-check"
require_notices "$WORK/zip-check" "$NAME.zip"
require_notices "$WORK/zip-check/Tactile Lab.app/Contents/Resources" "App in $NAME.zip"
codesign --verify --deep --strict "$WORK/zip-check/Tactile Lab.app"
mkdir "$WORK/dmg-check"
diskutil image attach --readOnly --nobrowse --mountPoint "$WORK/dmg-check" "$DOWNLOAD/$NAME.dmg" > "$WORK/dmg-attach.txt"
trap 'diskutil eject force "$WORK/dmg-check" > /dev/null' EXIT
require_notices "$WORK/dmg-check" "$NAME.dmg"
require_notices "$WORK/dmg-check/Tactile Lab.app/Contents/Resources" "App in $NAME.dmg"
codesign --verify --deep --strict "$WORK/dmg-check/Tactile Lab.app"
diskutil eject force "$WORK/dmg-check" > /dev/null
trap - EXIT
echo "Verified: licence and notices in the app, zip and disk image."
(cd "$DOWNLOAD" && shasum -a 256 "$NAME.zip" "$NAME.dmg" > SHA256SUMS.txt)

DESTINATION="$ROOT/dist/TactileLab"
rm -rf "$DESTINATION"; mkdir -p "$DESTINATION/verification"
cp "$DOWNLOAD"/* "$DESTINATION/"
cp "$WORK"/{signing-details.txt,entitlements.plist,staple.txt,gatekeeper.txt} "$DESTINATION/verification/"
rm -rf "$WORK/dmg-root" "$WORK/zip-check"
echo "Release: $DESTINATION ($NAME)"
