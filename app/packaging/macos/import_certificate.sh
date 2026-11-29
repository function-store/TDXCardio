#!/bin/bash
# For a GitHub Actions run on a Mac: puts the Developer ID Application certificate
# in a keychain of the run's own, which is gone with the runner, and writes
# identity=<name> to $GITHUB_OUTPUT for make_app.sh (SIGN_APPLICATION).
#   P12            base64 of a .p12 holding "Developer ID Application" with its
#                  private key (the same .p12 as DueLoom's, which also holds the
#                  Installer certificate, works: only the Application one is used)
#   P12_PASSWORD   the password that .p12 was exported with
set -euo pipefail

: "${P12:?P12 is not set}"
: "${RUNNER_TEMP:?for a GitHub Actions run}"

keychain="$RUNNER_TEMP/tdxcardio-signing.keychain-db"
keychain_password="$(uuidgen)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"

echo "$P12" | base64 --decode > "$RUNNER_TEMP/certificate.p12"
security import "$RUNNER_TEMP/certificate.p12" -P "${P12_PASSWORD:-}" -f pkcs12 -k "$keychain" -T /usr/bin/codesign
rm "$RUNNER_TEMP/certificate.p12"

# Apple's intermediate certificate, in case the .p12 came without its chain
curl -fsSL -o "$RUNNER_TEMP/DeveloperIDG2CA.cer" https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer \
    && security import "$RUNNER_TEMP/DeveloperIDG2CA.cer" -k "$keychain" || true

security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" > /dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')

identity="$(security find-identity -v -p codesigning "$keychain" | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -n 1)"
if [ -z "$identity" ]; then
    echo "::error::MACOS_CERTIFICATES_P12 has to hold a Developer ID Application certificate with its private key"
    echo "What it holds:"
    security find-identity -v "$keychain" | sed -E 's/^ *[0-9]+\) [0-9A-F]+ //'
    exit 1
fi

echo "identity=$identity" >> "$GITHUB_OUTPUT"
echo "Signing identity: $identity"
