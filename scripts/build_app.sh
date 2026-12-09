#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
swift build -c release
bin_path=$(swift build -c release --show-bin-path)

mkdir -p dist
staging=$(mktemp -d dist/.PinePoints.XXXXXX)
cleanup() {
    if [ -d "$staging/previous.app" ] && [ ! -e dist/PinePoints.app ]; then
        mv "$staging/previous.app" dist/PinePoints.app
    fi
    rm -rf "$staging"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

bundle="$staging/PinePoints.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources/Sprites"
install -m 755 "$bin_path/PinePoints" "$bundle/Contents/MacOS/PinePoints"
install -m 644 Assets/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
for sprite in Assets/Sprites/*.png; do
    [ -f "$sprite" ] || continue
    install -m 644 "$sprite" "$bundle/Contents/Resources/Sprites/"
done
theme_file() {
    [ -f "$1" ] || return 1
    resolved=$(realpath "$1") || return 1
    case "$resolved" in
        "$2"/*) printf '%s\n' "$resolved" ;;
        *) return 1 ;;
    esac
}
for theme in Themes/*; do
    [ -d "$theme" ] && [ ! -L "$theme" ] || continue
    theme_root=$(realpath "$theme")
    manifest=$(theme_file "$theme/pack.json" "$theme_root") || continue
    theme_resources="$bundle/Contents/Resources/Themes/${theme##*/}"
    mkdir -p "$theme_resources"
    install -m 644 "$manifest" "$theme_resources/pack.json"
    for sprite in "$theme/"*.png; do
        source=$(theme_file "$sprite" "$theme_root") || continue
        install -m 644 "$source" "$theme_resources/${sprite##*/}"
    done
done

cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>PinePoints</string>
    <key>CFBundleIdentifier</key>
    <string>app.pinepoints.macos</string>
    <key>CFBundleName</key>
    <string>PinePoints</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.5.0</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

plutil -lint "$bundle/Contents/Info.plist"
codesign --sign - --force --timestamp=none "$bundle"
codesign --verify --strict "$bundle"

if [ -e dist/PinePoints.app ]; then
    mv dist/PinePoints.app "$staging/previous.app"
fi
mv "$bundle" dist/PinePoints.app
printf 'Built %s\n' "$PWD/dist/PinePoints.app"
