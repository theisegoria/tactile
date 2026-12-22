#!/usr/bin/env bash
# Builds dist/CTactile.xcframework (universal arm64 + x86_64 macOS framework
# wrapping libCTactile.dylib and tactile.h), a zip, and its SwiftPM checksum.
# LICENSE, NOTICE and THIRD_PARTY_NOTICES.md go in the framework's Resources, so
# its signature covers them and they stay with it when an app embeds it.
set -euo pipefail
cd "$(dirname "$0")/.."
ARCHS=(${ARCHS:-arm64 x86_64})
DIST=dist
NOTICES=(LICENSE NOTICE THIRD_PARTY_NOTICES.md)
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$DIST/CTactile.xcframework" "$DIST/CTactile.xcframework.zip"
mkdir -p "$DIST"

LIBS=()
for arch in "${ARCHS[@]}"; do
  # Keep architecture builds separate, preserving any host build in use.
  SCRATCH="${TACTILE_BUILD_ROOT:-build/xcframework}/$arch"
  swift build --scratch-path "$SCRATCH" -c release --arch "$arch" --product CTactile >/dev/null
  cp "$(swift build --scratch-path "$SCRATCH" -c release --arch "$arch" --show-bin-path)/libCTactile.dylib" "$WORK/libCTactile-$arch.dylib"
  LIBS+=("$WORK/libCTactile-$arch.dylib")
done

FW="$WORK/CTactile.framework"
mkdir -p "$FW/Versions/A/Headers" "$FW/Versions/A/Modules" "$FW/Versions/A/Resources"
lipo -create "${LIBS[@]}" -output "$FW/Versions/A/CTactile"
install_name_tool -id @rpath/CTactile.framework/Versions/A/CTactile "$FW/Versions/A/CTactile"
cp Sources/CTactileHeaders/include/tactile.h "$FW/Versions/A/Headers/"
cat > "$FW/Versions/A/Modules/module.modulemap" <<'MAP'
framework module CTactile {
  umbrella header "tactile.h"
  export *
}
MAP
VERSION="$(sed -n 's/.*static let string = "\(.*\)"/\1/p' Sources/Tactile/Exports.swift)"
cat > "$FW/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.tactile.CTactile</string>
  <key>CFBundleName</key><string>CTactile</string>
  <key>CFBundleExecutable</key><string>CTactile</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
PLIST
cp "${NOTICES[@]}" "$FW/Versions/A/Resources/"
(cd "$FW/Versions" && ln -s A Current)
(cd "$FW" && ln -s Versions/Current/CTactile CTactile && ln -s Versions/Current/Headers Headers \
  && ln -s Versions/Current/Modules Modules && ln -s Versions/Current/Resources Resources)
codesign --force --sign "${SIGN_IDENTITY:--}" "$FW" >/dev/null 2>&1

xcodebuild -create-xcframework -framework "$FW" -output "$DIST/CTactile.xcframework" >/dev/null
(cd "$DIST" && ditto -c -k --sequesterRsrc --keepParent CTactile.xcframework CTactile.xcframework.zip)

# Check the finished zip as a consumer would unpack it.
ditto -x -k "$DIST/CTactile.xcframework.zip" "$WORK/zip-check"
for framework in "$WORK/zip-check/CTactile.xcframework"/*/CTactile.framework; do
  for file in "${NOTICES[@]}"; do
    cmp "$file" "$framework/Versions/A/Resources/$file" \
      || { echo "CTactile.xcframework.zip: $file is missing or out of date." >&2; exit 1; }
  done
  codesign --verify --strict "$framework"
done
echo "built $DIST/CTactile.xcframework ($(lipo -archs "$FW/Versions/A/CTactile"))"
echo "checksum: $(swift package compute-checksum "$DIST/CTactile.xcframework.zip")"
