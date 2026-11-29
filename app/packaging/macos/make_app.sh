#!/usr/bin/env bash
# Build a universal (Apple Silicon + Intel) TDXCardio.app and zip it.
# Run from app/ on macOS. Output: dist/TDXCardio-macos.zip
set -euo pipefail

VERSION=$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)
rustup target add aarch64-apple-darwin x86_64-apple-darwin
cargo build --release --target aarch64-apple-darwin
cargo build --release --target x86_64-apple-darwin

APP=dist/TDXCardio.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/tdxcardio" \
  target/aarch64-apple-darwin/release/tdxcardio \
  target/x86_64-apple-darwin/release/tdxcardio

# Icon: the same drawing as the window and tray (src/icon.rs).
cargo run --release --example iconset -- dist/rgba
python3 packaging/macos/rgba_to_iconset.py dist/rgba dist/TDXCardio.iconset
iconutil -c icns dist/TDXCardio.iconset -o "$APP/Contents/Resources/TDXCardio.icns"

sed "s/@VERSION@/$VERSION/g" packaging/macos/Info.plist > "$APP/Contents/Info.plist"

# Signing. With SIGN_APPLICATION (a "Developer ID Application: ..." identity in the
# keychain, see import_certificate.sh) the app gets a Developer ID signature with
# the hardened runtime; without it an ad-hoc one, which Apple Silicon needs to run
# it at all and which Gatekeeper blocks on any other Mac.
if [ -n "${SIGN_APPLICATION:-}" ]; then
  codesign --force --timestamp --options runtime \
    --entitlements packaging/macos/entitlements.plist \
    --sign "$SIGN_APPLICATION" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --strict --verbose "$APP"

ZIP=dist/TDXCardio-macos.zip
ditto -c -k --keepParent "$APP" "$ZIP"

# Notarization. With NOTARY_APPLE_ID, NOTARY_PASSWORD (an app-specific password)
# and NOTARY_TEAM_ID the zip goes to Apple's notary service; the ticket is stapled
# to the .app and the zip is made again, so the app opens offline too.
if [ -n "${NOTARY_APPLE_ID:-}" ]; then
  result="$(xcrun notarytool submit "$ZIP" --apple-id "$NOTARY_APPLE_ID" --password "$NOTARY_PASSWORD" \
                                           --team-id "$NOTARY_TEAM_ID" --wait --output-format json)"
  echo "$result"
  status="$(echo "$result" | plutil -extract status raw -o - -)"
  if [ "$status" != "Accepted" ]; then
    submission="$(echo "$result" | plutil -extract id raw -o - -)"
    xcrun notarytool log "$submission" --apple-id "$NOTARY_APPLE_ID" --password "$NOTARY_PASSWORD" --team-id "$NOTARY_TEAM_ID" || true
    echo "Apple's notary service answered: $status" >&2
    exit 1
  fi
  xcrun stapler staple "$APP"
  spctl --assess --type execute -vv "$APP"
  rm "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "built $ZIP ($VERSION), signed and notarized"
else
  echo "built $ZIP ($VERSION), not notarized"
fi
