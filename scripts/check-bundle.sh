#!/bin/sh
# Checks a built app against its edition (Resources/Editions/<edition>.conf); scripts/bundle.sh runs it on every build.
# Usage: scripts/check-bundle.sh direct|store
set -eu
cd "$(dirname "$0")/.."
. "Resources/Editions/$1.conf"
fail() { echo "error: $APP ($1): $2" >&2; exit 1; }
PLIST="$APP/Contents/Info.plist"

[ "$(plutil -extract CFBundleIdentifier raw "$PLIST")" = "$ID" ] || fail "$1" "bundle ID isn't $ID"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$PLIST")"
for name in thumbnails previews; do
  found=
  for ext in "$APP"/Contents/PlugIns/*.appex; do
    [ "$(plutil -extract CFBundleIdentifier raw "$ext/Contents/Info.plist")" = "$ID.$name" ] || continue
    found=1
    [ "$(plutil -extract CFBundleShortVersionString raw "$ext/Contents/Info.plist")" = "$VERSION" ] ||
      fail "$1" "$name extension has another version"
    plutil -extract CFBundleDisplayName raw "$ext/Contents/Info.plist" >/dev/null ||
      fail "$1" "$name extension has no display name, which the App Store requires"
  done
  [ -n "$found" ] || fail "$1" "extension $ID.$name missing"
done

links="$(otool -L "$APP/Contents/MacOS/Featherview")"
if [ -n "$SPARKLE" ]; then
  case "$links" in *Sparkle*) ;; *) fail "$1" "Sparkle isn't linked";; esac
  [ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || fail "$1" "Sparkle.framework missing"
  plutil -extract SUFeedURL raw "$PLIST" >/dev/null || fail "$1" "update feed missing"
else
  case "$links" in *Sparkle*) fail "$1" "links Sparkle";; esac
  [ ! -e "$APP/Contents/Frameworks/Sparkle.framework" ] || fail "$1" "contains Sparkle.framework"
  if grep -q '<key>SU' "$PLIST"; then fail "$1" "Info.plist has Sparkle keys"; fi
fi

signed="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)"
case "$signed" in *com.apple.security.app-sandbox*) sandboxed=1;; *) sandboxed=;; esac
if grep -q com.apple.security.app-sandbox "$ENTITLEMENTS"; then
  [ -n "$sandboxed" ] || fail "$1" "isn't sandboxed"
else
  [ -z "$sandboxed" ] || fail "$1" "is sandboxed"
fi
codesign --verify --deep --strict "$APP" || fail "$1" "signature invalid"

# Signed with a certificate: notarization turns down any program inside without the hardened runtime.
if ! codesign -dv "$APP" 2>&1 | grep -q '^Signature=adhoc'; then
  find "$APP" -type f -perm -u+x | while read -r bin; do
    file -b "$bin" | grep -q Mach-O || continue
    codesign -dv "$bin" 2>&1 | grep -q 'flags=.*runtime' || fail "$1" "$bin lacks the hardened runtime"
  done
fi
