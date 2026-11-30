#!/bin/sh
# Builds Snapmark.app (universal, ad-hoc signed) into macos/build/.
set -eu
cd "$(dirname "$0")"
VERSION=$(cat VERSION)
if ! printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "macos/VERSION must contain a three-part version number" >&2
    exit 1
fi
if SOURCE_REVISION=$(git rev-parse HEAD 2>/dev/null); then
    BUILD_NUMBER=${GITHUB_RUN_NUMBER:-$(git rev-list --count HEAD)}
    if [ -n "$(git status --porcelain -- .)" ]; then
        SOURCE_REVISION="$SOURCE_REVISION+dirty"
    fi
else
    SOURCE_REVISION=unknown
    BUILD_NUMBER=${GITHUB_RUN_NUMBER:-1}
fi
case "$BUILD_NUMBER" in
    ''|*[!0-9]*) echo "Build number must be numeric" >&2; exit 1 ;;
esac
if [ "${GITHUB_REF_TYPE:-}" = tag ] && [ "${GITHUB_REF_NAME:-}" != "v$VERSION" ]; then
    echo "Tag ${GITHUB_REF_NAME:-} does not match macos/VERSION (v$VERSION)" >&2
    exit 1
fi
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Snapmark"
APP=build/Snapmark.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Snapmark"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Snapmark</string>
  <key>CFBundleIdentifier</key><string>app.snapmark.Snapmark</string>
  <key>CFBundleExecutable</key><string>Snapmark</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>SnapmarkSourceRevision</key><string>$SOURCE_REVISION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
(cd build && ditto -c -k --keepParent Snapmark.app Snapmark.zip)
echo "$APP"
