#!/bin/bash
# Builds the Mac App Store upload: build/store/Featherview-<version>.pkg, to send with Apple's Transporter app.
# Needs the two store certificates and the provisioning profile (docs/signing.md). Usage: scripts/store.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. Resources/Editions/store.conf
[ "$SIGN" != - ] || { echo "No store certificate yet: SIGN in Resources/Editions/store.conf (docs/signing.md)" >&2; exit 1; }
[ -f Resources/Editions/store.provisionprofile ] || { echo "No Resources/Editions/store.provisionprofile (docs/signing.md)" >&2; exit 1; }
scripts/bundle.sh release store
OUT="build/store/Featherview-$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist").pkg"
productbuild --component "$APP" /Applications --sign "3rd Party Mac Developer Installer" "$OUT"
pkgutil --check-signature "$OUT"
echo "$OUT"
