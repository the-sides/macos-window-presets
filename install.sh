#!/bin/sh
set -eu
cd "$(dirname "$0")"

app="$HOME/Applications/Window Presets.app"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Window Presets.app"

swift build -c release
binary_dir="$(swift build -c release --show-bin-path)"
iconset="$staging/AppIcon.iconset"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    doubled=$((size * 2))
    sips -z "$doubled" "$doubled" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns -o "$bundle/Contents/Resources/AppIcon.icns" "$iconset"
install -m 755 "$binary_dir/window-presets" "$bundle/Contents/MacOS/window-presets"
install -m 644 Info.plist "$bundle/Contents/Info.plist"
signing_identity="${WINDOW_PRESETS_SIGN_IDENTITY:--}"
codesign --force --sign "$signing_identity" "$bundle"

if [ -d "$app" ] && diff -qr "$app" "$bundle" >/dev/null; then
    open "$app"
    printf 'Window Presets is already up to date at %s\n' "$app"
    exit 0
fi

mkdir -p "$HOME/Applications"
pkill -x -f "$app/Contents/MacOS/window-presets" 2>/dev/null || true
ditto "$bundle" "$app"
open "$app"
printf 'Installed Window Presets at %s\n' "$app"
