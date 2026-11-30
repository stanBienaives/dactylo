#!/bin/bash
# Compile Dactylo.app (universel Apple Silicon + Intel).
#   ./build.sh            compile dans build/
#   ./build.sh --install  compile, installe dans ~/Library/Input Methods et sélectionne Dactylo
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Dactylo.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 \
    -target "$arch-apple-macosx14.0" \
    -framework Cocoa -framework InputMethodKit -framework Carbon \
    Sources/*.swift -o "build/Dactylo-$arch"
done
lipo -create build/Dactylo-arm64 build/Dactylo-x86_64 -output "$APP/Contents/MacOS/Dactylo"
rm build/Dactylo-arm64 build/Dactylo-x86_64

cp Info.plist "$APP/Contents/"
swift tools/make_icon.swift "$APP/Contents/Resources/icon.tiff"
codesign --force --sign - "$APP"
echo "Build OK : $APP"

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Library/Input Methods/Dactylo.app"
  pkill -x Dactylo || true
  mkdir -p "$HOME/Library/Input Methods"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  "$DEST/Contents/MacOS/Dactylo" --select
  echo "Installé : $DEST"
fi
