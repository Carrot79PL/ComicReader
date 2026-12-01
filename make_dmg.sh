#!/bin/zsh
# Buduje Comic Reader.app i pakuje go w DMG (z linkiem do /Applications). Użycie: ./make_dmg.sh [katalog-wyjściowy]
set -e
cd "$(dirname "$0")"
./build_app.sh
VERSION=$(plutil -extract CFBundleShortVersionString raw "Comic Reader.app/Contents/Info.plist")
OUTDIR=${1:-dist}; mkdir -p "$OUTDIR"
STAGE=${TMPDIR:-/tmp}/comicreader-dmg; rm -rf "$STAGE"; mkdir -p "$STAGE"
ditto --noextattr --noqtn --norsrc "Comic Reader.app" "$STAGE/Comic Reader.app"
ln -s /Applications "$STAGE/Applications"
OUT="$OUTDIR/Comic-Reader-$VERSION.dmg"; rm -f "$OUT"
hdiutil create -volname "Comic Reader" -srcfolder "$STAGE" -ov -format UDZO "$OUT" >/dev/null
echo "DMG: $OUT"
