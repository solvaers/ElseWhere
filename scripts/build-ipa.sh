#!/bin/zsh
# Builds an unsigned ElseWhere.ipa for sideloading (Sideloadly, AltStore, SideStore,
# Feather...). The sideload tool signs it with your own Apple ID.
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

[[ -f Vendor/idevice/lib/libidevice_ffi.a ]] || ./scripts/build-idevice.sh

xcodegen generate --quiet

VERSION="1.0.0"
BUILD_NUMBER="$(date +%y%m%d%H%M)"
BUILD="$ROOT/build"
rm -rf "$BUILD"
xcodebuild \
  -project ElseWhere.xcodeproj \
  -scheme ElseWhere \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$BUILD/dd" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  -quiet build

APP="$BUILD/dd/Build/Products/Release-iphoneos/ElseWhere.app"
if [[ ! -d "$APP" ]]; then
  echo "build failed" >&2
  exit 1
fi

mkdir -p "$BUILD/ipa/Payload"
cp -R "$APP" "$BUILD/ipa/Payload/"
OUT="$ROOT/ElseWhere-$VERSION-$BUILD_NUMBER.ipa"
for f in "$ROOT"/ElseWhere*.ipa(N); do rm -f "$f"; done
(cd "$BUILD/ipa" && zip -qry "$OUT" Payload)
rm -rf "$BUILD/ipa"
echo "Done: $OUT"
